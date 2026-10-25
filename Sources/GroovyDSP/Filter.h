#pragma once
#include "DSPCore.h"
#include "Ladder.h"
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
        sigma = tanhXdX(v1 / kLoopHeadroom);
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

/// RES knob -> damping of the resonant (second) stage of the SVF 24 pair.
/// Up to RES 10 its Q is sqrt(2) RES: with the first stage at Q 0.707
/// (-3 dB at FREQ) the pair's gain at FREQ is RES, the same as the SVF 12's
/// and the ladder's, so RES feels the same on every model and slope.
/// 10...20 runs R to the SVF 12's -0.01, so RES 20 self-oscillates at the
/// SVF 12's level (the resonant stage is last, nothing filters it).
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
    // ADAA cache per side: F(adaaU1 + adaaB1) = ln cosh, valid only while
    // adaaF1Ok and the current bias equals adaaB1 (bias ramps miss it).
    double adaaF1[2] = {0, 0};
    float adaaB1[2] = {0, 0};
    bool adaaF1Ok[2] = {false, false};

    void resetEngine(int e) GDSP_NONBLOCKING {
        for (int s = 0; s < 2; ++s) {
            if (e == kEngineSvf12) { svf[s].reset(); }
            if (e == kEngineSvf24) {
                svfBw[s].reset();
                for (int t = 0; t < 4; ++t) { svf2[t][s].reset(); }
            }
            if (e == kEngineLadder) { ladder[s].reset(); ladShelf[s].reset(); }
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
    /// outgoing one's level and phase. `amount` scales the seed (0:
    /// cleared).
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
    void seedTap(int t, int from, double amount) GDSP_NONBLOCKING {
        const int te = tapEngine(t), fe = tapEngine(from);
        for (int s = 0; s < 2; ++s) {
            const double sv = (fe == kEngineLadder || fe == kEngineDiode ? 1.0 : amount) * shelfSeed(from, s);
            if (te == kEngineLadder) { ladShelf[s].s = sv; }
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
        // pair is read and written in output units.
        const double ladM =
            LadderState::kOutGain * ladderMakeup(double(k), ladderHeadroom(double(drive)), LadderState::kMakeupRef);
        // CLIP's outputs carry its FREQ attenuation above the oscillation
        // point (`clipOutAtt`), at the g the last tick received (`clipG`).
        const double clipA = clipOutAtt(double(kClip), clipG(gLast, double(kClip)));
        for (int s = 0; s < 2; ++s) {
            double lp = 0.0, bp = 0.0;
            if (fe == kEngineLadder) {
                lp = ladM * ladder[s].s[3];
                bp = ladM * (ladder[s].s[2] - ladder[s].s[3]);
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
            if (te == kEngineLadder) {
                LadderState &n = ladder[s];
                n.reset();
                const double l = lp / ladM, b = bp / ladM;
                n.s[0] = 2.0 * b - 2.0 * l;
                n.s[1] = 2.0 * b;
                n.s[2] = l + b;
                n.s[3] = l;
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
            adaaF1[s] = 0; adaaB1[s] = 0; adaaF1Ok[s] = false;
        }
    }
    bool finite() const GDSP_NONBLOCKING {
        for (int s = 0; s < 2; ++s) {
            if (!svf[s].finite() || !svfBw[s].finite() || !ladder[s].finite() || !clip[s].finite() ||
                !diode[s].finite() || !std::isfinite(adaaU1[s]) || !std::isfinite(ladShelf[s].s) ||
                !std::isfinite(dioShelf[s].s) || !top[s].finite()) {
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
    gdsp::FilterChannel ch[GDSP_FILTER_CHANNELS];
};
