#pragma once
#include "DSPCore.h"

namespace gdsp {

enum STSlot : int {
    ST_DENSITY = 0, ST_WALK, ST_STEP, ST_RESONANCE, ST_RES_FREQ, ST_BODY_DECAY, ST_CHAOS,
    ST_CRUSH, ST_DRIVE, ST_HP, ST_FOLD, ST_SLOT_COUNT
};

/// Must match StochasticEngine.paramRanges and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kStochasticSlots[ST_SLOT_COUNT] = {
    {"st_density", 20, 12000, 1}, {"st_walk", 0, 1, 1}, {"st_step", 0.1f, 2, 1},
    {"st_resonance", 0, 1, 1}, {"st_res_freq", 100, 8000, 2}, {"st_body_decay", 0.02f, 1, 2},
    {"st_chaos", 0, 1, 1}, {"st_crush", 0, 1, 1}, {"st_drive", 0.5f, 11, 1},
    {"st_hp", 20, 800, 1}, {"st_fold", 0, 1, 1},
};

/// Streamed port of StochasticEngine.render (Swift), per sample. disc:
/// distribution (0-3), interpolation (0-5), clamped at trigger. Control
/// points are generated lazily, two ahead of playback, from stream 0; the
/// Drunk wobble draws from stream 1 (B5 rulings 3 and 6).
struct StochasticVoice {
    static constexpr int kNoCap = 0x3FFFFFFF;
    int i = 0, hitLength = 22050, dist = 1, interp = 1;
    int spp = 1, spp0 = 1, j = 0, idx0 = 0, gen = -1, cap = 1;
    float pts[4] = {};
    float prevValue = 0;
    float sr = 44100, gain = 1;
    Rng pointRng, wobbleRng;
    DecayEnv bodyEnv;
    Biquad bp;
    HighpassD hp;
    float lastBpF = -1, lastBpQ = -1, lastHp = -1;
    Smoother sm;

    /// Swift: samplesPerPoint = max(1, Int(sr / max(density, 20))).
    static int samplesPerPoint(float density, float sr) GDSP_NONBLOCKING;
    /// One control point (StochasticEngine's point loop body), from live c.
    float drawPoint(const float *c) GDSP_NONBLOCKING;
    /// Generate points up to index min(k, cap).
    void ensure(int k, const float *c) GDSP_NONBLOCKING;
    /// Point k clamped to [0, cap] (Swift's index clamps).
    float point(int k) const GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
