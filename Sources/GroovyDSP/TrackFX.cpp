#include "TrackFX.h"
#include "PortableMath.h"
#include "Delay.h"
#include "Reverb.h"

using namespace gdsp;
using namespace gdsp::fx;

// The per-lane FILTER -> CRUSH -> STUTTER chain. Every float expression
// was ported from the Swift FXProcessor operation for operation
// (-ffp-contract=off, Darwin libm as ported), bit-identical to it; the Swift render
// is deleted and the stored `trackfx` fixtures pin the lane. The knob
// table's log and pow are the portable double forms (portable libm
// follow-up, Task 6), so a knob law gives the same bits on any IEEE-754
// platform; Swift's ParamCurve (Foundation) is within a float ulp and only
// drives the display (`PortableKnob` in the tests is the bit-exact mirror).

namespace {

// ModTarget.knob() for the targets the chain reads (indices = ModTarget.index).
constexpr Knob kFilterFreq{20, 20000, 0, false};   // exponential
constexpr Knob kFilterRes{0.5, 20, 1, false};
constexpr Knob kCrushRate{1, 44, 1, true};
constexpr Knob kCrushBits{1, 16, 1, true};
constexpr Knob kStutterLen{1, 16, 1, true};
constexpr Knob kFilterDrive{0, 1, 1, false};
constexpr Knob kFilterBass{0, 1, 1, false};

// ModTarget.knob(delayType:) for the delay targets (FX to C++ item 2,
// ruling 6), copied row by row; curve 2 = ModKnob(..., curve: 2).
constexpr Knob kDlUnit{0, 1, 1, false};               // dlMix, dlTone
constexpr Knob kDlFeedback09{0, 0.9, 1, false};       // Euclidean, BBD
constexpr Knob kDlFeedback085{0, 0.85, 1, false};     // Per-Band
constexpr Knob kDlFeedbackPitch{0, 1.2, 1, false};    // PitchShiftDelay.maxFeedback
constexpr Knob kDlTimeEuclid{10, 250, 1, false};
constexpr Knob kDlTimeBBD{10, 1365, 2, false};
constexpr Knob kDlTimePitch{10, 2000, 2, false};
constexpr Knob kDlDiv{0, 16, 1, true};                // DelayDivision.all.count - 1
constexpr Knob kDlDecay{0.3, 1, 1, false};
constexpr Knob kDlFilter{500, 18000, 2, false};       // Euclidean, Per-Band
constexpr Knob kDlFilterPitch{1000, 20000, 2, false};
constexpr Knob kDlDrive{0.5, 3, 1, false};            // BBD, Waveguide
constexpr Knob kDlLfoRate{0, 10, 1, false};
constexpr Knob kDlLfoDepth{0, 0.5, 1, false};
constexpr Knob kDlBase{10, 1000, 2, false};
constexpr Knob kDlSpread{0, 500, 1, false};
constexpr Knob kDlTilt{0.5, 1.5, 1, false};
constexpr Knob kDlShift{-24, 24, 1, true};
constexpr Knob kDlGrain{20, 120, 1, false};
constexpr Knob kDlFreq{40, 2000, 2, false};
constexpr Knob kDlLoss{0.8, 0.9999, 1, false};
constexpr Knob kDlImpedance{1, 4, 1, false};

/// The delay rows of ModTarget.knob(delayType:); nullptr for no knob.
const Knob *delayKnob(int32_t target, int32_t t) GDSP_NONBLOCKING {
    switch (target) {
    case GDSP_MODTARGET_DL_MIX: return (t >= 1 && t <= 5) ? &kDlUnit : nullptr;
    case GDSP_MODTARGET_DL_FEEDBACK:
        switch (t) {
        case 1: case 2: return &kDlFeedback09;
        case 3: return &kDlFeedback085;
        case 4: return &kDlFeedbackPitch;
        default: return nullptr;
        }
    case GDSP_MODTARGET_DL_TIME:
        switch (t) {
        case 1: return &kDlTimeEuclid;
        case 2: return &kDlTimeBBD;
        case 4: return &kDlTimePitch;
        default: return nullptr;
        }
    case GDSP_MODTARGET_DL_DIV_EUCLID: return t == 1 ? &kDlDiv : nullptr;
    case GDSP_MODTARGET_DL_DIV_BBD: return t == 2 ? &kDlDiv : nullptr;
    case GDSP_MODTARGET_DL_DIV_PITCH: return t == 4 ? &kDlDiv : nullptr;
    case GDSP_MODTARGET_DL_DECAY: return t == 1 ? &kDlDecay : nullptr;
    case GDSP_MODTARGET_DL_FILTER:
        switch (t) {
        case 1: case 3: return &kDlFilter;
        case 4: return &kDlFilterPitch;
        default: return nullptr;
        }
    case GDSP_MODTARGET_DL_DRIVE: return (t == 2 || t == 5) ? &kDlDrive : nullptr;
    case GDSP_MODTARGET_DL_TONE: return t == 2 ? &kDlUnit : nullptr;
    case GDSP_MODTARGET_DL_LFO_RATE: return t == 2 ? &kDlLfoRate : nullptr;
    case GDSP_MODTARGET_DL_LFO_DEPTH: return t == 2 ? &kDlLfoDepth : nullptr;
    case GDSP_MODTARGET_DL_BASE: return t == 3 ? &kDlBase : nullptr;
    case GDSP_MODTARGET_DL_SPREAD: return t == 3 ? &kDlSpread : nullptr;
    case GDSP_MODTARGET_DL_TILT: return t == 3 ? &kDlTilt : nullptr;
    case GDSP_MODTARGET_DL_SHIFT: return t == 4 ? &kDlShift : nullptr;
    case GDSP_MODTARGET_DL_GRAIN: return t == 4 ? &kDlGrain : nullptr;
    case GDSP_MODTARGET_DL_FREQ: return t == 5 ? &kDlFreq : nullptr;
    case GDSP_MODTARGET_DL_LOSS: return t == 5 ? &kDlLoss : nullptr;
    case GDSP_MODTARGET_DL_IMPEDANCE: return t == 5 ? &kDlImpedance : nullptr;
    default: return nullptr;
    }
}

// ModTarget.knob(reverbType:) for the reverb targets (FX to C++ item 3,
// ruling 5), copied row by row; curve 2 = ModKnob(..., curve: 2).
constexpr Knob kRvUnit{0, 1, 1, false};               // mix, damping, diffusion, mod, density, ...
constexpr Knob kRvDecayFDN{0.1, 20, 2, false};
constexpr Knob kRvDecaySpring{0.5, 8, 2, false};
constexpr Knob kRvDecayDiffusion{0.3, 8, 2, false};
constexpr Knob kRvDecayGranular{0.5, 10, 2, false};
constexpr Knob kRvDecayPlateModal{0.3, 10, 2, false};
constexpr Knob kRvSizeFDN{0.1, 3, 1, false};
constexpr Knob kRvSizeDiffusion{0.2, 2, 1, false};
constexpr Knob kRvSizeGranular{0.1, 4, 1, false};
constexpr Knob kRvSizePlate{0.3, 2, 1, false};
constexpr Knob kRvPredelay{0, 100, 1, false};
constexpr Knob kRvLowCut{20, 500, 2, false};
constexpr Knob kRvHighCut{1000, 20000, 2, false};
constexpr Knob kRvGrain{20, 500, 1, false};
constexpr Knob kRvPitch{-12, 12, 1, true};
constexpr Knob kRvDrive{0.5, 3, 1, false};
constexpr Knob kRvToneModal{20, 4000, 2, false};

/// The reverb rows of ModTarget.knob(reverbType:); nullptr for no knob.
const Knob *reverbKnob(int32_t target, int32_t t) GDSP_NONBLOCKING {
    switch (target) {
    case GDSP_MODTARGET_RV_MIX: return (t >= 1 && t <= 6) ? &kRvUnit : nullptr;
    case GDSP_MODTARGET_RV_DECAY:
        switch (t) {
        case 1: return &kRvDecayFDN;
        case 2: return &kRvDecaySpring;
        case 3: return &kRvDecayDiffusion;
        case 4: return &kRvDecayGranular;
        case 5: case 6: return &kRvDecayPlateModal;
        default: return nullptr;
        }
    case GDSP_MODTARGET_RV_SIZE:
        switch (t) {
        case 1: return &kRvSizeFDN;
        case 3: return &kRvSizeDiffusion;
        case 4: return &kRvSizeGranular;
        case 5: return &kRvSizePlate;
        default: return nullptr;
        }
    case GDSP_MODTARGET_RV_PREDELAY: return t == 1 ? &kRvPredelay : nullptr;
    case GDSP_MODTARGET_RV_DAMPING:
        return (t == 1 || t == 2 || t == 3 || t == 5 || t == 6) ? &kRvUnit : nullptr;
    case GDSP_MODTARGET_RV_DIFFUSION: return (t == 1 || t == 3 || t == 5) ? &kRvUnit : nullptr;
    case GDSP_MODTARGET_RV_LOW_CUT: return (t == 1 || t == 3 || t == 5) ? &kRvLowCut : nullptr;
    case GDSP_MODTARGET_RV_HIGH_CUT: return (t == 1 || t == 3) ? &kRvHighCut : nullptr;
    case GDSP_MODTARGET_RV_MOD: return (t == 3 || t == 5) ? &kRvUnit : nullptr;
    case GDSP_MODTARGET_RV_DENSITY: return t == 4 ? &kRvUnit : nullptr;
    case GDSP_MODTARGET_RV_GRAIN: return t == 4 ? &kRvGrain : nullptr;
    case GDSP_MODTARGET_RV_PITCH: return t == 4 ? &kRvPitch : nullptr;
    case GDSP_MODTARGET_RV_SPREAD: return t == 4 ? &kRvUnit : nullptr;
    case GDSP_MODTARGET_RV_DRIVE: return (t == 2 || t == 6) ? &kRvDrive : nullptr;
    case GDSP_MODTARGET_RV_INHARM: return t == 6 ? &kRvUnit : nullptr;
    case GDSP_MODTARGET_RV_TONE:
        switch (t) {
        case 2: return &kRvUnit;
        case 6: return &kRvToneModal;
        default: return nullptr;
        }
    case GDSP_MODTARGET_RV_TENSION: return t == 2 ? &kRvUnit : nullptr;
    case GDSP_MODTARGET_RV_BOUNCE: return t == 2 ? &kRvUnit : nullptr;
    default: return nullptr;
    }
}

/// True for a ModTarget index in the delay group (dlMix ... dlImpedance).
inline bool isDelayTarget(int32_t target) GDSP_NONBLOCKING {
    return target >= GDSP_MODTARGET_DL_MIX && target <= GDSP_MODTARGET_DL_IMPEDANCE;
}

/// True for a ModTarget index in the reverb group (rvMix ... rvBounce).
inline bool isReverbTarget(int32_t target) GDSP_NONBLOCKING {
    return target >= GDSP_MODTARGET_RV_FIRST && target <= GDSP_MODTARGET_RV_LAST;
}

/// Swift `max(1, Int(v))` for a modulated stepped value (always finite:
/// the knob range clamps it).
inline int64_t atLeastOne(double v) GDSP_NONBLOCKING {
    const int64_t i = int64_t(v);
    return i >= 1 ? i : 1;
}

void crush(Lane &L, float *left, float *right, int32_t frames, const double *row) GDSP_NONBLOCKING {
    if (L.c.crushOn == 0) { return; }
    int64_t rate = L.c.crushRate;
    int64_t bits = L.c.crushBits;
    // The Swift override rule: only for a non-zero offset of that target.
    if (row) {
        const double mr = row[GDSP_MODTARGET_CRUSH_RATE];
        const double mb = row[GDSP_MODTARGET_CRUSH_BITS];
        if (mr != 0) { rate = atLeastOne(modulated(GDSP_MODTARGET_CRUSH_RATE, double(L.c.crushRate), mr)); }
        if (mb != 0) { bits = atLeastOne(modulated(GDSP_MODTARGET_CRUSH_BITS, double(L.c.crushBits), mb)); }
    }
    // Ruling 8: Swift's shift is defined for any count, C++'s is not.
    // Identical for every reachable value (knob 1...16).
    if (bits < 0) { bits = 0; }
    if (bits > 30) { bits = 30; }
    const float levels = float(int32_t(1) << bits);
    for (int32_t i = 0; i < frames; ++i) {
        L.crushCounter += 1;
        if (L.crushCounter >= rate) {
            L.crushCounter = 0;
            L.holdL = left[i];
            L.holdR = right[i];
        }
        left[i] = std::round(L.holdL * levels) / levels;
        right[i] = std::round(L.holdR * levels) / levels;
    }
}

void stutter(Lane &L, float *left, float *right, int32_t frames, int32_t stepSamples, int32_t capacity,
             const double *row) GDSP_NONBLOCKING {
    if (L.c.stutterOn == 0) { return; }
    int64_t len = L.c.stutterLen;
    // The Swift override rule: only for a non-zero stutterLen offset.
    if (row && row[GDSP_MODTARGET_STUTTER_LEN] != 0) {
        len = atLeastOne(modulated(GDSP_MODTARGET_STUTTER_LEN, double(L.c.stutterLen),
                                   row[GDSP_MODTARGET_STUTTER_LEN]));
    }
    // 64-bit: a corrupt LEN must not overflow the product.
    const int64_t want = int64_t(stepSamples) * len;
    const int32_t stutterSamples = int32_t(want < int64_t(capacity) ? want : int64_t(capacity));
    if (stutterSamples <= 0) { return; }
    // Short linear crossfade at both loop boundaries, at most half the loop.
    const int32_t xfade = stutterSamples / 2 < 64 ? stutterSamples / 2 : 64;
    for (int32_t i = 0; i < frames; ++i) {
        // End of loop: back into capture, so the next cycle mirrors the
        // most recent live audio.
        if (L.captured && L.pos >= stutterSamples) {
            L.captured = false;
            L.captureCount = 0;
            L.pos = 0;
        }
        if (!L.captured) {
            if (L.captureCount < stutterSamples) {
                L.bufL[L.captureCount] = left[i];
                L.bufR[L.captureCount] = right[i];
                L.captureCount += 1;
                continue;
            }
            L.captured = true;
            L.pos = 0;
        }
        const float liveL = left[i];
        const float liveR = right[i];
        const float bufL = L.bufL[L.pos];
        const float bufR = L.bufR[L.pos];
        if (xfade > 0 && L.pos < xfade) {
            // Loop start: fade live -> buffer.
            const float t = float(L.pos) / float(xfade);
            left[i] = (1 - t) * liveL + t * bufL;
            right[i] = (1 - t) * liveR + t * bufR;
        } else if (xfade > 0 && stutterSamples - L.pos <= xfade) {
            // Loop end: fade buffer -> live.
            const float t = float(stutterSamples - L.pos) / float(xfade);
            left[i] = t * bufL + (1 - t) * liveL;
            right[i] = t * bufR + (1 - t) * liveR;
        } else {
            left[i] = bufL;
            right[i] = bufR;
        }
        L.pos += 1;
    }
}

bool validLane(int32_t lane) GDSP_NONBLOCKING { return lane >= 0 && lane < GDSP_FX_LANES; }

} // namespace

namespace gdsp::fx {

const Knob *knob(int32_t target) GDSP_NONBLOCKING {
    switch (target) {
    case GDSP_MODTARGET_FILTER_FREQ: return &kFilterFreq;
    case GDSP_MODTARGET_FILTER_RES: return &kFilterRes;
    case GDSP_MODTARGET_CRUSH_RATE: return &kCrushRate;
    case GDSP_MODTARGET_CRUSH_BITS: return &kCrushBits;
    case GDSP_MODTARGET_STUTTER_LEN: return &kStutterLen;
    case GDSP_MODTARGET_FILTER_DRIVE: return &kFilterDrive;
    case GDSP_MODTARGET_FILTER_BASS: return &kFilterBass;
    default: return nullptr;
    }
}

double normalise(double value, const Knob &k) GDSP_NONBLOCKING {
    const double span = k.hi - k.lo;
    if (!(span > 0) || !std::isfinite(value)) { return 0; }
    if (k.curve == 0) {
        if (!(k.lo > 0) || !(value > k.lo)) { return 0; }
        return swiftMin(1, portableLogD(value / k.lo) / portableLogD(k.hi / k.lo));
    }
    const double linear = swiftMin(1, swiftMax(0, (value - k.lo) / span));
    return k.curve == 1.0 ? linear : portablePowD(linear, 1.0 / k.curve);
}

double denormalise(double norm, const Knob &k) GDSP_NONBLOCKING {
    const double n = swiftMin(1, swiftMax(0, norm));
    if (k.curve == 0 && k.lo > 0) {
        return k.lo * portablePowD(k.hi / k.lo, n);
    }
    const double shaped = k.curve == 1.0 ? n : portablePowD(n, k.curve);
    return k.lo + shaped * (k.hi - k.lo);
}

/// `base` moved by `offset` in knob k's normalised space: the shared body
/// of `modulated` and `modulatedTyped`, which differ only in the lookup.
double modulateKnob(const Knob *k, double base, double offset) GDSP_NONBLOCKING {
    if (offset == 0) { return base; }
    if (!k) { return base; }
    const double n = normalise(base, *k);
    const double v = denormalise(n + offset, *k);
    return k->stepped ? std::round(v) : v;
}

double modulated(int32_t target, double base, double offset) GDSP_NONBLOCKING {
    if (offset == 0) { return base; }
    return modulateKnob(knob(target), base, offset);
}

const Knob *knobTyped(int32_t target, int32_t delayType, int32_t reverbType) GDSP_NONBLOCKING {
    if (isDelayTarget(target)) { return delayKnob(target, delayType); }
    if (isReverbTarget(target)) { return reverbKnob(target, reverbType); }
    return knob(target);
}

double modulatedTyped(int32_t target, int32_t delayType, int32_t reverbType, double base,
                      double offset) GDSP_NONBLOCKING {
    if (offset == 0) { return base; }
    return modulateKnob(knobTyped(target, delayType, reverbType), base, offset);
}

/// The gated run of one send-gated stage (FXSendGate + the processor's
/// `process`): an oversize call with the send not open and settled is gated
/// chunk by chunk (FXSendGate.processInChunks); any other call runs the
/// effect once over every frame. Shared by the delay and the reverb stage
/// (plan ruling 6); `run(left, right, n)` is inlined, never a function
/// pointer.
template <typename Run>
inline void gatedRun(SendGate &g, float *left, float *right, int32_t frames, Run &&run) GDSP_NONBLOCKING {
    // capacity > 0: an un-init'ed (inert) gate never enters the chunk loop,
    // whose chunk would be 0 frames.
    if (g.capacity > 0 && frames > g.capacity && !g.openAndSettled()) {
        int32_t start = 0;
        while (start < frames) {
            const int32_t rest = frames - start;
            const int32_t n = rest < g.capacity ? rest : g.capacity;
            const bool gated = g.begin(left + start, right + start, n);
            run(left + start, right + start, n);
            if (gated) { g.end(left + start, right + start, n); }
            start += n;
        }
    } else {
        const bool gated = g.begin(left, right, frames);
        run(left, right, frames);
        if (gated) { g.end(left, right, frames); }
    }
}

/// DelayProcessor.applyModulation (after adoption) + process: no unit
/// settles the gate; else the gated run.
void delayStage(Lane &L, float *left, float *right, int32_t frames, const double *row) GDSP_NONBLOCKING {
    GDSPDelay *d = L.delay;
    // gdsp_delay_create never builds an Off unit: Off arrives as NULL.
    if (!d || d->type == GDSP_DELAY_OFF) {
        L.delayGate.settle();
        return;
    }
    gdsp_delay_modulate(d, row);
    gatedRun(L.delayGate, left, right, frames,
             [d](float *l, float *r, int32_t n) GDSP_NONBLOCKING { gdsp_delay_process(d, l, r, n); });
    L.delayFrames += frames;
}

/// ReverbProcessor.applyModulation (after adoption) + process, after the
/// delay: no unit (or type Off) settles the gate; else the gated run.
void reverbStage(Lane &L, float *left, float *right, int32_t frames, const double *row) GDSP_NONBLOCKING {
    GDSPReverb *rv = L.reverb;
    if (!rv || rv->type == GDSP_REVERB_OFF) {
        L.reverbGate.settle();
        return;
    }
    gdsp_reverb_modulate(rv, row);
    gatedRun(L.reverbGate, left, right, frames,
             [rv](float *l, float *r, int32_t n) GDSP_NONBLOCKING { gdsp_reverb_process(rv, l, r, n); });
    L.reverbFrames += frames;
}

GDSPFXControls defaultControls() GDSP_NONBLOCKING {
    GDSPFXControls c{};
    c.filterOn = 0;
    c.filterType = GDSP_FILTER_LP;
    c.filterFreq = 1000;
    c.filterRes = 2;
    c.filterDrive = 0;
    c.filterModel = GDSP_FILTER_MODEL_SVF;
    c.filterSlope = GDSP_FILTER_SLOPE_12;
    c.filterBass = 1;
    c.filterVoice = GDSP_FILTER_VOICE_CLIP;
    c.crushOn = 0;
    c.crushRate = 1;
    c.crushBits = 16;
    c.stutterOn = 0;
    c.stutterLen = 4;
    return c;
}

} // namespace gdsp::fx

extern "C" GDSPTrackFX *gdsp_fx_create(int32_t sampleRate) {
    const int32_t sr = clampRate(sampleRate);
    auto *fx = new GDSPTrackFX();
    // Ruling 6: 4 s per side (176 400 at 44.1 kHz, Const.maxStutterSamples).
    fx->capacity = 4 * sr;
    fx->bank = gdsp_filter_create(sr);
    for (int32_t i = 0; i < GDSP_FX_LANES; ++i) {
        Lane &L = fx->lane[i];
        L.c = defaultControls();
        // Value-initialised: every page written here, not on the audio thread.
        L.bufL = new float[size_t(fx->capacity)]();
        L.bufR = new float[size_t(fx->capacity)]();
        // FXSendGate(capacity: GDSP_MAX_FRAMES): open and settled. Track
        // lanes only: the master lane has no delay (every gdsp_fx_delay_*
        // call and the delay stage are track-lane only), so its gate stays
        // un-init'ed and inert, without the 48 KB of scratch.
        if (i < GDSP_MAX_TRACKS) {
            L.delayGate.init(GDSP_MAX_FRAMES, sr);
            // ReverbProcessor.sendGate: its own gate and scratch (ruling 6).
            L.reverbGate.init(GDSP_MAX_FRAMES, sr);
        }
    }
    return fx;
}

extern "C" void gdsp_fx_destroy(GDSPTrackFX *fx) {
    if (!fx) { return; }
    for (Lane &L : fx->lane) {
        delete[] L.bufL;
        delete[] L.bufR;
    }
    gdsp_filter_destroy(fx->bank);
    delete fx;
}

extern "C" GDSPFilterBank *gdsp_fx_filter_bank(GDSPTrackFX *fx) { return fx ? fx->bank : nullptr; }

extern "C" int32_t gdsp_fx_stutter_capacity(const GDSPTrackFX *fx) { return fx ? fx->capacity : 0; }

extern "C" void gdsp_fx_adopt_controls(GDSPTrackFX *fx, int32_t lane, const GDSPFXControls *c) GDSP_NONBLOCKING {
    if (!fx || !c || !validLane(lane)) { return; }
    Lane &L = fx->lane[lane];
    // As the former Swift FXState.applyControls: a LEN change restarts the
    // capture.
    if (c->stutterLen != L.c.stutterLen) {
        L.captured = false;
        L.captureCount = 0;
        L.pos = 0;
    }
    L.c = *c;
}

extern "C" void gdsp_fx_process_lane(GDSPTrackFX *fx, int32_t lane, float *left, float *right,
                                     const GDSPFXBlock *block) GDSP_NONBLOCKING {
    if (!fx || !block || !left || !right || !validLane(lane) || block->frames <= 0) { return; }
    Lane &L = fx->lane[lane];
    const int32_t frames = block->frames;
    const double *row = block->modRow;

    // Filter: fresh targets every block; the bank ramps to them per sample.
    GDSPFilterParams params;
    float norm[4];
    gdsp_fx_filter_targets(&L.c, row, &params, norm);
    if (block->voices && lane < GDSP_MAX_TRACKS) {
        gdsp_filter_process_env(fx->bank, lane, left, right, frames, &params, norm, block->voices, lane);
    } else {
        gdsp_filter_process(fx->bank, lane, left, right, frames, &params);
    }

    crush(L, left, right, frames, row);
    stutter(L, left, right, frames, block->stepSamples, fx->capacity, row);
    if (lane < GDSP_MAX_TRACKS) {
        delayStage(L, left, right, frames, row);
        reverbStage(L, left, right, frames, row);
    }
}

extern "C" void gdsp_fx_clear_tails(GDSPTrackFX *fx) {
    if (!fx) { return; }
    for (Lane &L : fx->lane) {
        L.captured = false;
        L.captureCount = 0;
        L.pos = 0;
    }
}

extern "C" void gdsp_fx_probe(const GDSPTrackFX *fx, int32_t lane, GDSPFXLaneProbe *out) {
    if (!fx || !out || !validLane(lane)) { return; }
    const Lane &L = fx->lane[lane];
    out->controls = L.c;
    out->stutterCaptured = L.captured ? 1 : 0;
    out->stutterCaptureCount = L.captureCount;
    out->stutterPos = L.pos;
    out->crushCounter = L.crushCounter;
}

namespace {
/// Write knob k's range and shape to the out-pointers (each may be null);
/// 0 without a knob. Shared by `gdsp_fx_knob` and `gdsp_fx_knob_typed`.
int32_t writeKnob(const Knob *k, double *lo, double *hi, double *curve, int32_t *stepped) {
    if (!k) { return 0; }
    if (lo) { *lo = k->lo; }
    if (hi) { *hi = k->hi; }
    if (curve) { *curve = k->curve; }
    if (stepped) { *stepped = k->stepped ? 1 : 0; }
    return 1;
}
} // namespace

extern "C" int32_t gdsp_fx_knob(int32_t target, double *lo, double *hi, double *curve, int32_t *stepped) {
    return writeKnob(knob(target), lo, hi, curve, stepped);
}

extern "C" double gdsp_fx_modulated(int32_t target, double base, double offset) GDSP_NONBLOCKING {
    return modulated(target, base, offset);
}

extern "C" int32_t gdsp_fx_knob_typed(int32_t target, int32_t delayType, int32_t reverbType,
                                      double *lo, double *hi, double *curve, int32_t *stepped) {
    return writeKnob(knobTyped(target, delayType, reverbType), lo, hi, curve, stepped);
}

extern "C" double gdsp_fx_modulated_typed(int32_t target, int32_t delayType, int32_t reverbType,
                                          double base, double offset) GDSP_NONBLOCKING {
    return modulatedTyped(target, delayType, reverbType, base, offset);
}

extern "C" void gdsp_fx_filter_targets(const GDSPFXControls *c, const double *modRow,
                                       GDSPFilterParams *params, float *norm4) GDSP_NONBLOCKING {
    if (!c) { return; }
    const double mF = modRow ? modRow[GDSP_MODTARGET_FILTER_FREQ] : 0;
    const double mR = modRow ? modRow[GDSP_MODTARGET_FILTER_RES] : 0;
    const double mD = modRow ? modRow[GDSP_MODTARGET_FILTER_DRIVE] : 0;
    const double mB = modRow ? modRow[GDSP_MODTARGET_FILTER_BASS] : 0;
    if (params) {
        // Float(modulated(double(base), offset)) on the portable knob law
        // (FXProcessor.filterParams reads these through this seam, R-1).
        params->on = c->filterOn != 0 ? 1 : 0;
        params->model = c->filterModel;
        params->type = c->filterType;
        params->cutoffHz = float(modulated(GDSP_MODTARGET_FILTER_FREQ, double(c->filterFreq), mF));
        params->res = float(modulated(GDSP_MODTARGET_FILTER_RES, double(c->filterRes), mR));
        params->drive = float(modulated(GDSP_MODTARGET_FILTER_DRIVE, double(c->filterDrive), mD));
        params->slope = c->filterSlope;
        params->bass = float(modulated(GDSP_MODTARGET_FILTER_BASS, double(c->filterBass), mB));
        params->voice = c->filterVoice;
    }
    if (norm4) {
        // Float(normalise(double(base)) + offset) on the portable knob law.
        norm4[0] = float(normalise(double(c->filterFreq), kFilterFreq) + mF);
        norm4[1] = float(normalise(double(c->filterRes), kFilterRes) + mR);
        norm4[2] = float(normalise(double(c->filterDrive), kFilterDrive) + mD);
        norm4[3] = float(normalise(double(c->filterBass), kFilterBass) + mB);
    }
}

// ---- Delay lane wiring (FX to C++ item 2, Task 7) ----

namespace {
inline bool trackLane(int32_t lane) GDSP_NONBLOCKING { return lane >= 0 && lane < GDSP_MAX_TRACKS; }
} // namespace

extern "C" void gdsp_fx_adopt_delay(GDSPTrackFX *fx, int32_t lane, GDSPDelay *unit,
                                    const GDSPDelayParams *p) GDSP_NONBLOCKING {
    if (!fx || !trackLane(lane)) { return; }
    Lane &L = fx->lane[lane];
    L.delay = unit;
    // Full state: params applied when present (DelayProcessor.applyAdopted),
    // and the slot's bank borrowed either way, so a Per-Band unit never
    // keeps a bank no adopted slot owns.
    if (unit && p) {
        if (p->hasParams != 0) {
            gdsp_delay_update(unit, p);
        } else {
            gdsp_delay_set_bank(unit, p->bank);
        }
    }
}

extern "C" void gdsp_fx_delay_set_send(GDSPTrackFX *fx, int32_t lane, float target) GDSP_NONBLOCKING {
    if (!fx || !trackLane(lane)) { return; }
    fx->lane[lane].delayGate.setTarget(target);
}

extern "C" void gdsp_fx_delay_settle(GDSPTrackFX *fx, int32_t lane) {
    if (!fx || !trackLane(lane)) { return; }
    fx->lane[lane].delayGate.settle();
}

extern "C" void gdsp_fx_delay_reset(GDSPTrackFX *fx, int32_t lane) {
    if (!fx || !trackLane(lane)) { return; }
    Lane &L = fx->lane[lane];
    if (L.delay) { gdsp_delay_reset(L.delay); }
    L.delayGate.settle();
}

extern "C" int32_t gdsp_fx_delay_longest(const GDSPTrackFX *fx, int32_t lane, int32_t sampleRate) {
    if (!fx || !trackLane(lane)) { return 0; }
    const Lane &L = fx->lane[lane];
    // DelayProcessor.longestDelaySamples: 0 with no type or a closed send.
    if (!L.delay || L.delay->type == GDSP_DELAY_OFF || !(L.delayGate.targetValue() > 0)) { return 0; }
    return gdsp_delay_longest_samples(L.delay, sampleRate);
}

extern "C" void gdsp_fx_delay_probe(const GDSPTrackFX *fx, int32_t lane, GDSPDelayProbe *out) {
    if (!out) { return; }
    *out = GDSPDelayProbe{};
    if (!fx || !trackLane(lane)) { return; }
    const Lane &L = fx->lane[lane];
    if (L.delay) { gdsp_delay_probe(L.delay, out); }
    out->processedFrames = L.delayFrames;
    out->sendTarget = L.delayGate.targetValue();
    out->sendCurrent = L.delayGate.current;
}

// ---- Reverb lane wiring (FX to C++ item 3, Task 8) ----

extern "C" void gdsp_fx_adopt_reverb(GDSPTrackFX *fx, int32_t lane, GDSPReverb *unit,
                                     const GDSPReverbParams *p) GDSP_NONBLOCKING {
    if (!fx || !trackLane(lane)) { return; }
    Lane &L = fx->lane[lane];
    L.reverb = unit;
    // ReverbProcessor.applyAdopted: params applied when present.
    if (unit && p && p->hasParams != 0) { gdsp_reverb_update(unit, p); }
}

extern "C" void gdsp_fx_reverb_set_send(GDSPTrackFX *fx, int32_t lane, float target) GDSP_NONBLOCKING {
    if (!fx || !trackLane(lane)) { return; }
    fx->lane[lane].reverbGate.setTarget(target);
}

extern "C" void gdsp_fx_reverb_settle(GDSPTrackFX *fx, int32_t lane) {
    if (!fx || !trackLane(lane)) { return; }
    fx->lane[lane].reverbGate.settle();
}

extern "C" void gdsp_fx_reverb_reset(GDSPTrackFX *fx, int32_t lane) {
    if (!fx || !trackLane(lane)) { return; }
    Lane &L = fx->lane[lane];
    if (L.reverb) { gdsp_reverb_reset(L.reverb); }
    L.reverbGate.settle();
}

extern "C" int32_t gdsp_fx_reverb_predelay(const GDSPTrackFX *fx, int32_t lane, int32_t sampleRate) {
    if (!fx || !trackLane(lane)) { return 0; }
    const Lane &L = fx->lane[lane];
    // ReverbProcessor.predelaySamples: 0 with no type or a closed send.
    if (!L.reverb || L.reverb->type == GDSP_REVERB_OFF || !(L.reverbGate.targetValue() > 0)) { return 0; }
    return gdsp_reverb_predelay_samples(L.reverb, sampleRate);
}

extern "C" void gdsp_fx_reverb_probe(const GDSPTrackFX *fx, int32_t lane, GDSPReverbProbe *out) {
    if (!out) { return; }
    *out = GDSPReverbProbe{};
    if (!fx || !trackLane(lane)) { return; }
    const Lane &L = fx->lane[lane];
    if (L.reverb) { gdsp_reverb_probe(L.reverb, out); }
    out->processedFrames = L.reverbFrames;
    out->sendTarget = L.reverbGate.targetValue();
    out->sendCurrent = L.reverbGate.current;
}

// ---- Pass 3 (FX to C++ item 3, Task 9) ----

extern "C" void gdsp_fx_process_tracks(GDSPTrackFX *fx, const GDSPFXTracksBlock *b) GDSP_NONBLOCKING {
    if (!fx || !b || b->frames <= 0 || !b->masterL || !b->masterR || !b->left || !b->right) { return; }
    const int32_t frames = b->frames;
    float *mL = b->masterL;
    float *mR = b->masterR;
    for (int32_t i = 0; i < frames; ++i) {
        mL[i] = 0;
        mR[i] = 0;
    }
    const int32_t tracks = b->trackCount < GDSP_MAX_TRACKS ? b->trackCount : GDSP_MAX_TRACKS;
    for (int32_t t = 0; t < tracks; ++t) {
        float *l = b->left[t];
        float *r = b->right[t];
        if (!l || !r) {
            if (b->peaks) { b->peaks[t] = 0; }
            continue;
        }
        const double *row = (b->modBase && t < b->modRows) ? b->modBase + int64_t(t) * int64_t(b->modStride) : nullptr;
        const GDSPFXBlock block{frames, b->stepSamples, row, b->voices};
        gdsp_fx_process_lane(fx, t, l, r, &block);

        if (b->peaks) {
            float acc[4] = {0, 0, 0, 0};
            peakInto(l, frames, acc);
            peakInto(r, frames, acc);
            const float a = acc[0] > acc[1] ? acc[0] : acc[1];
            const float c = acc[2] > acc[3] ? acc[2] : acc[3];
            b->peaks[t] = a > c ? a : c;
        }

        // A masked track (offline export) keeps its post-FX audio in its
        // buffer but stays out of the master sum.
        if (b->sumMask && t < b->sumMaskCount && !b->sumMask[t]) { continue; }
        for (int32_t i = 0; i < frames; ++i) {
            mL[i] = l[i] + mL[i];
            mR[i] = r[i] + mR[i];
        }
    }
}
