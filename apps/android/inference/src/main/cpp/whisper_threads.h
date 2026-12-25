#pragma once

// Keep the established four-worker policy, but never oversubscribe a
// smaller OS-assigned CPU set (for example, an Android background cpuset).
#include <sched.h>
#include <unistd.h>

constexpr int kat_whisper_thread_count(long available) noexcept {
    return available <= 0 ? 1 : (available < 4 ? static_cast<int>(available) : 4);
}

inline int kat_whisper_threads() noexcept {
#if defined(__linux__)
    cpu_set_t allowed;
    CPU_ZERO(&allowed);
    if (sched_getaffinity(0, sizeof(allowed), &allowed) == 0) {
        const int count = CPU_COUNT(&allowed);
        if (count > 0) return kat_whisper_thread_count(count);
    }
#endif
    return kat_whisper_thread_count(sysconf(_SC_NPROCESSORS_ONLN));
}
