#pragma once
#include <bit>
#include <cmath>
#include <cstdint>
#include "include/GroovyDSP.h"
#include "PortableTanh.h"

// Portable sin, cos, exp2, exp, 10^x and log10 (post-migration clean-up B,
// quirk 2, rulings 7 and 8), next to PortableTanh.h's tanh. Portable, so they give the same
// bits on any IEEE-754 platform under -ffp-contract=off: no libm call (only
// std::floor, exact everywhere), no Apple routine, every constant a bit
// pattern. The FX sites that Darwin used to rewrite (sin and cos of one
// value fused into __sincosf_stret, pow(2, x) into exp2f) and the
// per-sample tanhf of the master stages call these instead, so a build on
// another platform matches.
//
// Each takes and returns a float and works in double in between: the
// argument is reduced and a short Taylor polynomial evaluated in double
// (plain IEEE multiplies and adds, the same on every platform), and the
// result is rounded to float once. So the answer is within about half an
// ulp of the true value everywhere, also next to a zero of sin or cos,
// where a float-only reduction (cephes sinf: 1.5 ulp, 14 ulp at 3 pi / 2)
// loses bits.
//
//   sin, cos   k = round(|x| 2 / pi), r = (|x| - k P1) - k P1t in
//              [-pi/4, pi/4] (P1 the first 33 bits of pi / 2, so k P1 is
//              exact), the quadrant k mod 4 picks sin(r) or cos(r) and the
//              sign; sin to r^11, cos to r^12
//   exp2       n = round(x), r = x - n in [-0.5, 0.5] (exact),
//              e^(r ln 2) to degree 9, times 2^n
//
//   exp, 10^x  n = round(x log2(e)) or round(x log2(10)), t = x - n ln 2 or
//              x ln 10 - n ln 2, e^t to degree 9, times 2^n
//   log10      x = m 2^e, m in [sqrt(1/2), sqrt(2)), s = (m - 1) / (m + 1),
//              ln m = 2 atanh(s) to s^11, e log10(2) + ln m / ln 10
//   log, pow   (portable libm follow-up, Task 2) the same reduction, ln m
//              by portable::logCore (below: f = m - 1, s = f / (2 + f),
//              fdlibm's arrangement of 2 atanh(s) to s^21, accurate to
//              about an ulp of double); log rounds e ln 2 + ln m to float
//              once, pow takes 2^(y log2 |x|) by portableExp2's core
//              (n = round(t), r = t - n, e^(r ln 2) to degree 9), all in
//              double
//
// portableExpWide, portableExp10 and portableLog10 (ruling 7 (d)) stand at
// the master path's per-sample libm sites: the Compressor's and Limiter's
// dB conversions, and the stages' coefficient exps; Tape's wow / flutter
// takes portableSin.
//
// The functions without `Scalar` in their name are branch-free (every path
// computed, then selected), so a loop over them vectorises, except
// portableLog and portablePow, which are branched (scalar, one value at a
// time; no site runs them over a batch); portableSinScalar and
// portableTanhScalar (PortableTanh.h) are the branched forms for
// one-value-at-a-time callers, with the same bits. Pinned by
// PortableMathTests (golden tables, accuracy against double libm).
//
// Preconditions of "the same bits": `double` is
// IEEE-754 binary64 and every double operation is evaluated in it and
// rounded once (FLT_EVAL_METHOD 0: no x87 extended precision), and no
// contraction of a multiply and an add into a fused multiply-add
// (-ffp-contract=off, the target's flag). A build that breaks one of
// these fails the golden tables.

namespace gdsp {
namespace portable {

constexpr double f64(uint64_t bits) { return std::bit_cast<double>(bits); }

// 1 / n!.
inline constexpr double kInv2 = f64(0x3FE0000000000000ull);
inline constexpr double kInv3 = f64(0x3FC5555555555555ull);
inline constexpr double kInv4 = f64(0x3FA5555555555555ull);
inline constexpr double kInv5 = f64(0x3F81111111111111ull);
inline constexpr double kInv6 = f64(0x3F56C16C16C16C17ull);
inline constexpr double kInv7 = f64(0x3F2A01A01A01A01Aull);
inline constexpr double kInv8 = f64(0x3EFA01A01A01A01Aull);
inline constexpr double kInv9 = f64(0x3EC71DE3A556C734ull);
inline constexpr double kInv10 = f64(0x3E927E4FB7789F5Cull);
inline constexpr double kInv11 = f64(0x3E5AE64567F544E4ull);
inline constexpr double kInv12 = f64(0x3E21EED8EFF8D898ull);
inline constexpr double kLn2 = f64(0x3FE62E42FEFA39EFull);

inline constexpr float kInf = std::bit_cast<float>(0x7F800000u);
/// The quiet NaN the functions return for an argument outside their domain.
inline constexpr float kNaN = std::bit_cast<float>(0x7FC00000u);

/// Above this magnitude (2^20) the two-part reduction is no longer exact:
/// sin returns a signed 0 and cos 1 (finite, as ruling 8 asks).
inline constexpr float kTrigLimit = std::bit_cast<float>(0x49800000u);

struct SinCos {
    double s;
    double c;
};

/// sin and cos of a in [0, 2^20), no sign handling.
inline SinCos sinCosCore(double a) GDSP_NONBLOCKING {
    constexpr double twoOverPi = f64(0x3FE45F306DC9C883ull);
    constexpr double pio2Hi = f64(0x3FF921FB54400000ull);   // 33 bits of pi / 2
    constexpr double pio2Lo = f64(0x3DD0B4611A626331ull);   // pi / 2 - pio2Hi
    constexpr double half = f64(0x3FE0000000000000ull);
    constexpr double one = f64(0x3FF0000000000000ull);

    const double k = std::floor(a * twoOverPi + half);
    const double r = (a - k * pio2Hi) - k * pio2Lo;
    const double z = r * r;
    const double ps = r - r * z * (kInv3 - z * (kInv5 - z * (kInv7 - z * (kInv9 - z * kInv11))));
    const double pc =
        one - z * (kInv2 - z * (kInv4 - z * (kInv6 - z * (kInv8 - z * (kInv10 - z * kInv12)))));
    const int32_t q = int32_t(k) & 3;
    // q = 0: (sin r, cos r), 1: (cos r, -sin r), 2: (-sin r, -cos r),
    // 3: (-cos r, sin r).
    const bool swap = (q & 1) != 0;
    const double sm = swap ? pc : ps;
    const double cm = swap ? ps : pc;
    return {(q & 2) != 0 ? -sm : sm, (q == 1 || q == 2) ? -cm : cm};
}

/// e^t for |t| <= 0.35 (half of ln 2), to degree 9.
inline double expPoly(double t) GDSP_NONBLOCKING {
    constexpr double one = f64(0x3FF0000000000000ull);
    return one + t * (one + t * (kInv2 + t * (kInv3 + t * (kInv4 + t * (kInv5 + t * (kInv6 + t * (kInv7 + t * (kInv8 + t * kInv9))))))));
}

/// 2^n as a double, n an integer in [-1022, 1023].
inline double pow2(int32_t n) GDSP_NONBLOCKING { return std::bit_cast<double>(uint64_t(n + 1023) << 52); }

// ln 2 in two parts (fdlibm's): kLn2Hi has 32 significant bits, so k
// kLn2Hi is exact for |k| < 2^11; kLn2Lo is ln 2 - kLn2Hi rounded.
inline constexpr double kLn2Hi = f64(0x3FE62E42FEE00000ull);
inline constexpr double kLn2Lo = f64(0x3DEA39EF35793C76ull);
inline constexpr double kLog2e = f64(0x3FF71547652B82FEull);   // 1 / ln 2
inline constexpr double kSqrtHalfD = f64(0x3FE6A09E667F3BCDull);

/// k ln 2 + ln(1 + f) + c, for f = m - 1 with m in [sqrt(1/2), sqrt(2))
/// (so s = f / (2 + f) lies in [-0.1716, 0.1716]) and a small correction
/// c (log1p's rounding of 1 + x, 0 otherwise). ln(1 + f) = 2 atanh(s) =
/// f - s (f - R) with R = 2 s^2 / 3 + 2 s^4 / 5 + ... + 2 s^20 / 21 (the
/// truncation below 2^-60 of the result), arranged as fdlibm's e_log.c and
/// s_log1p.c so f, exact, carries the leading bits and only the small
/// terms round: within about an ulp of double.
inline double logCore(double f, double k, double c) GDSP_NONBLOCKING {
    constexpr double half = f64(0x3FE0000000000000ull);
    constexpr double two = f64(0x4000000000000000ull);
    // 2 / (2 j + 1), j = 1...10.
    constexpr double l1 = f64(0x3FE5555555555555ull);
    constexpr double l2 = f64(0x3FD999999999999Aull);
    constexpr double l3 = f64(0x3FD2492492492492ull);
    constexpr double l4 = f64(0x3FCC71C71C71C71Cull);
    constexpr double l5 = f64(0x3FC745D1745D1746ull);
    constexpr double l6 = f64(0x3FC3B13B13B13B14ull);
    constexpr double l7 = f64(0x3FC1111111111111ull);
    constexpr double l8 = f64(0x3FBE1E1E1E1E1E1Eull);
    constexpr double l9 = f64(0x3FBAF286BCA1AF28ull);
    constexpr double l10 = f64(0x3FB8618618618618ull);

    const double s = f / (two + f);
    const double z = s * s;
    const double r = z * (l1 + z * (l2 + z * (l3 + z * (l4 + z * (l5 + z * (l6 + z * (l7 + z * (l8 + z * (l9 + z * l10)))))))));
    const double hfsq = half * f * f;
    return k * kLn2Hi - ((hfsq - (s * (hfsq + r) + (k * kLn2Lo + c))) - f);
}

/// ln a in double for a finite positive float (subnormals included).
inline double lnPositive(float a) GDSP_NONBLOCKING {
    constexpr float minNormal = std::bit_cast<float>(0x00800000u);
    constexpr float two23 = std::bit_cast<float>(0x4B000000u);
    constexpr float sqrtHalf = std::bit_cast<float>(0x3F3504F3u);
    constexpr double one = f64(0x3FF0000000000000ull);
    constexpr double two = f64(0x4000000000000000ull);

    const bool sub = a < minNormal;
    const float as = sub ? a * two23 : a;
    const uint32_t b = std::bit_cast<uint32_t>(as);
    int32_t e = int32_t((b >> 23) & 0xFFu) - 126 - (sub ? 23 : 0);
    const float mh = std::bit_cast<float>((b & 0x007FFFFFu) | 0x3F000000u);   // [0.5, 1)
    const bool low = mh < sqrtHalf;
    e -= low ? 1 : 0;
    const double m = low ? double(mh) * two : double(mh);
    return logCore(m - one, double(e), 0.0);
}

} // namespace portable

/// The portable sin: odd bit for bit (-0 stays -0); NaN returns the input,
/// an infinity NaN; |x| >= 2^20 a signed 0.
inline float portableSin(float x) GDSP_NONBLOCKING {
    const uint32_t xb = std::bit_cast<uint32_t>(x);
    const float a = std::bit_cast<float>(xb & 0x7FFFFFFFu);
    const bool inRange = a < portable::kTrigLimit;   // false for NaN and inf
    const float m = float(portable::sinCosCore(inRange ? double(a) : 0.0).s);
    const float v = std::bit_cast<float>(std::bit_cast<uint32_t>(m) ^ (xb & 0x80000000u));
    // An infinity gives the quiet NaN (a fixed bit pattern: inf - inf has
    // a platform's own sign); a NaN input is returned as it came.
    return a == a ? (a < portable::kInf ? v : portable::kNaN) : x;
}

/// The portable cos: even; NaN returns the input, an infinity NaN;
/// |x| >= 2^20 gives 1.
inline float portableCos(float x) GDSP_NONBLOCKING {
    const uint32_t xb = std::bit_cast<uint32_t>(x);
    const float a = std::bit_cast<float>(xb & 0x7FFFFFFFu);
    const bool inRange = a < portable::kTrigLimit;
    const float v = float(portable::sinCosCore(inRange ? double(a) : 0.0).c);
    return a == a ? (a < portable::kInf ? v : portable::kNaN) : x;
}

/// portableSin for one value at a time (ruling 8): the same reduction, and
/// only the polynomial the quadrant needs (sinCosCore evaluates both and
/// selects). Every expression is sinCosCore's, so the result is the same
/// bit for bit (PortableMathTests.scalarSinMatches). For Tape's four
/// per-sample wow / flutter sins.
inline float portableSinScalar(float x) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr double twoOverPi = f64(0x3FE45F306DC9C883ull);
    constexpr double pio2Hi = f64(0x3FF921FB54400000ull);
    constexpr double pio2Lo = f64(0x3DD0B4611A626331ull);
    constexpr double half = f64(0x3FE0000000000000ull);
    constexpr double one = f64(0x3FF0000000000000ull);

    const uint32_t xb = std::bit_cast<uint32_t>(x);
    const float af = std::bit_cast<float>(xb & 0x7FFFFFFFu);
    if (!(af == af)) { return x; }
    if (!(af < kInf)) { return kNaN; }
    const double a = af < kTrigLimit ? double(af) : 0.0;
    const double k = std::floor(a * twoOverPi + half);
    const double r = (a - k * pio2Hi) - k * pio2Lo;
    const double z = r * r;
    const int32_t q = int32_t(k) & 3;
    double sm;
    if ((q & 1) != 0) {
        sm = one - z * (kInv2 - z * (kInv4 - z * (kInv6 - z * (kInv8 - z * (kInv10 - z * kInv12)))));
    } else {
        sm = r - r * z * (kInv3 - z * (kInv5 - z * (kInv7 - z * (kInv9 - z * kInv11))));
    }
    const float m = float((q & 2) != 0 ? -sm : sm);
    return std::bit_cast<float>(std::bit_cast<uint32_t>(m) ^ (xb & 0x80000000u));
}

/// portableTanh for one value at a time (ruling 8): the same three paths,
/// branched instead of selected, so a call pays only for the path it
/// takes (the polynomial below 0.625; the exp and the divide from there to
/// 9). Every expression is PortableTanh.h's, so the result is the same bit
/// for bit (PortableMathTests.scalarTanhMatches). For the per-sample tanh
/// of the master stages, whose loops carry state and do not vectorise;
/// the soft-clip loop keeps the branch-free one.
inline float portableTanhScalar(float x) GDSP_NONBLOCKING {
    constexpr float c4 = std::bit_cast<float>(0xBBBAF0EAu);
    constexpr float c3 = std::bit_cast<float>(0x3CA9134Eu);
    constexpr float c2 = std::bit_cast<float>(0xBD5C1E2Du);
    constexpr float c1 = std::bit_cast<float>(0x3E088393u);
    constexpr float c0 = std::bit_cast<float>(0xBEAAAA99u);
    constexpr float small = std::bit_cast<float>(0x3F200000u);   // 0.625
    constexpr float limit = std::bit_cast<float>(0x41100000u);   // 9
    constexpr float one = std::bit_cast<float>(0x3F800000u);
    constexpr float two = std::bit_cast<float>(0x40000000u);

    const uint32_t xb = std::bit_cast<uint32_t>(x);
    const float a = std::bit_cast<float>(xb & 0x7FFFFFFFu);
    if (!(a == a)) { return x; }
    float m;
    if (a < small) {
        const float z = a * a;
        m = ((((c4 * z + c3) * z + c2) * z + c1) * z + c0) * z * a + a;
    } else if (a < limit) {
        const float e = portableExp(two * a);
        m = one - two / (e + one);
    } else {
        m = one;
    }
    return std::bit_cast<float>(std::bit_cast<uint32_t>(m) | (xb & 0x80000000u));
}

/// The portable exp2 on [-126, 128): below -126 it returns 0 (no
/// subnormals), at or above 128 +inf; NaN returns the input.
inline float portableExp2(float x) GDSP_NONBLOCKING {
    constexpr float half = std::bit_cast<float>(0x3F000000u);
    constexpr float lo = std::bit_cast<float>(0xC2FC0000u);   // -126
    constexpr float hi = std::bit_cast<float>(0x43000000u);   // 128
    constexpr float inf = portable::kInf;

    // Clamp first, NaN to 0, so the integer conversion is always defined.
    float c = x < hi ? x : hi;
    c = c > lo ? c : lo;
    c = x == x ? c : 0.0f;
    const float n = std::floor(c + half);
    const double r = double(c - n);   // exact in float
    float v = float(portable::expPoly(r * portable::kLn2) * portable::pow2(int32_t(n)));
    v = x < lo ? 0.0f : v;
    v = x >= hi ? inf : v;
    return x == x ? v : x;
}

/// The portable exp for any argument (PortableTanh.h's `portableExp` is a
/// float polynomial for [0, 18] only and stays as it is). Below -87.25 it
/// returns 0 (no subnormals), from 88.7228394 (the float above ln FLT_MAX)
/// on +inf; NaN returns the input.
inline float portableExpWide(float x) GDSP_NONBLOCKING {
    constexpr double log2e = portable::f64(0x3FF71547652B82FEull);
    constexpr double half = portable::f64(0x3FE0000000000000ull);
    constexpr float lo = std::bit_cast<float>(0xC2AE8000u);   // -87.25
    constexpr float hi = std::bit_cast<float>(0x42B17218u);   // 88.7228394
    constexpr float inf = portable::kInf;

    float c = x < hi ? x : hi;
    c = c > lo ? c : lo;
    c = x == x ? c : 0.0f;
    const double d = double(c);
    const double n = std::floor(d * log2e + half);
    const double t = d - n * portable::kLn2;
    float v = float(portable::expPoly(t) * portable::pow2(int32_t(n)));
    v = x < lo ? 0.0f : v;
    v = x >= hi ? inf : v;
    return x == x ? v : x;
}

/// The portable 10^x. Below -37.875 it returns 0 (no subnormals), from
/// 38.5318413 (the float above log10 FLT_MAX) on +inf; NaN returns the
/// input.
inline float portableExp10(float x) GDSP_NONBLOCKING {
    constexpr double log2Of10 = portable::f64(0x400A934F0979A371ull);
    constexpr double ln10 = portable::f64(0x40026BB1BBB55516ull);
    constexpr double half = portable::f64(0x3FE0000000000000ull);
    constexpr float lo = std::bit_cast<float>(0xC2178000u);   // -37.875
    constexpr float hi = std::bit_cast<float>(0x421A209Bu);   // 38.5318413
    constexpr float inf = portable::kInf;

    float c = x < hi ? x : hi;
    c = c > lo ? c : lo;
    c = x == x ? c : 0.0f;
    const double d = double(c);
    const double n = std::floor(d * log2Of10 + half);
    const double t = d * ln10 - n * portable::kLn2;
    float v = float(portable::expPoly(t) * portable::pow2(int32_t(n)));
    v = x < lo ? 0.0f : v;
    v = x >= hi ? inf : v;
    return x == x ? v : x;
}

/// The portable log10, subnormals included: x = m 2^e with m in
/// [sqrt(1/2), sqrt(2)), ln m = 2 atanh((m - 1) / (m + 1)) to s^11, the
/// result e log10(2) + ln m / ln 10. 0 (either sign) gives -inf, a
/// negative number NaN, +inf itself; NaN returns the input.
inline float portableLog10(float x) GDSP_NONBLOCKING {
    constexpr float sqrtHalf = std::bit_cast<float>(0x3F3504F3u);
    constexpr float minNormal = std::bit_cast<float>(0x00800000u);
    constexpr float two23 = std::bit_cast<float>(0x4B000000u);
    constexpr float inf = portable::kInf;
    constexpr double one = portable::f64(0x3FF0000000000000ull);
    constexpr double two = portable::f64(0x4000000000000000ull);
    constexpr double third = portable::f64(0x3FD5555555555555ull);
    constexpr double fifth = portable::f64(0x3FC999999999999Aull);
    constexpr double seventh = portable::f64(0x3FC2492492492492ull);
    constexpr double ninth = portable::f64(0x3FBC71C71C71C71Cull);
    constexpr double eleventh = portable::f64(0x3FB745D1745D1746ull);
    constexpr double log10Of2 = portable::f64(0x3FD34413509F79FFull);
    constexpr double invLn10 = portable::f64(0x3FDBCB7B1526E50Eull);

    // A subnormal is scaled up by 2^23 (exact) first.
    const bool sub = x < minNormal;
    const float xs = sub ? x * two23 : x;
    const uint32_t b = std::bit_cast<uint32_t>(xs);
    // xs = m * 2^e, m in [0.5, 1), then [sqrt(1/2), sqrt(2)).
    int32_t e = int32_t((b >> 23) & 0xFFu) - 126 - (sub ? 23 : 0);
    const float mh = std::bit_cast<float>((b & 0x007FFFFFu) | 0x3F000000u);
    const bool low = mh < sqrtHalf;
    e -= low ? 1 : 0;
    const double m = low ? double(mh) * two : double(mh);
    const double s = (m - one) / (m + one);
    const double z = s * s;
    const double lnm = two * s * (one + z * (third + z * (fifth + z * (seventh + z * (ninth + z * eleventh)))));
    float v = float(double(e) * log10Of2 + lnm * invLn10);
    v = x == 0.0f ? -inf : v;
    v = x < 0.0f ? portable::kNaN : v;
    v = x == inf ? inf : v;
    return x == x ? v : x;
}

/// The portable natural log (portable libm follow-up), subnormals
/// included: ln |x| in double by portable::lnPositive, rounded to float
/// once. 0 (either sign) gives -inf, a negative number NaN, +inf itself;
/// NaN returns the input.
inline float portableLog(float x) GDSP_NONBLOCKING {
    constexpr float inf = portable::kInf;
    if (!(x == x)) { return x; }
    if (x < 0.0f) { return portable::kNaN; }
    if (x == 0.0f) { return -inf; }
    if (x == inf) { return inf; }
    return float(portable::lnPositive(x));
}

/// The portable pow (portable libm follow-up): 2^(y log2 |x|) in double,
/// log2 |x| = ln |x| / ln 2 by portable::lnPositive and the power by
/// portableExp2's core, rounded to float once. Branched (one value at a
/// time; no site runs it over a batch). C99's special values:
/// pow(x, +-0) = 1 and pow(1, y) = 1 for any x and y (NaN included),
/// pow(x, 1) = x; otherwise a NaN argument is returned; a negative finite
/// x with a non-integer y gives NaN; a negative x (or -0, -inf) with an
/// integer y takes the sign of y's parity (infinities and |y| >= 2^24 are
/// even); pow(-1, +-inf) = 1; +-0 and the infinities follow from ln 0 =
/// -inf and ln inf = +inf. A computed result below the smallest normal
/// float is 0 (pow(x, 1) returns x as is), one past FLT_MAX +inf.
inline float portablePow(float x, float y) GDSP_NONBLOCKING {
    using namespace portable;
    constexpr float one = std::bit_cast<float>(0x3F800000u);
    constexpr float halfF = std::bit_cast<float>(0x3F000000u);
    constexpr float minNormal = std::bit_cast<float>(0x00800000u);
    constexpr double half = f64(0x3FE0000000000000ull);
    constexpr double tHi = f64(0x4060000000000000ull);    // 128
    constexpr double tLo = f64(0xC063000000000000ull);    // -152
    constexpr float inf = kInf;

    if (y == 0.0f) { return one; }
    if (x == one) { return one; }
    if (!(x == x)) { return x; }
    if (!(y == y)) { return y; }
    if (y == one) { return x; }
    const uint32_t xb = std::bit_cast<uint32_t>(x);
    const float ax = std::bit_cast<float>(xb & 0x7FFFFFFFu);
    const bool yInt = std::floor(y) == y;   // true for the infinities
    const float hy = y * halfF;
    const bool yOdd = yInt && std::floor(hy) != hy;
    if (x < 0.0f && x > -inf && !yInt) { return kNaN; }
    float v;
    if (ax == one) {
        v = one;   // pow(-1, y), y an integer or an infinity
    } else {
        double t;
        if (ax == 0.0f) {
            t = y > 0.0f ? -double(inf) : double(inf);
        } else if (ax == inf) {
            t = y > 0.0f ? double(inf) : -double(inf);
        } else {
            t = double(y) * (lnPositive(ax) * kLog2e);   // inf for y = +-inf
        }
        if (t >= tHi) {
            v = inf;
        } else if (t < tLo) {
            v = 0.0f;
        } else {
            const double n = std::floor(t + half);
            const double r = t - n;   // exact
            const float w = float(expPoly(r * kLn2) * pow2(int32_t(n)));
            v = w < minNormal ? 0.0f : w;
        }
    }
    return (yOdd && (xb & 0x80000000u) != 0) ? -v : v;
}

} // namespace gdsp

// The double-precision forms (portable libm follow-up, ruling 7).
#include "PortableMathD.h"
