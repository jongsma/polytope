#include "SendGate.h"
#include <cmath>
#include <cstring>

using namespace gdsp;

namespace {

/// `min(max(target, 0), 1)` with Swift's min / max (gdsp::swiftMin /
/// swiftMax), so a NaN target behaves as in FXSendGate.
inline float clamped(float t) GDSP_NONBLOCKING { return swiftMin(swiftMax(t, 0.0f), 1.0f); }

} // namespace

void SendGate::init(int32_t cap, int32_t sampleRate) {
    capacity = cap < 0 ? 0 : (cap > GDSP_MAX_FRAMES ? GDSP_MAX_FRAMES : cap);
    // FXSendGate.rampSamples: Int((Double(sampleRate) * 0.005).rounded()).
    const int64_t ramp = int64_t(std::round(double(sampleRate) * 0.005));
    rampSamples = ramp > 1 ? int32_t(ramp) : 1;
    setTarget(1.0f);
    current = 1;
    settledClosed = false;
    // One block for the three arrays; value-initialised, so every page is
    // written here, not on the audio thread.
    delete[] dryL;
    const size_t n = size_t(capacity > 0 ? capacity : 1);
    dryL = new float[3 * n]();
    dryR = dryL + n;
    gain = dryR + n;
}

SendGate::~SendGate() { delete[] dryL; }

void SendGate::setTarget(float t) GDSP_NONBLOCKING {
    int32_t bits;
    std::memcpy(&bits, &t, sizeof bits);
    gdsp_atomic_store(&target, bits);
}

float SendGate::targetValue() const GDSP_NONBLOCKING {
    const int32_t bits = gdsp_atomic_load(&target);
    float t;
    std::memcpy(&t, &bits, sizeof t);
    return t;
}

bool SendGate::begin(float *left, float *right, int32_t frames) GDSP_NONBLOCKING {
    const float t = clamped(targetValue());
    if (current == 1 && t == 1) { return false; }
    if (frames <= 0 || frames > capacity || !left || !right || !dryL) { return false; }

    // Keep the dry signal for end.
    std::memcpy(dryL, left, size_t(frames) * sizeof(float));
    std::memcpy(dryR, right, size_t(frames) * sizeof(float));

    if (current == 0 && t == 0) {
        settledClosed = true;
        for (int32_t i = 0; i < frames; ++i) { left[i] = 0; right[i] = 0; }
        return true;
    }

    settledClosed = false;
    const float unit = 1.0f / float(rampSamples);
    const float step = t > current ? unit : (t < current ? -unit : 0.0f);
    const float start = current + step;
    const float lo = swiftMin(current, t);
    const float hi = swiftMax(current, t);
    // The portable ramp: one multiply and one add per sample, then the
    // clamp as explicit comparisons (never past the target, which also
    // bounds the gain to [0, 1]). Written identically in the Swift
    // reference, FXSendGate.beginBlock (DSP/FXSendGate.swift), so both match
    // bit for bit (-ffp-contract=off keeps the multiply and add separate).
    // Pinned by FXSendGatePortableRampTests.
    for (int32_t i = 0; i < frames; ++i) {
        const float g = start + float(i) * step;
        gain[i] = g < lo ? lo : (g > hi ? hi : g);
    }
    // Land exactly on the target once the ramp is within rounding of it,
    // so the next block is settled.
    float endGain = gain[frames - 1];
    if (std::fabs(endGain - t) < 0.5f * unit) {
        endGain = t;
        gain[frames - 1] = t;
    }
    current = endGain;

    for (int32_t i = 0; i < frames; ++i) {
        left[i] = left[i] * gain[i];
        right[i] = right[i] * gain[i];
    }
    return true;
}

void SendGate::end(float *left, float *right, int32_t frames) GDSP_NONBLOCKING {
    if (frames <= 0 || frames > capacity || !left || !right || !dryL) { return; }
    if (settledClosed) {
        for (int32_t i = 0; i < frames; ++i) {
            left[i] = left[i] + dryL[i];
            right[i] = right[i] + dryR[i];
        }
        return;
    }
    for (int32_t i = 0; i < frames; ++i) {
        // (1 - g) * dry + out, written identically in the Swift reference
        // (FXSendGate.endBlock); separate multiply and add
        // (-ffp-contract=off), as Swift never fuses.
        const float w = gain[i] * -1.0f + 1.0f;
        left[i] = dryL[i] * w + left[i];
        right[i] = dryR[i] * w + right[i];
    }
}

bool SendGate::openAndSettled() const GDSP_NONBLOCKING {
    return current == 1 && clamped(targetValue()) == 1;
}

void SendGate::settle() GDSP_NONBLOCKING {
    current = clamped(targetValue());
}

extern "C" GDSPSendGate *gdsp_sendgate_create(int32_t capacity, int32_t sampleRate) {
    auto *g = new GDSPSendGate();
    g->gate.init(capacity, sampleRate);
    return g;
}

extern "C" void gdsp_sendgate_destroy(GDSPSendGate *g) { delete g; }

extern "C" void gdsp_sendgate_set_target(GDSPSendGate *g, float target) GDSP_NONBLOCKING {
    if (g) { g->gate.setTarget(target); }
}

extern "C" float gdsp_sendgate_current(const GDSPSendGate *g) GDSP_NONBLOCKING {
    return g ? g->gate.current : 1.0f;
}

extern "C" int32_t gdsp_sendgate_begin(GDSPSendGate *g, float *left, float *right, int32_t frames) GDSP_NONBLOCKING {
    return g && g->gate.begin(left, right, frames) ? 1 : 0;
}

extern "C" void gdsp_sendgate_end(GDSPSendGate *g, float *left, float *right, int32_t frames) GDSP_NONBLOCKING {
    if (g) { g->gate.end(left, right, frames); }
}

extern "C" void gdsp_sendgate_settle(GDSPSendGate *g) GDSP_NONBLOCKING {
    if (g) { g->gate.settle(); }
}
