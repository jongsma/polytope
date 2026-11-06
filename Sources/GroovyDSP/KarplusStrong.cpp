#include "KarplusStrong.h"
#include <cstring>

namespace gdsp {

namespace {
constexpr int kMask = KarplusVoice::kLineCap - 1;
// Additive partial base levels, k = 1...4.
constexpr float kPartialLevel[4] = {1.0f, 0.35f, 0.18f, 0.08f};
}

float KarplusVoice::targetLength(float sr, float pitch) GDSP_NONBLOCKING {
    float len = sr / std::fmax(pitch, 10.0f);
    return std::fmax(2.0f, std::fmin(len, float(kLineCap - 4)));
}

float KarplusVoice::bentPitch(float note, float bend, float bendTime, float t) GDSP_NONBLOCKING {
    float p = note * std::pow(2.0f, (bend / 12.0f) * std::exp(-t / std::fmax(bendTime, 0.0001f)));
    return std::fmin(std::fmax(p, 20.0f), 4000.0f);
}

void KarplusVoice::prepare(const float *, const int32_t *, uint32_t seed, float sr, float *aux) {
    // Additive bass: Swift normalises pinkNoise over the whole tonal hit.
    aux[0] = pinkPeak(seed, 0, int32_t(sr));
}

void KarplusVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; time = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    rng = streamRng(in.seed, 0); pink = Pink{}; pinkPeakV = in.aux[0];
    addPhase = 0; harmPhase = 0; subPhase = 0;
    bodyEnv = DecayEnv{}; harmEnv = DecayEnv{}; subEnv = DecayEnv{};
    loopLp.reset(); lp.reset(); hp.reset(); hp.set(22.0f, sr);
    lastBright = -1; lastLp = -1;
    lastLd = NAN; tanhBias = 0; lastBend = NAN; bendSemis = 0;
    ksPrev = 0; tailStart = 0;
    std::memset(line, 0, sizeof(line));
    subOctave = clampDisc(in.disc[0], 0, 1);

    // in.noteHz is the tuned trigger pitch (ruling R2).
    float note = std::fmax(in.noteHz, 20.0f);
    additive = note < 80;
    length = 0;
    if (additive) { return; }

    length = targetLength(sr, bentPitch(note, in.cont[KS_BEND], in.cont[KS_BEND_TIME], 0.0f));
    int delay = int(length);
    int mr = int(sr * 0.80f);
    maxRender = hitLength < mr ? hitLength : mr;
    int burstLen = delay < maxRender ? delay : maxRender;
    burstLen = burstLen < 384 ? burstLen : 384;
    // The burst is read at step k, so it is stored as if written at time
    // k - delay (the Waveguide prefill, B1).
    for (int k = 0; k < burstLen; ++k) {
        line[(k - delay) & kMask] = rng.bipolar() * std::exp(-float(k) / float(burstLen) * 3.0f);
    }
}

float KarplusVoice::render(const float *live, bool /*fractional*/, float *out, int frames,
                           bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, KS_SLOT_COUNT, frames);
    const float *c = sm.cur;
    const float step = 1.0f / sr;
    const float subMul = subOctave == 0 ? 0.5f : 1.0f;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++time) {
        sm.tick();
        if (time >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[KS_BODY_DECAY], sr);
            harmEnv.set(c[KS_BODY_DECAY] * 0.65f, sr);
            subEnv.set(c[KS_SUB_DECAY], sr);
            if (c[KS_BRIGHTNESS] != lastBright) {
                loopLp.setLowpass(c[KS_BRIGHTNESS] * sr * 0.45f, sr, 0.5f);
                lastBright = c[KS_BRIGHTNESS];
            }
            if (c[KS_LP_CUTOFF] != lastLp) { lp.setLowpass(c[KS_LP_CUTOFF], sr); lastLp = c[KS_LP_CUTOFF]; }
        }

        // p(t) from the live (smoothed) note, bend and bend time.
        float note = std::fmax(c[KS_TUNE], 20.0f);
        float t = float(time) * step;
        // bentPitch, with bend / 12 cached; at bend 0 the factor is
        // pow(2, 0) == 1 exactly, so exp / pow are skipped (A3).
        float p;
        const float bend = c[KS_BEND];
        if (bend == 0) {
            p = std::fmin(std::fmax(note, 20.0f), 4000.0f);
        } else {
            if (!(bend == lastBend)) { bendSemis = bend / 12.0f; lastBend = bend; }
            p = note * std::pow(2.0f, bendSemis * std::exp(-t / std::fmax(c[KS_BEND_TIME], 0.0001f)));
            p = std::fmin(std::fmax(p, 20.0f), 4000.0f);
        }
        float ld = c[KS_LOOP_DRIVE];
        if (ld > 0 && !(ld == lastLd)) { tanhBias = std::tanh(0.25f * ld); lastLd = ld; }

        float ks;
        if (additive) {
            float ph = float(addPhase);
            float ring = c[KS_RING];
            float b = c[KS_BRIGHTNESS];
            float x = 0;
            for (int k = 1; k <= 4; ++k) {
                float kf = float(k);
                x += std::sin(kf * ph) * kPartialLevel[k - 1] * std::pow(b, kf - 1.0f)
                     * std::exp(-(t * 6.91f) / (ring / std::sqrt(kf)));
            }
            if (ld > 0) {
                float bias = 0.25f * ld;
                x = std::tanh((x + bias) * (1 + 4 * ld)) - tanhBias;
            }
            addPhase += 2.0 * double(kSwiftPi) * double(p) / double(sr);
            ks = x + (pink.next(rng.bipolar()) / pinkPeakV) * 0.04f;
        } else if (time < maxRender) {
            float target = targetLength(sr, p);
            float d = target - length;
            length += d > 0.5f ? 0.5f : (d < -0.5f ? -0.5f : d);
            float tr = float(time) - length;
            int i0 = int(std::floor(tr));
            float frac = tr - float(i0);
            float s0 = line[i0 & kMask];
            float s1 = line[(i0 + 1) & kMask];
            float current = s0 + (s1 - s0) * frac;
            float b = c[KS_BRIGHTNESS];
            float averaged = b * current + (1 - b) * ksPrev;
            ksPrev = averaged;
            // Ring: 60 dB after `ring` seconds at the current pitch (R7).
            float g = std::pow(10.0f, -3.0f / (c[KS_RING] * p));
            float fed = loopLp.process(averaged) * g;
            if (ld > 0) {
                // Slope-bounded in-loop drive: peak slope 1 (at
                // fed = -bias / gd), 0 maps to 0 (no DC), slope at 0 is
                // sech^2(bias). The drive never adds loop gain, so Ring sets
                // the decay at any drive. The old tanh((fed + bias) * gd) -
                // tanh(bias) had slope ~gd and self-sustained the string.
                float gd = 1 + 4 * ld;
                float bias = 0.25f * ld;
                fed = (std::tanh(fed * gd + bias) - tanhBias) / gd;
            }
            line[time & kMask] = fed;
            ks = current;
            if (time == maxRender - 1) { tailStart = current; }
        } else {
            int k = time - maxRender;
            int tailLen = hitLength - maxRender;
            ks = tailStart * std::exp(-float(k) / float(tailLen) * 5.0f);
        }
        ks = ks * bodyEnv.next();

        harmPhase += 2 * kSwiftPi * p / sr;
        float harm = std::sin(2 * harmPhase) * 0.5f + std::sin(3 * harmPhase) * 0.25f;
        harm = (harm * harmEnv.next()) * c[KS_HARMONICS];
        subPhase += 2 * kSwiftPi * p * subMul / sr;
        float sub = (std::sin(subPhase) * subEnv.next()) * c[KS_SUB_LEVEL];

        float sig = ks + harm;
        sig = sig + sub;
        sig = lp.process(sig);
        sig = hp.process(sig);
        float y = preSat ? sig : saturateAsym(sig * gain, c[KS_DRIVE], c[KS_ASYM]);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
