#ifdef SUKUT_CHECKS
#import "VideoCheck.h"

#include <algorithm>
#include <cmath>
#include <map>
#include <mutex>
#include <string>
#include <vector>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

namespace {

struct Part { double time, rate; std::vector<float> sound; };
struct Seen {
  double seconds = 0, silent = 0, voice = -200, music = -200, lag = 0, worst = 0, lead = 0;  // decibels, milliseconds
  int jumps = 0;
  std::string where;  // blocks without sound, and how many came before them
  NSDictionary* Say() const {
    const auto r = [](double x) { return @(std::round(x * 10) / 10); };
    return @{@"seconds": r(seconds), @"silentMs": r(silent), @"voiceDb": r(voice), @"musicDb": r(music), @"lagMs": r(lag), @"worstLagMs": r(worst), @"aheadMs": r(lead), @"jumps": @(jumps), @"silentAt": @(where.c_str())};
  }
};

double Level(const float* x, int n, double hz, double rate) {
  double re = 0, im = 0, c = 1, s = 0;
  const double w = 2 * M_PI * hz / rate, cw = std::cos(w), sw = std::sin(w);
  for (int i = 0; i < n; ++i) {
    const double v = x[i] * (0.5 - 0.5 * std::cos(2 * M_PI * i / n));
    re += v * c;
    im -= v * s;
    const double next = c * cw - s * sw;
    s = s * cw + c * sw;
    c = next;
  }
  return 20 * std::log10(std::max(1e-10, 4 * std::hypot(re, im) / n));
}

// `content` turns a place in the video into the place in the original clip.
Seen Study(const std::vector<Part>& parts, double (^content)(double)) {
  Seen seen;
  std::vector<double> lags, voices;
  for (size_t i = 0; i < parts.size(); ++i) {
    const auto& x = parts[i].sound;
    if (seen.where.size() < 160 && std::all_of(x.begin(), x.end(), [](float v) { return std::abs(v) < 1e-4f; }))
      seen.where += "#" + std::to_string(i) + "@" + std::to_string(parts[i].time).substr(0, 7) + "x" + std::to_string(x.size()) + " ";
  }
  size_t p = 0;
  while (p < parts.size()) {
    std::vector<float> run;
    const double start = parts[p].time, rate = parts[p].rate;
    for (; p < parts.size() && std::abs(start + run.size() / rate - parts[p].time) < 0.004; ++p) run.insert(run.end(), parts[p].sound.begin(), parts[p].sound.end());
    if (p < parts.size()) ++seen.jumps;
    if (run.empty()) { ++p; continue; }
    seen.seconds += run.size() / rate;
    int quiet = 0;
    double when = start;
    for (float x : run) {  // tones never stay near zero for 5 ms, and before the start and after the end there is nothing
      quiet = std::abs(x) < 1e-4f && when > 0 && content(when) < 19.9 ? quiet + 1 : 0;
      when += 1 / rate;
      if (quiet > rate * 0.005) seen.silent += 1000 / rate;
    }
    const int n = 4096;
    for (size_t at = 0; at + n <= run.size(); at += static_cast<size_t>(rate / 8)) {
      const float* x = &run[at];
      int zero = 0;
      for (int i = 0; i < n; ++i) zero += std::abs(x[i]) < 1e-4f;
      if (zero > n / 4) continue;
      const double hz = 400 + 100 * content(start + (at + n / 2.0) / rate);
      double best = -200, place = hz;
      for (double f = hz - 50; f <= hz + 50; f += 2) { const double v = Level(x, n, f, rate); if (v > best) { best = v; place = f; } }
      const double a = Level(x, n, place - 2, rate), b = Level(x, n, place + 2, rate);
      place += 2 * 0.5 * (a - b) / std::min(-1e-9, a - 2 * best + b);
      voices.push_back(best);
      lags.push_back((place - hz) * 10);
      seen.music = std::max(seen.music, Level(x, n, 6000, rate));
    }
  }
  if (!lags.empty()) {
    std::sort(lags.begin(), lags.end());
    std::sort(voices.begin(), voices.end());
    seen.lag = lags[lags.size() / 2];
    seen.worst = std::max(std::abs(lags.front()), std::abs(lags.back()));
    seen.voice = voices[voices.size() / 2];
  }
  return seen;
}

std::vector<Part> Decode(NSURL* file) {
  AVURLAsset* asset = [AVURLAsset URLAssetWithURL:file options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
  AVAssetTrack* track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
  std::vector<Part> parts;
  if (!track) return parts;
  AVAssetReader* reader = [[AVAssetReader alloc] initWithAsset:asset error:nil];
  AVAssetReaderTrackOutput* output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000,
    AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO}];
  [reader addOutput:output];
  [reader startReading];
  while (CMSampleBufferRef sample = [output copyNextSampleBuffer]) {
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
    Part part{CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)), 48000, std::vector<float>(CMBlockBufferGetDataLength(block) / 4)};
    CMBlockBufferCopyDataBytes(block, 0, part.sound.size() * 4, part.sound.data());
    parts.push_back(std::move(part));
    CFRelease(sample);
  }
  return parts;
}

class Tester {
 public:
  Tester(SukutVideo* video, NSString* kind) : video_(video), kind_(kind) {
    slow_ = [kind isEqual:@"slow"];
    Main(^{ video.heard = ^(const float* sound, int frames, double rate, double time) {
      std::lock_guard<std::mutex> lock(mutex_);
      parts_.push_back({time, rate, std::vector<float>(sound, sound + frames)});
    }; });
  }
  ~Tester() { Main(^{ video_.heard = nil; }); }

  NSString* Run(AVAsset* asset) {
    __block NSError* error = nil;
    if (asset) {
      if (slow_) asset = Slow(asset);
      const double start = Now();
      Wait(^(dispatch_block_t go) { [video_ openAsset:asset completion:^(NSError* e) { error = e; go(); }]; }, 15);
      Note(@"openMs", @(std::round((Now() - start) * 1000)));
    }
    if ([kind_ isEqual:@"broken"]) { Pass(@"refused", error && error.code == SukutVideoErrorUnreadable); return Finish(); }
    if (error) { Note(@"stopped", error.localizedDescription); Pass(@"open", false); return Finish(); }
    if ([kind_ isEqual:@"no-sound"]) {
      Main(^{ [video_.player play]; });
      Sleep(1.5);
      Pass(@"plays", Time() > 0.5);
      Pass(@"state", State() == SukutVideoStateSilent);
      Wait(^(dispatch_block_t go) { [video_ saveTo:Place() progress:nil completion:^(NSError* e) { error = e; go(); }]; }, 10);
      Pass(@"saveRefused", error && error.code == SukutVideoErrorNoSound);
      return Finish();
    }
    // The first sound must already be filtered.
    Clear();
    Main(^{ [video_.player play]; });
    Pass(@"start", Until(^{ return Time() > 0.05; }, 5) < 1.5);
    Sleep(3);
    Seen seen = Look(@"play");
    Pass(@"play", Clean(seen, 0) && seen.seconds > 2.5 && State() == SukutVideoStateFiltering);

    Clear();
    Seek(12);
    Sleep(2);
    seen = Look(@"jump");
    Pass(@"jump", Clean(seen, 400) && seen.seconds > 1.5);
    Clear();
    Seek(3);
    Sleep(2);
    seen = Look(@"jumpBack");  // this part is still in memory
    Pass(@"jumpBack", Clean(seen, 0));

    Main(^{ [video_.player pause]; });
    Sleep(0.6);
    Clear();
    const double held = Time();
    Sleep(0.4);
    const bool stayed = std::abs(Time() - held) < 0.01 && State() == SukutVideoStateReady;
    Main(^{ [video_.player play]; });
    Sleep(1.2);
    seen = Look(@"pause");
    Pass(@"pause", stayed && Clean(seen, 0) && Time() > held + 0.5);

    if (!slow_) {
      Clear();
      const double from = Time();
      Main(^{ video_.player.rate = 1.5; });
      Sleep(2);
      const double moved = (Time() - from) / 2;
      seen = Look(@"faster");
      Note(@"fasterSpeed", @(std::round(moved * 100) / 100));
      Pass(@"faster", Clean(seen, 0) && moved > 1.3);
      Main(^{ video_.player.rate = 1; });
    }

    // Levels: music may come back only when asked for.
    Seek(1);
    Sleep(0.4);
    Main(^{ [video_ setVoice:0 music:0 background:0]; });
    Sleep(2.8);
    Clear();
    Sleep(0.6);
    const Seen loud = Look(@"levelsUp");
    Main(^{ [video_ setVoice:0 music:-100 background:0]; });
    Clear();
    Sleep(2.8);
    const Seen change = Look(@"levelsChange");
    Clear();
    Sleep(0.6);
    seen = Look(@"levelsDown");
    Pass(@"levels", loud.music > -40 && Clean(seen, 0) && change.silent == 0);

    Main(^{ video_.on = NO; });
    Sleep(0.5);
    Clear();
    Sleep(0.8);
    const Seen original = Look(@"off");
    const bool said = State() == SukutVideoStateOff;
    Main(^{ video_.on = YES; Clear(); });
    Sleep(1.2);
    seen = Look(@"on");
    Pass(@"off", said && original.music > -40);
    Pass(@"on", Clean(seen, 200) && Volume() == 1);

    Seek(Duration() - 1);
    Pass(@"end", Until(^{ return Time() > Duration() - 0.1; }, 4) < 4);
    Clear();
    Seek(0);
    Main(^{ [video_.player play]; });
    Sleep(1.5);
    seen = Look(@"again");
    Pass(@"again", Clean(seen, 400) && seen.seconds > 1);
    Main(^{ [video_.player pause]; });
    Note(@"gaps", @(Count()));
    Save();
    return Finish();
  }

 private:
  static double Now() { return CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())); }
  static void Main(dispatch_block_t work) { dispatch_sync(dispatch_get_main_queue(), work); }
  static void Sleep(double seconds) { [NSThread sleepForTimeInterval:seconds]; }
  static bool Wait(void (^start)(dispatch_block_t go), double most) {
    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    Main(^{ start(^{ dispatch_semaphore_signal(gate); }); });
    return dispatch_semaphore_wait(gate, dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(most * NSEC_PER_SEC))) == 0;
  }
  double Until(bool (^test)(void), double most) { const double start = Now(); while (Now() - start < most && !test()) Sleep(0.02); return Now() - start; }
  double Time() { __block double t = 0; Main(^{ t = CMTimeGetSeconds(video_.player.currentTime); }); return t; }
  double Duration() { __block double t = 0; Main(^{ t = CMTimeGetSeconds(video_.player.currentItem.duration); }); return t; }
  float Volume() { __block float v = 0; Main(^{ v = video_.player.volume; }); return v; }
  NSUInteger Count() { __block NSUInteger n = 0; Main(^{ n = video_.gaps; }); return n; }
  SukutVideoState State() { __block SukutVideoState s = SukutVideoStateEmpty; Main(^{ s = video_.state; }); return s; }
  void Seek(double to) {
    Wait(^(dispatch_block_t go) { [video_.player seekToTime:CMTimeMakeWithSeconds(to, 48000) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL) { go(); }]; }, 5);
  }
  void Clear() { std::lock_guard<std::mutex> lock(mutex_); parts_.clear(); }
  Seen Look(NSString* name) {
    std::vector<Part> parts;
    { std::lock_guard<std::mutex> lock(mutex_); parts = parts_; }
    const double now = Time();
    Seen seen = Study(parts, Content());
    if (!parts.empty()) seen.lead = (parts.back().time - now) * 1000;
    Note(name, seen.Say());
    return seen;
  }
  bool Clean(const Seen& s, double silent) const {
    return s.voice > -35 && s.music < -70 && std::abs(s.lag) < (slow_ ? 60 : 12) && s.worst < (slow_ ? 200 : 40) && s.silent <= silent;
  }
  double (^Content())(double) { const bool slow = slow_; return ^double(double t) { return !slow || t < 4 ? t : t < 12 ? 4 + (t - 4) / 2 : t - 4; }; }
  static AVAsset* Slow(AVAsset* asset) {
    AVMutableComposition* made = [AVMutableComposition composition];
    const CMTimeRange all = CMTimeRangeMake(kCMTimeZero, CMTimeMake(20, 1));
    for (AVAssetTrack* track in asset.tracks) {
      AVMutableCompositionTrack* copy = [made addMutableTrackWithMediaType:track.mediaType preferredTrackID:kCMPersistentTrackID_Invalid];
      [copy insertTimeRange:all ofTrack:track atTime:kCMTimeZero error:nil];
      [copy scaleTimeRange:CMTimeRangeMake(CMTimeMake(4, 1), CMTimeMake(4, 1)) toDuration:CMTimeMake(8, 1)];
    }
    return [made copy];
  }
  NSURL* Place() { return [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:[NSString stringWithFormat:@"sukut-check-%@.mov", kind_]]; }
  void Save() {
    NSURL* place = Place();
    [NSFileManager.defaultManager removeItemAtURL:place error:nil];
    __block NSError* error = nil;
    __block double part = 0;
    __block CGSize size = CGSizeZero;
    const double start = Now();
    const bool ended = Wait(^(dispatch_block_t go) {
      size = video_.player.currentItem.presentationSize;
      [video_ saveTo:place progress:^(double p) { part = p; } completion:^(NSError* e) { error = e; go(); }];
    }, 40);
    if (!ended || error) { Note(@"save", error ? error.description : @"no answer"); Pass(@"save", false); return; }
    const double took = Now() - start;
    const Seen seen = Study(Decode(place), Content());
    AVURLAsset* made = [AVURLAsset assetWithURL:place];
    AVAssetTrack* picture = [made tracksWithMediaType:AVMediaTypeVideo].firstObject;
    const CGSize shown = picture ? CGSizeApplyAffineTransform(picture.naturalSize, picture.preferredTransform) : CGSizeZero;
    const double length = CMTimeGetSeconds(made.duration);
    NSMutableDictionary* say = [seen.Say() mutableCopy];
    say[@"tookMs"] = @(std::round(took * 1000));
    say[@"length"] = @(std::round(length * 100) / 100);
    say[@"width"] = @(std::abs(shown.width));
    say[@"sounds"] = @([made tracksWithMediaType:AVMediaTypeAudio].count);
    Note(@"save", say);
    Pass(@"save", Clean(seen, 60) && std::abs(length - Duration()) < 0.15 && std::abs(std::abs(shown.width) - size.width) < 1 && [made tracksWithMediaType:AVMediaTypeAudio].count == 1 && part > 0);
    [NSFileManager.defaultManager removeItemAtURL:place error:nil];
  }
  void Note(NSString* name, id value) { notes_[name] = value ?: @"none"; }
  void Pass(NSString* name, bool good) { pass_[name] = good ? @YES : @NO; }
  NSString* Finish() {
    __block double work = 0;
    Main(^{ work = video_.workPer20ms; });
    Note(@"work", @(std::round(work * 100) / 100));
    notes_[@"pass"] = pass_;
    NSData* data = [NSJSONSerialization dataWithJSONObject:notes_ options:NSJSONWritingSortedKeys error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  }

  SukutVideo* video_;
  NSString* kind_;
  bool slow_ = false;
  std::mutex mutex_;
  std::vector<Part> parts_;
  NSMutableDictionary* notes_ = [NSMutableDictionary dictionary];
  NSMutableDictionary* pass_ = [NSMutableDictionary dictionary];
};

}  // namespace

void SukutCheckVideo(SukutVideo* video, NSString* kind, AVAsset* asset, void (^done)(NSString*)) {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSString* result;
    { Tester tester(video, kind); result = tester.Run(asset); }
    dispatch_async(dispatch_get_main_queue(), ^{ done(result); });
  });
}
#endif
