#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <CoreAudio/CoreAudio.h>

#include "AudioSession.h"

#include <chrono>
#include <cstring>
#include <stdexcept>
#include <unistd.h>

#include "AudioBuffers.h"
#include "realtime/BufferedAudioPipeline.h"
#include "realtime/RealtimeCleaner.h"

namespace sukut::mac {
namespace {

constexpr AudioObjectID kSystem = kAudioObjectSystemObject;
constexpr OSStatus kNeedInput = -19991;

void CheckStatus(OSStatus status, const char* operation) {
  if (status != noErr) throw std::runtime_error(std::string(operation) + " (" + std::to_string(status) + ").");
}

AudioObjectPropertyAddress Property(AudioObjectPropertySelector selector,
                                    AudioObjectPropertyScope scope = kAudioObjectPropertyScopeGlobal) {
  return {selector, scope, kAudioObjectPropertyElementMain};
}

template <typename T>
T Read(AudioObjectID id, AudioObjectPropertySelector selector) {
  auto address = Property(selector);
  T value{};
  UInt32 size = sizeof(value);
  CheckStatus(AudioObjectGetPropertyData(id, &address, 0, nullptr, &size, &value), "Could not read an audio property");
  return value;
}

std::vector<AudioObjectID> Objects(AudioObjectPropertySelector selector) {
  const auto address = Property(selector);
  UInt32 size = 0;
  if (AudioObjectGetPropertyDataSize(kSystem, &address, 0, nullptr, &size) != noErr || size == 0) return {};
  std::vector<AudioObjectID> ids(size / sizeof(AudioObjectID));
  if (AudioObjectGetPropertyData(kSystem, &address, 0, nullptr, &size, ids.data()) != noErr) return {};
  ids.resize(size / sizeof(AudioObjectID));
  return ids;
}

std::string ObjectString(AudioObjectID id, AudioObjectPropertySelector selector) {
  CFStringRef value = Read<CFStringRef>(id, selector);
  NSString* text = CFBridgingRelease(value);
  return text.UTF8String ?: "";
}

// True when another app is sending sound to an output device.
bool AnotherAppPlays() {
  for (const auto id : Objects(kAudioHardwarePropertyProcessObjectList)) {
    try {
      if (Read<pid_t>(id, kAudioProcessPropertyPID) != getpid() && Read<UInt32>(id, kAudioProcessPropertyIsRunningOutput)) return true;
    } catch (const std::exception&) {
      // A process can exit during enumeration.
    }
  }
  return false;
}

bool HasOutput(AudioObjectID id) {
  const auto address = Property(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput);
  UInt32 size = 0;
  return AudioObjectGetPropertyDataSize(id, &address, 0, nullptr, &size) == noErr && size > 0;
}

AudioDeviceID ResolveOutput(const std::string& uid) {
  if (!uid.empty()) {
    for (const auto id : Objects(kAudioHardwarePropertyDevices)) {
      try {
        if (HasOutput(id) && ObjectString(id, kAudioDevicePropertyDeviceUID) == uid) return id;
      } catch (const std::exception&) {
        // A disconnected device can still appear in this enumeration.
      }
    }
  }
  return Read<AudioDeviceID>(kSystem, kAudioHardwarePropertyDefaultOutputDevice);
}

AudioObjectID OwnAudioProcess() {
  const auto address = Property(kAudioHardwarePropertyTranslatePIDToProcessObject);
  pid_t pid = getpid();
  AudioObjectID result = kAudioObjectUnknown;
  UInt32 size = sizeof(result);
  CheckStatus(AudioObjectGetPropertyData(kSystem, &address, sizeof(pid), &pid, &size, &result),
              "Could not exclude Sukut’s own output");
  if (result == kAudioObjectUnknown) throw std::runtime_error("Sukut’s output is not ready. Try Start again.");
  return result;
}

AudioStreamBasicDescription Pcm(double rate) {
  return {rate, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
          4, 1, 4, 2, 16, 0};
}

class CaptureInput final : public cleanwave::StreamInput {
 public:
  CaptureInput(AudioBuffers& buffers, double rate) : buffers_(buffers) {
    if (rate == kEngineRate) return;
    const auto input = Pcm(rate);
    const auto output = Pcm(kEngineRate);
    CheckStatus(AudioConverterNew(&input, &output, &converter_), "Could not convert the capture sample rate");
  }
  ~CaptureInput() override { if (converter_) AudioConverterDispose(converter_); }
  bool AllowsIdleCapture() const override { return true; }

  cleanwave::ReadResult Read(std::span<std::int16_t> dest, std::stop_token stop) override {
    if (stop.stop_requested()) return {0, cleanwave::ReadStatus::WouldBlock};
    const auto gap = buffers_.capture_gap.load(std::memory_order_acquire);
    if (gap != last_gap_) {
      buffers_.capture.DropAll();
      if (converter_) AudioConverterReset(converter_);
      last_gap_ = gap;
      discontinuity_ = true;
    }

    UInt32 frames = static_cast<UInt32>(dest.size() / 2);
    if (converter_) {
      AudioBufferList output{1, {{2, frames * 4, dest.data()}}};
      const auto status = AudioConverterFillComplexBuffer(converter_, Supply, this, &frames, &output, nullptr);
      if (status != kNeedInput) CheckStatus(status, "Could not convert the captured audio");
    } else {
      frames = buffers_.capture.Read(dest);
    }
    if (frames == 0) return {0, cleanwave::ReadStatus::WouldBlock};
    const bool gap_before_data = discontinuity_;
    discontinuity_ = false;
    return {frames, cleanwave::ReadStatus::Data, gap_before_data};
  }

 private:
  static OSStatus Supply(AudioConverterRef, UInt32* packets, AudioBufferList* data,
                         AudioStreamPacketDescription**, void* context) {
    auto& self = *static_cast<CaptureInput*>(context);
    const auto wanted = std::min<std::size_t>(*packets, self.scratch_.size() / 2);
    *packets = self.buffers_.capture.Read(std::span(self.scratch_).first(wanted * 2));
    data->mNumberBuffers = 1;
    data->mBuffers[0] = {2, *packets * 4, self.scratch_.data()};
    return *packets ? noErr : kNeedInput;
  }

  AudioBuffers& buffers_;
  AudioConverterRef converter_ = nullptr;
  std::array<std::int16_t, 4096> scratch_{};
  std::uint64_t last_gap_ = 0;
  bool discontinuity_ = false;
};

class PlaybackOutput final : public cleanwave::StreamOutput {
 public:
  PlaybackOutput(AudioBuffers& buffers, std::atomic<int>& gain) : buffers_(buffers), gain_(gain) {}
  std::size_t Write(std::span<const std::int16_t> source, std::uint64_t first, std::stop_token stop) override {
    if (stop.stop_requested()) return 0;
    if (next_ != first || source.size() > scratch_.size() || source.size() % 2) {
      throw std::logic_error("Invalid playback packet.");
    }
    auto& ring = buffers_.playback;
    const auto frames = std::min<std::size_t>(source.size() / 2, ring.Capacity() - ring.Fill());
    if (!frames) return 0;
    auto pcm = std::span(scratch_).first(frames * 2);
    amplifier_.Apply(source.first(pcm.size()), pcm, gain_.load(std::memory_order_relaxed));
    const auto written = ring.Write(pcm);
    next_ += written;
    return written;
  }

 private:
  AudioBuffers& buffers_;
  std::atomic<int>& gain_;
  OutputGain amplifier_;
  std::array<std::int16_t, cleanwave::StreamingDsp::kHopFrames * 2> scratch_{};
  std::uint64_t next_ = 0;
};

}  // namespace

struct AudioSession::State {
  AudioBuffers buffers;
  std::atomic<int> gain{0};
  std::shared_ptr<std::atomic<int>> cpu = std::make_shared<std::atomic<int>>(0);
  AudioObjectID tap = kAudioObjectUnknown;
  AudioDeviceID aggregate = kAudioObjectUnknown, output = kAudioObjectUnknown;
  AudioDeviceIOProcID input_proc = nullptr;
  bool input_running = false;
  std::atomic<bool> unsupported_capture{false};
  AVAudioEngine* player = nil;
  std::shared_ptr<cleanwave::RealtimeCleaner> cleaner;
  std::unique_ptr<cleanwave::BufferedAudioPipeline> pipeline;
  std::string preferred_output;
  std::uint32_t source = 0;
  std::chrono::steady_clock::time_point started, last_playback;
  std::uint64_t last_played_frames = 0;
  double tap_rate = 0;
  unsigned silent_checks = 0;
  std::uint64_t heard_after = 0;  // playback frames, 0 before the first sound

  ~State() {
    // Stopping the tap restores the original app audio. The macOS default
    // output was never modified.
    [player stop];
    if (input_running) AudioDeviceStop(aggregate, input_proc);
    if (input_proc) AudioDeviceDestroyIOProcID(aggregate, input_proc);
    if (aggregate != kAudioObjectUnknown) AudioHardwareDestroyAggregateDevice(aggregate);
    if (tap != kAudioObjectUnknown) AudioHardwareDestroyProcessTap(tap);
    if (pipeline) {
      pipeline->RequestStop();
      pipeline.reset();
    }
  }

  void StartPlayback() {
    player = [[AVAudioEngine alloc] init];
    const auto node = player.outputNode;
    const auto current = Read<AudioDeviceID>(kSystem, kAudioHardwarePropertyDefaultOutputDevice);
    if (output != current) {
      AudioUnit unit = node.audioUnit;
      if (!unit) throw std::runtime_error("Core Audio did not provide an output unit.");
      CheckStatus(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                       0, &output, sizeof(output)), "Could not select the playback device");
    }
    if ([node outputFormatForBus:0].channelCount == 0) throw std::runtime_error("The playback device has no output channels.");

    auto* audio = &buffers;
    AVAudioFormat* format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:kEngineRate channels:2];
    AVAudioSourceNode* renderer = [[AVAudioSourceNode alloc]
        initWithFormat:format renderBlock:^OSStatus(bool* silence, const AudioTimeStamp*, AVAudioFrameCount frames,
                                                  AudioBufferList* data) {
      if (data->mNumberBuffers == 2 && data->mBuffers[0].mData && data->mBuffers[1].mData &&
          data->mBuffers[0].mDataByteSize >= frames * sizeof(float) &&
          data->mBuffers[1].mDataByteSize >= frames * sizeof(float)) {
        *silence = !audio->Render(static_cast<float*>(data->mBuffers[0].mData),
                                 static_cast<float*>(data->mBuffers[1].mData), frames);
      } else {
        for (UInt32 i = 0; i < data->mNumberBuffers; ++i) {
          auto& buffer = data->mBuffers[i];
          if (buffer.mData) std::memset(buffer.mData, 0, buffer.mDataByteSize);
        }
        *silence = YES;
      }
      return noErr;
    }];
    [player attachNode:renderer];
    [player connect:renderer to:player.mainMixerNode format:format];
  }

  void PrepareCapture(std::uint32_t source_id) {
    CATapDescription* description = source_id
      ? [[CATapDescription alloc] initStereoMixdownOfProcesses:@[@(source_id)]]
      : [[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[@(OwnAudioProcess())]];
    description.name = @"Sukut";
    description.privateTap = YES;
    description.muteBehavior = CATapMutedWhenTapped;
    CheckStatus(AudioHardwareCreateProcessTap(description, &tap),
                "Could not start system audio capture. Check Sukut’s permission in System Settings");

    CFStringRef uid = Read<CFStringRef>(tap, kAudioTapPropertyUID);
    NSString* tap_uid = CFBridgingRelease(uid);
    if (!tap_uid.length) throw std::runtime_error("Core Audio did not provide a capture identifier.");
    NSDictionary* config = @{
      @kAudioAggregateDeviceNameKey: @"Sukut Capture",
      @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
      @kAudioAggregateDeviceIsPrivateKey: @YES,
      @kAudioAggregateDeviceTapListKey: @[
        @{@kAudioSubTapUIDKey: tap_uid, @kAudioSubTapDriftCompensationKey: @YES}
      ]
    };
    CheckStatus(AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)config, &aggregate),
                "Could not open the private audio capture device");
    auto* self = this;
    CheckStatus(AudioDeviceCreateIOProcIDWithBlock(&input_proc, aggregate, nullptr,
        ^(const AudioTimeStamp*, const AudioBufferList* input, const AudioTimeStamp*,
          AudioBufferList*, const AudioTimeStamp*) {
      if (!input || input->mNumberBuffers == 0) return;
      const auto& first = input->mBuffers[0];
      if (first.mDataByteSize == 0 || !first.mData) return;
      if (input->mNumberBuffers == 1 && first.mNumberChannels == 2 && first.mData) {
        const auto* pcm = static_cast<const float*>(first.mData);
        self->buffers.Capture(pcm, pcm + 1, first.mDataByteSize / (2 * sizeof(float)), 2);
      } else if (input->mNumberBuffers == 2 && first.mNumberChannels == 1 && first.mData &&
                 input->mBuffers[1].mNumberChannels == 1 && input->mBuffers[1].mData) {
        const auto& second = input->mBuffers[1];
        self->buffers.Capture(static_cast<const float*>(first.mData), static_cast<const float*>(second.mData),
                              std::min(first.mDataByteSize, second.mDataByteSize) / sizeof(float), 1);
      } else {
        self->unsupported_capture.store(true, std::memory_order_relaxed);
      }
    }), "Could not register the system audio capture callback");
  }
};

AudioSession::AudioSession() = default;
AudioSession::~AudioSession() = default;

void AudioSession::Start(const Settings& settings) {
  if (state_) throw std::logic_error("Sukut is already on.");
  auto session = std::make_unique<State>();
  session->output = ResolveOutput(settings.output_uid);
  session->preferred_output = settings.output_uid;
  session->source = settings.source_id;
  if (session->output == kAudioObjectUnknown || !HasOutput(session->output)) {
    throw std::runtime_error("Choose an available playback device.");
  }
  if (session->source) {
    const auto ids = Objects(kAudioHardwarePropertyProcessObjectList);
    if (std::find(ids.begin(), ids.end(), session->source) == ids.end() ||
        Read<pid_t>(session->source, kAudioProcessPropertyPID) == getpid()) {
      throw std::runtime_error("Choose an app that is playing audio.");
    }
  }
  auto profile = cleanwave::AudioBuffering::ForLevel(settings.buffering == 3 ? 1 : settings.buffering);
  session->cleaner = std::make_shared<cleanwave::RealtimeCleaner>(
      settings.engine / "separator.tflite", settings.engine / "window_576_q15.bin",
      settings.engine / "window_960_q15.bin", true, std::chrono::milliseconds(profile.burst_ms), false);
  session->cpu->store(std::clamp(settings.cpu_saving, 0, 3));
  session->cleaner->SetCpuControl(session->cpu);
  if (settings.buffering == 3) {
    profile = cleanwave::AudioBuffering::ForLevel(session->cleaner->CalibrateWindows());
  }
  session->cleaner->EnableEfficiency(true);
  session->StartPlayback();
  // Start the playback graph silently first, so the HAL exposes its process
  // object for the global tap's self-exclusion.
  NSError* error = nil;
  if (![session->player startAndReturnError:&error]) {
    throw std::runtime_error(error.localizedDescription.UTF8String ?: "Could not start playback.");
  }

  // While reading the tap is disabled, its mute policy leaves original audio
  // audible. Buffers and the engine must be ready before AudioDeviceStart.
  session->PrepareCapture(settings.source_id);
  const auto format = Read<AudioStreamBasicDescription>(session->tap, kAudioTapPropertyFormat);
  if (format.mFormatID != kAudioFormatLinearPCM || !(format.mFormatFlags & kAudioFormatFlagIsFloat) ||
      format.mBitsPerChannel != 32 || format.mChannelsPerFrame != 2 ||
      format.mSampleRate < 8000 || format.mSampleRate > 384000) {
    throw std::runtime_error("The selected system audio format is unsupported.");
  }
  session->tap_rate = format.mSampleRate;
  // Playback can call Render already. Stop it while configuring its rings.
  [session->player stop];
  session->buffers.Reset(format.mSampleRate, profile);
  if (![session->player startAndReturnError:&error]) {
    throw std::runtime_error(error.localizedDescription.UTF8String ?: "Could not restart playback.");
  }
  cleanwave::PipelineOptions options;
  options.collect_diagnostics = false;
  options.direct_playback = true;
  session->pipeline = std::make_unique<cleanwave::BufferedAudioPipeline>(
      session->cleaner, std::make_shared<CaptureInput>(session->buffers, format.mSampleRate),
      std::make_shared<PlaybackOutput>(session->buffers, session->gain), options);
  state_ = std::move(session);
  try {
    SetMix(settings);
    state_->pipeline->Start();
    // A worker can fail while starting. Reading the tap would mute the original.
    const auto ready = state_->pipeline->Snapshot(false);
    if (!ready.active) throw std::runtime_error(ready.failure.empty() ? "Audio processing stopped." : ready.failure);
    CheckStatus(AudioDeviceStart(state_->aggregate, state_->input_proc),
                "Could not read system audio. Allow Sukut in Privacy & Security → Screen & System Audio Recording");
    state_->input_running = true;
    state_->started = state_->last_playback = std::chrono::steady_clock::now();
  } catch (...) {
    Stop();
    throw;
  }
}

void AudioSession::Stop() noexcept { state_.reset(); }

void AudioSession::SetMix(const Settings& settings) {
  if (!state_) return;
  const auto mix = cleanwave::ModeGains(settings.mode, settings.background_db, settings.mix);
  state_->cleaner->Configure({mix.voice_db, mix.music_db, mix.background_db, 100, 0}, true);
  state_->cpu->store(std::clamp(settings.cpu_saving, 0, 3), std::memory_order_relaxed);
  state_->gain.store(std::clamp(settings.amplification_db, 0, 20), std::memory_order_relaxed);
}

Health AudioSession::Check() const {
  if (!state_) return {};
  // First: a new output can also stop the pipeline or change the captured layout.
  if (ResolveOutput(state_->preferred_output) != state_->output) return {false, true, {}};
  const auto snapshot = state_->pipeline->Snapshot(false);
  if (!snapshot.active) return {false, false, snapshot.failure.empty() ? "Audio processing stopped." : snapshot.failure};
  if (state_->unsupported_capture.load(std::memory_order_relaxed)) return {false, false, "The system audio layout changed."};
  if (state_->source) {
    const auto ids = Objects(kAudioHardwarePropertyProcessObjectList);
    if (std::find(ids.begin(), ids.end(), state_->source) == ids.end()) return {false, false, "The selected audio app closed."};
  }
  if (!state_->player.running ||
      Read<AudioStreamBasicDescription>(state_->tap, kAudioTapPropertyFormat).mSampleRate != state_->tap_rate) {
    return {false, true, {}};
  }
  const auto now = std::chrono::steady_clock::now();
  const auto captured = state_->buffers.capture_frames.load(std::memory_order_relaxed);
  const auto played = state_->buffers.playback_frames.load(std::memory_order_relaxed);
  if (captured == 0 && now - state_->started > std::chrono::seconds(5)) {
    return {false, false, "Sukut received no audio. Check its system audio recording permission."};
  }
  if (played != state_->last_played_frames) {
    state_->last_played_frames = played;
    state_->last_playback = now;
  } else if (captured != 0 && now - state_->last_playback > std::chrono::seconds(5)) {
    return {false, false, "Filtered playback stopped. Sukut restored the original audio."};
  }
  // Without permission macOS supplies zeros. Only the first sound matters:
  // after that, silence is simply silence.
  if (state_->buffers.heard_sound.load(std::memory_order_relaxed) || !AnotherAppPlays()) {
    state_->silent_checks = 0;
  } else if (++state_->silent_checks > 4) {
    return {true, false, {}, "Sukut hears only silence. Allow it in System Settings → Privacy & Security → Screen & System Audio Recording, then start again."};
  }
  // Playback is silent until the first sound has passed the engine. The longest
  // buffers hold about half a second, so wait for 0.75 s of playback after it.
  if (state_->heard_after == 0 && state_->buffers.heard_sound.load(std::memory_order_relaxed)) {
    state_->heard_after = played + kEngineRate * 3 / 4;
  }
  return {true, false, {}, {}, state_->heard_after != 0 && played >= state_->heard_after};
}

std::vector<Device> AudioSession::Outputs() {
  std::vector<Device> outputs;
  for (const auto id : Objects(kAudioHardwarePropertyDevices)) {
    if (!HasOutput(id)) continue;
    try {
      outputs.push_back({ObjectString(id, kAudioDevicePropertyDeviceUID), ObjectString(id, kAudioObjectPropertyName)});
    } catch (const std::exception&) {
      // A device can disappear while enumerating its details.
    }
  }
  return outputs;
}

std::vector<Source> AudioSession::Sources() {
  std::vector<Source> sources;
  for (const auto id : Objects(kAudioHardwarePropertyProcessObjectList)) {
    try {
      const auto pid = Read<pid_t>(id, kAudioProcessPropertyPID);
      if (pid == getpid()) continue;
      auto* name = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
      const char* label = name.localizedName.UTF8String;
      std::string title = label ? label : ObjectString(id, kAudioProcessPropertyBundleID);
      if (title.empty()) title = "Process " + std::to_string(pid);
      sources.push_back({id, title + " (" + std::to_string(pid) + ")"});
    } catch (const std::exception&) {
      // A process can exit during enumeration.
    }
  }
  return sources;
}

}  // namespace sukut::mac

