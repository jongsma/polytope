#include "Delay.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::delay;

// PerBandDelay and PerBandBank (DSP/PerBandDelay.swift), line for line:
// the Linkwitz-Riley band split (two cascaded BiquadFilter.lowpass per
// crossover per channel), a delay line and feedback one-pole per band, the
// BASE / SPREAD glides and the MIX ramp. The unit owns its initial 3-band
// bank and borrows a published one (plan ruling 2). Bit-identical to the
// Swift original when ported (-ffp-contract=off); the `delay` and
// `release-perband` fixtures pin it. The crossover's sin / cos are the
// portable ones (PortableMath.h, post-migration clean-up B), and so are
// the per-block band gains' pow and the lowpass exp (portablePow,
// portableExpWide; portable libm follow-up, Task 5).

namespace gdsp::delay {

namespace {

/// BiquadFilter (DSP/DSPFilters.swift) with its `lowpass` coefficients:
/// Float maths, Swift's Float.pi, Const.butterworthQ and nyquistSafety.
struct LPBiquad {
    float b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    float x1 = 0, x2 = 0, y1 = 0, y2 = 0;

    void setLowpass(float cutoff, float sampleRate) {
        constexpr float q = 0.707f;
        const float w0 = 2 * kSwiftPi * swiftMin(cutoff, sampleRate * 0.49f) / sampleRate;
        const float alpha = portableSin(w0) / (2 * q);
        const float cosw0 = portableCos(w0);
        const float a0 = 1 + alpha;
        b0 = ((1 - cosw0) / 2) / a0;
        b1 = (1 - cosw0) / a0;
        b2 = ((1 - cosw0) / 2) / a0;
        a1 = (-2 * cosw0) / a0;
        a2 = (1 - alpha) / a0;
    }

    float process(float x0) GDSP_NONBLOCKING {
        const float y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x0;
        y2 = y1; y1 = y0;
        return y0;
    }

    void reset() GDSP_NONBLOCKING { x1 = 0; x2 = 0; y1 = 0; y2 = 0; }
};

/// LRCrossover: the low output of two cascaded lowpasses.
struct Crossover {
    LPBiquad lp1, lp2;
    float processLow(float x) GDSP_NONBLOCKING { return lp2.process(lp1.process(x)); }
    void reset() GDSP_NONBLOCKING { lp1.reset(); lp2.reset(); }
};

struct BandState {
    CircBuf bufL, bufR;
    float lpL = 0, lpR = 0;
    void clear() GDSP_NONBLOCKING {
        bufL.clear();
        bufR.clear();
        lpL = 0;
        lpR = 0;
    }
};

/// A read offset in the same residue class (the same sample), reduced
/// where Swift's `writePos - offset` would overflow (C++ only: Swift traps
/// there; the plan's Review Focus asks for no undefined behaviour).
inline int64_t safeOffset(int64_t off, int64_t capacity) GDSP_NONBLOCKING {
    return off < -(int64_t(1) << 62) ? off % capacity : off;
}

/// CircularBuffer.readLinear with the reduced offset.
inline float readLinearSafe(const CircBuf &b, float offset) GDSP_NONBLOCKING {
    const int64_t idx0 = swiftInt(offset);
    const float frac = offset - float(idx0);
    const int64_t i0 = safeOffset(idx0, b.capacity);
    const float s0 = b.read(i0);
    const float s1 = b.read(i0 + 1);
    return s0 + (s1 - s0) * frac;
}

} // namespace

} // namespace gdsp::delay

/// PerBandBank: one band count's crossovers and delay lines. Created and
/// destroyed off the audio thread; the audio thread mutates it in place.
struct GDSPDelayBank {
    int32_t sampleRate = 44100;  // the rate its crossovers and lines were built for
    int64_t count = 3;
    gdsp::delay::Crossover crossoversL[3], crossoversR[3];
    int64_t crossoverCount = 2;
    gdsp::delay::BandState bands[4];
};

namespace gdsp::delay {

namespace {

/// PerBandBank.maxSamples: `Int(sampleRate * 1.5) + 1` in Float.
int64_t bankMaxSamples(float sampleRate) { return swiftInt(sampleRate * 1.5f) + 1; }

GDSPDelayBank *bankCreate(int64_t count, int32_t sampleRate) {
    auto *b = new GDSPDelayBank();
    b->sampleRate = sampleRate;
    b->count = count;
    const float sr = float(sampleRate);
    float freqs[3] = {1200, 0, 0};
    int64_t nf = 1;
    if (count == 3) { freqs[0] = 400; freqs[1] = 3000; nf = 2; }
    else if (count == 4) { freqs[0] = 300; freqs[1] = 1200; freqs[2] = 5000; nf = 3; }
    b->crossoverCount = nf;
    for (int64_t i = 0; i < nf; ++i) {
        b->crossoversL[i].lp1.setLowpass(freqs[i], sr);
        b->crossoversL[i].lp2.setLowpass(freqs[i], sr);
        b->crossoversR[i].lp1.setLowpass(freqs[i], sr);
        b->crossoversR[i].lp2.setLowpass(freqs[i], sr);
    }
    const int64_t maxSamples = bankMaxSamples(sr);
    for (int64_t i = 0; i < count; ++i) {
        b->bands[i].bufL.init(maxSamples);
        b->bands[i].bufR.init(maxSamples);
    }
    return b;
}

void bankDestroy(GDSPDelayBank *b) {
    for (auto &band : b->bands) {
        band.bufL.destroy();
        band.bufR.destroy();
    }
    delete b;
}

} // namespace

struct PerBandUnit {
    float sampleRate = 44100;
    int32_t bankRate = 44100;  // the rate a borrowed bank must be built for
    GDSPDelayBank *initialBank = nullptr;
    GDSPDelayBank *bank = nullptr;  // borrowed: initialBank or a published bank
    // Start fresh: a different bank was borrowed, or the unit was reset,
    // and `process` has not run since. Its next block snaps the four slews
    // onto the current lengths (the lines hold nothing to glide through).
    bool bankAdopted = true;

    int64_t n = 3;
    float baseMs = 80, spreadMs = 120, feedback = 0.4f, tilt = 0.85f, filterHz = 5000, mix = 0.5f;

    Offsets off;
    Ramp mixRamp;
    Slew bandSlew[4];
    bool debugGliding = false;
};

namespace {

/// PerBandDelay.splitBands: successive crossovers, the highest band the
/// remainder.
inline void splitBands(float input, Crossover *crossovers, int64_t count, float out[4]) GDSP_NONBLOCKING {
    float b0 = 0, b1 = 0, b2 = 0, b3 = 0;
    float remaining = input;
    for (int64_t i = 0; i < count; ++i) {
        const float lo = crossovers[i].processLow(remaining);
        remaining -= lo;
        switch (i) {
        case 0: b0 = lo; break;
        case 1: b1 = lo; break;
        case 2: b2 = lo; break;
        default: break;
        }
    }
    switch (count) {
    case 1: b1 = remaining; break;
    case 2: b2 = remaining; break;
    case 3: b3 = remaining; break;
    default: b0 = remaining; break;
    }
    out[0] = b0; out[1] = b1; out[2] = b2; out[3] = b3;
}

void clearBank(GDSPDelayBank &b) GDSP_NONBLOCKING {
    for (int64_t i = 0; i < b.count; ++i) { b.bands[i].clear(); }
    for (int64_t i = 0; i < b.crossoverCount; ++i) {
        b.crossoversL[i].reset();
        b.crossoversR[i].reset();
    }
}

} // namespace

PerBandUnit *perBandCreate(int32_t sampleRate) {
    auto *u = new PerBandUnit();
    u->sampleRate = float(sampleRate);
    u->bankRate = sampleRate;
    u->initialBank = bankCreate(3, sampleRate);
    u->bank = u->initialBank;
    return u;
}

void perBandDestroy(PerBandUnit *u) {
    bankDestroy(u->initialBank);
    delete u;
}

/// PerBandDelay.updateParams(_:prepared:): readParams, then borrow the
/// published bank (or the initial one while none was published).
void perBandUpdate(PerBandUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING {
    const int64_t bands = swiftInt(p.bands);
    u->n = bands < 2 ? 2 : (bands > 4 ? 4 : bands);
    u->baseMs = float(p.base);
    u->spreadMs = float(p.spread);
    u->feedback = float(swiftMin(0.85, p.feedback));
    u->tilt = float(p.tilt);
    u->filterHz = float(p.filter);
    u->mix = float(p.mix);
    perBandBorrow(u, p.bank);
}

/// PerBandDelay.borrow: the published bank (NULL: the initial one), pointer
/// compared. Also run for a slot that applies no params (full-state
/// adoption), so the unit always borrows the bank its adopted slot owns.
void perBandBorrow(PerBandUnit *u, GDSPDelayBank *published) GDSP_NONBLOCKING {
    // A bank built for another sample rate is refused (wrong crossovers and
    // line lengths): the unit plays its initial bank instead.
    GDSPDelayBank *target = published && published->sampleRate == u->bankRate ? published : u->initialBank;
    if (target != u->bank) {
        u->bank = target;
        u->bankAdopted = true;
    }
}

void perBandModulate(PerBandUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_DL_MIX);
    u->off.feedback = offset(row, GDSP_MODTARGET_DL_FEEDBACK);
    u->off.tilt = offset(row, GDSP_MODTARGET_DL_TILT);
    u->off.filter = offset(row, GDSP_MODTARGET_DL_FILTER);
    u->off.base = offset(row, GDSP_MODTARGET_DL_BASE);
    u->off.spread = offset(row, GDSP_MODTARGET_DL_SPREAD);
}

void perBandProcess(PerBandUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    PerBandUnit &u = *up;
    constexpr int32_t T = GDSP_DELAY_PERBAND;
    GDSPDelayBank &bank = *u.bank;
    const int64_t n = bank.count;
    const float baseMs = u.baseMs;
    const float spreadMs = u.spreadMs;
    const Offsets &o = u.off;
    const float feedback = float(fx::modulatedTyped(GDSP_MODTARGET_DL_FEEDBACK, T, 0, double(u.feedback), o.feedback));
    const float tilt = float(fx::modulatedTyped(GDSP_MODTARGET_DL_TILT, T, 0, double(u.tilt), o.tilt));
    const float filterHz = float(fx::modulatedTyped(GDSP_MODTARGET_DL_FILTER, T, 0, double(u.filterHz), o.filter));
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_DL_MIX, T, 0, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);
    const float effBase = float(fx::modulatedTyped(GDSP_MODTARGET_DL_BASE, T, 0, double(baseMs), o.base));
    const float effSpread = float(fx::modulatedTyped(GDSP_MODTARGET_DL_SPREAD, T, 0, double(spreadMs), o.spread));
    const float sr = u.sampleRate;

    const int64_t maxSamples = swiftInt(sr * 1.5f) + 1;

    const bool rebuilt = u.bankAdopted;
    u.bankAdopted = false;

    bool poisoned = false;
    for (int64_t b = 0; b < n; ++b) {
        if (!std::isfinite(bank.bands[b].lpL) || !std::isfinite(bank.bands[b].lpR)) {
            poisoned = true;
            break;
        }
    }
    if (poisoned) { clearBank(bank); }

    int64_t ds[4] = {0, 0, 0, 0};
    for (int64_t i = 0; i < n; ++i) {
        const float spread = n > 1 ? spreadMs * float(i) / float(n - 1) : 0;
        const float ms = baseMs + spread;
        const int64_t d = swiftInt(ms * sr / 1000);
        ds[i] = d < maxSamples - 1 ? d : maxSamples - 1;
    }

    const bool lengthModulated = o.base != 0 || o.spread != 0;
    float fds[4];
    for (int i = 0; i < 4; ++i) { fds[i] = float(ds[i]); }
    if (rebuilt) {
        for (int i = 0; i < 4; ++i) { u.bandSlew[i].reset(fds[i]); }
    }
    // A knob turn (modulated or not) glides: the slews chase the new
    // length below. Only a fresh start (above) snaps.
    float tgt[4] = {fds[0], fds[1], fds[2], fds[3]};
    if (lengthModulated) {
        for (int64_t i = 0; i < n; ++i) {
            const float spread = n > 1 ? effSpread * float(i) / float(n - 1) : 0;
            float t = swiftMin((effBase + spread) * sr / 1000, float(maxSamples - 1));
            // C++ only: a NaN length (a NaN BASE or SPREAD) traps in Swift
            // at the first fractional read; hold the integer length instead.
            if (t != t) { t = fds[i]; }
            tgt[i] = t;
        }
    }
    const bool glide = lengthModulated || !u.bandSlew[0].isSettled(fds[0]) || !u.bandSlew[1].isSettled(fds[1])
        || !u.bandSlew[2].isSettled(fds[2]) || !u.bandSlew[3].isSettled(fds[3]);
    if (!glide) {
        for (int i = 0; i < 4; ++i) { u.bandSlew[i].reset(fds[i]); }
    }
    u.debugGliding = glide;

    float bg[4] = {0, 0, 0, 0};
    for (int64_t i = 0; i < n; ++i) {
        bg[i] = swiftMin(feedback * portablePow(tilt, float(i)), 0.78f);
    }

    const float lpCoeff = 1 - portableExpWide(-2 * kSwiftPi * filterHz / sr);

    int64_t readOff[4] = {0, 0, 0, 0};
    for (int64_t b = 0; b < n; ++b) { readOff[b] = safeOffset(ds[b], bank.bands[b].bufL.capacity); }

    const int64_t xc = bank.crossoverCount;
    for (int32_t frame = 0; frame < frameCount; ++frame) {
        const float dryL = left[frame];
        const float dryR = right[frame];
        float bandsL[4], bandsR[4];
        splitBands(dryL, bank.crossoversL, xc, bandsL);
        splitBands(dryR, bank.crossoversR, xc, bandsR);

        float wetL = 0, wetR = 0;
        float o4[4] = {0, 0, 0, 0};
        if (glide) {
            for (int i = 0; i < 4; ++i) { o4[i] = u.bandSlew[i].next(tgt[i]); }
        }
        for (int64_t b = 0; b < n; ++b) {
            BandState &band = bank.bands[b];
            float delayedL, delayedR;
            if (glide) {
                delayedL = readLinearSafe(band.bufL, o4[b]);
                delayedR = readLinearSafe(band.bufR, o4[b]);
            } else {
                delayedL = band.bufL.read(readOff[b]);
                delayedR = band.bufR.read(readOff[b]);
            }
            band.lpL += lpCoeff * (delayedL - band.lpL);
            band.lpR += lpCoeff * (delayedR - band.lpR);
            band.bufL.write(bandsL[b] + band.lpL * bg[b]);
            band.bufR.write(bandsR[b] + band.lpR * bg[b]);
            wetL += delayedL;
            wetR += delayedR;
        }
        const float mixNow = mixRamping ? u.mixRamp.next() : mix;
        left[frame] = dryL * (1 - mixNow) + wetL * mixNow;
        right[frame] = dryR * (1 - mixNow) + wetR * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }
}

void perBandReset(PerBandUnit *u) {
    clearBank(*u->bank);
    u->off = Offsets();
    u->mixRamp.reset();
    // Cleared lines hold nothing to glide through: the next block takes
    // the fresh-bank path and snaps the slews onto the current lengths.
    u->bankAdopted = true;
}

void perBandMarkFresh(PerBandUnit *u) GDSP_NONBLOCKING { u->bankAdopted = true; }

int64_t perBandLongest(const PerBandUnit *u, int32_t sampleRate) {
    return swiftInt((u->baseMs + u->spreadMs) * float(sampleRate) / 1000);
}

void perBandProbe(const PerBandUnit *u, GDSPDelayProbe *out) {
    out->bandCount = int32_t(u->bank->count);
    out->bank = u->bank;
    out->gliding = u->debugGliding ? 1 : 0;
    for (int i = 0; i < 4; ++i) { out->slew[i] = u->bandSlew[i].current; }
}

GDSPDelayBank *perBandBankCreate(int32_t bands, int32_t sampleRate) {
    const int64_t count = bands < 2 ? 2 : (bands > 4 ? 4 : bands);
    return bankCreate(count, sampleRate);
}

void perBandBankDestroy(GDSPDelayBank *b) {
    if (b) { bankDestroy(b); }
}

} // namespace gdsp::delay
