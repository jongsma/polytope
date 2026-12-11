# FX to C++ 3/4: the reverbs, and pass 3 as one C++ call -- plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task by task, with a task reviewer per task on the **Fable** model and a whole-branch review on Fable at the end. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the six reverbs (FDN, Spring, Diffusion, Granular, Plate, Modal) and their send gate run inside the C++ track-FX lane, fed by a plain C params struct and proven bit identical to the Swift reference, and pass 3 of the render callback (every track lane's FILTER -> CRUSH -> STUTTER -> gated DELAY -> gated REVERB, the per-track peaks and the sum into the master buffers) becomes one C++ call.

**Architecture:** as item 2's delays: each reverb type is a C++ unit (`GDSPReverb`, one heap allocation per unit with its delay lines, switch-dispatched on the type id) created off the audio thread by `gdsp_reverb_create` and owned on the Swift side by a `ReverbUnit` class held in a `TrackReverb` `TripleBuffer` slot, so it is freed on the writer's thread. The published config is `GDSPReverbParams` (full state). Each track lane runs the reverb after the delay, behind its own `gdsp::SendGate`. `gdsp_fx_process_tracks` runs all track lanes, the peaks and the sum in one call; the Swift glue adopts every lane's delay and reverb slot first and writes the meter from the returned peaks. The track accumulators move into a C-stable `TrackBuffers` class so one call can reach all of them. The master lane, the master chain and the soft clip stay as they are (item 4). The Swift `ReverbProcessor` and effects, and the Swift pass 3, stay as the reference behind `TrackFXChain.referenceMode`.

**Tech Stack:** C++20 (GroovyDSP, C API), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-12-09-fx-to-cpp-design.md` (item 3; "Proof", "Apple routines the C++ cannot match", "Shape", "VST3 notes", "Constraints"). Template and patterns: item 2's plan `docs/plans/2026-12-10-fx-to-cpp-2-plan.md` (its rulings, "As built: portable send gate", "Benchmark") and its code: `Sources/GroovyDSP/{TrackFX,SendGate,Delay*}.{h,cpp}`, `DelayCore.h`, `DSPCore.h`; `Sources/GroovyBox/Sequencer/{TrackFXChain,TrackDelay}.swift`; tests `DelayFidelityTests`, `DelayLaneFidelityTests`, `DelayWiringCppTests`, `TrackFXPipelineIdentityTests`, `Support/{TrackFXFidelity,DelayFidelity}.swift`. Done when: `TODO.md` Loop queue "FX to C++ 3/4".

## Open question for the user

None. Every open point is a ruling below.

## Global Constraints

- CLAUDE.md C++ rules: `-ffp-contract=off`, no exceptions / RTTI, every audio-thread function `GDSP_NONBLOCKING` (repeated on out-of-line definitions), setup functions unmarked, all storage allocated at create, no allocation / lock / ObjC on the audio thread. Switch dispatch on the type id; no unions, virtual calls or function pointers.
- No Apple API in `Sources/GroovyDSP` (portable C++20). `CircularBuffer.clear`'s `vDSP_vclr` is a zero loop (exact).
- Swift float maths to mirror exactly (item 2's list holds): `Float.pi` is `gdsp::kSwiftPi`; Swift `min` / `max` are `swiftMin` / `swiftMax` (`DSPCore.h`); Swift `Int(x)` truncates; literal expressions keep Swift's left-to-right order and types. Every libm call on a Float uses the **float** overload with float arguments (`std::pow(2.0f, x)`, `std::exp(-6.908f * ...)`): a mixed `std::pow(2.0, x)` silently calls the double `pow` and breaks bit identity. Float literals are `f` literals. If a coefficient is off by one ulp, check the literal's rounding first (`float(6.908)` against `6.908f`), then compiler libcall rewrites on either side: fused sin / cos (below), `pow(2, x)` -> `exp2f`, `pow(x, 2)` -> `x * x`.
- **Fused sin / cos** (plan review I1): where Swift takes `sin` and `cos` of one value in one straight-line block, LLVM emits `__sincosf_stret` on Darwin, which differs from separate `sinf` / `cosf` by one ulp in about 1.3% of arguments; `swiftc -O` and `clang++ -O2 -ffp-contract=off` both fuse when the two calls sit in one straight-line block. So where Swift takes sin and cos of one value, C++ keeps `std::sin` / `std::cos` on the same variable in the same block (no branch or non-inlined helper between), and never reuses or splits them otherwise. The two sites are pinned by coefficient tests (Tasks 3 and 7). Item 2's `DelayPerBand.cpp` lowpass matched by luck of the same layout.
- `pow`: Granular's `pow(2.0, x)` (Float) may be rewritten to `exp2f` by the optimiser; the C++ is written exactly `std::pow(2.0f, x)` so clang applies the same rewrite. Modal's `pow(base, idxF - 1)` keeps a runtime exponent (no rewrite on either side).
- **Bar: bit identical to the Swift reference everywhere** (item 2 "As built" ruling): through the master Tape / Transformer / Valve stages a last-bit change becomes about -80 dB, so -120 dB is no fallback. The reverbs are plain float maths plus the same libm, the gate is portable since item 2, and the pass-3 sum and clears are one IEEE operation per element: every comparison in this item is `bitIdentical`. A difference is a bug, not a tolerance to raise; if a bar truly cannot be met, the item becomes `[?]` for the user's ear.
- Apple routines (CLAUDE.md gotcha "Apple vector routines cannot be reproduced"): any vDSP / vForce call in a Swift reference that is more than one IEEE operation per element is replaced in Swift by a plain loop written identically in C++, measured against the old Swift through a DEBUG legacy seam, figures recorded here, anything above -120 dB on the hand-check list; the loop does not stop for it. The audit below found none in the reverbs; Task 2a re-checks it.
- Hashes (`CleanupRenderIdentityTests`, `HandoffIdentityTests`, `VelocityIdentityTests`, `FMBitIdentityTests`, `StreamedIdentityGuardTests`, `TrackLengthIdentityTests`, `ModulationGoldenTests`, `FilterSteadyIdentityTests`) are tripwires and are expected not to move (ruling 15). A moved hash is a bug until a test shows the same case bit identical through `referenceMode`; only then re-record, naming each with its measured difference in the commit.
- Zero allocations and frees on the render thread **from the first block** of a fresh engine or chain, including type-switch flurries, resets, bypass, a preset change and a stem export (`AudioThreadSafetyTests`).
- Per-lane hot state stays compact (CLAUDE.md gotcha "Large scratch inline in a hot per-lane struct"): a lane holds a `GDSPReverb *`, a `SendGate` (scratch on the heap) and a frame counter, nothing more; reverb delay lines live in the unit, allocated and touched at create.
- CPU: judge only from an interleaved A/B (CLAUDE.md gotcha). Release `StreamingBenchmark` means must not rise against the Task 1 baseline; a case with no reverb that is slower in 3/3 gets the layout-only rebuild check (`GROOVY_BENCH_ONLY`) before it is called a cost.
- Swift Testing; never render with unseeded randomness; render tests assert audibility before comparing; every two-sided comparison asserts the effect engaged (wet output differs from the dry input by more than -40 dB, checked on blocks at MIX 1 where a case runs MIX 0 or a closed send). A long-tail case asserts the tail is audible after the input ends (peak above -80 dB) on both sides. A NaN case asserts both sides finite again once the guard state is poisoned and the next block flushes (the exact block, pinned per case: not finite from the block before, finite from it), and engaged there; the guard checks one state at a block start, so that block can be several blocks after the NaN (FDN defaults: block 16 for a NaN in block 10; size 3 / pre-delay 100 ms: block 29).
- Two-pipeline comparisons (C++ against `referenceMode`) prove non-vacuity: the reference side's C++ reverb stage never ran (`reverbProbe(lane:).processedFrames == 0`) while the C++ side's did, and the render differs from the same case with the reverbs off. Set reverbs through the UI state (`patternView` trackFX edit + `applyAllTrackFX`), never only through the engine setter. Exports use `dry: false`. Test callbacks are at most 512 frames (`rig.render(samples:frames:)`).
- New `.cpp` / `.swift` files: `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same task.
- Commit prefixes `feat:` / `test:` / `refactor:` / `docs:`; first line under 70 chars; no emojis; the session's Co-Authored-By / Claude-Session trailer.

## Apple routine and libm audit (2026-12-10, every Swift reverb and the pass-3 code)

| Code | Apple vector routines | libm calls (Float unless noted) |
|---|---|---|
| `FDNReverb` | none in `process` (`import Accelerate` unused) | `expf` (line gains, HP / LP coefficients, block rate); `sqrtf` (`1 / sqrt(8)`, correctly rounded) |
| `SpringReverb` | none | `tanhf` per sample (driver) and in `driveMakeup` (block rate; `t(1.2)` may be constant-folded, covered by the makeup pin); `expf` block rate; **fused `cosf` / `sinf` of `theta`** (lines 210-211, Rodrigues coefficients: `__sincosf_stret`, pinned in Task 3); `Float(3).squareRoot()` (exact) |
| `DiffusionReverb` | none | `sinf` per sample per comb (4), truncated to an integer read offset; `expf` block rate |
| `GranularReverb` | none | `cosf` per active grain per sample (Hann window); `pow(2.0, x)` per spawn and per block, which the optimiser may turn into `exp2f` (C++ written `std::pow(2.0f, x)` exactly); `sqrtf` per spawn and per block (exact) |
| `PlateReverb` | none | `sinf` per sample, truncated to an integer read offset; `expf` block rate |
| `ModalReverb` | none (`BiquadFilter.processSample` is scalar) | **fused `sinf` / `cosf` of `w0`** in `BiquadFilter.bandpass` (`DSPFilters.swift:45,50`, pinned in Task 7); a second plain `sinf(w0)` at `ModalReverb.swift:182` (a different `w0`, not fused); `powf` with a runtime exponent, `sqrtf`, all per bank rebuild (per block, or per 32 samples under modulation); `tanhf` 5 per sample (drive norm, saturation, limiter) |
| `CircularBuffer`, `SlewedLength`, `BlockRamp` | `vDSP_vclr` in `clear` (exact, a zero fill) | none |
| `ReverbProcessor` / `FXSendGate` | portable since item 2 (`vDSP_vmul`, `vDSP_vclr`, `vDSP_vadd`: one IEEE op per element) | none |
| Swift pass 3 (`SequencerCallback`) | `vDSP_vclr` (exact), `vDSP_vadd` (one IEEE add, exact), `vDSP_maxmgv` (max of `|x|`: exact for finite input; meter only, ruling 16) | none |
| `ModTarget.modulated` (all reverbs) | none | `pow` (double) in `ParamCurve`, ported in item 1 |

Nothing needs a Swift swap, so no legacy seam and no hand-check entry are expected. Task 2a re-ran the Step 1 grep (2026-12-10): only `vDSP_vclr` in `CircularBuffer.clear` and `FXSendGate`'s one-op calls plus its DEBUG legacy seam from item 2; the libm calls match this table. Nothing new. libm: Swift's Float `sin`, `cos`, `exp`, `pow`, `tanh` call Darwin's `sinf` ... `tanhf`, as C++ `std::` float overloads do, so on macOS they agree; on Windows they will not (VST3 notes, Task 13). Not an item-3 blocker unless a fidelity test measures a difference.

## Review Focus

- Hostile params from an old or corrupt preset: NaN / inf / huge / negative `rv_modes` (Swift `Int(...)` traps), `rv_size`, `rv_grain`, `rv_predelay`, `rv_decay`, `rv_pitch`: C++ stays finite with no undefined behaviour where Swift traps (clamp before every float-to-int conversion), and equals Swift bit for bit wherever Swift is defined, NaN outputs included (item 2 rulings 12 and 13) (Tasks 2b-7, `hostileParams`).
- A Modal bank ramp on blocks that are not a multiple of 32 (1, 31, 33, 100, 1000 frames), with a preset change landing while the bank is modulated, and the trailing block after the offsets return to 0 (Task 7, `modalBankRampOddBlocks`).
- A type switch inside a 5 ms gate ramp and a publish flurry through every type: the gate keeps its ramp, the old units (Granular's are megabytes) are freed only on the writer side, and the render thread allocates and frees nothing (Task 8 `typeSwitchDuringGateRamp`; Task 10 `unitFreedOnWriterSide`; Task 12 `reverbTypeFlurryNoAlloc`).
- A stem export where a masked track's reverb rings: its tail stays in its own buffer and never reaches the master, and the RING OUT hold uses the FDN pre-delay only while that lane's send is open (Task 9 `sumMaskKeepsTailsOut`; Task 11b `ringOutHoldUsesCppPredelay`).
- An export started while playing: its own units and gates; the live reverbs, their tails and gates untouched (Task 11b `exportLeavesLiveReverbsAlone`).

## Rulings (decisions the design left to the builder)

1. One C++ unit per reverb type behind one opaque `GDSPReverb` (type id + a pointer to that type's state, switch dispatch). Only the selected type's storage exists, as today. (Cost if wrong: a dispatch refactor; no sound change.)
2. Unit lifetime is owned by a Swift `ReverbUnit` class in the `TrackReverb.Config` slot (deinit calls `gdsp_reverb_destroy`), carried forward across param publishes, so the TripleBuffer release rule frees it on the writer's thread. Reverbs have no `prepare` and no bank. (Cost if wrong: a C++ ref count later.)
3. `GDSPReverbParams` carries every key as the dictionary's `Double`, each missing key replaced in Swift by that type's `?? default` from its `updateParams`; C++ applies the clamps and conversions. `rv_tone` is one field: Spring reads it as 0...1 (default 0.55), Modal as Hz (default 200), as the one Swift key does. `rv_modes` saturates in C++ where Swift's `Int(_:)` would trap. (Cost if wrong: a presence mask in the struct.)
4. Every C++ unit renders at its creation rate (`Const.sampleRate` in the app, equal to the `sampleRate` Swift passes to `process`); each unit mirrors its Swift `cachedSampleRate` field, so the first block is a fresh start exactly as in Swift. (Cost if wrong: none at 44.1 kHz.)
5. The typed knob table gains the reverb rows (`ModTarget.knob(reverbType:)`), pinned per target and type, as item 2's delay rows. (Cost if wrong: none; one source in practice via the pin.)
6. The reverb stage runs in the track lane after the delay, behind its own `gdsp::SendGate` (own heap scratch, as each Swift processor owns one `FXSendGate`), with `ReverbProcessor.process`'s chunk rule (oversize call with the send not open-and-settled: gated per chunk; else one unit call). The delay stage's gated-run code becomes one shared helper used by both stages: a template or an inlined lambda, never a function pointer (the no-function-pointer dispatch rule). (Cost if wrong: 48 KB more heap per track lane, never hot.)
7. Pass 3 is `gdsp_fx_process_tracks`: clear the master buffers, then per track lane FX, delay, reverb, the peak, and the sum into the master unless `sumMask` excludes the track, in today's order. The sum stays at the end of pass 3, where Swift does it now (the design lists summing under item 4, but also has pass 3 honour `sumMask`, which only the sum reads); item 4 may move it into its pass-4 call. The master lane, the chain and the soft clip are untouched. (Cost if wrong: moving one loop between two C calls in item 4; no sound change.)
8. The track accumulators become a `final class TrackBuffers: @unchecked Sendable` (one `UnsafeMutablePointer<Float>.allocate` + `initialize(repeating: 0)`, no calloc; stable pointers; C pointer tables; held as a `let` by the engine and by each offline render), replacing `trackBufL/R: [[Float]]` in the engine, the callback signatures and `OfflineRender`: one C call cannot reach six Swift arrays without allocation. The master buffers stay `[Float]` until item 4. (Cost if wrong: signature churn in five test files; no sound change.)
9. Adoption: the Swift glue acquires every track lane's delay and reverb slot right before `gdsp_fx_process_tracks` (was: a lane's reverb acquired after its FX and delay ran). Same block, same newest-publish rule; nothing audible moves. (Cost if wrong: none measurable.)
10. Reference mode: `TrackFXChain.referenceMode` also builds one Swift `ReverbProcessor` per track lane from the latest publish and send (`TrackReverb.reference`), and `processTracks` in reference mode runs today's Swift pass 3 verbatim (Swift FX, delay and reverb per lane, `vDSP_maxmgv`, `vDSP_vadd`). The Swift effects take `inout [Float]`, so the chain owns two reference scratch arrays, allocated when `referenceMode` turns on (setup), at `buffers.capacity`: each lane is copied in, run through the Swift chain and copied back (exact copies); the peaks and `vDSP_vadd` then run on the lane pointers. ~~Removed with the Swift FX in item 4.~~ Corrected by item 4 ruling 19: the Swift FX stay as the reference. (Cost if wrong: test-only code.)
11. Modal's resonators use their own Swift-exact bandpass biquad (`kSwiftPi`, `swiftMin` / `swiftMax`, zero coefficients at init as `BiquadFilter()`), not `DSPCore.h`'s `Biquad`, which uses `float(M_PI)` and `std::fmin` and is not bit identical to Swift. (Cost if wrong: 20 duplicated lines.)
12. The reverbs reuse item 2's `DelayCore.h` primitives (`CircBuf`, `Slew`, `Ramp`) unchanged; `SlewedLength.next(toward:maxStep:)` with Spring's `stageMaxStep` uses `Slew::next(target, maxStep)`. (Cost if wrong: none.)
13. Hostile params: where Swift is defined, C++ matches it bit for bit, NaN outputs included (item 2 rulings 12 and 13); where Swift traps (`Int(rv_modes)` on NaN / inf / out of range), C++ saturates and stays finite. (Cost if wrong: a corrupt preset silences a reverb in both pipelines, as today.)
14. ABI 17.
15. Expected result: no hash moves (the reverbs and the pass-3 arithmetic are bit identical by construction). Any moved hash follows the Global Constraints rule.
16. Per-track peaks are computed in C++ (max of `|x|` over L and R from 0, NaN ignored; the loop keeps 4 or 8 independent accumulators combined at the end, which is exact because max does not depend on order) into a peaks array the chain owns; the Swift glue writes them to `meterState` after the call, in the same block. For finite input this equals `vDSP_maxmgv` exactly; for NaN input the meter may differ from today (meter only, never audio). (Cost if wrong: a meter reading on a NaN block.)
17. Test hooks: `GDSPReverbProbe` reports what the Swift debug hooks report (`debugSlews`, `debugRampedTargets`, Modal's mode count, Granular's grain state); `GranularReverb` gains a DEBUG-only `debugGrainState` accessor (no sound change) so its grain decisions can be compared alone. (Cost if wrong: test-only code.)
18. The accumulating ramps stay as the Swift writes them: `rampGains[j] += gainStep[j]` (FDN, Diffusion) and `BlockRamp` (`Ramp`). The design's `start + Float(i) * step` form applies only where an Apple routine is replaced; changing these would change today's sound. (Cost if wrong: none; bit identity holds.)
19. `TrackFXChain.process(lane:)` keeps working on track lanes (plan review I4, option chosen: keep it, not restrict it to the master lane): it also calls `reverbs[lane].acquire()` before the C++ lane call, and in reference mode runs `reverbs[lane].reference` (applyModulation + process) after the Swift delay, so the existing per-lane tests keep their meaning. Pass 3 itself uses only `processTracks`. (Cost if wrong: one extra call path, test-only in practice.)

## C API (Tasks 2a, 8 and 9 define it; later tasks use these names)

In `Sources/GroovyDSP/include/GroovyDSP.h`, ABI 17:

```c
/* ---- Reverbs (ABI 17, FX to C++ item 3) ---- */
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
typedef struct {
    int32_t type;
    int32_t hasParams;  /* 0: ReverbConfig.params == nil (nothing applied) */
    double mix, decay, size, predelay, damping, diffusion, lowCut, highCut, mod;
    double density, grain, pitch, spread, drive, inharm, tone, tension, bounce, modes;
} GDSPReverbParams;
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

GDSPReverb *gdsp_reverb_create(int32_t type, int32_t sampleRate);  /* NULL for OFF / unknown; rate clamped as gdsp_delay_create */
void gdsp_reverb_destroy(GDSPReverb *r);
int32_t gdsp_reverb_type(const GDSPReverb *r);
void gdsp_reverb_update(GDSPReverb *r, const GDSPReverbParams *p) GDSP_NONBLOCKING;   /* updateParams; ignores p of another type */
void gdsp_reverb_modulate(GDSPReverb *r, const double *modRow) GDSP_NONBLOCKING;      /* NULL = zeros */
void gdsp_reverb_process(GDSPReverb *r, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
void gdsp_reverb_reset(GDSPReverb *r);
int32_t gdsp_reverb_predelay_samples(const GDSPReverb *r, int32_t sampleRate);        /* FDN, else 0 */
void gdsp_reverb_probe(const GDSPReverb *r, GDSPReverbProbe *out);
float gdsp_reverb_spring_drive_makeup(float drive) GDSP_NONBLOCKING;                  /* pin */
int32_t gdsp_reverb_modal_ratios(int32_t preset, float out[12]);                      /* pin: count */
void gdsp_reverb_spring_rotation(float bounce, float out[3]);                         /* pin: rotDiag, rotFwd, rotBwd */
void gdsp_reverb_modal_bandpass(float center, float bandwidth, float sampleRate, float out[5]);  /* pin: b0 b1 b2 a1 a2 */

/* Lane wiring (Task 8), track lanes only, as the delay calls */
void gdsp_fx_adopt_reverb(GDSPTrackFX *fx, int32_t lane, GDSPReverb *unit,
                          const GDSPReverbParams *p) GDSP_NONBLOCKING;
void gdsp_fx_reverb_set_send(GDSPTrackFX *fx, int32_t lane, float target) GDSP_NONBLOCKING;
void gdsp_fx_reverb_settle(GDSPTrackFX *fx, int32_t lane);
void gdsp_fx_reverb_reset(GDSPTrackFX *fx, int32_t lane);
int32_t gdsp_fx_reverb_predelay(const GDSPTrackFX *fx, int32_t lane, int32_t sampleRate);
void gdsp_fx_reverb_probe(const GDSPTrackFX *fx, int32_t lane, GDSPReverbProbe *out);

/* Pass 3 (Task 9) */
typedef struct {
    int32_t frames, stepSamples, trackCount;   /* trackCount <= GDSP_MAX_TRACKS */
    float *const *left; float *const *right;   /* trackCount lane buffers, in place */
    float *masterL, *masterR;                  /* cleared, then the sum */
    const double *modBase; int32_t modStride, modRows;  /* ModOffsetTable FX rows; row t NULL when t >= modRows */
    GDSPHandle *voices;                        /* or NULL */
    const bool *sumMask; int32_t sumMaskCount; /* NULL, or false = rendered, not summed; t >= count sums */
    /* (GroovyDSP.h gains #include <stdbool.h>; Swift passes [Bool] storage as UnsafePointer<Bool>) */
    float *peaks;                              /* out: trackCount per-track peaks */
} GDSPFXTracksBlock;
void gdsp_fx_process_tracks(GDSPTrackFX *fx, const GDSPFXTracksBlock *b) GDSP_NONBLOCKING;
```

`gdsp_fx_knob_typed` / `gdsp_fx_modulated_typed` now answer reverb targets per `reverbType`.

---

### Task 1: Benchmark baseline with every reverb type

**Files:** Modify `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`.

**Interfaces:** Produces the baseline commit the Task 13 A/B builds against.

- [ ] **Step 1:** Add to the `wholeCallbackCPU` arguments, built like "Waveguide sends" (every track a Euclidean delay and a reverb, send open; that case already covers FDN): `"Waveguide Spring sends"` (type 2), `"Waveguide Diffusion sends"` (3), `"Waveguide Granular sends"` (4), `"Waveguide Plate sends"` (5), `"Waveguide Modal sends"` (6, preset 3 Cymbal, 12 modes), all at their `reverbParams` defaults; `"Waveguide reverbs modulated"` (FDN on tracks 0-1, Spring 2, Plate 3, Modal 4, Granular 5; one LFO at 2 Hz sine amount 0.3 bound to `rvMix`, `rvSize` on track 0, `rvTension` on 2, `rvTone` on 4, `rvDensity` on 5, so the glide, gain-ramp and Modal bank-ramp paths run). Document each in the case comment block.
- [ ] **Step 2:** Run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` once: every case prints `BENCH ... mean`.
- [ ] **Step 3:** Commit `test: benchmark cases for every reverb type`; note the hash under "Benchmark".

---

### Task 2a: Reverb frame in C++, params struct, knob rows, pins

**Files:**
- Create: `Sources/GroovyDSP/Reverb.h` (unit declarations per type, `Offsets`), `Sources/GroovyDSP/Reverb.cpp` (C API, dispatch; every type returns NULL from create until its task)
- Modify: `include/GroovyDSP.h` (reverb block minus lane wiring and pass 3), `GroovyDSP.cpp` (ABI 17), `TrackFX.cpp` (`knobTyped` reverb rows), `GroovyBox.xcodeproj`
- Create: `Sources/GroovyBox/DSP/ReverbParams.swift` (`extension GDSPReverbParams { init(type: Int, params: [String: Double]?) }`; `rv_modes` stays a Double, C++ saturates it, ruling 3)
- Modify tests: `GroovyDSPScaffoldTests.swift`, `GroovyDSPFoundationTests.swift` (ABI 17)
- Create tests: `Tests/GroovyBoxTests/ReverbFidelityTests.swift`, `Tests/GroovyBoxTests/Support/ReverbFidelity.swift`

**Interfaces:**
- Produces: the unit API above (create clamps the rate as `gdsp_delay_create`; update ignores a struct whose `type` differs from the unit's); `GDSPReverbParams(type:params:)` (missing key -> that type's Swift `?? default`; `hasParams = params != nil`); `gdsp::reverb` namespace with `Offsets` (every reverb offset field), one `<Type>Unit` struct and `create / destroy / update / modulate / process / reset / probe` per type, dispatched in `Reverb.cpp`.
- Test support `ReverbFidelity` (as `DelayFidelity`): `struct Block { var frames: Int; var params: [String: Double]?? = .none; var mod: [ModTarget: Double] = [:]; var reset = false }`; `renderSwift(type:sampleRate:_:input:)` (`ReverbProcessor.makeEffect`, `updateParams`, `applyModulation(FXModulation)` from a `ModOffsetTable` row, `process`, `reset`; also collects `debugSlews` / `debugRampedTargets` per block where the type has them); `renderCpp(...)` (the same through the C API, collecting `GDSPReverbProbe` per block); `longTail(type:params:seconds:)` (0.5 s input, then silence, blocks of 512); `defaults(type:)` (`TrackFXUIState` with `reverbType` set, `.reverbParams`). Reuse `TrackFXFidelity.input` / `compare`.

- [ ] **Step 1: Audit.** Run `grep -nE "vDSP|vv[a-z]+|cblas" Sources/GroovyBox/DSP/{FDN,Spring,Diffusion,Granular,Plate,Modal}Reverb.swift Sources/GroovyBox/DSP/{DSPCircularBuffer,BlockRamp,SlewedLength,ReverbEffect,FXSendGate}.swift`. Expected: only `import Accelerate`, `vDSP_vclr` in `CircularBuffer.clear`, and `FXSendGate`'s one-op calls (table above). Any other routine: before porting that reverb, replace it in Swift with a plain loop (same literals and order as the C++ will use), keep the old call behind a DEBUG `legacyAppleForTesting` seam, add a test printing `APPLESWAP <case> <dB>` for default, extreme and modulated cases, record the figures in this plan under the audit table, and put anything above -120 dB on the hand-check list with the figure.
- [ ] **Step 2: Write the failing tests** (suite "Reverb fidelity", frame):
  - `reverbModTargetIndicesPinned`: every `GDSP_MODTARGET_RV_*` equals its `ModTarget.index`; `GDSP_MODTARGET_COUNT == ModTarget.count`.
  - `typedKnobTableMatchesModTargetReverb`: each reverb target x `reverbType` -1...7: `gdsp_fx_knob_typed(target, 0, rt, ...) == 1` exactly when `knob(reverbType: rt) != nil`, equal lo / hi / curve, `stepped == (behaviour == .stepped)`; the delay rows and non-FX targets unchanged.
  - `typedModulatedMatchesSwiftReverb`: each reverb target x each type that has it x bases {lo, hi, mid, lo - 1, hi + 1, NaN, inf} x offsets {-1.5 ... 1.5 step 0.01, 0, 1e-9, -1e-9}: bit pattern equal to `modulated(_:by:reverbType:)`.
  - `paramsRoundTrip`: `GDSPReverbParams(type:params:)` of each type's `defaults` dict holds the dict's values; an empty dict holds each type's Swift defaults; `nil` gives `hasParams == 0`.
  - `createAndTypeGuards`: `gdsp_reverb_create(0, 44100)` and type 7 are NULL; `gdsp_reverb_update` with another type's struct leaves the unit's probe unchanged (checked from Task 2b on).
- [ ] **Step 3:** Run `swift test --filter ReverbFidelityTests`. Expected: build failure.
- [ ] **Step 4: Implement.** Knob rows copied from `ModTarget.knob(reverbType:)` (note `rvTone` 0...1 on Spring, 20...4000 curve 2 on Modal; `rvPitch` stepped; `rvSize` per type).
- [ ] **Step 5:** `xcodegen generate`; run `ReverbFidelityTests`, `GroovyDSP` suites, `DelayFidelityTests`, `TrackFXFidelityTests`. Expected: PASS.
- [ ] **Step 6:** Commit `feat: C++ reverb frame and typed reverb knobs`.

---

### Task 2b: FDN

**Files:** Create `Sources/GroovyDSP/ReverbFDN.cpp`; Modify `Reverb.cpp`, `Reverb.h`, `GroovyBox.xcodeproj`; Test `ReverbFidelityTests.swift`.

**Interfaces:** Consumes Task 2a. Produces type 1; probe slews (13, `debugSlews` order).

- [ ] **Step 1: Write the failing tests:**
  - `fdnDefaultsAndExtremes` (parameterised): defaults; three cases against `updateParams` on the Swift effect: the empty dict, `nil` params (a fresh unit, nothing applied) and each key missing alone; each knob at its clamp ends (size 0.1 / 3, predelay 0 / 100, decay 0.1 / 20, damping 0 / 1, diffusion 0 / 1, low cut 20 / 500, high cut 1000 / 20000, mix 0 / 1): 40 blocks of 512, `bitIdentical`, engaged.
  - `fdnModulation`: every FDN target (`rvMix`, `rvDecay`, `rvDamping`, `rvDiffusion`, `rvLowCut`, `rvHighCut`, `rvSize`, `rvPredelay`) moving per block, then all offsets back to 0 (trailing gain ramp and MIX glide): `bitIdentical`; probe slews equal `debugSlews` per block.
  - `fdnKnobTurnSnapsOrGlides`: an unmodulated size change with the slews settled (snap) and one 3 blocks after a size offset ends (glide): `bitIdentical`.
  - `fdnBlockSizes`: blocks of 1, 64, 221, 512, 4096 and one 10 000-frame call: `bitIdentical`.
  - `fdnResetAndLongTail`: reset mid-tail; decay 20, 10 s tail: `bitIdentical`, tail audible.
  - `fdnNaNFlush`: a block with NaN input, then normal input: `bitIdentical` (NaN on both sides in the NaN block), finite and engaged from the flush block (once `lossStates[0]` is poisoned, the next block flushes: block 16 at the defaults, block 29 at size 3 / pre-delay 100 ms).
  - `fdnAt96k`: rate 96 000 on both sides: `bitIdentical`.
  - `fdnPredelaySamples`: `gdsp_reverb_predelay_samples(r, 44100)` equals `FDNReverb.predelaySamples` for 20 dicts (predelay 0...100, NaN, inf).
  - `hostileParams` (FDN half): NaN / inf / huge / negative values for every FDN key: C++ finite where Swift traps, else `bitIdentical` (NaN included).
  - `unitDoesNotAllocate`: 100 blocks of update / modulate / process on an FDN unit under modulation: malloc counter 0.
- [ ] **Step 2:** Run `swift test --filter ReverbFidelityTests`. Expected: FAIL.
- [ ] **Step 3: Implement.** FDN is a line-for-line port of `FDNReverb` (the clamps, `cachedSize` / `cachedDecayS` / `cachedSampleRate`, snap rule, `lineSlews` / `tapSlews` / `preSlew`, `rampGains += gainStep` accumulation as written (ruling 18), the NaN guard, the Hadamard butterfly with `invSqrtN = 1 / sqrtf(8)`, `predelaySamples`).
- [ ] **Step 4:** `xcodegen generate`; run `ReverbFidelityTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: FDN reverb in C++`.

---

### Task 3: Spring

**Files:** Create `Sources/GroovyDSP/ReverbSpring.cpp`; Modify `Reverb.cpp`, `Reverb.h`, `GroovyBox.xcodeproj`, `Sources/GroovyBox/DSP/SpringReverb.swift` (DEBUG `rotationForTesting(bounce:)` only); Test `ReverbFidelityTests.swift`.

**Interfaces:** Produces type 2 (12 `CircBuf` of `Int(Float(len) * sr / 44100) * 3 + 4`); probe slews (12, `s * 4 + j`) and `rampedTargets`; `gdsp_reverb_spring_drive_makeup`, `gdsp_reverb_spring_rotation`.

- [ ] **Step 1: Write the failing tests:** `springDriveMakeupPinned` (bit-equal to `SpringReverb.driveMakeup` over drive 0.5...3 step 0.01 and NaN; exactly 1 at 1.2); `springRotationPinned` (a C++ test hook `gdsp_reverb_spring_rotation(bounce, out3)` returns rotDiag / rotFwd / rotBwd, bit-equal to the Swift values (a DEBUG `SpringReverb.rotationForTesting(bounce:)` computing them with the same fused sin / cos layout as `process`) over bounce 0...1 step 0.001); `springDefaultsAndExtremes` (tension 0 / 1, decay 0.5 / 8, bounce 0 / 1, tone 0 / 1, damping 0 / 1, drive 0.5 / 3, mix 0 / 1; plus three cases against `updateParams` on the Swift effect: the empty dict, `nil` params (a fresh unit) and each key missing alone); `springModulation` (`rvTension` glide with the stage step limit, `rvDecay`, `rvTone`, `rvDrive`, `rvBounce`, `rvDamping`, `rvMix` per block, then back to 0; probe slews and `rampedTargets` equal `debugSlews` / `debugRampedTargets` per block); `springKnobTurnSnapsOrGlides`; `springBlockSizes`; `springResetAndLongTail` (decay 8); `springNaNFlush`; `springAt96k`; `hostileParams` (Spring half). All `bitIdentical`, engaged.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** a line-for-line port of `SpringReverb` (`rawChainLength` summed in the Swift order, `groupDelayFactor`, the Rodrigues coefficients with `std::cos(theta)` and `std::sin(theta)` adjacent in one block (fused sin / cos rule), the five `Ramp`s and their lockstep `beginBlock` calls, the fresh-start ramp resets, per-sample `tanhf(monoIn * driveNow) * makeupNow`, the input HP using `hpStateR` as the previous input, the three springs in order 0, 1, 2).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Spring reverb in C++`.

---

### Task 4: Diffusion

**Files:** Create `Sources/GroovyDSP/ReverbDiffusion.cpp`; Modify `Reverb.cpp`, `Reverb.h`, `GroovyBox.xcodeproj`; Test `ReverbFidelityTests.swift`.

**Interfaces:** Produces type 3 (4 comb, 2 allpass and the decorrelator `CircBuf`s at the Swift capacities); probe slews (7).

- [ ] **Step 1: Write the failing tests:** `diffusionDefaultsAndExtremes` (size 0.2 / 2, decay 0.3 / 8, diffusion 0 / 1, damping 0 / 1, mod 0 / 1, low cut 20 / 500, high cut 1000 / 20000, mix 0 / 1, and size 2 with mod 1, where a comb read reaches length + 4; plus three cases against `updateParams` on the Swift effect: the empty dict, `nil` params (a fresh unit) and each key missing alone); `diffusionModulation` (every Diffusion target incl. `rvMod` and `rvSize` with MOD > 0, so the integer `sin` offsets land on gliding reads, then back to 0); `diffusionPhasesAfterReset` (reset mid-render: the four phases restart at 0, 0.25, 0.5, 0.75); `diffusionBlockSizes`; `diffusionResetAndLongTail`; `diffusionNaNFlush`; `diffusionAt96k`; `hostileParams` (Diffusion half). All `bitIdentical`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** the port of `DiffusionReverb` (per-comb `modPhases` advance and wrap, `Int(sinf(2 * kSwiftPi * phase) * modDepth)` truncation, `max(1, ...)` read clamps, `combDiff` sign rule, makeup 1.8, side 0.6).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Diffusion reverb in C++`.

---

### Task 5: Granular, with its grain decisions alone

**Files:** Create `Sources/GroovyDSP/ReverbGranular.cpp`; Modify `Reverb.cpp`, `Reverb.h`, `GroovyBox.xcodeproj`, `Sources/GroovyBox/DSP/GranularReverb.swift` (DEBUG `debugGrainState`, ruling 17); Test `ReverbFidelityTests.swift`.

**Interfaces:** Produces type 4 (two `CircBuf` of `Int(Float(sr) * 10.0) + 1`, allocated and touched at create; 16 grains inline in the unit); probe `rng`, `spawnCounter`, `activeMask`, `grainReadL/R`, `grainPhase`, `rampedTargets`. Swift: `GranularReverb.debugGrainState -> (rng: UInt32, spawnCounter: Int, active: [Bool], readL: [Float], readR: [Float], phase: [Float])` under `#if DEBUG`.

- [ ] **Step 1: Write the failing tests:**
  - `granularGrainStateAlone`: the same input to both sides, per block: C++ probe grain state bit-equal to `debugGrainState` (rng, spawn counter, active flags, read positions and phases of all 16 grains); run on silence, on the seeded noise input and on a -12 dBFS square (both sides asserted finite throughout), and assert the grain state sequence is identical across the three inputs (the decisions depend on the LCG, counters and params only, never on the input).
  - `granularDefaultsAndExtremes` (size 0.1 / 4, density 0 / 1, grain 20 / 500, decay 0.5 / 10, pitch -12 / 0 / 12, spread 0 / 1, mix 0 / 1; grain 500 with size 0.1, where `maxOffset` is small; plus three cases against `updateParams` on the Swift effect: the empty dict, `nil` params (a fresh unit) and each key missing alone); `granularModulation` (`rvDensity`, `rvDecay` ramps with `rampedTargets`, `rvGrain`, `rvPitch` stepped, `rvSize`, `rvSpread`, `rvMix`, then back to 0); `granularBlockSizes`; `granularResetAndLongTail` (decay 10; reset re-seeds the LCG to 1); `granularNaNFlush` (NaN input: both sides flush the feedback, clear the buffers and drop every grain after the block; grain state equal); `granularAt96k`; `hostileParams` (Granular half). All `bitIdentical`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** the port of `GranularReverb` (`nextRand` as `uint32_t` wrapping arithmetic and `float(rng >> 8) / float(1 << 24)`, first-free slot search defaulting to slot 0, the draw order offsetL, scatter, pan, jitter, `std::pow(2.0f, x)` written exactly so (M1) and `sqrtf` per spawn, the Hann window `0.5f - 0.5f * cosf(2 * kSwiftPi * phase)`, `phase += 1.0f / float(length)`, the deactivation rule, the HP feedback, the end-of-block NaN guard).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Granular reverb in C++`.

---

### Task 6: Plate

**Files:** Create `Sources/GroovyDSP/ReverbPlate.cpp`; Modify `Reverb.cpp`, `Reverb.h`, `GroovyBox.xcodeproj`; Test `ReverbFidelityTests.swift`.

**Interfaces:** Produces type 5 (4 input allpasses, two tanks of `Int(Float(4000) * 2.0 * sr / 44100) + 16`, two tank allpasses); probe slews (8) and `rampedTargets`.

- [ ] **Step 1: Write the failing tests:** `plateDefaultsAndExtremes` (size 0.3 / 2, decay 0.3 / 10, damping 0 / 1, diffusion 0 / 1, mod 0 / 1, low cut 20 / 500, mix 0 / 1; size 2 with mod 1, where the tank read clamps at capacity - 1; plus three cases against `updateParams` on the Swift effect: the empty dict, `nil` params (a fresh unit) and each key missing alone); `plateModulation` (every Plate target incl. `rvSize` glide with `rvMod` > 0, then back to 0; slews and `rampedTargets` per block); `plateKnobTurnSnapsOrGlides`; `plateBlockSizes`; `plateResetAndLongTail` (decay 10); `plateNaNFlush`; `plateAt96k`; `hostileParams` (Plate half). All `bitIdentical`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** the port of `PlateReverb` (`loopPeriod` sum order, the `tankFbRamp` fresh reset, `modInc = 0.8f / sr`, `Int(sinf(...) * modDepth)`, both tank-read clamp forms, the damping smoothing form, the tap reads crossed L / R).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Plate reverb in C++`.

---

### Task 7: Modal

**Files:** Create `Sources/GroovyDSP/ReverbModal.cpp`; Modify `Reverb.cpp`, `Reverb.h`, `GroovyBox.xcodeproj`, `Sources/GroovyBox/DSP/ModalReverb.swift` (DEBUG accessor `modeSetsForTesting` for the pin only), `Sources/GroovyBox/DSP/DSPFilters.swift` (DEBUG `BiquadFilter.coefficientsForTesting` only); Test `ReverbFidelityTests.swift`.

**Interfaces:** Produces type 6 (24 Swift-exact bandpass biquads and 12 mode gains inline in the unit, ruling 11); probe `modeCount`, `rampedTargets`; `gdsp_reverb_modal_ratios`, `gdsp_reverb_modal_bandpass`.

- [ ] **Step 1: Write the failing tests:**
  - `modalRatiosPinned`: for presets 0-4, `gdsp_reverb_modal_ratios` returns the count and bit-equal ratios of `ModalReverb.modeSetsForTesting`.
  - `modalBandpassPinned`: a C++ test hook `gdsp_reverb_modal_bandpass(center, bandwidth, sampleRate, out5)` returns b0 / b1 / b2 / a1 / a2, bit-equal to `BiquadFilter.bandpass` (a DEBUG coefficient accessor on `BiquadFilter`) for tone 20...4000 (every integer Hz) times every preset's ratios and stretch at inharm 0 and 1, with the q and bandwidth `rebuildBank` computes.
  - `modalEveryPreset` (presets 0-4 x tone 20 / 200 / 4000 x inharm 0 / 1 x decay 0.3 / 10 x damping 0 / 1 x drive 0.5 / 3).
  - `modalDefaultsAndExtremes`: the defaults, each knob at its clamp ends; plus three cases against `updateParams` on the Swift effect: the empty dict, `nil` params (a fresh unit) and each key missing alone.
  - `modalPresetSwitch`: presets 3 -> 0 -> 3 -> 1 by adoption mid-tail (12 -> 6 -> 12 modes: shrink resets the freed slots, growth starts new slots from zero state); probe `modeCount` per block.
  - `modalBankRampOddBlocks`: `rvTone`, `rvInharm`, `rvDecay`, `rvDamping` offsets per block on blocks of 1, 31, 32, 33, 100, 512, 1000 frames (the 32-sample rebuild chunks and the last-chunk landing), a preset change on a modulated block, and the trailing block after the offsets return to 0.
  - `modalDriveRamp` (`rvDrive` per block, `rampedTargets`); `modalKnobTurnRebuildsAtOnce`; `modalResetAndLongTail` (decay 10, preset 3); `modalNaNFlush` (the `nanProbe` guard); `modalAt96k`.
  - `hostileParams` (Modal half): `rv_modes` NaN / inf / 1e300 / -5 / 4.9: C++ finite with presets 0 / 4 saturated; compare with Swift only where `Int(_:)` is defined.
  All render comparisons `bitIdentical`, engaged.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** the port of `ModalReverb` (`rebuildBank` in the Swift order: `stretch`, `freq` with `swiftMin(..., sr * 0.45f)`, `q = swiftMax(kSwiftPi * freq * decayPerMode / 6.908f, 0.5f)`, the bandpass with `Const.nyquistSafety` 0.49 and `std::sin(w0)` / `std::cos(w0)` adjacent in one block (fused sin / cos rule), the later `alpha` with its own plain `std::sin(w0)`, `updateCoefficients` for existing slots and a fresh zero-state filter for new ones, `alpha`, `impulseMakeup`, `dampGain` via `powf`, `countNorm`; the ramp interpolation in double for tone / decay and float for inharm / damping; `driveNorm = tanhf(drv)` per sample; the limiter `tanhf(w * 1.087f) * 0.92f`).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Modal reverb in C++`.

---

### Task 8: Reverb stage and its send gate in the C++ lane

**Files:** Modify `Sources/GroovyDSP/TrackFX.h/.cpp` (lane: `GDSPReverb *reverb` borrowed, `gdsp::SendGate reverbGate`, `int64_t reverbFrames`; the shared gated-run helper of ruling 6), `include/GroovyDSP.h` (lane wiring block); Test: create `Tests/GroovyBoxTests/ReverbLaneFidelityTests.swift`.

**Interfaces:**
- Consumes Tasks 2a-7 and item 2's lane.
- Produces the lane wiring API. `gdsp_fx_adopt_reverb`: stores `unit` (NULL = none), then with `unit` and `p->hasParams`, `gdsp_reverb_update` (`ReverbProcessor.applyAdopted`). In `gdsp_fx_process_lane` on a track lane, after the delay stage: no unit or type 0 -> `reverbGate.settle()`; else `gdsp_reverb_modulate(unit, block->modRow)`, then the gated run, `reverbFrames += frames`. `gdsp_fx_reverb_predelay`: 0 with no unit, type 0 or target <= 0, else `gdsp_reverb_predelay_samples`. `gdsp_fx_create` inits every track lane's reverb gate (`GDSP_MAX_FRAMES`, sample rate); the master lane's stays inert.

- [ ] **Step 1: Write the failing tests** (harness: a Swift `FXProcessor` + `DelayProcessor` + `ReverbProcessor` lane against a `GDSPTrackFX` lane with the same configs, send targets and rows; every comparison `bitIdentical`):
  - `everyTypeOpenSend`: types 1-6 at defaults behind filter + crush + a Euclidean delay.
  - `typeSwitchKeepsGate`: 1 -> 4 -> 6 -> 0 -> 2 by adoption (fresh units) mid-tail; after 0 the gate settles.
  - `bypassOpenClose`: reverb send 1 -> 0 at block 3, 0 -> 1 at block 20, block sizes 64 / 221 / 1 / 4096, every type; tails ring while closed; `sendCurrent` equals the Swift `sendGain`.
  - `typeSwitchDuringGateRamp`: close, a type switch 100 samples into the ramp, reopen.
  - `oversizeCallsMatch`: one 10 000-frame call settled open (one unit call) and ramping (chunked), against `ReverbProcessor.process` on the same call.
  - `resetSettles`, `predelayFollowsSend` (closed target -> 0, as `ReverbProcessor.predelaySamples`), `masterLaneHasNoReverb`.
  - `laneWithReverbDoesNotAllocate`: 200 blocks across every type, target flipping every 7 blocks: malloc counter 0.
- [ ] **Step 2:** Run `swift test --filter ReverbLaneFidelityTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list, plus `static_assert(sizeof(gdsp::fx::Lane) <= 256)` in `TrackFX.h` (the compact-lane gotcha: a unit or scratch held by value would trip it).
- [ ] **Step 4:** Run `ReverbLaneFidelityTests`, `DelayLaneFidelityTests`, `DelayWiringCppTests`, `TrackFXFidelityTests`, `SendGateFidelityTests`. Expected: PASS (the shared gated-run helper must leave the delays bit identical).
- [ ] **Step 5:** Commit `feat: reverb stage and send gate in the C++ lane`.

---

### Task 9: Pass 3 as one C++ call

**Files:** Modify `Sources/GroovyDSP/TrackFX.cpp`, `include/GroovyDSP.h` (pass-3 block); Test: create `Tests/GroovyBoxTests/Pass3FidelityTests.swift`.

**Interfaces:** Produces `gdsp_fx_process_tracks` (ruling 7): zero `masterL/R[0..<frames]`; for `t` in `0..<min(trackCount, GDSP_MAX_TRACKS)`: `gdsp_fx_process_lane` on lane `t` with row `t < modRows ? modBase + t * modStride : NULL`, `stepSamples`, `voices`; `peaks[t]` = ruling 16 (4 or 8 independent accumulators); skip the sum when `sumMask && t < sumMaskCount && !sumMask[t]`; else `master[i] = lane[i] + master[i]` for L and R. NULL buffers, `frames <= 0`: no-op.

- [ ] **Step 1: Write the failing tests** (the Swift side is today's pass-3 loop body copied into the test as `swiftPass3`, over Swift `FXState` / `DelayProcessor` / `ReverbProcessor` lanes with `vDSP_maxmgv` and `vDSP_vadd`):
  - `processTracksMatchesSwiftPass3`: six lanes with filter / crush / stutter / delay / reverb mixes, per-block rows, 60 blocks: master L / R, every lane buffer and every peak `bitIdentical`; trackCount 4 and 6; `modRows` 3 (rows of lanes 3-5 NULL on both sides).
  - `sumMaskKeepsTailsOut`: sumMask nil, `[true, false, true, false, true, true]` and a 3-entry mask, with a ringing reverb on a masked track: the masked lane buffer carries its tail, the master equals the Swift sum without it.
  - `peaksIgnoreNaN`: a NaN block on one lane: that lane's peak is the max of its finite samples (documented meter difference, ruling 16), others equal `vDSP_maxmgv`.
  - `processTracksDoesNotAllocate`: 200 blocks: malloc counter 0.
- [ ] **Step 2:** Run `swift test --filter Pass3FidelityTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: pass 3 as one C++ call over all track lanes`.

---

### Task 10: `TrackReverb`, `TrackBuffers` and `processTracks` in Swift, with the reference path

**Files:**
- Create: `Sources/GroovyBox/Sequencer/TrackReverb.swift`, `Sources/GroovyBox/Sequencer/TrackBuffers.swift`
- Modify: `Sources/GroovyBox/Sequencer/TrackFXChain.swift`, `GroovyBox.xcodeproj`
- Test: `Tests/GroovyBoxTests/TrackFXChainTests.swift`

**Interfaces:**
- Produces:
  - `final class ReverbUnit` (`let handle: OpaquePointer`, `let type: Int`, `init?(type:sampleRate:)`, deinit destroys).
  - `final class TrackReverb` (one per track lane, owned by the chain), modelled on `TrackDelay`: `struct Config { var params: GDSPReverbParams; var unit: ReverbUnit?; var dict: [String: Double]? }`; `configure(type:params:sendOpen:)`, `updateType(_:sampleRate:)`, `updateParams(_:)` with `ReverbProcessor`'s publish rules; `setSendOpen(_:)` -> `gdsp_fx_reverb_set_send`; `type`, `sendTarget`, `sendGain`, `predelaySamples` (quiescent: `gdsp_fx_reverb_predelay(..., sampleRate)`, or the reference's); `adoptPending()`, `settle()`, `reset()`; audio side `acquire()` -> `gdsp_fx_adopt_reverb` on a new slot, in place; `setReference(_:)` (Swift `ReverbProcessor`, ruling 10); `probe() -> GDSPReverbProbe`; DEBUG accessors `adoptedTypeForTesting`, `latestParamsForTesting`, `adoptedParamsForTesting`, `adoptedCParamsForTesting`, `adoptedUnitForTesting`, `latestUnitForTesting`, `publishCountForTesting`. `deinit` adopts NULL into its lane.
  - `final class TrackBuffers: @unchecked Sendable` (ruling 8): `init(tracks: Int, capacity: Int)` (one `allocate` of `2 * tracks * capacity` floats then `initialize(repeating: 0)`, no calloc; deinitialized and freed in deinit); `tracks`, `capacity`; `left(_ t: Int) -> UnsafeMutableBufferPointer<Float>`, `right(_:)`; `leftTable` / `rightTable: UnsafePointer<UnsafeMutablePointer<Float>?>` (C pointer tables built at init); `copy(track:frames:) -> (l: [Float], r: [Float])` (tests, allocates).
  - `TrackFXChain`: `let reverbs: [TrackReverb]`; `referenceMode` also toggles the reverbs' references; `clearTails()` also resets every reverb; `reverbProbe(lane:) -> GDSPReverbProbe`; `process(lane:...)` on a track lane also acquires `reverbs[lane]` and, in reference mode, runs its Swift reference after the delay (ruling 19); and `processTracks(_ buffers: TrackBuffers, trackCount: Int, masterL: inout [Float], masterR: inout [Float], frames: Int, stepSamples: Int, modTable: ModOffsetTable, voices: StreamingVoices?, sumMask: [Bool]?, meter: MeterState)`: frames clamped to `min(frames, buffers.capacity, masterL.count, masterR.count)` and trackCount to `min(trackCount, buffers.tracks, GDSP_MAX_TRACKS)`; C++ path = `acquire()` on every track lane's delay and reverb, fill `GDSPFXTracksBlock` (peaks into a chain-owned `UnsafeMutablePointer<Float>` of `GDSP_MAX_TRACKS`, `sumMask` via `withUnsafeBufferPointer`), one `gdsp_fx_process_tracks`, then `meter.writePeak(index: t, value: peaks[t])`; reference path = today's pass-3 body verbatim through the chain's two reference scratch arrays (ruling 10: allocated when `referenceMode` turns on, at the capacity `processTracks` is first given or `GDSP_MAX_FRAMES`, whichever is larger; lane copied in, Swift chain, copied back; peaks and `vDSP_vadd` on the lane pointers).
- [ ] **Step 1: Write the failing tests:** `reverbConfigRoundTrip`; `referenceAndCppReverbsAgree` (two chains, one in reference mode, same configures, send flips and rows over 60 blocks, all six types: `bitIdentical`; reference `reverbProbe(lane:).processedFrames == 0`); `processTracksReferenceAgrees` (the same through `processTracks` on both chains with `TrackBuffers`, sumMask nil and masked: master, lanes and meter peaks `bitIdentical`); `unitFreedOnWriterSide` (publish Granular, render, publish Modal: a `weak` reference to the Granular `ReverbUnit` is non-nil after the block that adopts Modal and the lane probe already reports type 6; nil after later publishes overwrite its slots); `trackBuffersStable` (pointer tables equal `left(t).baseAddress` / `right(t).baseAddress`, zeroed at init, capacity `GDSP_MAX_FRAMES`); `processLaneRunsReverb` (`process(lane:)` on a track lane with a reverb: C++ and reference chains `bitIdentical`, the reverb engaged); `processTracksClamps` (frames above capacity or the master length, trackCount above `buffers.tracks`: no overrun, only the clamped range written).
- [ ] **Step 2:** Run `swift test --filter TrackFXChainTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list. Static lazies the callback reads are touched in `SequencerEngine.warmAudioThreadGlobals()`.
- [ ] **Step 4:** `xcodegen generate`; run `TrackFXChainTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: Swift TrackReverb and pass 3 over TrackBuffers`.

---

### Task 11a: Track accumulators in `TrackBuffers` (refactor, no behaviour change)

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (`trackBufL/R: inout [[Float]]` -> `trackBuffers: TrackBuffers` in `sequencerRender`, the chunk functions and `chunkCap`, which now also includes `trackBuffers.capacity`; pass 2 clears and adds through the buffer pointers; pass 3 stays per-lane Swift glue: `fxChain.process(lane:)` through a pointer overload, the Swift `ReverbProcessor` through the chain's preallocated scratch pair (copy in, process, copy back, exact), `vDSP_maxmgv` and `vDSP_vadd` on the lane pointers), `SequencerEngine.swift` (`trackBufL/R` -> one `let trackBuffers = TrackBuffers(tracks: Const.tracks.count, capacity: Int(GDSP_MAX_FRAMES))`; the track-buffer test accessor near line 1018), `Export/OfflineRender.swift` (its own `TrackBuffers`; stems read `left(t)` / `right(t)`), `TrackFXChain.swift` (the pointer overload of `process(lane:)`; the scratch pair allocated at init)
- Migrate tests (behaviour unchanged): `AudioThreadSafetyTests`, `PipelineTests`, `SumMaskTests`, `SyncedLFOGridTests`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`

- [ ] **Step 1:** Implement the Files list and migrate the tests.
- [ ] **Step 2:** `swift build` (no new warnings), then `swift test`. Expected: full suite PASS, every hash suite of Global Constraints unchanged, `AudioThreadSafetyTests` at zero.
- [ ] **Step 3:** Commit `refactor: track accumulators in TrackBuffers`.

---

### Task 11b: Wire reverbs and the pass-3 call into the engine, callback and export

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (drop `trackReverbs:`; pass 3 is one `fxChain.processTracks(...)`; the 11a per-lane glue goes), `SequencerEngine.swift` (`trackReverbs` -> `fxChain.reverbs`; `settleFXSends`, `clearAllFXBypass`, `setTrackReverb`, `clearFXTails`, `testReverbProcessors: [TrackReverb]`), `Export/ExportSnapshot.swift` (no `trackReverbs`; the snapshot chain's reverbs configured after `referenceMode`, then `adoptPending`, `settle`), `Export/OfflineRender.swift` (RING OUT pre-delay from `fxChain.reverbs[t].predelaySamples`), `TrackFXChain.swift` (the 11a scratch pair now serves only the reference path, ruling 10)
- Migrate tests (behaviour unchanged): `AudioThreadSafetyTests`, `ConcurrentEditStressTests`, `ExportSnapshotTests`, `FXBypassTests`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`; `adoptedEffectForTesting is FDNReverb` -> `adoptedTypeForTesting == 1`. Tests that build a Swift reverb directly stay (the reference).
- Test: create `Tests/GroovyBoxTests/ReverbWiringCppTests.swift`

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `EngineRig`): `liveReverbsMatchReference` (a different reverb type on each of six tracks, delays on three, LFOs on `rvMix`, `rvSize`, `rvTension`, `rvTone`, `rvDensity`; one rig in reference mode; 300 callbacks of 512 with a type switch at 60, a lane bypass at 100 / 160, a Modal preset change at 200: audible, `bitIdentical`, non-vacuity per Global Constraints); `exportLeavesLiveReverbsAlone` (an export with RING OUT mid-play: the next live callback equals a twin rig's that did not export); `clearFXTailsSilencesReverbs` (after `clearFXTails`, 4096 frames of silence input give silence on every lane); `ringOutHoldUsesCppPredelay` (FDN predelay 80 on a track: the hold includes `Int(80 * 44100 / 1000)` with the send open and not with the lane bypassed, equal to the reference snapshot's).
- [ ] **Step 2:** Run `swift test --filter ReverbWiringCppTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Files list and migrate the tests.
- [ ] **Step 4:** `swift build` (no new warnings), then `swift test`. Expected: full suite PASS. A moved hash: do not re-record; Task 12 measures it.
- [ ] **Step 5:** Commit `feat: reverbs and pass 3 run in C++`.

---

### Task 12: Whole-app proof and zero allocations from the first block

**Files:** Modify `Tests/GroovyBoxTests/TrackFXPipelineIdentityTests.swift`, `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`.

- [ ] **Step 1: Write the tests.** In `TrackFXPipelineIdentityTests` (its `both` helper extended with the reverb non-vacuity checks): `reverbsEverywhere` (each reverb type on a track, every delay type on some track, crush / stutter on two lanes, LFOs on every reverb type's size / tension / tone / density target and `rvMix`, a trigger envelope routed to `rvDecay`, BPM 97, LOOP x2, RING OUT; mix and stems), `bypassedReverbLanes` (two lanes bypassed, tails ring out), `songWithReverbs` (a two-row song switching patterns while tails ring), `bpmChangeLiveWithReverbs` (an `EngineRig` pair, one in reference mode: `setBPM(120 -> 97)` at callback 80 with a synced Euclidean delay feeding a reverb on the same track and a synced LFO on `rvMix`; `bitIdentical` across the change, non-vacuity as above). Each: audible, `bitIdentical` against `referenceMode` (print the peak difference anyway), differs from the reverbs-off render. In `AudioThreadSafetyTests`, each counted from the **first** callback of a fresh engine (no warm-up callback before the counter starts): `reverbsEverywhereNoAlloc` (300 callbacks), `reverbTypeFlurryNoAlloc` (a type publish between every block through 0...6 and back, and three params publishes between two blocks), `modalPresetFlurryNoAlloc`, `reverbResetFirstBlockNoAlloc`, `stemExportWithReverbsNoAlloc`, `pass3FirstBlockNoAlloc` (a fresh engine with all six types published before its first block).
- [ ] **Step 2:** Run both suites. Expected: PASS; a failure is a bug in Tasks 2a-11b, fixed there.
- [ ] **Step 3:** Run every hash suite of Global Constraints. Expected: unchanged (ruling 15). If one moved: prove the case `bitIdentical` through `referenceMode`, re-record, list `<suite>.<test>: <measured dB>` in the commit body.
- [ ] **Step 4:** Commit `test: whole-app and allocation proof for the C++ reverbs`.

---

### Task 13: Docs, interleaved benchmark, verification

**Files:** Modify `docs/engines/REVERB_EFFECTS.md` (each type runs in `Sources/GroovyDSP/Reverb*.cpp`; the Swift classes are the reference until item 4; the protocol section names `GDSPReverbParams`, `ReverbUnit`, `TrackReverb`), `docs/engines/TRACK_FX.md` (REVERB in the C++ lane; pass 3 one call), `docs/engines/MODULATION.md` (reverb knob laws now in the C++ typed table, pinned to `ModTarget`), `CLAUDE.md` (pipeline: pass 3 is `gdsp_fx_process_tracks` over `TrackBuffers`, the "all DSP uses vDSP" line corrected; GroovyDSP Structure: a Reverbs bullet; UI-to-audio paragraph: reverb configs published as `GDSPReverbParams` + `ReverbUnit`), `docs/testing.md` (rows for `ReverbFidelityTests`, `ReverbLaneFidelityTests`, `Pass3FidelityTests`, `ReverbWiringCppTests`, the new identity and allocation cases), `Sources/GroovyBox/DSP/FXSendGate.swift` doc comment (reverb side moved), `docs/plans/2026-12-09-fx-to-cpp-design.md` "VST3 notes" (one bullet: the reverbs call libm per sample (Diffusion and Plate `sinf` truncated to integer read offsets, so a one-ulp libm difference moves a read; Spring and Modal `tanhf`; Granular `cosf` and `pow(2, x)`, which Darwin's optimiser may lower to `exp2f`; Spring's rotation and Modal's bandpass take sin and cos of one value, which LLVM fuses into `__sincosf_stret` on Darwin, one ulp off separate `sinf` / `cosf` in about 1.3% of arguments, so a Windows build without that fusion differs): golden tests for these on Windows before trusting the port there), this plan ("Benchmark", and the audit table if Task 2a found anything).

- [ ] **Step 1:** Docs as listed.
- [ ] **Step 2: Interleaved A/B.** Build the Task 1 commit and the item head in two scratch worktrees (release); run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` A, B, A, B, A, B on an idle machine. Fill the table (median of the three means per case, change, head slower in n/3). Expected: reverb cases at or below baseline; no case slower in 3/3 by more than its run-to-run spread. A case with no reverb slower in 3/3: rebuild both sides with a layout-only change and rerun it alone over at least 5 interleaved pairs (`GROOVY_BENCH_ONLY`) before calling it a cost; a real rise is a bug to fix before finishing.
- [ ] **Step 3:** Run the `groovy-verify` skill against the loop branch. Expected: `VERIFY: GREEN`.
- [ ] **Step 4:** Commit `docs: reverbs and pass 3 run in C++` with the A/B summary and any re-recorded hash with its measured difference.

## Hand-check list

Empty unless Task 2a's audit finds an Apple routine whose swap measures above -120 dB (then: the case and its figure). Item 2's entries (Pitch-Shift delay, Modal reverb and Per-Band delay with bypass / send toggles; a full mix through Tape, Transformer and Valve with a bypass toggle) stay on the batch list.

## Benchmark

(Task 1 records the baseline commit; Task 13 fills the interleaved table: Case | Baseline (ms) | Head (ms) | Change | Head slower in.)

Baseline commit: `f90b9a5` (Task 1). One release run there (2026-12-10, `GROOVY_BENCH=1`, all cases), means in ms, for orientation only (the A/B in Task 13 is the measure): Waveguide sends 0.845, sends switching 0.874, PerBand sends 0.885, PITCH sends 0.878, BBD sends 0.869, WG sends 0.838, delays modulated 0.842, crush stutter 0.604, Spring sends 1.074, Diffusion sends 1.047, Granular sends 0.829, Plate sends 0.811, Modal sends 1.085, reverbs modulated 1.121; Waveguide 0.617, all filters 1.138, envelopes 1.141. In that run "Scanned heavy" (no reverb change, mean 1.496 ms) failed its CPU-max check once (thread CPU max 42% of the budget, wall max 15.7 ms against p99 1.76 ms: a single preemption spike); every other case passed.

Interleaved A/B (Task 13, 2026-12-10): baseline `f90b9a5` (A) against the item head `6612927` (B), both built `-c release -Xswiftc -enable-testing` with `GROOVY_BENCH=1` set for build and test, in two scratch worktrees; `--filter StreamingBenchmark` run A, B, A, B, A, B on an otherwise idle machine (each run about 20 min). Median of the three means per case; "Head slower in" counts the interleaved pairs where B's mean was above A's.

| Case | Baseline (ms) | Head (ms) | Change | Head slower in |
|---|---|---|---|---|
| Waveguide | 0.592 | 0.527 | -11.0% | 0/3 |
| PitchSweepDrum | 0.652 | 0.566 | -13.2% | 0/3 |
| DualOscNoise | 0.817 | 0.726 | -11.1% | 0/3 |
| MetallicPartials | 0.580 | 0.537 | -7.4% | 0/3 |
| MetallicPartials heavy | 1.194 | 1.121 | -6.1% | 0/3 |
| LayeredTransient | 0.702 | 0.612 | -12.7% | 0/3 |
| KarplusStrong | 1.220 | 1.137 | -6.8% | 0/3 |
| Modal | 0.571 | 0.505 | -11.6% | 0/3 |
| Modal heavy | 0.857 | 0.790 | -7.8% | 0/3 |
| FM2Op | 0.638 | 0.570 | -10.7% | 0/3 |
| FM4Op | 1.272 | 1.193 | -6.2% | 0/3 |
| FM4Op heavy | 1.580 | 1.543 | -2.3% | 0/3 |
| PhaseDist | 0.978 | 0.901 | -7.9% | 0/3 |
| VOSIM | 0.574 | 0.509 | -11.3% | 0/3 |
| VOSIM heavy | 0.796 | 0.762 | -4.3% | 0/3 |
| Pulsar | 0.426 | 0.376 | -11.9% | 0/3 |
| Stochastic | 0.371 | 0.308 | -17.0% | 0/3 |
| Scanned | 0.517 | 0.431 | -16.6% | 0/3 |
| Scanned heavy | 1.493 | 1.370 | -8.2% | 0/3 |
| QuindarTone | 0.468 | 0.401 | -14.3% | 0/3 |
| Waveguide all filters | 1.139 | 1.070 | -6.0% | 0/3 |
| Waveguide all ladders | 1.809 | 1.799 | -0.6% | 1/3 |
| Waveguide ladders switching | 1.573 | 1.508 | -4.2% | 0/3 |
| Waveguide all screams | 1.658 | 1.596 | -3.8% | 1/3 |
| Waveguide screams switching | 1.690 | 1.624 | -3.9% | 0/3 |
| Waveguide all screams top | 1.850 | 1.787 | -3.4% | 0/3 |
| Waveguide screams switching top | 1.873 | 1.809 | -3.4% | 1/3 |
| Waveguide all ladders top | 1.974 | 1.928 | -2.3% | 0/3 |
| Waveguide ladders switching top | 1.705 | 1.616 | -5.2% | 0/3 |
| Waveguide all filters steady | 1.028 | 0.963 | -6.3% | 0/3 |
| Waveguide all ladders steady | 1.698 | 1.677 | -1.2% | 0/3 |
| Waveguide all screams steady | 1.512 | 1.447 | -4.3% | 0/3 |
| Waveguide sends | 0.837 | 0.637 | -23.9% | 0/3 |
| Waveguide sends switching | 0.841 | 0.644 | -23.4% | 0/3 |
| Waveguide PerBand sends | 0.872 | 0.652 | -25.2% | 0/3 |
| Waveguide PITCH sends | 0.880 | 0.638 | -27.4% | 0/3 |
| Waveguide BBD sends | 0.878 | 0.659 | -24.9% | 0/3 |
| Waveguide WG sends | 0.839 | 0.634 | -24.4% | 0/3 |
| Waveguide delays modulated | 0.843 | 0.637 | -24.4% | 0/3 |
| Waveguide envelopes | 1.142 | 1.077 | -5.7% | 0/3 |
| Waveguide crush stutter | 0.605 | 0.541 | -10.6% | 0/3 |
| Waveguide Spring sends | 1.032 | 0.643 | -37.7% | 0/3 |
| Waveguide Diffusion sends | 1.042 | 0.662 | -36.5% | 0/3 |
| Waveguide Granular sends | 0.829 | 0.683 | -17.6% | 0/3 |
| Waveguide Plate sends | 0.816 | 0.613 | -24.9% | 0/3 |
| Waveguide Modal sends | 1.087 | 0.688 | -36.7% | 0/3 |
| Waveguide reverbs modulated | 1.112 | 0.675 | -39.3% | 0/3 |
mean change -13.32%, median -10.68%

Every case is faster on the head, none slower in more than 1/3 pairs. The reverb cases drop 18-39% (Spring, Diffusion, Modal and the modulated case about 37-39%; Granular 18%). The engine-only and filter cases also drop 1-17%: every benchmark case carries the typical FX (an FDN reverb on two tracks, `StreamingBenchmarkTests` "Typical FX"), so they too lose the Swift reverb and the per-lane Swift pass 3. No case needed the layout-only rebuild check. Every run passed (no CPU-max failure this time).

Release fidelity (`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ReleaseFidelity`, head): PASS, 2 tests / 6 cases; all 27 `RELEASE FIDELITY` lines show 0 differing blocks and samples (Modal 19 905 blocks, Spring 4004, Plate / Granular / FDN / Diffusion 3000 each, at 44.1, 48 and 96 kHz; Per-Band delay 2, 3 and 4 bands bad 0).
