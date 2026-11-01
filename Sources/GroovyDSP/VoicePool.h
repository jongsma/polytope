#pragma once
#include <atomic>
#include "GroovyDSP.h"
#include "Voices.h"

namespace gdsp {

/// Bookkeeping for one voice slot (the DSP state is in VoiceSet).
struct VoiceSlot {
    bool active = false;
    bool fading = false;
    bool stemB = false;
    int32_t track = 0;
    int32_t engine = GDSP_ENGINE_NONE;
    int32_t fadeLen = 0, fadeLeft = 0;
    uint64_t age = 0;                 // trigger counter: lower is older
    int32_t silentRun = 0, samplesPlayed = 0, maxLength = 0;
    int32_t startOffset = 0;
    /// Triggered in the block being rendered (cleared after its render):
    /// startOffset is then its trigger offset in this block.
    bool fresh = false;
    /// Sample in this block where a pending fade starts (cleared after
    /// the block's render; a fade never starts before the voice's first
    /// sample in the block).
    int32_t fadeStart = 0;
    /// Latched once pitch or detune is modulated: the voice then keeps the
    /// fractional delay length until it ends.
    bool fractionalLength = false;
    int32_t panRole = GDSP_PAN_SINGLE;
    float pan = 0, velocity = 0, trackGain = 0;
    /// Base params the live values modulate. Refreshed from the track's
    /// current setup every block while it still names this voice's engine;
    /// held when the track switches engine, so the ringing voice finishes.
    float params[GDSP_SYNTH_SLOTS] = {};
    float notePitch = 0;           // the voice's untuned note pitch (Hz)
};

/// Seqlock-published setup of one track. The main thread writes `pending`;
/// the audio thread copies it into `cur` at the start of a block.
struct TrackSlot {
    std::atomic<uint32_t> seq{0};
    GDSPTrackSetup pending{};
    GDSPTrackSetup cur{};
    uint32_t lastSeq = 0;             // audio thread only
};

} // namespace gdsp

/// Opaque handle of the C API. Allocated once in gdsp_create; nothing in it
/// is ever (re)allocated afterwards.
struct GDSPHandle {
    float sampleRate = 44100;
    uint64_t ageCounter = 0;
    gdsp::VoiceSet voices[GDSP_VOICE_SLOTS];
    gdsp::VoiceSlot slots[GDSP_VOICE_SLOTS];
    gdsp::TrackSlot tracks[GDSP_MAX_TRACKS];
    GDSPTrackSetup staging{};         // seqlock read target (audio thread)
    float out[GDSP_MAX_TRACKS][2][GDSP_MAX_FRAMES];
    float tmp[GDSP_MAX_FRAMES];
    bool smoothing = true;           // gdsp_debug_set_smoothing (click-test mutant)
};

static_assert(sizeof(GDSPHandle) < 4 * 1024 * 1024, "voice storage must stay under 4 MB (spec)");
