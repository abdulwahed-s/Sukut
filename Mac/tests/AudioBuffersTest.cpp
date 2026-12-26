#include "AudioBuffers.h"
#include "live/OptimizedMix.h"
#include "window/AdvancedMixAccess.h"

#include <array>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <limits>
#include <vector>

namespace {

void Require(bool condition, const char* description) {
  if (condition) return;
  std::cerr << description << '\n';
  std::exit(EXIT_FAILURE);
}

}  // namespace

int main() {
  sukut::mac::AudioBuffers audio;
  audio.Reset(44100, cleanwave::AudioBuffering::ForLevel(0));
  Require(audio.capture.Capacity() == 4410, "Capture capacity follows the device sample rate");
  Require(audio.playback.Capacity() == 3840, "Playback capacity follows the engine sample rate");
  const std::array<float, 6> stereo{0.25F, -0.5F, -1.2F, 1.5F, std::numeric_limits<float>::quiet_NaN(), 0};
  audio.Capture(stereo.data(), stereo.data() + 1, 3, 2);
  std::array<std::int16_t, 6> captured{};
  Require(audio.capture.Read(captured) == 3, "Interleaved capture frames");
  Require(captured == std::array<std::int16_t, 6>{8192, -16384, -32768, 32767, 0, 0}, "Capture conversion and clipping");
  const std::array<float, 1> left{0.5F}, right{-0.25F};
  audio.Capture(left.data(), right.data(), 1, 1);
  Require(audio.capture.Read(captured) == 1 && captured[0] == 16384 && captured[1] == -8192, "Planar stereo ordering");

  std::array<float, 10> rendered_l{}, rendered_r{};
  std::vector<std::int16_t> samples(2880 * 2, 8192);
  Require(audio.playback.Write(std::span(samples).first(2880 * 2 - 2)) == 2879, "Fill to one frame below prebuffer");
  Require(!audio.Render(rendered_l.data(), rendered_r.data(), 10) && rendered_l[0] == 0, "Render waits without consuming prebuffer");
  Require(audio.playback.Write(std::span(samples).first(2)) == 1, "Complete prebuffer");
  Require(audio.Render(rendered_l.data(), rendered_r.data(), 10) && rendered_l[9] == 0.25F && rendered_r[9] == 0.25F, "Render stereo PCM");
  Require(audio.playback_frames == 10, "Only rendered frames advance the playback counter");
  audio.playback.DropAll();
  Require(!audio.Render(rendered_l.data(), rendered_r.data(), 10) && rendered_l[9] == 0, "Underrun renders silence");
  Require(audio.playback.Write(std::span(samples).first(20)) == 10 &&
          !audio.Render(rendered_l.data(), rendered_r.data(), 10), "Underrun re-arms prebuffer");

  sukut::mac::OutputGain gain;
  std::array<std::int16_t, 4> raw{8192, -8192, 32767, -32768}, output{};
  gain.Apply(raw, output, 0);
  Require(output == raw, "Zero amplification is an exact copy");
  gain.Apply(raw, output, 12);
  Require(output == raw, "Full-scale playback is not clipped when boosting");
  std::vector<std::int16_t> quiet(960 * 2, 2048), boosted(quiet.size());
  gain.Apply(quiet, boosted, 6);
  Require(boosted.back() > quiet.back(), "Amplification ramps toward its target");

  // A single full-scale sample after a quiet boosted block must immediately
  // limit both channels, including the quieter channel in the very first frame.
  for (int block = 0; block < 100; ++block) gain.Apply(quiet, boosted, 20);
  gain.Apply(raw, output, 20);
  Require(output == raw, "Stereo gain is linked through a full-scale transient");
  gain.Apply(quiet, boosted, 20);
  Require(boosted.front() > quiet.front() && boosted.front() < boosted.back(), "Gain recovers smoothly");

  // A loud peak late in a block must not make the gain jump before it. Try every
  // position, with a softer peak in front, against a boosted tone.
  for (std::size_t at = 0; at < 960; at += 7) {
    sukut::mac::OutputGain limiter;
    std::vector<std::int16_t> tone(960 * 2), loud(tone.size());
    int phase = 0;
    const auto fill = [&] {
      for (std::size_t i = 0; i < 960; ++i, ++phase) {
        tone[2 * i] = static_cast<std::int16_t>(std::lround(3276 * std::sin(phase * 0.0262)));
        tone[2 * i + 1] = static_cast<std::int16_t>(tone[2 * i] / 2);
      }
    };
    for (int block = 0; block < 100; ++block) { fill(); limiter.Apply(tone, loud, 20); }
    int before = loud[1918];
    fill();
    if (at > 100) tone[2 * (at - 100)] = 9000;
    tone[2 * at + 1] = -32768;
    limiter.Apply(tone, loud, 20);
    for (std::size_t i = 0; i < at; ++i) {
      // The ramp may be steep only when the peak leaves no time for it.
      const bool peak = at > 100 && (i == at - 100 || i == at - 99);
      if (!peak && at > 300) Require(std::abs(loud[2 * i] - before) < 2200, "Gain falls without a click");
      before = loud[2 * i];
    }
    Require(loud[2 * at + 1] <= -32700, "The peak keeps its level");
    if (at > 100) Require(loud[2 * (at - 100)] < 32767, "The softer peak is not clipped");
  }
  // After a peak the boost must return slowly. A fast return makes speech pump.
  sukut::mac::OutputGain steady;
  for (int block = 0; block < 100; ++block) steady.Apply(quiet, boosted, 20);
  Require(boosted.back() > 20000, "Quiet sound reaches the full boost");
  std::vector<std::int16_t> peaks(quiet);
  peaks[960] = 16384;
  steady.Apply(peaks, boosted, 20);
  steady.Apply(quiet, boosted, 20);
  Require(boosted.back() > 2 * quiet.back() && boosted.back() < 3 * quiet.back(), "Boost returns slowly after a peak");
  // Turning the boost off must end it, also while loud sound keeps coming.
  for (int block = 0; block < 200; ++block) steady.Apply(quiet, boosted, 20);
  peaks.assign(peaks.size(), 3400);
  steady.Apply(peaks, boosted, 0);
  Require(boosted.back() == 3400 && boosted.front() > 3 * 3400, "Lower amplification takes effect within one block, in a ramp");
  steady.Apply(peaks, boosted, 0);
  Require(boosted == peaks, "Zero amplification is an exact copy again");
  // The same in blocks of one frame, which a nearly full buffer can cause.
  for (int block = 0; block < 200; ++block) steady.Apply(quiet, boosted, 20);
  std::array<std::int16_t, 2> one{3000, 3000}, now{};
  int last = 30000, frames = 0;
  do {
    steady.Apply(one, now, 0);
    Require(last - now[0] < 100, "Turning the boost off is smooth in short blocks");
    last = now[0];
  } while (last != 3000 && ++frames < 2000);
  Require(frames < 960, "Turning the boost off takes at most 20 ms");
  const std::array<std::array<unsigned, 5>, 4> profiles{{
      {0, 100, 80, 60, 40}, {1, 160, 140, 100, 80}, {4, 200, 180, 140, 120}, {2, 240, 220, 180, 160}}};
  for (auto [id, capture, render, prefill, burst] : profiles) {
    auto p = cleanwave::AudioBuffering::ForLevel(id);
    Require(p.capture_ms == capture && p.render_ms == render && p.prefill_ms == prefill && p.burst_ms == burst,
            "Manual profile timing changed");
  }

  const auto strict = cleanwave::ModeGains(3, 10);
  Require(strict.voice_db == 0 && strict.music_db == -100 && strict.background_db == -100, "Strict preset matches desktop");
  const auto advanced = cleanwave::ModeGains(2, 0, {.advanced = true, .voice_db = 21, .music_db = -60, .background_db = 2});
  Require(advanced.voice_db == 10 && advanced.music_db == -100 && advanced.background_db == 2, "Advanced settings match desktop bounds");
  const auto mute = cleanwave::ModeGains(2, 0, {true, -21, -21, -21});
  Require(mute.voice_db == -100 && mute.music_db == -100 && mute.background_db == -100, "Mute all advanced stems");
  Require(cleanwave::ModeGains(2, -21).background_db == -20, "Standard mix has no mute detent");
  Require(cleanwave::AudioBuffering::ForLevel(4).prefill_ms == 140, "High profile keeps ID 4");
  auto access = sukut::window::AdvancedMixAccess{};
  const auto wrong = [](auto) { return false; };
  Require(access.Attempt("", 0, wrong) == decltype(access)::Result::Incorrect, "Advanced first attempt");
  Require(access.Attempt("", 1, wrong) == decltype(access)::Result::Incorrect, "Advanced second attempt");
  Require(access.Attempt("", 2, wrong) == decltype(access)::Result::Locked, "Advanced third attempt locks");
  Require(access.Attempt("", 3, [](auto) { return true; }) == decltype(access)::Result::Locked, "Code cannot skip lockout");
}

