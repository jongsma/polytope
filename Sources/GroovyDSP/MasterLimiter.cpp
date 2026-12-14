#include <limits>
#include "Master.h"

using namespace gdsp;
using namespace gdsp::master;

// BusLimiter (DSP/BusLimiter.swift), line for line: the ~5 ms one-pole
// ceiling and drive smoothers with their NaN first-use sentinels and the
// 1e-4 snap, the linear forms recomputed only on samples where the dB
// values moved, the finiteness-guarded sidechain (clamped to 8.0), the
// 0.1 ms / 50 ms envelope, the 3 dB soft knee and the brickwall clamp.
// Bit-identical to the Swift original when ported, pinned since by the
// `master-stage` fixtures (-ffp-contract=off). Since post-migration
// clean-up B the per-sample log10 and 10^x and the per-block exps are
// portable (PortableMath.h: portableLog10, portableExp10,
// portableExpWide): no libm left.

namespace gdsp::master {

struct LimiterStage {
    int32_t sampleRate = 44100;
    // Targets (BusLimiter's field initialisers).
    float targetCeilingDb = -0.3f;
    float targetDriveDb = 0;
    // Smoothed working values; NaN until the first updateParams / process.
    float currentCeilingDb = std::numeric_limits<float>::quiet_NaN();
    float currentDriveDb = std::numeric_limits<float>::quiet_NaN();
    float envelope = 0;
    /// The meter (ruling 14): stored once per block, read by the UI.
    std::atomic<float> gainReductionDb{0};
};

LimiterStage *limiterCreate(int32_t sampleRate) {
    auto *s = new LimiterStage();
    s->sampleRate = sampleRate;
    return s;
}

void limiterDestroy(LimiterStage *s) { delete s; }

void limiterReset(LimiterStage *s) GDSP_NONBLOCKING {
    s->envelope = 0;
    s->gainReductionDb.store(0, std::memory_order_relaxed);
    s->currentCeilingDb = s->targetCeilingDb;  // snap-to-target, not zero
    s->currentDriveDb = s->targetDriveDb;
}

void limiterUpdate(LimiterStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING {
    // Keep-current-on-missing: only the present keys.
    if (has(p, GDSP_MP_LIM_CEILING)) { s->targetCeilingDb = swiftFloat(p.v[GDSP_MP_LIM_CEILING]); }
    if (has(p, GDSP_MP_LIM_DRIVE)) { s->targetDriveDb = swiftFloat(p.v[GDSP_MP_LIM_DRIVE]); }
    // Snap on first use (NaN sentinel).
    if (std::isnan(s->currentCeilingDb)) { s->currentCeilingDb = s->targetCeilingDb; }
    if (std::isnan(s->currentDriveDb)) { s->currentDriveDb = s->targetDriveDb; }
}

void limiterProcess(LimiterStage *sp, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    LimiterStage &s = *sp;
    const float sr = float(s.sampleRate);

    const float smoothCoeff = 1.0f - portableExpWide(-1.0f / (sr * 0.005f));

    if (std::isnan(s.currentCeilingDb)) { s.currentCeilingDb = s.targetCeilingDb; }
    if (std::isnan(s.currentDriveDb)) { s.currentDriveDb = s.targetDriveDb; }

    const float attackCoeff = 1.0f - portableExpWide(-1.0f / (sr * 0.0001f));
    const float releaseCoeff = 1.0f - portableExpWide(-1.0f / (sr * 0.050f));
    const float kneeWidth = 3.0f;
    const float kneeHalf = kneeWidth / 2.0f;

    const float targetCeilingDb = s.targetCeilingDb;
    const float targetDriveDb = s.targetDriveDb;
    float currentCeilingDb = s.currentCeilingDb;
    float currentDriveDb = s.currentDriveDb;
    float envelope = s.envelope;

    float peakGR = 0;
    float lastCeilingDb = currentCeilingDb;
    float lastDriveDb = currentDriveDb;
    float ceilingLinear = portableExp10(currentCeilingDb / 20.0f);
    float driveLinear = portableExp10(currentDriveDb / 20.0f);

    for (int32_t i = 0; i < frameCount; ++i) {
        currentCeilingDb += (targetCeilingDb - currentCeilingDb) * smoothCoeff;
        currentDriveDb += (targetDriveDb - currentDriveDb) * smoothCoeff;

        if (std::fabs(targetCeilingDb - currentCeilingDb) < 1e-4f
            && std::fabs(targetDriveDb - currentDriveDb) < 1e-4f) {
            currentCeilingDb = targetCeilingDb;
            currentDriveDb = targetDriveDb;
        }

        if (currentCeilingDb != lastCeilingDb) {
            lastCeilingDb = currentCeilingDb;
            ceilingLinear = portableExp10(currentCeilingDb / 20.0f);
        }
        if (currentDriveDb != lastDriveDb) {
            lastDriveDb = currentDriveDb;
            driveLinear = portableExp10(currentDriveDb / 20.0f);
        }

        const float ceilingDb = currentCeilingDb;

        const float drivenL = left[i] * driveLinear;
        const float drivenR = right[i] * driveLinear;

        const float raw = swiftMax(std::fabs(drivenL), std::fabs(drivenR));
        const float sidechain = std::isfinite(raw) ? swiftMin(raw, 8.0f) : 8.0f;

        const float coeff = sidechain > envelope ? attackCoeff : releaseCoeff;
        envelope += (sidechain - envelope) * coeff;

        const float dbInput = 20.0f * portableLog10(swiftMax(envelope, 1e-6f));

        float gain;
        if (dbInput < ceilingDb - kneeHalf) {
            gain = 1.0f;
        } else if (dbInput > ceilingDb + kneeHalf) {
            gain = portableExp10((ceilingDb - dbInput) / 20.0f);
        } else {
            const float x = dbInput - (ceilingDb - kneeHalf);
            const float dbReduction = (x * x) / (2.0f * kneeWidth);
            gain = portableExp10(-dbReduction / 20.0f);
        }

        if (gain < 1.0f) {
            const float grDb = -20.0f * portableLog10(gain);
            if (grDb > peakGR) { peakGR = grDb; }
        }

        float outL = drivenL * gain;
        float outR = drivenR * gain;
        outL = swiftMax(-ceilingLinear, swiftMin(ceilingLinear, outL));
        outR = swiftMax(-ceilingLinear, swiftMin(ceilingLinear, outR));

        left[i] = outL;
        right[i] = outR;
    }
    s.currentCeilingDb = currentCeilingDb;
    s.currentDriveDb = currentDriveDb;
    s.envelope = envelope;
    s.gainReductionDb.store(peakGR, std::memory_order_relaxed);
}

void limiterProbe(const LimiterStage *s, GDSPMasterStageProbe *out) {
    out->gainReductionDb = s->gainReductionDb.load(std::memory_order_relaxed);
}

float limiterGainReduction(const LimiterStage *s) GDSP_NONBLOCKING {
    return s->gainReductionDb.load(std::memory_order_relaxed);
}

} // namespace gdsp::master
