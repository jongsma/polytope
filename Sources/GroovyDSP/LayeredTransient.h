#pragma once
#include "DSPCore.h"

namespace gdsp {

enum LTSlot : int {
    LT_SMACK_LEVEL = 0, LT_BODY_LAYERS, LT_BODY_SPREAD, LT_BODY_LEVEL, LT_TONE_FREQ, LT_TONE_DECAY,
    LT_TONE_LEVEL, LT_AIR_START, LT_AIR_DECAY, LT_AIR_COLOR, LT_AIR_LEVEL, LT_DRIVE, LT_FOLD_AMT,
    LT_SLOT_COUNT
};

/// Must match LayeredTransient.paramRanges and ParamCurve.knobCurve(for:).
/// body_layers, body_spread and air_start only set the layout: structural,
/// not LFO targets (plan ruling 2).
inline constexpr SlotInfo kLayeredSlots[LT_SLOT_COUNT] = {
    {"smack_level", 0, 1, 1}, {"body_layers", 3, 8, 1, false}, {"body_spread", 1, 80, 1, false},
    {"body_level", 0, 1, 1}, {"tone_freq", 800, 3000, 2}, {"tone_decay", 0.01f, 0.12f, 2},
    {"tone_level", 0, 1, 1}, {"air_start", 5, 80, 1, false}, {"air_decay", 0.03f, 0.35f, 2},
    {"air_color", 0, 1, 1}, {"air_level", 0, 1, 1}, {"drive", 0.5f, 6, 1}, {"fold_amt", 0, 0.8f, 1},
};

/// Sample layout of one clap, from the base params (Swift's stage loops).
struct LTLayout {
    int layers = 0;
    int start[8] = {}, len[8] = {};
    int smackN = 0, toneN = 0, airStart = 0, airN = 0;
    /// Body-layer fade length (10 ms, at most a layer): each layer fades
    /// out over its last `min(fade, len)` samples instead of a hard cut.
    int fade = 0;
    static LTLayout make(const float *cont, float sr, int n) GDSP_NONBLOCKING;
};

/// Streamed port of LayeredTransient.render (Swift), per sample.
struct LayeredVoice {
    LTLayout L;
    int hitLength = 22050, i = 0;
    float sr = 44100, gain = 1;
    float peaks[10] = {};
    /// Ruling F: the trigger-time air_decay and tone_decay, and a fade per
    /// stage latched once the live value leaves it. The air ends at the
    /// structural cut airStart + airN (from the base air_decay), the tone at
    /// the fixed toneN (60 ms); a longer live decay would click at either.
    /// airFade is air-local (j = i - airStart), toneFade starts at i = 0.
    float airDecay0 = 0, toneDecay0 = 0;
    CutFade airFade, toneFade;
    Rng smackRng, layerPinkRng[8], layerWhiteRng[8], toneRng, airWhiteRng, airPinkRng;
    Pink layerPink[8], tonePink, airPink;
    Biquad smackBp, layerBp[8], toneBp1, toneBp2, airHp, hp;
    DecayEnv toneEnv, ringEnv, airEnv;
    Smoother sm;

    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// and saturation (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
