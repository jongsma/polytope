#pragma once
#include "DSPCore.h"

namespace gdsp {

enum MDSlot : int {
    MD_TUNE = 0, MD_STRIKE_FREQ, MD_STRIKE_DECAY, MD_STRIKE_LEVEL, MD_BODY_DECAY,
    MD_BODY_MODES, MD_BODY_SPREAD, MD_BODY_INHARM, MD_DRIVE, MD_HP_FREQ, MD_SLOT_COUNT
};

/// Must match ModalEngine.paramRanges and ParamCurve.knobCurve(for:).
/// body_tune is the Tune slot; voices read it as Hz (ruling R2).
/// body_modes is structural (ruling 6).
inline constexpr SlotInfo kModalSlots[MD_SLOT_COUNT] = {
    {"body_tune", -12, 12, 1}, {"strike_freq", 100, 12000, 2}, {"strike_decay", 0.001f, 0.2f, 2},
    {"strike_level", 0, 1, 1}, {"body_decay", 0.03f, 1.0f, 2}, {"body_modes", 2, 8, 1, false},
    {"body_spread", 1, 3, 1}, {"body_inharm", 0, 0.1f, 1}, {"drive", 0.5f, 11, 1},
    {"hp_freq", 20, 800, 2},
};

/// Streamed port of ModalEngine.render (Swift), per sample.
struct ModalVoice {
    static constexpr int kMaxModes = 8;
    int nModes = 4, strikeN = 1322, bodyN = 0, hitLength = 44100, i = 0;
    float sr = 44100, gain = 1;
    /// Rulings F and G: trigger-time decays, and cut fades latched once
    /// the live value leaves them. Unlatched, output is bit-identical.
    float strikeDecay0 = 0, bodyDecay0 = 0;
    CutFade strikeFade, bodyFade;
    double modePhase[kMaxModes] = {};   // exact i * w while w is constant (ruling 8)
    float modeInc[kMaxModes] = {};
    DecayEnv modeEnv[kMaxModes];
    DecayEnv strikeEnv;
    Rng strikeRng;
    Biquad strikeBp;
    HighpassD hp;
    /// Inputs of the last 16-sample coefficient update (cleared at trigger).
    bool coefValid = false;
    float lastFreq = 0, lastSpread = 0, lastInharm = 0, lastDecay = 0, lastStrikeFreq = 0, lastHp = 0;
    /// The strike decay strikeEnv was last set from (A3: set only while the
    /// strike runs and the value changed; DecayEnv::set is pure).
    float lastStrikeDecay = 0;
    Smoother sm;

    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
