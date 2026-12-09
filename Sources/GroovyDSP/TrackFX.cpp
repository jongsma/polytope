#include "TrackFX.h"

using namespace gdsp;
using namespace gdsp::fx;

// The per-lane FILTER -> CRUSH -> STUTTER chain. Every float expression
// mirrors the Swift FXProcessor operation for operation (-ffp-contract=off,
// the same libm), so the lane is bit-identical to the Swift reference.

namespace {

/// Swift's min / max: `y < x ? y : x` and `y >= x ? y : x` (they differ
/// from std::min / std::max for NaN and for 0 against -0).
inline double swiftMin(double x, double y) GDSP_NONBLOCKING { return y < x ? y : x; }
inline double swiftMax(double x, double y) GDSP_NONBLOCKING { return y >= x ? y : x; }

// ModTarget.knob() for the targets the chain reads (indices = ModTarget.index).
constexpr Knob kFilterFreq{20, 20000, 0, false};   // exponential
constexpr Knob kFilterRes{0.5, 20, 1, false};
constexpr Knob kCrushRate{1, 44, 1, true};
constexpr Knob kCrushBits{1, 16, 1, true};
constexpr Knob kStutterLen{1, 16, 1, true};
constexpr Knob kFilterDrive{0, 1, 1, false};
constexpr Knob kFilterBass{0, 1, 1, false};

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
        return swiftMin(1, std::log(value / k.lo) / std::log(k.hi / k.lo));
    }
    const double linear = swiftMin(1, swiftMax(0, (value - k.lo) / span));
    return k.curve == 1.0 ? linear : std::pow(linear, 1.0 / k.curve);
}

double denormalise(double norm, const Knob &k) GDSP_NONBLOCKING {
    const double n = swiftMin(1, swiftMax(0, norm));
    if (k.curve == 0 && k.lo > 0) {
        return k.lo * std::pow(k.hi / k.lo, n);
    }
    const double shaped = k.curve == 1.0 ? n : std::pow(n, k.curve);
    return k.lo + shaped * (k.hi - k.lo);
}

double modulated(int32_t target, double base, double offset) GDSP_NONBLOCKING {
    if (offset == 0) { return base; }
    const Knob *k = knob(target);
    if (!k) { return base; }
    const double n = normalise(base, *k);
    const double v = denormalise(n + offset, *k);
    return k->stepped ? std::round(v) : v;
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
    const int32_t sr = sampleRate > 0 ? (sampleRate < kMaxSampleRate ? sampleRate : kMaxSampleRate) : 44100;
    auto *fx = new GDSPTrackFX();
    // Ruling 6: 4 s per side (176 400 at 44.1 kHz, Const.maxStutterSamples).
    fx->capacity = 4 * sr;
    fx->bank = gdsp_filter_create(sr);
    for (Lane &L : fx->lane) {
        L.c = defaultControls();
        // Value-initialised: every page written here, not on the audio thread.
        L.bufL = new float[size_t(fx->capacity)]();
        L.bufR = new float[size_t(fx->capacity)]();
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
    // FXState.applyControls: a LEN change restarts the capture.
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

extern "C" int32_t gdsp_fx_knob(int32_t target, double *lo, double *hi, double *curve, int32_t *stepped) {
    const Knob *k = knob(target);
    if (!k) { return 0; }
    if (lo) { *lo = k->lo; }
    if (hi) { *hi = k->hi; }
    if (curve) { *curve = k->curve; }
    if (stepped) { *stepped = k->stepped ? 1 : 0; }
    return 1;
}

extern "C" double gdsp_fx_modulated(int32_t target, double base, double offset) GDSP_NONBLOCKING {
    return modulated(target, base, offset);
}

extern "C" void gdsp_fx_filter_targets(const GDSPFXControls *c, const double *modRow,
                                       GDSPFilterParams *params, float *norm4) GDSP_NONBLOCKING {
    if (!c) { return; }
    const double mF = modRow ? modRow[GDSP_MODTARGET_FILTER_FREQ] : 0;
    const double mR = modRow ? modRow[GDSP_MODTARGET_FILTER_RES] : 0;
    const double mD = modRow ? modRow[GDSP_MODTARGET_FILTER_DRIVE] : 0;
    const double mB = modRow ? modRow[GDSP_MODTARGET_FILTER_BASS] : 0;
    if (params) {
        // FXProcessor.filterParams: Float(modulated(Double(x), by: m)).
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
        // FXProcessor.filterNorms: Float(normalise(Double(base)) + m).
        norm4[0] = float(normalise(double(c->filterFreq), kFilterFreq) + mF);
        norm4[1] = float(normalise(double(c->filterRes), kFilterRes) + mR);
        norm4[2] = float(normalise(double(c->filterDrive), kFilterDrive) + mD);
        norm4[3] = float(normalise(double(c->filterBass), kFilterBass) + mB);
    }
}
