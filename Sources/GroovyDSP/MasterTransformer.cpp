#include "Master.h"

using namespace gdsp;
using namespace gdsp::master;

// TransformerSaturation (DSP/TransformerSaturation.swift), line for line:
// the driven input high-pass (rebuilt when the Double HP knob moves), the
// flux integrator with its piecewise-transparent soft ceiling, the odd core
// curve plus the AC-coupled even term, the differentiator and flux bleed,
// the self-resonance bandpass gated by a 10 / 200 ms input envelope
// (rebuilt on a core change, state kept), the headroom normalisation, the
// guardKnee * tanh guard and the dry / wet mix.
//
// Bit-identical to the Swift original when ported, pinned since by the
// `master-stage` fixtures (-ffp-contract=off). Since post-migration
// clean-up B the tanh in the guard and above the flux knee is the portable
// one (PortableTanh.h) and the envelope coefficients' exp is portableExpWide
// (envCoeff, Master.h): no libm left but sqrt. The
// biquads are SwiftBiquad, their sin / cos portable (PortableMath.h). Params clamp in Double as
// the Swift did; `Int(xform_core)`, where Swift trapped on NaN, inf or a
// huge value, saturates here (ruling 15).

namespace gdsp::master {

namespace {
/// The core preset table: (saturationMul, resonantFreq, coreAsym).
/// 0 Neve, 1 API, 2 Vintage, 3 Custom.
struct CorePreset { float satMul, resFreq, coreAsym; };
constexpr CorePreset kCorePresets[4] = {
    {1.0f, 9000, 1.0f},
    {0.7f, 12000, 0.5f},
    {1.4f, 7000, 1.4f},
    {1.0f, 10000, 0.8f},
};
constexpr int32_t kCoreCount = 4;

constexpr float kFluxScale = 150;
constexpr float kFluxClamp = 1.2f;
constexpr float kFluxKnee = 0.8f;
constexpr float kAsymScale = 0.15f;
constexpr float kHeadroomNorm = 2.0f;
constexpr float kGuardKnee = 2.5f;
constexpr float kOutputTrim = 1.0f;
constexpr float kResoBandwidth = 6000;

/// EnvelopeFollower (DSP/DSPEnvelope.swift).
struct EnvelopeFollower {
    float state = 0;
    float process(float x, float attackCoeff, float releaseCoeff) GDSP_NONBLOCKING {
        const float a = std::fabs(x);
        const float coeff = a > state ? attackCoeff : releaseCoeff;
        state += (a - state) * coeff;
        return state;
    }
    void reset() GDSP_NONBLOCKING { state = 0; }
};

/// The symmetric core B-H curve `x - sat*x^3 + sat^2*x^5/3`, in Swift's form.
inline float fluxSaturate(float x, float sat) GDSP_NONBLOCKING {
    const float x2 = x * x;
    return x * (1 - sat * x2 * (1 - sat * x2 * 0.333f));
}

/// The piecewise-transparent soft ceiling: identity up to the knee, then a
/// tanh blend to knee + span. NaN takes the identity, as Swift's guard.
inline float fluxSoftCeil(float x, float knee, float span) GDSP_NONBLOCKING {
    const float ax = std::fabs(x);
    if (!(ax > knee)) { return x; }
    return (x > 0 ? 1.0f : -1.0f) * (knee + span * portableTanhScalar((ax - knee) / span));
}
} // namespace

struct TransformerStage {
    // Params (TransformerSaturation's field initialisers).
    float drive = 1.8f;
    float saturation = 0.4f;
    double hpFreq = 30;
    float resonance = 0.05f;
    float harmonic = 0.3f;
    float fluxLeak = 0.001f;
    float mix = 0.7f;
    int32_t core = 0;
    // Flux state.
    float fluxL = 0, fluxR = 0;
    float fluxPrevL = 0, fluxPrevR = 0;
    float fluxMsqL = 0, fluxMsqR = 0;
    float fluxMsqCoeff = 0;
    // RESO envelope followers.
    EnvelopeFollower resoEnvL, resoEnvR;
    float resoAtkCoeff = 0;
    float resoRelCoeff = 0;
    // Filters.
    SwiftBiquad hpL, hpR, resonantL, resonantR;
    double cachedHP = -1;
    int32_t cachedCore = -1;
    float sampleRate = 44100;
};

TransformerStage *transformerCreate(int32_t sampleRate) {
    auto *s = new TransformerStage();
    const float sr = float(sampleRate);
    s->sampleRate = sr;
    // The init coefficients never reach audio: the cache sentinels force a
    // rebuild from the params in the first process.
    s->hpL = SwiftBiquad::highpass(30, sr);
    s->hpR = SwiftBiquad::highpass(30, sr);
    s->resonantL = SwiftBiquad::bandpass(kCorePresets[0].resFreq, kResoBandwidth, sr);
    s->resonantR = SwiftBiquad::bandpass(kCorePresets[0].resFreq, kResoBandwidth, sr);
    s->resoAtkCoeff = envCoeff(10, sr);
    s->resoRelCoeff = envCoeff(200, sr);
    s->fluxMsqCoeff = envCoeff(50, sr);
    return s;
}

void transformerDestroy(TransformerStage *s) { delete s; }

void transformerReset(TransformerStage *s) GDSP_NONBLOCKING {
    s->fluxL = 0; s->fluxR = 0;
    s->fluxPrevL = 0; s->fluxPrevR = 0;
    s->fluxMsqL = 0; s->fluxMsqR = 0;
    s->resoEnvL.reset(); s->resoEnvR.reset();
    s->hpL.reset(); s->hpR.reset();
    s->resonantL.reset(); s->resonantR.reset();
    s->cachedHP = -1;
    s->cachedCore = -1;
}

void transformerUpdate(TransformerStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING {
    // Keep-current-on-missing; the clamps run in Double as in Swift.
    auto clamp = [&](int k, double lo, double hi) GDSP_NONBLOCKING {
        return swiftMax(lo, swiftMin(hi, p.v[k]));
    };
    if (has(p, GDSP_MP_XFORM_DRIVE)) { s->drive = swiftFloat(clamp(GDSP_MP_XFORM_DRIVE, 0.5, 4.0)); }
    if (has(p, GDSP_MP_XFORM_SAT)) { s->saturation = swiftFloat(clamp(GDSP_MP_XFORM_SAT, 0.0, 1.0)); }
    if (has(p, GDSP_MP_XFORM_HP)) { s->hpFreq = clamp(GDSP_MP_XFORM_HP, 10, 120); }
    if (has(p, GDSP_MP_XFORM_RESONANCE)) { s->resonance = swiftFloat(clamp(GDSP_MP_XFORM_RESONANCE, 0.0, 0.3)); }
    if (has(p, GDSP_MP_XFORM_HARMONIC)) { s->harmonic = swiftFloat(clamp(GDSP_MP_XFORM_HARMONIC, 0.0, 1.0)); }
    if (has(p, GDSP_MP_XFORM_FLUX_LEAK)) { s->fluxLeak = swiftFloat(clamp(GDSP_MP_XFORM_FLUX_LEAK, 0.0, 0.05)); }
    if (has(p, GDSP_MP_XFORM_MIX)) { s->mix = swiftFloat(clamp(GDSP_MP_XFORM_MIX, 0.0, 1.0)); }
    if (has(p, GDSP_MP_XFORM_CORE)) {
        // Swift `max(0, min(count - 1, Int(v)))`; Int(v) saturates (Swift traps).
        const int64_t v = swiftInt(p.v[GDSP_MP_XFORM_CORE]);
        s->core = int32_t(v < 0 ? 0 : (v > kCoreCount - 1 ? kCoreCount - 1 : v));
    }
}

void transformerProcess(TransformerStage *sp, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    TransformerStage &s = *sp;
    const float drive = s.drive;
    const double hpFreq = s.hpFreq;
    const float resonance = s.resonance;
    const float fluxLeak = s.fluxLeak;
    const float mix = s.mix;
    const int32_t core = s.core < 0 ? 0 : (s.core > kCoreCount - 1 ? kCoreCount - 1 : s.core);
    const CorePreset preset = kCorePresets[core];

    const float sr = s.sampleRate;

    const float effectiveSat = swiftMax(0.0f, swiftMin(1.0f, s.saturation * preset.satMul));
    const float asym = kAsymScale * preset.coreAsym * s.harmonic;

    if (hpFreq != s.cachedHP) {
        s.cachedHP = hpFreq;
        const SwiftBiquad newL = SwiftBiquad::highpass(swiftFloat(hpFreq), sr);
        const SwiftBiquad newR = SwiftBiquad::highpass(swiftFloat(hpFreq), sr);
        s.hpL.updateCoefficients(newL);
        s.hpR.updateCoefficients(newR);
    }

    if (core != s.cachedCore) {
        s.cachedCore = core;
        const SwiftBiquad rL = SwiftBiquad::bandpass(preset.resFreq, kResoBandwidth, sr);
        const SwiftBiquad rR = SwiftBiquad::bandpass(preset.resFreq, kResoBandwidth, sr);
        s.resonantL.updateCoefficients(rL);
        s.resonantR.updateCoefficients(rR);
    }

    const float dt = 1.0f / sr;
    const float fluxScale = kFluxScale;
    const float fluxKnee = kFluxKnee;
    const float fluxSpan = kFluxClamp - fluxKnee;
    const float wetNorm = 1 / (drive * kHeadroomNorm);
    const float wetTrim = kHeadroomNorm * kOutputTrim;
    const float resoGain = resonance * 3.0f;
    const float atk = s.resoAtkCoeff;
    const float rel = s.resoRelCoeff;
    const float fluxMsqCoeff = s.fluxMsqCoeff;

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];

        // Input HP + drive
        const float hp1L = s.hpL.process(dryL * drive);
        const float hp1R = s.hpR.process(dryR * drive);

        // Flux integration
        s.fluxL += hp1L * dt;
        s.fluxR += hp1R * dt;

        const float rawL = s.fluxL * fluxScale;
        const float rawR = s.fluxR * fluxScale;
        const float xsL = fluxSoftCeil(rawL, fluxKnee, fluxSpan);
        const float xsR = fluxSoftCeil(rawR, fluxKnee, fluxSpan);

        // Core asymmetry: the AC-coupled even term.
        const float x2L = xsL * xsL;
        const float x2R = xsR * xsR;
        s.fluxMsqL += (x2L - s.fluxMsqL) * fluxMsqCoeff;
        s.fluxMsqR += (x2R - s.fluxMsqR) * fluxMsqCoeff;
        const float evenL = asym * effectiveSat * (x2L - s.fluxMsqL);
        const float evenR = asym * effectiveSat * (x2R - s.fluxMsqR);

        s.fluxL = (fluxSaturate(xsL, effectiveSat) + evenL) / fluxScale;
        s.fluxR = (fluxSaturate(xsR, effectiveSat) + evenR) / fluxScale;

        // Differentiate back to voltage.
        float outL = (s.fluxL - s.fluxPrevL) * sr;
        float outR = (s.fluxR - s.fluxPrevR) * sr;
        s.fluxPrevL = s.fluxL;
        s.fluxPrevR = s.fluxR;

        // Flux bleed.
        s.fluxL *= (1 - fluxLeak);
        s.fluxR *= (1 - fluxLeak);

        // Self-resonance sheen, gated by the input envelope.
        const float envL = s.resoEnvL.process(dryL, atk, rel);
        const float envR = s.resoEnvR.process(dryR, atk, rel);
        const float gateL = swiftMin(1.0f, swiftMax(0.0f, (envL - 0.2f) * 5));
        const float gateR = swiftMin(1.0f, swiftMax(0.0f, (envR - 0.2f) * 5));
        outL += s.resonantL.process(outL) * resoGain * gateL;
        outR += s.resonantR.process(outR) * resoGain * gateR;

        // Normalise, guard, restore level.
        outL *= wetNorm;
        outR *= wetNorm;
        outL = kGuardKnee * portableTanhScalar(outL / kGuardKnee);
        outR = kGuardKnee * portableTanhScalar(outR / kGuardKnee);
        outL *= wetTrim;
        outR *= wetTrim;

        left[i] = dryL * (1 - mix) + outL * mix;
        right[i] = dryR * (1 - mix) + outR * mix;
    }

    // Block-end flush (Master.h). Recursive states, each on both channels:
    // the input high-pass (`hpL` / `hpR`, through y1), the flux integrator
    // (`flux`), its previous value for the differentiator (`fluxPrev`), the
    // mean-square follower of the even term (`fluxMsq`), the RESO envelope
    // followers (`resoEnv`, fed by the dry input) and the self-resonance
    // bandpass (`resonantL` / `resonantR`, through y1). The input high-pass
    // and the envelope followers are input-facing: every input sample runs
    // through them, so a bad sample in any frame, the last included, shows.
    if (!(biquadFinite(s.hpL) && biquadFinite(s.hpR)
          && allFinite(s.fluxL, s.fluxR, s.fluxPrevL, s.fluxPrevR, s.fluxMsqL, s.fluxMsqR,
                       s.resoEnvL.state, s.resoEnvR.state)
          && biquadFinite(s.resonantL) && biquadFinite(s.resonantR))) {
        transformerReset(sp);
    }
}

void transformerProbe(const TransformerStage *s, GDSPMasterStageProbe *out) {
    out->preset = s->core;
}

} // namespace gdsp::master
