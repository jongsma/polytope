#pragma once
#include "DSPCore.h"

namespace gdsp {

/// Wave 5's test `pp < pi` with p = fmodf(phase, 2 pi), pp = p < 0 ? p + 2 pi : p,
/// computed without fmodf. fmodf returns the exact remainder; for |phase| < 2^28
/// the double r = phase - q * y is exact too (y has 24 significant bits, q fits
/// in 29), and the two fix-ups correct a quotient off by one from the rounded
/// division. Then p is r rounded to float (exact, it is a float remainder) and
/// pp is formed as before, so the result equals the fmodf path bit for bit.
inline bool lowerHalfCycle(float phase) GDSP_NONBLOCKING {
    const float y = 2 * kSwiftPi;
    double x = double(phase);
    if (!(std::fabs(x) < 268435456.0)) {          // huge or NaN: the original path
        float p = std::fmod(phase, y);
        float pp = p < 0 ? p + y : p;
        return pp < kSwiftPi;
    }
    double yd = double(y);
    double q = std::trunc(x / yd);
    double r = x - q * yd;
    if (x >= 0) { if (r < 0) r += yd; else if (r >= yd) r -= yd; }
    else { if (r > 0) r -= yd; else if (r <= -yd) r += yd; }
    float p = float(r);
    float pp = p < 0 ? p + y : p;
    return pp < kSwiftPi;
}

/// FM2OpEngine / FM4OpEngine fmWaveform, verbatim. Waves 0-3 are shared;
/// 4-7 are FM4Op only. Swift max(0, s) is `s >= 0 ? s : 0`. std::sin(phase)
/// is computed only by the waves that read it (4 and 5 use sin(2 phase)
/// alone); every case keeps the same float ops, so output is bit-identical.
inline float fmWave(float phase, int wave) GDSP_NONBLOCKING {
    switch (wave) {
    case 1: { float s = std::sin(phase); return s >= 0 ? s : 0.0f; }
    case 2: return std::fabs(std::sin(phase));
    case 3: { float s = std::sin(phase); return s * s; }
    case 4: { float t = std::sin(phase * 2); return t >= 0 ? t : 0.0f; }
    case 5: {
        float two = std::sin(phase * 2);
        return lowerHalfCycle(phase) ? two : 0.0f;
    }
    case 6: { float s = std::sin(phase); float h = s >= 0 ? s : 0.0f; return h * h; }
    case 7: { float a = std::fabs(std::sin(phase)); return a * a; }
    default: return std::sin(phase);
    }
}

enum F2Slot : int {
    F2_TUNE = 0, F2_ATTACK, F2_DRIVE, F2_HP, F2_OP1_FREQ, F2_OP1_LEVEL, F2_OP1_DECAY,
    F2_OP2_FREQ, F2_OP2_LEVEL, F2_OP2_DECAY, F2_OP2_FEEDBACK, F2_SLOT_COUNT
};

/// Must match FM2OpEngine.paramRanges and ParamCurve.knobCurve(for:).
/// fm_tune is the Tune slot; voices read it as Hz (ruling R2).
inline constexpr SlotInfo kFM2Slots[F2_SLOT_COUNT] = {
    {"fm_tune", -12, 12, 1}, {"fm_attack", 0.001f, 0.05f, 1}, {"fm_drive", 0.5f, 11, 1},
    {"fm_hp", 20, 400, 1}, {"op1_freq", 0.5f, 16, 2}, {"op1_level", 0, 1, 1},
    {"op1_decay", 0.01f, 2, 2}, {"op2_freq", 0.5f, 16, 2}, {"op2_level", 0, 1, 1},
    {"op2_decay", 0.01f, 2, 2}, {"op2_feedback", 0, 1, 1},
};

/// Streamed port of FM2OpEngine.render (Swift), per sample. disc: algo,
/// op1 wave, op2 wave (B4 ruling 5), clamped at trigger.
struct FM2Voice {
    int algo = 1, wave1 = 0, wave2 = 0, i = 0, hitLength = 44100;
    float sr = 44100, gain = 1;
    float phase1 = 0, phase2 = 0, op2Prev = 0;
    AttackRamp attack;
    ExactDecay env1, env2;
    HighpassD hp;
    float lastHp = -1;
    Smoother sm;

    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

enum F4Slot : int { F4_TUNE = 0, F4_DRIVE, F4_HP, F4_OP_BASE, F4_SLOT_COUNT = F4_OP_BASE + 4 * 5 };
/// Per-op fields; op 0-3 is op1-op4.
enum F4Field : int { F4_FREQ = 0, F4_LEVEL, F4_ATTACK, F4_DECAY, F4_FEEDBACK };
inline constexpr int f4Slot(int op, int field) { return F4_OP_BASE + 5 * op + field; }

/// Must match FM4OpEngine.paramRanges and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kFM4Slots[F4_SLOT_COUNT] = {
    {"fm_tune", -12, 12, 1}, {"fm_drive", 0.5f, 11, 1}, {"fm_hp", 20, 400, 1},
    {"op1_freq", 0.5f, 16, 2}, {"op1_level", 0, 1, 1}, {"op1_attack", 0.001f, 0.5f, 1},
    {"op1_decay", 0.01f, 2, 2}, {"op1_feedback", 0, 1, 1},
    {"op2_freq", 0.5f, 16, 2}, {"op2_level", 0, 1, 1}, {"op2_attack", 0.001f, 0.5f, 1},
    {"op2_decay", 0.01f, 2, 2}, {"op2_feedback", 0, 1, 1},
    {"op3_freq", 0.5f, 16, 2}, {"op3_level", 0, 1, 1}, {"op3_attack", 0.001f, 0.5f, 1},
    {"op3_decay", 0.01f, 2, 2}, {"op3_feedback", 0, 1, 1},
    {"op4_freq", 0.5f, 16, 2}, {"op4_level", 0, 1, 1}, {"op4_attack", 0.001f, 0.5f, 1},
    {"op4_decay", 0.01f, 2, 2}, {"op4_feedback", 0, 1, 1},
};

/// Streamed port of FM4OpEngine.render (Swift), per sample. disc: algo,
/// op1-op4 waves (B4 ruling 5), clamped at trigger. The routing tables
/// are resolved at trigger into per-op modulator lists in Swift's edge
/// order, so the phase sums add in the same order.
struct FM4Voice {
    int algo = 1, i = 0, hitLength = 44100;
    int wave[4] = {};
    int inCount[4] = {}, inSrc[4][3] = {};   // 0-based modulators of each op
    int carrierCount = 1, carriers[4] = {};
    float sr = 44100, gain = 1;
    float phase[4] = {}, outv[4] = {}, prev[4] = {};
    /// Per-op phase increment ((2 pi tune) freq) / sr, cached with the
    /// inputs it was computed from; recomputed only when one of them
    /// changes (same expression, so bit-identical). incValid false after
    /// trigger, the only place sr changes.
    float inc[4] = {}, incTune[4] = {}, incFreq[4] = {};
    bool incValid[4] = {};
    AttackRamp attack[4];
    ExactDecay env[4];
    HighpassD hp;
    float lastHp = -1;
    Smoother sm;

    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
