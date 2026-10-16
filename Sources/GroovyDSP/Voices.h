#pragma once
#include "EngineTable.h"
#include "Waveguide.h"
#include "PitchSweepDrum.h"
#include "DualOscNoise.h"
#include "MetallicPartials.h"
#include "LayeredTransient.h"
#include "KarplusStrong.h"
#include "Modal.h"
#include "FM.h"
#include "PhaseDist.h"
#include "Vosim.h"
#include "Pulsar.h"
#include "Stochastic.h"
#include "Scanned.h"
#include "Quindar.h"

namespace gdsp {

/// One voice slot's storage: a voice of every engine; the pool's
/// VoiceSlot::engine says which one is live (plan ruling 1).
struct VoiceSet {
    WaveguideVoice wg;
    PitchSweepVoice ps;
    DualOscVoice dn;
    MetallicVoice mp;
    LayeredVoice lt;
    KarplusVoice ks;
    ModalVoice md;
    FM2Voice f2;
    FM4Voice f4;
    PhaseDistVoice pd;
    VosimVoice vo;
    PulsarVoice pu;
    StochasticVoice st;
    ScannedVoice sc;
    QuindarVoice qt;
};

void voiceTrigger(VoiceSet &v, int32_t engine, const VoiceInit &in) GDSP_NONBLOCKING;
/// Renders `frames` output samples; returns the block peak.
float voiceRender(VoiceSet &v, int32_t engine, const float *live, bool fractional,
                  float *out, int frames) GDSP_NONBLOCKING;
/// Calibration: the pre-saturation signal of the unmodulated hit.
void voicePreSaturation(VoiceSet &v, int32_t engine, const float *live, float *out,
                        int frames) GDSP_NONBLOCKING;
/// Off the audio thread. Returns false for an unknown engine.
bool voicePrepare(int32_t engine, const float *cont, const int32_t *disc, uint32_t seed,
                  float sr, float *aux);

} // namespace gdsp
