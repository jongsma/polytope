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

namespace {
constexpr EngineInfo kEngines[] = {
    {GDSP_ENGINE_WAVEGUIDE, kWaveguideSlots, WG_SLOT_COUNT, true, WG_TUNE, WG_DETUNE},
    {GDSP_ENGINE_PITCHSWEEP, kPitchSweepSlots, PS_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_DUALOSC, kDualOscSlots, DN_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_METALLIC, kMetallicSlots, MP_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_LAYERED, kLayeredSlots, LT_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_KARPLUS, kKarplusSlots, KS_SLOT_COUNT, true, KS_TUNE, -1},
    {GDSP_ENGINE_MODAL, kModalSlots, MD_SLOT_COUNT, true, MD_TUNE, -1},
    {GDSP_ENGINE_FM2, kFM2Slots, F2_SLOT_COUNT, true, F2_TUNE, -1},
    {GDSP_ENGINE_FM4, kFM4Slots, F4_SLOT_COUNT, true, F4_TUNE, -1},
    {GDSP_ENGINE_PHASEDIST, kPhaseDistSlots, PD_SLOT_COUNT, true, PD_TUNE, -1},
    {GDSP_ENGINE_VOSIM, kVosimSlots, VO_SLOT_COUNT, true, VO_TUNE, -1},
    {GDSP_ENGINE_PULSAR, kPulsarSlots, PU_SLOT_COUNT, true, PU_TUNE, -1},
    {GDSP_ENGINE_STOCHASTIC, kStochasticSlots, ST_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_SCANNED, kScannedSlots, SC_SLOT_COUNT, true, SC_TUNE, -1},
    {GDSP_ENGINE_QUINDAR, kQuindarSlots, QT_SLOT_COUNT, false, -1, -1},
};
}

const EngineInfo *engineInfo(int32_t engine) GDSP_NONBLOCKING {
    for (const auto &e : kEngines) { if (e.id == engine) { return &e; } }
    return nullptr;
}

} // namespace gdsp
