#include "Master.h"
#include "Oversampler.h"

using namespace gdsp;
using namespace gdsp::master;

// ValveAmplifier (DSP/ValveAmplifier.swift), line for line: the input
// coupling high-pass, the push-pull class A triode curve with its wet
// makeup and headroom tanh run as one memoryless composite at 4x
// (Oversampler4x, the curve an inlined lambda), the plate sag envelope, the
// even-harmonic trim above 0.01, the output high-pass and gain, the 0.98
// clamp and the dry ring (31 samples, the oversampler's group delay, read
// before write) mixed against the clamped wet.
//
// Bit-identical to the Swift original when ported, pinned since by the
// `master-stage` fixtures (-ffp-contract=off). Since post-migration
// clean-up B the headroom tanh (four times per sample per channel inside
// the oversampler) is the portable one (PortableTanh.h) and the bias curve
// 2^x is portableExp2 (PortableMath.h); sqrtf (per oversampled sample and
// per block) is exact everywhere and the envelope coefficients' exp is
// portableExpWide (envCoeff, Master.h); the per-block tube scale
// pow(mu / 100, 0.25) is portablePow (portable libm follow-up, Task 5), so
// no libm call but sqrt is left. The biquads are SwiftBiquad, their sin / cos portable. Params clamp in Double as the Swift did;
// `Int(valve_tube)`, where Swift trapped on NaN, inf or a huge value,
// saturates here (ruling 15). Every block renders at the creation rate
// (ruling 5).

namespace gdsp::master {

namespace {
// Tube presets (mu, asym): 0 12AX7, 1 12AU7, 2 EF86, 3 6SL7, 4 Custom.
constexpr float kTubeMus[5] = {100, 20, 200, 70, 100};
constexpr float kTubeAsyms[5] = {0.45f, 0.30f, 0.35f, 0.55f, 0.20f};
constexpr int32_t kTubeCount = 5;
constexpr int32_t kDryDelay = Oversampler4x::kGroupDelaySamples;

/// ValveAmplifier.triodeShape.
inline float triodeShape(float v, float qp, float qn, float g0, float norm) GDSP_NONBLOCKING {
    const float pos = swiftMax(v + qp, 0.0f);
    const float neg = swiftMax(qn - v, 0.0f);
    return (pos * std::sqrt(pos) - neg * std::sqrt(neg) - g0) * norm;
}
} // namespace

struct ValveStage {
    // Params (ValveAmplifier's field initialisers).
    float drive = 2.0f;
    float bias = 0.5f;
    float sagAmt = 0.3f;
    float sagAtkMs = 10;
    float sagRelMs = 250;
    float even = 0.0f;
    float outGain = 0.7f;
    float mix = 0.6f;
    int32_t tubeIdx = 0;
    // Sag envelope state per channel.
    float envL = 0, envR = 0;
    float sagL = 0, sagR = 0;
    // Input / output high-passes.
    SwiftBiquad inHPL, inHPR, outHPL, outHPR;
    // 4x oversamplers (per-sample rings, no block scratch).
    Oversampler4x osL, osR;
    // Dry-path delay compensation.
    float dryLineL[kDryDelay] = {};
    float dryLineR[kDryDelay] = {};
    int32_t dryPos = 0;
    float sampleRate = 44100;
};

ValveStage *valveCreate(int32_t sampleRate) {
    auto *s = new ValveStage();
    const float sr = float(sampleRate);
    s->sampleRate = sr;
    s->inHPL = SwiftBiquad::highpass(20, sr);
    s->inHPR = SwiftBiquad::highpass(20, sr);
    s->outHPL = SwiftBiquad::highpass(30, sr);
    s->outHPR = SwiftBiquad::highpass(30, sr);
    return s;
}

void valveDestroy(ValveStage *s) { delete s; }

void valveReset(ValveStage *s) GDSP_NONBLOCKING {
    s->inHPL.reset(); s->inHPR.reset();
    s->outHPL.reset(); s->outHPR.reset();
    s->osL.reset(); s->osR.reset();
    s->envL = 0; s->envR = 0;
    s->sagL = 0; s->sagR = 0;
    for (int32_t i = 0; i < kDryDelay; ++i) { s->dryLineL[i] = 0; }
    for (int32_t i = 0; i < kDryDelay; ++i) { s->dryLineR[i] = 0; }
    s->dryPos = 0;
}

void valveUpdate(ValveStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING {
    // Keep-current-on-missing; the clamps run in Double as in Swift.
    auto clamp = [&](int k, double lo, double hi) GDSP_NONBLOCKING {
        return swiftFloat(swiftMax(lo, swiftMin(hi, p.v[k])));
    };
    if (has(p, GDSP_MP_VALVE_DRIVE)) { s->drive = clamp(GDSP_MP_VALVE_DRIVE, 0.5, 6.0); }
    if (has(p, GDSP_MP_VALVE_BIAS)) { s->bias = clamp(GDSP_MP_VALVE_BIAS, 0.3, 0.8); }
    if (has(p, GDSP_MP_VALVE_SAG_AMT)) { s->sagAmt = clamp(GDSP_MP_VALVE_SAG_AMT, 0.0, 1.0); }
    if (has(p, GDSP_MP_VALVE_SAG_ATK)) { s->sagAtkMs = clamp(GDSP_MP_VALVE_SAG_ATK, 1.0, 50.0); }
    if (has(p, GDSP_MP_VALVE_SAG_REL)) { s->sagRelMs = clamp(GDSP_MP_VALVE_SAG_REL, 50.0, 1000.0); }
    if (has(p, GDSP_MP_VALVE_EVEN)) { s->even = clamp(GDSP_MP_VALVE_EVEN, 0.0, 1.0); }
    if (has(p, GDSP_MP_VALVE_OUT_GAIN)) { s->outGain = clamp(GDSP_MP_VALVE_OUT_GAIN, 0.1, 2.0); }
    if (has(p, GDSP_MP_VALVE_MIX)) { s->mix = clamp(GDSP_MP_VALVE_MIX, 0.0, 1.0); }
    if (has(p, GDSP_MP_VALVE_TUBE)) {
        // Swift `max(0, min(count - 1, Int(v)))`; Int(v) saturates (Swift traps).
        const int64_t v = swiftInt(p.v[GDSP_MP_VALVE_TUBE]);
        s->tubeIdx = int32_t(v < 0 ? 0 : (v > kTubeCount - 1 ? kTubeCount - 1 : v));
    }
}

void valveProcess(ValveStage *sp, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    ValveStage &s = *sp;
    const float sagAmt = s.sagAmt;
    const float even = s.even;
    const float outGain = s.outGain;
    const float mix = s.mix;

    const float sr = s.sampleRate;
    const float envAtk = envCoeff(0.5f, sr);
    const float sagAtk = envCoeff(s.sagAtkMs, sr);
    const float sagRel = envCoeff(s.sagRelMs, sr);

    // Per-block curve constants, in the Swift order.
    const float q = portableExp2((s.bias - 0.5f) * 5.0f);
    const int32_t tube = s.tubeIdx < 0 ? 0 : (s.tubeIdx > kTubeCount - 1 ? kTubeCount - 1 : s.tubeIdx);
    const float mu = kTubeMus[tube];
    const float asym = kTubeAsyms[tube];
    const float muScale = portablePow(mu / 100.0f, 0.25f);
    const float driveEff = s.drive * muScale;
    const float qp = q * (1.0f + asym);
    const float qn = q * (1.0f - asym);
    const float g0 = qp * std::sqrt(qp) - qn * std::sqrt(qn);
    const float norm = 1.0f / (driveEff * 1.5f * (std::sqrt(qp) + std::sqrt(qn)));
    const float makeup = 1.0f / 0.7f;
    const float headroomK = 2.0f;
    const float sagDepth = 3.0f * sagAmt * sagAmt;

    // The oversampled composite: triode curve, wet makeup, headroom tanh.
    // It runs on the eight 4x points of a frame (four per channel) in one
    // loop with the branch-free portableTanh, which vectorises; the same
    // bits as one point at a time (Oversampler4x::up4 / down4).

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];

        // Input HP (coupling cap).
        const float hpL = s.inHPL.process(dryL);
        const float hpR = s.inHPR.process(dryR);

        float pts[8];
        s.osL.up4(hpL, pts);
        s.osR.up4(hpR, pts + 4);
        for (int32_t j = 0; j < 8; ++j) {
            const float sh = triodeShape(pts[j] * driveEff, qp, qn, g0, norm) * makeup;
            pts[j] = headroomK * portableTanh(sh / headroomK);
        }
        float outL = s.osL.down4(pts);
        float outR = s.osR.down4(pts + 4);

        // Plate sag envelope.
        s.envL += (std::fabs(outL) - s.envL) * envAtk;
        s.envR += (std::fabs(outR) - s.envR) * envAtk;
        const float sagCoL = s.envL > s.sagL ? sagAtk : sagRel;
        const float sagCoR = s.envR > s.sagR ? sagAtk : sagRel;
        s.sagL += (s.envL - s.sagL) * sagCoL;
        s.sagR += (s.envR - s.sagR) * sagCoR;
        outL *= 1.0f / (1.0f + sagDepth * s.sagL);
        outR *= 1.0f / (1.0f + sagDepth * s.sagR);

        // Even harmonic trim, before the output HP.
        if (even > 0.01f) {
            outL = outL + even * (outL * outL);
            outR = outR + even * (outR * outR);
        }

        // Output HP and gain.
        outL = s.outHPL.process(outL) * outGain;
        outR = s.outHPR.process(outR) * outGain;

        // Safety clamp.
        const float cL = swiftMax(-0.98f, swiftMin(0.98f, outL));
        const float cR = swiftMax(-0.98f, swiftMin(0.98f, outR));

        // The dry ring: read the sample from kDryDelay ago, then store.
        const float delayedDryL = s.dryLineL[s.dryPos];
        const float delayedDryR = s.dryLineR[s.dryPos];
        s.dryLineL[s.dryPos] = dryL;
        s.dryLineR[s.dryPos] = dryR;
        s.dryPos += 1;
        if (s.dryPos >= kDryDelay) { s.dryPos = 0; }

        left[i] = delayedDryL * (1 - mix) + cL * mix;
        right[i] = delayedDryR * (1 - mix) + cR * mix;
    }

    // Block-end flush (Master.h). Recursive states, each on both channels:
    // the input high-pass (`inHPL` / `inHPR`, through y1), the sag
    // envelopes (`env`, `sag`) and the output high-pass (through y1). The
    // input high-pass is the input-facing one: every input sample runs
    // through it, so a bad sample in any frame, the last included, shows
    // there, and the reset then clears what is not recursive but still
    // holds the sample for up to 31 frames (the oversampler rings, which
    // are FIR, and the dry ring).
    if (!(biquadFinite(s.inHPL) && biquadFinite(s.inHPR)
          && allFinite(s.envL, s.envR, s.sagL, s.sagR)
          && biquadFinite(s.outHPL) && biquadFinite(s.outHPR))) {
        valveReset(sp);
    }
}

void valveProbe(const ValveStage *s, GDSPMasterStageProbe *out) {
    out->preset = s->tubeIdx;
}

} // namespace gdsp::master

extern "C" {

int32_t gdsp_master_os_taps(float out[43]) {
    if (!out) { return 0; }
    for (int32_t i = 0; i < 43; ++i) { out[i] = kHalfbandTaps.t[i]; }
    return 43;
}

void gdsp_master_os4x_run(int32_t curve, float drive, const float *in, float *out, int32_t frames) {
    if (!in || !out || frames <= 0) { return; }
    // On the stack (about 1 KB): no unchecked allocation in a test seam
    // (Tasks 8-9 review).
    Oversampler4x os;
    for (int32_t i = 0; i < frames; ++i) {
        if (curve == 1) {
            out[i] = os.process(in[i], [&](float x) GDSP_NONBLOCKING { return 2 * portableTanhScalar(x * drive / 2); });
        } else {
            out[i] = os.process(in[i], [](float x) GDSP_NONBLOCKING { return x; });
        }
    }
}

void gdsp_master_os4x_run_split(int32_t curve, float drive, const float *in, float *out, int32_t frames) {
    if (!in || !out || frames <= 0) { return; }
    Oversampler4x os;
    for (int32_t i = 0; i < frames; ++i) {
        float p[4];
        os.up4(in[i], p);
        if (curve == 1) {
            for (int32_t k = 0; k < 4; ++k) { p[k] = 2 * portableTanhScalar(p[k] * drive / 2); }
        }
        out[i] = os.down4(p);
    }
}

} // extern "C"
