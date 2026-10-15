#include "FM.h"
#include <bit>
#include <cstdint>

namespace gdsp {

void FM2Voice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    algo = clampDisc(in.disc[0], 1, 4);
    wave1 = clampDisc(in.disc[1], 0, 3);
    wave2 = clampDisc(in.disc[2], 0, 3);
    phase1 = 0; phase2 = 0; op2Prev = 0;
    attack = AttackRamp{};
    env1.trigger(in.cont[F2_OP1_DECAY], sr);
    env2.trigger(in.cont[F2_OP2_DECAY], sr);
    hp.reset(); lastHp = -1;
}

float FM2Voice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, F2_SLOT_COUNT, frames);
    const float *c = sm.cur;
    const float twoPi = kSwiftPi * 2;
    const bool fbOn = algo == 2 || algo == 4;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            env1.set(i, c[F2_OP1_DECAY], sr);
            env2.set(i, c[F2_OP2_DECAY], sr);
            if (c[F2_HP] != lastHp) { hp.set(c[F2_HP], sr); lastHp = c[F2_HP]; }
        }
        float att = attack.next(c[F2_ATTACK], sr);
        float e1 = att * env1.next(i);
        float e2 = att * env2.next(i);

        float fb = fbOn ? (op2Prev * c[F2_OP2_FEEDBACK]) * twoPi : 0.0f;
        float op2Out = fmWave(phase2 + fb, wave2) * e2;
        op2Prev = op2Out;
        float sig;
        if (algo <= 2) {            // serial: op2 modulates op1
            float mod = (op2Out * c[F2_OP2_LEVEL]) * twoPi;
            sig = (fmWave(phase1 + mod, wave1) * e1) * c[F2_OP1_LEVEL];
        } else {                    // parallel: both carriers
            float out1 = (fmWave(phase1, wave1) * e1) * c[F2_OP1_LEVEL];
            float out2 = op2Out * c[F2_OP2_LEVEL];
            sig = out1 + out2;
        }
        float pitch = c[F2_TUNE];
        phase1 += (twoPi * (pitch * c[F2_OP1_FREQ])) / sr;
        phase2 += (twoPi * (pitch * c[F2_OP2_FREQ])) / sr;

        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[F2_DRIVE]) * 0.45f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

namespace {
/// FM4OpEngine.algoEdges / algoCarriers (1-based ops), verbatim.
struct Edge { int src, tgt; };
constexpr Edge kEdges[8][3] = {
    {{4, 3}, {3, 2}, {2, 1}}, {{4, 2}, {3, 2}, {2, 1}}, {{4, 3}, {3, 1}, {2, 1}},
    {{4, 3}, {2, 1}, {0, 0}}, {{4, 1}, {3, 1}, {2, 1}}, {{4, 3}, {0, 0}, {0, 0}},
    {{3, 2}, {0, 0}, {0, 0}}, {{0, 0}, {0, 0}, {0, 0}},
};
constexpr int kEdgeCount[8] = {3, 3, 3, 2, 3, 1, 1, 0};
constexpr int kCarriers[8][4] = {
    {1}, {1}, {1}, {1, 3}, {1}, {1, 2, 3}, {1, 2, 4}, {1, 2, 3, 4},
};
constexpr int kCarrierCount[8] = {1, 1, 1, 2, 1, 3, 3, 4};
}

void FM4Voice::trigger(const VoiceInit &in) GDSP_NONBLOCKING {
    sr = in.sr; gain = in.gain; hitLength = in.hitLength; i = 0;
    sm = Smoother{}; sm.enabled = in.smooth;
    algo = clampDisc(in.disc[0], 1, 8);
    for (int op = 0; op < 4; ++op) {
        wave[op] = clampDisc(in.disc[1 + op], 0, 7);
        inCount[op] = 0;
        phase[op] = 0; outv[op] = 0; prev[op] = 0;
        incValid[op] = false;
        attack[op] = AttackRamp{};
        env[op].trigger(in.cont[f4Slot(op, F4_DECAY)], sr);
    }
    const int a = algo - 1;
    for (int e = 0; e < kEdgeCount[a]; ++e) {
        int tgt = kEdges[a][e].tgt - 1;
        inSrc[tgt][inCount[tgt]++] = kEdges[a][e].src - 1;
    }
    carrierCount = kCarrierCount[a];
    for (int k = 0; k < carrierCount; ++k) { carriers[k] = kCarriers[a][k] - 1; }
    hp.reset(); lastHp = -1;
}

float FM4Voice::render(const float *live, float *out, int frames, bool preSat) GDSP_NONBLOCKING {
    sm.begin(live, F4_SLOT_COUNT, frames);
    const float *c = sm.cur;
    const float twoPi = kSwiftPi * 2;
    float peak = 0;
    for (int f = 0; f < frames; ++f, ++i) {
        sm.tick();
        if (i >= hitLength) { out[f] = 0; continue; }
        if ((f & 15) == 0) {
            for (int op = 0; op < 4; ++op) { env[op].set(i, c[f4Slot(op, F4_DECAY)], sr); }
            if (c[F4_HP] != lastHp) { hp.set(c[F4_HP], sr); lastHp = c[F4_HP]; }
        }
        // Ops in topological order 4 -> 1 (every edge has src > tgt).
        for (int op = 3; op >= 0; --op) {
            float ph = phase[op];
            ph += (prev[op] * c[f4Slot(op, F4_FEEDBACK)]) * twoPi;
            for (int j = 0; j < inCount[op]; ++j) {
                int s = inSrc[op][j];
                ph += (outv[s] * c[f4Slot(s, F4_LEVEL)]) * twoPi;
            }
            float e = attack[op].next(c[f4Slot(op, F4_ATTACK)], sr) * env[op].next(i);
            outv[op] = fmWave(ph, wave[op]) * e;
        }
        for (int op = 0; op < 4; ++op) { prev[op] = outv[op]; }
        float sig = 0;
        for (int k = 0; k < carrierCount; ++k) {
            int cr = carriers[k];
            sig += outv[cr] * c[f4Slot(cr, F4_LEVEL)];
        }
        for (int op = 0; op < 4; ++op) {
            const float tune = c[F4_TUNE], freq = c[f4Slot(op, F4_FREQ)];
            // Bitwise compare: -0 vs +0 and NaN inputs still recompute exactly.
            if (!incValid[op] || std::bit_cast<uint32_t>(tune) != std::bit_cast<uint32_t>(incTune[op])
                || std::bit_cast<uint32_t>(freq) != std::bit_cast<uint32_t>(incFreq[op])) {
                inc[op] = ((twoPi * tune) * freq) / sr;
                incTune[op] = tune; incFreq[op] = freq; incValid[op] = true;
            }
            phase[op] += inc[op];
        }

        sig = hp.process(sig);
        float y = preSat ? sig : saturate(sig * gain, c[F4_DRIVE]) * 0.45f;
        out[f] = y;
        peak = std::fmax(peak, std::fabs(y));
    }
    sm.end(live);
    return peak;
}

} // namespace gdsp
