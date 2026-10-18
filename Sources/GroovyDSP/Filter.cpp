#include "Filter.h"

using namespace gdsp;

namespace {
constexpr int kFade = 192;                 // samples for the raised-cosine type and on / off crossfades
constexpr float kInputHeadroom = 4.0f;     // drive saturator: H * tanh(x / H + bias)
constexpr float kDriveMaxLog2 = 5.0f;      // DRIVE 1 = 32x (+30 dB) into the saturator
constexpr float kDriveBias = 0.5f;         // bias at DRIVE 1, tanh units: asymmetry (even harmonics)
constexpr float kDcHz = 25.0f;             // one-pole DC blocker after the biased saturator
constexpr float kDither = 1e-6f;           // -120 dBFS, starts self-oscillation from silence
constexpr float kMinHz = 20.0f;
constexpr float kMaxHzFraction = 0.45f;
constexpr float kMinBpR = 0.025f;          // BP normalisation floor (Q 20)
constexpr double kPi = 3.14159265358979323846;

struct Targets { float logHz, r, drive; int type; bool on; };

/// Raised-cosine shape of a 0...1 fade position: no slope corner at
/// either end, so a crossfade on a ringing filter does not click.
float fadeShape(float m) GDSP_NONBLOCKING { return 0.5f - 0.5f * std::cos(float(kPi) * m); }

float clampf(float v, float lo, float hi) GDSP_NONBLOCKING { return std::fmin(std::fmax(v, lo), hi); }

Targets sanitize(const GDSPFilterParams &p, float sr) GDSP_NONBLOCKING {
    const float hz = std::isfinite(p.cutoffHz) ? clampf(p.cutoffHz, kMinHz, kMaxHzFraction * sr) : 1000.0f;
    const float res = std::isfinite(p.res) ? p.res : 2.0f;
    const float drive = std::isfinite(p.drive) ? clampf(p.drive, 0.0f, 1.0f) : 0.0f;
    const int type = p.type < 0 ? 0 : (p.type > 3 ? 3 : int(p.type));
    return {std::log(hz), svfDamping(res), drive, type, p.on != 0};
}

/// Drive constants for one DRIVE value: input gain, output trim, bias and
/// its offset tanh(bias), and the DC blocker's wet amount w.
struct DriveStage { float gain, trim, bias, biasOff, w; };

/// Per-sample steps of the ramped DriveStage fields. biasOff is not
/// ramped: it is tanh of the ramped bias.
struct DriveStep { float gain, trim, bias, w; };

/// DRIVE 0 trim, computed with the pre-redesign expression (a -12 dBFS
/// reference at unity gain) so DRIVE 0 stays bit-identical.
float driveTrim0() GDSP_NONBLOCKING { return 0.25f / (4.0f * std::tanh(1.0f * 0.25f / 4.0f)); }

/// The trim holds a full-scale (1.0) peak at the DRIVE-0 level: it
/// divides by the larger of the two biased half-wave excursions.
DriveStage driveStage(float d) GDSP_NONBLOCKING {
    const float trim0 = driveTrim0();
    if (d == 0.0f) { return {1.0f, trim0, 0.0f, 0.0f, 0.0f}; }
    const float gain = std::exp2(kDriveMaxLog2 * d);
    const float a = gain / kInputHeadroom;
    const float bias = kDriveBias * d;
    const float biasOff = std::tanh(bias);
    const float peak = std::fmax(std::tanh(a + bias) - biasOff, biasOff - std::tanh(bias - a));
    const float trim = trim0 * std::tanh(1.0f / kInputHeadroom) / peak;
    return {gain, trim, bias, biasOff, std::fmin(1.0f, 10.0f * d)};
}

/// Antiderivative of tanh, ln cosh(v), without the overflow of cosh. The
/// constant -ln 2 cancels in the ADAA difference and is left out.
double lnCosh(double v) GDSP_NONBLOCKING {
    const double a = std::fabs(v);
    return a + std::log1p(std::exp(-2.0 * a));
}

/// ADAA history of one side: the previous saturator argument u1 and the
/// cached F(u1 + bias), valid while `ok` and the bias equals `b1`.
struct AdaaHistory { float &u1; double &f1; float &b1; bool &ok; };

/// First-order antiderivative anti-aliasing of tanh(u + bias) between the
/// previous argument u1 and u (research 2.7): the mean of tanh over the
/// segment, evaluated in double because the F difference cancels. F(u1 +
/// bias) comes from the cache when the bias has not moved (the same double
/// the previous sample computed, so bit-identical to recomputing it); the
/// cache then holds F(u + bias) for the next sample. The midpoint fallback
/// computes no F and marks the cache stale.
float tanhAdaa(float u, const AdaaHistory &h, float bias) GDSP_NONBLOCKING {
    const double du = double(u) - double(h.u1);
    const double b = double(bias);
    if (std::fabs(du) < 1e-4) {
        h.ok = false;
        return float(std::tanh(0.5 * (double(u) + double(h.u1)) + b));
    }
    const double f1 = (h.ok && h.b1 == bias) ? h.f1 : lnCosh(double(h.u1) + b);
    const double f = lnCosh(double(u) + b);
    h.f1 = f; h.b1 = bias; h.ok = true;
    return float((f - f1) / du);
}

/// Biased saturator, then a one-pole DC blocker on side `lp` (state runs
/// always; at w 0 the subtraction leaves y unchanged bit for bit). `adaa`
/// false is the plain tanh path (DRIVE 0 at both block ends,
/// bit-identical); it still keeps u1 current and marks the F cache stale.
/// With `adaa`, ADAA is blended in with the blocker weight w over DRIVE
/// 0...0.1: a hard switch would step the treble, because first-order ADAA
/// is a 2-tap mean at 2x (quarter-sample delay, treble droop).
float applyDrive(float x, const DriveStage &s, float &lp, const AdaaHistory &h, bool adaa,
                 float dcCoef) GDSP_NONBLOCKING {
    const float u = s.gain * x / kInputHeadroom;
    float t;
    if (!adaa) {
        t = std::tanh(u + s.bias);
        h.ok = false;
    } else if (s.w >= 1.0f) {
        t = tanhAdaa(u, h, s.bias);
    } else {
        const float plain = std::tanh(u + s.bias);
        t = plain + s.w * (tanhAdaa(u, h, s.bias) - plain);
    }
    h.u1 = u;
    float y = kInputHeadroom * (t - s.biasOff) * s.trim;
    lp += dcCoef * (y - lp);
    // Decay to 0 instead of through denormals after silence.
    if (std::fabs(lp) < 1e-20f) { lp = 0.0f; }
    y -= s.w * lp;
    return y;
}

float select(int type, const SvfState::Out &o, float bpGain) GDSP_NONBLOCKING {
    switch (type) {
    case GDSP_FILTER_HP: return float(o.hp);
    case GDSP_FILTER_BP: return float(o.bp) * bpGain;
    case GDSP_FILTER_NOTCH: return float(o.lp + o.hp);
    default: return float(o.lp);
    }
}

/// One oversampled sample: drive, dither, SVF, type output (crossfaded).
float filterOne(FilterChannel &c, int s, float x, double g, double r, const DriveStage &ds, bool adaa,
                float dcCoef, float bpGain, float typeMix) GDSP_NONBLOCKING {
    const AdaaHistory h{c.adaaU1[s], c.adaaF1[s], c.adaaB1[s], c.adaaF1Ok[s]};
    const double v0 = double(applyDrive(x, ds, c.dcLp[s], h, adaa, dcCoef) + kDither * c.dither.bipolar());
    const SvfState::Out out = c.svf[s].tick(v0, g, r);
    const float cur = select(c.type, out, bpGain);
    if (typeMix >= 1.0f) { return cur; }
    const float prev = select(c.prevType, out, bpGain);
    return prev + (cur - prev) * typeMix;
}

uint64_t ditherSeed(int channel) { return 0x5EEDF117ull + uint64_t(channel); }
} // namespace

extern "C" GDSPFilterBank *gdsp_filter_create(int32_t sampleRate) {
    auto *b = new GDSPFilterBank();
    b->sampleRate = float(sampleRate > 0 ? sampleRate : 44100);
    for (int i = 0; i < GDSP_FILTER_CHANNELS; ++i) { b->ch[i].dither = Rng(ditherSeed(i)); }
    return b;
}

extern "C" void gdsp_filter_destroy(GDSPFilterBank *b) { delete b; }

extern "C" void gdsp_filter_reset(GDSPFilterBank *b, int32_t channel) {
    if (!b || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return; }
    FilterChannel &c = b->ch[channel];
    c = FilterChannel();
    c.dither = Rng(ditherSeed(channel));
}

extern "C" void gdsp_filter_prime(GDSPFilterBank *b, int32_t channel, const GDSPFilterParams *params) {
    if (!b || !params || channel < 0 || channel >= GDSP_FILTER_CHANNELS) { return; }
    gdsp_filter_reset(b, channel);
    FilterChannel &c = b->ch[channel];
    const Targets t = sanitize(*params, b->sampleRate);
    c.logHz = t.logHz; c.r = t.r; c.drive = t.drive;
    c.type = c.prevType = t.type;
    c.typeFade = 0;
    c.primed = true;
    c.on = t.on;
    c.onGain = t.on ? 1.0f : 0.0f;
}

extern "C" void gdsp_filter_process(GDSPFilterBank *b, int32_t channel, float *left, float *right,
                                    int32_t frames, const GDSPFilterParams *params) GDSP_NONBLOCKING {
    if (!b || !params || !left || !right || frames <= 0 || channel < 0 || channel >= GDSP_FILTER_CHANNELS) {
        return;
    }
    FilterChannel &c = b->ch[channel];
    const float sr = b->sampleRate;
    const Targets t = sanitize(*params, sr);

    // Off and fully faded: audio untouched. Turning on from there starts
    // from cleared state.
    if (t.on && !c.on && c.onGain <= 0.0f) { c.resetDsp(); c.primed = false; }
    c.on = t.on;
    if (!c.on && c.onGain <= 0.0f) { return; }

    if (!c.primed || b->rampsDisabled) {
        c.logHz = t.logHz; c.r = t.r; c.drive = t.drive;
    }
    if (!c.primed) { c.type = c.prevType = t.type; c.typeFade = 0; c.primed = true; }
    if (t.type != c.type) { c.prevType = c.type; c.type = t.type; c.typeFade = kFade; }

    const float inv = 1.0f / float(frames);
    const float dLog = (t.logHz - c.logHz) * inv;
    const float dR = (t.r - c.r) * inv;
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
    // DRIVE 0 at both ends bypasses ADAA: the plain tanh keeps DRIVE 0
    // bit-identical, and the ADAA history still updates every sample.
    // Above 0, ADAA fades in with w (applyDrive), so the switch is smooth.
    const bool adaa = !(c.drive == 0.0f && t.drive == 0.0f);
    const float dcCoef = 1.0f - float(std::exp(-2.0 * kPi * double(kDcHz) / (2.0 * double(sr))));
    const float fadeStep = 1.0f / float(kFade);
    const double piOverOs = kPi / (2.0 * double(sr));
    float *io[2] = {left, right};

    for (int i = 0; i < frames; ++i) {
        c.logHz += dLog; c.r += dR;
        ds.gain += dd.gain; ds.trim += dd.trim; ds.bias += dd.bias; ds.w += dd.w;
        if (biasRamps) { ds.biasOff = std::tanh(ds.bias); }
        const double g = std::tan(piOverOs * std::exp(double(c.logHz)));
        const double r = double(c.r);
        const float bpGain = 2.0f * std::fmax(c.r, kMinBpR);
        float typeMix = 1.0f;
        if (c.typeFade > 0) {
            typeMix = fadeShape(1.0f - float(c.typeFade) / float(kFade));
            --c.typeFade;
        }
        c.onGain = c.on ? std::fmin(1.0f, c.onGain + fadeStep) : std::fmax(0.0f, c.onGain - fadeStep);
        const float onMix = fadeShape(c.onGain);
        for (int s = 0; s < 2; ++s) {
            const float dry = io[s][i];
            float e = 0, o = 0;
            c.hb[s].up(dry, e, o);
            const float ye = filterOne(c, s, e, g, r, ds, adaa, dcCoef, bpGain, typeMix);
            const float yo = filterOne(c, s, o, g, r, ds, adaa, dcCoef, bpGain, typeMix);
            const float wet = c.hb[s].down(ye, yo);
            // A non-finite wet sample falls back to dry for that sample.
            io[s][i] = std::isfinite(wet) ? dry + (wet - dry) * onMix : dry;
        }
    }
    // Land exactly on the targets (no float drift across blocks).
    c.logHz = t.logHz; c.r = t.r; c.drive = t.drive;

    if (!c.svf[0].finite() || !c.svf[1].finite() || !std::isfinite(c.adaaU1[0]) || !std::isfinite(c.adaaU1[1])) {
        c.resetDsp();
    }
    if (!c.on && c.onGain <= 0.0f) { c.resetDsp(); c.primed = false; }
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
