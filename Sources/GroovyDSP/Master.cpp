// The master bus (FX to C++ item 4): the portable soft clip's C API
// (PortableTanh.h), the unit frame (Master.h) with its stage dispatch, and
// the Swift-exact biquad pin (SwiftBiquad.h). The stages follow in
// Master<Stage>.cpp; the bus (GDSPMasterBus) and pass 4
// (gdsp_master_process) below.
#include "Master.h"
#include "PortableTanh.h"

using namespace gdsp;
using namespace gdsp::master;

// One stage's process and its frame counter: the one path both
// gdsp_master_unit_process and the bus take, so `processedFrames` counts
// every frame a stage ran, whoever called it (review F5). `stage` in range,
// buffers non-NULL, `n` >= 0.
static inline void processStage(GDSPMasterUnit &u, int32_t stage, float *left, float *right,
                                int32_t n) GDSP_NONBLOCKING {
    Stage &s = u.stage[stage];
    switch (s.type) {
    case GDSP_MASTER_COMPRESSOR: compressorProcess(static_cast<CompressorStage *>(s.impl), left, right, n); break;
    case GDSP_MASTER_TAPE: tapeProcess(static_cast<TapeStage *>(s.impl), left, right, n); break;
    case GDSP_MASTER_TRANSFORMER: transformerProcess(static_cast<TransformerStage *>(s.impl), left, right, n); break;
    case GDSP_MASTER_VALVE: valveProcess(static_cast<ValveStage *>(s.impl), left, right, n); break;
    case GDSP_MASTER_CONSOLE: consoleProcess(static_cast<ConsoleStage *>(s.impl), left, right, n); break;
    case GDSP_MASTER_LIMITER: limiterProcess(static_cast<LimiterStage *>(s.impl), left, right, n); break;
    default: break;  // NONE: passthrough
    }
    s.processedFrames += n;
}

extern "C" {

float gdsp_portable_tanh(float x) GDSP_NONBLOCKING { return gdsp::portableTanh(x); }

float gdsp_portable_exp(float x) GDSP_NONBLOCKING { return gdsp::portableExp(x); }

void gdsp_soft_clip(float *buf, int32_t frames) GDSP_NONBLOCKING {
    if (!buf || frames <= 0) return;
    gdsp::softClip(buf, frames);
}

float gdsp_soft_clip_ceiling(void) GDSP_NONBLOCKING { return gdsp::kSoftClipCeiling; }

// ---- The unit ----

GDSPMasterUnit *gdsp_master_unit_create(const int32_t *types, int32_t count, int32_t sampleRate) {
    auto *u = new GDSPMasterUnit();
    u->rate = clampRate(sampleRate);
    u->count = count < 0 ? 0 : (count < GDSP_MASTER_MAX_STAGES ? count : GDSP_MASTER_MAX_STAGES);
    for (int32_t i = 0; i < u->count; ++i) {
        const int32_t type = types ? types[i] : GDSP_MASTER_NONE;
        Stage &s = u->stage[i];
        // A type without a port (yet) stays NONE: passthrough (ruling 25).
        switch (type) {
        case GDSP_MASTER_COMPRESSOR:
            s.type = type;
            s.impl = compressorCreate(u->rate);
            break;
        case GDSP_MASTER_TAPE:
            s.type = type;
            s.impl = tapeCreate(u->rate);
            break;
        case GDSP_MASTER_TRANSFORMER:
            s.type = type;
            s.impl = transformerCreate(u->rate);
            break;
        case GDSP_MASTER_VALVE:
            s.type = type;
            s.impl = valveCreate(u->rate);
            break;
        case GDSP_MASTER_CONSOLE:
            s.type = type;
            s.impl = consoleCreate(u->rate);
            break;
        case GDSP_MASTER_LIMITER:
            s.type = type;
            s.impl = limiterCreate(u->rate);
            break;
        default:
            s.type = GDSP_MASTER_NONE;
            s.impl = nullptr;
            break;
        }
    }
    return u;
}

void gdsp_master_unit_destroy(GDSPMasterUnit *u) {
    if (!u) { return; }
    for (int32_t i = 0; i < u->count; ++i) {
        Stage &s = u->stage[i];
        switch (s.type) {
        case GDSP_MASTER_COMPRESSOR: compressorDestroy(static_cast<CompressorStage *>(s.impl)); break;
        case GDSP_MASTER_TAPE: tapeDestroy(static_cast<TapeStage *>(s.impl)); break;
        case GDSP_MASTER_TRANSFORMER: transformerDestroy(static_cast<TransformerStage *>(s.impl)); break;
        case GDSP_MASTER_VALVE: valveDestroy(static_cast<ValveStage *>(s.impl)); break;
        case GDSP_MASTER_CONSOLE: consoleDestroy(static_cast<ConsoleStage *>(s.impl)); break;
        case GDSP_MASTER_LIMITER: limiterDestroy(static_cast<LimiterStage *>(s.impl)); break;
        default: break;
        }
        s.impl = nullptr;
    }
    delete u;
}

int32_t gdsp_master_unit_count(const GDSPMasterUnit *u) { return u ? u->count : 0; }

int32_t gdsp_master_unit_rate(const GDSPMasterUnit *u) { return u ? u->rate : 0; }

void gdsp_master_unit_update(GDSPMasterUnit *u, int32_t stage, const GDSPMasterParams *p) GDSP_NONBLOCKING {
    if (!u || !p || stage < 0 || stage >= u->count) { return; }
    Stage &s = u->stage[stage];
    switch (s.type) {
    case GDSP_MASTER_COMPRESSOR: compressorUpdate(static_cast<CompressorStage *>(s.impl), *p); break;
    case GDSP_MASTER_TAPE: tapeUpdate(static_cast<TapeStage *>(s.impl), *p); break;
    case GDSP_MASTER_TRANSFORMER: transformerUpdate(static_cast<TransformerStage *>(s.impl), *p); break;
    case GDSP_MASTER_VALVE: valveUpdate(static_cast<ValveStage *>(s.impl), *p); break;
    case GDSP_MASTER_CONSOLE: consoleUpdate(static_cast<ConsoleStage *>(s.impl), *p); break;
    case GDSP_MASTER_LIMITER: limiterUpdate(static_cast<LimiterStage *>(s.impl), *p); break;
    default: break;  // NONE: no params
    }
}

void gdsp_master_unit_reset(GDSPMasterUnit *u, int32_t stage) GDSP_NONBLOCKING {
    if (!u || stage < 0 || stage >= u->count) { return; }
    Stage &s = u->stage[stage];
    switch (s.type) {
    case GDSP_MASTER_COMPRESSOR: compressorReset(static_cast<CompressorStage *>(s.impl)); break;
    case GDSP_MASTER_TAPE: tapeReset(static_cast<TapeStage *>(s.impl)); break;
    case GDSP_MASTER_TRANSFORMER: transformerReset(static_cast<TransformerStage *>(s.impl)); break;
    case GDSP_MASTER_VALVE: valveReset(static_cast<ValveStage *>(s.impl)); break;
    case GDSP_MASTER_CONSOLE: consoleReset(static_cast<ConsoleStage *>(s.impl)); break;
    case GDSP_MASTER_LIMITER: limiterReset(static_cast<LimiterStage *>(s.impl)); break;
    default: break;  // NONE: no state
    }
}

void gdsp_master_unit_process(GDSPMasterUnit *u, int32_t stage, float *left, float *right,
                              int32_t frames) GDSP_NONBLOCKING {
    if (!u || !left || !right || stage < 0 || stage >= u->count) { return; }
    processStage(*u, stage, left, right, frames > 0 ? frames : 0);
}

void gdsp_master_unit_probe(const GDSPMasterUnit *u, int32_t stage, GDSPMasterStageProbe *out) {
    if (!out) { return; }
    *out = GDSPMasterStageProbe{};
    if (!u || stage < 0 || stage >= u->count) { return; }
    const Stage &s = u->stage[stage];
    out->type = s.type;
    out->processedFrames = s.processedFrames;
    switch (s.type) {
    case GDSP_MASTER_COMPRESSOR: compressorProbe(static_cast<const CompressorStage *>(s.impl), out); break;
    case GDSP_MASTER_TAPE: tapeProbe(static_cast<const TapeStage *>(s.impl), out); break;
    case GDSP_MASTER_TRANSFORMER: transformerProbe(static_cast<const TransformerStage *>(s.impl), out); break;
    case GDSP_MASTER_VALVE: valveProbe(static_cast<const ValveStage *>(s.impl), out); break;
    case GDSP_MASTER_CONSOLE: consoleProbe(static_cast<const ConsoleStage *>(s.impl), out); break;
    case GDSP_MASTER_LIMITER: limiterProbe(static_cast<const LimiterStage *>(s.impl), out); break;
    default: break;
    }
}

float gdsp_master_unit_gain_reduction(const GDSPMasterUnit *u, int32_t type) GDSP_NONBLOCKING {
    if (!u) { return 0; }
    for (int32_t i = 0; i < u->count; ++i) {
        if (u->stage[i].type != type) { continue; }
        switch (type) {
        case GDSP_MASTER_COMPRESSOR:
            return compressorGainReduction(static_cast<const CompressorStage *>(u->stage[i].impl));
        case GDSP_MASTER_LIMITER:
            return limiterGainReduction(static_cast<const LimiterStage *>(u->stage[i].impl));
        default: return 0;
        }
    }
    return 0;
}

// ---- The bus (plan ruling 3) ----

GDSPMasterBus *gdsp_master_bus_create(void) { return new GDSPMasterBus(); }

void gdsp_master_bus_destroy(GDSPMasterBus *b) { delete b; }

// A line-for-line port of MasterBusChain.applyAdopted: a new chain copies
// the reset counts without resetting (fresh stages start clean); params go
// to every stage when the dict is not empty; each stage's bypass comes from
// the config, or for a stage past a shorter bypass array stays as applied
// (ruling 24: Swift keeps the effect's own flag, which on the same chain is
// the applied one; a new chain starts from false); a stage whose reset
// count moved within the same chain resets after its params.
void gdsp_master_bus_adopt(GDSPMasterBus *b, GDSPMasterUnit *unit, const GDSPMasterConfig *c) GDSP_NONBLOCKING {
    if (!b || !c) { return; }
    // The array lengths are clamped here, not trusted from the caller (F6).
    const int32_t bypassCount = c->bypassCount < 0 ? 0
        : (c->bypassCount < GDSP_MASTER_MAX_STAGES ? c->bypassCount : GDSP_MASTER_MAX_STAGES);
    const int32_t resetGenCount = c->resetGenCount < 0 ? 0
        : (c->resetGenCount < GDSP_MASTER_MAX_STAGES ? c->resetGenCount : GDSP_MASTER_MAX_STAGES);
    b->unit = unit;
    const int32_t count = unit ? unit->count : 0;
    const bool newChain = c->chainGen != b->appliedChainGen;
    if (newChain) {
        b->appliedChainGen = c->chainGen;
        for (int32_t i = 0; i < GDSP_MASTER_MAX_STAGES; ++i) {
            b->appliedBypass[i] = 0;
        }
        for (int32_t i = 0; i < count; ++i) {
            b->appliedResetGen[i] = i < resetGenCount ? c->resetGen[i] : 0;
        }
    }
    if (!unit) {
        // No unit (the owner's reference mode): follow the config's bypass
        // and reset counts without resetting anything, so a later adopt of
        // the same chain's unit (reference mode switched off) sees no
        // moved reset count and applies no spurious reset.
        for (int32_t i = 0; i < bypassCount; ++i) { b->appliedBypass[i] = c->bypass[i] != 0 ? 1 : 0; }
        for (int32_t i = 0; i < resetGenCount; ++i) { b->appliedResetGen[i] = c->resetGen[i]; }
        return;
    }
    const bool hasParams = c->hasParams != 0;
    for (int32_t i = 0; i < count; ++i) {
        if (hasParams) { gdsp_master_unit_update(unit, i, &c->params); }
        const int32_t bypass = i < bypassCount ? (c->bypass[i] != 0 ? 1 : 0) : b->appliedBypass[i];
        b->appliedBypass[i] = bypass;
        if (i < resetGenCount && c->resetGen[i] != b->appliedResetGen[i]) {
            gdsp_master_unit_reset(unit, i);
            b->appliedResetGen[i] = c->resetGen[i];
        }
    }
}

void gdsp_master_bus_process(GDSPMasterBus *b, float *left, float *right, int32_t frames) GDSP_NONBLOCKING {
    if (!b || !b->unit || !left || !right || frames <= 0) { return; }
    GDSPMasterUnit &u = *b->unit;
    for (int32_t i = 0; i < u.count; ++i) {
        if (b->appliedBypass[i] != 0) { continue; }
        processStage(u, i, left, right, frames);
    }
    b->processedFrames += frames;
}

void gdsp_master_bus_probe(const GDSPMasterBus *b, GDSPMasterBusProbe *out) {
    if (!out) { return; }
    *out = GDSPMasterBusProbe{};
    if (!b) { return; }
    out->unit = b->unit;
    out->appliedChainGen = b->appliedChainGen;
    for (int32_t i = 0; i < GDSP_MASTER_MAX_STAGES; ++i) {
        out->appliedResetGen[i] = b->appliedResetGen[i];
        out->appliedBypass[i] = b->appliedBypass[i];
    }
    out->processedFrames = b->processedFrames;
}

// ---- Pass 4 (plan Task 11, ruling 7) ----

namespace {

/// max |x| over `n` samples (plan ruling 16, as pass 3's peaks): four
/// independent accumulators from 0, combined at the end (max does not
/// depend on order, so this is exact). A NaN never wins a comparison, so it
/// is ignored.
inline float peakOf(const float *x, int32_t n) GDSP_NONBLOCKING {
    float acc[4] = {0, 0, 0, 0};
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        for (int32_t k = 0; k < 4; ++k) {
            const float v = std::fabs(x[i + k]);
            if (v > acc[k]) { acc[k] = v; }
        }
    }
    for (; i < n; ++i) {
        const float v = std::fabs(x[i]);
        if (v > acc[0]) { acc[0] = v; }
    }
    const float a = acc[0] > acc[1] ? acc[0] : acc[1];
    const float c = acc[2] > acc[3] ? acc[2] : acc[3];
    return a > c ? a : c;
}

} // namespace

void gdsp_master_process(GDSPMasterBus *b, GDSPTrackFX *fx, const GDSPMasterBlock *blk) GDSP_NONBLOCKING {
    if (!b || !blk || !blk->masterL || !blk->masterR || blk->frames <= 0) { return; }
    const int32_t frames = blk->frames;
    float *mL = blk->masterL;
    float *mR = blk->masterR;
    if (fx) {
        // The master lane takes no LFO row and no envelopes (today's pass 4).
        const GDSPFXBlock lane{frames, blk->stepSamples, nullptr, nullptr};
        gdsp_fx_process_lane(fx, GDSP_FX_MASTER_LANE, mL, mR, &lane);
    }
    gdsp_master_bus_process(b, mL, mR, frames);
    gdsp::softClip(mL, frames);
    gdsp::softClip(mR, frames);
    if (blk->peaks) {
        blk->peaks[0] = peakOf(mL, frames);
        blk->peaks[1] = peakOf(mR, frames);
    }
    if (blk->outL) {
        for (int32_t i = 0; i < frames; ++i) { blk->outL[i] = mL[i]; }
    }
    if (blk->outR) {
        for (int32_t i = 0; i < frames; ++i) { blk->outR[i] = mR[i]; }
    }
}

// ---- Pins ----

float gdsp_master_swift_float(double d) { return swiftFloat(d); }

void gdsp_master_biquad(int32_t kind, float freq, float gainOrBandwidth, float q, float sampleRate,
                        float out[5]) {
    if (!out) { return; }
    SwiftBiquad f;
    switch (kind) {
    case 0: f = SwiftBiquad::lowpass(freq, sampleRate, q); break;
    case 1: f = SwiftBiquad::highpass(freq, sampleRate, q); break;
    case 2: f = SwiftBiquad::bandpass(freq, gainOrBandwidth, sampleRate); break;
    case 3: f = SwiftBiquad::peak(freq, gainOrBandwidth, q, sampleRate); break;
    case 4: f = SwiftBiquad::highShelf(freq, gainOrBandwidth, q, sampleRate); break;
    default: break;
    }
    out[0] = f.b0;
    out[1] = f.b1;
    out[2] = f.b2;
    out[3] = f.a1;
    out[4] = f.a2;
}

} // extern "C"
