#pragma once
#include "DSPCore.h"

namespace gdsp {

enum WGSlot : int {
    WG_PITCH = 0, WG_EXCITE_TIME, WG_BRIGHTNESS, WG_DAMPING, WG_SCATTER, WG_NONLIN,
    WG_DETUNE, WG_POSITION, WG_BODY, WG_DRIVE, WG_HP, WG_MIX, WG_SLOT_COUNT
};

/// Must match WaveguideEngine.paramRanges and ParamCurve.knobCurve(for:).
/// wg_excite_time and wg_position shape the exciter at trigger only, so
/// they take the LFO offset at trigger (atTrigger, B2 ruling H).
inline constexpr SlotInfo kWaveguideSlots[WG_SLOT_COUNT] = {
    {"wg_pitch", 20, 4000, 2}, {"wg_excite_time", 0.0005f, 0.1f, 2, true, true},
    {"wg_brightness", 0.05f, 1, 1}, {"wg_damping", 0.8f, 0.9999f, 1},
    {"wg_scatter", 0, 1, 1}, {"wg_nonlin", 0, 1, 1}, {"wg_detune", 0, 0.1f, 1},
    {"wg_position", 0.01f, 0.99f, 1, true, true}, {"wg_body", 0, 1, 1}, {"wg_drive", 0.5f, 11, 1},
    {"wg_hp", 10, 800, 1}, {"wg_mix", 0, 1, 1},
};

/// One streamed Waveguide voice. All storage is inline (no heap).
/// Port of WaveguideEngine.render, per sample (see plan rulings 2 and 3).
struct WaveguideVoice {
    // Both caps assume a 44.1 kHz sample rate (Const.sampleRate); higher
    // rates are truncated, not overrun (lengths and exciterN are clamped).
    static constexpr int kLineCap = 4096;            // >= 44100/20 * 1.05
    static constexpr int kExciterCap = 4416;         // >= 0.1 s at 44.1 kHz
    float line[kLineCap];
    float exciter[kExciterCap];
    int exciterN = 0;
    int32_t time = 0;          // samples since trigger (write index)
    float length = 2;          // current forward length (slewed)
    float lp = 0, tape = 0, prevReflected = 0;
    Biquad body, hp;
    float sr = 44100;
    float gain = 1;            // calibration 1/peak (fixed for the voice)
    float basePitch = 220;     // the voice's own unmodulated pitch
    // Previous block's live values for per-sample ramps.
    float prev[WG_SLOT_COUNT];
    bool hasPrev = false;
    bool smooth = true;        // false: no per-sample ramp (click-test mutant)

    /// Exact target length for a pitch / detune. `integer` reproduces the
    /// Swift engine's truncation (unmodulated path, ruling 2).
    static float targetLength(float sr, float pitch, float detune, bool integer) GDSP_NONBLOCKING;

    void trigger(const float *cont, int excite, float pitch, float gainIn, uint32_t seed, float sampleRate) GDSP_NONBLOCKING;

    /// Render `frames` mono samples into `out`. `live` holds this block's
    /// modulated slot values. `pitchModulated` / `detuneModulated` select
    /// the fractional length path. Returns the peak magnitude of the block
    /// output (used by the voice-end detector).
    float renderBlock(const float *live, bool pitchModulated, bool detuneModulated,
                      float *out, int frames) GDSP_NONBLOCKING;

    /// Calibration helper: same as renderBlock but writes the
    /// pre-saturation signal (after HP) instead of the final output.
    void renderPreSaturation(const float *live, float *out, int frames) GDSP_NONBLOCKING;

private:
    float processSample(float b, float damping, float scatter, float nonlin,
                        float bodyMix, float wet, float &preSat) GDSP_NONBLOCKING;
    void updateFilters(float pitch, float hpHz) GDSP_NONBLOCKING;
};

} // namespace gdsp
