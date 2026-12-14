#pragma once
#include <bit>
#include <cmath>
#include <cstdint>
#include "GroovyDSP.h"

// Debug-only probes (sub-block traces of the trigger envelopes): compiled
// in only with GDSP_ALLOC_COUNTER, the debug-build define (NDEBUG is not a
// reliable gate: Xcode's Release config does not define it).
#if defined(GDSP_ALLOC_COUNTER)
#define GDSP_DEBUG_PROBES 1
#endif

namespace gdsp {

/// SplitMix64 generator. The seed is hashed first (see the constructor),
/// so the stream does not match the Swift SplitMix64 and need not.
struct Rng {
    uint64_t state;
    /// The seed goes through the SplitMix64 finaliser first. Seeding with the
    /// raw value would make adjacent seeds shifted copies of one stream,
    /// because next() steps the state by the same golden-ratio constant.
    explicit Rng(uint64_t seed = 0) GDSP_NONBLOCKING : state(mix(seed + 0x9E3779B97F4A7C15ull)) {}
    static uint64_t mix(uint64_t z) GDSP_NONBLOCKING {
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return z ^ (z >> 31);
    }
    uint64_t next() GDSP_NONBLOCKING {
        state += 0x9E3779B97F4A7C15ull;
        uint64_t z = state;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return z ^ (z >> 31);
    }
    /// Uniform in [-1, 1].
    float bipolar() GDSP_NONBLOCKING {
        return float((next() >> 40) * (1.0 / double(1ull << 24))) * 2.0f - 1.0f;
    }
    /// Uniform in [0, 1): bipolar() without the * 2 - 1 (B5 ruling 4).
    float unit() GDSP_NONBLOCKING {
        return float((next() >> 40) * (1.0 / double(1ull << 24)));
    }
};

/// Range, knob curve and LFO-target flag of one continuous slot. A slot
/// with target = false is structural: read from the base params at
/// trigger only, never modulated (plan ruling 2). A target slot with
/// atTrigger = true is read only at trigger, so the voice takes it with the
/// track's LFO offset applied at that moment: it modulates per hit, not
/// within a hit (B2 ruling H; Waveguide wg_excite_time and wg_position).
/// The highest sample rate voice storage is sized for (A2). Voices derive
/// their line lengths and masks from the pool's own rate; above this rate
/// lengths are clamped to the storage, never overrun. Voice storage only:
/// the FX units have their own cap, kMaxFXSampleRate.
inline constexpr int kMaxSampleRate = 96000;
/// The highest sample rate an FX unit runs at (clampRate): the track FX,
/// the delays, the reverbs and the master units. Every unit sizes its
/// storage at create for its own (clamped) rate, so only a unit created
/// at a high rate pays for it.
inline constexpr int kMaxFXSampleRate = 192000;

struct SlotInfo {
    const char *key; float lo; float hi; float curve; bool target = true; bool atTrigger = false;
};

/// Swift's Float.pi, which is rounded toward zero (0x40490FDA). Ports use
/// it wherever the Swift engine writes Float.pi (plan ruling 4).
inline constexpr float kSwiftPi = std::bit_cast<float>(0x40490FDAu);

/// Independent noise stream k of a voice seed. Stream 0 equals Rng(seed).
inline Rng streamRng(uint32_t seed, int k) GDSP_NONBLOCKING {
    return Rng(uint64_t(seed) ^ (uint64_t(k) * 0x9E3779B97F4A7C15ull));
}

/// Paul Kellet pink filter with the Swift pinkNoise coefficients and
/// summation order. Unnormalised: callers divide by pinkPeak.
struct Pink {
    float b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0;
    float next(float white) GDSP_NONBLOCKING {
        b0 = 0.99886f * b0 + white * 0.0555179f;
        b1 = 0.99332f * b1 + white * 0.0750759f;
        b2 = 0.96900f * b2 + white * 0.1538520f;
        b3 = 0.86650f * b3 + white * 0.3104856f;
        b4 = 0.55000f * b4 + white * 0.5329522f;
        b5 = -0.7616f * b5 - white * 0.0168980f;
        float out = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362f;
        b6 = white * 0.115926f;
        return out;
    }
};

/// The divisor Swift's normalize() applies to `count` pink samples of
/// stream k: the peak magnitude, or 1 when it is <= 0.0001.
inline float pinkPeak(uint32_t seed, int k, int count) GDSP_NONBLOCKING {
    Rng r = streamRng(seed, k);
    Pink p;
    float peak = 0;
    for (int i = 0; i < count; ++i) { peak = std::fmax(peak, std::fabs(p.next(r.bipolar()))); }
    return peak > 0.0001f ? peak : 1.0f;
}

/// exp(-t / decay) as a double recurrence. Unmodulated it matches Swift's
/// expDecayEnvelope within float rounding; set() between samples changes
/// the rate without a jump in level.
struct DecayEnv {
    double value = 1, mul = 1;
    void set(float decay, float sr) GDSP_NONBLOCKING {
        float rate = -1.0f / (sr * std::fmax(decay, 0.0001f));
        mul = std::exp(double(rate));
    }
    float next() GDSP_NONBLOCKING { float v = float(value); value *= mul; return v; }
};

/// Velocity curve, applied once per hit: decibel-linear over 24 dB on the
/// 1..127 scale. Full velocity (v >= 1) is exactly 1.0f, so full-velocity
/// sessions render bit-identically; 64 is -12 dB, 1 is -24 dB, v <= 0 is
/// silent. Float math; -ffp-contract=off keeps it unfused.
inline float velocityGain(float v) GDSP_NONBLOCKING {
    if (v >= 1.0f) { return 1.0f; }
    if (!(v > 0.0f)) { return 0.0f; }
    float n = std::fmax(v * 127.0f, 1.0f);
    float db = -24.0f * (127.0f - n) / 126.0f;
    return std::pow(10.0f, db / 20.0f);
}

/// Swift's expDecayEnvelope value at sample i, verbatim (constant decays).
inline float expEnvAt(int i, float decay, float sr) GDSP_NONBLOCKING {
    float rate = -1.0f / (sr * std::fmax(decay, 0.0001f));
    return std::exp(float(i) * rate);
}

/// Per-sample linear ramp of every slot from last block's live value to
/// this block's (B1's ramp; tick() first, then read cur). Unmodulated, step
/// is exactly 0, so cur stays bit-equal to the base value.
struct Smoother {
    float prev[GDSP_SYNTH_SLOTS] = {};
    float step[GDSP_SYNTH_SLOTS] = {};
    float cur[GDSP_SYNTH_SLOTS] = {};
    int count = 0;
    bool has = false;
    bool enabled = true;
    void begin(const float *live, int n, int frames) GDSP_NONBLOCKING {
        count = n;
        if (!has || !enabled) { for (int s = 0; s < n; ++s) { prev[s] = live[s]; } has = true; }
        float inv = frames > 0 ? 1.0f / float(frames) : 0.0f;
        for (int s = 0; s < n; ++s) { step[s] = (live[s] - prev[s]) * inv; cur[s] = prev[s]; }
    }
    void tick() GDSP_NONBLOCKING { for (int s = 0; s < count; ++s) { cur[s] += step[s]; } }
    void end(const float *live) GDSP_NONBLOCKING { for (int s = 0; s < count; ++s) { prev[s] = live[s]; } }
};

/// Rulings E/F/G: a latched linear fade into a structural cut at n
/// (stage-local samples), shared by DualOscNoise (body cut),
/// MetallicPartials (hit length n) and LayeredTransient (tone and air cuts). latch() is called once, when the stage's live decay first
/// leaves its trigger value; the stage then fades to 0 over the last kSpan
/// samples before n, or from 1 over the samples left when the latch sets
/// inside that window. Unlatched, gain() is never applied, so unmodulated
/// hits stay bit-identical to the Swift render.
struct CutFade {
    static constexpr int kSpan = 64;
    bool on = false;
    int start = 0, span = 1;
    void latch(int jNow, int n) GDSP_NONBLOCKING {
        on = true;
        int s = n - (n < kSpan ? n : kSpan);
        start = jNow > s ? jNow : s;
        span = n - start < 1 ? 1 : n - start;
    }
    float gain(int j, int n) const GDSP_NONBLOCKING { return float(n - j) / float(span); }
    /// x faded at stage sample j; x unchanged (bit-exact) while unlatched or
    /// before the fade window.
    float apply(float x, int j, int n) const GDSP_NONBLOCKING {
        return (on && j >= start) ? x * gain(j, n) : x;
    }
};

/// Everything a voice needs at trigger.
struct VoiceInit {
    const float *cont = nullptr;     // sanitised base params, slot order
    const int32_t *disc = nullptr;   // discrete params
    const float *aux = nullptr;      // GDSP_AUX_SLOTS from prepare
    float noteHz = 0, gain = 1, sr = 44100;
    uint32_t seed = 0x5EED;
    int32_t hitLength = 22050;       // samples: sr/2 percussion, sr tonal
    bool smooth = true;              // false only for the click-test mutant
};

/// Per-sample port of Swift asymmetricSaturation(drive:, asymmetry:).
inline float saturateAsym(float s, float drive, float asym) GDSP_NONBLOCKING {
    float d = std::fmax(drive, 0.01f);
    float hardness = std::fmin(std::fmax((d - 1.5f) / 3.0f, 0.0f), 0.7f);
    float x = s >= 0 ? s * d * (1 + asym) : s * d * (1 - asym);
    float soft = std::tanh(x);
    float hard = std::fmax(-1.0f, std::fmin(1.0f, x));
    float y = soft * (1.0f - hardness) + hard * hardness;
    float denom = std::tanh(d) * (1.0f - hardness) + std::fmin(d, 1.0f) * hardness + 0.0001f;
    return y / denom;
}

/// Per-sample port of Swift waveFold(_:drive:).
inline float waveFold(float s, float drive) GDSP_NONBLOCKING {
    float v = s * drive;
    v = v < -2.0f ? -2.0f : (v > 2.0f ? 2.0f : v);
    if (std::fabs(v) > 1.0f) { v = v > 0 ? 2.0f - v : -2.0f - v; }
    return v;
}

/// Direct-form-I biquad with the coefficient formulas of the Swift
/// BiquadFilter. Coefficient updates keep state (no clicks on sweeps).
/// Uses float(M_PI), not kSwiftPi: with kSwiftPi the B1 Waveguide sine-burst
/// fidelity measured slightly worse (B2 Task 1, plan step 11).
struct Biquad {
    float b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    float x1 = 0, x2 = 0, y1 = 0, y2 = 0;

    void reset() GDSP_NONBLOCKING { x1 = x2 = y1 = y2 = 0; }

    void setHighpass(float cutoff, float sr, float q = 0.707f) GDSP_NONBLOCKING {
        float w0 = 2.0f * float(M_PI) * std::fmin(cutoff, sr * 0.49f) / sr;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = ((1.0f + cosw0) / 2.0f) / a0;
        b1 = (-(1.0f + cosw0)) / a0;
        b2 = ((1.0f + cosw0) / 2.0f) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    void setLowpass(float cutoff, float sr, float q = 0.707f) GDSP_NONBLOCKING {
        float w0 = 2.0f * float(M_PI) * std::fmin(cutoff, sr * 0.49f) / sr;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = ((1.0f - cosw0) / 2.0f) / a0;
        b1 = (1.0f - cosw0) / a0;
        b2 = ((1.0f - cosw0) / 2.0f) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    void setBandpass(float center, float bandwidth, float sr) GDSP_NONBLOCKING {
        float w0 = 2.0f * float(M_PI) * std::fmin(center, sr * 0.49f) / sr;
        float bw = std::fmax(bandwidth, 0.1f);
        float q = center / bw;
        float alpha = std::sin(w0) / (2.0f * std::fmax(q, 0.1f));
        float a0 = 1.0f + alpha;
        b0 = alpha / a0;
        b1 = 0;
        b2 = -alpha / a0;
        a1 = (-2.0f * std::cos(w0)) / a0;
        a2 = (1.0f - alpha) / a0;
    }

    float process(float x0) GDSP_NONBLOCKING {
        float y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x0;
        y2 = y1; y1 = y0;
        return y0;
    }
};

/// The output high-pass. Coefficients are Swift BiquadFilter.highpass
/// verbatim (float, Swift's Float.pi); state and arithmetic are double, an
/// accepted exception to plan ruling 4 (B2 ruling C). Swift references use
/// the same double-state form (`highpassDouble` in DSPFilters.swift).
///
/// Why: at hp_freq 10 Hz the poles sit within ~1e-3 of z = 1, so a float
/// direct-form recursion amplifies its own rounding noise, and which noise
/// it makes depends on the exact input bits. Measured at 44.1 kHz with
/// defaults and hp_freq 10 (B2 Task 4), when Swift still used the float
/// BiquadFilter:
///   - The Swift float HP vs a double HP of the same input: -62.7 dB, and
///     -59.5 dB once the sweep ramp became scalar. This is the float
///     reference's own noise floor, and it moves with the input bits.
///   - A float mirror fed the C++ pre-HP signal (-95 dB, later -123 dB,
///     from Swift's): -56.4 dB, later -58.1 dB, from the reference. The two
///     float filters make independent noise draws, and the errors add.
///   - A double C++ filter against the float reference: -62.7 dB, later
///     -59.5 dB. Only the reference's draw remains.
/// With double on both sides there is no draw left: hp_freq min measures
/// below -100 dB.
struct HighpassD {
    double b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    void reset() GDSP_NONBLOCKING { x1 = x2 = y1 = y2 = 0; }
    void set(float cutoff, float sr) GDSP_NONBLOCKING {
        float w0 = 2.0f * kSwiftPi * std::fmin(cutoff, sr * 0.49f) / sr;
        float alpha = std::sin(w0) / (2.0f * 0.707f);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha;
        b0 = ((1.0f + cosw0) / 2.0f) / a0;
        b1 = (-(1.0f + cosw0)) / a0;
        b2 = ((1.0f + cosw0) / 2.0f) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha) / a0;
    }
    float process(float in) GDSP_NONBLOCKING {
        double x0 = in;
        double y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x0;
        y2 = y1; y1 = y0;
        return float(y0);
    }
};

/// tanh(x) / x, the gain a tanh applies at x (1 at 0). Used to linearise
/// a saturator around the previous sample's operating point
/// (fixed-pivot method, research 2.8).
inline double tanhXdX(double x) GDSP_NONBLOCKING {
    if (std::fabs(x) < 1e-4) { return 1.0 - x * x / 3.0; }
    return std::tanh(x) / x;
}

/// 2x polyphase IIR halfband (two chains of four first-order allpasses at
/// the base rate). Minimum-phase, so it can wrap a whole nonlinear filter
/// without a long delay. `up` turns one base-rate sample into two; `down`
/// turns two back into one.
///
/// Coefficients: an elliptic polyphase halfband with 8 coefficients and
/// transition 0.06, from the hiir (Laurent de Soras) PolyphaseIir2Designer
/// formulas (compute_transition_param + compute_coef, order 2 * 8 + 1).
/// The designer's coefficients in index order 0..7 alternate between the
/// chains: even indices form kA (undelayed), odd indices form kB (behind
/// z^-1). Analytic response at 88.2 kHz: within 0.0001 dB of 0 dB to
/// 20 kHz, -3.01 dB at 22.05 kHz, -62.9 dB at 24 kHz, about -113 dB at
/// 28 and 33 kHz, -119 dB at 40 kHz.
struct Halfband2x {
    static constexpr int kOrder = 4;
    static constexpr float kA[kOrder] = {0.03215564541801152f, 0.24915790807065274f, 0.5404473758837136f, 0.8074738479396524f};
    static constexpr float kB[kOrder] = {0.12131531895144629f, 0.3944572085190313f, 0.6783496547449193f, 0.9340219588361501f};

    struct Chain {
        float x1[kOrder] = {}, y1[kOrder] = {};
        float process(float x, const float *a) GDSP_NONBLOCKING {
            for (int i = 0; i < kOrder; ++i) {
                const float y = a[i] * (x - y1[i]) + x1[i];
                x1[i] = x;
                y1[i] = y;
                x = y;
            }
            return x;
        }
        void reset() GDSP_NONBLOCKING {
            for (int i = 0; i < kOrder; ++i) { x1[i] = 0; y1[i] = 0; }
        }
    };

    Chain upA, upB, downA, downB;
    float downPrevOdd = 0;

    /// H(z) = (A(z^2) + z^-1 B(z^2)) / 2 on a zero-stuffed input, times 2.
    void up(float x, float &even, float &odd) GDSP_NONBLOCKING {
        even = upA.process(x, kA);
        odd = upB.process(x, kB);
    }
    /// The same H(z), keeping every other output.
    float down(float even, float odd) GDSP_NONBLOCKING {
        const float y = 0.5f * (downA.process(even, kA) + downB.process(downPrevOdd, kB));
        downPrevOdd = odd;
        return y;
    }
    void reset() GDSP_NONBLOCKING {
        upA.reset(); upB.reset(); downA.reset(); downB.reset();
        downPrevOdd = 0;
    }
};

/// Per-sample port of the Swift asymmetricSaturation(drive:, asymmetry: 0).
inline float saturate(float s, float drive) GDSP_NONBLOCKING {
    float d = std::fmax(drive, 0.01f);
    float hardness = std::fmin(std::fmax((d - 1.5f) / 3.0f, 0.0f), 0.7f);
    float x = s * d;
    float soft = std::tanh(x);
    float hard = std::fmax(-1.0f, std::fmin(1.0f, x));
    float y = soft * (1.0f - hardness) + hard * hardness;
    float denom = std::tanh(d) * (1.0f - hardness) + std::fmin(d, 1.0f) * hardness + 0.0001f;
    return y / denom;
}

/// Knob-space modulation, same math as Swift ParamCurve + ModTarget.modulated.
inline float modulated(float base, double offset, float lo, float hi, float curve) GDSP_NONBLOCKING {
    if (offset == 0.0) { return base; }
    double span = double(hi) - double(lo);
    if (!(span > 0)) { return base; }
    double lin = (double(base) - lo) / span;
    lin = lin < 0 ? 0 : (lin > 1 ? 1 : lin);
    double n = curve == 1.0f ? lin : std::pow(lin, 1.0 / curve);
    n += offset;
    n = n < 0 ? 0 : (n > 1 ? 1 : n);
    double shaped = curve == 1.0f ? n : std::pow(n, double(curve));
    return float(lo + shaped * span);
}

/// Discrete param clamped to [lo, hi] at trigger (B4 ruling 4), like
/// Swift's max(lo, min(hi, Int(...))).
inline int clampDisc(int32_t v, int lo, int hi) GDSP_NONBLOCKING {
    return v < lo ? lo : (v > hi ? hi : int(v));
}

/// Swift's scalar envelope exp(Float(i) * rate) (expDecayEnvelopeScalar),
/// verbatim while the live decay equals its trigger value, so FM feedback
/// loops stay bit-exact (B4 ruling 2). set() runs at each coefficient
/// update; the first time the live decay differs it latches a DecayEnv
/// started at the current level, so the rate changes and the level does
/// not jump. Call next(i) once per sample.
struct ExactDecay {
    float decay0 = 1, rate0 = 0;
    bool latched = false;
    DecayEnv env;
    void trigger(float decay, float sr) GDSP_NONBLOCKING {
        decay0 = decay;
        rate0 = -1.0f / (sr * std::fmax(decay, 0.0001f));
        latched = false;
        env = DecayEnv{};
    }
    void set(int i, float decay, float sr) GDSP_NONBLOCKING {
        if (!latched && decay != decay0) {
            latched = true;
            env.value = double(std::exp(float(i) * rate0));
        }
        if (latched) { env.set(decay, sr); }
    }
    float next(int i) GDSP_NONBLOCKING { return latched ? env.next() : std::exp(float(i) * rate0); }
};

/// The FM2Op / FM4Op / PhaseDist output stage (A4): the double-state
/// high-pass with its last cutoff, then saturation with the voice's fixed
/// calibration gain and output scale (or the pre-saturation signal for
/// calibration), then the block peak. The same float ops in the same order
/// as the voices had inline, so it is bit-identical.
struct OutputStage {
    HighpassD hp;
    float lastHp = -1;
    void reset() GDSP_NONBLOCKING { hp.reset(); lastHp = -1; }
    /// Recomputes the high-pass only when the cutoff changed.
    void setHp(float hz, float sr) GDSP_NONBLOCKING {
        if (hz != lastHp) { hp.set(hz, sr); lastHp = hz; }
    }
    float process(float sig, float gain, float drive, float scale, bool preSat, float &peak) GDSP_NONBLOCKING {
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, drive) * scale;
        peak = std::fmax(peak, std::fabs(y));
        return y;
    }
};

/// Swift's scalar attack ramp min(max(Float(i) * step, 0), 1) with
/// step = 1 / (sr * attack) (attackRampScalar; B4 ruling 3). While the
/// step is constant the double accumulator holds i * step exactly, so
/// float(acc) is Swift's correctly rounded product. A live step changes
/// the slope without a jump; once at 1 the ramp stays there (no re-attack).
struct AttackRamp {
    double acc = 0;
    bool done = false;
    float next(float attack, float sr) GDSP_NONBLOCKING {
        if (done) { return 1.0f; }
        float v = float(acc);
        if (v >= 1.0f) { done = true; return 1.0f; }
        acc += double(1.0f / (sr * std::fmax(attack, 0.0001f)));
        return v;
    }
};

/// Target small-signal prominence (dB) of a native RES law at RES `q`
/// (0.5...15): the gain at FREQ minus the passband at FREQ / 10, linear in
/// RES between the anchors at RES 0.5, 5, 10 and 15 (research 3.5's table;
/// the RES 0.5 anchor is the engine's prominence at its RES 0.5 k). Each engine's
/// k is the closed-form inverse of its prominence; above RES 15 k runs
/// linearly to the oscillation point at RES 16.5, then the quadratic top.
inline double resLawProminenceDb(double q, double p05, double p5, double p10, double p15) GDSP_NONBLOCKING {
    if (q <= 5.0) { return p05 + (p5 - p05) * (q - 0.5) / 4.5; }
    if (q <= 10.0) { return p5 + (p10 - p5) * (q - 5.0) / 5.0; }
    return p10 + (p15 - p10) * (q - 10.0) / 5.0;
}

/// Swift's min / max: `y < x ? y : x` and `y >= x ? y : x` (they differ
/// from std::min / std::max and fmin / fmax for NaN and for 0 against -0).
inline double swiftMin(double x, double y) GDSP_NONBLOCKING { return y < x ? y : x; }
inline double swiftMax(double x, double y) GDSP_NONBLOCKING { return y >= x ? y : x; }
inline float swiftMin(float x, float y) GDSP_NONBLOCKING { return y < x ? y : x; }
inline float swiftMax(float x, float y) GDSP_NONBLOCKING { return y >= x ? y : x; }

/// Swift `Int(x)` (truncation toward zero) for a value Swift converts
/// without trapping; NaN gives 0 and out-of-range values saturate, where
/// Swift traps (FX to C++ item 2: hostile params stay defined).
inline int64_t swiftInt(double x) GDSP_NONBLOCKING {
    if (!(x == x)) { return 0; }
    if (x >= 9223372036854775807.0) { return INT64_MAX; }
    if (x <= -9223372036854775808.0) { return INT64_MIN; }
    return int64_t(x);
}
inline int64_t swiftInt(float x) GDSP_NONBLOCKING { return swiftInt(double(x)); }

/// The FX units' sample-rate rule (gdsp_fx_create for the track FX,
/// gdsp_delay_create, gdsp_delay_bank_create, gdsp_reverb_create, the
/// master unit): <= 0 is 44100, above kMaxFXSampleRate (192 kHz) clamps.
inline int32_t clampRate(int32_t sampleRate) {
    if (sampleRate <= 0) { return 44100; }
    return sampleRate < kMaxFXSampleRate ? sampleRate : kMaxFXSampleRate;
}

/// max |x| over `n` samples into `acc` (plan ruling 16): four independent
/// accumulators, which the caller combines at the end (max does not depend
/// on order, so this is exact). A NaN never wins a comparison, so it is
/// ignored. Shared by pass 3's track peaks and pass 4's master peaks.
inline void peakInto(const float *x, int32_t n, float acc[4]) GDSP_NONBLOCKING {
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
}

} // namespace gdsp
