#pragma once
#include <bit>
#include <cmath>
#include <cstdint>
#include "PortableMath.h"

// Portable double-precision exp, exp2, natural log, log1p and pow (portable
// libm follow-up, plan docs/plans/2026-12-15-portable-libm-followup-plan.md,
// Task 2, rulings 6 and 7, R-2 and R-3), and sin, cos, tan, tanh and atan2
// (Task 3, R-4). For the FX sites that work in
// double (the knob table, the trigger envelopes, the filter's coefficient
// and ADAA paths, Pitch-Shift, the Waveguide delay). Included at the end of
// PortableMath.h, so every site includes one header.
//
// No libm call but the IEEE-exact std::floor and std::fabs, no Apple
// routine, every constant a bit pattern: the same bits on any IEEE-754
// platform under PortableMath.h's preconditions (binary64 doubles, each
// operation rounded once, FLT_EVAL_METHOD 0, no contraction into fused
// multiply-adds: -ffp-contract=off).
//
//   exp     n = round(x / ln 2); Cody-Waite r = (x - n ln2Hi) - n ln2Lo
//           (n ln2Hi exact), carried as r + rLo (the subtraction's error,
//           by TwoSum); e^r by expCoreD; times 2^n
//   exp2    n = round(x), r = x - n in [-0.5, 0.5] (exact); r ln 2 as an
//           exact product p + pLo (Dekker, Veltkamp split) plus r times
//           ln 2's tail; e^(p + pLo) by expCoreD; times 2^n
//   expCoreD  e^(h + l) for |h| <= 0.35 and a small l: 1 + h as an exact
//           sum (Fast2Sum), h^2 (1/2 + h / 6 + ... + h^12 / 14!) (Taylor to
//           degree 14: truncation below 2^-60) and l (1 + h) added to its
//           low part, one rounding at the end
//   log     x = m 2^e, m in [sqrt(1/2), sqrt(2)), PortableMath.h's
//           portable::logCore(m - 1, e, 0) (fdlibm's arrangement)
//   log1p   u = 1 + x with its exact rounding error c (Fast2Sum), u =
//           m 2^e, logCore(m - 1, e, c / u)
//   pow     exp(y log |x|) in plain double (R-3: no double-double log) and
//           C99's special values as gdsp::portablePow
//   sin, cos, tan  (R-4) k = round(|x| 2 / pi), r + rl = |x| - k P1 - k P2
//           - k P3 (P1, P2 the first 33 + 33 bits of pi / 2, 31 and 32
//           significant bits as their trailing bits are 0, so k P1 and
//           k P2 are exact for k < 2^20; P3 the rest rounded to a full
//           double, its product rounded in; the sums by TwoSum), |r| <=
//           pi / 4; sin(r + rl) and cos(r + rl) by Taylor to r^17 and r^18
//           in fdlibm's kernel arrangements; the quadrant k mod 4 picks sin
//           or cos and the sign; tan = sin / cos or -cos / sin of the
//           pairs, with one correction step by an exact product
//   tanh    |x| < 0.55: x + x^3 P(x^2), P of degree 10 fitted offline;
//           else 1 - 2 / (e + 2) with e = expm1(2 |x|) as a pair (the
//           Cody-Waite reduction of exp, 2^n ((1 - 2^-n) + r + tail)); 22
//           and up: 1
//   atan2   t = min / max of |x| and |y| with its exact remainder (Dekker,
//           after scaling both by one power of two), u = (t - c) /
//           (1 + c t) for c = 0, 1 / 2 or 1 (|u| <= 0.26, under
//           tan(pi / 12)), atan(c) + u + u^3 P(u^2) (Taylor to u^29) as a
//           pair, then pi / 2 -, pi - or pi / 2 + it by the swap and the
//           signs, rounded once
//
// Trig domain (R-4): accuracy is claimed for |x| <= 2^10 (every site stays
// below about 2 pi). Beyond, k P3's rounding and the closer approach of
// doubles to multiples of pi / 2 let the error grow slowly with |x|; from
// 2^20 on sin and tan return a signed 0 and cos 1 (the float functions'
// rule). Darwin's own double tan is up to 2.5 ulps off (measured), so
// PortableMathDoubleTests measures tan against a double-double reference.
//
// Accuracy (ruling 6 as amended by R-2): a double function cannot be half
// an ulp cheaply; these are within 2 double ulps of a correctly rounded
// result (measured in PortableMathDoubleTests: about one ulp), so a site
// that ends in float gets its float within 0.51 float ulp. pow's error
// grows with |y ln x| (the log's and the product's rounding are scaled by
// it): within 2 + 3 |y ln x| ulps for |y ln x| <= 64, the range the sites
// use (R-3's range; the bar is ruling R-6, accepted: R-3's 2 + |y ln x|
// needs a double-double log; measured 8.6 ulps at pow(10, +-2)); beyond
// it the bits are pinned (goldens) but no accuracy is claimed. A computed
// result below 2^-1022 is 0 (pow(x, 1) returns x as is), as
// portableExpWide does for float (sin, tan and tanh of |x| < 2^-27 return
// x as is). The branched forms here are scalar (one value at a time).
//
// Task 10 (the filter's per-sample sites, ruling 9): portableTanhXdX,
// tanh(x) / x for the SVF's pivot (on the filter's recursive path, so its
// latency is the cost), evaluates tanh's polynomial as 1 + x^2 P(x^2) and
// the exp tail in Estrin's arrangement (within 2 double ulps, not the same
// bits as portableTanhD(x) / x); portableExpDBranchFree and
// portableLog1pDBranchFree compute every path and select, so a loop over
// them vectorises (the ADAA chunk), with the same bits as portableExpD and
// portableLog1pD for every input.

namespace gdsp {
namespace portable {

inline constexpr double kInv13 = f64(0x3DE6124613A86D09ull);
inline constexpr double kInv14 = f64(0x3DA93974A8C07C9Dull);
inline constexpr double kInfD = f64(0x7FF0000000000000ull);
/// The quiet NaN the double functions return outside their domain.
inline constexpr double kNaND = f64(0x7FF8000000000000ull);
inline constexpr double kMinNormalD = f64(0x0010000000000000ull);   // 2^-1022
inline constexpr double kOneD = f64(0x3FF0000000000000ull);
inline constexpr double kHalfD = f64(0x3FE0000000000000ull);

/// e^(h + l) for |h| <= 0.35 (half of ln 2, and a little) and |l| below
/// about 2^-50: within about half an ulp plus a tenth.
inline double expCoreD(double h, double l) GDSP_NONBLOCKING {
    const double s = kOneD + h;
    const double err = h - (s - kOneD);   // exact: Fast2Sum, |h| < 1
    const double q = kInv2 + h * (kInv3 + h * (kInv4 + h * (kInv5 + h * (kInv6 + h * (kInv7 + h * (kInv8 + h * (kInv9 + h * (kInv10 + h * (kInv11 + h * (kInv12 + h * (kInv13 + h * kInv14)))))))))));
    const double tail = h * h * q + l * (kOneD + h);
    return s + (err + tail);
}

/// v 2^n for v in [0.7, 1.42] and n an integer: a computed result below
/// 2^-1022 is 0, +inf on overflow (the IEEE multiply decides).
inline double scaleD(double v, int32_t n) GDSP_NONBLOCKING {
    constexpr double two = f64(0x4000000000000000ull);
    if (n > 1023) { return v * two * pow2(n - 1); }   // n = 1024: v 2 can overflow only in the last multiply
    if (n < -1022) { return 0.0; }
    const double r = v * pow2(n);
    return r < kMinNormalD ? 0.0 : r;
}

/// m - 1 and e for a finite positive double u = m 2^e, m in
/// [sqrt(1/2), sqrt(2)), subnormals included.
struct Reduced {
    double f;
    double k;
};

inline Reduced reduceD(double u) GDSP_NONBLOCKING {
    constexpr double two54 = f64(0x4350000000000000ull);
    constexpr double two = f64(0x4000000000000000ull);
    const bool sub = u < kMinNormalD;
    const double us = sub ? u * two54 : u;
    const uint64_t b = std::bit_cast<uint64_t>(us);
    int32_t e = int32_t((b >> 52) & 0x7FFu) - 1022 - (sub ? 54 : 0);
    const double mh = std::bit_cast<double>((b & 0x000FFFFFFFFFFFFFull) | 0x3FE0000000000000ull);   // [0.5, 1)
    const bool low = mh < kSqrtHalfD;
    e -= low ? 1 : 0;
    const double m = low ? mh * two : mh;
    return {m - kOneD, double(e)};   // m - 1 exact (Sterbenz)
}

} // namespace portable

/// The portable double exp. Above 710 +inf (and from about 709.78 the
/// final multiply overflows), below 2^-1022 0; NaN returns the input.
inline double portableExpD(double x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double hiLimit = f64(0x4086300000000000ull);   // 710
    constexpr double loLimit = f64(0xC087500000000000ull);   // -746
    if (!(x == x)) { return x; }
    if (x > hiLimit) { return kInfD; }
    if (x < loLimit) { return 0.0; }
    const double n = std::floor(x * kLog2e + kHalfD);
    const double hi = x - n * kLn2Hi;   // exact
    const double lo = n * kLn2Lo;
    // r = hi - lo and its rounding error (TwoSum).
    const double r = hi - lo;
    const double bv = r - hi;
    const double av = r - bv;
    const double rLo = (hi - av) + (-lo - bv);
    return scaleD(expCoreD(r, rLo), int32_t(n));
}

/// The portable double exp2: whole numbers in [-1022, 1023] give their
/// power of two exactly; from 1024 on +inf, below -1022 0; NaN returns the
/// input.
inline double portableExp2D(double x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double hiLimit = f64(0x4090000000000000ull);   // 1024
    constexpr double loLimit = f64(0xC090D00000000000ull);   // -1076
    constexpr double ln2 = f64(0x3FE62E42FEFA39EFull);
    constexpr double ln2Tail = f64(0x3C7ABC9E3B39803Full);   // ln 2 - ln2
    constexpr double split = f64(0x41A0000002000000ull);     // 2^27 + 1
    if (!(x == x)) { return x; }
    if (x >= hiLimit) { return kInfD; }
    if (x < loLimit) { return 0.0; }
    const double n = std::floor(x + kHalfD);
    const double r = x - n;   // exact
    // p + pLo = r ln2 exactly (Dekker's product, Veltkamp's split).
    const double p = r * ln2;
    const double cr = split * r;
    const double rh = cr - (cr - r);
    const double rl = r - rh;
    const double cl = split * ln2;
    const double lh = cl - (cl - ln2);
    const double ll = ln2 - lh;
    const double pLo = ((rh * lh - p) + rh * ll + rl * lh) + rl * ll;
    return scaleD(expCoreD(p, pLo + r * ln2Tail), int32_t(n));
}

/// The portable double natural log, subnormals included. 0 (either sign)
/// gives -inf, a negative number NaN, +inf itself; NaN returns the input.
inline double portableLogD(double x) GDSP_NONBLOCKING {
    using namespace portable;
    if (!(x == x)) { return x; }
    if (x < 0.0) { return kNaND; }
    if (x == 0.0) { return -kInfD; }
    if (x == kInfD) { return kInfD; }
    const Reduced m = reduceD(x);
    return logCore(m.f, m.k, 0.0);
}

/// The portable double log1p. -1 gives -inf, below -1 NaN, +inf itself;
/// |x| < 2^-54 returns x (-0 stays -0); NaN returns the input.
inline double portableLog1pD(double x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double tiny = f64(0x3C90000000000000ull);   // 2^-54
    const double ax = std::fabs(x);
    if (!(x == x)) { return x; }
    if (ax < tiny) { return x; }
    if (x == -kOneD) { return -kInfD; }
    if (x < -kOneD) { return kNaND; }
    if (x == kInfD) { return kInfD; }
    const double u = kOneD + x;
    // The exact rounding error of 1 + x (Fast2Sum, larger operand first).
    const double c = ax >= kOneD ? kOneD - (u - x) : x - (u - kOneD);
    const Reduced m = reduceD(u);
    return logCore(m.f, m.k, c / u);
}

/// The portable double pow: exp(y log |x|) in plain double (R-3), with
/// gdsp::portablePow's special values (C99): pow(x, +-0) = 1 and
/// pow(1, y) = 1 for any x and y, pow(x, 1) = x; otherwise a NaN argument
/// is returned; a negative finite x with a non-integer y gives NaN; a
/// negative x (or -0, -inf) with an integer y takes the sign of y's parity
/// (infinities and |y| >= 2^53 are even); pow(-1, +-inf) = 1. A computed
/// result below 2^-1022 is 0 (pow(x, 1) returns x as is), past DBL_MAX
/// +inf.
inline double portablePowD(double x, double y) GDSP_NONBLOCKING {
    using namespace portable;
    if (y == 0.0) { return kOneD; }
    if (x == kOneD) { return kOneD; }
    if (!(x == x)) { return x; }
    if (!(y == y)) { return y; }
    if (y == kOneD) { return x; }
    const double ax = std::fabs(x);
    const bool yInt = std::floor(y) == y;   // true for the infinities
    const double hy = y * kHalfD;
    const bool yOdd = yInt && std::floor(hy) != hy;
    if (x < 0.0 && x > -kInfD && !yInt) { return kNaND; }
    // pow(-1, y), y an integer or an infinity, is +-1; else ln 0 = -inf
    // and ln inf = +inf carry the zeros and the infinities through exp.
    const double v = ax == kOneD ? kOneD : portableExpD(y * portableLogD(ax));
    const bool neg = (std::bit_cast<uint64_t>(x) >> 63) != 0;
    return (yOdd && neg) ? -v : v;
}

// ---- sin, cos, tan, tanh and atan2 (Task 3) ----

namespace portable {

inline constexpr double kInv15 = f64(0x3D6AE7F3E733B81Full);
inline constexpr double kInv16 = f64(0x3D2AE7F3E733B81Full);
inline constexpr double kInv17 = f64(0x3CE952C77030AD4Aull);
inline constexpr double kInv18 = f64(0x3CA6827863B97D97ull);

/// An unevaluated sum h + l.
struct PairD {
    double h;
    double l;
};

/// s + e = a + b exactly (Knuth's TwoSum, either order of magnitude).
inline PairD twoSumD(double a, double b) GDSP_NONBLOCKING {
    const double s = a + b;
    const double bv = s - a;
    const double av = s - bv;
    return {s, (a - av) + (b - bv)};
}

/// p + e = a b exactly (Dekker's product, Veltkamp's split), for |a| and
/// |b| below 2^995 and a product whose low part does not underflow.
inline PairD twoProdD(double a, double b) GDSP_NONBLOCKING {
    constexpr double split = f64(0x41A0000002000000ull);   // 2^27 + 1
    const double p = a * b;
    const double ca = split * a;
    const double ah = ca - (ca - a);
    const double al = a - ah;
    const double cb = split * b;
    const double bh = cb - (cb - b);
    const double bl = b - bh;
    return {p, ((ah * bh - p) + ah * bl + al * bh) + al * bl};
}

// pi / 2 in three parts (R-4): P1 and P2 cut at 33 bits each (P1 has 31
// significant bits, P2 32: their trailing bits are 0), so k P1 and k P2
// are exact for |k| < 2^20 (and some way beyond), and P3 =
// pi / 2 - P1 - P2 rounded to a full double (fdlibm's pio2_1, pio2_2 and
// pio2_2t; what is left, about 1e-37, is dropped).
inline constexpr double kPio2P1 = f64(0x3FF921FB54400000ull);
inline constexpr double kPio2P2 = f64(0x3DD0B4611A600000ull);
inline constexpr double kPio2P3 = f64(0x3BA3198A2E037073ull);
inline constexpr double kTwoOverPiD = f64(0x3FE45F306DC9C883ull);
/// From 2^20 the reduction's k P1 is no longer exact: sin and tan give a
/// signed 0, cos 1 (as the float functions).
inline constexpr double kTrigLimitD = f64(0x4130000000000000ull);   // 2^20
/// Below 2^-27 sin x, tan x and tanh x round to x, cos x to 1.
inline constexpr double kTinyD = f64(0x3E40000000000000ull);         // 2^-27

/// a = k pi / 2 + (r + rl), |r| <= pi / 4 (and a hair), for a in
/// [0, 2^20); q = k mod 4.
struct TrigReduced {
    double r;
    double rl;
    int32_t q;
};

inline TrigReduced reduceTrigD(double a) GDSP_NONBLOCKING {
    const double k = std::floor(a * kTwoOverPiD + kHalfD);
    const double t1 = a - k * kPio2P1;   // exact (k P1 exact, Sterbenz)
    const double t2 = k * kPio2P2;       // exact
    const PairD d = twoSumD(t1, -t2);
    const PairD r = twoSumD(d.h, d.l - k * kPio2P3);   // P3's tail rounded in
    return {r.h, r.l, int32_t(k) & 3};
}

/// The low part of sin(r + rl) = r + lo, |r| <= pi / 4, z = r^2: Taylor to
/// r^17 (truncation below 2^-62 of the result), fdlibm's __kernel_sin
/// arrangement.
inline double sinKernelLoD(double r, double rl, double z) GDSP_NONBLOCKING {
    const double v = z * r;
    const double p = kInv5 - z * (kInv7 - z * (kInv9 - z * (kInv11 - z * (kInv13 - z * (kInv15 - z * kInv17)))));
    return -((z * (kHalfD * rl - v * p) - rl) + v * kInv3);
}

/// cos(r + rl) as w + lo, w = 1 - r^2 / 2 rounded, z = r^2: Taylor to
/// r^18 (truncation below 2^-67), fdlibm's __kernel_cos arrangement.
inline PairD cosKernelD(double r, double rl, double z) GDSP_NONBLOCKING {
    const double hz = kHalfD * z;
    const double w = kOneD - hz;
    const double p = z * z * (kInv4 - z * (kInv6 - z * (kInv8 - z * (kInv10 - z * (kInv12 - z * (kInv14 - z * (kInv16 - z * kInv18)))))));
    return {w, ((kOneD - w) - hz) + (p - r * rl)};
}

/// e^(h + l) - 1 - h for |h| <= 0.35 and a small l (expCoreD's tail, the
/// same expression).
inline double expTailD(double h, double l) GDSP_NONBLOCKING {
    const double q = kInv2 + h * (kInv3 + h * (kInv4 + h * (kInv5 + h * (kInv6 + h * (kInv7 + h * (kInv8 + h * (kInv9 + h * (kInv10 + h * (kInv11 + h * (kInv12 + h * (kInv13 + h * kInv14)))))))))));
    return h * h * q + l * (kOneD + h);
}

/// tanh's odd polynomial below the switch point: tanh x = x + x^3 P(x^2)
/// on |x| <= 0.55, P of degree 10 fitted offline (Chebyshev nodes in x^2
/// on [0, 0.3025], 120-digit decimal arithmetic, each coefficient rounded
/// to double): relative error of x + x^3 P below 2^-57.
inline constexpr double kTanhP0 = f64(0xBFD5555555555555ull);
inline constexpr double kTanhP1 = f64(0x3FC1111111111032ull);
inline constexpr double kTanhP2 = f64(0xBFABA1BA1B9FEC84ull);
inline constexpr double kTanhP3 = f64(0x3F9664F487713373ull);
inline constexpr double kTanhP4 = f64(0xBF8226E32F00CF0Cull);
inline constexpr double kTanhP5 = f64(0x3F6D6D339333F329ull);
inline constexpr double kTanhP6 = f64(0xBF57D97CFD138C28ull);
inline constexpr double kTanhP7 = f64(0x3F434C5A8A996CD4ull);
inline constexpr double kTanhP8 = f64(0xBF2EC1091436EB2Aull);
inline constexpr double kTanhP9 = f64(0x3F164FD88E9900A5ull);
inline constexpr double kTanhP10 = f64(0xBEF59A834187CE22ull);
/// The switch point: from here tanh |x| >= 0.5, so 1 - 2 / (e + 2) loses
/// nothing to cancellation.
inline constexpr double kTanhSwitchD = f64(0x3FE199999999999Aull);   // 0.55
/// From 22 on tanh rounds to 1.
inline constexpr double kTanhOneD = f64(0x4036000000000000ull);      // 22

// atan2's constants as hi + lo pairs (lo = the value - hi, rounded).
inline constexpr double kAtanHalfHi = f64(0x3FDDAC670561BB4Full);    // atan(1 / 2)
inline constexpr double kAtanHalfLo = f64(0x3C7A2B7F222F65E2ull);
inline constexpr double kPio4Hi = f64(0x3FE921FB54442D18ull);        // pi / 4 = atan(1)
inline constexpr double kPio4Lo = f64(0x3C81A62633145C07ull);
inline constexpr double kPio2Hi = f64(0x3FF921FB54442D18ull);        // pi / 2
inline constexpr double kPio2Lo = f64(0x3C91A62633145C07ull);
inline constexpr double kPiHi = f64(0x400921FB54442D18ull);          // pi
inline constexpr double kPiLo = f64(0x3CA1A62633145C07ull);
inline constexpr double k3Pio4Hi = f64(0x4002D97C7F3321D2ull);       // 3 pi / 4
inline constexpr double kAtanDirect = f64(0x3FD0A3D70A3D70A4ull);    // 0.26
inline constexpr double kAtanThreeQ = f64(0x3FE8000000000000ull);    // 0.75

/// atan(t + tl) for t in [0, 1] as a pair: u = (t - c) / (1 + c t) with
/// c = 0 (t < 0.26), 1 / 2 (t < 0.75) or 1, so |u| <= 0.26 (under
/// tan(pi / 12)), carried as u0 + ul (one correction step with an exact
/// product); atan(c) + u + u^3 P(u^2), Taylor to u^29 (truncation below
/// 2^-59).
inline PairD atanCoreD(double t, double tl) GDSP_NONBLOCKING {
    constexpr double a3 = f64(0x3FD5555555555555ull);
    constexpr double a5 = f64(0x3FC999999999999Aull);
    constexpr double a7 = f64(0x3FC2492492492492ull);
    constexpr double a9 = f64(0x3FBC71C71C71C71Cull);
    constexpr double a11 = f64(0x3FB745D1745D1746ull);
    constexpr double a13 = f64(0x3FB3B13B13B13B14ull);
    constexpr double a15 = f64(0x3FB1111111111111ull);
    constexpr double a17 = f64(0x3FAE1E1E1E1E1E1Eull);
    constexpr double a19 = f64(0x3FAAF286BCA1AF28ull);
    constexpr double a21 = f64(0x3FA8618618618618ull);
    constexpr double a23 = f64(0x3FA642C8590B2164ull);
    constexpr double a25 = f64(0x3FA47AE147AE147Bull);
    constexpr double a27 = f64(0x3FA2F684BDA12F68ull);
    constexpr double a29 = f64(0x3FA1A7B9611A7B96ull);

    double ch = 0.0;
    double cl = 0.0;
    double u0 = t;
    double ul = tl;
    if (!(t < kAtanDirect)) {
        const bool half = t < kAtanThreeQ;
        const double c = half ? kHalfD : kOneD;
        ch = half ? kAtanHalfHi : kPio4Hi;
        cl = half ? kAtanHalfLo : kPio4Lo;
        const double n = t - c;                            // exact (Sterbenz)
        const double ct = c * t;                           // exact (c a power of 2)
        const double dh = kOneD + ct;
        const double dl = (ct - (dh - kOneD)) + c * tl;    // Fast2Sum, 1 >= c t
        u0 = (n + tl) / dh;
        // u = (n + tl) / (dh + dl) = u0 + ((n - u0 dh) + tl - u0 dl) / dh.
        const PairD p = twoProdD(u0, dh);
        ul = (((n - p.h) - p.l) + tl - u0 * dl) / dh;     // n - p.h exact
    }
    const double z = u0 * u0;
    const double poly = u0 * z * (z * (a5 - z * (a7 - z * (a9 - z * (a11 - z * (a13 - z * (a15 - z * (a17 - z * (a19 - z * (a21 - z * (a23 - z * (a25 - z * (a27 - z * a29)))))))))))) - a3);
    const PairD s = twoSumD(ch, u0);
    const double lo = s.l + (cl + (ul + poly));
    const double hs = s.h + lo;
    return {hs, lo - (hs - s.h)};
}

/// (chi + clo) + (zh + zl), rounded once at the end.
inline double addPairsD(double chi, double clo, double zh, double zl) GDSP_NONBLOCKING {
    const PairD s = twoSumD(chi, zh);
    return s.h + (s.l + (clo + zl));
}

} // namespace portable

/// The portable double sin (R-4): odd bit for bit (-0 stays -0); NaN
/// returns the input, an infinity NaN; |x| < 2^-27 returns x; |x| >= 2^20
/// a signed 0. Accuracy claimed for |x| <= 2^10 (degrading slowly beyond).
inline double portableSinD(double x) GDSP_NONBLOCKING {
    using namespace portable;
    const double a = std::fabs(x);
    if (!(a == a)) { return x; }
    if (a == kInfD) { return kNaND; }
    if (a < kTinyD) { return x; }
    double v = 0.0;
    if (a < kTrigLimitD) {
        const TrigReduced t = reduceTrigD(a);
        const double z = t.r * t.r;
        if ((t.q & 1) == 0) {
            v = t.r + sinKernelLoD(t.r, t.rl, z);
        } else {
            const PairD c = cosKernelD(t.r, t.rl, z);
            v = c.h + c.l;
        }
        v = (t.q & 2) != 0 ? -v : v;
    }
    return (std::bit_cast<uint64_t>(x) >> 63) != 0 ? -v : v;
}

/// The portable double cos (R-4): even; NaN returns the input, an
/// infinity NaN; |x| < 2^-27 and |x| >= 2^20 give 1. Accuracy claimed
/// for |x| <= 2^10.
inline double portableCosD(double x) GDSP_NONBLOCKING {
    using namespace portable;
    const double a = std::fabs(x);
    if (!(a == a)) { return x; }
    if (a == kInfD) { return kNaND; }
    if (a < kTinyD || !(a < kTrigLimitD)) { return kOneD; }
    const TrigReduced t = reduceTrigD(a);
    const double z = t.r * t.r;
    double v;
    if ((t.q & 1) == 0) {
        const PairD c = cosKernelD(t.r, t.rl, z);
        v = c.h + c.l;
    } else {
        v = t.r + sinKernelLoD(t.r, t.rl, z);
    }
    return (t.q == 1 || t.q == 2) ? -v : v;
}

/// The portable double tan (R-4): sin / cos of the reduced argument, or
/// -cos / sin in the odd quadrants, so next to a pole the sign follows the
/// reduced argument's. Odd bit for bit; NaN returns the input, an
/// infinity NaN; |x| < 2^-27 returns x; |x| >= 2^20 a signed 0. Accuracy
/// claimed for |x| <= 2^10.
inline double portableTanD(double x) GDSP_NONBLOCKING {
    using namespace portable;
    const double a = std::fabs(x);
    if (!(a == a)) { return x; }
    if (a == kInfD) { return kNaND; }
    if (a < kTinyD) { return x; }
    double v = 0.0;
    if (a < kTrigLimitD) {
        const TrigReduced t = reduceTrigD(a);
        const double z = t.r * t.r;
        // sin and cos as normalised pairs (Fast2Sum), the quotient
        // num / den rounded, then one correction step with an exact
        // product: q0 + ((nh - q0 dh) + nl - q0 dl) / dh.
        const double sl0 = sinKernelLoD(t.r, t.rl, z);
        const double sh = t.r + sl0;
        const double sl = sl0 - (sh - t.r);
        const PairD cp = cosKernelD(t.r, t.rl, z);
        const double ch = cp.h + cp.l;
        const double cl = cp.l - (ch - cp.h);
        const bool odd = (t.q & 1) != 0;
        const double nh = odd ? ch : sh;
        const double nl = odd ? cl : sl;
        const double dh = odd ? sh : ch;
        const double dl = odd ? sl : cl;
        const double q0 = nh / dh;
        const PairD p = twoProdD(q0, dh);
        const double q = q0 + (((nh - p.h) - p.l) + (nl - q0 * dl)) / dh;   // nh - p.h exact
        v = odd ? -q : q;
    }
    return (std::bit_cast<uint64_t>(x) >> 63) != 0 ? -v : v;
}

/// The portable double tanh: below 0.55 the odd polynomial, from there
/// 1 - 2 / (e + 2) (= e / (e + 2)) with e = expm1(2 |x|) carried as a
/// pair (Cody-Waite as portableExpD, then 2^n ((1 - 2^-n) + r + tail));
/// from 22 on +-1. Odd bit for bit (-0 stays -0); |x| < 2^-27 returns x;
/// NaN returns the input.
inline double portableTanhD(double x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double two = f64(0x4000000000000000ull);
    const double a = std::fabs(x);
    if (!(a == a)) { return x; }
    if (a < kTinyD) { return x; }
    double m = kOneD;
    if (a < kTanhSwitchD) {
        const double z = a * a;
        const double p = kTanhP0 + z * (kTanhP1 + z * (kTanhP2 + z * (kTanhP3 + z * (kTanhP4 + z * (kTanhP5 + z * (kTanhP6 + z * (kTanhP7 + z * (kTanhP8 + z * (kTanhP9 + z * kTanhP10)))))))));
        m = a + a * z * p;
    } else if (a < kTanhOneD) {
        const double t = a + a;                             // exact, in [1.1, 44)
        const double n = std::floor(t * kLog2e + kHalfD);   // 2...63
        const double hi = t - n * kLn2Hi;                   // exact
        const PairD r = twoSumD(hi, -(n * kLn2Lo));
        const double tail = expTailD(r.h, r.l);
        const int32_t ni = int32_t(n);
        // expm1(t) = 2^n ((1 - 2^-n) + r + tail); 1 - 2^-n is exact up to
        // n = 53 and at least 0.75 > |r| (Fast2Sum).
        const double one = kOneD - pow2(-ni);
        const double s = one + r.h;
        const double se = r.h - (s - one);
        const double sc = pow2(ni);
        const double sh = s * sc;   // exact
        const double sl = (se + tail) * sc;
        const double eh = sh + sl;
        const double el = sl - (eh - sh);   // Fast2Sum: e = eh + el
        // 2 / (e + 2): e + 2 = dh + dl (Fast2Sum, e >= 2), the quotient
        // with one correction step for dl.
        const double dh = eh + two;
        const double dl = (two - (dh - eh)) + el;
        const double q0 = two / dh;
        // q = q0 + ((2 - q0 dh) - q0 dl) / dh, 2 - q0 dh by an exact
        // product (2 - p.h exact, Sterbenz).
        const PairD p = twoProdD(q0, dh);
        m = kOneD - (q0 + (((two - p.h) - p.l) - q0 * dl) / dh);
    }
    return (std::bit_cast<uint64_t>(x) >> 63) != 0 ? -m : m;
}

/// The portable double atan2, with C99's special values: atan2(+-0, +0
/// or x > 0) = +-0, atan2(+-0, -0 or x < 0) = +-pi, atan2(y != 0, +-0) =
/// +-pi / 2, atan2(+-inf, +inf) = +-pi / 4, atan2(+-inf, -inf) =
/// +-3 pi / 4, atan2(+-inf, finite) = +-pi / 2, atan2(finite, +inf) =
/// +-0, atan2(finite, -inf) = +-pi (the sign y's). NaN returns the NaN
/// argument (y first). t = min(|x|, |y|) / max(|x|, |y|) with its exact
/// remainder, atan(t) by portable::atanCoreD, the octant by the signs and
/// the swap; a result below 2^-1022 is a signed 0. Accuracy claimed for
/// all finite arguments.
inline double portableAtan2D(double y, double x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double two54 = f64(0x4350000000000000ull);
    constexpr double resMin = f64(0x07B0000000000000ull);   // 2^-900
    if (!(y == y)) { return y; }
    if (!(x == x)) { return x; }
    const double ay = std::fabs(y);
    const double ax = std::fabs(x);
    const bool xNeg = (std::bit_cast<uint64_t>(x) >> 63) != 0;
    double v;
    if (ay == 0.0) {
        v = xNeg ? kPiHi : 0.0;
    } else if (ax == 0.0) {
        v = kPio2Hi;
    } else if (ax == kInfD) {
        v = ay == kInfD ? (xNeg ? k3Pio4Hi : kPio4Hi) : (xNeg ? kPiHi : 0.0);
    } else if (ay == kInfD) {
        v = kPio2Hi;
    } else {
        const bool swap = ay > ax;
        double num = swap ? ax : ay;
        double den = swap ? ay : ax;
        // Scale both by one power of two (exact) so den lies in [1, 2) and
        // the remainder's products neither overflow nor underflow; a num
        // that leaves the normal range gives a result that is flushed.
        if (den < kMinNormalD) {
            num *= two54;
            den *= two54;
        }
        const int32_t e = int32_t((std::bit_cast<uint64_t>(den) >> 52) & 0x7FFu) - 1023;
        const int32_t e1 = -e / 2;
        const int32_t e2 = -e - e1;
        num = num * pow2(e1) * pow2(e2);
        den = den * pow2(e1) * pow2(e2);
        const double t = num / den;
        double tl = 0.0;
        if (t >= resMin) {
            const PairD p = twoProdD(t, den);
            tl = ((num - p.h) - p.l) / den;   // num - p.h exact
        }
        const PairD z = atanCoreD(t, tl);
        if (!swap && !xNeg) {
            v = z.h < kMinNormalD ? 0.0 : z.h;
        } else if (!xNeg) {
            v = addPairsD(kPio2Hi, kPio2Lo, -z.h, -z.l);
        } else if (!swap) {
            v = addPairsD(kPiHi, kPiLo, -z.h, -z.l);
        } else {
            v = addPairsD(kPio2Hi, kPio2Lo, z.h, z.l);
        }
    }
    return (std::bit_cast<uint64_t>(y) >> 63) != 0 ? -v : v;
}

// ---- Task 10: the filter's per-sample double sites (ruling 9) ----

namespace portable {

/// expTailD's polynomial in Estrin's arrangement (the same coefficients,
/// a shorter dependency chain; not the same bits as expTailD).
inline double expTailEstrinD(double h, double l) GDSP_NONBLOCKING {
    const double h2 = h * h;
    const double h4 = h2 * h2;
    const double h8 = h4 * h4;
    const double q = ((kInv2 + h * kInv3) + h2 * (kInv4 + h * kInv5)) +
                     h4 * ((kInv6 + h * kInv7) + h2 * (kInv8 + h * kInv9)) +
                     h8 * ((kInv10 + h * kInv11) + h2 * (kInv12 + h * kInv13) + h4 * kInv14);
    return h2 * q + l * (kOneD + h);
}

} // namespace portable

/// tanh(x) / x, the gain a tanh applies at x (1 at 0), the portable double
/// form (Task 10; replaces DSPCore.h's tanhXdX, which no voice used). It
/// serves the SVF pivot only: it linearises the SVF's damping around the
/// previous sample's operating point (fixed-pivot method, research 2.8),
/// on the filter's recursive path, so its latency is the cost (ruling 9
/// (c), a cheaper evaluation of the same function). The ladder's input
/// pivot stays on libm (`Ladder.h` `ladderTanhXdX`, a final exemption:
/// this form measured up to +5 % on the ladder cases). |x| < 1e-4: 1 - x^2 / 3
/// (the old form); below 0.55: 1 + x^2 P(x^2) with portableTanhD's
/// polynomial in Estrin's arrangement (no division); from 0.55 to 22
/// portableTanhD's 1 - 2 / (e + 2) with the exp tail in Estrin's
/// arrangement, divided by |x|; from 22 1 / |x|. NaN returns the input.
/// Within 2 double ulps of tanh(x) / x (PortableMathDoubleTests).
inline double portableTanhXdX(double x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double two = f64(0x4000000000000000ull);
    constexpr double tiny = f64(0x3F1A36E2EB1C432Dull);   // 1e-4
    constexpr double three = f64(0x4008000000000000ull);
    const double a = std::fabs(x);
    if (a < tiny) { return kOneD - x * x / three; }
    if (a < kTanhSwitchD) {
        const double z = a * a;
        const double z2 = z * z;
        const double z4 = z2 * z2;
        const double z8 = z4 * z4;
        const double p = ((kTanhP0 + z * kTanhP1) + z2 * (kTanhP2 + z * kTanhP3)) +
                         z4 * ((kTanhP4 + z * kTanhP5) + z2 * (kTanhP6 + z * kTanhP7)) +
                         z8 * ((kTanhP8 + z * kTanhP9) + z2 * kTanhP10);
        return kOneD + z * p;
    }
    if (!(a < kTanhOneD)) { return a == a ? kOneD / a : x; }
    // portableTanhD's large branch (see there), the tail by Estrin.
    const double t = a + a;
    const double n = std::floor(t * kLog2e + kHalfD);
    const double hi = t - n * kLn2Hi;
    const PairD r = twoSumD(hi, -(n * kLn2Lo));
    const double tail = expTailEstrinD(r.h, r.l);
    const int32_t ni = int32_t(n);
    const double one = kOneD - pow2(-ni);
    const double s = one + r.h;
    const double se = r.h - (s - one);
    const double sc = pow2(ni);
    const double sh = s * sc;
    const double sl = (se + tail) * sc;
    const double eh = sh + sl;
    const double el = sl - (eh - sh);
    const double dh = eh + two;
    const double dl = (two - (dh - eh)) + el;
    const double q0 = two / dh;
    const PairD p = twoProdD(q0, dh);
    const double m = kOneD - (q0 + (((two - p.h) - p.l) - q0 * dl) / dh);
    return m / a;
}

/// portableExpD with every path computed, then selected (no branch), so a
/// loop over it vectorises (the filter's ADAA chunk, ruling 9 (a)): the
/// same bits as portableExpD for every input (PortableMathDoubleTests).
GDSP_ALWAYS_INLINE double portableExpDBranchFree(double x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double hiLimit = f64(0x4086300000000000ull);   // 710
    constexpr double loLimit = f64(0xC087500000000000ull);   // -746
    constexpr double two = f64(0x4000000000000000ull);
    const bool isNaN = !(x == x);
    const bool over = x > hiLimit;
    const bool under = x < loLimit;
    const double xc = (isNaN || over || under) ? 0.0 : x;
    const double n = std::floor(xc * kLog2e + kHalfD);
    const double hi = xc - n * kLn2Hi;
    const double lo = n * kLn2Lo;
    const double r = hi - lo;
    const double bv = r - hi;
    const double av = r - bv;
    const double rLo = (hi - av) + (-lo - bv);
    const double v = expCoreD(r, rLo);
    // scaleD with selects (n in [-1077, 1025] here).
    const int64_t ni = int64_t(n);
    const bool big = ni > 1023;
    const int64_t nb = big ? ni - 1 : (ni < -1022 ? int64_t(-1022) : ni);
    const double sc = std::bit_cast<double>(uint64_t(nb + 1023) << 52);
    const double rs = (big ? v * two : v) * sc;
    double out = (ni < -1022 || (!big && rs < kMinNormalD)) ? 0.0 : rs;
    out = under ? 0.0 : out;
    out = over ? kInfD : out;
    return isNaN ? x : out;
}

/// portableLog1pD with every path computed, then selected: the same bits
/// as portableLog1pD for every input (PortableMathDoubleTests).
GDSP_ALWAYS_INLINE double portableLog1pDBranchFree(double x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double tiny = f64(0x3C90000000000000ull);   // 2^-54
    constexpr double two54 = f64(0x4350000000000000ull);
    constexpr double two = f64(0x4000000000000000ull);
    const double ax = std::fabs(x);
    const bool isNaN = !(x == x);
    const bool small = ax < tiny;
    const bool minusOne = x == -kOneD;
    const bool below = x < -kOneD;
    const bool inf = x == kInfD;
    const double xc = (isNaN || small || minusOne || below || inf) ? kOneD : x;
    const double u = kOneD + xc;
    const double c = std::fabs(xc) >= kOneD ? kOneD - (u - xc) : xc - (u - kOneD);
    // reduceD(u) (u > 0 and finite here; subnormal just above x = -1).
    const bool sub = u < kMinNormalD;
    const double us = sub ? u * two54 : u;
    const uint64_t b = std::bit_cast<uint64_t>(us);
    int64_t e = int64_t((b >> 52) & 0x7FFu) - 1022 - (sub ? 54 : 0);
    const double mh = std::bit_cast<double>((b & 0x000FFFFFFFFFFFFFull) | 0x3FE0000000000000ull);
    const bool low = mh < kSqrtHalfD;
    e -= low ? 1 : 0;
    const double m = low ? mh * two : mh;
    double out = logCore(m - kOneD, double(e), c / u);
    out = inf ? kInfD : out;
    out = below ? kNaND : out;
    out = minusOne ? -kInfD : out;
    out = small ? x : out;
    return isNaN ? x : out;
}

} // namespace gdsp
