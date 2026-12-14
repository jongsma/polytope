#pragma once
#include "DSPCore.h"
#include "PortableMath.h"

// The Swift-exact biquad (FX to C++ item 4, ruling 12): BiquadFilter
// (DSP/DSPFilters.swift) line for line, shared by the Modal reverb and the
// master stages. Zero coefficients and state at init (as BiquadFilter()),
// Swift's Float.pi (kSwiftPi), Swift min / max (swiftMin / swiftMax, same
// argument order), the 0.49 Nyquist safety and the factories' arithmetic in
// Swift's order (-ffp-contract=off). In every factory sin and cos of w0 are
// the portable ones (PortableMath.h, post-migration clean-up B; before,
// Darwin fused the pair into __sincosf_stret), so the coefficients are the
// same bits on every platform; `pow(10, x)` of the peak and the shelf is
// `portableExp10` (ruling 7 (d)).
// Pinned by MasterFixtureTests.biquadCoefficientsPinned
// (the Swift high shelf is test support now,
// Tests/GroovyBoxTests/Support/BiquadTestSupport.swift).
//
// DSPCore.h's Biquad (float(M_PI), fmin) stays for the engines.

namespace gdsp {

struct SwiftBiquad {
    float b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    float x1 = 0, x2 = 0, y1 = 0, y2 = 0;

    /// Const.nyquistSafety.
    static constexpr float kNyquistSafety = 0.49f;
    /// Const.butterworthQ.
    static constexpr float kButterworthQ = 0.707f;

    /// BiquadFilter.processSample.
    float process(float x0) GDSP_NONBLOCKING {
        const float y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x0;
        y2 = y1; y1 = y0;
        return y0;
    }

    /// BiquadFilter.processInPlace.
    void processInPlace(float *buf, int32_t count) GDSP_NONBLOCKING {
        for (int32_t i = 0; i < count; ++i) { buf[i] = process(buf[i]); }
    }

    /// BiquadFilter.reset: state only, coefficients kept.
    void reset() GDSP_NONBLOCKING {
        x1 = 0; x2 = 0; y1 = 0; y2 = 0;
    }

    /// Coefficients only, state kept (the former Swift
    /// BiquadFilter.updateCoefficients(from:)).
    void updateCoefficients(const SwiftBiquad &o) GDSP_NONBLOCKING {
        b0 = o.b0; b1 = o.b1; b2 = o.b2;
        a1 = o.a1; a2 = o.a2;
    }

    /// BiquadFilter.lowpass(cutoff:sampleRate:q:).
    static SwiftBiquad lowpass(float cutoff, float sampleRate, float q = kButterworthQ) GDSP_NONBLOCKING {
        SwiftBiquad f;
        const float w0 = 2 * kSwiftPi * swiftMin(cutoff, sampleRate * kNyquistSafety) / sampleRate;
        const float alpha = portableSin(w0) / (2 * q);
        const float cosw0 = portableCos(w0);
        const float a0 = 1 + alpha;
        f.b0 = ((1 - cosw0) / 2) / a0;
        f.b1 = (1 - cosw0) / a0;
        f.b2 = ((1 - cosw0) / 2) / a0;
        f.a1 = (-2 * cosw0) / a0;
        f.a2 = (1 - alpha) / a0;
        return f;
    }

    /// BiquadFilter.highpass(cutoff:sampleRate:q:).
    static SwiftBiquad highpass(float cutoff, float sampleRate, float q = kButterworthQ) GDSP_NONBLOCKING {
        SwiftBiquad f;
        const float w0 = 2 * kSwiftPi * swiftMin(cutoff, sampleRate * kNyquistSafety) / sampleRate;
        const float alpha = portableSin(w0) / (2 * q);
        const float cosw0 = portableCos(w0);
        const float a0 = 1 + alpha;
        f.b0 = ((1 + cosw0) / 2) / a0;
        f.b1 = (-(1 + cosw0)) / a0;
        f.b2 = ((1 + cosw0) / 2) / a0;
        f.a1 = (-2 * cosw0) / a0;
        f.a2 = (1 - alpha) / a0;
        return f;
    }

    /// BiquadFilter.bandpass(center:bandwidth:sampleRate:).
    static SwiftBiquad bandpass(float center, float bandwidth, float sampleRate) GDSP_NONBLOCKING {
        SwiftBiquad f;
        const float w0 = 2 * kSwiftPi * swiftMin(center, sampleRate * kNyquistSafety) / sampleRate;
        const float bw = swiftMax(bandwidth, 0.1f);
        const float q = center / bw;
        const float alpha = portableSin(w0) / (2 * swiftMax(q, 0.1f));
        const float a0 = 1 + alpha;
        f.b0 = alpha / a0;
        f.b1 = 0;
        f.b2 = -alpha / a0;
        f.a1 = (-2 * portableCos(w0)) / a0;
        f.a2 = (1 - alpha) / a0;
        return f;
    }

    /// BiquadFilter.peak(freq:gain_dB:q:sampleRate:).
    static SwiftBiquad peak(float freq, float gainDb, float q, float sampleRate) GDSP_NONBLOCKING {
        SwiftBiquad f;
        const float A = portableExp10(gainDb / 40);
        const float w0 = 2 * kSwiftPi * swiftMin(freq, sampleRate * kNyquistSafety) / sampleRate;
        const float alpha = portableSin(w0) / (2 * q);
        const float cosw0 = portableCos(w0);
        const float a0 = 1 + alpha / A;
        f.b0 = (1 + alpha * A) / a0;
        f.b1 = (-2 * cosw0) / a0;
        f.b2 = (1 - alpha * A) / a0;
        f.a1 = (-2 * cosw0) / a0;
        f.a2 = (1 - alpha / A) / a0;
        return f;
    }

    /// BiquadFilter.highShelf(freq:gain_dB:q:sampleRate:) (now test support).
    static SwiftBiquad highShelf(float freq, float gainDb, float q, float sampleRate) GDSP_NONBLOCKING {
        SwiftBiquad f;
        const float A = portableExp10(gainDb / 40);
        const float w0 = 2 * kSwiftPi * swiftMin(freq, sampleRate * kNyquistSafety) / sampleRate;
        const float alpha = portableSin(w0) / (2 * q);
        const float cosw0 = portableCos(w0);
        const float sqA = std::sqrt(A);
        const float a0 = (A + 1) - (A - 1) * cosw0 + 2 * sqA * alpha;
        f.b0 = A * ((A + 1) + (A - 1) * cosw0 + 2 * sqA * alpha) / a0;
        f.b1 = -2 * A * ((A - 1) + (A + 1) * cosw0) / a0;
        f.b2 = A * ((A + 1) + (A - 1) * cosw0 - 2 * sqA * alpha) / a0;
        f.a1 = 2 * ((A - 1) - (A + 1) * cosw0) / a0;
        f.a2 = ((A + 1) - (A - 1) * cosw0 - 2 * sqA * alpha) / a0;
        return f;
    }
};

} // namespace gdsp
