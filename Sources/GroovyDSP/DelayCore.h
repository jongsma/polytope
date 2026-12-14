#pragma once
#include <cstring>
#include "DSPCore.h"

// Shared primitives of the C++ delays (FX to C++ item 2): line-for-line
// ports of the Swift CircularBuffer, SlewedLength, BlockRamp and the Padé
// tanh approximation, which kept the delay units bit-identical to the Swift
// effects they replaced (all deleted in post-migration clean-up A; the
// `delay` and `reverb` fixtures pin the units).

namespace gdsp::delay {

/// CircularBuffer (DSP/DSPCircularBuffer.swift). Storage is allocated and
/// touched at create (setup), never on the audio thread.
struct CircBuf {
    float *buf = nullptr;
    int64_t writePos = 0;
    int64_t capacity = 1;

    /// Setup only: `max(1, capacity)` zeroed floats.
    void init(int64_t cap) {
        capacity = cap > 1 ? cap : 1;
        buf = new float[size_t(capacity)]();
        writePos = 0;
    }
    void destroy() {
        delete[] buf;
        buf = nullptr;
    }

    void write(float v) GDSP_NONBLOCKING {
        buf[writePos] = v;
        writePos = (writePos + 1) % capacity;
    }

    /// Swift `((writePos - offset) % capacity + capacity) % capacity`.
    float read(int64_t offset) const GDSP_NONBLOCKING {
        const int64_t idx = ((writePos - offset) % capacity + capacity) % capacity;
        return buf[idx];
    }

    /// Linear read at a fractional offset (Swift `Int(offset)` truncates).
    /// Callers pass a finite offset already clamped to the buffer
    /// (Euclidean, Waveguide). Only NaN reads offset 0 (swiftInt); an
    /// infinite or huge offset, where Swift traps, is not supported: it
    /// saturates to INT64_MAX / INT64_MIN and the index arithmetic below
    /// would overflow.
    float readLinear(float offset) const GDSP_NONBLOCKING {
        const int64_t idx0 = swiftInt(offset);
        const float frac = offset - float(idx0);
        const float s0 = read(idx0);
        const float s1 = read(idx0 + 1);
        return s0 + (s1 - s0) * frac;
    }

    /// vDSP_vclr over the whole buffer, write position 0.
    void clear() GDSP_NONBLOCKING {
        std::memset(buf, 0, size_t(capacity) * sizeof(float));
        writePos = 0;
    }
};

/// SlewedLength (DSP/SlewedLength.swift).
struct Slew {
    static constexpr float kMaxStep = 0.5f;
    float current = 0;

    void reset(float v) GDSP_NONBLOCKING { current = v; }

    float next(float target, float maxStep = kMaxStep) GDSP_NONBLOCKING {
        const float d = target - current;
        if (d > maxStep) { current += maxStep; }
        else if (d < -maxStep) { current -= maxStep; }
        else { current = target; }
        return current;
    }

    bool isSettled(float target) const GDSP_NONBLOCKING { return current == target; }
};

/// Sample `i` (1-based) of an `n`-sample ramp from `start`, with
/// `step = (target - start) / float(n)`: exactly the target from `n` on,
/// so a ramp lands on its target and holds it however often it is called
/// (post-migration clean-up B, quirk 4). Nothing accumulates: each sample
/// is one multiply and one add from the block's start.
inline float rampAt(float start, float step, float target, int32_t i, int32_t n) GDSP_NONBLOCKING {
    return i >= n ? target : start + float(i) * step;
}

/// The block ramp of the delays and reverbs (the former Swift BlockRamp),
/// including the trailing-glide rule of `beginBlock` and the unprimed first
/// block. `next()` is `rampAt` of its call count since `begin`; after
/// `snap`, `land` or `reset` the count is 0 of 0, so `next()` returns the
/// value they left (an unprimed `beginBlock` snaps and its caller still
/// calls `next()` every sample).
struct Ramp {
    float current = 0;
    float target = 0;
    float start = 0;
    float step = 0;
    int32_t index = 0;
    int32_t count = 0;
    bool primed = false;
    bool rampedLast = false;
    bool lastBlockRamped = false;

    void begin(float t, int32_t frames) GDSP_NONBLOCKING {
        count = frames > 1 ? frames : 1;
        start = current;
        target = t;
        step = (t - start) / float(count);
        index = 0;
    }
    float next() GDSP_NONBLOCKING {
        current = rampAt(start, step, target, ++index, count);
        return current;
    }
    void hold(float v) GDSP_NONBLOCKING {
        current = v;
        target = v;
        start = v;
        step = 0;
        index = 0;
        count = 0;
    }
    void land() GDSP_NONBLOCKING { hold(target); }
    void snap(float v) GDSP_NONBLOCKING {
        hold(v);
        primed = true;
    }
    void reset() GDSP_NONBLOCKING {
        hold(current);
        primed = false;
        rampedLast = false;
    }
    bool beginBlock(float t, bool modulated, int32_t frames) GDSP_NONBLOCKING {
        const bool ramping = modulated || rampedLast;
        rampedLast = modulated;
        lastBlockRamped = ramping;
        if (ramping && primed) {
            begin(t, frames);
        } else {
            snap(t);
        }
        return ramping;
    }
};

/// The Padé tanh of BBDDelay / WaveguideDelay: x (27 + x^2) / (27 + 9 x^2),
/// clamped to +-1 outside +-3.
inline float tanhApprox(float x) GDSP_NONBLOCKING {
    if (x > 3) { return 1; }
    if (x < -3) { return -1; }
    const float x2 = x * x;
    return x * (27 + x2) / (27 + 9 * x2);
}

/// The block's LFO offset of `target` (NULL row reads zeros, as
/// FXModulation(storage: nil)).
inline double offset(const double *row, int32_t target) GDSP_NONBLOCKING {
    return row ? row[target] : 0.0;
}

} // namespace gdsp::delay
