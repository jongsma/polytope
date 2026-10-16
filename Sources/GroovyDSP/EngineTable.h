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
