#include "Vosim.h"

namespace gdsp {

void VosimVoice::latchPeriod(const float *c) GDSP_NONBLOCKING {
    // Swift: pitchPeriod = Int(sr / max(pitch, 20)); the voice keeps >= 1.
    int p = int(sr / std::fmax(c[VO_TUNE], 20.0f));
    period = p < 1 ? 1 : p;
    int np = int(c[VO_PULSES]);
    pulses = np < 1 ? 1 : (np > 16 ? 16 : np);
    int perPulse = period / pulses;
    if (perPulse < 1) { perPulse = 1; }
    for (int k = 0; k < 2; ++k) {
        float formant = k == 0 ? c[VO_FORMANT1] : c[VO_FORMANT2];
        int base = int(sr / formant);
        if (base < 1) { base = 1; }
        ps[k] = base < perPulse ? base : perPulse;
    }
    formant1 = c[VO_FORMANT1];
    int f1Samples = int(sr / formant1);
    int bps = f1Samples < perPulse ? f1Samples : perPulse;
    burstLen = bps * pulses;
}

void VosimVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0; q = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    noise[0] = streamRng(in.seed, 0);
    noise[1] = streamRng(in.seed, 1);
    bodyEnv = DecayEnv{};
    bodyEnv.set(in.cont[VO_BODY_DECAY], sr);
    hp.reset(); lastHp = -1;
}

float VosimVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, VO_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[VO_BODY_DECAY], sr);
            if (c[VO_HP] != lastHp) { hp.set(c[VO_HP], sr); lastHp = c[VO_HP]; }
        }
        if (q == 0) { latchPeriod(c); }
        float env = bodyEnv.next();
        float bright = c[VO_BRIGHTNESS];
        float sharp = bright > 0.01f ? (1.0f + bright * 3.0f) : 0.0f;
        float noiseMix = c[VO_NOISE];
        float sig = 0;
        for (int k = 0; k < 2; ++k) {
            float level = k == 0 ? 1.0f : c[VO_F2_LEVEL];
            if (level < 0.001f) { continue; }
            int p = q / ps[k];
            // The `(p + 1) * ps[k] > period` half is unreachable while
            // perPulse = period / pulses >= 1 (ps[k] <= perPulse, so
            // pulses * ps[k] <= period), which holds for every note of
            // the note table (period >= 89 samples at 44.1 kHz, at most
            // 16 pulses). Only a pitch above sr / pulses (period < pulses,
            // perPulse clamped to 1, e.g. a sanitised hostile note) reaches
            // it. Kept to mirror the Swift reference.
            if (p >= pulses || (p + 1) * ps[k] > period) { continue; }
            int s = q - p * ps[k];
            float pulseAmp = std::pow(c[VO_PULSE_DECAY], float(p) * 2.0f) * level;
            float v = std::sin((kSwiftPi / float(ps[k])) * float(s));
            float pb = v * v;
            if (bright > 0.01f) { pb = std::pow(pb, sharp); }
            pb = (pb * pulseAmp) * env;
            if (noiseMix > 0.001f) {
                float nb = (noise[k].bipolar() * (noiseMix * pulseAmp)) * env;
                pb = pb + nb;
            }
            sig = sig + pb;
        }
        float density = c[VO_DENSITY];
        if (density < 0.99f && q >= burstLen) {
            float t = float(q - burstLen) / sr;
            float g = std::sin(((2 * kSwiftPi) * formant1) * t);
            g = (g * ((1 - density) * 0.3f)) * env;
            sig = sig + g;
        }
        if (++q >= period) { q = 0; }

        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[VO_DRIVE]) * 0.5f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
