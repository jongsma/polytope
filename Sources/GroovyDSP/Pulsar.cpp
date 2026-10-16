#include "Pulsar.h"

namespace gdsp {

void PulsarVoice::latchPeriod(const float *c) GDSP_NONBLOCKING {
    // Swift: pitchPeriod = max(2, Int(sr / max(pitch, 20))), t at the period start.
    float pitch = c[PU_TUNE];
    int p = int(sr / std::fmax(pitch, 20.0f));
    period = p < 2 ? 2 : p;
    float t = float(i) / sr;
    float masking = c[PU_MASKING];
    float maskMod = masking > 0.001f
        ? (1 - (masking * 0.5f) * (1 + std::sin(((2 * kSwiftPi) * c[PU_MASK_RATE]) * t)))
        : 1.0f;
    float duty = std::fmax(0.02f, std::fmin(1.0f, c[PU_DUTY] * maskMod));
    int pl = int((float(period) * duty) * c[PU_WIDTH]);
    if (pl < 1) { pl = 1; }
    int left = hitLength - i;
    len = pl < period ? pl : period;
    if (left < len) { len = left; }
    lenF = float(len);
    float mix = c[PU_FORMANT_MIX];
    float oscFreq = pitch * (1 - mix) + c[PU_FORMANT] * mix;
    oscStep = ((2 * kSwiftPi) * oscFreq) / sr;
}

void PulsarVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0; q = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    shape = clampDisc(in.disc[0], 0, 3);
    noise = streamRng(in.seed, 0);
    bodyEnv = DecayEnv{};
    bodyEnv.set(in.cont[PU_BODY_DECAY], sr);
    lp.reset(); hp.reset(); lastLp = -1; lastHp = -1;
}

float PulsarVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, PU_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[PU_BODY_DECAY], sr);
            float lc = 500 + (c[PU_BRIGHTNESS] * sr) * 0.4f;
            if (lc != lastLp) { lp.setLowpass(lc, sr); lastLp = lc; }
            if (c[PU_HP] != lastHp) { hp.set(c[PU_HP], sr); lastHp = c[PU_HP]; }
        }
        if (q == 0) { latchPeriod(c); }
        float env = bodyEnv.next();
        float sig = 0;
        if (q < len) {
            float w;
            switch (shape) {
            case 1: {   // Gaussian
                float ph = float(q) / lenF;
                float x = (ph - 0.5f) * 2;
                w = std::exp(((-x) * x) * 4);
                break;
            }
            case 2: {   // Triangle
                float ph = float(q) / lenF;
                w = ph < 0.5f ? ph * 2 : (1 - ph) * 2;
                break;
            }
            case 3: w = 1.0f; break;   // Square
            default: w = std::sin(float(q) * (kSwiftPi / lenF)); break;   // Hann (sine)
            }
            float m = std::sin(float(q) * oscStep) * w;
            float noiseMix = c[PU_NOISE];
            if (noiseMix > 0.001f) { m += (noise.bipolar() * noiseMix) * w; }
            sig = m * env;
        }
        if (++q >= period) { q = 0; }

        sig = lp.process(sig);
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[PU_DRIVE]) * 0.5f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
