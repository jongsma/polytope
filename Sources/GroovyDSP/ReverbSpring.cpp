#include "Reverb.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::reverb;

// SpringReverb (DSP/SpringReverb.swift), line for line: three springs of
// four Schroeder allpasses each, the tanh driver with its level makeup, the
// BOUNCE rotation (Rodrigues about the (1,1,1) axis), the TONE tilt, the
// TENSION glides and the five block ramps plus the MIX ramp. Bit-identical
// to the Swift original when ported, pinned since by the `reverb` fixtures
// (-ffp-contract=off). The rotation's cos and sin are the portable ones
// (PortableMath.h, post-migration clean-up B; before, Darwin fused the
// pair into one sincos call). The per-block exps and the makeup's tanh are
// portable too (portable libm follow-up, Task 4; the makeup's numerator,
// a tanh of constants, is a bit-pattern literal of the Darwin value), and
// so is the driver's per-sample tanh (portableTanhScalar, Task 7).

namespace gdsp::reverb {

namespace {
constexpr int64_t kSpringLengths[3][4] = {
    {97, 139, 173, 211},
    {113, 163, 197, 241},
    {127, 181, 223, 269},
};
constexpr float kStageMaxStep = Slew::kMaxStep / 4;
// The driver's makeup: tanh(kDriveScale * kMakeupRefDrive) / tanh(kDriveScale
// * drive), exactly 1 at the default drive (kMakeupRefDrive).
constexpr float kDriveScale = 0.25f;
constexpr float kMakeupRefDrive = 1.2f;

/// The BOUNCE rotation coefficients, in SpringReverb.process's layout.
struct Rotation {
    float diag, fwd, bwd;
};

inline Rotation rotation(float bounce) GDSP_NONBLOCKING {
    const float theta = bounce * (2 * kSwiftPi / 3);
    const float cosT = portableCos(theta);
    const float sinT = portableSin(theta);
    const float rotDiagBase = (1 - cosT) / 3;
    const float rotCosScaled = cosT;
    const float rotOff = (1 - cosT) / 3;
    const float rotSin = sinT / std::sqrt(3.0f);
    return {rotCosScaled + rotDiagBase, rotOff - rotSin, rotOff + rotSin};
}
} // namespace

struct SpringUnit {
    int32_t sampleRate = 44100;
    CircBuf buffers[3][4];
    int64_t lengths[3][4] = {};
    float cachedTension = -1;
    int32_t cachedSampleRate = 0;
    float springState[3] = {};
    float hpStateL = 0, hpStateR = 0;
    float lpState[3] = {};
    float toneStateL = 0, toneStateR = 0;

    float tension = 0.5f;
    double decayS = 2.0;
    float bounce = 0.3f, tone = 0.55f, damping = 0.3f, drive = kMakeupRefDrive, mix = 0.35f;

    Offsets off;
    Ramp mixRamp;
    Slew slews[12];
    Ramp feedbackRamp, toneRamp, toneCoeffRamp, driveRamp, makeupRamp;
    float rawChainLength = 0;
};

namespace {

bool slewsSettled(const SpringUnit &u) GDSP_NONBLOCKING {
    for (int s = 0; s < 3; ++s) {
        for (int j = 0; j < 4; ++j) {
            if (!u.slews[s * 4 + j].isSettled(float(u.lengths[s][j]))) { return false; }
        }
    }
    return true;
}

/// One spring: four allpasses in series, then the damping lowpass.
inline float runSpring(SpringUnit &u, int s, float sig, bool glide, float dampCoeff) GDSP_NONBLOCKING {
    for (int j = 0; j < 4; ++j) {
        const float delayed = glide
            ? u.buffers[s][j].readLinear(u.slews[s * 4 + j].next(float(u.lengths[s][j]), kStageMaxStep))
            : u.buffers[s][j].read(u.lengths[s][j]);
        const float apOut = delayed - sig * 0.7f;
        u.buffers[s][j].write(sig + apOut * 0.7f);
        sig = apOut;
    }
    u.lpState[s] += dampCoeff * (sig - u.lpState[s]);
    return u.lpState[s];
}

} // namespace

// tanh(kDriveScale * kMakeupRefDrive) as Darwin libm gives it (plan ruling 5:
// the literal is the authority; PortableLiteralTests pins it to libm and the
// portable tanh). The static_assert fails the build if either constant moves.
// portable-literal: springMakeupNumerator
constexpr float kMakeupNumerator = std::bit_cast<float>(0x3E9526EEu);
static_assert(std::bit_cast<uint32_t>(kDriveScale * kMakeupRefDrive) == 0x3E99999Au);

float springDriveMakeup(float drive) GDSP_NONBLOCKING {
    return kMakeupNumerator / portableTanhScalar(kDriveScale * drive);
}

void springRotation(float bounce, float out[3]) GDSP_NONBLOCKING {
    const Rotation r = rotation(bounce);
    out[0] = r.diag;
    out[1] = r.fwd;
    out[2] = r.bwd;
}

SpringUnit *springCreate(int32_t sampleRate) {
    auto *u = new SpringUnit();
    u->sampleRate = sampleRate;
    const float sr = float(sampleRate);
    for (int s = 0; s < 3; ++s) {
        for (int j = 0; j < 4; ++j) {
            u->buffers[s][j].init(swiftInt(float(kSpringLengths[s][j]) * sr / 44100) * 3 + 4);
        }
    }
    // Swift: per spring the lengths summed from 0, those sums summed from
    // 0, then / 3.
    float total = 0;
    for (int s = 0; s < 3; ++s) {
        float sum = 0;
        for (int j = 0; j < 4; ++j) { sum = sum + float(kSpringLengths[s][j]); }
        total = total + sum;
    }
    u->rawChainLength = total / 3.0f;
    return u;
}

void springDestroy(SpringUnit *u) {
    for (auto &row : u->buffers) {
        for (auto &b : row) { b.destroy(); }
    }
    delete u;
}

void springUpdate(SpringUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING {
    u->tension = swiftMax(0.0f, swiftMin(1.0f, float(p.tension)));
    u->decayS = swiftMax(0.5, swiftMin(8.0, p.decay));
    u->bounce = swiftMax(0.0f, swiftMin(1.0f, float(p.bounce)));
    u->tone = swiftMax(0.0f, swiftMin(1.0f, float(p.tone)));
    u->damping = swiftMax(0.0f, swiftMin(1.0f, float(p.damping)));
    u->drive = swiftMax(0.5f, swiftMin(3.0f, float(p.drive)));
    u->mix = swiftMax(0.0f, swiftMin(1.0f, float(p.mix)));
}

void springModulate(SpringUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_RV_MIX);
    u->off.decay = offset(row, GDSP_MODTARGET_RV_DECAY);
    u->off.tension = offset(row, GDSP_MODTARGET_RV_TENSION);
    u->off.bounce = offset(row, GDSP_MODTARGET_RV_BOUNCE);
    u->off.tone = offset(row, GDSP_MODTARGET_RV_TONE);
    u->off.damping = offset(row, GDSP_MODTARGET_RV_DAMPING);
    u->off.drive = offset(row, GDSP_MODTARGET_RV_DRIVE);
}

void springProcess(SpringUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    SpringUnit &u = *up;
    constexpr int32_t T = GDSP_REVERB_SPRING;
    const Offsets &o = u.off;
    const float tension = float(fx::modulatedTyped(GDSP_MODTARGET_RV_TENSION, 0, T, double(u.tension), o.tension));
    const double decayS = fx::modulatedTyped(GDSP_MODTARGET_RV_DECAY, 0, T, u.decayS, o.decay);
    const float bounce = float(fx::modulatedTyped(GDSP_MODTARGET_RV_BOUNCE, 0, T, double(u.bounce), o.bounce));
    const float tone = float(fx::modulatedTyped(GDSP_MODTARGET_RV_TONE, 0, T, double(u.tone), o.tone));
    const float damping = float(fx::modulatedTyped(GDSP_MODTARGET_RV_DAMPING, 0, T, double(u.damping), o.damping));
    const float drive = float(fx::modulatedTyped(GDSP_MODTARGET_RV_DRIVE, 0, T, double(u.drive), o.drive));
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_RV_MIX, 0, T, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);

    const int32_t sampleRate = u.sampleRate;
    const float sr = float(sampleRate);

    const float tensionScale = 0.5f + tension * 1.5f;
    const float chainLength = u.rawChainLength * tensionScale * sr / 44100;

    const float g = 0.7f;
    const float dispersion = (1 + g) / (1 - g);
    const float groupDelayFactor = 1.0f + (dispersion - 1.0f) * 0.075f;
    const float avgChainLength = chainLength * groupDelayFactor;

    const float feedbackTarget = portableExpWide(-6.908f * avgChainLength / (float(decayS) * sr));

    const float hpCoeff = 0.98f;
    const float dampCoeff = 0.55f - damping * 0.5f;
    const float toneCoeff = 1 - portableExpWide(-2 * kSwiftPi * (500 + tone * 6000) / sr);

    const Rotation rot = rotation(bounce);

    const bool fresh = u.cachedTension == -1 || sampleRate != u.cachedSampleRate;
    if (tension != u.cachedTension || sampleRate != u.cachedSampleRate) {
        // A TENSION turn (modulated or not) glides: the slews chase the new
        // lengths. Only a fresh start snaps (no history to glide through).
        const bool snap = fresh;
        u.cachedTension = tension;
        u.cachedSampleRate = sampleRate;
        for (int s = 0; s < 3; ++s) {
            for (int j = 0; j < 4; ++j) {
                const int64_t raw = swiftInt(float(kSpringLengths[s][j]) * tensionScale * sr / 44100);
                const int64_t len = raw > 4 ? raw : 4;
                const int64_t cap = u.buffers[s][j].capacity - 1;
                u.lengths[s][j] = len < cap ? len : cap;
                if (snap) { u.slews[s * 4 + j].reset(float(u.lengths[s][j])); }
            }
        }
    }
    const bool glide = o.tension != 0 || !slewsSettled(u);

    if (fresh) {
        u.feedbackRamp.reset();
        u.toneRamp.reset();
        u.toneCoeffRamp.reset();
        u.driveRamp.reset();
        u.makeupRamp.reset();
    }
    const bool fbRamping = u.feedbackRamp.beginBlock(feedbackTarget, glide || o.decay != 0, frameCount);
    const bool toneRamping = u.toneRamp.beginBlock(tone, o.tone != 0, frameCount);
    (void)u.toneCoeffRamp.beginBlock(toneCoeff, o.tone != 0, frameCount);
    const float makeup = springDriveMakeup(drive);
    const bool driveRamping = u.driveRamp.beginBlock(drive, o.drive != 0, frameCount);
    (void)u.makeupRamp.beginBlock(makeup, o.drive != 0, frameCount);

    if (!std::isfinite(u.springState[0])) {
        for (int i = 0; i < 3; ++i) { u.springState[i] = 0; }
        for (int i = 0; i < 3; ++i) { u.lpState[i] = 0; }
        u.hpStateL = 0; u.hpStateR = 0;
        u.toneStateL = 0; u.toneStateR = 0;
        for (auto &row : u.buffers) {
            for (auto &b : row) { b.clear(); }
        }
    }

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];
        const float monoIn = (dryL + dryR) * 0.5f;

        const float driveNow = driveRamping ? u.driveRamp.next() : drive;
        const float makeupNow = driveRamping ? u.makeupRamp.next() : makeup;
        const float saturated = portableTanhScalar(monoIn * driveNow) * makeupNow;

        u.hpStateL = hpCoeff * (u.hpStateL + saturated - u.hpStateR);
        u.hpStateR = saturated;
        const float hpOut = u.hpStateL;

        const float feedback = fbRamping ? u.feedbackRamp.next() : feedbackTarget;

        const float out0 = runSpring(u, 0, hpOut + u.springState[0] * feedback, glide, dampCoeff);
        const float out1 = runSpring(u, 1, hpOut + u.springState[1] * feedback, glide, dampCoeff);
        const float out2 = runSpring(u, 2, hpOut + u.springState[2] * feedback, glide, dampCoeff);

        u.springState[0] = out0 * rot.diag + out1 * rot.fwd + out2 * rot.bwd;
        u.springState[1] = out1 * rot.diag + out2 * rot.fwd + out0 * rot.bwd;
        u.springState[2] = out2 * rot.diag + out0 * rot.fwd + out1 * rot.bwd;

        const float rawL = (out0 + out1) * 0.5f;
        const float rawR = (out1 + out2) * 0.5f;

        const float tilt = toneRamping ? u.toneRamp.next() : tone;
        const float tiltCoeff = toneRamping ? u.toneCoeffRamp.next() : toneCoeff;
        u.toneStateL += tiltCoeff * (rawL - u.toneStateL);
        u.toneStateR += tiltCoeff * (rawR - u.toneStateR);
        const float wetL = u.toneStateL * (1 - tilt) + (rawL - u.toneStateL) * tilt * 2;
        const float wetR = u.toneStateR * (1 - tilt) + (rawR - u.toneStateR) * tilt * 2;

        const float mixNow = mixRamping ? u.mixRamp.next() : mix;
        left[i] = dryL * (1 - mixNow) + wetL * mixNow;
        right[i] = dryR * (1 - mixNow) + wetR * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }
    if (fbRamping) { u.feedbackRamp.land(); }
    if (toneRamping) { u.toneRamp.land(); u.toneCoeffRamp.land(); }
    if (driveRamping) { u.driveRamp.land(); u.makeupRamp.land(); }
}

void springMarkFresh(SpringUnit *u) GDSP_NONBLOCKING { u->cachedTension = -1; }

void springReset(SpringUnit *u) {
    for (auto &row : u->buffers) {
        for (auto &b : row) { b.clear(); }
    }
    for (int i = 0; i < 3; ++i) { u->springState[i] = 0; }
    for (int i = 0; i < 3; ++i) { u->lpState[i] = 0; }
    u->hpStateL = 0; u->hpStateR = 0;
    u->toneStateL = 0; u->toneStateR = 0;
    u->cachedTension = -1;
    u->cachedSampleRate = 0;
    u->off = Offsets();
    u->mixRamp.reset();
    u->feedbackRamp.reset();
    u->toneRamp.reset();
    u->toneCoeffRamp.reset();
    u->driveRamp.reset();
    u->makeupRamp.reset();
}

void springProbe(const SpringUnit *u, GDSPReverbProbe *out) {
    for (int s = 0; s < 3; ++s) {
        for (int j = 0; j < 4; ++j) {
            out->slewCurrent[s * 4 + j] = u->slews[s * 4 + j].current;
            out->slewTarget[s * 4 + j] = float(u->lengths[s][j]);
        }
    }
    out->slewCount = 12;
    out->rampedTargets = (u->feedbackRamp.lastBlockRamped || u->toneRamp.lastBlockRamped
                          || u->driveRamp.lastBlockRamped) ? 1 : 0;
}

} // namespace gdsp::reverb
