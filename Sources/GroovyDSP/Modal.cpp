#include "Modal.h"

namespace gdsp {

void ModalVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    int m = int(in.cont[MD_BODY_MODES]);
    nModes = m < 2 ? 2 : (m > kMaxModes ? kMaxModes : m);
    int sN = int(sr * 0.03f);
    strikeN = sN < hitLength ? sN : hitLength;
    // Structural part of body_decay (ruling 6): Swift's bodyEnvLength.
    float bd = std::fmax(in.cont[MD_BODY_DECAY], 0.0001f);
    int bN = int(sr * bd * 5);
    bodyN = bN < hitLength ? bN : hitLength;
    strikeDecay0 = in.cont[MD_STRIKE_DECAY];
    bodyDecay0 = in.cont[MD_BODY_DECAY];
    strikeFade = CutFade{}; bodyFade = CutFade{};
    for (int k = 0; k < kMaxModes; ++k) { modePhase[k] = 0; modeInc[k] = 0; modeEnv[k] = DecayEnv{}; }
    strikeEnv = DecayEnv{};
    strikeRng = streamRng(in.seed, 0);
    strikeBp.reset(); hp.reset();
    coefValid = false;
}

float ModalVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    if (!strikeFade.on && live[MD_STRIKE_DECAY] != strikeDecay0) { strikeFade.latch(i, strikeN); }
    if (!bodyFade.on && live[MD_BODY_DECAY] != bodyDecay0) { bodyFade.latch(i, bodyN); }
    sm.begin(live, MD_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            // Recompute only what changed: same inputs give the same
            // coefficients, so skipping is bit-exact (MetallicPartials).
            float bf = c[MD_TUNE], sp = c[MD_BODY_SPREAD], ih = c[MD_BODY_INHARM];
            if (!coefValid || bf != lastFreq || sp != lastSpread || ih != lastInharm) {
                for (int k = 0; k < nModes; ++k) {
                    float mF = float(k + 1);
                    float fq = bf * std::pow(mF, sp) + ih * mF * mF * bf;
                    float cl = std::fmin(fq, sr * 0.45f);
                    modeInc[k] = 2 * kSwiftPi * cl / sr;
                }
            }
            float bd = std::fmax(c[MD_BODY_DECAY], 0.0001f);
            if (!coefValid || bd != lastDecay) {
                for (int k = 0; k < nModes; ++k) {
                    modeEnv[k].set(bd / (1 + (float(k + 1) - 1) * 0.3f), sr);
                }
            }
            float sf = c[MD_STRIKE_FREQ];
            if (!coefValid || sf != lastStrikeFreq) { strikeBp.setBandpass(sf, sf * 0.8f, sr); }
            if (i < strikeN) {
                float sd = std::fmax(c[MD_STRIKE_DECAY], 0.0001f);
                if (!coefValid || sd != lastStrikeDecay) { strikeEnv.set(sd, sr); lastStrikeDecay = sd; }
            }
            float hz = c[MD_HP_FREQ];
            if (!coefValid || hz != lastHp) { hp.set(hz, sr); }
            coefValid = true;
            lastFreq = bf; lastSpread = sp; lastInharm = ih; lastDecay = bd;
            lastStrikeFreq = sf; lastHp = hz;
        }

        // Strike (ruling 7): the stage always runs; it is added only while
        // the live level is above Swift's 0.001 gate.
        float sig = 0;
        if (i < strikeN) {
            float s = strikeBp.process(strikeRng.bipolar());
            float lvl = c[MD_STRIKE_LEVEL];
            s = (s * strikeEnv.next()) * lvl;
            if (lvl > 0.001f) { sig = strikeFade.apply(s, i, strikeN); }
        }
        // Modes, summed in mode order onto the strike, as Swift does.
        if (i < bodyN) {
            for (int k = 0; k < nModes; ++k) {
                float s = std::sin(float(modePhase[k]));
                float term = (s * modeEnv[k].next()) * (1.0f / float(k + 1));
                sig = sig + bodyFade.apply(term, i, bodyN);
                modePhase[k] += double(modeInc[k]);
            }
        }
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[MD_DRIVE]);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
