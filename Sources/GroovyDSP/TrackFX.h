#pragma once
#include "DSPCore.h"
#include "SendGate.h"

// The C++ track-FX chain (FX to C++ item 1): per lane FILTER -> CRUSH ->
// STUTTER, ported bit for bit from the Swift FXProcessor
// (Sequencer/FXState.swift), whose render was deleted in post-migration
// clean-up A; the stored `trackfx` fixtures pin the lane.

namespace gdsp::fx {

/// Knob law of one FX ModTarget: ModTarget.knob() (range and ParamCurve
/// curve, 0 = exponential) and whether the target is stepped.
struct Knob {
    double lo, hi, curve;
    bool stepped;
};

/// The knob of ModTarget index `target`, or nullptr for a target this
/// table lacks (plan ruling 9: the seven targets the chain reads).
const Knob *knob(int32_t target) GDSP_NONBLOCKING;

/// ParamCurve.normalise / denormalise in double, the Swift expression
/// order, Swift's min / max (NaN and signed zero behave as in Swift), with
/// the portable log and pow (portableLogD / portablePowD) in place of
/// Foundation's.
double normalise(double value, const Knob &k) GDSP_NONBLOCKING;
double denormalise(double norm, const Knob &k) GDSP_NONBLOCKING;

/// ModTarget.modulated: `base` unchanged for a zero offset or an unknown
/// target; else moved in knob space, clamped, rounded if stepped.
double modulated(int32_t target, double base, double offset) GDSP_NONBLOCKING;

/// ModTarget.knob(delayType:reverbType:) for one target: the delay targets
/// per delay type, the reverb targets per reverb type, the others as
/// `knob(target)`; nullptr when the type has no such knob.
const Knob *knobTyped(int32_t target, int32_t delayType, int32_t reverbType) GDSP_NONBLOCKING;

/// ModTarget.modulated(_:by:delayType:reverbType:).
double modulatedTyped(int32_t target, int32_t delayType, int32_t reverbType, double base,
                      double offset) GDSP_NONBLOCKING;

/// One lane: the adopted controls and the crush and stutter state.
struct Lane {
    GDSPFXControls c{};
    float holdL = 0, holdR = 0;
    int32_t crushCounter = 0;
    float *bufL = nullptr, *bufR = nullptr;
    int32_t captureCount = 0, pos = 0;
    bool captured = false;
    /// Track lanes (FX to C++ item 2): the adopted delay unit, borrowed
    /// from the Swift `DelayUnit` that owns it (NULL: no delay), its send
    /// gate (DelayProcessor.sendGate) and the frames the stage has run.
    GDSPDelay *delay = nullptr;
    gdsp::SendGate delayGate;
    int64_t delayFrames = 0;
    /// Track lanes (FX to C++ item 3): the adopted reverb unit, borrowed
    /// from the Swift `ReverbUnit` that owns it (NULL: no reverb), its send
    /// gate (ReverbProcessor.sendGate) and the frames the stage has run.
    GDSPReverb *reverb = nullptr;
    gdsp::SendGate reverbGate;
    int64_t reverbFrames = 0;
};

// The compact-lane rule (CLAUDE.md gotcha "Large scratch inline in a hot
// per-lane struct"): units and gate scratch hang off pointers, so a unit or
// a scratch array held by value trips this.
static_assert(sizeof(Lane) <= 256, "a track-FX lane must stay compact");

/// FXState() defaults: filter off, LP, 1000 Hz, RES 2, drive 0, SVF,
/// 12 dB, bass 1, CLIP; crush off, RATE 1, BITS 16; stutter off, LEN 4.
GDSPFXControls defaultControls() GDSP_NONBLOCKING;

} // namespace gdsp::fx

struct GDSPTrackFX {
    gdsp::fx::Lane lane[GDSP_FX_LANES];
    int32_t capacity = 0;            // stutter frames per side
    GDSPFilterBank *bank = nullptr;  // owned (plan ruling 1)
};
