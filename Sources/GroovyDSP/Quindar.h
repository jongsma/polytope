#pragma once
#include "DSPCore.h"

namespace gdsp {

enum QTSlot : int {
    QT_TONE_FREQ = 0, QT_TONE_DURATION, QT_TONE_LEVEL, QT_NOISE_LEVEL, QT_NOISE_COLOR,
    QT_BW_LF_CUT, QT_BW_HF_CUT, QT_DISTORT, QT_HUM_LEVEL, QT_HUM_FREQ, QT_SLOT_COUNT
};

/// Must match QuindarTone.paramRanges and ParamCurve.knobCurve(for:).
/// tone_duration is structural (post-B5 cleanup ruling 2).
inline constexpr SlotInfo kQuindarSlots[QT_SLOT_COUNT] = {
    {"tone_freq", 2475, 2525, 2}, {"tone_duration", 0.05f, 0.5f, 1, false},
    {"tone_level", 0, 1, 1}, {"noise_level", 0, 0.6f, 1}, {"noise_color", 0, 1, 1},
    {"bw_lf_cut", 100, 1000, 1}, {"bw_hf_cut", 1500, 8000, 1}, {"distort", 0, 1, 1},
    {"hum_level", 0, 0.3f, 1}, {"hum_freq", 50, 60, 2},
};

/// Streamed port of QuindarTone.render (Swift), per sample. White noise is
/// stream 0, pink stream 1, both drawn on every tone sample (ruling 3); the
/// tone and hum run on double phase accumulators (ruling 4).
struct QuindarVoice {
    int i = 0, hitLength = 22050, toneN = 0;
    float sr = 44100, gain = 1, duration = 0.25f, pinkDiv = 1;
    double toneP = 0, humP = 0;
    Rng white, pinkRng;
    Pink pink;
    Biquad hpf, lpf;
    float lastLf = -1, lastHf = -1;
    Smoother sm;

    static void prepare(const float *cont, const int32_t *disc, uint32_t seed, float sr, float *aux);
    void trigger(const VoiceInit &in) GDSP_NONBLOCKING;
    /// Renders `frames` samples; preSat writes the signal before the gain
    /// (calibration). Returns the block peak.
    float render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING;
};

} // namespace gdsp
