#include "Reverb.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::reverb;

// DiffusionReverb (DSP/DiffusionReverb.swift), line for line: four parallel
// damped combs with per-comb MOD phases (integer sin offsets), two series
// allpasses, the side-signal decorrelation allpass, the SIZE glides, the
// per-sample comb-gain ramp (accumulated as Swift writes it, plan ruling 18)
// and the MIX ramp. Bit-identical to the Swift original as ported
// (-ffp-contract=off, on Darwin libm then); the `reverb` fixtures pin it.
// The per-block exps are the portable ones (PortableMath.h, portable libm
// follow-up, Task 4), and so is the combs' per-sample MOD sin
// (portableSin, batched over a chunk of frames, Task 7).

namespace gdsp::reverb {

namespace {
constexpr int64_t kCombLengths[4] = {1687, 1601, 2053, 2251};  // ReverbPrimes.diffusionCombLengths
constexpr int64_t kAllpassLengths[2] = {389, 307};             // ReverbPrimes.diffusionAllpassLengths
}

struct DiffusionUnit {
    int32_t sampleRate = 44100;
    CircBuf combs[4];
    float combStates[4] = {};
    CircBuf allpasses[2];
    double cachedSize = -1;
    int64_t combLengths[4] = {};
    int64_t allpassLengths[2] = {};
    CircBuf decorrAllpass;
    int64_t decorrLength = 0;
    float hpStateL = 0, lpStateL = 0, hpStateR = 0, lpStateR = 0;
    float modPhases[4] = {0.0f, 0.25f, 0.5f, 0.75f};
    int64_t maxCombLen = 0, maxAllpassLen = 0;
    float combGains[4] = {};
    double cachedDecayS = -1;
    int32_t cachedSampleRate = 0;

    double size = 1.0, decayS = 1.5;
    float diffusion = 0.7f, damping = 0.4f, mod = 0.2f;
    double lowCut = 80, highCut = 10000;
    float mix = 0.3f;

    Offsets off;
    Ramp mixRamp;

    Slew combSlews[4];
    Slew allpassSlews[2];
    Slew decorrSlew;

    // The per-comb gain ramps (the shared exact Ramp, one per comb).
    Ramp gainRamp[4];
    bool gainRampLast = false;
};

namespace {

bool sizeSlewsSettled(const DiffusionUnit &u) GDSP_NONBLOCKING {
    for (int c = 0; c < 4; ++c) {
        if (!u.combSlews[c].isSettled(float(u.combLengths[c]))) { return false; }
    }
    for (int a = 0; a < 2; ++a) {
        if (!u.allpassSlews[a].isSettled(float(u.allpassLengths[a]))) { return false; }
    }
    return u.decorrSlew.isSettled(float(u.decorrLength));
}

inline int64_t min64(int64_t a, int64_t b) GDSP_NONBLOCKING { return b < a ? b : a; }
inline int64_t max64(int64_t a, int64_t b) GDSP_NONBLOCKING { return b >= a ? b : a; }

} // namespace

DiffusionUnit *diffusionCreate(int32_t sampleRate) {
    auto *u = new DiffusionUnit();
    u->sampleRate = sampleRate;
    const float sr = float(sampleRate);
    u->maxCombLen = swiftInt(float(2251) * 2.0f * sr / 44100) + 16;
    u->maxAllpassLen = swiftInt(float(389) * 2.0f * sr / 44100) + 16;
    for (auto &c : u->combs) { c.init(u->maxCombLen); }
    for (auto &a : u->allpasses) { a.init(u->maxAllpassLen); }
    u->decorrAllpass.init(swiftInt(float(241) * 2.0f * sr / 44100) + 16);
    return u;
}

void diffusionDestroy(DiffusionUnit *u) {
    for (auto &c : u->combs) { c.destroy(); }
    for (auto &a : u->allpasses) { a.destroy(); }
    u->decorrAllpass.destroy();
    delete u;
}

void diffusionUpdate(DiffusionUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING {
    u->size = swiftMax(0.2, swiftMin(2.0, p.size));
    u->decayS = swiftMax(0.3, swiftMin(8.0, p.decay));
    u->diffusion = swiftMax(0.0f, swiftMin(1.0f, float(p.diffusion)));
    u->damping = swiftMax(0.0f, swiftMin(1.0f, float(p.damping)));
    u->mod = swiftMax(0.0f, swiftMin(1.0f, float(p.mod)));
    u->lowCut = swiftMax(20.0, swiftMin(500.0, p.lowCut));
    u->highCut = swiftMax(1000.0, swiftMin(20000.0, p.highCut));
    u->mix = swiftMax(0.0f, swiftMin(1.0f, float(p.mix)));
}

void diffusionModulate(DiffusionUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_RV_MIX);
    u->off.decay = offset(row, GDSP_MODTARGET_RV_DECAY);
    u->off.diffusion = offset(row, GDSP_MODTARGET_RV_DIFFUSION);
    u->off.damping = offset(row, GDSP_MODTARGET_RV_DAMPING);
    u->off.mod = offset(row, GDSP_MODTARGET_RV_MOD);
    u->off.lowCut = offset(row, GDSP_MODTARGET_RV_LOW_CUT);
    u->off.highCut = offset(row, GDSP_MODTARGET_RV_HIGH_CUT);
    u->off.size = offset(row, GDSP_MODTARGET_RV_SIZE);
}

namespace {

// Frames per MOD-sine batch (local scratch on the stack, 1 KB).
constexpr int32_t kModChunk = 64;

inline float modSin(float phase) GDSP_NONBLOCKING { return portableSin(2 * kSwiftPi * phase); }

} // namespace

float diffusionModSin(float phase) GDSP_NONBLOCKING { return modSin(phase); }

void diffusionProcess(DiffusionUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    DiffusionUnit &u = *up;
    constexpr int32_t T = GDSP_REVERB_DIFFUSION;
    const Offsets &o = u.off;
    const double size = fx::modulatedTyped(GDSP_MODTARGET_RV_SIZE, 0, T, u.size, o.size);
    const double decayS = fx::modulatedTyped(GDSP_MODTARGET_RV_DECAY, 0, T, u.decayS, o.decay);
    const float diffusion =
        float(fx::modulatedTyped(GDSP_MODTARGET_RV_DIFFUSION, 0, T, double(u.diffusion), o.diffusion));
    const float damping = float(fx::modulatedTyped(GDSP_MODTARGET_RV_DAMPING, 0, T, double(u.damping), o.damping));
    const float mod = float(fx::modulatedTyped(GDSP_MODTARGET_RV_MOD, 0, T, double(u.mod), o.mod));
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
        for (int i = 0; i < 4; ++i) {
            u.combLengths[i] = min64(u.maxCombLen - 1,
                                     swiftInt(float(kCombLengths[i]) * float(size) * sr / 44100));
            const float delayS = float(u.combLengths[i]) / sr;
            u.combGains[i] = portableExpWide(-6.908f * delayS / float(decayS));
        }
        for (int i = 0; i < 2; ++i) {
            u.allpassLengths[i] = min64(u.maxAllpassLen - 1,
                                        swiftInt(float(kAllpassLengths[i]) * float(size) * sr / 44100));
        }
        u.decorrLength = min64(u.decorrAllpass.capacity - 1, swiftInt(float(241) * float(size) * sr / 44100));
        if (snap) {
            for (int c = 0; c < 4; ++c) { u.combSlews[c].reset(float(u.combLengths[c])); }
            for (int a = 0; a < 2; ++a) { u.allpassSlews[a].reset(float(u.allpassLengths[a])); }
            u.decorrSlew.reset(float(u.decorrLength));
        }
        if (fresh) {
            for (int c = 0; c < 4; ++c) { u.gainRamp[c].snap(u.combGains[c]); }
        }
    }
    const bool sizeGlide = o.size != 0 || !sizeSlewsSettled(u);
    const bool gainsModulated = sizeGlide || o.decay != 0;
    const bool gainRamp = gainsModulated || u.gainRampLast;
    u.gainRampLast = gainsModulated;
    for (int c = 0; c < 4; ++c) {
        if (gainRamp) { u.gainRamp[c].begin(u.combGains[c], frameCount); }
        else { u.gainRamp[c].snap(u.combGains[c]); }
    }

    const float dampCoeff = 0.1f + damping * 0.7f;
    const float hpCoeff = 1 - portableExpWide(-2 * kSwiftPi * float(lowCut) / sr);
    const float lpCoeff = 1 - portableExpWide(-2 * kSwiftPi * swiftMin(float(highCut), sr * 0.45f) / sr);
    const float apGain = diffusion * 0.6f;

    const float modRate = 0.3f;
    const float modInc = modRate / sr;
    const float modDepth = mod * 4;

    if (!std::isfinite(u.combStates[0])) {
        for (int i = 0; i < 4; ++i) { u.combStates[i] = 0; }
        for (int c = 0; c < 4; ++c) { u.combs[c].clear(); }
        for (int a = 0; a < 2; ++a) { u.allpasses[a].clear(); }
        u.decorrAllpass.clear();
        u.hpStateL = 0; u.lpStateL = 0;
        u.hpStateR = 0; u.lpStateR = 0;
    }

    // The four combs' MOD sines do not depend on the signal: a chunk's
    // phases are stepped first, then their sines run in one loop with the
    // branch-free portableSin, which vectorises (plan ruling 9 (a),
    // portable libm follow-up Task 7; the same bits as portableSinScalar).
    for (int32_t c0 = 0; c0 < frameCount; c0 += kModChunk) {
        const int32_t n = frameCount - c0 < kModChunk ? frameCount - c0 : kModChunk;
        float modSins[kModChunk * 4];
        for (int32_t j = 0; j < n; ++j) {
            for (int c = 0; c < 4; ++c) {
                u.modPhases[c] += modInc;
                if (u.modPhases[c] >= 1) { u.modPhases[c] -= 1; }
                modSins[j * 4 + c] = u.modPhases[c];
            }
        }
        // The vectorizer's cost model at -Os (release) declines this loop on its
        // own; the pragma asks for the vector form the batch exists for.
        GDSP_VECTORIZE
        for (int32_t k = 0; k < n * 4; ++k) { modSins[k] = modSin(modSins[k]); }

        for (int32_t j = 0; j < n; ++j) {
            const int32_t i = c0 + j;
            const float dryL = left[i];
            const float dryR = right[i];
            const float monoIn = (dryL + dryR) * 0.5f;

            float combOut = 0;
            float combDiff = 0;
            for (int c = 0; c < 4; ++c) {
                const int64_t modOffset = swiftInt(modSins[j * 4 + c] * modDepth);
                float delayed;
                if (sizeGlide) {
                    const float len = u.combSlews[c].next(float(u.combLengths[c]));
                    delayed = u.combs[c].readLinear(swiftMax(1.0f, len + float(modOffset)));
                } else {
                    const int64_t readPos = max64(1, u.combLengths[c] + modOffset);
                    delayed = u.combs[c].read(readPos);
                }
                u.combStates[c] = dampCoeff * u.combStates[c] + (1 - dampCoeff) * delayed;
                const float filtered = u.combStates[c];
                if (gainRamp) {
                    u.combs[c].write(monoIn + filtered * u.gainRamp[c].next());
                } else {
                    u.combs[c].write(monoIn + filtered * u.combGains[c]);
                }
                combOut += filtered;
                combDiff += (c == 0 || c == 2) ? filtered : -filtered;
            }
            combOut *= 0.25f;
            combDiff *= 0.25f;

            float apSig = combOut;
            for (int a = 0; a < 2; ++a) {
                const float delayed = sizeGlide
                    ? u.allpasses[a].readLinear(u.allpassSlews[a].next(float(u.allpassLengths[a])))
                    : u.allpasses[a].read(u.allpassLengths[a]);
                const float apIn = apSig + delayed * apGain;
                u.allpasses[a].write(apIn);
                apSig = delayed - apIn * apGain;
            }

            const float dDelayed = sizeGlide
                ? u.decorrAllpass.readLinear(swiftMax(1.0f, u.decorrSlew.next(float(u.decorrLength))))
                : u.decorrAllpass.read(max64(1, u.decorrLength));
            const float dIn = combDiff + dDelayed * apGain;
            u.decorrAllpass.write(dIn);
            const float side = dDelayed - dIn * apGain;

            const float makeup = 1.8f;
            const float wetMonoL = (apSig + side * 0.6f) * makeup;
            const float wetMonoR = (apSig - side * 0.6f) * makeup;

            u.hpStateL += hpCoeff * (wetMonoL - u.hpStateL);
            const float hpOutL = wetMonoL - u.hpStateL;
            u.lpStateL += lpCoeff * (hpOutL - u.lpStateL);

            u.hpStateR += hpCoeff * (wetMonoR - u.hpStateR);
            const float hpOutR = wetMonoR - u.hpStateR;
            u.lpStateR += lpCoeff * (hpOutR - u.lpStateR);

            const float mixNow = mixRamping ? u.mixRamp.next() : mix;
            left[i] = dryL * (1 - mixNow) + u.lpStateL * mixNow;
            right[i] = dryR * (1 - mixNow) + u.lpStateR * mixNow;
        }
    }
    if (mixRamping) { u.mixRamp.land(); }
    if (gainRamp) {
        for (int c = 0; c < 4; ++c) { u.gainRamp[c].land(); }
    }
}

void diffusionMarkFresh(DiffusionUnit *u) GDSP_NONBLOCKING { u->cachedSize = -1; }

void diffusionReset(DiffusionUnit *u) {
    for (int i = 0; i < 4; ++i) { u->combs[i].clear(); }
    for (int i = 0; i < 2; ++i) { u->allpasses[i].clear(); }
    for (int i = 0; i < 4; ++i) { u->combStates[i] = 0; }
    u->decorrAllpass.clear();
    u->hpStateL = 0;
    u->lpStateL = 0;
    u->hpStateR = 0;
    u->lpStateR = 0;
    for (int i = 0; i < 4; ++i) { u->modPhases[i] = float(i) * 0.25f; }
    u->cachedSize = -1;
    u->cachedDecayS = -1;
    u->cachedSampleRate = 0;
    u->off = Offsets();
    u->mixRamp.reset();
    u->gainRampLast = false;
}

void diffusionProbe(const DiffusionUnit *u, GDSPReverbProbe *out) {
    int n = 0;
    for (int c = 0; c < 4; ++c, ++n) {
        out->slewCurrent[n] = u->combSlews[c].current;
        out->slewTarget[n] = float(u->combLengths[c]);
    }
    for (int a = 0; a < 2; ++a, ++n) {
        out->slewCurrent[n] = u->allpassSlews[a].current;
        out->slewTarget[n] = float(u->allpassLengths[a]);
    }
    out->slewCurrent[n] = u->decorrSlew.current;
    out->slewTarget[n] = float(u->decorrLength);
    out->slewCount = n + 1;
}

} // namespace gdsp::reverb
