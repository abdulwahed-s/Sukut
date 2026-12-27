#pragma once

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <span>

#include "audio/FrameRing.h"
#include "live/AudioBuffering.h"

namespace sukut::mac {

constexpr int kEngineRate = 48000;

// The Core Audio callbacks own one side of each ring. Engine workers own the
// other side. Callback work is bounded and never allocates or takes a lock.
class AudioBuffers {
 public:
  void Reset(double input_rate, cleanwave::AudioBuffering profile) {
    capture.Reset(static_cast<std::uint32_t>(std::ceil(input_rate * profile.capture_ms / 1000)));
    playback.Reset(profile.render_ms * kEngineRate / 1000);
    prefill_ = profile.prefill_ms * kEngineRate / 1000;
    primed_ = false;
    capture_gap = 0;
    capture_frames = 0;
    playback_frames = 0;
    heard_sound = false;
  }

  void Capture(const float* left, const float* right, std::size_t frames, unsigned stride) {
    std::array<std::int16_t, 512 * 2> chunk;
    while (frames != 0) {
      const auto count = std::min<std::size_t>(frames, chunk.size() / 2);
      std::int16_t any = 0;
      for (std::size_t i = 0; i < count; ++i) {
        chunk[2 * i] = Encode(left[i * stride]);
        chunk[2 * i + 1] = Encode(right[i * stride]);
        any = static_cast<std::int16_t>(any | chunk[2 * i] | chunk[2 * i + 1]);
      }
      if (any) heard_sound.store(true, std::memory_order_relaxed);
      if (capture.Write(std::span(chunk).first(count * 2)) != count) {
        capture_gap.fetch_add(1, std::memory_order_release);
        break;
      }
      capture_frames.fetch_add(count, std::memory_order_relaxed);
      frames -= count;
      if (frames != 0) {
        left += count * stride;
        right += count * stride;
      }
    }
  }

  bool Render(float* left, float* right, std::size_t frames) {
    std::fill_n(left, frames, 0.0F);
    std::fill_n(right, frames, 0.0F);
    if (!primed_ && playback.Fill() < prefill_) return false;
    primed_ = true;
    std::array<std::int16_t, 512 * 2> chunk;
    std::size_t offset = 0;
    while (offset < frames) {
      const auto wanted = std::min(frames - offset, chunk.size() / 2);
      const auto count = playback.Read(std::span(chunk).first(wanted * 2));
      for (std::size_t i = 0; i < count; ++i) {
        left[offset + i] = chunk[2 * i] / 32768.0F;
        right[offset + i] = chunk[2 * i + 1] / 32768.0F;
      }
      offset += count;
      if (count < wanted) {
        primed_ = false;
        break;
      }
    }
    playback_frames.fetch_add(offset, std::memory_order_relaxed);
    return offset != 0;
  }

  linux_audio::FrameRing capture, playback;
  std::atomic<std::uint64_t> capture_gap{0}, capture_frames{0}, playback_frames{0};
  std::atomic<bool> heard_sound{false};  // any sample other than zero since Reset

 private:
  static std::int16_t Encode(float value) {
    if (!std::isfinite(value)) return 0;
    return static_cast<std::int16_t>(std::lround(
        std::clamp(value, -1.0F, 32767.0F / 32768.0F) * 32768.0F));
  }

  std::uint32_t prefill_ = 0;
  bool primed_ = false;  // output callback only
};

class OutputGain {
 public:
  void Apply(std::span<const std::int16_t> input, std::span<std::int16_t> output, int db) {
    if (db == 0 && gain_ == 1.0F) {
      std::copy(input.begin(), input.end(), output.begin());
      return;
    }
    const float requested = std::pow(10.0F, std::clamp(db, 0, 20) / 20.0F);
    int peak = 0;
    for (const auto sample : input) peak = std::max(peak, std::abs(static_cast<int>(sample)));
    const float safe = peak ? std::max(1.0F, 32767.0F / peak) : requested;
    const float target = std::min(requested, safe);
    // Like Windows/src/audio/SukutGain.h: lower the gain in a ramp that ends
    // before the first sample it would clip, and raise it slowly. An immediate
    // drop is a loud click, and a fast return makes speech pump. A lower setting
    // has no such deadline. It takes up to 20 ms, however short the blocks are.
    const float start = gain_;
    std::size_t fall = safe < start ? input.size() / 2 : 0;
    for (std::size_t i = 0; i < fall; ++i) {
      const int level = std::max(std::abs(static_cast<int>(input[2 * i])), std::abs(static_cast<int>(input[2 * i + 1])));
      const float limit = level ? 32767.0F / level : start;
      if (limit >= start) continue;
      if (limit <= safe) { fall = i + 1; break; }
      const float allowed = (i + 1) * (start - safe) / (start - limit);
      if (allowed < fall) fall = std::max(i + 1, static_cast<std::size_t>(allowed));
    }
    for (std::size_t i = 0; i < input.size(); i += 2) {
      const std::size_t frame = i / 2 + 1;
      if (target >= start) {
        gain_ += (target - gain_) / (kEngineRate / 4);
      } else {
        const float peak_ramp = frame < fall ? start + (safe - start) * frame / fall : std::min(start, safe);
        gain_ = std::min(peak_ramp, std::max(target, start - frame * (10.0F / (kEngineRate / 50))));
      }
      for (std::size_t channel = 0; channel < 2; ++channel) {
        const float sample = std::round(input[i + channel] * gain_);
        output[i + channel] = static_cast<std::int16_t>(std::clamp(sample, -32768.0F, 32767.0F));
      }
    }
  }

 private:
  float gain_ = 1.0F;
};

}  // namespace sukut::mac

