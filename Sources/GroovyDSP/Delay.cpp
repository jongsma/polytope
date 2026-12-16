#include "Delay.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::delay;

// The delay frame: the C API, the type dispatch, DelayDivision and the
// PITCH wrapper (ported from PitchShiftDelay.swift). Every float expression
// was ported from the Swift source operation for operation
// (-ffp-contract=off, Darwin libm as ported); the `delay` fixtures pin it. The
// PITCH wrapper's ratio 2^(semitones / 12) is portableExp2D (portable libm
// follow-up, Task 5).

namespace gdsp::delay {

const uint8_t kDefaultPattern[32] = {1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0};

namespace {

/// DelayDivision.all[i].beats, as the same double expressions.
constexpr double kBeats[17] = {
    0.125, 1.0 / 6.0, 0.25, 0.375, 1.0 / 3.0, 0.5, 0.75, 2.0 / 3.0,
    1.0, 1.5, 4.0 / 3.0, 2.0, 3.0, 4.0, 8.0, 16.0, 32.0,
};

// ---- PITCH (PitchShiftDelay) ----

PitchUnit *pitchCreate(int32_t sampleRate) {
    auto *u = new PitchUnit();
    u->sampleRate = sampleRate;
    u->core = gdsp_pitchshift_create(sampleRate);
    u->cachedDelay = float(sampleRate) * 0.2f;  // default 200 ms
    return u;
}

void pitchDestroy(PitchUnit *u) {
    gdsp_pitchshift_destroy(u->core);
    delete u;
}

void pitchUpdate(PitchUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING {
    u->delayMs = float(swiftMax(1.0, p.time));
    u->shiftSemi = float(p.shift);
    u->feedback = float(swiftMin(1.2, swiftMax(0.0, p.feedback)));  // PitchShiftDelay.maxFeedback
    u->grainMs = float(swiftMax(10.0, p.grain));
    u->filterHz = float(swiftMax(20.0, p.filter));
    u->mix = float(swiftMax(0.0, swiftMin(1.0, p.mix)));
    u->syncOn = p.sync != 0;
    u->divBase = p.div;
    u->bpm = p.bpm;
}

void pitchModulate(PitchUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_DL_MIX);
    u->off.feedback = offset(row, GDSP_MODTARGET_DL_FEEDBACK);
    u->off.filter = offset(row, GDSP_MODTARGET_DL_FILTER);
    u->off.grain = offset(row, GDSP_MODTARGET_DL_GRAIN);
    u->off.shift = offset(row, GDSP_MODTARGET_DL_SHIFT);
    u->off.time = offset(row, GDSP_MODTARGET_DL_TIME);
    u->off.div = offset(row, GDSP_MODTARGET_DL_DIV_PITCH);
}

void pitchProcess(PitchUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING {
    constexpr int32_t T = GDSP_DELAY_PITCH;
    const Offsets &o = u->off;
    const float shiftSemi = float(fx::modulatedTyped(GDSP_MODTARGET_DL_SHIFT, T, 0, double(u->shiftSemi), o.shift));
    const float feedback = float(fx::modulatedTyped(GDSP_MODTARGET_DL_FEEDBACK, T, 0, double(u->feedback), o.feedback));
    const float grainMs = float(fx::modulatedTyped(GDSP_MODTARGET_DL_GRAIN, T, 0, double(u->grainMs), o.grain));
    const float filterHz = float(fx::modulatedTyped(GDSP_MODTARGET_DL_FILTER, T, 0, double(u->filterHz), o.filter));
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_DL_MIX, T, 0, double(u->mix), o.mix));
    const float sr = float(u->sampleRate);
    const float maxDelay = float(2 * u->sampleRate - 1);

    u->cachedDelay = swiftMin(u->delayMs / 1000 * sr, maxDelay);
    const double effMs = modulatedMs(double(u->delayMs), u->syncOn, u->divBase, u->bpm, o.time, o.div, T,
                                     GDSP_MODTARGET_DL_DIV_PITCH);

    const bool mixRamping = u->mixRamp.beginBlock(mix, o.mix != 0, frames);
    GDSPPitchShiftParams p;
    p.delaySamples = swiftMin(float(effMs) / 1000 * sr, maxDelay);
    p.modulated = (o.time != 0 || o.div != 0) ? 1 : 0;
    p.shiftSemis = shiftSemi;
    p.grainSamples = grainMs / 1000 * sr;
    p.feedback = feedback;
    p.filterHz = filterHz;
    p.mixStart = mixRamping ? u->mixRamp.current : mix;
    p.mixEnd = mix;
    if (mixRamping) { u->mixRamp.land(); }

    gdsp_pitchshift_process(u->core, left, right, frames > 0 ? frames : 0, &p);
}

void pitchReset(PitchUnit *u) {
    gdsp_pitchshift_reset(u->core, u->cachedDelay);
    u->off = Offsets();
    u->mixRamp.reset();
}

int64_t pitchLongest(const PitchUnit *u, int32_t sampleRate) {
    const double sr = double(sampleRate);
    const double r = portableExp2D(double(u->shiftSemi) / 12);
    const double time = double(u->delayMs) * sr / 1000;
    const double grain = double(u->grainMs) * sr / 1000;
    return swiftInt(time + std::fabs(1 - r) * grain / 2 + std::round(0.010 * sr));
}

} // namespace

double divisionMs(int64_t index, double bpm) GDSP_NONBLOCKING {
    const int64_t idx = index < 0 ? 0 : (index > 16 ? 16 : index);
    const double beatMs = 60000.0 / swiftMax(bpm, 1.0);
    return kBeats[idx] * beatMs;
}

double modulatedMs(double baseMs, bool sync, double div, double bpm, double timeOffset, double divOffset,
                   int32_t delayType, int32_t divTarget) GDSP_NONBLOCKING {
    if (sync) {
        if (divOffset == 0) { return baseMs; }
        const double idx = fx::modulatedTyped(divTarget, delayType, 0, div, divOffset);
        return divisionMs(swiftInt(idx), bpm);
    }
    return fx::modulatedTyped(GDSP_MODTARGET_DL_TIME, delayType, 0, baseMs, timeOffset);
}

} // namespace gdsp::delay

// ---- C API ----

extern "C" GDSPDelay *gdsp_delay_create(int32_t type, int32_t sampleRate) {
    const int32_t sr = clampRate(sampleRate);
    void *unit = nullptr;
    switch (type) {
    case GDSP_DELAY_EUCLIDEAN: unit = euclidCreate(sr); break;
    case GDSP_DELAY_BBD: unit = bbdCreate(sr); break;
    case GDSP_DELAY_PERBAND: unit = perBandCreate(sr); break;
    case GDSP_DELAY_WAVEGUIDE: unit = waveguideCreate(sr); break;
    case GDSP_DELAY_PITCH: unit = pitchCreate(sr); break;
    default: return nullptr;
    }
    auto *d = new GDSPDelay();
    d->type = type;
    d->sampleRate = sr;
    d->unit = unit;
    return d;
}

extern "C" void gdsp_delay_destroy(GDSPDelay *d) {
    if (!d) { return; }
    switch (d->type) {
    case GDSP_DELAY_EUCLIDEAN: euclidDestroy(static_cast<EuclidUnit *>(d->unit)); break;
    case GDSP_DELAY_BBD: bbdDestroy(static_cast<BBDUnit *>(d->unit)); break;
    case GDSP_DELAY_PERBAND: perBandDestroy(static_cast<PerBandUnit *>(d->unit)); break;
    case GDSP_DELAY_WAVEGUIDE: waveguideDestroy(static_cast<WaveguideUnit *>(d->unit)); break;
    case GDSP_DELAY_PITCH: pitchDestroy(static_cast<PitchUnit *>(d->unit)); break;
    default: break;
    }
    delete d;
}

extern "C" int32_t gdsp_delay_type(const GDSPDelay *d) { return d ? d->type : GDSP_DELAY_OFF; }

extern "C" void gdsp_delay_update(GDSPDelay *d, const GDSPDelayParams *p) GDSP_NONBLOCKING {
    if (!d || !p || p->hasParams == 0) { return; }
    // A new snapEpoch (Play, a load) marks the unit fresh: its lengths start
    // on the set values instead of gliding (ruling 14). Only the sentinels.
    if (!d->epochSeen) {
        d->epochSeen = true;
    } else if (p->snapEpoch != d->snapEpoch) {
        switch (d->type) {
        case GDSP_DELAY_PERBAND: perBandMarkFresh(static_cast<PerBandUnit *>(d->unit)); break;
        case GDSP_DELAY_WAVEGUIDE: waveguideMarkFresh(static_cast<WaveguideUnit *>(d->unit)); break;
        default: break;
        }
    }
    d->snapEpoch = p->snapEpoch;
    switch (d->type) {
    case GDSP_DELAY_EUCLIDEAN: euclidUpdate(static_cast<EuclidUnit *>(d->unit), *p); break;
    case GDSP_DELAY_BBD: bbdUpdate(static_cast<BBDUnit *>(d->unit), *p); break;
    case GDSP_DELAY_PERBAND: perBandUpdate(static_cast<PerBandUnit *>(d->unit), *p); break;
    case GDSP_DELAY_WAVEGUIDE: waveguideUpdate(static_cast<WaveguideUnit *>(d->unit), *p); break;
    case GDSP_DELAY_PITCH: pitchUpdate(static_cast<PitchUnit *>(d->unit), *p); break;
    default: break;
    }
}

extern "C" void gdsp_delay_set_bank(GDSPDelay *d, GDSPDelayBank *bank) GDSP_NONBLOCKING {
    if (!d || d->type != GDSP_DELAY_PERBAND) { return; }
    perBandBorrow(static_cast<PerBandUnit *>(d->unit), bank);
}

extern "C" void gdsp_delay_modulate(GDSPDelay *d, const double *modRow) GDSP_NONBLOCKING {
    if (!d) { return; }
    switch (d->type) {
    case GDSP_DELAY_EUCLIDEAN: euclidModulate(static_cast<EuclidUnit *>(d->unit), modRow); break;
    case GDSP_DELAY_BBD: bbdModulate(static_cast<BBDUnit *>(d->unit), modRow); break;
    case GDSP_DELAY_PERBAND: perBandModulate(static_cast<PerBandUnit *>(d->unit), modRow); break;
    case GDSP_DELAY_WAVEGUIDE: waveguideModulate(static_cast<WaveguideUnit *>(d->unit), modRow); break;
    case GDSP_DELAY_PITCH: pitchModulate(static_cast<PitchUnit *>(d->unit), modRow); break;
    default: break;
    }
}

extern "C" void gdsp_delay_process(GDSPDelay *d, float *left, float *right, int32_t frames) GDSP_NONBLOCKING {
    if (!d || !left || !right) { return; }
    switch (d->type) {
    case GDSP_DELAY_EUCLIDEAN: euclidProcess(static_cast<EuclidUnit *>(d->unit), left, right, frames); break;
    case GDSP_DELAY_BBD: bbdProcess(static_cast<BBDUnit *>(d->unit), left, right, frames); break;
    case GDSP_DELAY_PERBAND: perBandProcess(static_cast<PerBandUnit *>(d->unit), left, right, frames); break;
    case GDSP_DELAY_WAVEGUIDE: waveguideProcess(static_cast<WaveguideUnit *>(d->unit), left, right, frames); break;
    case GDSP_DELAY_PITCH: pitchProcess(static_cast<PitchUnit *>(d->unit), left, right, frames); break;
    default: break;
    }
}

extern "C" void gdsp_delay_reset(GDSPDelay *d) {
    if (!d) { return; }
    switch (d->type) {
    case GDSP_DELAY_EUCLIDEAN: euclidReset(static_cast<EuclidUnit *>(d->unit)); break;
    case GDSP_DELAY_BBD: bbdReset(static_cast<BBDUnit *>(d->unit)); break;
    case GDSP_DELAY_PERBAND: perBandReset(static_cast<PerBandUnit *>(d->unit)); break;
    case GDSP_DELAY_WAVEGUIDE: waveguideReset(static_cast<WaveguideUnit *>(d->unit)); break;
    case GDSP_DELAY_PITCH: pitchReset(static_cast<PitchUnit *>(d->unit)); break;
    default: break;
    }
}

extern "C" int32_t gdsp_delay_longest_samples(const GDSPDelay *d, int32_t /* sampleRate */) {
    if (!d) { return 0; }
    // The unit's own (clamped) rate, not the caller's: the answer is the
    // length the unit plays, and the Euclidean grid clamp is in the unit's
    // samples (clean-up B, Task 3; every caller passes the unit's rate).
    const int32_t sampleRate = d->sampleRate;
    int64_t n = 0;
    switch (d->type) {
    case GDSP_DELAY_EUCLIDEAN: n = euclidLongest(static_cast<const EuclidUnit *>(d->unit), sampleRate); break;
    case GDSP_DELAY_BBD: n = bbdLongest(static_cast<const BBDUnit *>(d->unit), sampleRate); break;
    case GDSP_DELAY_PERBAND: n = perBandLongest(static_cast<const PerBandUnit *>(d->unit), sampleRate); break;
    case GDSP_DELAY_WAVEGUIDE: n = waveguideLongest(static_cast<const WaveguideUnit *>(d->unit), sampleRate); break;
    case GDSP_DELAY_PITCH: n = pitchLongest(static_cast<const PitchUnit *>(d->unit), sampleRate); break;
    default: break;
    }
    return int32_t(n < 0 ? 0 : (n > INT32_MAX ? INT32_MAX : n));
}

extern "C" void gdsp_delay_probe(const GDSPDelay *d, GDSPDelayProbe *out) {
    if (!out) { return; }
    *out = GDSPDelayProbe{};
    if (!d) { return; }
    out->type = d->type;
    switch (d->type) {
    case GDSP_DELAY_EUCLIDEAN: euclidProbe(static_cast<const EuclidUnit *>(d->unit), out); break;
    case GDSP_DELAY_BBD: bbdProbe(static_cast<const BBDUnit *>(d->unit), out); break;
    case GDSP_DELAY_PERBAND: perBandProbe(static_cast<const PerBandUnit *>(d->unit), out); break;
    case GDSP_DELAY_WAVEGUIDE: waveguideProbe(static_cast<const WaveguideUnit *>(d->unit), out); break;
    default: break;
    }
}

extern "C" GDSPPitchShift *gdsp_delay_pitchshift(GDSPDelay *d) {
    if (!d || d->type != GDSP_DELAY_PITCH) { return nullptr; }
    return static_cast<PitchUnit *>(d->unit)->core;
}

extern "C" void gdsp_delay_default_pattern(uint8_t out[32]) {
    if (!out) { return; }
    for (int i = 0; i < 32; ++i) { out[i] = kDefaultPattern[i]; }
}

extern "C" GDSPDelayBank *gdsp_delay_bank_create(int32_t bands, int32_t sampleRate) {
    return perBandBankCreate(bands, clampRate(sampleRate));
}
extern "C" void gdsp_delay_bank_destroy(GDSPDelayBank *b) { perBandBankDestroy(b); }

extern "C" double gdsp_delay_division_ms(int64_t index, double bpm) GDSP_NONBLOCKING {
    return divisionMs(index, bpm);
}

extern "C" double gdsp_delay_modulated_ms(double baseMs, int32_t sync, double div, double bpm,
                                          double timeOffset, double divOffset,
                                          int32_t delayType, int32_t divTarget) GDSP_NONBLOCKING {
    return modulatedMs(baseMs, sync != 0, div, bpm, timeOffset, divOffset, delayType, divTarget);
}
