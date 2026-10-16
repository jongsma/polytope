#include "Voices.h"

namespace gdsp {

void voiceTrigger(VoiceSet &v, int32_t engine, const VoiceInit &in) GDSP_NONBLOCKING {
    switch (engine) {
    case GDSP_ENGINE_WAVEGUIDE:
        v.wg.trigger(in.cont, in.disc[0], in.noteHz, in.gain, in.seed, in.sr);
        v.wg.smooth = in.smooth;
        break;
    case GDSP_ENGINE_PITCHSWEEP: v.ps.trigger(in); break;
    case GDSP_ENGINE_DUALOSC: v.dn.trigger(in); break;
    case GDSP_ENGINE_METALLIC: v.mp.trigger(in); break;
    case GDSP_ENGINE_LAYERED: v.lt.trigger(in); break;
    case GDSP_ENGINE_KARPLUS: v.ks.trigger(in); break;
    case GDSP_ENGINE_MODAL: v.md.trigger(in); break;
    case GDSP_ENGINE_FM2: v.f2.trigger(in); break;
    case GDSP_ENGINE_FM4: v.f4.trigger(in); break;
    case GDSP_ENGINE_PHASEDIST: v.pd.trigger(in); break;
    case GDSP_ENGINE_VOSIM: v.vo.trigger(in); break;
    case GDSP_ENGINE_PULSAR: v.pu.trigger(in); break;
    case GDSP_ENGINE_STOCHASTIC: v.st.trigger(in); break;
    case GDSP_ENGINE_SCANNED: v.sc.trigger(in); break;
    case GDSP_ENGINE_QUINDAR: v.qt.trigger(in); break;
    default: break;
    }
}

float voiceRender(VoiceSet &v, int32_t engine, const float *live, bool fractional,
                  float *out, int frames) GDSP_NONBLOCKING {
    switch (engine) {
    case GDSP_ENGINE_WAVEGUIDE: return v.wg.renderBlock(live, fractional, fractional, out, frames);
    case GDSP_ENGINE_PITCHSWEEP: return v.ps.render(live, out, frames, false);
    case GDSP_ENGINE_DUALOSC: return v.dn.render(live, out, frames, false);
    case GDSP_ENGINE_METALLIC: return v.mp.render(live, out, frames, false);
    case GDSP_ENGINE_LAYERED: return v.lt.render(live, out, frames, false);
    case GDSP_ENGINE_KARPLUS: return v.ks.render(live, fractional, out, frames, false);
    case GDSP_ENGINE_MODAL: return v.md.render(live, out, frames, false);
    case GDSP_ENGINE_FM2: return v.f2.render(live, out, frames, false);
    case GDSP_ENGINE_FM4: return v.f4.render(live, out, frames, false);
    case GDSP_ENGINE_PHASEDIST: return v.pd.render(live, out, frames, false);
    case GDSP_ENGINE_VOSIM: return v.vo.render(live, out, frames, false);
    case GDSP_ENGINE_PULSAR: return v.pu.render(live, out, frames, false);
    case GDSP_ENGINE_STOCHASTIC: return v.st.render(live, out, frames, false);
    case GDSP_ENGINE_SCANNED: return v.sc.render(live, out, frames, false);
    case GDSP_ENGINE_QUINDAR: return v.qt.render(live, out, frames, false);
    default:
        for (int i = 0; i < frames; ++i) { out[i] = 0; }
        return 0;
    }
}

void voicePreSaturation(VoiceSet &v, int32_t engine, const float *live, float *out,
                        int frames) GDSP_NONBLOCKING {
    switch (engine) {
    case GDSP_ENGINE_WAVEGUIDE: v.wg.renderPreSaturation(live, out, frames); break;
    case GDSP_ENGINE_PITCHSWEEP: v.ps.render(live, out, frames, true); break;
    case GDSP_ENGINE_DUALOSC: v.dn.render(live, out, frames, true); break;
    case GDSP_ENGINE_METALLIC: v.mp.render(live, out, frames, true); break;
    case GDSP_ENGINE_LAYERED: v.lt.render(live, out, frames, true); break;
    case GDSP_ENGINE_KARPLUS: v.ks.render(live, false, out, frames, true); break;
    case GDSP_ENGINE_MODAL: v.md.render(live, out, frames, true); break;
    case GDSP_ENGINE_FM2: v.f2.render(live, out, frames, true); break;
    case GDSP_ENGINE_FM4: v.f4.render(live, out, frames, true); break;
    case GDSP_ENGINE_PHASEDIST: v.pd.render(live, out, frames, true); break;
    case GDSP_ENGINE_VOSIM: v.vo.render(live, out, frames, true); break;
    case GDSP_ENGINE_PULSAR: v.pu.render(live, out, frames, true); break;
    case GDSP_ENGINE_STOCHASTIC: v.st.render(live, out, frames, true); break;
    case GDSP_ENGINE_SCANNED: v.sc.render(live, out, frames, true); break;
    case GDSP_ENGINE_QUINDAR: v.qt.render(live, out, frames, true); break;
    default: for (int i = 0; i < frames; ++i) { out[i] = 0; } break;
    }
}

bool voicePrepare(int32_t engine, const float *cont, const int32_t *disc, uint32_t seed, float sr,
                  float *aux) {
    for (int k = 0; k < GDSP_AUX_SLOTS; ++k) { aux[k] = 1.0f; }
    switch (engine) {
    case GDSP_ENGINE_WAVEGUIDE: return true;   // no whole-buffer constants
    case GDSP_ENGINE_PITCHSWEEP: PitchSweepVoice::prepare(cont, disc, seed, sr, aux); return true;
    case GDSP_ENGINE_DUALOSC: DualOscVoice::prepare(cont, disc, seed, sr, aux); return true;
    case GDSP_ENGINE_METALLIC: MetallicVoice::prepare(cont, disc, seed, sr, aux); return true;
    case GDSP_ENGINE_LAYERED: LayeredVoice::prepare(cont, disc, seed, sr, aux); return true;
    case GDSP_ENGINE_KARPLUS: KarplusVoice::prepare(cont, disc, seed, sr, aux); return true;
    case GDSP_ENGINE_MODAL: return true;   // no whole-buffer constants
    case GDSP_ENGINE_FM2: return true;   // no whole-buffer constants
    case GDSP_ENGINE_FM4: return true;   // no whole-buffer constants
    case GDSP_ENGINE_PHASEDIST: return true;   // no whole-buffer constants
    case GDSP_ENGINE_VOSIM: return true;   // no whole-buffer constants
    case GDSP_ENGINE_PULSAR: return true;   // no whole-buffer constants
    case GDSP_ENGINE_STOCHASTIC: return true;   // no whole-buffer constants
    case GDSP_ENGINE_SCANNED: return true;   // no whole-buffer constants
    case GDSP_ENGINE_QUINDAR: QuindarVoice::prepare(cont, disc, seed, sr, aux); return true;
    default: return false;
    }
}

} // namespace gdsp
