#include "MetallicPartials.h"

namespace gdsp {

namespace {
// Bessel zero-crossing ratios for circular plate modes (Swift `ratios`).
constexpr float kRatios[10] = {1.000f, 1.413f, 1.732f, 2.078f, 2.449f,
                               2.887f, 3.317f, 3.742f, 4.123f, 4.583f};
}

int MetallicVoice::length(float decay, int hitLength, float sr) GDSP_NONBLOCKING {
    float d = std::fmax(decay, 0.001f);
    float duration = std::fmax(d * 8, 0.035f);
    int n = int(sr * duration);
    return n < hitLength ? n : hitLength;
}

void MetallicVoice::prepare(const float *cont, const int32_t *, uint32_t seed, float sr, float *aux) {
    aux[0] = pinkPeak(seed, 1, length(cont[MP_DECAY], int(sr) / 2, sr));
}

void MetallicVoice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    int np = in.disc[0];
    nPartials = np < 1 ? 1 : (np > kMaxPartials ? kMaxPartials : np);
    // Hit length from the base decay at trigger (plan ruling 2).
    n = length(in.cont[MP_DECAY], hitLength, sr);
    decay0 = in.cont[MP_DECAY];
    cutFade = CutFade{};
    coefValid = false;
    for (int p = 0; p < kMaxPartials; ++p) {
        phase[p] = 0;
        amp[p] = 0.45f / std::pow(float(p + 1), 0.4f);
        env[p] = DecayEnv{};
    }
    fmPhase = carrierPhase = 0;
    phaseLag = 0;
    plateEnv = DecayEnv{}; tonalEnv = DecayEnv{}; noiseEnv = DecayEnv{};
    whiteRng = streamRng(in.seed, 0); pinkRng = streamRng(in.seed, 1); pink = Pink{};
    pinkPeakV = in.aux[0];
    hpNoise.reset(); lpNoise.reset(); hpOut.reset();
}

float MetallicVoice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    // Latch the cut fade (ruling F) once the live decay leaves its base.
    if (!cutFade.on && live[MP_DECAY] != decay0) { cutFade.latch(i, n); }
    sm.begin(live, MP_SLOT_COUNT, frames);
    const float *c = sm.cur;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        float decay = std::fmax(c[MP_DECAY], 0.001f);
        float baseFreq = c[MP_BASE_FREQ];
        if ((f & 15) == 0) {
            // Recompute only what changed since the last update: the same
            // inputs give the same coefficients, so skipping is bit-exact
            // and an unmodulated voice pays for these once per hit.
            float inh = c[MP_INHARM];
            if (!coefValid || baseFreq != lastBaseFreq || inh != lastInharm) {
                for (int p = 0; p < nPartials; ++p) {
                    float stretched = std::pow(kRatios[p], 1 + inh * 1.5f);
                    float fq = std::fmin(std::fmax(baseFreq * stretched, 20.0f), sr * 0.48f);
                    phaseInc[p] = 2 * kSwiftPi * fq / sr;
                }
            }
            if (!coefValid || decay != lastDecay) {
                for (int p = 0; p < nPartials; ++p) {
                    env[p].set(decay * 0.35f / (1 + float(p) * 0.12f), sr);
                }
                plateEnv.set(decay * 1.0f, sr);
                tonalEnv.set(decay * 0.28f, sr);
                noiseEnv.set(decay * 1.15f, sr);
            }
            if (!coefValid || baseFreq != lastBaseFreq) {
                flushPhaseLag();
                fmInc = 2 * kSwiftPi * (baseFreq * 3.7f) / sr;
                carrierInc = 2 * kSwiftPi * baseFreq / sr;
                hpNoise.setHighpass(baseFreq * 0.3f, sr);
                lpNoise.setLowpass(std::fmin(sr * 0.46f, baseFreq * 3.5f), sr);
                hpOut.setHighpass(std::fmax(800.0f, baseFreq * 0.22f), sr);
            }
            coefValid = true;
            lastBaseFreq = baseFreq; lastInharm = inh; lastDecay = decay;
        }

        float sig = 0;
        if (i < n) {
            // Partials: Float phase accumulators, summed in partial order.
            float tonal = 0;
            for (int p = 0; p < nPartials; ++p) {
                float s = std::sin(phase[p]);
                tonal = tonal + (env[p].next() * s) * amp[p];
                phase[p] += phaseInc[p];
            }
            float pe = plateEnv.next();
            if (c[MP_PLATE] > 0.01f) {
                flushPhaseLag();
                float fm = std::sin(fmPhase) * (c[MP_PLATE] * 3.0f);
                float sh = std::sin(carrierPhase + fm);
                tonal = tonal + (sh * pe) * 0.85f;
                fmPhase += fmInc;
                carrierPhase += carrierInc;
            } else {
                // Plate off: skip the advance, replay it later (A3).
                ++phaseLag;
            }
            tonal = tonal * tonalEnv.next();

            float w = whiteRng.bipolar();
            float pk = pink.next(pinkRng.bipolar()) / pinkPeakV;
            float col = c[MP_NOISE_COLOR];
            float noise = w * (1 - col) + pk * col;
            noise = lpNoise.process(hpNoise.process(noise));
            noise = noise * noiseEnv.next() * 0.9f;
            sig = tonal + noise;
            sig = cutFade.apply(sig, i, n);
        }
        sig = hpOut.process(sig);
        float y = preSat ? sig : saturateAsym(sig * gain, c[MP_DRIVE], 0.12f);
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
