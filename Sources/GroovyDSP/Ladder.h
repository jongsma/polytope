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
/// 1 + e (A + B e), e = k - 4: the g ratio of the fitted detune of the
/// undriven self-oscillation, 11.5 e - 3.9 e^2 cents (re-fitted for the
/// output-side weight 0.2, filter character Task 3: the weight-0.4 trim
/// left +0.28 / +1.10 / +2.44 / +6.30 / +10.46 cents at RES 17 / 17.5 /
/// 18 / 19 / 20, so the untrimmed detune is about -0.24 / -0.95 / -2.02 /
/// -4.83 / -7.64; trimmed within 0.05 cents at 440 Hz). The output-side saturation
/// lowers the poles in proportion to the oscillation's amplitude in units
/// of H, which depends on k only, so one curve holds at every DRIVE and
/// FREQ (counting zero crossings: -0.43 cents at 7040 Hz, -1.9 at 12 kHz;
/// the tests' autocorrelation `PitchMeasure` reads a pure 7040 Hz sine
/// +4.6 cents sharp, which is the "+4 cents" earlier notes gave).
inline double ladderPitchTrim(double k) GDSP_NONBLOCKING {
    constexpr double kCentsToG = 0.69314718055994531 / 1200.0;  // ln 2 / 1200: cents -> g ratio - 1
    constexpr double kA = 11.5 * kCentsToG, kB = -3.9 * kCentsToG;
    if (k <= 4.0) { return 1.0; }
    const double e = k - 4.0;
    return 1.0 + e * (kA + kB * e);
}

/// Oscillation make-up at feedback k and stage headroom h: 1 up to the
/// oscillation point, then linear in k to H0 / h at RES 20 (k = 5), H0 =
/// `LadderState::kMakeupRef`. The oscillation level is h times a function
/// of k, so H0 / h holds RES 20 at one level at every DRIVE (-12.4 dBFS
/// LP 24 with the output gain; the old extra +3.5 dB, which lifted the
/// passband too, is gone: final review). `LadderState::tick` divides its
/// input by it and multiplies its outputs by it, so a passband tone passes
/// at its level (exactly, while the ladder is linear) and only the
/// self-oscillation, which has no input, is lifted. That is the ladder at
/// headroom h m: above the oscillation point the stage headroom fades
/// back to H0 towards RES 20 (since ladder fatness Task 1 also at DRIVE 0,
/// where h = 1.2 and H0 = 1.75). It scales the outputs, not the feedback,
/// so it cannot make the loop self-sustain.
inline double ladderMakeup(double k, double h, double h0) GDSP_NONBLOCKING {
    if (k <= 4.0) { return 1.0; }
    return 1.0 + (h0 / h - 1.0) * std::fmin(k - 4.0, 1.0);
}

/// tanh(x) / x for the ladder's output pivots (y1...y4): the [7/6] Pade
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
/// tick evaluates five: a libm tanh on u (the first stage's input, the
/// feedback sum, so the loop saturator) and the rational `ladderPivot` on
/// y1...y4. H comes from DRIVE (`ladderHeadroom`).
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
/// the undriven oscillation, and a loud input still bends it.
///
/// BASS (filter character Task 3, research B1 + B3): `tick` takes the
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
    /// RES 20: the pre-F2 1.75, not `kHeadroom0`, so above the oscillation
    /// point the hotter stages fade back out and the RES 20 oscillation
    /// keeps its level (-12.4 dBFS LP 24 with the output gain; at
    /// `kHeadroom0` it fell to -15.7, and an oscillating LADDER HP 24 ->
    /// SVF switch dipped -3.3 dB, over the -3 dB handover bar; now -0.65).
    /// A held 0 dBFS tone at RES 20 reads +0.83 dB re input (bar +1).
    static constexpr double kMakeupRef = 1.75;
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
    /// BASS 0 floor b0 (research B3): the share of k that boosts the loop
    /// input at every BASS. (1 + 4 b0) / 5 at k = 4 is -7.6 dB (measured
    /// -7.54 dB at 100 Hz, FREQ 1000, RES 16.5), inside the spec's -8 dB at
    /// the oscillation point with a margin: b0 = 0.25 is exactly -8 dB at
    /// DC, and the analog model reads -7.85 at FREQ / 10.
    static constexpr double kBassFloor = 0.27;

    double s[4] = {0, 0, 0, 0};
    double sig[5] = {1, 1, 1, 1, 1};  // tanh(v/H) / (v/H) of u, y1...y4: the pivot gains

    LadderOut tick(double xin0, double g0, double k, double h) GDSP_NONBLOCKING {
        const double g = g0 * ladderPitchTrim(k);
        // Oscillation make-up (`ladderMakeup`): in / m, out x m.
        const double m = ladderMakeup(k, h, kMakeupRef);
        const double xin = xin0 / m;
        const double ih = 1.0 / h;
        double u = 0, y1 = 0, y2 = 0, y3 = 0, y4 = 0;
        for (int pass = 0; pass < 2; ++pass) {
            if (pass == 1) {
                sig[0] = tanhXdX(u * ih);
                sig[1] = ladderPivot(y1 * ih);
                sig[2] = ladderPivot(y2 * ih);
                sig[3] = ladderPivot(y3 * ih);
                sig[4] = ladderPivot(y4 * ih);
            }
            // Stage i: y_i = a_i y_{i-1} + c_i, a_i = g si / (1 + g so_i),
            // c_i = s_i / (1 + g so_i).
            const double d1 = 1.0 / (1.0 + g * (1.0 - kOutSat + kOutSat * sig[1]));
            const double d2 = 1.0 / (1.0 + g * (1.0 - kOutSat + kOutSat * sig[2]));
            const double d3 = 1.0 / (1.0 + g * (1.0 - kOutSat + kOutSat * sig[3]));
            const double d4 = 1.0 / (1.0 + g * (1.0 - kOutSat + kOutSat * sig[4]));
            const double a1 = g * sig[0] * d1, a2 = g * sig[1] * d2, a3 = g * sig[2] * d3, a4 = g * sig[3] * d4;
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
        return {m * sig[0] * u, m * y1, m * y2, m * y3, m * y4};
    }
    void reset() GDSP_NONBLOCKING {
        for (int i = 0; i < 4; ++i) { s[i] = 0; }
        for (int i = 0; i < 5; ++i) { sig[i] = 1; }
    }
    bool finite() const GDSP_NONBLOCKING {
        return std::isfinite(s[0]) && std::isfinite(s[1]) && std::isfinite(s[2]) && std::isfinite(s[3]) &&
               std::isfinite(sig[0]);
    }
};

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

/// Type output from the pole mixes (research 2.6), slope 12 or 24, at
/// loop feedback k. `bassK` = k (b0 + (1 - b0) BASS) lifts the NOTCH's
/// low side (the LP's DC boost, so NOTCH keeps the same BASS 0 floor).
float ladderSelect(int type, int slope, const LadderOut &o, double k, double bassK) GDSP_NONBLOCKING;

} // namespace gdsp
