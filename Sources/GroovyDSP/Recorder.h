#pragma once
#include "GroovyDSP.h"
#include <atomic>
#include <cstdint>

namespace gdsp {

/// Live recording ring: a single-producer (the audio thread) /
/// single-consumer (the writer queue) lock-free planar stereo ring. The
/// counters are uint32_t frame counts that wrap at 2^32 (about 27 h at
/// 44.1 kHz). All arithmetic on them is modulo 2^32: the fill level is the
/// unsigned difference `write - read`, exact across the wrap because it
/// never exceeds the capacity, and the capacity (a power of two, at most
/// 2^30) divides 2^32, so `counter & mask` is the index on both sides of
/// the wrap. Nothing compares two counters with `<`. (The API has no way
/// to seed the counters, so the wrap is argued here rather than tested.) Control (`requested`, overflow clear, gain) comes
/// from the consumer thread. Storage is allocated at create time only.
struct Recorder {
    alignas(64) std::atomic<uint32_t> write{0};   // producer stores, consumer loads
    alignas(64) std::atomic<uint32_t> read{0};    // consumer stores, producer loads
    alignas(64) std::atomic<int32_t> requested{0};
    std::atomic<int32_t> overflowed{0};
    std::atomic<int32_t> stopAcks{0};             // tests only (the controller cuts at the write counter)
    std::atomic<uint32_t> gainBits{0x3f800000u};  // 1.0f
    std::atomic<int64_t> captured{0};             // producer writes (relaxed), tests read
    float *left = nullptr;
    float *right = nullptr;
    uint32_t capacity = 0;
    uint32_t mask = 0;
    bool capturing = false;                        // producer only

    void capture(const float *l, const float *r, int32_t frames) GDSP_NONBLOCKING;
    int32_t readInto(float *l, float *r, int32_t maxFrames) GDSP_NONBLOCKING;
};

static_assert(std::atomic<uint32_t>::is_always_lock_free, "recorder counters must be lock-free");
static_assert(std::atomic<int64_t>::is_always_lock_free, "recorder frame count must be lock-free");

} // namespace gdsp

struct GDSPRecorder {
    gdsp::Recorder r;
};
