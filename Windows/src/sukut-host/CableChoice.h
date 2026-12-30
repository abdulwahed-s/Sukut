#pragma once
#include <algorithm>
#include <cctype>
#include <optional>
#include <string>
#include <string_view>
#include <vector>
#include "sukut-host/Engine.h"

namespace sukut::host {
struct CablePair { std::string source, capture; };

inline bool SameText(std::string_view a, std::string_view b) {
  return a.size() == b.size() && std::equal(a.begin(), a.end(), b.begin(), [](unsigned char x, unsigned char y) { return std::tolower(x) == std::tolower(y); });
}

// The same choice as the window's CableChoice.cs. The engine marks the devices
// it accepts, so a device it would refuse is never chosen or saved. No pair
// means "wait": nothing is changed while Windows is still adding its devices.
inline std::optional<CablePair> ChooseCable(const std::vector<EngineStatus::Endpoint>& endpoints, const std::string& saved_source, const std::string& saved_capture) {
  using Endpoint = EngineStatus::Endpoint;
  const auto match = [&](const Endpoint& source) -> const Endpoint* {
    const Endpoint* first = nullptr;
    for (const auto& e : endpoints)
      if (e.flow == 0 && !e.cable.empty() && SameText(e.cable, source.cable)) {
        if (e.id == saved_capture) return &e;
        if (!first) first = &e;
      }
    return first;
  };
  const Endpoint* best = nullptr;
  int best_rank = 0;
  for (const auto& e : endpoints) {
    if (e.flow != 1 || e.cable.empty() || !match(e)) continue;
    const int rank = e.id == saved_source ? 4 : e.own_cable ? 3 : e.name.starts_with("CABLE Input") ? 2 : 1;
    if (rank > best_rank) { best = &e; best_rank = rank; }
  }
  if (!best) return {};
  return CablePair{best->id, match(*best)->id};
}

// Errors that another look at the devices can solve.
inline bool IsCableFault(const std::string& error) {
  for (const char* part : {"virtual pair", "adapter pairing", "VB-CABLE input", "VB-CABLE output"})
    if (error.find(part) != std::string::npos) return true;
  return false;
}
}  // namespace sukut::host
