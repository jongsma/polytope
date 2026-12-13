#pragma once
#include "DelayCore.h"

// The C++ delays (FX to C++ item 2): one unit per delay type behind the
// opaque GDSPDelay, dispatched by a switch on the type id (no virtual
// calls, unions or function pointers, as VoiceSet). Only the selected
// type's state exists (plan ruling 1). Each unit was ported line for line,
// bit for bit, from its Swift DelayEffect (deleted in post-migration
// clean-up A); the stored `delay` and `delay-lane` fixtures pin it.

namespace gdsp::delay {

/// The LFO offsets a unit copies in `modulate` (DelayEffect.applyModulation);
/// each type reads its own subset.
struct Offsets {
    double mix = 0, feedback = 0, time = 0, div = 0;
    double decay = 0, filter = 0, drive = 0, tone = 0, lfoRate = 0, lfoDepth = 0;
    double base = 0, spread = 0, tilt = 0, shift = 0, grain = 0;
    double freq = 0, loss = 0, impedance = 0;
};

/// DelayDivision.msAt and modulatedMs (Delay.cpp).
double divisionMs(int64_t index, double bpm) GDSP_NONBLOCKING;
double modulatedMs(double baseMs, bool sync, double div, double bpm, double timeOffset,
                   double divOffset, int32_t delayType, int32_t divTarget) GDSP_NONBLOCKING;

/// PitchShiftDelay (type 4): typed params, offsets and the MIX ramp around
/// the gdsp_pitchshift core it owns.
struct PitchUnit {
    GDSPPitchShift *core = nullptr;
    int32_t sampleRate = 44100;
    float cachedDelay = 0;
    float delayMs = 200, shiftSemi = 0, feedback = 0.5f, grainMs = 60, filterHz = 12000, mix = 0.5f;
    bool syncOn = false;
    double divBase = 5, bpm = 120;
    Offsets off;
    Ramp mixRamp;
};

/// EuclideanDelay (type 1): DelayEuclidean.cpp. Units are created and
/// destroyed off the audio thread; probe and longest are quiescent.
struct EuclidUnit;
EuclidUnit *euclidCreate(int32_t sampleRate);
void euclidDestroy(EuclidUnit *u);
void euclidUpdate(EuclidUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING;
void euclidModulate(EuclidUnit *u, const double *row) GDSP_NONBLOCKING;
void euclidProcess(EuclidUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void euclidReset(EuclidUnit *u);
int64_t euclidLongest(const EuclidUnit *u, int32_t sampleRate);
void euclidProbe(const EuclidUnit *u, GDSPDelayProbe *out);
/// The default layout (16 steps, 5 taps), pinned to EuclideanGenerator.
extern const uint8_t kDefaultPattern[32];

/// BBDDelay (type 2): DelayBBD.cpp.
struct BBDUnit;
BBDUnit *bbdCreate(int32_t sampleRate);
void bbdDestroy(BBDUnit *u);
void bbdUpdate(BBDUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING;
void bbdModulate(BBDUnit *u, const double *row) GDSP_NONBLOCKING;
void bbdProcess(BBDUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void bbdReset(BBDUnit *u);
int64_t bbdLongest(const BBDUnit *u, int32_t sampleRate);
void bbdProbe(const BBDUnit *u, GDSPDelayProbe *out);

/// PerBandDelay (type 3) and its bank (GDSPDelayBank): DelayPerBand.cpp.
/// The unit owns its initial 3-band bank and borrows a published one.
struct PerBandUnit;
PerBandUnit *perBandCreate(int32_t sampleRate);
void perBandDestroy(PerBandUnit *u);
void perBandUpdate(PerBandUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING;
void perBandBorrow(PerBandUnit *u, GDSPDelayBank *published) GDSP_NONBLOCKING;
void perBandModulate(PerBandUnit *u, const double *row) GDSP_NONBLOCKING;
void perBandProcess(PerBandUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void perBandReset(PerBandUnit *u);
void perBandMarkFresh(PerBandUnit *u) GDSP_NONBLOCKING;
int64_t perBandLongest(const PerBandUnit *u, int32_t sampleRate);
void perBandProbe(const PerBandUnit *u, GDSPDelayProbe *out);
GDSPDelayBank *perBandBankCreate(int32_t bands, int32_t sampleRate);
void perBandBankDestroy(GDSPDelayBank *b);

/// WaveguideDelay (type 5): DelayWaveguide.cpp.
struct WaveguideUnit;
WaveguideUnit *waveguideCreate(int32_t sampleRate);
void waveguideDestroy(WaveguideUnit *u);
void waveguideUpdate(WaveguideUnit *u, const GDSPDelayParams &p) GDSP_NONBLOCKING;
void waveguideModulate(WaveguideUnit *u, const double *row) GDSP_NONBLOCKING;
void waveguideProcess(WaveguideUnit *u, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void waveguideReset(WaveguideUnit *u);
void waveguideMarkFresh(WaveguideUnit *u) GDSP_NONBLOCKING;
int64_t waveguideLongest(const WaveguideUnit *u, int32_t sampleRate);
void waveguideProbe(const WaveguideUnit *u, GDSPDelayProbe *out);
double waveguidePairRoot(double impedance, double ratioA, double ratioB) GDSP_NONBLOCKING;

} // namespace gdsp::delay

struct GDSPDelay {
    int32_t type = GDSP_DELAY_OFF;
    int32_t sampleRate = 44100;
    void *unit = nullptr;  // the type's unit (switch on `type`)
    // The snapEpoch last applied (knob length glide, ruling 14); the first
    // params applied set it without marking the unit fresh.
    bool epochSeen = false;
    uint32_t snapEpoch = 0;
};
