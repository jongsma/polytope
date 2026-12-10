# FX to C++ 2/4: the delays -- plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task by task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** every delay type (Euclidean, BBD, Per-Band, Pitch-Shift wrapper, Waveguide), the shared delay frame (typed params, LFO offsets, MIX ramp, glides, BPM sync) and the send gate run inside the C++ track-FX lane, fed by a plain C params struct, proven bit-identical to the Swift reference (the gate within -120 dB). *(Superseded for the gate: see "As built: portable send gate" below.)*

**Architecture:** each delay type becomes a C++ unit (`GDSPDelay`, one allocation per type, switch-dispatched on the type id) created off the audio thread by `gdsp_delay_create` and owned on the Swift side by a `DelayUnit` wrapper class held in the `TripleBuffer` slot (as `PitchShiftDelay` owns its C++ core today), so it is freed on the writer's thread when the slot is overwritten. The published config is `GDSPDelayParams` (type, every param as the dictionary's Double, the Euclidean pattern as a fixed array, a borrowed Per-Band bank pointer). `TrackFXChain.process` adopts the newest delay config at the same point as today's `DelayProcessor.applyModulation` (per lane, per block, before the delay runs), and `gdsp_fx_process_lane` now runs FILTER -> CRUSH -> STUTTER -> gated DELAY. The send gate (`gdsp::SendGate`, item 1) moves into each track lane. Reverb and the sum stay Swift until item 3. The Swift `DelayProcessor` and effects stay as the reference, reachable through `TrackFXChain.referenceMode`.

**Tech Stack:** C++20 (GroovyDSP, C API), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-12-09-fx-to-cpp-design.md` (item 2). Item 1's plan and code are the pattern: `docs/plans/2026-12-09-fx-to-cpp-1-plan.md`, `Sources/GroovyDSP/TrackFX.*`, `SendGate.*`, `Sources/GroovyBox/Sequencer/TrackFXChain.swift`, `Tests/GroovyBoxTests/{TrackFXFidelityTests,SendGateFidelityTests,TrackFXPipelineIdentityTests}.swift`, `Support/TrackFXFidelity.swift`. Done when: `TODO.md` Loop queue "FX to C++ 2/4".

## Global Constraints

- CLAUDE.md C++ rules: `-ffp-contract=off`, no exceptions / RTTI, every audio-thread function `GDSP_NONBLOCKING` (repeated on out-of-line definitions), setup functions unmarked, all storage allocated at create, no allocation / lock / ObjC on the audio thread. No unions, virtual calls or function pointers in the dispatch (switch on the type id, as `VoiceSet`).
- No Apple API in `Sources/GroovyDSP` (no vDSP, Accelerate, CoreFoundation): portable C++20. Plain loops in the Swift operation order. `vDSP_vclr` becomes a zero loop / `memset` (exact).
- Swift float maths to mirror exactly: Swift `Float.pi` is `gdsp::kSwiftPi` (0x40490FDA, not `float(M_PI)`); Swift `min` / `max` are `y < x ? y : x` / `y >= x ? y : x` (move item 1's `swiftMin` / `swiftMax` from `TrackFX.cpp`'s anonymous namespace into `DSPCore.h`, with float overloads); `exp`, `sin`, `pow`, `tan` on Float / Double are `expf`, `sinf`, `powf`, `tan` (same libm); literal expressions keep Swift's left-to-right order and types (`2 * Float.pi * 5.0 / sr` is `((2 * pi) * 5) / sr` in float); Swift `Int(x)` truncates; Swift `%` is C++ `%` (use `int64_t` for Swift `Int` arithmetic).
- Proof bar: bit-identical where possible, never above -120 dB peak difference. The delays are plain float maths and must be bit-identical; only the gate (`vDSP_vramp` / `vDSP_vma` in the Swift reference) is held to -120 dB. A difference above the bar is a bug, not a tolerance to raise; if a bar cannot be met the item becomes `[?]` for the user's ear.
- Hashes (`CleanupRenderIdentityTests`, `HandoffIdentityTests`, `VelocityIdentityTests`, `FMBitIdentityTests`, `StreamedIdentityGuardTests`, `TrackLengthIdentityTests`, `ModulationGoldenTests`, `FilterSteadyIdentityTests`) are tripwires: re-record one only after a test shows the new render of the same case within -120 dB of the Swift pipeline's render (`referenceMode`), and name each re-recorded hash with its measured difference in the commit message.
- `AudioThreadSafetyTests` stay at zero allocations and frees on the render thread, across a type switch, a bypass, a band-count change, a reset and a stem export.
- CPU: judge only from an interleaved A/B (CLAUDE.md gotcha "Benchmark runs in separate sessions differ by several percent"). Release `StreamingBenchmark` means must not rise against the Task 1 baseline.
- No sound change, no new parameter, no UI change, no manual or release-note change. *(Superseded for the gate: see "As built: portable send gate" below.)*
- Swift Testing; never render with unseeded randomness (Gotcha); render tests assert audibility before comparing (Gotcha `SequencerPattern()` is silent); every two-sided comparison asserts the effect really engaged (wet output differs from the dry input by more than -40 dB). Cases that cannot differ from the dry input as set (MIX 0, a send settled closed with no tail) end with blocks at MIX 1 / the send open, and the check runs on those blocks, so the delay lines' contents are still compared. A long-tail case asserts the tail is audible in the silent part (peak above -80 dB after the input ends) on both sides. A NaN-flush case asserts both sides are finite again from the block after the NaN and engaged there (`compare` counts NaN on both sides as equal, so two renders stuck at NaN would pass).
- A two-pipeline comparison (C++ against `referenceMode`) must prove it is not vacuous: the reference side's C++ delay stage never ran (`delayProbe(lane:).processedFrames == 0`) while the C++ side's did, and the render differs from the same case with the delays off. Set delays through the UI state (`patternView` trackFX edit + `applyAllTrackFX`), never only through the engine setter (item 1 Global Constraints: export and un-bypass rebuild from `patternView`). Exports use `dry: false`.
- New `.cpp` / `.swift` files: `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same task.
- Commit prefixes `feat:` / `test:` / `refactor:` / `docs:`; first line under 70 chars; no emojis; Co-Authored-By trailer as the session requires.
- Review: every task review and the whole-branch review run on the **Fable** model.

## Review Focus

- Hostile params from an old or corrupt preset (NaN / inf / huge `dl_chip`, `dl_steps`, `dl_taps`, `dl_bands`, `dl_preset`; `dl_time` 0, negative or inf; `dl_bpm` 0 or negative; `dl_div` -3 or 40): Swift traps on some `Int(...)` conversions; C++ must stay finite where Swift traps, with no undefined behaviour (clamp before every float-to-int conversion) and equal Swift wherever Swift is defined (Tasks 2-6, `hostileParams`).
- A bypass followed by a type switch inside the 5 ms gate ramp, and a type switch to Off while a tail rings: the gate keeps its ramp across the switch, Off settles it, and the old unit is freed only on the writer side (Task 7, `typeSwitchDuringGateRamp`; Task 10, `typeSwitchFlurryNoAlloc`).
- A BPM change on a synced delay while a `dlDiv*` LFO is active and a glide is in flight: same echo positions as Swift on the block the new params land (Tasks 3, 4 and 2, `bpmChangeMidGlide`; Task 10, `bpmChangeLive`).
- Several Per-Band band-count publishes between two callbacks (2 -> 4 -> 3): only the newest is adopted, the borrowed bank is never one whose last owner was freed (Task 5, `bandCountFlurry`; Task 8, `bandFlurryKeepsBankAlive`; Task 10, `perBandFlurryNoAlloc`).
- An export started while playing: its own units and gates, the live delay lines and gates untouched (Task 9, `exportLeavesLiveDelaysAlone`).

## Rulings (decisions the design left to the builder)

1. One C++ unit per delay type behind one opaque `GDSPDelay` (type id + a pointer to that type's state, switch dispatch). Only the selected type's storage exists, as today. (Cost if wrong: a refactor of the dispatch, no sound change.)
2. Unit lifetime is owned by a Swift `DelayUnit` class in the `DelayConfig` slot (deinit calls `gdsp_delay_destroy`), carried forward across param publishes, so the TripleBuffer release rule frees it on the writer's thread. The Per-Band bank is the same: a `DelayBank` class (`gdsp_delay_bank_create`) in the slot, its raw pointer in `GDSPDelayParams.bank`, borrowed by the unit at adoption (pointer compared, as `bankAddress` today). A plugin wrapper will need its own owner; that is the plugin project's call. (Cost if wrong: a C++-side ref count later; no audio change.)
3. `GDSPDelayParams` carries every param as the dictionary's `Double`, with each missing key replaced in Swift by that type's `?? default` (`GDSPDelayParams(type:params:bank:)`, `bank` defaulting to nil), so C++ never sees "missing"; C++ applies each type's `updateParams` clamps and conversions. (Cost if wrong: a presence mask in the struct; tests unchanged.)
4. The Euclidean layout is a fixed `uint8_t pattern[32]` built on the UI thread by `EuclideanGenerator` at every publish (cheap, full state). C++ copies it when its `(patternSteps, patternTaps)` differ from the unit's, as Swift's prepared path does. A struct whose pattern steps / taps disagree with the clamped `steps` / `taps` (unreachable from Swift) uses the pattern's own steps / taps. The C++ unit's default pattern (16 steps, 5 taps, needed at create) is a literal table pinned to `EuclideanGenerator(k: 5, n: 16)`. (Cost if wrong: none to sound.)
5. Every C++ unit renders at its creation sample rate; the `sampleRate` the Swift `process` receives is always `Const.sampleRate`, equal to it. Euclidean keeps its literal `44100` in `rebuildTaps` (a Swift quirk; mirrored, not fixed: no sound change). (Cost if wrong: a non-44.1 kHz host plays Euclidean taps at the wrong spacing; the plugin project fixes it with the user's ear.)
6. The knob table grows a typed lookup: `gdsp_fx_knob_typed` / `gdsp_fx_modulated_typed(target, delayType, reverbType, ...)` cover every delay target per type (reverb targets return 0 until item 3); `gdsp_delay_division_ms` and `gdsp_delay_modulated_ms` port `DelayDivision.msAt` / `modulatedMs`. Swift keeps its own `delayParams(bpm:)` (UI thread); a test pins both to C++. (Cost if wrong: none; one source in practice via the pins.)
7. The delay stage runs inside `gdsp_fx_process_lane` after STUTTER on track lanes only; adoption of a new delay config stays in Swift glue (`TripleBuffer.acquire`, then `gdsp_fx_adopt_delay`) right before the lane call, the same block point as today's `applyModulation`. Item 3 appends reverb after it. (Cost if wrong: an extra C call per lane; no sound change.)
8. The gate's chunk rule mirrors `DelayProcessor.process` exactly: a call longer than `GDSP_MAX_FRAMES` with the send not open-and-settled is gated chunk by chunk (`processInChunks`), any other call runs the unit once over all frames (block-dependent state such as the MIX ramp and Euclidean's 512-sample crossfade must see the same block sizes). (Cost if wrong: a fidelity case fails; caught by `oversizeCallsMatch`.)
9. Reference mode: `TrackFXChain.referenceMode` (setup only, before rendering) also builds one Swift `DelayProcessor` per track lane from the latest publish and send target; while on, every `configure` / `setSendOpen` / `reset` goes to both sides, and `process` renders the Swift delay instead of the C++ stage. Removed with the Swift FX in item 4. (Cost if wrong: test-only code.)
10. Expected result: no hash moves unless its case ramps a delay send (the gate is -120 dB, not bit-exact); any moved hash follows the re-record rule. *(Superseded for the gate: see "As built: portable send gate" below.)*
11. ABI 16.
12. Ruling: a NaN `dl_mix`, `dl_filter` or `dl_decay` outputs NaN on both sides: the Swift reference is defined there (no trap) and produces NaN, and C++ keeps that behaviour bit for bit instead of cleaning it, so equality with Swift wins over finiteness wherever Swift is defined. (Cost if wrong: a corrupt preset with one of these NaN keys silences that track's delay output in both pipelines, as today; a later item can sanitise the params on publish in Swift, for both sides at once.)

13. Ruling (review of Tasks 4 and 5, recorded in Task 8; no code change): BBD `dl_drive` inf or 1e300 and `dl_lfo_rate` inf, and Per-Band `dl_mix` and `dl_filter` (which Per-Band does not clamp) give NaN output or a frozen wet path, identically on both sides: the Swift reference is defined there and C++ matches it bit for bit (the `hostileParams` cases), as ruling 12. (Cost if wrong: a corrupt preset with one of these values silences or freezes that track's delay in both pipelines; a later item can clamp them on publish in Swift, for both sides at once. Out of scope here.)

## C API (Tasks 2 and 7 define it; later tasks use these names)

In `Sources/GroovyDSP/include/GroovyDSP.h`, ABI 16:

```c
/* ---- Delays (ABI 16, FX to C++ item 2) ---- */
enum { GDSP_DELAY_OFF = 0, GDSP_DELAY_EUCLIDEAN = 1, GDSP_DELAY_BBD = 2,
       GDSP_DELAY_PERBAND = 3, GDSP_DELAY_PITCH = 4, GDSP_DELAY_WAVEGUIDE = 5 };
typedef struct GDSPDelay GDSPDelay;
typedef struct GDSPDelayBank GDSPDelayBank;
typedef struct {
    int32_t type;
    int32_t hasParams;   /* 0: DelayConfig.params == nil (nothing applied) */
    double mix, feedback, time, sync, div, bpm;             /* shared keys */
    double steps, taps, decay, filter;                      /* Euclidean (filter: also Per-Band, Pitch) */
    double chip, drive, tone, lfoRate, lfoDepth;            /* BBD (drive: also Waveguide) */
    double bands, base, spread, tilt;                       /* Per-Band */
    double shift, grain;                                    /* Pitch */
    double freq, preset, loss, impedance;                   /* Waveguide */
    uint8_t pattern[32]; int32_t patternSteps, patternTaps; /* Euclidean layout */
    GDSPDelayBank *bank;                                    /* Per-Band, borrowed, or NULL */
} GDSPDelayParams;
typedef struct {
    int32_t type, bandCount, gliding, crossfadeRemain;
    float slew[4], lineGain[4];
    double decaySeconds;
    const void *bank;
    int64_t processedFrames;       /* lane probe only: frames the C++ delay stage ran */
    float sendTarget, sendCurrent; /* lane probe only */
} GDSPDelayProbe;

GDSPDelay *gdsp_delay_create(int32_t type, int32_t sampleRate);   /* NULL for OFF / unknown */
void gdsp_delay_destroy(GDSPDelay *d);
GDSPDelayBank *gdsp_delay_bank_create(int32_t bands, int32_t sampleRate);
void gdsp_delay_bank_destroy(GDSPDelayBank *b);
int32_t gdsp_delay_type(const GDSPDelay *d);
/* DelayEffect.updateParams(_:prepared:) */
void gdsp_delay_update(GDSPDelay *d, const GDSPDelayParams *p) GDSP_NONBLOCKING;
/* DelayEffect.applyModulation: modRow = GDSP_MODTARGET_COUNT offsets or NULL (zeros) */
void gdsp_delay_modulate(GDSPDelay *d, const double *modRow) GDSP_NONBLOCKING;
void gdsp_delay_process(GDSPDelay *d, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void gdsp_delay_reset(GDSPDelay *d);
int32_t gdsp_delay_longest_samples(const GDSPDelay *d, int32_t sampleRate);
void gdsp_delay_probe(const GDSPDelay *d, GDSPDelayProbe *out);
GDSPPitchShift *gdsp_delay_pitchshift(GDSPDelay *d);   /* type 4's core (debug stats), else NULL */
/* Euclidean default layout (16 steps, 5 taps) as C++ holds it (pin test). */
void gdsp_delay_default_pattern(uint8_t out[32]);

/* Knob law per delay / reverb type (ModTarget.knob(delayType:reverbType:)). */
int32_t gdsp_fx_knob_typed(int32_t target, int32_t delayType, int32_t reverbType,
                           double *lo, double *hi, double *curve, int32_t *stepped);
double gdsp_fx_modulated_typed(int32_t target, int32_t delayType, int32_t reverbType,
                               double base, double offset) GDSP_NONBLOCKING;
double gdsp_delay_division_ms(int64_t index, double bpm) GDSP_NONBLOCKING;
double gdsp_delay_modulated_ms(double baseMs, int32_t sync, double div, double bpm,
                               double timeOffset, double divOffset,
                               int32_t delayType, int32_t divTarget) GDSP_NONBLOCKING;

/* Lane wiring (Task 7) */
void gdsp_fx_adopt_delay(GDSPTrackFX *fx, int32_t lane, GDSPDelay *unit,
                         const GDSPDelayParams *p) GDSP_NONBLOCKING;
void gdsp_fx_delay_set_send(GDSPTrackFX *fx, int32_t lane, float target) GDSP_NONBLOCKING;
void gdsp_fx_delay_settle(GDSPTrackFX *fx, int32_t lane);
void gdsp_fx_delay_reset(GDSPTrackFX *fx, int32_t lane);
int32_t gdsp_fx_delay_longest(const GDSPTrackFX *fx, int32_t lane, int32_t sampleRate);
void gdsp_fx_delay_probe(const GDSPTrackFX *fx, int32_t lane, GDSPDelayProbe *out);
```

`GDSPFXBlock` gains nothing: the delay reads `block->modRow` (NULL reads zeros, as `FXModulation(storage: nil)`).

---

### Task 1: Benchmark baseline with every delay type

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`

**Interfaces:** Produces the baseline commit the Task 11 A/B builds against.

- [ ] **Step 1:** Add three cases to the `wholeCallbackCPU` arguments next to "Waveguide sends", built like it (every track a delay, reverb type 1, send open): `"Waveguide BBD sends"` (type 2, chip 0, LFO depth 0.2, rate 3), `"Waveguide WG sends"` (type 5, defaults), `"Waveguide delays modulated"` (type 1 on tracks 0-2, BBD on 3-5, one LFO at 2 Hz sine amount 0.3 bound to `dlMix` and `dlTime` on tracks 0 and 3, so the glide and MIX-ramp paths run). Uses today's `DelayProcessor` code.
- [ ] **Step 2:** Run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` once to see every case prints `BENCH ... mean` (the numbers are not the baseline; Task 11 measures interleaved).
- [ ] **Step 3:** Commit `test: benchmark cases for every delay type`. Note its hash in this plan under "Benchmark".

---

### Task 2: Delay frame in C++, knob table, Pitch-Shift wrapper

**Files:**
- Create: `Sources/GroovyDSP/Delay.h`, `Sources/GroovyDSP/Delay.cpp` (frame, dispatch, API, Pitch wrapper), `Sources/GroovyDSP/DelayCore.h` (ports of `CircularBuffer`, `SlewedLength`, `BlockRamp`, the Padé `tanhApprox`)
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (the delay block above minus lane wiring, plus a `GDSP_MODTARGET_DL_*` constant per delay target the units read), `Sources/GroovyDSP/GroovyDSP.cpp` (ABI 16), `Sources/GroovyDSP/TrackFX.cpp` (typed knob table), `Sources/GroovyDSP/DSPCore.h` (`swiftMin` / `swiftMax`), `GroovyBox.xcodeproj`
- Create: `Sources/GroovyBox/DSP/DelayParams.swift` (`extension GDSPDelayParams { init(type: Int, params: [String: Double]?, bank: OpaquePointer? = nil) }`)
- Modify tests: `GroovyDSPScaffoldTests.swift`, `GroovyDSPFoundationTests.swift` (ABI 16)
- Create tests: `Tests/GroovyBoxTests/DelayFidelityTests.swift`, `Tests/GroovyBoxTests/Support/DelayFidelity.swift`

**Interfaces:**
- Produces: the C API (unit, knob, division); `GDSPDelayParams(type:params:bank:)` (missing key -> that type's Swift `?? default`; `hasParams = params != nil`; for type 1 the pattern from `EuclideanGenerator` for the clamped steps / taps, `EuclideanDelay.layoutKey`); `gdsp::delay` namespace with `CircBuf` (`write`, `read(int64_t)`, `readLinear(float)`, `clear`; storage `new float[capacity]()`, touched at create), `Slew` (`next(target, maxStep = 0.5f)`, `isSettled`, `reset`), `Ramp` (the full `BlockRamp` incl. `beginBlock` trailing-glide rule and priming), `Offsets` (the row copied per type in `gdsp_delay_modulate`).
- Test support `DelayFidelity`:
  - `struct Block { var frames: Int; var params: [String: Double]?? = .none  /* .some(nil) = adopt a nil-params config */; var mod: [ModTarget: Double] = [:]; var reset = false }`.
  - `static func renderSwift(type: Int, sampleRate: Int = 44100, _ blocks: [Block], input:) -> (l: [Float], r: [Float])`: one Swift effect from `DelayProcessor.makeEffect`, `updateParams(_:prepared:)` with `prepare(params, previous:)` exactly as the processor does (carrying the previous prepared forward), `applyModulation` with a `ModOffsetTable` row, then `process`; `reset()` for `reset`.
  - `static func renderCpp(...)`: the same through `gdsp_delay_create` / `gdsp_delay_update` / `gdsp_delay_modulate` / `gdsp_delay_process` / `gdsp_delay_reset`, with banks from `gdsp_delay_bank_create` when the Swift `prepare` would build one.
  - `static func longTail(type:params:) -> [Block]`: 0.5 s of input then 10 s of silence (blocks of 512).
  - Reuse `TrackFXFidelity.input` and `TrackFXFidelity.compare`.

- [ ] **Step 1: Write the failing tests** (suite "Delay fidelity", frame and Pitch):
  - `delayModTargetIndicesPinned`: every `GDSP_MODTARGET_DL_*` constant the units read (added to the enum in `GroovyDSP.h` next to item 1's) equals its `ModTarget.index`, and `GDSP_MODTARGET_COUNT == ModTarget.count`.
  - `typedKnobTableMatchesModTarget`: for every `ModTarget` in the delay group and every `delayType` in -1...6: `gdsp_fx_knob_typed(...) == 1` exactly when `knob(delayType:) != nil`, with equal lo / hi / curve and `stepped == (behaviour == .stepped)`; non-delay targets agree with item 1's `gdsp_fx_knob`; reverb targets return 0.
  - `typedModulatedMatchesSwift`: each delay target x each type that has it x bases {lo, hi, mid, lo - 1, hi + 1, NaN, inf} x offsets {-1.5 ... 1.5 step 0.01, 0, 1e-9, -1e-9}: bit pattern equal to `modulated(_:by:delayType:)`.
  - `divisionMsMatchesSwift`: index -3...20 x bpm {0.5, 1, 0, -5, 60, 97, 120, 300}: `gdsp_delay_division_ms` bit-equal to `DelayDivision.msAt`; `gdsp_delay_modulated_ms` bit-equal to `DelayDivision.modulatedMs` over sync {0, 1} x div {0, 5, 16} x both offsets in {-1, -0.3, 0, 0.2, 1} x delay types 1, 2, 4 with their div targets.
  - `defaultPatternMatchesGenerator`: `gdsp_delay_default_pattern` equals `EuclideanGenerator(k: 5, n: 16).generate()`; `PitchShiftDelay.maxFeedback == 1.2`.
  - `pitchDefaultsAndExtremes` (parameterised): the default dict (`TrackFXUIState` with `delayType = 4`, `delayParams(bpm: 120)`), the empty dict, `nil` params, each knob at its range ends, SHIFT -24 / 0 / 7 / 24: 40 blocks of 512: `bitIdentical`, wet engaged.
  - `pitchModulation`: rows with every Pitch target (`dlMix`, `dlFeedback`, `dlFilter`, `dlGrain`, `dlShift`, `dlTime`, `dlDivPitch`) changing per block, synced and unsynced, MIX offset returning to 0 (trailing glide block): `bitIdentical`.
  - `pitchBpmChangeMidGlide`: synced 1/8 with a `dlDivPitch` offset, params re-adopted at block 10 with `dl_bpm` 120 -> 97 (and `dl_time` from `msAt`): `bitIdentical`.
  - `pitchResetAndLongTail`: reset mid-tail; `longTail` with feedback 1.0: `bitIdentical`; `gdsp_delay_longest_samples(d, 44100) == PitchShiftDelay.longestDelaySamples` for 20 dicts.
  - `hostileParams` (frame and Pitch half): NaN / inf / 0 / negative `dl_time`, `dl_grain`, `dl_filter`, `dl_bpm`, `dl_div`: C++ finite; equal to Swift where Swift does not trap.
  - `unitDoesNotAllocate`: 100 blocks of update / modulate / process on a Pitch unit: malloc counter 0.
- [ ] **Step 2:** Run `swift test --filter DelayFidelityTests`. Expected: build failure.
- [ ] **Step 3: Implement.** Knob rows copied from `ModTarget.knob(delayType:)` (`PitchShiftDelay.maxFeedback` as 1.2; division knobs `0...16`). Division table: the 17 `beats` as the same double expressions (`1.0 / 6.0`, ...). The Pitch unit is a line-for-line port of `PitchShiftDelay` (typed params with its clamps, offsets, `Ramp`, `cachedDelay`, the `GDSPPitchShiftParams` fill, `longestDelaySamples` in double) around the existing `gdsp_pitchshift_*` core it creates. Other types: `gdsp_delay_create` returns NULL until their task.
- [ ] **Step 4:** `xcodegen generate`; `swift test --filter DelayFidelityTests`; `swift test --filter GroovyDSP`; `swift test --filter TrackFXFidelityTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: C++ delay frame, typed knob table and Pitch wrapper`.

---

### Task 3: Euclidean delay

**Files:**
- Create: `Sources/GroovyDSP/DelayEuclidean.h`, `Sources/GroovyDSP/DelayEuclidean.cpp`; Modify: `Delay.cpp` (dispatch), `GroovyBox.xcodeproj`
- Test: `Tests/GroovyBoxTests/DelayFidelityTests.swift`

**Interfaces:** Consumes Task 2. Produces type 1 in `gdsp_delay_create` (two `CircBuf` of `Int(Float(sr) * 8.0) + 1`), and `gliding` / `crossfadeRemain` in its probe.

- [ ] **Step 1: Write the failing tests:**
  - `euclidDefaultsAndExtremes`: default dict, empty dict, `nil`, steps 4 / 32, taps 1 / 16, time 10 / 250, decay 0.3 / 1, filter 500 / 18000, feedback 0 / 0.9, mix 0 / 1: `bitIdentical`.
  - `euclidLayoutCrossfade`: steps / taps / time changes by adoption on blocks of 128, 512, 1000 (the 512-sample crossfade spanning blocks), and a change during a running crossfade: `bitIdentical`; the probe's `crossfadeRemain` counts down by the block size to 0 (512 total).
  - `euclidModulation`: `dlTime`, `dlDivEuclid` (synced), `dlDecay` (gain retune), `dlFilter`, `dlFeedback`, `dlMix` offsets per block, incl. a steps change during the glide (A11 path) and the glide settling back: `bitIdentical`, probe `gliding == debugGliding` per block.
  - `euclidBpmChangeMidGlide`, `euclidSyncClampsToBuffer` (1000 ms per step x 32 steps: the spp clamp), `euclidResetAndLongTail`, `euclidLongest` (vs `longestDelaySamples`), `euclidAt96k` (sample rate 96000 both sides).
  - `euclidNaNFlush`: an input block containing NaN, then normal input: `bitIdentical` (the per-block flush).
  - `hostileParams` (Euclidean half), as Task 2.
- [ ] **Step 2:** Run `swift test --filter DelayFidelityTests`. Expected: new tests FAIL.
- [ ] **Step 3: Implement** a line-for-line port of `EuclideanDelay` (`readParams`, the prepared-pattern copy rule of ruling 4, `rebuildTaps(44100)` with the clamp, slot-0 full-grid tap and `powf` gains, `retuneGains`, `process` with its three read paths, `wetNorm = 1.78f / tapGainSum`, `dcCoeff = 0.9995f`, the crossfade counters, `reset`, `longestDelaySamples`).
- [ ] **Step 4:** `xcodegen generate`; `swift test --filter DelayFidelityTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Euclidean delay in C++`.

---

### Task 4: BBD delay

**Files:** Create `Sources/GroovyDSP/DelayBBD.h/.cpp`; Modify `Delay.cpp`, `GroovyBox.xcodeproj`; Test `DelayFidelityTests.swift`.

**Interfaces:** Produces type 2 (two 4096-float registers, 3-pole AA / recon states).

- [ ] **Step 1: Write the failing tests:** `bbdEveryChip` (chips 0-3 x time 10 / 200 / 1365 x drive 0.5 / 3 x tone 0 / 1, LFO depth 0 and 0.5 at rate 10); `bbdChipSwitch` (chip change by adoption mid-tail: register cleared as Swift); `bbdModulation` (every BBD target per block incl. `dlTime` glide and `dlDivBBD` synced, the glide settling, MIX trailing block); `bbdBpmChangeMidGlide`; `bbdResetAndLongTail` (feedback 0.9, 10 s); `bbdNaNFlush`; `bbdLongest`; `bbdAt96k`; `hostileParams` (BBD half). All `bitIdentical`, wet engaged.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** a line-for-line port of `BBDDelay` (chip table, `cachedChip = -1` so the first block clears, the NaN sentinel check, `fClockBase`, slew snap rule, `glideReach` block-end cutoff, `lpCoeff` with `kSwiftPi` and `swiftMin(lpCutoff, sr * 0.49f)`, `dcBlockCoeff`, `wetGain`, per sample L then R with `sinf` LFOs, the multi-advance while loop, `saturate` with its finite guard and chip-3 rails).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: BBD delay in C++`.

---

### Task 5: Per-Band delay and its bank

**Files:** Create `Sources/GroovyDSP/DelayPerBand.h/.cpp`; Modify `Delay.cpp`, `GroovyBox.xcodeproj`; Test `DelayFidelityTests.swift`.

**Interfaces:** Produces type 3 and `gdsp_delay_bank_create` (crossovers: two cascaded `BiquadFilter.lowpass` per crossover per channel, coefficients computed in float with `Const.butterworthQ` 0.707 and `nyquistSafety` 0.49 exactly as `DSPFilters.swift`; bands: two `CircBuf` of `Int(sr * 1.5) + 1` and two LP states each). The unit creates and owns its initial 3-band bank; it borrows `params.bank` when non-NULL, else the initial bank, and snaps its slews on the first block after a bank change (`bankAdopted`).

- [ ] **Step 1: Write the failing tests:** `perBandEveryCount` (2, 3, 4 bands, base 10 / 1000, spread 0 / 500, tilt 0.5 / 1.5, filter 500 / 18000, feedback 0.85); `perBandCountChange` (3 -> 4 -> 2 -> 3 by adoption mid-tail, each with a fresh bank as `prepare` builds; the probe's `bandCount` equals `activeBandCountForTesting`); `bandCountFlurry` (three publishes between two blocks: the harness adopts only the last, as the TripleBuffer does; unit level only, the real hand-off and bank lifetime are Task 8's `bandFlurryKeepsBankAlive`); `perBandModulation` (`dlBase`, `dlSpread` glides incl. settling, `dlTilt`, `dlFilter`, `dlFeedback`, `dlMix`); `perBandResetAndLongTail`; `perBandNaNFlush`; `perBandLongest`; `perBandAt96k`; `hostileParams` (Per-Band half). All `bitIdentical`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** the port of `PerBandDelay` and `PerBandBank` (`splitBands` order, the `0.78f` clamp with `powf`, integer reads unless gliding, `lpCoeff` with `kSwiftPi`).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Per-Band delay in C++`.

---

### Task 6: Waveguide delay

**Files:** Create `Sources/GroovyDSP/DelayWaveguide.h/.cpp`; Modify `Delay.cpp`, `GroovyBox.xcodeproj`; Test `DelayFidelityTests.swift`.

**Interfaces:** Produces type 5 (four `CircBuf` of `max(4, sr / 20 + 2)`); probe `slew`, `lineGain`, `decaySeconds`.

- [ ] **Step 1: Write the failing tests:** `pairRootMatchesSwift` (C++ `pairRoot` bit-equal to `WaveguideDelay.pairRoot` over impedance 1...4 step 0.05 x every preset's two pairs); `waveguideEveryPreset` (presets 0-3 x freq 40 / 440 / 2000 x loss 0.8 / 0.9999 x impedance 1 / 4 x drive 0.5 / 3); `waveguidePresetAndFreqChange` (chirp without clear, by adoption mid-tail); `waveguideModulation` (`dlFreq`, `dlImpedance` glides with probe `slew` / `lineGain` / `decaySeconds` equal to `debugSlewCurrents` / `debugLineGains` / `debugDecaySeconds` per block, `dlLoss`, `dlDrive`, `dlMix`); `waveguideResetAndLongTail` (loss 0.9999 = 10 s decay, 20 s render); `waveguideNaNFlush`; `waveguideLongest`; `waveguideAt96k`; `hostileParams` (Waveguide half). All `bitIdentical`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** the port of `WaveguideDelay` (preset ratios as the same double literals, the `pairRoot` bisection in double with `tan`, the read-offset recompute and snap flags read before the caches change, gains from block-start slews with `expf`, the orthogonal junction, `loopCeil`, DC block, output clamp).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Waveguide delay in C++`.

---

### Task 7: Delay stage and send gate in the C++ lane

**Files:** Modify `Sources/GroovyDSP/TrackFX.h/.cpp` (lane: `GDSPDelay *delay` borrowed, `GDSPDelayParams` not stored, `gdsp::SendGate delayGate` inline, `int64_t delayFrames`), `include/GroovyDSP.h` (lane wiring block); Test: create `Tests/GroovyBoxTests/DelayLaneFidelityTests.swift`.

**Interfaces:**
- Consumes Tasks 2-6 and item 1's `gdsp::SendGate`.
- Produces the lane wiring API. `gdsp_fx_adopt_delay`: stores `unit` as the lane's delay (NULL = no effect), then, when `p->hasParams` and `unit`, `gdsp_delay_update` (Swift `applyAdopted`). `gdsp_fx_process_lane` on a track lane, after STUTTER: no unit or type 0 -> `delayGate.settle()`; else `gdsp_delay_modulate(unit, block->modRow)`, then ruling 8 (chunked gate when `frames > GDSP_MAX_FRAMES` and not open-and-settled, else `begin` / process / `end`); adds `frames` to `delayFrames`. `gdsp_fx_delay_set_send`: `delayGate.setTarget` (UI thread, atomic). `gdsp_fx_delay_reset`: unit reset + settle (quiescent). `gdsp_fx_delay_longest`: 0 with no unit, type 0 or target <= 0, else `gdsp_delay_longest_samples`. `gdsp_fx_create` inits each track lane's gate with `GDSP_MAX_FRAMES` and the sample rate.

- [ ] **Step 1: Write the failing tests** (suite "Delay lane fidelity"; harness drives a Swift `DelayProcessor` + `FXProcessor` lane against a `GDSPTrackFX` lane with the same configs, send targets and rows, compares with `TrackFXFidelity.compare`; delay-only cases are `bitIdentical`, cases where the gate ramps or is closed are <= -120 dB):
  - `everyTypeOpenSend`: types 1-5 at defaults behind filter + crush: `bitIdentical`.
  - `typeSwitchKeepsGate`: 1 -> 2 -> 5 -> 0 -> 3 by adoption (fresh units), each switch mid-tail; after 0 the gate settles: `bitIdentical`.
  - `bypassOpenClose`: send 1 -> 0 at block 3, 0 -> 1 at block 20, block sizes 64 / 221 / 1 / 4096, every type: <= -120 dB, tails ring while closed (wet output non-zero after close), `sendCurrent` within 1e-6 of `sendGain`.
  - `typeSwitchDuringGateRamp`: close, then a type switch 100 samples into the ramp, then reopen: <= -120 dB.
  - `oversizeCallsMatch`: one 10 000-frame call with the gate settled open (one unit call) and with the gate ramping (chunked): equal to `DelayProcessor.process` on the same call (`bitIdentical` open, <= -120 dB gated).
  - `resetSettles` (`gdsp_fx_delay_reset` vs `DelayProcessor.reset`), `longestFollowsSend` (closed target -> 0, as `DelayProcessor.longestDelaySamples`), `masterLaneHasNoDelay` (adopting on lane 6 is ignored by process).
  - `laneWithDelayDoesNotAllocate`: 200 blocks across every type with the target flipping every 7 blocks: malloc counter 0.
- [ ] **Step 2:** Run `swift test --filter DelayLaneFidelityTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list.
- [ ] **Step 4:** Run `DelayLaneFidelityTests`, `TrackFXFidelityTests`, `SendGateFidelityTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: delay stage and send gate in the C++ lane`.

---

### Task 8: Swift `TrackDelay` in `TrackFXChain`, with the reference path

**Files:**
- Create: `Sources/GroovyBox/Sequencer/TrackDelay.swift`
- Modify: `Sources/GroovyBox/Sequencer/TrackFXChain.swift`, `GroovyBox.xcodeproj`
- Test: `Tests/GroovyBoxTests/TrackFXChainTests.swift`

**Interfaces:**
- Produces:
  - `final class DelayUnit` (`let handle: OpaquePointer`, `let type: Int`, `init?(type:sampleRate:)`, deinit destroys; `var pitchShiftHandle: OpaquePointer?`), `final class DelayBank` (same pattern).
  - `struct DelayConfig { var params: GDSPDelayParams; var unit: DelayUnit?; var bank: DelayBank?; var dict: [String: Double]? }` (`dict` is UI-side only, for the skip-if-equal check and test accessors; the audio side never reads it).
  - `final class TrackDelay` (one per track lane, owned by the chain): `configure(type:params:sendOpen:)`, `updateType(_:sampleRate:)`, `updateParams(_:)` with `DelayProcessor`'s publish rules (a new unit on a type change; a `DelayBank` when `PerBandDelay.prepare` would build one, else carried forward; skip when the dict is unchanged); `setSendOpen(_:)` -> `gdsp_fx_delay_set_send`; `type`, `sendTarget`, `sendGain`, `longestDelaySamples` (quiescent: `gdsp_fx_delay_longest(..., Const.sampleRate)`); `adoptPending()`; `reset()` (adoptPending, `gdsp_fx_delay_reset`); audio side `acquire()` -> on a new slot `gdsp_fx_adopt_delay(chain, lane, unit?.handle, &slot.pointee.params)` in place; test accessors with today's names: `adoptedTypeForTesting`, `latestParamsForTesting`, `adoptedParamsForTesting`, `publishCountForTesting`, plus `adoptedCParamsForTesting: GDSPDelayParams` (the adopted slot's C struct), `adoptedUnitForTesting` / `latestUnitForTesting: DelayUnit?`, `adoptedBankForTesting: DelayBank?`, `probe() -> GDSPDelayProbe`.
  - `TrackFXChain`: `let delays: [TrackDelay]` (track lanes); `process(lane:...)` calls `delays[lane].acquire()` before the C++ lane call (track lanes); `clearTails()` also resets every delay; `referenceMode` per ruling 9 (`TrackDelay.reference: DelayProcessor?`; in reference mode `process` runs `reference.applyModulation(FXModulation(storage: modulation))` and `reference.process` after the Swift `FXProcessor`); `func delayProbe(lane: Int) -> GDSPDelayProbe` (always C++, for non-vacuity).
- As built: `DelayConfig` is `TrackDelay.Config` (the name `DelayConfig` is taken by the Swift reference's `DelayProcessor` config); `latestBankForTesting` was added next to `adoptedBankForTesting`. Adoption is full state (review of Task 8, option b): a slot published with `hasParams == 0` applies no params but its unit still borrows the slot's bank (`gdsp_delay_set_bank`), so a Per-Band unit never keeps a bank no adopted slot owns (`nilParamsSlotsCarryTheBank`, skipped-publish ordering). `TrackDelay` builds its units and banks at the chain's sample rate and adopts NULL into its lane in `deinit`.
- [ ] **Step 1: Write the failing tests:** `delayConfigRoundTrip` (`GDSPDelayParams(type:params:)` of each type's `delayParams` dict holds the dict values; an empty dict holds each type's Swift defaults); `referenceAndCppDelaysAgree` (two chains, one in reference mode, the same configures, send flips and rows over 60 blocks on lanes 0-5 with all five types: outputs `bitIdentical` outside gate ramps and <= -120 dB overall; the reference chain's `delayProbe(lane:).processedFrames == 0`); `unitFreedOnWriterSide` (publish type A, render, publish type B: a `weak` reference to A's `DelayUnit` is still non-nil after the block that adopts B, so the reader's side never frees it, and the lane's probe already reports B's type; it is nil after the writer's further publishes overwrite A's slots; the frees themselves are counted on the render thread in Task 10's `typeSwitchFlurryNoAlloc`); `bandFlurryKeepsBankAlive` (through `TrackDelay` and a reference-mode twin: bands 2 -> 4 -> 3 published between two `process` calls, then 40 blocks: `bitIdentical` to the twin; `probe().bank` equals `adoptedBankForTesting`'s handle and `GDSPDelayParams.bank` of the adopted slot; the weak references to the 2- and 4-band `DelayBank` go nil only on later publishes; run once more under a mid-tail flurry so the borrowed bank holds a tail); `bankCarriedForward` (params-only publishes after a band change keep the same `DelayBank`).
- [ ] **Step 2:** Run `swift test --filter TrackFXChainTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list. Static lazies the callback reads get touched in `SequencerEngine.warmAudioThreadGlobals()`.
- [ ] **Step 4:** `xcodegen generate`; run `TrackFXChainTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Swift TrackDelay over the C++ delay lanes`.

---

### Task 9: Wire the delays into the engine, callback and export

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (drop `trackDelays:` from `sequencerRender` and the chunk functions; pass 3 no longer calls a Swift delay), `SequencerEngine.swift` (`trackDelays` -> `fxChain.delays`; `setTrackDelay`, `settleFXSends`, `clearAllFXBypass`, `clearFXTails`, `testDelayProcessors: [TrackDelay]`; `setFXReferenceForTesting` re-pushes delays via `applyAllTrackFX()` after turning reference mode on), `Export/ExportSnapshot.swift` (no `trackDelays`; the snapshot's chain gets `referenceMode` **before** its delays are configured, then `configure`, `adoptPending`, `settle`), `Export/OfflineRender.swift` (RING OUT from `fxChain.delays[t].longestDelaySamples`)
- Migrate tests (behaviour unchanged, accessors renamed per Task 8): `AudioThreadSafetyTests`, `ConcurrentEditStressTests`, `DelayWiringTests`, `ExportSnapshotTests`, `FXBypassTests`, `PipelineTests`, `SyncedLFOGridTests`, `OfflineRenderTests`, `DelayTests`, `DelayModulationTests`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`; `is EuclideanDelay` -> `?.type == 1`, `as? PerBandDelay` band count / bank address -> `probe()`, `PitchShiftDelay.handleForTesting` on an engine delay -> `adoptedUnitForTesting?.pitchShiftHandle`. Tests that construct a Swift effect directly stay as they are (the reference).
- Test: create `Tests/GroovyBoxTests/DelayWiringCppTests.swift`

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `EngineRig` from `AudioThreadSafetyTests`): `liveDelaysMatchReference` (guard pattern, a different delay type on each of five tracks, LFOs on `dlMix`, `dlTime`, `dlBase`, `dlFreq`; one rig in reference mode; 300 callbacks of 512 with a type switch at 60, a bypass of one lane at 100 / 160, a band change at 200: audible, <= -120 dB and `bitIdentical` outside ramps; non-vacuity per Global Constraints); `exportLeavesLiveDelaysAlone` (export with RING OUT mid-play: the next live callback equals a twin rig's that did not export); `clearFXTailsSilencesDelays` (after `clearFXTails` every delay's next 4096 frames of silence input are silent).
- [ ] **Step 2:** Run `swift test --filter DelayWiringCppTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Files list and migrate the tests.
- [ ] **Step 4:** `swift build` (no new warnings), then `swift test`. Expected: full suite PASS. A moved hash: do not re-record yet; Task 10 measures it.
- [ ] **Step 5:** Commit `feat: delays run in the C++ track FX lane`.

---

### Task 10: Whole-app proof and zero allocations

**Files:** Modify `Tests/GroovyBoxTests/TrackFXPipelineIdentityTests.swift`, `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`.

- [ ] **Step 1: Write the tests.** In `TrackFXPipelineIdentityTests` (its `both` helper extended with the delay non-vacuity checks): `delaysEverywhere` (each type on a track, crush / stutter on two lanes, LFOs on every type's time / length target and `dlMix`, a trigger envelope routed to `dlFeedback`, BPM 97, LOOP x2, RING OUT; mix and stems), `syncedDelays` (Euclid, BBD and Pitch synced with `dlDiv*` LFOs), `bpmChangeLive` (an `EngineRig` pair: `setBPM(120 -> 97)` at callback 80 with synced delays and a `dlDiv*` LFO; after the next callback the C++ rig's adopted slot holds `params.time == DelayDivision.msAt(index: div, bpm: 97)` and `params.bpm == 97` in the C struct (`adoptedCParamsForTesting`, added to `TrackDelay`: what C++ was given, not the UI-side `dict`), and the pair's renders stay within the bar across the change), `bypassedDelayLanes` (two lanes bypassed, tails ring out). Each: audible, bit-identical or <= -120 dB with the measured difference printed, differs from the delays-off render. In `AudioThreadSafetyTests`: `delaysEverywhereNoAlloc` (300 callbacks), `typeSwitchFlurryNoAlloc` (a type publish between every block, through all types and Off), `perBandFlurryNoAlloc` (three band publishes between blocks), `delayResetFirstBlockNoAlloc`, `stemExportWithDelaysNoAlloc`.
- [ ] **Step 2:** Run both suites. Expected: PASS. A failure is a bug in Tasks 2-9: fix it there.
- [ ] **Step 3:** Run every hash suite of Global Constraints. Expected: unchanged (ruling 10). If one moved: confirm its case within -120 dB through `referenceMode` (add the case if not covered), re-record, list `<suite>.<test>: <measured dB>` in the commit body.
- [ ] **Step 4:** Commit `test: whole-app and allocation proof for the C++ delays`.

---

### Task 11: Docs, interleaved benchmark, verification

**Files:** Modify `docs/engines/DELAY_EFFECTS.md` (where each type runs: `Sources/GroovyDSP/Delay*.cpp`; the Swift classes are the reference until item 4; the protocol section names the C structs and `TrackDelay`), `docs/engines/TRACK_FX.md` (DELAY in the C++ lane, the gate wired), `CLAUDE.md` (pipeline step 3: delays in the C++ lane; GroovyDSP Structure: a Delays bullet; UI-to-audio paragraph: delay configs published as `GDSPDelayParams` + `DelayUnit`), `docs/testing.md` (rows for `DelayFidelityTests`, `DelayLaneFidelityTests`, `DelayWiringCppTests`, the new identity and allocation cases), `FXSendGate.swift` doc comment (delay side moved), `docs/engines/MODULATION.md` (only where it says the Swift delays map their LFO offsets: the knob laws are now the C++ typed table, pinned to `ModTarget`), `docs/plans/2026-12-09-fx-to-cpp-design.md` "VST3 notes" (one bullet: ruling 5, the Euclidean tap grid is built at a literal 44100 in Swift and in the C++ port, so a host rate other than 44.1 kHz needs it fixed, by ear, in the plugin project; also named in `DELAY_EFFECTS.md`), this plan ("Benchmark").

- [x] **Step 1:** Docs as listed.
- [x] **Step 2: Interleaved A/B.** Build the Task 1 commit and the item head in two scratch worktrees (release); run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` alternately A, B, A, B, A, B on an idle machine. Fill the table below (median of the three means per case, change, "head slower in n/3"). Expected: no case slower in 3/3 by more than noise, and the delay cases not above baseline; a real rise is a bug to fix before finishing.
- [x] **Step 3:** Run the `groovy-verify` skill against `loop/batch-2026-12-09`. Expected: `VERIFY: GREEN`.
- [x] **Step 4:** Commit `docs: delays run in C++` with the A/B summary and any re-recorded hash with its measured difference.

## As built: portable send gate (user decision 2026-12-10)

Supersedes the gate parts of the Goal (the gate within -120 dB), Global Constraints ("No sound change") and ruling 10.

**Why.** The C++ gate could not match `vDSP_vramp`: Apple's routine computes the ramp with an internal operation order that portable C++ cannot reproduce, so the C++ and Swift gains differed by a few ulp. Most delays absorbed that, but Pitch-Shift's splice choice (a threshold decision on the gated input) amplified it to about -70 dB, far above the bar. The user chose to replace the Apple routines in the Swift reference with plain loops shared with C++: in `FXSendGate.beginBlock` `vDSP_vramp` + `vDSP_vclip` became `start + Float(i) * step` with explicit clamps, and in `endBlock` `vDSP_vsmsa` + `vDSP_vma` became `dry * (g * -1 + 1) + out`, written identically in `SendGate.cpp`. Both gates now match bit for bit (`FXSendGatePortableRampTests`, `SendGateFidelityTests`). The old gate stays reachable for measurement only through the debug-only seam `FXSendGate.legacyVDSPForTesting`.

**Sound change, old gate against new** (peak difference, `FXSendGatePortableRampTests`, `RAMPSWAP`):

| Effect | Bypass close / open (dB) | Send close / open (dB) |
|---|---|---|
| Euclidean delay | -144.5 | -144.5 |
| BBD delay | -144.5 | -144.5 |
| Per-Band delay | -115.5 | -132.5 |
| Pitch-Shift delay | -101.8 | -113.4 |
| Waveguide delay | -122.6 | -125.4 |
| FDN reverb | -141.0 | -141.0 |
| Spring reverb | -141.0 | -141.0 |
| Diffusion reverb | -144.5 | -144.5 |
| Granular reverb | -144.5 | -144.5 |
| Plate reverb | -144.5 | -144.5 |
| Modal reverb | -96.3 | -115.8 |

The reverbs share the Swift gate, so the swap changed them too (Modal the most), although they stay Swift until item 3.

**Re-recorded hash.** `HandoffIdentityTests.liveEditScriptIdentity` `0xe0174e58fa2a3ff7` -> `0x5c83020ecd27f9f0`, -82.97 dB peak against the old gate. The gate change itself is -140.97 dB (the analog master stages bypassed); the master Tape, Transformer and Valve stages (20-30 Hz float32 high-pass biquads, with a large roundoff noise gain) amplify that last bit and it never reconverges. Each stage alone: Tape -79.8, Transformer -82.4, Valve -83.5, Console Bus -133.6 dB. Pinned and reproducible from the tree by `HandoffIdentityTests.legacyGateDifference`.

**Hand-check list** (the batch test): the Pitch-Shift delay, the Modal reverb and the Per-Band delay: toggle the track's FX bypass and open / close the send while it plays. A full mix with Tape, Transformer and Valve on: toggle a track's FX bypass.

**Ruling for items 3 and 4.** Through the analog master stages a whole-app render meets -120 dB only by bit identity: any last-bit difference anywhere upstream grows to about -80 dB there. So every port in items 3 and 4 must be bit identical to its Swift reference; where an Apple routine cannot be matched, replace it in the reference with a plain loop shared with C++ (as here), measured and put on the hand-check list.

---

## Benchmark

(Task 1 records the baseline commit; Task 11 fills the interleaved table: Case | Baseline (ms) | Head (ms) | Change | Head slower in.)

The commit hashes in this section (`3235eef`, `b2588b9`, `5efa93f`) are pre-squash: they name commits on the item branch, which disappear when the item is squashed onto the loop branch.

Baseline commit (Task 1): `3235eef` ("test: benchmark cases for every delay type"). Its single run (2026-12-10, not interleaved, a debug build competing for part of it) printed every case, including the new ones: Waveguide BBD sends mean 1.125 ms, Waveguide WG sends 0.923 ms, Waveguide delays modulated 1.008 ms. One unrelated case ("Waveguide ladders switching") failed its cpu-max check in that run (a one-block outlier under load).

Interleaved A/B (Task 11, 2026-12-10): baseline `3235eef` against the item head (`b2588b9`, the code of the docs commit), release builds in two scratch worktrees, `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` run A B A B A B with nothing else heavy running; every run passed its 4 tests. Per case: median of the three whole-callback means, the change, and in how many of the three pairs the head was slower. Over all cases: mean change -0.94%, median -0.03%.

| Case | Baseline (ms) | Head (ms) | Change | Head slower in |
|---|---|---|---|---|
| Waveguide | 0.592 | 0.592 | -0.1% | 1/3 |
| PitchSweepDrum | 0.631 | 0.632 | +0.2% | 1/3 |
| DualOscNoise | 0.790 | 0.792 | +0.3% | 2/3 |
| MetallicPartials | 0.597 | 0.582 | -2.5% | 1/3 |
| MetallicPartials heavy | 1.234 | 1.212 | -1.8% | 0/3 |
| LayeredTransient | 0.701 | 0.691 | -1.3% | 1/3 |
| KarplusStrong | 1.224 | 1.204 | -1.7% | 1/3 |
| Modal | 0.571 | 0.569 | -0.4% | 1/3 |
| Modal heavy | 0.860 | 0.855 | -0.6% | 1/3 |
| FM2Op | 0.633 | 0.633 | -0.0% | 2/3 |
| FM4Op | 1.255 | 1.257 | +0.1% | 2/3 |
| FM4Op heavy | 1.597 | 1.606 | +0.6% | 2/3 |
| PhaseDist | 0.964 | 1.003 | +4.1% | 3/3 |
| VOSIM | 0.573 | 0.579 | +1.1% | 3/3 |
| VOSIM heavy | 0.795 | 0.800 | +0.6% | 2/3 |
| Pulsar | 0.425 | 0.425 | +0.0% | 1/3 |
| Stochastic | 0.361 | 0.361 | +0.1% | 2/3 |
| Scanned | 0.495 | 0.495 | -0.1% | 1/3 |
| Scanned heavy | 1.436 | 1.468 | +2.2% | 1/3 |
| QuindarTone | 0.449 | 0.467 | +4.2% | 2/3 |
| Waveguide all filters | 1.093 | 1.133 | +3.6% | 3/3 |
| Waveguide all ladders | 1.814 | 1.813 | -0.0% | 2/3 |
| Waveguide ladders switching | 1.579 | 1.572 | -0.4% | 1/3 |
| Waveguide all screams | 1.657 | 1.658 | +0.1% | 2/3 |
| Waveguide screams switching | 1.688 | 1.690 | +0.1% | 3/3 |
| Waveguide all screams top | 1.847 | 1.849 | +0.1% | 3/3 |
| Waveguide screams switching top | 1.885 | 1.908 | +1.2% | 1/3 |
| Waveguide all ladders top | 2.031 | 1.981 | -2.4% | 1/3 |
| Waveguide ladders switching top | 1.711 | 1.736 | +1.5% | 1/3 |
| Waveguide all filters steady | 1.027 | 1.070 | +4.2% | 3/3 |
| Waveguide all ladders steady | 1.692 | 1.718 | +1.5% | 3/3 |
| Waveguide all screams steady | 1.513 | 1.512 | -0.1% | 1/3 |
| Waveguide sends | 0.898 | 0.837 | -6.8% | 0/3 |
| Waveguide sends switching | 0.909 | 0.866 | -4.7% | 1/3 |
| Waveguide PerBand sends | 0.924 | 0.885 | -4.2% | 0/3 |
| Waveguide PITCH sends | 0.842 | 0.879 | +4.4% | 2/3 |
| Waveguide BBD sends | 1.125 | 0.898 | -20.1% | 0/3 |
| Waveguide WG sends | 0.924 | 0.874 | -5.4% | 0/3 |
| Waveguide delays modulated | 1.003 | 0.848 | -15.5% | 0/3 |
| Waveguide envelopes | 1.141 | 1.141 | -0.0% | 1/3 |
| Waveguide crush stutter | 0.605 | 0.604 | -0.1% | 1/3 |

Delay cases: every one is faster or within noise. "Waveguide BBD sends" -20.1 %, "Waveguide delays modulated" -15.5 %, "Waveguide sends" (Euclidean) -6.8 %, "Waveguide WG sends" -5.4 %, "Waveguide PerBand sends" -4.2 %, "Waveguide sends switching" -4.7 %, all 0/3 or 1/3 slower. "Waveguide PITCH sends" +4.4 % is 2/3, driven by one head run (0.929 ms; the other two 0.879 / 0.843 against 0.841-0.865): Pitch was already C++ before the item, so only the frame around it moved.

Not delay cases, slower in 3/3 by more than their run-to-run spread (about 0.3 %): PhaseDist +4.1 %, Waveguide all filters +3.6 %, Waveguide all filters steady +4.2 %, Waveguide all ladders steady +1.5 %, VOSIM +1.1 % (and +0.1 % in two scream cases). None of these has a delay; their lanes only pass the delay stage's no-unit branch (one `settle`). The likely cause is layout: each lane now embeds its delay gate's three `GDSP_MAX_FRAMES` scratch arrays (48 KB per lane), spreading the lane and filter state further apart, plus code alignment in the release binary. Chased after the first A/B, below.

Second interleaved A/B (2026-12-10, after `perf: keep the track FX lanes compact`): the delay gate's three scratch arrays moved from inline in each lane to one heap block allocated at create (`SendGate::init`, freed by its destructor), so a lane holds three pointers instead of 48 KB. Same protocol, baseline `3235eef` against the new head (the code of that commit); runs B1 and A3 each failed one cpu-max check on a one-block outlier (Waveguide all ladders top max 26.9 %, FM4Op max 27.9 %), their means are used. Over all cases: mean change -2.71 %, median -1.63 %.

| Case | Baseline (ms) | Head (ms) | Change | Head slower in |
|---|---|---|---|---|
| Waveguide | 0.594 | 0.591 | -0.4% | 0/3 |
| PitchSweepDrum | 0.649 | 0.632 | -2.6% | 1/3 |
| DualOscNoise | 0.799 | 0.789 | -1.2% | 0/3 |
| MetallicPartials | 0.603 | 0.579 | -4.1% | 0/3 |
| MetallicPartials heavy | 1.231 | 1.183 | -3.9% | 0/3 |
| LayeredTransient | 0.702 | 0.673 | -4.1% | 0/3 |
| KarplusStrong | 1.214 | 1.208 | -0.5% | 1/3 |
| Modal | 0.583 | 0.569 | -2.3% | 0/3 |
| Modal heavy | 0.878 | 0.864 | -1.6% | 0/3 |
| FM2Op | 0.641 | 0.641 | -0.1% | 1/3 |
| FM4Op | 1.275 | 1.268 | -0.5% | 1/3 |
| FM4Op heavy | 1.596 | 1.617 | +1.4% | 1/3 |
| PhaseDist | 0.965 | 1.005 | +4.2% | 3/3 |
| VOSIM | 0.580 | 0.586 | +1.2% | 3/3 |
| VOSIM heavy | 0.803 | 0.800 | -0.4% | 2/3 |
| Pulsar | 0.429 | 0.425 | -1.0% | 1/3 |
| Stochastic | 0.365 | 0.361 | -1.1% | 1/3 |
| Scanned | 0.511 | 0.501 | -2.1% | 1/3 |
| Scanned heavy | 1.495 | 1.448 | -3.2% | 1/3 |
| QuindarTone | 0.468 | 0.453 | -3.1% | 1/3 |
| Waveguide all filters | 1.138 | 1.103 | -3.1% | 1/3 |
| Waveguide all ladders | 1.889 | 1.837 | -2.7% | 1/3 |
| Waveguide ladders switching | 1.606 | 1.610 | +0.3% | 2/3 |
| Waveguide all screams | 1.676 | 1.707 | +1.8% | 2/3 |
| Waveguide screams switching | 1.709 | 1.745 | +2.1% | 3/3 |
| Waveguide all screams top | 1.874 | 1.867 | -0.3% | 1/3 |
| Waveguide screams switching top | 1.895 | 1.897 | +0.1% | 2/3 |
| Waveguide all ladders top | 2.041 | 1.975 | -3.2% | 0/3 |
| Waveguide ladders switching top | 1.696 | 1.694 | -0.1% | 1/3 |
| Waveguide all filters steady | 1.038 | 1.041 | +0.3% | 2/3 |
| Waveguide all ladders steady | 1.712 | 1.711 | -0.1% | 1/3 |
| Waveguide all screams steady | 1.530 | 1.529 | -0.0% | 1/3 |
| Waveguide sends | 0.907 | 0.844 | -6.9% | 0/3 |
| Waveguide sends switching | 0.910 | 0.848 | -6.8% | 0/3 |
| Waveguide PerBand sends | 0.958 | 0.858 | -10.4% | 0/3 |
| Waveguide PITCH sends | 0.878 | 0.852 | -3.0% | 0/3 |
| Waveguide BBD sends | 1.131 | 0.875 | -22.7% | 0/3 |
| Waveguide WG sends | 0.921 | 0.846 | -8.2% | 0/3 |
| Waveguide delays modulated | 1.026 | 0.849 | -17.2% | 0/3 |
| Waveguide envelopes | 1.191 | 1.161 | -2.5% | 1/3 |
| Waveguide crush stutter | 0.630 | 0.611 | -3.1% | 1/3 |

The filter cases are back within noise: Waveguide all filters -3.1 % (1/3), all filters steady +0.3 % (2/3), all ladders steady -0.1 % (1/3), so the lane layout was their cause. Still slower in 3/3: PhaseDist +4.2 % (A 0.965 / 0.964 / 0.974, B 1.005 / 1.009 / 0.996 ms, the same +4 % as before the change) and VOSIM +1.2 % (B spread 0.578-0.603 ms, wider than the change), plus Waveguide screams switching +2.1 % (A spread 1.686-1.737 ms; +0.1 % in the first A/B). PhaseDist is not the lanes and not its voice code: the release disassembly of `PhaseDistVoice::render` is identical in both binaries apart from page addresses, and its entry sits at the same offset mod 64 (44) in both. Open for the whole-branch review.

Closed by the whole-branch review (2026-12-10): not a cost of this item. The reviewer rebuilt both sides with a layout-only change (an edit to a test file) and re-ran PhaseDist alone over 7 interleaved isolated pairs: -0.15 % (A 0.9924, B 0.9909 ms). `PhaseDistVoice::render` is byte-identical in both binaries; the +4.2 % was code and stub layout (the voice makes six libm calls per voice-sample through dyld stubs, which moved), not the branch's work. VOSIM likewise. For such re-runs the benchmark now takes `GROOVY_BENCH_ONLY` (one case name or a comma list).

