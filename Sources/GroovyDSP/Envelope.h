#pragma once
#include <atomic>
#include <bit>
#include <cmath>
#include <cstdint>
#include "GroovyDSP.h"
#include "PortableMath.h"

// Trigger envelopes (modulation slice G): four ADSR + GATE envelopes,
// started by the GDSP_EVENT_ENV events of their trigger track, filled into
// one per-sample level buffer each per block. See the trigger envelopes
// plan, rulings 5-13.

namespace gdsp {

/// Samples for `ms` at `sr`: Int((ms * sr / 1000).rounded()), at least 0.
inline int32_t envSamples(float ms, float sr) GDSP_NONBLOCKING {
    double n = double(ms) * double(sr) / 1000.0;
    if (!(n > 0)) { return 0; }
    if (n > 1.0e9) { n = 1.0e9; }
    return int32_t(std::round(n));
}

/// log(0.001) as Darwin libm gives it, the decay / release factors' -60 dB
/// (portable libm follow-up, ruling 5: the literal is the authority;
/// PortableLiteralTests pins it to libm and the portable log).
// portable-literal: envLog0001
inline constexpr double kLog0001 = std::bit_cast<double>(0xC01BA18A998FFFA0ull);
// Documents the argument only (0.001's bits); the literal is pinned by
// PortableLiteralTests, not by this assert.
static_assert(std::bit_cast<uint64_t>(0.001) == 0x3F50624DD2F1A9FCull);

/// One envelope's stage machine (ruling 5). Every value it uses is latched
/// at the trigger (plan review 1), and each stage counts its samples down
/// and snaps to its end value, so a running envelope always ends.
struct EnvState {
    enum Stage : int32_t { Idle = 0, Attack, Decay, Sustain, Release };
    int32_t stage = Idle;
    float level = 0;         // the level of the last rendered sample
    // Latched at the trigger.
    float from = 0;          // L0: the level before the trigger sample
    float peak = 0;          // P = velocity
    float target = 0;        // S * P
    double curve = 0;
    double kd = 0, kr = 0;   // per-sample decay / release factors
    int32_t na = 0, nd = 1, nr = 1;
    int32_t gate = 1;        // GATE x step length, from the trigger sample
    // Counters.
    int32_t k = 0;           // attack sample index
    int32_t left = 0;        // samples left in decay / release
    int32_t since = 0;       // samples since the trigger sample

    void reset() GDSP_NONBLOCKING { *this = EnvState(); }

    /// Start (or restart) at the next rendered sample. `stepSamples` is
    /// the step length at the hit.
    void trigger(const GDSPEnvConfig &c, float velocity, int32_t stepSamples, float sr) GDSP_NONBLOCKING {
        float p = velocity != velocity ? 0.0f : velocity;
        peak = p < 0 ? 0 : (p > 1 ? 1 : p);
        float s = c.sustain != c.sustain ? 0.0f : c.sustain;
        s = s < 0 ? 0 : (s > 1 ? 1 : s);
        target = s * peak;
        double cv = c.curve != c.curve ? 0.0 : double(c.curve);
        curve = cv < -1 ? -1 : (cv > 1 ? 1 : cv);
        na = envSamples(c.attackMs, sr);
        nd = envSamples(c.decayMs, sr);
        nr = envSamples(c.releaseMs, sr);
        if (nd < 1) { nd = 1; }
        if (nr < 1) { nr = 1; }
        kd = portableExpD(kLog0001 / double(nd));
        kr = portableExpD(kLog0001 / double(nr));
        int32_t steps = c.gateSteps < 1 ? 1 : (c.gateSteps > 16 ? 16 : c.gateSteps);
        int64_t g = int64_t(steps) * int64_t(stepSamples < 1 ? 1 : stepSamples);
        gate = g > 2000000000 ? 2000000000 : int32_t(g);
        from = level;
        stage = Attack;
        k = 0;
        since = 0;
    }

    /// The level of the next sample.
    float next() GDSP_NONBLOCKING {
        if (stage == Idle) { level = 0; return 0; }
        if (stage != Release && since >= gate) {
            stage = Release;
            left = nr;
        }
        // Release never reads `since`; stopping it there keeps a long
        // release from overflowing it past a gate near the 2e9 clamp.
        if (stage != Release) { ++since; }
        switch (stage) {
        case Attack:
            if (k >= na) {
                level = peak;
                stage = Decay;
                left = nd;
            } else {
                double t = double(k) / double(na);
                double shape = t + curve * t * (1.0 - t);
                level = float(double(from) + (double(peak) - double(from)) * shape);
            }
            ++k;
            break;
        case Decay:
            if (--left <= 0) {
                level = target;
                stage = Sustain;
            } else {
                level = float(double(target) + (double(level) - double(target)) * kd);
            }
            break;
        case Sustain:
            level = target;
            break;
        case Release:
            // Nr samples from o + G, the last snapped to 0 (as decay's Nd).
            if (--left <= 0) {
                level = 0;
                stage = Idle;
            } else {
                level = float(double(level) * kr);
            }
            break;
        default:
            level = 0;
            stage = Idle;
            break;
        }
        return level;
    }
};

/// One FX knob law (range and ParamCurve curve; 0 = exponential).
struct KnobLaw { float lo, hi, curve; };

/// The four track-filter targets' knob laws, in the order FREQ, RES,
/// DRIVE, BASS (ModTarget.knob(); pinned by a Swift test).
inline constexpr KnobLaw kFilterLaws[4] = {
    {20.0f, 20000.0f, 0.0f}, {0.5f, 20.0f, 1.0f}, {0.0f, 1.0f, 1.0f}, {0.0f, 1.0f, 1.0f},
};
inline constexpr int32_t kFilterTargets[4] = {
    GDSP_MODTARGET_FILTER_FREQ, GDSP_MODTARGET_FILTER_RES,
    GDSP_MODTARGET_FILTER_DRIVE, GDSP_MODTARGET_FILTER_BASS,
};

/// 0...3 for an FX ModTarget index on a filter target, else -1.
inline int filterTargetOf(int32_t fxIndex) GDSP_NONBLOCKING {
    for (int t = 0; t < 4; ++t) { if (kFilterTargets[t] == fxIndex) { return t; } }
    return -1;
}

/// Knob position (clamped to 0...1) -> value: ParamCurve.denormalise with
/// the portable pow (as TrackFX.cpp's `denormalise`).
inline double knobValue(double norm, double lo, double hi, double curve) GDSP_NONBLOCKING {
    double n = norm != norm ? 0.0 : (norm < 0 ? 0.0 : (norm > 1 ? 1.0 : norm));
    if (curve == 0.0 && lo > 0) { return lo * portablePowD(hi / lo, n); }
    double shaped = curve == 1.0 ? n : portablePowD(n, curve);
    return lo + shaped * (hi - lo);
}

/// The envelope bank of one GDSPHandle.
struct EnvBank {
    // Seqlock-published configs (gdsp_publish_envelopes).
    std::atomic<uint32_t> seq{0};
    GDSPEnvConfig pending[GDSP_ENVELOPES];
    GDSPEnvConfig staging[GDSP_ENVELOPES];
    GDSPEnvConfig cur[GDSP_ENVELOPES];
    uint32_t lastSeq = 0;

    EnvState state[GDSP_ENVELOPES];
    float levels[GDSP_ENVELOPES][GDSP_MAX_FRAMES];
    float blockPeak[GDSP_ENVELOPES] = {};
    float heldPeak[GDSP_ENVELOPES] = {};
    int32_t holdLeft[GDSP_ENVELOPES] = {};
    int32_t frames = 0;
    // The block's trigger offsets (all envelopes), sorted, unique.
    int32_t cuts[GDSP_MAX_EVENTS];
    int32_t cutCount = 0;

    // Routes of envelopes that are non-zero in this block (ruling 6),
    // rebuilt by process(): SYNTH routes and filter routes.
    struct Live { int32_t env, track, engine, slot; float amount; };
    Live synth[GDSP_ENVELOPES * GDSP_ENV_ROUTES];
    int32_t synthCount = 0;
    Live filter[GDSP_ENVELOPES * GDSP_ENV_ROUTES];   // slot: 0...3 (FREQ RES DRIVE BASS)
    int32_t filterCount = 0;

    EnvBank();

    /// Idle every envelope (gdsp_reset). Configs are kept.
    void reset() GDSP_NONBLOCKING;
    void publish(const GDSPEnvConfig *configs);
    void process(const GDSPEvent *events, int32_t eventCount, int32_t frames, float sr) GDSP_NONBLOCKING;

    const float *level(int e) const GDSP_NONBLOCKING {
        return e >= 0 && e < GDSP_ENVELOPES ? levels[e] : nullptr;
    }
    /// A non-zero envelope routes to a Sound slot of `engine` on `track`.
    bool routesVoice(int track, int engine) const GDSP_NONBLOCKING {
        for (int i = 0; i < synthCount; ++i) {
            if (synth[i].track == track && synth[i].engine == engine) { return true; }
        }
        return false;
    }
    /// A non-zero envelope routes to one of the track's filter targets.
    bool routesFilter(int track) const GDSP_NONBLOCKING {
        for (int i = 0; i < filterCount; ++i) {
            if (filter[i].track == track) { return true; }
        }
        return false;
    }
    /// Sum of amount x level at `sample` of every route to that slot.
    double synthOffset(int track, int engine, int slot, int sample) const GDSP_NONBLOCKING {
        double off = 0;
        for (int i = 0; i < synthCount; ++i) {
            const Live &r = synth[i];
            if (r.track == track && r.engine == engine && r.slot == slot) {
                off += double(r.amount) * double(levels[r.env][sample]);
            }
        }
        return off;
    }
    /// Sum of amount x level at `sample` of every route to filter target
    /// `target` (0...3: FREQ RES DRIVE BASS) of `track`.
    double filterOffset(int track, int target, int sample) const GDSP_NONBLOCKING {
        double off = 0;
        for (int i = 0; i < filterCount; ++i) {
            const Live &r = filter[i];
            if (r.track == track && r.slot == target) {
                off += double(r.amount) * double(levels[r.env][sample]);
            }
        }
        return off;
    }
    /// End of the sub-block starting at `a` (ruling 7): at most
    /// GDSP_ENV_SUBBLOCK samples, cut at the next trigger offset after `a`.
    int nextCut(int a, int end) const GDSP_NONBLOCKING {
        int b = a + GDSP_ENV_SUBBLOCK;
        if (b > end) { b = end; }
        for (int i = 0; i < cutCount; ++i) {
            if (cuts[i] > a) {
                if (cuts[i] < b) { b = cuts[i]; }
                break;
            }
        }
        return b;
    }

private:
    void addCut(int32_t at) GDSP_NONBLOCKING;
};

} // namespace gdsp
