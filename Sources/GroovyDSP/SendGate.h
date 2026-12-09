#pragma once
#include "DSPCore.h"

// A ramped input send in front of a per-track delay or reverb: a port of
// the Swift FXSendGate (DSP/FXSendGate.swift), which stays as the reference
// the fidelity tests compare against (plan ruling 7: within -120 dB, since
// vDSP_vramp / vDSP_vma internals cannot be matched bit for bit).
//
//     out = E(g * x) + (1 - g) * x
//
// `g` moves linearly over 5 ms whenever the target changes. Built for item 2
// to embed in each lane next to its delay and reverb (plan ruling 3); until
// then only the standalone gdsp_sendgate_* test API reaches it.

namespace gdsp {

struct SendGate {
    /// 1 open, 0 closed: the float's bit pattern. Written on the UI thread
    /// (release store), read once per block on the audio thread (acquire).
    GDSPAtomic target{};
    /// The audio thread's gain at the end of the last block.
    float current = 1;
    int32_t capacity = GDSP_MAX_FRAMES;
    int32_t rampSamples = 1;
    /// Set by begin for end: the block was settled closed.
    bool settledClosed = false;
    float dryL[GDSP_MAX_FRAMES];
    float dryR[GDSP_MAX_FRAMES];
    float gain[GDSP_MAX_FRAMES];

    /// Setup: capacity clamped to [0, GDSP_MAX_FRAMES]; ramp 5 ms rounded,
    /// at least 1 sample; target open.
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
    /// Snaps the gain onto the target (quiescent, or on the audio thread).
    void settle() GDSP_NONBLOCKING;
};

} // namespace gdsp

struct GDSPSendGate {
    gdsp::SendGate gate;
};
