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
constexpr uint32_t kTriggerSeed = 0x5EED;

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
    float noteHz = info->tonal ? cur.noteHz[ni] : 0.0f;
    float gain = e.stemB ? cur.gainDrifted[ni] : cur.gain[ni];
    // The voice keeps the base values (v.params); only its trigger sees the
    // offset on trigger-time slots.
    float trig[GDSP_SYNTH_SLOTS];
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) {
        trig[s] = cont[s];
        if (!row || s >= info->slotCount) { continue; }
        const gdsp::SlotInfo &si = info->slots[s];
        if (si.target && si.atTrigger && row[s] != 0) {
            trig[s] = gdsp::modulated(cont[s], row[s], si.lo, si.hi, si.curve);
        }
    }

    // The trigger pitch: the note shifted by Tune (ruling R2). trig holds
    // Tune in semitones; voices read in.noteHz, never trig[tuneSlot].
    float trigHz = info->tuneSlot >= 0 ? gdsp::tunedHz(noteHz, trig[info->tuneSlot]) : noteHz;

    int i = pickSlot(h);
    auto &v = h->slots[i];
    gdsp::VoiceInit in;
    in.cont = trig; in.disc = params.disc; in.aux = e.stemB ? cur.auxDrifted : cur.aux;
    in.noteHz = trigHz; in.gain = gain; in.sr = h->sampleRate; in.seed = kTriggerSeed;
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
    v.velocity = e.velocity;
    v.trackGain = e.gain;
    v.notePitch = noteHz;       // the untuned note; renderVoice applies live Tune
    for (int s = 0; s < GDSP_SYNTH_SLOTS; ++s) { v.params[s] = cont[s]; }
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
    if (info->tuneSlot >= 0) {
        // live[tuneSlot] holds the modulated Tune in semitones; voices read
        // Hz at that index (ruling R2).
        live[info->tuneSlot] = gdsp::tunedHz(v.notePitch, live[info->tuneSlot]);
        // Latched per voice (B1): once Tune or Detune has been modulated, the
        // voice keeps the fractional length until it ends. An LFO passing
        // exactly 0 for a block would otherwise snap the target to the
        // truncated integer length and back (a pitch blip).
        bool detune = info->detuneSlot >= 0 && row && row[info->detuneSlot] != 0;
        if (row && (row[info->tuneSlot] != 0 || detune)) { v.fractionalLength = true; }
    }

    float *tmp = h->tmp;
    for (int f = 0; f < frames; ++f) { tmp[f] = 0; }
    int start = v.startOffset;
    v.startOffset = 0;
    v.fresh = false;
    int n = frames - start;
    if (n > v.maxLength - v.samplesPlayed) { n = v.maxLength - v.samplesPlayed; }
    float peak = n > 0 ? gdsp::voiceRender(h->voices[i], v.engine, live, v.fractionalLength, tmp + start, n) : 0;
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

extern "C" void gdsp_debug_set_smoothing(GDSPHandle *h, int32_t on) {
    if (h) { h->smoothing = on != 0; }
}
