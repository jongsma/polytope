#include "DelayCore.h"
#include "Master.h"

using namespace gdsp;
using namespace gdsp::master;
using gdsp::delay::CircBuf;

// TapeMachine (DSP/TapeMachine.swift), line for line: the input high-pass,
// the Jiles-Atherton hysteresis with its Langevin curve and the clamped
// magnetisation step, the head bump (coefficients swapped on a speed or
// bump change, state kept), the wow / flutter / scrape-jitter read head over
// a ~500 ms ring with the transient envelope, the 3-stage pink noise, the
// output high-pass and makeup, the 0.98 clamp and the dry line aligned to
// the wet read. Both LCGs are uint32 wrapping arithmetic.
//
// The nominal read offset scales with the rate (clean-up B, Task 3 review):
// round(256 * sr / 44100) samples, 256 at 44.1 kHz as in the Swift. The wow
// excursion is `depth * stability * sr / (2 pi rate)` samples, so a fixed
// 256 flat-topped at the read floor above WOW 0.0134 at 96 kHz and 0.0067
// at 192 kHz. Both now scale together: the worst excursion (WOW 0.02 at
// 30 ips plus flutter, jitter and the transient boost) is 0.0041 * sr
// against a nominal 0.0058 * sr, so the floor is never reached at any rate
// and the longest read, 0.0099 * sr, sits far inside the 0.5 s ring.
//
// Bit-identical to the Swift original when ported, pinned since by the
// `master-stage` fixtures (-ffp-contract=off). Since post-migration
// clean-up B the tanh in langevin is the portable one (PortableTanh.h) and
// the biquads' sin / cos, the four per-sample sins of the wow / flutter and
// the per-block exps are portable (PortableMath.h), so the stage calls no
// libm but sqrt. The biquads are SwiftBiquad. Params clamp in Double as the Swift did (`Float(max(lo,
// min(hi, v)))`), so a NaN maps to the same end; `Int(tape_speed)`, where
// Swift trapped on NaN, inf or a huge value, saturates here (ruling 15).

namespace gdsp::master {

namespace {
// The per-speed tables (7.5, 15, 30 IPS).
constexpr float kBumpFreqs[3] = {60, 120, 240};
constexpr float kWowRates[3] = {1.0f, 0.6f, 0.4f};
constexpr float kFlutterRates[3] = {10, 12, 15};
constexpr float kStabilityScales[3] = {1.0f, 0.7f, 0.5f};
} // namespace

struct TapeStage {
    int32_t sampleRate = 44100;
    // Params (TapeMachine's field initialisers).
    float drive = 1.5f;
    float satA = 0.5f;
    float satK = 1.2f;
    float headBumpDb = 3.0f;
    float wowDepth = 0.003f;
    float flutterDepth = 0.001f;
    float noiseLevel = 0.004f;
    float mix = 0.85f;
    int32_t speed = 1;
    // Hysteresis.
    float magL = 0, magR = 0;
    float hPrevL = 0, hPrevR = 0;
    // Wow, flutter and scrape jitter.
    float wowPhase = 0;
    float flutterPhase1 = 0, flutterPhase2 = 0, flutterPhase3 = 0;
    float jitterLP = 0;
    uint32_t rngState = 0x9E3779B9u;
    uint32_t pinkRngState = 0x12345678u;
    float inputEnv = 0;
    // The nominal read offset in samples: round(256 * sr / 44100).
    int32_t nominalDelay = 256;
    // Rings: the wow / flutter line (Int(sr * 0.5) + 4) and the dry lines
    // (nominalDelay + 4; 260 at 44.1 kHz).
    CircBuf bufL, bufR;
    CircBuf dryLineL, dryLineR;
    // Filters.
    SwiftBiquad headBumpL, headBumpR;
    float cachedBumpGain = -1;
    int32_t cachedSpeed = -1;
    SwiftBiquad inHPL, inHPR, outHPL, outHPR;
    float pinkState[3] = {0, 0, 0};
};

TapeStage *tapeCreate(int32_t sampleRate) {
    auto *s = new TapeStage();
    s->sampleRate = sampleRate;
    const float sr = float(sampleRate);
    const int64_t maxSamples = swiftInt(sr * 0.5f) + 4;
    s->bufL.init(maxSamples);
    s->bufR.init(maxSamples);
    // Integer round-half-up; exact, 256 at 44.1 kHz. At least 1: below
    // 87 Hz the rounding gives 0, and the dry line must not be read at
    // offset 0 (the sample it has not written yet).
    const int32_t rounded = int32_t((int64_t(256) * sampleRate + 22050) / 44100);
    s->nominalDelay = rounded < 1 ? 1 : rounded;
    s->dryLineL.init(s->nominalDelay + 4);
    s->dryLineR.init(s->nominalDelay + 4);
    // The head bump's init coefficients never reach audio: the cache
    // sentinels force a rebuild from the params in the first process.
    s->headBumpL = SwiftBiquad::peak(120, 3, 1, sr);
    s->headBumpR = SwiftBiquad::peak(120, 3, 1, sr);
    s->inHPL = SwiftBiquad::highpass(20, sr);
    s->inHPR = SwiftBiquad::highpass(20, sr);
    s->outHPL = SwiftBiquad::highpass(30, sr);
    s->outHPR = SwiftBiquad::highpass(30, sr);
    return s;
}

void tapeDestroy(TapeStage *s) {
    if (!s) { return; }
    s->bufL.destroy();
    s->bufR.destroy();
    s->dryLineL.destroy();
    s->dryLineR.destroy();
    delete s;
}

void tapeReset(TapeStage *s) GDSP_NONBLOCKING {
    s->magL = 0; s->magR = 0;
    s->hPrevL = 0; s->hPrevR = 0;
    s->wowPhase = 0;
    s->flutterPhase1 = 0; s->flutterPhase2 = 0; s->flutterPhase3 = 0;
    s->jitterLP = 0;
    s->inputEnv = 0;
    s->bufL.clear(); s->bufR.clear();
    s->dryLineL.clear(); s->dryLineR.clear();
    s->headBumpL.reset(); s->headBumpR.reset();
    s->inHPL.reset(); s->inHPR.reset();
    s->outHPL.reset(); s->outHPR.reset();
    s->pinkState[0] = 0; s->pinkState[1] = 0; s->pinkState[2] = 0;
    s->rngState = 0x9E3779B9u;
    s->pinkRngState = 0x12345678u;
    s->cachedBumpGain = -1;
    s->cachedSpeed = -1;
}

void tapeUpdate(TapeStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING {
    // Keep-current-on-missing; the clamps run in Double as in Swift.
    auto clamp = [&](int k, double lo, double hi) GDSP_NONBLOCKING {
        return swiftFloat(swiftMax(lo, swiftMin(hi, p.v[k])));
    };
    if (has(p, GDSP_MP_TAPE_DRIVE)) { s->drive = clamp(GDSP_MP_TAPE_DRIVE, 0.5, 4.0); }
    if (has(p, GDSP_MP_TAPE_SAT_A)) { s->satA = clamp(GDSP_MP_TAPE_SAT_A, 0.1, 2.0); }
    if (has(p, GDSP_MP_TAPE_SAT_K)) { s->satK = clamp(GDSP_MP_TAPE_SAT_K, 0.1, 5.0); }
    if (has(p, GDSP_MP_TAPE_HEAD_BUMP)) { s->headBumpDb = clamp(GDSP_MP_TAPE_HEAD_BUMP, 0.0, 8.0); }
    if (has(p, GDSP_MP_TAPE_WOW)) { s->wowDepth = clamp(GDSP_MP_TAPE_WOW, 0.0, 0.02); }
    if (has(p, GDSP_MP_TAPE_FLUTTER)) { s->flutterDepth = clamp(GDSP_MP_TAPE_FLUTTER, 0.0, 0.01); }
    if (has(p, GDSP_MP_TAPE_NOISE)) { s->noiseLevel = clamp(GDSP_MP_TAPE_NOISE, 0.0, 0.05); }
    if (has(p, GDSP_MP_TAPE_MIX)) { s->mix = clamp(GDSP_MP_TAPE_MIX, 0.0, 1.0); }
    if (has(p, GDSP_MP_TAPE_SPEED)) {
        // Swift `max(0, min(2, Int(v)))`; Int(v) saturates (Swift traps).
        const int64_t v = swiftInt(p.v[GDSP_MP_TAPE_SPEED]);
        s->speed = int32_t(v < 0 ? 0 : (v > 2 ? 2 : v));
    }
}

/// Langevin function coth(x/a) - a/x. Linear near zero.
static inline float langevin(float x, float a) GDSP_NONBLOCKING {
    if (std::fabs(x) < 1e-5f) { return x / (3 * a); }
    const float xa = x / a;
    return 1 / portableTanhScalar(xa) - a / x;
}

void tapeProcess(TapeStage *sp, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    TapeStage &s = *sp;
    const float drive = s.drive;
    const float satA = s.satA;
    const float satK = s.satK;
    const float headBumpDb = s.headBumpDb;
    const float wowDepth = s.wowDepth;
    const float flutterDepth = s.flutterDepth;
    const float noiseLevel = s.noiseLevel;
    const float mix = s.mix;
    const int32_t speed = s.speed;

    const float sr = float(s.sampleRate);

    const float bumpFreq = kBumpFreqs[speed];
    const float wowRate = kWowRates[speed];
    const float flutterRate = kFlutterRates[speed];
    const float stability = kStabilityScales[speed];

    if (headBumpDb != s.cachedBumpGain || speed != s.cachedSpeed) {
        s.cachedBumpGain = headBumpDb;
        s.cachedSpeed = speed;
        const SwiftBiquad newL = SwiftBiquad::peak(bumpFreq, headBumpDb, 1, sr);
        const SwiftBiquad newR = SwiftBiquad::peak(bumpFreq, headBumpDb, 1, sr);
        s.headBumpL.updateCoefficients(newL);
        s.headBumpR.updateCoefficients(newR);
    }

    const float wowInc = wowRate / sr;

    const float effWowDepth = wowDepth * stability;
    const float effFlutterDepth = flutterDepth * stability;

    const float f1 = flutterRate, f2 = flutterRate * 1.83f, f3 = flutterRate * 2.71f;
    const float flInc1 = f1 / sr;
    const float flInc2 = f2 / sr;
    const float flInc3 = f3 / sr;
    const float scrapeRate = 45;
    const float wowAmp = effWowDepth * sr / (2 * kSwiftPi * wowRate);
    const float flAmp1 = 0.55f * effFlutterDepth * sr / (2 * kSwiftPi * f1);
    const float flAmp2 = 0.28f * effFlutterDepth * sr / (2 * kSwiftPi * f2);
    const float flAmp3 = 0.17f * effFlutterDepth * sr / (2 * kSwiftPi * f3);
    const float jitterAmp = 0.2f * effFlutterDepth * sr / (2 * kSwiftPi * scrapeRate);
    const float jitterCoeff = portableExpWide(-2 * kSwiftPi * scrapeRate / sr);
    const float envAttack = portableExpWide(-1 / (0.002f * sr));
    const float envRelease = portableExpWide(-1 / (0.120f * sr));

    const float nominalDelay = float(s.nominalDelay);
    const int64_t dryOffset = s.nominalDelay;
    const float maxOffset = float(s.bufL.capacity - 2);
    const float makeupGain = 1.70f;

    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];

        // Input HP
        const float hp1L = s.inHPL.process(dryL);
        const float hp1R = s.inHPR.process(dryR);

        // Jiles-Atherton hysteresis
        const float hL = hp1L * drive;
        const float hR = hp1R * drive;
        const float dHL = hL - s.hPrevL;
        const float dHR = hR - s.hPrevR;
        const float manL = langevin(hL, satA);
        const float manR = langevin(hR, satA);
        const float deltaL = dHL >= 0 ? 1.0f : -1.0f;
        const float deltaR = dHR >= 0 ? 1.0f : -1.0f;
        const float denomL = satK * deltaL - 0.02f * (manL - s.magL);
        const float denomR = satK * deltaR - 0.02f * (manR - s.magR);
        const float rawDML = std::fabs(denomL) > 1e-6f ? (manL - s.magL) / denomL * dHL : 0;
        const float rawDMR = std::fabs(denomR) > 1e-6f ? (manR - s.magR) / denomR * dHR : 0;
        const float dML = swiftMax(-0.1f, swiftMin(0.1f, rawDML));
        const float dMR = swiftMax(-0.1f, swiftMin(0.1f, rawDMR));
        s.magL += dML;
        s.magR += dMR;
        s.hPrevL = hL;
        s.hPrevR = hR;

        // Head bump
        const float bumpL = s.headBumpL.process(s.magL);
        const float bumpR = s.headBumpR.process(s.magR);

        s.bufL.write(bumpL);
        s.bufR.write(bumpR);

        // Input envelope (pre-drive) drives the transient flutter boost.
        const float level = std::fabs((dryL + dryR) * 0.5f);
        s.inputEnv = level > s.inputEnv
            ? envAttack * s.inputEnv + (1 - envAttack) * level
            : envRelease * s.inputEnv + (1 - envRelease) * level;
        const float transientBoost = 1 + swiftMin(1.0f, 2 * s.inputEnv);

        s.wowPhase += wowInc;
        if (s.wowPhase >= 1) { s.wowPhase -= 1; }
        s.flutterPhase1 += flInc1;
        if (s.flutterPhase1 >= 1) { s.flutterPhase1 -= 1; }
        s.flutterPhase2 += flInc2;
        if (s.flutterPhase2 >= 1) { s.flutterPhase2 -= 1; }
        s.flutterPhase3 += flInc3;
        if (s.flutterPhase3 >= 1) { s.flutterPhase3 -= 1; }

        // Scrape jitter: lowpassed white noise from the inline LCG.
        s.rngState = s.rngState * 1664525u + 1013904223u;
        const float white = float(s.rngState >> 8) / float(1 << 24) * 2 - 1;
        s.jitterLP = jitterCoeff * s.jitterLP + (1 - jitterCoeff) * white;

        const float wowMod = portableSinScalar(2 * kSwiftPi * s.wowPhase) * wowAmp;
        const float sin1 = portableSinScalar(2 * kSwiftPi * s.flutterPhase1);
        const float sin2 = portableSinScalar(2 * kSwiftPi * s.flutterPhase2);
        const float sin3 = portableSinScalar(2 * kSwiftPi * s.flutterPhase3);
        const float flutterMod = (sin1 * flAmp1
            + sin2 * flAmp2
            + sin3 * flAmp3
            + s.jitterLP * jitterAmp) * transientBoost;
        const float readOffset = swiftMin(swiftMax(1.0f, nominalDelay + wowMod + flutterMod), maxOffset);
        const float modL = s.bufL.readLinear(readOffset);
        const float modR = s.bufR.readLinear(readOffset);

        // Pink noise (3-stage approximation) from the second LCG.
        s.pinkRngState = s.pinkRngState * 1664525u + 1013904223u;
        const float w0 = float(s.pinkRngState >> 8) / float(1 << 24) * 2 - 1;
        s.pinkRngState = s.pinkRngState * 1664525u + 1013904223u;
        const float w1 = float(s.pinkRngState >> 8) / float(1 << 24) * 2 - 1;
        s.pinkRngState = s.pinkRngState * 1664525u + 1013904223u;
        const float w2 = float(s.pinkRngState >> 8) / float(1 << 24) * 2 - 1;
        s.pinkState[0] = 0.99f * s.pinkState[0] + 0.0555f * w0;
        s.pinkState[1] = 0.96f * s.pinkState[1] + 0.0750f * w1;
        s.pinkState[2] = 0.85f * s.pinkState[2] + 0.1538f * w2;
        const float noise = (s.pinkState[0] + s.pinkState[1] + s.pinkState[2]) * noiseLevel;

        // Output HP (DC removal) + fixed makeup gain.
        const float wetL = s.outHPL.process(modL + noise) * makeupGain;
        const float wetR = s.outHPR.process(modR + noise) * makeupGain;

        // Safety clamp.
        const float cL = swiftMax(-0.98f, swiftMin(0.98f, wetL));
        const float cR = swiftMax(-0.98f, swiftMin(0.98f, wetR));

        // Dry aligned to the wet read.
        s.dryLineL.write(dryL);
        s.dryLineR.write(dryR);
        const float alignedDryL = s.dryLineL.read(dryOffset);
        const float alignedDryR = s.dryLineR.read(dryOffset);
        left[i] = alignedDryL * (1 - mix) + cL * mix;
        right[i] = alignedDryR * (1 - mix) + cR * mix;
    }

    // Block-end flush (Master.h). Recursive states a non-finite input can
    // reach, each on both channels where it has two: the input high-pass
    // (`inHPL` / `inHPR`, through y1), the hysteresis (`magL` / `magR`,
    // `hPrevL` / `hPrevR`), the head bump and the output high-pass
    // (through y1), and the transient envelope `inputEnv` (fed by L + R).
    // The input high-pass is the input-facing one: every input sample runs
    // through it, so a bad sample in any frame, the last included, shows
    // there, and the reset then clears what is not recursive but still
    // holds the sample (the dry lines, the wow ring). Not reachable from
    // the input, so not checked: the wow / flutter phases, `jitterLP` and
    // the pink states (constants and the two LCGs only).
    if (!(biquadFinite(s.inHPL) && biquadFinite(s.inHPR)
          && allFinite(s.magL, s.magR, s.hPrevL, s.hPrevR, s.inputEnv)
          && biquadFinite(s.headBumpL) && biquadFinite(s.headBumpR)
          && biquadFinite(s.outHPL) && biquadFinite(s.outHPR))) {
        tapeReset(sp);
    }
}

void tapeProbe(const TapeStage *s, GDSPMasterStageProbe *out) {
    out->rng[0] = s->rngState;
    out->rng[1] = s->pinkRngState;
    out->preset = s->speed;
}

} // namespace gdsp::master
