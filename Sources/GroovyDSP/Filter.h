#pragma once
#include "DSPCore.h"

namespace gdsp {

/// Nonlinear trapezoidal (zero-delay-feedback) state-variable filter, one
/// channel at the oversampled rate. Damping k = 2R plus an amplitude-
/// dependent term, linearised with the previous sample's band output, so
/// loud resonance compresses and self-oscillation settles at a stable
/// level (plan ruling 2). Double state for low cutoffs (research item 9).
struct SvfState {
    static constexpr double kLoopHeadroom = 2.5;  // band level where the damping term grows
    static constexpr double kNlDamp = 1.85;       // extra damping at full saturation

    double s1 = 0, s2 = 0, sigma = 1;

    struct Out { double lp, bp, hp; };

    Out tick(double v0, double g, double r) GDSP_NONBLOCKING {
        const double k = 2.0 * r + 2.0 * kNlDamp * (1.0 - sigma);
        const double v1 = (g * (v0 - s2) + s1) / (1.0 + g * (k + g));
        const double v2 = g * v1 + s2;
        const double hp = v0 - k * v1 - v2;
        s1 = 2.0 * v1 - s1;
        s2 = 2.0 * v2 - s2;
        sigma = tanhXdX(v1 / kLoopHeadroom);
        return {v2, v1, hp};
    }
    void reset() GDSP_NONBLOCKING { s1 = 0; s2 = 0; sigma = 1; }
    bool finite() const GDSP_NONBLOCKING { return std::isfinite(s1) && std::isfinite(s2); }
};

/// RES knob (0.5...20) -> SVF damping R. 0.5...10 is today's Q exactly
/// (R = 1/(2q)); 10...20 runs R from 0.05 to -0.01, so the top of the knob
/// self-oscillates from the dither (plan ruling 1).
inline float svfDamping(float q) GDSP_NONBLOCKING {
    q = std::fmin(std::fmax(q, 0.5f), 20.0f);
    if (q <= 10.0f) { return 1.0f / (2.0f * q); }
    return 0.05f - 0.006f * (q - 10.0f);
}

struct FilterChannel {
    SvfState svf[2];
    Halfband2x hb[2];
    Rng dither;
    bool primed = false;
    float logHz = 0, r = 0, drive = 0;
    int type = 0, prevType = 0, typeFade = 0;
    bool on = false;
    float onGain = 0;
    float dcLp[2] = {0, 0};                // drive DC blocker state, one per side
    float adaaU1[2] = {0, 0};              // drive ADAA history: last saturator argument per side
    // ADAA cache per side: F(adaaU1 + adaaB1) = ln cosh, valid only while
    // adaaF1Ok and the current bias equals adaaB1 (bias ramps miss it).
    double adaaF1[2] = {0, 0};
    float adaaB1[2] = {0, 0};
    bool adaaF1Ok[2] = {false, false};

    void resetDsp() GDSP_NONBLOCKING {
        for (int s = 0; s < 2; ++s) {
            svf[s].reset(); hb[s].reset(); dcLp[s] = 0; adaaU1[s] = 0;
            adaaF1[s] = 0; adaaB1[s] = 0; adaaF1Ok[s] = false;
        }
    }
};

} // namespace gdsp

struct GDSPFilterBank {
    float sampleRate = 44100;
    bool rampsDisabled = false;
    gdsp::FilterChannel ch[GDSP_FILTER_CHANNELS];
};
