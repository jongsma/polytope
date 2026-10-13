#include "GroovyDSP.h"
#include "Waveguide.h"
#include <memory>

namespace {
using Slot = gdsp::SlotInfo;
const Slot *slot(int32_t e, int32_t s) {
    if (e == GDSP_ENGINE_WAVEGUIDE && s >= 0 && s < gdsp::WG_SLOT_COUNT) return &gdsp::kWaveguideSlots[s];
    return nullptr;
}
}

extern "C" int32_t gdsp_slot_count(int32_t e) { return e == GDSP_ENGINE_WAVEGUIDE ? gdsp::WG_SLOT_COUNT : 0; }
extern "C" const char *gdsp_slot_key(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->key : ""; }
extern "C" float gdsp_slot_lower(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->lo : 0; }
extern "C" float gdsp_slot_upper(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->hi : 0; }
extern "C" float gdsp_slot_curve(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->curve : 1; }
extern "C" int32_t gdsp_engine_is_tonal(int32_t e) { return e == GDSP_ENGINE_WAVEGUIDE ? 1 : 0; }

extern "C" float gdsp_calibrate_seeded(int32_t e, const GDSPParams *p, float noteHz, int32_t sr,
                                       uint32_t seed) {
    if (e != GDSP_ENGINE_WAVEGUIDE || !p) return 1;
    auto v = std::make_unique<gdsp::WaveguideVoice>();
    v->trigger(p->cont, p->disc[0], noteHz, 1.0f, seed, float(sr));
    int frames = gdsp_engine_is_tonal(e) ? sr : sr / 2;
    auto buf = std::make_unique<float[]>(size_t(frames));
    float live[gdsp::WG_SLOT_COUNT];
    for (int s = 0; s < gdsp::WG_SLOT_COUNT; ++s) live[s] = p->cont[s];
    live[gdsp::WG_PITCH] = noteHz;
    v->renderPreSaturation(live, buf.get(), frames);
    float peak = 0;
    for (int i = 0; i < frames; ++i) peak = std::fmax(peak, std::fabs(buf[i]));
    return peak > 0.0001f ? 1.0f / peak : 1.0f;
}

extern "C" float gdsp_calibrate(int32_t e, const GDSPParams *p, float noteHz, int32_t sr) {
    return gdsp_calibrate_seeded(e, p, noteHz, sr, 0x5EED);
}

extern "C" int32_t gdsp_render_hit(int32_t e, const GDSPParams *p, float noteHz, float gain,
                                   uint32_t seed, int32_t sr, float *out, int32_t frames) {
    if (e != GDSP_ENGINE_WAVEGUIDE || !p || !out) return 0;
    auto v = std::make_unique<gdsp::WaveguideVoice>();
    v->trigger(p->cont, p->disc[0], noteHz, gain, seed, float(sr));
    float live[gdsp::WG_SLOT_COUNT];
    for (int s = 0; s < gdsp::WG_SLOT_COUNT; ++s) live[s] = p->cont[s];
    live[gdsp::WG_PITCH] = noteHz;
    int done = 0;
    while (done < frames) {
        int n = frames - done < 512 ? frames - done : 512;
        v->renderBlock(live, false, false, out + done, n);
        done += n;
    }
    return 1;
}
