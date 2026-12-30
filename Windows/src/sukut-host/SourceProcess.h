#pragma once
#include <windows.h>
#include <cstdint>
#include <filesystem>
#include <string>
#include "sukut-host/Common.h"

namespace sukut::host {
// When a program started. Windows gives old numbers to new programs, so the
// number alone cannot tell whether the chosen app still runs. Empty: it ended.
inline std::string ProcessStarted(std::uint32_t pid) {
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, pid);
  if (!process) return GetLastError() == ERROR_ACCESS_DENIED ? "?" : "";
  FILETIME created{}, ended{}, kernel{}, user{};
  std::string result;
  if (WaitForSingleObject(process, 0) == WAIT_TIMEOUT && GetProcessTimes(process, &created, &ended, &kernel, &user))
    result = std::to_string((static_cast<std::uint64_t>(created.dwHighDateTime) << 32) | created.dwLowDateTime);
  CloseHandle(process);
  return result;
}
// Older versions saved no start time; then the number has to be enough.
inline bool SourceRuns(std::uint32_t pid, const std::string& started) {
  const auto now = ProcessStarted(pid);
  return !now.empty() && (started.empty() || started == "?" || now == "?" || now == started);
}
inline std::string ProgramName(std::uint32_t pid) {
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return {};
  std::wstring path(32768, L'\0'); DWORD size = static_cast<DWORD>(path.size());
  const BOOL okay = QueryFullProcessImageNameW(process, 0, path.data(), &size);
  CloseHandle(process);
  if (!okay) return {};
  path.resize(size);
  return Narrow(std::filesystem::path(path).stem().wstring());
}
}  // namespace sukut::host
