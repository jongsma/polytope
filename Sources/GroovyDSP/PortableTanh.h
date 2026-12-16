#pragma once
#include <bit>
#include <cmath>
#include <cstdint>
#include "include/GroovyDSP.h"

/// Asks clang to vectorise the loop that follows: the release build's -Os
/// cost model declines the portable batch loops on its own (portable libm
/// follow-up Task 7). Only for loops whose elements are independent: on a
/// loop with an accumulator (a sum, a peak) vectorize(enable) lets clang
/// reorder the floating-point reduction and changes results.
#if defined(__clang__)
#define GDSP_VECTORIZE _Pragma("clang loop vectorize(enable)")
#define GDSP_VECTORIZE_INTERLEAVE _Pragma("clang loop vectorize(enable) interleave(enable)")
#else
#define GDSP_VECTORIZE
#define GDSP_VECTORIZE_INTERLEAVE
#endif

/// Inlining control without compiler-specific spellings at the sites.
/// GDSP_ALWAYS_INLINE includes `inline` (a batch helper the -Os inliner
/// would otherwise keep out of line, so the calling loop does not
/// vectorise); GDSP_NOINLINE keeps a function out of line (a layout cost
/// measured when inlined). Empty on a compiler that knows neither form.
#if defined(__clang__) || defined(__GNUC__)
#define GDSP_ALWAYS_INLINE __attribute__((always_inline)) inline
#define GDSP_NOINLINE __attribute__((noinline))
#elif defined(_MSC_VER)
#define GDSP_ALWAYS_INLINE __forceinline
#define GDSP_NOINLINE __declspec(noinline)
#else
#define GDSP_ALWAYS_INLINE inline
#define GDSP_NOINLINE
#endif

// The portable tanh of the master soft clip (FX to C++ item 4, ruling 9),
// once written identically to a Swift PortableTanh (deleted in
// post-migration clean-up A). Portable, so it gives the same bits on any
// platform: no libm, no Apple routine, every constant a bit pattern.
// cephes tanhf / expf:
//
//   |x| < 0.625        ((((c4 z + c3) z + c2) z + c1) z + c0) * z * a + a, z = a * a
//   0.625 <= |x| < 9   1 - 2 / (e + 1), e = portableExp(2 |x|)
//   |x| >= 9           1
//
// the sign of x restored from its sign bit (-0 stays -0, odd bit for bit),
// NaN returns the input. Branch-free (every path computed, then selected)
// so the soft-clip loop vectorises; the exp argument is clamped to [0, 18]
// first, NaN to 0. Pinned by PortableTanhTests (a golden table) and the
// `release-tanh` fixtures.

namespace gdsp {

/// cephes expf for x in [0, 18] (outside: undefined): n = floor(x log2e +
/// 0.5), Cody-Waite r = (x - n C1) - n C2, the degree-5 polynomial, times
/// 2^n built from the exponent bits.
inline float portableExp(float x) GDSP_NONBLOCKING {
    constexpr float log2e = std::bit_cast<float>(0x3FB8AA3Bu);
    constexpr float half = std::bit_cast<float>(0x3F000000u);
    constexpr float c1 = std::bit_cast<float>(0x3F318000u);   // 0.693359375
    constexpr float c2 = std::bit_cast<float>(0xB95E8083u);   // -2.12194440e-4
    constexpr float p0 = std::bit_cast<float>(0x39506967u);
    constexpr float p1 = std::bit_cast<float>(0x3AB743CEu);
    constexpr float p2 = std::bit_cast<float>(0x3C088908u);
    constexpr float p3 = std::bit_cast<float>(0x3D2AA9C1u);
    constexpr float p4 = std::bit_cast<float>(0x3E2AAAAAu);
    constexpr float p5 = std::bit_cast<float>(0x3F000000u);
    constexpr float one = std::bit_cast<float>(0x3F800000u);
    // 2^23 + 127: adding it to the integer n (0...26) puts n + 127 in the
    // low mantissa bits, exactly.
    constexpr float magic = std::bit_cast<float>(0x4B00007Fu);

    const float n = std::floor(x * log2e + half);
    const float r = (x - n * c1) - n * c2;
    const float z = r * r;
    const float p = (((((p0 * r + p1) * r + p2) * r + p3) * r + p4) * r + p5) * z + r + one;
    const float scale = std::bit_cast<float>(std::bit_cast<uint32_t>(n + magic) << 23);
    return p * scale;
}

/// The portable tanh (see the file comment).
inline float portableTanh(float x) GDSP_NONBLOCKING {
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
    // Clamp before the exp: [0, 9], NaN to 0.
    float c = a < limit ? a : limit;
    c = a == a ? c : 0.0f;
    const float z = c * c;
    const float poly = ((((c4 * z + c3) * z + c2) * z + c1) * z + c0) * z * c + c;
    const float e = portableExp(two * c);
    const float big = one - two / (e + one);
    float m = a < limit ? big : one;
    m = a < small ? poly : m;
    const float sgn = std::bit_cast<float>(std::bit_cast<uint32_t>(m) | (xb & 0x80000000u));
    return a == a ? sgn : x;
}

/// The soft clip's ceiling, Const.softClipCeiling (0.98).
constexpr float kSoftClipCeiling = std::bit_cast<float>(0x3F7AE148u);

/// The master soft clip in place: portableTanh(x) * 0.98.
inline void softClip(float *buf, int32_t frames) GDSP_NONBLOCKING {
    // Vectorised: every path is plain IEEE arithmetic and selects, so the
    // vector loop gives the scalar results bit for bit (softClipLoopMatchesScalar).
    // Caution: vectorize(enable) lets clang reorder floating-point
    // reductions; never copy it onto a loop with an accumulator (a sum, a
    // peak), where it changes results. Here each element is independent.
GDSP_VECTORIZE_INTERLEAVE
    for (int32_t i = 0; i < frames; ++i) buf[i] = portableTanh(buf[i]) * kSoftClipCeiling;
}

} // namespace gdsp
