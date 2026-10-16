#include "Quindar.h"

namespace gdsp {

namespace {
constexpr double kTwoPi = 2.0 * double(kSwiftPi);
constexpr float kAttack = 0.002f;
inline void advance(double &p, float hz, float sr) GDSP_NONBLOCKING {
    p += kTwoPi * double(hz) / double(sr);
    if (p >= kTwoPi) { p -= kTwoPi; }
}
/// Swift: toneN = min(Int(sr * duration), n).
inline int toneLength(float sr, float duration, int n) GDSP_NONBLOCKING {
    int t = int(sr * duration);
    return t < n ? t : n;
}
}

void QuindarVoice::prepare(const float *cont, const int32_t *, uint32_t seed, float sr, float *aux) {
    // Swift normalises the toneN pink samples by their own peak (ruling 2).
    aux[0] = pinkPeak(seed, 1, toneLength(sr, cont[QT_TONE_DURATION], int(sr) / 2));
}

void QuindarVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    duration = in.cont[QT_TONE_DURATION];
    toneN = toneLength(sr, duration, hitLength);
    toneP = humP = 0;
    white = streamRng(in.seed, 0);
    pinkRng = streamRng(in.seed, 1);
    pink = Pink{}; pinkDiv = in.aux[0];
    hpf.reset(); lpf.reset(); lastLf = -1; lastHf = -1;
}

float QuindarVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, QT_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            if (c[QT_BW_LF_CUT] != lastLf) { hpf.setHighpass(c[QT_BW_LF_CUT], sr); lastLf = c[QT_BW_LF_CUT]; }
            if (c[QT_BW_HF_CUT] != lastHf) { lpf.setLowpass(c[QT_BW_HF_CUT], sr); lastHf = c[QT_BW_HF_CUT]; }
        }
        float sig = 0;
        if (i < toneN) {
            float t = float(i) / sr;
            float attackEnv = std::fmin(t / kAttack, 1.0f);
            float releaseStart = duration - kAttack;
            float releaseEnv = t > releaseStart ? std::fmax(1.0f - (t - releaseStart) / kAttack, 0.0f) : 1.0f;
            sig = ((float(std::sin(toneP)) * attackEnv) * releaseEnv) * c[QT_TONE_LEVEL];
            advance(toneP, c[QT_TONE_FREQ], sr);

            float w = white.bipolar();
            float pk = pink.next(pinkRng.bipolar()) / pinkDiv;
            float nl = c[QT_NOISE_LEVEL];
            if (nl > 0.001f) {
                float col = c[QT_NOISE_COLOR];
                float noise = w * col + pk * (1 - col);
                sig = sig + (noise * attackEnv) * nl;
            }
            float hl = c[QT_HUM_LEVEL];
            if (hl > 0.001f) { sig = sig + float(std::sin(humP)) * hl; }
            advance(humP, c[QT_HUM_FREQ], sr);
        }
        float d = c[QT_DISTORT];
        if (d > 0.01f) {
            float drive = 1.0f + d * 4.0f;
            sig = std::tanh(sig * drive) / std::tanh(drive);
        }
        sig = hpf.process(sig);
        sig = lpf.process(sig);
        float y = preSat ? sig : sig * gain;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
