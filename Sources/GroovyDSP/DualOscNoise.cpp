#include "DualOscNoise.h"

namespace gdsp {

namespace {
constexpr double kTwoPi = 2.0 * double(kSwiftPi);
inline void advance(double &p, float hz, float sr) GDSP_NONBLOCKING {
    p += kTwoPi * double(hz) / double(sr);
    if (p >= kTwoPi) { p -= kTwoPi; }
}
}

void DualOscVoice::prepare(const float *, const int32_t *, uint32_t seed, float sr, float *aux) {
    aux[0] = pinkPeak(seed, 0, int(sr) / 2);
}

void DualOscVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    p1 = p2 = bp1 = bp2 = ringP = 0;
    headEnv = DecayEnv{}; bodyEnv = DecayEnv{}; wireEnv = DecayEnv{}; ringEnv = DecayEnv{};
    wireRng = streamRng(in.seed, 0); wirePink = Pink{}; wirePeak = in.aux[0];
    wireBp.reset();
    hp.reset(); hp.setHighpass(55, sr);
    // Body cut from the base body_decay at trigger (plan ruling 2).
    float bd = std::fmax(in.cont[DN_BODY_DECAY], 0.005f);
    int n = int(sr * bd * 4);
    bodyN = n < hitLength ? n : hitLength;
    bodyDecay0 = in.cont[DN_BODY_DECAY];
    bodyFade = CutFade{};
}

float DualOscVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    // Latch the body cut fade (ruling E) once the live body_decay leaves its base.
    if (!bodyFade.on && live[DN_BODY_DECAY] != bodyDecay0) { bodyFade.latch(i, bodyN); }
    sm.begin(live, DN_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            float effHead = 0.005f + (c[DN_HEAD_DECAY] - 0.005f) * c[DN_HEAD_RING];
            headEnv.set(effHead, sr);
            bodyEnv.set(std::fmax(c[DN_BODY_DECAY], 0.005f), sr);
            wireEnv.set(c[DN_WIRE_DECAY], sr);
            ringEnv.set(c[DN_WIRE_DECAY] * 0.4f, sr);
            wireBp.setBandpass(c[DN_WIRE_TONE], c[DN_WIRE_TONE] * 0.8f, sr);
        }
        float wireMix = c[DN_HEAD_WIRE];

        // Coupled head modes (absolute-time phases in Swift; ruling 4).
        float s1 = float(p1), s2 = float(p2);
        float mode1 = std::sin(s1 + c[DN_COUPLING] * std::sin(s2));
        float mode2 = std::sin(s2 + c[DN_COUPLING] * std::sin(s1)) * 0.65f;
        float head = (mode1 + mode2) * headEnv.next();
        head = head * std::cos(wireMix * kSwiftPi * 0.5f);
        advance(p1, c[DN_HEAD_FREQ], sr);
        advance(p2, c[DN_HEAD_FREQ2], sr);

        // Shell body, cut at bodyN.
        float body = 0;
        if (i < bodyN) {
            float fund = float(std::sin(bp1));
            float harm = float(std::sin(bp2)) * 0.4f;
            body = (fund + harm) * bodyEnv.next() * c[DN_BODY_LEVEL] * 2.0f;
            body = bodyFade.apply(body, i, bodyN);
            advance(bp1, c[DN_BODY_FREQ], sr);
            advance(bp2, c[DN_BODY_FREQ] * 1.58f, sr);
        }

        // Wire: normalised pink through the band-pass, plus the ring.
        float wn = wireBp.process(wirePink.next(wireRng.bipolar()) / wirePeak);
        float ring = float(std::sin(ringP)) * ringEnv.next() * c[DN_WIRE_RING];
        advance(ringP, c[DN_WIRE_TONE], sr);
        float wire = (wn + ring) * wireEnv.next();
        wire = wire * std::sin(wireMix * kSwiftPi * 0.5f);
        float fa = c[DN_FOLD_AMT];
        if (fa > 0.01f) { wire = wire * (1.0f - fa) + waveFold(wire, 1.5f + fa * 4.0f) * fa; }

        float sig = head + body;
        sig = sig + wire;
        sig = hp.process(sig);
        float y = preSat ? sig : saturateAsym(sig * gain, c[DN_DRIVE], 0.2f) * 1.4f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
