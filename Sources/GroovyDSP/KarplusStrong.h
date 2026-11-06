#pragma once
#include "DSPCore.h"

namespace gdsp {

enum KSSlot : int {
    KS_TUNE = 0, KS_BEND, KS_BEND_TIME, KS_RING, KS_BRIGHTNESS, KS_LOOP_DRIVE, KS_SUB_LEVEL,
    KS_SUB_DECAY, KS_BODY_DECAY, KS_HARMONICS, KS_DRIVE, KS_ASYM, KS_LP_CUTOFF, KS_SLOT_COUNT
};

/// Must match KarplusStrongEngine.paramRanges and ParamCurve.knobCurve(for:).
/// ks_tune is the Tune slot; voices read it as Hz (ruling R2). ks_bend is
/// semitones above the note at the attack; ks_ring is the 60 dB decay time
/// in seconds (curve 2: ParamCurve.knobCurve lists it by name).
inline constexpr SlotInfo kKarplusSlots[KS_SLOT_COUNT] = {
    {"ks_tune", -12, 12, 1}, {"ks_bend", 0, 24, 1}, {"bend_time", 0.01f, 0.1f, 2},
    {"ks_ring", 0.05f, 8, 2}, {"ks_brightness", 0.3f, 1, 1}, {"ks_loop_drive", 0, 1, 1},
    {"sub_level", 0, 0.8f, 1}, {"sub_decay", 0.1f, 1, 2}, {"body_decay", 0.1f, 0.8f, 2},
    {"harmonics", 0, 0.5f, 1}, {"drive", 0.5f, 6, 1}, {"asym", 0, 0.8f, 1},
    {"lp_cutoff", 200, 8000, 1},
};

/// Streamed port of KarplusStrongEngine.render (Swift), per sample.
/// The algorithm (KS loop or additive bass) is fixed at trigger from the
/// trigger pitch (B3 ruling 3). Bend acts on the whole sound: the string
/// length, the additive phase, the harmonics and the sub all follow
/// p(t) = note * 2^((bend / 12) * exp(-t / bendTime)), clamped to 20...4000 Hz.
/// The string always reads at the slewed fractional length (ruling R6).
struct KarplusVoice {
    // >= 44100 / 20 (the 20 Hz pitch floor) + 4, a power of two for masking.
    // Assumes 44.1 kHz (the pool is created at Const.sampleRate). Above about
    // 81.8 kHz a Tune LFO toward 20 Hz clamps at length 4092, which is safe.
    static constexpr int kLineCap = 4096;
    float line[kLineCap];
    int32_t time = 0, hitLength = 44100, maxRender = 35280;
    float length = 2;             // current read length (slewed); 0 in additive mode
    int subOctave = 0;            // 0: an octave down, 1: at the note (latched)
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
    /// A3 caches, recomputed only when their input changes (bit-identical):
    /// tanh(0.25 * loop drive) and bend / 12.
    float lastLd = NAN, tanhBias = 0, lastBend = NAN, bendSemis = 0;
    Smoother sm;

    /// Fractional delay length for a pitch, clamped to 2...kLineCap - 4.
    static float targetLength(float sr, float pitch) GDSP_NONBLOCKING;
    /// p(t): the bent pitch at `t` seconds for `note` Hz.
    static float bentPitch(float note, float bend, float bendTime, float t) GDSP_NONBLOCKING;
    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples. The pool's pitch-modulated flag is unused
    /// (the string is always fractional, ruling R6). preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, bool /*fractional*/, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
