#pragma once
#include "DSPCore.h"

namespace gdsp {

enum SCSlot : int {
    SC_TUNE = 0, SC_MASSES, SC_STIFFNESS, SC_DAMPING, SC_STRIKE, SC_STRIKE_POS, SC_NONLIN,
    SC_BODY_DECAY, SC_BRIGHTNESS, SC_DRIVE, SC_HP, SC_SIM_SPEED, SC_SLOT_COUNT
};

/// Must match ScannedEngine.paramRanges and ParamCurve.knobCurve(for:).
/// sc_tune is the Tune slot (Hz in the voice). sc_masses is structural;
/// sc_strike and sc_strike_pos are trigger-time targets (B5 ruling 9).
inline constexpr SlotInfo kScannedSlots[SC_SLOT_COUNT] = {
    {"sc_tune", -12, 12, 1}, {"sc_masses", 16, 128, 1, false},
    {"sc_stiffness", 0.01f, 1, 1}, {"sc_damping", 0.99f, 0.9999f, 1},
    {"sc_strike", 0, 1, 1, true, true}, {"sc_strike_pos", 0.01f, 0.99f, 1, true, true},
    {"sc_nonlin", 0, 0.5f, 1}, {"sc_body_decay", 0.05f, 2, 2}, {"sc_brightness", 0, 1, 1},
    {"sc_drive", 0.5f, 11, 1}, {"sc_hp", 20, 400, 1}, {"sc_sim_speed", 0.5f, 4, 1},
};

/// Streamed port of ScannedEngine.render (Swift), per sample. disc: shape
/// (0-7, clamped at trigger). The chain is scalar on both sides (ruling 8).
struct ScannedVoice {
    static constexpr int kMaxMasses = 128;
    float pos[kMaxMasses], vel[kMaxMasses], force[kMaxMasses];
    int masses = 32, shape = 0, i = 0, hitLength = 44100, attackSamples = 132, simLeft = 1;
    float scanPhase = 0;
    float sr = 44100, gain = 1;
    DecayEnv bodyEnv;
    Biquad lp;
    HighpassD hp;
    float lastLp = -1, lastHp = -1;
    Smoother sm;

    /// ScannedEngine.initializeShape, verbatim; Noise draws from `rng`.
    void initShape(float strike, float strikePos, Rng &rng) GDSP_NONBLOCKING;
    /// One physics step from the live params.
    void step(const float *c) GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
