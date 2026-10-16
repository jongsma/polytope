#include "Stochastic.h"

namespace gdsp {

int StochasticVoice::samplesPerPoint(float density, float sr) GDSP_NONBLOCKING {
    int s = int(sr / std::fmax(density, 20.0f));
    return s < 1 ? 1 : s;
}

float StochasticVoice::drawPoint(const float *c) GDSP_NONBLOCKING {
    float chaos = c[ST_CHAOS], walk = c[ST_WALK];
    float effStep = c[ST_STEP] * (1 + (chaos > 0.001f ? chaos * pointRng.bipolar() : 0.0f));
    float raw;
    switch (dist) {
    case 0: raw = pointRng.bipolar() * effStep; break;
    case 1: {
        float u1 = std::fmax(0.0001f, pointRng.unit());
        float u2 = pointRng.unit();
        raw = ((std::sqrt(-2 * std::log(u1)) * std::cos((2 * kSwiftPi) * u2)) * effStep) * 0.4f;
        break;
    }
    case 2: {
        float u = 0.05f + 0.9f * pointRng.unit();
        raw = (std::tan(kSwiftPi * (u - 0.5f)) * effStep) * 0.2f;
        break;
    }
    default: {
        float u = std::fmax(0.01f, std::fmin(0.99f, pointRng.unit()));
        raw = (std::log(u / (1 - u)) * effStep) * 0.15f;
        break;
    }
    }
    if (walk > 0.001f) {
        float target = prevValue + raw * (1 - walk);
        raw = raw * (1 - walk) + (target - raw) * walk;
        raw = std::fmax(-1.0f, std::fmin(1.0f, prevValue + raw * effStep));
    }
    float p = std::fmax(-1.0f, std::fmin(1.0f, raw));
    prevValue = p;
    return p;
}

void StochasticVoice::ensure(int k, const float *c) GDSP_NONBLOCKING {
    int upTo = k < cap ? k : cap;
    while (gen < upTo) { ++gen; pts[gen & 3] = drawPoint(c); }
}

float StochasticVoice::point(int k) const GDSP_NONBLOCKING {
    int idx = k < 0 ? 0 : (k > cap ? cap : k);
    return pts[idx & 3];
}

void StochasticVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    dist = clampDisc(in.disc[0], 0, 3);
    interp = clampDisc(in.disc[1], 0, 5);
    pointRng = streamRng(in.seed, 0);
    wobbleRng = streamRng(in.seed, 1);
    spp0 = spp = samplesPerPoint(in.cont[ST_DENSITY], sr);
    cap = hitLength / spp0 + 1;          // Swift numPoints - 1, numPoints = n / spp + 2
    j = 0; idx0 = 0; gen = -1; prevValue = 0;
    ensure(2, in.cont);
    bodyEnv = DecayEnv{};
    bodyEnv.set(in.cont[ST_BODY_DECAY], sr);
    bp.reset(); hp.reset(); lastBpF = -1; lastBpQ = -1; lastHp = -1;
}

float StochasticVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, ST_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[ST_BODY_DECAY], sr);
            float bq = 0.5f + c[ST_RESONANCE] * 10;
            if (c[ST_RES_FREQ] != lastBpF || bq != lastBpQ) {
                bp.setBandpass(c[ST_RES_FREQ], c[ST_RES_FREQ] / bq, sr);
                lastBpF = c[ST_RES_FREQ]; lastBpQ = bq;
            }
            if (c[ST_HP] != lastHp) { hp.set(c[ST_HP], sr); lastHp = c[ST_HP]; }
        }
        if (j >= spp) {
            j = 0; ++idx0;
            int s = samplesPerPoint(c[ST_DENSITY], sr);
            // Ruling 6: lift the cap once the live samples-per-point differs
            // from the trigger value.
            if (s != spp0) { cap = kNoCap; }
            spp = s;
            ensure(idx0 + 2, c);
        }
        float frac = float(j) / float(spp);
        ++j;
        float p0 = point(idx0), p1 = point(idx0 + 1);
        float sig;
        switch (interp) {
        case 0: sig = p0; break;
        case 1: sig = p0 + (p1 - p0) * frac; break;
        case 2: {
            float pM1 = point(idx0 - 1), p2 = point(idx0 + 2);
            float t = frac, t2 = t * t, t3 = t2 * t;
            sig = 0.5f * ((((2 * p0) + (-pM1 + p1) * t)
                           + ((((2 * pM1) - (5 * p0)) + (4 * p1)) - p2) * t2)
                          + ((((-pM1) + (3 * p0)) - (3 * p1)) + p2) * t3);
            break;
        }
        case 3: {
            float t = (1 - std::cos(kSwiftPi * frac)) * 0.5f;
            sig = p0 + (p1 - p0) * t;
            break;
        }
        case 4: {
            float t = (frac * frac) * frac;
            sig = p0 + (p1 - p0) * t;
            break;
        }
        default: {   // 5: Drunk
            float target = p0 + (p1 - p0) * frac;
            float wobble = 0.15f * wobbleRng.bipolar();
            sig = target + wobble * (1 - frac);
            break;
        }
        }
        sig = sig * bodyEnv.next();

        float crush = c[ST_CRUSH];
        if (crush > 0.01f) {
            // Swift: max(2, Int(256 * (1 - crush * 0.97))). Clamped in float
            // first, so a hostile crush never converts out of int range.
            float lv = 256 * (1 - crush * 0.97f);
            float lf = lv < 2 ? 2.0f : float(int(lv));
            sig = std::round(sig * lf) / lf;
        }
        float res = c[ST_RESONANCE];
        float rs = bp.process(sig);      // always run: continuous state (ruling 7)
        if (res > 0.01f) { sig = sig * (1 - res) + (rs * res) * 3; }
        float fold = c[ST_FOLD];
        if (fold > 0.01f) {
            float folded = waveFold(sig, 1 + fold * 4);
            sig = sig * (1 - fold) + folded * fold;
        }

        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[ST_DRIVE]);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
