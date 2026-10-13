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

/// The output high-pass. Coefficients are Swift BiquadFilter.highpass
/// verbatim (float, Swift's Float.pi); state and arithmetic are double, an
/// accepted exception to plan ruling 4 (B2 ruling C). The Swift engine runs
/// the same double-state form (PitchSweepDrum.highpassDouble).
///
/// Why: at hp_freq 10 Hz the poles sit within ~1e-3 of z = 1, so a float
/// direct-form recursion amplifies its own rounding noise, and which noise
/// it makes depends on the exact input bits. Measured at 44.1 kHz with
/// defaults and hp_freq 10 (B2 Task 4), when Swift still used the float
/// BiquadFilter:
///   - The Swift float HP vs a double HP of the same input: -62.7 dB, and
///     -59.5 dB once the sweep ramp became scalar. This is the float
///     reference's own noise floor, and it moves with the input bits.
///   - A float mirror fed the C++ pre-HP signal (-95 dB, later -123 dB,
///     from Swift's): -56.4 dB, later -58.1 dB, from the reference. The two
///     float filters make independent noise draws, and the errors add.
///   - A double C++ filter against the float reference: -62.7 dB, later
///     -59.5 dB. Only the reference's draw remains.
/// With double on both sides there is no draw left: hp_freq min measures
/// below -100 dB.
struct HighpassD {
    double b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    void reset() GDSP_NONBLOCKING { x1 = x2 = y1 = y2 = 0; }
    void set(float cutoff, float sr) GDSP_NONBLOCKING {
        float w0 = 2.0f * kSwiftPi * std::fmin(cutoff, sr * 0.49f) / sr;
        float alpha = std::sin(w0) / (2.0f * 0.707f);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = ((1.0f + cosw0) / 2.0f) / a0;
        b1 = (-(1.0f + cosw0)) / a0;
        b2 = ((1.0f + cosw0) / 2.0f) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }
    float process(float in) GDSP_NONBLOCKING {
        double x0 = in;
        double y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x0;
        y2 = y1; y1 = y0;
        return float(y0);
    }
};

/// Streamed port of PitchSweepDrum.render (Swift), per sample.
struct PitchSweepVoice {
    static constexpr int kKSCap = 600;   // >= 44100 / 80 + 1: KS mode needs freq >= 80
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

} // namespace gdsp
