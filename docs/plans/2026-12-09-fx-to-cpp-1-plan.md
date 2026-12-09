# FX to C++ 1/4: frame + CRUSH, STUTTER, the gate -- plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task by task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the per-track and master FILTER -> CRUSH -> STUTTER stages run in one C++ track-FX chain (`GDSPTrackFX`), fed by plain C config structs, proven bit-identical to the Swift reference; a portable C++ send gate is built and proven against `FXSendGate`, ready for item 2.

**Architecture:** a new GroovyDSP object `GDSPTrackFX` owns `GDSP_FX_LANES` lanes (six tracks, then the master at `GDSP_FX_MASTER_LANE`), the filter bank (moved in, not rebuilt) and per-lane crush and stutter state. Swift keeps the `TripleBuffer` hand-off, now carrying `GDSPFXControls`, and adopts into C++ at the top of `renderBlock` (same point as today). Pass 3 calls `gdsp_fx_process_lane` per track, then the Swift delay, reverb, meter and sum run as today (mixed pass 3, design "Between items"); pass 4 calls it on the master lane before `MasterBusChain`. The Swift `FXState` / `FXProcessor` stay as the reference, reachable through `TrackFXChain.referenceMode` so whole-app renders compare both pipelines in one process.

**Tech Stack:** C++20 (GroovyDSP, C API), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-12-09-fx-to-cpp-design.md` (item 1). Done when: `TODO.md` Loop queue "FX to C++ 1/4".

## Global Constraints

- CLAUDE.md C++ rules: `-ffp-contract=off`, no exceptions / RTTI, every audio-thread function `GDSP_NONBLOCKING` (repeated on out-of-line definitions), setup functions unmarked, all storage allocated at create, no allocation / lock / ObjC on the audio thread.
- No Apple API anywhere in `Sources/GroovyDSP` (no vDSP, Accelerate, CoreFoundation): portable C++20 only. Plain loops in the same operation order as the Swift code.
- Proof bar: bit-identical where possible, never above -120 dB peak difference. A difference above -120 dB is a bug, not a tolerance to raise; if a bar cannot be met the item becomes `[?]` for the user's ear.
- Hashes (`CleanupRenderIdentityTests`, `HandoffIdentityTests`, `VelocityIdentityTests`, `FMBitIdentityTests`, `StreamedIdentityGuardTests`, `TrackLengthIdentityTests`, `ModulationGoldenTests`, `FilterSteadyIdentityTests`) are tripwires: re-record one only after a test shows the new render of the same case within -120 dB of the Swift pipeline's render (`referenceMode`), and name each re-recorded hash with its measured difference in the commit message.
- `AudioThreadSafetyTests` stay at zero allocations and frees on the render thread.
- Release `StreamingBenchmark` means must not rise against the Task 1 baseline; the numbers go in the final commit message.
- No sound change, no new parameter, no UI change, no manual or release-note change.
- Swift Testing; never render with unseeded randomness (Gotcha); render tests assert audibility before comparing (Gotcha `SequencerPattern()` is silent).
- A two-pipeline comparison (C++ against `referenceMode`) must prove it is not vacuous (plan review): (a) the reference side really ran the Swift FX: after the render, `cppProbe` of a crushed / stuttered lane on the reference chain still shows `crushCounter == 0` and `stutterCaptureCount == 0`, while the C++ side's has moved; (b) the FX really engaged: the render differs from the same case with crush and stutter off. In engine-level tests set FX through the UI state (`patternView.setTrackFX` + `applyAllTrackFX`), never only `engine.setTrackFX`: `makeExportSnapshot` and un-bypass (`setFXBypassed`) both rebuild the controls from `patternView.trackFX`, so an engine-only edit vanishes and both sides render dry. Exports use `dry: false`.
- New `.cpp` / `.swift` files: `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same task.
- Commit prefixes `feat:` / `test:` / `refactor:` / `docs:`; first line under 70 chars; no emojis; Co-Authored-By trailer as the session requires.
- Review: every task review and the whole-branch review run on the **Fable** model.

## Review Focus

- A slow tempo where `stepSamples * LEN` exceeds the 4 s stutter buffer: the loop clamps to the capacity exactly as Swift (Task 3, `stutterClampsAtCapacity`).
- A BPM change or LEN LFO shortening the loop while it plays back past the new end: it recaptures on the next sample, as Swift (Task 3, `stutterLoopShrinksMidPlayback`).
- A callback longer than `GDSP_MAX_FRAMES`, or 1-frame blocks: same output as the reference (Task 3, `blockSizesMatchReference`).
- An export started while playing gets its own chain and leaves the live stutter capture and crush hold alone (Task 6, `exportLeavesLiveFXStateAlone`).
- Hostile controls from an old or corrupt preset (BITS 0 or 40, RATE 0, LEN 0 or negative, NaN filter fields): C++ stays finite with no undefined behaviour and equals Swift wherever Swift is defined (Task 2 / 3, `hostileControls`).

## Rulings (decisions the design left to the builder)

1. The chain owns the filter bank (`gdsp_fx_create` makes it; `gdsp_fx_filter_bank` lends it). Swift `FilterBank` gains a borrowing init so every existing prime and debug call keeps working. (Cost if wrong: item 3 moves ownership back; a small refactor.)
2. Pass 3 is one C call per lane in items 1-2 (`gdsp_fx_process_lane`), because the Swift delay and reverb still work on `[[Float]]` scratch between lanes; item 3 adds the all-tracks call when the scratch moves to C++. (Cost if wrong: item 3 adds a loop; trivial.)
3. The send gate is built as `gdsp::SendGate` with a standalone test API and proven against `FXSendGate`, but not wired into the live path: the Swift `DelayProcessor` / `ReverbProcessor` keep their Swift gate until item 2 moves them, and item 2 embeds the gate in the lane. (Cost if wrong: item 2 wires it; no sound change either way.)
4. The `TripleBuffer` carries the C struct `GDSPFXControls`; the Swift `FXControls` stays as the Equatable Swift-side view (converted at publish and by test accessors). (Cost if wrong: a type swap in the hand-off.)
5. The Swift reference stays callable as `TrackFXChain.referenceMode` (instance flag, setup only, copied into export snapshots made from that engine), not a process-wide flag, because Swift Testing runs suites in parallel. Removed with the Swift FX in item 4. (Cost if wrong: one branch per lane per block.)
6. Stutter capacity is `4 x sampleRate` frames per side at create (176 400 at 44.1 kHz, equal to `Const.maxStutterSamples`; follows the sample rate, clamped to `gdsp::kMaxSampleRate`). Memory equals today's Swift buffers; the Swift `FXState` buffers exist only in reference mode. (Cost if wrong: a capacity constant.)
7. CRUSH, STUTTER, the frame's filter targets and the knob mapping must be bit-identical (same float ops, same libm); the gate is held to -120 dB (`vDSP_vramp` / `vDSP_vma` internals cannot be matched bit for bit). (Cost if wrong: a test that demands bit identity fails for a non-bug and is relaxed to -120 dB with a named reason.)
8. C++ clamps crush BITS to [0, 30] before `1 << bits` (Swift's shift is defined for any value; C++'s is not). Identical to Swift for every reachable value (knob 1...16). (Cost if wrong: a corrupt preset with BITS > 30 sounds different from Swift; inaudible in practice.)
9. The C++ knob table in this item covers the seven targets this chain reads (filterFreq, filterRes, crushRate, crushBits, stutterLen, filterDrive, filterBass); items 2 and 3 add the delay and reverb targets, which depend on the type. (Cost if wrong: none; the table grows.)
10. Expected result: no hash moves (crush and stutter are plain float maths, the filter is unchanged). If one moves, the re-record rule applies. (Cost if wrong: the rule handles it.)
11. The master lane gets no modulation row and no envelopes, as pass 4 does today.

## C API (Task 2 defines it; later tasks use these names)

In `Sources/GroovyDSP/include/GroovyDSP.h`, ABI 15:

```c
/* ---- Track FX chain (ABI 15, FX to C++ item 1) ---- */
enum { GDSP_FX_LANES = GDSP_MAX_TRACKS + 1, GDSP_FX_MASTER_LANE = GDSP_MAX_TRACKS };
enum { GDSP_MODTARGET_CRUSH_RATE = 2, GDSP_MODTARGET_CRUSH_BITS = 3,
       GDSP_MODTARGET_STUTTER_LEN = 4, GDSP_MODTARGET_COUNT = 49 };
typedef struct {
    int32_t filterOn, filterType; float filterFreq, filterRes, filterDrive;
    int32_t filterModel, filterSlope; float filterBass; int32_t filterVoice;
    int32_t crushOn, crushRate, crushBits;
    int32_t stutterOn, stutterLen;
} GDSPFXControls;
typedef struct {
    int32_t frames;
    int32_t stepSamples;
    const double *modRow;   /* GDSP_MODTARGET_COUNT offsets (a ModOffsetTable row) or NULL */
    GDSPHandle *voices;     /* envelopes on a track lane's filter, or NULL */
} GDSPFXBlock;
typedef struct {
    GDSPFXControls controls;
    int32_t stutterCaptured, stutterCaptureCount, stutterPos, crushCounter;
} GDSPFXLaneProbe;
typedef struct GDSPTrackFX GDSPTrackFX;

GDSPTrackFX *gdsp_fx_create(int32_t sampleRate);
void gdsp_fx_destroy(GDSPTrackFX *fx);
GDSPFilterBank *gdsp_fx_filter_bank(GDSPTrackFX *fx);
int32_t gdsp_fx_stutter_capacity(const GDSPTrackFX *fx);
void gdsp_fx_adopt_controls(GDSPTrackFX *fx, int32_t lane, const GDSPFXControls *c) GDSP_NONBLOCKING;
void gdsp_fx_process_lane(GDSPTrackFX *fx, int32_t lane, float *left, float *right,
                          const GDSPFXBlock *block) GDSP_NONBLOCKING;
void gdsp_fx_clear_tails(GDSPTrackFX *fx);
void gdsp_fx_probe(const GDSPTrackFX *fx, int32_t lane, GDSPFXLaneProbe *out);

/* Knob law of an FX ModTarget (1, or 0 for a target this table lacks). */
int32_t gdsp_fx_knob(int32_t target, double *lo, double *hi, double *curve, int32_t *stepped);
/* ModTarget.modulated: base moved by offset in knob space, clamped, rounded if stepped. */
double gdsp_fx_modulated(int32_t target, double base, double offset) GDSP_NONBLOCKING;
/* FXProcessor.filterParams + filterNorms for one block. */
void gdsp_fx_filter_targets(const GDSPFXControls *c, const double *modRow,
                            GDSPFilterParams *params, float *norm4) GDSP_NONBLOCKING;

/* Send gate (FXSendGate port; wired in item 2). */
typedef struct GDSPSendGate GDSPSendGate;
GDSPSendGate *gdsp_sendgate_create(int32_t capacity, int32_t sampleRate);
void gdsp_sendgate_destroy(GDSPSendGate *g);
void gdsp_sendgate_set_target(GDSPSendGate *g, float target) GDSP_NONBLOCKING;
float gdsp_sendgate_current(const GDSPSendGate *g) GDSP_NONBLOCKING;
int32_t gdsp_sendgate_begin(GDSPSendGate *g, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void gdsp_sendgate_end(GDSPSendGate *g, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void gdsp_sendgate_settle(GDSPSendGate *g);
```

`GDSPFXControls` field order and meaning mirror `FXControls` (`Sequencer/FXState.swift`), Bools as 0 / 1. The Swift conversion uses `Int32(clamping:)` for every `Int` field (a plain `Int32(x)` traps on an out-of-range value from a corrupt preset, at publish on the UI thread).

---

### Task 1: Benchmark baseline with crush and stutter

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`

**Interfaces:** Produces the baseline means Task 8 compares against.

- [ ] **Step 1:** Add a `measure` option `crushStutter` and a case `"Waveguide crush stutter"` to the `wholeCallbackCPU` arguments: every track `crushOn = true, crushRate = 4, crushBits = 8`; tracks 0-2 `stutterOn = true, stutterLen = 2`; master `crushOn`, `crushBits = 10`, `stutterOn`, `stutterLen = 4`; one LFO bound to `crushRate` on track 0 and `stutterLen` on track 1 (amount 0.3, 2 Hz sine). Uses today's `sequencerRender` signature.
- [ ] **Step 2:** Run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` twice. Expected: all cases print `BENCH ... mean`. Paste both runs' mean columns into this plan under "Benchmark" below (one line per case, the lower of the two runs).
- [ ] **Step 3:** Commit `test: benchmark case with crush and stutter on every lane` (body: the baseline means).

---

### Task 2: C++ chain frame, knob table and CRUSH

**Files:**
- Create: `Sources/GroovyDSP/TrackFX.h`, `Sources/GroovyDSP/TrackFX.cpp`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (the API above minus the send gate), `Sources/GroovyDSP/GroovyDSP.cpp` (ABI 15), `Sources/GroovyBox/Sequencer/ModOffsetTable.swift`, `GroovyBox.xcodeproj` (xcodegen)
- Modify tests: `Tests/GroovyBoxTests/GroovyDSPScaffoldTests.swift`, `GroovyDSPFoundationTests.swift` (ABI 15)
- Create test: `Tests/GroovyBoxTests/TrackFXFidelityTests.swift`, `Tests/GroovyBoxTests/Support/TrackFXFidelity.swift`

**Interfaces:**
- Produces: the C API above (except `gdsp_sendgate_*`); `ModOffsetTable.fxRow(track: Int) -> UnsafePointer<Double>?` (nil for an invalid track; row start, `ModTarget.count` doubles); test support `TrackFXFidelity` with:
  - `static func input(frames: Int, seed: UInt64) -> (l: [Float], r: [Float])`: deterministic stereo test signal (SplitMix64 noise at -12 dBFS + a 220 Hz sine + an impulse every 1000 samples), never silent.
  - `struct Block { var frames: Int; var stepSamples: Int; var controls: FXControls?; var mod: [ModTarget: Double]; var clearTails = false }` (`controls` non-nil = adopt before this block).
  - `static func renderSwift(lane: Int, _ blocks: [Block], input:) -> (l: [Float], r: [Float])`: `FXState` + `FXProcessor.process` with its own `FilterBank`, modulation as a `ModOffsetTable` row (`nil` when all zero, as the callback passes it), `track: -1` and no envelopes for the master lane (`lane == 6`), `applyControls` for adoption, the four stutter fields reset for `clearTails`.
  - `static func renderCpp(lane:_:input:)`: the same through `gdsp_fx_create` / `gdsp_fx_adopt_controls` / `gdsp_fx_process_lane` / `gdsp_fx_clear_tails`.
  - `static func compare(_ a:, _ b:) -> (bitIdentical: Bool, peakDiffDB: Double)` (peak of |a - b| over both channels in dB re 1.0; -inf when identical).

- [ ] **Step 1: Write the failing tests** in `TrackFXFidelityTests` (suite "Track FX fidelity"):
  - `knobTableMatchesModTarget`: for `.filterFreq, .filterRes, .crushRate, .crushBits, .stutterLen, .filterDrive, .filterBass`, `gdsp_fx_knob(target.index, ...) == 1` and lo / hi / curve / stepped equal `target.knob()!` and `target.behaviour == .stepped`; for `.dlMix` it returns 0. `GDSP_MODTARGET_CRUSH_RATE == ModTarget.crushRate.index` (and BITS, LEN), `GDSP_MODTARGET_COUNT == ModTarget.count`.
  - `modulatedMatchesSwiftBitForBit`: for each of the seven targets, bases {range lower, upper, mid, lower - 1, upper + 1, and for filterFreq 20, 1000, 20000} x offsets {-1.5 ... 1.5 step 0.01, plus 0, 1e-9, -1e-9}: `gdsp_fx_modulated(...).bitPattern == target.modulated(base, by: off).bitPattern`.
  - `filterTargetsMatchSwift`: 500 SplitMix64-seeded controls (each model / type / slope / voice, knobs over their ranges) x rows with random offsets on the four filter targets (and an all-zero row, and `nil`): every `GDSPFilterParams` field and the four norms equal `FXProcessor.filterParams` / `filterNorms` bit for bit. Plus the hostile bases of Review Focus: filterFreq / filterRes / filterDrive / filterBass each NaN, +inf, -inf, 0 and negative, with zero and non-zero offsets: same bit patterns as Swift (NaN compared as NaN).
  - `crushDefaultsAndExtremes` (parameterised): lanes 0 and 6; (rate, bits) in {(1,16), (1,1), (44,16), (44,1), (4,8), (3,5)}; 20 blocks of 512 at stepSamples 5513: `bitIdentical`.
  - `crushBypassAndSettingChanges`: crush on 3 blocks, off 2 (counter and hold kept), on again; rate 44 -> 2 while the counter is past 2; bits 16 -> 3 -> 12; blocks of 1, 37, 512, 4096 frames: `bitIdentical`.
  - `crushModulation`: rows with crushRate / crushBits offsets changing every block (-1, -0.3, 0, 0.25, 1, with base rate 1 and 44, base bits 1 and 16; offsets that drive rate below 1 hit `max(1, ...)`): `bitIdentical`.
  - `frameRunsFilterThenCrush`: filter on (SVF LP 800 Hz, ladder 24 dB res 12 drive 0.3, scream DIODE) with filterFreq / filterRes offsets per block plus crush 4 / 8: `bitIdentical` on a track lane and on the master lane (no row).
  - `hostileControls` (crush half): BITS 0, 30, 40, -3; RATE 0, -5: output finite; equal to Swift bit for bit where Swift is defined (BITS 0...30, any RATE).
  - `processLaneDoesNotAllocate`: `gdsp_malloc_counter_begin`, 50 blocks of `gdsp_fx_process_lane` with crush, filter and a mod row, `gdsp_malloc_counter_end() == 0` (and `gdsp_alloc_counter` likewise).
- [ ] **Step 2:** Run `swift test --filter TrackFXFidelityTests`. Expected: build failure (no `gdsp_fx_*`).
- [ ] **Step 3: Implement** in `TrackFX.h/.cpp`:
  - `gdsp::fx::Knob { double lo, hi, curve; bool stepped; }` table indexed by ModTarget index for the seven targets; `knobValue` mirrors `ParamCurve.normalise` / `denormalise` in double exactly (exponential branch `curve == 0`: `lo > 0`, `value > lo` guard, `min(1, log(value / lo) / log(hi / lo))`, `lo * pow(hi / lo, n)`; `isfinite` guard; linear `min(1, max(0, ...))`; `pow(linear, 1 / curve)` / `pow(n, curve)` when `curve != 1`); stepped rounds half away from zero (`std::round`, = Swift `.rounded()`); `offset == 0` returns `base` unchanged.
  - `gdsp_fx_filter_targets`: the exact expression order of `FXProcessor.filterParams` / `filterNorms` (`Float(modulated(Double(x), by: m))`; norm = `Float(normalise(Double(base)) + m)`); `modRow == NULL` reads zeros.
  - Lane struct: `GDSPFXControls controls` (default = `FXState()` defaults: filter off, LP, 1000 Hz, res 2, drive 0, SVF, 12 dB, bass 1, CLIP; crush off rate 1 bits 16; stutter off len 4), crush `holdL, holdR, counter`, stutter `float *bufL, *bufR, captureCount, pos, captured`. `GDSPTrackFX` holds `GDSP_FX_LANES` lanes, `capacity`, and a `GDSPFilterBank *` from `gdsp_filter_create`. Create allocates `new float[capacity]()` per buffer (the Recorder pattern) and writes every page once; destroy frees all.
  - `gdsp_fx_adopt_controls`: the body of Swift `applyControls(_:)` (a LEN change resets captured / captureCount / pos before the new LEN is stored). Bad lane or NULL: no-op.
  - `gdsp_fx_process_lane`: filter (track lane with `voices`: `gdsp_filter_process_env(bank, lane, ..., &params, norm, voices, lane)`; else `gdsp_filter_process`), then crush with the Swift override rule (an override only for a non-zero offset of that target, only while crush is on: `max(1, int(gdsp_fx_modulated(...)))`), bits clamped to [0, 30] (ruling 8), per sample `hold * levels` rounded with `std::round` then `/ levels`; stutter is a no-op stub until Task 3.
  - `gdsp_fx_clear_tails`: every lane's stutter `captureCount = pos = 0, captured = false`; crush untouched (as `clearFXTails`).
  - `gdsp_fx_probe`: copies controls and the four counters.
  - `ModOffsetTable.fxRow(track:)`.
  - ABI 15 in `GroovyDSP.cpp` and the two ABI tests.
- [ ] **Step 4:** Run `xcodegen generate`; `swift build`; `swift test --filter TrackFXFidelityTests`; `swift test --filter GroovyDSP`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: C++ track FX chain frame with crush` (with the regenerated project).

---

### Task 3: STUTTER in the C++ lane

**Files:**
- Modify: `Sources/GroovyDSP/TrackFX.cpp`
- Test: `Tests/GroovyBoxTests/TrackFXFidelityTests.swift`

**Interfaces:** Consumes Task 2's lane and `TrackFXFidelity`. Produces the finished lane (filter -> crush -> stutter).

- [ ] **Step 1: Write the failing tests:**
  - `stutterDefaultsAndExtremes` (parameterised): LEN 1, 4, 16 at stepSamples 5513 (120 BPM), 2756 (240 BPM), 11025 (60 BPM); lanes 0 and 6; 60 blocks of 512: `bitIdentical`, and the C++ probe's `stutterCaptured / captureCount / pos` equal the Swift state after every block.
  - `stutterCaptureBoundaries`: block sizes 1, 37, 500, 4096 and a 5000-frame single call where the loop length is not a multiple of the block (LEN 3 at 5513), so captures start and end mid-block: `bitIdentical`.
  - `stutterShortLoopCrossfade`: stepSamples 10 and 100 with LEN 1 (xfade 5 and 50, under 64): `bitIdentical`.
  - `stutterClampsAtCapacity`: stepSamples 16538 (40 BPM) with LEN 16 (> 176 400): `bitIdentical`; `gdsp_fx_stutter_capacity == Const.maxStutterSamples` at 44.1 kHz and `== 384000` at 96 kHz.
  - `stutterLoopShrinksMidPlayback`: captured at LEN 4, then stepSamples 5513 -> 2756 mid-playback (BPM change), and separately a stutterLen offset taking LEN 8 -> 2 mid-playback: `bitIdentical`.
  - `stutterSettingChanges`: LEN 4 -> 2 by adoption mid-capture and mid-playback (capture restarts), stutter off for 3 blocks then on (state kept), `clearTails` mid-playback: `bitIdentical`.
  - `stutterModulation`: stutterLen offsets per block (-1, -0.2, 0, 0.1, 1) on base 1 and 16: `bitIdentical`.
  - `fullChainDiscontinuities`: filter (each model) + crush + stutter together with filter / crush / stutter offsets changing per block, bypass of all three (the `bypassed()` controls) and back, a filter model, type, slope and voice switch by adoption mid-run (the frame's type switch), on lanes 0, 5 and 6: `bitIdentical`. The render cases of this suite with a stage audibly on (not the hostile or bypass-only ones) also assert the output differs from the input, so a no-op lane on both sides cannot pass.
  - `blockSizesMatchReference`: both sides run the same block list [1, 4096, 5000, 3, 512] with filter, crush and stutter on: `bitIdentical` (the same list on both sides, because the filter ramps per call).
  - `hostileControls` (stutter half): LEN 0, -3, 1000; stepSamples 0 and -1: finite, `bitIdentical` with Swift.
- [ ] **Step 2:** Run `swift test --filter TrackFXFidelityTests`. Expected: the new stutter tests FAIL (stub).
- [ ] **Step 3: Implement** the stutter stage after crush in `gdsp_fx_process_lane`: a line-for-line port of `FXProcessor.applyStutter` (end-of-loop recapture check first, capture branch `continue`, `xfade = min(64, stutterSamples / 2)`, the two crossfade branches with `t` computed as `float(pos) / float(xfade)` and `float(stutterSamples - pos) / float(xfade)` and the same products `(1 - t) * live + t * buf`, `t * buf + (1 - t) * live`), `stutterSamples = min(stepSamples * len, capacity)`, return when `<= 0`; LEN override only for a non-zero stutterLen offset: `max(1, int(gdsp_fx_modulated(...)))`. Use 64-bit for `stepSamples * len`.
- [ ] **Step 4:** Run `swift test --filter TrackFXFidelityTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: stutter in the C++ track FX lane`.

---

### Task 4: C++ send gate, ready for delay and reverb

**Files:**
- Create: `Sources/GroovyDSP/SendGate.h`, `Sources/GroovyDSP/SendGate.cpp`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (the `gdsp_sendgate_*` block), `GroovyBox.xcodeproj` (xcodegen)
- Test: `Tests/GroovyBoxTests/SendGateFidelityTests.swift`

**Interfaces:** Produces `gdsp::SendGate` (header-visible struct with fixed scratch `float dryL[GDSP_MAX_FRAMES], dryR[...], gain[...]`, the target as a `GDSPAtomic` holding the float's bit pattern, `current`, `rampSamples`, `settledClosed`; methods `begin`, `end`, `settle`), for item 2 to embed in each lane next to its delay and reverb; and the standalone C API above for tests.

- [ ] **Step 1: Write the failing tests** (suite "Send gate fidelity"). Helper `run(targets: [(atBlock: Int, target: Float)], blocks: [Int])` drives a Swift `FXSendGate` and a `gdsp_sendgate` side by side on `TrackFXFidelity.input`, with the same in-between effect on both (a Swift one-pole low-pass, coefficient 0.3, own state per side, so `E(0) != 0` after input); records outputs and `current` per block.
  - `openSettledDoesNothing`: target 1: `begin` returns false on both, output equals input bit for bit.
  - `closeAndReopen`: 1 -> 0 at block 2, 0 -> 1 at block 9; block sizes 64, 221 (the 5 ms ramp at 44.1 kHz), 220, 1, 4096: peak diff <= -120 dB; `begin` return values equal; `|current_swift - current_cpp| <= 1e-6`.
  - `reverseMidRamp`: 1 -> 0, then 0 -> 1 halfway through the ramp, then 1 -> 0 again: <= -120 dB.
  - `settledClosedPassesDry`: after settling closed, output equals `E(0) + x` on both: <= -120 dB.
  - `settleSnaps`: target 0 then `settle`: next `begin` takes the settled-closed path on both.
  - `oversizeCallIsRefused` (C++ side only: Swift `beginBlock` asserts on it in these debug-assert builds): with the gate closed, `frames > capacity` and `frames <= 0` return 0 and leave the buffers untouched; `gdsp_sendgate_create` clamps `capacity` to `GDSP_MAX_FRAMES` (the fixed scratch).
  - `gateReallyGates`: in `closeAndReopen` the output differs from the ungated effect output by more than -40 dB while closed (the comparison is not two open gates).
  - `rampLengthFollowsSampleRate`: capacity 4096 at 96000: same as `FXSendGate(sampleRate: 96000)` (480-sample ramp): <= -120 dB.
  - `gateDoesNotAllocate`: 200 blocks of begin / end with the target flipping every 7 blocks: malloc counter 0.
- [ ] **Step 2:** Run `swift test --filter SendGateFidelityTests`. Expected: build failure.
- [ ] **Step 3: Implement** `SendGate` as a plain-loop port of `FXSendGate.beginBlock` / `endBlock` / `settle`: the same order of checks (open-and-settled returns first, then the `frames` / capacity guard, then the dry copy, then settled-closed clears the input), ramp `g[i] = start + float(i) * step` with `start = current + step`, `step = +-1 / float(rampSamples)` or 0, clipped to `[min(current, t), max(current, t)]`, the half-unit landing rule (which also rewrites `g[frames - 1]`), the input multiplied by `g` in place, `endBlock` as `l[i] = dry[i] * (g[i] * -1 + 1) + l[i]` (separate multiply and add: `-ffp-contract=off`), settled-closed adds `dry`. `rampSamples = max(1, round(sampleRate * 0.005))`. Create allocates the struct; no other allocation.
- [ ] **Step 4:** `xcodegen generate`; run `swift test --filter SendGateFidelityTests`. Expected: PASS. If a case exceeds -120 dB, it is a port bug: fix the operation order, never the bar.
- [ ] **Step 5:** Commit `feat: C++ send gate ported from FXSendGate (not wired yet)`.

---

### Task 5: Swift `TrackFXChain` wrapper with the reference path

**Files:**
- Create: `Sources/GroovyBox/Sequencer/TrackFXChain.swift`
- Modify: `Sources/GroovyBox/Sequencer/FilterBank.swift` (borrowing init; `primeTracks(controls:modulation:armed:)`), `Sources/GroovyBox/Sequencer/FXState.swift` (`FXControls` <-> `GDSPFXControls`; `FXProcessor.filterParams(controls:modulation:)` overload, the `FXState` one forwarding; `FXAudioSnapshot` memberwise init), `GroovyBox.xcodeproj`
- Test: `Tests/GroovyBoxTests/TrackFXChainTests.swift`

**Interfaces:**
- Consumes: Task 2-3 C API.
- Produces:
  - `extension FXControls { init(_ c: GDSPFXControls); var gdsp: GDSPFXControls }`.
  - `final class TrackFXChain: @unchecked Sendable` with `static let laneCount = Int(GDSP_FX_LANES)`, `static let masterLane = Int(GDSP_FX_MASTER_LANE)`, `let handle: OpaquePointer`, `let filterBank: FilterBank` (borrowed), `init(sampleRate: Int)`;
    `var referenceMode: Bool` (setup only; turning it on builds one `FXState` per lane from the adopted controls; turning it off drops them);
    `func adopt(lane: Int, _ c: UnsafePointer<GDSPFXControls>)` and `func adopt(lane: Int, _ c: FXControls)` (audio thread or quiescent; in reference mode also `applyControls` on the Swift state);
    `func process(lane: Int, left: inout [Float], right: inout [Float], count: Int, stepSamples: Int, modulation: UnsafePointer<Double>?, voices: StreamingVoices?)` (C++ path, or in reference mode `FXProcessor.process` with `filterBank`, channel `lane`, `modulation` as `FXModulation` when the row has an offset else nil, `envelopes: voices, track: lane` for track lanes and no modulation / envelopes for the master);
    `func clearTails()` (setup; also resets the four stutter fields of the reference states); `func cppProbe(lane: Int) -> FXAudioSnapshot` (always `gdsp_fx_probe`, for the non-vacuity checks; `probe` reads the Swift state in reference mode); `func controls(lane: Int) -> FXControls`; `var trackControls: [FXControls]` (lanes 0..<6); `func probe(lane: Int) -> FXAudioSnapshot` (quiescent).
  - `FilterBank.init(borrowing handle: OpaquePointer, owner: AnyObject)` (no destroy in deinit; keeps `owner` alive).
  - `FilterBank.primeTracks(controls: [FXControls], modulation: ModOffsetTable, armed: Set<Int> = [])` replacing the `trackFX:` variant.

- [ ] **Step 1: Write the failing tests** (suite "Track FX chain"):
  - `controlsRoundTrip`: `FXControls(c.gdsp) == c` for defaults and a fully non-default value.
  - `referenceAndCppAgreeOnEveryLane`: two chains, one in `referenceMode`, the same adoptions and a 40-block schedule (filter + crush + stutter, offsets, LEN change, `clearTails`): output arrays equal bit for bit on lanes 0...6, and `probe` equal after every block.
  - `borrowedBankOutlivesNothing`: drop the chain while holding `filterBank`; the bank stays usable (owner retained).
  - `probeReportsAdoption`: after `adopt(lane: 6, c)`, `probe(lane: 6).controls == c` with counters 0.
- [ ] **Step 2:** Run `swift test --filter TrackFXChainTests`. Expected: build failure.
- [ ] **Step 3: Implement** the items in Interfaces. `laneCount` / `masterLane` are lazy statics the callback reads: touch them in `SequencerEngine.warmAudioThreadGlobals()` (CLAUDE.md audio-thread rule). The C++ path passes `left` / `right` base addresses and a stack `GDSPFXBlock` (`frames = min(count, left.count, right.count)`); no allocation on the C++ path.
- [ ] **Step 4:** `xcodegen generate`; run `swift test --filter TrackFXChainTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Swift TrackFXChain over the C++ lanes`.

---

### Task 6: Wire the chain into passes 3 and 4, engine and export

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, `Sources/GroovyBox/Export/ExportSnapshot.swift`, `Sources/GroovyBox/Export/OfflineRender.swift`
- Modify tests (mechanical migration to the new signature): `PipelineTests`, `AudioThreadSafetyTests` (`Rig`), `SyncedLFOGridTests`, `ExportSnapshotTests`, `OfflineRenderTests`, `EnvelopeExportTests`, `EnvelopeModulationTests`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, and any other compile error
- Test: `Tests/GroovyBoxTests/TrackFXWiringTests.swift`

**Interfaces:**
- Consumes: `TrackFXChain`, `ModOffsetTable.fxRow`, `FilterBank.primeTracks(controls:...)`.
- Produces:
  - `sequencerRender` (both overloads) and the private chunk functions take `fxChain: TrackFXChain` in place of `trackFX: inout [FXState]`, `masterFX: inout FXState`, `filterBank: FilterBank`. Pass 3: `fxChain.process(lane: t, left: &trackBufL[t], right: &trackBufR[t], count: frameCount, stepSamples: position.stepSamples, modulation: modTable.fxRow(track: t), voices: streaming)` for `t < min(tracks.count, GDSP_MAX_TRACKS)`, then the unchanged delay, reverb, meter and sum. Pass 4: `fxChain.process(lane: TrackFXChain.masterLane, left: &masterL, ..., modulation: nil, voices: nil)` before `masterBusChain.process`.
  - `SequencerEngine`: `@ObservationIgnored let fxChain = TrackFXChain(sampleRate: Const.sampleRate)`; `var filterBank: FilterBank { fxChain.filterBank }`; `trackFX` / `masterFX` removed; `trackFXControls: [TripleBuffer<GDSPFXControls>]`, `masterFXControls: TripleBuffer<GDSPFXControls>` (published as `gated...(input).controls.gdsp`); `adoptFXControls` calls `fxChain.adopt(lane:_:)` with `buffer.current`; `clearFXTails` calls `fxChain.clearTails()`; `placeSongStart` primes with `fxChain.trackControls`; test accessors keep their names and types (`testTrackFXStatesAudio` / `testMasterFXStateAudio` from `fxChain.probe`, `testFXControlsLatest` via `FXControls(...)`, `testTrackFXStates` / `testMasterFXState` as `FXState()` with the latest controls applied); new `func setFXReferenceForTesting(_ on: Bool)` (quiescent) sets `fxChain.referenceMode` and is remembered for export snapshots.
  - `ExportSnapshot`: `let fxChain: TrackFXChain` (fresh per snapshot, the gated controls adopted, filter channels primed as today, `referenceMode` copied from the engine); computed `var trackFX: [FXControls]`, `var masterFX: FXControls`, `var filterBank: FilterBank` for existing readers.
  - Test rigs: `Rig` gets `let fxChain = TrackFXChain(sampleRate: Const.sampleRate)` and `func setFX(_ lane: Int, _ s: FXState)` (`fxChain.adopt(lane:, s.controls)`, quiescent) replacing direct `trackFX[t]` / `masterFX` writes.

- [ ] **Step 1: Write the failing tests** (`TrackFXWiringTests`, `@MainActor`):
  - `liveCrushStutterMatchesReference`: two `EngineRig`s (from `AudioThreadSafetyTests`) with the `CleanupRenderIdentityTests.guardPattern()` steps, crush and stutter on snare, hihat and the master, an LFO on crushBits (kick) and stutterLen (hihat), one rig `setFXReferenceForTesting(true)`; 200 callbacks of 512 with a LEN change at callback 50 and a bypass on / off of the snare lane at 80 / 120: outputs audible and bit-identical; and the non-vacuity checks of Global Constraints (`cppProbe` on both rigs; a third rig with crush and stutter off renders differently).
  - `exportLeavesLiveFXStateAlone`: render 30 callbacks, take `testTrackFXStatesAudio`, run a full mix export with RING OUT, compare `testTrackFXStatesAudio` again: unchanged; the next live callback equals that of a twin rig that did not export.
  - `clearFXTailsRestartsStutter`: after `clearFXTails`, every lane's probe shows `stutterCaptured == false, captureCount == 0, pos == 0`, crush counters unchanged.
  - Existing `stutterLengthChangeRecaptures` and `controlsSetWhileStoppedPlayFromFirstBlock` must pass unchanged (they read the accessors).
- [ ] **Step 2:** Run `swift test --filter TrackFXWiringTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list, then migrate the test call sites and the benchmark to `fxChain:` (behaviour of each test unchanged: same controls, now set through `setFX` / `fxChain.adopt`). Update `TRACK_FX.md`'s references only in Task 8.
- [ ] **Step 4:** Run `swift build` (no new warnings), then `swift test`. Expected: full suite PASS, every hash suite unchanged (ruling 10). If a hash moved: do not re-record yet; Task 7 measures it.
- [ ] **Step 5:** Commit `feat: passes 3 and 4 run filter, crush and stutter in C++`.

---

### Task 7: Whole-app proof and zero allocations

**Files:**
- Test: `Tests/GroovyBoxTests/TrackFXPipelineIdentityTests.swift`; `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`

**Interfaces:** Consumes `setFXReferenceForTesting`, `ExportTestSupport.render(..., configure:)`, `EngineRig`.

- [ ] **Step 1: Write the tests.** `TrackFXPipelineIdentityTests` (`@MainActor`), helper `both(_ configure:) -> (cpp: [StereoBuffer], ref: [StereoBuffer])` renders the same export twice, the second with `setFXReferenceForTesting(true)` in `configure`; every case asserts audibility, then `bitIdentical`, and in any case peak diff <= -120 dB, printing the measured difference. `both` builds its snapshots with `ExportTestSupport.snapshot(..., dry: false, configure:)` and asserts `snapshot.fxChain.referenceMode` is false / true and, after the render, the `cppProbe` non-vacuity check on each snapshot's chain; each crush / stutter case also differs from its FX-off render:
  - `guardPatternMix` and `guardPatternStems`: the `CleanupRenderIdentityTests` guard pattern, `filtered`, RING OUT, mix and stems.
  - `handoffFXKit`: `HandoffIdentityTests.fxKit` with its LFO bindings, mix.
  - `crushStutterEverywhere`: crush (rates 1, 4, 44; bits 1, 8, 16) and stutter (LEN 1, 3, 16) across all six tracks and the master, an LFO on crushRate, crushBits and stutterLen, a trigger envelope routed to crushBits (block-rate FX route), BPM 97 (stepSamples not a power of two), LOOP x2 and RING OUT, mix and stems.
  - `bypassedLanes`: the same kit with two lanes and the master bypassed (`setFXBypassed`).
  - In `AudioThreadSafetyTests`: `crushStutterEverywhereNoAlloc` (the kit above through `renderBlock`, LFOs on, 300 callbacks of 512, malloc counter 0 per callback), `fxEditsBetweenBlocksNoAlloc` (crush rate / bits, stutter on / off and LEN, bypass toggled between every block), `clearFXTailsFirstBlockNoAlloc`, `stemExportNoAlloc` (an `OfflineRender` stem block loop counted like the existing export cases).
- [ ] **Step 2:** Run `swift test --filter TrackFXPipelineIdentityTests` and `swift test --filter AudioThreadSafetyTests`. Expected: PASS. A failure is a bug in Tasks 2-6: fix it there.
- [ ] **Step 3:** Run every hash suite listed in Global Constraints. Expected: unchanged. If one moved: confirm its case is within -120 dB through the reference path (add the case to `TrackFXPipelineIdentityTests` if it is not covered), re-record, and list `<suite>.<test>: <measured dB>` in the commit body.
- [ ] **Step 4:** Commit `test: whole-app and allocation proof for the C++ track FX`.

---

### Task 8: Docs, benchmark after, verification

**Files:**
- Modify: `docs/engines/TRACK_FX.md`, `docs/engines/MODULATION.md` (only where it says the Swift FX apply crush / stutter), `CLAUDE.md`, `docs/testing.md`, `TODO.md` (backlog line "Move crush, stutter, delay and reverb to C++" if still present: note crush and stutter done), this plan ("Benchmark")

- [ ] **Step 1: Docs.**
  - `TRACK_FX.md`: the "per-track FX live in" list adds `Sources/GroovyDSP/TrackFX.cpp` (lanes, crush, stutter, knob table) and `Sequencer/TrackFXChain.swift`; the order diagram marks FILTER / CRUSH / STUTTER as "C++ track FX lane (`gdsp_fx_process_lane`)"; the CRUSH and STUTTER sections say where they run (C++; `FXProcessor` is the Swift reference kept for the fidelity tests until item 4); fix the stale line numbers in that section to symbol names; the closing paragraph says CRUSH and STUTTER moved, DELAY / REVERB / the gate follow (the C++ gate exists, wired in item 2).
  - `CLAUDE.md`: pipeline step 3 becomes "Per-track FX -- filter, bit crusher and stutter in the C++ track-FX chain (`GDSPTrackFX`, `TrackFXChain`), then delay and reverb in Swift (`DelayProcessor`, `ReverbProcessor`)"; step 4 notes the master FILTER / CRUSH / STUTTER run on the chain's master lane; GroovyDSP Structure gains a "Track FX" bullet (`TrackFX.h/.cpp`, lanes, knob table pinned to `ModTarget`, `SendGate.h/.cpp` ready for item 2); the UI-to-audio paragraph says the track and master FX controls are published as `GDSPFXControls` and adopted by `gdsp_fx_adopt_controls`.
  - `docs/testing.md`: rows for `TrackFXFidelityTests`, `SendGateFidelityTests`, `TrackFXChainTests`, `TrackFXWiringTests`, `TrackFXPipelineIdentityTests` (what each proves, the bar), and the new `AudioThreadSafetyTests` cases.
- [ ] **Step 2: Benchmark after.** `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` twice; record the lower mean per case beside the baseline below. Expected: no mean above its baseline beyond run-to-run noise (rerun a case that is; a real rise is a bug to fix before finishing).
- [ ] **Step 3: Verification gate.** Run the `groovy-verify` skill against `loop/batch-2026-12-09` (build, full suite, `AudioThreadSafetyTests` alone, xcodegen sync, emoji scan, bench). Expected: `VERIFY: GREEN`.
- [ ] **Step 4:** Commit `docs: crush and stutter run in C++` with the before / after means and any re-recorded hash with its measured difference in the body.

---

## Benchmark

(Task 1 filled a baseline and Task 8 an after from separate sessions; the whole-branch review asked whether the after-means rise, so both are replaced by one interleaved A/B.)

| Case | Baseline 5ee07a3 (ms) | Head 5ac16b3 (ms) | Change | Head slower in |
|---|---|---|---|---|
| Waveguide | 0.6281 | 0.6187 | -1.5% | 1/3 |
| PitchSweepDrum | 0.6580 | 0.6610 | +0.5% | 2/3 |
| DualOscNoise | 0.8194 | 0.8327 | +1.6% | 2/3 |
| MetallicPartials | 0.6013 | 0.6151 | +2.3% | 2/3 |
| MetallicPartials heavy | 1.2246 | 1.2429 | +1.5% | 1/3 |
| LayeredTransient | 0.6983 | 0.6970 | -0.2% | 1/3 |
| KarplusStrong | 1.2466 | 1.2508 | +0.3% | 2/3 |
| Modal | 0.5889 | 0.5959 | +1.2% | 2/3 |
| Modal heavy | 0.8794 | 0.8955 | +1.8% | 2/3 |
| FM2Op | 0.6721 | 0.6672 | -0.7% | 1/3 |
| FM4Op | 1.2910 | 1.3170 | +2.0% | 2/3 |
| FM4Op heavy | 1.6159 | 1.6429 | +1.7% | 2/3 |
| PhaseDist | 1.0017 | 1.0018 | +0.0% | 1/3 |
| VOSIM | 0.5962 | 0.5988 | +0.4% | 1/3 |
| VOSIM heavy | 0.8327 | 0.8330 | +0.0% | 2/3 |
| Pulsar | 0.4446 | 0.4453 | +0.2% | 1/3 |
| Stochastic | 0.3786 | 0.3772 | -0.4% | 1/3 |
| Scanned | 0.5183 | 0.5193 | +0.2% | 1/3 |
| Scanned heavy | 1.5006 | 1.4890 | -0.8% | 1/3 |
| QuindarTone | 0.4688 | 0.4669 | -0.4% | 1/3 |
| Waveguide all filters | 1.1428 | 1.1296 | -1.2% | 0/3 |
| Waveguide all ladders | 1.8659 | 1.8755 | +0.5% | 2/3 |
| Waveguide ladders switching | 1.6091 | 1.6277 | +1.2% | 3/3 |
| Waveguide all screams | 1.7033 | 1.7110 | +0.5% | 2/3 |
| Waveguide screams switching | 1.7356 | 1.7499 | +0.8% | 1/3 |
| Waveguide all screams top | 1.9158 | 1.9193 | +0.2% | 1/3 |
| Waveguide screams switching top | 1.9513 | 1.9352 | -0.8% | 1/3 |
| Waveguide all ladders top | 2.0439 | 2.0624 | +0.9% | 2/3 |
| Waveguide ladders switching top | 1.7437 | 1.7248 | -1.1% | 2/3 |
| Waveguide all filters steady | 1.0589 | 1.0544 | -0.4% | 2/3 |
| Waveguide all ladders steady | 1.7540 | 1.7545 | +0.0% | 2/3 |
| Waveguide all screams steady | 1.5876 | 1.5725 | -1.0% | 1/3 |
| Waveguide sends | 0.9090 | 0.9076 | -0.2% | 2/3 |
| Waveguide sends switching | 0.9129 | 0.9115 | -0.2% | 0/3 |
| Waveguide PerBand sends | 0.9588 | 0.9549 | -0.4% | 1/3 |
| Waveguide PITCH sends | 0.8751 | 0.8801 | +0.6% | 1/3 |
| Waveguide envelopes | 1.1866 | 1.1892 | +0.2% | 2/3 |
| Waveguide crush stutter | 0.6367 | 0.6290 | -1.2% | 1/3 |

Method: release, `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`, the baseline (5ee07a3, Task 1, the crush-stutter case and no C++ FX) and the item's head (5ac16b3) built in two scratch worktrees, then run alternately A, B, A, B, A, B on one otherwise idle machine (about 18 minutes a run). Each cell is the median of the three per-run means; "Head slower in" counts the pairs (run i of each) where the head's mean was higher.

Conclusion: no rise. Mean change +0.2% (median +0.2%), per case -1.5% (Waveguide) to +2.3% (MetallicPartials); no case is slower in all three pairs except Waveguide ladders switching (+1.2%), and the cases with FX on stay within +-1.2% (sends -0.2%, crush stutter -1.2%, all filters -1.2%). The largest rises (MetallicPartials +2.3%, FM4Op +2.0%, Modal heavy +1.8%) are FX-off cases the head was slower in only two of three pairs, and KarplusStrong, which the separate-session after showed at +4.2%, is +0.3% interleaved: run-to-run noise. As before, every run of both builds tripped the `cpuMax < 25%` check on two to six cases (mostly ladders / screams switching and top; PhaseDist and VOSIM heavy once each): known scheduling spikes, no other check failed.
