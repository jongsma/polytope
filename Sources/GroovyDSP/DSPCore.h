#pragma once
#include <cmath>
#include <cstdint>
#include "GroovyDSP.h"

namespace gdsp {

/// SplitMix64 generator. The seed is hashed first (see the constructor),
/// so the stream does not match the Swift SplitMix64 and need not.
struct Rng {
    uint64_t state;
    /// The seed goes through the SplitMix64 finaliser first. Seeding with the
    /// raw value would make adjacent seeds shifted copies of one stream,
    /// because next() steps the state by the same golden-ratio constant.
    explicit Rng(uint64_t seed = 0) GDSP_NONBLOCKING : state(mix(seed + 0x9E3779B97F4A7C15ull)) {}
    static uint64_t mix(uint64_t z) GDSP_NONBLOCKING {
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return z ^ (z >> 31);
    }
    uint64_t next() GDSP_NONBLOCKING {
        state += 0x9E3779B97F4A7C15ull;
        uint64_t z = state;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return z ^ (z >> 31);
    }
    /// Uniform in [-1, 1].
    float bipolar() GDSP_NONBLOCKING {
        return float((next() >> 40) * (1.0 / double(1ull << 24))) * 2.0f - 1.0f;
    }
};

/// Direct-form-I biquad with the coefficient formulas of the Swift
/// BiquadFilter. Coefficient updates keep state (no clicks on sweeps).
struct Biquad {
    float b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    float x1 = 0, x2 = 0, y1 = 0, y2 = 0;

    void reset() GDSP_NONBLOCKING { x1 = x2 = y1 = y2 = 0; }

    void setHighpass(float cutoff, float sr, float q = 0.707f) GDSP_NONBLOCKING {
        float w0 = 2.0f * float(M_PI) * std::fmin(cutoff, sr * 0.49f) / sr;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = ((1.0f + cosw0) / 2.0f) / a0;
        b1 = (-(1.0f + cosw0)) / a0;
        b2 = ((1.0f + cosw0) / 2.0f) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    void setBandpass(float center, float bandwidth, float sr) GDSP_NONBLOCKING {
        float w0 = 2.0f * float(M_PI) * std::fmin(center, sr * 0.49f) / sr;
        float bw = std::fmax(bandwidth, 0.1f);
        float q = center / bw;
        float alpha = std::sin(w0) / (2.0f * std::fmax(q, 0.1f));
        float a0 = 1.0f + alpha;
        b0 = alpha / a0;
        b1 = 0;
        b2 = -alpha / a0;
        a1 = (-2.0f * std::cos(w0)) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    float process(float x0) GDSP_NONBLOCKING {
        float y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x0;
        y2 = y1; y1 = y0;
        return y0;
    }
};

/// Per-sample port of the Swift asymmetricSaturation(drive:, asymmetry: 0).
inline float saturate(float s, float drive) GDSP_NONBLOCKING {
    float d = std::fmax(drive, 0.01f);
    float hardness = std::fmin(std::fmax((d - 1.5f) / 3.0f, 0.0f), 0.7f);
    float x = s * d;
    float soft = std::tanh(x);
    float hard = std::fmax(-1.0f, std::fmin(1.0f, x));
    float y = soft * (1.0f - hardness) + hard * hardness;
    float denom = std::tanh(d) * (1.0f - hardness) + std::fmin(d, 1.0f) * hardness + 0.0001f;
    return y / denom;
}

/// Knob-space modulation, same math as Swift ParamCurve + ModTarget.modulated.
inline float modulated(float base, double offset, float lo, float hi, float curve) GDSP_NONBLOCKING {
    if (offset == 0.0) { return base; }
    double span = double(hi) - double(lo);
    if (!(span > 0)) { return base; }
    double lin = (double(base) - lo) / span;
    lin = lin < 0 ? 0 : (lin > 1 ? 1 : lin);
    double n = curve == 1.0f ? lin : std::pow(lin, 1.0 / curve);
    n += offset;
    n = n < 0 ? 0 : (n > 1 ? 1 : n);
    double shaped = curve == 1.0f ? n : std::pow(n, double(curve));
    return float(lo + shaped * span);
}

} // namespace gdsp
