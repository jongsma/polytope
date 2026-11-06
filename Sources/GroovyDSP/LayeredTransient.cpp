#include "LayeredTransient.h"

namespace gdsp {

namespace {
inline int imin(int a, int b) GDSP_NONBLOCKING { return a < b ? a : b; }
}

LTLayout LTLayout::make(const float *cont, float sr, int n) GDSP_NONBLOCKING {
    LTLayout o;
    o.smackN = imin(int(sr * 0.005f), n);
    int layers = int(cont[LT_BODY_LAYERS]);
    layers = layers < 1 ? 1 : (layers > 8 ? 8 : layers);
    int layerDuration = imin(int(sr * 0.05f), n);
    o.fade = imin(int(sr * 0.01f), layerDuration);
    float spread = cont[LT_BODY_SPREAD];
    int denom = layers - 1 > 1 ? layers - 1 : 1;
    for (int l = 0; l < layers; ++l) {
        int offset = int(sr * spread * float(l) / float(denom) / 1000);
        int start = imin(int(sr * 0.004f) + offset, n);
        int len = imin(layerDuration, n - start);
        if (len <= 0) { break; }
        o.start[l] = start; o.len[l] = len; o.layers = l + 1;
    }
    o.toneN = imin(int(sr * 0.06f), n);
    o.airStart = imin(int(sr * cont[LT_AIR_START] / 1000), n);
    float airDecay = std::fmax(cont[LT_AIR_DECAY], 0.0001f);
    float airDuration = std::fmax(0.3f, airDecay * 5);
    o.airN = imin(int(sr * airDuration), n - o.airStart);
    return o;
}

void LayeredVoice::prepare(const float *cont, const int32_t *, uint32_t seed, float sr, float *aux) {
    int n = int(sr) / 2;
    LTLayout L = LTLayout::make(cont, sr, n);
    for (int l = 0; l < L.layers; ++l) { aux[l] = pinkPeak(seed, 1 + 2 * l, L.len[l]); }
    aux[8] = pinkPeak(seed, 17, L.toneN);
    aux[9] = L.airN > 0 ? pinkPeak(seed, 19, L.airN) : 1.0f;
    // Swift runs the tone band-pass twice over one buffer: pass 2 starts
    // from pass 1's end state (plan ruling 3).
    Rng r = streamRng(seed, 17);
    Pink p;
    Biquad bp;
    float tf = cont[LT_TONE_FREQ];
    bp.setBandpass(tf, tf * 1.2f, sr);
    for (int k = 0; k < L.toneN; ++k) { bp.process(p.next(r.bipolar()) / aux[8]); }
    aux[10] = bp.x1; aux[11] = bp.x2; aux[12] = bp.y1; aux[13] = bp.y2;
}

void LayeredVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    // Layout from the base params at trigger (plan ruling 2).
    L = LTLayout::make(in.cont, sr, hitLength);
    for (int k = 0; k < 10; ++k) { peaks[k] = in.aux[k]; }
    smackRng = streamRng(in.seed, 0);
    smackBp.reset(); smackBp.setBandpass(2000, 3000, sr);
    for (int l = 0; l < 8; ++l) {
        layerPinkRng[l] = streamRng(in.seed, 1 + 2 * l);
        layerWhiteRng[l] = streamRng(in.seed, 2 + 2 * l);
        layerPink[l] = Pink{};
        layerBp[l].reset(); layerBp[l].setBandpass(600 + float(l) * 120, 2500, sr);
    }
    toneRng = streamRng(in.seed, 17); tonePink = Pink{};
    toneBp1.reset(); toneBp2.reset();
    toneBp2.x1 = in.aux[10]; toneBp2.x2 = in.aux[11]; toneBp2.y1 = in.aux[12]; toneBp2.y2 = in.aux[13];
    airWhiteRng = streamRng(in.seed, 18); airPinkRng = streamRng(in.seed, 19); airPink = Pink{};
    airHp.reset(); airHp.setHighpass(1200, sr);
    hp.reset(); hp.setHighpass(120, sr);
    toneEnv = DecayEnv{}; ringEnv = DecayEnv{}; airEnv = DecayEnv{};
    airDecay0 = in.cont[LT_AIR_DECAY]; airFade = CutFade{};
    toneDecay0 = in.cont[LT_TONE_DECAY]; toneFade = CutFade{};
}

float LayeredVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    // Latch the cut fades (ruling F) once a live decay leaves its base.
    if (!airFade.on && live[LT_AIR_DECAY] != airDecay0) { airFade.latch(i - L.airStart, L.airN); }
    if (!toneFade.on && live[LT_TONE_DECAY] != toneDecay0) { toneFade.latch(i, L.toneN); }
    sm.begin(live, LT_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    const int fadeIn = imin(int(sr * 0.003f), L.airN);
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            float tf = c[LT_TONE_FREQ];
            toneBp1.setBandpass(tf, tf * 1.2f, sr);
            toneBp2.setBandpass(tf, tf * 1.2f, sr);
            float airDecay = std::fmax(c[LT_AIR_DECAY], 0.0001f);
            toneEnv.set(std::fmax(c[LT_TONE_DECAY], 0.0001f), sr);
            ringEnv.set(airDecay * 0.7f, sr);
            airEnv.set(airDecay, sr);
        }
        float sig = 0;

        // Stage 1: smack.
        if (i < L.smackN) {
            float sm1 = smackBp.process(smackRng.bipolar());
            float t = float(i) / sr;
            float click = std::sin(2 * kSwiftPi * 1800 * t) * std::exp(-t / 0.001f) * 0.6f;
            float v = (sm1 + click) * expEnvAt(i, 0.003f, sr);
            if (c[LT_SMACK_LEVEL] > 0.001f) { sig = v * (c[LT_SMACK_LEVEL] * 1.8f) + sig; }
        }

        // Stage 2: staggered body layers. Each layer fades out over its
        // last 10 ms (raised cosine, 0 on its last sample) instead of a hard
        // cut, inside its length.
        for (int l = 0; l < L.layers; ++l) {
            int j = i - L.start[l];
            if (j < 0 || j >= L.len[l]) { continue; }
            float pk = layerPink[l].next(layerPinkRng[l].bipolar()) / peaks[l];
            float w = layerWhiteRng[l].bipolar();
            float x = w * 0.3f + pk * 0.7f;
            int fadeN = imin(L.fade, L.len[l]);
            float e = expEnvAt(j, 0.018f, sr);
            if (j >= L.len[l] - fadeN) {
                e = e * (0.5f * (1.0f + std::cos(kSwiftPi * float(j - (L.len[l] - fadeN) + 1) / float(fadeN))));
            }
            float v = layerBp[l].process(x) * e;
            if (c[LT_BODY_LEVEL] > 0.001f) {
                sig = v * (c[LT_BODY_LEVEL] * (1.0f + float(l) * 0.12f) * 2.0f) + sig;
            }
        }

        // Stage 3: tone (band-pass twice; pass 2 continues pass 1's state).
        if (i < L.toneN) {
            float pk = tonePink.next(toneRng.bipolar()) / peaks[8];
            float v = toneBp2.process(toneBp1.process(pk)) * toneEnv.next();
            v = toneFade.apply(v, i, L.toneN);
            if (c[LT_TONE_LEVEL] > 0.001f) { sig = v * (c[LT_TONE_LEVEL] * 2.5f) + sig; }
        }

        // Stage 4: air.
        int j = i - L.airStart;
        if (L.airN > 0 && j >= 0 && j < L.airN) {
            float w = airWhiteRng.bipolar();
            float pk = airPink.next(airPinkRng.bipolar()) / peaks[9];
            float col = c[LT_AIR_COLOR];
            float an = airHp.process(pk * (1 - col) + w * col);
            float t = float(j) / sr;
            float ring = std::sin(2 * kSwiftPi * 3200.0f * t) * ringEnv.next() * 0.15f;
            float comb = (an + ring) * airEnv.next();
            comb = airFade.apply(comb, j, L.airN);
            float lvl = c[LT_AIR_LEVEL];
            if (lvl > 0.001f) {
                if (j < fadeIn) { sig = sig + comb * lvl * (float(j) / float(fadeIn)); }
                else { sig = comb * lvl + sig; }
            }
        }

        float fa = c[LT_FOLD_AMT];
        if (fa > 0.01f) { sig = waveFold(sig, 2.0f) * fa + sig * (1 - fa); }
        sig = hp.process(sig);
        float y = preSat ? sig : saturateAsym(sig * gain, c[LT_DRIVE], 0.25f);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
