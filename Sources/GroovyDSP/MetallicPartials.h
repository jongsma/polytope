#pragma once
#include "DSPCore.h"

namespace gdsp {

enum MPSlot : int { MP_DECAY = 0, MP_BASE_FREQ, MP_INHARM, MP_PLATE, MP_NOISE_COLOR, MP_DRIVE, MP_SLOT_COUNT };

/// Must match MetallicPartials.paramRanges (minus tone_partials, discrete)
/// and ParamCurve.knobCurve(for:).
inline constexpr SlotInfo kMetallicSlots[MP_SLOT_COUNT] = {
    {"decay", 0.008f, 1.2f, 2}, {"base_freq", 1500, 8000, 2}, {"inharmonicity", 0, 0.8f, 1},
    {"plate_shimmer", 0, 1, 1}, {"noise_color", 0, 1, 1}, {"drive", 0.5f, 4, 1},
};

/// Streamed port of MetallicPartials.render (Swift), per sample.
struct MetallicVoice {
    static constexpr int kMaxPartials = 10;
    int nPartials = 5, n = 0, hitLength = 22050, i = 0;
    float sr = 44100, gain = 1, pinkPeakV = 1;
    /// Ruling F: the trigger-time decay, and a CutFade latched once the
    /// live value leaves it, so a longer live decay does not click at the
    /// structural cut n. Unmodulated hits never latch and stay
    /// bit-identical to the Swift render.
    float decay0 = 0;
    CutFade cutFade;
    /// Inputs of the last 16-sample coefficient update (cleared at trigger).
    bool coefValid = false;
    float lastBaseFreq = 0, lastInharm = 0, lastDecay = 0;
    float phase[kMaxPartials] = {}, phaseInc[kMaxPartials] = {}, amp[kMaxPartials] = {};
    DecayEnv env[kMaxPartials];
    float fmPhase = 0, carrierPhase = 0, fmInc = 0, carrierInc = 0;
    DecayEnv plateEnv, tonalEnv, noiseEnv;
    Rng whiteRng, pinkRng;
    Pink pink;
    Biquad hpNoise, lpNoise, hpOut;
    Smoother sm;

    /// Hit length n from the base decay (plan ruling 2).
    static int length(float decay, int hitLength, float sr) GDSP_NONBLOCKING;
    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
