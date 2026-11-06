#include "Waveguide.h"
#include <cstring>

namespace gdsp {

float WaveguideVoice::targetLength(float sr, float pitch, float detune, bool integer, int cap) GDSP_NONBLOCKING {
    float base = sr / std::fmax(pitch, 20.0f);
    float len = base * (1.0f + detune / 2.0f);
    if (integer) { len = float(int(len)); }
    return std::fmax(2.0f, std::fmin(len, float(cap - 4)));
}

int WaveguideVoice::lineCapFor(float sr) GDSP_NONBLOCKING {
    int need = int(std::ceil(sr / 20.0f * 1.05f)) + 4;
    int cap = 16;
    while (cap < need && cap < kLineCap) { cap <<= 1; }
    return cap;
}

void WaveguideVoice::updateFilters(float pitch, float hpHz) GDSP_NONBLOCKING {
    body.setBandpass(pitch, pitch * 0.5f, sr);
    hp.setHighpass(hpHz, sr);
}

void WaveguideVoice::trigger(const float *cont, int excite, float pitch, float gainIn,
                             uint32_t seed, float sampleRate) GDSP_NONBLOCKING {
    sr = sampleRate;
    gain = gainIn;
    basePitch = pitch;
    lineCap = lineCapFor(sr);
    std::memset(line, 0, sizeof(float) * size_t(lineCap));
    time = 0; lp = 0; tape = 0; prevReflected = 0;
    body.reset(); hp.reset();
    updateFilters(pitch, cont[WG_HP]);
    hasPrev = false;

    float detune = cont[WG_DETUNE];
    length = targetLength(sr, pitch, detune, true, lineCap);
    int L = int(length);

    // Exciter (port of generateExciter). Type clamped to 0...3 like Swift.
    excite = excite < 0 ? 0 : (excite > 3 ? 3 : excite);
    float attack = std::fmax(cont[WG_EXCITE_TIME], 0.0001f);
    exciterN = int(sr * attack);
    if (exciterN > kExciterCap) { exciterN = kExciterCap; }
    Rng rng(seed);
    for (int i = 0; i < exciterN; ++i) {
        float env = exciterN > 1 ? 1.0f - float(i) / float(exciterN - 1) : 1.0f;
        float v = 0;
        switch (excite) {
        case 0: v = rng.bipolar(); break;
        case 1: v = (i == 0) ? 1.0f : rng.bipolar(); break;
        case 3: v = std::sin(2.0f * float(M_PI) * pitch * float(i) / sr); break;
        default: break;
        }
        // Impulse: the spike itself is not enveloped (env[0] == 1 anyway).
        exciter[i] = v * env;
    }
    if (excite == 2) {
        // Filtered noise: pink noise, normalised, bandpassed, enveloped.
        float b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0, peak = 0;
        for (int i = 0; i < exciterN; ++i) {
            float white = rng.bipolar();
            b0 = 0.99886f * b0 + white * 0.0555179f;
            b1 = 0.99332f * b1 + white * 0.0750759f;
            b2 = 0.96900f * b2 + white * 0.1538520f;
            b3 = 0.86650f * b3 + white * 0.3104856f;
            b4 = 0.55000f * b4 + white * 0.5329522f;
            b5 = -0.7616f * b5 - white * 0.0168980f;
            float o = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362f;
            b6 = white * 0.115926f;
            exciter[i] = o;
            peak = std::fmax(peak, std::fabs(o));
        }
        Biquad bp; bp.setBandpass(pitch, pitch * 1.5f, sr);
        for (int i = 0; i < exciterN; ++i) {
            float env = exciterN > 1 ? 1.0f - float(i) / float(exciterN - 1) : 1.0f;
            float x = peak > 0.0001f ? exciter[i] / peak : exciter[i];
            exciter[i] = bp.process(x) * env;
        }
    }

    // Prefill: Swift's initial forward-line slot k is read at step k, so it
    // is stored as if written at time k - L (ruling 2: L is the integer length).
    // `line` is already zeroed; add the exciter in place (no scratch buffer).
    int inject = int(float(L) * cont[WG_POSITION]);
    inject = inject < 0 ? 0 : (inject > L - 1 ? L - 1 : inject);
    for (int i = 0; i < exciterN; ++i) {
        line[((inject + i) % L - L) & (lineCap - 1)] += exciter[i];
    }
}

float WaveguideVoice::processSample(float b, float damping, float scatter, float nonlin,
                                    float bodyMix, float wet, float &preSat) GDSP_NONBLOCKING {
    // Fractional forward read at time - length.
    float t = float(time) - length;
    int i0 = int(std::floor(t));
    float frac = t - float(i0);
    const int mask = lineCap - 1;
    float s0 = line[i0 & mask];
    float s1 = line[(i0 + 1) & mask];
    float fwdOut = s0 + (s1 - s0) * frac;

    lp = b * fwdOut + (1.0f - b) * lp;
    float reflected = lp * damping;
    float bwdOut = prevReflected;          // ruling 3: one-sample backward line
    prevReflected = reflected;

    float scatterAmount = scatter * scatter * scatter * 0.3f;
    float fb = bwdOut * (1.0f - scatterAmount);
    if (nonlin > 0.001f) {
        float shaped = std::tanh(fb * 1.5f);
        float wetAmount = nonlin * 0.30f;
        fb = fb * (1.0f - wetAmount) + shaped * wetAmount;
        float tapeCutoff = 1.0f - nonlin * 0.6f;
        tape = tapeCutoff * fb + (1.0f - tapeCutoff) * tape;
        fb = tape;
    }
    fb = std::fmax(-0.95f, std::fmin(0.95f, fb));
    line[time & mask] = fb;

    float sig = fwdOut;
    float bp = body.process(sig);
    if (bodyMix > 0.001f) { sig = sig * (1.0f - bodyMix) + bp * bodyMix; }
    float dry = time < exciterN ? exciter[time] : 0.0f;
    float mixed = sig * wet + dry * (1.0f - wet);
    preSat = hp.process(mixed);
    ++time;
    return preSat;
}

float WaveguideVoice::renderBlock(const float *live, bool pitchModulated, bool detuneModulated,
                                  float *out, int frames) GDSP_NONBLOCKING {
    if (!hasPrev || !smooth) { for (int s = 0; s < WG_SLOT_COUNT; ++s) prev[s] = live[s]; hasPrev = true; }
    const bool fractional = pitchModulated || detuneModulated;
    float target = targetLength(sr, live[WG_TUNE], live[WG_DETUNE], !fractional, lineCap);
    // Once modulated, the length target follows the per-sample ramp of the
    // smoothed pitch and detune, so the read speed glides instead of
    // stepping once per block. Unmodulated, prev == live and the integer
    // target is used unchanged (bit-exact with the Swift render).
    const bool rampTarget = fractional && (prev[WG_TUNE] != live[WG_TUNE] || prev[WG_DETUNE] != live[WG_DETUNE]);
    float peak = 0;
    float inv = frames > 0 ? 1.0f / float(frames) : 0;
    for (int i = 0; i < frames; ++i) {
        float x = float(i + 1) * inv;
        auto ramp = [&](int s) GDSP_NONBLOCKING { return prev[s] + (live[s] - prev[s]) * x; };
        if ((i & 15) == 0) {
            float pitchNow = prev[WG_TUNE] + (live[WG_TUNE] - prev[WG_TUNE]) * x;
            updateFilters(pitchNow, ramp(WG_HP));
        }
        if (rampTarget) { target = targetLength(sr, ramp(WG_TUNE), ramp(WG_DETUNE), false, lineCap); }
        float d = target - length;
        length += d > 0.5f ? 0.5f : (d < -0.5f ? -0.5f : d);
        float pre = 0;
        processSample(ramp(WG_BRIGHTNESS), ramp(WG_DAMPING), ramp(WG_SCATTER), ramp(WG_NONLIN),
                      ramp(WG_BODY), ramp(WG_MIX), pre);
        float y = saturate(pre * gain, ramp(WG_DRIVE)) * 0.5f;
        out[i] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    for (int s = 0; s < WG_SLOT_COUNT; ++s) prev[s] = live[s];
    return peak;
}

void WaveguideVoice::renderPreSaturation(const float *live, float *out, int frames) GDSP_NONBLOCKING {
    for (int i = 0; i < frames; ++i) {
        if ((i & 15) == 0) { updateFilters(live[WG_TUNE], live[WG_HP]); }
        float pre = 0;
        processSample(live[WG_BRIGHTNESS], live[WG_DAMPING], live[WG_SCATTER], live[WG_NONLIN],
                      live[WG_BODY], live[WG_MIX], pre);
        out[i] = pre;
    }
}

} // namespace gdsp
