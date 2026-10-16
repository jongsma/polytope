#pragma once
#include "DSPCore.h"

namespace gdsp {

enum PUSlot : int {
    PU_TUNE = 0, PU_DUTY, PU_FORMANT, PU_FORMANT_MIX, PU_MASKING, PU_MASK_RATE,
    PU_BODY_DECAY, PU_BRIGHTNESS, PU_NOISE, PU_DRIVE, PU_HP, PU_WIDTH, PU_SLOT_COUNT
};

/// Must match PulsarEngine.paramRanges and ParamCurve.knobCurve(for:).
/// pu_tune is the Tune slot; voices read it as Hz (Tune ruling R2).
inline constexpr SlotInfo kPulsarSlots[PU_SLOT_COUNT] = {
    {"pu_tune", -12, 12, 1}, {"pu_duty", 0.05f, 1, 1}, {"pu_formant", 200, 8000, 1},
    {"pu_formant_mix", 0, 1, 1}, {"pu_masking", 0, 1, 1}, {"pu_mask_rate", 0.5f, 20, 1},
    {"pu_body_decay", 0.05f, 1, 2}, {"pu_brightness", 0, 1, 1}, {"pu_noise", 0, 0.5f, 1},
    {"pu_drive", 0.5f, 11, 1}, {"pu_hp", 20, 400, 1}, {"pu_width", 0.5f, 2, 1},
};

/// Streamed port of PulsarEngine.render (Swift), per sample. disc: shape
/// (clamped 0-3 at trigger). The pulsaret layout is latched at each period
/// start (B5 ruling 1); window and oscillator are closed-form (ruling 2).
/// The pulsaret noise draws from stream 0 (ruling 3).
struct PulsarVoice {
    int i = 0, hitLength = 44100, shape = 0;
    int q = 0, period = 2, len = 1;  // sample within the period, period, pulsaret length
    float lenF = 1, oscStep = 0;
    float sr = 44100, gain = 1;
    Rng noise;
    DecayEnv bodyEnv;
    Biquad lp;
    HighpassD hp;
    float lastLp = -1, lastHp = -1;
    Smoother sm;

    void latchPeriod(const float *c) GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
