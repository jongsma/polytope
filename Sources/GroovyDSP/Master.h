#pragma once
#include <atomic>
#include <limits>
#include "DSPCore.h"
#include "SwiftBiquad.h"

// The C++ master bus (FX to C++ item 4): the stages of one chain in one
// unit (GDSPMasterUnit, plan ruling 1), in chain order, each ported line
// for line, bit for bit, from its Swift MasterBusEffect (deleted in
// post-migration clean-up A; the stored `master-stage`, `master-chain` and
// `pass4` fixtures pin them). Dispatch is a switch on the
// stage type (no virtual calls, unions or function pointers, as VoiceSet and
// the reverbs). All storage is allocated at create, off the audio thread.
//
// A stage type with no C++ port, unknown or GDSP_MASTER_NONE, is built as a
// NONE stage that passes audio through bit for bit (ruling 25), so
// gdsp_master_unit_create never fails for a valid count.

namespace gdsp::master {

/// One stage slot of a unit: the stage as built and its frame counter.
struct Stage {
    int32_t type = GDSP_MASTER_NONE;  // NONE: passthrough, `impl` NULL
    void *impl = nullptr;             // the <Type>Stage struct of `type`
    int64_t processedFrames = 0;      // frames run through process (probe)
};

// Per-stage functions (Master<Stage>.cpp), one set per ported type, called
// from Master.cpp's switches: <x>Create(rate) / <x>Destroy (setup),
// <x>Update(const GDSPMasterParams &) / <x>Reset / <x>Process (audio
// thread, GDSP_NONBLOCKING), <x>Probe (quiescent), <x>GainReduction
// (relaxed atomic read, Compressor and Limiter, ruling 14).

// The meters (ruling 14) are relaxed std::atomic<float>: never a lock.
static_assert(std::atomic<float>::is_always_lock_free, "the gain-reduction meters must be lock-free");

/// Swift `Float(d)` for any Double: round to nearest, +-inf past the float
/// range, NaN kept (its payload narrowed as the hardware does). In C++ a
/// double-to-float conversion of a finite value outside the float range is
/// undefined behaviour, so the out-of-range values (a hostile 1e300, item 2
/// ruling 12) are mapped here explicitly, to what IEEE rounding and Swift
/// give: from FLT_MAX plus half an ulp (the tie rounds to even, which is
/// the infinity) on, +-inf; between FLT_MAX and that, +-FLT_MAX. Every
/// in-range value, +-inf and NaN take the plain conversion, bit identical
/// to the Swift.
inline float swiftFloat(double d) GDSP_NONBLOCKING {
    constexpr double kMax = 0x1.fffffep127;      // FLT_MAX
    constexpr double kOverflow = 0x1.ffffffp127; // FLT_MAX + half an ulp
    if (d > kMax && d != std::numeric_limits<double>::infinity()) {
        return d >= kOverflow ? std::numeric_limits<float>::infinity() : std::numeric_limits<float>::max();
    }
    if (d < -kMax && d != -std::numeric_limits<double>::infinity()) {
        return d <= -kOverflow ? -std::numeric_limits<float>::infinity() : -std::numeric_limits<float>::max();
    }
    return float(d);
}

/// envCoeff(timeMs:sampleRate:) (DSP/DSPEnvelope.swift): a one-pole
/// coefficient, 1 for a time that is not positive (NaN included).
inline float envCoeff(float timeMs, float sampleRate) GDSP_NONBLOCKING {
    if (!(timeMs > 0)) { return 1; }
    return 1 - portableExpWide(-1 / (sampleRate * timeMs / 1000));
}

/// The block-end flush (post-migration clean-up B, quirk 3). A non-finite
/// input sample (NaN, +-inf) used to stay in a stage's recursive state for
/// good: a NaN envelope or filter state never decays. The Compressor, Tape,
/// Transformer, Valve and Console now check their recursive scalar states
/// at the end of every process call, a handful of isfinite per block and
/// nothing per sample, and run their own reset (the function
/// gdsp_master_unit_reset runs for them: params and seeds as there) when
/// one is not finite. The block that holds the bad sample may stay bad from
/// that sample on; the next block starts from a reset stage. A non-finite
/// sample that no state holds triggers nothing. The Limiter keeps its own
/// sidechain guard. Each stage lists the states it checks at its check.
/// Worst case considered: a sustained non-finite input makes a stage reset
/// at the end of every block. The dearest reset is Tape's, a memset of its
/// wow rings (about 176 KB at 44.1 kHz, 768 KB at 192 kHz) per block:
/// bounded, and allocation free.
template <class... T>
inline bool allFinite(T... v) GDSP_NONBLOCKING {
    return (std::isfinite(v) && ...);
}

/// Whether a biquad's state is finite. `y1` alone answers for all four:
/// it is the sum of products of x1, x2, y2 and the newest input as they
/// stood one sample ago, and a product with a non-finite factor is never
/// finite (0 * inf is NaN), so a finite y1 means x1, x2 and y2 are finite.
inline bool biquadFinite(const SwiftBiquad &f) GDSP_NONBLOCKING {
    return std::isfinite(f.y1);
}

/// Whether key `k` (a GDSP_MP_*) is in the published dict.
inline bool has(const GDSPMasterParams &p, int k) GDSP_NONBLOCKING {
    return (p.present >> k) & 1;
}

/// BusCompressor (type 1): MasterCompressor.cpp.
struct CompressorStage;
CompressorStage *compressorCreate(int32_t sampleRate);
void compressorDestroy(CompressorStage *s);
void compressorUpdate(CompressorStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING;
void compressorReset(CompressorStage *s) GDSP_NONBLOCKING;
void compressorProcess(CompressorStage *s, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void compressorProbe(const CompressorStage *s, GDSPMasterStageProbe *out);
float compressorGainReduction(const CompressorStage *s) GDSP_NONBLOCKING;

/// TapeMachine (type 2): MasterTape.cpp.
struct TapeStage;
TapeStage *tapeCreate(int32_t sampleRate);
void tapeDestroy(TapeStage *s);
void tapeUpdate(TapeStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING;
void tapeReset(TapeStage *s) GDSP_NONBLOCKING;
void tapeProcess(TapeStage *s, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void tapeProbe(const TapeStage *s, GDSPMasterStageProbe *out);

/// TransformerSaturation (type 3): MasterTransformer.cpp.
struct TransformerStage;
TransformerStage *transformerCreate(int32_t sampleRate);
void transformerDestroy(TransformerStage *s);
void transformerUpdate(TransformerStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING;
void transformerReset(TransformerStage *s) GDSP_NONBLOCKING;
void transformerProcess(TransformerStage *s, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void transformerProbe(const TransformerStage *s, GDSPMasterStageProbe *out);

/// ValveAmplifier (type 4) and its 4x oversampler: MasterValve.cpp.
struct ValveStage;
ValveStage *valveCreate(int32_t sampleRate);
void valveDestroy(ValveStage *s);
void valveUpdate(ValveStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING;
void valveReset(ValveStage *s) GDSP_NONBLOCKING;
void valveProcess(ValveStage *s, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void valveProbe(const ValveStage *s, GDSPMasterStageProbe *out);

/// ConsoleBusAccumulation (type 5): MasterConsole.cpp.
struct ConsoleStage;
ConsoleStage *consoleCreate(int32_t sampleRate);
void consoleDestroy(ConsoleStage *s);
void consoleUpdate(ConsoleStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING;
void consoleReset(ConsoleStage *s) GDSP_NONBLOCKING;
void consoleProcess(ConsoleStage *s, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void consoleProbe(const ConsoleStage *s, GDSPMasterStageProbe *out);

/// BusLimiter (type 6): MasterLimiter.cpp.
struct LimiterStage;
LimiterStage *limiterCreate(int32_t sampleRate);
void limiterDestroy(LimiterStage *s);
void limiterUpdate(LimiterStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING;
void limiterReset(LimiterStage *s) GDSP_NONBLOCKING;
void limiterProcess(LimiterStage *s, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void limiterProbe(const LimiterStage *s, GDSPMasterStageProbe *out);
float limiterGainReduction(const LimiterStage *s) GDSP_NONBLOCKING;

} // namespace gdsp::master

struct GDSPMasterUnit {
    int32_t count = 0;
    int32_t rate = 44100;
    gdsp::master::Stage stage[GDSP_MASTER_MAX_STAGES];
};

// The master bus (plan ruling 3): what MasterBusChain holds on its audio
// side, persistent across chains. `unit` is borrowed: the Swift
// MasterChainUnit owns it and frees it on the writer's thread. Hot state
// stays compact: a pointer and the small adoption arrays.
struct GDSPMasterBus {
    GDSPMasterUnit *unit = nullptr;
    uint32_t appliedChainGen = 0;
    uint32_t appliedResetGen[GDSP_MASTER_MAX_STAGES] = {};
    int32_t appliedBypass[GDSP_MASTER_MAX_STAGES] = {};
    int64_t processedFrames = 0;
};
