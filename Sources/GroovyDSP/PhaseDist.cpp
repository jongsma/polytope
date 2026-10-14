#include "PhaseDist.h"

namespace gdsp {

float PhaseDistVoice::distortPhase(float p, int waveform, float d, float resFreq) GDSP_NONBLOCKING {
    switch (waveform) {
    case 0:   // Sawtooth
        return p < 0.5f ? p * (1 + d) : (1 + d) * 0.5f + (p - 0.5f) * (1 - d);
    case 1: { // Square
        float curved = p + (d * 0.5f) * std::sin((2 * kSwiftPi) * p);
        return curved - float(int(curved));
    }
    case 2: { // Pulse
        float stretched = p * (1 + d * 7);
        return stretched - float(int(stretched));
    }
    case 3:   // Double sine
        return p + (d * 0.5f) * std::sin((4 * kSwiftPi) * p);
    case 4: { // Saw-pulse
        if (p < 0.5f) { return p * (1 + d * 2); }
        float sp = (p - 0.5f) * (1 + d * 5);
        return (0.5f + sp) - float(int(sp));
    }
    case 5: { // Resonance 1
        float window = std::sin(kSwiftPi * p);
        return ((p * resFreq) * (1 + d * 3)) * window;
    }
    case 6: { // Resonance 2 (powf, not the double pow)
        float window = std::pow(std::sin(kSwiftPi * p), 2.0f);
        return ((p * resFreq) * (1 + d * 4)) * window;
    }
    case 7: { // Resonance 3
        float window = std::pow(std::sin(kSwiftPi * p), 4.0f);
        return ((p * resFreq) * (1 + d * 6)) * window;
    }
    case 8: { // Fractal
        float fp = p * (1 + d * 3);
        int folds = int(d * 4) + 1;
        for (int k = 0; k < folds; ++k) { fp = std::fabs(fp * 2 - 1); }
        return fp;
    }
    case 9: { // Staircase
        float steps = std::fmax(2.0f, float(3 + int(d * 30)));
        return std::floor(p * steps) / steps;
    }
    default: return p;
    }
}

void PhaseDistVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    wave1 = clampDisc(in.disc[0], 0, 9);
    wave2 = clampDisc(in.disc[1], 0, 9);
    int a = int(sr * 0.003f);
    attackSamples = a < hitLength ? a : hitLength;
    phase1 = 0; phase2 = 0;
    bodyEnv.trigger(in.cont[PD_BODY_DECAY], sr);
    distEnv.trigger(in.cont[PD_DIST_DECAY], sr);
    lp.reset(); hp.reset(); lastLp = -1; lastHp = -1;
}

float PhaseDistVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, PD_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(i, c[PD_BODY_DECAY], sr);
            distEnv.set(i, c[PD_DIST_DECAY], sr);
            float lc = 200 + (c[PD_BRIGHTNESS] * sr) * 0.4f;
            if (lc != lastLp) { lp.setLowpass(lc, sr); lastLp = lc; }
            if (c[PD_HP] != lastHp) { hp.set(c[PD_HP], sr); lastHp = c[PD_HP]; }
        }
        float att = i < attackSamples ? float(i) / float(attackSamples) : 1.0f;
        float de = distEnv.next(i);
        float d1 = c[PD_DIST1] * de;
        float d2 = c[PD_DIST2] * de;

        float out1 = std::cos((2 * kSwiftPi) * distortPhase(phase1, wave1, d1, c[PD_RES_FREQ]));
        float out2 = std::cos((2 * kSwiftPi) * distortPhase(phase2, wave2, d2, c[PD_RES_FREQ]));
        float ring = c[PD_RING];
        float clean = out1 + out2 * c[PD_LINE2_LEVEL];
        float ringProduct = out1 * out2;
        float crossMod = std::tanh(out1 * (1 + (out2 * ring) * 3));
        float dirty = std::tanh(ringProduct * 2 + crossMod * 0.5f);
        float sig = ((clean * (1 - ring) + dirty * ring) * bodyEnv.next(i)) * att;

        float pitch = c[PD_PITCH];
        phase1 += pitch / sr;
        phase1 -= float(int(phase1));
        phase2 += (pitch * (1 + c[PD_DETUNE])) / sr;
        phase2 -= float(int(phase2));

        sig = lp.process(sig);
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[PD_DRIVE]) * 0.5f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
