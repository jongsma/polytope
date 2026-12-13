#include "Delay.h"
#include "TrackFX.h"

using namespace gdsp;
using namespace gdsp::delay;

// BBDDelay (DSP/BBDDelay.swift), line for line: the clocked shift register
// with its multi-advance loop, the 3-pole anti-alias / reconstruction
// cascades tracking the clock, the slope-1 saturator, the clock LFO, the
// TIME glide and the MIX ramp. Bit-identical to the Swift original when
// ported (-ffp-contract=off, the same libm); the `delay` fixtures pin it.

namespace gdsp::delay {

namespace {

constexpr int64_t kMaxStages = 4096;
constexpr int kAAPoles = 3;
constexpr int64_t kChipStages[4] = {4096, 2048, 1024, 1024};

} // namespace

struct BBDChannel {
    float shiftRegister[kMaxStages] = {};
    int64_t writeIdx = 0;
    float clockAccum = 0;
    float lfoPhase = 0;
    float lastOutput = 0;
    float aaState[kAAPoles] = {};
    float reconState[kAAPoles] = {};
    float dcBlockX = 0, dcBlockY = 0;

    /// ChannelState.clearRegister (vDSP_vclr over every stage).
    void clear() GDSP_NONBLOCKING {
        std::memset(shiftRegister, 0, sizeof(shiftRegister));
        writeIdx = 0;
        clockAccum = 0;
        lfoPhase = 0;
        lastOutput = 0;
        for (float &s : aaState) { s = 0; }
        for (float &s : reconState) { s = 0; }
        dcBlockX = 0;
        dcBlockY = 0;
    }
};

struct BBDUnit {
    int32_t sampleRate = 44100;
    BBDChannel stateL, stateR;
    int64_t cachedChip = -1;
    int64_t stages = 4096;

    int64_t chip = 0;
    float delayMs = 200, feedback = 0.5f, drive = 1.0f, tone = 0.5f;
    float lfoRate = 0, lfoDepth = 0, mix = 0.5f;
    bool syncOn = false;
    double divBase = 5, bpm = 120;

    Offsets off;
    Ramp mixRamp;
    Slew delaySlew;
    float slewBase = 200 * 44.1f;
    bool debugGliding = false;
};

namespace {

/// BBDDelay.saturate: a non-finite input gives 0; PT2399 hard-clips on its
/// asymmetric rails, the MN chips run the slope-1 Padé tanh.
inline float saturate(float x, float drive, int64_t chip) GDSP_NONBLOCKING {
    if (!std::isfinite(x)) { return 0; }
    if (chip == 3) { return swiftMax(-1.2f, swiftMin(1.0f, x * drive)) / drive; }
    return tanhApprox(x * drive) / drive;
}

/// One channel's sample: AA cascade, clocked register advance,
/// reconstruction cascade and (PT2399) the DC blocker. Returns the wet.
inline float channelSample(BBDChannel &s, float dry, float samplesPerTick, float lpCoeff, float feedback,
                           float drive, int64_t chip, int64_t stages, float dcBlockCoeff) GDSP_NONBLOCKING {
    float aaIn = dry;
    for (int p = 0; p < kAAPoles; ++p) {
        s.aaState[p] += lpCoeff * (aaIn - s.aaState[p]);
        aaIn = s.aaState[p];
    }
    const float aaOut = aaIn;
    s.clockAccum += 1.0f / samplesPerTick;
    while (s.clockAccum >= 1.0f) {
        s.clockAccum -= 1.0f;
        const float saturated = saturate(aaOut + s.lastOutput * feedback, drive, chip);
        s.shiftRegister[s.writeIdx] = saturated;
        s.writeIdx = (s.writeIdx + 1) % stages;
        s.lastOutput = s.shiftRegister[s.writeIdx];
    }
    float reconIn = s.lastOutput;
    for (int p = 0; p < kAAPoles; ++p) {
        s.reconState[p] += lpCoeff * (reconIn - s.reconState[p]);
        reconIn = s.reconState[p];
    }
    if (chip == 3) {
        const float in = reconIn;
        const float y = in - s.dcBlockX + dcBlockCoeff * s.dcBlockY;
        s.dcBlockX = in;
        s.dcBlockY = y;
        return y;
    }
    return reconIn;
}

} // namespace

BBDUnit *bbdCreate(int32_t sampleRate) {
    auto *u = new BBDUnit();
    u->sampleRate = sampleRate;
    u->stages = kChipStages[0];
    u->delaySlew.reset(200 * 44.1f);
    return u;
}

void bbdDestroy(BBDUnit *u) { delete u; }

/// BBDDelay.updateParams: the clamps, the chip through Int() (saturating
/// here where Swift traps on a NaN or huge chip).
void bbdUpdate(BBDUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING {
    const int64_t c = swiftInt(p.chip);
    u->chip = c < 0 ? 0 : (c > 3 ? 3 : c);
    u->delayMs = float(swiftMax(1.0, p.time));
    u->feedback = float(swiftMin(0.9, swiftMax(0.0, p.feedback)));
    u->drive = float(swiftMax(0.1, p.drive));
    u->tone = float(swiftMax(0.0, swiftMin(1.0, p.tone)));
    u->lfoRate = float(swiftMax(0.0, p.lfoRate));
    u->lfoDepth = float(swiftMax(0.0, swiftMin(0.5, p.lfoDepth)));
    u->mix = float(swiftMax(0.0, swiftMin(1.0, p.mix)));
    u->syncOn = p.sync != 0;
    u->divBase = p.div;
    u->bpm = p.bpm;
}

void bbdModulate(BBDUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_DL_MIX);
    u->off.feedback = offset(row, GDSP_MODTARGET_DL_FEEDBACK);
    u->off.drive = offset(row, GDSP_MODTARGET_DL_DRIVE);
    u->off.tone = offset(row, GDSP_MODTARGET_DL_TONE);
    u->off.lfoRate = offset(row, GDSP_MODTARGET_DL_LFO_RATE);
    u->off.lfoDepth = offset(row, GDSP_MODTARGET_DL_LFO_DEPTH);
    u->off.time = offset(row, GDSP_MODTARGET_DL_TIME);
    u->off.div = offset(row, GDSP_MODTARGET_DL_DIV_BBD);
}

void bbdProcess(BBDUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    BBDUnit &u = *up;
    constexpr int32_t T = GDSP_DELAY_BBD;
    const Offsets &o = u.off;
    const int64_t chip = u.chip;
    const float delayMs = u.delayMs;
    const float feedback = float(fx::modulatedTyped(GDSP_MODTARGET_DL_FEEDBACK, T, 0, double(u.feedback), o.feedback));
    const float drive = float(fx::modulatedTyped(GDSP_MODTARGET_DL_DRIVE, T, 0, double(u.drive), o.drive));
    const float tone = float(fx::modulatedTyped(GDSP_MODTARGET_DL_TONE, T, 0, double(u.tone), o.tone));
    const float lfoRate = float(fx::modulatedTyped(GDSP_MODTARGET_DL_LFO_RATE, T, 0, double(u.lfoRate), o.lfoRate));
    const float lfoDepth =
        float(fx::modulatedTyped(GDSP_MODTARGET_DL_LFO_DEPTH, T, 0, double(u.lfoDepth), o.lfoDepth));
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_DL_MIX, T, 0, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);
    const float sr = float(u.sampleRate);

    if (chip != u.cachedChip) {
        u.cachedChip = chip;
        u.stages = kChipStages[chip];
        u.stateL.clear();
        u.stateR.clear();
    }

    // Per-block NaN flush on the last cascade pole of each filter.
    if (!std::isfinite(u.stateL.aaState[kAAPoles - 1]) || !std::isfinite(u.stateL.reconState[kAAPoles - 1])
        || !std::isfinite(u.stateR.aaState[kAAPoles - 1]) || !std::isfinite(u.stateR.reconState[kAAPoles - 1])) {
        u.stateL.clear();
        u.stateR.clear();
    }

    const int64_t stages = u.stages;
    const float stagesF = float(stages);
    const float delaySec = delayMs / 1000.0f;
    const float fClockBase = stagesF / delaySec;

    const float baseDelaySamples = delayMs * sr / 1000;
    if (baseDelaySamples != u.slewBase) {
        if (o.time == 0 && o.div == 0 && u.delaySlew.isSettled(u.slewBase)) {
            u.delaySlew.reset(baseDelaySamples);
        }
        u.slewBase = baseDelaySamples;
    }
    const double effMs = modulatedMs(double(delayMs), u.syncOn, u.divBase, u.bpm, o.time, o.div, T,
                                     GDSP_MODTARGET_DL_DIV_BBD);
    const float targetDelaySamples =
        float(effMs) == delayMs ? baseDelaySamples : swiftMax(1.0f, float(effMs) * sr / 1000);
    const bool glide = targetDelaySamples != baseDelaySamples || !u.delaySlew.isSettled(baseDelaySamples);
    if (!glide) { u.delaySlew.reset(baseDelaySamples); }
    u.debugGliding = glide;
    const float glideReach = Slew::kMaxStep * float(frameCount);
    const float blockEndDelaySamples =
        u.delaySlew.current + swiftMax(-glideReach, swiftMin(glideReach, targetDelaySamples - u.delaySlew.current));
    const float fClockFilter = glide ? stagesF / (blockEndDelaySamples / sr) : fClockBase;

    const float lfoPhaseInc = lfoRate / sr;
    const float dcBlockCoeff = 1.0f - (2.0f * kSwiftPi * 5.0f / sr);

    const float lpCutoffClock = fClockFilter / 3.0f;
    const float lpCutoffTone = 500 + tone * 7500;
    const float lpCutoff = lpCutoffClock + (lpCutoffTone - lpCutoffClock) * tone;
    const float lpCoeff = 1 - std::exp(-2 * kSwiftPi * swiftMin(lpCutoff, sr * 0.49f) / sr);

    const float wetGain = drive / (0.5f * (drive + tanhApprox(drive)));

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];
        const float mixNow = mixRamping ? u.mixRamp.next() : mix;

        const float lfoL = lfoDepth > 0 ? std::sin(2 * kSwiftPi * u.stateL.lfoPhase) * lfoDepth : 0;
        const float lfoR = lfoDepth > 0 ? std::sin(2 * kSwiftPi * (u.stateR.lfoPhase + 0.25f)) * lfoDepth : 0;
        u.stateL.lfoPhase += lfoPhaseInc;
        if (u.stateL.lfoPhase >= 1) { u.stateL.lfoPhase -= 1; }
        u.stateR.lfoPhase += lfoPhaseInc;
        if (u.stateR.lfoPhase >= 1) { u.stateR.lfoPhase -= 1; }

        const float fClock = glide ? stagesF / (u.delaySlew.next(targetDelaySamples) / sr) : fClockBase;
        const float fClockL = fClock * (1.0f + lfoL);
        const float fClockR = fClock * (1.0f + lfoR);
        const float samplesPerTickL = sr / swiftMax(fClockL, 1.0f);
        const float samplesPerTickR = sr / swiftMax(fClockR, 1.0f);

        const float wetL = channelSample(u.stateL, dryL, samplesPerTickL, lpCoeff, feedback, drive, chip, stages,
                                         dcBlockCoeff);
        left[i] = dryL * (1 - mixNow) + wetL * wetGain * mixNow;
        const float wetR = channelSample(u.stateR, dryR, samplesPerTickR, lpCoeff, feedback, drive, chip, stages,
                                         dcBlockCoeff);
        right[i] = dryR * (1 - mixNow) + wetR * wetGain * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }
}

void bbdReset(BBDUnit *u) {
    u->stateL.clear();
    u->stateR.clear();
    u->off = Offsets();
    u->mixRamp.reset();
    u->delaySlew.reset(u->slewBase);
}

int64_t bbdLongest(const BBDUnit *u, int32_t sampleRate) {
    return swiftInt(u->delayMs * float(sampleRate) / 1000);
}

void bbdProbe(const BBDUnit *u, GDSPDelayProbe *out) {
    out->gliding = u->debugGliding ? 1 : 0;
    out->slew[0] = u->delaySlew.current;
}

} // namespace gdsp::delay
