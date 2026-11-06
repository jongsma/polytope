#include "VoicePool.h"
#include <cstring>

// Streaming voice pool: up to 24 live voices (32 slots so stolen
// voices can fade out), rendered block by block on the audio thread with
// live, LFO-modulated params. See the Task 3 pool rules in the
// realtime-voices plan.

namespace {

constexpr int32_t kStealFade = 88;            // 2 ms
constexpr int32_t kChokeFade = 180;
constexpr float kSilence = 0.0000316f;        // -90 dBFS
constexpr int32_t kSilentRunEnd = 2205;       // 50 ms
constexpr int32_t kEndFade = 64;              // linear end fade at maxLength

/// Seqlock reader. Never loops: a torn read keeps the previous `cur`
/// and is retried next block.
void pullSetup(GDSPHandle *h, gdsp::TrackSlot &t) GDSP_NONBLOCKING {
    uint32_t s0 = t.seq.load(std::memory_order_acquire);
    if ((s0 & 1u) != 0 || s0 == t.lastSeq) { return; }
    std::memcpy(&h->staging, &t.pending, sizeof(GDSPTrackSetup));
    std::atomic_thread_fence(std::memory_order_acquire);
    if (t.seq.load(std::memory_order_relaxed) != s0) { return; }
    std::memcpy(&t.cur, &h->staging, sizeof(GDSPTrackSetup));
    t.lastSeq = s0;
}

/// at: the sample of this block where the fade starts (renderVoice starts
/// it no earlier than the voice's first sample in the block).
void startFade(gdsp::VoiceSlot &v, int32_t len, int32_t at = 0) GDSP_NONBLOCKING {
    // An already-fading voice keeps its ramp (restarting it would jump the
    // level back up). It also ignores a later choke with an earlier offset
    // in the same block: fine, because pass 1 queues chokes in time order.
    if (v.fading) { return; }
    v.fading = true;
    v.fadeLen = len;
    v.fadeLeft = len;
    v.fadeStart = at;
}

int pickSlot(GDSPHandle *h) GDSP_NONBLOCKING {
    int live = 0;
    int oldestLive = -1;
    for (int i = 0; i < GDSP_VOICE_SLOTS; ++i) {
        const auto &v = h->slots[i];
        if (!v.active || v.fading) { continue; }
        ++live;
        if (oldestLive < 0 || v.age < h->slots[oldestLive].age) { oldestLive = i; }
    }
    if (live >= GDSP_LIVE_VOICES && oldestLive >= 0) { startFade(h->slots[oldestLive], kStealFade); }
    int oldestFading = -1;
    for (int i = 0; i < GDSP_VOICE_SLOTS; ++i) {
        const auto &v = h->slots[i];
        if (!v.active) { return i; }
        if (v.fading && (oldestFading < 0 || v.age < h->slots[oldestFading].age)) { oldestFading = i; }
    }
    // Every slot busy: hard-reuse the oldest fading one.
    return oldestFading >= 0 ? oldestFading : 0;
}

/// row: the event track's synth offsets (may be null); rowEngine: the
/// engine its slots were resolved for (ruling J). The row applies only
/// when rowEngine is the engine this trigger plays, else it is ignored.
/// Trigger-time target
/// slots (SlotInfo::atTrigger, B2 ruling H) take their offset here; every
/// other slot, structural parts included (plan ruling 2), starts from base.
void handleTrigger(GDSPHandle *h, const GDSPEvent &e, const double *row, int32_t rowEngine,
                   int32_t frames) GDSP_NONBLOCKING {
    const GDSPTrackSetup &cur = h->tracks[e.track].cur;
    const gdsp::EngineInfo *info = gdsp::engineInfo(cur.engine);
    if (!info) { return; }                     // NONE / unknown ignores triggers
    if (rowEngine != cur.engine) { row = nullptr; }
    const GDSPParams &params = e.stemB ? cur.drifted : cur.base;
    // Ruling R3: no note (noteIndex < 0) plays the fallback note C2, with
    // C2's calibrated gain.
    int ni = e.noteIndex < 0 ? gdsp::kFallbackNoteIndex
                             : (e.noteIndex >= GDSP_NOTE_COUNT ? GDSP_NOTE_COUNT - 1 : e.noteIndex);
    float cont[GDSP_SYNTH_SLOTS];
    gdsp::sanitizeParams(*info, params.cont, cont);
    // A1: a non-finite or out-of-range published note plays a sane pitch.
    float noteHz = info->tonal ? gdsp::sanitizeNoteHz(cur.noteHz[ni]) : 0.0f;
    float gain = e.stemB ? cur.gainDrifted[ni] : cur.gain[ni];
    // Per-hit noise (A8): this trigger takes seed k of the track's bank,
    // with that seed's aux and level scale on top of the calibrated gain.
    // A non-finite or <= 0 scale marks a seed the setup never prepared (a
    // hand-built setup): it plays at scale 1 with the seed-0 aux.
    int32_t k = int32_t(h->hitCounter[e.track]++ % uint32_t(GDSP_SEED_BANK));
#if defined(GDSP_DEBUG_PROBES)
    if (h->pinnedSeed >= 0 && h->pinnedSeed < GDSP_SEED_BANK) { k = h->pinnedSeed; }
#endif
    const uint32_t seed = gdsp::bankSeed(e.track, k);
    const float *aux = e.stemB ? cur.auxDrifted : cur.aux;
    {
        const float scale = e.stemB ? cur.seedScaleDrifted[k] : cur.seedScale[k];
        if (k > 0 && std::isfinite(scale) && scale > 0) {
            gain = gain * scale;
            aux = e.stemB ? cur.auxSeedsDrifted[k - 1] : cur.auxSeeds[k - 1];
        }
    }
    // The voice keeps the base values (v.params); only its trigger sees the
    // offset on trigger-time slots. Envelopes add their level at the hit's
    // own sample (ruling 8: the whole block's levels are already filled).
    const int32_t at = e.offset < 0 ? 0 : (e.offset >= frames ? frames - 1 : e.offset);
    const bool env = h->env.routesVoice(e.track, cur.engine);
    float trig[GDSP_SYNTH_SLOTS];
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
        trig[s] = cont[s];
        if ((!row && !env) || s >= info->slotCount) { continue; }
        const gdsp::SlotInfo &si = info->slots[s];
        if (!si.target || !si.atTrigger) { continue; }
        double off = row ? row[s] : 0.0;
        if (env) { off += h->env.synthOffset(e.track, cur.engine, s, at); }
        if (off != 0) { trig[s] = gdsp::modulated(cont[s], off, si.lo, si.hi, si.curve); }
    }

    // The trigger pitch: the note shifted by Tune (ruling R2). trig holds
    // Tune in semitones; voices read in.noteHz, never trig[tuneSlot].
    float trigHz = info->tuneSlot >= 0 ? gdsp::tunedHz(noteHz, trig[info->tuneSlot]) : noteHz;

    int i = pickSlot(h);
    auto &v = h->slots[i];
    gdsp::VoiceInit in;
    in.cont = trig; in.disc = params.disc; in.aux = aux;
    in.noteHz = trigHz; in.gain = gain; in.sr = h->sampleRate; in.seed = seed;
    in.hitLength = gdsp::hitLength(*info, h->sampleRate); in.smooth = h->smoothing;
    gdsp::voiceTrigger(h->voices[i], cur.engine, in);
    v.active = true;
    v.fading = false;
    v.fadeLen = v.fadeLeft = 0;
    v.fadeStart = 0;
    v.stemB = e.stemB != 0;
    v.track = e.track;
    v.engine = cur.engine;
    v.age = ++h->ageCounter;
    v.silentRun = 0;
    v.samplesPlayed = 0;
    v.fractionalLength = false;
    v.maxLength = in.hitLength;
    v.startOffset = e.offset < 0 ? 0 : (e.offset >= frames ? frames - 1 : e.offset);
    v.fresh = true;
    v.panRole = e.panRole < 0 ? -1 : (e.panRole > 0 ? 1 : 0);
    v.pan = e.pan;
    v.velocity = gdsp::velocityGain(e.velocity);   // once per hit
    v.trackGain = e.gain;
    v.notePitch = noteHz;       // the untuned note; renderVoice applies live Tune
    v.hasPrev = false;
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { v.params[s] = cont[s]; }
#if defined(GDSP_DEBUG_PROBES)
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { v.trigValue[s] = trig[s]; }
#endif
}

/// Debug trace of one voiceRender call (the traced slot's live value).
void traceCall(GDSPHandle *h, gdsp::VoiceSlot &v, int32_t at, const float *live) GDSP_NONBLOCKING {
#if defined(GDSP_DEBUG_PROBES)
    if (h->traceSlot < 0 || h->traceSlot >= GDSP_SYNTH_SLOTS) { return; }
    if (v.traceCount < gdsp::VoiceSlot::kTraceMax) {
        v.traceStart[v.traceCount] = at;
        v.traceValue[v.traceCount] = live[h->traceSlot];
        ++v.traceCount;
    }
#else
    (void)h; (void)v; (void)at; (void)live;
#endif
}

/// row / rowEngine as in handleTrigger: a voice of another engine than
/// the row was resolved for (still ringing after a switch) renders
/// unmodulated.
void renderVoice(GDSPHandle *h, int i, const double *row, int32_t rowEngine, const GDSPMixRamp *ramp,
                 int32_t frames) GDSP_NONBLOCKING {
    auto &v = h->slots[i];
    const GDSPTrackSetup &cur = h->tracks[v.track].cur;
    const gdsp::EngineInfo *info = gdsp::engineInfo(v.engine);
    if (!info) { v.active = false; return; }
    if (rowEngine != v.engine) { row = nullptr; }
    if (cur.engine == v.engine) {
        gdsp::sanitizeParams(*info, v.stemB ? cur.drifted.cont : cur.base.cont, v.params);
    }

    float live[GDSP_SYNTH_SLOTS];
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
        if (s >= info->slotCount) { live[s] = 0; continue; }
        const auto &si = info->slots[s];
        double off = row && si.target ? row[s] : 0.0;
        live[s] = gdsp::modulated(v.params[s], off, si.lo, si.hi, si.curve);
    }
    float tuneSemis = 0;
    if (info->tuneSlot >= 0) {
        // live[tuneSlot] holds the modulated Tune in semitones; voices read
        // Hz at that index (ruling R2).
        tuneSemis = live[info->tuneSlot];
        live[info->tuneSlot] = gdsp::tunedHz(v.notePitch, live[info->tuneSlot]);
        // Latched per voice (B1): once Tune or Detune has been modulated, the
        // voice keeps the fractional length until it ends. An LFO passing
        // exactly 0 for a block would otherwise snap the target to the
        // truncated integer length and back (a pitch blip).
        // Only target slots take the row (A1), as live[] above.
        bool detune = info->detuneSlot >= 0 && row && info->slots[info->detuneSlot].target
            && row[info->detuneSlot] != 0;
        bool tune = row && info->slots[info->tuneSlot].target && row[info->tuneSlot] != 0;
        if (tune || detune) { v.fractionalLength = true; }
    }

    float *tmp = h->tmp;
    for (int f = 0; f < frames; ++f) { tmp[f] = 0; }
    int start = v.startOffset;
    v.startOffset = 0;
    v.fresh = false;
    int n = frames - start;
    if (n > v.maxLength - v.samplesPlayed) { n = v.maxLength - v.samplesPlayed; }
#if defined(GDSP_DEBUG_PROBES)
    v.traceCount = 0;
    v.traceEnd = n > 0 ? start + n : start;
#endif
    float peak = 0;
    const gdsp::EnvBank &env = h->env;
    if (n > 0 && env.routesVoice(v.track, v.engine)) {
        // Envelope path (rulings 6, 7): sub-blocks of at most 32 samples
        // cut at envelope triggers; each takes the envelope level at its
        // last sample, and the voice's Smoother ramps between them. The
        // block's own change (LFO, knob) is interpolated across the
        // sub-blocks from the previous block's values, so it ramps over the
        // whole block exactly as on the single-call path: unrouted slots
        // in the value space the Smoother ramps in, routed slots in offset
        // space under the envelope.
        bool routed[GDSP_SYNTH_SLOTS] = {};
        for (int r = 0; r < env.synthCount; ++r) {
            const auto &rt = env.synth[r];
            if (rt.track == v.track && rt.engine == v.engine && rt.slot < info->slotCount
                && info->slots[rt.slot].target) {
                routed[rt.slot] = true;
            }
        }
        const bool hp = v.hasPrev;
        float cur[GDSP_SYNTH_SLOTS];
        float semis = tuneSemis;
        const int end = start + n;
        int a = start;
        while (a < end) {
            const int b = env.nextCut(a, end);
            const bool last = b >= end;
            const double frac = double(b - start) / double(n);
            for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
                if (s >= info->slotCount) { cur[s] = 0; continue; }
                if (!routed[s]) {
                    cur[s] = (hp && !last)
                        ? float(double(v.prevLive[s]) + (double(live[s]) - double(v.prevLive[s])) * frac)
                        : live[s];
                    continue;
                }
                const auto &si = info->slots[s];
                const double rowNow = row ? row[s] : 0.0;
                double off = (hp && !last) ? v.prevRow[s] + (rowNow - v.prevRow[s]) * frac : rowNow;
                off += env.synthOffset(v.track, v.engine, s, b - 1);
                cur[s] = gdsp::modulated(v.params[s], off, si.lo, si.hi, si.curve);
            }
            if (info->tuneSlot >= 0) {
                const int ts = info->tuneSlot;
                // The Tune slot holds semitones until here (ruling R2).
                if (routed[ts]) {
                    semis = cur[ts];
                    cur[ts] = gdsp::tunedHz(v.notePitch, cur[ts]);
                } else {
                    semis = (hp && !last)
                        ? float(double(v.prevTuneSemis) + (double(tuneSemis) - double(v.prevTuneSemis)) * frac)
                        : tuneSemis;
                }
                bool moved = (row && info->slots[ts].target && row[ts] != 0)
                    || (routed[ts] && env.synthOffset(v.track, v.engine, ts, b - 1) != 0);
                const int ds = info->detuneSlot;
                if (ds >= 0) {
                    moved = moved || (row && info->slots[ds].target && row[ds] != 0)
                        || (routed[ds] && env.synthOffset(v.track, v.engine, ds, b - 1) != 0);
                }
                if (moved) { v.fractionalLength = true; }
            }
#if defined(GDSP_DEBUG_PROBES)
            if (h->traceSlot >= 0 && h->traceSlot == info->tuneSlot) {
                // Trace Tune in semitones, as the knob shows it.
                float tmpLive[GDSP_SYNTH_SLOTS];
                for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { tmpLive[s] = cur[s]; }
                tmpLive[info->tuneSlot] = semis;
                traceCall(h, v, a, tmpLive);
            } else {
                traceCall(h, v, a, cur);
            }
#endif
            const float p = gdsp::voiceRender(h->voices[i], v.engine, cur, v.fractionalLength, tmp + a, b - a);
            if (p > peak) { peak = p; }
            a = b;
        }
        for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
            v.prevLive[s] = cur[s];
            v.prevRow[s] = row ? row[s] : 0.0;
        }
        v.prevTuneSemis = semis;
        v.hasPrev = true;
    } else if (n > 0) {
#if defined(GDSP_DEBUG_PROBES)
        if (h->traceSlot >= 0 && h->traceSlot == info->tuneSlot) {
            float tmpLive[GDSP_SYNTH_SLOTS];
            for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { tmpLive[s] = live[s]; }
            tmpLive[info->tuneSlot] = tuneSemis;
            traceCall(h, v, start, tmpLive);
        } else {
            traceCall(h, v, start, live);
        }
#endif
        peak = gdsp::voiceRender(h->voices[i], v.engine, live, v.fractionalLength, tmp + start, n);
        for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
            v.prevLive[s] = live[s];
            v.prevRow[s] = row ? row[s] : 0.0;
        }
        v.prevTuneSemis = tuneSemis;
        v.hasPrev = true;
    }
    if (n > 0) {
        // Sample-aligned end fade over the last kEndFade samples before
        // maxLength: no click at the cut.
        int32_t fadeFrom = v.maxLength - kEndFade;
        for (int k = 0; k < n; ++k) {
            int32_t j = v.samplesPlayed + k;
            if (j >= fadeFrom) { tmp[start + k] *= float(v.maxLength - j) / float(kEndFade); }
        }
        v.samplesPlayed += n;
        v.silentRun = peak < kSilence ? v.silentRun + n : 0;
    }
    bool ended = v.samplesPlayed >= v.maxLength || v.silentRun >= kSilentRunEnd;

    if (v.fading) {
        // The fade starts at its sample in this block (a choke's offset,
        // block start for a steal), but never before the voice's first
        // sample in the block: a voice triggered later in the block than
        // the choke fades from its trigger offset. Samples before the
        // fade start are untouched.
        int fadeFrom = v.fadeStart > start ? v.fadeStart : start;
        v.fadeStart = 0;
        float inv = 1.0f / float(v.fadeLen);
        for (int f = fadeFrom; f < frames; ++f) {
            if (v.fadeLeft > 0) {
                tmp[f] *= float(v.fadeLeft) * inv;
                --v.fadeLeft;
            } else {
                tmp[f] = 0;
            }
        }
        if (v.fadeLeft <= 0) { ended = true; }
    }

    float *L = h->out[v.track][0];
    float *R = h->out[v.track][1];
    if (ramp && ramp->active) {
        float invN = 1.0f / float(frames);
        float role = float(v.panRole);
        for (int f = 0; f < frames; ++f) {
            float x = float(f) * invN;
            float g = v.velocity * (ramp->gain0 + (ramp->gain1 - ramp->gain0) * x);
            float delta = v.panRole == GDSP_PAN_SINGLE
                ? ramp->pan0 + (ramp->pan1 - ramp->pan0) * x
                : role * (ramp->spread0 + (ramp->spread1 - ramp->spread0) * x);
            float p = v.pan + delta;
            p = p < -1 ? -1 : (p > 1 ? 1 : p);
            float s = tmp[f] * g;
            L[f] += s * (1 - p < 1 ? 1 - p : 1);
            R[f] += s * (1 + p < 1 ? 1 + p : 1);
        }
    } else {
        float g = v.velocity * v.trackGain;
        float p = v.pan < -1 ? -1 : (v.pan > 1 ? 1 : v.pan);
        float gl = g * (1 - p < 1 ? 1 - p : 1);
        float gr = g * (1 + p < 1 ? 1 + p : 1);
        for (int f = 0; f < frames; ++f) {
            L[f] += tmp[f] * gl;
            R[f] += tmp[f] * gr;
        }
    }

    if (ended) {
        v.active = false;
        v.fading = false;
    }
}

} // namespace

extern "C" GDSPHandle *gdsp_create(int32_t sampleRate) {
    auto *h = new GDSPHandle();
    h->sampleRate = float(sampleRate > 0 ? sampleRate : 44100);
    return h;
}

extern "C" void gdsp_destroy(GDSPHandle *h) { delete h; }

extern "C" void gdsp_publish_track(GDSPHandle *h, int32_t track, const GDSPTrackSetup *setup) {
    if (!h || !setup || track < 0 || track >= GDSP_MAX_TRACKS) { return; }
    auto &t = h->tracks[track];
    uint32_t s = t.seq.load(std::memory_order_relaxed);
    t.seq.store(s + 1, std::memory_order_relaxed);          // odd: write in progress
    std::atomic_thread_fence(std::memory_order_release);
    std::memcpy(&t.pending, setup, sizeof(GDSPTrackSetup));
    t.seq.store(s + 2, std::memory_order_release);          // even: stable
}

extern "C" void gdsp_reset(GDSPHandle *h) {
    if (!h) { return; }
    for (auto &v : h->slots) { v.active = false; v.fading = false; }
    for (auto &c : h->hitCounter) { c = 0; }
    h->env.reset();
}

extern "C" void gdsp_render(GDSPHandle *h, const GDSPEvent *events, int32_t eventCount,
                            const double *synthOffsets, int32_t offsetStride,
                            const int32_t *offsetEngines,
                            const GDSPMixRamp *ramps, int32_t frames) GDSP_NONBLOCKING {
    if (!h) { return; }
    if (frames < 0) { frames = 0; }
    if (frames > GDSP_MAX_FRAMES) { frames = GDSP_MAX_FRAMES; }
    for (int t = 0; t < GDSP_MAX_TRACKS; ++t) {
        for (int c = 0; c < 2; ++c) {
            float *o = h->out[t][c];
            for (int f = 0; f < frames; ++f) { o[f] = 0; }
        }
    }
    if (frames == 0) { return; }

    for (auto &t : h->tracks) { pullSetup(h, t); }

    int n = events ? eventCount : 0;
    if (n < 0) { n = 0; }
    if (n > GDSP_MAX_EVENTS) { n = GDSP_MAX_EVENTS; }
    for (int k = 0; k < n; ++k) {
        const GDSPEvent &e = events[k];
        if (e.type == GDSP_EVENT_PASS) {
            // A master pass starts (A8): later triggers in this list take
            // the new pass's seeds, earlier ones kept the old pass's.
            for (auto &c : h->hitCounter) { c = 0; }
            continue;
        }
        if (e.track < 0 || e.track >= GDSP_MAX_TRACKS) { continue; }
        if (e.type == GDSP_EVENT_CHOKE) {
            // The fade starts at the choke's offset, or at the voice's
            // trigger offset if it starts later in this block. stemB on a
            // choke: spare voices triggered in this block at or after the
            // choke's offset (same-step hits both play). Without stemB
            // (lower track wins) such a voice has produced no sample yet,
            // so it is cut outright: no attack leaks, and nothing clicks.
            int32_t at = e.offset < 0 ? 0 : (e.offset >= frames ? frames - 1 : e.offset);
            for (auto &v : h->slots) {
                if (!v.active || v.track != e.track) { continue; }
                if (v.fresh && v.startOffset >= at) {
                    if (e.stemB) { continue; }
                    v.active = false;
                    v.fading = false;
                    continue;
                }
                startFade(v, kChokeFade, at);
            }
        } else if (e.type == GDSP_EVENT_TRIGGER) {
            const double *row = synthOffsets ? synthOffsets + ptrdiff_t(e.track) * offsetStride : nullptr;
            int32_t rowEngine = offsetEngines ? offsetEngines[e.track] : int32_t(GDSP_ENGINE_NONE);
            handleTrigger(h, e, row, rowEngine, frames);
        }
    }

    for (int i = 0; i < GDSP_VOICE_SLOTS; ++i) {
        if (!h->slots[i].active) { continue; }
        int track = h->slots[i].track;
        const double *row = synthOffsets ? synthOffsets + ptrdiff_t(track) * offsetStride : nullptr;
        int32_t rowEngine = offsetEngines ? offsetEngines[track] : int32_t(GDSP_ENGINE_NONE);
        renderVoice(h, i, row, rowEngine, ramps ? &ramps[track] : nullptr, frames);
    }
}

extern "C" const float *gdsp_track_output(const GDSPHandle *h, int32_t track,
                                          int32_t channel) GDSP_NONBLOCKING {
    if (!h || track < 0 || track >= GDSP_MAX_TRACKS || channel < 0 || channel > 1) { return nullptr; }
    return h->out[track][channel];
}

extern "C" int32_t gdsp_active_voices(const GDSPHandle *h) GDSP_NONBLOCKING {
    if (!h) { return 0; }
    int32_t n = 0;
    for (const auto &v : h->slots) { n += v.active ? 1 : 0; }
    return n;
}

extern "C" float gdsp_debug_voice_length(const GDSPHandle *h, int32_t voiceSlot) {
    if (!h || voiceSlot < 0 || voiceSlot >= GDSP_VOICE_SLOTS) { return 0; }
    switch (h->slots[voiceSlot].engine) {
    case GDSP_ENGINE_KARPLUS: return h->voices[voiceSlot].ks.length;
    case GDSP_ENGINE_WAVEGUIDE: return h->voices[voiceSlot].wg.length;
    case GDSP_ENGINE_PITCHSWEEP:
        return h->voices[voiceSlot].ps.additive ? 0.0f : float(h->voices[voiceSlot].ps.ksDelay);
    default: return 0;
    }
}

extern "C" int32_t gdsp_debug_voice_track(const GDSPHandle *h, int32_t voiceSlot) {
    if (!h || voiceSlot < 0 || voiceSlot >= GDSP_VOICE_SLOTS) { return -1; }
    return h->slots[voiceSlot].active ? h->slots[voiceSlot].track : -1;
}

extern "C" int32_t gdsp_debug_live_voices(const GDSPHandle *h) {
    if (!h) { return 0; }
    int32_t n = 0;
    for (const auto &v : h->slots) { n += (v.active && !v.fading) ? 1 : 0; }
    return n;
}

extern "C" void gdsp_debug_trace_slot(GDSPHandle *h, int32_t slot) {
    if (h) { h->traceSlot = slot; }
}

extern "C" int32_t gdsp_debug_voice_trace(const GDSPHandle *h, int32_t voiceSlot, int32_t *starts, float *values,
                                          int32_t max) {
#if defined(GDSP_DEBUG_PROBES)
    if (!h || voiceSlot < 0 || voiceSlot >= GDSP_VOICE_SLOTS || max < 0) { return 0; }
    const auto &v = h->slots[voiceSlot];
    int32_t n = v.traceCount < max ? v.traceCount : max;
    for (int32_t i = 0; i < n; ++i) {
        if (starts) { starts[i] = v.traceStart[i]; }
        if (values) { values[i] = v.traceValue[i]; }
    }
    if (starts && n < max) { starts[n] = v.traceEnd; }
    return n;
#else
    (void)h; (void)voiceSlot; (void)starts; (void)values; (void)max;
    return 0;
#endif
}

extern "C" float gdsp_debug_voice_trigger_value(const GDSPHandle *h, int32_t voiceSlot, int32_t slot) {
#if defined(GDSP_DEBUG_PROBES)
    if (!h || voiceSlot < 0 || voiceSlot >= GDSP_VOICE_SLOTS || slot < 0 || slot >= GDSP_SYNTH_SLOTS) {
        return NAN;
    }
    return h->slots[voiceSlot].trigValue[slot];
#else
    (void)h; (void)voiceSlot; (void)slot;
    return NAN;
#endif
}

extern "C" void gdsp_debug_set_smoothing(GDSPHandle *h, int32_t on) {
    if (h) { h->smoothing = on != 0; }
}

extern "C" void gdsp_debug_pin_seed(GDSPHandle *h, int32_t k) {
#if defined(GDSP_DEBUG_PROBES)
    if (h) { h->pinnedSeed = k >= 0 && k < GDSP_SEED_BANK ? k : -1; }
#else
    (void)h; (void)k;
#endif
}
