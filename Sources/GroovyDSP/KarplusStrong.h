#pragma once
#include "DSPCore.h"

namespace gdsp {

enum KSSlot : int {
    KS_NOTE = 0, KS_BEND, KS_BEND_TIME, KS_FEEDBACK, KS_BRIGHTNESS, KS_LOOP_DRIVE, KS_SUB_LEVEL,
    KS_SUB_DECAY, KS_BODY_DECAY, KS_HARMONICS, KS_DRIVE, KS_ASYM, KS_LP_CUTOFF, KS_SLOT_COUNT
};

/// Must match KarplusStrongEngine.paramRanges and ParamCurve.knobCurve(for:).
/// note_hz is the pitch slot (B3 ruling 1).
inline constexpr SlotInfo kKarplusSlots[KS_SLOT_COUNT] = {
    {"note_hz", 20, 500, 1}, {"pitch_bend", 1, 4, 2}, {"bend_time", 0.01f, 0.1f, 2},
    {"ks_feedback", 0.95f, 1.01f, 1}, {"ks_brightness", 0.3f, 1, 1}, {"ks_loop_drive", 0, 1, 1},
    {"sub_level", 0, 0.8f, 1}, {"sub_decay", 0.1f, 1, 2}, {"body_decay", 0.1f, 0.8f, 2},
    {"harmonics", 0, 0.5f, 1}, {"drive", 0.5f, 6, 1}, {"asym", 0, 0.8f, 1},
    {"lp_cutoff", 200, 8000, 1},
};

/// Streamed port of KarplusStrongEngine.render (Swift), per sample.
/// The algorithm (KS loop or additive bass) is fixed at trigger from the
/// trigger pitch (B3 ruling 3).
struct KarplusVoice {
    // >= 44100 / 20 (note_hz lower bound) + 4, a power of two for masking.
    // Assumes 44.1 kHz (the pool is created at Const.sampleRate). Above about
    // 81.8 kHz a note_hz LFO toward 20 Hz clamps at length 4092, which is safe.
    static constexpr int kLineCap = 4096;
    float line[kLineCap];
    int32_t time = 0, hitLength = 44100, maxRender = 35280;
    float length = 2;             // current read length (slewed); 0 in additive mode
    float ksPrev = 0, tailStart = 0;
    bool additive = false;
    double addPhase = 0;
    float pinkPeakV = 1;
    Rng rng;
    Pink pink;
    Biquad loopLp, lp;
    HighpassD hp;
    float harmPhase = 0, subPhase = 0;
    DecayEnv bodyEnv, harmEnv, subEnv;
    float sr = 44100, gain = 1;
    float lastBright = -1, lastLp = -1;
    Smoother sm;

    /// Delay length for a pitch. `integer` reproduces Swift's
    /// `max(2, Int(sr / freq))` (unmodulated path).
    static float targetLength(float sr, float pitch, bool integer) GDSP_NONBLOCKING;
    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples. `fractional`: the pool's latched
    /// pitch-modulated flag (B1). preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, bool fractional, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
