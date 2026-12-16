#include "Reverb.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::reverb;

// GranularReverb (DSP/GranularReverb.swift), line for line: 16 Hann-windowed
// grains reading a 10 s input buffer, scheduled by the inline LCG (draw
// order offsetL, scatter, pan, jitter), the DECAY feedback through a
// one-pole high-pass, the DENSITY-norm / feedback / MIX block ramps and the
// end-of-block NaN guard. Bit-identical to the Swift original when ported
// (-ffp-contract=off); the `reverb` fixtures pin it. The pitch ratios 2^x
// are portableExp2 (PortableMath.h, post-migration clean-up B; before, a
// pow(2, x) that Darwin rewrote to exp2f). Still libm: the grain window's
// per-sample cosf, one per active grain (a final exemption of the portable
// libm follow-up, Task 7: portableCos cost 6 % and its branched scalar
// form 4 % on the Granular bench case, over the 2 % budget; see
// PortableMathTests.exemptions).

namespace gdsp::reverb {

namespace {
constexpr int kMaxVoices = 16;

struct Grain {
    bool active = false;
    float readPosL = 0;
    float readPosR = 0;
    float phase = 0;
    int64_t length = 0;
    float pitchRatio = 1;
    float panL = 0.707f;
    float panR = 0.707f;
};
} // namespace

struct GranularUnit {
    int32_t sampleRate = 44100;
    Grain voices[kMaxVoices];
    CircBuf bufferL, bufferR;
    int64_t spawnCounter = 0;
    uint32_t rng = 1;

    float fbInjectL = 0, fbInjectR = 0;
    float fbHpL = 0, fbHpR = 0;
    float fbHpPrevL = 0, fbHpPrevR = 0;

    double sizeS = 1.5;
    float density = 0.6f;
    double grainMs = 120, decayS = 3.0, pitchSemis = 0;
    float spread = 0.7f, mix = 0.4f;

    Offsets off;
    Ramp mixRamp, densityNormRamp, feedbackRamp;
};

namespace {
inline float nextRand(GranularUnit &u) GDSP_NONBLOCKING {
    u.rng = u.rng * 1664525u + 1013904223u;
    return float(u.rng >> 8) / float(1 << 24);
}
} // namespace

GranularUnit *granularCreate(int32_t sampleRate) {
    auto *u = new GranularUnit();
    u->sampleRate = sampleRate;
    const int64_t maxSamples = swiftInt(float(sampleRate) * 10.0f) + 1;
    u->bufferL.init(maxSamples);
    u->bufferR.init(maxSamples);
    return u;
}

void granularDestroy(GranularUnit *u) {
    u->bufferL.destroy();
    u->bufferR.destroy();
    delete u;
}

void granularUpdate(GranularUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING {
    u->sizeS = swiftMax(0.1, swiftMin(4.0, p.size));
    u->density = swiftMax(0.0f, swiftMin(1.0f, float(p.density)));
    u->grainMs = swiftMax(20.0, swiftMin(500.0, p.grain));
    u->decayS = swiftMax(0.5, swiftMin(10.0, p.decay));
    u->pitchSemis = swiftMax(-12.0, swiftMin(12.0, p.pitch));
    u->spread = swiftMax(0.0f, swiftMin(1.0f, float(p.spread)));
    u->mix = swiftMax(0.0f, swiftMin(1.0f, float(p.mix)));
}

void granularModulate(GranularUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_RV_MIX);
    u->off.decay = offset(row, GDSP_MODTARGET_RV_DECAY);
    u->off.size = offset(row, GDSP_MODTARGET_RV_SIZE);
    u->off.density = offset(row, GDSP_MODTARGET_RV_DENSITY);
    u->off.grain = offset(row, GDSP_MODTARGET_RV_GRAIN);
    u->off.pitch = offset(row, GDSP_MODTARGET_RV_PITCH);
    u->off.spread = offset(row, GDSP_MODTARGET_RV_SPREAD);
}

void granularProcess(GranularUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    GranularUnit &u = *up;
    constexpr int32_t T = GDSP_REVERB_GRANULAR;
    const Offsets &o = u.off;
    const double sizeS = fx::modulatedTyped(GDSP_MODTARGET_RV_SIZE, 0, T, u.sizeS, o.size);
    const float density = float(fx::modulatedTyped(GDSP_MODTARGET_RV_DENSITY, 0, T, double(u.density), o.density));
    const double grainMs = fx::modulatedTyped(GDSP_MODTARGET_RV_GRAIN, 0, T, u.grainMs, o.grain);
    const double decayS = fx::modulatedTyped(GDSP_MODTARGET_RV_DECAY, 0, T, u.decayS, o.decay);
    const double pitchSemis = fx::modulatedTyped(GDSP_MODTARGET_RV_PITCH, 0, T, u.pitchSemis, o.pitch);
    const float spread = float(fx::modulatedTyped(GDSP_MODTARGET_RV_SPREAD, 0, T, double(u.spread), o.spread));
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_RV_MIX, 0, T, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);

    const float sr = float(u.sampleRate);
    const int64_t grainSamples = swiftInt(float(grainMs) * sr / 1000);
    const float grainsActive = 1.0f + density * 7.0f;
    const int64_t spawnSteps = swiftInt(float(grainSamples) / grainsActive);
    const int64_t spawnInterval = spawnSteps >= 32 ? spawnSteps : 32;
    const float basePitchRatio = portableExp2(float(pitchSemis) / 12.0f);
    const int64_t capOffset = u.bufferL.capacity - grainSamples - 4;
    const int64_t sizeOffset = swiftInt(float(sizeS) * sr);
    const float maxOffset = float(sizeOffset < capOffset ? sizeOffset : capOffset);

    const float densityNorm = 1.0f / std::sqrt(grainsActive);
    const float fb = swiftMin(0.85f, 0.2f + 0.65f * (float(decayS) - 0.5f) / 9.5f);
    const float hpCoeff = 1 - 2 * kSwiftPi * 20 / sr;

    const bool normRamp = u.densityNormRamp.beginBlock(densityNorm, o.density != 0, frameCount);
    const bool fbRamp = u.feedbackRamp.beginBlock(fb, o.decay != 0, frameCount);

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];

        u.bufferL.write(dryL + u.fbInjectL);
        u.bufferR.write(dryR + u.fbInjectR);

        u.spawnCounter += 1;
        if (u.spawnCounter >= spawnInterval) {
            u.spawnCounter = 0;
            int slot = 0;
            for (int v = 0; v < kMaxVoices; ++v) {
                if (!u.voices[v].active) {
                    slot = v;
                    break;
                }
            }
            const float offsetL = nextRand(u) * maxOffset;
            const float scatter = spread * (nextRand(u) - 0.5f) * maxOffset;
            const float offsetR = swiftMin(swiftMax(offsetL + scatter, 1.0f), maxOffset);
            const float pan = 0.5f + (nextRand(u) - 0.5f) * spread;

            const float jitter = (nextRand(u) - 0.5f) * 2;
            const float grainRatio = basePitchRatio * portableExp2(float(pitchSemis) * jitter * 0.04f / 12.0f);

            Grain &g = u.voices[slot];
            g.active = true;
            g.readPosL = offsetL;
            g.readPosR = offsetR;
            g.phase = 0;
            g.length = grainSamples;
            g.pitchRatio = grainRatio;
            g.panL = std::sqrt(swiftMax(0.0f, 1 - pan));
            g.panR = std::sqrt(swiftMax(0.0f, pan));
        }

        float wetL = 0;
        float wetR = 0;
        for (int v = 0; v < kMaxVoices; ++v) {
            Grain &g = u.voices[v];
            if (!g.active) { continue; }
            const float phase = g.phase;
            const float window = 0.5f - 0.5f * std::cos(2 * kSwiftPi * phase);
            const float sampleL = u.bufferL.readLinear(g.readPosL);
            const float sampleR = u.bufferR.readLinear(g.readPosR);
            wetL += sampleL * window * g.panL;
            wetR += sampleR * window * g.panR;
            g.readPosL -= g.pitchRatio - 1;
            g.readPosR -= g.pitchRatio - 1;
            g.phase += 1.0f / float(g.length);
            if (g.phase >= 1 || g.readPosL < 1 || g.readPosR < 1) {
                g.active = false;
            }
        }

        const float norm = normRamp ? u.densityNormRamp.next() : densityNorm;
        wetL *= norm;
        wetR *= norm;

        const float gain = fbRamp ? u.feedbackRamp.next() : fb;
        const float fbL = wetL * gain;
        const float fbR = wetR * gain;
        u.fbHpL = fbL - u.fbHpPrevL + hpCoeff * u.fbHpL;
        u.fbHpR = fbR - u.fbHpPrevR + hpCoeff * u.fbHpR;
        u.fbHpPrevL = fbL; u.fbHpPrevR = fbR;
        u.fbInjectL = u.fbHpL;
        u.fbInjectR = u.fbHpR;

        const float mixNow = mixRamping ? u.mixRamp.next() : mix;
        left[i] = dryL * (1 - mixNow) + wetL * mixNow;
        right[i] = dryR * (1 - mixNow) + wetR * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }
    if (normRamp) { u.densityNormRamp.land(); }
    if (fbRamp) { u.feedbackRamp.land(); }

    if (!std::isfinite(u.fbInjectL) || !std::isfinite(u.fbInjectR)) {
        u.fbInjectL = 0; u.fbInjectR = 0;
        u.fbHpL = 0; u.fbHpR = 0;
        u.fbHpPrevL = 0; u.fbHpPrevR = 0;
        u.bufferL.clear(); u.bufferR.clear();
        for (int v = 0; v < kMaxVoices; ++v) { u.voices[v].active = false; }
    }
}

void granularReset(GranularUnit *u) {
    for (int v = 0; v < kMaxVoices; ++v) { u->voices[v] = Grain(); }
    u->bufferL.clear();
    u->bufferR.clear();
    u->spawnCounter = 0;
    u->rng = 1;
    u->fbInjectL = 0; u->fbInjectR = 0;
    u->fbHpL = 0; u->fbHpR = 0;
    u->fbHpPrevL = 0; u->fbHpPrevR = 0;
    u->off = Offsets();
    u->mixRamp.reset();
    u->densityNormRamp.reset();
    u->feedbackRamp.reset();
}

void granularProbe(const GranularUnit *u, GDSPReverbProbe *out) {
    out->rng = u->rng;
    out->spawnCounter = int32_t(u->spawnCounter);
    uint32_t mask = 0;
    for (int v = 0; v < kMaxVoices; ++v) {
        if (u->voices[v].active) { mask |= 1u << v; }
        out->grainReadL[v] = u->voices[v].readPosL;
        out->grainReadR[v] = u->voices[v].readPosR;
        out->grainPhase[v] = u->voices[v].phase;
    }
    out->activeMask = mask;
    out->rampedTargets = (u->densityNormRamp.lastBlockRamped || u->feedbackRamp.lastBlockRamped) ? 1 : 0;
}

} // namespace gdsp::reverb
