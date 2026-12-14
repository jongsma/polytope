#include "Master.h"

using namespace gdsp;
using namespace gdsp::master;

// BusCompressor (DSP/BusCompressor.swift), line for line: a peak detector
// with a fast envelope and, at auto release (release below 1 ms), a slow
// envelope whose attack is 30x the fast one, the dB gain computer, the
// makeup and the NY parallel mix below 100% written as two roundings
// (ruling 10). Bit-identical to the Swift original when ported, pinned
// since by the `master-stage` fixtures (-ffp-contract=off). Since
// post-migration clean-up B the per-sample log10 and 10^x and the
// per-block exps are portable (PortableMath.h: portableLog10,
// portableExp10, portableExpWide): no libm left. The Swift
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

/// The stage's recursive state: the two envelopes. Shared by the reset and
/// the block-end flush, so the two cannot drift apart.
static inline void clearEnvelopes(CompressorStage &s) GDSP_NONBLOCKING {
    s.envelope = 0;
    s.slowEnvelope = 0;
}

void compressorReset(CompressorStage *s) GDSP_NONBLOCKING {
    clearEnvelopes(*s);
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
    const float attackCoeff = 1.0f - portableExpWide(-1.0f / (sr * attackMs / 1000.0f));

    const bool autoRelease = releaseMs < 1.0f;
    const float fastReleaseMs = 50;
    const float slowReleaseMs = 200.0f * ratio / 4.0f;
    const float slowAttackMs = attackMs * 30.0f;

    float releaseCoeff;
    float slowReleaseCoeff;
    float slowAttackCoeff;
    if (autoRelease) {
        releaseCoeff = 1.0f - portableExpWide(-1.0f / (sr * fastReleaseMs / 1000.0f));
        slowReleaseCoeff = 1.0f - portableExpWide(-1.0f / (sr * slowReleaseMs / 1000.0f));
        slowAttackCoeff = 1.0f - portableExpWide(-1.0f / (sr * slowAttackMs / 1000.0f));
    } else {
        releaseCoeff = 1.0f - portableExpWide(-1.0f / (sr * releaseMs / 1000.0f));
        slowReleaseCoeff = releaseCoeff;
        slowAttackCoeff = attackCoeff;  // unused in manual mode
    }

    const float makeupLinear = portableExp10(makeupDb / 20.0f);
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
            const float dbInput = 20.0f * portableLog10(swiftMax(effectiveEnv, 1e-6f));
            const float dbOver = swiftMax(0.0f, dbInput - threshold);
            dbGain = dbOver * (1.0f - 1.0f / ratio);
        } else {
            const float dbInput = 20.0f * portableLog10(swiftMax(envelope, 1e-6f));
            const float dbOver = swiftMax(0.0f, dbInput - threshold);
            dbGain = dbOver * (1.0f - 1.0f / ratio);
        }

        const float gain = portableExp10(-dbGain / 20.0f) * makeupLinear;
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

    // Block-end flush (Master.h). Recursive states: `envelope` and
    // `slowEnvelope` (the slow one only moves at auto release), both fed by
    // the one detector max(|L|, |R|), so they answer for both channels. A
    // NaN on the right alone never reaches them (Swift's max drops a NaN
    // second argument): nothing to flush. The stage has no other state.
    // The flush is compressorReset without its meter store
    // (clearEnvelopes), so the meter is stored once per block and
    // its last store is the block's peak gain reduction (never NaN: a NaN
    // loses every comparison), on a flushing block too. It can be +inf:
    // an infinite input makes the envelope, and so dbGain and peakGR,
    // infinite for that block, and the meter reads +inf until the next
    // block's store (as before the flush; the meter is UI only, the audio
    // of the following blocks is clean).
    if (!allFinite(s.envelope, s.slowEnvelope)) { clearEnvelopes(s); }
    s.gainReductionDb.store(peakGR, std::memory_order_relaxed);
}

void compressorProbe(const CompressorStage *s, GDSPMasterStageProbe *out) {
    out->gainReductionDb = s->gainReductionDb.load(std::memory_order_relaxed);
}

float compressorGainReduction(const CompressorStage *s) GDSP_NONBLOCKING {
    return s->gainReductionDb.load(std::memory_order_relaxed);
}

} // namespace gdsp::master
