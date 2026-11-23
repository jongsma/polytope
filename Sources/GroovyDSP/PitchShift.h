#pragma once
#include "DSPCore.h"

// PITCH delay (delay type 4): a two-head splicing pitch shifter inside a
// feedback delay. Both read heads drift at the exact pitch ratio relative
// to the write head and share one equal-sum crossfade clock; each new
// grain is placed by a short cross-correlation search around its nominal
// start, so the pitch is exact and splices do not cancel. Design:
// docs/plans/2026-11-04-pitchshift-delay-design.md, algorithm in the plan.

namespace gdsp {

/// One channel: the mirrored ring buffer, the write count, the two heads
/// (delay in samples behind the write count) and the feedback low-pass.
struct PitchShiftChannel {
    float *buf = nullptr;  // N + guard floats; [N, N + guard) mirrors [0, guard)
    int64_t w = 0;         // samples written
    double d[2] = {0, 0};  // head delays
    float lp = 0;          // one-pole low-pass state on the feedback path
    float hx = 0, hy = 0;  // ~20 Hz high-pass state (input, output) on the low-passed feedback
    float hpMix = 0;       // high-pass blend, ramps to 1 while FDBK > 1 and back to 0 at or below
    float satMix = 0;      // saturator blend, ramps to 1 while the loop gain is above 0.95 (or hpMix > 0)
};

} // namespace gdsp

struct GDSPPitchShift {
    float sr = 44100;
    int32_t n = 0;         // ring capacity, a power of two >= 2.5 sr
    int32_t mask = 0;
    int32_t guard = 0;     // mirrored tail: L + 2 S + 16
    int32_t searchRadius = 0;  // S, 10 ms
    double dMax = 0;       // longest head delay: n - L - 8
    float *storage = nullptr;
    float *coarse = nullptr;   // coarse search scores (scratch)
    int32_t coarseCap = 0;
    gdsp::PitchShiftChannel ch[2];
    // Shared clock and TIME centre.
    double phi = 0;        // crossfade phase, [0, 1)
    double cosPhi = 1, sinPhi = 0;  // cos / sin(pi phi), rotated per sample, exact at each wrap
    int32_t inHead = 0;    // the head fading in
    double centre = 0;     // D
    double lastTarget = 0;
    bool fresh = true;     // no sample processed since create / reset
    float lastGain = -1;   // loop gain of the previous block (-1: none since create / reset)
    bool hpLive = false;   // the high-pass state ran in the previous block (else re-seed it)
    // Test switches and counters.
    bool searchDisabled = false;
    bool hardBlends = false;     // mutant: blends switch in one sample, no gain ramp
    bool energyCheck = false;    // compare each slid coarse energy with a direct sum
    double energyError = 0;      // largest |slid - direct| since the last check call
    double energyMin = INFINITY; // smallest slid energy since the last check call
    bool scoreCheck = false;     // recompute each blocked search score with the one-candidate pass
    double scoreError = 0;       // largest |fast - direct| score since the check was switched on
    int64_t splices = 0, searches = 0, clamps = 0;
    double maxAbsOffset = 0;
};
