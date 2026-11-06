#include "PitchSweepDrum.h"

namespace gdsp {

namespace {
int clickLength(int hitLength, float sr) GDSP_NONBLOCKING {
    int n = int(sr * 0.022f); return n < hitLength ? n : hitLength;
}
int membraneLength(int hitLength, float sr) GDSP_NONBLOCKING {
    int n = int(sr * 0.06f); return n < hitLength ? n : hitLength;
}
}

void PitchSweepVoice::prepare(const float *, const int32_t *, uint32_t seed, float sr, float *aux) {
    int hitLength = int(sr) / 2;
    aux[0] = pinkPeak(seed, 0, clickLength(hitLength, sr));
    aux[1] = pinkPeak(seed, 1, membraneLength(hitLength, sr));
}

void PitchSweepVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    phase = 0; subPhase = 0; clickPhase = 0;
    bodyEnv = DecayEnv{}; subEnv = DecayEnv{}; clickEnv = DecayEnv{};
    clickRng = streamRng(in.seed, 0); clickPink = Pink{}; clickPeak = in.aux[0];
    clickN = clickLength(hitLength, sr);
    clickBp.reset(); clickBp.setBandpass(3800, 6400, sr);
    hp.reset();

    // Membrane: frequency and mode fixed at trigger from the base body_freq
    // (plan ruling 2). Mirrors karplusStrong(frequency:sampleCount:...).
    wgN = membraneLength(hitLength, sr);
    memFreq = std::fmax(in.cont[PS_BODY_FREQ] * 1.7f, 10.0f);
    memRng = streamRng(in.seed, 1); memPink = Pink{}; memPeak = in.aux[1];
    additive = memFreq < 80;
    if (!additive) {
        ksDelay = int(sr / memFreq);
        int cap = int(sr / 80) + 2;
        cap = cap > kKSCap ? kKSCap : cap;
        ksDelay = ksDelay < 2 ? 2 : (ksDelay > cap ? cap : ksDelay);
        int maxRender = int(sr * 0.80f);
        ksMaxRender = wgN < maxRender ? wgN : maxRender;
        for (int k = 0; k < ksDelay; ++k) { line[k] = 0; }
        int burstLen = ksDelay < ksMaxRender ? ksDelay : ksMaxRender;
        burstLen = burstLen < 384 ? burstLen : 384;
        for (int k = 0; k < burstLen; ++k) {
            line[k % ksDelay] = memRng.bipolar() * std::exp(-float(k) / float(burstLen) * 3.0f);
        }
        ksRead = 0; ksPrev = 0;
        ksLp.reset(); ksLp.setLowpass(0.7f * sr * 0.45f, sr, 0.5f);
    }
}

float PitchSweepVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, PS_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    const float step = 1.0f / sr;
    const int fadeLen = int(sr * 0.05f) < hitLength ? int(sr * 0.05f) : hitLength;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[PS_BODY_DECAY], sr);
            subEnv.set(c[PS_BODY_DECAY] * 1.4f, sr);
            clickEnv.set(std::fmax(c[PS_CLICK_DECAY], 0.0001f), sr);
            hp.set(c[PS_HP_FREQ], sr);
        }
        // Scalar ramp and libm exp, as in the Swift loop (plan ruling B):
        // the float phase accumulators integrate any ulp difference in freq.
        float t = float(i) * step;

        // Body sweep: Swift builds freq[] with vDSP then accumulates in Float.
        float pitchTime = std::fmax(c[PS_PITCH_TIME], 0.0001f);
        float sweepAmp = c[PS_BODY_FREQ] * std::pow(2.0f, c[PS_PITCH_DROP]);
        float fq = std::exp(t * (-1.0f / pitchTime)) * sweepAmp + c[PS_BODY_FREQ];
        fq = fq < 10 ? 10 : (fq > 1200 ? 1200 : fq);
        phase += 2 * kSwiftPi * fq / sr;
        float body = (std::sin(phase) + 0.12f * std::sin(2 * phase + 0.3f)) * bodyEnv.next();
        subPhase += 2 * kSwiftPi * fq * 0.5f / sr;
        float sub = std::sin(subPhase) * c[PS_SUB_LEVEL] * subEnv.next();

        // Membrane (wgN samples), then x wgEnv x 0.16.
        float wg = 0;
        if (i < wgN) {
            if (additive) {
                float ph = 2 * kSwiftPi * memFreq * (float(i) / sr);   // additiveBass: Float(i) / sr
                float x = std::sin(ph) + std::sin(2 * ph) * 0.35f + std::sin(3 * ph) * 0.18f
                          + std::sin(4 * ph) * 0.08f;
                x *= 0.88f;
                x += (memPink.next(memRng.bipolar()) / memPeak) * 0.04f;
                wg = x;
            } else if (i < ksMaxRender) {
                float current = line[ksRead];
                float averaged = 0.7f * current + (1 - 0.7f) * ksPrev;
                ksPrev = averaged;
                float fed = ksLp.process(averaged) * 0.88f;
                wg = current;
                line[ksRead] = fed;
                ksRead = (ksRead + 1) % ksDelay;
            }
            wg = wg * expEnvAt(i, 0.035f, sr) * 0.16f;
        }

        // Click (clickN samples): tone x exp, + pink x 0.35, band-pass, x level.
        float click = 0;
        if (i < clickN) {
            float x = float(std::sin(clickPhase)) * clickEnv.next();
            clickPhase += 2.0 * double(kSwiftPi) * double(c[PS_CLICK_TONE]) / double(sr);
            float pk = clickPink.next(clickRng.bipolar()) / clickPeak;
            x = pk * 0.35f + x;
            click = clickBp.process(x) * c[PS_CLICK_LEVEL];
        }

        float sig = body + sub;
        sig = sig + wg;
        sig = sig + click;

        float tf = c[PS_TONE_FOLD];
        if (tf > 0.01f) {
            float folded = waveFold(sig, 1 + tf * 2.5f);
            sig = folded * tf + sig * (1 - tf);
        }
        float asym = c[PS_ASYM];
        if (asym > 0.01f) { sig = sig >= 0 ? sig * (1 + asym * 1.5f) : sig * (1 - asym * 0.6f); }

        sig = hp.process(sig);
        int fadeStart = hitLength - fadeLen;
        if (i >= fadeStart) {
            float u = float(i - fadeStart) / float(fadeLen);
            sig *= 0.5f + 0.5f * std::cos(kSwiftPi * u);
        }

        float y = preSat ? sig : saturateAsym(sig * gain, c[PS_DRIVE], 0.0f);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
