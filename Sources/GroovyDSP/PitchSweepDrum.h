#pragma once
#include "DSPCore.h"

namespace gdsp {

enum PSSlot : int {
    PS_BODY_FREQ = 0, PS_PITCH_DROP, PS_PITCH_TIME, PS_BODY_DECAY, PS_CLICK_TONE, PS_CLICK_DECAY,
    PS_CLICK_LEVEL, PS_SUB_LEVEL, PS_DRIVE, PS_ASYM, PS_TONE_FOLD, PS_HP_FREQ, PS_SLOT_COUNT
};

/// Must match PitchSweepDrum.paramRanges and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kPitchSweepSlots[PS_SLOT_COUNT] = {
    {"body_freq", 30, 120, 2}, {"pitch_drop", 1, 5, 2}, {"pitch_time", 0.01f, 0.15f, 2},
    {"body_decay", 0.05f, 0.5f, 2}, {"click_tone", 800, 6000, 1}, {"click_decay", 0.002f, 0.02f, 2},
    {"click_level", 0, 1, 1}, {"sub_level", 0, 0.8f, 1}, {"drive", 0.5f, 11, 1},
    {"asym", 0, 1, 1}, {"tone_fold", 0, 1, 1}, {"hp_freq", 10, 80, 2},
};

/// Streamed port of PitchSweepDrum.render (Swift), per sample.
struct PitchSweepVoice {
    // KS mode needs freq >= 80, so a voice needs int(sr / 80) + 2 (A2):
    // storage for kMaxSampleRate; each voice derives its own cap from its
    // rate at trigger (553 at 44.1 kHz, which never binds there).
    static constexpr int kKSCap = 1208;
    float line[kKSCap];
    int ksDelay = 2, ksRead = 0, ksMaxRender = 0;
    float ksPrev = 0;
    Biquad ksLp;
    bool additive = false;
    float memFreq = 0, memPeak = 1;
    Rng memRng;
    Pink memPink;
    int wgN = 0, clickN = 0, hitLength = 22050, i = 0;
    float sr = 44100, gain = 1;
    float phase = 0, subPhase = 0;
    double clickPhase = 0;
    DecayEnv bodyEnv, subEnv, clickEnv;
    Rng clickRng;
    Pink clickPink;
    float clickPeak = 1;
    Biquad clickBp;
    HighpassD hp;
    Smoother sm;

    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

static_assert(PitchSweepVoice::kKSCap >= kMaxSampleRate / 80 + 2, "KS line holds 80 Hz at kMaxSampleRate");

} // namespace gdsp
