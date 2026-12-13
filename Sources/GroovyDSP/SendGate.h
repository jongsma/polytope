#pragma once
#include "DSPCore.h"

// A ramped input send in front of a per-track delay or reverb, ported bit
// for bit from the Swift FXSendGate (deleted in post-migration clean-up A):
// the fade and the dry add-back are plain loops, no Apple routine (design
// 2026-12-09, "Apple routines the C++ cannot match"). Pinned by
// FXSendGatePortableRampTests (golden ramps) and the stored `sendgate`
// fixtures.
//
//     out = E(g * x) + (1 - g) * x
//
// `g` moves linearly over 5 ms whenever the target changes. Each track lane
// of the C++ track FX embeds one in front of its delay (TrackFX.cpp); the
// standalone gdsp_sendgate_* API is for the send-gate tests and fixtures.
// A gate that was
// never init'ed (capacity 0, no scratch) is inert: begin does no work and
// end returns at once.

namespace gdsp {

struct SendGate {
    /// 1 open, 0 closed: the float's bit pattern. Written on the UI thread
    /// (release store), read once per block on the audio thread (acquire).
    GDSPAtomic target{};
    /// The audio thread's gain at the end of the last block.
    float current = 1;
    /// 0 until init: an un-init'ed gate never touches its (absent) scratch.
    int32_t capacity = 0;
    int32_t rampSamples = 1;
    /// Set by begin for end: the block was settled closed.
    bool settledClosed = false;
    /// Scratch of `capacity` floats each, allocated by init (never on the
    /// audio thread) and freed by the destructor. On the heap, not inline,
    /// so a lane that embeds the gate stays compact: three inline
    /// GDSP_MAX_FRAMES arrays (48 KB) spread the lanes' hot state apart and
    /// slowed the no-delay benchmark cases by up to 4%.
    float *dryL = nullptr;
    float *dryR = nullptr;
    float *gain = nullptr;

    SendGate() = default;
    ~SendGate();
    SendGate(const SendGate &) = delete;
    SendGate &operator=(const SendGate &) = delete;

    /// Setup: capacity clamped to [0, GDSP_MAX_FRAMES]; ramp 5 ms rounded,
    /// at least 1 sample; target open. Allocates the scratch (zeroed).
    void init(int32_t capacity, int32_t sampleRate);

    void setTarget(float t) GDSP_NONBLOCKING;
    float targetValue() const GDSP_NONBLOCKING;

    /// FXSendGate.beginBlock: false (buffers untouched) when open and
    /// settled or when `frames` is outside 1...capacity; otherwise gates the
    /// input in place and returns true, and the caller runs `end` after
    /// the effect.
    bool begin(float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
    /// FXSendGate.endBlock: adds back (1 - g) * dry. Only after `begin`
    /// returned true, with the same `frames`.
    void end(float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
    /// FXSendGate.isOpenAndSettled: `begin` would do no work.
    bool openAndSettled() const GDSP_NONBLOCKING;
    /// Snaps the gain onto the target (quiescent, or on the audio thread).
    void settle() GDSP_NONBLOCKING;
};

} // namespace gdsp

struct GDSPSendGate {
    gdsp::SendGate gate;
};
