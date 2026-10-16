#pragma once
#include "DSPCore.h"

namespace gdsp {

enum VOSlot : int {
    VO_TUNE = 0, VO_FORMANT1, VO_FORMANT2, VO_F2_LEVEL, VO_PULSES, VO_PULSE_DECAY,
    VO_BRIGHTNESS, VO_BODY_DECAY, VO_NOISE, VO_DRIVE, VO_HP, VO_DENSITY, VO_SLOT_COUNT
};

/// Must match VosimEngine.paramRanges and ParamCurve.knobCurve(for:).
/// vo_tune is the Tune slot; voices read it as Hz (Tune ruling R2).
inline constexpr SlotInfo kVosimSlots[VO_SLOT_COUNT] = {
    {"vo_tune", -12, 12, 1}, {"vo_formant1", 200, 5000, 1}, {"vo_formant2", 150, 8000, 1},
    {"vo_f2_level", 0, 1, 1}, {"vo_pulses", 1, 16, 1}, {"vo_pulse_decay", 0.1f, 1, 2},
    {"vo_brightness", 0, 1, 1}, {"vo_body_decay", 0.05f, 1, 2}, {"vo_noise", 0, 0.5f, 1},
    {"vo_drive", 0.5f, 11, 1}, {"vo_hp", 20, 400, 1}, {"vo_density", 0, 1, 1},
};

/// Streamed port of VosimEngine.render (Swift), per sample. The burst
/// layout is latched at each period start (B5 ruling 1); pulse samples are
/// closed-form (ruling 2). Formant k's noise draws from stream k (ruling 3).
struct VosimVoice {
    int i = 0, hitLength = 44100;
    int q = 0, period = 1;           // sample within the period, period length
    int ps[2] = {1, 1}, pulses = 4, burstLen = 0;
    float formant1 = 800;
    float sr = 44100, gain = 1;
    Rng noise[2];
    DecayEnv bodyEnv;
    HighpassD hp;
    float lastHp = -1;
    Smoother sm;

    void latchPeriod(const float *c) GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
