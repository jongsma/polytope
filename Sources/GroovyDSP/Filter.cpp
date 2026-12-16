#include "Filter.h"
#include "VoicePool.h"

using namespace gdsp;

namespace {
constexpr int kFade = 192;                 // samples for the raised-cosine type and on / off crossfades
// MODEL, SVF SLOPE and scream VOICE changes (a change of engine) use
// kEngineFade: the incoming engine starts cleared or seeded (`startFade`)
// and a resonant filter rings up during the fade. It was 512 for the
// ladder (single switches measured smoother: SVF 12 LP -> SVF 24 LP 1.9x
// the steady curvature against 2.6x at 192; the bar is 3x). With the
// scream engines the release bench "screams switching" (every filter
// changing engine in one block) missed the 25 % gate at 512 (max 30.0 %,
// p99 26.4 %; "ladders switching" 27.8 %), so it is 192, the documented
// fallback (spec Clarification 1). TYPE changes use 192 too.
constexpr int kEngineFade = 192;
constexpr float kInputHeadroom = 4.0f;     // drive saturator: H * tanh(x / H + bias)
constexpr float kDriveMaxLog2 = 5.0f;      // DRIVE 1 = 32x (+30 dB) into the saturator
constexpr float kDriveBias = 0.5f;         // bias at DRIVE 1, tanh units: asymmetry (even harmonics)
constexpr float kDcHz = 25.0f;             // one-pole DC blocker after the biased saturator
constexpr float kDither = 1e-6f;           // -120 dBFS, starts self-oscillation from silence
constexpr float kMinHz = 20.0f;
constexpr float kMaxHzFraction = 0.45f;
constexpr float kMinBpR = 0.025f;          // BP normalisation floor (Q 20)
constexpr double kPi = 3.14159265358979323846;
constexpr int kDriveChunk = 32;  // frames the drive runs ahead of the filters (`gdsp_filter_process`)
// The ladder's breathing resonance (ladder warmth Task 3, spec part 4):
// above RES 15 the feedback ducks with the drive output's envelope, k_eff =
// k (1 - kBreathDepth t min(envS, 1)), t = clamp((RES - 15) / 5, 0, 1).
// Depth and release are listening constants. The 5 ms attack (not 1 ms)
// keeps the detector off the kick's 52 Hz body cycle: a 1 ms attack
// followed it and put k-ripple products at -131 dBFS in 2-5 kHz.
constexpr float kBreathDepth = 0.15f;
constexpr float kBreathResStart = 15.0f, kBreathResSpan = 5.0f;
constexpr float kBreathAttackS = 0.005f;
constexpr float kBreathReleaseS = 0.3f;
constexpr float kBreathSmoothS = 0.015f;

// kClip / kDiode are computed only when `hasKClip` / `hasKDiode` (the
// target's scream voicing, or both when `sanitize` is asked for both).
struct Targets {
    float logHz, r, r24, drive; bool on; int tap; float k, bass, res, kClip, kDiode;
    bool hasKClip, hasKDiode;
};

/// Raised-cosine shape of a 0...1 fade position: no slope corner at
/// either end, so a crossfade on a ringing filter does not click.
float fadeShape(float m) GDSP_NONBLOCKING { return 0.5f - 0.5f * portableCos(float(kPi) * m); }

float clampf(float v, float lo, float hi) GDSP_NONBLOCKING { return std::fmin(std::fmax(v, lo), hi); }

Targets sanitize(const GDSPFilterParams &p, float sr, bool bothScream) GDSP_NONBLOCKING {
    const float hz = std::isfinite(p.cutoffHz) ? clampf(p.cutoffHz, kMinHz, kMaxHzFraction * sr) : 1000.0f;
    const float res = std::isfinite(p.res) ? p.res : 2.0f;
    const float drive = std::isfinite(p.drive) ? clampf(p.drive, 0.0f, 1.0f) : 0.0f;
    const int type = p.type < 0 ? 0 : (p.type > 3 ? 3 : int(p.type));
    const int model = (p.model == GDSP_FILTER_MODEL_LADDER || p.model == GDSP_FILTER_MODEL_SCREAM)
        ? int(p.model) : GDSP_FILTER_MODEL_SVF;
    const int slope = p.slope == GDSP_FILTER_SLOPE_24 ? GDSP_FILTER_SLOPE_24 : GDSP_FILTER_SLOPE_12;
    const float bass = std::isnan(p.bass) ? 1.0f : clampf(p.bass, 0.0f, 1.0f);
    const int voice = p.voice == GDSP_FILTER_VOICE_DIODE ? GDSP_FILTER_VOICE_DIODE : GDSP_FILTER_VOICE_CLIP;
    const bool scream = model == GDSP_FILTER_MODEL_SCREAM;
    const bool hasKClip = bothScream || (scream && voice == GDSP_FILTER_VOICE_CLIP);
    const bool hasKDiode = bothScream || (scream && voice == GDSP_FILTER_VOICE_DIODE);
    return {portableLog(hz), svfDamping(res), svf24Damping(res), drive, p.on != 0, filterTap(model, slope, type, voice),
            ladderFeedback(res), bass, clampf(res, 0.5f, 20.0f),
            hasKClip ? screamFeedback(GDSP_FILTER_VOICE_CLIP, res) : 0.0f,
            hasKDiode ? screamFeedback(GDSP_FILTER_VOICE_DIODE, res) : 0.0f, hasKClip, hasKDiode};
}

/// Drive constants for one DRIVE value: input gain, output trim, bias and
/// its offset tanh(bias), and the DC blocker's wet amount w.
struct DriveStage { float gain, trim, bias, biasOff, w; };

/// Per-sample steps of the ramped DriveStage fields. biasOff is not
/// ramped: it is tanh of the ramped bias.
struct DriveStep { float gain, trim, bias, w; };

/// tanh(1.0f * 0.25f / 4.0f) and tanh(1.0f / kInputHeadroom) as Darwin
/// libm gives them (portable libm follow-up, ruling 5: the literals are the
/// authority; PortableLiteralTests pins them to libm and the portable tanh).
// portable-literal: filterDriveTrim0Tanh
constexpr float kTrim0Tanh = std::bit_cast<float>(0x3D7FAACDu);
static_assert(std::bit_cast<uint32_t>(1.0f * 0.25f / 4.0f) == 0x3D800000u);
// portable-literal: filterHeadroomTanh
constexpr float kHeadroomTanh = std::bit_cast<float>(0x3E7ACBF5u);
static_assert(std::bit_cast<uint32_t>(1.0f / kInputHeadroom) == 0x3E800000u);

/// DRIVE 0 trim, computed with the pre-redesign expression (a -12 dBFS
/// reference at unity gain) so DRIVE 0 stays bit-identical.
float driveTrim0() GDSP_NONBLOCKING { return 0.25f / (4.0f * kTrim0Tanh); }

/// The trim holds a full-scale (1.0) peak at the DRIVE-0 level: it
/// divides by the larger of the two biased half-wave excursions.
DriveStage driveStage(float d) GDSP_NONBLOCKING {
    const float trim0 = driveTrim0();
    if (d == 0.0f) { return {1.0f, trim0, 0.0f, 0.0f, 0.0f}; }
    const float gain = portableExp2(kDriveMaxLog2 * d);
    const float a = gain / kInputHeadroom;
    const float bias = kDriveBias * d;
    const float biasOff = portableTanhScalar(bias);
    const float peak = std::fmax(portableTanhScalar(a + bias) - biasOff, biasOff - portableTanhScalar(bias - a));
    const float trim = trim0 * kHeadroomTanh / peak;
    return {gain, trim, bias, biasOff, std::fmin(1.0f, 10.0f * d)};
}

/// Antiderivative of tanh, ln cosh(v), without the overflow of cosh. The
/// constant -ln 2 cancels in the ADAA difference and is left out. The
/// branch-free forms of the portable exp and log1p (the same bits as
/// portableExpD / portableLog1pD), so the chunk's loop over it vectorises
/// (`adaaChunk`).
double lnCosh(double v) GDSP_NONBLOCKING {
    const double a = std::fabs(v);
    return a + portableLog1pDBranchFree(portableExpDBranchFree(-2.0 * a));
}

/// First-order antiderivative anti-aliasing of tanh(u + bias) between the
/// previous argument u1 and u (research 2.7): the mean of tanh over the
/// segment, evaluated in double because the F difference cancels. f1 =
/// F(u1 + bias) and f = F(u + bias) come precomputed for the whole chunk
/// (`adaaChunk`); the midpoint fallback uses neither.
float tanhAdaa(float u, float u1, float bias, double f1, double f) GDSP_NONBLOCKING {
    const double du = double(u) - double(u1);
    if (std::fabs(du) < 1e-4) { return float(portableTanhD(0.5 * (double(u) + double(u1)) + double(bias))); }
    return float((f - f1) / du);
}

/// The drive after its saturator value t: the operating point taken out,
/// the trim, then a one-pole DC blocker on side `lp` (state runs always; at
/// w 0 the subtraction leaves y unchanged bit for bit).
float driveOut(float t, const DriveStage &s, float &lp, float dcCoef) GDSP_NONBLOCKING {
    float y = kInputHeadroom * (t - s.biasOff) * s.trim;
    lp += dcCoef * (y - lp);
    // Decay to 0 instead of through denormals after silence.
    if (std::fabs(lp) < 1e-20f) { lp = 0.0f; }
    y -= s.w * lp;
    return y;
}

/// Saturator argument of drive input x: u = gain x / H.
float driveArg(float x, const DriveStage &s) GDSP_NONBLOCKING { return s.gain * x / kInputHeadroom; }

/// The plain tanh path of the biased saturator (DRIVE 0 at both block
/// ends, bit-identical): no ADAA, u1 kept current.
float applyDrivePlain(float x, const DriveStage &s, float &lp, float &u1, float dcCoef) GDSP_NONBLOCKING {
    const float u = driveArg(x, s);
    const float t = portableTanhScalar(u + s.bias);
    u1 = u;
    return driveOut(t, s, lp, dcCoef);
}

/// The ADAA path for argument u (`driveArg`) with f1 = F(u1 + bias) and f
/// = F(u + bias): ADAA is blended in with the blocker weight w over DRIVE
/// 0...0.1, as a hard switch would step the treble (first-order ADAA is a
/// 2-tap mean at 2x: quarter-sample delay, treble droop).
float applyDriveAdaa(float u, const DriveStage &s, float &lp, float &u1, double f1, double f,
                     float dcCoef) GDSP_NONBLOCKING {
    float t;
    if (s.w >= 1.0f) {
        t = tanhAdaa(u, u1, s.bias, f1, f);
    } else {
        const float plain = portableTanhScalar(u + s.bias);
        t = plain + s.w * (tanhAdaa(u, u1, s.bias, f1, f) - plain);
    }
    u1 = u;
    return driveOut(t, s, lp, dcCoef);
}

float select(int type, const SvfState::Out &o, float bpGain) GDSP_NONBLOCKING {
    switch (type) {
    case GDSP_FILTER_HP: return float(o.hp);
    case GDSP_FILTER_BP: return float(o.bp) * bpGain;
    case GDSP_FILTER_NOTCH: return float(o.lp + o.hp);
    default: return float(o.lp);
    }
}

/// One oversampled sample's filter input on the plain path: drive, then
/// dither.
double driveIn(FilterChannel &c, int s, float x, const DriveStage &ds, float dcCoef) GDSP_NONBLOCKING {
    return double(applyDrivePlain(x, ds, c.dcLp[s], c.adaaU1[s], dcCoef) + kDither * c.dither.bipolar());
}

/// The drive of frames [i0, i0 + n) on the ADAA path (n <= kDriveChunk),
/// in four passes over stack scratch (portable libm follow-up Task 10,
/// ruling 9 (a): the chunk's ln cosh calls in one branch-free loop).
/// 1: the drive controls of each frame (stepped as the frame loop steps
/// them) and every sample's argument u, upsampling in order. 2: per side,
/// the F values the ADAA means will read: a sample off the midpoint
/// fallback (|u - u1| >= 1e-4) reads F(u + bias) and F(u1 + bias), and the
/// latter is the previous sample's F when that one was computed at the
/// same bias (the same argument, so the same double), else its own entry.
/// A sample on the midpoint reads none, so silence computes no F. 3: the
/// F values in one vectorised loop. 4: the ADAA means, the DC blockers and
/// the dither in the per-frame order (side 0 even, odd, side 1 even, odd:
/// the shared dither stream as before). Not inlined: inlined into the
/// block loop, a batched loop slowed the DIODE ticks (measured: +5 % on a
/// DIODE FREQ ramp at -Os, the FREQ-ramp prewarp's batching attempt), a
/// layout cost.
GDSP_NOINLINE void adaaChunk(FilterChannel &c, float *const io[2], int i0, int n, DriveStage &ds, const DriveStep &dd,
               bool driveRamps, bool biasRamps, float dcCoef, double (*vIn)[2][2]) GDSP_NONBLOCKING {
    DriveStage dsF[kDriveChunk];
    float u[kDriveChunk][2][2];
    // At most two F per sample.
    double arg[kDriveChunk * 8];
    double f[kDriveChunk * 8];
    // Per sample, the entries of F(u1 + bias) and F(u + bias), -1 on the
    // midpoint fallback.
    int16_t at[kDriveChunk][2][2][2];
    for (int j = 0; j < n; ++j) {
        const int i = i0 + j;
        // A steady drive adds its zero steps on frame 0 only: the first add
        // can turn a -0.0 into +0.0, every later one is exact (review 3).
        if (driveRamps || i == 0) { ds.gain += dd.gain; ds.trim += dd.trim; ds.bias += dd.bias; ds.w += dd.w; }
        if (biasRamps) { ds.biasOff = portableTanhScalar(ds.bias); }
        dsF[j] = ds;
        for (int s = 0; s < 2; ++s) {
            float e = 0, o = 0;
            c.hb[s].up(io[s][i], e, o);
            u[j][s][0] = driveArg(e, ds);
            u[j][s][1] = driveArg(o, ds);
        }
    }
    int nArg = 0;
    for (int s = 0; s < 2; ++s) {
        float uPrev = c.adaaU1[s];
        float bPrev = 0.0f;
        bool prevF = false;   // the previous sample's F(u + bias) is entry prevAt
        int16_t prevAt = -1;
        for (int j = 0; j < n; ++j) {
            const float b = dsF[j].bias;
            for (int k = 0; k < 2; ++k) {
                const float uk = u[j][s][k];
                // The midpoint test of tanhAdaa (NaN takes the F path there too).
                if (!(std::fabs(double(uk) - double(uPrev)) < 1e-4)) {
                    if (prevF && bPrev == b) {
                        at[j][s][k][0] = prevAt;
                    } else {
                        at[j][s][k][0] = int16_t(nArg);
                        arg[nArg++] = double(uPrev) + double(b);
                    }
                    prevAt = int16_t(nArg);
                    at[j][s][k][1] = prevAt;
                    arg[nArg++] = double(uk) + double(b);
                    prevF = true;
                } else {
                    at[j][s][k][0] = -1;
                    at[j][s][k][1] = -1;
                    prevF = false;
                }
                uPrev = uk;
                bPrev = b;
            }
        }
    }
    GDSP_VECTORIZE
    for (int k = 0; k < nArg; ++k) { f[k] = lnCosh(arg[k]); }
    for (int j = 0; j < n; ++j) {
        for (int s = 0; s < 2; ++s) {
            for (int k = 0; k < 2; ++k) {
                const int16_t a1 = at[j][s][k][0];
                const int16_t a0 = at[j][s][k][1];
                const double f1 = a1 >= 0 ? f[a1] : 0.0;
                const double f0 = a0 >= 0 ? f[a0] : 0.0;
                vIn[j][s][k] = double(applyDriveAdaa(u[j][s][k], dsF[j], c.dcLp[s], c.adaaU1[s], f1, f0, dcCoef) +
                                      kDither * c.dither.bipolar());
            }
        }
    }
}

constexpr double kBwR = 0.70710678118654752;          // SVF 24 first stage: Q 0.707
constexpr float kBwBpGain = float(2.0 * kBwR);        // its BP normalisation (as bpGain)

/// One sample's ladder controls: feedback k, the BASS input's floor and
/// shelf amounts (`bassIn`: w b0 k and w (1 - b0) BASS k, w the playing
/// types' BASS weight, crossfaded with the fade), the NOTCH numerator's
/// k (b0 + (1 - b0) BASS), and the stage headroom from DRIVE.
/// `gt`, `m` and `ih` are `LadderState::tickPre`'s per-frame factors at
/// this k, h and the frame's g (both 2x ticks share them). `kOut` is the
/// frame's steady k (the RES law's, before the breathing), which the type
/// gains (`ladderGain`, `ladderOscTrim`) read in `ladderSelect`.
struct LadderStep { double k, floor, shelf, bassK, h, gt, m, ih, kOut; };

/// The ladder's controls for feedback k (k_eff while the breathing runs),
/// the steady k `kOut`, BASS b, the playing types' BASS weight w and
/// headroom h: the BASS floor, shelf and NOTCH numerator follow k, so a
/// duck of k does not pump the passband by (1 + k) / (1 + k_eff). The
/// type gains stay on `kOut`: `ladderOscTrim` normalises the 12 dB mixes'
/// steady self-oscillation level, and on k_eff it became an output gain
/// that rose on each hit (LP 12 at RES 20: +1.75 dB derived, so the ring
/// swelled into the hit where LP 24 ducks; final review, Important 1).
/// Below RES 15 `kOut == k`, bit for bit.
LadderStep ladderStep(double k, double kOut, double b, double w, double h, double g0) GDSP_NONBLOCKING {
    constexpr double b0 = LadderState::kBassFloor;
    return {k, w * b0 * k, w * (1.0 - b0) * b * k, k * (b0 + (1.0 - b0) * b), h,
            g0 * ladderPitchTrim(k), ladderMakeup(k, h, LadderState::kMakeupRef), 1.0 / h, kOut};
}

/// One sample's controls of a scream voicing: the integrator gain (g over
/// the prototype's resonance frequency), k, and BASS. CLIP: `boost` = w
/// BASS (its full-band input boost x (1 + boost beta k)), `bassK` = BASS k.
/// DIODE: the ladder's floor, shelf and bassK, and `boost` = w (b0 +
/// (1 - b0) BASS), the mix's DC boost per k, for the fade rescale.
struct ScreamStep { double g, k, boost, bassK, floor, shelf, loopInv; };

/// tan(a / 2) from t = tan(a): t / (1 + sqrt(1 + t^2)), exact and cheaper
/// than a tan.
double halfTan(double t) GDSP_NONBLOCKING { return t / (1.0 + std::sqrt(1.0 + t * t)); }

/// TPT gain G = gn / (1 + gn) of a BASS shelf from gn = tan(w / n): the
/// ladder's at FREQ / 2 (gn = halfTan(g), ladder fatness Task 1), the
/// DIODE's at FREQ / 4 (two half-angle steps).
double shelfG(double gn) GDSP_NONBLOCKING { return gn / (1.0 + gn); }

/// Per-sample controls shared by both oversampled ticks and both sides.
/// `w` is null when no fade runs: then only `tap` plays.
struct TickCtx {
    double g, r, r24;
    double shelfGLad;        // BASS shelf gain, LADDER (FREQ / 2)
    double shelfGDio;        // BASS shelf gain, DIODE (FREQ / 4)
    float bpGain, bpGain24;
    float svfTrim;           // the SVF 12 output trim at the top of RES with DRIVE (`svf12Trim`)
    LadderStep ls[2];        // per side: k_eff differs between sides while the breathing runs
    ScreamStep cs, ds;      // CLIP, DIODE
    int tap;
    bool top;                // the DIODE top stage runs this block (its blend is above 0 at an end)
    float topT;              // its blend this frame (`diodeTopBlend`)
    float topDc;             // its DC blocker's coefficient at 2x
    float ladHpCoef;         // the ladder's 8 Hz output high-pass coefficient at 2x (`hpTick`)
    double thermA;           // the ladder's thermal one-pole coefficient at 2x (tau 0.3 s, `LadderState::therm`)
    const float *w;          // per-tap weights during a fade (null when steady)
    const double *gm[2];     // per side: the ladder's stage drift multipliers (`GDSPFilterBank::drift`)
    // During a fade: the taps with weight, in tap order (so grouped by
    // engine: SVF 12, SVF 24, ladder), and each engine's [begin, end) in it.
    int n;
    int taps[kFilterTaps];
    int begin[kFilterEngines], end[kFilterEngines];
};

/// SVF 24 for one type: the Q 0.707 stage, then the resonant one.
float svf24One(FilterChannel &c, int s, double v0, const TickCtx &x, int type) GDSP_NONBLOCKING {
    const float a = select(type, c.svfBw[s].tick(v0, x.g, kBwR), kBwBpGain);
    return select(type, c.svf2[type][s].tick(double(a), x.g, x.r24), x.bpGain24);
}

/// BASS during a scream fade. The loop input carries the boost of the
/// whole mix (the fade-weighted mean of the playing types' BASS weights:
/// one engine, one input), so in an LP -> HP fade the HP tap first plays
/// with LP's boost (DIODE: up to 1 + k = 19 x) and the boost then falls
/// over the fade: the HP passes that envelope's sidebands as a resonant
/// burst (DIODE 12 TYPE at RES 14 read 3.05 x its steady curvature). Each
/// tap's output is rescaled from the mix's boost to its own,
/// (1 + bassK w_type) / (1 + boost k) (beta k for CLIP): exact while the
/// loop is linear, and 1 when the fade is over. (The ladder keeps its
/// shared boost: its boost is at most 1 + 4 BASS and its pin is fixed.)
/// DIODE (filter character Task 3) passes its DC boost per k: the shelf
/// makes the boost frequency-dependent, and the rescale is exact at DC.
/// (Rescaling HP, BP and NOTCH by the floor alone, their high-band boost,
/// measured worse: DIODE 24 LP <-> HP at RES 14 2.79 x the steady curvature
/// against 2.54 x.)
double screamBassComp(double bassK, double boost, double k, int type) GDSP_NONBLOCKING {
    return (1.0 + bassK * double(screamBassWeight(type))) / (1.0 + boost * k);
}

/// One CLIP tap from the Sallen-Key's nodes: its type output, and for
/// CLIP 24 that output through the type's clean section (ticked here, so
/// only while its tap plays). `comp` is the fade's BASS rescale (1 steady).
float clipTap(FilterChannel &c, int s, const TickCtx &x, int tap, const ScreamOut &o, double comp) GDSP_NONBLOCKING {
    const int slope = (tap >> 2) & 1, type = tap & 3;
    float v = screamSelect(GDSP_FILTER_VOICE_CLIP, slope, type, o, x.cs.k, x.cs.bassK);
    if (comp != 1.0) { v = float(comp * double(v)); }
    if (slope != GDSP_FILTER_SLOPE_24) { return v; }
    return clipCleanSelect(type, c.clipPost[type][s].tick(double(v), x.g));
}

/// One oversampled sample's filter output for drive output v0. Steady:
/// the current tap's engine only (the SVF 12 path is stage 1's exactly).
/// Fading: every engine with weight runs once and its taps are summed by
/// weight. The SVF 24's types share its first stage; each has its own
/// second stage, fed with its own type of the first stage's output.
float tapsOne(FilterChannel &c, int s, double v0, const TickCtx &x) GDSP_NONBLOCKING {
    if (x.w == nullptr) {
        const int type = x.tap & 3;
        switch (tapEngine(x.tap)) {
        case kEngineSvf12: return select(type, c.svf[s].tick(v0, x.g, x.r), x.bpGain) * x.svfTrim;
        case kEngineSvf24: return svf24One(c, s, v0, x, type);
        case kEngineLadder: {
            const LadderStep &l = x.ls[s];
            const LadderOut o = c.ladder[s].tickPre(bassIn(c.ladShelf[s], v0, x.shelfGLad, l.floor, l.shelf), l.gt,
                                                    l.k, l.m, l.ih, x.thermA, x.gm[s]);
            return float(hpTick(c.ladHp[s], double(ladderSelect(type, (x.tap >> 2) & 1, o, l.kOut, l.bassK)),
                                x.ladHpCoef));
        }
        case kEngineClip: {
            const ScreamOut o = c.clip[s].tick(v0, x.cs.g, x.cs.k, x.cs.boost);
            return clipTap(c, s, x, x.tap, o, 1.0);
        }
        default: {
            const double xin = bassIn(c.dioShelf[s], DiodeState::input(v0), x.shelfGDio, x.ds.floor, x.ds.shelf);
            const ScreamOut o = c.diode[s].tick(xin, x.ds.g, x.ds.k, x.ds.loopInv);
            const float v = screamSelect(GDSP_FILTER_VOICE_DIODE, (x.tap >> 2) & 1, type, o, x.ds.k, x.ds.bassK);
            return x.top ? c.top[s].apply(v, x.topT, x.topDc) : v;
        }
        }
    }
    float y = 0.0f;
    if (x.begin[kEngineSvf12] < x.end[kEngineSvf12]) {
        const SvfState::Out o = c.svf[s].tick(v0, x.g, x.r);
        for (int i = x.begin[kEngineSvf12]; i < x.end[kEngineSvf12]; ++i) {
            const int t = x.taps[i];
            y += x.w[t] * (select(t, o, x.bpGain) * x.svfTrim);
        }
    }
    if (x.begin[kEngineSvf24] < x.end[kEngineSvf24]) {
        const SvfState::Out a = c.svfBw[s].tick(v0, x.g, kBwR);
        for (int i = x.begin[kEngineSvf24]; i < x.end[kEngineSvf24]; ++i) {
            const int t = x.taps[i] & 3;
            const SvfState::Out o = c.svf2[t][s].tick(double(select(t, a, kBwBpGain)), x.g, x.r24);
            y += x.w[x.taps[i]] * select(t, o, x.bpGain24);
        }
    }
    if (x.begin[kEngineLadder] < x.end[kEngineLadder]) {
        const LadderStep &l = x.ls[s];
        const LadderOut o = c.ladder[s].tickPre(bassIn(c.ladShelf[s], v0, x.shelfGLad, l.floor, l.shelf), l.gt, l.k,
                                                l.m, l.ih, x.thermA, x.gm[s]);
        float yl = 0.0f, wl = 0.0f;
        for (int i = x.begin[kEngineLadder]; i < x.end[kEngineLadder]; ++i) {
            const int t = x.taps[i];
            yl += x.w[t] * ladderSelect(t & 3, (t >> 2) & 1, o, l.kOut, l.bassK);
            wl += x.w[t];
        }
        // The output high-pass acts on the ladder taps' mix at full scale
        // (their sum over their weight), then takes the weight back, like
        // the DIODE top stage below. On the weighted sum itself its state
        // would hold the faded-out ladder's DC, and its output -s would be
        // cut off when the engine leaves the fade (a step: the MODEL switch
        // schedule read 5.4 x / 5.8 x its steady curvature at RES 6 / 14).
        y += wl * float(hpTick(c.ladHp[s], double(yl / wl), x.ladHpCoef));
    }
    if (x.begin[kEngineClip] < x.end[kEngineClip]) {
        const ScreamOut o = c.clip[s].tick(v0, x.cs.g, x.cs.k, x.cs.boost);
        for (int i = x.begin[kEngineClip]; i < x.end[kEngineClip]; ++i) {
            const int t = x.taps[i];
            const double bk = ClipState::kBeta * x.cs.k;
            y += x.w[t] * clipTap(c, s, x, t, o, screamBassComp(ClipState::kBeta * x.cs.bassK, x.cs.boost, bk, t & 3));
        }
    }
    if (x.begin[kEngineDiode] < x.end[kEngineDiode]) {
        const double xin = bassIn(c.dioShelf[s], DiodeState::input(v0), x.shelfGDio, x.ds.floor, x.ds.shelf);
        const ScreamOut o = c.diode[s].tick(xin, x.ds.g, x.ds.k, x.ds.loopInv);
        float yd = 0.0f, wd = 0.0f;
        for (int i = x.begin[kEngineDiode]; i < x.end[kEngineDiode]; ++i) {
            const int t = x.taps[i];
            const double comp = screamBassComp(x.ds.bassK, x.ds.boost, x.ds.k, t & 3);
            yd += x.w[t] * float(comp * double(screamSelect(GDSP_FILTER_VOICE_DIODE, (t >> 2) & 1, t & 3, o, x.ds.k,
                                                            x.ds.bassK)));
            wd += x.w[t];
        }
        // The top stage acts on the DIODE taps' mix at full scale (their
        // sum over their weight), then takes the weight back: during a
        // MODEL or VOICE fade the clipper sees the DIODE's own level, and
        // the stage fades with the engine.
        if (x.top) { yd = wd * c.top[s].apply(yd / wd, x.topT, x.topDc); }
        y += yd;
    }
    return y;
}

/// Position of a running fade: its raised-cosine weight for the next sample.
float fadeMix(const FilterChannel::Fade &f) GDSP_NONBLOCKING {
    return fadeShape(1.0f - float(f.left) / float(f.len));
}

/// Smootherstep 6 m^5 - 15 m^4 + 10 m^3: zero slope and zero curvature at
/// both ends.
float fadeShapeC2(float m) GDSP_NONBLOCKING { return m * m * m * (m * (6.0f * m - 15.0f) + 10.0f); }

/// The next sample's per-tap weights (fades not advanced). `c2` takes the
/// smootherstep shape instead of the raised cosine: the BASS weights use
/// it (see `gdsp_filter_process`).
void mixWeights(const FilterChannel &c, float *w, bool c2 = false) GDSP_NONBLOCKING {
    for (int j = 0; j < kFilterTaps; ++j) { w[j] = c.wBase[j]; }
    for (int f = 0; f < c.nFades; ++f) {
        const FilterChannel::Fade &fd = c.fades[f];
        const float m = c2 ? fadeShapeC2(1.0f - float(fd.left) / float(fd.len)) : fadeMix(fd);
        for (int j = 0; j < kFilterTaps; ++j) { w[j] *= 1.0f - m; }
        w[c.fades[f].tap] += m;
    }
}

/// Advances every fade by one sample; a finished fade (weight 1 from the
/// next sample on) replaces the mix under it and is dropped with it.
void advanceFades(FilterChannel &c) GDSP_NONBLOCKING {
    int done = -1;
    for (int f = 0; f < c.nFades; ++f) {
        if (--c.fades[f].left <= 0) { done = f; }
    }
    if (done < 0) { return; }
    for (int j = 0; j < kFilterTaps; ++j) { c.wBase[j] = 0.0f; }
    c.wBase[c.fades[done].tap] = 1.0f;
    const int keep = c.nFades - done - 1;
    for (int f = 0; f < keep; ++f) { c.fades[f] = c.fades[done + 1 + f]; }
    c.nFades = keep;
}

/// Starts a fade to `tap` from what is playing now (the mix, still
/// evolving, fades out under it). Seeding / clearing rules for the state
/// entering a fade (all five engines):
/// - A running state keeps playing untouched: the incoming tap's engine
///   has weight (any of its taps), or for the SVF 24 its type's second
///   section has. So a SLOPE or TYPE change inside the ladder, CLIP or
///   DIODE, and a change back to an engine still fading out, never
///   restart a loop.
/// - Otherwise the incoming state starts primed from the loudest-weighted
///   tap (`seedTap`: every engine reads and writes its resonance as (lp,
///   bp) at FREQ), by an amount that rises from 0 at RES 10 to 1 at RES
///   16.5, where self-oscillation starts. Below that the incoming filter
///   rings up from the input within the fade, and a state seed (mapped at
///   FREQ, so wrong for passband content) only adds a transient: cleared
///   starts measured smoother there. At self-oscillation there is no input
///   to ring it up, and the seed carries the oscillation across.
/// - CLIP 24's clean section of the incoming type, when its tap has no
///   weight, starts on the Sallen-Key's resonance by the same amount
///   (`seedClipClean`; cleared below RES 10), also inside a running CLIP
///   (a TYPE or SLOPE change). Cleared, it rang up over about 4.5 ms at
///   FREQ 50 Hz, longer than the fade: a screaming CLIP 24 HP -> LP
///   peaked +1.12 dB over the larger steady peak.
void startFade(FilterChannel &c, int tap, float res) GDSP_NONBLOCKING {
    if (c.nFades == 0) {
        for (int j = 0; j < kFilterTaps; ++j) { c.wBase[j] = 0.0f; }
        c.wBase[c.tap] = 1.0f;
    }
    float w[kFilterTaps];
    mixWeights(c, w);
    const int e = tapEngine(tap);
    float ew[kFilterEngines] = {};
    int from = 0;
    for (int j = 0; j < kFilterTaps; ++j) {
        ew[tapEngine(j)] += w[j];
        if (w[j] > w[from]) { from = j; }
    }
    const bool running = e == kEngineSvf24 ? w[tap] > 0.0f : ew[e] > 0.0f;
    const double amount = double(clampf((res - 10.0f) / 6.5f, 0.0f, 1.0f));
    if (!running) {
        if (e == kEngineSvf24 && ew[e] <= 0.0f) { c.resetEngine(e); }
        c.seedTap(tap, from, amount);
    } else if (e == kEngineClip && ((tap >> 2) & 1) == GDSP_FILTER_SLOPE_24 && w[tap] <= 0.0f) {
        for (int s = 0; s < 2; ++s) { c.seedClipClean(tap & 3, s, amount); }
    }
    if (c.nFades == FilterChannel::kMaxFades) {
        // Out of fade slots: freeze the oldest fade where it is.
        const float m = fadeMix(c.fades[0]);
        for (int j = 0; j < kFilterTaps; ++j) { c.wBase[j] *= 1.0f - m; }
        c.wBase[c.fades[0].tap] += m;
        for (int f = 1; f < c.nFades; ++f) { c.fades[f - 1] = c.fades[f]; }
        --c.nFades;
    }
    const int len = tapEngine(c.tap) == e ? kFade : kEngineFade;
    c.fades[c.nFades++] = {tap, len, len};
    c.tap = tap;
}

uint64_t ditherSeed(int channel) GDSP_NONBLOCKING { return 0x5EEDF117ull + uint64_t(channel); }

// Ladder drift (filter follow-ups C5): stage spread within +-1 % (zero
// mean, so no per-track pitch offset) and an L / R mismatch of +-0.25 %
// per side (up to 0.5 % between sides, mono pitch centred).
constexpr double kDriftStage = 0.01;
constexpr double kDriftSide = 0.0025;
constexpr double kNoDrift[4] = {1.0, 1.0, 1.0, 1.0};

/// Draws channel `channel`'s drift table from its own seed: the side term
/// e first, then per side the four stage terms d_i (uniform, mean removed,
/// scaled back into +-1 % if the removal pushed one past it).
void drawDrift(double (&m)[2][4], int channel) {
    Rng r(0xD21F7000ull + uint64_t(channel));
    const double e = kDriftSide * double(r.bipolar());
    for (int s = 0; s < 2; ++s) {
        double d[4], mean = 0.0;
        for (int i = 0; i < 4; ++i) { d[i] = kDriftStage * double(r.bipolar()); mean += d[i]; }
        mean *= 0.25;
        double peak = 0.0;
        for (int i = 0; i < 4; ++i) { d[i] -= mean; peak = std::fmax(peak, std::fabs(d[i])); }
        if (peak > kDriftStage) {
            const double scale = kDriftStage / peak;
            for (int i = 0; i < 4; ++i) { d[i] *= scale; }
        }
        const double side = s == 0 ? e : -e;
        for (int i = 0; i < 4; ++i) { m[s][i] = (1.0 + d[i]) * (1.0 + side); }
    }
}
} // namespace

extern "C" GDSPFilterBank *gdsp_filter_create(int32_t sampleRate) {
    auto *b = new GDSPFilterBank();
    b->sampleRate = float(sampleRate > 0 ? sampleRate : 44100);
    for (int i = 0; i < GDSP_FILTER_CHANNELS; ++i) {
        b->ch[i].dither = Rng(ditherSeed(i));
        drawDrift(b->drift[i], i);
    }
    return b;
}

extern "C" void gdsp_filter_destroy(GDSPFilterBank *b) { delete b; }

namespace {
void resetChannel(GDSPFilterBank *b, int32_t channel) GDSP_NONBLOCKING {
    FilterChannel &c = b->ch[channel];
    c = FilterChannel();
    c.dither = Rng(ditherSeed(channel));
    b->hasPrevBase[channel] = false;
    b->hasPrevNorm[channel] = false;
}

/// Record a call's block targets (and knob positions, or none).
void recordBase(GDSPFilterBank *b, int32_t channel, const GDSPFilterParams &p, const float *norm) GDSP_NONBLOCKING {
    float *pb = b->prevBase[channel];
    pb[0] = p.cutoffHz; pb[1] = p.res; pb[2] = p.drive; pb[3] = p.bass;
    b->hasPrevBase[channel] = true;
    if (norm) {
        for (int t = 0; t < 4; ++t) { b->prevNorm[channel][t] = norm[t]; }
    }
    b->hasPrevNorm[channel] = norm != nullptr;
}

/// gdsp_filter_prime's body; also run on the audio thread by an armed
/// channel (gdsp_filter_arm_prime) before its first call.
void primeChannel(GDSPFilterBank *b, int32_t channel, const GDSPFilterParams &params) GDSP_NONBLOCKING {
    resetChannel(b, channel);
    FilterChannel &c = b->ch[channel];
    const Targets t = sanitize(params, b->sampleRate, true);
    c.logHz = t.logHz; c.r = t.r; c.r24 = t.r24; c.drive = t.drive; c.k = t.k; c.bass = t.bass;
    c.kClip = t.kClip; c.kDiode = t.kDiode; c.res = t.res;
    c.kClipStale = false; c.kDiodeStale = false;
    c.tap = t.tap;
    c.nFades = 0;
    c.primed = true;
    c.on = t.on;
    c.onGain = t.on ? 1.0f : 0.0f;
    recordBase(b, channel, params, nullptr);
}

void processBlock(GDSPFilterBank *b, int32_t channel, float *left, float *right,
                  int32_t frames, const GDSPFilterParams *params) GDSP_NONBLOCKING;

/// Start of a process call: clear the channel's trace.
void traceBegin(GDSPFilterBank *b, int32_t channel, int32_t frames) GDSP_NONBLOCKING {
#if defined(GDSP_DEBUG_PROBES)
    b->traceCount[channel] = 0;
    b->traceEnd[channel] = frames;
#else
    (void)b; (void)channel; (void)frames;
#endif
}

/// One filter call of the current process call: prime an armed channel
/// to these targets first, record the trace, run the filter.
void callBlock(GDSPFilterBank *b, int32_t channel, float *left, float *right, int32_t at,
               int32_t frames, const GDSPFilterParams &params) GDSP_NONBLOCKING {
    if (b->armPrime[channel]) {
        primeChannel(b, channel, params);
        b->armPrime[channel] = false;
    }
#if defined(GDSP_DEBUG_PROBES)
    int32_t &n = b->traceCount[channel];
    if (n < GDSPFilterBank::kTraceMax) {
        b->traceStart[channel][n] = at;
        b->traceHz[channel][n] = params.cutoffHz;
        ++n;
    }
#endif
    processBlock(b, channel, left + at, right + at, frames, &params);
}
} // namespace

extern "C" void gdsp_filter_reset(GDSPFilterBank *b, int32_t channel) {
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return; }
    resetChannel(b, channel);
}

extern "C" void gdsp_filter_prime(GDSPFilterBank *b, int32_t channel, const GDSPFilterParams *params) {
    if (!b || !params || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return; }
    primeChannel(b, channel, *params);
}

extern "C" void gdsp_filter_arm_prime(GDSPFilterBank *b, int32_t channel) {
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return; }
    b->armPrime[channel] = true;
}

extern "C" void gdsp_filter_process(GDSPFilterBank *b, int32_t channel, float *left, float *right,
                                    int32_t frames, const GDSPFilterParams *params) GDSP_NONBLOCKING {
    if (!b || !params || !left || !right || frames <= 0 || channel < 0 || channel >= GDSP_FILTER_CHANNELS) {
        return;
    }
    traceBegin(b, channel, frames);
    callBlock(b, channel, left, right, 0, frames, *params);
    recordBase(b, channel, *params, nullptr);
}

extern "C" void gdsp_filter_process_env(GDSPFilterBank *b, int32_t channel, float *left, float *right,
                                        int32_t frames, const GDSPFilterParams *params, const float *norm,
                                        const GDSPHandle *h, int32_t track) GDSP_NONBLOCKING {
    if (!b || !params || !left || !right || frames <= 0 || channel < 0 || channel >= GDSP_FILTER_CHANNELS) {
        return;
    }
    traceBegin(b, channel, frames);
    // Ruling 6: without a non-zero envelope on this track's filter, the
    // single-call path, as gdsp_filter_process. So too for a call longer
    // than the block the envelopes ran (gdsp_env_process, at most
    // GDSP_MAX_FRAMES): their levels end there. Callers chunk, so this
    // only guards misuse.
    if (!h || !norm || !h->env.routesFilter(track) || frames > h->env.frames) {
        callBlock(b, channel, left, right, 0, frames, *params);
        recordBase(b, channel, *params, norm);
        return;
    }
    const EnvBank &env = h->env;
    // The block's own change ramps over the whole block (as the single
    // call does): unrouted targets are interpolated from the last call's
    // targets across the sub-blocks (FREQ in log Hz, the filter's ramp
    // space; the others linearly), routed ones in knob space under the
    // envelope. An armed channel primes instead (no ramp).
    const bool hp = b->hasPrevBase[channel] && !b->armPrime[channel];
    const bool hn = hp && b->hasPrevNorm[channel];
    float pb[4], pn[4];
    for (int t = 0; t < 4; ++t) { pb[t] = b->prevBase[channel][t]; pn[t] = b->prevNorm[channel][t]; }
    const float base[4] = {params->cutoffHz, params->res, params->drive, params->bass};
    const float maxHz = kMaxHzFraction * b->sampleRate;
    int32_t a = 0;
    while (a < frames) {
        const int32_t e = env.nextCut(a, frames);
        const bool last = e >= frames;
        const double frac = double(e) / double(frames);
        GDSPFilterParams p = *params;
        for (int t = 0; t < 4; ++t) {
            // Ruling 9: a routed target is the knob position plus the
            // envelope offset at the sub-block's last sample, in double,
            // cast once.
            const double off = env.filterOffset(track, t, e - 1);
            float v = base[t];
            if (off != 0.0) {
                const KnobLaw &law = kFilterLaws[t];
                const double n0 = (hn && !last) ? double(pn[t]) + (double(norm[t]) - double(pn[t])) * frac
                                                : double(norm[t]);
                v = float(knobValue(n0 + off, law.lo, law.hi, law.curve));
            } else if (hp && !last && pb[t] != base[t]
                       && std::isfinite(pb[t]) && std::isfinite(base[t])) {
                if (t == 0) {
                    const double l0 = portableLogD(double(clampf(pb[t], kMinHz, maxHz)));
                    const double l1 = portableLogD(double(clampf(base[t], kMinHz, maxHz)));
                    v = float(portableExpD(l0 + (l1 - l0) * frac));
                } else {
                    v = float(double(pb[t]) + (double(base[t]) - double(pb[t])) * frac);
                }
            }
            switch (t) {
            case 0: p.cutoffHz = v; break;
            case 1: p.res = v; break;
            case 2: p.drive = v; break;
            default: p.bass = v; break;
            }
        }
        callBlock(b, channel, left, right, a, e - a, p);
        a = e;
    }
    recordBase(b, channel, *params, norm);
}

namespace {
void processBlock(GDSPFilterBank *b, int32_t channel, float *left, float *right,
                  int32_t frames, const GDSPFilterParams *params) GDSP_NONBLOCKING {
    FilterChannel &c = b->ch[channel];
    const float sr = b->sampleRate;
    Targets t = sanitize(*params, sr, false);

    // Off and fully faded: audio untouched. Turning on from there starts
    // from cleared state.
    if (t.on && !c.on && c.onGain <= 0.0f) { c.resetDsp(); c.primed = false; }
    c.on = t.on;
    if (!c.on && c.onGain <= 0.0f) { return; }

    // Scream k per voicing: needed when a fade runs or starts in this block
    // (both voicings, as before), or when the target plays that voicing's
    // engine. A voicing not needed is held (no ramp) and flagged stale; a
    // needed one is rebuilt from `c.res` if stale. screamFeedback clamps
    // RES itself, so screamFeedback(v, c.res) is the k the old code landed
    // on at the end of the previous block: bit-identical.
    const bool fading = t.tap != (c.primed ? c.tap : t.tap) || (c.primed && c.nFades > 0);
    const bool needClip = fading || tapEngine(t.tap) == kEngineClip;
    const bool needDiode = fading || tapEngine(t.tap) == kEngineDiode;
    if (needClip) {
        if (!t.hasKClip) { t.kClip = screamFeedback(GDSP_FILTER_VOICE_CLIP, t.res); t.hasKClip = true; }
    } else {
        t.kClip = c.kClip;
        c.kClipStale = true;
    }
    if (needDiode) {
        if (!t.hasKDiode) { t.kDiode = screamFeedback(GDSP_FILTER_VOICE_DIODE, t.res); t.hasKDiode = true; }
    } else {
        t.kDiode = c.kDiode;
        c.kDiodeStale = true;
    }

    if (!c.primed || b->rampsDisabled) {
        c.logHz = t.logHz; c.r = t.r; c.r24 = t.r24; c.drive = t.drive; c.k = t.k; c.bass = t.bass;
        c.kClip = t.kClip; c.kDiode = t.kDiode; c.res = t.res;
        // Only a computed k clears the flag; a carried (held) one stays stale.
        if (t.hasKClip) { c.kClipStale = false; }
        if (t.hasKDiode) { c.kDiodeStale = false; }
    }
    if (!c.primed) { c.tap = t.tap; c.nFades = 0; c.primed = true; }
    if (needClip && c.kClipStale) {
        c.kClip = screamFeedback(GDSP_FILTER_VOICE_CLIP, c.res);
        c.kClipStale = false;
    }
    if (needDiode && c.kDiodeStale) {
        c.kDiode = screamFeedback(GDSP_FILTER_VOICE_DIODE, c.res);
        c.kDiodeStale = false;
    }
    if (t.tap != c.tap) { startFade(c, t.tap, t.res); }

    const float inv = 1.0f / float(frames);
    const float dLog = (t.logHz - c.logHz) * inv;
    const float dR = (t.r - c.r) * inv;
    const float dR24 = (t.r24 - c.r24) * inv;
    const float dK = (t.k - c.k) * inv;
    const float dBass = (t.bass - c.bass) * inv;
    const float dKc = (t.kClip - c.kClip) * inv;
    const float dKd = (t.kDiode - c.kDiode) * inv;
    const float dRes = (t.res - c.res) * inv;
    // The SVF 12 output trim at both block ends, ramped linearly like the
    // drive constants (equal ends: a zero step, the value stays exact; 1
    // at DRIVE 0 or RES up to the knee, so those stay bit-identical).
    float svfTrim = svf12Trim(c.res, c.drive);
    const float dTrim = (svf12Trim(t.res, t.drive) - svfTrim) * inv;
    // DIODE top-of-RES stage: runs while its blend is above 0 at either
    // block end (RES above 17); otherwise skipped, its state cleared, so
    // it contributes exactly nothing below RES 17. Its detector runs on
    // every engine while it runs (see `FilterChannel::top`).
    const bool topRuns = !b->topBypassed && (diodeTopBlend(c.res) > 0.0f || diodeTopBlend(t.res) > 0.0f);
    float topAtt = 0.0f, topRel = 0.0f, topSmooth = 0.0f;
    if (topRuns) {
        topAtt = 1.0f - portableExpWide(-1.0f / (DiodeTop::kAttackS * sr));
        topRel = 1.0f - portableExpWide(-1.0f / (DiodeTop::kReleaseS * sr));
        topSmooth = 1.0f - portableExpWide(-1.0f / (DiodeTop::kCornerS * sr));
    } else {
        c.top[0].reset();
        c.top[1].reset();
    }
    // The ladder's breathing: gated per block on RES above 15 at either
    // end (and per frame on the ladder having weight); otherwise k_eff == k
    // and its state is held cleared, so below RES 15 it contributes
    // exactly nothing. Coefficients at the frame rate, per block.
    const bool breathGate = !b->breathBypassed && (c.res > kBreathResStart || t.res > kBreathResStart);
    float brAtt = 0.0f, brRel = 0.0f, brSmooth = 0.0f;
    if (breathGate) {
        brAtt = 1.0f - portableExpWide(-1.0f / (kBreathAttackS * sr));
        brRel = 1.0f - portableExpWide(-1.0f / (kBreathReleaseS * sr));
        brSmooth = 1.0f - portableExpWide(-1.0f / (kBreathSmoothS * sr));
    }
    // Drive constants are computed at both block ends and ramped linearly;
    // equal ends give a zero step, so the values stay exact.
    DriveStage ds = driveStage(c.drive);
    const DriveStage de = driveStage(t.drive);
    const DriveStep dd = {(de.gain - ds.gain) * inv, (de.trim - ds.trim) * inv, (de.bias - ds.bias) * inv,
                          (de.w - ds.w) * inv};
    // While the bias ramps, its offset is tanh of the ramped bias, so zero
    // input leaves no DC offset mid-ramp (a separately ramped offset would
    // drift from tanh(bias) and leave a one-block DC step).
    const bool biasRamps = dd.bias != 0.0f;
    // The ladder's stage headroom follows DRIVE, ramped linearly between
    // the block ends like the drive constants.
    double hLad = ladderHeadroom(double(c.drive));
    const double dhLad = (ladderHeadroom(double(t.drive)) - hLad) * double(inv);
    // DRIVE 0 at both ends bypasses ADAA: the plain tanh keeps DRIVE 0
    // bit-identical, and the ADAA history still updates every sample.
    // Above 0, ADAA fades in with w (applyDriveAdaa, run by adaaChunk), so
    // the switch is smooth.
    const bool adaa = !(c.drive == 0.0f && t.drive == 0.0f);
    const float dcCoef = 1.0f - float(portableExpD(-2.0 * kPi * double(kDcHz) / (2.0 * double(sr))));
    const float fadeStep = 1.0f / float(kFade);
    const double piOverOs = kPi / (2.0 * double(sr));
    // FREQ steady over the block (zero ramp step): c.logHz does not change
    // below, so the prewarped coefficient is the same every frame.
    const bool freqRamps = dLog != 0.0f;
    const double gSteady = freqRamps ? 0.0 : portableTanD(piOverOs * portableExpD(double(c.logHz)));
    float *io[2] = {left, right};

    float w[kFilterTaps];
    TickCtx x{};
    x.tap = c.tap;
    x.top = topRuns;
    x.topDc = dcCoef;  // the drive DC blocker's: 25 Hz at 2x
    // The ladder's output high-pass: 8 Hz at 2x, from the rate per block.
    x.ladHpCoef = 1.0f - float(portableExpD(-2.0 * kPi * 8.0 / (2.0 * double(sr))));
    // The ladder's thermal sag: tau 0.3 s at 2x, from the rate per block.
    x.thermA = 1.0 / (0.3 * 2.0 * double(sr));
    for (int s = 0; s < 2; ++s) { x.gm[s] = b->driftBypassed ? kNoDrift : b->drift[channel][s]; }

    // The drive runs a chunk ahead of the filters (CPU, ladder warmth Task
    // 5): the upsampler, drive, ADAA and dither of every frame in the chunk
    // first, in the per-frame order (side 0 even, odd, side 1 even, odd: the
    // shared dither stream is drawn as before), then the filter frames on
    // the stored samples. The drive reads nothing the filters write, so the
    // output is bit-identical; the filters' per-frame detectors (the
    // breathing, the DIODE top stage) then no longer wait on both drive
    // samples' latency before the frame's first tick.
    double vIn[kDriveChunk][2][2];
    // Steady block (filter follow-ups C2): no control ramps, no fade runs
    // and the filter is on at full gain. Bit-identical: adding a zero step
    // after frame 0 changes nothing, so frame 0's controls are every frame's.
    const bool driveRamps = dd.gain != 0.0f || dd.trim != 0.0f || dd.bias != 0.0f || dd.w != 0.0f;
    const bool steady = dLog == 0.0f && dR == 0.0f && dR24 == 0.0f && dK == 0.0f && dBass == 0.0f &&
                        dKc == 0.0f && dKd == 0.0f && dRes == 0.0f && dTrim == 0.0f && !driveRamps && dhLad == 0.0 &&
                        c.nFades == 0 && c.on && c.onGain >= 1.0f;
#if defined(GDSP_DEBUG_PROBES)
    if (steady) { ++b->steadyBlocks[channel]; }
#endif
    // The per-frame controls the side loop reads (set on frame 0 of a steady block).
    float onMix = 0.0f, breathT = 0.0f;
    double lb = 0.0, lw = 0.0;
    bool diodeOn = false, breathRuns = false;
    for (int i0 = 0; i0 < frames; i0 += kDriveChunk) {
        const int i1 = frames - i0 < kDriveChunk ? frames : i0 + kDriveChunk;
        if (adaa) {
            adaaChunk(c, io, i0, i1 - i0, ds, dd, driveRamps, biasRamps, dcCoef, vIn);
        } else {
            for (int i = i0; i < i1; ++i) {
                // A steady drive adds its zero steps on frame 0 only: the first
                // add can turn a -0.0 into +0.0, every later one is exact (review 3).
                if (driveRamps || i == 0) { ds.gain += dd.gain; ds.trim += dd.trim; ds.bias += dd.bias; ds.w += dd.w; }
                if (biasRamps) { ds.biasOff = portableTanhScalar(ds.bias); }
                for (int s = 0; s < 2; ++s) {
                    float e = 0, o = 0;
                    c.hb[s].up(io[s][i], e, o);
                    vIn[i - i0][s][0] = driveIn(c, s, e, ds, dcCoef);
                    vIn[i - i0][s][1] = driveIn(c, s, o, ds, dcCoef);
                }
            }
        }
        for (int i = i0; i < i1; ++i) {
            // A steady block computes the per-frame controls on frame 0 and
            // reuses them: every step is zero, no fade runs and the on-gain
            // is settled at 1, so frame 0's values hold for the whole block.
            if (!steady || i == 0) {
                c.logHz += dLog; c.r += dR; c.r24 += dR24; c.k += dK; c.bass += dBass;
                c.kClip += dKc; c.kDiode += dKd; c.res += dRes;
                svfTrim += dTrim;
                x.svfTrim = svfTrim;
                hLad += dhLad;
                // libm while FREQ ramps: a portable libm exemption (Task 10,
                // ruling 9; the cost is in PortableMathTests.exemptions).
                x.g = freqRamps ? std::tan(piOverOs * std::exp(double(c.logHz))) : gSteady;
                c.gLast = x.g;
                x.r = double(c.r);
                x.r24 = double(c.r24);
                x.bpGain = 2.0f * std::fmax(c.r, kMinBpR);
                x.bpGain24 = 2.0f * std::fmax(c.r24, kMinBpR);
                x.w = nullptr;
                // Per engine: running, and its BASS boost weight. The weight
                // follows the fade, so a type change never steps a loop's input
                // level. Only the ladder and the scream engines use BASS.
                const int steadyE = tapEngine(c.tap);
                bool ladderOn = steadyE == kEngineLadder;
                float bassW = ladderOn ? ladderBassWeight(c.tap & 3) : 0.0f;
                bool clipOn = steadyE == kEngineClip;
                diodeOn = steadyE == kEngineDiode;
                float bassWc = clipOn ? screamBassWeight(c.tap & 3) : 0.0f;
                float bassWd = diodeOn ? screamBassWeight(c.tap & 3) : 0.0f;
                if (c.nFades > 0) {
                    // The BASS boost weights follow the fade with the smootherstep
                    // shape (wb): the loop input's boost (up to 1 + k = 19 x on
                    // DIODE) then starts and ends a TYPE fade with no curvature
                    // step. With the raised cosine the boost's curvature stepped at
                    // the fade start, which HP's direct paths passed as a kink (DIODE
                    // HP 24 -> LP 12 at RES 14: 3.9 x the steady curvature).
                    float wb[kFilterTaps];
                    mixWeights(c, w);
                    mixWeights(c, wb, true);
                    advanceFades(c);
                    x.n = 0;
                    bool lOn = false, sOn[2] = {false, false};
                    float ladderW = 0.0f, bw = 0.0f, ladderP = 0.0f, bp = 0.0f;  // smootherstep, plain sums
                    float sw[2] = {0.0f, 0.0f}, sbw[2] = {0.0f, 0.0f};  // CLIP, DIODE
                    float sp[2] = {0.0f, 0.0f}, sbp[2] = {0.0f, 0.0f};
                    for (int e = 0; e < kFilterEngines; ++e) {
                        x.begin[e] = x.n;
                        for (int j = tapRange(e).first; j < tapRange(e).last; ++j) {
                            if (w[j] > 0.0f) {
                                x.taps[x.n++] = j;
                                if (e == kEngineLadder) {
                                    lOn = true;
                                    ladderW += wb[j];
                                    bw += wb[j] * ladderBassWeight(j & 3);
                                    ladderP += w[j];
                                    bp += w[j] * ladderBassWeight(j & 3);
                                }
                                if (e >= kEngineClip) {
                                    sOn[e - kEngineClip] = true;
                                    sw[e - kEngineClip] += wb[j];
                                    sbw[e - kEngineClip] += wb[j] * screamBassWeight(j & 3);
                                    sp[e - kEngineClip] += w[j];
                                    sbp[e - kEngineClip] += w[j] * screamBassWeight(j & 3);
                                }
                            }
                        }
                        x.end[e] = x.n;
                    }
                    // The smootherstep and raised-cosine shapes are both positive
                    // wherever the other is (0 < m < 1), so an engine with weight has
                    // a positive smootherstep sum: the plain-weight mean of its own
                    // taps is only a guard against 0 / 0 (never another engine's
                    // tap, which `c.tap` may be).
                    ladderOn = lOn;
                    if (ladderOn) { bassW = ladderW > 0.0f ? bw / ladderW : bp / ladderP; }
                    clipOn = sOn[0];
                    if (clipOn) { bassWc = sw[0] > 0.0f ? sbw[0] / sw[0] : sbp[0] / sp[0]; }
                    diodeOn = sOn[1];
                    if (diodeOn) { bassWd = sw[1] > 0.0f ? sbw[1] / sw[1] : sbp[1] / sp[1]; }
                    x.w = w;
                }
                c.onGain = c.on ? std::fmin(1.0f, c.onGain + fadeStep) : std::fmax(0.0f, c.onGain - fadeStep);
                onMix = fadeShape(c.onGain);
                x.topT = diodeTopBlend(c.res);
                x.ls[0] = {0, 0, 0, 0, hLad, 0, 1, 0, 0};
                if (ladderOn || diodeOn) {
                    const double g2 = halfTan(x.g);
                    x.shelfGLad = shelfG(g2);
                    x.shelfGDio = shelfG(halfTan(g2));
                }
                lb = double(c.bass);
                lw = double(bassW);
                breathRuns = breathGate && ladderOn;
                // While the breathing runs each side builds its own step below.
                if (ladderOn && !breathRuns) { x.ls[0] = ladderStep(double(c.k), double(c.k), lb, lw, hLad, x.g); }
                x.ls[1] = x.ls[0];
                // The breathing's depth this frame (0 at RES 15 and below, so k_eff
                // = k exactly on a ramp that crosses 15).
                breathT = clampf((c.res - kBreathResStart) / kBreathResSpan, 0.0f, 1.0f);
                if (clipOn) {
                    const double k = double(c.kClip);
                    x.cs = {clipG(x.g, k), k, double(c.bass * bassWc), double(c.bass) * k, 0.0, 0.0, 0.0};
                }
                if (diodeOn) {
                    const double k = double(c.kDiode), b = double(c.bass), w = double(bassWd), b0 = DiodeState::kBassFloor;
                    const double dc = b0 + (1.0 - b0) * b;  // DC boost per k at weight 1
                    x.ds = {diodeG(x.g, k), k, w * dc, k * dc, w * b0 * k, w * (1.0 - b0) * b * k,
                            1.0 / (DiodeState::kLoopHeadroom * diodeKneeScale(k))};
                }
            }
            for (int s = 0; s < 2; ++s) {
                const float dry = io[s][i];
                // Both drive samples (run ahead in the chunk above), so the top
                // stage's detector and gain computer run once per frame, before
                // its taps.
                const double ve = vIn[i - i0][s][0];
                const double vo = vIn[i - i0][s][1];
                // The breathing: detector, smoother and the side's k_eff step,
                // once per frame (both 2x ticks use it).
                if (breathRuns) {
                    FilterChannel::LadderBreath &br = c.breath[s];
                    br.step(std::fmax(float(std::fabs(ve)), float(std::fabs(vo))), brAtt, brRel, brSmooth);
                    const double scale = 1.0 - double(kBreathDepth * breathT * std::fmin(br.envS, 1.0f));
                    c.kEffScale[s] = scale;
                    x.ls[s] = ladderStep(double(c.k) * scale, double(c.k), lb, lw, hLad, x.g);
                } else {
                    c.breath[s].reset();
                    c.kEffScale[s] = 1.0;
                }
                if (topRuns) {
                    DiodeTop &tp = c.top[s];
                    tp.detect(std::fmax(float(std::fabs(ve)), float(std::fabs(vo))), topAtt, topRel);
                    if (diodeOn) { tp.computeGain(x.topT, topSmooth); } else { tp.gr = 0.0f; }
                }
                const float ye = tapsOne(c, s, ve, x);
                const float yo = tapsOne(c, s, vo, x);
                const float wet = c.hb[s].down(ye, yo);
                // A non-finite wet sample falls back to dry for that sample.
                io[s][i] = std::isfinite(wet) ? dry + (wet - dry) * onMix : dry;
            }
        }
    }
    // Land exactly on the targets (no float drift across blocks).
    c.logHz = t.logHz; c.r = t.r; c.r24 = t.r24; c.drive = t.drive; c.k = t.k; c.bass = t.bass;
    c.kClip = t.kClip; c.kDiode = t.kDiode; c.res = t.res;

    if (!c.finite()) { c.resetDsp(); }
    if (!c.on && c.onGain <= 0.0f) { c.resetDsp(); c.primed = false; }
}
} // namespace

extern "C" int32_t gdsp_debug_filter_trace(const GDSPFilterBank *b, int32_t channel, int32_t *starts,
                                           float *cutoffHz, int32_t max) {
#if defined(GDSP_DEBUG_PROBES)
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS || max < 0) { return 0; }
    int32_t n = b->traceCount[channel] < max ? b->traceCount[channel] : max;
    for (int32_t i = 0; i < n; ++i) {
        if (starts) { starts[i] = b->traceStart[channel][i]; }
        if (cutoffHz) { cutoffHz[i] = b->traceHz[channel][i]; }
    }
    if (starts && n < max) { starts[n] = b->traceEnd[channel]; }
    return n;
#else
    (void)b; (void)channel; (void)starts; (void)cutoffHz; (void)max;
    return 0;
#endif
}

extern "C" int32_t gdsp_debug_filter_steady_blocks(const GDSPFilterBank *b, int32_t channel) {
#if defined(GDSP_DEBUG_PROBES)
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return 0; }
    return b->steadyBlocks[channel];
#else
    (void)b; (void)channel;
    return 0;
#endif
}

extern "C" void gdsp_debug_env_filter_knob(int32_t target, float *lo, float *hi, float *curve) {
    float l = NAN, h = NAN, c = NAN;
    if (target >= 0 && target < 4) {
        l = kFilterLaws[target].lo; h = kFilterLaws[target].hi; c = kFilterLaws[target].curve;
    }
    if (lo) { *lo = l; }
    if (hi) { *hi = h; }
    if (curve) { *curve = c; }
}

extern "C" double gdsp_debug_env_knob_value(double norm, double lo, double hi, double curve) {
    return knobValue(norm, lo, hi, curve);
}

extern "C" void gdsp_debug_filter_disable_ramps(GDSPFilterBank *b, int32_t disable) {
    if (b) { b->rampsDisabled = disable != 0; }
}

extern "C" void gdsp_debug_halfband_up(const float *in, float *out2x, int32_t frames) {
    Halfband2x hb;
    for (int i = 0; i < frames; ++i) { hb.up(in[i], out2x[2 * i], out2x[2 * i + 1]); }
}

extern "C" void gdsp_debug_halfband_down(const float *in2x, float *out, int32_t frames) {
    Halfband2x hb;
    for (int i = 0; i < frames; ++i) { out[i] = hb.down(in2x[2 * i], in2x[2 * i + 1]); }
}

extern "C" void gdsp_debug_filter_bypass_drift(GDSPFilterBank *b, int32_t bypass) {
    if (b) { b->driftBypassed = bypass != 0; }
}

extern "C" double gdsp_debug_filter_drift(const GDSPFilterBank *b, int32_t channel, int32_t side, int32_t stage) {
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS || side < 0 || side > 1 || stage < 0 || stage > 3) {
        return 1.0;
    }
    return b->drift[channel][side][stage];
}

extern "C" float gdsp_debug_filter_cutoff_hz(const GDSPFilterBank *b, int32_t channel) {
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return 0.0f; }
    return portableExpWide(b->ch[channel].logHz);
}

extern "C" float gdsp_debug_filter_diode_gr(const GDSPFilterBank *b, int32_t channel) {
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return 0.0f; }
    return b->ch[channel].top[0].gr;
}

extern "C" void gdsp_debug_filter_bypass_diode_top(GDSPFilterBank *b, int32_t bypass) {
    if (b) { b->topBypassed = bypass != 0; }
}

extern "C" void gdsp_debug_filter_bypass_ladder_breath(GDSPFilterBank *b, int32_t bypass) {
    if (b) { b->breathBypassed = bypass != 0; }
}

extern "C" float gdsp_debug_filter_tap_phase(int32_t model, int32_t voice, int32_t slope, int32_t type, float res) {
    FilterChannel c;
    c.kClip = screamFeedback(GDSP_FILTER_VOICE_CLIP, res);
    const int m = (model == GDSP_FILTER_MODEL_LADDER || model == GDSP_FILTER_MODEL_SCREAM) ? int(model)
                                                                                         : GDSP_FILTER_MODEL_SVF;
    const int v = voice == GDSP_FILTER_VOICE_DIODE ? GDSP_FILTER_VOICE_DIODE : GDSP_FILTER_VOICE_CLIP;
    const int s = slope == GDSP_FILTER_SLOPE_24 ? GDSP_FILTER_SLOPE_24 : GDSP_FILTER_SLOPE_12;
    const int ty = type < 0 ? 0 : (type > 3 ? 3 : int(type));
    return float(c.handoverTapPhase(filterTap(m, s, ty, v)) * 180.0 / kPi);
}
