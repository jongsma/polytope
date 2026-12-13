#pragma once
#include "DelayCore.h"

// The C++ reverbs (FX to C++ item 3): one unit per reverb type behind the
// opaque GDSPReverb, dispatched by a switch on the type id (no virtual
// calls, unions or function pointers, as VoiceSet). Only the selected
// type's state exists (plan ruling 1). Each unit was ported line for line,
// bit for bit, from its Swift ReverbEffect (deleted in post-migration
// clean-up A); the stored `reverb` and `reverb-lane` fixtures pin it. The
// units reuse the delays'
// primitives (DelayCore.h: CircBuf, Slew, Ramp; plan ruling 12).

namespace gdsp::reverb {

using delay::CircBuf;
using delay::Slew;
using delay::Ramp;
using delay::offset;

/// The LFO offsets a unit copies in `modulate` (ReverbEffect.applyModulation);
/// each type reads its own subset.
struct Offsets {
    double mix = 0, decay = 0, size = 0, predelay = 0, damping = 0, diffusion = 0;
    double lowCut = 0, highCut = 0, mod = 0, density = 0, grain = 0, pitch = 0;
    double spread = 0, drive = 0, inharm = 0, tone = 0, tension = 0, bounce = 0;
};

// Per-type units (Reverb<Type>.cpp): a `<Type>Unit` struct and create /
// destroy / update / modulate / process / reset / probe. Units are created
// and destroyed off the audio thread; reset, probe and predelay are
// quiescent.

/// FDNReverb (type 1): ReverbFDN.cpp.
struct FDNUnit;
FDNUnit *fdnCreate(int32_t sampleRate);
void fdnDestroy(FDNUnit *u);
void fdnUpdate(FDNUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING;
void fdnModulate(FDNUnit *u, const double *row) GDSP_NONBLOCKING;
void fdnProcess(FDNUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void fdnReset(FDNUnit *u);
void fdnMarkFresh(FDNUnit *u) GDSP_NONBLOCKING;
int32_t fdnPredelaySamples(const FDNUnit *u, int32_t sampleRate);
void fdnProbe(const FDNUnit *u, GDSPReverbProbe *out);

/// SpringReverb (type 2): ReverbSpring.cpp.
struct SpringUnit;
SpringUnit *springCreate(int32_t sampleRate);
void springDestroy(SpringUnit *u);
void springUpdate(SpringUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING;
void springModulate(SpringUnit *u, const double *row) GDSP_NONBLOCKING;
void springProcess(SpringUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void springReset(SpringUnit *u);
void springMarkFresh(SpringUnit *u) GDSP_NONBLOCKING;
void springProbe(const SpringUnit *u, GDSPReverbProbe *out);
float springDriveMakeup(float drive) GDSP_NONBLOCKING;
void springRotation(float bounce, float out[3]) GDSP_NONBLOCKING;

/// DiffusionReverb (type 3): ReverbDiffusion.cpp.
struct DiffusionUnit;
DiffusionUnit *diffusionCreate(int32_t sampleRate);
void diffusionDestroy(DiffusionUnit *u);
void diffusionUpdate(DiffusionUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING;
void diffusionModulate(DiffusionUnit *u, const double *row) GDSP_NONBLOCKING;
void diffusionProcess(DiffusionUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void diffusionReset(DiffusionUnit *u);
void diffusionMarkFresh(DiffusionUnit *u) GDSP_NONBLOCKING;
void diffusionProbe(const DiffusionUnit *u, GDSPReverbProbe *out);
/// The MOD LFO's sine at `phase` (`sin(2 * Float.pi * phase)`), the one
/// expression process truncates into a comb read offset.
float diffusionModSin(float phase) GDSP_NONBLOCKING;

/// GranularReverb (type 4): ReverbGranular.cpp.
struct GranularUnit;
GranularUnit *granularCreate(int32_t sampleRate);
void granularDestroy(GranularUnit *u);
void granularUpdate(GranularUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING;
void granularModulate(GranularUnit *u, const double *row) GDSP_NONBLOCKING;
void granularProcess(GranularUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void granularReset(GranularUnit *u);
void granularProbe(const GranularUnit *u, GDSPReverbProbe *out);

/// PlateReverb (type 5): ReverbPlate.cpp.
struct PlateUnit;
PlateUnit *plateCreate(int32_t sampleRate);
void plateDestroy(PlateUnit *u);
void plateUpdate(PlateUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING;
void plateModulate(PlateUnit *u, const double *row) GDSP_NONBLOCKING;
void plateProcess(PlateUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void plateReset(PlateUnit *u);
void plateMarkFresh(PlateUnit *u) GDSP_NONBLOCKING;
void plateProbe(const PlateUnit *u, GDSPReverbProbe *out);

/// ModalReverb (type 6): ReverbModal.cpp.
struct ModalUnit;
ModalUnit *modalCreate(int32_t sampleRate);
void modalDestroy(ModalUnit *u);
void modalUpdate(ModalUnit *u, const GDSPReverbParams &p) GDSP_NONBLOCKING;
void modalModulate(ModalUnit *u, const double *row) GDSP_NONBLOCKING;
void modalProcess(ModalUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void modalReset(ModalUnit *u);
void modalProbe(const ModalUnit *u, GDSPReverbProbe *out);
int32_t modalRatios(int32_t preset, float out[12]);
void modalBandpass(float center, float bandwidth, float sampleRate, float out[5]);
int32_t modalModeGains(const ModalUnit *u, float out[12]);

} // namespace gdsp::reverb

struct GDSPReverb {
    int32_t type = GDSP_REVERB_OFF;
    int32_t sampleRate = 44100;
    void *unit = nullptr;  // the type's unit (switch on `type`)
    // As GDSPDelay (knob length glide, ruling 14).
    bool epochSeen = false;
    uint32_t snapEpoch = 0;
};
