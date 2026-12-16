#include "Ladder.h"
#include "PortableMath.h"

namespace gdsp {

namespace {
// Native RES law (research 3.5, controller ruling on Task 1): the LP 24
// prominence P = (1 + k) / (4 - k) (peak at FREQ over the passband; BASS's
// full-band boost scales both, so it does not enter) follows these targets
// in dB, linear in RES between them; k = (4 P - 1) / (1 + P). The HP, BP
// and NOTCH levels come from output gains. Ladder fatness Task 1 (research
// 2026-10-21 A.3 F3) raised the low end from -12 / 4.1 / 9.6 dB (RES 0.5
// was k = 0) to -3 / 7 / 12 dB at RES 0.5 / 5 / 10, so RES 2 sits at about
// -4 dB at FREQ instead of -9 and the note's own harmonics 2-3 sit on the
// shoulder; RES 0.5 is now k = 1.07, so at BASS 0 its passband sits about
// -4.1 dB under flat ((1 + b0 k) / (1 + k)). RES 15 and the top are
// unchanged.
constexpr double kLawP05 = -3.0;
constexpr double kLawP5 = 7.0, kLawP10 = 12.0, kLawP15 = 23.0;
constexpr float kLawTop = 15.0f;      // last table point: linear k from here to the oscillation point
constexpr float kOscStart = 16.5f;    // RES where k reaches 4: self-oscillation sustains from RES 17 (bar 16...17.5)
constexpr float kTopK = 5.0f;         // k at RES 20: ring -13.95 dBFS, H2 -44.4 dB, settled pitch +0.02 cent at 440 Hz
// The four poles roll HP off softer than the SVF's two: at RES 0.707, HP
// 24 is -1.10 dB at 4 x FREQ where the SVF 24 pair is +0.25 dB, HP 12
// -0.55 dB against -0.02. The gain splits the error between 4 x FREQ and
// the top of the passband.
constexpr float kHp24Gain = 1.0808f;  // +0.675 dB
constexpr float kHp12Gain = 1.0320f;  // +0.27 dB
// BP at FREQ is 1 / (4 - k) (24) and 2 / (4 - k) (12): a gain of (4 - k)
// (24) or (4 - k) / 2 (12) holds the peak at 0 dB at every RES, like the
// SVF's normalised BP. The floor mirrors the SVF's (kMinBpR: Q 20, gain
// 0.05), so a self-oscillating BP sits as far below LP as on the SVF.
constexpr double kBpFloor = 0.05;
// NOTCH numerator (1 + s^2)(s^2 + c s + B) over the ladder: c sets the
// notch width, chosen so the response at FREQ / 10 and 4 x FREQ matches
// the SVF's at RES 0.707 (12: one SVF notch; 24: two in series).
constexpr float kNotchC12 = 2.89f;
constexpr float kNotchC24 = 2.65f;
} // namespace

namespace {
double ladderLawK(double q) GDSP_NONBLOCKING {
    const double p = portablePowD(10.0, resLawProminenceDb(q, kLawP05, kLawP5, kLawP10, kLawP15) / 20.0);
    return std::fmin(std::fmax((4.0 * p - 1.0) / (1.0 + p), 0.0), 4.0);
}

// The law's k at its last table point (`kLawTop`), where the linear run to
// the oscillation point starts: computed once at load, not per block.
const float kLawEnd = float(ladderLawK(double(kLawTop)));

// log(kHeadroom1 / kHeadroom0) as Darwin libm gives it (portable libm
// follow-up, ruling 5: the literal is the authority; PortableLiteralTests
// pins it to libm and the portable log).
// portable-literal: ladderHeadroomLog
constexpr double kLogHeadroomRatio = std::bit_cast<double>(0xBFD9F323ECBF984Aull);
static_assert(std::bit_cast<uint64_t>(LadderState::kHeadroom1 / LadderState::kHeadroom0) == 0x3FE5555555555556ull);
} // namespace

double ladderHeadroom(double d) GDSP_NONBLOCKING {
    return LadderState::kHeadroom0 * portableExpD(d * kLogHeadroomRatio);
}

float ladderFeedback(float res) GDSP_NONBLOCKING {
    const float q = std::fmin(std::fmax(res, 0.5f), 20.0f);
    if (q <= kLawTop) { return float(ladderLawK(double(q))); }
    if (q <= kOscStart) {
        return kLawEnd + (4.0f - kLawEnd) * (q - kLawTop) / (kOscStart - kLawTop);
    }
    // k rises as t^0.8 above the oscillation point so the ring sings from
    // RES 17 (research 2026-10-24 P3); RES 18.5 rings at the SVF 24's level.
    const float t = (q - kOscStart) / (20.0f - kOscStart);
    return 4.0f + (kTopK - 4.0f) * portablePow(t, 0.8f);
}

double ladderGain(int type, int slope, double k) GDSP_NONBLOCKING {
    const bool s24 = slope == GDSP_FILTER_SLOPE_24;
    switch (type) {
    case GDSP_FILTER_HP:
        return s24 ? double(kHp24Gain) : double(kHp12Gain) * ladderOscTrim(k);
    case GDSP_FILTER_BP: return (s24 ? 1.0 : 0.5) * std::fmax(4.0 - k, kBpFloor);
    case GDSP_FILTER_LP: return s24 ? 1.0 : ladderOscTrim(k);
    default: return 1.0;
    }
}

float ladderNotchC(int slope) GDSP_NONBLOCKING { return slope == GDSP_FILTER_SLOPE_24 ? kNotchC24 : kNotchC12; }

float ladderSelect(int type, int slope, const LadderOut &o, double k, double bassK) GDSP_NONBLOCKING {
    const bool s24 = slope == GDSP_FILTER_SLOPE_24;
    switch (type) {
    case GDSP_FILTER_HP:
        return float(LadderState::kOutGain * ladderGain(type, slope, k) *
                     (s24 ? o.u - 4.0 * o.p1 + 6.0 * o.p2 - 4.0 * o.p3 + o.p4 : o.u - 2.0 * o.p1 + o.p2));
    case GDSP_FILTER_BP:
        return float(LadderState::kOutGain * ladderGain(type, slope, k) *
                     (s24 ? o.p2 - 2.0 * o.p3 + o.p4 : o.p1 - o.p2));
    case GDSP_FILTER_NOTCH: {
        // With P = 1 / (1 + s) per pole, a mix of t_m = (1 - P)^m P^(4 - m)
        // has numerator sum n_m s^m over the ladder's (1 + s)^4 + k. The
        // notch numerator (1 + s^2)(s^2 + c s + B) zeroes FREQ, passes 1 at
        // the top and B / (1 + k) at DC, so B = 1 + bassK holds the low
        // side like LP's DC (bassK = k (b0 + (1 - b0) BASS): BASS 1 is
        // 1 + k, BASS 0 the floor; c = 2, B = 1 is the standard
        // 1 - 2P + 2P^2). The
        // standard 24 dB notch (1 - 2P + 2P^2)^2 has no free DC term, so
        // BASS could not lift it; both slopes use this form.
        const double c = double(ladderNotchC(slope));
        const double B = 1.0 + bassK;
        const double t0 = o.p4;
        const double t1 = o.p3 - o.p4;
        const double t2 = o.p2 - 2.0 * o.p3 + o.p4;
        const double t3 = o.p1 - 3.0 * o.p2 + 3.0 * o.p3 - o.p4;
        const double t4 = o.u - 4.0 * o.p1 + 6.0 * o.p2 - 4.0 * o.p3 + o.p4;
        return float(LadderState::kOutGain * (t4 + c * (t3 + t1) + (1.0 + B) * t2 + B * t0));
    }
    default:
        // LP 24 is the plain fourth pole times the output gain.
        return s24 ? float(LadderState::kOutGain * o.p4) : float(LadderState::kOutGain * ladderOscTrim(k) * o.p2);
    }
}

} // namespace gdsp

// Type and slope are accepted and ignored: one k per engine (`kIsPerEngine`).
extern "C" float gdsp_debug_ladder_feedback(float res, int32_t, int32_t) { return gdsp::ladderFeedback(res); }

extern "C" float gdsp_debug_ladder_gain(int32_t type, int32_t slope, float k) {
    return float(gdsp::ladderGain(type, slope, double(k)));
}

extern "C" float gdsp_debug_ladder_notch_c(int32_t slope) { return gdsp::ladderNotchC(slope); }
