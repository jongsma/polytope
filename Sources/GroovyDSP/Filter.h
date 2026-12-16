#pragma once
#include "DSPCore.h"
#include "Ladder.h"
#include "PortableMath.h"
#include "Scream.h"

namespace gdsp {

/// Nonlinear trapezoidal (zero-delay-feedback) state-variable filter, one
/// channel at the oversampled rate. Damping k = 2R plus an amplitude-
/// dependent term, linearised with the previous sample's band output, so
/// loud resonance compresses and self-oscillation settles at a stable
/// level (plan ruling 2). Double state for low cutoffs (research item 9).
struct SvfState {
    static constexpr double kLoopHeadroom = 2.5;  // band level where the damping term grows
    static constexpr double kNlDamp = 1.85;       // extra damping at full saturation

    double s1 = 0, s2 = 0, sigma = 1;

    struct Out { double lp, bp, hp; };

    Out tick(double v0, double g, double r) GDSP_NONBLOCKING {
        const double k = 2.0 * r + 2.0 * kNlDamp * (1.0 - sigma);
        const double v1 = (g * (v0 - s2) + s1) / (1.0 + g * (k + g));
        const double v2 = g * v1 + s2;
        const double hp = v0 - k * v1 - v2;
        s1 = 2.0 * v1 - s1;
        s2 = 2.0 * v2 - s2;
        sigma = portableTanhXdX(v1 / kLoopHeadroom);
        return {v2, v1, hp};
    }
    void reset() GDSP_NONBLOCKING { s1 = 0; s2 = 0; sigma = 1; }
    bool finite() const GDSP_NONBLOCKING { return std::isfinite(s1) && std::isfinite(s2); }
};

/// RES knob (0.5...20) -> SVF damping R. 0.5...10 is today's Q exactly
/// (R = 1/(2q)); 10...20 runs R from 0.05 to -0.01, so the top of the knob
/// self-oscillates from the dither (plan ruling 1).
inline float svfDamping(float q) GDSP_NONBLOCKING {
    q = std::fmin(std::fmax(q, 0.5f), 20.0f);
    if (q <= 10.0f) { return 1.0f / (2.0f * q); }
    return 0.05f - 0.006f * (q - 10.0f);
}

/// SVF 12 output trim at the top of RES with DRIVE (fix batch 0.9.2 (7)):
/// 1 - eps DRIVE t, t = (RES - 19) / (20 - 19), applied to every SVF 12
/// type's output. DRIVE 0 and RES up to 19 give exactly 1, so they stay
/// bit-identical; SVF 24 is never trimmed. A full-scale kick at 440 Hz,
/// RES 20, DRIVE 1 peaked 2.114, over the 2.1 bound. Raising the damping
/// instead (plan rung 1) pulls the DRIVE 1 self-oscillation under -12
/// dBFS before the peak falls far enough (2.112 at the most R that keeps
/// it), so the trim is on the output: eps 0.0115 (the smallest in 0.0005
/// steps with a 440 Hz DRIVE 1 peak at or under 2.09: 2.0898; the RES 20
/// DRIVE 1 ring falls 0.1 dB, -11.67 -> -11.77 dBFS at 440 Hz).
inline float svf12Trim(float q, float drive) GDSP_NONBLOCKING {
    constexpr float kKnee = 19.0f;
    constexpr float kEps = 0.0115f;
    if (!(drive > 0.0f) || !(q > kKnee)) { return 1.0f; }
    const float t = (std::fmin(q, 20.0f) - kKnee) / (20.0f - kKnee);
    return 1.0f - kEps * std::fmin(drive, 1.0f) * t;
}

/// RES knob -> damping of the resonant (second) stage of the SVF 24 pair.
/// Up to RES 10 its Q is sqrt(2) RES: with the first stage at Q 0.707
/// (-3 dB at FREQ) the pair's gain at FREQ is RES, the same as the SVF 12's
/// and the ladder's, so RES feels the same on every model and slope.
/// 10...20 runs R to -0.01 on its own, the SVF 12's R at RES 20, so at
/// DRIVE 0 RES 20 self-oscillates at the SVF 12's level (the resonant
/// stage is last, nothing filters it). Above RES 19 with DRIVE the SVF 12's
/// output is trimmed (`svf12Trim`) and the SVF 24 is not.
inline float svf24Damping(float q) GDSP_NONBLOCKING {
    constexpr float kTop = 0.0353553391f;  // 1 / (2 sqrt(2) 10)
    q = std::fmin(std::fmax(q, 0.5f), 20.0f);
    if (q <= 10.0f) { return 0.353553391f / q; }
    return kTop - (kTop + 0.01f) * (q - 10.0f) / 10.0f;
}

/// BASS's low shelf on the LADDER and DIODE loop input (filter character
/// Task 3, research B1): a TPT one-pole low-pass LP1 at FREQ / 4 (DIODE)
/// or FREQ / 2 (LADDER: ladder fatness Task 1, research 2026-10-21 A.3 F1,
/// which fills the 0.25-0.85 FREQ trough on a kick's body), so the
/// loop input x (1 + b0 k) + (1 - b0) BASS k LP1(x) (`bassIn`) restores
/// the passband below the shelf at BASS 1 without lifting the ring at
/// FREQ by (1 + k), and keeps the floor (1 + b0 k) at BASS 0 (b0:
/// `LadderState::kBassFloor`, `DiodeState::kBassFloor`). One per engine
/// and side, cleared with its engine and seeded on a handover
/// (`FilterChannel::seedTap`). G = gn / (1 + gn), gn the bilinear gain at
/// the corner (`shelfG`), follows FREQ's per-sample ramp, so a FREQ sweep
/// moves the corner without a zipper. Double state.
struct BassShelf {
    double s = 0;
    double tick(double x, double G) GDSP_NONBLOCKING {
        const double v = G * (x - s);
        const double y = v + s;
        s = y + v;
        return y;
    }
    void reset() GDSP_NONBLOCKING { s = 0; }
};

/// The loop input after BASS: x (1 + floor) + shelf LP1(x), with floor =
/// w b0 k and shelf = w (1 - b0) BASS k (w the playing types' BASS weight).
/// LP1 ticks always (also at w 0), so a TYPE change to LP finds it current.
inline double bassIn(BassShelf &b, double x, double G, double floor, double shelf) GDSP_NONBLOCKING {
    const double lp = b.tick(x, G);
    return x * (1.0 + floor) + shelf * lp;
}

/// One-pole high-pass, double state: y = x - s, then s += a (x - s), so s
/// is a one-pole low-pass of x with coefficient a = 1 - exp(-2 pi fc / fs)
/// and y the input minus it (the plain one-pole form, not TPT: at 8 Hz the
/// two differ by under 1e-3 dB). The ladder's output DC blocker
/// (`FilterChannel::ladHp`, ladder warmth Task 2).
inline double hpTick(double &s, double x, float a) GDSP_NONBLOCKING {
    const double y = x - s;
    s += double(a) * y;
    return y;
}

/// One (model, slope, type) output of a channel: a tap. Taps 0-3 are the
/// SVF 12's types, 4-7 the SVF 24 pair's, 8-15 the ladder's (12 dB, then
/// 24 dB), 16-23 the scream CLIP's and 24-31 the scream DIODE's (12, then
/// 24 dB each). The five engines (SVF 12, SVF 24, ladder, CLIP, DIODE) each
/// own their state; the types (and the ladder's and scream's slopes) are
/// outputs of one running engine (CLIP 24 adds a clean section per type
/// after the shared Sallen-Key).
enum : int {
    kFilterTaps = 32, kEngineSvf12 = 0, kEngineSvf24 = 1, kEngineLadder = 2, kEngineClip = 3, kEngineDiode = 4,
    kFilterEngines = 5
};

inline int filterTap(int model, int slope, int type, int voice) GDSP_NONBLOCKING {
    if (model == GDSP_FILTER_MODEL_SCREAM) { return 16 + 8 * voice + 4 * slope + type; }
    return (model == GDSP_FILTER_MODEL_LADDER ? 8 : 0) + 4 * slope + type;
}
inline int tapEngine(int tap) GDSP_NONBLOCKING {
    return tap < 4 ? kEngineSvf12 : (tap < 8 ? kEngineSvf24 : (tap < 16 ? kEngineLadder : (tap < 24 ? kEngineClip : kEngineDiode)));
}
// Tap range [first, last) of an engine: the one source for filterTap's
// layout (SVF 12 taps 0-3, SVF 24 taps 4-7, ladder taps 8-15, CLIP 16-23,
// DIODE 24-31).
struct TapRange { int first, last; };
constexpr TapRange tapRange(int engine) GDSP_NONBLOCKING {
    return engine == kEngineSvf12 ? TapRange{0, 4}
         : engine == kEngineSvf24 ? TapRange{4, 8}
         : engine == kEngineLadder ? TapRange{8, 16}
         : engine == kEngineClip ? TapRange{16, 24} : TapRange{24, 32};
}

struct FilterChannel {
    SvfState svf[2];                       // SVF 12 (stage 1, unchanged)
    SvfState svfBw[2];                     // SVF 24 first stage, Q 0.707, shared by its types
    // SVF 24 second stage, which carries RES: one per type [type][side], so
    // during a TYPE fade each type's chain keeps its own input (the first
    // stage's output of that type), like the old path of a MODEL fade.
    SvfState svf2[4][2];
    LadderState ladder[2];                 // every engine's state lives here: a switch never allocates
    ClipState clip[2];                     // scream CLIP (its Sallen-Key, both slopes)
    CleanStage clipPost[4][2];             // CLIP 24's clean section, one per type [type][side]
    DiodeState diode[2];                   // scream DIODE
    BassShelf ladShelf[2], dioShelf[2];    // BASS shelf LP1 of the ladder and DIODE loop inputs, per side
    // The ladder engine's 8 Hz output high-pass per side (`hpTick`; ladder
    // warmth Task 2): the asymmetric stages leave a rectified DC on the
    // taps (-38 dBFS on the RES 20 ring), so the ladder's output sum, after
    // `ladderSelect` in `tapsOne`, steady or fading, runs through it at 2x.
    // Cleared with the ladder; a handover into it starts it on the seeded
    // ring's DC (`ladderRingDc`; 0 below the oscillation point, where the
    // seed is cleared or decays). Its coefficient is per block (`TickCtx`).
    double ladHp[2] = {0, 0};
    // The ladder's breathing resonance per side (ladder warmth Task 3,
    // spec part 4): above RES 15 its feedback k ducks with the drive
    // output's envelope and swells back, k_eff = k (1 - d t min(envS, 1)).
    // `env` is the peak detector (5 ms attack, 300 ms release, linear),
    // `envS` its 15 ms smoother. Its own state, not the DIODE top's: during
    // a DIODE <-> LADDER fade both run. It runs per frame only while the
    // ladder has weight and RES is above 15 at a block end; otherwise both
    // floats are held at 0 and k_eff == k bit for bit. A ladder entering by
    // a fade starts with a cold detector.
    struct LadderBreath {
        static constexpr float kEnvCap = 1.0e4f;  // a NaN or infinite drive sample reads as this
        float env = 0, envS = 0;
        /// One frame's detector and smoother step on `a`, the frame's larger
        /// |drive output| of its two 2x samples (as `DiodeTop::detect`).
        void step(float a, float att, float rel, float smooth) GDSP_NONBLOCKING {
            a = std::fmin(a, kEnvCap);
            env += (a > env ? att : rel) * (a - env);
            if (env < 1e-20f) { env = 0.0f; }
            envS += smooth * (env - envS);
            if (envS < 1e-20f) { envS = 0.0f; }
        }
        void reset() GDSP_NONBLOCKING { env = 0; envS = 0; }
        bool finite() const GDSP_NONBLOCKING { return std::isfinite(env) && std::isfinite(envS); }
    };
    LadderBreath breath[2];
    // k_eff / k on each side's last frame (exactly 1 while the breathing
    // does not run): `seedTap` reads the ladder's output-unit scale from
    // the make-up at k_eff = k kEffScale[s], with the landed k, so a
    // handover out of or into a non-breathing ladder is bit-identical to
    // the k-only seed.
    double kEffScale[2] = {1.0, 1.0};
    // DIODE top-of-RES stage per side (`DiodeTop`). Its detector reads the
    // drive output, which every engine shares, so it runs on any engine
    // while the stage's blend is above 0 (`gdsp_filter_process`): a
    // handover into DIODE finds the envelope current, not cold. The gain
    // computer runs only while DIODE plays; a handover into DIODE starts
    // its smoother on the current reduction and clears its DC blocker
    // (`seedTap`); all of it is cleared with the DIODE engine (`resetEngine`).
    DiodeTop top[2];
    Halfband2x hb[2];
    Rng dither;
    bool primed = false;
    float logHz = 0, r = 0, r24 = 0, drive = 0;
    float res = 0;                         // RES knob, ramped per sample (the DIODE top stage's blend)
    float k = 0, bass = 1;                 // ladder feedback and BASS, ramped per sample
    float kClip = 0, kDiode = 0;           // scream feedback per voicing, ramped per sample
    // A voicing's k is stale after a block in which no tap or fade of its
    // engine played: `gdsp_filter_process` then skips its `screamFeedback`
    // and holds it unramped, and rebuilds it as screamFeedback(voice, res)
    // (the target the old code landed on) before anything reads it.
    bool kClipStale = true, kDiodeStale = true;
    double gLast = 0;                      // last sample's bilinear gain (CLIP's seed units, `clipOutAtt`)
    // Crossfades (MODEL, SLOPE and TYPE). Each change pushes a fade from
    // the mix playing so far to its tap; the mix playing so far keeps
    // evolving under it (its own fades run on), so a change during a fade
    // retargets from the current mix with no step and no corner in the
    // weights. Weights: start from wBase, then for each running fade f,
    // w = (1 - m_f) w + m_f [tap_f]. A finished fade replaces everything
    // under it. Steady (no fades): only `tap` plays.
    struct Fade { int tap, left, len; };
    static constexpr int kMaxFades = 8;    // more overlapping changes freeze the oldest fade into wBase
    int tap = 0;                           // the newest target
    int nFades = 0;
    Fade fades[kMaxFades] = {};
    float wBase[kFilterTaps] = {};
    bool on = false;
    float onGain = 0;
    float dcLp[2] = {0, 0};                // drive DC blocker state, one per side
    float adaaU1[2] = {0, 0};              // drive ADAA history: last saturator argument per side

    void resetEngine(int e) GDSP_NONBLOCKING {
        for (int s = 0; s < 2; ++s) {
            if (e == kEngineSvf12) { svf[s].reset(); }
            if (e == kEngineSvf24) {
                svfBw[s].reset();
                for (int t = 0; t < 4; ++t) { svf2[t][s].reset(); }
            }
            if (e == kEngineLadder) {
                ladder[s].reset(); ladShelf[s].reset(); ladHp[s] = 0;
                breath[s].reset(); kEffScale[s] = 1.0;
            }
            if (e == kEngineClip) {
                clip[s].reset();
                for (int t = 0; t < 4; ++t) { clipPost[t][s].reset(); }
            }
            if (e == kEngineDiode) { diode[s].reset(); dioShelf[s].reset(); top[s].reset(); }
        }
    }
    /// The SVF that carries an SVF tap's resonance.
    SvfState &resonantSvf(int t, int s) GDSP_NONBLOCKING { return t < 4 ? svf[s] : svf2[t & 3][s]; }

    /// Starts tap `t`'s resonant state primed from tap `from`'s (builder's
    /// call: a cleared filter fading in on a self-oscillating channel is
    /// silent for up to 0.1 s while it rings up from the dither; a cleared
    /// CLIP stays near the dither for longer than the fade). Every engine
    /// reads and writes its resonance as a pair (lp, bp) at FREQ, where
    /// resonance and self-oscillation live: lp the low-pass node that
    /// carries it, bp a quarter period ahead at the same size (s lp = bp
    /// at a unit-cutoff resonance s = j). The ladder, with P = 1 / (1 + s):
    /// y4 = lp, y3 = y4 / P = lp + bp, y2 = 2 bp, y1 = 2 bp - 2 lp; and
    /// back, lp = y4, bp = y3 - y4. The SVFs: lp = s2, bp = s1 (the SVF 24's
    /// resonant second section; its first section is not seeded, it
    /// carries no resonance). CLIP and DIODE map through their prototypes,
    /// whose resonance sits at s = j w0 and j w_r (`ClipState::seed`,
    /// `DiodeState::seed`, and their `readSeed`). CLIP 24 is the
    /// Sallen-Key into the clean section, whose LP response at FREQ is
    /// 1 / (j sqrt 2): a CLIP 24 tap's pair is the Sallen-Key's through
    /// it, (lp, bp) -> (-bp, lp) / sqrt 2, and the inverse is written in;
    /// the incoming type's clean section then starts on the Sallen-Key's
    /// output (`seedClipClean`). The pair is LP's for every type, as on
    /// the other engines (an SVF reads its resonant section's lp and bp
    /// whatever the type): each engine's HP, BP and NOTCH relate to it in
    /// their own way, so no per-type phase is exact across engines. A
    /// per-type sign (HP negated, the SVF's -lp) measured worse (CLIP 24
    /// HP -> DIODE 24 HP dip -0.8 dB against -0.4); with LP's pair no HP
    /// or BP handover at RES 20 peaks above the larger steady peak or dips
    /// more than 0.4 dB under the quieter steady level
    /// (`screamModelSwitchWhileOscillating`).
    /// So a self-oscillating handover starts the incoming filter at the
    /// outgoing one's level and phase; a ladder no louder than its own free
    /// ring (`LadderState::kRingAmp`; see the cap below). `amount` scales
    /// the seed (0: cleared).
    static constexpr double kSqrt2 = 1.4142135623730951, kInvSqrt2 = 0.70710678118654752;

    /// Starts CLIP 24's clean section of `type` on side `s` at the steady
    /// state it reaches when the Sallen-Key's resonance (its current pair,
    /// with no input) drives it at FREQ: with the type's Sallen-Key output
    /// `in` and its quadrature `inQ` (`screamSelect` of the pair's nodes,
    /// y = lp, v = lp + w0 bp, u = 0, and of their quarter-period shift),
    /// the section's lp = in / (j sqrt 2) = -inQ / sqrt 2 and bp = in /
    /// sqrt 2. `amount` scales it (0: cleared).
    void seedClipClean(int type, int s, double amount) GDSP_NONBLOCKING {
        double lp = 0.0, bp = 0.0;
        const double k = double(kClip);
        clip[s].readSeed(lp, bp, k);
        const double att = clipOutAtt(k, clipG(gLast, k));  // the Sallen-Key's output units, at the tick's g
        lp *= att;
        bp *= att;
        const double w0 = std::sqrt(1.0 + ClipState::kBeta * k);
        const ScreamOut o = {0.0, lp + w0 * bp, lp, 0.0, 0.0};
        const ScreamOut q = {0.0, bp - w0 * lp, bp, 0.0, 0.0};
        const double in = double(screamSelect(GDSP_FILTER_VOICE_CLIP, GDSP_FILTER_SLOPE_24, type, o, k, 0.0));
        const double inQ = double(screamSelect(GDSP_FILTER_VOICE_CLIP, GDSP_FILTER_SLOPE_24, type, q, k, 0.0));
        CleanStage &c = clipPost[type][s];
        c.reset();
        c.s1 = amount * in * kInvSqrt2;
        c.s2 = -amount * inQ * kInvSqrt2;
    }
    /// The low-passed input an engine's state holds on side `s`, for an
    /// incoming BASS shelf (`seedTap`): the other shelf (same input; the
    /// ladder's corner is FREQ / 2, the DIODE's FREQ / 4, so at DC the
    /// copy is exact and above it the nearest estimate), else the outgoing engine's first low-pass
    /// integrator (TPT state, which equals the input at DC): SVF 12 s2, the
    /// SVF 24's Q 0.707 section s2 (no resonance), CLIP's LP1 s1 over its
    /// BASS boost. That estimate sits at FREQ, not at the shelf's corner, so it is wrong
    /// in phase and size between the two; `seedTap` scales it by the
    /// resonance seed's `amount` like the other state (cleared below RES
    /// 10), and copies the other shelf in full. Measured on the switching
    /// schedules (300 Hz, FREQ 800, curvature re steady): seeding the
    /// estimate in full read SVF <-> LADDER 4.83 x at RES 6 (bar 5) and
    /// CLIP <-> DIODE 24 2.50 x at RES 14; clearing it read 3.10 x and
    /// 1.88 x, but SVF <-> LADDER 2.73 x at RES 14 (seeded 2.23 x); and a
    /// cleared shelf after DIODE <-> LADDER read 3.01 x at RES 14 (bar 3;
    /// copied: 2.72 x). With `amount`: 3.10 / 2.20 / 2.36 / 2.72 x.
    double shelfSeed(int from, int s) const GDSP_NONBLOCKING {
        switch (tapEngine(from)) {
        case kEngineLadder: return ladShelf[s].s;
        case kEngineDiode: return dioShelf[s].s;
        case kEngineSvf12: return svf[s].s2;
        case kEngineSvf24: return svfBw[s].s2;
        default:
            return clip[s].s1 / (1.0 + double(bass) * double(screamBassWeight(from & 3)) * ClipState::kBeta *
                                           double(kClip));
        }
    }
    /// Phase lead (radians) of tap `t`'s output over its engine's (lp, bp)
    /// pair on a ring at the resonance (design 2026-10-30 A, research 3.2:
    /// the linear prototypes, measured at the source within 3 degrees).
    /// Output gains are positive reals, so only the mixes enter. Ladder,
    /// P = 1 / (1 + s) at s = j: LP 24 = P^4 u = lp (0), LP 12 = P^2 u =
    /// 2 bp (+90), HP 24 = (1 - P)^4 u = lp (0), HP 12 = (1 - P)^2 u = -2 bp
    /// (-90), BP 24 = P^2 (1 - P)^2 u = -lp and BP 12 = P (1 - P) u = -2 lp
    /// (180). SVF (hp = -lp on a free ring): LP 0, BP +90, HP 180. CLIP 12
    /// at s = j w0: HP = -c1 y1 + (c1 - w0^2) y2 with y1 = (1 + s) y2, so
    /// HP / y2 = -w0^2 - j c1 w0, c1 = 2 - (1 - beta) k, w0 = sqrt(1 + beta
    /// k), k = `kClip` (180 at the oscillation point, where c1 = 0; 156 at
    /// RES 20); BP = s y2 (+90). CLIP 24's pair sits at the clean
    /// section's LP output, 90 behind the Sallen-Key's, and the section adds
    /// LP -90 / BP 0 / HP +90: LP 0, BP 180, HP CLIP 12's HP + 180. DIODE
    /// at s = j w_r, w_r^2 = 10 / 7: 24 LP 0, BP s^2 (180), HP (s^4 + 3
    /// s^3) / D -> atan2(-3, w_r) (-68.3); 12 LP 1 + 1.5 s + 0.5 s^2
    /// (+80.9), HP s^2 (s^2 + 5 s + 1) (274.1), BP s (s^2 + 3 s + 1)
    /// (186.8). NOTCH carries no fundamental: 0 on every engine (the ring
    /// is handed over as is).
    double handoverTapPhase(int t) const GDSP_NONBLOCKING {
        constexpr double kPiD = 3.14159265358979323846, kHalfPi = 0.5 * kPiD;
        const int type = t & 3;
        const bool s24 = ((t >> 2) & 1) == GDSP_FILTER_SLOPE_24;
        if (type == GDSP_FILTER_NOTCH) { return 0.0; }
        switch (tapEngine(t)) {
        case kEngineSvf12:
        case kEngineSvf24:
            return type == GDSP_FILTER_LP ? 0.0 : (type == GDSP_FILTER_BP ? kHalfPi : kPiD);
        case kEngineLadder:
            if (type == GDSP_FILTER_LP) { return s24 ? 0.0 : kHalfPi; }
            if (type == GDSP_FILTER_HP) { return s24 ? 0.0 : -kHalfPi; }
            return kPiD;
        case kEngineClip: {
            if (type == GDSP_FILTER_LP) { return 0.0; }
            if (type == GDSP_FILTER_BP) { return s24 ? kPiD : kHalfPi; }
            const double kc = double(kClip);
            const double c1 = 2.0 - (1.0 - ClipState::kBeta) * kc, w0 = std::sqrt(1.0 + ClipState::kBeta * kc);
            const double hp = portableAtan2D(-c1 * w0, -w0 * w0);
            return s24 ? hp + kPiD : hp;
        }
        default: {
            // The four atan2 of constants at w = sqrt(w2), w2 = 10 / 7, as
            // Darwin libm gives them (portable libm follow-up, ruling 5:
            // the literals are the authority; PortableLiteralTests pins
            // them to libm and the portable atan2). sqrt is correctly
            // rounded, so the arguments are fixed by w2's bits; w is the
            // DIODE prototype's kDiodeW (Scream.h), pinned here too, so a
            // retuned prototype breaks the build at these literals.
            static_assert(std::bit_cast<uint64_t>(10.0 / 7.0) == 0x3FF6DB6DB6DB6DB7ull);
            static_assert(std::bit_cast<uint64_t>(kDiodeW) == 0x3FF31FA808C55B43ull);
            // portable-literal: diodeHp24Phase
            constexpr double kHp24 = std::bit_cast<double>(0xBFF3110BF41EBD1Full);  // atan2(-3, w)
            // portable-literal: diodeLp12Phase
            constexpr double kLp12 = std::bit_cast<double>(0x3FF69AABBB231E20ull);  // atan2(1.5 w, 1 - 0.5 w2)
            // portable-literal: diodeHp12Phase
            constexpr double kHp12 = std::bit_cast<double>(0x3FFA473819111E5Eull);  // atan2(5 w, 1 - w2)
            // portable-literal: diodeBp12Phase
            constexpr double kBp12 = std::bit_cast<double>(0x3FFB093C64818AC1ull);  // atan2(3 w, 1 - w2)
            if (s24) {
                if (type == GDSP_FILTER_LP) { return 0.0; }
                return type == GDSP_FILTER_HP ? kHp24 : kPiD;
            }
            if (type == GDSP_FILTER_LP) { return kLp12; }
            if (type == GDSP_FILTER_HP) { return kPiD + kHp12; }
            return kHalfPi + kBp12;
        }
        }
    }
    void seedTap(int t, int from, double amount) GDSP_NONBLOCKING {
        const int te = tapEngine(t), fe = tapEngine(from);
        for (int s = 0; s < 2; ++s) {
            const double sv = (fe == kEngineLadder || fe == kEngineDiode ? 1.0 : amount) * shelfSeed(from, s);
            if (te == kEngineLadder) { ladShelf[s].s = sv; ladHp[s] = 0; }
            if (te == kEngineDiode) {
                // The top stage's envelope is warm (it runs on every
                // engine above RES 17); its smoother starts on the gain
                // computer's current reduction, its DC blocker cleared.
                dioShelf[s].s = sv;
                top[s].dc = 0.0f;
                top[s].grS = top[s].staticGr();
            }
        }
        // The ladder's outputs carry its make-up gain above the oscillation
        // point and its fixed output gain (`LadderState::kOutGain`); its
        // pair is read and written in output units. The make-up is at each
        // side's k_eff (the breathing; `kEffScale`).
        double ladMk[2], ladM[2];
        const double ladH = ladderHeadroom(double(drive));
        for (int s = 0; s < 2; ++s) {
            ladMk[s] = ladderMakeup(double(k) * kEffScale[s], ladH, LadderState::kMakeupRef);
            ladM[s] = LadderState::kOutGain * ladMk[s];
        }
        // CLIP's outputs carry its FREQ attenuation above the oscillation
        // point (`clipOutAtt`), at the g the last tick received (`clipG`).
        const double clipA = clipOutAtt(double(kClip), clipG(gLast, double(kClip)));
        // Tap-phase match (design 2026-10-30 A): the pair is each engine's
        // LP 24 phase, and the taps sit at fixed phases re it that differ
        // between engines (`handoverTapPhase`), so an unrotated seed starts
        // the incoming tap up to 180 degrees off the outgoing one and the
        // fade passes through a partial or full null (LADDER -> SVF HP 24 at
        // 110 Hz RES 20 dipped -3.53 dB, SVF -> LADDER LP 12 at 440 Hz
        // -2.02). Advancing the pair by theta = phi_from - phi_to starts the
        // incoming tap in the outgoing tap's phase. `from` is the loudest-
        // weighted tap, so a retarget inside a running fade rotates by the
        // tap the pair was read from. theta 0 (equal entries) is skipped, so
        // those seeds stay bit-identical, as is a zero pair (RES 10 and
        // below, seed amount 0).
        // Into DIODE at and below RES 16.5 the seed is not rotated: there the
        // DIODE does not ring on its own, its ring on an input is phase-locked
        // to that input, and a seed rotated into the free-ring phase cancels
        // it until the input re-locks (CLIP -> DIODE HP 12 at 110 Hz RES 12:
        // main -2.9, rotated -13.2 for 20 ms, unrotated -1.0). Above 16.5 the
        // rotation stays (it wins at 60 and 220 Hz there); unrotated
        // everywhere into DIODE failed 49 grid cells against 41.
        const double th = (amount > 0.0 && !(te == kEngineDiode && !(double(res) > 16.5)))
            ? handoverTapPhase(from) - handoverTapPhase(t) : 0.0;
        const double thCos = th == 0.0 ? 1.0 : portableCosD(th), thSin = th == 0.0 ? 0.0 : portableSinD(th);
        for (int s = 0; s < 2; ++s) {
            double lp = 0.0, bp = 0.0;
            if (fe == kEngineLadder) {
                lp = ladM[s] * ladder[s].s[3];
                bp = ladM[s] * (ladder[s].s[2] - ladder[s].s[3]);
            } else if (fe == kEngineSvf12 || fe == kEngineSvf24) {
                const SvfState &o = resonantSvf(from, s);
                lp = o.s2;
                bp = o.s1;
            } else if (fe == kEngineClip) {
                clip[s].readSeed(lp, bp, double(kClip));
                lp *= clipA;
                bp *= clipA;
                if (((from >> 2) & 1) == GDSP_FILTER_SLOPE_24) {
                    const double l = lp;
                    lp = -bp * kInvSqrt2;
                    bp = l * kInvSqrt2;
                }
            } else {
                diode[s].readSeed(lp, bp);
            }
            lp *= amount;
            bp *= amount;
            if (th != 0.0 && (lp != 0.0 || bp != 0.0)) {
                // bp leads lp by a quarter period: an advance by theta.
                const double l0 = lp, b0 = bp;
                lp = l0 * thCos + b0 * thSin;
                bp = b0 * thCos - l0 * thSin;
            }
            if (te == kEngineClip || te == kEngineDiode) {
                // Free-ring cap (design 2026-10-30 B), as the ladder's
                // `ladderFreeRing` cap below, phase kept: above the
                // oscillation point a seed into CLIP or DIODE starts at
                // most at the engine's own free ring. A louder pair is a
                // transient the incoming engine cannot hold; DIODE's NOTCH
                // and HP mixes sum it into an overshoot (LADDER -> DIODE
                // NOTCH 12 at 110 Hz RES 17 +21.4 dB re the steady peak,
                // HP 12 +3.9). CLIP's cap is in LP 12 output units; a
                // CLIP 24 pair sits at the clean section's output, 1 /
                // sqrt 2 of it (capped at the LP 12 ring, DIODE -> CLIP BP
                // 24 peaked +2.16 dB). Below the oscillation point the
                // free ring is 0 and the cap is off. `res` is the ramped RES
                // as read at the seed, which may be mid-ramp on a preset
                // load, so the cap follows the value then, not the target.
                const double cap = te == kEngineDiode ? diodeFreeRing(res)
                                 : clipFreeRing(res) * (((t >> 2) & 1) == GDSP_FILTER_SLOPE_24 ? kInvSqrt2 : 1.0);
                // DIODE at and below the oscillation point (cap 0): a
                // ceiling of 0.1 in y4 units (the table's free ring at RES
                // 17.15). `DiodeState::seed` puts up to 8 x the pair into its
                // first stage, and a kick body in the source's state (not a
                // ring) clipped the stages: SVF -> DIODE NOTCH 12 at 60 Hz
                // RES 15 under a loop reached |y| 21.5. The ceiling binds
                // only above 0.1: on input-driven switches into DIODE at
                // RES 12-15 the switched curvature reads 0.49-1.20 x the
                // unceilinged one (2026-10-30).
                // Above it the ceiling tapers, linear in RES, from 0.1 at
                // RES 16.5 to 0.084 at RES 17, and the limit is the larger
                // of the taper and the free ring: they cross at RES 17.042
                // (0.0827), and above that the free ring alone binds. A step
                // from 0.1 to the free ring (0.015 at RES 16.6) deepened the
                // loop dips into DIODE HP at 110 Hz by up to 19 dB for 50-140
                // ms (SVF -> HP 24 at RES 16.6 -0.12 shipped, -19.30
                // stepped, -1.82 tapered); 0.084 at RES 17 keeps a LADDER ->
                // DIODE HP 12 / 24 free-ring seed at +0.80 / +0.74 dB over
                // the steady peak (0.1 there read +2.13 / +1.91), and the
                // loop dips within 3 dB of shipped (2026-10-31).
                // The ceiling is tuned at 110 Hz and falls with FREQ above
                // 150 Hz. The DIODE's own level is FREQ-independent (0.119 /
                // 0.160 / 0.27 / 0.47 y4 at RES 17.3 / 17.6 / 18.5 / 20,
                // within 3 % from 60 to 5000 Hz), but its recovery rate in
                // dB/s is proportional to FREQ (RES 16.6: 1.3 / 9.6 / 37 dB/s
                // at 60 / 440 / 1760 Hz; RES 16.8: 12 / 85 / 170 at 60 / 440 /
                // 880 Hz). The ceiling the 110 Hz band needs is therefore an
                // over-seed above a few hundred Hz, which DIODE's HP taps
                // (5.1 / 4.2 x per unit pair, the ladder's 1.6 / 1.3) turn
                // into a burst and the loop into a cancellation. So the
                // ceiling falls as 150 / FREQ (0.068 at 220 Hz, 0.034 at 440,
                // 0.017 at 880) down to the free ring or the 0.01 floor, and
                // is bit-identical below 150 Hz (at 150 Hz up to rounding).
                // It fixes 440 Hz RES
                // 16.8 SVF -> HP 12 (loop dip -13.3 -> -7.4 dB, main -5.6)
                // and LADDER -> HP 12 free ring at 880 Hz RES 16.6 (+11.2 ->
                // +0.4 dB). The floor is 0.01 and binds from about 1.5 kHz
                // up at every RES at or below 16.5 (the free ring is 0 there and
                // 0.1 * 150 / FREQ is under 0.01) and just above, to about RES
                // 16.56; from RES 16.6 the free ring binds (the limit is at least 0.033 at 440 Hz and 0.0165
                // at 880 Hz at every RES, so no floor below that matters
                // there); 0.015 fails 42 audible grid cells against 41, the
                // extra one SVF -> HP 12 at 1760 Hz RES 16.5 under the loop.
                // `hz` is the ramped FREQ the tick's g uses.
                constexpr double kDiodeSeedCornerHz = 150.0, kDiodeSeedFloor = 0.01;
                double lim = cap;
                if (te == kEngineDiode) {
                    const double taper = !(double(res) > 16.5) ? 0.1
                                       : std::fmax(0.0, 0.1 - 0.032 * (double(res) - 16.5));
                    const double hz = portableExpD(double(logHz));
                    lim = std::fmax(std::fmax(cap, taper * std::fmin(1.0, kDiodeSeedCornerHz / hz)), kDiodeSeedFloor);
                }
                const double a = std::sqrt(lp * lp + bp * bp);
                if (lim > 0.0 && a > lim) {
                    lp *= lim / a;
                    bp *= lim / a;
                }
            }
            if (te == kEngineLadder) {
                LadderState &n = ladder[s];
                n.reset();
                const double ke = double(k) * kEffScale[s];
                // The DC estimate's amplitude scale (`kRingAmp`, fitted at
                // RES 20) and the seed cap, the free ring's measured
                // amplitude at every RES (`ladderFreeRing`).
                const double aSs = ladH * LadderState::kRingAmp * std::sqrt(std::fmax(ke - 4.0, 0.0));
                const double aCap = ladH * ladderFreeRing(ke);
                // Above the oscillation point the seeded ring is capped at
                // the ladder's own free ring (`ladderFreeRing`), phase kept:
                // the ladder cannot hold more, so the excess is a transient
                // that decays within about 5 ms, inside the fade. NOTCH, a
                // mix of pole outputs some 14 x its own output that cancels
                // the ring at FREQ, turns that excess (its rectified DC goes
                // as a^2) into an overshoot: a screaming CLIP 24 seeds 1.85 x
                // the free ring, and CLIP 24 -> LADDER NOTCH 24 at RES 20
                // peaked +3.95 dB over the larger steady peak (now +0.00). A
                // cap under the free ring overshoots too, as the seed rings
                // up into NOTCH (the sqrt law, 14 % under at RES 17: 110 Hz
                // CLIP 24 -> NOTCH 24 at RES 18.5 +1.24 dB). Below the
                // oscillation point (cap 0) the seed is uncapped.
                double l = lp / ladM[s], b = bp / ladM[s];
                const double a = std::sqrt(l * l + b * b);
                if (aCap > 0.0 && a > aCap) { l *= aCap / a; b *= aCap / a; }
                n.s[0] = 2.0 * b - 2.0 * l;
                n.s[1] = 2.0 * b;
                n.s[2] = l + b;
                n.s[3] = l;
                // The 8 Hz output high-pass starts on the seeded ring's
                // rectified DC (`ladderRingDc`), in the tap's output units.
                // Its amplitude stays capped at `kRingAmp`'s sqrt law, which
                // the estimate was tuned with (it under-reads on purpose):
                // under the seed cap below RES 20, so this fmin still binds.
                const LadderOut d = ladderRingDc(std::fmin(std::sqrt(l * l + b * b), aSs), ke, ladH);
                const LadderOut dm = {ladMk[s] * d.u, ladMk[s] * d.p1, ladMk[s] * d.p2, ladMk[s] * d.p3,
                                      ladMk[s] * d.p4};
                // bassK on k_eff, as the playing path's `LadderStep::bassK`.
                const double bk = ke * (LadderState::kBassFloor + (1.0 - LadderState::kBassFloor) * double(bass));
                ladHp[s] = double(ladderSelect(t & 3, (t >> 2) & 1, dm, double(k), bk));
            } else if (te == kEngineClip) {
                if (((t >> 2) & 1) == GDSP_FILTER_SLOPE_24) {
                    clip[s].seed(kSqrt2 * bp / clipA, -kSqrt2 * lp / clipA, double(kClip));
                    seedClipClean(t & 3, s, 1.0);
                } else {
                    clip[s].seed(lp / clipA, bp / clipA, double(kClip));
                }
            } else if (te == kEngineDiode) {
                diode[s].seed(lp, bp, double(kDiode));
            } else {
                SvfState &n = resonantSvf(t, s);
                n.reset();
                n.s1 = bp;
                n.s2 = lp;
            }
        }
    }
    void resetDsp() GDSP_NONBLOCKING {
        for (int e = 0; e < kFilterEngines; ++e) { resetEngine(e); }
        for (int s = 0; s < 2; ++s) {
            hb[s].reset(); dcLp[s] = 0; adaaU1[s] = 0;
        }
    }
    bool finite() const GDSP_NONBLOCKING {
        for (int s = 0; s < 2; ++s) {
            if (!svf[s].finite() || !svfBw[s].finite() || !ladder[s].finite() || !clip[s].finite() ||
                !diode[s].finite() || !std::isfinite(adaaU1[s]) || !std::isfinite(ladShelf[s].s) ||
                !breath[s].finite() || !std::isfinite(kEffScale[s]) ||
                !std::isfinite(dioShelf[s].s) || !std::isfinite(ladHp[s]) || !top[s].finite()) {
                return false;
            }
            for (int t = 0; t < 4; ++t) {
                if (!svf2[t][s].finite() || !clipPost[t][s].finite()) { return false; }
            }
        }
        return true;
    }
};

} // namespace gdsp

struct GDSPFilterBank {
    float sampleRate = 44100;
    bool rampsDisabled = false;
    bool topBypassed = false;  // test probe: DIODE top-of-RES stage off
    bool breathBypassed = false;  // test probe: LADDER breathing resonance off
    // Ladder drift (filter follow-ups C5): per channel, side and stage, the
    // multiplier on the stage's integrator gain, m = (1 + d_stage)(1 + e_side).
    // Drawn once at create from the channel's seed; reset and prime keep it.
    double drift[GDSP_FILTER_CHANNELS][2][4] = {};
    bool driftBypassed = false;  // test probe: nominal ladder (all multipliers 1)
    gdsp::FilterChannel ch[GDSP_FILTER_CHANNELS];
    // gdsp_filter_arm_prime: the channel primes itself to the first targets
    // it processes (RING OUT with envelope routes, ruling 18).
    bool armPrime[GDSP_FILTER_CHANNELS] = {};
    // The last call's block targets (FREQ RES DRIVE BASS of `params`) and,
    // from gdsp_filter_process_env, its knob positions: the envelope path
    // interpolates the block's own change across its sub-blocks from them,
    // so an LFO or knob change ramps over the whole block.
    float prevBase[GDSP_FILTER_CHANNELS][4] = {};
    float prevNorm[GDSP_FILTER_CHANNELS][4] = {};
    bool hasPrevBase[GDSP_FILTER_CHANNELS] = {};
    bool hasPrevNorm[GDSP_FILTER_CHANNELS] = {};
#if defined(GDSP_DEBUG_PROBES)
    // Per channel: the (start, cutoffHz target) of every filter call in the
    // last process call (sub-blocks on the envelope path), and its end.
    static constexpr int kTraceMax = 256;
    int32_t traceStart[GDSP_FILTER_CHANNELS][kTraceMax] = {};
    float traceHz[GDSP_FILTER_CHANNELS][kTraceMax] = {};
    int32_t traceCount[GDSP_FILTER_CHANNELS] = {};
    int32_t traceEnd[GDSP_FILTER_CHANNELS] = {};
    // Per channel: filter calls that took the steady path, since create.
    int32_t steadyBlocks[GDSP_FILTER_CHANNELS] = {};
#endif
};
