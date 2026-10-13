#include "VoicePool.h"
#include <cstring>

// Streaming voice pool: up to 24 live Waveguide voices (32 slots so stolen
// voices can fade out), rendered block by block on the audio thread with
// live, LFO-modulated params. See the Task 3 pool rules in the
// realtime-voices plan.

namespace {

constexpr int32_t kStealFade = 88;            // 2 ms
constexpr int32_t kChokeFade = 180;
constexpr float kSilence = 0.0000316f;        // -90 dBFS
constexpr int32_t kSilentRunEnd = 2205;       // 50 ms
constexpr int32_t kMaxLengthTonal = 44100;
constexpr int32_t kMaxLengthPercussion = 22050;
constexpr int32_t kEndFade = 64;              // == Const.trimFadeLength
constexpr uint32_t kTriggerSeed = 0x5EED;     // == calibration seed

bool isTonal(int32_t engine) GDSP_NONBLOCKING { return engine == GDSP_ENGINE_WAVEGUIDE; }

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

void startFade(gdsp::VoiceSlot &v, int32_t len) GDSP_NONBLOCKING {
    // An already-fading voice keeps its ramp (restarting it would jump the
    // level back up).
    if (v.fading) { return; }
    v.fading = true;
    v.fadeLen = len;
    v.fadeLeft = len;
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

void handleTrigger(GDSPHandle *h, const GDSPEvent &e, int32_t frames) GDSP_NONBLOCKING {
    const GDSPTrackSetup &cur = h->tracks[e.track].cur;
    if (cur.engine != GDSP_ENGINE_WAVEGUIDE) { return; }   // NONE (or unknown) ignores triggers
    const GDSPParams &params = e.stemB ? cur.drifted : cur.base;
    int ni = e.noteIndex < 0 ? 0 : (e.noteIndex >= GDSP_NOTE_COUNT ? GDSP_NOTE_COUNT - 1 : e.noteIndex);
    float noteHz = e.noteIndex >= 0 ? cur.noteHz[ni] : params.cont[gdsp::WG_PITCH];
    float gain = e.stemB ? cur.gainDrifted[ni] : cur.gain[ni];

    int i = pickSlot(h);
    auto &v = h->slots[i];
    h->voices[i].trigger(params.cont, params.disc[0], noteHz, gain, kTriggerSeed, h->sampleRate);
    v.active = true;
    v.fading = false;
    v.fadeLen = v.fadeLeft = 0;
    v.stemB = e.stemB != 0;
    v.track = e.track;
    v.engine = cur.engine;
    v.age = ++h->ageCounter;
    v.silentRun = 0;
    v.samplesPlayed = 0;
    v.fractionalLength = false;
    v.maxLength = isTonal(cur.engine) ? kMaxLengthTonal : kMaxLengthPercussion;
    v.startOffset = e.offset < 0 ? 0 : (e.offset >= frames ? frames - 1 : e.offset);
    v.panRole = e.panRole < 0 ? -1 : (e.panRole > 0 ? 1 : 0);
    v.pan = e.pan;
    v.velocity = e.velocity;
    v.trackGain = e.gain;
    for (int s = 0; s < gdsp::WG_SLOT_COUNT; ++s) { v.params[s] = params.cont[s]; }
}

void renderVoice(GDSPHandle *h, int i, const double *row, const GDSPMixRamp *ramp,
                 int32_t frames) GDSP_NONBLOCKING {
    auto &v = h->slots[i];
    auto &w = h->voices[i];
    const GDSPTrackSetup &cur = h->tracks[v.track].cur;
    if (cur.engine == v.engine) {
        const float *p = v.stemB ? cur.drifted.cont : cur.base.cont;
        for (int s = 0; s < gdsp::WG_SLOT_COUNT; ++s) { v.params[s] = p[s]; }
    }

    float live[gdsp::WG_SLOT_COUNT];
    for (int s = 0; s < gdsp::WG_SLOT_COUNT; ++s) {
        const auto &info = gdsp::kWaveguideSlots[s];
        live[s] = gdsp::modulated(v.params[s], row ? row[s] : 0.0, info.lo, info.hi, info.curve);
    }
    const auto &pi = gdsp::kWaveguideSlots[gdsp::WG_PITCH];
    live[gdsp::WG_PITCH] = gdsp::modulated(w.basePitch, row ? row[gdsp::WG_PITCH] : 0.0,
                                           pi.lo, pi.hi, pi.curve);
    // Latched per voice: once pitch or detune has been modulated, the voice
    // keeps the fractional length until it ends. An LFO passing exactly 0
    // for a block would otherwise snap the target to the truncated integer
    // length and back (a pitch blip).
    if (row && (row[gdsp::WG_PITCH] != 0 || row[gdsp::WG_DETUNE] != 0)) { v.fractionalLength = true; }
    bool pitchModulated = v.fractionalLength;
    bool detuneModulated = v.fractionalLength;

    float *tmp = h->tmp;
    for (int f = 0; f < frames; ++f) { tmp[f] = 0; }
    int start = v.startOffset;
    v.startOffset = 0;
    int n = frames - start;
    if (n > v.maxLength - v.samplesPlayed) { n = v.maxLength - v.samplesPlayed; }
    float peak = n > 0 ? w.renderBlock(live, pitchModulated, detuneModulated, tmp + start, n) : 0;
    if (n > 0) {
        // Sample-aligned end fade over the last kEndFade samples before
        // maxLength, like the cache's trimSilence fade: no click at the cut.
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
        // The fade starts at the voice's first sample in this block: block
        // start for a ringing voice, its trigger offset for a voice
        // triggered and choked (or stolen) in the same block.
        float inv = 1.0f / float(v.fadeLen);
        for (int f = start; f < frames; ++f) {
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
            // Ruling 6: the fade starts at the block start, or at the
            // voice's trigger offset if it starts later in this block.
            for (auto &v : h->slots) {
                if (v.active && v.track == e.track) { startFade(v, kChokeFade); }
            }
        } else if (e.type == GDSP_EVENT_TRIGGER) {
            handleTrigger(h, e, frames);
        }
    }

    for (int i = 0; i < GDSP_VOICE_SLOTS; ++i) {
        if (!h->slots[i].active) { continue; }
        int track = h->slots[i].track;
        const double *row = synthOffsets ? synthOffsets + ptrdiff_t(track) * offsetStride : nullptr;
        renderVoice(h, i, row, ramps ? &ramps[track] : nullptr, frames);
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
    return h->voices[voiceSlot].length;
}

extern "C" int32_t gdsp_debug_voice_track(const GDSPHandle *h, int32_t voiceSlot) {
    if (!h || voiceSlot < 0 || voiceSlot >= GDSP_VOICE_SLOTS) { return -1; }
    return h->slots[voiceSlot].active ? h->slots[voiceSlot].track : -1;
}
