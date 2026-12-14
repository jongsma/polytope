#include "Master.h"

using namespace gdsp;
using namespace gdsp::master;

// ConsoleBusAccumulation (DSP/ConsoleBusAccumulation.swift), line for line:
// the slew limiter with its piecewise-transparent soft knee (skipped at
// slew 1, maxDelta the greatest finite float), the channel-scaled density
// feedback through a 120 Hz one-pole, the normalised biased tanh saturation,
// the air high-shelf (coefficients swapped when the Double knobs move, state
// kept), the 4.5 * tanh(x / 4.5) guard, the ~5 Hz DC blocker and the mix.
//
// Bit-identical to the Swift original when ported, pinned since by the
// `master-stage` fixtures (-ffp-contract=off). Since post-migration
// clean-up B every tanh is the portable one (PortableTanh.h: twice per
// sample per channel plus once above the slew knee, and the per-block
// tanh(bias) they are measured against, so zero in stays zero out), and
// the exp at create is portableExpWide: no libm left. The shelf is SwiftBiquad, its sin / cos portable
// (PortableMath.h), pinned by biquadCoefficientsPinned. Params clamp in Double as the
// Swift did; `Int(bus_channels)`, where Swift trapped on NaN, inf or a huge
// value, saturates here (ruling 15). The stage renders at its creation
// rate, as the Swift effect did (its `sampleRate` was the init rate).

namespace gdsp::master {

namespace {
constexpr float kSatScale = 0.28f;
constexpr float kDriveGamma = 5.0f;
constexpr float kAsymBias = 1.1f;
constexpr float kSlewMap = 0.009f;
constexpr float kSlewKneeFrac = 0.6f;
constexpr float kDensScale = 10.0f;
constexpr float kGuardCeil = 4.5f;

/// ConsoleBusAccumulation.softKneeDelta.
inline float softKneeDelta(float d, float knee, float span) GDSP_NONBLOCKING {
    const float ad = std::fabs(d);
    if (!(ad > knee)) { return d; }
    return (d > 0 ? 1.0f : -1.0f) * (knee + span * portableTanhScalar((ad - knee) / span));
}
} // namespace

struct ConsoleStage {
    // Params (ConsoleBusAccumulation's field initialisers).
    float slew = 0.97f;
    int32_t channels = 32;
    float drive = 1.06f;
    float asym = 0.08f;
    float density = 0.005f;
    double airFreq = 14000;
    double airGain = 1.5;
    float mix = 1.0f;
    // Slew, density, DC-blocker state per channel.
    float slewPrevL = 0, slewPrevR = 0;
    float densLpL = 0, densLpR = 0;
    float dcX1L = 0, dcY1L = 0, dcX1R = 0, dcY1R = 0;
    // Air shelf.
    SwiftBiquad airL, airR;
    double cachedAirFreq = -1;
    double cachedAirGain = -1;
    float sampleRate = 44100;
    float densLpCoeff = 0;
    float dcBlockR = 0;
};

ConsoleStage *consoleCreate(int32_t sampleRate) {
    auto *s = new ConsoleStage();
    const float sr = float(sampleRate);
    s->sampleRate = sr;
    // The init shelf never reaches audio: the cache sentinels force a
    // rebuild from the Double knobs in the first process.
    s->airL = SwiftBiquad::highShelf(14000, 1.5f, 0.707f, sr);
    s->airR = SwiftBiquad::highShelf(14000, 1.5f, 0.707f, sr);
    s->densLpCoeff = 1 - portableExpWide(-2 * kSwiftPi * 120 / sr);
    s->dcBlockR = 1 - 2 * kSwiftPi * 5 / sr;
    return s;
}

void consoleDestroy(ConsoleStage *s) { delete s; }

void consoleReset(ConsoleStage *s) GDSP_NONBLOCKING {
    s->slewPrevL = 0; s->slewPrevR = 0;
    s->densLpL = 0; s->densLpR = 0;
    s->dcX1L = 0; s->dcY1L = 0;
    s->dcX1R = 0; s->dcY1R = 0;
    s->airL.reset(); s->airR.reset();
    s->cachedAirFreq = -1;
    s->cachedAirGain = -1;
}

void consoleUpdate(ConsoleStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING {
    // Keep-current-on-missing; the clamps run in Double as in Swift.
    auto clamp = [&](int k, double lo, double hi) GDSP_NONBLOCKING {
        return swiftMax(lo, swiftMin(hi, p.v[k]));
    };
    if (has(p, GDSP_MP_BUS_SLEW)) { s->slew = swiftFloat(clamp(GDSP_MP_BUS_SLEW, 0.85, 1.0)); }
    if (has(p, GDSP_MP_BUS_CHANNELS)) {
        // Swift `max(8, min(64, Int(v)))`; Int(v) saturates (Swift traps).
        const int64_t v = swiftInt(p.v[GDSP_MP_BUS_CHANNELS]);
        s->channels = int32_t(v < 8 ? 8 : (v > 64 ? 64 : v));
    }
    if (has(p, GDSP_MP_BUS_DRIVE)) { s->drive = swiftFloat(clamp(GDSP_MP_BUS_DRIVE, 1.0, 1.3)); }
    if (has(p, GDSP_MP_BUS_ASYM)) { s->asym = swiftFloat(clamp(GDSP_MP_BUS_ASYM, 0.0, 0.3)); }
    if (has(p, GDSP_MP_BUS_DENSITY)) { s->density = swiftFloat(clamp(GDSP_MP_BUS_DENSITY, 0.0, 0.02)); }
    if (has(p, GDSP_MP_BUS_AIR_FREQ)) { s->airFreq = clamp(GDSP_MP_BUS_AIR_FREQ, 8000, 20000); }
    if (has(p, GDSP_MP_BUS_AIR_GAIN)) { s->airGain = clamp(GDSP_MP_BUS_AIR_GAIN, -3, 6); }
    if (has(p, GDSP_MP_BUS_MIX)) { s->mix = swiftFloat(clamp(GDSP_MP_BUS_MIX, 0.0, 1.0)); }
}

void consoleProcess(ConsoleStage *sp, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    ConsoleStage &s = *sp;
    const float slew = s.slew;
    const int32_t channels = s.channels;
    const float drive = s.drive;
    const float asym = s.asym;
    const float density = s.density;
    const double airFreq = s.airFreq;
    const double airGain = s.airGain;
    const float mix = s.mix;

    const float sr = s.sampleRate;

    // SLEW: knob -> max delta, scaled by the channel count; 1.0 skips it.
    const bool slewActive = slew < 1.0f;
    const float maxDelta = slewActive
        ? kSlewMap / (1 - slew) * (32 / float(channels))
        : std::numeric_limits<float>::max();
    const float slewKnee = kSlewKneeFrac * maxDelta;
    const float slewSpan = maxDelta - slewKnee;

    // DENS: the channel-scaled feedback coefficient.
    const float densC = density * kDensScale * float(channels) / 32;

    // DRIVE / ASYM operating point.
    const float satGain = kSatScale * (1 + kDriveGamma * (drive - 1));
    const float biasB = kAsymBias * asym;
    const float tanhB = portableTanhScalar(biasB);
    const float satNormInv = 1 / (satGain * (1 - tanhB * tanhB));

    const float lpCoeff = s.densLpCoeff;
    const float dcCoef = s.dcBlockR;
    const float guardCeil = kGuardCeil;
    const float invGuardCeil = 1 / guardCeil;

    // AIR: swap coefficients, keep state.
    if (airFreq != s.cachedAirFreq || airGain != s.cachedAirGain) {
        s.cachedAirFreq = airFreq;
        s.cachedAirGain = airGain;
        const SwiftBiquad newL = SwiftBiquad::highShelf(swiftFloat(airFreq), swiftFloat(airGain), 0.707f, sr);
        const SwiftBiquad newR = SwiftBiquad::highShelf(swiftFloat(airFreq), swiftFloat(airGain), 0.707f, sr);
        s.airL.updateCoefficients(newL);
        s.airR.updateCoefficients(newR);
    }

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];

        // 1. Slew limiter with a soft knee.
        float sL = dryL;
        float sR = dryR;
        if (slewActive) {
            sL = s.slewPrevL + softKneeDelta(dryL - s.slewPrevL, slewKnee, slewSpan);
            sR = s.slewPrevR + softKneeDelta(dryR - s.slewPrevR, slewKnee, slewSpan);
        }
        s.slewPrevL = sL;
        s.slewPrevR = sR;

        // 2. Low-end density.
        const float dL = sL + densC * s.densLpL;
        const float dR = sR + densC * s.densLpR;
        s.densLpL += (dL - s.densLpL) * lpCoeff;
        s.densLpR += (dR - s.densLpR) * lpCoeff;

        // 3. Summing-bus saturation.
        const float satL = (portableTanhScalar(satGain * dL + biasB) - tanhB) * satNormInv;
        const float satR = (portableTanhScalar(satGain * dR + biasB) - tanhB) * satNormInv;

        // 4. Air shelf.
        const float airOutL = s.airL.process(satL);
        const float airOutR = s.airR.process(satR);

        // 5. Soft output guard.
        const float gL = guardCeil * portableTanhScalar(airOutL * invGuardCeil);
        const float gR = guardCeil * portableTanhScalar(airOutR * invGuardCeil);

        // 6. DC blocker.
        const float dcL = gL - s.dcX1L + dcCoef * s.dcY1L;
        const float dcR2 = gR - s.dcX1R + dcCoef * s.dcY1R;
        s.dcX1L = gL; s.dcY1L = dcL;
        s.dcX1R = gR; s.dcY1R = dcR2;

        left[i] = dryL * (1 - mix) + dcL * mix;
        right[i] = dryR * (1 - mix) + dcR2 * mix;
    }

    // Block-end flush (Master.h). Recursive states, each on both channels:
    // the slew limiter's previous output (`slewPrev`), the density one-pole
    // (`densLp`), the air shelf (`airL` / `airR`, through y1) and the DC
    // blocker (`dcX1`, `dcY1`). The slew state is the input-facing one: a
    // NaN passes the soft knee into it, in the block's last frame too. An
    // infinity is absorbed there while SLEW is below 1 (the knee's tanh),
    // so no state holds it and nothing flushes; at SLEW 1 it reaches
    // `slewPrev` and `densLp` and flushes.
    if (!(allFinite(s.slewPrevL, s.slewPrevR, s.densLpL, s.densLpR, s.dcX1L, s.dcX1R, s.dcY1L, s.dcY1R)
          && biquadFinite(s.airL) && biquadFinite(s.airR))) {
        consoleReset(sp);
    }
}

void consoleProbe(const ConsoleStage *s, GDSPMasterStageProbe *out) {
    out->preset = s->channels;
}

} // namespace gdsp::master
