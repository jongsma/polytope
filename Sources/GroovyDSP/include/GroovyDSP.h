// GroovyDSP: real-time C++ render core for Polytope (codebase GroovyBox).
// Plain C API so the Swift module does not need C++ interop.
#pragma once
#include <stdint.h>
#include <stdbool.h>

#if defined(__cplusplus)
#define GDSP_NONBLOCKING [[clang::nonblocking]]
extern "C" {
#else
#define GDSP_NONBLOCKING
#endif

/// Bumped when the C API changes shape.
int32_t gdsp_abi_version(void);

/// The per-hit velocity gain the pool applies (gdsp::velocityGain): 1.0
/// at full velocity, -12 dB at 64/127, -24 dB at 1/127, 0 at or below 0.
/// Tests only.
float gdsp_velocity_gain(float velocity);

/// Debug-only allocation counter (operator new on the calling thread
/// between begin and end). Compiled in only with GDSP_ALLOC_COUNTER (debug
/// builds); otherwise both exist, count nothing, and end returns 0.
void gdsp_alloc_counter_begin(void);
int64_t gdsp_alloc_counter_end(void);
/// Test positive control: allocates `bytes` with operator new, frees it,
/// returns 1.
int32_t gdsp_debug_allocate_for_test(int32_t bytes);

/// Debug-only malloc counter: counts every malloc, free and realloc made
/// on the calling thread between begin and end, from any language (Swift,
/// C, C++, Objective-C), via the libmalloc `malloc_logger` hook. Several
/// threads may count at once (up to 16). Compiled in only with
/// GDSP_ALLOC_COUNTER (debug builds); otherwise both exist, count nothing,
/// and end returns 0. Tests only, never the shipped app.
void gdsp_malloc_counter_begin(void);
int64_t gdsp_malloc_counter_end(void);

/// A 32-bit word shared between the UI and audio threads. Keep it in
/// stable memory (for example an `UnsafeMutablePointer<GDSPAtomic>`): Swift
/// may pass a temporary copy for `&property`, which is not shared.
typedef struct { int32_t v; } GDSPAtomic;
/// Acquire load: sees every write made before the matching release store.
int32_t gdsp_atomic_load(const GDSPAtomic *a) GDSP_NONBLOCKING;
/// Release store: publishes every write made before it.
void gdsp_atomic_store(GDSPAtomic *a, int32_t value) GDSP_NONBLOCKING;
/// Acquire-release exchange: stores `value` and returns the previous value
/// (the swap at the heart of `TripleBuffer`).
int32_t gdsp_atomic_exchange(GDSPAtomic *a, int32_t value) GDSP_NONBLOCKING;

enum { GDSP_SYNTH_SLOTS = 32, GDSP_AUX_SLOTS = 16, GDSP_DISC_SLOTS = 8 };
enum { GDSP_ENGINE_NONE = 0, GDSP_ENGINE_WAVEGUIDE = 1, GDSP_ENGINE_PITCHSWEEP = 2,
       GDSP_ENGINE_DUALOSC = 3, GDSP_ENGINE_METALLIC = 4, GDSP_ENGINE_LAYERED = 5,
       GDSP_ENGINE_KARPLUS = 6, GDSP_ENGINE_MODAL = 7, GDSP_ENGINE_FM2 = 8,
       GDSP_ENGINE_FM4 = 9, GDSP_ENGINE_PHASEDIST = 10, GDSP_ENGINE_VOSIM = 11,
       GDSP_ENGINE_PULSAR = 12, GDSP_ENGINE_STOCHASTIC = 13, GDSP_ENGINE_SCANNED = 14,
       GDSP_ENGINE_QUINDAR = 15 };

typedef struct {
    float cont[32];      /* continuous params, engine slot order */
    int32_t disc[GDSP_DISC_SLOTS]; /* discrete params, registry discreteKeys order
                            (Waveguide: disc[0] = excite); GDSP_DISC_SLOTS */
} GDSPParams;

int32_t gdsp_slot_count(int32_t engine);
const char *gdsp_slot_key(int32_t engine, int32_t slot);
float gdsp_slot_lower(int32_t engine, int32_t slot);
float gdsp_slot_upper(int32_t engine, int32_t slot);
float gdsp_slot_curve(int32_t engine, int32_t slot);
int32_t gdsp_engine_is_tonal(int32_t engine);

/* 1 when the slot may take an LFO; 0 for structural slots (read at trigger
   from the base params only) and for out-of-range engine / slot. */
int32_t gdsp_slot_is_target(int32_t engine, int32_t slot);

/* Off the audio thread. Fills aux[GDSP_AUX_SLOTS] with the engine's
   whole-buffer constants for these base params and seed (pink peaks,
   filter end states). Returns 1, or 0 for an unknown engine. */
int32_t gdsp_prepare(int32_t engine, const GDSPParams *params, uint32_t seed, int32_t sampleRate,
                     float *aux);

/* Off the audio thread. Renders one whole hit with base params (no LFO,
   seed 0x5EED) and returns the calibration gain 1/peak (pre-saturation). */
float gdsp_calibrate(int32_t engine, const GDSPParams *params, float noteHz, int32_t sampleRate);

/* As gdsp_calibrate but with an explicit exciter seed (tests, per-seed
   normalisation). gdsp_calibrate is this with seed 0x5EED.
   noteHz <= 0 (or NaN) uses the fallback note C2 (65.41 Hz) on tonal
   engines. The Tune slot (semitones) shifts noteHz. */
float gdsp_calibrate_seeded(int32_t engine, const GDSPParams *params, float noteHz, int32_t sampleRate,
                            uint32_t seed);

/* ---- Per-hit noise seeds (ABI 12, A8) ----
   Every streamed trigger takes seed k of its track's bank, k = the track's
   hit counter mod GDSP_SEED_BANK (the counter is reset by gdsp_reset), so
   successive hits and same-step stems A / B get different noise. Seed 0 of
   track 0 is 0x5EED. */
enum { GDSP_SEED_BANK = 4 };
/* 0x5EED + GDSP_SEED_BANK * track + k. */
uint32_t gdsp_bank_seed(int32_t track, int32_t k);

/* Off the audio thread. Renders one whole unity-gain pre-saturation hit
   (as gdsp_calibrate_seeded) and writes its peak and RMS. Returns 1, or 0
   for an unknown engine (peak and rms untouched). */
int32_t gdsp_calibrate_stats(int32_t engine, const GDSPParams *params, float noteHz, int32_t sampleRate,
                             uint32_t seed, float *peak, float *rms);

/* Off the audio thread. Renders one whole hit into out[frames] with a
   given gain and seed. Returns 1 on success, 0 for an unknown engine.
   noteHz <= 0 (or NaN) uses the fallback note C2 (65.41 Hz) on tonal
   engines. The Tune slot (semitones) shifts noteHz. */
int32_t gdsp_render_hit(int32_t engine, const GDSPParams *params, float noteHz, float gain,
                        uint32_t seed, int32_t sampleRate, float *out, int32_t frames);

/* ---- Streaming voice pool (VoicePool.cpp) ---- */

enum { GDSP_MAX_TRACKS = 6, GDSP_MAX_FRAMES = 4096, GDSP_NOTE_COUNT = 21,
       GDSP_MAX_EVENTS = 128, GDSP_LIVE_VOICES = 24, GDSP_VOICE_SLOTS = 32 };
enum { GDSP_EVENT_TRIGGER = 0, GDSP_EVENT_CHOKE = 1 };
enum { GDSP_PAN_SINGLE = 0, GDSP_PAN_STEM_A = -1, GDSP_PAN_STEM_B = 1 };

typedef struct {
    int32_t engine;                 /* GDSP_ENGINE_*; NONE ignores triggers */
    GDSPParams base;                /* single / stem A */
    GDSPParams drifted;             /* stem B (== base when no drift) */
    float noteHz[21];
    float gain[21];                 /* calibration per note; percussion: all equal */
    float gainDrifted[21];
    float aux[16];                  /* gdsp_prepare(base), bank seed 0 */
    float auxDrifted[16];           /* gdsp_prepare(drifted), bank seed 0 */
    /* ABI 12 (A8): aux of bank seeds 1...3, and each seed's level scale
       (RMS of seed 0 / RMS of seed k at the reference note; seed 0: 1),
       applied on top of gain / gainDrifted. A non-finite or <= 0 scale
       counts as an unprepared seed: scale 1 and the seed-0 aux. */
    float auxSeeds[3][16];
    float auxSeedsDrifted[3][16];
    float seedScale[4];
    float seedScaleDrifted[4];
} GDSPTrackSetup;

typedef struct {
    int32_t type;      /* TRIGGER / CHOKE / ENV (GDSP_EVENT_ENV, envelopes only) */
    int32_t track;
    int32_t offset;    /* sample offset in this block (TRIGGER: the voice
                          starts here; CHOKE: the fade starts here) */
    int32_t noteIndex; /* 0..20, or -1 for no note (tonal engines play C2);
                          ENV: the track's step (0...63) */
    float velocity;
    float gain;        /* track gain at trigger */
    float pan;         /* voice pan (stems: -+panSpread) */
    int32_t panRole;   /* GDSP_PAN_* */
    int32_t stemB;     /* TRIGGER: 1 = use drifted params + gainDrifted.
                          CHOKE: 1 = spare voices triggered in this block
                          at an offset >= this event's offset.
                          ENV (ABI 14): the playing pattern */
} GDSPEvent;

typedef struct {
    int32_t active;
    float gain0, gain1, pan0, pan1, spread0, spread1;
} GDSPMixRamp;

typedef struct GDSPHandle GDSPHandle;

GDSPHandle *gdsp_create(int32_t sampleRate);
void gdsp_destroy(GDSPHandle *h);
/* Main thread. Seqlock publish: the audio thread picks it up next block. */
void gdsp_publish_track(GDSPHandle *h, int32_t track, const GDSPTrackSetup *setup);
/* Stop every voice (export / tests). Not on the audio thread. Also
   restarts every track's hit counter (seed bank index, A8). */
void gdsp_reset(GDSPHandle *h);

/* Audio thread. synthOffsets: per-track rows of GDSP_SYNTH_SLOTS doubles,
   track t at synthOffsets + t * offsetStride (may be NULL = no modulation).
   offsetEngines: GDSP_MAX_TRACKS entries, the GDSP_ENGINE_* each track's
   row was resolved for (ruling J). A row applies only to triggers and
   voices of that engine; any other voice of the track (an old engine still
   ringing after a switch, or triggers before the new setup is published)
   renders unmodulated. NULL tags every row NONE (no modulation).
   ramps: GDSP_MAX_TRACKS entries (may be NULL). */
void gdsp_render(GDSPHandle *h, const GDSPEvent *events, int32_t eventCount,
                 const double *synthOffsets, int32_t offsetStride,
                 const int32_t *offsetEngines,
                 const GDSPMixRamp *ramps, int32_t frames) GDSP_NONBLOCKING;
/* Track output of the last gdsp_render (NULL for an out-of-range track). */
const float *gdsp_track_output(const GDSPHandle *h, int32_t track, int32_t channel) GDSP_NONBLOCKING;
int32_t gdsp_active_voices(const GDSPHandle *h) GDSP_NONBLOCKING;

/* Test-only probes. Voice slot 0..31; track is -1 for an inactive slot.
   Delay length of a Waveguide or KarplusStrong voice (0 for a KarplusStrong
   voice in additive mode and for other engines). */
float gdsp_debug_voice_length(const GDSPHandle *h, int32_t voiceSlot);
int32_t gdsp_debug_voice_track(const GDSPHandle *h, int32_t voiceSlot);
/* Test-only. Active voices that are not fading out (at most
   GDSP_LIVE_VOICES); gdsp_active_voices also counts fading ones. */
int32_t gdsp_debug_live_voices(const GDSPHandle *h);

/* Test-only (debug builds; release: no-ops, 0 and NaN). Trace one synth
   slot of every voice (-1: off): each voiceRender call of a voice's last
   render records (start in the block, the slot's live knob value before
   any Tune -> Hz conversion). gdsp_debug_voice_trace returns the count n
   and writes the end of the rendered span to starts[n] when n < max.
   gdsp_debug_voice_trigger_value: the voice's trigger-time value of
   `slot` (after trigger-time modulation). */
void gdsp_debug_trace_slot(GDSPHandle *h, int32_t slot);
int32_t gdsp_debug_voice_trace(const GDSPHandle *h, int32_t voiceSlot, int32_t *starts, float *values,
                               int32_t max);
float gdsp_debug_voice_trigger_value(const GDSPHandle *h, int32_t voiceSlot, int32_t slot);

/* Test-only. 0 turns off the per-sample param ramp of voices triggered
   afterwards (the click-test mutant); 1 restores it. Per handle. */
void gdsp_debug_set_smoothing(GDSPHandle *h, int32_t on);
/* Test-only (debug builds; release: a no-op). k >= 0 makes every later
   trigger play bank seed k (its aux and scale) instead of the hit
   counter's (the click sweeps measure smoothing on one sound, A8); -1
   restores the counter. Per handle. */
void gdsp_debug_pin_seed(GDSPHandle *h, int32_t k);
/* Test-only. `count` bipolar draws of noise stream `stream` of `seed`. */
void gdsp_debug_rng(uint32_t seed, int32_t stream, int32_t count, float *out);
/* Test-only. `count` Rng::unit() draws of stream `stream` of `seed`. */
void gdsp_debug_rng_unit(uint32_t seed, int32_t stream, int32_t count, float *out);
/* Test only: phases where FM wave 5's fast half-cycle test differs from the
   fmodf path, over a sweep near zero and every `stride`-th float bit pattern.
   Slice `part` (0 ..< parts) checks every parts-th index of both sweeps; the
   slices are disjoint and together cover them, so tests can run in parallel. */
int64_t gdsp_debug_fm_half_cycle_mismatches(int32_t stride, int32_t part, int32_t parts);
/* Test-only. The normalise divisor of `count` pink samples of a stream. */
float gdsp_debug_pink_peak(uint32_t seed, int32_t stream, int32_t count);

/* ---- Trigger envelopes (Envelope.cpp) ----
   Four envelopes (ENV 1-4) live in the voice pool's handle. Each is
   started by GDSP_EVENT_ENV events of its trigger track (or of a step its
   step mask selects), queued with the
   voice events (so a grooved hit deferred to a later block fires on its
   exact sample). gdsp_env_process runs once per block, before the mix
   ramps and gdsp_render, on the same event list, and fills one per-sample
   level buffer (0...1, velocity-scaled) per envelope. Voices and the track
   filter read the buffers in sub-blocks of at most GDSP_ENV_SUBBLOCK
   samples, cut at the block's envelope trigger offsets. */
enum { GDSP_ENVELOPES = 4, GDSP_ENV_ROUTES = 4, GDSP_ENV_SUBBLOCK = 32 };
/* ENV event: track = the hit's track; noteIndex = the track's step
   (0...63); offset; velocity 0...1; gain = the step length in samples at
   the hit (GATE is gateSteps x it); stemB (ABI 14) = the playing pattern
   (0...GDSP_PATTERNS-1, clamped), whose step masks the hit is checked
   against. */
enum { GDSP_EVENT_ENV = 2 };
/* Pattern slots (multiple patterns): selected hits are per pattern. */
enum { GDSP_PATTERNS = 16 };
/* PASS event (A8): a master-pattern pass starts (master step 0). Queued
   before that step's triggers; gdsp_render restarts every track's hit
   counter when it reaches it in the event list, so the step's triggers,
   and none before them, take the new pass's seeds. Every pass then plays
   the bank seeds in the same order (live and LOOP export alike). Track,
   offset and the other fields are ignored. */
enum { GDSP_EVENT_PASS = 3 };
enum { GDSP_ENV_DEST_SYNTH = 0, GDSP_ENV_DEST_FX = 1 };
/* The four filter targets' ModTarget indices (pinned by a Swift test). An
   FX route on one of them is a per-sample filter route; every other FX
   route is applied once per block by Swift. */
enum { GDSP_MODTARGET_FILTER_FREQ = 0, GDSP_MODTARGET_FILTER_RES = 1,
       GDSP_MODTARGET_FILTER_DRIVE = 47, GDSP_MODTARGET_FILTER_BASS = 48 };
/* gdsp_env_add_offsets route selection. HELD reads the held peak (halo)
   instead of the block peak. */
enum { GDSP_ENV_ADD_SYNTH = 1, GDSP_ENV_ADD_FILTER = 2, GDSP_ENV_ADD_FX = 4, GDSP_ENV_ADD_HELD = 8 };

/* One binding: SYNTH (slot = engine slot, engine = the GDSP_ENGINE_* it
   was resolved for) or FX (slot = ModTarget index, engine unused).
   amount: signed reach in normalised knob space. */
typedef struct { int32_t dest, track, slot, engine; float amount; } GDSPEnvRoute;
/* trigger: track index, -1 = None (no new triggers; a running envelope
   finishes). Times in ms; sustain 0...1; curve -1 (slow) ... 1 (fast).
   stepMask (ABI 13, selected hits; per pattern since ABI 14): bit s of
   stepMask[p][t] fires the envelope on an ENV event of pattern p (stemB)
   and track t at step s (noteIndex), whatever `trigger` is; Swift sends
   masks only with trigger -1. */
typedef struct {
    int32_t trigger;
    float attackMs, decayMs, sustain, releaseMs;
    int32_t gateSteps;
    float curve;
    int32_t routeCount;
    GDSPEnvRoute routes[GDSP_ENV_ROUTES];
    uint64_t stepMask[GDSP_PATTERNS][GDSP_MAX_TRACKS];
} GDSPEnvConfig;

/* Main thread. Seqlock publish of GDSP_ENVELOPES configs; adopted at the
   top of the next gdsp_env_process. A running envelope keeps the values
   latched at its trigger; new values apply from its next trigger. */
void gdsp_publish_envelopes(GDSPHandle *h, const GDSPEnvConfig *configs);
/* Audio thread, once per block before gdsp_render, on the same events. */
void gdsp_env_process(GDSPHandle *h, const GDSPEvent *events, int32_t eventCount,
                      int32_t frames) GDSP_NONBLOCKING;
/* Envelope `env`'s levels of the last gdsp_env_process (GDSP_MAX_FRAMES
   floats; NULL for a bad index). */
const float *gdsp_env_levels(const GDSPHandle *h, int32_t env) GDSP_NONBLOCKING;
/* The largest level of the last block (0 for a bad index). */
float gdsp_env_block_peak(const GDSPHandle *h, int32_t env) GDSP_NONBLOCKING;
/* Adds amount x block peak (held peak with GDSP_ENV_ADD_HELD) of each
   selected route into rows[track * stride + slot] (FX routes) or
   rows[track * stride + synthBase + slot] (SYNTH routes, only when the
   route's engine is the track's current setup engine). */
void gdsp_env_add_offsets(const GDSPHandle *h, double *rows, int32_t stride, int32_t synthBase,
                          int32_t trackCount, int32_t mask) GDSP_NONBLOCKING;
/* 1 when an envelope that is non-zero in the last block routes to one of
   the track's filter targets (the filter then runs in sub-blocks). */
int32_t gdsp_env_routes_filter(const GDSPHandle *h, int32_t track) GDSP_NONBLOCKING;
/* Setup only (UI drawing): `frames` levels of one trigger at sample 0,
   velocity 1, at this step length and sample rate. 1 on success. */
int32_t gdsp_env_render_shape(const GDSPEnvConfig *config, int32_t stepSamples, int32_t sampleRate,
                              float *out, int32_t frames);

/* ---- Track / master filter bank (stage 1: SVF; stage 2: ladder; stage 3: scream) ----
   One bank holds GDSP_FILTER_CHANNELS stereo channels: the tracks, then
   the master (index GDSP_MAX_TRACKS). The live callback and the offline
   exporter each own a bank. */
enum { GDSP_FILTER_CHANNELS = GDSP_MAX_TRACKS + 1 };
enum { GDSP_FILTER_MODEL_SVF = 0, GDSP_FILTER_MODEL_LADDER = 1, GDSP_FILTER_MODEL_SCREAM = 2 };
enum { GDSP_FILTER_VOICE_CLIP = 0, GDSP_FILTER_VOICE_DIODE = 1 };
enum { GDSP_FILTER_SLOPE_12 = 0, GDSP_FILTER_SLOPE_24 = 1 };
enum { GDSP_FILTER_LP = 0, GDSP_FILTER_HP = 1, GDSP_FILTER_BP = 2, GDSP_FILTER_NOTCH = 3 };

/* Targets for one block. cutoffHz is clamped to [20 Hz, 0.45 x the
   sample rate] (20000 is the Swift knob limit, not a C++ clamp); res is the RES knob value 0.5...20 (each model maps it);
   drive 0...1; slope a GDSP_FILTER_SLOPE_* value; bass 0...1 (ladder
   and scream: 1 keeps the passband level under resonance, 0 is the plain
   circuit); voice a GDSP_FILTER_VOICE_* value (scream only). The filter
   ramps from the previous block's targets to these across the block.
   NaN / infinite / out-of-range values are clamped (unknown model -> SVF,
   unknown slope -> 12, NaN bass -> 1, unknown voice -> CLIP). */
typedef struct {
    int32_t on;
    int32_t model;
    int32_t type;
    float cutoffHz;
    float res;
    float drive;
    int32_t slope;
    float bass;
    int32_t voice;
} GDSPFilterParams;

typedef struct GDSPFilterBank GDSPFilterBank;

GDSPFilterBank *gdsp_filter_create(int32_t sampleRate);
void gdsp_filter_destroy(GDSPFilterBank *b);
/* Clears one channel's state (setup / export / tests; not the audio thread). */
void gdsp_filter_reset(GDSPFilterBank *b, int32_t channel);
/* Setup / export: start a channel already at these params, with no
   fade-in (not the audio thread). Equivalent to a reset followed by a
   channel that has been running at these params. */
void gdsp_filter_prime(GDSPFilterBank *b, int32_t channel, const GDSPFilterParams *params);
/* Audio thread. In place, any frame count. `left` and `right` must not
   alias (two distinct buffers): the drive stage reads a chunk of both
   sides ahead of the filters, then each side's filter frame reads its dry
   sample from its own buffer and writes its output there, so one buffer
   passed twice would give side 1 side 0's output as its dry sample and
   overwrite it. */
void gdsp_filter_process(GDSPFilterBank *b, int32_t channel, float *left, float *right,
                         int32_t frames, const GDSPFilterParams *params) GDSP_NONBLOCKING;

/* Audio thread. gdsp_filter_process with trigger envelopes on the track's
   filter targets: while an envelope routed to them is non-zero this block
   (gdsp_env_routes_filter), the block runs in sub-blocks of at most
   GDSP_ENV_SUBBLOCK samples cut at envelope triggers; each routed target
   is the knob position norm[t] (FREQ, RES, DRIVE, BASS: the normalised
   base knob plus its LFO offset, unclamped) plus the envelope offset at
   the sub-block's last sample, through the target's knob law. A target
   with no envelope offset keeps `params`. Otherwise one call, exactly
   gdsp_filter_process; so too when `frames` exceeds the frames the last
   gdsp_env_process ran (the envelope levels end there). `h` (the voice
   pool) may be NULL. */
void gdsp_filter_process_env(GDSPFilterBank *b, int32_t channel, float *left, float *right, int32_t frames,
                             const GDSPFilterParams *params, const float *norm,
                             const GDSPHandle *h, int32_t track) GDSP_NONBLOCKING;
/* Setup only: the channel primes itself (as gdsp_filter_prime, no ramp)
   to the targets of the first call it processes, then disarms. */
void gdsp_filter_arm_prime(GDSPFilterBank *b, int32_t channel);

/* Test-only probes. */
/* The knob law of envelope filter target 0...3 (FREQ RES DRIVE BASS):
   range and ParamCurve curve (0 = exponential); NaN for a bad target. */
void gdsp_debug_env_filter_knob(int32_t target, float *lo, float *hi, float *curve);
/* Envelope.h knobValue(norm, lo, hi, curve): the envelope's knob law
   (position -> value, the portable pow), for the bit pin against the
   tests' PortableKnob.denormalise. */
double gdsp_debug_env_knob_value(double norm, double lo, double hi, double curve);
/* Debug builds: the (start, cutoffHz target) of each filter call of the
   channel's last process call; returns the count n, and writes the end of
   the processed span to starts[n] when n < max. 0 in release builds. */
int32_t gdsp_debug_filter_trace(const GDSPFilterBank *b, int32_t channel, int32_t *starts, float *cutoffHz,
                                int32_t max);
/* Debug builds: how many filter calls on `channel` took the steady path
   (no ramps, no fades, fully on) since the bank was created. 0 in release
   builds. */
int32_t gdsp_debug_filter_steady_blocks(const GDSPFilterBank *b, int32_t channel);
void gdsp_debug_filter_disable_ramps(GDSPFilterBank *b, int32_t disable);
void gdsp_debug_halfband_up(const float *in, float *out2x, int32_t frames);
void gdsp_debug_halfband_down(const float *in2x, float *out, int32_t frames);
/* The ladder's RES knob -> feedback k map (one k per engine: type and
   slope are accepted and ignored), its per-type output gain at feedback k
   (type GDSP_FILTER_*, slope GDSP_FILTER_SLOPE_*), and its NOTCH numerator
   coefficient c. */
float gdsp_debug_ladder_feedback(float res, int32_t type, int32_t slope);
float gdsp_debug_ladder_gain(int32_t type, int32_t slope, float k);
float gdsp_debug_ladder_notch_c(int32_t slope);
/* The scream's RES knob -> loop feedback k map for one voice
   (GDSP_FILTER_VOICE_*); type and slope are accepted and ignored (one k
   per voice). */
float gdsp_debug_scream_feedback(int32_t voice, float res, int32_t type, int32_t slope);
/* The scream's free-ring peak amplitude at RES for one voice
   (GDSP_FILTER_VOICE_*; filter handover design B): CLIP in LP 12 output
   units, DIODE in y4 state units, 0 at and below RES 16.5. The handover
   seed into CLIP or DIODE is capped at it. */
float gdsp_debug_scream_free_ring(int32_t voice, float res);
/* The channel's current cutoff in Hz, exp of its ramped log cutoff (after
   a prime: the primed target); 0 for a bad channel. Setup-only. */
float gdsp_debug_filter_cutoff_hz(const GDSPFilterBank *b, int32_t channel);
/* Ladder drift: a switch that runs every channel's ladder on the nominal
   circuit (all multipliers 1, the pre-drift ladder bit for bit), and one
   multiplier of the channel's drift table (side 0 / 1, stage 0...3; 1 for
   a bad index). Setup-only. */
void gdsp_debug_filter_bypass_drift(GDSPFilterBank *b, int32_t bypass);
double gdsp_debug_filter_drift(const GDSPFilterBank *b, int32_t channel, int32_t side, int32_t stage);
/* The DIODE top-of-RES stage (SCREAM DIODE, RES 17...20): the gain change
   (dB, positive = reduction, the compressor's only, scaled by the stage's
   blend) it applied on the channel's last frame, side 0; and a switch that
   bypasses the stage on every channel (the stage-bypassed reference). */
float gdsp_debug_filter_diode_gr(const GDSPFilterBank *b, int32_t channel);
void gdsp_debug_filter_bypass_diode_top(GDSPFilterBank *b, int32_t bypass);
/* A switch that forces the LADDER's breathing resonance off on every
   channel (k_eff == k, the breathing-bypassed reference; ladder warmth
   Task 3). */
void gdsp_debug_filter_bypass_ladder_breath(GDSPFilterBank *b, int32_t bypass);
/* A tap's handover phase (degrees): its output's lead over its engine's
   (lp, bp) seed pair on a ring at the resonance (filter handover design A;
   model GDSP_FILTER_MODEL_*, voice GDSP_FILTER_VOICE_*, slope
   GDSP_FILTER_SLOPE_*, type GDSP_FILTER_*). CLIP's HP reads k = the CLIP
   feedback at `res`. */
float gdsp_debug_filter_tap_phase(int32_t model, int32_t voice, int32_t slope, int32_t type, float res);

/* ---- PITCH delay (delay type 4) ----
   A pitch-shifting feedback delay: two read heads drift at the exact
   ratio 2^(SHIFT / 12), crossfaded by one shared equal-sum clock; each new
   grain is placed by a short cross-correlation search around its nominal
   start. FILTER (one-pole low-pass) sits on the feedback path only. L and R
   have their own buffers, heads, search and filter. */
typedef struct {
    float delaySamples;  /* TIME incl. sync and LFO; clamped to [2, max] */
    int32_t modulated;   /* 1: TIME / DIV LFO active, glide; 0: snap once settled */
    float shiftSemis;    /* effective SHIFT, -24...24 */
    float grainSamples;  /* effective GRAIN; clamped to [64, 0.5 sr] */
    float feedback;      /* clamped to [0, 1.2]; above 1 runaway (makeup gain,
                            bounded by a knee saturator, ~20 Hz high-pass) */
    float filterHz;      /* feedback low-pass; clamped to [20, 0.49 sr] */
    float mixStart;      /* mix before the block's first frame */
    float mixEnd;        /* mix at the last frame; == mixStart: constant */
} GDSPPitchShiftParams;
typedef struct { int64_t splices, searches, clamps; double maxAbsOffset, scoreError; } GDSPPitchShiftStats;
typedef struct GDSPPitchShift GDSPPitchShift;
GDSPPitchShift *gdsp_pitchshift_create(int32_t sampleRate);
void gdsp_pitchshift_destroy(GDSPPitchShift *p);
/* Setup only: clear buffers and filter, heads and centre at delaySamples, fresh. */
void gdsp_pitchshift_reset(GDSPPitchShift *p, float delaySamples);
/* Audio thread. In place, any frame count; left and right must not alias. */
void gdsp_pitchshift_process(GDSPPitchShift *p, float *left, float *right, int32_t frames,
                             const GDSPPitchShiftParams *params) GDSP_NONBLOCKING;
/* Test-only: splice, search and head-clamp counts, the largest
   |placed head - nominal start| over searched splices, and the score
   check's error (gdsp_debug_pitchshift_score_check). */
void gdsp_debug_pitchshift_stats(const GDSPPitchShift *p, GDSPPitchShiftStats *out);
/* Test-only: the grain length and longest read delay (samples) the unit
   uses for these values (its short-TIME rule). */
void gdsp_debug_pitchshift_geometry(const GDSPPitchShift *p, float delaySamples, float shiftSemis,
                                    float grainSamples, double *grainOut, double *readOut);
/* Test-only: report the largest |slid - direct| coarse candidate energy
   and the smallest slid energy since the previous call (0 and +inf when
   none), then reset both and switch the check on (1) or off (0). */
void gdsp_debug_pitchshift_energy_check(GDSPPitchShift *p, int32_t enable, double *maxError,
                                        double *minEnergy);
/* Test-only: switch the score check on (1) or off (0) and zero its error.
   While on, every search score from a blocked (multi-candidate) pass is
   recomputed with the single-candidate dot product, and the stats'
   scoreError holds the largest |fast - direct| since (0: bit-exact). */
void gdsp_debug_pitchshift_score_check(GDSPPitchShift *p, int32_t enable);
/* Test-only: zero the counters above. */
void gdsp_debug_pitchshift_clear_stats(GDSPPitchShift *p);
/* Test-only: 1 places every grain at its nominal start (no search). */
void gdsp_debug_pitchshift_disable_search(GDSPPitchShift *p, int32_t disable);
/* Test mutant: the high-pass and saturator blends switch in one sample and
   the loop gain steps per block (no ramp). Setup thread only. */
void gdsp_debug_pitchshift_hard_blends(GDSPPitchShift *p, int32_t hard);

/* Live recording (ABI 11). A lock-free single-producer / single-consumer
   planar stereo ring. The producer is the audio thread (`capture`, after
   the master chain); the consumer is the writer queue, which also makes
   every control call. `capture` copies a whole block times the gain, or
   nothing: it records only while requested, and a block that does not fit
   sets `overflowed`, stops capturing and bumps `stop_acks`, as does the
   first block after `request(0)`. It never writes its input. */
typedef struct GDSPRecorder GDSPRecorder;
/* Setup: storage for `capacityFrames` (rounded up to a power of two). */
GDSPRecorder *gdsp_rec_create(int32_t capacityFrames);
void gdsp_rec_destroy(GDSPRecorder *r);
/* Producer (audio thread). */
void gdsp_rec_capture(GDSPRecorder *r, const float *left, const float *right, int32_t frames) GDSP_NONBLOCKING;
/* Control (consumer thread). */
void gdsp_rec_set_gain(GDSPRecorder *r, float gain) GDSP_NONBLOCKING;
void gdsp_rec_request(GDSPRecorder *r, int32_t on) GDSP_NONBLOCKING;
int32_t gdsp_rec_requested(const GDSPRecorder *r) GDSP_NONBLOCKING;
int32_t gdsp_rec_stop_acks(const GDSPRecorder *r) GDSP_NONBLOCKING;
int32_t gdsp_rec_overflowed(const GDSPRecorder *r) GDSP_NONBLOCKING;
void gdsp_rec_clear_overflow(GDSPRecorder *r) GDSP_NONBLOCKING;
/* Consumer. */
int32_t gdsp_rec_capacity(const GDSPRecorder *r) GDSP_NONBLOCKING;
int32_t gdsp_rec_available(const GDSPRecorder *r) GDSP_NONBLOCKING;
uint32_t gdsp_rec_write_counter(const GDSPRecorder *r) GDSP_NONBLOCKING;
uint32_t gdsp_rec_read_counter(const GDSPRecorder *r) GDSP_NONBLOCKING;
/* Copies up to `maxFrames` frames out; returns the count. */
int32_t gdsp_rec_read(GDSPRecorder *r, float *left, float *right, int32_t maxFrames) GDSP_NONBLOCKING;
/* Drops everything unread (read counter := write counter). */
void gdsp_rec_discard(GDSPRecorder *r) GDSP_NONBLOCKING;
/* Frames accepted into the ring since create. Tests. */
int64_t gdsp_rec_captured_frames(const GDSPRecorder *r) GDSP_NONBLOCKING;

/* ---- Track FX chain (ABI 15, FX to C++ item 1) ----
   One object holds GDSP_FX_LANES lanes: the tracks, then the master at
   GDSP_FX_MASTER_LANE. Each lane runs FILTER -> CRUSH -> STUTTER in place,
   ported from the Swift FXProcessor (no Swift renders it since
   post-migration clean-up A; the stored `trackfx` fixtures pin it). The
   chain owns the filter bank (gdsp_fx_filter_bank lends it; one filter
   channel per lane). */
enum { GDSP_FX_LANES = GDSP_MAX_TRACKS + 1, GDSP_FX_MASTER_LANE = GDSP_MAX_TRACKS };
/* ModTarget indices of the FX targets this chain reads (pinned by a Swift
   test; the filter ones are GDSP_MODTARGET_FILTER_* above). */
enum { GDSP_MODTARGET_CRUSH_RATE = 2, GDSP_MODTARGET_CRUSH_BITS = 3,
       GDSP_MODTARGET_STUTTER_LEN = 4, GDSP_MODTARGET_COUNT = 49 };
/* A lane's UI-owned controls; field order and meaning mirror the Swift
   FXControls (Sequencer/FXState.swift), Bools as 0 / 1. */
typedef struct {
    int32_t filterOn, filterType; float filterFreq, filterRes, filterDrive;
    int32_t filterModel, filterSlope; float filterBass; int32_t filterVoice;
    int32_t crushOn, crushRate, crushBits;
    int32_t stutterOn, stutterLen;
} GDSPFXControls;
/* One block of one lane. */
typedef struct {
    int32_t frames;
    int32_t stepSamples;
    const double *modRow;   /* GDSP_MODTARGET_COUNT offsets (a ModOffsetTable row) or NULL */
    GDSPHandle *voices;     /* envelopes on a track lane's filter, or NULL */
} GDSPFXBlock;
/* Tests: a lane's adopted controls and its crush / stutter positions. */
typedef struct {
    GDSPFXControls controls;
    int32_t stutterCaptured, stutterCaptureCount, stutterPos, crushCounter;
} GDSPFXLaneProbe;
typedef struct GDSPTrackFX GDSPTrackFX;

/* Setup only. The sample rate follows the FX units' shared rule
   (clampRate: <= 0 is 44100, above 192 kHz clamps). Stutter storage: 4 s
   per side at that rate, allocated and touched here (7 lanes x 2 sides:
   9.9 MB at 44.1 kHz, 43 MB at 192 kHz). */
GDSPTrackFX *gdsp_fx_create(int32_t sampleRate);
void gdsp_fx_destroy(GDSPTrackFX *fx);
/* The chain's filter bank (owned by the chain; valid until destroy). */
GDSPFilterBank *gdsp_fx_filter_bank(GDSPTrackFX *fx);
/* Stutter buffer frames per side. */
int32_t gdsp_fx_stutter_capacity(const GDSPTrackFX *fx);
/* Audio thread (or quiescent): Swift FXState.applyControls. A LEN change
   restarts the stutter capture. Bad lane or NULL: no-op. */
void gdsp_fx_adopt_controls(GDSPTrackFX *fx, int32_t lane, const GDSPFXControls *c) GDSP_NONBLOCKING;
/* Audio thread. FILTER -> CRUSH -> STUTTER in place on `frames` samples
   (any count; left and right must not alias), then on a track lane the
   gated DELAY and the gated REVERB. A track lane with `voices` takes the
   filter's envelope entry point; the master lane never does. A call with
   frames <= 0 returns without any block-rate work (unlike
   gdsp_reverb_process); the callback never renders 0 frames. */
void gdsp_fx_process_lane(GDSPTrackFX *fx, int32_t lane, float *left, float *right,
                          const GDSPFXBlock *block) GDSP_NONBLOCKING;
/* Setup only: every lane's stutter restarts its capture; crush untouched. */
void gdsp_fx_clear_tails(GDSPTrackFX *fx);
/* Tests (quiescent). */
void gdsp_fx_probe(const GDSPTrackFX *fx, int32_t lane, GDSPFXLaneProbe *out);

/* Knob law of an FX ModTarget: range, ParamCurve curve (0 = exponential)
   and stepped flag. 1, or 0 for a target this table lacks. */
int32_t gdsp_fx_knob(int32_t target, double *lo, double *hi, double *curve, int32_t *stepped);
/* ModTarget.modulated: base moved by offset in knob space, clamped, rounded
   if stepped; base unchanged for a zero offset or an unknown target. */
double gdsp_fx_modulated(int32_t target, double base, double offset) GDSP_NONBLOCKING;
/* FXProcessor.filterParams + filterNorms for one block (modRow may be NULL). */
void gdsp_fx_filter_targets(const GDSPFXControls *c, const double *modRow,
                            GDSPFilterParams *params, float *norm4) GDSP_NONBLOCKING;


/* ---- Send gate (ABI 15, FX to C++ item 1) ----
   Ported from the former Swift FXSendGate (deleted in post-migration
   clean-up A; the stored `sendgate` fixtures pin it): a 5 ms ramped input
   send in front of a delay or reverb, out = E(g * x) + (1 - g) * x. Every
   track lane embeds two (delay and reverb); this standalone API is for
   the tests (the `sendgate` fixtures, the golden ramps). */
typedef struct GDSPSendGate GDSPSendGate;
/* Setup only. `capacity` (frames per call) is clamped to GDSP_MAX_FRAMES,
   the fixed scratch. Starts open and settled. */
GDSPSendGate *gdsp_sendgate_create(int32_t capacity, int32_t sampleRate);
void gdsp_sendgate_destroy(GDSPSendGate *g);
/* Any thread: 1 open, 0 closed (one atomic word). */
void gdsp_sendgate_set_target(GDSPSendGate *g, float target) GDSP_NONBLOCKING;
/* The gain at the end of the last block. */
float gdsp_sendgate_current(const GDSPSendGate *g) GDSP_NONBLOCKING;
/* Audio thread, before the effect: 0 (buffers untouched) when open and
   settled or `frames` is outside 1...capacity; else gates the input in
   place, returns 1, and gdsp_sendgate_end must follow after the effect. */
int32_t gdsp_sendgate_begin(GDSPSendGate *g, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
/* Audio thread, after the effect: adds back (1 - g) * dry. */
void gdsp_sendgate_end(GDSPSendGate *g, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
/* Quiescent (or the audio thread): snaps the gain onto the target. */
void gdsp_sendgate_settle(GDSPSendGate *g) GDSP_NONBLOCKING;
/* ---- Delays (ABI 16, FX to C++ item 2) ----
   Each delay type is a C++ unit behind one opaque GDSPDelay (ported bit for
   bit from the Swift DelayEffect of that type, deleted in post-migration
   clean-up A; the stored `delay` fixtures pin it). A unit is created off
   the audio thread for one type and sample rate; Swift publishes
   GDSPDelayParams (full state) and the audio thread applies them at
   adoption. */
enum { GDSP_DELAY_OFF = 0, GDSP_DELAY_EUCLIDEAN = 1, GDSP_DELAY_BBD = 2,
       GDSP_DELAY_PERBAND = 3, GDSP_DELAY_PITCH = 4, GDSP_DELAY_WAVEGUIDE = 5 };
/* ModTarget indices of the delay targets (pinned by a Swift test). */
enum { GDSP_MODTARGET_DL_MIX = 5, GDSP_MODTARGET_DL_FEEDBACK = 6, GDSP_MODTARGET_DL_TIME = 7,
       GDSP_MODTARGET_DL_DIV_EUCLID = 8, GDSP_MODTARGET_DL_DIV_BBD = 9, GDSP_MODTARGET_DL_DIV_PITCH = 10,
       GDSP_MODTARGET_DL_DECAY = 11, GDSP_MODTARGET_DL_FILTER = 12, GDSP_MODTARGET_DL_DRIVE = 13,
       GDSP_MODTARGET_DL_TONE = 14, GDSP_MODTARGET_DL_LFO_RATE = 15, GDSP_MODTARGET_DL_LFO_DEPTH = 16,
       GDSP_MODTARGET_DL_BASE = 17, GDSP_MODTARGET_DL_SPREAD = 18, GDSP_MODTARGET_DL_TILT = 19,
       GDSP_MODTARGET_DL_SHIFT = 20, GDSP_MODTARGET_DL_GRAIN = 21, GDSP_MODTARGET_DL_FREQ = 22,
       GDSP_MODTARGET_DL_LOSS = 23, GDSP_MODTARGET_DL_IMPEDANCE = 24 };
/* First and last ModTarget index of the reverb group (rvMix, rvBounce). */
enum { GDSP_MODTARGET_RV_FIRST = 25, GDSP_MODTARGET_RV_LAST = 42 };
typedef struct GDSPDelay GDSPDelay;
typedef struct GDSPDelayBank GDSPDelayBank;
/* A delay config as published: every param as the Swift dictionary's
   Double, a missing key already replaced by that type's default (Swift
   GDSPDelayParams(type:params:bank:)); the unit applies its own clamps. */
typedef struct {
    int32_t type;
    int32_t hasParams;   /* 0: DelayConfig.params == nil (no params applied; `bank` still borrowed) */
    double mix, feedback, time, sync, div, bpm;             /* shared keys */
    double steps, taps, decay, filter;                      /* Euclidean (filter: also Per-Band, Pitch) */
    double chip, drive, tone, lfoRate, lfoDepth;            /* BBD (drive: also Waveguide) */
    double bands, base, spread, tilt;                       /* Per-Band */
    double shift, grain;                                    /* Pitch */
    double freq, preset, loss, impedance;                   /* Waveguide */
    uint8_t pattern[32]; int32_t patternSteps, patternTaps; /* Euclidean layout */
    GDSPDelayBank *bank;                                    /* Per-Band, borrowed, or NULL */
    /* ABI 19 (knob length glide, ruling 14): a value different from the
       one the unit last applied marks it fresh (its lengths start on the
       set values, no glide). The UI bumps it at Play and at a load. */
    uint32_t snapEpoch;
} GDSPDelayParams;
/* Tests: a unit's (or a lane's) state. */
typedef struct {
    int32_t type, bandCount, gliding, crossfadeRemain;
    float slew[4], lineGain[4];
    double decaySeconds;
    const void *bank;
    int64_t processedFrames;       /* lane probe only: frames the C++ delay stage ran */
    float sendTarget, sendCurrent; /* lane probe only */
} GDSPDelayProbe;

/* Setup only. NULL for OFF (0) or an out-of-range type. Storage sized for
   the sample rate (<= 0 is 44100, above 192 kHz clamps), allocated and
   touched here. */
GDSPDelay *gdsp_delay_create(int32_t type, int32_t sampleRate);
void gdsp_delay_destroy(GDSPDelay *d);
/* Setup only: a Per-Band bank of `bands` (2...4) bands, at the sample
   rate clamped as gdsp_delay_create. */
GDSPDelayBank *gdsp_delay_bank_create(int32_t bands, int32_t sampleRate);
void gdsp_delay_bank_destroy(GDSPDelayBank *b);
int32_t gdsp_delay_type(const GDSPDelay *d);
/* Audio thread (at adoption) or quiescent: DelayEffect.updateParams(_:prepared:).
   hasParams == 0: nothing applied. */
void gdsp_delay_update(GDSPDelay *d, const GDSPDelayParams *p) GDSP_NONBLOCKING;
/* Audio thread (at adoption) or quiescent: a Per-Band unit borrows `bank`
   (NULL, or one built for another sample rate: its initial bank), as
   gdsp_delay_update does; other types ignore it. No allocation. */
void gdsp_delay_set_bank(GDSPDelay *d, GDSPDelayBank *bank) GDSP_NONBLOCKING;
/* Audio thread, once per block before process: DelayEffect.applyModulation.
   modRow = GDSP_MODTARGET_COUNT offsets, or NULL (zeros). */
void gdsp_delay_modulate(GDSPDelay *d, const double *modRow) GDSP_NONBLOCKING;
/* Audio thread. In place, any frame count; left and right must not alias. */
void gdsp_delay_process(GDSPDelay *d, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
/* Setup only (quiescent): DelayEffect.reset. */
void gdsp_delay_reset(GDSPDelay *d);
/* DelayEffect.longestDelaySamples, in samples at the unit's own rate (the
   clamped rate it was created at). `sampleRate` is ignored: callers pass
   the unit's rate, and the unit answers for the rate it plays at. */
int32_t gdsp_delay_longest_samples(const GDSPDelay *d, int32_t sampleRate);
/* Tests (quiescent). */
void gdsp_delay_probe(const GDSPDelay *d, GDSPDelayProbe *out);
/* Type 4's pitch-shift core (debug stats), else NULL. */
GDSPPitchShift *gdsp_delay_pitchshift(GDSPDelay *d);
/* Euclidean default layout (16 steps, 5 taps) as C++ holds it (pin test). */
void gdsp_delay_default_pattern(uint8_t out[32]);
/* WaveguideDelay.pairRoot: the lowest mode of a coupled line pair as a
   fraction of line A's frequency (pin test). */
double gdsp_delay_waveguide_pair_root(double impedance, double ratioA, double ratioB) GDSP_NONBLOCKING;
/* The BBD clock LFO's sine at a phase (right != 0: the right channel's,
   a quarter cycle ahead), as the delay computes it (portableSin); pins the
   site, whose last bits the BBD renders do not reach. Test only. */
float gdsp_delay_bbd_lfo_sin(float phase, int32_t right) GDSP_NONBLOCKING;

/* Knob law per delay / reverb type (ModTarget.knob(delayType:reverbType:)):
   1, or 0 when that type has no such knob. The delay targets per
   delayType, the reverb targets per reverbType (item 3), the others as
   gdsp_fx_knob. */
int32_t gdsp_fx_knob_typed(int32_t target, int32_t delayType, int32_t reverbType,
                           double *lo, double *hi, double *curve, int32_t *stepped);
/* ModTarget.modulated(_:by:delayType:reverbType:). */
double gdsp_fx_modulated_typed(int32_t target, int32_t delayType, int32_t reverbType,
                               double base, double offset) GDSP_NONBLOCKING;
/* DelayDivision.msAt(index:bpm:). */
double gdsp_delay_division_ms(int64_t index, double bpm) GDSP_NONBLOCKING;
/* DelayDivision.modulatedMs (divTarget a GDSP_MODTARGET_DL_DIV_* index). */
double gdsp_delay_modulated_ms(double baseMs, int32_t sync, double div, double bpm,
                               double timeOffset, double divOffset,
                               int32_t delayType, int32_t divTarget) GDSP_NONBLOCKING;

/* ---- Delay lane wiring (ABI 16, FX to C++ item 2) ----
   Each track lane of a GDSPTrackFX runs FILTER -> CRUSH -> STUTTER -> gated
   DELAY (as the former Swift DelayProcessor.process): the lane borrows a
   GDSPDelay (owned on the Swift side) and owns its send gate (5 ms ramp,
   starts open). A
   borrowed unit, and the Per-Band GDSPDelayBank a unit borrows from
   GDSPDelayParams.bank, is freed only off the audio thread, and never
   while a lane still holds it: adopt NULL or the new unit (with its own
   bank) first. The master lane has no delay: these calls
   ignore it. */
/* Audio thread (at adoption) or quiescent: the lane's delay becomes `unit`
   (NULL: none); then, with `unit` and `p`, full state: gdsp_delay_update
   when `p->hasParams`, else gdsp_delay_set_bank(unit, p->bank), so the
   unit always borrows the bank the adopted slot owns. */
void gdsp_fx_adopt_delay(GDSPTrackFX *fx, int32_t lane, GDSPDelay *unit,
                         const GDSPDelayParams *p) GDSP_NONBLOCKING;
/* Any thread: the delay send's target (1 open, 0 closed; one atomic word). */
void gdsp_fx_delay_set_send(GDSPTrackFX *fx, int32_t lane, float target) GDSP_NONBLOCKING;
/* Quiescent: snaps the send gain onto its target. */
void gdsp_fx_delay_settle(GDSPTrackFX *fx, int32_t lane);
/* Quiescent: DelayProcessor.reset after adoption (unit reset, gate settled). */
void gdsp_fx_delay_reset(GDSPTrackFX *fx, int32_t lane);
/* Quiescent: DelayProcessor.longestDelaySamples (0 with no unit, type OFF
   or a send target <= 0; else gdsp_delay_longest_samples, which ignores
   `sampleRate`). */
int32_t gdsp_fx_delay_longest(const GDSPTrackFX *fx, int32_t lane, int32_t sampleRate);
/* Tests (quiescent): the lane's unit probe (zeros with none), the frames
   the C++ delay stage ran and the send's target and gain. */
void gdsp_fx_delay_probe(const GDSPTrackFX *fx, int32_t lane, GDSPDelayProbe *out);

/* ---- Reverbs (ABI 17, FX to C++ item 3) ----
   Each reverb type is a C++ unit behind one opaque GDSPReverb (ported bit
   for bit from the Swift ReverbEffect of that type, deleted in
   post-migration clean-up A; the stored `reverb` fixtures pin it). A unit
   is created off the audio thread for one type and sample rate; Swift
   publishes GDSPReverbParams (full state) and the audio thread applies
   them at adoption. */
enum { GDSP_REVERB_OFF = 0, GDSP_REVERB_FDN = 1, GDSP_REVERB_SPRING = 2, GDSP_REVERB_DIFFUSION = 3,
       GDSP_REVERB_GRANULAR = 4, GDSP_REVERB_PLATE = 5, GDSP_REVERB_MODAL = 6 };
/* ModTarget indices of the reverb targets (pinned by a Swift test). */
enum { GDSP_MODTARGET_RV_MIX = 25, GDSP_MODTARGET_RV_DECAY = 26, GDSP_MODTARGET_RV_SIZE = 27,
       GDSP_MODTARGET_RV_PREDELAY = 28, GDSP_MODTARGET_RV_DAMPING = 29, GDSP_MODTARGET_RV_DIFFUSION = 30,
       GDSP_MODTARGET_RV_LOW_CUT = 31, GDSP_MODTARGET_RV_HIGH_CUT = 32, GDSP_MODTARGET_RV_MOD = 33,
       GDSP_MODTARGET_RV_DENSITY = 34, GDSP_MODTARGET_RV_GRAIN = 35, GDSP_MODTARGET_RV_PITCH = 36,
       GDSP_MODTARGET_RV_SPREAD = 37, GDSP_MODTARGET_RV_DRIVE = 38, GDSP_MODTARGET_RV_INHARM = 39,
       GDSP_MODTARGET_RV_TONE = 40, GDSP_MODTARGET_RV_TENSION = 41, GDSP_MODTARGET_RV_BOUNCE = 42 };
typedef struct GDSPReverb GDSPReverb;
/* A reverb config as published: every key as the Swift dictionary's
   Double, a missing key already replaced by that type's default (Swift
   GDSPReverbParams(type:params:)); the unit applies its own clamps and
   conversions. `tone` is Spring's 0...1 TONE and Modal's Hz (one Swift
   key, rv_tone); `modes` is Modal's preset, saturated in C++ where Swift's
   Int(_:) would trap. */
typedef struct {
    int32_t type;
    int32_t hasParams;  /* 0: ReverbConfig.params == nil (nothing applied) */
    double mix, decay, size, predelay, damping, diffusion, lowCut, highCut, mod;
    double density, grain, pitch, spread, drive, inharm, tone, tension, bounce, modes;
    uint32_t snapEpoch;  /* ABI 19: as GDSPDelayParams.snapEpoch */
} GDSPReverbParams;
/* Tests: a unit's (or a lane's) state. */
typedef struct {
    int32_t type, slewCount;
    float slewCurrent[16], slewTarget[16];  /* debugSlews order */
    int32_t rampedTargets;                  /* debugRampedTargets */
    int32_t modeCount;                      /* Modal */
    uint32_t rng; int32_t spawnCounter;     /* Granular */
    uint32_t activeMask; float grainReadL[16], grainReadR[16], grainPhase[16];
    int64_t processedFrames;                /* lane probe only */
    float sendTarget, sendCurrent;          /* lane probe only */
} GDSPReverbProbe;

/* Setup only. NULL for OFF (0) or an out-of-range type. Storage sized for
   the sample rate (clamped as gdsp_delay_create), allocated and touched
   here. */
GDSPReverb *gdsp_reverb_create(int32_t type, int32_t sampleRate);
void gdsp_reverb_destroy(GDSPReverb *r);
int32_t gdsp_reverb_type(const GDSPReverb *r);
/* Audio thread (at adoption) or quiescent: ReverbEffect.updateParams.
   hasParams == 0, or a struct of another type: nothing applied. */
void gdsp_reverb_update(GDSPReverb *r, const GDSPReverbParams *p) GDSP_NONBLOCKING;
/* Audio thread, once per block before process: ReverbEffect.applyModulation.
   modRow = GDSP_MODTARGET_COUNT offsets, or NULL (zeros). */
void gdsp_reverb_modulate(GDSPReverb *r, const double *modRow) GDSP_NONBLOCKING;
/* Audio thread. In place, any frame count; left and right must not alias. */
void gdsp_reverb_process(GDSPReverb *r, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
/* Setup only (quiescent): ReverbEffect.reset. */
void gdsp_reverb_reset(GDSPReverb *r);
/* ReverbEffect.predelaySamples (FDN; else 0), in samples at the unit's
   own rate; `sampleRate` is ignored, as gdsp_delay_longest_samples. */
int32_t gdsp_reverb_predelay_samples(const GDSPReverb *r, int32_t sampleRate);
/* Tests (quiescent). Zeros with no unit. */
void gdsp_reverb_probe(const GDSPReverb *r, GDSPReverbProbe *out);
/* Pins (tests): SpringReverb.driveMakeup, and the BOUNCE rotation
   coefficients rotDiag, rotFwd, rotBwd as SpringReverb.process computes
   them (the portable sin / cos of one theta, ABI 20). */
float gdsp_reverb_spring_drive_makeup(float drive) GDSP_NONBLOCKING;
void gdsp_reverb_spring_rotation(float bounce, float out[3]);
/* Pins (tests): ModalReverb's mode ratios of `preset` (0...4) into `out`,
   returning the count (0 for another preset); and BiquadFilter.bandpass's
   b0, b1, b2, a1, a2 as the Modal bank computes them (Swift-exact
   bandpass, the portable sin / cos of one w0, ABI 20). */
int32_t gdsp_reverb_modal_ratios(int32_t preset, float out[12]);
void gdsp_reverb_modal_bandpass(float center, float bandwidth, float sampleRate, float out[5]);
/* Pin (tests, quiescent): a Modal unit's per-mode output gains (modeGain,
   as built in place by the bank rebuild) into `out`, returning the mode
   count (0 for no unit or another type). */
int32_t gdsp_reverb_modal_mode_gains(const GDSPReverb *r, float out[12]);
/* Pin (tests): DiffusionReverb's MOD LFO sine at `phase`
   (sin(2 * Float.pi * phase)), the value process truncates into an integer
   comb read offset. */
float gdsp_reverb_diffusion_mod_sin(float phase) GDSP_NONBLOCKING;

/* ---- Reverb lane wiring (ABI 17, FX to C++ item 3) ----
   Each track lane of a GDSPTrackFX runs ... -> gated DELAY -> gated REVERB
   (ReverbProcessor.process): the lane borrows a GDSPReverb (owned on the
   Swift side) and owns its own send gate (5 ms ramp, starts open). A
   borrowed unit is freed only off the audio thread, and never while a
   lane still holds it: adopt NULL or the new unit first. The master lane
   has no reverb: these calls ignore it. */
/* Audio thread (at adoption) or quiescent: the lane's reverb becomes
   `unit` (NULL: none); then, with `unit` and `p->hasParams`,
   gdsp_reverb_update (ReverbProcessor.applyAdopted). */
void gdsp_fx_adopt_reverb(GDSPTrackFX *fx, int32_t lane, GDSPReverb *unit,
                          const GDSPReverbParams *p) GDSP_NONBLOCKING;
/* Any thread: the reverb send's target (1 open, 0 closed; one atomic word). */
void gdsp_fx_reverb_set_send(GDSPTrackFX *fx, int32_t lane, float target) GDSP_NONBLOCKING;
/* Quiescent: snaps the send gain onto its target. */
void gdsp_fx_reverb_settle(GDSPTrackFX *fx, int32_t lane);
/* Quiescent: ReverbProcessor.reset after adoption (unit reset, gate settled). */
void gdsp_fx_reverb_reset(GDSPTrackFX *fx, int32_t lane);
/* Quiescent: ReverbProcessor.predelaySamples (0 with no unit, type OFF or
   a send target <= 0; else gdsp_reverb_predelay_samples, which ignores
   `sampleRate`). */
int32_t gdsp_fx_reverb_predelay(const GDSPTrackFX *fx, int32_t lane, int32_t sampleRate);
/* Tests (quiescent): the lane's unit probe (zeros with none), the frames
   the C++ reverb stage ran and the send's target and gain. */
void gdsp_fx_reverb_probe(const GDSPTrackFX *fx, int32_t lane, GDSPReverbProbe *out);

/* ---- Pass 3 (ABI 17, FX to C++ item 3) ----
   One call for pass 3 of the render callback: clears masterL / masterR,
   then for each track lane t < min(trackCount, GDSP_MAX_TRACKS), in order:
   gdsp_fx_process_lane (FILTER -> CRUSH -> STUTTER -> gated DELAY -> gated
   REVERB) on left[t] / right[t] in place, with row `modBase + t * modStride`
   (NULL when t >= modRows or modBase is NULL); peaks[t] = max |x| over
   both channels (NaN ignored; equals vDSP_maxmgv for finite input; a lane
   whose buffer entry is NULL is skipped with peaks[t] = 0); and,
   unless sumMask excludes it (t < sumMaskCount && !sumMask[t]), the lane
   is added into the master. NULL fx / block / buffers or frames <= 0: no-op. */
typedef struct {
    int32_t frames, stepSamples, trackCount;   /* trackCount <= GDSP_MAX_TRACKS */
    float *const *left; float *const *right;   /* trackCount lane buffers, in place */
    float *masterL, *masterR;                  /* cleared, then the sum */
    const double *modBase; int32_t modStride, modRows;  /* ModOffsetTable FX rows */
    GDSPHandle *voices;                        /* envelopes on the filters, or NULL */
    const bool *sumMask; int32_t sumMaskCount; /* NULL, or false = rendered, not summed; t >= count sums */
    float *peaks;                              /* out: trackCount per-track peaks, or NULL */
} GDSPFXTracksBlock;
/* Audio thread. Allocates nothing. */
void gdsp_fx_process_tracks(GDSPTrackFX *fx, const GDSPFXTracksBlock *b) GDSP_NONBLOCKING;

/* ---- Portable soft clip (ABI 18, FX to C++ item 4) ----
   The master soft clip's portable tanh (cephes style, no libm), once
   written identically to a Swift PortableTanh (deleted in post-migration
   clean-up A); pinned by a golden table and the `release-tanh` fixtures. */
float gdsp_portable_tanh(float x) GDSP_NONBLOCKING;
/* Pin only; x in [0, 18] (outside: undefined). */
float gdsp_portable_exp(float x) GDSP_NONBLOCKING;
/* portableTanh(x) * 0.98 in place. NULL or frames <= 0: no-op. */
void gdsp_soft_clip(float *buf, int32_t frames) GDSP_NONBLOCKING;
/* Pin against Const.softClipCeiling. */
float gdsp_soft_clip_ceiling(void) GDSP_NONBLOCKING;

/* ---- Master bus (ABI 18, FX to C++ item 4) ----
   The master chain's stages run in one C++ unit (GDSPMasterUnit): the
   stages in chain order, at most GDSP_MASTER_MAX_STAGES, each ported bit for
   bit from its Swift MasterBusEffect (deleted in post-migration clean-up A;
   the stored `master-stage` fixtures pin it), dispatched by a switch on the
   stage type. A unit is built off the audio thread for one chain and
   sample rate; an unknown type, or one not ported yet, is a NONE stage that
   passes audio through. */
enum { GDSP_MASTER_NONE = 0, GDSP_MASTER_COMPRESSOR = 1, GDSP_MASTER_TAPE = 2, GDSP_MASTER_TRANSFORMER = 3,
       GDSP_MASTER_VALVE = 4, GDSP_MASTER_CONSOLE = 5, GDSP_MASTER_LIMITER = 6 };
enum { GDSP_MASTER_MAX_STAGES = 8 };
/* Param indices, in the order of the Swift key table MasterParams.keys
   (pinned by a Swift test). */
enum {
    GDSP_MP_COMP_THRESHOLD = 0, GDSP_MP_COMP_RATIO = 1, GDSP_MP_COMP_ATTACK = 2, GDSP_MP_COMP_RELEASE = 3,
    GDSP_MP_COMP_MAKEUP = 4, GDSP_MP_COMP_MIX = 5,
    GDSP_MP_TAPE_DRIVE = 6, GDSP_MP_TAPE_SAT_A = 7, GDSP_MP_TAPE_SAT_K = 8, GDSP_MP_TAPE_HEAD_BUMP = 9,
    GDSP_MP_TAPE_WOW = 10, GDSP_MP_TAPE_FLUTTER = 11, GDSP_MP_TAPE_NOISE = 12, GDSP_MP_TAPE_MIX = 13,
    GDSP_MP_TAPE_SPEED = 14,
    GDSP_MP_XFORM_DRIVE = 15, GDSP_MP_XFORM_SAT = 16, GDSP_MP_XFORM_HP = 17, GDSP_MP_XFORM_RESONANCE = 18,
    GDSP_MP_XFORM_HARMONIC = 19, GDSP_MP_XFORM_FLUX_LEAK = 20, GDSP_MP_XFORM_MIX = 21, GDSP_MP_XFORM_CORE = 22,
    GDSP_MP_VALVE_DRIVE = 23, GDSP_MP_VALVE_BIAS = 24, GDSP_MP_VALVE_SAG_AMT = 25, GDSP_MP_VALVE_SAG_ATK = 26,
    GDSP_MP_VALVE_SAG_REL = 27, GDSP_MP_VALVE_EVEN = 28, GDSP_MP_VALVE_OUT_GAIN = 29, GDSP_MP_VALVE_MIX = 30,
    GDSP_MP_VALVE_TUBE = 31,
    GDSP_MP_BUS_SLEW = 32, GDSP_MP_BUS_CHANNELS = 33, GDSP_MP_BUS_DRIVE = 34, GDSP_MP_BUS_ASYM = 35,
    GDSP_MP_BUS_DENSITY = 36, GDSP_MP_BUS_AIR_FREQ = 37, GDSP_MP_BUS_AIR_GAIN = 38, GDSP_MP_BUS_MIX = 39,
    GDSP_MP_LIM_CEILING = 40, GDSP_MP_LIM_DRIVE = 41,
    GDSP_MASTER_PARAM_COUNT = 42
};
/* The published params (MasterBusChain.Config.params): bit k of `present`
   is set when key k is in the dictionary, v[k] its Double. A stage applies
   only present keys, with the Swift clamps (keep-current-on-missing). */
typedef struct {
    uint64_t present;
    double v[GDSP_MASTER_PARAM_COUNT];
} GDSPMasterParams;
/* One published chain config (MasterBusChain.Config), as the bus adopts it. */
typedef struct {
    int32_t hasParams;                     /* Swift !params.isEmpty */
    uint32_t chainGen;
    int32_t bypassCount, resetGenCount;    /* lengths of the Swift arrays (at most 8) */
    int32_t bypass[GDSP_MASTER_MAX_STAGES];
    uint32_t resetGen[GDSP_MASTER_MAX_STAGES];
    GDSPMasterParams params;
} GDSPMasterConfig;
/* Tests: one stage's state. */
typedef struct {
    int32_t type;                          /* the stage as built (NONE for an unknown type) */
    float gainReductionDb;
    int64_t processedFrames;
    uint32_t rng[2];                       /* Tape: rngState, pinkRngState */
    int32_t preset;                        /* Tape speed, Transformer core, Valve tube, Console channels */
} GDSPMasterStageProbe;
typedef struct GDSPMasterUnit GDSPMasterUnit;

/* Setup (off the audio thread). `count` is clamped to 0...8; `types` may
   be NULL (every stage NONE). The rate follows gdsp_reverb_create's rule
   (<= 0 is 44100, above 192000 clamps). Never NULL. */
GDSPMasterUnit *gdsp_master_unit_create(const int32_t *types, int32_t count, int32_t sampleRate);
void gdsp_master_unit_destroy(GDSPMasterUnit *u);
int32_t gdsp_master_unit_count(const GDSPMasterUnit *u);
int32_t gdsp_master_unit_rate(const GDSPMasterUnit *u);
/* Audio thread. Stage out of range or NULL: no-op. */
void gdsp_master_unit_update(GDSPMasterUnit *u, int32_t stage, const GDSPMasterParams *p) GDSP_NONBLOCKING;
void gdsp_master_unit_reset(GDSPMasterUnit *u, int32_t stage) GDSP_NONBLOCKING;
/* One stage, ignoring bypass (the stage-level tests and `master-stage` fixtures). */
void gdsp_master_unit_process(GDSPMasterUnit *u, int32_t stage, float *left, float *right,
                              int32_t frames) GDSP_NONBLOCKING;
/* Tests (quiescent): zeros for a stage out of range. */
void gdsp_master_unit_probe(const GDSPMasterUnit *u, int32_t stage, GDSPMasterStageProbe *out);
/* The first stage of `type`'s gain reduction in dB, else 0 (meters). */
float gdsp_master_unit_gain_reduction(const GDSPMasterUnit *u, int32_t type) GDSP_NONBLOCKING;

/* The bus: one per MasterBusChain, persistent across chains. It holds the
   audio side's adoption state (chain count, per-stage reset counts and
   bypass) and borrows the adopted unit, which its Swift owner frees on the
   writer's thread (never the bus). Create / destroy are setup. */
typedef struct GDSPMasterBus GDSPMasterBus;
GDSPMasterBus *gdsp_master_bus_create(void);
void gdsp_master_bus_destroy(GDSPMasterBus *b);
/* Audio thread (or quiescent): adopt one published config for `unit`
   (NULL: no stages), MasterBusChain.applyAdopted line for line. A new
   chainGen copies the reset counts without resetting; params go to every
   stage when hasParams; a stage past bypassCount keeps its applied bypass
   (false on a new chain); a stage whose reset count moved within the same
   chain resets. bypassCount and resetGenCount are clamped to 0...8.
   A NULL unit takes the chainGen and the config's bypass and reset counts
   (every entry) without resetting, so a later adopt of the same chain's
   unit resets nothing. NULL bus or config: no-op.
   Contract (the caller enforces it; MasterChainUnit, Task 13): the bus
   keeps `unit` between blocks, so the unit must outlive the next adopt that
   replaces it: free a unit only after a block has adopted its successor.
   Every reader acquire that returns a new config must be followed by this
   adopt before the next gdsp_master_bus_process, so the bus never holds a
   unit its owner may free. */
void gdsp_master_bus_adopt(GDSPMasterBus *b, GDSPMasterUnit *unit, const GDSPMasterConfig *c) GDSP_NONBLOCKING;
/* Audio thread: every stage of the adopted unit whose applied bypass is
   off, in order, in place. NULL bus, unit or buffers, or frames <= 0: no-op. */
void gdsp_master_bus_process(GDSPMasterBus *b, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
/* Tests (quiescent). */
typedef struct {
    const GDSPMasterUnit *unit;
    uint32_t appliedChainGen;
    uint32_t appliedResetGen[GDSP_MASTER_MAX_STAGES];
    int32_t appliedBypass[GDSP_MASTER_MAX_STAGES];
    int64_t processedFrames;               /* frames the bus processed (not per stage):
                                              a NULL unit counts none, a unit of zero
                                              stages counts every frame */
} GDSPMasterBusProbe;
void gdsp_master_bus_probe(const GDSPMasterBus *b, GDSPMasterBusProbe *out);

/* ---- Pass 4 (ABI 18, FX to C++ item 4) ----
   One block of the render callback's pass 4, in today's order: the master
   lane's FILTER -> CRUSH -> STUTTER (through `fx`'s GDSP_FX_MASTER_LANE;
   skipped when `fx` is NULL),
   the bus (gdsp_master_bus_process, as adopted), the portable soft clip on
   both channels, the per-channel peaks of |x| after it (NaN ignored), and
   the copy of each channel to its device buffer when non-NULL. The sum of
   the tracks into the master buffers stays in pass 3
   (gdsp_fx_process_tracks).
   `frames` is not capped here: every non-NULL buffer must hold at least
   `frames` floats, and callers pass at most GDSP_MAX_FRAMES (the callback's
   chunk; MasterBusChain.processPass4 clamps to its buffers' capacity).
   `outL` / `outR` may alias `masterL` / `masterR` (the copy is then a
   no-op).
   The peaks ignore NaN (max of |x| from 0), so on a block with a NaN in
   the master they may differ from vDSP_maxmgv (ruling 16), which the
   former Swift pass 4 used. */
typedef struct {
    int32_t frames, stepSamples;
    float *masterL, *masterR;   /* in place: master lane FX (unless fx NULL), chain, soft clip */
    float *outL, *outR;         /* copy of the result, or NULL; may alias masterL / masterR */
    float *peaks;               /* out: [2] (left, right), post soft clip, NaN ignored, or NULL */
} GDSPMasterBlock;
/* Audio thread. NULL bus, block or master buffer, or frames <= 0: no-op. */
void gdsp_master_process(GDSPMasterBus *b, GDSPTrackFX *fx, const GDSPMasterBlock *blk) GDSP_NONBLOCKING;

/* Pin: BiquadFilter's coefficients through the shared Swift-exact biquad.
   kind 0 lowpass (freq, q), 1 highpass (freq, q), 2 bandpass (center,
   bandwidth), 3 peak (freq, gain dB, q), 4 highShelf (freq, gain dB, q);
   out: b0 b1 b2 a1 a2. An unknown kind writes zeros. */
void gdsp_master_biquad(int32_t kind, float freq, float gainOrBandwidth, float q, float sampleRate,
                        float out[5]);

/* Pin: gdsp::master::swiftFloat, Swift's Float(Double) (round to nearest,
   +-inf from FLT_MAX plus half an ulp on, NaN kept). */
float gdsp_master_swift_float(double d);

/* Pin: the 4x waveshaper oversampler's 43 halfband taps (the bit patterns
   of WaveshaperOversampler2x.taps); returns 43. */
int32_t gdsp_master_os_taps(float out[43]);
/* Pin: a fresh Oversampler4x over `in` (frames samples) into `out`, with
   curve 0 identity or 1 `2 * portableTanhScalar(x * drive / 2)` (the
   portable tanh since ABI 20). Setup-thread test seam. */
void gdsp_master_os4x_run(int32_t curve, float drive, const float *in, float *out, int32_t frames);
/* Pin: the same over the split form Valve runs (Oversampler4x::up4, the
   curve on the four 4x points, down4); bit identical to
   gdsp_master_os4x_run. Setup-thread test seam. */
void gdsp_master_os4x_run_split(int32_t curve, float drive, const float *in, float *out, int32_t frames);

/* ---- ABI 20 (post-migration clean-up B) ---- */

/* Test-only, setup thread. The block ramp shared by the delays and the
   reverbs (gdsp::delay::Ramp, DelayCore.h): sample i (1-based) of an
   n-frame ramp is start + i * ((target - start) / n) below n and exactly
   the target from n on. Writes `calls` values of next() to `out`.
   mode 0: a ramp snapped at `start`, begin(target, frames).
   mode 1: an unprimed ramp, beginBlock(target, modulated = true, frames),
           which snaps: every value is the target (`start` is unused).
   mode 2: mode 0 run for `frames` calls, then land() and snap(start):
           every value is `start`.
   mode 3: mode 0 run for `frames / 2` calls, then reset(): every value is
           the one the ramp had reached (`start` when frames / 2 is 0).
   frames <= 0 is a one-frame ramp (the first next() is the target).
   NULL out or calls <= 0: no-op. */
void gdsp_debug_ramp(int32_t mode, float start, float target, int32_t frames, int32_t calls, float *out);

/* Pins: the portable sin, cos and exp2 (PortableMath.h; no libm, every
   constant a bit pattern, the same bits on every IEEE-754 platform). They
   stand at the FX sites Darwin used to rewrite: the biquad factories,
   Spring's rotation, Modal's bank, the Per-Band crossover (sin / cos of one
   value, fused into __sincosf_stret) and Valve's bias curve and Granular's
   pitch ratios (pow(2, x), rewritten to exp2f).
   sin / cos: within about half an ulp for |x| < 2^20; from there on sin
   is a signed 0 and cos 1; an infinity gives NaN, NaN returns the input;
   sin(-0) is -0.
   exp2: [-126, 128); below it 0, at or above it +inf; NaN returns the
   input. */
float gdsp_portable_sin(float x) GDSP_NONBLOCKING;
float gdsp_portable_cos(float x) GDSP_NONBLOCKING;
float gdsp_portable_exp2(float x) GDSP_NONBLOCKING;
/* Pins: the portable exp (any argument; gdsp_portable_exp above is the
   soft clip's [0, 18] helper), 10^x and log10 of the master path
   (PortableMath.h), each within about half an ulp.
   exp_wide: 0 below -87.25, +inf from 88.7228394 on.
   exp10: 0 below -37.875, +inf from 38.5318413 on.
   log10: subnormals included; 0 gives -inf, a negative number NaN, +inf
   itself. NaN returns the input in all three. */
float gdsp_portable_exp_wide(float x) GDSP_NONBLOCKING;
float gdsp_portable_exp10(float x) GDSP_NONBLOCKING;
float gdsp_portable_log10(float x) GDSP_NONBLOCKING;
/* Pin: portableSinScalar, the branched form of gdsp_portable_sin that
   Tape's wow / flutter calls; the same bits. */
float gdsp_portable_sin_scalar(float x) GDSP_NONBLOCKING;
/* Pin: portableTanhScalar, the branched form of gdsp_portable_tanh that
   the master stages call per sample; the same bits for every input. */
float gdsp_portable_tanh_scalar(float x) GDSP_NONBLOCKING;

/* ---- ABI 21 (portable libm follow-up) ---- */

/* Pins: the portable pow and natural log (PortableMath.h), float in and
   out, double inside, within about half an ulp; no libm, every constant a
   bit pattern, the same bits on every IEEE-754 platform.
   pow: C99's special values (pow(x, +-0) = 1 and pow(1, y) = 1 for any x
   and y, NaN included; pow(x, 1) = x; a negative x with an integer y takes
   the sign by y's parity, with a non-integer y gives NaN; +-0 and
   infinities as C99); a computed result below the smallest normal float
   is 0 (pow(x, 1) returns x as is), above FLT_MAX +inf. NaN returns the NaN argument.
   log: subnormals included; 0 (either sign) gives -inf, a negative number
   NaN, +inf itself; NaN returns the input. */
float gdsp_portable_pow(float x, float y) GDSP_NONBLOCKING;
float gdsp_portable_log(float x) GDSP_NONBLOCKING;
/* Pins: the portable double exp, exp2, natural log, log1p and pow
   (PortableMathD.h). Within 2 double ulps of a correctly rounded result
   (pow: within 2 + 3 |y ln x| double ulps for |y ln x| <= 64; beyond,
   the bits are pinned but no accuracy is claimed). A computed result
   below 2^-1022 is 0 (pow(x, 1) returns x as is); NaN returns the NaN
   argument.
   exp: +inf above 709.78; exp2: +inf from 1024 on.
   log: subnormals included; 0 gives -inf, a negative number NaN, +inf
   itself. log1p: -1 gives -inf, below -1 NaN; |x| < 2^-54 returns x.
   pow: the special values of gdsp_portable_pow. */
double gdsp_portable_exp_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_exp2_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_log_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_log1p_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_pow_d(double x, double y) GDSP_NONBLOCKING;
/* Pins: the portable double sin, cos, tan, tanh and atan2
   (PortableMathD.h, Task 3). Within 2 double ulps of a correctly rounded
   result (measured: under one ulp). NaN returns the NaN argument (atan2:
   y first); odd functions keep -0.
   sin, cos, tan: accuracy claimed for |x| <= 2^10 (degrading slowly
   beyond); an infinity gives NaN; |x| < 2^-27: sin and tan return x, cos
   1; |x| >= 2^20: sin and tan a signed 0, cos 1.
   tanh: |x| < 2^-27 returns x; from |x| = 22 on +-1.
   atan2: C99's special values for zeros and infinities; accuracy claimed
   for all finite arguments; a result below 2^-1022 is a signed 0. */
double gdsp_portable_sin_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_cos_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_tan_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_tanh_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_atan2_d(double y, double x) GDSP_NONBLOCKING;
/* Pins (Task 10): tanh(x) / x of the filter's SVF pivot (PortableMathD.h
   portableTanhXdX: within 2 double ulps; even bit for bit; 1 at 0, 0 at
   the infinities, NaN returns the input), and the branch-free forms of the
   double exp and log1p the filter's ADAA runs over a chunk (the same bits
   as gdsp_portable_exp_d and _log1p_d for every input). */
double gdsp_portable_tanh_xdx_d(double x) GDSP_NONBLOCKING;
double gdsp_portable_exp_d_branch_free(double x) GDSP_NONBLOCKING;
double gdsp_portable_log1p_d_branch_free(double x) GDSP_NONBLOCKING;

#if defined(__cplusplus)
}
#endif
