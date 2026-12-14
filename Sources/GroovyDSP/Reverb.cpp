#include "Reverb.h"

using namespace gdsp;
using namespace gdsp::reverb;

// The reverb frame: the C API and the type dispatch. Every type's unit
// lives in its own Reverb<Type>.cpp. All six types are ported; create
// returns NULL only for type Off (0) or an out-of-range type, which the
// lane treats as no reverb.

extern "C" GDSPReverb *gdsp_reverb_create(int32_t type, int32_t sampleRate) {
    const int32_t sr = clampRate(sampleRate);
    void *unit = nullptr;
    switch (type) {
    case GDSP_REVERB_FDN: unit = fdnCreate(sr); break;
    case GDSP_REVERB_SPRING: unit = springCreate(sr); break;
    case GDSP_REVERB_DIFFUSION: unit = diffusionCreate(sr); break;
    case GDSP_REVERB_GRANULAR: unit = granularCreate(sr); break;
    case GDSP_REVERB_PLATE: unit = plateCreate(sr); break;
    case GDSP_REVERB_MODAL: unit = modalCreate(sr); break;
    default: return nullptr;
    }
    auto *r = new GDSPReverb();
    r->type = type;
    r->sampleRate = sr;
    r->unit = unit;
    return r;
}

extern "C" void gdsp_reverb_destroy(GDSPReverb *r) {
    if (!r) { return; }
    switch (r->type) {
    case GDSP_REVERB_FDN: fdnDestroy(static_cast<FDNUnit *>(r->unit)); break;
    case GDSP_REVERB_SPRING: springDestroy(static_cast<SpringUnit *>(r->unit)); break;
    case GDSP_REVERB_DIFFUSION: diffusionDestroy(static_cast<DiffusionUnit *>(r->unit)); break;
    case GDSP_REVERB_GRANULAR: granularDestroy(static_cast<GranularUnit *>(r->unit)); break;
    case GDSP_REVERB_PLATE: plateDestroy(static_cast<PlateUnit *>(r->unit)); break;
    case GDSP_REVERB_MODAL: modalDestroy(static_cast<ModalUnit *>(r->unit)); break;
    default: break;
    }
    delete r;
}

extern "C" int32_t gdsp_reverb_type(const GDSPReverb *r) { return r ? r->type : GDSP_REVERB_OFF; }

extern "C" void gdsp_reverb_update(GDSPReverb *r, const GDSPReverbParams *p) GDSP_NONBLOCKING {
    // Nothing applied for a nil-params config or another type's struct.
    if (!r || !p || p->hasParams == 0 || p->type != r->type) { return; }
    // A new snapEpoch (Play, a load) marks the unit fresh (ruling 14).
    if (!r->epochSeen) {
        r->epochSeen = true;
    } else if (p->snapEpoch != r->snapEpoch) {
        switch (r->type) {
        case GDSP_REVERB_FDN: fdnMarkFresh(static_cast<FDNUnit *>(r->unit)); break;
        case GDSP_REVERB_SPRING: springMarkFresh(static_cast<SpringUnit *>(r->unit)); break;
        case GDSP_REVERB_DIFFUSION: diffusionMarkFresh(static_cast<DiffusionUnit *>(r->unit)); break;
        case GDSP_REVERB_PLATE: plateMarkFresh(static_cast<PlateUnit *>(r->unit)); break;
        default: break;
        }
    }
    r->snapEpoch = p->snapEpoch;
    switch (r->type) {
    case GDSP_REVERB_FDN: fdnUpdate(static_cast<FDNUnit *>(r->unit), *p); break;
    case GDSP_REVERB_SPRING: springUpdate(static_cast<SpringUnit *>(r->unit), *p); break;
    case GDSP_REVERB_DIFFUSION: diffusionUpdate(static_cast<DiffusionUnit *>(r->unit), *p); break;
    case GDSP_REVERB_GRANULAR: granularUpdate(static_cast<GranularUnit *>(r->unit), *p); break;
    case GDSP_REVERB_PLATE: plateUpdate(static_cast<PlateUnit *>(r->unit), *p); break;
    case GDSP_REVERB_MODAL: modalUpdate(static_cast<ModalUnit *>(r->unit), *p); break;
    default: break;
    }
}

extern "C" void gdsp_reverb_modulate(GDSPReverb *r, const double *modRow) GDSP_NONBLOCKING {
    if (!r) { return; }
    switch (r->type) {
    case GDSP_REVERB_FDN: fdnModulate(static_cast<FDNUnit *>(r->unit), modRow); break;
    case GDSP_REVERB_SPRING: springModulate(static_cast<SpringUnit *>(r->unit), modRow); break;
    case GDSP_REVERB_DIFFUSION: diffusionModulate(static_cast<DiffusionUnit *>(r->unit), modRow); break;
    case GDSP_REVERB_GRANULAR: granularModulate(static_cast<GranularUnit *>(r->unit), modRow); break;
    case GDSP_REVERB_PLATE: plateModulate(static_cast<PlateUnit *>(r->unit), modRow); break;
    case GDSP_REVERB_MODAL: modalModulate(static_cast<ModalUnit *>(r->unit), modRow); break;
    default: break;
    }
}

extern "C" void gdsp_reverb_process(GDSPReverb *r, float *left, float *right, int32_t frames) GDSP_NONBLOCKING {
    if (!r || !left || !right) { return; }
    // A zero-frame call still runs the block-rate work, as Swift's process does.
    const int32_t n = frames > 0 ? frames : 0;
    switch (r->type) {
    case GDSP_REVERB_FDN: fdnProcess(static_cast<FDNUnit *>(r->unit), left, right, n); break;
    case GDSP_REVERB_SPRING: springProcess(static_cast<SpringUnit *>(r->unit), left, right, n); break;
    case GDSP_REVERB_DIFFUSION: diffusionProcess(static_cast<DiffusionUnit *>(r->unit), left, right, n); break;
    case GDSP_REVERB_GRANULAR: granularProcess(static_cast<GranularUnit *>(r->unit), left, right, n); break;
    case GDSP_REVERB_PLATE: plateProcess(static_cast<PlateUnit *>(r->unit), left, right, n); break;
    case GDSP_REVERB_MODAL: modalProcess(static_cast<ModalUnit *>(r->unit), left, right, n); break;
    default: break;
    }
}

extern "C" void gdsp_reverb_reset(GDSPReverb *r) {
    if (!r) { return; }
    switch (r->type) {
    case GDSP_REVERB_FDN: fdnReset(static_cast<FDNUnit *>(r->unit)); break;
    case GDSP_REVERB_SPRING: springReset(static_cast<SpringUnit *>(r->unit)); break;
    case GDSP_REVERB_DIFFUSION: diffusionReset(static_cast<DiffusionUnit *>(r->unit)); break;
    case GDSP_REVERB_GRANULAR: granularReset(static_cast<GranularUnit *>(r->unit)); break;
    case GDSP_REVERB_PLATE: plateReset(static_cast<PlateUnit *>(r->unit)); break;
    case GDSP_REVERB_MODAL: modalReset(static_cast<ModalUnit *>(r->unit)); break;
    default: break;
    }
}

extern "C" int32_t gdsp_reverb_predelay_samples(const GDSPReverb *r, int32_t /* sampleRate */) {
    if (!r) { return 0; }
    switch (r->type) {
    // The unit's own (clamped) rate, as gdsp_delay_longest_samples.
    case GDSP_REVERB_FDN: return fdnPredelaySamples(static_cast<const FDNUnit *>(r->unit), r->sampleRate);
    default: return 0;
    }
}

extern "C" void gdsp_reverb_probe(const GDSPReverb *r, GDSPReverbProbe *out) {
    if (!out) { return; }
    *out = GDSPReverbProbe{};
    if (!r) { return; }
    out->type = r->type;
    switch (r->type) {
    case GDSP_REVERB_FDN: fdnProbe(static_cast<const FDNUnit *>(r->unit), out); break;
    case GDSP_REVERB_SPRING: springProbe(static_cast<const SpringUnit *>(r->unit), out); break;
    case GDSP_REVERB_DIFFUSION: diffusionProbe(static_cast<const DiffusionUnit *>(r->unit), out); break;
    case GDSP_REVERB_GRANULAR: granularProbe(static_cast<const GranularUnit *>(r->unit), out); break;
    case GDSP_REVERB_PLATE: plateProbe(static_cast<const PlateUnit *>(r->unit), out); break;
    case GDSP_REVERB_MODAL: modalProbe(static_cast<const ModalUnit *>(r->unit), out); break;
    default: break;
    }
}

extern "C" float gdsp_reverb_spring_drive_makeup(float drive) GDSP_NONBLOCKING {
    return springDriveMakeup(drive);
}

extern "C" void gdsp_reverb_spring_rotation(float bounce, float out[3]) {
    if (!out) { return; }
    springRotation(bounce, out);
}

extern "C" int32_t gdsp_reverb_modal_ratios(int32_t preset, float out[12]) {
    if (!out) { return 0; }
    return modalRatios(preset, out);
}

extern "C" void gdsp_reverb_modal_bandpass(float center, float bandwidth, float sampleRate, float out[5]) {
    if (!out) { return; }
    modalBandpass(center, bandwidth, sampleRate, out);
}

extern "C" int32_t gdsp_reverb_modal_mode_gains(const GDSPReverb *r, float out[12]) {
    if (!r || !out || r->type != GDSP_REVERB_MODAL) { return 0; }
    return modalModeGains(static_cast<const ModalUnit *>(r->unit), out);
}

extern "C" float gdsp_reverb_diffusion_mod_sin(float phase) GDSP_NONBLOCKING {
    return diffusionModSin(phase);
}
