#pragma once
#include "DSPCore.h"

namespace gdsp {

enum DNSlot : int {
    DN_HEAD_FREQ = 0, DN_HEAD_FREQ2, DN_COUPLING, DN_HEAD_DECAY, DN_HEAD_RING, DN_WIRE_DECAY,
    DN_HEAD_WIRE, DN_WIRE_TONE, DN_WIRE_RING, DN_BODY_LEVEL, DN_BODY_FREQ, DN_BODY_DECAY,
    DN_DRIVE, DN_FOLD_AMT, DN_SLOT_COUNT
};

/// Must match DualOscNoise.paramRanges and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kDualOscSlots[DN_SLOT_COUNT] = {
    {"head_freq", 80, 400, 2}, {"head_freq2", 150, 600, 2}, {"coupling", 0, 0.8f, 1},
    {"head_decay", 0.01f, 0.2f, 2}, {"head_ring", 0, 1, 1}, {"wire_decay", 0.04f, 0.5f, 2},
    {"head_wire", 0.1f, 0.9f, 1}, {"wire_tone", 2000, 12000, 1}, {"wire_ring", 0, 1, 1},
    {"body_level", 0, 1, 1}, {"body_freq", 60, 250, 2}, {"body_decay", 0.01f, 0.12f, 2},
    {"drive", 0.5f, 5, 1}, {"fold_amt", 0, 0.8f, 1},
};

/// Streamed port of DualOscNoise.render (Swift), per sample.
struct DualOscVoice {
    int hitLength = 22050, i = 0, bodyN = 0;
    /// Ruling E: the trigger-time body_decay, and a CutFade latched once
    /// the live value leaves it, so a longer live decay does not click at
    /// the structural body cut bodyN. Unmodulated hits never latch and stay
    /// bit-identical to the Swift render.
    float bodyDecay0 = 0;
    CutFade bodyFade;
    float sr = 44100, gain = 1, wirePeak = 1;
    double p1 = 0, p2 = 0, bp1 = 0, bp2 = 0, ringP = 0;
    DecayEnv headEnv, bodyEnv, wireEnv, ringEnv;
    Rng wireRng;
    Pink wirePink;
    Biquad wireBp, hp;
    Smoother sm;

    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
