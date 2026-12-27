#include "SukutFilter.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <exception>
#include <filesystem>
#include <vector>

#include "dsp/AudioLevel.h"
#include "dsp/OfflineCleaner.h"
#include "dsp/StreamingDsp.h"

using cleanwave::AudioLevel;
using cleanwave::OfflineCleaner;
using cleanwave::StreamingDsp;

// The page hands over sound before it is heard, so there is no live deadline.
// This uses the shared engine directly and leaves out the desktop recovery
// logic, which goes silent when a live computer falls behind.
struct SukutFilter {
  explicit SukutFilter(const std::filesystem::path& folder)
      : dsp(folder / "separator.tflite", folder / "window_576_q15.bin", folder / "window_960_q15.bin") {
    dsp.SetHighBandGuard(true);
    level.SetReductionPercent(100);
    waiting.reserve((StreamingDsp::kFirstInputFrames + StreamingDsp::kHopFrames) * 2);
    decoded.resize(StreamingDsp::kFirstInputFrames * 2);
    Reset();
  }

  void Reset() {
    dsp.ResetAll();
    level.ResetStreamState();
    waiting.clear();
    received = written = 0;
    first = true;
  }

  // Runs one step once enough input is waiting.
  bool Step(std::vector<std::int16_t>& output) {
    const std::size_t need = (first ? StreamingDsp::kFirstInputFrames : StreamingDsp::kHopFrames) * 2;
    if (waiting.size() < need) return false;
    const auto start = std::chrono::steady_clock::now();
    const auto input = std::span(decoded).first(need);
    cleanwave::DecodeStereoPcm16(std::span<const std::int16_t>(waiting).first(need), input);
    dsp.SetCpuSavings(first ? 0 : cpu_saving);
    dsp.Process(input, first, true, voice, music, background, dry, wet);
    if (first) level.ResetAmount();
    level.Render(dry, wet, hop, false);
    waiting.erase(waiting.begin(), waiting.begin() + static_cast<std::ptrdiff_t>(need));
    first = false;
    output.insert(output.end(), hop.begin(), hop.end());
    busy += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    ++steps;
    return true;
  }

  StreamingDsp dsp;
  AudioLevel level;
  std::vector<std::int16_t> waiting, ready;
  std::vector<float> decoded;
  StreamingDsp::HopStereo dry{}, wet{};
  AudioLevel::PcmHop hop{};
  int voice = OfflineCleaner::DbToQ12(0), music = OfflineCleaner::DbToQ12(-100), background = OfflineCleaner::DbToQ12(0);
  int cpu_saving = 0;
  std::uint64_t received = 0, written = 0, steps = 0;  // frames since the last reset, steps since creation
  double busy = 0;
  bool first = true;
};

namespace {
int Deliver(SukutFilter& filter, std::int16_t* output, int room) {
  const auto frames = filter.ready.size() / 2;
  if (room < 0 || frames > static_cast<std::size_t>(room)) return -1;
  std::copy(filter.ready.begin(), filter.ready.end(), output);
  filter.written += frames;
  filter.ready.clear();
  return static_cast<int>(frames);
}
}  // namespace

SukutFilter* sukut_filter_create(const char* folder, char* error, size_t error_size) {
  if (error && error_size) error[0] = 0;
  try {
    if (!folder) throw std::runtime_error("the engine folder is missing");
    return new SukutFilter(folder);
  } catch (const std::exception& problem) {
    if (error && error_size) std::snprintf(error, error_size, "%s", problem.what());
  }
  return nullptr;
}

void sukut_filter_destroy(SukutFilter* filter) { delete filter; }

void sukut_filter_set_mix(SukutFilter* filter, int voice_db, int music_db, int background_db) {
  if (!filter) return;
  filter->voice = OfflineCleaner::DbToQ12(voice_db);
  filter->music = OfflineCleaner::DbToQ12(music_db);
  filter->background = OfflineCleaner::DbToQ12(background_db);
}

void sukut_filter_set_cpu_saving(SukutFilter* filter, int level) {
  if (filter) filter->cpu_saving = std::clamp(level, 0, 3);
}

void sukut_filter_reset(SukutFilter* filter) {
  if (filter) filter->Reset();
}

int sukut_filter_room(int input_frames) {
  return std::max(input_frames, 0) + static_cast<int>(StreamingDsp::kFirstInputFrames + StreamingDsp::kHopFrames);
}

int sukut_filter_process(SukutFilter* filter, const int16_t* input, int frames, int16_t* output, int room) {
  if (!filter || !input || !output || frames < 0) return -1;
  try {
    filter->ready.clear();
    filter->waiting.insert(filter->waiting.end(), input, input + static_cast<std::size_t>(frames) * 2);
    filter->received += static_cast<std::uint64_t>(frames);
    while (filter->Step(filter->ready)) {}
    return Deliver(*filter, output, room);
  } catch (const std::exception&) {
    filter->Reset();
    return -1;
  }
}

int sukut_filter_finish(SukutFilter* filter, int16_t* output, int room) {
  if (!filter || !output) return -1;
  try {
    filter->ready.clear();
    const auto missing = filter->received - filter->written;
    while (filter->ready.size() / 2 < missing) {
      filter->waiting.resize((filter->first ? StreamingDsp::kFirstInputFrames : StreamingDsp::kHopFrames) * 2, 0);
      filter->Step(filter->ready);
    }
    filter->ready.resize(static_cast<std::size_t>(missing) * 2);
    const int frames = Deliver(*filter, output, room);
    filter->Reset();
    return frames;
  } catch (const std::exception&) {
    filter->Reset();
    return -1;
  }
}

double sukut_filter_average_ms(const SukutFilter* filter) {
  return filter && filter->steps ? filter->busy / static_cast<double>(filter->steps) : 0;
}
