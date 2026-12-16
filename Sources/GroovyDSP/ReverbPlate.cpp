#include "Reverb.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::reverb;

// PlateReverb (DSP/PlateReverb.swift), line for line: a Dattorro-style
// plate with four input allpasses and two cross-coupled tank loops (tank
// line, smoothing damper, tank allpass), the MOD LFO's integer read
// offsets, the SIZE glides, the tank-feedback ramp and the MIX ramp.
// Bit-identical to the Swift original as ported (-ffp-contract=off, on
// Darwin libm then); the `reverb` fixtures pin it.
// The per-block exps are the portable ones (PortableMath.h, portable libm
// follow-up, Task 4). The MOD LFO's per-sample sin stays on libm, a final
// exemption (plan R-10: the scalar portable sin cost +1.7 % on Waveguide
// Plate sends, a 64-frame vectorised batch +2.8 % over 81fb72a).

namespace gdsp::reverb {

namespace {
// ReverbPrimes.plateAllpassLengths: input allpasses 0-3, tank allpasses 6 / 7.
constexpr int64_t kInputLengths[4] = {142, 107, 379, 277};
constexpr int64_t kTankApLLength = 1800;
constexpr int64_t kTankApRLength = 2656;
}

struct PlateUnit {
    int32_t sampleRate = 44100;
    CircBuf inputAllpass[4];
    CircBuf tankL, tankR, tankApL, tankApR;

    float prevTankL = 0, prevTankR = 0;
    float hpStateL = 0, hpStateR = 0;
    float dampL = 0, dampR = 0;

    float modPhase = 0;
    double cachedSize = -1;
    int32_t cachedSampleRate = 0;
    int64_t scaledInputLengths[4] = {};
    int64_t scaledTankLength = 4000;
    int64_t scaledTankApL = 1800;
    int64_t scaledTankApR = 2656;

    double size = 1.0, decayS = 2.0;
    float damping = 0.35f, diffusion = 0.75f, mod = 0.25f;
    double lowCut = 100;
    float mix = 0.3f;

    Offsets off;
    Ramp mixRamp;

    Slew inputSlews[4];
    Slew tankSlew, tankApLSlew, tankApRSlew, tapSlew;

    Ramp tankFbRamp;
};

namespace {

inline int64_t min64(int64_t a, int64_t b) GDSP_NONBLOCKING { return b < a ? b : a; }
inline int64_t max64(int64_t a, int64_t b) GDSP_NONBLOCKING { return b >= a ? b : a; }

bool sizeSlewsSettled(const PlateUnit &u) GDSP_NONBLOCKING {
    for (int a = 0; a < 4; ++a) {
        if (!u.inputSlews[a].isSettled(float(u.scaledInputLengths[a]))) { return false; }
    }
    return u.tankSlew.isSettled(float(u.scaledTankLength))
        && u.tankApLSlew.isSettled(float(u.scaledTankApL))
        && u.tankApRSlew.isSettled(float(u.scaledTankApR))
        && u.tapSlew.isSettled(float(u.scaledTankLength / 3));
}

} // namespace

PlateUnit *plateCreate(int32_t sampleRate) {
    auto *u = new PlateUnit();
    u->sampleRate = sampleRate;
    const float sr = float(sampleRate);
    for (int i = 0; i < 4; ++i) {
        u->inputAllpass[i].init(swiftInt(float(kInputLengths[i]) * 2.0f * sr / 44100) + 8);
    }
    const int64_t tankCapacity = swiftInt(float(4000) * 2.0f * sr / 44100) + 8 + 8;
    u->tankL.init(tankCapacity);
    u->tankR.init(tankCapacity);
    u->tankApL.init(swiftInt(float(kTankApLLength) * 2.0f * sr / 44100) + 8);
    u->tankApR.init(swiftInt(float(kTankApRLength) * 2.0f * sr / 44100) + 8);
    return u;
}

void plateDestroy(PlateUnit *u) {
    for (auto &a : u->inputAllpass) { a.destroy(); }
    u->tankL.destroy();
    u->tankR.destroy();
    u->tankApL.destroy();
    u->tankApR.destroy();
    delete u;
}

void plateUpdate(PlateUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING {
    u->size = swiftMax(0.3, swiftMin(2.0, p.size));
    u->decayS = swiftMax(0.3, swiftMin(10.0, p.decay));
    u->damping = swiftMax(0.0f, swiftMin(1.0f, float(p.damping)));
    u->diffusion = swiftMax(0.0f, swiftMin(1.0f, float(p.diffusion)));
    u->mod = swiftMax(0.0f, swiftMin(1.0f, float(p.mod)));
    u->lowCut = swiftMax(20.0, swiftMin(500.0, p.lowCut));
    u->mix = swiftMax(0.0f, swiftMin(1.0f, float(p.mix)));
}

void plateModulate(PlateUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_RV_MIX);
    u->off.decay = offset(row, GDSP_MODTARGET_RV_DECAY);
    u->off.damping = offset(row, GDSP_MODTARGET_RV_DAMPING);
    u->off.diffusion = offset(row, GDSP_MODTARGET_RV_DIFFUSION);
    u->off.mod = offset(row, GDSP_MODTARGET_RV_MOD);
    u->off.lowCut = offset(row, GDSP_MODTARGET_RV_LOW_CUT);
    u->off.size = offset(row, GDSP_MODTARGET_RV_SIZE);
}

void plateProcess(PlateUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    PlateUnit &u = *up;
    constexpr int32_t T = GDSP_REVERB_PLATE;
    const Offsets &o = u.off;
    const double size = fx::modulatedTyped(GDSP_MODTARGET_RV_SIZE, 0, T, u.size, o.size);
    const double decayS = fx::modulatedTyped(GDSP_MODTARGET_RV_DECAY, 0, T, u.decayS, o.decay);
    const float damping = float(fx::modulatedTyped(GDSP_MODTARGET_RV_DAMPING, 0, T, double(u.damping), o.damping));
    const float diffusion =
        float(fx::modulatedTyped(GDSP_MODTARGET_RV_DIFFUSION, 0, T, double(u.diffusion), o.diffusion));
    const float mod = float(fx::modulatedTyped(GDSP_MODTARGET_RV_MOD, 0, T, double(u.mod), o.mod));
    const double lowCut = fx::modulatedTyped(GDSP_MODTARGET_RV_LOW_CUT, 0, T, u.lowCut, o.lowCut);
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_RV_MIX, 0, T, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);

    const int32_t sampleRate = u.sampleRate;
    const float sr = float(sampleRate);

    const bool fresh = u.cachedSize == -1 || sampleRate != u.cachedSampleRate;
    if (size != u.cachedSize || fresh) {
        // A SIZE turn (modulated or not) glides: the slews below chase the
        // new lengths. Only a fresh start snaps (no history to glide through).
        const bool snap = fresh;
        u.cachedSize = size;
        u.cachedSampleRate = sampleRate;
        for (int i = 0; i < 4; ++i) {
            u.scaledInputLengths[i] = min64(u.inputAllpass[i].capacity - 1,
                swiftInt(float(kInputLengths[i]) * float(size) * sr / 44100));
        }
        u.scaledTankLength = min64(u.tankL.capacity - 1, swiftInt(float(4000) * float(size) * sr / 44100));
        u.scaledTankApL = min64(u.tankApL.capacity - 1,
            swiftInt(float(kTankApLLength) * float(size) * sr / 44100));
        u.scaledTankApR = min64(u.tankApR.capacity - 1,
            swiftInt(float(kTankApRLength) * float(size) * sr / 44100));
        if (snap) {
            for (int a = 0; a < 4; ++a) { u.inputSlews[a].reset(float(u.scaledInputLengths[a])); }
            u.tankSlew.reset(float(u.scaledTankLength));
            u.tankApLSlew.reset(float(u.scaledTankApL));
            u.tankApRSlew.reset(float(u.scaledTankApR));
            u.tapSlew.reset(float(u.scaledTankLength / 3));
        }
    }
    const bool sizeGlide = o.size != 0 || !sizeSlewsSettled(u);
    const float tankTarget = float(u.scaledTankLength);
    const float tankMaxRead = float(u.tankL.capacity - 1);

    const float loopPeriod = (float(u.scaledTankLength) + float(u.scaledTankApL)
                              + float(u.scaledTankLength) + float(u.scaledTankApR)) * 0.5f;
    const float tankDelayS = loopPeriod / sr;
    const float tankFb = portableExpWide(-6.908f * tankDelayS / float(decayS));
    if (fresh) { u.tankFbRamp.reset(); }
    const bool fbRamp = u.tankFbRamp.beginBlock(tankFb, sizeGlide || o.decay != 0, frameCount);

    const float apGain = diffusion * 0.625f;
    const float dampCoeff = 0.05f + damping * 0.7f;
    const float hpCoeff = 1 - portableExpWide(-2 * kSwiftPi * float(lowCut) / sr);
    const float modInc = 0.8f / sr;
    const float modDepth = mod * 8;

    if (!std::isfinite(u.prevTankL)) {
        u.prevTankL = 0; u.prevTankR = 0;
        u.dampL = 0; u.dampR = 0;
        u.hpStateL = 0; u.hpStateR = 0;
        for (int i = 0; i < 4; ++i) { u.inputAllpass[i].clear(); }
        u.tankL.clear(); u.tankR.clear();
        u.tankApL.clear(); u.tankApR.clear();
    }

    const int64_t tapLength = u.scaledTankLength / 3;
    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];
        const float monoIn = (dryL + dryR) * 0.5f;

        u.modPhase += modInc;
        if (u.modPhase >= 1) { u.modPhase -= 1; }
        const int64_t modOffset = swiftInt(std::sin(2 * kSwiftPi * u.modPhase) * modDepth);

        float sig = monoIn;
        for (int a = 0; a < 4; ++a) {
            const float delayed = sizeGlide
                ? u.inputAllpass[a].readLinear(u.inputSlews[a].next(float(u.scaledInputLengths[a])))
                : u.inputAllpass[a].read(u.scaledInputLengths[a]);
            const float apIn = sig + delayed * apGain;
            u.inputAllpass[a].write(apIn);
            sig = delayed - apIn * apGain;
        }

        const float fb = fbRamp ? u.tankFbRamp.next() : tankFb;
        const float tankInL = sig + u.prevTankR * fb;
        const float tankInR = sig + u.prevTankL * fb;

        float tankDelayedL, tankDelayedR;
        if (sizeGlide) {
            const float len = u.tankSlew.next(tankTarget);
            tankDelayedL = u.tankL.readLinear(swiftMin(tankMaxRead, swiftMax(1.0f, len + float(modOffset))));
            tankDelayedR = u.tankR.readLinear(swiftMin(tankMaxRead, swiftMax(1.0f, len - float(modOffset))));
        } else {
            const int64_t tankReadL = min64(u.tankL.capacity - 1, max64(1, u.scaledTankLength + modOffset));
            const int64_t tankReadR = min64(u.tankR.capacity - 1, max64(1, u.scaledTankLength - modOffset));
            tankDelayedL = u.tankL.read(tankReadL);
            tankDelayedR = u.tankR.read(tankReadR);
        }
        u.tankL.write(tankInL);
        u.tankR.write(tankInR);

        u.dampL = dampCoeff * u.dampL + (1 - dampCoeff) * tankDelayedL;
        u.dampR = dampCoeff * u.dampR + (1 - dampCoeff) * tankDelayedR;

        const float tankApOutL = sizeGlide
            ? u.tankApL.readLinear(u.tankApLSlew.next(float(u.scaledTankApL)))
            : u.tankApL.read(u.scaledTankApL);
        const float tankApInL = u.dampL + tankApOutL * apGain;
        u.tankApL.write(tankApInL);
        const float afterApL = tankApOutL - tankApInL * apGain;

        const float tankApOutR = sizeGlide
            ? u.tankApR.readLinear(u.tankApRSlew.next(float(u.scaledTankApR)))
            : u.tankApR.read(u.scaledTankApR);
        const float tankApInR = u.dampR + tankApOutR * apGain;
        u.tankApR.write(tankApInR);
        const float afterApR = tankApOutR - tankApInR * apGain;

        u.prevTankL = afterApL;
        u.prevTankR = afterApR;

        float wetL, wetR;
        if (sizeGlide) {
            const float tap = u.tapSlew.next(float(tapLength));
            wetL = afterApL + u.tankR.readLinear(tap) * 0.5f;
            wetR = afterApR + u.tankL.readLinear(tap) * 0.5f;
        } else {
            wetL = afterApL + u.tankR.read(tapLength) * 0.5f;
            wetR = afterApR + u.tankL.read(tapLength) * 0.5f;
        }

        u.hpStateL += hpCoeff * (wetL - u.hpStateL);
        u.hpStateR += hpCoeff * (wetR - u.hpStateR);
        const float outL = wetL - u.hpStateL;
        const float outR = wetR - u.hpStateR;

        const float mixNow = mixRamping ? u.mixRamp.next() : mix;
        left[i] = dryL * (1 - mixNow) + outL * mixNow;
        right[i] = dryR * (1 - mixNow) + outR * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }
    if (fbRamp) { u.tankFbRamp.land(); }
}

void plateMarkFresh(PlateUnit *u) GDSP_NONBLOCKING { u->cachedSize = -1; }

void plateReset(PlateUnit *u) {
    for (int i = 0; i < 4; ++i) { u->inputAllpass[i].clear(); }
    u->tankL.clear(); u->tankR.clear();
    u->tankApL.clear(); u->tankApR.clear();
    u->prevTankL = 0; u->prevTankR = 0;
    u->hpStateL = 0; u->hpStateR = 0;
    u->dampL = 0; u->dampR = 0;
    u->modPhase = 0;
    u->cachedSize = -1;
    u->cachedSampleRate = 0;
    u->off = Offsets();
    u->mixRamp.reset();
    u->tankFbRamp.reset();
}

void plateProbe(const PlateUnit *u, GDSPReverbProbe *out) {
    int n = 0;
    for (int a = 0; a < 4; ++a, ++n) {
        out->slewCurrent[n] = u->inputSlews[a].current;
        out->slewTarget[n] = float(u->scaledInputLengths[a]);
    }
    out->slewCurrent[n] = u->tankSlew.current;   out->slewTarget[n++] = float(u->scaledTankLength);
    out->slewCurrent[n] = u->tankApLSlew.current; out->slewTarget[n++] = float(u->scaledTankApL);
    out->slewCurrent[n] = u->tankApRSlew.current; out->slewTarget[n++] = float(u->scaledTankApR);
    out->slewCurrent[n] = u->tapSlew.current;    out->slewTarget[n++] = float(u->scaledTankLength / 3);
    out->slewCount = n;
    out->rampedTargets = u->tankFbRamp.lastBlockRamped ? 1 : 0;
}

} // namespace gdsp::reverb
