#pragma once
#include "DSPCore.h"

namespace gdsp {

/// One SCREAM sample: the nodes `screamSelect` mixes into the types.
/// CLIP: u = the loop input (after BASS), y1 = the second stage's input,
/// y2 = the output (low-pass); y3, y4 unused. DIODE: u = the first
/// stage's drive after the loop saturator, y1...y4 = the four stages.
struct ScreamOut { double u, y1, y2, y3, y4; };

/// CLIP voicing (MS-20 style): a Korg35 Sallen-Key low-pass (research 2.3,
/// Za20 5.8, Pi-AN5), one channel at the oversampled rate. Two TPT
/// one-pole low-passes in series; the output, amplified by k in the
/// feedback amplifier, passes an asymmetric diode clipper and a one-pole
/// high-pass back into the second stage's input. Unit-cutoff prototype:
///   y = P (P x + Hh clip(k y) - beta k y),  P = 1 / (1 + s), Hh = s / (1 + s)
/// so D(s) = s^2 + c1 s + w0^2 with c1 = 2 - (1 - beta) k, w0^2 = 1 + beta k.
/// The high-pass carries the resonance (k at s = j); the unclipped
/// `beta k y` path is DC negative feedback: it thins the passband like a
/// ladder's (1 / w0^2 at DC), which BASS restores with the ladder's loop-
/// input boost x (1 + BASS beta k). The resonance sits at w0, so callers
/// pass g / w0 (`clipG`). The clipper bounds the loop and only changes the
/// damping term, not w0: the scream stays in tune while it clips.
///
/// Solver: fixed-pivot linearisation (the clipper's f(v) / v gain held for
/// the solve) with one corrector pass, like the ladder. Double state.
struct ClipState {
    /// DC negative feedback share: BASS 0 thins the passband by 1 / (1 + beta k)
    /// (-4.2 dB at DC at RES 10), milder than the ladder's -13 dB.
    static constexpr double kBeta = 0.25;
    /// Diode clipper knees of the feedback amplifier's output, positive and
    /// negative half (research C2: C1's hotter knees). Unequal knees
    /// (1.5 : 1) clip the resonance unevenly, which gives the scream its
    /// second harmonic. The knees scale up above the oscillation point
    /// (`clipKneeScale`), which sets the scream level, and open with FREQ
    /// near Nyquist (Scream.cpp, `kClipKneeG`).
    static constexpr double kHeadPos = 1.25;
    static constexpr double kHeadNeg = 1.9;
    /// Forward-path saturator knees (research C2, the early Korg35's diode
    /// pair in the main gain element: "over-drive/distort in all modes"):
    /// a tanh-like rational curve (`softXdX`) on the Sallen-Key's input
    /// after DRIVE and before the BASS boost, a different knee per half,
    /// outside the loop (slope 1 at 0, at most 1 everywhere), so the whole
    /// signal distorts with even and odd harmonics (passband THD 5.4 %,
    /// H2 -32 dB at 0 dBFS) and the poles do not move.
    static constexpr double kFwdPos = 1.5;
    static constexpr double kFwdNeg = 2.5;
    /// The forward saturator: the input the Sallen-Key sees for drive output x.
    static double forward(double x) GDSP_NONBLOCKING;

    double s1 = 0, s2 = 0, sh = 0;  // LP1, LP2 and the feedback high-pass's integrator
    double sig = 1;                 // clip(v) / v of the feedback amplifier: the pivot gain
    double yLast = 0, vLast = 0;    // last output and second-stage input: the seed read-out

    ScreamOut tick(double x, double g, double k, double bass) GDSP_NONBLOCKING;
    void reset() GDSP_NONBLOCKING { s1 = 0; s2 = 0; sh = 0; sig = 1; yLast = 0; vLast = 0; }
    /// Primes the state from a resonance (lp, bp) at feedback k (see
    /// `FilterChannel::seedTap`): the self-oscillating solution with no
    /// input, y = lp and s y = w0 bp at the resonance s = j w0 (bp leads lp
    /// by a quarter period at equal size). The feedback high-pass's
    /// integrator holds LP(z) = z / (1 + s) of the clipped feedback z, whose
    /// gain is k below the oscillation point and the sustaining 2 + beta k
    /// above it (c1 = 0); LP1 (outside the loop) starts cleared.
    void seed(double lp, double bp, double k) GDSP_NONBLOCKING;
    /// The (lp, bp) of the resonance this state holds, at feedback k.
    void readSeed(double &lp, double &bp, double k) const GDSP_NONBLOCKING;
    bool finite() const GDSP_NONBLOCKING {
        return std::isfinite(s1) && std::isfinite(s2) && std::isfinite(sh) && std::isfinite(sig) &&
               std::isfinite(yLast) && std::isfinite(vLast);
    }
};

/// DIODE voicing (Synthi style): a 4-stage diode ladder (research 2.3,
/// Za20 5.10, Pi-AN6), one channel at the oversampled rate. The stages are
/// coupled, not buffered: each capacitor is fed by the diode pairs on both
/// sides, so with unit cutoff
///   y_i' = f(y_{i-1} - y_i) - f(y_i - y_{i+1}),  y_0 = u,  (no y_5 term)
/// with f a per-stage diode saturator H sat(v / H) (a rational tanh, see
/// Scream.cpp). Linear, the loop's open path is 1 / L(s),
/// L = s^4 + 7 s^3 + 15 s^2 + 10 s + 1, and the feedback
/// u = H tanh((xin - k y4) / H) gives D = L + k: it oscillates
/// at w_r = sqrt(10 / 7) when k reaches L's magnitude there, 901 / 49 =
/// 18.39 (research 2.5: "around 17-18"). Callers pass g / w_r (`diodeG`).
/// The loop saturator on u is the forward gain that bounds the scream
/// without moving the poles; the per-stage diodes bend loud input.
///
/// BASS (filter character Task 3, the ladder's B1 + B3): `tick` takes the
/// loop input after BASS, xin = x (1 + b0 k) + (1 - b0) BASS k LP1(x),
/// LP1 the one-pole at FREQ / 4 (`BassShelf`, Filter.h), x the input
/// saturator's output (`input`, filter character Task 4). The loop's DC
/// gain is 1 / (1 + k), so BASS 1 restores the passband below the shelf;
/// BASS 0 keeps the floor (1 + b0 k) / (1 + k) (`kBassFloor`), where the
/// full-band boost's BASS 0 lost 25 dB at RES 10.
///
/// Solver: fixed-pivot linearisation. With the five gains held, the four
/// coupled stages are a tridiagonal system, eliminated from stage 4 upward
/// with one division, then u from the loop equation, then substituted
/// back. The loop gain gets the ladder's corrector pass (solve, re-evaluate
/// it there, solve u again: it sets the scream's level and tone); the
/// stage gains are taken from the previous sample (their headroom keeps
/// them near 1 at the scream, and one elimination per tick instead of two
/// is what keeps "all screams" inside the CPU gate). Double state.
struct DiodeState {
    /// Loop saturator headroom (the u node, about 18 x the output at the
    /// scream; research D3: hotter than the former 6). The input overrides
    /// the ring (prominence at 0 dBFS, RES 10: -11.8 dB) and the peak
    /// distorts (RES 10 THD 2.1 x the ladder's); the knee scales up above
    /// the oscillation point (`diodeKneeScale`), which sets the scream level.
    /// 3 measured -12.9 dB (research floor -12) and -30.6 dB of aliasing
    /// at DRIVE 1 (12 kHz, FREQ 19 kHz); 3.5 reads -36.6 there (the
    /// ladder -38.7), 6 read -53.7.
    static constexpr double kLoopHeadroom = 3.5;
    /// Per-stage diode headroom. A stage's saturation moves the coupled
    /// poles, so it detunes (the Synthi's pitch that "lowers as resonance
    /// rises"): 12 (was 30) detunes the RES 20 scream -69 cents at low
    /// FREQ, falling to -19 at 7040 Hz; the g-dependent pitch trim
    /// (`diodeG`) recentres the undriven scream, and input bends it flat
    /// (-6.7 cents with a -6 dBFS sine at FREQ / 4).
    static constexpr double kStageHeadroom = 12.0;
    /// Input saturator headroom (research D3, the VCS3's input overdrive:
    /// "it distorts the signal significantly" at zero resonance): a
    /// symmetric tanh-like curve on the drive output before the loop and
    /// the BASS shelf (`input`), so the passband distorts H3-led at drum
    /// levels. Outside the loop: slope 1 at 0, at most 1 everywhere.
    static constexpr double kInputHeadroom = 1.5;
    /// The input saturator: the loop's input for drive output x.
    static double input(double x) GDSP_NONBLOCKING;
    /// BASS 0 floor b0 (research B3; the research's 0.37 is -8 dB at DC at
    /// K0 = 18.39): (1 + K0 b0) / (1 + K0) = -7.7 dB at the oscillation
    /// point (measured -7.61 dB at 100 Hz, FREQ 1000, RES 16.5), the
    /// ladder's margin to the spec's -8 dB.
    static constexpr double kBassFloor = 0.38;

    double s[4] = {0, 0, 0, 0};
    double sig[5] = {1, 1, 1, 1, 1};  // pivot gains: loop saturator, then stages 1-4

    /// `invLoopH` = 1 / (kLoopHeadroom diodeKneeScale(k)), per frame
    /// (`ScreamStep::loopInv`).
    ScreamOut tick(double xin, double g, double k, double invLoopH) GDSP_NONBLOCKING;
    void reset() GDSP_NONBLOCKING {
        for (int i = 0; i < 4; ++i) { s[i] = 0; }
        for (int i = 0; i < 5; ++i) { sig[i] = 1; }
    }
    /// Primes the stages from a resonance (lp, bp) at feedback k: the
    /// self-oscillating solution at s = j w_r with y4 = lp and s y4 = w_r bp,
    /// so y_i = n_i(s) y4 with the stage numerators n3 = s + 1,
    /// n2 = s^2 + 3 s + 1, n1 = s^3 + 5 s^2 + 6 s + 1 (Y_i / U = n_i / L).
    /// The loop saturator's gain starts at the sustaining K0 / k above the
    /// oscillation point (1 below), the stage gains at 1.
    void seed(double lp, double bp, double k) GDSP_NONBLOCKING;
    /// The (lp, bp) of the resonance this state holds: lp = y4,
    /// bp = (y3 - y4) / w_r.
    void readSeed(double &lp, double &bp) const GDSP_NONBLOCKING;
    bool finite() const GDSP_NONBLOCKING {
        return std::isfinite(s[0]) && std::isfinite(s[1]) && std::isfinite(s[2]) && std::isfinite(s[3]) &&
               std::isfinite(sig[0]) && std::isfinite(sig[1]) && std::isfinite(sig[2]) && std::isfinite(sig[3]) &&
               std::isfinite(sig[4]);
    }
};

/// Resonance frequency of the DIODE prototype, sqrt(10 / 7).
constexpr double kDiodeW = 1.1952286093343936;

/// The rational soft clipper in float at knee h: h f(v / h) with
/// f(x) = x (27 + x^2) / (27 + 9 x^2) up to |x| = 3 and sign(x) beyond (the
/// DIODE stages' curve, `softXdX`): slope 1 at 0, reaches h with zero slope.
inline float softClipf(float v, float h, float invH) GDSP_NONBLOCKING {
    const float x = v * invH;
    const float x2 = x * x;
    if (x2 >= 9.0f) { return x > 0.0f ? h : -h; }
    return v * (27.0f + x2) / (27.0f + 9.0f * x2);
}

/// log2(x) for a positive normal float, from its bit pattern: the
/// exponent plus log2 of the mantissa m in [1, 2) by the atanh series in
/// u = (m - 1) / (m + 1) to u^7 (error under 2e-5, 1e-4 dB on a level).
inline float fastLog2(float x) GDSP_NONBLOCKING {
    const uint32_t b = std::bit_cast<uint32_t>(x);
    const float e = float(int32_t((b >> 23) & 0xffu) - 127);
    const float m = std::bit_cast<float>((b & 0x7fffffu) | 0x3f800000u);
    const float u = (m - 1.0f) / (m + 1.0f), u2 = u * u;
    constexpr float k2Ln2 = 2.8853900817779268f;  // 2 / ln 2
    return e + k2Ln2 * u * (1.0f + u2 * (1.0f / 3.0f + u2 * (0.2f + u2 * (1.0f / 7.0f))));
}

/// 2^x for x in [-126, 126]: the nearest integer i as the exponent, 2^f
/// for f = x - i in [-0.5, 0.5] by e^(f ln 2) to the 6th power (relative
/// error under 3e-6, 3e-5 dB). 2^0 is exactly 1.
inline float fastExp2(float x) GDSP_NONBLOCKING {
    x = std::fmin(std::fmax(x, -126.0f), 126.0f);
    const float i = std::nearbyint(x);
    const float y = (x - i) * 0.69314718055994531f;
    const float p = 1.0f + y * (1.0f + y * (0.5f + y * (1.0f / 6.0f + y * (1.0f / 24.0f + y * (1.0f / 120.0f +
                    y * (1.0f / 720.0f))))));
    return p * std::bit_cast<float>(uint32_t(int32_t(i) + 127) << 23);
}

/// DIODE top-of-RES stage (ladder fatness Task 2, research 2026-10-21 B):
/// a pumping compressor and an asymmetric distortion on the DIODE taps'
/// sum at 2x, after `screamSelect` and before the halfband, one per side,
/// faded in over RES 17...20 (`diodeTopBlend`). The compressor is
/// feedforward with a peak detector on the drive stage's output (the drum
/// after DRIVE, before the DIODE input saturator and BASS), so the
/// incoming drum ducks the scream and the scream never drives the
/// detector: with no input the gain is exactly the make-up. The research
/// measured the alternative, the detector on the DIODE output, and
/// rejected it (4.6 dB of ducking at most, or a static 6 dB on the scream
/// with nothing swelling back). Then the asymmetric rational soft clip
/// (knees 0.6 / 0.9), whose DC offset a 25 Hz one-pole takes out of the
/// clipper's difference term only (the dry DIODE passband, BASS's low end,
/// keeps its DC and lows). At blend t the gain is 10^(t (make-up - GR) /
/// 20) and the clipper adds t (clip(v) - v): at t = 0 the stage is unity
/// bit for bit, and `gdsp_filter_process` skips it while t is 0 at both
/// block ends. Float state.
struct DiodeTop {
    static constexpr float kThresholdDb = -12.0f;  // peak envelope, dBFS
    static constexpr float kRatio = 10.0f;
    static constexpr float kKneeDb = 6.0f;         // soft knee width
    static constexpr float kAttackS = 0.001f;
    /// Corner smoother: a one-pole on the gain reduction (dB) after the
    /// gain computer. The one-pole attack's slope steps at a hit's onset;
    /// on a hat the LP removes, the scream then bent with nothing to mask
    /// it (curvature 12.4 x a steady RES 16's on the loop at RES 20; with
    /// 0.5 ms 2.7 x, the stage bypassed 1.45 x; GR peaks unchanged).
    static constexpr float kCornerS = 0.0005f;
    /// Release: about half a beat at 130 BPM, the pumping region (the
    /// reduction falls from 10 to 1 dB in about 0.4 s). Listening range
    /// 150...250 ms.
    static constexpr float kReleaseS = 0.180f;
    /// Make-up gain, dB. Listening range 0...+5.
    static constexpr float kMakeupDb = 3.0f;
    static constexpr float kClipPos = 0.6f, kClipNeg = 0.9f;  // clipper knees, positive and negative half
    static constexpr float kResStart = 17.0f, kResSpan = 3.0f;
    /// Envelope input cap: a NaN or infinite drive sample reads as this
    /// (`std::fmin` drops a NaN), so the envelope stays finite.
    static constexpr float kEnvCap = 1.0e4f;

    float env = 0;   // peak envelope of the drive output (linear)
    float gain = 1;  // this frame's gain (linear)
    float gr = 0;    // this frame's gain reduction, dB, times t (probe)
    float dc = 0;    // one-pole low-pass of the clipper's difference
    float grS = 0;   // the gain reduction (dB, before t) through the corner smoother

    /// One frame's detector step on `a`, the frame's larger |drive output|
    /// of its two 2x samples: one-pole attack / release, linear domain.
    void detect(float a, float att, float rel) GDSP_NONBLOCKING {
        a = std::fmin(a, kEnvCap);
        env += (a > env ? att : rel) * (a - env);
        if (env < 1e-20f) { env = 0.0f; }
    }
    /// The gain computer's reduction (dB, before t and the smoother) for
    /// the current envelope: 0 below the knee, soft knee, then 10:1.
    float staticGr() const GDSP_NONBLOCKING {
        constexpr float kKneeLo = 0.17782794f;  // 10^((kThresholdDb - kKneeDb / 2) / 20), -15 dBFS
        constexpr float kSlope = 1.0f - 1.0f / kRatio;
        if (env <= kKneeLo) { return 0.0f; }
        constexpr float kLog2ToDb = 6.0205999132796239f;  // 20 log10(2)
        const float over = kLog2ToDb * fastLog2(env) - kThresholdDb;
        if (over >= 0.5f * kKneeDb) { return kSlope * over; }
        const float u = over + 0.5f * kKneeDb;
        return kSlope * u * u / (2.0f * kKneeDb);
    }
    /// The frame's gain at blend t: soft-knee 10:1 above the threshold,
    /// through the corner smoother (coefficient `smooth`), scaled with the
    /// make-up by t (in dB, before the exponential): t = 0 is a gain of
    /// exactly 1.
    void computeGain(float t, float smooth) GDSP_NONBLOCKING {
        constexpr float kDbToLog2 = 0.16609640f;  // log2(10) / 20
        grS += smooth * (staticGr() - grS);
        if (grS < 1e-20f) { grS = 0.0f; }  // gain reduction is >= 0; flush its decaying tail
        gr = t * grS;
        gain = fastExp2((t * kMakeupDb - gr) * kDbToLog2);
    }
    /// One 2x sample of the DIODE taps' sum through the frame's gain and
    /// the clipper at blend t; `dcCoef` the 25 Hz one-pole's coefficient
    /// at 2x.
    float apply(float y, float t, float dcCoef) GDSP_NONBLOCKING {
        const float v = y * gain;
        const float c = v >= 0.0f ? softClipf(v, kClipPos, 1.0f / kClipPos) : softClipf(v, kClipNeg, 1.0f / kClipNeg);
        const float d = c - v;
        dc += dcCoef * (d - dc);
        if (std::fabs(dc) < 1e-20f) { dc = 0.0f; }
        return v + t * (d - dc);
    }
    void reset() GDSP_NONBLOCKING { env = 0; gain = 1; gr = 0; dc = 0; grS = 0; }
    bool finite() const GDSP_NONBLOCKING {
        return std::isfinite(env) && std::isfinite(gain) && std::isfinite(dc) && std::isfinite(grS);
    }
};

/// The top stage's blend at RES `res`: (RES - 17) / 3, clamped to 0...1,
/// exactly 0 at and below RES 17.
inline float diodeTopBlend(float res) GDSP_NONBLOCKING {
    return std::fmin(std::fmax((res - DiodeTop::kResStart) / DiodeTop::kResSpan, 0.0f), 1.0f);
}

/// The clean second section of CLIP 24 (spec "Slopes": the resonance and
/// the clipping stay on the Sallen-Key, which feeds a clean two-pole, as
/// the SVF 24's Q 0.707 section). A linear trapezoidal SVF at FREQ, Q
/// 0.707, one per type and side, fed with the Sallen-Key's output of its
/// type; `clipCleanSelect` takes the same type from it. Linear, so a
/// self-oscillating CLIP 24 keeps the Sallen-Key's tuning and its level
/// sits 3 dB under CLIP 12's (the section's gain at FREQ). Double state.
struct CleanStage {
    static constexpr double kR = 0.70710678118654752;  // damping R = 1 / (2 Q), Q 0.707
    double s1 = 0, s2 = 0;
    struct Out { double lp, bp, hp; };
    Out tick(double v0, double g) GDSP_NONBLOCKING {
        const double v1 = (g * (v0 - s2) + s1) / (1.0 + g * (2.0 * kR + g));
        const double v2 = g * v1 + s2;
        s1 = 2.0 * v1 - s1;
        s2 = 2.0 * v2 - s2;
        return {v2, v1, v0 - 2.0 * kR * v1 - v2};
    }
    void reset() GDSP_NONBLOCKING { s1 = 0; s2 = 0; }
    bool finite() const GDSP_NONBLOCKING { return std::isfinite(s1) && std::isfinite(s2); }
};

/// One type of the clean section's output: LP, HP, BP normalised to a
/// 0 dB peak (2 R), NOTCH = LP + HP.
inline float clipCleanSelect(int type, const CleanStage::Out &o) GDSP_NONBLOCKING {
    switch (type) {
    case GDSP_FILTER_HP: return float(o.hp);
    case GDSP_FILTER_BP: return float(2.0 * CleanStage::kR * o.bp);
    case GDSP_FILTER_NOTCH: return float(o.lp + o.hp);
    default: return float(o.lp);
    }
}

/// Integrator gain of a voicing for bilinear gain g at feedback k: g over
/// the prototype's resonance frequency (CLIP w0 = sqrt(1 + beta k), DIODE
/// w_r), so the resonance lands on FREQ, times the scream's pitch trim
/// (see Scream.cpp; exactly 1 below self-oscillation).
double clipG(double g, double k) GDSP_NONBLOCKING;
double diodeG(double g, double k) GDSP_NONBLOCKING;

/// Knee scale of a voicing's loop saturator at feedback k: 1 up to the
/// oscillation point, then linear in k to its RES 20 value (see
/// Scream.cpp). The hot knees bound the scream low; scaling them up above
/// the oscillation point brings the scream back to level (a homogeneous
/// loop's scream is proportional to its knee) without a gain inside the
/// loop or after it, so the passband and the kick at RES 17...20 keep
/// their level and the loop's slope stays at most 1 (CLAUDE.md gotcha).
double clipKneeScale(double k) GDSP_NONBLOCKING;
/// CLIP's output attenuation above the oscillation point at feedback k and
/// bilinear gain g: 1 / (1 + kClipKneeG g^2 t), t the knee scale's ramp
/// (0 at the oscillation point, 1 at RES 20). The knees open with FREQ
/// (Scream.cpp, `kClipKneeG`), which alone would lift the RES 20 scream
/// with FREQ (+8 dB at 19 kHz); this gain (at most 1, after the loop)
/// takes it back, so the scream level stays flat across FREQ. It is a true
/// output gain above the oscillation point, so it lowers the passband too:
/// a kick at RES 20 loses about 0.7 / 2.2 / 5.5 dB at FREQ 7 / 12 / 19 kHz
/// against RES 16.5 (1 below the oscillation point).
double clipOutAtt(double k, double g) GDSP_NONBLOCKING;
double diodeKneeScale(double k) GDSP_NONBLOCKING;

/// RES knob (0.5...20) -> loop feedback k for one voicing, the same for
/// every type and slope: the closed-form inverse of the voicing's native-
/// slope prominence (CLIP 12: Q = w0 / c1; DIODE 24: (1 + k) / (K0 - k))
/// through research 3.5's targets (`resLawProminenceDb`), linear from
/// RES 15 to the oscillation point at RES 16.5, then a quadratic to the
/// voicing's top at RES 20 (the ladder's shape). See Scream.cpp.
float screamFeedback(int voice, float res) GDSP_NONBLOCKING;

/// Free-ring peak amplitude at RES (filter handover design B, measured
/// 2026-10-30 at 110 and 440 Hz, identical within 0.1 dB, from the free
/// ring's RMS): CLIP in its LP 12 output units (a CLIP 24 pair, at the
/// clean section's output: / sqrt 2), DIODE in y4 state units. 0 at and
/// below the oscillation point (RES 16.5), the measured points at RES 17 /
/// 17.6 / 18.5 / 20, linear in RES between them. The handover seed into
/// CLIP or DIODE is capped at it (`FilterChannel::seedTap`). The CLIP table
/// holds where `clipOutAtt` is about 1, which is the low-FREQ range it was
/// measured in (110 / 440 Hz); at high FREQ the attenuation moves the ring
/// and the cap is only approximate there.
double clipFreeRing(float res) GDSP_NONBLOCKING;
double diodeFreeRing(float res) GDSP_NONBLOCKING;

/// How much of BASS's input boost a type takes (the ladder's rule: LP
/// only; on DIODE the floor and the shelf, on CLIP its full-band boost).
inline float screamBassWeight(int type) GDSP_NONBLOCKING { return type == GDSP_FILTER_LP ? 1.0f : 0.0f; }

/// Type output from the nodes, with the per-type gains, at feedback k.
/// `bassK` lifts DIODE NOTCH's low side (the ladder's NOTCH form): the LP's
/// DC boost k (b0 + (1 - b0) BASS), so NOTCH keeps the BASS 0 floor
/// (CLIP passes BASS k and ignores it).
/// CLIP: the Sallen-Key's type output at both slopes (CLIP 24 then runs it
/// through its clean section). DIODE: the 24 or 12 dB pole mix.
float screamSelect(int voice, int slope, int type, const ScreamOut &o, double k, double bassK) GDSP_NONBLOCKING;

} // namespace gdsp
