#include "Master.h"

using namespace gdsp;
using namespace gdsp::master;

// BusCompressor (DSP/BusCompressor.swift), line for line: a peak detector
// with a fast envelope and, at auto release (release below 1 ms), a slow
// envelope whose attack is 30x the fast one, the dB gain computer, the
// makeup and the NY parallel mix below 100% written as two roundings
// (ruling 10). Bit-identical to the Swift original when ported, pinned
// since by the `master-stage` fixtures (-ffp-contract=off, the same libm:
// expf, log10f and pow(10, x) written as Swift wrote them). The Swift
// chunked its loop at 8192 frames; the envelopes are instance state, so the
// result does not depend on it and the port runs one loop.

namespace gdsp::master {

struct CompressorStage {
    int32_t sampleRate = 44100;
    // Params (BusCompressor's field initialisers).
    float threshold = -12;
    float ratio = 4;
    float attackMs = 3;
    float releaseMs = 0;
    float makeupDb = 0;
    float mix = 1.0f;
    // State.
    float envelope = 0;
    float slowEnvelope = 0;
    /// The meter (ruling 14): stored once per block, read by the UI.
    std::atomic<float> gainReductionDb{0};
};

CompressorStage *compressorCreate(int32_t sampleRate) {
    auto *s = new CompressorStage();
    s->sampleRate = sampleRate;
    return s;
}

void compressorDestroy(CompressorStage *s) { delete s; }

void compressorReset(CompressorStage *s) GDSP_NONBLOCKING {
    s->envelope = 0;
    s->slowEnvelope = 0;
    s->gainReductionDb.store(0, std::memory_order_relaxed);
}

void compressorUpdate(CompressorStage *s, const GDSPMasterParams &p) GDSP_NONBLOCKING {
    // Keep-current-on-missing: only the present keys.
    if (has(p, GDSP_MP_COMP_THRESHOLD)) { s->threshold = swiftFloat(p.v[GDSP_MP_COMP_THRESHOLD]); }
    if (has(p, GDSP_MP_COMP_RATIO)) { s->ratio = swiftMax(swiftFloat(p.v[GDSP_MP_COMP_RATIO]), 1.0f); }
    if (has(p, GDSP_MP_COMP_ATTACK)) { s->attackMs = swiftMax(swiftFloat(p.v[GDSP_MP_COMP_ATTACK]), 0.1f); }
    if (has(p, GDSP_MP_COMP_RELEASE)) { s->releaseMs = swiftFloat(p.v[GDSP_MP_COMP_RELEASE]); }
    if (has(p, GDSP_MP_COMP_MAKEUP)) {
        s->makeupDb = swiftMin(swiftMax(swiftFloat(p.v[GDSP_MP_COMP_MAKEUP]), 0.0f), 24.0f);
    }
    if (has(p, GDSP_MP_COMP_MIX)) {
        s->mix = swiftMin(swiftMax(swiftFloat(p.v[GDSP_MP_COMP_MIX]), 0.0f), 1.0f);
    }
}

void compressorProcess(CompressorStage *sp, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    CompressorStage &s = *sp;
    const float threshold = s.threshold;
    const float ratio = s.ratio;
    const float attackMs = s.attackMs;
    const float releaseMs = s.releaseMs;
    const float makeupDb = s.makeupDb;
    const float mix = s.mix;

    const float sr = float(s.sampleRate);
    const float attackCoeff = 1.0f - std::exp(-1.0f / (sr * attackMs / 1000.0f));

    const bool autoRelease = releaseMs < 1.0f;
    const float fastReleaseMs = 50;
    const float slowReleaseMs = 200.0f * ratio / 4.0f;
    const float slowAttackMs = attackMs * 30.0f;

    float releaseCoeff;
    float slowReleaseCoeff;
    float slowAttackCoeff;
    if (autoRelease) {
        releaseCoeff = 1.0f - std::exp(-1.0f / (sr * fastReleaseMs / 1000.0f));
        slowReleaseCoeff = 1.0f - std::exp(-1.0f / (sr * slowReleaseMs / 1000.0f));
        slowAttackCoeff = 1.0f - std::exp(-1.0f / (sr * slowAttackMs / 1000.0f));
    } else {
        releaseCoeff = 1.0f - std::exp(-1.0f / (sr * releaseMs / 1000.0f));
        slowReleaseCoeff = releaseCoeff;
        slowAttackCoeff = attackCoeff;  // unused in manual mode
    }

    const float makeupLinear = std::pow(10.0f, makeupDb / 20.0f);
    const float dryMix = 1.0f - mix;
    const float wetMix = mix;
    const bool parallel = mix < 0.999f;

    float envelope = s.envelope;
    float slowEnvelope = s.slowEnvelope;
    float peakGR = 0;
    for (int32_t i = 0; i < frameCount; ++i) {
        const float sidechain = swiftMax(std::fabs(left[i]), std::fabs(right[i]));

        const float coeff = sidechain > envelope ? attackCoeff : releaseCoeff;
        envelope += (sidechain - envelope) * coeff;

        float dbGain;
        if (autoRelease) {
            const float slowCoeff = sidechain > slowEnvelope ? slowAttackCoeff : slowReleaseCoeff;
            slowEnvelope += (sidechain - slowEnvelope) * slowCoeff;
            const float effectiveEnv = swiftMax(envelope, slowEnvelope);
            const float dbInput = 20.0f * std::log10(swiftMax(effectiveEnv, 1e-6f));
            const float dbOver = swiftMax(0.0f, dbInput - threshold);
            dbGain = dbOver * (1.0f - 1.0f / ratio);
        } else {
            const float dbInput = 20.0f * std::log10(swiftMax(envelope, 1e-6f));
            const float dbOver = swiftMax(0.0f, dbInput - threshold);
            dbGain = dbOver * (1.0f - 1.0f / ratio);
        }

        const float gain = std::pow(10.0f, -dbGain / 20.0f) * makeupLinear;
        if (parallel) {
            const float dl = left[i];
            const float dr = right[i];
            const float wl = (dl * gain) * wetMix;
            const float wr = (dr * gain) * wetMix;
            left[i] = dl * dryMix + wl;
            right[i] = dr * dryMix + wr;
        } else {
            left[i] *= gain;
            right[i] *= gain;
        }
        if (dbGain > peakGR) { peakGR = dbGain; }
    }
    s.envelope = envelope;
    s.slowEnvelope = slowEnvelope;
    s.gainReductionDb.store(peakGR, std::memory_order_relaxed);
}

void compressorProbe(const CompressorStage *s, GDSPMasterStageProbe *out) {
    out->gainReductionDb = s->gainReductionDb.load(std::memory_order_relaxed);
}

float compressorGainReduction(const CompressorStage *s) GDSP_NONBLOCKING {
    return s->gainReductionDb.load(std::memory_order_relaxed);
}

} // namespace gdsp::master
