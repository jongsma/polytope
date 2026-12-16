#include "Scream.h"
#include "PortableMath.h"

namespace gdsp {

namespace {
/// tanh(x) / x in single precision: a pivot gain only steers the
/// linearisation (the solve and the state stay double), and float tanh
/// costs half of double tanh. The portable float tanh (portable libm
/// follow-up Task 10) measured within 3 ns per stereo frame of libm's
/// here (a CLIP 24 filter loop at -Os, DRIVE 0.5: 212 against 214 ns at
/// RES 2, 253 against 250 at RES 20).
double tanhXdXf(double x) GDSP_NONBLOCKING {
    const float xf = float(x);
    if (std::fabs(xf) < 1e-3f) { return double(1.0f - xf * xf / 3.0f); }
    return double(portableTanhScalar(xf) / xf);
}

/// tanh(x) / x in single precision for the DIODE loop saturator, without
/// libm: the [9/10] Pade approximant of tanh (Lambert's continued fraction
/// to the term 19) up to |x| = 5.5, relative error under 4e-7 in float;
/// beyond, (e^2x - 1) / ((e^2x + 1) |x|) from `fastExp2` (tanh within 3e-5
/// of 1 there); 1 / |x| from |x| = 9. The screaming loop
/// takes it on every tick. libm's tanh, or a Pade valid only to 2.5 with
/// that fallback, branch on the argument's size where the RES 20 scream
/// crosses it every cycle: the mispredictions cost about 30 ns per stereo
/// frame (7 %). The wide Pade leaves the branch to loud hits.
double tanhXdXfast(double x) GDSP_NONBLOCKING {
    const float xf = float(x);
    const float s = xf * xf;
    if (s <= 30.25f) {
        // N / D over 654729075: N = 654729075 + 91891800 s + 2837835 s^2 + 25740 s^3 + 55 s^4,
        // D = 654729075 + 310134825 s + 18918900 s^2 + 315315 s^3 + 1485 s^4 + s^5.
        // Estrin's scheme (pairs in s, then s^2): the pivot is on the
        // tick's critical path, so the shorter dependency chain matters.
        const float s2 = s * s;
        const float n = (1.0f + 0.14035088f * s) + s2 * ((4.3343655e-3f + 3.9313971e-5f * s) + s2 * 8.4004213e-8f);
        const float d = (1.0f + 0.47368422f * s) +
                        s2 * ((2.8895769e-2f + 4.8159616e-4f * s) + s2 * (2.2681138e-6f + 1.5273494e-9f * s));
        return double(n / d);
    }
    const float a = std::fabs(xf);
    if (a >= 9.0f) { return double(1.0f / a); }
    const float e = fastExp2(2.8853900817779268f * a);  // e^(2 |x|)
    return double((e - 1.0f) / ((e + 1.0f) * a));
}

/// f(x) / x of the rational soft clipper f(x) = x (27 + x^2) / (27 + 9 x^2)
/// up to |x| = 3 and sign(x) beyond: it reaches 1 with zero slope at
/// |x| = 3, and stays within 0.024 of tanh (largest near |x| 1.6). Not
/// tanh itself, a tanh-like diode curve. The DIODE stages use it: four per
/// tick on the critical path, where a division is far cheaper than a
/// libm tanh (DIODE tick 84 ns per stereo pair against 108 with tanhf).
double softXdX(double x) GDSP_NONBLOCKING {
    const double x2 = x * x;
    if (x2 >= 9.0) { return 1.0 / std::fabs(x); }
    return (27.0 + x2) / (27.0 + 9.0 * x2);
}

/// The rational soft clipper at knee h: h f(v / h), f(x) = x softXdX(x).
double softSat(double v, double h) GDSP_NONBLOCKING { return v * softXdX(v / h); }

/// CLIP's knees open with FREQ, by 1 + kClipKneeG g^2 (g the integrator
/// gain the tick receives, `clipG`: at RES 20 about +0.2 % at 1 kHz, +9 %
/// at 7 kHz, x 1.9 at 19 kHz). The
/// hot knees clip a bright input hard near Nyquist, where the clipped
/// harmonics fold: a 12 kHz tone at DRIVE 1 through FREQ 19 kHz, RES 10
/// read -43.3 dB of aliasing (bar -45; the drive stage alone reads about
/// -49 there, and 4x oversampling is out of scope). With the opening it
/// reads -46.1; the resonance's own tone at FREQ up to 7 kHz is barely
/// touched, and `clipOutAtt` takes the level change back above the
/// oscillation point.
constexpr double kClipKneeG = 2.5;
constexpr double kClipOscK = 2.0 / (1.0 - ClipState::kBeta);  // kClipK0, needed above its definition

/// Clipper gain f(v) / v of the CLIP feedback amplifier: H tanh(v / H)
/// with a different knee H on each half (asymmetric diode pair), the
/// knees scaled by m (`clipKneeScale`, the FREQ opening).
double clipGain(double v, double m) GDSP_NONBLOCKING {
    return tanhXdXf(v / (m * (v >= 0.0 ? ClipState::kHeadPos : ClipState::kHeadNeg)));
}
} // namespace

double ClipState::forward(double x) GDSP_NONBLOCKING { return softSat(x, x >= 0.0 ? kFwdPos : kFwdNeg); }

double DiodeState::input(double x) GDSP_NONBLOCKING { return softSat(x, kInputHeadroom); }

ScreamOut ClipState::tick(double xd, double g, double k, double bass) GDSP_NONBLOCKING {
    const double x = forward(xd);
    const double open = kClipKneeG * g * g;
    const double m = clipKneeScale(k) * (1.0 + open);
    const double b = 1.0 / (1.0 + g);
    const double G = g * b;
    const double bk = kBeta * k;
    const double xin = x * (1.0 + bass * bk);
    // LP1 is outside the loop. The feedback high-pass of z = sig k y is
    // b (z - sh); the second stage's input v = y1 + hp - beta k y and
    // y = G v + b s2 give y in closed form for a held sig.
    const double y1 = G * xin + b * s1;
    const double rest = G * (y1 - b * sh) + b * s2;
    double y = 0, z = 0, v = 0;
    for (int pass = 0; pass < 2; ++pass) {
        if (pass == 1) { sig = clipGain(k * y, m); }
        // Positive for every k the map reaches at any FREQ (k < 7.5 with
        // sig = 1 at 0.45 fs); the floor only guards hostile ramps.
        const double den = std::fmax(1.0 - G * b * sig * k + G * bk, 0.05);
        y = rest / den;
        z = sig * k * y;
        v = y1 + b * (z - sh) - bk * y;
    }
    s1 = 2.0 * y1 - s1;
    sh = 2.0 * (G * z + b * sh) - sh;
    s2 = 2.0 * y - s2;
    yLast = y;
    vLast = v;
    // The output attenuation that flattens the FREQ opening's scream level
    // (`clipOutAtt`): every node, so every type's mix scales alike; the
    // state keeps the loop's own units (the seeds convert, `seedTap`).
    if (k <= kClipOscK) { return {xin, v, y, 0.0, 0.0}; }
    const double a = clipOutAtt(k, g);
    return {a * xin, a * v, a * y, 0.0, 0.0};
}

void ClipState::seed(double lp, double bp, double k) GDSP_NONBLOCKING {
    reset();
    const double w02 = 1.0 + kBeta * k, w0 = std::sqrt(w02);
    const double zk = std::fmin(k, 2.0 + kBeta * k);  // clipped feedback gain: k, or the sustaining one
    // At s = j w0: s y = w0 bp, 1 / (1 + s) y = (lp - w0 bp) / (1 + w0^2).
    s2 = lp;
    yLast = lp;
    vLast = lp + w0 * bp;
    sh = zk * (lp - w0 * bp) / (1.0 + w02);
}

void ClipState::readSeed(double &lp, double &bp, double k) const GDSP_NONBLOCKING {
    lp = yLast;
    bp = (vLast - yLast) / std::sqrt(1.0 + kBeta * k);  // y' = v - y in the prototype: s y = w0 bp
}

ScreamOut DiodeState::tick(double xin, double g, double k, double invLoopH) GDSP_NONBLOCKING {
    // Stage i (TPT): y_i = s_i + a_i (y_{i-1} - y_i) - a_{i+1} (y_i - y_{i+1}),
    // a_i = g sig_i with the stage gains of the previous sample. Eliminated
    // from the bottom without divisions: y4 = (N4 + a4 y3) / D4,
    // y3 = (N3 + a3 D4 y2) / D3, y2 = (N2 + a2 D3 y1) / D2,
    // y1 = (N1 + a1 D2 u) / D1, so y4 = E + F u with F = a1 a2 a3 a4 / D1.
    const double a1 = g * sig[1], a2 = g * sig[2], a3 = g * sig[3], a4 = g * sig[4];
    const double D4 = 1.0 + a4;
    const double D3 = D4 * (1.0 + a3 + a4) - a4 * a4;
    const double D2 = D3 * (1.0 + a2 + a3) - a3 * a3 * D4;
    const double D1 = D2 * (1.0 + a1 + a2) - a2 * a2 * D3;
    const double N3 = D4 * s[2] + a4 * s[3];
    const double N2 = D3 * s[1] + a3 * N3;
    const double N1 = D2 * s[0] + a2 * N2;
    const double p34 = D3 * D4, p234 = D2 * p34;
    const double iD = 1.0 / (D1 * p234);  // 1 / (D1 D2 D3 D4): every reciprocal from one division
    const double i1 = iD * p234, i2 = iD * D1 * p34, i3 = iD * D1 * D2 * D4, i4 = iD * D1 * D2 * D3;
    const double c1 = a1 * D2 * i1, c2 = a2 * D3 * i2, c3 = a3 * D4 * i3, c4 = a4 * i4;
    // The zero-u solution z_i, then y4 = E + F u.
    const double z1 = N1 * i1;
    const double z2 = N2 * i2 + c2 * z1;
    const double z3 = N3 * i3 + c3 * z2;
    const double E = s[3] * i4 + c4 * z3;
    const double F = c4 * c3 * c2 * c1;
    // The loop u = sig0 (xin - k y4): solved with the previous sample's
    // loop gain, which is then re-evaluated there and solved again (the
    // ladder's corrector pass, on the loop saturator only: it sets the
    // scream; the stage gains lag a sample, which their headroom makes
    // harmless).
    const double drive = xin - k * E;
    const double u1 = sig[0] * drive / (1.0 + sig[0] * k * F);
    sig[0] = tanhXdXfast((drive - k * F * u1) * invLoopH);
    const double u = sig[0] * drive / (1.0 + sig[0] * k * F);
    const double y1 = z1 + c1 * u;
    const double y2 = z2 + c2 * (y1 - z1);
    const double y3 = z3 + c3 * (y2 - z2);
    const double y4 = E + c4 * (y3 - z3);
    sig[1] = softXdX((u - y1) / kStageHeadroom);
    sig[2] = softXdX((y1 - y2) / kStageHeadroom);
    sig[3] = softXdX((y2 - y3) / kStageHeadroom);
    sig[4] = softXdX((y3 - y4) / kStageHeadroom);
    s[0] = 2.0 * y1 - s[0];
    s[1] = 2.0 * y2 - s[1];
    s[2] = 2.0 * y3 - s[2];
    s[3] = 2.0 * y4 - s[3];
    return {u, y1, y2, y3, y4};
}

namespace {
constexpr double kDiodeW2 = 10.0 / 7.0;             // w_r^2
constexpr double kDiodeK0 = 901.0 / 49.0;           // |L(j w_r)|: DIODE self-oscillates from here
} // namespace

void DiodeState::seed(double lp, double bp, double k) GDSP_NONBLOCKING {
    reset();
    const double w = kDiodeW, w2 = kDiodeW2;
    s[3] = lp;
    s[2] = lp + w * bp;
    s[1] = (1.0 - w2) * lp + 3.0 * w * bp;
    s[0] = (1.0 - 5.0 * w2) * lp + w * (6.0 - w2) * bp;
    if (k > kDiodeK0) { sig[0] = kDiodeK0 / k; }
}

void DiodeState::readSeed(double &lp, double &bp) const GDSP_NONBLOCKING {
    lp = s[3];
    bp = (s[2] - s[3]) / kDiodeW;
}

namespace {
constexpr double kClipK0 = 2.0 / (1.0 - ClipState::kBeta);  // CLIP self-oscillates from here (c1 = 0)
// Native RES laws (research 3.5, controller ruling on Task 1): the native
// slope's small-signal prominence (peak at FREQ over the passband at
// FREQ / 10; BASS's full-band boost scales both alike) follows these
// targets in dB, linear in RES between them, and k is its closed-form
// inverse. RES 0.5 is prominence 0.5 (-6 dB) on both: CLIP's k = 0 (Q 0.5),
// DIODE's existing RES 0.5 point k = (K0 - 2) / 3 = 5.46. DIODE at k = 0
// is not a usable bottom: its coupled poles spread so far that FREQ sits
// 25 dB under the passband and FREQ / 10 is already -3.8 dB, so FREQ
// would stop meaning the corner. One k per voicing for every type and
// slope; the type levels come from output gains.
constexpr double kClipLawP05 = -6.020599913279624;  // 20 log10(0.5)
constexpr double kClipLawP5 = 3.0, kClipLawP10 = 7.6, kClipLawP15 = 18.0;
constexpr double kDiodeLawP05 = -6.020599913279624;  // 20 log10(0.5)
constexpr double kDiodeLawP5 = 2.7, kDiodeLawP10 = 6.9, kDiodeLawP15 = 20.0;
constexpr double kLawTop = 15.0;      // last table point: linear k from here to the oscillation point
constexpr double kOscStart = 16.5;    // RES where k reaches the oscillation point (bar 16...17.5)
// k at RES 20 over the oscillation point: how hard the scream drives its
// saturator. Higher is rougher and louder.
// The scream's tone depends on this ratio only (a loop with no input is
// homogeneous: its knee scales the level, not the shape).
// CLIP: 1.3 (filter character Task 4; was 1.12) clears research 3.2's
// RES 20 bars: H2 -24.8 / H3 -26.9 dB re the fundamental at 440 Hz
// (1.12: -30.9 / -33.5); it detunes -23.5 cents, which the trim takes.
constexpr double kClipTop = 1.3;
// DIODE: the four coupled poles filter the saturator's harmonics, so H3
// grows slowly with overdrive (3.0: -35.4 dB, 4.0: -34.5, 5.0: -34.1, at
// -59 / -67 cents of detune): H3 is insensitive to overdrive with this
// topology, so research 3.3's -32 is out of reach (spec Results); 3.0
// clears the roughness bar (the ladder's -51.2 + 15).
constexpr double kDiodeTop = 3.0;
// Pitch trims at RES 20 (linear in k from the oscillation point, so 1
// below it). The saturated scream's harmonics pull its pitch flat, by a
// fixed amount at a given overdrive: CLIP -23.5 cents up to 1760 Hz,
// -29 at 7040 (filter character Task 4, overdrive 1.3), so a fixed trim
// leaves 7040 Hz about -5 cents (bar 25).
constexpr double kClipTrimCents = 24.0;
// DIODE: the stage diodes (headroom 12) detune the scream by an amount
// that falls with FREQ (the stages' lagged gains and the bilinear map):
// -68.6 / -65.2 / -54.3 / -19.3 / +18.6 cents at 110 / 1000 / 3000 /
// 7040 / 10000 Hz untrimmed. The trim in cents is a quadratic in the
// bilinear gain g (fitted on 110...10000 Hz, residual under 1 cent),
// with g clamped at kDiodeTrimGMax (12 kHz) so it does not extrapolate.
constexpr double kDiodeTrimC0 = 69.0, kDiodeTrimC1 = -94.0, kDiodeTrimC2 = -381.5;
constexpr double kDiodeTrimGMax = 0.4555;  // tan(pi 12000 / 88200)
// Loop knee scales at RES 20 (`clipKneeScale`, `diodeKneeScale`; 1 up to
// the oscillation point, linear in k above it): research C2 / D3's make-up
// gains, moved onto the knees. The hot knees (CLIP 1.25 / 1.9, DIODE loop
// 3.5) put the screams at -10.7 / -15.4 dBFS; scaled, they sit at -6.6 /
// -9.3 dBFS at RES 20 (research -10...-4), and the passband and a kick
// keep their level above the oscillation point, which an output make-up
// would lift by up to 6 dB.
constexpr double kClipKneeTop = 1.6;
constexpr double kDiodeKneeTop = 2.0;
// DIODE HP 24: numerator s^4 + 3 s^3 (gentle near the corner like the
// ladder's own LP slope) times 1.15 (+1.2 dB): with the pure s^4 the
// coupled ladder's slow transition leaves 4 x FREQ 3.3 dB under the SVF
// 24 at RES 0.707; this holds it at -0.6 dB with +1.2 dB at the top.
constexpr double kDiodeHpA = 3.0;
constexpr double kDiodeHpGain = 1.15;
// DIODE NOTCH numerator (s^2 + w_r^2)(s^2 + c s + B): c matches the SVF 24
// pair at 4 x FREQ (RES 0.707); B = (1 + bassK) / w_r^2 holds the low side
// (bassK = k (b0 + (1 - b0) BASS), the LP's DC boost).
constexpr double kDiodeNotchC = 5.4;
// BP gain floors (in each voicing's peak-normalising gain, c1 for CLIP
// over w0, K0 - k for DIODE over K0): a self-oscillating BP sits about
// 26 dB under LP, as on the SVF (-37.7 against -11.7 dBFS) and the ladder.
constexpr double kClipBpFloor = 0.028;
constexpr double kDiodeBpFloor = 0.0028;
// Self-oscillation trims (gain at RES 20, ramped from 1 at the oscillation
// point like the ladder's): the HP and NOTCH mixes carry the loop's
// clipped drive node u, so above self-oscillation they pass the scream's
// harmonics at full size. Without them CLIP HP screamed at -2.5 dBFS,
// DIODE HP at +7.0 and DIODE NOTCH at +5.7 (LP: -7.5 / -10.7). The trims
// bring HP to the LP level and DIODE NOTCH to about the ladder NOTCH's
// (-22 dBFS: the notch removes the fundamental, the harmonics remain).
// Below the oscillation point they are exactly 1.
constexpr double kClipHpOscGain = 0.56;
// CLIP NOTCH carries -c1 (y1 - y2), and c1 goes negative above the
// oscillation point: with the scream's overdrive at 1.3 (filter character
// Task 4) it read -8.3 dBFS against LP's -6.6; the trim puts it under LP.
constexpr double kClipNotchOscGain = 0.4;
constexpr double kDiodeHpOscGain = 0.13;
constexpr double kDiodeNotchOscGain = 0.041;

// DIODE 12 (spec "Slopes": a 2-pole tap or mix of the ladder). With the
// stage numerators n_i (Y_i / U = n_i / L: n1 = s^3 + 5 s^2 + 6 s + 1,
// n2 = s^2 + 3 s + 1, n3 = s + 1, n4 = 1, and u carries L) any numerator
// up to s^4 is a mix of (u, y1...y4):
//   LP 12    (y2 + y4) / 2           = (n2 + 1) / 2 = 1 + 1.5 s + 0.5 s^2
//   HP 12    u - 2 y1 - 4 y2 + 14 y3 - 9 y4 = s^2 (s^2 + 5 s + 1)
//   BP 12    y1 - 2 y2 + y3          = s n2            (the ladder's p1 - p2 form)
//   NOTCH 12 (s^2 + w_r^2)(s^2 + c s + B), as DIODE 24's with its own c.
// The numerators' size at the resonance, |N(j w_r)|, sets each one's
// self-oscillation level (the scream at y4 times |N|): LP 12 1.816 and
// HP 12 8.559 (their oscillation trims below), BP 12 w_r |n2| = 4.316
// (its output gain divides by it, `kDiodeBp12N`).
// LP 12 is the mean of stages 2 and 4, not the second stage alone (the
// ladder's LP 12 is its p2): y2 is 3.6 x y4 at the resonance, and a kick
// through RES 16 (resonant, untrimmed) peaked at 2.24 against the 2.0 bar;
// the mean peaks at 1.44, and above FREQ it follows the SVF 12 closer
// (+0.4 dB at 2 x FREQ against +2.2) for +3.6 dB at FREQ / 2 (y2: +2.0)
// at RES 0.707. HP 12's s^2 + 5 s + 1 (rather than the ladder-like n2)
// holds the SVF 12 HP at 4 x FREQ within 0.05 dB at RES 0.707 with no
// output gain.
constexpr double kDiodeBp12N = kDiodeW * 3.611207045647011;  // w_r |n2(j w_r)|
// NOTCH 12 width: matches the SVF 12 notch at FREQ / 10 and 4 x FREQ
// at RES 0.707 (worst 0.18 dB, at 88.2 kHz).
constexpr double kDiodeNotchC12 = 5.57;
// Self-oscillation trims of the 12 dB mixes (gain at RES 20, ramped from 1
// at the oscillation point, as the ladder's LP 12 / HP 12 trim). LP 12 is
// |N| = 1.82 x the 24 dB output at the scream, so 1 / |N| puts it at
// DIODE 24's level; HP 12 (|N| 8.6, and it carries the clipped drive node
// u) and NOTCH 12 (DIODE 24 NOTCH's trim) measured -11.0 and -21.9 dBFS
// at 440 Hz against LP 12's -10.8.
constexpr double kDiodeLp12OscGain = 0.55;
constexpr double kDiodeHp12OscGain = 0.1;
constexpr double kDiodeNotch12OscGain = 0.041;

/// Trim at feedback k for a gain `atTop` at RES 20: 1 / (1 + (1 / atTop - 1) t),
/// t = 0 at the oscillation point and 1 at RES 20; 1 below it.
double oscTrim(double k, double kOsc, double kTop, double atTop) GDSP_NONBLOCKING {
    if (k <= kOsc) { return 1.0; }
    return 1.0 / (1.0 + (1.0 / atTop - 1.0) * (k - kOsc) / (kTop - kOsc));
}

/// g multiplier of the pitch trim at feedback k; `atTop` = 2^(cents / 1200) - 1,
/// precomputed (`kClipTrim`, `kDiodeTrim`).
double pitchTrim(double k, double kOsc, double kTop, double atTop) GDSP_NONBLOCKING {
    if (k <= kOsc) { return 1.0; }
    return 1.0 + atTop * (k - kOsc) / (kTop - kOsc);
}
// The trims' g ratios at RES 20, computed once at load (not per sample).
// 2^(kClipTrimCents / 1200) as Darwin libm gives it (portable libm
// follow-up, ruling 5: the literal is the authority; PortableLiteralTests
// pins it to libm and the portable exp2).
// portable-literal: screamClipTrimExp2
constexpr double kClipTrimRatio = std::bit_cast<double>(0x3FF0392D9352AD75ull);
static_assert(std::bit_cast<uint64_t>(kClipTrimCents / 1200.0) == 0x3F947AE147AE147Bull);
const double kClipTrim = kClipTrimRatio - 1.0;

/// DIODE's trim ratio at RES 20 for bilinear gain g: 2^(cents / 1200) - 1
/// to second order (0.05 cents at 69 cents).
double diodeTrimAtTop(double g) GDSP_NONBLOCKING {
    const double gc = std::fmin(g, kDiodeTrimGMax);
    const double x = (kDiodeTrimC0 + gc * (kDiodeTrimC1 + gc * kDiodeTrimC2)) * (0.69314718055994531 / 1200.0);
    return x * (1.0 + 0.5 * x);
}

/// CLIP: the k whose Q = sqrt(1 + beta k) / (2 - (1 - beta) k) is q, the
/// root of a^2 q^2 k^2 - (4 a q^2 + beta) k + 4 q^2 - 1 = 0 with c1 > 0
/// (a = 1 - beta); q 0.5 gives k = 0.
double clipLawK(double q) GDSP_NONBLOCKING {
    const double a = 1.0 - ClipState::kBeta, be = ClipState::kBeta;
    const double A = a * a * q * q, B = 4.0 * a * q * q + be, C = 4.0 * q * q - 1.0;
    return (B - std::sqrt(std::fmax(B * B - 4.0 * A * C, 0.0))) / (2.0 * A);
}

/// k of the voicing's law at RES q (0.5...15), clamped to [0, kOsc].
double lawK(bool diode, double q) GDSP_NONBLOCKING {
    if (diode) {
        const double p = portablePowD(10.0, resLawProminenceDb(q, kDiodeLawP05, kDiodeLawP5, kDiodeLawP10,
                                                            kDiodeLawP15) / 20.0);
        return std::fmin(std::fmax((kDiodeK0 * p - 1.0) / (1.0 + p), 0.0), kDiodeK0);
    }
    const double p = portablePowD(10.0, resLawProminenceDb(q, kClipLawP05, kClipLawP5, kClipLawP10, kClipLawP15) / 20.0);
    return std::fmin(std::fmax(clipLawK(p), 0.0), kClipK0);
}

// Each law's k at its last table point (`kLawTop`), where the linear run to
// the oscillation point starts: computed once at load, not per block.
const double kDiodeLawEnd = lawK(true, kLawTop);
const double kClipLawEnd = lawK(false, kLawTop);
} // namespace

double clipKneeScale(double k) GDSP_NONBLOCKING {
    return pitchTrim(k, kClipK0, kClipK0 * kClipTop, kClipKneeTop - 1.0);
}

double clipOutAtt(double k, double g) GDSP_NONBLOCKING {
    if (k <= kClipK0) { return 1.0; }
    return 1.0 / (1.0 + kClipKneeG * g * g * std::fmin((k - kClipK0) / (kClipK0 * kClipTop - kClipK0), 1.0));
}

double diodeKneeScale(double k) GDSP_NONBLOCKING {
    return pitchTrim(k, kDiodeK0, kDiodeK0 * kDiodeTop, kDiodeKneeTop - 1.0);
}

double clipG(double g, double k) GDSP_NONBLOCKING {
    return g / std::sqrt(1.0 + ClipState::kBeta * k) * pitchTrim(k, kClipK0, kClipK0 * kClipTop, kClipTrim);
}

double diodeG(double g, double k) GDSP_NONBLOCKING {
    if (k <= kDiodeK0) { return g / kDiodeW; }
    return g / kDiodeW * pitchTrim(k, kDiodeK0, kDiodeK0 * kDiodeTop, diodeTrimAtTop(g));
}

float screamFeedback(int voice, float res) GDSP_NONBLOCKING {
    const double q = std::fmin(std::fmax(double(res), 0.5), 20.0);
    const bool diode = voice == GDSP_FILTER_VOICE_DIODE;
    const double kOsc = diode ? kDiodeK0 : kClipK0;
    const double kTop = kOsc * (diode ? kDiodeTop : kClipTop);
    if (q <= kLawTop) { return float(lawK(diode, q)); }
    if (q <= kOscStart) {
        const double kLawEnd = diode ? kDiodeLawEnd : kClipLawEnd;
        return float(kLawEnd + (kOsc - kLawEnd) * (q - kLawTop) / (kOscStart - kLawTop));
    }
    const double t = (q - kOscStart) / (20.0 - kOscStart);
    return float(kOsc + (kTop - kOsc) * t * t);
}

namespace {
/// The free-ring table (design B): RES points, CLIP and DIODE amplitudes.
constexpr double kRingRes[5] = {16.5, 17.0, 17.6, 18.5, 20.0};
constexpr double kClipRing[5] = {0.0, 0.076, 0.170, 0.328, 0.662};
constexpr double kDiodeRing[5] = {0.0, 0.076, 0.172, 0.320, 0.582};

double freeRing(const double *ys, float res) GDSP_NONBLOCKING {
    const double q = double(res);
    if (!(q > kRingRes[0])) { return 0.0; }
    if (q >= kRingRes[4]) { return ys[4]; }
    int i = 0;
    while (q > kRingRes[i + 1]) { ++i; }
    return ys[i] + (q - kRingRes[i]) / (kRingRes[i + 1] - kRingRes[i]) * (ys[i + 1] - ys[i]);
}
} // namespace

double clipFreeRing(float res) GDSP_NONBLOCKING { return freeRing(kClipRing, res); }
double diodeFreeRing(float res) GDSP_NONBLOCKING { return freeRing(kDiodeRing, res); }

namespace {
/// DIODE NOTCH (s^2 + w_r^2)(s^2 + c s + B) in the stage basis.
double diodeNotch(const ScreamOut &o, double c, double bassK) GDSP_NONBLOCKING {
    const double w = kDiodeW2;
    const double B = (1.0 + bassK) / w;
    const double m = B + w;
    return o.u + (c - 7.0) * o.y1 + (20.0 - 5.0 * c + m) * o.y2 + (-28.0 + 9.0 * c - 3.0 * m + c * w) * o.y3 +
           (14.0 - 5.0 * c + 2.0 * m - c * w + B * w) * o.y4;
}

/// DIODE 12 mixes (see the DIODE 12 constants).
float diode12Select(int type, const ScreamOut &o, double k, double bassK) GDSP_NONBLOCKING {
    const double kTop = kDiodeK0 * kDiodeTop;
    switch (type) {
    case GDSP_FILTER_HP:
        return float(oscTrim(k, kDiodeK0, kTop, kDiodeHp12OscGain) *
                     (o.u - 2.0 * o.y1 - 4.0 * o.y2 + 14.0 * o.y3 - 9.0 * o.y4));
    case GDSP_FILTER_BP:
        return float(std::fmax(kDiodeK0 - k, kDiodeBpFloor * kDiodeK0) / kDiodeBp12N * (o.y1 - 2.0 * o.y2 + o.y3));
    case GDSP_FILTER_NOTCH:
        return float(oscTrim(k, kDiodeK0, kTop, kDiodeNotch12OscGain) * diodeNotch(o, kDiodeNotchC12, bassK));
    default: return float(oscTrim(k, kDiodeK0, kTop, kDiodeLp12OscGain) * 0.5 * (o.y2 + o.y4));
    }
}
} // namespace

float screamSelect(int voice, int slope, int type, const ScreamOut &o, double k, double bassK) GDSP_NONBLOCKING {
    if (voice == GDSP_FILTER_VOICE_DIODE) {
        if (slope != GDSP_FILTER_SLOPE_24) { return diode12Select(type, o, k, bassK); }
        switch (type) {
        case GDSP_FILTER_HP:
            // (s^4 + 3 s^3) in the stage basis.
            return float(kDiodeHpGain * oscTrim(k, kDiodeK0, kDiodeK0 * kDiodeTop, kDiodeHpOscGain) *
                         (o.u - 4.0 * o.y1 + 5.0 * o.y2 - o.y3 - o.y4));
        case GDSP_FILTER_BP:
            return float(std::fmax(kDiodeK0 - k, kDiodeBpFloor * kDiodeK0) / kDiodeW2 *
                         (o.y2 - 3.0 * o.y3 + 2.0 * o.y4));
        case GDSP_FILTER_NOTCH:
            return float(oscTrim(k, kDiodeK0, kDiodeK0 * kDiodeTop, kDiodeNotchOscGain) *
                         diodeNotch(o, kDiodeNotchC, bassK));
        default: return float(o.y4);
        }
    }
    const double c1 = 2.0 - (1.0 - ClipState::kBeta) * k;
    const double w02 = 1.0 + ClipState::kBeta * k;
    switch (type) {
    case GDSP_FILTER_HP:
        return float(oscTrim(k, kClipK0, kClipK0 * kClipTop, kClipHpOscGain) * (o.u - c1 * o.y1 + (c1 - w02) * o.y2));
    case GDSP_FILTER_BP: {
        const double floor = kClipBpFloor * std::sqrt(w02);
        return float(std::fmax(c1, floor) * (o.y1 - o.y2));
    }
    case GDSP_FILTER_NOTCH:
        return float(oscTrim(k, kClipK0, kClipK0 * kClipTop, kClipNotchOscGain) * (o.u - c1 * (o.y1 - o.y2)));
    default: return float(o.y2);
    }
}

} // namespace gdsp

// Type and slope are accepted and ignored: one k per voicing (`kIsPerEngine`).
extern "C" float gdsp_debug_scream_feedback(int32_t voice, float res, int32_t, int32_t) {
    return gdsp::screamFeedback(voice, res);
}

// Test probe: the free-ring cap for a voice (GDSP_FILTER_VOICE_*) at RES.
extern "C" float gdsp_debug_scream_free_ring(int32_t voice, float res) {
    return float(voice == GDSP_FILTER_VOICE_DIODE ? gdsp::diodeFreeRing(res) : gdsp::clipFreeRing(res));
}
