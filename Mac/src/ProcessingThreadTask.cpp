#include "realtime/ProcessingThreadTask.h"
#include <cerrno>
#include <ctime>
#include <pthread.h>
#include <pthread/qos.h>

namespace cleanwave {
// This worker is created by the shared pipeline. Never reconfigure a Core Audio
// callback thread or the priority of the host process. QoS is best-effort.
ProcessingThreadTask::ProcessingThreadTask(bool enabled) {
  snapshot_.requested = enabled;
  if (!enabled) return;
  handle_ = pthread_override_qos_class_start_np(pthread_self(), QOS_CLASS_USER_INITIATED, 0);
  snapshot_.high_qos = handle_ != nullptr;
  if (!handle_) snapshot_.qos_error = static_cast<std::uint32_t>(errno);
}

ProcessingThreadTask::~ProcessingThreadTask() {
  if (handle_) pthread_override_qos_class_end_np(static_cast<pthread_override_t>(handle_));
}

ThreadCpuSample ReadThreadCpuTime() noexcept {
  timespec now{};
  if (clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now) != 0) return {};
  return {static_cast<std::uint64_t>(now.tv_sec) * 1000000000ULL +
          static_cast<std::uint64_t>(now.tv_nsec), true};
}

// RealtimeKit is Linux-specific.
void SetPriorityRequest(PriorityRequest) noexcept {}
}  // namespace cleanwave
