#import "VideoFilter.h"
#import <MediaToolbox/MediaToolbox.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include "SukutFilter.h"
#include "audio/SukutGain.h"

#pragma clang diagnostic ignored "-Wdeprecated-declarations"  // the older calls also work on macOS 14.2

NSErrorDomain const SukutVideoErrorDomain = @"SukutVideo";

namespace {

constexpr int kRate = 48000;
constexpr int64_t kRing = 1 << 21;         // 43 seconds of filtered sound
constexpr int64_t kAhead = 8 * kRate;      // filtered before it is needed
constexpr int64_t kWarm = kRate / 2;       // the engine hears this much before the first sound that is used
constexpr int64_t kEarly = kRate / 10;     // kept before the wanted place, because the player rounds times
constexpr int kReach = 16;                 // samples on each side for sample rate conversion
constexpr int kPhases = 256;

struct Problem { SukutVideoError code; std::string text; };

NSError* Report(SukutVideoError code, const std::string& text) {
  return [NSError errorWithDomain:SukutVideoErrorDomain code:code
                         userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithUTF8String:text.c_str()] ?: @""}];
}

int64_t Frames(CMTime time) { return CMTIME_IS_NUMERIC(time) ? std::llround(CMTimeGetSeconds(time) * kRate) : 0; }

// Filtered sound between the worker, which writes, and the player's sound thread, which reads. No locks.
struct Sound {
  std::vector<int16_t> ring = std::vector<int16_t>(kRing * 2);
  std::atomic<int64_t> begin{0}, end{0};   // frames that can be read
  std::atomic<int64_t> wanted{0};          // the place the player last asked for
  std::atomic<bool> on{true}, finished{false}, failed{false}, prepared{false};
  std::atomic<uint64_t> asked{0}, missed{0};
  void (^ready)(void) = nil;               // called when the player has accepted the filter
  void (^heard)(const float*, int, double, double) = nil;

  double rate = kRate;                     // the player's format, set before it asks for sound
  bool usable = true, quiet = true;
  std::vector<float> left, right, table;

  void Prepare(double player_rate, int most) {
    rate = player_rate;
    left.assign(static_cast<size_t>(most), 0);
    right = left;
    const double cut = std::min(1.0, rate / kRate) * (rate == kRate ? 1.0 : 0.94);
    table.assign((kPhases + 1) * kReach * 2, 0);
    for (int p = 0; p <= kPhases; ++p) {
      double sum = 0;
      float* row = &table[static_cast<size_t>(p) * kReach * 2];
      for (int i = 0; i < kReach * 2; ++i) {
        const double x = i - (kReach - 1) - static_cast<double>(p) / kPhases, w = x / kReach;
        const double window = std::abs(w) < 1 ? std::pow(std::cos(M_PI * w / 2), 2) : 0;
        const double value = (x == 0 ? cut : std::sin(M_PI * cut * x) / (M_PI * x)) * window;
        row[i] = static_cast<float>(value);
        sum += value;
      }
      for (int i = 0; i < kReach * 2; ++i) row[i] = static_cast<float>(row[i] / sum / 32768);
    }
  }

  // Fills left and right from `place`, in frames at 48 kHz. False when part of it is not ready.
  bool Read(double place, int count) {
    const double step = kRate / rate;
    const auto first = static_cast<int64_t>(std::floor(place)) - kReach + 1;
    const auto last = static_cast<int64_t>(std::floor(place + step * (count - 1))) + kReach;
    const bool done = finished.load(std::memory_order_acquire);
    const int64_t e = end.load(std::memory_order_acquire), b = begin.load(std::memory_order_acquire);
    const int64_t lowest = std::max<int64_t>(first, 0);
    if (lowest < b || (last >= e && !done)) return false;
    const auto at = [&](int64_t frame, int channel) -> float {
      return frame < 0 || frame >= e ? 0 : ring[static_cast<size_t>((frame & (kRing - 1)) * 2 + channel)];
    };
    const bool aligned = rate == kRate && std::abs(place - std::round(place)) < 1e-2;
    for (int i = 0; i < count; ++i) {
      if (aligned) {
        const int64_t frame = std::llround(place) + i;
        left[i] = at(frame, 0) / 32768;
        right[i] = at(frame, 1) / 32768;
        continue;
      }
      const double x = place + step * i, whole = std::floor(x), phase = (x - whole) * kPhases;
      const int p = std::min(static_cast<int>(phase), kPhases - 1);
      const float mix = static_cast<float>(phase - p), *row = &table[static_cast<size_t>(p) * kReach * 2], *next = row + kReach * 2;
      float l = 0, r = 0;
      for (int k = 0; k < kReach * 2; ++k) {
        const float weight = row[k] + (next[k] - row[k]) * mix;
        const int64_t frame = static_cast<int64_t>(whole) - kReach + 1 + k;
        l += at(frame, 0) * weight;
        r += at(frame, 1) * weight;
      }
      left[i] = l;
      right[i] = r;
    }
    std::atomic_thread_fence(std::memory_order_acquire);
    return begin.load(std::memory_order_relaxed) <= lowest;  // not replaced meanwhile
  }

  void Render(AudioBufferList* data, int count, CMTime start) {
    const bool timed = CMTIME_IS_NUMERIC(start) && usable && count <= static_cast<int>(left.size());
    const double seconds = timed ? CMTimeGetSeconds(start) : -1;
    // Compressed sound can begin slightly before the video does.
    if (timed) wanted.store(std::max<int64_t>(0, static_cast<int64_t>(seconds * kRate)), std::memory_order_relaxed);
    asked.fetch_add(1, std::memory_order_relaxed);
    if (on.load(std::memory_order_relaxed)) {
      const bool good = timed && count > 0 && !failed.load(std::memory_order_relaxed) && Read(seconds * kRate, count);
      if (!good && count > 0) missed.fetch_add(1, std::memory_order_relaxed);
      const int ramp = good && quiet ? std::min(count, 240) : 0;  // no click after silence
      for (int i = 0; i < ramp; ++i) { left[i] *= static_cast<float>(i) / ramp; right[i] *= static_cast<float>(i) / ramp; }
      quiet = !good;
      int total = 0;
      for (UInt32 b = 0; b < data->mNumberBuffers; ++b) total += static_cast<int>(data->mBuffers[b].mNumberChannels);
      for (UInt32 b = 0, channel = 0; b < data->mNumberBuffers; ++b) {
        AudioBuffer& buffer = data->mBuffers[b];
        if (!buffer.mData) continue;
        std::memset(buffer.mData, 0, buffer.mDataByteSize);
        const int each = static_cast<int>(buffer.mNumberChannels);
        const int fits = each ? std::min(count, static_cast<int>(buffer.mDataByteSize / sizeof(float)) / each) : 0;
        for (int c = 0; c < each; ++c, ++channel) {
          if (!good) continue;
          float* out = static_cast<float*>(buffer.mData) + c;
          // Surround files list their front channels in different orders, so all three get the same sound.
          if (total == 2) for (int i = 0; i < fits; ++i) out[i * each] = channel ? right[i] : left[i];
          else if (channel < 3) for (int i = 0; i < fits; ++i) out[i * each] = (left[i] + right[i]) * (total == 1 ? 0.5f : 0.3f);
        }
      }
    }
    if (heard && data->mNumberBuffers && data->mBuffers[0].mNumberChannels == 1)
      heard(static_cast<const float*>(data->mBuffers[0].mData), count, rate, seconds);
  }
};

using Shared = std::shared_ptr<Sound>;
Sound& From(MTAudioProcessingTapRef tap) { return **static_cast<Shared*>(MTAudioProcessingTapGetStorage(tap)); }
void TapInit(MTAudioProcessingTapRef, void* client, void** storage) { *storage = client; }
void TapFinalize(MTAudioProcessingTapRef tap) { delete static_cast<Shared*>(MTAudioProcessingTapGetStorage(tap)); }
void TapPrepare(MTAudioProcessingTapRef tap, CMItemCount most, const AudioStreamBasicDescription* format) {
  Sound& sound = From(tap);
  sound.usable = format->mFormatID == kAudioFormatLinearPCM && (format->mFormatFlags & kAudioFormatFlagIsFloat) && format->mBitsPerChannel == 32 && format->mSampleRate > 0;
  if (sound.usable) sound.Prepare(format->mSampleRate, static_cast<int>(std::max<CMItemCount>(most, 8192)));
  if (!sound.prepared.exchange(true) && sound.ready) dispatch_async(dispatch_get_main_queue(), sound.ready);
}
void TapUnprepare(MTAudioProcessingTapRef) {}
void TapProcess(MTAudioProcessingTapRef tap, CMItemCount frames, MTAudioProcessingTapFlags, AudioBufferList* data, CMItemCount* got, MTAudioProcessingTapFlags* flags) {
  CMTimeRange range = kCMTimeRangeInvalid;
  if (MTAudioProcessingTapGetSourceAudio(tap, frames, data, flags, &range, got) != noErr) {
    for (UInt32 b = 0; b < data->mNumberBuffers; ++b) if (data->mBuffers[b].mData) std::memset(data->mBuffers[b].mData, 0, data->mBuffers[b].mDataByteSize);
    return;
  }
  From(tap).Render(data, static_cast<int>(*got), range.start);
}

// Reads one sound track from any place and filters it. Used from one queue at a time.
class Decoder {
 public:
  Decoder(AVAsset* asset, AVAssetTrack* track, int64_t length, const char* folder) : asset_(asset), track_(track), length_(length) {
    char reason[256];
    filter_ = sukut_filter_create(folder, reason, sizeof reason);
    if (!filter_) throw Problem{SukutVideoErrorEngine, reason};
  }
  ~Decoder() { [reader_ cancelReading]; sukut_filter_destroy(filter_); }
  Decoder(const Decoder&) = delete;
  Decoder& operator=(const Decoder&) = delete;

  void SetMix(int voice, int music, int background, int boost) { sukut_filter_set_mix(filter_, voice, music, background); boost_ = boost; }
  double Work() const { return work_; }

  void Start(int64_t frame) {
    place_ = std::max<int64_t>(0, frame - kWarm);
    skip_ = frame - place_;
    silence_ = 0;
    pending_.clear();
    again_ = -1;
    ended_ = false;
    gain_ = std::pow(10.0f, static_cast<float>(boost_) / 20.0f);  // loud from the first sound on
    sukut_filter_reset(filter_);
    Open();
  }

  // Reads the file from place_ on.
  void Open() {
    [reader_ cancelReading];
    first_ = true;
    NSError* error = nil;
    reader_ = [[AVAssetReader alloc] initWithAsset:asset_ error:&error];
    if (!reader_) throw Problem{SukutVideoErrorUnreadable, Say(error)};
    NSDictionary* settings = @{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(kRate), AVNumberOfChannelsKey: @2, AVLinearPCMBitDepthKey: @16,
                               AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO};
    // A slow-motion video arrives as an edited composition. Only the mix output reads its stretched parts.
    if ([asset_ isKindOfClass:AVComposition.class]) output_ = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:@[track_] audioSettings:settings];
    else output_ = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track_ outputSettings:settings];
    output_.alwaysCopiesSampleData = NO;
    if (![reader_ canAddOutput:output_]) throw Problem{SukutVideoErrorUnreadable, "this sound cannot be decoded"};
    [reader_ addOutput:output_];
    if (place_ >= length_) { ended_ = true; return; }
    reader_.timeRange = CMTimeRangeMake(CMTimeMake(place_, kRate), kCMTimePositiveInfinity);
    if (![reader_ startReading]) throw Problem{SukutVideoErrorUnreadable, Say(reader_.error)};
  }

  // Adds about 0.2 seconds of filtered sound to `out`. False when nothing is left.
  bool Next(std::vector<int16_t>& out) {
    if (ended_) return false;
    input_.clear();
    bool more = true;
    while (input_.size() < 9600 * 2) {
      if (silence_ > 0) {
        const int64_t n = std::min<int64_t>(silence_, 9600);
        input_.resize(input_.size() + static_cast<size_t>(n) * 2, 0);
        silence_ -= n;
      } else if (!pending_.empty()) {
        input_.insert(input_.end(), pending_.begin(), pending_.end());
        pending_.clear();
      } else if (!(more = Pull())) {
        break;
      }
    }
    const int frames = static_cast<int>(input_.size() / 2);
    ended_ = !more;
    made_.resize(static_cast<size_t>(sukut_filter_room(frames) + sukut_filter_room(0)) * 2);
    const int room = static_cast<int>(made_.size() / 2);
    const auto start = std::chrono::steady_clock::now();
    int got = frames ? sukut_filter_process(filter_, input_.data(), frames, made_.data(), room) : 0;
    if (got >= 0 && ended_) {
      const int rest = sukut_filter_finish(filter_, made_.data() + got * 2, room - got);
      got = rest < 0 ? rest : got + rest;
    }
    if (got < 0) throw Problem{SukutVideoErrorEngine, "the engine stopped"};
    if (frames >= 4800) {
      const double work = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / (frames / 960.0);
      work_ = work_ == 0 ? work : work_ * 0.9 + work * 0.1;
      // A slow device reuses some decisions instead of falling behind.
      const int wanted = work_ > 16 ? 3 : work_ > 13 ? 2 : work_ > 10 ? 1 : work_ < 7 ? 0 : saving_;
      if (wanted != saving_) sukut_filter_set_cpu_saving(filter_, saving_ = wanted);
    }
    if (boost_ > 0) Louder(got);
    const int drop = static_cast<int>(std::min<int64_t>(skip_, got));
    skip_ -= drop;
    out.insert(out.end(), made_.begin() + drop * 2, made_.begin() + got * 2);
    return !ended_;
  }

 private:
  // The gain and peak limiter of live filtering, in its 20 ms steps.
  void Louder(int frames) {
    louder_.resize(960 * 2);
    for (int at = 0; at < frames; at += 960) {
      const size_t count = static_cast<size_t>(std::min(960, frames - at)) * 2;
      int16_t* part = made_.data() + at * 2;
      cleanwave::ApplySukutGain({part, count}, {louder_.data(), count}, boost_, gain_);
      for (size_t i = 0; i < count; ++i) part[i] = static_cast<int16_t>(std::lround(std::clamp(louder_[i] * 32768.0f, -32768.0f, 32767.0f)));
    }
  }
  static std::string Say(NSError* error) { return error.localizedDescription.UTF8String ?: "this file cannot be read"; }

  // Takes the next decoded piece and lines it up with the video's own clock.
  bool Pull() {
    @autoreleasepool {
      CMSampleBufferRef sample = [output_ copyNextSampleBuffer];
      if (!sample) {
        if (reader_.status != AVAssetReaderStatusFailed) return false;
        // iOS stops a reader when it suspends the app. Go on from the same place, but not twice without new sound.
        const bool stopped = [reader_.error.domain isEqual:AVFoundationErrorDomain] && reader_.error.code == -11847;  // AVErrorOperationInterrupted, only declared for iOS
        if (!stopped || again_ == place_) throw Problem{SukutVideoErrorUnreadable, Say(reader_.error)};
        again_ = place_;
        Open();
        return !ended_;
      }
      CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
      const size_t bytes = block ? CMBlockBufferGetDataLength(block) / 4 * 4 : 0;
      pending_.resize(bytes / 2);
      if (bytes) CMBlockBufferCopyDataBytes(block, 0, bytes, pending_.data());
      const CMTime time = CMSampleBufferGetPresentationTimeStamp(sample);
      if (CMTIME_IS_NUMERIC(time) && bytes) {
        const int64_t shift = Frames(time) - place_;
        if (first_ || std::llabs(shift) > kRate / 30) {
          if (shift > 0) silence_ = std::min(shift, std::max<int64_t>(0, length_ - place_));
          else pending_.erase(pending_.begin(), pending_.begin() + static_cast<ptrdiff_t>(std::min<int64_t>(-shift * 2, static_cast<int64_t>(pending_.size()))));
          place_ += silence_;
        }
        first_ = false;
      }
      place_ += static_cast<int64_t>(pending_.size() / 2);
      CFRelease(sample);
      return true;
    }
  }

  AVAsset* asset_;
  AVAssetTrack* track_;
  AVAssetReader* reader_ = nil;
  AVAssetReaderOutput* output_ = nil;
  SukutFilter* filter_ = nullptr;
  std::vector<int16_t> input_, pending_, made_;
  std::vector<float> louder_;
  int boost_ = 0;
  float gain_ = 1;
  int64_t length_, place_ = 0, skip_ = 0, silence_ = 0;  // place_: the next frame expected from the file
  int64_t again_ = -1;  // where reading last went on after a stop
  double work_ = 0;
  int saving_ = 0;
  bool first_ = true, ended_ = false;
};

struct Levels { int voice = 0, music = -100, background = 0, boost = 0; };

// Keeps filtered sound ready ahead of the player. Runs on its own queue.
struct Feeder {
  Shared sound;
  std::unique_ptr<Decoder> decoder;
  Levels levels;
  bool remix = false, started = false;
  int64_t stale = 0;  // sound before this place still has the previous mode
  std::vector<int16_t> made;
  std::atomic<double> work{0};
  void (^first)(void) = nil;  // called once, when playing can start
  Problem problem{SukutVideoErrorEngine, ""};

  void Restart(int64_t place) {
    sound->begin.store(INT64_MAX);
    decoder->Start(place);
    sound->finished.store(false);
    sound->end.store(place);
    sound->begin.store(place);
    started = true;
    stale = 0;
  }
  void Add() {
    made.clear();
    const bool more = decoder->Next(made);
    const auto count = static_cast<int64_t>(made.size() / 2);
    const int64_t e = sound->end.load(), oldest = e + count - kRing + kRate;
    if (sound->begin.load() < oldest) { sound->begin.store(oldest); std::atomic_thread_fence(std::memory_order_seq_cst); }
    for (int64_t i = 0; i < count; ++i) {
      const auto slot = static_cast<size_t>(((e + i) & (kRing - 1)) * 2);
      sound->ring[slot] = made[static_cast<size_t>(i) * 2];
      sound->ring[slot + 1] = made[static_cast<size_t>(i) * 2 + 1];
    }
    sound->end.store(e + count, std::memory_order_release);
    if (!more) sound->finished.store(true, std::memory_order_release);
    work.store(decoder->Work());
  }
  void Tick() {
    if (sound->failed.load()) {  // also when the engine couldn't be made at all
      if (first) first();
      first = nil;
      return;
    }
    try {
      for (int turn = 0; turn < 5; ++turn) {
        const int64_t now = sound->wanted.load();
        const int64_t b = sound->begin.load(), e = sound->end.load();
        if (remix) {
          decoder->SetMix(levels.voice, levels.music, levels.background, levels.boost);
          remix = false;
          const int64_t from = now + kRate;  // the sound just ahead stays, so there is no gap
          if (started && from < e && now >= b) {
            decoder->Start(from);
            sound->finished.store(false);
            sound->end.store(from);
            sound->begin.store(std::max(b, now - kEarly));
            stale = from;
          } else {
            Restart(std::max<int64_t>(0, now - kEarly));
          }
          continue;
        }
        if (stale && now - kRate > stale) { sound->begin.store(std::max(b, stale)); stale = 0; }
        const bool done = sound->finished.load();
        if (!started || now < b || (!done && now > e + kRate / 2)) { Restart(std::max<int64_t>(0, now - kEarly)); continue; }
        if (done || e - now >= kAhead) break;
        Add();
      }
    } catch (const Problem& found) {
      problem = found;
      sound->failed.store(true);
    }
    if (first && (sound->failed.load() || sound->finished.load() || sound->end.load() - sound->wanted.load() >= kRate)) {
      first();
      first = nil;
    }
  }
};

AVAssetTrack* ChooseSound(NSArray<AVAssetTrack*>* tracks) {
  AVAssetTrack* best = nil;
  int score = -1;
  for (AVAssetTrack* track in tracks) {  // newer iPhones add a second, spatial track
    CMFormatDescriptionRef format = (__bridge CMFormatDescriptionRef)track.formatDescriptions.firstObject;
    const AudioStreamBasicDescription* about = format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : nullptr;
    const int points = (about && about->mChannelsPerFrame <= 2 ? 2 : 0) + (track.enabled ? 1 : 0);
    if (points > score) { score = points; best = track; }
  }
  return best;
}

// Whether a track has anything between two places.
bool Covers(AVAssetTrack* track, int64_t from, int64_t until) {
  for (AVAssetTrackSegment* piece in track.segments) {
    const CMTimeRange range = piece.timeMapping.target;
    if (!piece.empty && Frames(range.start) < until - kRate / 20 && Frames(CMTimeRangeGetEnd(range)) > from + kRate / 20) return true;
  }
  return false;
}

// The picture that players show.
AVAssetTrack* ChoosePicture(AVAsset* asset) {
  NSArray<AVAssetTrack*>* videos = [asset tracksWithMediaType:AVMediaTypeVideo];
  for (AVAssetTrack* video in videos) if (video.enabled) return video;
  return videos.firstObject;
}

// Whether the picture between two places can be copied as it is. A piece that begins between two
// complete pictures would bring the earlier ones along, unseen but still in the file.
bool CutsCleanly(AVAssetTrack* video, int64_t from, int64_t until) {
  if (!video.canProvideSampleCursors) return false;
  for (AVAssetTrackSegment* piece in video.segments) {
    const CMTimeMapping map = piece.timeMapping;
    if (piece.empty || Frames(CMTimeRangeGetEnd(map.target)) <= from || Frames(map.target.start) >= until) continue;
    const CMTime begin = CMTimeMaximum(CMTimeMake(from, kRate), map.target.start);
    AVSampleCursor* cursor = [video makeSampleCursorWithPresentationTimeStamp:CMTimeMapTimeFromRangeToRange(begin, map.target, map.source)];
    if (!cursor || !cursor.currentSampleSyncInfo.sampleIsFullSync) return false;
  }
  return true;
}

// The same picture with one other sound track, or none.
AVMutableComposition* PictureOf(AVAsset* asset) {
  if ([asset isKindOfClass:AVComposition.class]) {
    AVMutableComposition* copy = [asset mutableCopy];
    for (AVCompositionTrack* track in [copy tracksWithMediaType:AVMediaTypeAudio]) [copy removeTrack:track];
    return copy;
  }
  AVMutableComposition* result = [AVMutableComposition composition];
  AVAssetTrack* video = ChoosePicture(asset);
  if (!video) return result;
  AVMutableCompositionTrack* track = [result addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
  if (![track insertTimeRange:video.timeRange ofTrack:video atTime:video.timeRange.start error:nil]) return nil;
  track.preferredTransform = video.preferredTransform;
  return result;
}

bool AddSound(AVMutableComposition* composition, AVAssetTrack* sound) {
  AVMutableCompositionTrack* track = [composition addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
  return [track insertTimeRange:sound.timeRange ofTrack:sound atTime:sound.timeRange.start error:nil];
}

void Export(AVAsset* asset, NSString* preset, bool redraw, NSURL* place, std::shared_ptr<std::atomic<bool>> cancel, void (^done)(NSURL* _Nullable, NSError* _Nullable)) {
  AVAssetExportSession* writer = [AVAssetExportSession exportSessionWithAsset:asset presetName:preset];
  NSError* problem = Report(SukutVideoErrorUnreadable, "this video cannot be copied");
  if (!writer) { done(nil, problem); return; }
  writer.outputURL = place;
  writer.outputFileType = AVFileTypeQuickTimeMovie;
  if (redraw) {  // stretched parts can put frame times out of order, which Apple's encoder refuses with error -16364
    AVMutableVideoComposition* frames = [AVMutableVideoComposition videoCompositionWithPropertiesOfAsset:asset];
    if (CMTimeCompare(frames.frameDuration, CMTimeMake(1, 60)) < 0) frames.frameDuration = CMTimeMake(1, 60);
    writer.videoComposition = frames;
  }
  dispatch_source_t watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
  dispatch_source_set_timer(watch, DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
  dispatch_source_set_event_handler(watch, ^{ if (cancel->load()) [writer cancelExport]; });
  dispatch_resume(watch);
  [writer exportAsynchronouslyWithCompletionHandler:^{
    dispatch_source_cancel(watch);
    if (writer.status == AVAssetExportSessionStatusCompleted) done(place, nil);
    else done(nil, writer.error ?: problem);
  }];
}

}  // namespace

// The timer holds this instead of the video, so a forgotten video still goes away.
@interface SukutVideoWatch : NSObject
- (instancetype)initWithVideo:(SukutVideo*)video;
- (void)tick;
@end

@interface SukutVideo ()
- (void)look;
@end

@implementation SukutVideo {
  NSString* _folder;
  AVAsset* _asset;
  AVAssetTrack* _track;
  int64_t _length;
  bool _picture, _failed;
  Shared _sound;
  std::shared_ptr<Feeder> _feeder;
  Levels _levels;
  dispatch_queue_t _queue, _saving;
  dispatch_source_t _timer;
  NSTimer* _watch;
  NSUInteger _turn, _flushes;
  uint64_t _lastMissed;
  double _stuck;
  bool _held;
  float _volume;
  std::shared_ptr<std::atomic<bool>> _cancel;
  void (^_opening)(NSError*);
}

- (instancetype)initWithEngineFolder:(NSString*)folder {
  if ((self = [super init])) {
    _folder = [folder copy];
    _on = YES;
    _player = [[AVPlayer alloc] init];
    _player.allowsExternalPlayback = NO;  // sending the whole file to a television would skip the filter
    _queue = dispatch_queue_create("sukut.video", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    _saving = dispatch_queue_create("sukut.save", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
  }
  return self;
}

- (void)dealloc {
  [_watch invalidate];
  [NSNotificationCenter.defaultCenter removeObserver:self];
  if (_timer) dispatch_source_cancel(_timer);
  if (_cancel) _cancel->store(true);
  if (_opening) _opening(Report(SukutVideoErrorCancelled, "closed"));
}

- (void)opened:(NSError*)error {
  void (^tell)(NSError*) = _opening;
  _opening = nil;
  if (tell) tell(error);
}

- (NSUInteger)gaps { return _sound ? static_cast<NSUInteger>(_sound->missed.load()) : 0; }
- (double)workPer20ms { return _feeder ? _feeder->work.load() : 0; }
- (NSString*)saveExtension { return _picture ? @"mov" : @"m4a"; }
- (void)setHeard:(void (^)(const float*, int, double, double))heard { _heard = [heard copy]; if (_sound) _sound->heard = _heard; }

- (void)hold {  // silent until the player has let go of sound it prepared earlier
  if (!_held) _volume = _player.volume;
  _held = true;
  _player.volume = 0;
}
- (void)letGo { if (_held) { _held = false; _player.volume = _volume; } }

- (void)setOn:(BOOL)on {
  if (_on == on) return;
  _on = on;
  if (!_sound) { [self look]; return; }
  _sound->on.store(on);
  if (_sound->prepared.load()) {
    [self hold];
    const NSUInteger flush = ++_flushes;
    __weak SukutVideo* weak = self;
    [_player seekToTime:_player.currentTime toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL) {
      dispatch_async(dispatch_get_main_queue(), ^{
        SukutVideo* me = weak;
        if (me && me->_flushes == flush) [me letGo];
      });
    }];
  }
  [self look];
}

- (void)setVoice:(int)voice music:(int)music background:(int)background {
  _levels = {voice, music, background, _levels.boost};
  [self remix];
}

- (int)boost { return _levels.boost; }
- (void)setBoost:(int)boost {
  boost = std::clamp(boost, 0, 20);
  if (boost == _levels.boost) return;
  _levels.boost = boost;
  [self remix];
}

- (void)remix {
  if (!_feeder) return;
  const auto feeder = _feeder;
  const Levels levels = _levels;
  dispatch_async(_queue, ^{ feeder->levels = levels; feeder->remix = true; });
}

- (void)close {
  ++_turn;
  [_watch invalidate];
  _watch = nil;
  [NSNotificationCenter.defaultCenter removeObserver:self];
  if (_timer) { dispatch_source_cancel(_timer); _timer = nil; }
  [_player pause];
  [_player replaceCurrentItemWithPlayerItem:nil];
  [self letGo];
  ++_flushes;
  _sound.reset();
  _feeder.reset();
  _asset = nil;
  _track = nil;
  _picture = _failed = false;
  [self look];
  [self opened:Report(SukutVideoErrorCancelled, "closed")];
}

- (void)openAsset:(AVAsset*)asset completion:(void (^)(NSError*))completion {
  [self close];
  _opening = [completion copy];
  const NSUInteger turn = _turn;
  __weak SukutVideo* weak = self;
  [asset loadValuesAsynchronouslyForKeys:@[@"tracks", @"duration", @"hasProtectedContent", @"playable"] completionHandler:^{
    AVAssetTrack* track = nil;
    NSError* problem = nil;
    AVAsset* played = asset;
    if ([asset statusOfValueForKey:@"tracks" error:nil] != AVKeyValueStatusLoaded || !asset.playable) problem = Report(SukutVideoErrorUnreadable, "this file cannot be played");
    else if (asset.hasProtectedContent) problem = Report(SukutVideoErrorProtected, "this file is copy-protected");
    else {
      NSArray<AVAssetTrack*>* tracks = [asset tracksWithMediaType:AVMediaTypeAudio];
      track = ChooseSound(tracks);
      if (tracks.count > 1) {  // keep the others out of the player completely
        AVMutableComposition* one;
        if ([asset isKindOfClass:AVComposition.class]) {
          one = [asset mutableCopy];
          for (AVCompositionTrack* other in [one tracksWithMediaType:AVMediaTypeAudio]) if (other.trackID != track.trackID) [one removeTrack:other];
        } else {
          one = PictureOf(asset);
          if (one && !AddSound(one, track)) one = nil;
        }
        if (!one) problem = Report(SukutVideoErrorUnreadable, "this file has unusual sound tracks");
        played = one;
      }
    }
    const bool picture = [asset tracksWithMediaType:AVMediaTypeVideo].count > 0;
    dispatch_async(dispatch_get_main_queue(), ^{
      SukutVideo* me = weak;
      if (!me || me->_turn != turn) return;
      if (problem) { [me opened:problem]; return; }
      me->_picture = picture;
      [me start:asset played:played track:track];
    });
  }];
}

- (void)start:(AVAsset*)asset played:(AVAsset*)played track:(AVAssetTrack*)track {
  _asset = asset;
  _track = track;
  _length = Frames(asset.duration);
  AVPlayerItem* item = [AVPlayerItem playerItemWithAsset:played];
  _watch = [NSTimer timerWithTimeInterval:0.2 target:[[SukutVideoWatch alloc] initWithVideo:self] selector:@selector(tick) userInfo:nil repeats:YES];
  [NSRunLoop.mainRunLoop addTimer:_watch forMode:NSRunLoopCommonModes];
  if (!track) {  // nothing to filter
    [_player replaceCurrentItemWithPlayerItem:item];
    [self look];
    [self opened:nil];
    return;
  }
  _sound = std::make_shared<Sound>();
  _sound->on.store(_on);
  _sound->heard = _heard;
  _lastMissed = 0;
  _stuck = 0;
  __weak SukutVideo* weak = self;
  const NSUInteger turn = _turn;
  _sound->ready = ^{ SukutVideo* me = weak; if (me && me->_turn == turn) [me letGo]; };

  MTAudioProcessingTapCallbacks calls = {kMTAudioProcessingTapCallbacksVersion_0, new Shared(_sound), TapInit, TapFinalize, TapPrepare, TapUnprepare, TapProcess};
  MTAudioProcessingTapRef tap = nullptr;
  if (MTAudioProcessingTapCreate(kCFAllocatorDefault, &calls, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) != noErr || !tap) {
    [self opened:Report(SukutVideoErrorEngine, "Apple's player did not accept the filter")];
    if (_turn == turn) [self close];
    return;
  }
  AVMutableAudioMixInputParameters* input = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:[played tracksWithMediaType:AVMediaTypeAudio].firstObject];
  input.audioTapProcessor = tap;
  CFRelease(tap);
  AVMutableAudioMix* mix = [AVMutableAudioMix audioMix];
  mix.inputParameters = @[input];
  item.audioMix = mix;

  const auto feeder = _feeder = std::make_shared<Feeder>();
  feeder->sound = _sound;
  feeder->levels = _levels;
  feeder->remix = true;
  feeder->first = ^{  // the first second is filtered
    dispatch_async(dispatch_get_main_queue(), ^{
      SukutVideo* me = weak;
      if (!me || me->_turn != turn) return;
      if (me->_sound->failed.load()) {
        [me opened:Report(me->_feeder->problem.code, me->_feeder->problem.text)];
        if (me->_turn == turn) [me close];  // unless the answer was to open another file
        return;
      }
      [me hold];  // the original stays silent until the player uses the filter
      [NSNotificationCenter.defaultCenter addObserver:me selector:@selector(jumped:) name:AVPlayerItemTimeJumpedNotification object:item];
      [me->_player replaceCurrentItemWithPlayerItem:item];
      [me look];
      [me opened:nil];
    });
  };
  NSString* folder = _folder;
  const int64_t length = _length;
  _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
  dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC, 10 * NSEC_PER_MSEC);
  dispatch_source_set_event_handler(_timer, ^{
    if (!feeder->decoder && !feeder->sound->failed.load()) {
      try { feeder->decoder = std::make_unique<Decoder>(asset, track, length, folder.fileSystemRepresentation); }
      catch (const Problem& problem) { feeder->problem = problem; feeder->sound->failed.store(true); }
    }
    feeder->Tick();
  });
  dispatch_resume(_timer);
}

- (void)jumped:(NSNotification*)note {
  (void)note;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!self->_sound || !self->_player.currentItem) return;
    self->_sound->wanted.store(std::max<int64_t>(0, Frames(self->_player.currentTime)));
  });
}

- (void)look {
  SukutVideoState now = SukutVideoStateEmpty;
  if (_player.currentItem) {
    const bool plays = _player.timeControlStatus == AVPlayerTimeControlStatusPlaying;
    if (!_sound) now = SukutVideoStateSilent;
    else if (!_on) now = SukutVideoStateOff;
    else if (_failed || _sound->failed.load() || _player.currentItem.status == AVPlayerItemStatusFailed) now = SukutVideoStateFailed;
    else if (!plays) now = SukutVideoStateReady;
    else {
      const uint64_t missed = _sound->missed.load();
      now = missed != _lastMissed || !_sound->prepared.load() ? SukutVideoStateWaiting : SukutVideoStateFiltering;
      _lastMissed = missed;
      // The player never asked the filter for sound. It stays muted, so say so.
      _stuck = _sound->prepared.load() ? 0 : _stuck + 0.2;
      if (_stuck > 3) _failed = true;
    }
  }
  if (now == _state) return;
  _state = now;
  if (_onState) _onState(now);
}

- (void)cancelSave { if (_cancel) _cancel->store(true); }

- (void)saveTo:(NSURL*)url progress:(void (^)(double))progress completion:(void (^)(NSError*))completion {
  [self saveTo:url start:kCMTimeInvalid end:kCMTimeInvalid soundOnly:NO progress:progress completion:completion];
}

- (void)saveTo:(NSURL*)url start:(CMTime)start end:(CMTime)end soundOnly:(BOOL)soundOnly progress:(void (^)(double))progress completion:(void (^)(NSError*))completion {
  [self cancelSave];
  AVAsset* asset = _asset;
  AVAssetTrack* track = _track;
  void (^finish)(NSError*) = ^(NSError* error) { dispatch_async(dispatch_get_main_queue(), ^{ completion(error); }); };
  if (!asset || !track) { finish(Report(SukutVideoErrorNoSound, "there is no sound to filter")); return; }
  if ([asset isKindOfClass:AVURLAsset.class] && [((AVURLAsset*)asset).URL.URLByResolvingSymlinksInPath.path caseInsensitiveCompare:url.URLByResolvingSymlinksInPath.path] == NSOrderedSame) {
    finish(Report(SukutVideoErrorSameFile, "choose another name, so the original stays"));
    return;
  }
  const auto cancel = _cancel = std::make_shared<std::atomic<bool>>(false);
  const Levels levels = _levels;
  const int64_t length = _length;
  const int64_t from = std::clamp<int64_t>(CMTIME_IS_NUMERIC(start) ? Frames(start) : 0, 0, length);
  const int64_t until = CMTIME_IS_NUMERIC(end) ? std::clamp<int64_t>(Frames(end), from, length) : length;
  const bool whole = from == 0 && until == length;
  if (!whole && until - from < kRate / 10) { finish(Report(SukutVideoErrorUnreadable, "the chosen part is too short")); return; }
  if (!whole && !Covers(track, from, until)) { finish(Report(SukutVideoErrorNoSound, "the chosen part has no sound")); return; }
  const bool picture = _picture && !soundOnly, edited = [asset isKindOfClass:AVComposition.class];
  NSString* folder = _folder;
  dispatch_async(_saving, ^{
    NSFileManager* files = NSFileManager.defaultManager;
    NSURL* place = [files.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    [files createDirectoryAtURL:place withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL* sound = [place URLByAppendingPathComponent:@"sound.m4a"];
    void (^done)(NSError*) = ^(NSError* error) { [files removeItemAtURL:place error:nil]; finish(error); };
    void (^deliver)(NSURL*) = ^(NSURL* made) {
      NSError* error = nil;
      if ([files fileExistsAtPath:url.path]) [files replaceItemAtURL:url withItemAtURL:made backupItemName:nil options:0 resultingItemURL:nil error:&error];
      else [files moveItemAtURL:made toURL:url error:&error];
      done(error);
    };
    try {
      @autoreleasepool {
        Decoder decoder(asset, track, length, folder.fileSystemRepresentation);
        decoder.SetMix(levels.voice, levels.music, levels.background, levels.boost);
        decoder.Start(from);
        NSError* error = nil;
        AVAudioFile* file = [[AVAudioFile alloc] initForWriting:sound settings:@{AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @(kRate), AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @192000}
                                                   commonFormat:AVAudioPCMFormatInt16 interleaved:YES error:&error];
        if (!file) throw Problem{SukutVideoErrorUnreadable, error.localizedDescription.UTF8String ?: ""};
        std::vector<int16_t> made;
        int64_t total = 0;
        int step = 0;
        for (bool more = true; more;) {
          @autoreleasepool {
            if (cancel->load()) throw Problem{SukutVideoErrorCancelled, "cancelled"};
            made.clear();
            more = decoder.Next(made);
            if (!whole) {
              const int64_t room = until - from - total;
              if (static_cast<int64_t>(made.size() / 2) >= room) { made.resize(static_cast<size_t>(room) * 2); more = false; }
            }
            const auto count = static_cast<AVAudioFrameCount>(made.size() / 2);
            if (!count) continue;
            AVAudioPCMBuffer* buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:count];
            buffer.frameLength = count;
            std::memcpy(buffer.int16ChannelData[0], made.data(), made.size() * 2);
            if (![file writeFromBuffer:buffer error:&error]) throw Problem{SukutVideoErrorUnreadable, error.localizedDescription.UTF8String ?: ""};
            total += count;
            if (progress && ++step % 10 == 0) {
              const double part = until > from ? std::min(0.95, 0.95 * static_cast<double>(total) / static_cast<double>(until - from)) : 0;
              dispatch_async(dispatch_get_main_queue(), ^{ progress(part); });
            }
          }
        }
        if (!whole) {  // the sound can end before the chosen part does
          while (total < until - from) {
            if (cancel->load()) throw Problem{SukutVideoErrorCancelled, "cancelled"};
            const auto count = static_cast<AVAudioFrameCount>(std::min<int64_t>(9600, until - from - total));
            AVAudioPCMBuffer* buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:count];
            buffer.frameLength = count;
            std::memset(buffer.int16ChannelData[0], 0, count * 4);
            if (![file writeFromBuffer:buffer error:&error]) throw Problem{SukutVideoErrorUnreadable, error.localizedDescription.UTF8String ?: ""};
            total += count;
          }
        }
        file = nil;  // finishes the file
      }
    } catch (const Problem& problem) {
      done(Report(problem.code, problem.text));
      return;
    }
    if (!picture) { deliver(sound); return; }
    AVMutableComposition* result = PictureOf(asset);
    if (!whole) {  // the end first, so the start keeps its place
      const CMTime first = CMTimeMake(from, kRate), last = CMTimeMake(until, kRate);
      if (CMTimeCompare(result.duration, last) > 0) [result removeTimeRange:CMTimeRangeFromTimeToTime(last, result.duration)];
      if (from > 0) [result removeTimeRange:CMTimeRangeMake(kCMTimeZero, first)];
      bool shown = false;
      for (AVCompositionTrack* one in [result tracksWithMediaType:AVMediaTypeVideo])
        for (AVCompositionTrackSegment* piece in one.segments) shown = shown || !piece.empty;
      if (!shown) { done(Report(SukutVideoErrorUnreadable, "the chosen part has no picture")); return; }
    }
    AVURLAsset* clean = [AVURLAsset URLAssetWithURL:sound options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
    [clean loadValuesAsynchronouslyForKeys:@[@"tracks", @"duration"] completionHandler:^{
      AVAssetTrack* made = [clean tracksWithMediaType:AVMediaTypeAudio].firstObject;
      if (!result || !made || !AddSound(result, made)) { done(Report(SukutVideoErrorUnreadable, "this video cannot be copied")); return; }
      void (^encode)(void) = ^{
        Export(result, AVAssetExportPresetHighestQuality, true, [place URLByAppendingPathComponent:@"encoded.mov"], cancel, ^(NSURL* encoded, NSError* problem) {
          (void)clean;  // its file is needed until here
          if (cancel->load()) done(Report(SukutVideoErrorCancelled, "cancelled"));
          else if (encoded) deliver(encoded);
          else done(problem);
        });
      };
      if (!whole && !CutsCleanly(ChoosePicture(asset), from, until)) { encode(); return; }
      // The picture is copied as it is. A slow-motion video cannot be copied like that, so it is encoded again.
      Export(result, AVAssetExportPresetPassthrough, false, [place URLByAppendingPathComponent:@"video.mov"], cancel, ^(NSURL* movie, NSError* refused) {
        (void)clean;
        if (cancel->load()) done(Report(SukutVideoErrorCancelled, "cancelled"));
        else if (movie) deliver(movie);
        else if (!edited) done(refused);
        else encode();
      });
    }];
  });
}
@end

@implementation SukutVideoWatch {
  __weak SukutVideo* _video;
}
- (instancetype)initWithVideo:(SukutVideo*)video { if ((self = [super init])) _video = video; return self; }
- (void)tick { [_video look]; }
@end
