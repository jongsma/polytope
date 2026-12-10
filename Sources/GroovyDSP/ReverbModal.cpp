#include "Reverb.h"
#include "TrackFX.h"

using namespace gdsp;
using namespace gdsp::reverb;

// ModalReverb (DSP/ModalReverb.swift), line for line: a bank of up to 12
// bandpass resonators per channel tuned to a preset's mode ratios, the
// per-mode impulse makeup, DAMP tilt and count normalisation, the bank
// ramp (rebuilt every 32 samples under TONE / INHARM / DECAY / DAMP
// modulation), the DRIVE ramp, the output saturation and limiter and the
// MIX ramp. The resonators use their own Swift-exact bandpass (plan ruling
// 11: kSwiftPi, swiftMin / swiftMax, zero coefficients at init as
// BiquadFilter()), not DSPCore.h's Biquad. Bit-identical to the Swift
// reference (-ffp-contract=off, the same libm).

namespace gdsp::reverb {

namespace {

constexpr int kMaxModes = 12;
constexpr int32_t kRampChunk = 32;

// ModalReverb.modeSets (Float literals, as Swift's [Float] literals).
constexpr float kBell[6] = {1.0f, 2.76f, 5.40f, 8.93f, 13.34f, 18.64f};
constexpr float kBar[6] = {0.5f, 1.38f, 2.70f, 4.47f, 6.67f, 9.32f};
constexpr float kPlate[6] = {1.0f, 1.41f, 1.73f, 2.08f, 2.45f, 2.88f};
constexpr float kCymbal[12] = {1.0f, 1.17f, 1.34f, 1.52f, 1.73f, 2.04f,
                               2.31f, 2.67f, 3.14f, 3.55f, 4.12f, 4.77f};
constexpr float kCustom[6] = {1.0f, 2.0f, 3.0f, 4.0f, 5.0f, 6.0f};

struct ModeSet {
    const float *ratios;
    int count;
};

inline ModeSet modeSet(int32_t preset) GDSP_NONBLOCKING {
    switch (preset) {
    case 0: return {kBell, 6};
    case 1: return {kBar, 6};
    case 2: return {kPlate, 6};
    case 3: return {kCymbal, 12};
    case 4: return {kCustom, 6};
    default: return {nullptr, 0};
    }
}

/// BiquadFilter (DSP/DSPFilters.swift): zero coefficients and state at init.
struct Bandpass {
    float b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    float x1 = 0, x2 = 0, y1 = 0, y2 = 0;

    float process(float x0) GDSP_NONBLOCKING {
        const float y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x0;
        y2 = y1; y1 = y0;
        return y0;
    }
    void reset() GDSP_NONBLOCKING {
        x1 = 0; x2 = 0; y1 = 0; y2 = 0;
    }
    void updateCoefficients(const Bandpass &o) GDSP_NONBLOCKING {
        b0 = o.b0; b1 = o.b1; b2 = o.b2;
        a1 = o.a1; a2 = o.a2;
    }
};

/// BiquadFilter.bandpass(center:bandwidth:sampleRate:). sin and cos of the
/// one w0 sit in one straight-line block, so clang fuses them into
/// __sincosf_stret as swiftc does (plan Global Constraints, fused sin / cos).
inline Bandpass bandpass(float center, float bandwidth, float sampleRate) GDSP_NONBLOCKING {
    Bandpass f;
    const float w0 = 2 * kSwiftPi * swiftMin(center, sampleRate * 0.49f) / sampleRate;
    const float bw = swiftMax(bandwidth, 0.1f);
    const float q = center / bw;
    const float alpha = std::sin(w0) / (2 * swiftMax(q, 0.1f));
    const float a0 = 1 + alpha;
    f.b0 = alpha / a0;
    f.b1 = 0;
    f.b2 = -alpha / a0;
    f.a1 = (-2 * std::cos(w0)) / a0;
    f.a2 = (1 - alpha) / a0;
    return f;
}

} // namespace

struct ModalUnit {
    int32_t sampleRate = 44100;
    Bandpass filtersL[kMaxModes];
    Bandpass filtersR[kMaxModes];
    int32_t modeCount = 0;
    float modeGain[kMaxModes] = {};

    float nanProbe = 0;
    int32_t cachedPreset = -1;
    double cachedTone = -1;
    float cachedInharm = -1;
    double cachedDecay = -1;
    float cachedDamping = -1;

    double decayS = 2.0;
    float damping = 0.3f;
    double tone = 200;
    int32_t preset = 0;
    float inharm = 0.3f;
    float drive = 1.2f;
    float mix = 0.3f;

    Offsets off;
    Ramp mixRamp;
    bool bankRampLast = false;
    Ramp driveRamp;
};

namespace {

void rebuildBank(ModalUnit &u, float sampleRate, int32_t preset, double tone, float inharm,
                 double decayS, float damping) GDSP_NONBLOCKING {
    const ModeSet set = modeSet(preset);
    const int32_t newCount = set.count;
    const int32_t prevCount = u.modeCount;

    for (int32_t idx = 0; idx < newCount; ++idx) {
        const float ratio = set.ratios[idx];
        const float stretch = 1.0f + inharm * 0.02f * float(idx * idx);
        const float freq = swiftMin(float(tone) * ratio * stretch, sampleRate * 0.45f);
        const float idxF = float(idx + 1);
        const float decayPerMode = float(decayS) / idxF;

        const float q = swiftMax(kSwiftPi * freq * decayPerMode / 6.908f, 0.5f);
        const float bw = freq / q;
        // Swift builds newL and newR from the same arguments: one pure call.
        const Bandpass fresh = bandpass(freq, bw, sampleRate);

        if (idx < prevCount) {
            u.filtersL[idx].updateCoefficients(fresh);
            u.filtersR[idx].updateCoefficients(fresh);
        } else {
            u.filtersL[idx] = fresh;
            u.filtersR[idx] = fresh;
        }

        // A second, separate sin of its own w0, written exactly as Swift's
        // ModalReverb.rebuildBank writes it (plain sinf there, no cos of the
        // same value nearby). Keep it a lone std::sin of this w0: reusing the
        // bandpass's w0 or its fused sin / cos (__sincosf_stret, one ulp off
        // sinf in about 1.3% of arguments) would move modeGain once alpha
        // can pass 1/80. Today it cannot (DECAY >= 0.3 s keeps alpha below
        // about 0.0063, so impulseMakeup is always the 80 cap), but a wider
        // range would expose it. Pinned by ReverbFidelityTests "Modal: the
        // mode gains match".
        const float w0 = 2 * kSwiftPi * swiftMin(freq, sampleRate * 0.45f) / sampleRate;
        const float alpha = swiftMax(std::sin(w0) / (2 * q), 1e-4f);
        const float impulseMakeup = swiftMin(1.0f / alpha, 80.0f);

        const float dampGain = std::pow(swiftMax(1 - damping * 0.85f, 0.0f), idxF - 1);

        const float countNorm = 1.0f / std::sqrt(float(newCount));
        u.modeGain[idx] = impulseMakeup * dampGain * countNorm * 0.9f;
    }

    if (newCount < prevCount) {
        for (int32_t idx = newCount; idx < prevCount; ++idx) {
            u.filtersL[idx].reset();
            u.filtersR[idx].reset();
        }
    }

    u.modeCount = newCount;
    u.cachedPreset = preset;
    u.cachedTone = tone;
    u.cachedInharm = inharm;
    u.cachedDecay = decayS;
    u.cachedDamping = damping;
}

/// Swift `max(0, min(4, Int(x)))`, saturating where `Int(_:)` would trap
/// (NaN reads preset 0, +-inf and out-of-range values the nearer end).
inline int32_t presetFrom(double x) GDSP_NONBLOCKING {
    if (std::isnan(x) || x <= 0) { return 0; }
    if (x >= 4) { return 4; }
    return int32_t(x);
}

} // namespace

ModalUnit *modalCreate(int32_t sampleRate) {
    auto *u = new ModalUnit();
    u->sampleRate = sampleRate;
    return u;
}

void modalDestroy(ModalUnit *u) { delete u; }

void modalUpdate(ModalUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING {
    u->decayS = swiftMax(0.3, swiftMin(10.0, p.decay));
    u->damping = swiftMax(0.0f, swiftMin(1.0f, float(p.damping)));
    u->tone = swiftMax(20.0, swiftMin(4000.0, p.tone));
    u->preset = presetFrom(p.modes);
    u->inharm = swiftMax(0.0f, swiftMin(1.0f, float(p.inharm)));
    u->drive = swiftMax(0.5f, swiftMin(3.0f, float(p.drive)));
    u->mix = swiftMax(0.0f, swiftMin(1.0f, float(p.mix)));
}

void modalModulate(ModalUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_RV_MIX);
    u->off.decay = offset(row, GDSP_MODTARGET_RV_DECAY);
    u->off.damping = offset(row, GDSP_MODTARGET_RV_DAMPING);
    u->off.tone = offset(row, GDSP_MODTARGET_RV_TONE);
    u->off.inharm = offset(row, GDSP_MODTARGET_RV_INHARM);
    u->off.drive = offset(row, GDSP_MODTARGET_RV_DRIVE);
}

void modalProcess(ModalUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    ModalUnit &u = *up;
    constexpr int32_t T = GDSP_REVERB_MODAL;
    const Offsets &o = u.off;
    const double decayS = fx::modulatedTyped(GDSP_MODTARGET_RV_DECAY, 0, T, u.decayS, o.decay);
    const float damping = float(fx::modulatedTyped(GDSP_MODTARGET_RV_DAMPING, 0, T, double(u.damping), o.damping));
    const double tone = fx::modulatedTyped(GDSP_MODTARGET_RV_TONE, 0, T, u.tone, o.tone);
    const int32_t preset = u.preset;
    const float inharm = float(fx::modulatedTyped(GDSP_MODTARGET_RV_INHARM, 0, T, double(u.inharm), o.inharm));
    const float drive = float(fx::modulatedTyped(GDSP_MODTARGET_RV_DRIVE, 0, T, double(u.drive), o.drive));
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_RV_MIX, 0, T, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);

    const float sr = float(u.sampleRate);

    const bool fresh = u.cachedPreset == -1;
    const bool bankModulated = o.tone != 0 || o.inharm != 0 || o.decay != 0 || o.damping != 0;
    const bool bankRampWanted = bankModulated || u.bankRampLast;
    u.bankRampLast = bankModulated;
    bool bankRamp = false;
    const double fromTone = u.cachedTone;
    const float fromInharm = u.cachedInharm;
    const double fromDecay = u.cachedDecay;
    const float fromDamping = u.cachedDamping;
    if (preset != u.cachedPreset || tone != u.cachedTone || inharm != u.cachedInharm
        || decayS != u.cachedDecay || damping != u.cachedDamping) {
        bankRamp = bankRampWanted && preset == u.cachedPreset;
        if (!bankRamp) {
            rebuildBank(u, sr, preset, tone, inharm, decayS, damping);
        }
    }

    if (fresh) { u.driveRamp.reset(); }
    const bool driveRamping = u.driveRamp.beginBlock(drive, o.drive != 0, frameCount);

    if (u.modeCount > 0 && !std::isfinite(u.nanProbe)) {
        for (int32_t k = 0; k < u.modeCount; ++k) {
            u.filtersL[k].reset();
            u.filtersR[k].reset();
        }
        u.nanProbe = 0;
    }

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];

        if (bankRamp && i % kRampChunk == 0) {
            const int32_t end = i + kRampChunk < frameCount ? i + kRampChunk : frameCount;
            if (end == frameCount) {
                rebuildBank(u, sr, preset, tone, inharm, decayS, damping);
            } else {
                const double t = double(end) / double(frameCount);
                const float tf = float(t);
                rebuildBank(u, sr, preset,
                            fromTone + (tone - fromTone) * t,
                            fromInharm + (inharm - fromInharm) * tf,
                            fromDecay + (decayS - fromDecay) * t,
                            fromDamping + (damping - fromDamping) * tf);
            }
        }
        float wetL = 0;
        float wetR = 0;
        for (int32_t k = 0; k < u.modeCount; ++k) {
            wetL += u.filtersL[k].process(dryL) * u.modeGain[k];
            wetR += u.filtersR[k].process(dryR) * u.modeGain[k];
        }

        const float drv = driveRamping ? u.driveRamp.next() : drive;
        const float driveNorm = std::tanh(drv);
        wetL = std::tanh(wetL * drv) / driveNorm;
        wetR = std::tanh(wetR * drv) / driveNorm;

        wetL = std::tanh(wetL * 1.087f) * 0.92f;
        wetR = std::tanh(wetR * 1.087f) * 0.92f;

        u.nanProbe = wetL;
        const float mixNow = mixRamping ? u.mixRamp.next() : mix;
        left[i] = dryL * (1 - mixNow) + wetL * mixNow;
        right[i] = dryR * (1 - mixNow) + wetR * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }
    if (driveRamping) { u.driveRamp.land(); }
}

void modalReset(ModalUnit *u) {
    for (int k = 0; k < kMaxModes; ++k) {
        u->filtersL[k].reset();
        u->filtersR[k].reset();
    }
    u->nanProbe = 0;
    u->cachedPreset = -1;
    u->cachedTone = -1;
    u->cachedInharm = -1;
    u->cachedDecay = -1;
    u->cachedDamping = -1;
    u->modeCount = 0;
    u->off = Offsets();
    u->mixRamp.reset();
    u->bankRampLast = false;
    u->driveRamp.reset();
}

void modalProbe(const ModalUnit *u, GDSPReverbProbe *out) {
    out->modeCount = u->modeCount;
    out->rampedTargets = u->driveRamp.lastBlockRamped ? 1 : 0;
}

int32_t modalRatios(int32_t preset, float out[12]) {
    const ModeSet set = modeSet(preset);
    for (int i = 0; i < set.count; ++i) { out[i] = set.ratios[i]; }
    return set.count;
}

int32_t modalModeGains(const ModalUnit *u, float out[12]) {
    for (int32_t i = 0; i < u->modeCount; ++i) { out[i] = u->modeGain[i]; }
    return u->modeCount;
}

void modalBandpass(float center, float bandwidth, float sampleRate, float out[5]) {
    const Bandpass f = bandpass(center, bandwidth, sampleRate);
    out[0] = f.b0;
    out[1] = f.b1;
    out[2] = f.b2;
    out[3] = f.a1;
    out[4] = f.a2;
}

} // namespace gdsp::reverb
