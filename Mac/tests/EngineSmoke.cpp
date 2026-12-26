// No capture, files or network output. Run the same sealed assets as the app.
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <iostream>
#include <memory>
#include "live/AudioBuffering.h"
#include "live/OptimizedMix.h"
#include "realtime/RealtimeCleaner.h"

int main(int argc, char** argv) {
  using namespace cleanwave;
  if (argc != 2) return 2;
  const std::filesystem::path dir(argv[1]);
  for (int level : {0, 1, 4, 2, 3}) {
    const auto buffer = AudioBuffering::ForLevel(level == 3 ? 1 : level);
    RealtimeCleaner engine(dir/"separator.tflite", dir/"window_576_q15.bin",
                           dir/"window_960_q15.bin", true,
                           std::chrono::milliseconds(buffer.burst_ms), true);
    auto cpu = std::make_shared<std::atomic<int>>(0);
    engine.SetCpuControl(cpu);
    int selected = level;
    if (level == 3) {
      selected = engine.CalibrateWindows();
      if (selected != 1 && selected != 4 && selected != 2) return 3;
    }
    engine.EnableEfficiency(true);
    engine.Configure({0,-100,0,100,0}, true);
    if (!engine.Warmup({})) return 4;
    AudioLevel::PcmHop input{}, output{};
    std::array<std::int16_t, StreamingDsp::kFirstInputFrames*2> first{};
    first.fill(600);
    engine.Process(first, true, output);
    int peak = 0;
    for (int j = 0; j < 80; ++j) {
      cpu->store(j / 20);
      for (size_t i = 0; i < input.size(); ++i)
        input[i] = static_cast<std::int16_t>(5000 * std::sin(.051 * (i/2 + j*input.size()/2)));
      engine.Process(input, false, output);
      for (const auto sample : output) peak = std::max(peak, std::abs(int(sample)));
    }
    const auto report = engine.Snapshot();
    std::cout << "level=" << level << " resolved=" << selected << " inference="
              << report.ai_runs << " reuse=" << report.mask_reuses << " peak=" << peak
              << " fallbacks=" << report.fallbacks << std::endl;
    if (!peak || !report.ai_runs || (level != 3 && !report.mask_reuses)) return 5;
  }
  return 0;
}