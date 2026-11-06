#include "Scanned.h"

namespace gdsp {

void ScannedVoice::initShape(float strike, float strikePos, Rng &rng) GDSP_NONBLOCKING {
    const int n = masses;
    int center = int(strikePos * float(n));
    if (center > n - 2) { center = n - 2; }
    if (center < 1) { center = 1; }
    switch (shape) {
    case 1: {   // Hammer
        int width = n / 8 < 1 ? 1 : n / 8;
        for (int m = 0; m < n; ++m) {
            float d = float(m - center) / float(width);
            pos[m] = strike * std::exp(((-d) * d) * 2);
        }
        break;
    }
    case 2:     // Noise
        for (int m = 1; m < n - 1; ++m) { pos[m] = strike * rng.bipolar(); }
        break;
    case 3:     // Sine
        for (int m = 0; m < n; ++m) { pos[m] = strike * std::sin((kSwiftPi * float(m)) / float(n - 1)); }
        break;
    case 4:     // Square
        for (int m = 0; m < n; ++m) { pos[m] = m < n / 2 ? strike : -strike; }
        break;
    case 5:     // Sawtooth
        for (int m = 0; m < n; ++m) { pos[m] = strike * ((2 * float(m)) / float(n - 1) - 1); }
        break;
    case 6: {   // Impulse train
        int spacing = n / 6 < 1 ? 1 : n / 6;
        for (int s = spacing; s < n - 1; s += spacing) { pos[s] = strike * (s % 2 == 0 ? 1.0f : -1.0f); }
        break;
    }
    case 7:     // Spiral
        for (int m = 0; m < n; ++m) {
            float t = float(m) / float(n - 1);
            pos[m] = (strike * t) * std::sin((kSwiftPi * 4) * t);
        }
        break;
    default:    // Pluck
        pos[center] = strike;
        break;
    }
    pos[0] = 0;
    pos[n - 1] = 0;
}

void ScannedVoice::step(const float *c) GDSP_NONBLOCKING {
    const float stiff = c[SC_STIFFNESS], damp = c[SC_DAMPING], nl = c[SC_NONLIN];
    const float dt = std::fmin(0.8f / std::sqrt(std::fmax(stiff, 0.01f)), 1.0f);
    const int n = masses;
    // The nonlinearity branch is hoisted out of the mass loop (A3): the
    // same float ops per mass on either side.
    if (nl > 0.001f) {
        for (int m = 1; m < n - 1; ++m) {
            float f = pos[m - 1] + pos[m + 1];
            f = f - pos[m] * 2;
            f = f * stiff;
            float t = pos[m] * pos[m];
            t = t * pos[m];
            t = t * (nl * (-4.0f));
            f = f + t;
            force[m] = f;
        }
    } else {
        for (int m = 1; m < n - 1; ++m) {
            float f = pos[m - 1] + pos[m + 1];
            f = f - pos[m] * 2;
            f = f * stiff;
            force[m] = f;
        }
    }
    for (int m = 1; m < n - 1; ++m) {
        float v = force[m] * dt + vel[m];
        v = v * damp;
        vel[m] = v;
        float p = v * dt + pos[m];
        pos[m] = std::fmin(std::fmax(p, -2.0f), 2.0f);
    }
}

void ScannedVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    shape = clampDisc(in.disc[0], 0, 7);
    int m = int(in.cont[SC_MASSES]);
    masses = m < 16 ? 16 : (m > kMaxMasses ? kMaxMasses : m);
    for (int k = 0; k < kMaxMasses; ++k) { pos[k] = 0; vel[k] = 0; force[k] = 0; }
    Rng rng = streamRng(in.seed, 0);
    initShape(in.cont[SC_STRIKE], in.cont[SC_STRIKE_POS], rng);
    int a = int(sr * 0.003f);
    attackSamples = a < hitLength ? a : hitLength;
    simLeft = 1; scanPhase = 0;
    bodyEnv = DecayEnv{};
    bodyEnv.set(in.cont[SC_BODY_DECAY], sr);
    lp.reset(); hp.reset(); lastLp = -1; lastHp = -1;
}

float ScannedVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, SC_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            bodyEnv.set(c[SC_BODY_DECAY], sr);
            float lc = 200 + (c[SC_BRIGHTNESS] * sr) * 0.4f;
            if (lc != lastLp) { lp.setLowpass(lc, sr); lastLp = lc; }
            if (c[SC_HP] != lastHp) { hp.set(c[SC_HP], sr); lastHp = c[SC_HP]; }
        }
        if (--simLeft <= 0) {
            step(c);
            int iv = int(8.0f / c[SC_SIM_SPEED]);
            simLeft = iv < 1 ? 1 : iv;
        }
        float tablePos = scanPhase * float(masses - 1);
        int idx0 = int(tablePos);
        if (idx0 > masses - 2) { idx0 = masses - 2; }
        if (idx0 < 0) { idx0 = 0; }
        float frac = tablePos - float(idx0);
        float sample = pos[idx0] * (1 - frac) + pos[idx0 + 1] * frac;
        float att = i < attackSamples ? float(i) / float(attackSamples) : 1.0f;
        float sig = (sample * bodyEnv.next()) * att;
        scanPhase += c[SC_TUNE] / sr;
        scanPhase -= float(int(scanPhase));

        sig = lp.process(sig);
        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[SC_DRIVE]) * 0.5f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
