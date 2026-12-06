#include "Envelope.h"
#include "VoicePool.h"
#include <cstring>

using namespace gdsp;

namespace {

GDSPEnvConfig offConfig() {
    GDSPEnvConfig c{};
    c.trigger = -1;
    c.attackMs = 0; c.decayMs = 200; c.sustain = 0; c.releaseMs = 100;
    c.gateSteps = 1; c.curve = 0; c.routeCount = 0;
    return c;
}

/// Render `st` into out[a, b); returns the block's running peak.
float renderSpan(EnvState &st, float *out, int32_t a, int32_t b, float peak) GDSP_NONBLOCKING {
    if (st.stage == EnvState::Idle) {
        for (int32_t i = a; i < b; ++i) { out[i] = 0; }
        st.level = 0;
        return peak;
    }
    for (int32_t i = a; i < b; ++i) {
        float v = st.next();
        out[i] = v;
        if (v > peak) { peak = v; }
    }
    return peak;
}

} // namespace

EnvBank::EnvBank() {
    for (int e = 0; e < GDSP_ENVELOPES; ++e) {
        pending[e] = offConfig();
        staging[e] = offConfig();
        cur[e] = offConfig();
        for (int f = 0; f < GDSP_MAX_FRAMES; ++f) { levels[e][f] = 0; }
    }
}

void EnvBank::reset() GDSP_NONBLOCKING {
    for (int e = 0; e < GDSP_ENVELOPES; ++e) {
        state[e].reset();
        blockPeak[e] = 0;
        heldPeak[e] = 0;
        holdLeft[e] = 0;
        for (int f = 0; f < GDSP_MAX_FRAMES; ++f) { levels[e][f] = 0; }
    }
    cutCount = 0;
    synthCount = 0;
    filterCount = 0;
}

void EnvBank::publish(const GDSPEnvConfig *configs) {
    uint32_t s = seq.load(std::memory_order_relaxed);
    seq.store(s + 1, std::memory_order_relaxed);            // odd: write in progress
    std::atomic_thread_fence(std::memory_order_release);
    std::memcpy(pending, configs, sizeof(pending));
    seq.store(s + 2, std::memory_order_release);            // even: stable
}

void EnvBank::addCut(int32_t at) GDSP_NONBLOCKING {
    int i = 0;
    while (i < cutCount && cuts[i] < at) { ++i; }
    if (i < cutCount && cuts[i] == at) { return; }
    if (cutCount >= GDSP_MAX_EVENTS) { return; }
    for (int j = cutCount; j > i; --j) { cuts[j] = cuts[j - 1]; }
    cuts[i] = at;
    ++cutCount;
}

void EnvBank::process(const GDSPEvent *events, int32_t eventCount, int32_t n, float sr) GDSP_NONBLOCKING {
    // Seqlock read; never loops: a torn read keeps the previous configs
    // and is retried next block (as pullSetup).
    uint32_t s0 = seq.load(std::memory_order_acquire);
    if ((s0 & 1u) == 0 && s0 != lastSeq) {
        std::memcpy(staging, pending, sizeof(staging));
        std::atomic_thread_fence(std::memory_order_acquire);
        if (seq.load(std::memory_order_relaxed) == s0) {
            std::memcpy(cur, staging, sizeof(cur));
            lastSeq = s0;
        }
    }

    if (n < 0) { n = 0; }
    if (n > GDSP_MAX_FRAMES) { n = GDSP_MAX_FRAMES; }
    frames = n;
    cutCount = 0;
    int count = events ? eventCount : 0;
    if (count < 0) { count = 0; }
    if (count > GDSP_MAX_EVENTS) { count = GDSP_MAX_EVENTS; }
    const int32_t hold = int32_t(sr / 30.0f);

    for (int e = 0; e < GDSP_ENVELOPES; ++e) {
        EnvState &st = state[e];
        float *out = levels[e];
        const GDSPEnvConfig &c = cur[e];
        float peak = 0;
        int32_t cursor = 0;
        uint64_t anyMask = 0;
        for (int q = 0; q < GDSP_PATTERNS; ++q) {
            for (int t = 0; t < GDSP_MAX_TRACKS; ++t) { anyMask |= c.stepMask[q][t]; }
        }
        if ((c.trigger >= 0 || anyMask != 0) && n > 0) {
            for (int k = 0; k < count; ++k) {
                const GDSPEvent &ev = events[k];
                if (ev.type != GDSP_EVENT_ENV) { continue; }
                // A track match, or the event's step selected in its track's
                // mask of the playing pattern (stemB, clamped to the bank).
                const bool byTrack = c.trigger >= 0 && ev.track == c.trigger;
                const int32_t pat = ev.stemB < 0 ? 0 : (ev.stemB >= GDSP_PATTERNS ? GDSP_PATTERNS - 1 : ev.stemB);
                const bool byStep = anyMask != 0 && ev.track >= 0 && ev.track < GDSP_MAX_TRACKS
                    && ev.noteIndex >= 0 && ev.noteIndex < 64
                    && ((c.stepMask[pat][ev.track] >> uint32_t(ev.noteIndex)) & 1u) != 0;
                if (!byTrack && !byStep) { continue; }
                // An offset before the cursor (out of order) fires at the cursor.
                int32_t at = ev.offset < cursor ? cursor : (ev.offset >= n ? n - 1 : ev.offset);
                peak = renderSpan(st, out, cursor, at, peak);
                cursor = at;
                float stepLen = ev.gain != ev.gain ? 1.0f : ev.gain;
                st.trigger(c, ev.velocity, stepLen < 1 ? 1 : (stepLen > 1.0e9f ? 1000000000 : int32_t(stepLen)), sr);
                addCut(at);
            }
        }
        peak = renderSpan(st, out, cursor, n, peak);
        blockPeak[e] = peak;
        // Held peak (ruling 12): a new block peak at or above the held one
        // takes over and holds for sr / 30 samples, then the held value
        // follows the block peak down.
        if (peak >= heldPeak[e]) {
            heldPeak[e] = peak;
            holdLeft[e] = hold;
        } else {
            holdLeft[e] -= n;
            if (holdLeft[e] <= 0) {
                heldPeak[e] = peak;
                holdLeft[e] = hold;
            }
        }
    }

    // The live routes of this block (ruling 6): envelopes non-zero in it.
    synthCount = 0;
    filterCount = 0;
    for (int e = 0; e < GDSP_ENVELOPES; ++e) {
        if (!(blockPeak[e] > 0)) { continue; }
        const GDSPEnvConfig &c = cur[e];
        int rc = c.routeCount < 0 ? 0 : (c.routeCount > GDSP_ENV_ROUTES ? GDSP_ENV_ROUTES : c.routeCount);
        for (int r = 0; r < rc; ++r) {
            const GDSPEnvRoute &rt = c.routes[r];
            if (rt.amount == 0 || rt.amount != rt.amount) { continue; }
            if (rt.track < 0 || rt.track >= GDSP_MAX_TRACKS) { continue; }
            if (rt.dest == GDSP_ENV_DEST_SYNTH) {
                if (rt.slot < 0 || rt.slot >= GDSP_SYNTH_SLOTS) { continue; }
                synth[synthCount++] = Live{e, rt.track, rt.engine, rt.slot, rt.amount};
            } else if (rt.dest == GDSP_ENV_DEST_FX) {
                int t = filterTargetOf(rt.slot);
                if (t >= 0) { filter[filterCount++] = Live{e, rt.track, 0, t, rt.amount}; }
            }
        }
    }
}

extern "C" void gdsp_publish_envelopes(GDSPHandle *h, const GDSPEnvConfig *configs) {
    if (!h || !configs) { return; }
    h->env.publish(configs);
}

extern "C" void gdsp_env_process(GDSPHandle *h, const GDSPEvent *events, int32_t eventCount,
                                 int32_t frames) GDSP_NONBLOCKING {
    if (!h) { return; }
    h->env.process(events, eventCount, frames, h->sampleRate);
}

extern "C" const float *gdsp_env_levels(const GDSPHandle *h, int32_t env) GDSP_NONBLOCKING {
    if (!h) { return nullptr; }
    return h->env.level(env);
}

extern "C" float gdsp_env_block_peak(const GDSPHandle *h, int32_t env) GDSP_NONBLOCKING {
    if (!h || env < 0 || env >= GDSP_ENVELOPES) { return 0; }
    return h->env.blockPeak[env];
}

extern "C" void gdsp_env_add_offsets(const GDSPHandle *h, double *rows, int32_t stride, int32_t synthBase,
                                     int32_t trackCount, int32_t mask) GDSP_NONBLOCKING {
    if (!h || !rows || stride <= 0) { return; }
    const EnvBank &b = h->env;
    const bool held = (mask & GDSP_ENV_ADD_HELD) != 0;
    for (int e = 0; e < GDSP_ENVELOPES; ++e) {
        const float peak = held ? b.heldPeak[e] : b.blockPeak[e];
        if (!(peak > 0)) { continue; }
        const GDSPEnvConfig &c = b.cur[e];
        int rc = c.routeCount < 0 ? 0 : (c.routeCount > GDSP_ENV_ROUTES ? GDSP_ENV_ROUTES : c.routeCount);
        for (int r = 0; r < rc; ++r) {
            const GDSPEnvRoute &rt = c.routes[r];
            if (rt.amount == 0 || rt.amount != rt.amount) { continue; }
            if (rt.track < 0 || rt.track >= trackCount || rt.track >= GDSP_MAX_TRACKS) { continue; }
            const double v = double(rt.amount) * double(peak);
            if (rt.dest == GDSP_ENV_DEST_SYNTH) {
                if ((mask & GDSP_ENV_ADD_SYNTH) == 0) { continue; }
                if (rt.slot < 0 || rt.slot >= GDSP_SYNTH_SLOTS || synthBase + rt.slot >= stride) { continue; }
                // Plan review 6: only while the track still plays that engine.
                if (rt.engine != h->tracks[rt.track].cur.engine) { continue; }
                rows[ptrdiff_t(rt.track) * stride + synthBase + rt.slot] += v;
            } else if (rt.dest == GDSP_ENV_DEST_FX) {
                if (rt.slot < 0 || rt.slot >= synthBase || rt.slot >= stride) { continue; }
                const bool isFilter = filterTargetOf(rt.slot) >= 0;
                if (isFilter ? (mask & GDSP_ENV_ADD_FILTER) == 0 : (mask & GDSP_ENV_ADD_FX) == 0) { continue; }
                rows[ptrdiff_t(rt.track) * stride + rt.slot] += v;
            }
        }
    }
}

extern "C" int32_t gdsp_env_routes_filter(const GDSPHandle *h, int32_t track) GDSP_NONBLOCKING {
    if (!h) { return 0; }
    return h->env.routesFilter(track) ? 1 : 0;
}

extern "C" int32_t gdsp_env_render_shape(const GDSPEnvConfig *config, int32_t stepSamples, int32_t sampleRate,
                                         float *out, int32_t frames) {
    if (!config || !out || frames < 0) { return 0; }
    const float sr = float(sampleRate > 0 ? sampleRate : 44100);
    EnvState st;
    if (frames > 0) { st.trigger(*config, 1.0f, stepSamples, sr); }
    for (int32_t i = 0; i < frames; ++i) { out[i] = st.next(); }
    return 1;
}
