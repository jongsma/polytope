#include "Recorder.h"
#include <bit>
#include <new>

using namespace gdsp;

// The producer side of live recording. `capture` runs on the audio thread
// after the master chain and soft clip: it copies one block, times the
// master gain, into the ring, all or nothing. It never writes the output.

void Recorder::capture(const float *l, const float *r, int32_t frames) GDSP_NONBLOCKING {
    if (frames <= 0) { return; }
    const bool want = requested.load(std::memory_order_acquire) == 1;
    if (!capturing) {
        if (!want || overflowed.load(std::memory_order_acquire) != 0) { return; }
        capturing = true;
    }
    if (!want) {
        capturing = false;
        stopAcks.store(stopAcks.load(std::memory_order_relaxed) + 1, std::memory_order_release);
        return;
    }
    const uint32_t w = write.load(std::memory_order_relaxed);
    const uint32_t used = w - read.load(std::memory_order_acquire);
    const uint32_t n = uint32_t(frames);
    if (capacity - used < n) {
        overflowed.store(1, std::memory_order_release);
        capturing = false;
        stopAcks.store(stopAcks.load(std::memory_order_relaxed) + 1, std::memory_order_release);
        return;
    }
    const float g = std::bit_cast<float>(gainBits.load(std::memory_order_relaxed));
    const uint32_t start = w & mask;
    const uint32_t first = n < capacity - start ? n : capacity - start;
    for (uint32_t i = 0; i < first; ++i) {
        left[start + i] = l[i] * g;
        right[start + i] = r[i] * g;
    }
    for (uint32_t i = first; i < n; ++i) {
        left[i - first] = l[i] * g;
        right[i - first] = r[i] * g;
    }
    captured.store(captured.load(std::memory_order_relaxed) + frames, std::memory_order_relaxed);
    write.store(w + n, std::memory_order_release);
}

int32_t Recorder::readInto(float *l, float *r, int32_t maxFrames) GDSP_NONBLOCKING {
    if (maxFrames <= 0) { return 0; }
    const uint32_t w = write.load(std::memory_order_acquire);
    const uint32_t rd = read.load(std::memory_order_relaxed);
    const uint32_t avail = w - rd;
    const uint32_t n = avail < uint32_t(maxFrames) ? avail : uint32_t(maxFrames);
    if (n == 0) { return 0; }
    const uint32_t start = rd & mask;
    const uint32_t first = n < capacity - start ? n : capacity - start;
    __builtin_memcpy(l, left + start, first * sizeof(float));
    __builtin_memcpy(r, right + start, first * sizeof(float));
    if (n > first) {
        __builtin_memcpy(l + first, left, (n - first) * sizeof(float));
        __builtin_memcpy(r + first, right, (n - first) * sizeof(float));
    }
    read.store(rd + n, std::memory_order_release);
    return int32_t(n);
}

extern "C" GDSPRecorder *gdsp_rec_create(int32_t capacityFrames) {
    // A power of two, at least 2 and at most 2^30 (counters wrap at 2^32).
    uint32_t cap = 2;
    const uint32_t want = capacityFrames > 2 ? uint32_t(capacityFrames) : 2u;
    while (cap < want && cap < (1u << 30)) { cap <<= 1; }
    auto *h = new GDSPRecorder();
    h->r.capacity = cap;
    h->r.mask = cap - 1;
    h->r.left = new float[cap]();
    h->r.right = new float[cap]();
    return h;
}

extern "C" void gdsp_rec_destroy(GDSPRecorder *h) {
    if (h == nullptr) { return; }
    delete[] h->r.left;
    delete[] h->r.right;
    delete h;
}

extern "C" void gdsp_rec_capture(GDSPRecorder *h, const float *left, const float *right,
                                 int32_t frames) GDSP_NONBLOCKING {
    h->r.capture(left, right, frames);
}

extern "C" void gdsp_rec_set_gain(GDSPRecorder *h, float gain) GDSP_NONBLOCKING {
    h->r.gainBits.store(std::bit_cast<uint32_t>(gain), std::memory_order_relaxed);
}

extern "C" void gdsp_rec_request(GDSPRecorder *h, int32_t on) GDSP_NONBLOCKING {
    h->r.requested.store(on != 0 ? 1 : 0, std::memory_order_release);
}

extern "C" int32_t gdsp_rec_requested(const GDSPRecorder *h) GDSP_NONBLOCKING {
    return h->r.requested.load(std::memory_order_acquire);
}

extern "C" int32_t gdsp_rec_stop_acks(const GDSPRecorder *h) GDSP_NONBLOCKING {
    return h->r.stopAcks.load(std::memory_order_acquire);
}

extern "C" int32_t gdsp_rec_overflowed(const GDSPRecorder *h) GDSP_NONBLOCKING {
    return h->r.overflowed.load(std::memory_order_acquire);
}

extern "C" void gdsp_rec_clear_overflow(GDSPRecorder *h) GDSP_NONBLOCKING {
    h->r.overflowed.store(0, std::memory_order_release);
}

extern "C" int32_t gdsp_rec_capacity(const GDSPRecorder *h) GDSP_NONBLOCKING {
    return int32_t(h->r.capacity);
}

extern "C" int32_t gdsp_rec_available(const GDSPRecorder *h) GDSP_NONBLOCKING {
    const uint32_t w = h->r.write.load(std::memory_order_acquire);
    return int32_t(w - h->r.read.load(std::memory_order_acquire));
}

extern "C" uint32_t gdsp_rec_write_counter(const GDSPRecorder *h) GDSP_NONBLOCKING {
    return h->r.write.load(std::memory_order_acquire);
}

extern "C" uint32_t gdsp_rec_read_counter(const GDSPRecorder *h) GDSP_NONBLOCKING {
    return h->r.read.load(std::memory_order_acquire);
}

extern "C" int32_t gdsp_rec_read(GDSPRecorder *h, float *left, float *right,
                                 int32_t maxFrames) GDSP_NONBLOCKING {
    return h->r.readInto(left, right, maxFrames);
}

extern "C" void gdsp_rec_discard(GDSPRecorder *h) GDSP_NONBLOCKING {
    h->r.read.store(h->r.write.load(std::memory_order_acquire), std::memory_order_release);
}

extern "C" int64_t gdsp_rec_captured_frames(const GDSPRecorder *h) GDSP_NONBLOCKING {
    return h->r.captured.load(std::memory_order_relaxed);
}
