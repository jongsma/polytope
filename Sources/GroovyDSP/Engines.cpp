#include "GroovyDSP.h"
#include "Voices.h"
#include <bit>
#include <cmath>
#include <memory>

namespace {
const gdsp::SlotInfo *slot(int32_t e, int32_t s) {
    auto info = gdsp::engineInfo(e);
    return info && s >= 0 && s < info->slotCount ? &info->slots[s] : nullptr;
}

/// Sanitised copy of the params plus prepared aux; false for unknown engines.
bool prepared(int32_t e, const GDSPParams *p, uint32_t seed, float sr, float *cont, float *aux) {
    auto info = gdsp::engineInfo(e);
    if (!info || !p) { return false; }
    gdsp::sanitizeParams(*info, p->cont, cont);
    return gdsp::voicePrepare(e, cont, p->disc, seed, sr, aux);
}
}

extern "C" int32_t gdsp_slot_count(int32_t e) { auto i = gdsp::engineInfo(e); return i ? i->slotCount : 0; }
extern "C" const char *gdsp_slot_key(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->key : ""; }
extern "C" float gdsp_slot_lower(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->lo : 0; }
extern "C" float gdsp_slot_upper(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->hi : 0; }
extern "C" float gdsp_slot_curve(int32_t e, int32_t s) { auto p = slot(e, s); return p ? p->curve : 1; }
extern "C" int32_t gdsp_slot_is_target(int32_t e, int32_t s) { auto p = slot(e, s); return p && p->target ? 1 : 0; }
extern "C" int32_t gdsp_engine_is_tonal(int32_t e) { auto i = gdsp::engineInfo(e); return i && i->tonal ? 1 : 0; }

extern "C" int32_t gdsp_prepare(int32_t e, const GDSPParams *p, uint32_t seed, int32_t sr, float *aux) {
    if (!aux) { return 0; }
    float cont[GDSP_SYNTH_SLOTS];
    return prepared(e, p, seed, float(sr), cont, aux) ? 1 : 0;
}

namespace {
/// Live params of an unmodulated hit: the base, with the tuned note pitch
/// in Hz at the Tune slot (ruling R2). `noteHz` is the untuned note.
void baseLive(const gdsp::EngineInfo &info, const float *cont, float noteHz, float *live) {
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { live[s] = cont[s]; }
    if (info.tuneSlot >= 0) { live[info.tuneSlot] = gdsp::tunedHz(noteHz, cont[info.tuneSlot]); }
}

/// Ruling R3: no note (<= 0 or NaN) on a tonal engine is the fallback C2;
/// any other tonal note is clamped to a playable range (A1).
float noteOrFallback(const gdsp::EngineInfo &info, float noteHz) {
    return info.tonal ? gdsp::sanitizeNoteHz(noteHz) : noteHz;
}

/// The trigger pitch the voice sees: the note shifted by Tune.
float triggerHz(const gdsp::EngineInfo &info, const float *cont, float noteHz) {
    return info.tuneSlot >= 0 ? gdsp::tunedHz(noteHz, cont[info.tuneSlot]) : noteHz;
}
}

namespace {
/// Renders the unity-gain pre-saturation hit of gdsp_calibrate_seeded and
/// returns its peak and RMS; false for an unknown engine.
bool calibrationStats(int32_t e, const GDSPParams *p, float noteHz, int32_t sr, uint32_t seed,
                      float &peakOut, float &rmsOut) {
    float cont[GDSP_SYNTH_SLOTS], aux[GDSP_AUX_SLOTS], live[GDSP_SYNTH_SLOTS];
    if (!prepared(e, p, seed, float(sr), cont, aux)) { return false; }
    auto info = gdsp::engineInfo(e);
    noteHz = noteOrFallback(*info, noteHz);
    auto v = std::make_unique<gdsp::VoiceSet>();
    gdsp::VoiceInit in;
    in.cont = cont; in.disc = p->disc; in.aux = aux; in.noteHz = triggerHz(*info, cont, noteHz); in.gain = 1.0f;
    in.sr = float(sr); in.seed = seed; in.hitLength = gdsp::hitLength(*info, float(sr));
    gdsp::voiceTrigger(*v, e, in);
    int frames = in.hitLength;
    auto buf = std::make_unique<float[]>(size_t(frames));
    baseLive(*info, cont, noteHz, live);
    gdsp::voicePreSaturation(*v, e, live, buf.get(), frames);
    float peak = 0;
    double sum = 0;
    for (int i = 0; i < frames; ++i) {
        peak = std::fmax(peak, std::fabs(buf[i]));
        sum += double(buf[i]) * double(buf[i]);
    }
    peakOut = peak;
    rmsOut = frames > 0 ? float(std::sqrt(sum / double(frames))) : 0.0f;
    return true;
}
}

extern "C" float gdsp_calibrate_seeded(int32_t e, const GDSPParams *p, float noteHz, int32_t sr,
                                       uint32_t seed) {
    float peak = 0, rms = 0;
    if (!calibrationStats(e, p, noteHz, sr, seed, peak, rms)) { return 1; }
    return peak > 0.0001f ? 1.0f / peak : 1.0f;
}

extern "C" int32_t gdsp_calibrate_stats(int32_t e, const GDSPParams *p, float noteHz, int32_t sr, uint32_t seed,
                                        float *peak, float *rms) {
    float pk = 0, r = 0;
    if (!calibrationStats(e, p, noteHz, sr, seed, pk, r)) { return 0; }
    if (peak) { *peak = pk; }
    if (rms) { *rms = r; }
    return 1;
}

extern "C" uint32_t gdsp_bank_seed(int32_t track, int32_t k) { return gdsp::bankSeed(track, k); }

extern "C" float gdsp_calibrate(int32_t e, const GDSPParams *p, float noteHz, int32_t sr) {
    return gdsp_calibrate_seeded(e, p, noteHz, sr, 0x5EED);
}

extern "C" int32_t gdsp_render_hit(int32_t e, const GDSPParams *p, float noteHz, float gain,
                                   uint32_t seed, int32_t sr, float *out, int32_t frames) {
    float cont[GDSP_SYNTH_SLOTS], aux[GDSP_AUX_SLOTS], live[GDSP_SYNTH_SLOTS];
    if (!out || !prepared(e, p, seed, float(sr), cont, aux)) { return 0; }
    auto info = gdsp::engineInfo(e);
    noteHz = noteOrFallback(*info, noteHz);
    auto v = std::make_unique<gdsp::VoiceSet>();
    gdsp::VoiceInit in;
    in.cont = cont; in.disc = p->disc; in.aux = aux; in.noteHz = triggerHz(*info, cont, noteHz); in.gain = gain;
    in.sr = float(sr); in.seed = seed; in.hitLength = gdsp::hitLength(*info, float(sr));
    gdsp::voiceTrigger(*v, e, in);
    baseLive(*info, cont, noteHz, live);
    int done = 0;
    while (done < frames) {
        int n = frames - done < 512 ? frames - done : 512;
        gdsp::voiceRender(*v, e, live, false, out + done, n);
        done += n;
    }
    return 1;
}

extern "C" void gdsp_debug_rng(uint32_t seed, int32_t stream, int32_t count, float *out) {
    if (!out) { return; }
    gdsp::Rng r = gdsp::streamRng(seed, stream);
    for (int i = 0; i < count; ++i) { out[i] = r.bipolar(); }
}

extern "C" void gdsp_debug_rng_unit(uint32_t seed, int32_t stream, int32_t count, float *out) {
    if (!out) { return; }
    gdsp::Rng r = gdsp::streamRng(seed, stream);
    for (int32_t i = 0; i < count; ++i) { out[i] = r.unit(); }
}

extern "C" int64_t gdsp_debug_fm_half_cycle_mismatches(int32_t stride, int32_t part, int32_t parts) {
    if (parts < 1) { parts = 1; }
    auto ref = [](float phase) {
        const float y = 2 * gdsp::kSwiftPi;
        float p = std::fmod(phase, y);
        float pp = p < 0 ? p + y : p;
        return pp < gdsp::kSwiftPi;
    };
    int64_t bad = 0;
    // Dense sweep near zero, where the playing phases live; it steps through
    // exact multiples and half-multiples of 2 pi in float.
    // Slice `part` of `parts` takes every parts-th index of both loops, so the
    // slices are disjoint and together cover the whole sweep.
    for (int32_t k = -(1 << 23) + part; k <= (1 << 23); k += parts) {
        float phase = float(k) * 0.125f;
        if (gdsp::lowerHalfCycle(phase) != ref(phase)) { ++bad; }
        for (float m = 1; m <= 8; m += 1) {
            float onCycle = (2 * gdsp::kSwiftPi) * float(k) * m;
            if (gdsp::lowerHalfCycle(onCycle) != ref(onCycle)) { ++bad; }
        }
    }
    // Every stride-th bit pattern: negatives, huge values, inf, NaN.
    uint32_t step = stride > 0 ? uint32_t(stride) : 1;
    for (uint64_t b = uint64_t(part) * step; b <= 0xFFFFFFFFull; b += uint64_t(parts) * step) {
        float phase = std::bit_cast<float>(uint32_t(b));
        if (gdsp::lowerHalfCycle(phase) != ref(phase)) { ++bad; }
    }
    return bad;
}

extern "C" float gdsp_debug_pink_peak(uint32_t seed, int32_t stream, int32_t count) {
    return gdsp::pinkPeak(seed, stream, count);
}
