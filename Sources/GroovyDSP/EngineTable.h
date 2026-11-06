#pragma once
#include "DSPCore.h"

namespace gdsp {

/// One streamed engine (spec section 1, "Engine table").
struct EngineInfo {
    int32_t id;
    const SlotInfo *slots;
    int32_t slotCount;
    bool tonal;            // calibrate 21 notes; hit length sr
    int32_t tuneSlot;      // semitone Tune slot (-12...12), converted to Hz before voices see it; -1
    int32_t detuneSlot;    // slot that also latches the fractional length, or -1
};

/// No-note pitch (ruling R3): C2, StreamedEngines.fallbackNoteIndex.
inline constexpr float kFallbackNoteHz = 65.41f;
inline constexpr int kFallbackNoteIndex = 7;

/// A tonal note pitch the voices can play (A1): NaN or <= 0 is the
/// fallback C2 (ruling R3), anything else is clamped to 8...8000 Hz. The
/// note table spans 32.7-246.9 Hz, so real notes pass unchanged.
inline float sanitizeNoteHz(float hz) GDSP_NONBLOCKING {
    if (!(hz > 0)) { return kFallbackNoteHz; }
    return hz < 8.0f ? 8.0f : (hz > 8000.0f ? 8000.0f : hz);
}

/// Seed k of `track`'s per-hit noise bank (A8): 0x5EED + GDSP_SEED_BANK *
/// track + k. Track 0, k 0 is the pre-ABI-12 trigger seed.
inline uint32_t bankSeed(int32_t track, int32_t k) GDSP_NONBLOCKING {
    return 0x5EEDu + uint32_t(GDSP_SEED_BANK) * uint32_t(track) + uint32_t(k);
}

/// Hz the voices see at the Tune slot: the note shifted by `semis`.
/// Swift: noteHz * pow(Float(2), tune / 12).
inline float tunedHz(float noteHz, float semis) GDSP_NONBLOCKING {
    return noteHz * std::pow(2.0f, semis / 12.0f);
}

/// The table entry for `engine`, or nullptr (NONE / unknown / not ported).
const EngineInfo *engineInfo(int32_t engine) GDSP_NONBLOCKING;

/// Samples in one hit: one second (sr) for a tonal engine, half a second
/// (sr / 2) for percussion.
inline int32_t hitLength(const EngineInfo &e, float sr) GDSP_NONBLOCKING {
    return e.tonal ? int32_t(sr) : int32_t(sr) / 2;
}

/// Clamp every slot to its range; NaN becomes the lower bound (ruling 10).
inline void sanitizeParams(const EngineInfo &e, const float *in, float *out) GDSP_NONBLOCKING {
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
        if (s >= e.slotCount) { out[s] = 0; continue; }
        float v = in[s], lo = e.slots[s].lo, hi = e.slots[s].hi;
        out[s] = v != v ? lo : (v < lo ? lo : (v > hi ? hi : v));
    }
}

} // namespace gdsp
