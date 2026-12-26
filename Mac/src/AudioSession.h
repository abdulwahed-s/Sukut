#pragma once

#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>

#include "live/OptimizedMix.h"

namespace sukut::mac {

struct Device {
  std::string id;
  std::string name;
};

struct Source {
  std::uint32_t id;
  std::string name;
};

struct Settings {
  std::filesystem::path engine;
  int mode = 1;
  int buffering = 3;
  int cpu_saving = 0;
  int background_db = 0;
  int amplification_db = 0;
  cleanwave::OptimizedMix mix;
  std::uint32_t source_id = 0;  // all system audio when zero
  std::string output_uid;      // system default when empty
};

struct Health {
  bool active = false;
  bool output_changed = false;
  std::string failure{};
  // Filtering continues. The person should read this, for example because
  // macOS gives silence instead of an error when permission is missing.
  std::string warning{};
  // Real sound has arrived and filtered sound has been played since Start.
  bool heard = false;
};

// All session controls run on one serial queue. The Core Audio callbacks and
// the shared engine workers communicate through fixed-capacity audio buffers.
class AudioSession {
 public:
  AudioSession();
  ~AudioSession();
  AudioSession(const AudioSession&) = delete;
  AudioSession& operator=(const AudioSession&) = delete;
  void Start(const Settings& settings);
  void Stop() noexcept;
  void SetMix(const Settings& settings);
  Health Check() const;
  static std::vector<Device> Outputs();
  static std::vector<Source> Sources();

 private:
  struct State;
  std::unique_ptr<State> state_;
};

}  // namespace sukut::mac

