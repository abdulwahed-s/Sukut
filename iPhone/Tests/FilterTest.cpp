// Checks the engine interface without an app.
//   FilterTest <engine folder>                      tones, timing, reset and end of stream
//   FilterTest <engine folder> <input> <output>     filters raw 48 kHz stereo 16-bit audio
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <vector>
#include "SukutFilter.h"

namespace {
using Pcm = std::vector<std::int16_t>;
constexpr double kPi = 3.14159265358979323846;

Pcm Tones(double seconds) {
  Pcm pcm(static_cast<std::size_t>(seconds * 48000) * 2);
  for (std::size_t i = 0; i < pcm.size() / 2; ++i) {
    const double t = i / 48000.0;
    const double value = 6000 * std::sin(2 * kPi * 1000 * t) + 6000 * std::sin(2 * kPi * 6000 * t);
    pcm[2 * i] = pcm[2 * i + 1] = static_cast<std::int16_t>(value);
  }
  return pcm;
}

// Level of one frequency in the left channel, relative to full scale.
double Level(const Pcm& pcm, double hz, std::size_t from, std::size_t frames) {
  double re = 0, im = 0;
  for (std::size_t i = 0; i < frames; ++i) {
    const double window = .5 - .5 * std::cos(2 * kPi * i / frames);
    const double value = pcm.at(2 * (from + i)) / 32768.0 * window;
    re += value * std::cos(2 * kPi * hz * i / 48000);
    im += value * std::sin(2 * kPi * hz * i / 48000);
  }
  return 20 * std::log10(std::max(1e-9, 4 * std::hypot(re, im) / frames));
}

// Uneven block sizes, as a page would send them.
Pcm Run(SukutFilter* filter, const Pcm& input, bool uneven) {
  Pcm result;
  const std::size_t sizes[] = {4800, 1, 959, 961, 12345, 480, 48000, 7};
  std::size_t at = 0, turn = 0;
  while (at < input.size() / 2) {
    const auto frames = std::min(uneven ? sizes[turn++ % 8] : std::size_t{24000}, input.size() / 2 - at);
    Pcm block(static_cast<std::size_t>(sukut_filter_room(static_cast<int>(frames))) * 2);
    const int got = sukut_filter_process(filter, input.data() + at * 2, static_cast<int>(frames), block.data(),
                                         static_cast<int>(block.size() / 2));
    if (got < 0) { std::cerr << "process failed\n"; std::exit(1); }
    result.insert(result.end(), block.begin(), block.begin() + got * 2);
    at += frames;
  }
  Pcm block(static_cast<std::size_t>(sukut_filter_room(0)) * 2);
  const int got = sukut_filter_finish(filter, block.data(), static_cast<int>(block.size() / 2));
  if (got < 0) { std::cerr << "finish failed\n"; std::exit(1); }
  result.insert(result.end(), block.begin(), block.begin() + got * 2);
  return result;
}

int failures = 0;
void Check(bool ok, const char* what) {
  std::cout << (ok ? "ok    " : "FAIL  ") << what << "\n";
  failures += !ok;
}
}  // namespace

int main(int argc, char** argv) {
  if (argc != 2 && argc != 4) return 2;
  char error[256];
  SukutFilter* filter = sukut_filter_create(argv[1], error, sizeof(error));
  if (!filter) { std::cerr << "create: " << error << "\n"; return 1; }

  if (argc == 4) {
    std::ifstream in(argv[2], std::ios::binary);
    const std::vector<char> bytes((std::istreambuf_iterator<char>(in)), {});
    Pcm input(bytes.size() / 4 * 2);
    std::memcpy(input.data(), bytes.data(), input.size() * 2);
    const Pcm output = Run(filter, input, false);
    std::ofstream(argv[3], std::ios::binary)
        .write(reinterpret_cast<const char*>(output.data()), static_cast<std::streamsize>(output.size() * 2));
    std::cout << "seconds=" << input.size() / 96000.0 << " work_per_20ms=" << sukut_filter_average_ms(filter) << " ms\n";
    sukut_filter_destroy(filter);
    return output.size() == input.size() ? 0 : 1;
  }

  const Pcm input = Tones(3);
  const Pcm even = Run(filter, input, false), uneven = Run(filter, input, true);
  Check(even.size() == input.size(), "same length");
  Check(even == uneven, "block size does not change the result, and a reset forgets the past");
  const double voice = Level(even, 1000, 48000, 48000) - Level(input, 1000, 48000, 48000);
  const double music = Level(even, 6000, 48000, 48000) - Level(input, 6000, 48000, 48000);
  std::cout << "1 kHz " << voice << " dB, 6 kHz " << music << " dB, " << sukut_filter_average_ms(filter) << " ms per 20 ms\n";
  if (std::getenv("SUKUT_STANDIN")) {
    Check(voice > -1 && voice < 4, "voice tone kept");
    Check(music < -40, "music tone removed");
    // The voice tone must stay in step with the input, or lips would not match.
    double same = 0, other = 0;
    for (std::size_t i = 48000; i < 96000; ++i) {
      const double t = i / 48000.0;
      same += even[2 * i] * std::sin(2 * kPi * 1000 * t);
      other += even[2 * i] * std::cos(2 * kPi * 1000 * t);
    }
    Check(same > 0 && std::abs(std::atan2(other, same)) < .1, "no delay between input and output");
    sukut_filter_set_mix(filter, 0, 0, 0);
    Check(Level(Run(filter, input, false), 6000, 48000, 48000) - Level(input, 6000, 48000, 48000) > -1, "music level can be raised");
    sukut_filter_set_mix(filter, 0, -100, 0);
  }
  Check(Run(filter, Tones(.01), false).size() == 480 * 2, "very short sound");
  Check(Run(filter, {}, false).empty(), "empty sound");
  sukut_filter_destroy(filter);
  Check(!sukut_filter_create("/nowhere", error, sizeof(error)) && error[0], "missing engine is reported");
  return failures != 0;
}
