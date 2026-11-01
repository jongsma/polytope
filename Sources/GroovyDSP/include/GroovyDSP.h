// GroovyDSP: real-time C++ render core for Polytope (codebase GroovyBox).
// Plain C API so the Swift module does not need C++ interop.
#pragma once
#include <stdint.h>

#if defined(__cplusplus)
#define GDSP_NONBLOCKING [[clang::nonblocking]]
extern "C" {
#else
#define GDSP_NONBLOCKING
#endif

/// Bumped when the C API changes shape.
int32_t gdsp_abi_version(void);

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
    float aux[16];                  /* gdsp_prepare(base) */
    float auxDrifted[16];           /* gdsp_prepare(drifted) */
} GDSPTrackSetup;

typedef struct {
    int32_t type;      /* TRIGGER / CHOKE */
    int32_t track;
    int32_t offset;    /* sample offset in this block (TRIGGER: the voice
                          starts here; CHOKE: the fade starts here) */
    int32_t noteIndex; /* 0..20, or -1 for no note (tonal engines play C2) */
    float velocity;
    float gain;        /* track gain at trigger */
    float pan;         /* voice pan (stems: -+panSpread) */
    int32_t panRole;   /* GDSP_PAN_* */
    int32_t stemB;     /* TRIGGER: 1 = use drifted params + gainDrifted.
                          CHOKE: 1 = spare voices triggered in this block
                          at an offset >= this event's offset */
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
/* Stop every voice (export / tests). Not on the audio thread. */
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

/* Test-only. 0 turns off the per-sample param ramp of voices triggered
   afterwards (the click-test mutant); 1 restores it. Per handle. */
void gdsp_debug_set_smoothing(GDSPHandle *h, int32_t on);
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

/* Test-only probes. */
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

#if defined(__cplusplus)
}
#endif
