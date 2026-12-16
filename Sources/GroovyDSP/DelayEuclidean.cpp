#include "Delay.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::delay;

// EuclideanDelay (DSP/EuclideanDelay.swift), line for line: the taps of a
// Euclidean pattern on a step grid, the one-block (512-sample) tap-set
// crossfade, the TIME glide (A11) and the MIX ramp. Bit-identical to the
// Swift original as ported (-ffp-contract=off, on Darwin libm then), except
// that the tap grid is built at the unit's sample rate (post-migration
// clean-up B; Swift used a literal 44100, identical at 44.1 kHz); the
// `delay` fixtures pin it. The tap gains' pow and the per-block lowpass
// exp are portablePow / portableExpWide (PortableMath.h, portable libm
// follow-up, Task 5).

namespace gdsp::delay {

struct EuclidUnit {
    int32_t sampleRate = 44100;
    CircBuf bufferL, bufferR;
    int64_t bufferCapacity = 1;
    float lpStateL = 0, lpStateR = 0;
    float dcPrevInL = 0, dcPrevOutL = 0;
    float dcPrevInR = 0, dcPrevOutR = 0;

    int64_t tapOffsets[16] = {};
    float tapGains[16] = {};
    int64_t tapCount = 0;
    float tapGainSum = 1;

    int64_t prevTapOffsets[16] = {};
    float prevTapGains[16] = {};
    int64_t prevTapCount = 0;
    int64_t crossfadeRemain = 0;
    int64_t crossfadeTotal = 0;
    int64_t prevTapSlots[16] = {};
    bool crossfadeSlots = false;
    bool debugGliding = false;

    int64_t cachedSteps = 0, cachedTaps = 0;
    float cachedTime = 0;

    int64_t steps = 16, taps = 5;
    float stepMs = 60, feedback = 0.4f, tapDecay = 0.75f, lpCutoff = 6000, mix = 0.5f;
    bool syncOn = false;
    double divBase = 5, bpm = 120;

    Offsets off;
    Ramp mixRamp;

    int64_t tapSlots[16] = {};
    uint8_t patternBuf[32] = {};
    int64_t patternSteps = 0, patternTaps = 0;
    int64_t newOffsets[16] = {};
    float newGains[16] = {};
    int64_t newSlots[16] = {};
    float baseSpp = 0;
    Slew sppSlew;
    float slewBase = 0;
    float lastGainDecay = 0.75f;
};

namespace {

constexpr float kWetTrim = 1.78f;

inline int64_t clampI(int64_t v, int64_t lo, int64_t hi) GDSP_NONBLOCKING {
    return v < lo ? lo : (v > hi ? hi : v);
}

/// Swift `min(rawSpp, maxSppForGrid)`, plus a floor (C++ only) where
/// Swift's later `i * spp` / `writePos - offset` would trap on overflow:
/// a TIME below about -3e15 ms (plan Review Focus: no undefined behaviour).
int64_t gridSpp(float stepMs, float sr, int64_t capacity, int64_t steps) GDSP_NONBLOCKING {
    const int64_t rawSpp = swiftInt(stepMs * sr / 1000);
    const int64_t maxSppForGrid = (capacity - 1) / steps;
    int64_t spp = maxSppForGrid < rawSpp ? maxSppForGrid : rawSpp;
    const int64_t floor = (INT64_MIN / 2) / steps;
    if (spp < floor) { spp = floor; }
    return spp;
}

void rebuildTaps(EuclidUnit &u, int32_t sampleRate) GDSP_NONBLOCKING {
    const float sr = float(sampleRate);
    const int64_t samplesPerStep = gridSpp(u.stepMs, sr, u.bufferCapacity, u.steps);

    const bool layoutChanged = u.steps != u.cachedSteps || u.taps != u.cachedTaps || u.stepMs != u.cachedTime;
    if (layoutChanged && u.cachedSteps > 0 && u.tapCount > 0) {
        for (int64_t i = 0; i < u.tapCount; ++i) {
            u.prevTapOffsets[i] = u.tapOffsets[i];
            u.prevTapGains[i] = u.tapGains[i];
            u.prevTapSlots[i] = u.tapSlots[i];
        }
        u.prevTapCount = u.tapCount;
        u.crossfadeRemain = 512;
        u.crossfadeTotal = 512;
        u.crossfadeSlots = u.steps != u.cachedSteps || u.taps != u.cachedTaps;
    }

    u.cachedSteps = u.steps;
    u.cachedTaps = u.taps;
    u.cachedTime = u.stepMs;

    int64_t newCount = 0;
    for (int i = 0; i < 16; ++i) { u.newOffsets[i] = 0; u.newGains[i] = 0; u.newSlots[i] = 0; }
    int64_t tapIdx = 0;
    // At most 16 taps: a Swift pattern has `taps` <= 16 set steps, but a
    // C-API pattern may set more; the extra set steps are ignored (C++
    // only, no Swift equivalent) so the fixed tap arrays never overflow.
    for (int64_t i = 0; i < u.steps; ++i) {
        if (u.patternBuf[i] != 0 && i > 0 && newCount < 16) {
            u.newOffsets[newCount] = i * samplesPerStep;
            u.newSlots[newCount] = i;
            u.newGains[newCount] = portablePow(u.tapDecay, float(tapIdx));
            newCount += 1;
            tapIdx += 1;
        }
    }
    if (u.patternBuf[0] != 0 && newCount < 16) {
        u.newOffsets[newCount] = u.steps * samplesPerStep;
        u.newSlots[newCount] = u.steps;
        u.newGains[newCount] = portablePow(u.tapDecay, float(tapIdx));
        newCount += 1;
    }
    if (newCount == 0) {
        u.newOffsets[0] = samplesPerStep >= 1 ? samplesPerStep : 1;
        u.newGains[0] = 1.0f;
        u.newSlots[0] = 1;
        newCount = 1;
    }
    for (int64_t i = 0; i < newCount; ++i) {
        u.tapOffsets[i] = u.newOffsets[i];
        u.tapGains[i] = u.newGains[i];
        u.tapSlots[i] = u.newSlots[i];
    }
    u.tapCount = newCount;
    u.baseSpp = float(samplesPerStep);
    u.lastGainDecay = u.tapDecay;

    float gs = 0;
    for (int64_t i = 0; i < newCount; ++i) { gs += u.newGains[i]; }
    u.tapGainSum = swiftMax(1.0f, gs);
}

void retuneGains(EuclidUnit &u, float decay) GDSP_NONBLOCKING {
    float gs = 0;
    for (int64_t i = 0; i < u.tapCount; ++i) {
        const float g = portablePow(decay, float(i));
        u.tapGains[i] = g;
        gs += g;
    }
    u.tapGainSum = swiftMax(1.0f, gs);
    u.lastGainDecay = decay;
}

/// EuclideanDelay.readParams (layoutKey clamps; Int() saturating).
void readParams(EuclidUnit &u, const GDSPDelayParams &p) GDSP_NONBLOCKING {
    u.steps = clampI(swiftInt(p.steps), 4, 32);
    u.taps = clampI(swiftInt(p.taps), 1, 16);
    u.stepMs = float(p.time);
    u.feedback = float(swiftMin(0.9, p.feedback));
    u.tapDecay = float(p.decay);
    u.lpCutoff = float(p.filter);
    u.mix = float(p.mix);
    u.syncOn = p.sync != 0;
    u.divBase = p.div;
    u.bpm = p.bpm;
}

} // namespace

EuclidUnit *euclidCreate(int32_t sampleRate) {
    auto *u = new EuclidUnit();
    u->sampleRate = sampleRate;
    const int64_t maxSamples = int64_t(float(sampleRate) * 8.0f) + 1;
    u->bufferL.init(maxSamples);
    u->bufferR.init(maxSamples);
    u->bufferCapacity = u->bufferL.capacity;
    // generatePatternIfNeeded at the defaults (16 steps, 5 taps).
    for (int i = 0; i < 16; ++i) { u->patternBuf[i] = kDefaultPattern[i]; }
    u->patternSteps = 16;
    u->patternTaps = 5;
    rebuildTaps(*u, u->sampleRate);  // the unit's rate (clean-up B: Swift used a literal 44100)
    u->sppSlew.reset(u->baseSpp);
    u->slewBase = u->baseSpp;
    return u;
}

void euclidDestroy(EuclidUnit *u) {
    u->bufferL.destroy();
    u->bufferR.destroy();
    delete u;
}

void euclidUpdate(EuclidUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING {
    readParams(*u, p);
    // Ruling 4: the published pattern is copied when its layout differs from
    // the unit's; a struct whose layout disagrees with the clamped steps /
    // taps uses the pattern's own. A struct with no valid layout keeps the
    // unit's current one (C++ only; Swift always publishes one).
    const int64_t ps = p.patternSteps, pt = p.patternTaps;
    if (ps >= 4 && ps <= 32 && pt >= 1 && pt <= 16) {
        u->steps = ps;
        u->taps = pt;
        if (u->patternSteps != ps || u->patternTaps != pt) {
            for (int64_t i = 0; i < ps; ++i) { u->patternBuf[i] = p.pattern[i] != 0 ? 1 : 0; }
            u->patternSteps = ps;
            u->patternTaps = pt;
        }
    } else {
        u->steps = u->patternSteps;
        u->taps = u->patternTaps;
    }
    rebuildTaps(*u, u->sampleRate);
}

void euclidModulate(EuclidUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_DL_MIX);
    u->off.feedback = offset(row, GDSP_MODTARGET_DL_FEEDBACK);
    u->off.decay = offset(row, GDSP_MODTARGET_DL_DECAY);
    u->off.filter = offset(row, GDSP_MODTARGET_DL_FILTER);
    u->off.time = offset(row, GDSP_MODTARGET_DL_TIME);
    u->off.div = offset(row, GDSP_MODTARGET_DL_DIV_EUCLID);
}

void euclidProcess(EuclidUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    EuclidUnit &u = *up;
    constexpr int32_t T = GDSP_DELAY_EUCLIDEAN;
    const int64_t steps = u.steps;
    const float stepMs = u.stepMs;
    const Offsets &o = u.off;
    const float feedback = float(fx::modulatedTyped(GDSP_MODTARGET_DL_FEEDBACK, T, 0, double(u.feedback), o.feedback));
    const float lpCutoff = float(fx::modulatedTyped(GDSP_MODTARGET_DL_FILTER, T, 0, double(u.lpCutoff), o.filter));
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_DL_MIX, T, 0, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);
    const float decay = float(fx::modulatedTyped(GDSP_MODTARGET_DL_DECAY, T, 0, double(u.tapDecay), o.decay));

    if (steps != u.cachedSteps || u.taps != u.cachedTaps || stepMs != u.cachedTime) {
        rebuildTaps(u, u.sampleRate);
    }

    // Per-block NaN flush.
    if (!std::isfinite(u.lpStateL) || !std::isfinite(u.lpStateR) || !std::isfinite(u.bufferL.read(1))
        || !std::isfinite(u.bufferR.read(1))) {
        u.bufferL.clear();
        u.bufferR.clear();
        u.lpStateL = 0; u.lpStateR = 0;
        u.dcPrevInL = 0; u.dcPrevOutL = 0;
        u.dcPrevInR = 0; u.dcPrevOutR = 0;
        u.crossfadeRemain = 0;
        u.crossfadeTotal = 0;
    }

    if (decay != u.lastGainDecay) { retuneGains(u, decay); }

    const float sr = float(u.sampleRate);
    if (u.baseSpp != u.slewBase) {
        if (o.time == 0 && o.div == 0 && u.sppSlew.isSettled(u.slewBase)) {
            u.sppSlew.reset(u.baseSpp);
        }
        u.slewBase = u.baseSpp;
    }
    const double effMs = modulatedMs(double(stepMs), u.syncOn, u.divBase, u.bpm, o.time, o.div, T,
                                     GDSP_MODTARGET_DL_DIV_EUCLID);
    float targetSpp = float(effMs) == stepMs
        ? u.baseSpp
        : swiftMin(float(effMs) * sr / 1000, float((u.bufferCapacity - 1) / steps));
    // C++ only: a NaN target (a NaN BPM under a synced division offset)
    // traps in Swift at the first fractional read; hold the grid instead.
    if (targetSpp != targetSpp) { targetSpp = u.baseSpp; }
    const bool glide = targetSpp != u.baseSpp || !u.sppSlew.isSettled(u.baseSpp);
    const float sppMaxStep = Slew::kMaxStep / float(steps);
    if (glide) {
        if (!u.crossfadeSlots) {
            u.crossfadeRemain = 0;
            u.crossfadeTotal = 0;
        }
    } else {
        u.sppSlew.reset(u.baseSpp);
    }
    u.debugGliding = glide;

    const float fbEff = feedback / u.tapGainSum;
    const float wetNorm = kWetTrim / u.tapGainSum;
    const float lpCoeff = 1 - portableExpWide(-2 * kSwiftPi * lpCutoff / sr);
    const float dcCoeff = 0.9995f;

    const int64_t xfadeTotal = u.crossfadeTotal;
    const int64_t xfadeDone = xfadeTotal - u.crossfadeRemain;
    const float oldCap = float(u.bufferCapacity - 2);

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];
        float wetL = 0, wetR = 0;

        if (glide) {
            const float spp = u.sppSlew.next(targetSpp, sppMaxStep);
            for (int64_t ti = 0; ti < u.tapCount; ++ti) {
                const float g = u.tapGains[ti];
                const float off = float(u.tapSlots[ti]) * spp;
                wetL += u.bufferL.readLinear(off) * g;
                wetR += u.bufferR.readLinear(off) * g;
            }
            if (xfadeTotal > 0 && (xfadeDone + i) < xfadeTotal) {
                const float t = float(xfadeDone + i) / float(xfadeTotal);
                float wOldL = 0, wOldR = 0;
                for (int64_t ti = 0; ti < u.prevTapCount; ++ti) {
                    const float g = u.prevTapGains[ti];
                    const float off = swiftMin(float(u.prevTapSlots[ti]) * spp, oldCap);
                    wOldL += u.bufferL.readLinear(off) * g;
                    wOldR += u.bufferR.readLinear(off) * g;
                }
                wetL = t * wetL + (1.0f - t) * wOldL;
                wetR = t * wetR + (1.0f - t) * wOldR;
            }
        } else if (xfadeTotal > 0 && (xfadeDone + i) < xfadeTotal) {
            const float t = float(xfadeDone + i) / float(xfadeTotal);
            const float rampOld = 1.0f - t;
            const float rampNew = t;
            float wNewL = 0, wNewR = 0;
            for (int64_t ti = 0; ti < u.tapCount; ++ti) {
                const float g = u.tapGains[ti];
                wNewL += u.bufferL.read(u.tapOffsets[ti]) * g;
                wNewR += u.bufferR.read(u.tapOffsets[ti]) * g;
            }
            float wOldL = 0, wOldR = 0;
            for (int64_t ti = 0; ti < u.prevTapCount; ++ti) {
                const float g = u.prevTapGains[ti];
                wOldL += u.bufferL.read(u.prevTapOffsets[ti]) * g;
                wOldR += u.bufferR.read(u.prevTapOffsets[ti]) * g;
            }
            wetL = rampNew * wNewL + rampOld * wOldL;
            wetR = rampNew * wNewR + rampOld * wOldR;
        } else {
            for (int64_t ti = 0; ti < u.tapCount; ++ti) {
                const float g = u.tapGains[ti];
                wetL += u.bufferL.read(u.tapOffsets[ti]) * g;
                wetR += u.bufferR.read(u.tapOffsets[ti]) * g;
            }
        }

        u.lpStateL += lpCoeff * (wetL - u.lpStateL);
        u.lpStateR += lpCoeff * (wetR - u.lpStateR);

        const float fbInL = u.lpStateL * fbEff;
        const float fbInR = u.lpStateR * fbEff;
        const float dcOutL = fbInL - u.dcPrevInL + dcCoeff * u.dcPrevOutL;
        const float dcOutR = fbInR - u.dcPrevInR + dcCoeff * u.dcPrevOutR;
        u.dcPrevInL = fbInL; u.dcPrevOutL = dcOutL;
        u.dcPrevInR = fbInR; u.dcPrevOutR = dcOutR;

        u.bufferL.write(dryL + dcOutL);
        u.bufferR.write(dryR + dcOutR);
        const float mixNow = mixRamping ? u.mixRamp.next() : mix;
        left[i] = dryL * (1 - mixNow) + wetL * wetNorm * mixNow;
        right[i] = dryR * (1 - mixNow) + wetR * wetNorm * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }

    if (u.crossfadeRemain > 0) {
        const int64_t r = u.crossfadeRemain - int64_t(frameCount);
        u.crossfadeRemain = r > 0 ? r : 0;
    }
}

void euclidReset(EuclidUnit *u) {
    u->bufferL.clear();
    u->bufferR.clear();
    u->lpStateL = 0; u->lpStateR = 0;
    u->dcPrevInL = 0; u->dcPrevOutL = 0;
    u->dcPrevInR = 0; u->dcPrevOutR = 0;
    u->crossfadeRemain = 0;
    u->crossfadeTotal = 0;
    u->crossfadeSlots = false;
    u->off = Offsets();
    u->mixRamp.reset();
    rebuildTaps(*u, u->sampleRate);
    u->sppSlew.reset(u->baseSpp);
    u->slewBase = u->baseSpp;
}

int64_t euclidLongest(const EuclidUnit *u, int32_t sampleRate) {
    const int64_t spp = gridSpp(u->stepMs, float(sampleRate), u->bufferCapacity, u->steps);
    return u->steps * spp;
}

void euclidProbe(const EuclidUnit *u, GDSPDelayProbe *out) {
    out->gliding = u->debugGliding ? 1 : 0;
    out->crossfadeRemain = int32_t(u->crossfadeRemain);
}

} // namespace gdsp::delay
