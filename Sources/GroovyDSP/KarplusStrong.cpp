#include "KarplusStrong.h"
#include <cstring>

namespace gdsp {

namespace { constexpr int kMask = KarplusVoice::kLineCap - 1; }

float KarplusVoice::targetLength(float sr, float pitch, bool integer) GDSP_NONBLOCKING {
    float len = sr / std::fmax(pitch, 10.0f);
    if (integer) { len = float(int(len)); }
    return std::fmax(2.0f, std::fmin(len, float(kLineCap - 4)));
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
    ksPrev = 0; tailStart = 0;
    std::memset(line, 0, sizeof(line));

    // Swift: noteHz = max(note_hz, 20); karplusStrong: freq = max(frequency, 10).
    float freq = std::fmax(std::fmax(in.noteHz, 20.0f), 10.0f);
    additive = freq < 80;
    length = 0;
    if (additive) { return; }

    length = targetLength(sr, freq, true);
    int delay = int(length);
    int mr = int(sr * 0.80f);
    maxRender = hitLength < mr ? hitLength : mr;
    int burstLen = delay < maxRender ? delay : maxRender;
    burstLen = burstLen < 384 ? burstLen : 384;
    // Swift's delayLine[k] is read at step k, so it is stored as if written
    // at time k - delay (the Waveguide prefill, B1).
    for (int k = 0; k < burstLen; ++k) {
        line[(k - delay) & kMask] = rng.bipolar() * std::exp(-float(k) / float(burstLen) * 3.0f);
    }
}

float KarplusVoice::render(const float *live, bool fractional, float *out, int frames,
                           bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, KS_SLOT_COUNT, frames);
    const float *c = sm.cur;
    const float target = additive ? 0.0f : targetLength(sr, live[KS_NOTE], !fractional);
    const float step = 1.0f / sr;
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

        // Pitch bend curve (ruling 5): the Swift scalar expression, live.
        float noteHz = std::fmax(c[KS_NOTE], 20.0f);
        float bendTime = std::fmax(c[KS_BEND_TIME], 0.0001f);
        float bendBase = noteHz * std::pow(2.0f, c[KS_BEND] / 12.0f);
        float t = float(time) * step;
        float fq = std::exp(t * (-1.0f / bendTime)) * bendBase + noteHz;
        fq = std::fmin(std::fmax(fq, 20.0f), 800.0f);

        // String body (Swift karplusStrong / additiveBass).
        float ks;
        if (additive) {
            float ph = float(addPhase);
            float x = std::sin(ph) + std::sin(2 * ph) * 0.35f + std::sin(3 * ph) * 0.18f
                      + std::sin(4 * ph) * 0.08f;
            addPhase += 2.0 * double(kSwiftPi) * double(noteHz) / double(sr);
            x = x * c[KS_FEEDBACK];
            ks = x + (pink.next(rng.bipolar()) / pinkPeakV) * 0.04f;
        } else if (time < maxRender) {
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
            float fed = loopLp.process(averaged) * c[KS_FEEDBACK];
            float ld = c[KS_LOOP_DRIVE];
            if (ld > 0) {
                float bias = 0.25f * ld;
                fed = std::tanh((fed + bias) * (1 + 4 * ld)) - std::tanh(bias);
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

        harmPhase += 2 * kSwiftPi * fq / sr;
        float harm = std::sin(2 * harmPhase) * 0.5f + std::sin(3 * harmPhase) * 0.25f;
        harm = (harm * harmEnv.next()) * c[KS_HARMONICS];
        subPhase += 2 * kSwiftPi * fq * 0.5f / sr;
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
