#include "Delay.h"
#include "TrackFX.h"
#include "PortableMath.h"

using namespace gdsp;
using namespace gdsp::delay;

// WaveguideDelay (DSP/WaveguideDelay.swift), line for line: four lines
// coupled in pairs by lossless orthogonal junctions, each pair's lengths
// retuned by `pairRoot` so its lowest mode lands on FREQ x the preset
// ratio, the read-offset glides, per-line RT60 gains from the block-start
// slews, the HF damper, the normalised drive, the DC block and the MIX
// ramp. Bit-identical to the Swift original as ported (-ffp-contract=off,
// on Darwin libm then); the `delay` fixtures pin it. Since the portable libm
// follow-up (Task 5) the bisection's tan, the LOSS law's pow and the
// per-block exps are the portable ones (PortableMath.h).

namespace gdsp::delay {

namespace {

/// WaveguideDelay.presetRatios, the same double literals.
constexpr double kPresetRatios[4][4] = {
    {1.0, 1.003, 0.997, 1.006},
    {1.0, 1.5, 2.0, 3.0},
    {1.0, 1.4142135623730951, 1.7320508075688772, 2.23606797749979},
    {1.0, 1.003, 1.5, 2.001},
};

/// Swift's Double.pi.
constexpr double kSwiftPiD = 3.141592653589793;

} // namespace

/// WaveguideDelay.pairRoot: 50 bisections in double.
double waveguidePairRoot(double impedance, double ratioA, double ratioB) GDSP_NONBLOCKING {
    if (std::fabs(ratioB / ratioA - 1) < 1e-9) { return 0.5; }
    const double q = ratioA / ratioB;
    const double lo = swiftMin(0.5, 0.5 / q);
    const double hi = swiftMin(swiftMax(0.5, 0.5 / q), 1.0);
    double a = lo + 1e-12;
    double b = hi - 1e-12;
    for (int i = 0; i < 50; ++i) {
        const double m = (a + b) * 0.5;
        const double f = impedance * portableTanD(kSwiftPiD * m) + portableTanD(kSwiftPiD * m * q);
        if (f < 0) { a = m; } else { b = m; }
    }
    return (a + b) * 0.5;
}

struct WaveguideUnit {
    int32_t sampleRate = 44100;
    float sampleRateF = 44100;
    int64_t maxLength = 2205;
    CircBuf lines[4];
    float readOffsets[4] = {0, 0, 0, 0};
    float lineGains[4] = {1, 1, 1, 1};
    double lastDecaySeconds = 0;
    float hfState[4] = {0, 0, 0, 0};
    float dcPrevIn0 = 0, dcPrevIn1 = 0, dcPrevOut0 = 0, dcPrevOut1 = 0;
    int64_t cachedPreset = -1;
    double cachedFreq = -1;
    float cachedImpedance = -1;
    double pairScale0 = 1, pairScale1 = 1;

    double freqParam = 440.0;
    int64_t preset = 1;
    double lossRaw = 0.93;
    float impedance = 2.0f, drive = 1.0f, mix = 0.5f;

    Offsets off;
    Ramp mixRamp;
    Slew slew[4];
    bool debugGliding = false;
};

WaveguideUnit *waveguideCreate(int32_t sampleRate) {
    auto *u = new WaveguideUnit();
    u->sampleRate = sampleRate;
    u->sampleRateF = float(sampleRate);
    u->maxLength = sampleRate / 20;
    const int64_t cap = int64_t(sampleRate) / 20 + 2;
    for (auto &line : u->lines) { line.init(cap > 4 ? cap : 4); }
    return u;
}

void waveguideDestroy(WaveguideUnit *u) {
    for (auto &line : u->lines) { line.destroy(); }
    delete u;
}

/// WaveguideDelay.updateParams: the clamps, the preset through Int()
/// (saturating here where Swift traps on a NaN or huge preset).
void waveguideUpdate(WaveguideUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING {
    u->freqParam = swiftMax(20.0, swiftMin(double(u->sampleRateF) / 4.0, p.freq));
    const int64_t pr = swiftInt(p.preset);
    u->preset = pr < 0 ? 0 : (pr > 3 ? 3 : pr);
    u->lossRaw = swiftMax(0.8, swiftMin(0.9999, p.loss));
    u->impedance = float(swiftMax(1.0, p.impedance));
    u->drive = float(swiftMax(0.1, p.drive));
    u->mix = float(swiftMax(0.0, swiftMin(1.0, p.mix)));
}

void waveguideModulate(WaveguideUnit *u, const double *row) GDSP_NONBLOCKING {
    u->off.mix = offset(row, GDSP_MODTARGET_DL_MIX);
    u->off.drive = offset(row, GDSP_MODTARGET_DL_DRIVE);
    u->off.impedance = offset(row, GDSP_MODTARGET_DL_IMPEDANCE);
    u->off.loss = offset(row, GDSP_MODTARGET_DL_LOSS);
    u->off.freq = offset(row, GDSP_MODTARGET_DL_FREQ);
}

void waveguideProcess(WaveguideUnit *up, float *left, float *right, int32_t frameCount) GDSP_NONBLOCKING {
    WaveguideUnit &u = *up;
    constexpr int32_t T = GDSP_DELAY_WAVEGUIDE;
    const Offsets &o = u.off;
    const double freq = fx::modulatedTyped(GDSP_MODTARGET_DL_FREQ, T, 0, u.freqParam, o.freq);
    const int64_t preset = u.preset;
    const double lossRaw = fx::modulatedTyped(GDSP_MODTARGET_DL_LOSS, T, 0, u.lossRaw, o.loss);
    const float impedance =
        float(fx::modulatedTyped(GDSP_MODTARGET_DL_IMPEDANCE, T, 0, double(u.impedance), o.impedance));
    const float drive = float(fx::modulatedTyped(GDSP_MODTARGET_DL_DRIVE, T, 0, double(u.drive), o.drive));
    const float mix = float(fx::modulatedTyped(GDSP_MODTARGET_DL_MIX, T, 0, double(u.mix), o.mix));
    const bool mixRamping = u.mixRamp.beginBlock(mix, o.mix != 0, frameCount);
    const double sr = double(u.sampleRate);

    const double position = (lossRaw - 0.8) / 0.1999;
    const double decay = 0.1 * portablePowD(100.0, position);
    u.lastDecaySeconds = decay;

    const float hfCoeff = 1 - portableExpWide(-2 * kSwiftPi * 12000 / u.sampleRateF);
    const float damperDelay = (1 - hfCoeff) / hfCoeff;

    // Read the changed flags before anything overwrites the caches.
    const bool presetChanged = preset != u.cachedPreset;
    const bool impedanceChanged = impedance != u.cachedImpedance;
    if (presetChanged || freq != u.cachedFreq || impedanceChanged) {
        // A knob turn (FREQ, IMPED or preset, modulated or not) glides the
        // reads; only a fresh start (first block, reset) snaps them.
        const bool fresh = u.cachedPreset == -1;
        u.cachedPreset = preset;
        u.cachedFreq = freq;
        u.cachedImpedance = impedance;
        const double *ratios = kPresetRatios[preset];
        if (presetChanged || impedanceChanged) {
            const double z = double(impedance);
            u.pairScale0 = waveguidePairRoot(z, ratios[0], ratios[3]);
            u.pairScale1 = waveguidePairRoot(z, ratios[1], ratios[2]);
        }
        for (int i = 0; i < 4; ++i) {
            const double k = (i == 0 || i == 3) ? u.pairScale0 : u.pairScale1;
            const float period = float(sr * k / (freq * ratios[i]));
            u.readOffsets[i] = swiftMax(2.0f, swiftMin(float(u.maxLength), period - damperDelay));
        }
        if (fresh) {
            for (int i = 0; i < 4; ++i) { u.slew[i].reset(u.readOffsets[i]); }
        }
    }
    const float t0 = u.readOffsets[0], t1 = u.readOffsets[1], t2 = u.readOffsets[2], t3 = u.readOffsets[3];
    const bool glide = o.freq != 0 || o.impedance != 0 || !u.slew[0].isSettled(t0) || !u.slew[1].isSettled(t1)
        || !u.slew[2].isSettled(t2) || !u.slew[3].isSettled(t3);
    if (!glide) {
        u.slew[0].reset(t0); u.slew[1].reset(t1);
        u.slew[2].reset(t2); u.slew[3].reset(t3);
    }
    u.debugGliding = glide;

    for (int i = 0; i < 4; ++i) {
        const float trip = u.slew[i].current / u.sampleRateF;
        u.lineGains[i] = portableExpWide(-6.908f * trip / float(decay));
    }

    const float r = (impedance - 1.0f) / (impedance + 1.0f);
    const float c = r;
    const float s = std::sqrt(swiftMax(0.0f, 1 - r * r));
    const float dcCoeff = 0.9995f;
    const float inputGain = 2.0f;
    const float driveNorm = 1.0f / drive;
    const float loopCeil = 4.0f;

    if (!std::isfinite(u.hfState[0]) || !std::isfinite(u.hfState[1]) || !std::isfinite(u.hfState[2])
        || !std::isfinite(u.hfState[3])) {
        for (auto &line : u.lines) { line.clear(); }
        for (float &h : u.hfState) { h = 0; }
        u.dcPrevIn0 = 0; u.dcPrevIn1 = 0;
        u.dcPrevOut0 = 0; u.dcPrevOut1 = 0;
    }

    const float g0 = u.lineGains[0], g1 = u.lineGains[1], g2 = u.lineGains[2], g3 = u.lineGains[3];
    for (int32_t i = 0; i < frameCount; ++i) {
        const float dryL = left[i];
        const float dryR = right[i];
        const float inputL = dryL * inputGain;
        const float inputR = dryR * inputGain;

        float out0, out1, out2, out3;
        if (glide) {
            out0 = u.lines[0].readLinear(u.slew[0].next(t0));
            out1 = u.lines[1].readLinear(u.slew[1].next(t1));
            out2 = u.lines[2].readLinear(u.slew[2].next(t2));
            out3 = u.lines[3].readLinear(u.slew[3].next(t3));
        } else {
            out0 = u.lines[0].readLinear(t0);
            out1 = u.lines[1].readLinear(t1);
            out2 = u.lines[2].readLinear(t2);
            out3 = u.lines[3].readLinear(t3);
        }

        const float scat0 = c * out0 + s * out3;
        const float scat3 = s * out0 - c * out3;
        const float scat1 = c * out1 + s * out2;
        const float scat2 = s * out1 - c * out2;

        const float feed0 = scat0 + inputL;
        const float feed1 = scat1 + inputL;
        const float feed2 = scat2 + inputR;
        const float feed3 = scat3 + inputR;

        u.hfState[0] += hfCoeff * (feed0 - u.hfState[0]);
        u.hfState[1] += hfCoeff * (feed1 - u.hfState[1]);
        u.hfState[2] += hfCoeff * (feed2 - u.hfState[2]);
        u.hfState[3] += hfCoeff * (feed3 - u.hfState[3]);
        float lp0 = u.hfState[0] * g0;
        float lp1 = u.hfState[1] * g1;
        float lp2 = u.hfState[2] * g2;
        float lp3 = u.hfState[3] * g3;

        lp0 = swiftMax(-loopCeil, swiftMin(loopCeil, lp0));
        lp1 = swiftMax(-loopCeil, swiftMin(loopCeil, lp1));
        lp2 = swiftMax(-loopCeil, swiftMin(loopCeil, lp2));
        lp3 = swiftMax(-loopCeil, swiftMin(loopCeil, lp3));

        u.lines[0].write(lp0);
        u.lines[1].write(lp1);
        u.lines[2].write(lp2);
        u.lines[3].write(lp3);

        const float wetL = (out0 + out1) * 0.5f;
        const float wetR = (out2 + out3) * 0.5f;
        const float drivenL = tanhApprox(wetL * drive) * driveNorm;
        const float drivenR = tanhApprox(wetR * drive) * driveNorm;

        const float rawOutL = drivenL - u.dcPrevIn0 + dcCoeff * u.dcPrevOut0;
        const float rawOutR = drivenR - u.dcPrevIn1 + dcCoeff * u.dcPrevOut1;
        u.dcPrevIn0 = drivenL; u.dcPrevIn1 = drivenR;
        u.dcPrevOut0 = rawOutL; u.dcPrevOut1 = rawOutR;

        const float clampedL = swiftMax(-2.0f, swiftMin(2.0f, rawOutL));
        const float clampedR = swiftMax(-2.0f, swiftMin(2.0f, rawOutR));

        const float mixNow = mixRamping ? u.mixRamp.next() : mix;
        left[i] = dryL * (1 - mixNow) + clampedL * mixNow;
        right[i] = dryR * (1 - mixNow) + clampedR * mixNow;
    }
    if (mixRamping) { u.mixRamp.land(); }
}

void waveguideMarkFresh(WaveguideUnit *u) GDSP_NONBLOCKING { u->cachedPreset = -1; }

void waveguideReset(WaveguideUnit *u) {
    for (auto &line : u->lines) { line.clear(); }
    for (float &h : u->hfState) { h = 0; }
    u->dcPrevIn0 = 0; u->dcPrevIn1 = 0;
    u->dcPrevOut0 = 0; u->dcPrevOut1 = 0;
    u->cachedPreset = -1;
    u->cachedFreq = -1;
    u->cachedImpedance = -1;
    u->off = Offsets();
    u->mixRamp.reset();
    for (int i = 0; i < 4; ++i) { u->slew[i].reset(u->readOffsets[i]); }
}

int64_t waveguideLongest(const WaveguideUnit *u, int32_t sampleRate) {
    return swiftInt(float(sampleRate) / float(u->freqParam));
}

void waveguideProbe(const WaveguideUnit *u, GDSPDelayProbe *out) {
    out->gliding = u->debugGliding ? 1 : 0;
    for (int i = 0; i < 4; ++i) {
        out->slew[i] = u->slew[i].current;
        out->lineGain[i] = u->lineGains[i];
    }
    out->decaySeconds = u->lastDecaySeconds;
}

} // namespace gdsp::delay

extern "C" double gdsp_delay_waveguide_pair_root(double impedance, double ratioA, double ratioB) GDSP_NONBLOCKING {
    return gdsp::delay::waveguidePairRoot(impedance, ratioA, ratioB);
}
