#pragma once
#include "DSPCore.h"

// The C++ track-FX chain (FX to C++ item 1): per lane FILTER -> CRUSH ->
// STUTTER, a port of the Swift FXProcessor (Sequencer/FXState.swift), which
// stays as the reference the fidelity tests compare against bit for bit.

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
/// order, Swift's min / max (NaN and signed zero behave as in Swift).
double normalise(double value, const Knob &k) GDSP_NONBLOCKING;
double denormalise(double norm, const Knob &k) GDSP_NONBLOCKING;

/// ModTarget.modulated: `base` unchanged for a zero offset or an unknown
/// target; else moved in knob space, clamped, rounded if stepped.
double modulated(int32_t target, double base, double offset) GDSP_NONBLOCKING;

/// One lane: the adopted controls and the crush and stutter state.
struct Lane {
    GDSPFXControls c{};
    float holdL = 0, holdR = 0;
    int32_t crushCounter = 0;
    float *bufL = nullptr, *bufR = nullptr;
    int32_t captureCount = 0, pos = 0;
    bool captured = false;
};

/// FXState() defaults: filter off, LP, 1000 Hz, RES 2, drive 0, SVF,
/// 12 dB, bass 1, CLIP; crush off, RATE 1, BITS 16; stutter off, LEN 4.
GDSPFXControls defaultControls() GDSP_NONBLOCKING;

} // namespace gdsp::fx

struct GDSPTrackFX {
    gdsp::fx::Lane lane[GDSP_FX_LANES];
    int32_t capacity = 0;            // stutter frames per side
    GDSPFilterBank *bank = nullptr;  // owned (plan ruling 1)
};
