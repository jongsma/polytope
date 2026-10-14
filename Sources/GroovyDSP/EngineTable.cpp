#include "EngineTable.h"
#include "Waveguide.h"
#include "PitchSweepDrum.h"
#include "DualOscNoise.h"
#include "MetallicPartials.h"
#include "LayeredTransient.h"
#include "KarplusStrong.h"
#include "Modal.h"

namespace gdsp {

namespace {
constexpr EngineInfo kEngines[] = {
    {GDSP_ENGINE_WAVEGUIDE, kWaveguideSlots, WG_SLOT_COUNT, true, WG_PITCH, WG_DETUNE},
    {GDSP_ENGINE_PITCHSWEEP, kPitchSweepSlots, PS_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_DUALOSC, kDualOscSlots, DN_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_METALLIC, kMetallicSlots, MP_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_LAYERED, kLayeredSlots, LT_SLOT_COUNT, false, -1, -1},
    {GDSP_ENGINE_KARPLUS, kKarplusSlots, KS_SLOT_COUNT, true, KS_NOTE, -1},
    {GDSP_ENGINE_MODAL, kModalSlots, MD_SLOT_COUNT, true, MD_BODY_FREQ, -1},
};
}

const EngineInfo *engineInfo(int32_t engine) GDSP_NONBLOCKING {
    for (const auto &e : kEngines) { if (e.id == engine) { return &e; } }
    return nullptr;
}

} // namespace gdsp
