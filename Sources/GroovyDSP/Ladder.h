#pragma once
#include "DSPCore.h"

namespace gdsp {

/// One ladder sample: the first stage's input after its saturator (the
/// mixes' "u" tap) and the four pole outputs. `ladderSelect` mixes these.
struct LadderOut { double u, p1, p2, p3, p4; };

/// Stage headroom H at DRIVE `d` (0...1): `LadderState::kHeadroom0` at
/// DRIVE 0 down to `kHeadroom1` at DRIVE 1, log-linear, so DRIVE also
/// feeds the ladder harder (the Minimoog mixer into the ladder, research
/// 4.1 L3). Per block (the caller ramps it).
double ladderHeadroom(double d) GDSP_NONBLOCKING;

/// Pitch trim of the ladder's g at feedback k: 1 up to the oscillation
/// point (k = 4, so every small-signal response is exact), then
/// 1 + e (A + e (B + C e)), e = k - 4: the g ratio of the fitted detune of
/// the undriven self-oscillation, 21.1769 e - 16.0489 e^2 + 6.2087 e^3
/// cents. Ladder warmth Task 4 re-fit, with the thermal sag's settled part
/// (`LadderState::kThermCents`) folded in: the previous 11.5 e - 3.9 e^2
/// left -1.65 / -2.16 / -2.53 / -3.12 / -3.70 cents on the 440 Hz tail
/// (3...4 s of a render from silence) at RES 17 / 17.5 / 18 / 19 / 20 (e
/// 0.211 / 0.367 / 0.508 / 0.764 / 1); this one leaves -0.095 / +0.053 /
/// +0.058 / -0.061 / +0.018. The settled sag follows the ring's amplitude,
/// which rises steeply just above the oscillation point, so A e + B e^2
/// alone left -0.34 cents at RES 17: hence the cubic term. (History: the
/// output-side weight 0.2 fit, filter character Task 3, was 11.5 e - 3.9
/// e^2, within 0.05 cents then.) The output-side saturation and the
/// settled sag lower the poles in proportion to the oscillation's
/// amplitude in units of H, which depends on k only, so one curve holds at every DRIVE and
/// FREQ (counting zero crossings: -0.43 cents at 7040 Hz, -1.9 at 12 kHz;
/// the tests' autocorrelation `PitchMeasure` reads a pure 7040 Hz sine
/// +4.6 cents sharp, which is the "+4 cents" earlier notes gave).
inline double ladderPitchTrim(double k) GDSP_NONBLOCKING {
    constexpr double kCentsToG = 0.69314718055994531 / 1200.0;  // ln 2 / 1200: cents -> g ratio - 1
    constexpr double kA = 21.1769 * kCentsToG, kB = -16.0489 * kCentsToG, kC = 6.2087 * kCentsToG;
    if (k <= 4.0) { return 1.0; }
    const double e = k - 4.0;
    return 1.0 + e * (kA + e * (kB + kC * e));
}

/// Oscillation make-up at feedback k and stage headroom h: 1 up to the
/// oscillation point, then linear in k to H0 / h at RES 20 (k = 5), H0 =
/// `LadderState::kMakeupRef`. The oscillation level is h times a function
/// of k, so H0 / h holds RES 20 at one level at every DRIVE (-13.95 dBFS
/// LP 24 with the output gain since H0 1.47, -12.4 at 1.75; the old extra +3.5 dB, which lifted the
/// passband too, is gone: final review). `LadderState::tickPre` divides its
/// input by it and multiplies its outputs by it, so a passband tone passes
/// at its level (exactly, while the ladder is linear) and only the
/// self-oscillation, which has no input, is lifted. That is the ladder at
/// headroom h m: above the oscillation point the stage headroom fades
/// back to H0 towards RES 20 (since ladder fatness Task 1 also at DRIVE 0,
/// where h = 1.2 and H0 = 1.47). It follows the breathing's k_eff, so a
/// hit also dips the output by up to m(k) / m(k_eff), about 1 dB at RES 20
/// (the in-hit part of the duck; `ladderBreathClean`). It scales the outputs, not the feedback,
/// so it cannot make the loop self-sustain.
inline double ladderMakeup(double k, double h, double h0) GDSP_NONBLOCKING {
    if (k <= 4.0) { return 1.0; }
    return 1.0 + (h0 / h - 1.0) * std::fmin(k - 4.0, 1.0);
}

/// tanh(x) / x of the input pair u (the loop saturator), on libm's tanh:
/// a final exemption of the portable libm follow-up (Task 10, rulings 9
/// and 3; PortableMathTests.exemptions). The gain sits on the ladder's
/// recursive solve, where the portable form's latency costs CPU even after
/// the one attempt (`portableTanhXdX`, Estrin's arrangement): the cost is in
/// the exemption's reason. The body is DSPCore.h's former tanhXdX, so the
/// ladder renders as before.
inline double ladderTanhXdX(double x) GDSP_NONBLOCKING {
    if (std::fabs(x) < 1e-4) { return 1.0 - x * x / 3.0; }
    return std::tanh(x) / x;
}

/// tanh(x) / x, the symmetric output pivot the ladder used on y1...y4
/// before the asymmetric stages (`asymPivot`; kept for reference and
/// `padeTanh`'s polynomial): the [7/6] Pade
/// approximant of tanh, x (135135 + 17325 x^2 + 378 x^4 + x^6) /
/// (135135 + 62370 x^2 + 3150 x^4 + 28 x^6), divided by x, up to |x| =
/// 4.9718 (x^2 = 24.7187), where its tanh reaches 1; 1 / |x| beyond, so the
/// gain is continuous (both 0.201135 there). Relative error against tanh:
/// 1e-6 at |x| 3, 1.5e-5 at 4, 1e-4 at the switch. One division instead
/// of a libm tanh (CPU gate, research 4.5).
inline double ladderPivot(double x) GDSP_NONBLOCKING {
    const double x2 = x * x;
    if (x2 >= 24.718664566625915) { return 1.0 / std::fabs(x); }
    return (135135.0 + x2 * (17325.0 + x2 * (378.0 + x2))) / (135135.0 + x2 * (62370.0 + x2 * (3150.0 + 28.0 * x2)));
}

/// tanh(x) by the same [7/6] Pade as `ladderPivot` (its rational times x),
/// clamped to +-1 beyond |x| = 4.9718, where the rational form reaches 1,
/// so it is continuous. The asymmetric stage pivots' tanh (`asymPivot`).
inline double padeTanh(double x) GDSP_NONBLOCKING {
    const double x2 = x * x;
    if (x2 >= 24.718664566625915) { return x > 0.0 ? 1.0 : -1.0; }
    return x * (135135.0 + x2 * (17325.0 + x2 * (378.0 + x2))) / (135135.0 + x2 * (62370.0 + x2 * (3150.0 + 28.0 * x2)));
}

/// Pivot gain of an asymmetric stage output (ladder warmth Task 2): a
/// tanh biased by b (units of H), with its operating point taken out and
/// its slope at 0 normalised to 1, divided by x: (padeTanh(x + b) - tb) /
/// (n x), tb = tanh b and n = 1 - tb^2 precomputed per stage
/// (`LadderState::kBiasTanh`, `kBiasNorm`). Below |x| 1e-4 its series,
/// 1 - tb x (the division would lose its digits there). Unity small-signal
/// gain, so every linear response, the RES law and the oscillation point
/// are unchanged; the two half-waves compress at different levels, which
/// makes even harmonics. The local slope of the stage output
/// (tanh(x + b) - tb) / n is not capped at 1: it peaks at 1 / n (1.0145 at
/// b 0.12) at x = -b (the secant gain there is tb / (n b), 1.010); the
/// describing-function gain over a zero-mean sine stays at or below 1
/// (1 - 0.24 A^2 + ..., the cubic term is negative), so no amplitude
/// self-sustains below k = 4, and the loop stays bounded by u's symmetric
/// tanh (final review, Minor 1).
inline double asymPivot(double x, double b, double tb, double n) GDSP_NONBLOCKING {
    if (std::fabs(x) < 1e-4) { return 1.0 - tb * x; }
    return (padeTanh(x + b) - tb) / (n * x);
}

/// Moog-style transistor ladder, one channel at the oversampled rate:
/// four trapezoidal (TPT) one-pole low-pass stages with global negative
/// feedback k, solved zero-delay in closed form (research 2.8, Za20 eq.
/// 5.8).
///
/// Saturation (filter character Task 2, research 4.1 L2): each stage
/// integrates g (H tanh(v / H) - so(y) y), with the output term
/// so(y) y = (1 - kOutSat) y + kOutSat H tanh(y / H): partly Huovilainen's
/// output-side tanh, so the poles move with level (a loud hit lowers the
/// effective cutoff and the resonance, the Moog "closes when hit", and
/// input damps the self-oscillation), and partly the plain stage, so the
/// passband compresses (pure output-side saturation cancels in the
/// passband: tanh(v) - tanh(y) with y about v measured -0.13 dB and
/// 0.95 % THD at 0 dBFS, against the -0.7...-2.0 dB and 3...8 % bars).
/// The weight 0.4 at H 1.75 measured -0.74 dB and 3.75 % at RES 10 with
/// the full-band BASS boost; with the BASS shelf (Task 3) it read -0.66
/// dB, so the weight is 0.2: -0.85 dB and 4.2 % at RES 10, -1.47 dB and
/// 6.1 % at RES 2, a 0.57 octave cutoff move and the RES 20 oscillation
/// still quenched by 79 dB (0.4 at H 1.6 read -0.79 dB but put the
/// RES 10 ring at 0 dBFS at -7.6 dB, under its -7.5 floor). The
/// tanh of a stage's output is also the next stage's input term, so a
/// tick evaluates five: a libm tanh on u (`ladderTanhXdX`, a portable
/// libm exemption; the first stage's input, the feedback sum, so the loop
/// saturator) and the rational `asymPivot` on y1...y4. H comes from DRIVE
/// (`ladderHeadroom`).
///
/// Asymmetric stages (ladder warmth Task 2, research 2026-10-24 P1): the
/// four stage outputs y1...y4 are mismatched pairs, each a tanh biased by
/// `kBias` (units of H, alternating signs; about 4-6 mV against the pair's
/// 2 Vt), with its operating point removed and its small-signal slope
/// normalised (`asymPivot`). Their even harmonics survive a low cutoff,
/// which the odd ones of a hotter symmetric stage do not (the warmth: ring
/// H2 about -44 dB at RES 20, passband H2 about -31 dB at 0 dBFS, where
/// the symmetric ladder had none). The input pair u stays symmetric
/// (`ladderTanhXdX`): biasing it too (research 9.2 `s_all` against `s_symu`)
/// measured 2-3 dB more ring x body intermodulation, the harshness, with no
/// more warmth. The rectified DC the asymmetry leaves on the outputs is
/// removed after the taps (`FilterChannel::ladHp`, 8 Hz), whose state a
/// handover into a ringing ladder seeds with that DC (`ladderRingDc`).
///
/// Solver: the fixed-pivot linearisation (research 2.8 (b), the SVF's
/// method) with one corrector pass. Each tanh(v)/v gain is held constant
/// during a solve, which makes the loop linear and solvable in closed
/// form. Pass 1 solves with the gains from the previous sample; the gains
/// are then re-evaluated at that solution and pass 2 solves again. Pass
/// 2's gains carry to the next sample. Stage i with input gain si_{i-1}
/// and output gain so_i: y_i = (g si_{i-1} y_{i-1} + s_i) / (1 + g so_i).
///
/// Pitch: the output term's gain below 1 lowers each pole while the
/// ladder saturates, so the self-oscillation runs flat in proportion to
/// its own amplitude; `ladderPitchTrim` (a function of k) cancels that for
/// the undriven oscillation, and a loud input still bends it. The thermal
/// sag (`kThermCents`, ladder warmth Task 4) lowers g further with a slow
/// average of |u| / H; its settled part is in the trim too, so a fresh
/// RES 20 ring at 440 Hz starts +3.7 cents above its settled pitch.
///
/// BASS (filter character Task 3, research B1 + B3): `tickPre` takes the
/// loop input after BASS, x (1 + b0 k) + (1 - b0) BASS k LP1(x) with LP1
/// a one-pole at FREQ / 2 (`BassShelf`, Filter.h; FREQ / 4 until ladder
/// fatness Task 1, which left a trough at 0.25-0.85 FREQ on a kick's body). The loop's DC gain is
/// 1 / (1 + k), so BASS 1 restores the passband below the shelf exactly,
/// while the ring at FREQ is lifted only by the floor (1 + b0 k) and the
/// shelf's tail, not by the old full-band (1 + k). BASS 0 keeps the floor:
/// a passband loss of (1 + b0 k) / (1 + k), -7.6 dB at the oscillation
/// point (`kBassFloor`). Self-oscillation has no input, so BASS cannot
/// move its level or pitch. Double state.
struct LadderState {
    /// Stage headroom at DRIVE 0 and DRIVE 1 (`ladderHeadroom`). Ladder
    /// fatness Task 1 (research 2026-10-21 A.3 F2, the user's choice for
    /// the ear): 1.2 at DRIVE 0, from 1.75, so a 0 dBFS passband tone
    /// saturates harder (THD about 11 % against 6 %); the drum body stays
    /// under the knee, so it adds peak compression, not weight. DRIVE 1
    /// goes to 0.8 (fix round 1, from 1.0), so DRIVE keeps a real range on
    /// the ladder (1.2 -> 0.8, 3.5 dB; 1.2 -> 1.0 was only 1.6 dB, where
    /// the old 1.75 -> 1.0 was 4.9 dB). 0.5 would put the alias floor at
    /// -26 dB (`ladderAliasDrive1` records 0.8's).
    static constexpr double kHeadroom0 = 1.2;
    static constexpr double kHeadroom1 = 0.8;
    /// Headroom the oscillation make-up (`ladderMakeup`) restores towards
    /// RES 20, above `kHeadroom0`, so above the oscillation point the
    /// hotter stages fade back out. It was the pre-F2 1.75 (RES 20 ring
    /// -12.4 dBFS LP 24 with the output gain; at `kHeadroom0` it fell to
    /// -15.7, and an oscillating LADDER HP 24 -> SVF switch dipped -3.3 dB,
    /// over the -3 dB handover bar). The user's by-ear decision
    /// (2026-10-25: "quieter ring overall", the whistle on the master)
    /// took the documented fallback 1.47: every ring above RES 16.5 about
    /// 1.5 dB quieter (free ring at 440 Hz -20.88 / -15.98 / -13.95 dBFS
    /// at RES 17 / 18.5 / 20 on LP 24, from -20.46 / -14.89 / -12.42),
    /// the HP 24 -> SVF dip -1.91 dB (bar -3). It overrules
    /// `ladderRing185VsSvf`'s old floor (re-anchored there).
    static constexpr double kMakeupRef = 1.47;
    /// Fixed output gain on every ladder tap (`ladderSelect`), outside the
    /// loop (ladder fatness Task 1, research A.3 F1): +1.6 dB, the output
    /// amplifier trimmed so the passband's compression loss is made up and
    /// the ladder's low band meets the SVF 24's. 1.25 read the RES 20 held
    /// tone at +1.18 dB re input, over the +1 dB bar. It scales outputs
    /// only, so it moves no pole and cannot make the loop self-sustain.
    /// `FilterChannel::seedTap` exchanges the LP / BP pair in output units
    /// (it multiplies the read state by this gain and the make-up, and
    /// divides the written pair by them); `LadderState` itself stays in
    /// state units.
    static constexpr double kOutGain = 1.2;
    /// Weight of the output-side tanh in each stage's output term:
    /// so = 1 - kOutSat + kOutSat tanh(y / H) / (y / H) (see above).
    static constexpr double kOutSat = 0.2;
    /// Fourth-pole amplitude of the free ring in units of H, over
    /// sqrt(k - 4): 0.16 at RES 20 (k = 5), measured on the 440 Hz ring;
    /// the sqrt reads 0.073 / 0.128 at RES 17 / 18.5 against the measured
    /// 0.085 / 0.136 (by-ear tuning 2026-10-25). `FilterChannel::seedTap`
    /// caps the amplitude of its DC estimate (`ladderRingDc`) at it: a seed
    /// louder than the ladder's own ring settles to it within milliseconds,
    /// while the 8 Hz high-pass would hold the excess DC for 20 ms
    /// (uncapped, a screaming CLIP 24 -> LADDER HP 24 handover peaked +1.59
    /// dB over the larger steady peak). The seeded ring itself is capped at
    /// the measured free ring, `ladderFreeRing`.
    static constexpr double kRingAmp = 0.16;
    /// BASS 0 floor b0 (research B3): the share of k that boosts the loop
    /// input at every BASS. (1 + 4 b0) / 5 at k = 4 is -7.6 dB (measured
    /// -7.54 dB at 100 Hz, FREQ 1000, RES 16.5), inside the spec's -8 dB at
    /// the oscillation point with a margin: b0 = 0.25 is exactly -8 dB at
    /// DC, and the analog model reads -7.85 at FREQ / 10.
    static constexpr double kBassFloor = 0.27;
    /// Stage-output biases b (units of H) of y1...y4, their tanh b and
    /// 1 - tanh^2 b, written out once (ladder warmth Task 2; `asymPivot`).
    /// These are the spec's fallback, softer constants (controller ruling,
    /// 2026-10-24), with stage 3 moved to the research's +0.10 (by-ear
    /// tuning 2026-10-25: "a tad more warmth"). The research's s_all
    /// biases {+0.15, -0.125, +0.10, -0.15} read the LP FREQ 150 bass
    /// weight at RES 8 -1.532 dB re SVF 24 (bar -1.5) and a
    /// self-oscillating handover into LADDER HP 24 +1.16 / +1.26 dB (SVF /
    /// CLIP -> LADDER) over the larger steady peak (bar +1). Per stage
    /// (2026-10-25, from the fallback): stage 3 +0.10 adds 1.5 dB passband
    /// H2 and 2.2 dB ring H2 for 0.021 dB of bass weight; stage 1 +0.15
    /// adds as much but pushed the CLIP -> LADDER HP 24 handover to +1.19
    /// dB (with the output HP zeroed on the handover, before
    /// `ladderRingDc`); stage 2 -0.125 takes 2 dB of H2 away (the signs
    /// alternate, so stages 2 and 4 partly cancel the others' H2); stage 4
    /// -0.15 adds 0.5 dB passband H2 and none on the ring. Passband H2 -31.45 / -31.04 dB
    /// at RES 2 / 10 (-32.9 / -32.5 before), ring H2 -44.4 (-46.6), THD
    /// 11.83 % at RES 2 (cap 12 %).
    static constexpr double kBias[4] = {0.12, -0.10, 0.10, -0.12};
    static constexpr double kBiasTanh[4] = {0.11942729853438588, -0.09966799462495582, 0.09966799462495582,
                                            -0.11942729853438588};
    static constexpr double kBiasNorm[4] = {0.9857371203647787, 0.9900662908474398, 0.9900662908474398,
                                            0.9857371203647787};

    /// Thermal pitch sag depth c (ladder warmth Task 4, research
    /// 2026-10-24 P5): g is lowered by c min(therm, 1), -6.9 cents at
    /// therm 1. `therm` is a slow one-pole (tau 0.3 s; the caller passes its
    /// coefficient per block, `thermA`) of |u| / H, the first stage's drive
    /// in units of its headroom, the transistors warming with what they
    /// carry. A free RES 20 ring settles near therm 0.55 (spec part 5, from
    /// the research prototype; consistent with `ladderPitchSag`'s measured
    /// +3.74 cents, 0.55 x 6.9). That static part is folded into `ladderPitchTrim`, so the settled ring is in tune and only
    /// the dynamic part is heard: a ring that blooms after a quench starts a
    /// few cents sharp and sags over about a second. It only lowers g, so it
    /// cannot make the loop self-sustain.
    static constexpr double kThermCents = 0.004;

    double s[4] = {0, 0, 0, 0};
    double sig[5] = {1, 1, 1, 1, 1};  // pivot gains: tanh(v/H) / (v/H) of u, `asymPivot` of y1...y4
    double therm = 0;                 // thermal state: one-pole of |u| / H (`kThermCents`)

    /// One tick with its per-control factors precomputed (the caller holds
    /// them per frame, CPU; `ladderStep` in Filter.cpp): gt = g0
    /// `ladderPitchTrim`(k), m = `ladderMakeup`(k, h, kMakeupRef), ih = 1 / h.
    /// `gm`: the four stages' drift multipliers on g (filter follow-ups C5:
    /// `GDSPFilterBank::drift`); all 1.0 reproduces the nominal ladder bit
    /// for bit (g * 1.0 == g).
    LadderOut tickPre(double xin0, double gt, double k, double m, double ih, double thermA,
                      const double *gm) GDSP_NONBLOCKING {
        const double g = gt * (1.0 - kThermCents * std::fmin(therm, 1.0));
        const double g1 = g * gm[0], g2 = g * gm[1], g3 = g * gm[2], g4 = g * gm[3];
        // Oscillation make-up (`ladderMakeup`): in / m, out x m.
        const double xin = xin0 / m;
        double u = 0, y1 = 0, y2 = 0, y3 = 0, y4 = 0;
        for (int pass = 0; pass < 2; ++pass) {
            if (pass == 1) {
                sig[0] = ladderTanhXdX(u * ih);
                sig[1] = asymPivot(y1 * ih, kBias[0], kBiasTanh[0], kBiasNorm[0]);
                sig[2] = asymPivot(y2 * ih, kBias[1], kBiasTanh[1], kBiasNorm[1]);
                sig[3] = asymPivot(y3 * ih, kBias[2], kBiasTanh[2], kBiasNorm[2]);
                sig[4] = asymPivot(y4 * ih, kBias[3], kBiasTanh[3], kBiasNorm[3]);
            }
            // Stage i: y_i = a_i y_{i-1} + c_i, a_i = g si / (1 + g so_i),
            // c_i = s_i / (1 + g so_i).
            const double d1 = 1.0 / (1.0 + g1 * (1.0 - kOutSat + kOutSat * sig[1]));
            const double d2 = 1.0 / (1.0 + g2 * (1.0 - kOutSat + kOutSat * sig[2]));
            const double d3 = 1.0 / (1.0 + g3 * (1.0 - kOutSat + kOutSat * sig[3]));
            const double d4 = 1.0 / (1.0 + g4 * (1.0 - kOutSat + kOutSat * sig[4]));
            const double a1 = g1 * sig[0] * d1, a2 = g2 * sig[1] * d2, a3 = g3 * sig[2] * d3, a4 = g4 * sig[3] * d4;
            const double c1 = s[0] * d1, c2 = s[1] * d2, c3 = s[2] * d3, c4 = s[3] * d4;
            const double loopGain = a1 * a2 * a3 * a4;
            const double rest = ((c1 * a2 + c2) * a3 + c3) * a4 + c4;
            u = (xin - k * rest) / (1.0 + k * loopGain);
            y1 = a1 * u + c1;
            y2 = a2 * y1 + c2;
            y3 = a3 * y2 + c3;
            y4 = a4 * y3 + c4;
        }
        s[0] = 2.0 * y1 - s[0];
        s[1] = 2.0 * y2 - s[1];
        s[2] = 2.0 * y3 - s[2];
        s[3] = 2.0 * y4 - s[3];
        therm += thermA * (std::fabs(u) * ih - therm);
        return {m * sig[0] * u, m * y1, m * y2, m * y3, m * y4};
    }
    void reset() GDSP_NONBLOCKING {
        for (int i = 0; i < 4; ++i) { s[i] = 0; }
        for (int i = 0; i < 5; ++i) { sig[i] = 1; }
        therm = 0;
    }
    bool finite() const GDSP_NONBLOCKING {
        return std::isfinite(s[0]) && std::isfinite(s[1]) && std::isfinite(s[2]) && std::isfinite(s[3]) &&
               std::isfinite(sig[0]) && std::isfinite(therm);
    }
};

/// The DC the asymmetric stages put on the pole outputs of a ring of
/// amplitude `a` at the fourth pole (state units), feedback k and headroom
/// h, to second order: the seeded `ladHp` state of a handover into a
/// ringing ladder (`FilterChannel::seedTap`), so the 8 Hz output high-pass
/// does not start at 0 under the ring's rectified DC (by-ear tuning
/// 2026-10-25). The seeded pair puts the ring at the oscillation point's
/// phase distribution, each pole 1 / sqrt 2 of the one before, so stage i
/// has amplitude a_i = a 2^((4 - i) / 2). A stage output's asymmetric term
/// H f(y / H), f(x) = x - tb x^2 + ..., carries the mean m_i - d_i, d_i =
/// tb_i a_i^2 / (2 H), and its output term (1 - w) y + w H f(y / H) the mean
/// m_i - w d_i (w = `kOutSat`); each stage balances the two at DC, and u's
/// mean is -k m_4 (no input). u's own tanh, which compresses u's DC,
/// is not modelled. On the free RES 20 ring at 440 Hz (HP off, make-up
/// 1.47, a = 0.162 H) it reads -0.0024 / -0.121 on LP 24 / HP 24 against
/// the measured -0.0036 / -0.134 (output units): it under-reads, so the
/// seed leaves a little DC to the HP rather than over-correcting. The HP
/// 24 mix u - 4 p1 + 6 p2 - 4 p3 + p4 carries 43 % of the ring's RMS as
/// DC, which alone pushed a handover into it over its peak bar.
inline LadderOut ladderRingDc(double a, double k, double h) GDSP_NONBLOCKING {
    constexpr double w = LadderState::kOutSat;
    const double a2 = a * a / (2.0 * h);  // a^2 / (2 H); stage i scales it by 2^(4 - i)
    const double d1 = LadderState::kBiasTanh[0] * 8.0 * a2, d2 = LadderState::kBiasTanh[1] * 4.0 * a2;
    const double d3 = LadderState::kBiasTanh[2] * 2.0 * a2, d4 = LadderState::kBiasTanh[3] * a2;
    // m4 = mu - (1 - w)(d1 + d2 + d3) + w d4 with mu = -k m4.
    const double m4 = (w * d4 - (1.0 - w) * (d1 + d2 + d3)) / (1.0 + k);
    const double mu = -k * m4;
    const double m1 = mu + w * d1;
    const double m2 = m1 - d1 + w * d2;
    const double m3 = m2 - d2 + w * d3;
    return {mu, m1, m2, m3, m4};
}

/// Fourth-pole peak amplitude of the free (undriven) ring at feedback k, in
/// units of H: 0 up to the oscillation point, then sqrt(e) (c0 + c1 e +
/// c2 e^2), e = k - 4. Fitted to the measured ring (2026-10-28; LP 24,
/// DRIVE 0, peak |y4| over 0.5 s after 3 s from silence): 0.0854 / 0.1135
/// / 0.1385 / 0.1639 at RES 17 / 17.6 / 18.5 / 20, the same within 0.3 %
/// at 110, 440, 1760 and 5000 Hz; the fit is within 2e-5 from RES 16.8 to
/// 20. `FilterChannel::seedTap` caps a seeded ring at it. (`kRingAmp`'s
/// sqrt law reads 14 / 6 / 2 % under at RES 17 / 18.5 / 20.)
inline double ladderFreeRing(double k) GDSP_NONBLOCKING {
    constexpr double c0 = 0.19291695, c1 = -0.03372775, c2 = 0.00471905;
    if (k <= 4.0) { return 0.0; }
    const double e = k - 4.0;
    return std::sqrt(e) * (c0 + e * (c1 + c2 * e));
}

/// RES knob (0.5...20) -> ladder feedback k, one law for every type and
/// slope (self-oscillation at k = 4): the inverse of the LP 24 prominence
/// (1 + k) / (4 - k) through research 3.5's targets, k = 4 at RES 16.5
/// and k = 5 at RES 20 (see Ladder.cpp).
float ladderFeedback(float res) GDSP_NONBLOCKING;

/// Self-oscillation trim of the 12 dB LP and HP mixes: 1 up to k = 4,
/// then 1 / (1 + (k - 4)), so at RES 20 (k = 5) they oscillate 6 dB down,
/// at the LP 24's level instead of 6 dB above it (a 12 dB mix is twice
/// the size of a 24 dB one at fc). Below self-oscillation it is exactly 1.
inline double ladderOscTrim(double k) GDSP_NONBLOCKING { return k <= 4.0 ? 1.0 : 1.0 / (k - 3.0); }

/// Per-type output gain of the mixes at feedback k (1 for LP 24 and NOTCH).
double ladderGain(int type, int slope, double k) GDSP_NONBLOCKING;

/// NOTCH numerator coefficient c (see `ladderSelect`).
float ladderNotchC(int slope) GDSP_NONBLOCKING;

/// How much of BASS's input boost (floor and shelf) a type takes: 1 for
/// LP, 0 for the others (HP and BP have no low passband; NOTCH lifts its
/// low side in its numerator instead, so its high side is not boosted).
inline float ladderBassWeight(int type) GDSP_NONBLOCKING { return type == GDSP_FILTER_LP ? 1.0f : 0.0f; }

/// Type output from the pole mixes (research 2.6), slope 12 or 24. `k` is
/// the frame's steady k for the type gains (`ladderGain`, `ladderOscTrim`),
/// not the breathing's k_eff (`LadderStep::kOut` in Filter.cpp). `bassK` = k (b0 + (1 - b0) BASS) lifts the NOTCH's
/// low side (the LP's DC boost, so NOTCH keeps the same BASS 0 floor).
float ladderSelect(int type, int slope, const LadderOut &o, double k, double bassK) GDSP_NONBLOCKING;

} // namespace gdsp
