#include "PitchShift.h"
#include "PortableMath.h"

using namespace gdsp;

// The PITCH delay. Per channel a mirrored ring buffer and two read heads
// held as absolute delays (double) behind the write count. Both heads move
// by 1 - r per sample (r = 2^(SHIFT / 12)), so each reads at exactly r
// times the input speed, and they move with the TIME centre while it
// slews. One shared clock crossfades them with complementary raised-cosine
// weights (wIn + wOut = 1 exactly); when the fade completes the faded-out
// head is re-placed (weight 0, so silently) near its nominal start, at the
// candidate whose waveform best matches the head now playing.
//
// Loop gain: linear interpolation, the crossfade and the one-pole low-pass
// are each convex combinations of buffer samples, so up to FDBK 1 the
// feedback path's peak gain is at most FDBK at every SHIFT, GRAIN and
// FILTER. FDBK runs to 1.2: above 1 the loop gain is 1 + 4 (FDBK - 1)
// (makeup for the splices' loss per pass) and the loop runs away into an
// endless wash on purpose. A knee saturator on the fed-back value (exactly
// transparent up to 0.5, ceiling 0.6) bounds it at any gain; above FDBK 1
// it blends (with the high-pass, over 10 ms) into a soft law 0.6 tanh(v /
// 0.6) with no linear region, so the wash settles at a level that rises
// with FDBK instead of pinning at the ceiling. The saturator blends in
// over 10 ms only while the loop gain is above 0.95 (or the high-pass is
// still in), so a loud input at a lower FDBK is never saturated. A ~20 Hz
// high-pass blends in over 10 ms above FDBK 1 so the loop cannot latch at
// DC. With the loop gain at or below 0.95 both blends are 0 and the path
// is bit-exact with the plain `dry + FDBK * lp` loop at any input level.
//
// Portable math (no libm call but the IEEE-exact ones): the saturators' tanh
// is portableTanhScalar, the filter coefficients portableExpWide, the pitch
// ratio portableExp2D and the crossfade rotation portableCosD / portableSinD
// (double, as before), so the unit renders the same bits on any platform.

namespace {
constexpr int kL = 512;              // correlation window, samples
constexpr int kCoarseStep = 4;       // coarse pass: every 4th candidate
constexpr int kCoarseLen = kL / 4;   // over the window's centre quarter
constexpr int kCoarseOff = (kL - kCoarseLen) / 2;
constexpr int kFineRadius = 3;
constexpr int kMaxRefines = 4;       // extra fine passes for the nearest-start pick
constexpr float kNearFraction = 0.98f;  // plan review 3
constexpr float kScreenFraction = 0.9f; // coarse peaks worth refining
constexpr double kPi = 3.14159265358979323846;

struct Dot { float ab, bb; };

/// sum a*b and sum b*b in sixteen independent partial sums each (four
/// 4-wide vector accumulators), so the loop runs on SIMD without
/// reassociation flags and the adds do not wait on each other.
typedef float V4 __attribute__((ext_vector_type(4)));

V4 load4(const float *p) GDSP_NONBLOCKING {
    V4 v;
    __builtin_memcpy(&v, p, sizeof v);
    return v;
}

float hsum(V4 a, V4 b, V4 c, V4 d) GDSP_NONBLOCKING {
    const V4 s = (a + b) + (c + d);
    return (s.x + s.y) + (s.z + s.w);
}

Dot dot2(const float *a, const float *b, int n) GDSP_NONBLOCKING {
    V4 ab0 = 0, ab1 = 0, ab2 = 0, ab3 = 0, bb0 = 0, bb1 = 0, bb2 = 0, bb3 = 0;
    int i = 0;
    for (; i + 16 <= n; i += 16) {
        const V4 x0 = load4(a + i), x1 = load4(a + i + 4), x2 = load4(a + i + 8), x3 = load4(a + i + 12);
        const V4 y0 = load4(b + i), y1 = load4(b + i + 4), y2 = load4(b + i + 8), y3 = load4(b + i + 12);
        ab0 += x0 * y0; ab1 += x1 * y1; ab2 += x2 * y2; ab3 += x3 * y3;
        bb0 += y0 * y0; bb1 += y1 * y1; bb2 += y2 * y2; bb3 += y3 * y3;
    }
    float ab = hsum(ab0, ab1, ab2, ab3), bb = hsum(bb0, bb1, bb2, bb3);
    for (; i < n; ++i) { ab += a[i] * b[i]; bb += b[i] * b[i]; }
    return {ab, bb};
}

/// `dot2` of one `a` against two `b`s in one pass (`a` loaded once), each
/// with `dot2`'s accumulators, order and `hsum`: bit-identical to `dot2`.
void dot2x2(const float *a, const float *b0, const float *b1, int n, Dot out[2]) GDSP_NONBLOCKING {
    V4 ab0 = 0, ab1 = 0, ab2 = 0, ab3 = 0, bb0 = 0, bb1 = 0, bb2 = 0, bb3 = 0;
    V4 cd0 = 0, cd1 = 0, cd2 = 0, cd3 = 0, dd0 = 0, dd1 = 0, dd2 = 0, dd3 = 0;
    int i = 0;
    for (; i + 16 <= n; i += 16) {
        const V4 x0 = load4(a + i), x1 = load4(a + i + 4), x2 = load4(a + i + 8), x3 = load4(a + i + 12);
        const V4 y0 = load4(b0 + i), y1 = load4(b0 + i + 4), y2 = load4(b0 + i + 8), y3 = load4(b0 + i + 12);
        const V4 z0 = load4(b1 + i), z1 = load4(b1 + i + 4), z2 = load4(b1 + i + 8), z3 = load4(b1 + i + 12);
        ab0 += x0 * y0; ab1 += x1 * y1; ab2 += x2 * y2; ab3 += x3 * y3;
        bb0 += y0 * y0; bb1 += y1 * y1; bb2 += y2 * y2; bb3 += y3 * y3;
        cd0 += x0 * z0; cd1 += x1 * z1; cd2 += x2 * z2; cd3 += x3 * z3;
        dd0 += z0 * z0; dd1 += z1 * z1; dd2 += z2 * z2; dd3 += z3 * z3;
    }
    float ab = hsum(ab0, ab1, ab2, ab3), bb = hsum(bb0, bb1, bb2, bb3);
    float cd = hsum(cd0, cd1, cd2, cd3), dd = hsum(dd0, dd1, dd2, dd3);
    for (; i < n; ++i) {
        ab += a[i] * b0[i]; bb += b0[i] * b0[i];
        cd += a[i] * b1[i]; dd += b1[i] * b1[i];
    }
    out[0] = {ab, bb};
    out[1] = {cd, dd};
}

float dot1(const float *a, const float *b, int n) GDSP_NONBLOCKING {
    V4 s0 = 0, s1 = 0, s2 = 0, s3 = 0;
    int i = 0;
    for (; i + 16 <= n; i += 16) {
        s0 += load4(a + i) * load4(b + i);
        s1 += load4(a + i + 4) * load4(b + i + 4);
        s2 += load4(a + i + 8) * load4(b + i + 8);
        s3 += load4(a + i + 12) * load4(b + i + 12);
    }
    float s = hsum(s0, s1, s2, s3);
    for (; i < n; ++i) { s += a[i] * b[i]; }
    return s;
}

/// `dot1` of one `a` against four `b`s in one pass: `a` is loaded once,
/// and each b keeps its own four accumulators in `dot1`'s order and its
/// own `hsum`, so each result is bit-identical to `dot1(a, bk, n)`.
void dot1x4(const float *a, const float *b0, const float *b1, const float *b2, const float *b3, int n,
            float out[4]) GDSP_NONBLOCKING {
    V4 p0 = 0, p1 = 0, p2 = 0, p3 = 0, q0 = 0, q1 = 0, q2 = 0, q3 = 0;
    V4 r0 = 0, r1 = 0, r2 = 0, r3 = 0, t0 = 0, t1 = 0, t2 = 0, t3 = 0;
    int i = 0;
    for (; i + 16 <= n; i += 16) {
        const V4 x0 = load4(a + i), x1 = load4(a + i + 4), x2 = load4(a + i + 8), x3 = load4(a + i + 12);
        p0 += x0 * load4(b0 + i); p1 += x1 * load4(b0 + i + 4);
        p2 += x2 * load4(b0 + i + 8); p3 += x3 * load4(b0 + i + 12);
        q0 += x0 * load4(b1 + i); q1 += x1 * load4(b1 + i + 4);
        q2 += x2 * load4(b1 + i + 8); q3 += x3 * load4(b1 + i + 12);
        r0 += x0 * load4(b2 + i); r1 += x1 * load4(b2 + i + 4);
        r2 += x2 * load4(b2 + i + 8); r3 += x3 * load4(b2 + i + 12);
        t0 += x0 * load4(b3 + i); t1 += x1 * load4(b3 + i + 4);
        t2 += x2 * load4(b3 + i + 8); t3 += x3 * load4(b3 + i + 12);
    }
    float s0 = hsum(p0, p1, p2, p3), s1 = hsum(q0, q1, q2, q3);
    float s2 = hsum(r0, r1, r2, r3), s3 = hsum(t0, t1, t2, t3);
    for (; i < n; ++i) {
        s0 += a[i] * b0[i]; s1 += a[i] * b1[i]; s2 += a[i] * b2[i]; s3 += a[i] * b3[i];
    }
    out[0] = s0; out[1] = s1; out[2] = s2; out[3] = s3;
}

float sumSquares(const float *a, int n) GDSP_NONBLOCKING {
    V4 s0 = 0, s1 = 0, s2 = 0, s3 = 0;
    int i = 0;
    for (; i + 16 <= n; i += 16) {
        const V4 x0 = load4(a + i), x1 = load4(a + i + 4), x2 = load4(a + i + 8), x3 = load4(a + i + 12);
        s0 += x0 * x0; s1 += x1 * x1; s2 += x2 * x2; s3 += x3 * x3;
    }
    float s = hsum(s0, s1, s2, s3);
    for (; i < n; ++i) { s += a[i] * a[i]; }
    return s;
}

/// Signed correlation, normalised by the candidate's energy.
float score(Dot d, int n) GDSP_NONBLOCKING {
    return d.ab / std::sqrt(d.bb + 1e-12f * float(n));
}

float clampf(float v, float lo, float hi) GDSP_NONBLOCKING { return std::fmin(std::fmax(v, lo), hi); }

constexpr float kKnee = 0.5f;     // saturator: unity below the knee
constexpr float kCeiling = 0.6f;  // and never above the ceiling

/// The feedback saturator: `v` unchanged up to the knee, then a tanh
/// shoulder with slope 1 at the knee towards the ceiling.
float kneeSat(float v) GDSP_NONBLOCKING {
    const float a = std::fabs(v);
    if (!(a > kKnee)) { return v; }
    const float span = kCeiling - kKnee;
    const float s = kKnee + span * portableTanhScalar((a - kKnee) / span);
    return v < 0 ? -s : s;
}

/// The runaway saturator (FDBK > 1): `C tanh(v / C)`, no linear region,
/// so the loop settles where the loop gain times tanh(x / C) / (x / C) is
/// 1, and the wash level rises with FDBK (low at 1.02, near C at 1.2).
float softSat(float v) GDSP_NONBLOCKING {
    return kCeiling * portableTanhScalar(v / kCeiling);
}

void clearChannel(PitchShiftChannel &c, const GDSPPitchShift &p, double d) GDSP_NONBLOCKING {
    const int32_t total = p.n + p.guard;
    for (int32_t i = 0; i < total; ++i) { c.buf[i] = 0; }
    c.lp = 0;
    c.hx = 0;
    c.hy = 0;
    c.d[0] = d;
    c.d[1] = d;
}

/// Grain length and search radius at centre `target`; shorter grains at
/// short TIME, so the heads stay inside [2, 2 TIME - 2] (spec ruling
/// "Short TIME"). A head lives up to Ge + 2 samples (each half grain
/// rounds up to whole samples) and starts up to half a sample past the
/// search range (sub-sample placement), hence the - 1 and - 4 against the
/// plan's formula. dRead is the longest read delay (plan review 5).
struct Geometry { double ge, sEff, dRead; };
Geometry geometry(double target, double delta, double grain, double searchRadius) GDSP_NONBLOCKING {
    const double avail = target - 2.0;
    const double sEff = std::fmin(searchRadius, avail / 4.0);
    const double absDelta = std::fabs(delta);
    const double hiGrain = absDelta > 0 ? 2.0 * (avail - sEff - 1.0) / absDelta - 4.0 : INFINITY;
    const double ge = std::fmin(std::fmax(grain, 64.0), std::fmax(hiGrain, 16.0));
    return {ge, sEff, target + absDelta * ge / 2.0 + sEff};
}

/// Heads for a fresh start: the outgoing head (fading out from phi 0) at
/// mid-life, on the centre; the incoming one at its nominal start.
void placeFresh(GDSPPitchShift &p, double delta, double ge) GDSP_NONBLOCKING {
    for (auto &c : p.ch) {
        c.d[p.inHead] = p.centre - delta * ge / 2.0;
        c.d[1 - p.inHead] = p.centre;
    }
}

/// The search window of one placement: `ref` is the outgoing head's
/// window, candidate m starts at `cand0 + (mHi - m)`; both contiguous.
struct Search {
    const float *ref;
    const float *cand0;
    int64_t mLo, mHi;
};

/// The score check (`gdsp_debug_pitchshift_score_check`): `fast` against
/// the direct single-candidate score.
void checkScore(GDSPPitchShift &p, float fast, float direct) GDSP_NONBLOCKING {
    const double err = std::fabs(double(fast) - double(direct));
    if (err > p.scoreError || !(err == err)) { p.scoreError = err == err ? err : INFINITY; }
}

/// Best fine-pass candidate within +-kFineRadius of mc, and its
/// sub-sample offset from a parabola through its score and its
/// neighbours' (0 at the edge of the range or for a flat top).
void refine(GDSPPitchShift &p, const Search &s, int64_t mc, int64_t &mOut, float &sOut,
            double &fracOut) GDSP_NONBLOCKING {
    const int64_t lo = mc - kFineRadius < s.mLo ? s.mLo : mc - kFineRadius;
    const int64_t hi = mc + kFineRadius > s.mHi ? s.mHi : mc + kFineRadius;
    float v[2 * kFineRadius + 1];
    // Two candidates per pass (`dot2x2`), the odd one out alone.
    int64_t m = lo;
    for (; m + 1 <= hi; m += 2) {
        Dot d[2];
        dot2x2(s.ref, s.cand0 + (s.mHi - m), s.cand0 + (s.mHi - m - 1), kL, d);
        v[m - lo] = score(d[0], kL);
        v[m + 1 - lo] = score(d[1], kL);
        if (p.scoreCheck) {
            checkScore(p, v[m - lo], score(dot2(s.ref, s.cand0 + (s.mHi - m), kL), kL));
            checkScore(p, v[m + 1 - lo], score(dot2(s.ref, s.cand0 + (s.mHi - m - 1), kL), kL));
        }
    }
    if (m <= hi) { v[m - lo] = score(dot2(s.ref, s.cand0 + (s.mHi - m), kL), kL); }
    sOut = -INFINITY;
    mOut = mc;
    for (int64_t k = lo; k <= hi; ++k) {
        if (v[k - lo] > sOut) { sOut = v[k - lo]; mOut = k; }
    }
    fracOut = 0;
    if (mOut > lo && mOut < hi) {
        const double a = v[mOut - 1 - lo], b = v[mOut - lo], c = v[mOut + 1 - lo];
        const double den = a - 2.0 * b + c;
        if (den < 0) {
            fracOut = 0.5 * (a - c) / den;
            if (fracOut > 0.5) { fracOut = 0.5; } else if (fracOut < -0.5) { fracOut = -0.5; }
        }
    }
}

/// The new incoming head's delay for channel c (plan, "The algorithm",
/// step 4). The outgoing head is at dOut; the grain's nominal start is dNom.
double place(GDSPPitchShift &p, PitchShiftChannel &c, double dOut, double dNom, double sEff) GDSP_NONBLOCKING {
    p.splices += 1;
    if (p.searchDisabled) { return dNom; }
    const int64_t a0 = int64_t(std::floor(double(c.w) - dOut));
    const int64_t lead = c.w - a0;  // delay of sample a0, >= dOut
    // Plan review 7: centre the window on the outgoing head when it and
    // every candidate leave room for the half window ahead; else trail.
    const bool centred = dOut >= kL / 2 + 2 && dNom - sEff >= kL / 2 + 2;
    const int jlo = centred ? -kL / 2 : 0;
    const int jhi = jlo + kL;
    int64_t mLo = int64_t(std::ceil(dNom - sEff - dOut));
    int64_t mHi = int64_t(std::floor(dNom + sEff - dOut));
    // The candidate window inside [2, dMax]: newest sample at delay
    // lead + m + jlo >= 2, oldest at lead + m + jhi - 1 <= dMax.
    const int64_t mMin = 2 - lead - jlo;
    const int64_t mMax = int64_t(std::floor(p.dMax)) - lead - jhi + 1;
    if (mLo < mMin) { mLo = mMin; }
    if (mHi > mMax) { mHi = mMax; }
    if (mLo > mHi) { return dNom; }
    // ref[j] = x[a0 - j], j in [jlo, jhi), stored oldest first.
    const int64_t refBase = a0 - jhi + 1;
    Search s{c.buf + (refBase & p.mask), c.buf + ((refBase - mHi) & p.mask), mLo, mHi};
    if (sumSquares(s.ref, kL) < 1e-10f * float(kL)) { return dNom; }
    p.searches += 1;

    // Coarse pass: every 4th candidate over the window's centre quarter.
    int32_t count = 0;
    int32_t kBest = 0;
    float bestC = -INFINITY;
    // Candidate energies over the coarse window, slid by kCoarseStep from
    // one candidate to the next (double, so the running sum does not drift).
    const float *e0 = s.cand0 + kCoarseOff;
    double energy = 0;
    // Four candidates at a time (CPU, fix batch 0.9.2 (7)): their energies
    // slide in candidate order as before, then one `dot1x4` pass over the
    // shared reference window; scores and the best pick in candidate order.
    // Every score is bit-identical to the one-candidate pass (the score
    // check, `gdsp_debug_pitchshift_score_check`, recomputes each).
    const float *refC = s.ref + kCoarseOff;
    for (int64_t m = mLo; m <= mHi && count < p.coarseCap;) {
        int g = 0;
        int64_t at[4] = {0, 0, 0, 0};
        double en[4] = {0, 0, 0, 0};
        for (; g < 4 && m <= mHi && count + g < p.coarseCap; ++g, m += kCoarseStep) {
            const int64_t a = mHi - m;
            at[g] = a;
            if (m == mLo) {
                // Seeded in double too: a float seed after a loud window leaves
                // an error larger than a quiet candidate's whole energy.
                energy = 0;
                for (int t = 0; t < kCoarseLen; ++t) {
                    const double x = e0[a + t];
                    energy += x * x;
                }
            } else {
                for (int t = 0; t < kCoarseStep; ++t) {
                    const double in = e0[a + t], out = e0[a + kCoarseLen + t];
                    energy += in * in - out * out;
                }
            }
            en[g] = energy;
            if (p.energyCheck) {
                double direct = 0;
                for (int t = 0; t < kCoarseLen; ++t) {
                    const double x = e0[a + t];
                    direct += x * x;
                }
                const double err = std::fabs(energy - direct);
                if (err > p.energyError) { p.energyError = err; }
                if (energy < p.energyMin) { p.energyMin = energy; }
            }
        }
        float ab[4];
        if (g == 4) {
            dot1x4(refC, e0 + at[0], e0 + at[1], e0 + at[2], e0 + at[3], kCoarseLen, ab);
        } else {
            for (int j = 0; j < g; ++j) { ab[j] = dot1(refC, e0 + at[j], kCoarseLen); }
        }
        for (int j = 0; j < g; ++j, ++count) {
            const float v = score({ab[j], en[j] < 0 ? 0.0f : float(en[j])}, kCoarseLen);
            if (p.scoreCheck) {
                const float direct = dot1(refC, e0 + at[j], kCoarseLen);
                checkScore(p, v, score({direct, en[j] < 0 ? 0.0f : float(en[j])}, kCoarseLen));
            }
            p.coarse[count] = v;
            if (v > bestC) { bestC = v; kBest = count; }
        }
    }
    double dIn = dNom;
    if (bestC > 0) {
        int64_t mF;
        float sF;
        double fracF;
        refine(p, s, mLo + int64_t(kBest) * kCoarseStep, mF, sF, fracF);
        // Plan review 3: among candidates scoring at least 0.98 x the best,
        // the one nearest the nominal start. Walk the coarse peaks outward
        // from the nominal start; refine the first few that could qualify.
        const double target = dNom - dOut;  // m of the nominal start
        const double distF = std::fabs(double(mF) - target);
        int32_t k0 = int32_t(std::lround((target - double(mLo)) / kCoarseStep));
        if (k0 < 0) { k0 = 0; }
        if (k0 > count - 1) { k0 = count - 1; }
        int32_t lo = k0, hi = k0 + 1, refines = 0;
        int64_t mPick = mF;
        double fracPick = fracF;
        while (refines < kMaxRefines && (lo >= 0 || hi < count)) {
            bool useLo;
            if (lo < 0) { useLo = false; }
            else if (hi >= count) { useLo = true; }
            else {
                useLo = std::fabs(double(mLo + int64_t(lo) * kCoarseStep) - target)
                     <= std::fabs(double(mLo + int64_t(hi) * kCoarseStep) - target);
            }
            const int32_t k = useLo ? lo-- : hi++;
            const int64_t m = mLo + int64_t(k) * kCoarseStep;
            if (k == kBest || std::fabs(double(m) - target) > distF + kFineRadius) { break; }
            const bool peak = (k == 0 || p.coarse[k] >= p.coarse[k - 1])
                && (k == count - 1 || p.coarse[k] >= p.coarse[k + 1]);
            if (!peak || p.coarse[k] < kScreenFraction * bestC) { continue; }
            refines += 1;
            int64_t mR;
            float sR;
            double fracR;
            refine(p, s, m, mR, sR, fracR);
            if (sR >= kNearFraction * sF && std::fabs(double(mR) - target) < distF) {
                mPick = mR;
                fracPick = fracR;
                break;
            }
        }
        dIn = dOut + double(mPick) + fracPick;
    }
    const double off = std::fabs(dIn - dNom);
    if (off > p.maxAbsOffset) { p.maxAbsOffset = off; }
    return dIn;
}

/// The per-sample state of one channel, held in locals by the process loop.
struct Lane {
    float *buf;
    int64_t w;
    double d0, d1;
    float lp, hx, hy, hpMix, satMix;
};

inline Lane loadLane(const PitchShiftChannel &c) GDSP_NONBLOCKING {
    return {c.buf, c.w, c.d[0], c.d[1], c.lp, c.hx, c.hy, c.hpMix, c.satMix};
}

inline void storeLane(PitchShiftChannel &c, const Lane &l) GDSP_NONBLOCKING {
    c.w = l.w;
    c.d[0] = l.d0;
    c.d[1] = l.d1;
    c.lp = l.lp;
    c.hx = l.hx;
    c.hy = l.hy;
    c.hpMix = l.hpMix;
    c.satMix = l.satMix;
}

/// Linear read of a channel's ring `d` samples behind its write count `w`
/// (`mask` wraps the index).
inline float readAt(const float *buf, int64_t w, int32_t mask, double d) GDSP_NONBLOCKING {
    const double pos = double(w) - d;
    const double fl = std::floor(pos);
    const int64_t i0 = int64_t(fl);
    const float frac = float(pos - fl);
    const float a = buf[i0 & mask];
    const float b = buf[(i0 + 1) & mask];
    return a + frac * (b - a);
}

/// Block constants of the per-sample loop.
struct Block {
    float coeff, loopGain, gain0, hpR, hpTarget, hpStep;
    int32_t frames, mask, guard, n;
    double dMax;
    bool plain, gainRamp;
};

// The saturator engages above this loop gain (blend ramp: hpStep).
constexpr float kSatGain = 0.95f;

/// One channel's sample i: read, feedback, write, advance the heads.
GDSP_ALWAYS_INLINE void stepChannel(Lane &c, float *io, int32_t i, int32_t inHead, float wIn,
        float wOut, float mix, double step, const Block &k, int64_t &clamps) GDSP_NONBLOCKING {
    const float dry = io[i];
    const double dHin = inHead == 0 ? c.d0 : c.d1;
    const double dHout = inHead == 0 ? c.d1 : c.d0;
    float wet = wIn * readAt(c.buf, c.w, k.mask, dHin) + wOut * readAt(c.buf, c.w, k.mask, dHout);
    if (!std::isfinite(wet)) { wet = 0; }
    c.lp += k.coeff * (wet - c.lp);
    if (std::fabs(c.lp) < 1e-20f) { c.lp = 0; }
    float in;
    if (k.plain) {
        in = dry + k.loopGain * c.lp;
    } else {
        const float hp = c.lp - c.hx + k.hpR * c.hy;
        c.hx = c.lp;
        c.hy = std::fabs(hp) < 1e-20f ? 0.0f : hp;
        if (c.hpMix != k.hpTarget) {
            c.hpMix = k.hpTarget > c.hpMix ? std::fmin(c.hpMix + k.hpStep, 1.0f)
                                           : std::fmax(c.hpMix - k.hpStep, 0.0f);
        }
        const float src = c.hpMix == 0 ? c.lp : c.lp + c.hpMix * (c.hy - c.lp);
        const float g = k.gainRamp ? k.gain0 + (k.loopGain - k.gain0) * float(i + 1) / float(k.frames) : k.loopGain;
        const float satTarget = g > kSatGain || c.hpMix > 0 ? 1.0f : 0.0f;
        if (c.satMix != satTarget) {
            c.satMix = satTarget > c.satMix ? std::fmin(c.satMix + k.hpStep, 1.0f)
                                            : std::fmax(c.satMix - k.hpStep, 0.0f);
        }
        const float v = g * src;
        // Above FDBK 1 the knee law blends into the soft law with the
        // high-pass blend (same 10 ms ramp), so the steady wash level
        // follows FDBK; both laws stay under the 0.6 ceiling.
        float sat = v;
        if (c.satMix != 0) {
            const float kn = kneeSat(v);
            sat = c.hpMix == 0 ? kn : kn + c.hpMix * (softSat(v) - kn);
        }
        in = dry + (c.satMix == 0 ? v : v + c.satMix * (sat - v));
    }
    if (!std::isfinite(in)) { in = 0; }
    const int32_t idx = int32_t(c.w & k.mask);
    c.buf[idx] = in;
    if (idx < k.guard) { c.buf[idx + k.n] = in; }
    c.w += 1;
    io[i] = dry * (1.0f - mix) + wet * mix;
    c.d0 += step;
    if (c.d0 < 2.0) { c.d0 = 2.0; clamps += 1; }
    else if (c.d0 > k.dMax) { c.d0 = k.dMax; clamps += 1; }
    c.d1 += step;
    if (c.d1 < 2.0) { c.d1 = 2.0; clamps += 1; }
    else if (c.d1 > k.dMax) { c.d1 = k.dMax; clamps += 1; }
}

} // namespace

extern "C" GDSPPitchShift *gdsp_pitchshift_create(int32_t sampleRate) {
    auto *p = new GDSPPitchShift();
    p->sr = float(sampleRate > 0 ? sampleRate : 44100);
    int32_t n = 1;
    while (double(n) < 2.5 * double(p->sr)) { n <<= 1; }
    p->n = n;
    p->mask = n - 1;
    p->searchRadius = int32_t(std::lround(0.010 * double(p->sr)));
    p->guard = kL + 2 * p->searchRadius + 16;
    p->dMax = double(n - kL - 8);
    p->storage = new float[size_t(2) * size_t(n + p->guard)]();
    p->ch[0].buf = p->storage;
    p->ch[1].buf = p->storage + (n + p->guard);
    p->coarseCap = (2 * p->searchRadius) / kCoarseStep + 4;
    p->coarse = new float[size_t(p->coarseCap)]();
    gdsp_pitchshift_reset(p, 0.2f * p->sr);
    return p;
}

extern "C" void gdsp_pitchshift_destroy(GDSPPitchShift *p) {
    if (!p) { return; }
    delete[] p->storage;
    delete[] p->coarse;
    delete p;
}

extern "C" void gdsp_pitchshift_reset(GDSPPitchShift *p, float delaySamples) {
    if (!p) { return; }
    const double d = std::isfinite(delaySamples)
        ? std::fmin(std::fmax(double(delaySamples), 2.0), p->dMax) : 0.2 * double(p->sr);
    for (auto &c : p->ch) {
        clearChannel(c, *p, d);
        c.hpMix = 0;
        c.satMix = 0;
        c.w = 0;
    }
    p->phi = 0;
    p->cosPhi = 1;
    p->sinPhi = 0;
    p->inHead = 0;
    p->centre = d;
    p->lastTarget = d;
    p->fresh = true;
    p->lastGain = -1;
    p->hpLive = false;
}

extern "C" void gdsp_pitchshift_process(GDSPPitchShift *p, float *left, float *right, int32_t frames,
                                        const GDSPPitchShiftParams *prm) GDSP_NONBLOCKING {
    if (!p || !prm || !left || !right || frames <= 0) { return; }
    const float sr = p->sr;
    const float delay = std::isfinite(prm->delaySamples) ? prm->delaySamples : 0.2f * sr;
    const float shift = std::isfinite(prm->shiftSemis) ? clampf(prm->shiftSemis, -24.0f, 24.0f) : 0.0f;
    // GRAIN floored to 64 samples and capped at 0.5 s.
    const float grain = std::isfinite(prm->grainSamples) ? clampf(prm->grainSamples, 64.0f, 0.5f * sr) : 0.06f * sr;
    const float fb = std::isfinite(prm->feedback) ? clampf(prm->feedback, 0.0f, 1.2f) : 0.0f;
    // Loop gain: FDBK up to 1, then makeup above (1.2 -> 1.8).
    const float loopGain = fb > 1.0f ? 1.0f + 4.0f * (fb - 1.0f) : fb;
    // A gain change that touches the makeup range (either side above 1)
    // ramps across the block, so FDBK crossing 1 does not step the loop by
    // the makeup; changes at or below 1 step per block as they always have.
    const float gain0 = p->lastGain < 0 ? loopGain : p->lastGain;
    const bool gainRamp = !p->hardBlends && gain0 != loopGain && (gain0 > 1.0f || loopGain > 1.0f);
    p->lastGain = loopGain;
    // The high-pass (~20 Hz) and its blend toward 1 while FDBK > 1 (10 ms).
    const float hpR = portableExpWide(-2.0f * float(kPi) * 20.0f / sr);
    const float hpTarget = fb > 1.0f ? 1.0f : 0.0f;
    const float hpStep = p->hardBlends ? 1.0f : 1.0f / (0.010f * sr);
    // Plain block: the loop gain stays at or below kSatGain and both blends
    // are 0, so the loop is `dry + FDBK * lp` and the high-pass is skipped
    // (CPU). Its state is re-seeded (x1 = lp, y1 = 0) when a block needs it
    // again; the blend then ramps in from 0, so the seed makes no step.
    const bool plain = !gainRamp && loopGain <= kSatGain && hpTarget == 0
        && p->ch[0].hpMix == 0 && p->ch[1].hpMix == 0 && p->ch[0].satMix == 0 && p->ch[1].satMix == 0;
    if (!plain && !p->hpLive) {
        for (auto &c : p->ch) { c.hx = c.lp; c.hy = 0; }
    }
    p->hpLive = !plain;
    const float filterHz = std::isfinite(prm->filterHz) ? clampf(prm->filterHz, 20.0f, 0.49f * sr)
                                                        : std::fmin(20000.0f, 0.49f * sr);
    const float mix0 = std::isfinite(prm->mixStart) ? clampf(prm->mixStart, 0.0f, 1.0f) : 0.0f;
    const float mix1 = std::isfinite(prm->mixEnd) ? clampf(prm->mixEnd, 0.0f, 1.0f) : 0.0f;
    const double r = portableExp2D(double(shift) / 12.0);
    const double delta = 1.0 - r;
    const float coeff = 1.0f - portableExpWide(-2.0f * float(kPi) * filterHz / sr);

    // TIME: an unmodulated change snaps the centre once it has settled
    // (and, before the first sample, the heads too); otherwise it slews.
    const double target = std::fmin(std::fmax(double(delay), 2.0), p->dMax);
    if (target != p->lastTarget) {
        if (prm->modulated == 0 && p->centre == p->lastTarget) { p->centre = target; }
        p->lastTarget = target;
    }

    // Sized for the nearer of the target and the centre: while an upward
    // TIME sweep slews the centre (0.5 / sample), a grain sized for the
    // target would not fit at the lagging centre it is placed at, and its
    // heads would clamp at the 2-sample floor.
    const Geometry g = geometry(std::fmin(target, p->centre), delta, double(grain), double(p->searchRadius));
    const double sEff = g.sEff;
    const double ge = g.ge;
    const double inc = 2.0 / ge;
    // The crossfade's cos(pi phi) turns by pi inc per sample (a rotation,
    // re-seeded exactly at every wrap, so it cannot drift past one fade).
    const double cosInc = portableCosD(kPi * inc), sinInc = portableSinD(kPi * inc);

    // Before the first sample the heads take their places around the
    // centre (so a snapped TIME moves them too).
    if (p->fresh) { placeFresh(*p, delta, ge); }

    // Backstop: a non-finite filter state or buffer head clears the channel
    // and re-places its heads.
    for (auto &c : p->ch) {
        if (!std::isfinite(c.lp) || !std::isfinite(c.hy) || !std::isfinite(c.buf[(c.w - 1) & p->mask])) {
            clearChannel(c, *p, p->centre);
            c.d[p->inHead] = p->centre - delta * ge / 2.0;
        }
    }

    // The per-sample loop keeps each channel's state in its own locals, one
    // inlined step per channel, so at -Os it stays in registers (a loop over
    // the two channels is not unrolled there, and its state is stored and
    // reloaded every sample on the lp recursion); the MIX ramp sits under a
    // real branch, or it becomes a per-sample divide. The values and the
    // order of every operation are those of a plain per-channel loop;
    // the locals are written back before a splice placement (which reads the
    // struct) and at the end.
    Lane lane0 = loadLane(p->ch[0]), lane1 = loadLane(p->ch[1]);
    double centre = p->centre, phi = p->phi, cosPhi = p->cosPhi, sinPhi = p->sinPhi;
    int32_t inHead = p->inHead;
    int64_t clamps = 0;
    const Block k{coeff, loopGain, gain0, hpR, hpTarget, hpStep, frames, p->mask, p->guard, p->n, p->dMax,
                  plain, gainRamp};
    const bool mixRamp = mix0 != mix1;
    for (int32_t i = 0; i < frames; ++i) {
        double dD = target - centre;
        if (dD > 0.5) { dD = 0.5; centre += dD; }
        else if (dD < -0.5) { dD = -0.5; centre += dD; }
        else { centre = target; }
        const float wIn = 0.5f - 0.5f * float(cosPhi);
        const float wOut = 1.0f - wIn;
        float mix = mix0;
        if (mixRamp) { mix = mix0 + (mix1 - mix0) * float(i + 1) / float(frames); }
        const double step = delta + dD;
        stepChannel(lane0, left, i, inHead, wIn, wOut, mix, step, k, clamps);
        stepChannel(lane1, right, i, inHead, wIn, wOut, mix, step, k, clamps);
        phi += inc;
        {
            const double c0 = cosPhi, s0 = sinPhi;
            cosPhi = c0 * cosInc - s0 * sinInc;
            sinPhi = s0 * cosInc + c0 * sinInc;
        }
        if (phi >= 1.0) {
            phi -= 1.0;
            cosPhi = portableCosD(kPi * phi);
            sinPhi = portableSinD(kPi * phi);
            inHead ^= 1;
            const int32_t in = inHead;
            const double dNom = centre - delta * ge / 2.0;
            // phi, cosPhi, sinPhi and inHead are not written back here: the
            // placement reads only the channel's write count, ring and heads,
            // plus unit constants and counters.
            p->centre = centre;
            p->clamps += clamps;
            clamps = 0;
            storeLane(p->ch[0], lane0);
            storeLane(p->ch[1], lane1);
            for (auto &c : p->ch) {
                double dIn = delta == 0 ? centre : place(*p, c, c.d[1 - in], dNom, sEff);
                if (dIn < 2.0) { dIn = 2.0; p->clamps += 1; }
                else if (dIn > p->dMax) { dIn = p->dMax; p->clamps += 1; }
                c.d[in] = dIn;
            }
            lane0 = loadLane(p->ch[0]);
            lane1 = loadLane(p->ch[1]);
        }
    }
    p->fresh = false;
    storeLane(p->ch[0], lane0);
    storeLane(p->ch[1], lane1);
    p->centre = centre;
    p->phi = phi;
    p->cosPhi = cosPhi;
    p->sinPhi = sinPhi;
    p->inHead = inHead;
    p->clamps += clamps;
}

extern "C" void gdsp_debug_pitchshift_stats(const GDSPPitchShift *p, GDSPPitchShiftStats *out) {
    if (!p || !out) { return; }
    out->splices = p->splices;
    out->searches = p->searches;
    out->clamps = p->clamps;
    out->maxAbsOffset = p->maxAbsOffset;
    out->scoreError = p->scoreError;
}

extern "C" void gdsp_debug_pitchshift_score_check(GDSPPitchShift *p, int32_t enable) {
    if (!p) { return; }
    p->scoreCheck = enable != 0;
    p->scoreError = 0;
}

extern "C" void gdsp_debug_pitchshift_geometry(const GDSPPitchShift *p, float delaySamples, float shiftSemis,
                                               float grainSamples, double *grainOut, double *readOut) {
    if (!p || !grainOut || !readOut) { return; }
    const double target = std::fmin(std::fmax(double(delaySamples), 2.0), p->dMax);
    const double grain = std::fmin(std::fmax(double(grainSamples), 64.0), 0.5 * double(p->sr));
    const Geometry g = geometry(target, 1.0 - portableExp2D(double(shiftSemis) / 12.0), grain,
                                double(p->searchRadius));
    *grainOut = g.ge;
    *readOut = g.dRead;
}

extern "C" void gdsp_debug_pitchshift_energy_check(GDSPPitchShift *p, int32_t enable, double *maxError,
                                                   double *minEnergy) {
    if (!p) { return; }
    if (maxError) { *maxError = p->energyError; }
    if (minEnergy) { *minEnergy = p->energyMin; }
    p->energyCheck = enable != 0;
    p->energyError = 0;
    p->energyMin = INFINITY;
}

extern "C" void gdsp_debug_pitchshift_clear_stats(GDSPPitchShift *p) {
    if (!p) { return; }
    p->splices = 0;
    p->searches = 0;
    p->clamps = 0;
    p->maxAbsOffset = 0;
}

extern "C" void gdsp_debug_pitchshift_disable_search(GDSPPitchShift *p, int32_t disable) {
    if (p) { p->searchDisabled = disable != 0; }
}

extern "C" void gdsp_debug_pitchshift_hard_blends(GDSPPitchShift *p, int32_t hard) {
    if (p) { p->hardBlends = hard != 0; }
}
