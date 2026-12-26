// End-to-end sound test for macOS. It plays two tones from another process,
// runs the app's real AudioSession and records what reaches the output.
//
// It needs a loopback device named "BlackHole" as the default output and the
// stand-in engine, which treats sound above 3 kHz as music.
//
//   sukut_mac_capture_test <engine folder>            all checks
//   sukut_mac_capture_test <engine folder> denied     behavior without permission
//   sukut_mac_capture_test <engine folder> hold       filter until killed (used by the checks)
//   sukut_mac_capture_test <engine folder> listen     describe the current output, for testing the app itself
#import <AVFoundation/AVFoundation.h>
#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>

#include <signal.h>
#include <spawn.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <fstream>
#include <string>
#include <vector>

#include "AudioSession.h"

extern char** environ;

namespace {

using sukut::mac::AudioSession;
using sukut::mac::Settings;
constexpr double kVoice = 1000, kMusic = 6000, kOtherVoice = 1900, kOtherMusic = 8100;

int failures = 0;
void Check(bool ok, const std::string& what) {
  std::printf("%s  %s\n", ok ? "ok  " : "FAIL", what.c_str());
  std::fflush(stdout);
  failures += !ok;
}
std::string Db(double value) {
  char text[32];
  std::snprintf(text, sizeof(text), "%.1f dB", value);
  return text;
}
void Wait(double seconds) { [NSThread sleepForTimeInterval:seconds]; }

template <typename T>
bool Get(AudioObjectID id, AudioObjectPropertySelector selector, T& value,
         AudioObjectPropertyScope scope = kAudioObjectPropertyScopeGlobal) {
  AudioObjectPropertyAddress address{selector, scope, kAudioObjectPropertyElementMain};
  UInt32 size = sizeof(value);
  return AudioObjectGetPropertyData(id, &address, 0, nullptr, &size, &value) == noErr;
}

std::vector<AudioObjectID> Devices() {
  AudioObjectPropertyAddress address{kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain};
  UInt32 size = 0;
  if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, nullptr, &size) != noErr) return {};
  std::vector<AudioObjectID> ids(size / sizeof(AudioObjectID));
  AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, &size, ids.data());
  return ids;
}
std::string Name(AudioObjectID id) {
  CFStringRef name = nullptr;
  if (!Get(id, kAudioObjectPropertyName, name) || !name) return "";
  NSString* text = CFBridgingRelease(name);
  return text.UTF8String ?: "";
}

// Records the loopback device. The callback only copies into a fixed buffer.
class Listener {
 public:
  Listener() {
    for (const auto id : Devices()) if (Name(id).find("BlackHole") != std::string::npos) device_ = id;
    if (device_ == kAudioObjectUnknown) return;
    Get(device_, kAudioDevicePropertyNominalSampleRate, rate);
    samples_.resize(static_cast<std::size_t>(rate * 20));
    auto* self = this;
    if (AudioDeviceCreateIOProcIDWithBlock(&proc_, device_, nullptr,
          ^(const AudioTimeStamp*, const AudioBufferList* input, const AudioTimeStamp*, AudioBufferList*, const AudioTimeStamp*) {
            if (!input || !input->mNumberBuffers || !self->recording_.load(std::memory_order_acquire)) return;
            const auto& buffer = input->mBuffers[0];
            const auto channels = std::max<UInt32>(buffer.mNumberChannels, 1);
            const auto* pcm = static_cast<const float*>(buffer.mData);
            const std::size_t frames = buffer.mDataByteSize / sizeof(float) / channels;
            std::size_t at = self->used_.load(std::memory_order_relaxed);
            for (std::size_t i = 0; pcm && i < frames && at < self->samples_.size(); ++i) self->samples_[at++] = pcm[i * channels];
            self->used_.store(at, std::memory_order_release);
          }) != noErr) return;
    ready = AudioDeviceStart(device_, proc_) == noErr;
  }
  ~Listener() {
    if (proc_) { AudioDeviceStop(device_, proc_); AudioDeviceDestroyIOProcID(device_, proc_); }
  }
  void Begin() { used_.store(0); recording_.store(true, std::memory_order_release); }
  std::vector<float> End() {
    recording_.store(false, std::memory_order_release);
    Wait(.03);
    return {samples_.begin(), samples_.begin() + static_cast<std::ptrdiff_t>(used_.load(std::memory_order_acquire))};
  }
  std::vector<float> Record(double seconds) { Begin(); Wait(seconds); return End(); }

  double rate = 48000;
  bool ready = false;

 private:
  AudioDeviceID device_ = kAudioObjectUnknown;
  AudioDeviceIOProcID proc_ = nullptr;
  std::vector<float> samples_;
  std::atomic<std::size_t> used_{0};
  std::atomic<bool> recording_{false};
};

double Level(const std::vector<float>& pcm, double rate, double hz, std::size_t from = 0, std::size_t frames = 0) {
  if (!frames) frames = pcm.size() - std::min(from, pcm.size());
  if (frames < 64 || from + frames > pcm.size()) return -200;
  double re = 0, im = 0;
  for (std::size_t i = 0; i < frames; ++i) {
    const double value = pcm[from + i] * (.5 - .5 * std::cos(2 * M_PI * i / frames));
    re += value * std::cos(2 * M_PI * hz * i / rate);
    im += value * std::sin(2 * M_PI * hz * i / rate);
  }
  return 20 * std::log10(std::max(1e-9, 4 * std::hypot(re, im) / frames));
}

// Number of 10 ms pieces that are far quieter than the recording's middle level.
int Gaps(const std::vector<float>& pcm, double rate) {
  const auto step = static_cast<std::size_t>(rate / 100);
  std::vector<double> levels;
  for (std::size_t at = 0; at + step <= pcm.size(); at += step) {
    double sum = 0;
    for (std::size_t i = 0; i < step; ++i) sum += pcm[at + i] * pcm[at + i];
    levels.push_back(std::sqrt(sum / step));
  }
  if (levels.empty()) return -1;
  auto sorted = levels;
  std::nth_element(sorted.begin(), sorted.begin() + static_cast<std::ptrdiff_t>(sorted.size() / 2), sorted.end());
  const double middle = sorted[sorted.size() / 2];
  return static_cast<int>(std::count_if(levels.begin(), levels.end(), [&](double x) { return x < middle * .35; }));
}

std::string WriteTones(const char* name, double low, double high) {
  const std::string path = std::string(NSTemporaryDirectory().UTF8String ?: "/tmp/") + name;
  constexpr int kRate = 48000, kSeconds = 150;
  std::vector<std::int16_t> pcm(static_cast<std::size_t>(kRate) * kSeconds * 2);
  for (std::size_t i = 0; i < pcm.size() / 2; ++i) {
    const double t = static_cast<double>(i) / kRate;
    pcm[2 * i] = pcm[2 * i + 1] = static_cast<std::int16_t>(4000 * std::sin(2 * M_PI * low * t) + 4000 * std::sin(2 * M_PI * high * t));
  }
  const auto bytes = static_cast<std::uint32_t>(pcm.size() * 2);
  std::ofstream out(path, std::ios::binary);
  const auto u32 = [&](std::uint32_t v) { out.write(reinterpret_cast<const char*>(&v), 4); };
  const auto u16 = [&](std::uint16_t v) { out.write(reinterpret_cast<const char*>(&v), 2); };
  out << "RIFF"; u32(36 + bytes); out << "WAVEfmt "; u32(16); u16(1); u16(2); u32(kRate); u32(kRate * 4); u16(4); u16(16);
  out << "data"; u32(bytes);
  out.write(reinterpret_cast<const char*>(pcm.data()), bytes);
  return path;
}

pid_t Launch(const std::vector<std::string>& command) {
  std::vector<char*> argv;
  for (const auto& part : command) argv.push_back(const_cast<char*>(part.c_str()));
  argv.push_back(nullptr);
  pid_t pid = 0;
  return posix_spawn(&pid, argv[0], nullptr, nullptr, argv.data(), environ) == 0 ? pid : 0;
}
void Finish(pid_t& pid, int signal = SIGTERM) {
  if (pid > 0) { kill(pid, signal); waitpid(pid, nullptr, 0); }
  pid = 0;
}

struct Heard { double voice, music; int gaps; };
Heard Hear(Listener& listener, double seconds) {
  const auto pcm = listener.Record(seconds);
  return {Level(pcm, listener.rate, kVoice), Level(pcm, listener.rate, kMusic), Gaps(pcm, listener.rate)};
}

std::uint32_t AudioProcess(pid_t pid) {
  AudioObjectPropertyAddress address{kAudioHardwarePropertyTranslatePIDToProcessObject, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain};
  AudioObjectID id = kAudioObjectUnknown;
  UInt32 size = sizeof(id);
  AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof(pid), &pid, &size, &id);
  return id;
}

// Milliseconds until the music tone is back, or -1.
double ReturnTime(const std::vector<float>& pcm, double rate) {
  const auto step = static_cast<std::size_t>(rate / 100);
  for (std::size_t at = 0; at + 2 * step <= pcm.size(); at += step)
    if (Level(pcm, rate, kMusic, at, 2 * step) > -35) return at / rate * 1000;
  return -1;
}

int RunAll(const std::string& self, const std::string& engine) {
  Listener listener;
  if (!listener.ready) { std::puts("No loopback device named BlackHole."); return 77; }
  const auto tones = WriteTones("sukut-tones.wav", kVoice, kMusic);
  const auto others = WriteTones("sukut-others.wav", kOtherVoice, kOtherMusic);
  pid_t player = Launch({"/usr/bin/afplay", tones});
  Wait(1.5);
  const auto before = Hear(listener, 1.5);
  std::printf("before: voice %s, music %s, gaps %d, %.0f Hz\n", Db(before.voice).c_str(), Db(before.music).c_str(), before.gaps, listener.rate);
  if (before.voice < -60) { std::puts("The loopback recording is silent. Check the microphone permission."); Finish(player); return 77; }
  Check(before.voice > -40 && before.music > -40, "both tones play before Sukut starts");

  Settings settings;
  settings.engine = engine;
  settings.mode = 1;
  settings.buffering = 1;
  AudioSession session;
  try {
    session.Start(settings);
  } catch (const std::exception& error) {
    Check(false, std::string("start: ") + error.what());
    Finish(player);
    return 1;
  }
  Wait(1.5);
  rusage used{};
  getrusage(RUSAGE_SELF, &used);
  const double cpu = used.ru_utime.tv_sec + used.ru_stime.tv_sec + (used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1e6;
  auto on = Hear(listener, 6);
  getrusage(RUSAGE_SELF, &used);
  std::printf("on: voice %s, music %s, gaps %d, processor %.1f%% of one core\n", Db(on.voice).c_str(), Db(on.music).c_str(), on.gaps,
              (used.ru_utime.tv_sec + used.ru_stime.tv_sec + (used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1e6 - cpu) / 6 * 100);
  Check(on.music < before.music - 40, "music removed, and the original is not audible");
  Check(on.voice > before.voice - 3 && on.voice < before.voice + 6, "voice kept once, at a normal level");
  Check(on.gaps == 0, "no gaps in 6 seconds");
  auto health = session.Check();
  Check(health.active && health.failure.empty() && health.warning.empty(), "health is good " + health.failure + health.warning);

  settings.mode = 2;
  settings.mix = {true, 0, 0, 0};
  session.SetMix(settings);
  Wait(.6);
  Check(Hear(listener, 1).music > before.music - 6, "Custom Mix can keep music, without a restart");
  settings.mode = 3;
  session.SetMix(settings);
  Wait(.6);
  Check(Hear(listener, 1).music < before.music - 40, "Strict removes it again");

  listener.Begin();
  session.Stop();
  Wait(1.5);
  const auto after = listener.End();
  const double back = ReturnTime(after, listener.rate);
  std::printf("original back after %.0f ms\n", back);
  Check(back >= 0 && back < 700, "original sound returns after Stop");
  Check(Hear(listener, 1).music > before.music - 3, "original sound stays normal");

  settings.mode = 1;
  settings.mix = {};
  for (const int profile : {0, 4, 2, 3}) {
    settings.buffering = profile;
    try {
      session.Start(settings);
      Wait(1.5);
      const auto now = Hear(listener, 1.5);
      const auto state = session.Check();
      Check(now.music < before.music - 40 && now.voice > before.voice - 3 && now.gaps == 0 && state.active,
            "buffering profile " + std::to_string(profile) + ", gaps " + std::to_string(now.gaps) + " " + state.failure);
    } catch (const std::exception& error) {
      Check(false, "restart: " + std::string(error.what()));
    }
    session.Stop();
    Wait(.2);
  }

  pid_t second = Launch({"/usr/bin/afplay", others});
  Wait(1.2);
  settings.buffering = 1;
  settings.source_id = AudioProcess(player);
  try {
    session.Start(settings);
    Wait(1.5);
    const auto pcm = listener.Record(1.5);
    Check(Level(pcm, listener.rate, kMusic) < before.music - 40 && Level(pcm, listener.rate, kVoice) > before.voice - 3, "one chosen app is filtered");
    Check(Level(pcm, listener.rate, kOtherMusic) > -40 && Level(pcm, listener.rate, kOtherVoice) > -40, "other apps are left alone");
    Finish(player);
    Wait(1);
    Check(!session.Check().failure.empty(), "closing the chosen app is noticed: " + session.Check().failure);
  } catch (const std::exception& error) {
    Check(false, std::string("one app: ") + error.what());
  }
  session.Stop();
  Finish(second);

  player = Launch({"/usr/bin/afplay", tones});
  Wait(1);
  pid_t child = Launch({self, engine, "hold"});
  Wait(4);
  Check(Hear(listener, 1).music < before.music - 40, "a second Sukut process filters");
  listener.Begin();
  Finish(child, SIGKILL);
  Wait(2);
  const double recovered = ReturnTime(listener.End(), listener.rate);
  std::printf("original back %.0f ms after a forced quit\n", recovered);
  Check(recovered >= 0 && recovered < 1500, "original sound returns after a forced quit");
  const auto left = Devices();
  Check(std::none_of(left.begin(), left.end(), [](AudioObjectID id) { return Name(id).find("Sukut") != std::string::npos; }), "no Sukut device is left behind");

  settings.source_id = 0;
  AudioDeviceID original = kAudioObjectUnknown, other = kAudioObjectUnknown;
  Get(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, original);
  AudioObjectPropertyAddress address{kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
  const auto use = [&](AudioDeviceID id) { AudioObjectSetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, sizeof(id), &id); };
  for (const auto& output : AudioSession::Outputs()) {  // macOS refuses some devices as the default
    for (const auto id : Devices()) {
      if (other != kAudioObjectUnknown || id == original || Name(id) != output.name) continue;
      AudioDeviceID now = kAudioObjectUnknown;
      use(id);
      Wait(.7);
      Get(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, now);
      if (now == id) other = id;
      use(original);
      Wait(.7);
    }
  }
  if (other == kAudioObjectUnknown) {
    std::puts("skip  changing the output device: this computer has only one");
  } else {
    try {
      session.Start(settings);
      Wait(1);
      use(other);
      Wait(1);
      AudioDeviceID now = kAudioObjectUnknown;
      Get(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, now);
      const auto health = session.Check();
      std::printf("default output is now %s; active %d, changed %d, failure: %s\n", Name(now).c_str(), health.active, health.output_changed, health.failure.c_str());
      if (now != other) std::puts("skip  a new default output: macOS did not switch");
      else Check(health.output_changed, "a new default output is noticed (" + Name(other) + ")");
      session.Stop();
      use(original);
      Wait(1);
      session.Start(settings);
      Wait(1.5);
      Check(Hear(listener, 1).music < before.music - 40, "filtering works again on the first output");
    } catch (const std::exception& error) {
      Check(false, std::string("output change: ") + error.what());
    }
    session.Stop();
  }
  Finish(player);

  try {
    session.Start(settings);
    Wait(1);
    Check(session.Check().active, "starting before anything plays works");
    player = Launch({"/usr/bin/afplay", tones});
    Wait(1.5);
    const auto now = Hear(listener, 1.5);
    Check(now.music < before.music - 40 && now.voice > before.voice - 3, "sound that starts later is filtered");
  } catch (const std::exception& error) {
    Check(false, std::string("start in silence: ") + error.what());
  }
  session.Stop();
  Finish(player);
  std::printf("%d failed\n", failures);
  return failures != 0;
}

// macOS gives silence instead of an error when the permission is missing.
int RunDenied(const std::string& engine) {
  const auto tones = WriteTones("sukut-tones.wav", kVoice, kMusic);
  pid_t player = Launch({"/usr/bin/afplay", tones});
  Wait(1);
  Settings settings;
  settings.engine = engine;
  settings.buffering = 1;
  AudioSession session;
  std::string said;
  try {
    session.Start(settings);
    for (int i = 0; i < 9 && said.empty(); ++i) {
      Wait(1);
      const auto state = session.Check();
      said = state.failure + state.warning;
    }
  } catch (const std::exception& error) {
    said = error.what();
  }
  Listener listener;
  if (listener.ready) {
    const auto now = Hear(listener, 1);
    std::printf("without permission: voice %s, music %s\n", Db(now.voice).c_str(), Db(now.music).c_str());
  }
  session.Stop();
  Finish(player);
  std::printf("without permission Sukut says: %s\n", said.empty() ? "(nothing)" : said.c_str());
  return said.empty();
}

}  // namespace

int main(int argc, char** argv) {
  @autoreleasepool {
    if (argc < 2) return 2;
    const std::string engine = argv[1], mode = argc > 2 ? argv[2] : "";
    if (mode == "denied") return RunDenied(engine);
    if (mode == "listen") {
      Listener listener;
      if (!listener.ready) return 77;
      const auto heard = Hear(listener, 2);
      std::printf("voice %.1f music %.1f gaps %d\n", heard.voice, heard.music, heard.gaps);
      return 0;
    }
    if (mode == "hold") {
      Settings settings;
      settings.engine = engine;
      settings.buffering = 1;
      AudioSession session;
      session.Start(settings);
      Wait(60);
      return 0;
    }
    return RunAll([NSProcessInfo.processInfo.arguments.firstObject UTF8String], engine);
  }
}
