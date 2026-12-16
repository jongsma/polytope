#include "Reverb.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::reverb;

// FDNReverb (DSP/FDNReverb.swift), line for line: an 8-line feedback delay
// network with a Hadamard butterfly, a two-stage input diffuser, the SIZE /
// PREDELAY glides, the per-sample line-gain ramp (accumulated as Swift
// writes it, plan ruling 18) and the MIX ramp. Bit-identical to the Swift
// original as ported (-ffp-contract=off, on Darwin libm then); the `reverb`
// fixtures pin it. The per-block exps are the portable ones
// (PortableMath.h, portable libm follow-up, Task 4).

namespace gdsp::reverb {

namespace {
constexpr int64_t kFDNBaseLengths[8] = {1559, 1481, 1367, 1249, 1171, 1049, 983, 877};
}

struct FDNUnit {
    int32_t sampleRate = 44100;
    CircBuf lines[8];
    int64_t lineLengths[8] = {};
    float lossStates[8] = {};
    CircBuf preDelay, diffuser1, diffuser2;
    float outHPL = 0, outHPR = 0, outLPL = 0, outLPR = 0;
    double cachedSize = -1;
    int64_t maxLineLen = 0;
    float lineGains[8] = {};
    double cachedDecayS = -1;
    int32_t cachedSampleRate = 0;

    double size = 1.0, predelayMs = 12, decayS = 2.5;
    float damping = 0.4f, diffusion = 0.65f;
    double lowCut = 80, highCut = 8000;
    float mix = 0.3f;

    Offsets off;
    Ramp mixRamp;

    Slew lineSlews[8];
    Slew tapSlews[4];
    Slew preSlew;
    float lineReadOffsets[8] = {};
    float preTarget = 0;

    // The per-line gain ramps (the shared exact Ramp, one per line).
    Ramp gainRamp[8];
    bool gainRampLast = false;
};

namespace {

bool sizeSlewsSettled(const FDNUnit &u) GDSP_NONBLOCKING {
    for (int i = 0; i < 8; ++i) {
        if (!u.lineSlews[i].isSettled(float(u.lineLengths[i]))) { return false; }
    }
    for (int t = 0; t < 4; ++t) {
        if (!u.tapSlews[t].isSettled(float(u.lineLengths[2 * t] / 3))) { return false; }
    }
    return true;
}

void clearState(FDNUnit &u) GDSP_NONBLOCKING {
    for (int i = 0; i < 8; ++i) { u.lossStates[i] = 0; }
    for (int j = 0; j < 8; ++j) { u.lines[j].clear(); }
    u.preDelay.clear();
    u.diffuser1.clear();
    u.diffuser2.clear();
    u.outHPL = 0; u.outHPR = 0;
    u.outLPL = 0; u.outLPR = 0;
}

} // namespace

FDNUnit *fdnCreate(int32_t sampleRate) {
    auto *u = new FDNUnit();
    u->sampleRate = sampleRate;
    const float sr = float(sampleRate);
    const int64_t computedMaxLineLen = swiftInt(float(1559) * 3.0f * sr / 44100.0f) + 4;
    u->maxLineLen = computedMaxLineLen;
    for (auto &l : u->lines) { l.init(computedMaxLineLen); }
    u->preDelay.init(swiftInt(sr * 0.1f) + 4);
    u->diffuser1.init(swiftInt(float(142) * sr / 44100) + 4);
    u->diffuser2.init(swiftInt(float(107) * sr / 44100) + 4);
    return u;
}

void fdnDestroy(FDNUnit *u) {
    for (auto &l : u->lines) { l.destroy(); }
    u->preDelay.destroy();
    u->diffuser1.destroy();
    u->diffuser2.destroy();
    delete u;
}

void fdnUpdate(FDNUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING {
    u->size = swiftMax(0.1, swiftMin(3.0, p.size));
    u->predelayMs = swiftMax(0.0, swiftMin(100.0, p.predelay));
    u->decayS = swiftMax(0.1, swiftMin(20.0, p.decay));
    u->damping = swiftMax(0.0f, swiftMin(1.0f, float(p.damping)));
    u->diffusion = swiftMax(0.0f, swiftMin(1.0f, float(p.diffusion)));
    u->lowCut = swiftMax(20.0, swiftMin(500.0, p.lowCut));
    u->highCut = swiftMax(1000.0, swiftMin(20000.0, p.highCut));
    u->mix = swiftMax(0.0f, swiftMin(1.0f, float(p.mix)));
}

void fdnModulate(FDNUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_RV_MIX);
    u->off.decay = offset(row, GDSP_MODTARGET_RV_DECAY);
    u->off.damping = offset(row, GDSP_MODTARGET_RV_DAMPING);
    u->off.diffusion = offset(row, GDSP_MODTARGET_RV_DIFFUSION);
    u->off.lowCut = offset(row, GDSP_MODTARGET_RV_LOW_CUT);
    u->off.highCut = offset(row, GDSP_MODTARGET_RV_HIGH_CUT);
    u->off.size = offset(row, GDSP_MODTARGET_RV_SIZE);
    u->off.predelay = offset(row, GDSP_MODTARGET_RV_PREDELAY);
}

void fdnProcess(FDNUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    FDNUnit &u = *up;
    constexpr int32_t T = GDSP_REVERB_FDN;
    const Offsets &o = u.off;
    const double size = fx::modulatedTyped(GDSP_MODTARGET_RV_SIZE, 0, T, u.size, o.size);
    const double predelayMs = fx::modulatedTyped(GDSP_MODTARGET_RV_PREDELAY, 0, T, u.predelayMs, o.predelay);
    const double decayS = fx::modulatedTyped(GDSP_MODTARGET_RV_DECAY, 0, T, u.decayS, o.decay);
    const float damping = float(fx::modulatedTyped(GDSP_MODTARGET_RV_DAMPING, 0, T, double(u.damping), o.damping));
    const float diffusion =
        float(fx::modulatedTyped(GDSP_MODTARGET_RV_DIFFUSION, 0, T, double(u.diffusion), o.diffusion));
    const double lowCut = fx::modulatedTyped(GDSP_MODTARGET_RV_LOW_CUT, 0, T, u.lowCut, o.lowCut);
    const double highCut = fx::modulatedTyped(GDSP_MODTARGET_RV_HIGH_CUT, 0, T, u.highCut, o.highCut);
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_RV_MIX, 0, T, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);

    const int32_t sampleRate = u.sampleRate;
    const float sr = float(sampleRate);

    const bool srChanged = sampleRate != u.cachedSampleRate;
    if (size != u.cachedSize || decayS != u.cachedDecayS || srChanged) {
        const bool fresh = u.cachedSize == -1 || srChanged;
        // A SIZE turn (modulated or not) glides: the slews below chase the
        // new lengths. Only a fresh start snaps (no history to glide through).
        const bool snap = fresh;
        u.cachedSize = size;
        u.cachedDecayS = decayS;
        u.cachedSampleRate = sampleRate;
        for (int i = 0; i < 8; ++i) {
            const float base = float(kFDNBaseLengths[i]);
            const int64_t scaled = swiftInt(base * float(size) * sr / 44100.0f);
            const int64_t hi = u.maxLineLen - 1;
            const int64_t m = scaled < hi ? scaled : hi;
            u.lineLengths[i] = m > 4 ? m : 4;
            const float delayS = float(u.lineLengths[i]) / sr;
            u.lineGains[i] = portableExpWide(-6.908f * delayS / float(decayS));
        }
        if (snap) {
            for (int i = 0; i < 8; ++i) {
                u.lineSlews[i].reset(float(u.lineLengths[i]));
                u.lineReadOffsets[i] = float(u.lineLengths[i]);
            }
            for (int t = 0; t < 4; ++t) { u.tapSlews[t].reset(float(u.lineLengths[2 * t] / 3)); }
        }
        if (fresh) {
            for (int j = 0; j < 8; ++j) { u.gainRamp[j].snap(u.lineGains[j]); }
        }
    }
    const bool sizeGlide = o.size != 0 || !sizeSlewsSettled(u);
    const bool gainsModulated = sizeGlide || o.decay != 0;
    const bool gainRamp = gainsModulated || u.gainRampLast;
    u.gainRampLast = gainsModulated;
    for (int j = 0; j < 8; ++j) {
        if (gainRamp) { u.gainRamp[j].begin(u.lineGains[j], frameCount); }
        else { u.gainRamp[j].snap(u.lineGains[j]); }
    }

    const int64_t pre = swiftInt(float(predelayMs) * sr / 1000.0f);
    const int64_t preDelaySamples = pre > 1 ? pre : 1;
    const float newPreTarget = float(preDelaySamples);
    // A PREDELAY turn (modulated or not) glides; only a fresh start snaps.
    if (u.preTarget == 0 || srChanged) {
        u.preSlew.reset(newPreTarget);
    }
    u.preTarget = newPreTarget;
    const bool preGlide = o.predelay != 0 || !u.preSlew.isSettled(newPreTarget);

    const float dampCoeff = 0.2f + damping * 0.7f;
    const float hpCoeff = 1 - portableExpWide(-2 * kSwiftPi * float(lowCut) / sr);
    const float lpCoeff = 1 - portableExpWide(-2 * kSwiftPi * swiftMin(float(highCut), sr * 0.45f) / sr);
    const float apGain = diffusion * 0.7f;

    if (!std::isfinite(u.lossStates[0])) { clearState(u); }

    const float invSqrtN = 1.0f / std::sqrt(8.0f);

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];
        const float monoIn = (dryL + dryR) * 0.5f;

        u.preDelay.write(monoIn);
        const float preDelayed = preGlide
            ? u.preDelay.readLinear(u.preSlew.next(newPreTarget))
            : u.preDelay.read(preDelaySamples);

        const float d1Out = u.diffuser1.read(u.diffuser1.capacity - 4);
        const float d1In = preDelayed + d1Out * apGain;
        u.diffuser1.write(d1In);
        const float afterD1 = d1Out - d1In * apGain;

        const float d2Out = u.diffuser2.read(u.diffuser2.capacity - 4);
        const float d2In = afterD1 + d2Out * apGain;
        u.diffuser2.write(d2In);
        const float afterD2 = d2Out - d2In * apGain;

        if (sizeGlide) {
            for (int j = 0; j < 8; ++j) {
                const float readOffset = u.lineSlews[j].next(float(u.lineLengths[j]));
                u.lineReadOffsets[j] = readOffset;
                const float tail = u.lines[j].readLinear(readOffset);
                u.lossStates[j] = dampCoeff * u.lossStates[j] + (1 - dampCoeff) * tail;
            }
        } else {
            for (int j = 0; j < 8; ++j) {
                u.lossStates[j] = dampCoeff * u.lossStates[j] + (1 - dampCoeff) * u.lines[j].read(u.lineLengths[j]);
            }
        }

        if (gainRamp) {
            for (int j = 0; j < 8; ++j) { u.gainRamp[j].next(); }
        }
        float x0 = u.lossStates[0] * (gainRamp ? u.gainRamp[0].current : u.lineGains[0]);
        float x1 = u.lossStates[1] * (gainRamp ? u.gainRamp[1].current : u.lineGains[1]);
        float x2 = u.lossStates[2] * (gainRamp ? u.gainRamp[2].current : u.lineGains[2]);
        float x3 = u.lossStates[3] * (gainRamp ? u.gainRamp[3].current : u.lineGains[3]);
        float x4 = u.lossStates[4] * (gainRamp ? u.gainRamp[4].current : u.lineGains[4]);
        float x5 = u.lossStates[5] * (gainRamp ? u.gainRamp[5].current : u.lineGains[5]);
        float x6 = u.lossStates[6] * (gainRamp ? u.gainRamp[6].current : u.lineGains[6]);
        float x7 = u.lossStates[7] * (gainRamp ? u.gainRamp[7].current : u.lineGains[7]);

        // Hadamard butterfly (3 stages for N = 8).
        const float y0 = x0 + x1, y1 = x0 - x1;
        const float y2 = x2 + x3, y3 = x2 - x3;
        const float y4 = x4 + x5, y5 = x4 - x5;
        const float y6 = x6 + x7, y7 = x6 - x7;

        x0 = y0 + y2; x1 = y1 + y3; x2 = y0 - y2; x3 = y1 - y3;
        x4 = y4 + y6; x5 = y5 + y7; x6 = y4 - y6; x7 = y5 - y7;

        const float z0 = (x0 + x4) * invSqrtN;
        const float z1 = (x1 + x5) * invSqrtN;
        const float z2 = (x2 + x6) * invSqrtN;
        const float z3 = (x3 + x7) * invSqrtN;
        const float z4 = (x0 - x4) * invSqrtN;
        const float z5 = (x1 - x5) * invSqrtN;
        const float z6 = (x2 - x6) * invSqrtN;
        const float z7 = (x3 - x7) * invSqrtN;

        const float inj = afterD2 * 0.5f;
        u.lines[0].write(z0 + inj);
        u.lines[1].write(z1 + inj);
        u.lines[2].write(z2 + inj);
        u.lines[3].write(z3 + inj);
        u.lines[4].write(z4 + inj);
        u.lines[5].write(z5 + inj);
        u.lines[6].write(z6 + inj);
        u.lines[7].write(z7 + inj);

        float wetL, wetR;
        if (sizeGlide) {
            const float a = u.lines[0].readLinear(u.tapSlews[0].next(float(u.lineLengths[0] / 3)));
            wetL = a + u.lines[2].readLinear(u.tapSlews[1].next(float(u.lineLengths[2] / 3)));
            const float b = u.lines[4].readLinear(u.tapSlews[2].next(float(u.lineLengths[4] / 3)));
            wetR = b + u.lines[6].readLinear(u.tapSlews[3].next(float(u.lineLengths[6] / 3)));
        } else {
            wetL = u.lines[0].read(u.lineLengths[0] / 3) + u.lines[2].read(u.lineLengths[2] / 3);
            wetR = u.lines[4].read(u.lineLengths[4] / 3) + u.lines[6].read(u.lineLengths[6] / 3);
        }

        u.outHPL += hpCoeff * (wetL - u.outHPL);
        u.outHPR += hpCoeff * (wetR - u.outHPR);
        const float hpL = wetL - u.outHPL;
        const float hpR = wetR - u.outHPR;

        u.outLPL += lpCoeff * (hpL - u.outLPL);
        u.outLPR += lpCoeff * (hpR - u.outLPR);

        const float mixNow = mixRamping ? u.mixRamp.next() : mix;
        left[i] = dryL * (1 - mixNow) + u.outLPL * mixNow;
        right[i] = dryR * (1 - mixNow) + u.outLPR * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }
    if (gainRamp) {
        for (int j = 0; j < 8; ++j) { u.gainRamp[j].land(); }
    }
}

void fdnMarkFresh(FDNUnit *u) GDSP_NONBLOCKING {
    u->cachedSize = -1;
    u->preTarget = 0;
}

void fdnReset(FDNUnit *u) {
    clearState(*u);
    u->cachedSize = -1;
    u->cachedDecayS = -1;
    u->cachedSampleRate = 0;
    u->off = Offsets();
    u->mixRamp.reset();
    u->preTarget = 0;
    u->gainRampLast = false;
}

int32_t fdnPredelaySamples(const FDNUnit *u, int32_t sampleRate) {
    const int64_t n = swiftInt(float(u->predelayMs) * float(sampleRate) / 1000);
    return int32_t(n);
}

void fdnProbe(const FDNUnit *u, GDSPReverbProbe *out) {
    int n = 0;
    for (int i = 0; i < 8; ++i, ++n) {
        out->slewCurrent[n] = u->lineReadOffsets[i];
        out->slewTarget[n] = float(u->lineLengths[i]);
    }
    for (int t = 0; t < 4; ++t, ++n) {
        out->slewCurrent[n] = u->tapSlews[t].current;
        out->slewTarget[n] = float(u->lineLengths[2 * t] / 3);
    }
    out->slewCurrent[n] = u->preSlew.current;
    out->slewTarget[n] = u->preTarget;
    out->slewCount = n + 1;
}

} // namespace gdsp::reverb
