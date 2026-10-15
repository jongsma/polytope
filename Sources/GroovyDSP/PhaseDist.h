#pragma once
#include "DSPCore.h"

namespace gdsp {

enum PDSlot : int {
    PD_TUNE = 0, PD_DIST1, PD_DIST_DECAY, PD_DIST2, PD_DETUNE, PD_LINE2_LEVEL, PD_RING,
    PD_BODY_DECAY, PD_BRIGHTNESS, PD_DRIVE, PD_HP, PD_RES_FREQ, PD_SLOT_COUNT
};

/// Must match PhaseDistEngine.paramRanges and ParamCurve.knobCurve(for:).
/// pd_tune is the Tune slot; voices read it as Hz (ruling R2).
inline constexpr SlotInfo kPhaseDistSlots[PD_SLOT_COUNT] = {
    {"pd_tune", -12, 12, 1}, {"pd_dist1", 0, 1, 1}, {"pd_dist_decay", 0.01f, 2, 2},
    {"pd_dist2", 0, 1, 1}, {"pd_detune", 0, 0.05f, 1}, {"pd_line2_level", 0, 1, 1},
    {"pd_ring", 0, 1, 1}, {"pd_body_decay", 0.05f, 2, 2}, {"pd_brightness", 0, 1, 1},
    {"pd_drive", 0.5f, 11, 1}, {"pd_hp", 20, 400, 1}, {"pd_res_freq", 0.5f, 8, 2},
};

/// Streamed port of PhaseDistEngine.render (Swift), per sample. disc:
/// line 1 wave, line 2 wave (B4 ruling 5), clamped at trigger.
struct PhaseDistVoice {
    int wave1 = 0, wave2 = 3, i = 0, hitLength = 44100, attackSamples = 132;
    float sr = 44100, gain = 1, phase1 = 0, phase2 = 0;
    ExactDecay bodyEnv, distEnv;
    Biquad lp;
    HighpassD hp;
    float lastLp = -1, lastHp = -1;
    Smoother sm;

    /// PhaseDistEngine.distortPhase, verbatim.
    static float distortPhase(float p, int waveform, float d, float resFreq) GDSP_NONBLOCKING;
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
