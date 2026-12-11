# FX to C++ 4/4: the master bus, and pass 4 as one C++ call -- plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task by task, with a task reviewer per task on the **Fable** model and a whole-branch review on Fable at the end. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the six master stages (Compressor with its NY parallel mix, Tape, Transformer, Valve with its 4x waveshaper oversampler, Console Bus, Limiter), the master bus hand-off (params, bypass, reset generations, chain rebuild) and the soft clip run in C++, proven bit identical to the Swift reference, and pass 4 of the render callback (master lane FILTER -> CRUSH -> STUTTER, the chain, the soft clip, the master peaks, the copy to the device buffers) becomes one C++ call.

**Architecture:** as items 2 and 3: the whole chain's stages live in one C++ unit (`GDSPMasterUnit`, the stages in chain order, switch-dispatched on the stage type, all storage allocated at create) built off the audio thread whenever the Swift `MasterBusChain`'s effects are replaced, owned by a Swift `MasterChainUnit` class held in the `MasterBusChain.Config` `TripleBuffer` slot, so it is freed on the writer's thread. A persistent C++ `GDSPMasterBus` (one per `MasterBusChain`) holds the adoption state and ports `applyAdopted` (params, bypass, reset generations, new chain). The published params become a flat `GDSPMasterParams` with a presence mask, built on the writer at every publish. Pass 4 is `gdsp_master_process`. First, in Swift, the two Apple routines in the master path that C++ cannot reproduce (the soft clip's `vvtanhf`, the compressor's fused `vDSP_vsma`) are replaced by plain loops shared with C++, measured and the moved hashes re-recorded once; from then on every comparison is bit identical. The Swift effects stay as the reference (ruling 19) behind `MasterBusChain.referenceMode`.

**Tech Stack:** C++20 (GroovyDSP, C API), Swift 6, Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-12-09-fx-to-cpp-design.md` (item 4; "Proof", "Apple routines the C++ cannot match (user decision, 2026-12-10)" incl. the tanh bullet, "Shape", "VST3 notes", "Constraints"). Template and patterns: item 3's plan `docs/plans/2026-12-10-fx-to-cpp-3-plan.md` and item 2's (`docs/plans/2026-12-10-fx-to-cpp-2-plan.md`, "As built: portable send gate", `legacyGateDifference`); code `Sources/GroovyDSP/{TrackFX,Reverb*,SendGate}.{h,cpp}`, `DelayCore.h`, `DSPCore.h`; `Sources/GroovyBox/Sequencer/{TrackFXChain,TrackReverb,TrackBuffers}.swift`; tests `ReverbFidelityTests`, `Pass3FidelityTests`, `TrackFXPipelineIdentityTests`, `HandoffIdentityTests.legacyGateDifference`, `Support/{TrackFXFidelity,ReverbFidelity}.swift`, `Tests/GroovyBoxBench/ReleaseFidelityTests.swift`. Done when: `TODO.md` Loop queue "FX to C++ 4/4".

## Open question for the user

None. Every open point is a ruling below (the Swift references after item 4: ruling 19, settled by the CLAUDE.md layer rule).

## Global Constraints

- CLAUDE.md C++ rules: `-ffp-contract=off`, no exceptions / RTTI, every audio-thread function `GDSP_NONBLOCKING` (repeated on out-of-line definitions), setup functions unmarked, all storage allocated at create, no allocation / lock / ObjC on the audio thread. Switch dispatch on the stage type; no unions, virtual calls or function pointers (the Valve oversampler's curve is a template parameter or an inlined lambda).
- No Apple API in `Sources/GroovyDSP` (portable C++20).
- Swift float maths to mirror exactly (items 2 and 3): `Float.pi` is `gdsp::kSwiftPi`; Swift `min` / `max` are `swiftMin` / `swiftMax` with the same argument order (`max(0.5, min(4.0, v))` is `swiftMax(0.5, swiftMin(4.0, v))`, so NaN maps as in Swift); Swift `Int(x)` truncates (`swiftInt`); literal expressions keep Swift's left-to-right order and types (`xform_hp`, `bus_air_freq`, `bus_air_gain` are `Double` fields, converted with `Float(...)` where Swift converts). Every libm call on a Float uses the float overload with float arguments. Float literals are `f` literals; if a value is off by one ulp, check the literal's rounding first (`float(6.908)` against `6.908f`: Swift's Float literals pass through Double on arm64), then the compiler rewrites below.
- **Darwin libm rewrites** (CLAUDE.md gotcha): write the C++ in the same form as the Swift so clang makes the same rewrite as swiftc. In the master path: `pow(10, x)` (compressor makeup and gain, limiter ceiling / drive / gain, the `peak` and `highShelf` biquads' `A`) is written `std::pow(10.0f, x)` (LLVM may lower it to `__exp10f` on Darwin, on both sides); `exp2((bias - 0.5) * 5.0)` is `std::exp2(...)`; `powf(mu / 100.0, 0.25)` stays `std::pow(mu / 100.0f, 0.25f)`. **Fused sin / cos**: every `BiquadFilter` factory takes `sin(w0)` and `cos(w0)` in one straight-line block (Tape's head-bump `peak` and its high-passes, Transformer's high-pass and bandpass, Valve's high-passes, Console's `highShelf`), which LLVM fuses into `__sincosf_stret`; the shared C++ factories (ruling 12) keep `std::sin(w0)` / `std::cos(w0)` adjacent in one block and are pinned by coefficient tests (Task 3). Tape's four per-sample `sin` calls take four different arguments (no fusion).
- **Bar: bit identical to the Swift reference everywhere** (item 2 "As built" ruling, CLAUDE.md gotcha): the Tape / Transformer / Valve 20-30 Hz float32 high-passes turn a last-bit difference into about -80 dB, so -120 dB is no fallback for C++ against Swift. Every comparison in Tasks 3-15 is `bitIdentical`. A difference is a bug, not a tolerance to raise; if a bar truly cannot be met, the item becomes `[?]` for the user's ear.
- **Apple routines** (user decision 2026-12-10): every vDSP / vForce routine in the master path that is more than one IEEE operation per element is replaced in Swift by a plain loop written identically in C++ (ramps, if any, `start + Float(i) * step`; clamps as explicit comparisons; no libm in the portable primitive), measured against the old Swift through a DEBUG legacy seam, figures recorded here, anything above -120 dB on the hand-check list; the loop does not stop for it. The audit below names the swaps; Task 2 does them all before any port.
- Hashes (`CleanupRenderIdentityTests`, `HandoffIdentityTests`, `VelocityIdentityTests`, `FMBitIdentityTests`, `StreamedIdentityGuardTests`, `TrackLengthIdentityTests`, `ModulationGoldenTests`, `FilterSteadyIdentityTests`, plus any hash in `OfflineRenderTests`, `BackgroundExportTests`, `PatternPresetTests`, `SongPresetTests`) are tripwires. Those whose render reaches the mix or stems soft clip move once, in Task 2 (ruling 18), each re-recorded with its measured legacy difference named in the commit body and pinned by `HandoffIdentityTests.legacyMasterDifference`. After Task 2 no hash may move: a moved hash is a bug until a test shows the case bit identical through `referenceMode`.
- Zero allocations and frees on the render thread **from the first block** of a fresh engine or chain, including chain rebuilds, bypass and reset flurries, a preset load, an export and a stem export (`AudioThreadSafetyTests`).
- The done-when's discontinuities on the master: "type switch" is a chain rebuild (`install`, transport start, preset load) and the Tape speed / Transformer core / Valve tube switches; "bypass" and "reset" are the per-stage bypass and the reset on un-bypass; "BPM change" reaches pass 4 through the master lane's stutter grid (Tasks 11 and 14); the master has no send gate, so "gate" has no master case (the track gates are item 2 and 3's).
- Hot state stays compact (CLAUDE.md gotcha "Large scratch inline in a hot per-lane struct"): `GDSPMasterBus` holds a unit pointer and the small adoption arrays; Tape's delay lines live on the heap in the unit, allocated and touched at create.
- CPU: judge only from an interleaved A/B (CLAUDE.md gotcha). Release `StreamingBenchmark` means must not rise against the Task 1 baseline; a case slower in 3/3 gets the layout-only rebuild check (`GROOVY_BENCH_ONLY`) before it is called a cost. The release fidelity tripwire (`ReleaseFidelity`) must report 0 differing samples.
- Swift Testing; never render with unseeded randomness; render tests assert audibility before comparing; every two-sided stage comparison asserts the stage engaged (output differs from the input by more than -40 dB at that setting, or for the Limiter and the Compressor a non-zero gain reduction). Test callbacks are at most 512 frames (`rig.render(samples:frames:)`); stage-level tests may call one stage with larger blocks through the C API.
- Two-pipeline comparisons (C++ against `referenceMode`) prove non-vacuity: the reference side's C++ chain never ran (`masterBusChain.busProbe().processedFrames == 0`) while the C++ side's did, and the render differs from the same case with the analog stages bypassed. Set master params through the engine's setters (`setDynamicsParams`, `setAnalogParams`), never only on an effect.
- New `.cpp` / `.h` / `.swift` files: `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same task.
- Commit prefixes `feat:` / `test:` / `refactor:` / `docs:`; first line under 70 chars; no emojis; the session's Co-Authored-By / Claude-Session trailer.

## Apple routine and libm audit (2026-12-10, every master stage, the oversampler, the soft clip and pass 4)

| Code | Apple vector routines | libm calls (Float unless noted) |
|---|---|---|
| Soft clip (`SequencerCallback` pass 4) | **`vvtanhf`** (vForce; measured 2026-12-10 against `tanhf`: differs in 9.8% of 1M samples by 1 ulp; max error 2.7 ulp against double `tanh`): **swap** (ruling 9). `vDSP_vsmul` by 0.98 (one IEEE multiply, measured exact) | none after the swap |
| Stems soft clip (`OfflineRender.record`) | none (scalar libm `tanh` per sample, not on the audio thread) | `tanhf`: switches to the portable tanh with the mix (ruling 9) |
| `BusCompressor` | `vDSP_mmov` (copy, exact), `vDSP_vsmul` (exact), **`vDSP_vsma`** in the NY parallel mix (measured: differs from `a * b + c` in 20.4% of 1M elements, a fused multiply-add): **swap** (ruling 10). Only when `comp_mix < 0.999` | `expf` (block), `log10f` and `powf(10, x)` per sample, `powf(10, x)` per block |
| `BusLimiter` | none (`import Accelerate` unused) | `expf` (block), `log10f` per sample, `powf(10, x)` per sample when the dB values move and in the knee |
| `TapeMachine` | `vDSP_vclr` in `CircularBuffer.clear` (exact) | `sinf` x4 per sample (different arguments), `tanhf` x2 per sample (Langevin), `expf` (block), biquad `peak` / `highpass` coefficients (`powf(10, x)`, fused `sinf` / `cosf`) |
| `TransformerSaturation` | none | `tanhf` x2 per sample (guard) plus x2 above the flux knee; `expf` (init); biquad `highpass` / `bandpass` (fused `sinf` / `cosf`) |
| `ValveAmplifier`, `WaveshaperOversampler4x` | none | `tanhf` 8 per sample (4x oversampled headroom, both channels), `sqrtf` per oversampled sample (exact), `exp2f`, `powf(x, 0.25)`, `sqrtf`, `expf` per block; biquad `highpass`. The 43 halfband taps are built once with `sinf` / `cosf` (static init): the C++ holds them as bit patterns (ruling 13), no libm |
| `ConsoleBusAccumulation` | none | `tanhf` 2 per sample per channel (saturation, guard; +1 above the slew knee), `tanhf` (block), `expf` (init), biquad `highShelf` (`powf(10, x)`, `sqrtf`, fused `sinf` / `cosf`) |
| `MasterBusChain` | none | none |
| Pass 4 meters | `vDSP_maxmgv` (max of `|x|`: exact for finite input; meter only, ruling 16) | none |
| Pass 4 copy | `memcpy` (exact) | none |

So two swaps: the soft clip (`vvtanhf`, every render) and the compressor's NY parallel mix (`vDSP_vsma`, only at MIX below 100%). The per-sample libm `tanhf` in Tape, Transformer, Valve and Console stays libm (ruling 21): Swift's Float `tanh` calls Darwin's `tanhf`, as `std::tanh(float)` does, so on macOS they agree; on Windows they will not (VST3 notes, Task 16).

Expected figures (measured 2026-12-10 in a scratch probe, to be re-measured by Task 2's `APPLESWAP` test): the portable tanh is within 1.27 ulp of double `tanh` (`vvtanhf` 2.70 ulp) and differs from `vvtanhf` by at most -138.5 dB, so the soft-clip swap is about -138 dB on every render: no hand-check entry. The NY-mix swap is a last-bit change in the compressor output (about -140 dB alone), but the compressor runs first, so with Tape, Transformer or Valve on it can grow to about -80 dB: expected hand-check entry "Compressor MIX below 100% with Tape, Transformer or Valve on" with its measured figure. No hashed render sets `comp_mix`, so that swap moves no hash.

**Measured (Task 2, `PortableTanhTests.appleSwapMeasured`, seam on against off, 2 s of the seeded input, debug build):**

| Case | Figure |
|---|---|
| (a) soft clip alone, input peak 0.5 / 1 / 2 / 4 | -147.0 / -138.5 / -138.5 / -138.5 dB |
| (b) `BusCompressor` alone, threshold -24, MIX 0.5 / 0.6 / 0.9 | exact (-inf) / -144.5 / -150.5 dB |
| (c) (b) then Tape, Transformer, Valve at defaults, MIX 0.5 / 0.6 / 0.9 | exact (-inf) / **-78.2** / **-80.7** dB |
| (d) stems soft clip (libm `tanhf` -> portable), input peak 0.5 / 1 / 2 / 4 | -150.5 / -144.5 / -144.5 / -144.5 dB |

At MIX 0.5 both mix gains are powers of two, so both products are exact and the fused and unfused sums round alike: that case cannot move and is asserted equal (MIX 0.6 added as a non-trivial case). The portable tanh: max error 1.27 ulp against double `tanh` (at 0.6506), -142.4 dB absolute; its exp 0.92 ulp; Swift and C++ bit-identical over every 97th bit pattern in [-10, 10], every 31st in [0, 18] (exp) and through the soft-clip loops at lengths 1, 3, 7, 513, 4096 and offsets 0...3. Whole-app re-records (`HashPin`, `LEGACYMASTER`): every mix case -138.5 dB or lower, every stems case -144.5 dB; `legacyMasterDifference` (live edit script) -147.0 dB with the analog stages on, -144.5 dB bypassed. (c) is above -120 dB: on the hand-check list.

## Review Focus

- Hostile params from an old or corrupt preset: NaN / inf / huge / negative for every master key, including `tape_speed`, `xform_core`, `valve_tube`, `bus_channels` (Swift `Int(...)` traps) and the unclamped `comp_threshold`, `comp_release`, `lim_ceiling`, `lim_drive`: C++ stays finite with no undefined behaviour where Swift traps (clamp before every float-to-int conversion), and equals Swift bit for bit wherever Swift is defined, NaN outputs included (Tasks 4-9, `hostileParams`).
- A chain rebuild (transport start, preset load) while a stage rings, followed by a bypass toggle in the very next publish, and a param publish that arrives in the same slot as a reset bump: the new unit starts clean, the reset happens exactly once, the old unit is freed on the writer side (Task 10 `rebuildThenBypassSameBlock`, `resetGenSkippedConfig`; Task 13 `unitFreedOnWriterSide`).
- The soft clip on extreme input: NaN, +-inf, -0, denormals, +-8.9 / +-9.0 / +-9.1, and the 0.625 polynomial boundary: the portable tanh returns NaN for NaN, +-1 for +-inf, -0 for -0, and equals the C++ bit for bit (Task 2 `portableTanhSpecials`).
- Valve and Transformer under sustained full-scale bass and a near-Nyquist (12 kHz) tone at every tube / core preset, on blocks of 1 and 4096 frames: the oversampler's ring state and the dry-delay line carry across blocks exactly (Task 8 `valveEveryTubeOddBlocks`, Task 7 `transformerSustainedBass`).
- An export started while playing, with a chain rebuild queued: the export's own unit, the live unit and its adoption state untouched; a stem export soft clips its stems with the same portable tanh (Task 14 `exportLeavesLiveMasterAlone`, `stemsUsePortableSoftClip`).

## Rulings (decisions the design left to the builder)

1. One C++ unit per chain (`GDSPMasterUnit`): the stages in chain order (at most `GDSP_MASTER_MAX_STAGES` = 8, `MasterBusChain.maxStages`), each a `<Stage>` struct dispatched on its type id; built from the Swift effects' stage types at the chain's rate. A rebuild (`effects` set, `install`) is a new unit, as today a new set of Swift effects. (Cost if wrong: a dispatch refactor; no sound change.)
2. Ownership: a Swift `MasterChainUnit` class (deinit calls `gdsp_master_unit_destroy`) in `MasterBusChain.Config.unit`, carried forward by every `edit` of the same chain, so the TripleBuffer release rule frees it on the writer's thread. `install(from:)` takes the other chain's unit with its config. (Cost if wrong: a C++ ref count later.)
3. A persistent `GDSPMasterBus` per `MasterBusChain` holds what the Swift chain holds on its audio side (`appliedChainGen`, `appliedResetGen[8]`, `appliedBypass[8]`) plus the borrowed unit pointer; `gdsp_master_bus_adopt` is a line-for-line port of `MasterBusChain.applyAdopted` (new chain: copy reset gens, no reset; params to every stage when `hasParams`; bypass from the config, or the stage's own when the bypass array is shorter; reset when a stage's reset gen moved within the same chain). (Cost if wrong: none; the adoption tests pin it.)
4. Params: `GDSPMasterParams` = one `double` per master key (42) plus a `uint64_t present` mask, built on the writer from `Config.params` at every publish (`Config.c`, refreshed by `MasterBusChain` after each `edit`, `effects` set and `install`), with `hasParams = !params.isEmpty` (the dict also holds the `*_bypass` keys, which no stage reads). C++ applies only present keys with the Swift clamps: the exact keep-current-on-missing rule. The audio thread never touches the dictionary in C++ mode. (Cost if wrong: none.)
5. Rate: every C++ stage renders at its unit's creation rate (`MasterBusChain(sampleRate: Int = Const.sampleRate)`, clamped as `gdsp_reverb_create`: <= 0 is 44100, above `kMaxSampleRate` clamps). The Swift `process(sampleRate:)` argument is ignored in C++ mode (DEBUG `assert` that it equals the chain's rate). Swift effects mix init and process rates (Compressor, Limiter, Tape, Valve read the process rate); they agree whenever the two are equal, which is always in the app. (Cost if wrong: none at 44.1 kHz.)
6. The Swift effects stay in `Config.effects` as descriptors (name, `bypassParamKey`, `defaultBypassed`, `defaultParams`, used by `applyBypassKeys` and the UI) and as the reference. In C++ mode the audio-thread adoption writes only their `bypass` (a plain stored Bool, as today) next to the C++ adopt; their `updateParams` / `reset` run only in reference mode and in the quiescent `adoptPending()`, which applies to both sides. `MasterBusEffect` gains `var stageType: Int32 { get }` (default 0 in an extension); an effect without a C++ stage (test doubles such as `TestGainEffect`) becomes a `GDSP_MASTER_NONE` stage that passes audio through, and the tests that use one set `referenceMode`. (Cost if wrong: tests reading Swift effect fields after a live render migrate to the probe.)
7. Summing stays in pass 3 (item 3 ruling 7 resolved): `gdsp_fx_process_tracks` already sums into the master buffers in C++ and is the only reader of `sumMask`; moving the loop would change nothing audible and walk the buffers twice. Pass 4 is `gdsp_master_process`: master lane FX, chain, soft clip, master peaks, copy to the device buffers, in today's order. The design's "pass 4 (sum, master chain, soft clip)" is met with the sum one call earlier. (Cost if wrong: one loop moved between two C calls.)
8. The master buffers become a one-lane `TrackBuffers` (`masterBuffers`, `left(0)` / `right(0)`, capacity `GDSP_MAX_FRAMES`; `OfflineRender.blockSize` there), replacing `masterL/R: [Float]` in the engine, the callback signatures, `processTracks`, `OfflineRender` and the tests; no new type. (Cost if wrong: a rename.)
9. **Soft clip** (design tanh bullet): a self-written portable tanh, cephes-style, written identically in Swift (`PortableTanh.tanh`) and C++ (`gdsp::portableTanh`, `PortableTanh.h`): `|x| < 0.625` -> odd polynomial `((((c4 z + c3) z + c2) z + c1) z + c0) * z * x + x` (`z = x * x`, cephes tanhf coefficients); `0.625 <= |x| < 9` -> `1 - 2 / (e + 1)` with `e = portableExp(2 * c)`, sign restored; `|x| >= 9` -> +-1; NaN -> the input; `-0` -> `-0`. The exp argument is clamped explicitly before the exp, whichever form is written (branches or branch-free selects): `c = a < 9 ? a : 9` with `a = |x|`, and NaN mapped to 0 (`a == a ? c : 0`), so `portableExp` only ever sees [0, 18] and its float-to-int conversion of `n` never sees NaN, inf or a huge value (a trap in Swift, undefined behaviour in C++); the result is selected afterwards (NaN -> `x`, `a >= 9` -> +-1, `a < 0.625` -> the polynomial). `portableExp` is cephes expf: `n = floor(x * log2e + 0.5)`, Cody-Waite `r = (x - n * C1) - n * C2`, the degree-5 polynomial, `2^n` built from the exponent bits (no `ldexp`, no libm; `floor` is exact). Every constant is a bit pattern (`Float(bitPattern:)` / `std::bit_cast<float>`) so no literal rounding can differ. The soft clip is `portableTanh(x) * Const.softClipCeiling` per sample. Stems use the same function (one soft clip for mix and stems). The fast Pade tanh is only the fallback of Task 16 Step 3. (Cost if wrong: about 3 ns per sample more than `vvtanhf` in a scalar loop; Task 2 asks for the branch-free form so clang can vectorise it.)
10. **Compressor NY mix**: `vDSP_vsmul` + `vDSP_vsma` become one plain loop in Swift, `left[offset + i] = dryL[i] * dryMix + left[offset + i] * wetMix` written as two roundings exactly as the C++ (`wet = (x * gain) * wetMix; out = dry * dryMix + wet`), the gain loop unchanged. The C++ keeps `dry` in a local, no scratch. (Cost if wrong: the hand-check entry above.)
11. Legacy seam: one DEBUG-only task-local `MasterLegacy.$appleForTesting`, **latched at creation** exactly as `FXSendGate.legacyVDSPForTesting` is (`legacyVDSP = Self.legacyVDSPForTesting` in `init`): `BusCompressor.init` latches it for its NY mix, `MasterBusChain.init` for the Swift soft clip (the reference pass 4, and pass 4 in the callback until Task 14), and the `OfflineRender` pass's init for the stems. Nothing reads the task-local per block: that would touch a lazy static on the audio thread (a first-block allocation) and would not reach a background export's thread. Seam renders therefore build their engine, chain or export inside `withValue`. On, they run `vvtanhf` + `vDSP_vsmul`, `vDSP_vsmul` + `vDSP_vsma`, and libm `tanh` again. Measurement only. (Cost if wrong: test-only code; a per-block read would show up as a first-block allocation.)
12. The Swift-exact `BiquadFilter` becomes one shared header `SwiftBiquad.h` (`gdsp::SwiftBiquad`: zero coefficients and state at init, `process`, `reset`, `updateCoefficients`, factories `lowpass`, `highpass`, `bandpass`, `peak`, `highShelf` with `kSwiftPi`, `swiftMin` / `swiftMax`, `0.49f` Nyquist safety and the fused sin / cos layout). Item 3's Modal `Bandpass` moves into it (Modal stays bit identical, its suite proves it). `DSPCore.h`'s `Biquad` (`float(M_PI)`, `fmin`) stays for the engines. (Cost if wrong: none.)
13. The oversampler's 43 halfband taps are a C++ table of bit patterns copied from `WaveshaperOversampler2x.taps` (computed by Swift's static init with Darwin `sinf` / `cosf`), pinned bit for bit by a test; the C++ runs no libm to build them (portable). The 4x cascade, `convolve` (two runs, newest to oldest, one accumulator, in tap order) and the ring positions are ported line for line. (Cost if wrong: none.)
14. Gain-reduction meters: the Compressor and Limiter stages store `gainReductionDb` as a relaxed `std::atomic<float>` once per block; `MasterBusChain.gainReductionDb` / `limiterGainReductionDb` read the first such stage of the **latest** config's unit (`gdsp_master_unit_gain_reduction`), as today they read the latest effects (just after a rebuild the meter may read the new, not yet playing stage: 0 dB for up to one callback). In reference mode they read the Swift effects. (Cost if wrong: a meter reading for one callback.)
15. Hostile params: where Swift is defined, C++ matches it bit for bit, NaN outputs included (item 2 rulings 12 and 13); where Swift traps (`Int(v)` on NaN / inf / out of range for `tape_speed`, `xform_core`, `valve_tube`, `bus_channels`), C++ saturates to the clamp range and stays finite. (Cost if wrong: a corrupt preset silences the master in both pipelines, as today.)
16. Master peaks are computed in C++ after the soft clip as item 3 ruling 16 (max of `|x|` from 0, NaN ignored, independent accumulators combined at the end), into a `float[2]` the chain owns; the Swift glue writes them to `meterState` after the call, in the same block. (Cost if wrong: a meter reading on a NaN block.)
17. ABI 18.
18. Expected hash moves: every hash whose render reaches the mix soft clip or the stems soft clip moves once, in Task 2 (the mix swap `vvtanhf` -> portable, about -138 dB; the stems swap libm `tanhf` -> portable, a last-bit change); none moves later. Known stem hashes that move: `CleanupRenderIdentityTests` "default stems", `VelocityIdentityTests` "full velocity stems", `BackgroundExportTests.stemsRingOutWav24`. A hash of a pre-soft-clip render (an engine render, a lane buffer) does not move. Test references that rebuild the soft clip with libm `tanh` migrate to `PortableTanh.tanh` (the same function, not a looser tolerance): `SongExportTests.swift:59-60`, `EnvelopeExportTests.swift:60-61`, and `AudioExporterTests.swift:214-215, 246-247, 302-303` (inside 1e-6 tolerances, so they would pass either way; migrated so every reference uses the shipped soft clip). `PipelineTests` builds no soft-clip reference and is unaffected. (Cost if wrong: a moved hash surfaces in Task 2 Step 5 and is measured there like the others.)
19. **The Swift reference FX stay after item 4** (CLAUDE.md layer rule: "the Swift engine stays as the seeded reference the fidelity tests compare against"): the Swift track FX, delays, reverbs, master stages, oversampler and send gate are on no live path but remain the reference for every fidelity suite, the release tripwire and the whole-app `referenceMode` renders, and the only way a later legacy seam can measure a sound change. A future change to how an effect sounds is made on both sides in one item. `TrackFXChain`'s "Removed with the Swift FX in item 4" comment and item 3 ruling 10's note are corrected. (Cost if wrong: dead code the user may later choose to delete; nothing audible.)
20. In pass 4 the master lane FX run inside `gdsp_master_process` through the `GDSPTrackFX` handle, unless `fxChain.referenceMode` is on: then the Swift glue runs `fxChain.process(lane: masterLane)` first and passes `fx = NULL`. With `masterBusChain.referenceMode` on, all of pass 4 is today's Swift code (master lane via `fxChain.process`, the Swift chain, the Swift portable soft clip, `vDSP_maxmgv`, `memcpy`). (Cost if wrong: test-only paths.)
21. The per-sample libm `tanhf` in Tape, Transformer, Valve and Console stays libm on both sides (Darwin's `tanhf`), not the portable tanh: swapping would change today's sound by about -80 dB through the high-passes, and the user decision covers Apple vector routines only. Recorded in the VST3 notes. (Cost if wrong: a Windows build differs there until golden tests are run.)
22. The recording tap is unchanged: it still copies the device buffers at the end of `renderBlock`, after pass 4 wrote them. (Cost if wrong: none.)
23. **Swift `[Float]` scratch** (review I2): the Swift `MasterBusEffect.process` and `MasterBusChain.process` take `inout [Float]`, while from Task 12 on the master buffers are `TrackBuffers` pointers. `MasterBusChain` owns a preallocated scratch pair (`scratchL` / `scratchR: [Float]`, `GDSP_MAX_FRAMES` each, allocated at init, setup), as `TrackFXChain.withScratch` / `ensureScratch` do: wherever the Swift chain runs on pointer buffers (the Task 12 interim pass 4, the reference pass 4 of ruling 20), the frames are copied in, run, and copied back (exact copies, `update(from:count:)`), in chunks of at most the scratch length. The C++ path never touches the scratch. `AudioThreadSafetyTests` stay at zero through Tasks 12-15 (Task 12 Step 2 and Task 14 Step 4 run them). (Cost if wrong: 32 KB per chain.)
24. **Shorter bypass array** (review M8): Swift's `applyAdopted` falls back to `effect.bypass` when `c.bypass` is shorter than the stage count; the C++ bus falls back to its own `appliedBypass[i]` (false on a new chain). On the same chain the two agree (Swift writes `effect.bypass = appliedBypass[i]` at every adoption); a new chain always publishes `bypass` with one entry per effect (the `effects` setter and `install` build it from the effects), and `MasterBusChain` asserts (DEBUG) `bypass.count == effects.count` at every publish, so the new-chain case is unreachable. (Cost if wrong: a test-built config could differ on its first block.)
25. **Unknown stage types** (review, Task 3 conflict): `gdsp_master_unit_create` never returns NULL for a valid `count` (0...8, clamped): an unknown type id or `GDSP_MASTER_NONE` becomes a NONE stage that passes audio through bit for bit. Until a stage's task lands (Tasks 4-9), its type id is created as NONE too, and its fidelity tests fail on the comparison, not on a NULL unit. (Cost if wrong: none.)

## C API (Tasks 2, 3, 10 and 11 define it; later tasks use these names)

In `Sources/GroovyDSP/include/GroovyDSP.h`, ABI 18:

```c
/* ---- Portable soft clip (ABI 18, FX to C++ item 4) ---- */
float gdsp_portable_tanh(float x) GDSP_NONBLOCKING;
float gdsp_portable_exp(float x) GDSP_NONBLOCKING;            /* pin; x in [0, 18] */
void gdsp_soft_clip(float *buf, int32_t frames) GDSP_NONBLOCKING;  /* portableTanh(x) * 0.98 in place */
float gdsp_soft_clip_ceiling(void) GDSP_NONBLOCKING;          /* pin against Const.softClipCeiling */

/* ---- Master bus (ABI 18) ---- */
enum { GDSP_MASTER_NONE = 0, GDSP_MASTER_COMPRESSOR = 1, GDSP_MASTER_TAPE = 2, GDSP_MASTER_TRANSFORMER = 3,
       GDSP_MASTER_VALVE = 4, GDSP_MASTER_CONSOLE = 5, GDSP_MASTER_LIMITER = 6 };
enum { GDSP_MASTER_MAX_STAGES = 8 };
/* Param indices, in this order (the Swift key table MasterParams.keys pins it):
   comp_threshold comp_ratio comp_attack comp_release comp_makeup comp_mix,
   tape_drive tape_sat_a tape_sat_k tape_head_bump tape_wow tape_flutter tape_noise tape_mix tape_speed,
   xform_drive xform_sat xform_hp xform_resonance xform_harmonic xform_flux_leak xform_mix xform_core,
   valve_drive valve_bias valve_sag_amt valve_sag_atk valve_sag_rel valve_even valve_out_gain valve_mix valve_tube,
   bus_slew bus_channels bus_drive bus_asym bus_density bus_air_freq bus_air_gain bus_mix,
   lim_ceiling lim_drive */
enum { GDSP_MP_COMP_THRESHOLD = 0, /* ... one enumerator per key above ... */ GDSP_MP_LIM_DRIVE = 41,
       GDSP_MASTER_PARAM_COUNT = 42 };
typedef struct {
    uint64_t present;                      /* bit k: key k is in the dict */
    double v[GDSP_MASTER_PARAM_COUNT];
} GDSPMasterParams;
typedef struct {
    int32_t hasParams;                     /* Swift !params.isEmpty */
    uint32_t chainGen;
    int32_t bypassCount, resetGenCount;    /* lengths of the Swift arrays */
    int32_t bypass[GDSP_MASTER_MAX_STAGES];
    uint32_t resetGen[GDSP_MASTER_MAX_STAGES];
    GDSPMasterParams params;
} GDSPMasterConfig;
typedef struct {
    int32_t type;
    float gainReductionDb;
    int64_t processedFrames;
    uint32_t rng[2];                       /* Tape: rngState, pinkRngState */
    int32_t preset;                        /* Tape speed, Transformer core, Valve tube, Console channels */
} GDSPMasterStageProbe;
typedef struct GDSPMasterUnit GDSPMasterUnit;
typedef struct GDSPMasterBus GDSPMasterBus;

GDSPMasterUnit *gdsp_master_unit_create(const int32_t *types, int32_t count, int32_t sampleRate); /* count clamped to 8 */
void gdsp_master_unit_destroy(GDSPMasterUnit *u);
int32_t gdsp_master_unit_count(const GDSPMasterUnit *u);
int32_t gdsp_master_unit_rate(const GDSPMasterUnit *u);
void gdsp_master_unit_update(GDSPMasterUnit *u, int32_t stage, const GDSPMasterParams *p) GDSP_NONBLOCKING;
void gdsp_master_unit_reset(GDSPMasterUnit *u, int32_t stage) GDSP_NONBLOCKING;
/* One stage, ignoring bypass (the stage-level fidelity tests). */
void gdsp_master_unit_process(GDSPMasterUnit *u, int32_t stage, float *left, float *right,
                              int32_t frames) GDSP_NONBLOCKING;
void gdsp_master_unit_probe(const GDSPMasterUnit *u, int32_t stage, GDSPMasterStageProbe *out);
float gdsp_master_unit_gain_reduction(const GDSPMasterUnit *u, int32_t type) GDSP_NONBLOCKING; /* first stage of type, else 0 */

/* Pins (Tasks 3 and 8) */
void gdsp_master_biquad(int32_t kind, float freq, float gainOrBandwidth, float q, float sampleRate,
                        float out[5]);     /* kind 0 lowpass 1 highpass 2 bandpass 3 peak 4 highShelf: b0 b1 b2 a1 a2 */
int32_t gdsp_master_os_taps(float out[43]);
void gdsp_master_os4x_run(int32_t curve, float drive, const float *in, float *out, int32_t frames); /* fresh 4x; curve 0 identity, 1 2 * tanhf(x * drive / 2) */

/* The bus (Task 10) */
GDSPMasterBus *gdsp_master_bus_create(void);
void gdsp_master_bus_destroy(GDSPMasterBus *b);
void gdsp_master_bus_adopt(GDSPMasterBus *b, GDSPMasterUnit *unit, const GDSPMasterConfig *c) GDSP_NONBLOCKING; /* unit may be NULL */
void gdsp_master_bus_process(GDSPMasterBus *b, float *left, float *right, int32_t frames) GDSP_NONBLOCKING;
typedef struct {
    const GDSPMasterUnit *unit; uint32_t appliedChainGen;
    uint32_t appliedResetGen[GDSP_MASTER_MAX_STAGES]; int32_t appliedBypass[GDSP_MASTER_MAX_STAGES];
    int64_t processedFrames;
} GDSPMasterBusProbe;
void gdsp_master_bus_probe(const GDSPMasterBus *b, GDSPMasterBusProbe *out);

/* Pass 4 (Task 11) */
typedef struct {
    int32_t frames, stepSamples;
    float *masterL, *masterR;   /* in place: master lane FX (unless fx NULL), chain, soft clip */
    float *outL, *outR;         /* copy of the result, or NULL */
    float *peaks;               /* out: [2], post soft clip */
} GDSPMasterBlock;
void gdsp_master_process(GDSPMasterBus *b, GDSPTrackFX *fx, const GDSPMasterBlock *blk) GDSP_NONBLOCKING;
```

---

### Task 1: Benchmark baseline with the master stages on

**Files:** Modify `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`.

**Interfaces:** Produces the baseline commit the Task 16 A/B builds against.

- [ ] **Step 1:** Add `wholeCallbackCPU` cases, built like "Waveguide" with the typical FX, documented in the case comment block: `"Waveguide master analog"` (Tape, Transformer, Valve, Console Bus un-bypassed at their defaults through `setAnalogParams`, Compressor and Limiter at defaults); `"Waveguide master hot"` (as master analog plus `comp_mix` 0.5, `comp_threshold` -24, `tape_speed` 2, `xform_core` 2, `valve_drive` 6, `valve_tube` 2, `bus_slew` 0.85, `bus_channels` 64, `lim_drive` 6: the NY mix, the slew knee, the flux knee and the limiter all engage); `"Waveguide master switching"` (master analog, and every 8 blocks one `setAnalogParams` publish that toggles `valve_bypass` and steps `xform_core`, so adoption and the un-bypass reset run).
- [ ] **Step 2:** Run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` once: every case prints `BENCH ... mean`.
- [ ] **Step 3:** Commit `test: benchmark cases for the master stages`; note the hash under "Benchmark".

---

### Task 2: Portable soft clip and NY mix in Swift, legacy seam, hash re-records

**Files:**
- Create: `Sources/GroovyBox/DSP/PortableTanh.swift` (`enum PortableTanh { static func exp(_ x: Float) -> Float; static func tanh(_ x: Float) -> Float; static func softClip(_ p: UnsafeMutablePointer<Float>, count: Int) }`; `enum MasterLegacy { @TaskLocal static var appleForTesting = false }` under `#if DEBUG`), `Sources/GroovyDSP/PortableTanh.h` (`gdsp::portableExp`, `gdsp::portableTanh`, inline), `Sources/GroovyDSP/Master.cpp` (only the four soft-clip C functions for now)
- Modify: `include/GroovyDSP.h` (the portable soft clip block), `GroovyDSP.cpp` (ABI 18), `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (pass 4's soft clip: `PortableTanh.softClip` on both buffers; when the `MasterBusChain` it renders latched the seam at init (`masterBusChain.legacyAppleForTesting`, DEBUG), the old `vvtanhf` + `vDSP_vsmul`), `Sources/GroovyBox/DSP/MasterBusChain.swift` (the latch only, ruling 11), `Sources/GroovyBox/DSP/BusCompressor.swift` (ruling 10; under the seam the old `vDSP_vsmul` + `vDSP_vsma`), `Sources/GroovyBox/Export/OfflineRender.swift` (stems: `PortableTanh.tanh(x) * Const.softClipCeiling`; under the seam libm `tanh`), `GroovyBox.xcodeproj`
- Migrate soft-clip references to `PortableTanh.tanh` (ruling 18, not a loosening): `Tests/GroovyBoxTests/SongExportTests.swift` (lines 59-60), `EnvelopeExportTests.swift` (60-61), `AudioExporterTests.swift` (214-215, 246-247, 302-303)
- Create: `Tests/GroovyBoxTests/Support/HashPin.swift` (review M6): `enum HashPin { static func expectLegacyDifference(_ name: String, new: [StereoBuffer], legacy: [StereoBuffer], bar: Double = -120) -> Double }`: prints `LEGACYMASTER <name>: <dB>`, asserts the difference is `> -inf` (the seam swapped something) and below `bar`, returns the figure; used by `legacyMasterDifference` and by every Task 2 re-record, stems included
- Tests: create `Tests/GroovyBoxTests/PortableTanhTests.swift`; in `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` a gated (`GROOVY_BENCH=1`) `softClipMicro` test printing `BENCH softclip <variant> ns/sample` for `vvtanhf` + `vDSP_vsmul`, the Swift and the C++ portable soft clip, and the clamped 7/6 Pade of JUCE's `FastMathApproximations::tanh` (test-only, for Task 16 Step 3), over 4096-sample buffers of seeded input, 20 000 repeats; modify `HandoffIdentityTests.swift` (`legacyMasterDifference`), `GroovyDSPScaffoldTests.swift`, `GroovyDSPFoundationTests.swift` (ABI 18), and every hash test that moves (Step 6)

- [ ] **Step 1: Write the failing tests** (suite "Portable tanh"):
  - `portableTanhGolden`: a table of 64 (input bits, output bits) pairs written into the test (generated once from the Swift implementation, inputs: 0, -0, 1e-30, 1e-8, 0.1, 0.5, 0.6249999, 0.625, 0.6250001, 1, 2, 3, 5, 8.999999, 9, 9.000001, 20, 1e30, their negatives, inf, -inf, and 24 seeded values): Swift and C++ both equal the table (a later Windows build runs this).
  - `portableTanhMatchesCpp`: every 97th float bit pattern from 0 to 10.0 and their negatives (about 22M values): `PortableTanh.tanh(x).bitPattern == gdsp_portable_tanh(x).bitPattern`; `PortableTanh.exp` equals `gdsp_portable_exp` over every 31st bit pattern in [0, 18].
  - `portableTanhAccuracy`: over the same sweep, error against `Foundation.tanh(Double(x))` at most 1.5 ulp of the result, and at most -140 dB absolute; print the max.
  - `portableTanhSpecials`: NaN in -> NaN out; +inf -> 1, -inf -> -1; -0 -> -0 (bit pattern); a denormal -> itself; monotonic non-decreasing over the sweep; odd (`tanh(-x) == -tanh(x)` bit for bit).
  - `softClipCeilingPinned`: `gdsp_soft_clip_ceiling().bitPattern == Const.softClipCeiling.bitPattern`.
  - `softClipLoopMatchesScalar` (review I4: proves the possibly vectorised loops, not only the scalar function): the `portableTanhMatchesCpp` sweep and the `portableTanhSpecials` values laid into buffers of 1, 3, 7, 513 and 4096 frames (every length a vector remainder can take), at every start offset 0...3 within a larger allocation: `gdsp_soft_clip`, `PortableTanh.softClip` and the per-element scalar `PortableTanh.tanh(x) * Const.softClipCeiling` all bit-equal, NaN in -> NaN out at the same index.
  - `appleSwapMeasured` (prints `APPLESWAP <case> <dB>`; seam on against off): (a) the soft clip alone on the seeded input scaled to peaks 0.5, 1, 2, 4; (b) `BusCompressor` alone at `comp_mix` 0.5 and 0.9, threshold -24, on the seeded input; (c) (b) followed by Tape, Transformer and Valve at defaults, 2 s; (d) the stems soft clip on the same input. Asserts: each case's seam render differs from the new one (`> -inf`, so the seam swapped something), (a) and (d) below -130 dB. Record every figure in this plan's audit section; (c) above -120 dB goes on the hand-check list.
  - `HandoffIdentityTests.legacyMasterDifference`: as `legacyGateDifference`: the live script (analog on and off), its engine built inside `MasterLegacy.$appleForTesting.withValue(true)`, against the hashed render, through `HashPin.expectLegacyDifference(..., bar: -130)` (the soft clip is last, nothing downstream amplifies it).
- [ ] **Step 2:** Run `swift test --filter PortableTanhTests`. Expected: build failure.
- [ ] **Step 3: Implement** ruling 9 in both languages (constants as bit patterns; write it so clang can vectorise the soft-clip loop: compute both branches and select, or keep branches if the release micro-benchmark shows no gain; results are the same either way), ruling 10, ruling 11, and the soft-clip / stems call sites. The callback's pass 4 stays Swift.
- [ ] **Step 4:** Run `PortableTanhTests` and `swift test --filter "HandoffIdentityTests/legacyMasterDifference"`. Expected: PASS.
- [ ] **Step 5:** Run `swift test`. Expected: only hash tests fail (the hash suites of Global Constraints that reach the mix).
- [ ] **Step 6: Re-record.** For every failing hash: render its case with the seam on and off (seam renders build their engine or export inside `MasterLegacy.$appleForTesting.withValue(true)`, ruling 11) and pin it with `HashPin.expectLegacyDifference("<suite>.<test>", ...)` next to the test (stems included), confirm below -120 dB (expected about -138 dB), update the hash. A case above -120 dB is a bug in Step 3 unless it engages the NY mix with an analog stage (then: hand-check list with its figure).
- [ ] **Step 7:** Run `swift test`. Expected: full suite PASS.
- [ ] **Step 8:** Commit `feat: portable soft clip and NY mix in the Swift reference`, the body listing every re-recorded hash as `<suite>.<test>: 0x<old> -> 0x<new>, <dB> dB` and the `APPLESWAP` figures.

---

### Task 3: C++ master frame, params, shared Swift-exact biquad

**Files:**
- Create: `Sources/GroovyDSP/Master.h` (`gdsp::master` namespace: the stage structs' declarations, `GDSPMasterUnit` = `{ int32_t count, rate; int32_t type[8]; void *stage[8]; }`-style layout chosen by the builder with switch dispatch; a type whose task has not landed is created as a NONE passthrough stage, ruling 25), `Sources/GroovyDSP/SwiftBiquad.h` (ruling 12)
- Modify: `Master.cpp` (unit C API, dispatch, `gdsp_master_biquad`), `ReverbModal.cpp` (uses `SwiftBiquad`), `include/GroovyDSP.h` (master block minus bus and pass 4), `GroovyBox.xcodeproj`
- Create: `Sources/GroovyBox/DSP/MasterParams.swift` (`enum MasterParams { static let keys: [String] }` in the C index order; `extension GDSPMasterParams { init(_ dict: [String: Double]) }`; `extension GDSPMasterConfig { init(_ c: MasterBusChain.Config) }`), `MasterBusEffect.swift` (`stageType`, ruling 6; each effect class returns its `GDSP_MASTER_*`)
- Create tests: `Tests/GroovyBoxTests/MasterFidelityTests.swift`, `Tests/GroovyBoxTests/Support/MasterFidelity.swift`

**Interfaces:**
- Produces: the unit API; `MasterParams.keys`; `GDSPMasterParams(_:)` (present bit and value for each key in the dict, others 0 and absent); test support `MasterFidelity`: `struct Block { var frames: Int; var params: [String: Double]? = nil; var reset = false }`; `renderSwift(stage: Int32, sampleRate: Int, _ blocks: [Block], input:) -> TrackFXFidelity.Render` (a fresh Swift effect of that stage, `updateParams` / `reset` / `process` per block at that rate) and `renderCpp(...)` (a one-stage unit through `gdsp_master_unit_update` / `_reset` / `_process`, collecting `GDSPMasterStageProbe` per block); `swiftEffect(_ stage: Int32, sampleRate:) -> MasterBusEffect`; inputs `hot(frames:seed:)` (seeded noise plus a 55 Hz sine, peak about 1.2), `bass(frames:)` (40 Hz sine at 0.95), `nearNyquist(frames:)` (12 kHz sine at 0.9), `silence(frames:)`. Reuse `TrackFXFidelity.compare`.

- [ ] **Step 1: Write the failing tests** (suite "Master fidelity", frame):
  - `paramKeysCoverEveryEffect`: `Set(MasterParams.keys)` equals the union of the six effects' `defaultParams` keys; `MasterParams.keys.count == GDSP_MASTER_PARAM_COUNT`; `GDSP_MP_COMP_THRESHOLD == 0`, `GDSP_MP_LIM_DRIVE == 41`, and `keys[GDSP_MP_*]` for six spot indices.
  - `paramsRoundTrip`: a dict with every key holds every value and all 42 present bits; an empty dict has `present == 0`; unknown and `*_bypass` keys are ignored.
  - `stageTypesPinned`: each Swift effect's `stageType` equals its `GDSP_MASTER_*`; `TestGainEffect().stageType == 0`.
  - `biquadCoefficientsPinned`: `gdsp_master_biquad` bit-equal to `BiquadFilter.<kind>(...).coefficientsForTesting` for: highpass at 10...120 Hz step 0.5 and 20 / 30 Hz at 44.1 / 48 / 96 kHz; `peak` at 60 / 120 / 240 Hz x gain 0...8 dB step 0.01, q 1; bandpass at 7000 / 9000 / 10000 / 12000 Hz, bandwidth 6000; `highShelf` at 8000...20000 Hz step 10 x gain -3...6 step 0.05, q 0.707; lowpass 20...20000 step 1 (pins the fused sin / cos sites).
  - `modalStillIdentical`: run `ReverbFidelityTests`' Modal cases after the move (Step 4 runs that suite).
  - `unitCreateGuards`: create with count 0 gives a unit with count 0 that processes as passthrough; count 9 clamps to 8; type 99 and `GDSP_MASTER_NONE` stages pass audio through bit for bit; `gdsp_master_unit_rate` clamps 0 -> 44100 and 192000 -> 96000.
- [ ] **Step 2:** Run `swift test --filter MasterFidelityTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Files list.
- [ ] **Step 4:** `xcodegen generate`; run `MasterFidelityTests`, `ReverbFidelityTests`, `ReverbLaneFidelityTests`, the `GroovyDSP` suites. Expected: PASS.
- [ ] **Step 5:** Commit `feat: C++ master frame, params and shared Swift biquad`.

---

Tasks 4-9 share one test pattern, written per stage in `MasterFidelityTests.swift` (all comparisons `bitIdentical`, engaged per Global Constraints, except the neutral clamp ends where a stage is a passthrough by design: every `*_mix` at 0, `comp_ratio` 1, `bus_slew` 1 with the other Console params at defaults; those cases assert the stage ran through the probe's `processedFrames` instead of the engaged check): `<stage>DefaultsAndExtremes` (parameterised: the defaults; each key at its clamp ends; the empty dict; no params at all; each key missing alone; 40 blocks of 512 of `hot`); `<stage>ParamChangesMidRender` (a new dict every 5 blocks walking each continuous key across its range); `<stage>BlockSizes` (blocks of 1, 7, 64, 221, 512, 4096 and one 20 000-frame call, against the Swift effect called the same way); `<stage>Reset` (reset mid-render while ringing, then 20 blocks); `<stage>Rates` (44 100, 48 000, 96 000 on both sides); `hostileParams` (that stage's half: NaN, inf, -inf, 1e300, -1e300, -5 for every key, compared with Swift bit for bit; except the values where Swift's `Int(v)` traps (NaN, +-inf, +-1e300 in `tape_speed`, `xform_core`, `valve_tube`, `bus_channels`), which run C++ only and assert finite output and the probe's `preset` at the saturated clamp end; ruling 15); `<stage>DoesNotAllocate` (200 blocks with a params update every 3 blocks and a reset every 50: malloc counter 0). Step 2 of each: run `swift test --filter MasterFidelityTests`, expected FAIL; Step 4: run it, expected PASS; `xcodegen generate` when a file is added.

### Task 4: Compressor

**Files:** Create `Sources/GroovyDSP/MasterCompressor.cpp`; Modify `Master.cpp`, `Master.h`, `GroovyBox.xcodeproj`; Test `MasterFidelityTests.swift`.

**Interfaces:** Produces stage type 1; probe `gainReductionDb` (also the atomic of ruling 14).

- [ ] **Step 1: Write the failing tests:** the shared pattern, plus `compressorNYMix` (mix 0, 0.5, 0.9, 0.9989, 0.999, 1: the `< 0.999` branch on both sides), `compressorAutoAndManualRelease` (release 0, 0.99, 1, 50, 500), `compressorGainReductionMatches` (per block, probe `gainReductionDb` bit-equal to the Swift `gainReductionDb`).
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** a line-for-line port of `BusCompressor` (the clamps `swiftMax(Float(v), 1)`, `swiftMin(swiftMax(Float(v), 0), 24)`; the coefficients in the Swift order with `std::exp`; `autoRelease = releaseMs < 1`; the per-sample detector with `swiftMax(std::fabs(l), std::fabs(r))`, the slow envelope, `20 * std::log10(swiftMax(env, 1e-6f))`, `std::pow(10.0f, -dbGain / 20) * makeupLinear`; ruling 10 for the mix; `peakGR` per call; no scratch, no chunking needed since the result does not depend on it).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: master compressor in C++`.

### Task 5: Limiter

**Files:** Create `Sources/GroovyDSP/MasterLimiter.cpp`; Modify `Master.cpp`, `Master.h`; Test `MasterFidelityTests.swift`.

**Interfaces:** Produces stage type 6; probe `gainReductionDb`.

- [ ] **Step 1: Write the failing tests:** the shared pattern, plus `limiterSmoothing` (ceiling -0.3 -> -6 -> 0 and drive 0 -> 12 -> 0 mid-render: the one-pole ramps, the 1e-4 snap and the "recompute only when moved" linear forms), `limiterFirstProcessSnap` (no `updateParams` before the first block; and an update before it), `limiterNonFiniteInput` (a block with NaN and inf samples: the 8.0 sidechain clamp, then recovery; NaN outputs bit-equal), `limiterResetSnapsSmoothers`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** a line-for-line port of `BusLimiter` (NaN sentinels in `updateParams` and at `process` start; `std::isfinite` for `raw.isFinite`; `swiftMin(raw, 8.0f)`; the knee branches; the brickwall `swiftMax(-ceilingLinear, swiftMin(ceilingLinear, out))`).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: master limiter in C++`.

### Task 6: Tape

**Files:** Create `Sources/GroovyDSP/MasterTape.cpp`; Modify `Master.cpp`, `Master.h`; Test `MasterFidelityTests.swift`.

**Interfaces:** Produces stage type 2 (two `CircBuf` of `Int(sr * 0.5) + 4` and two of 260, from `DelayCore.h`, allocated and touched at create); probe `rng` (rngState, pinkRngState), `preset` (speed).

- [ ] **Step 1: Write the failing tests:** the shared pattern, plus `tapeEverySpeed` (speed 0, 1, 2, and 2 -> 0 mid-render: the head-bump coefficient swap keeps state), `tapeNoiseDeterminism` (silence input, noise 0.05: bit-equal, and probe `rng` equal to the Swift LCGs after N samples computed in the test; a reset re-seeds both to `0x9E3779B9` / `0x12345678`), `tapeWowFlutterExtremes` (wow 0.02, flutter 0.01 at speed 0 on `hot`: the read-offset clamp), `tapeHeadBumpSweep` (head bump 0...8 per block).
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** a line-for-line port of `TapeMachine` (the per-speed tables as `static constexpr float[3]`; `wowAmp` and the `flAmp` products in the Swift order with `kSwiftPi`; the Jiles-Atherton update with `std::fabs(denom) > 1e-6f`, `swiftMax(-0.1f, swiftMin(0.1f, raw))`; `langevin` with `std::tanh`; the envelope ternary; the phase wraps; the two LCGs as `uint32_t` wrapping arithmetic with `float(rng >> 8) / float(1 << 24) * 2 - 1`; the four `std::sin(2 * kSwiftPi * phase)`; `readLinear` at `swiftMin(swiftMax(1.0f, nominal + wow + flutter), float(capacity - 2))`; the pink stages; `makeupGain` 1.70; the 0.98 clamp; the aligned dry read at 256; `SwiftBiquad` for the head bump and high-passes).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: master tape in C++`.

### Task 7: Transformer

**Files:** Create `Sources/GroovyDSP/MasterTransformer.cpp`; Modify `Master.cpp`, `Master.h`; Test `MasterFidelityTests.swift`.

**Interfaces:** Produces stage type 3; probe `preset` (core).

- [ ] **Step 1: Write the failing tests:** the shared pattern, plus `transformerEveryCore` (core 0-3 and a core switch mid-render: the bandpass coefficient swap keeps state), `transformerSustainedBass` (`bass` input, 2 s, every core, blocks of 1 and 4096, finite: drive 4, sat 1, harm 1, hp 10, which stays under the flux knee (peak |raw| about 0.3 against 0.8, the cubic pulls it back), and drive 4, sat 0, harm 0, hp 10, which reaches the flux soft ceiling; a test-side flux model counts the samples over the knee as the witness: none at sat 1, some at sat 0 (Tasks 6-7 review)), `transformerHpSweep` (hp 10...120 per block: the Double `cachedHP` compare).
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** a line-for-line port of `TransformerSaturation` (the core preset table; `effectiveSat` with `swiftMax(0, swiftMin(1, ...))`; `cachedHP` as `double`; `fluxSoftCeil` with `std::tanh`; `fluxSaturate` in the Swift expression order; `EnvelopeFollower` and `envCoeff` ported; the guard `guardKnee * std::tanh(out / guardKnee)`).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: master transformer in C++`.

### Task 8: Oversampler and Valve

**Files:** Create `Sources/GroovyDSP/Oversampler.h` (`gdsp::Oversampler2x`, `gdsp::Oversampler4x`, the tap table, ruling 13), `Sources/GroovyDSP/MasterValve.cpp`; Modify `Master.cpp`, `Master.h`, `GroovyBox.xcodeproj`; Test `MasterFidelityTests.swift`.

**Interfaces:** Produces stage type 4; `gdsp_master_os_taps`, `gdsp_master_os4x_run`; `template <class F> float Oversampler4x::process(float x, F &&f)` (no function pointer); probe `preset` (tube).

- [ ] **Step 1: Write the failing tests:** `oversamplerTapsPinned` (43 taps bit-equal to `WaveshaperOversampler2x.taps`); `oversampler4xMatchesSwift` (curve 0 and curve 1 at drive 1, 4, 12 over `hot`, `nearNyquist` and an impulse: `gdsp_master_os4x_run` bit-equal to `WaveshaperOversampler4x().process` with the same closure, and the identity impulse peaks at sample 31 on both sides); the shared pattern for Valve; `valveEveryTubeOddBlocks` (tubes 0-4 x bias 0.3 / 0.5 / 0.8 x drive 0.5 / 2 / 6 on `nearNyquist` and `bass`, blocks of 1, 33, 4096; and a tube switch mid-render); `valveEvenAndSag` (even 0, 0.009, 0.011, 1; sag 0 / 1 with attack 1 / 50 and release 50 / 1000); `valveDryDelayAcrossReset` (reset clears the 31-sample dry line: the next 31 samples of dry are zero on both sides).
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** the oversampler (rings of 64, positions, `convolve` in two runs, `* 2` on both interpolated phases, decimation on `downPos`) and a line-for-line port of `ValveAmplifier` (`q = std::exp2((bias - 0.5f) * 5.0f)`, `muScale = std::pow(mu / 100.0f, 0.25f)`, `g0`, `norm`, `makeup = 1.0f / 0.7f`, `headroomK` 2, `sagDepth`; the oversampled lambda `headroomK * std::tanh(triodeShape(x * driveEff, ...) * makeup / headroomK)` written as the Swift two statements; `triodeShape` with `swiftMax(v + qp, 0)`; the even trim branch at `even > 0.01f`; the 0.98 clamp; the dry ring read-before-write).
- [ ] **Step 4:** `xcodegen generate`; run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: master valve and its oversampler in C++`.

### Task 9: Console Bus

**Files:** Create `Sources/GroovyDSP/MasterConsole.cpp`; Modify `Master.cpp`, `Master.h`; Test `MasterFidelityTests.swift`.

**Interfaces:** Produces stage type 5; probe `preset` (channels).

- [ ] **Step 1: Write the failing tests:** the shared pattern, plus `consoleSlewKnee` (slew 0.85, 0.97, 0.9999, 1.0 on `hot` plus a 12 kHz tone: the knee engaged, and 1.0 skips the stage's slew with `Float.greatestFiniteMagnitude`), `consoleChannelsAndDensity` (channels 8 / 32 / 64 x density 0 / 0.02 on `bass`), `consoleAirSweep` (air freq 8000...20000 and gain -3...6 per block: the Double cache compare and the coefficient swap).
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement** a line-for-line port of `ConsoleBusAccumulation` (`densLpCoeff`, `dcBlockR` at init from the creation rate; `maxDelta` ternary with `std::numeric_limits<float>::max()`; `softKneeDelta`; `satGain`, `biasB`, `tanhB = std::tanh(biasB)`, `satNormInv`; the `highShelf` via `SwiftBiquad` with `Float(airFreq)`, `Float(airGain)`; the guard; the DC blocker; the mix).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: master console bus in C++`.

---

### Task 10: The bus: adoption, bypass, reset generations, full chain

**Files:** Modify `Sources/GroovyDSP/Master.h/.cpp` (`GDSPMasterBus`, ruling 3), `include/GroovyDSP.h` (bus block); Test: create `Tests/GroovyBoxTests/MasterChainFidelityTests.swift`.

**Interfaces:** Consumes Tasks 3-9. Produces the bus API. `gdsp_master_bus_process`: for each stage `i < unit->count` with `appliedBypass[i] == 0`, the stage's process; `processedFrames += frames`; NULL unit or `frames <= 0`: no-op.

- [ ] **Step 1: Write the failing tests** (harness: the Swift side is a `MasterBusChain` (all Swift until Task 13, which sets `referenceMode = true` on it in these tests), the C++ side a bus + unit fed `GDSPMasterConfig(chain.latestConfigForTesting)` after each publish; same publishes and input; every comparison `bitIdentical`):
  - `fullChainDefaults`: the six stages of `makeMasterBusChain` order, all un-bypassed, 100 blocks of `hot`.
  - `fullChainEveryBypassCombination`: the 16 combinations of the four analog stages' bypass, 20 blocks each.
  - `bypassToggleResets`: `valve_bypass` 0 -> 1 -> 0 through `Config.setBypass(resetOnEnable: true)` while ringing: reset exactly at the re-enable adoption; and with `resetOnEnable: false` no reset.
  - `resetGenSkippedConfig`: two publishes between blocks (bypass on, then off with a reset bump): the bus adopts only the newest and still resets (the gen moved).
  - `rebuildThenBypassSameBlock`: a new chain (`chainGen` bumped, fresh unit) then a bypass publish before the next block: no reset of the fresh stages, the bypass applied.
  - `paramsOnlyWhenPresent`: a publish with only `tape_*` keys leaves the compressor's settings as before (keep-current-on-missing) on both sides.
  - `shorterBypassArray` (ruling 24): on the same chain (after one full adoption), a config whose bypass array is shorter than the stage count keeps each uncovered stage's applied bypass on both sides; and a DEBUG test that `MasterBusChain` asserts `bypass.count == effects.count` on publish.
  - `arbitraryOrder`: a chain Limiter, Valve, Compressor (tests may build any order): equal.
  - `busDoesNotAllocate`: 300 blocks with a publish every 3 blocks (params, bypass flips with resets, a rebuild every 60 with units built before the loop): malloc counter 0.
- [ ] **Step 2:** Run `swift test --filter MasterChainFidelityTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: C++ master bus adoption and full chain`.

### Task 11: Pass 4 as one C++ call

**Files:** Modify `Sources/GroovyDSP/Master.cpp`, `include/GroovyDSP.h` (pass-4 block); Test: create `Tests/GroovyBoxTests/Pass4FidelityTests.swift`.

**Interfaces:** Produces `gdsp_master_process` (ruling 7): if `fx`, `gdsp_fx_process_lane(fx, GDSP_FX_MASTER_LANE, masterL, masterR, {frames, stepSamples, NULL, NULL})`; `gdsp_master_bus_process`; `gdsp_soft_clip` on both; `peaks[0..1]` per ruling 16; if `outL` / `outR`, copy `frames` floats. NULL master buffers or `frames <= 0`: no-op.

- [ ] **Step 1: Write the failing tests** (the Swift side is today's pass-4 body copied into the test as `swiftPass4`: `fxChain.process(lane: masterLane)` on a reference `TrackFXChain`, the Swift chain, `PortableTanh.softClip`, `vDSP_maxmgv`, `memcpy`):
  - `processMasterMatchesSwiftPass4`: master lane filter + crush + stutter on, the full chain un-bypassed, 120 blocks of 512 with a BPM change (`stepSamples` 5512 -> 6818) at block 60 (the master stutter's grid): master buffers, output copies and peaks `bitIdentical`.
  - `fxNullSkipsMasterLane`, `outNullSkipsCopy`.
  - `peaksIgnoreNaN` (as item 3).
  - `processMasterDoesNotAllocate`: 200 blocks: malloc counter 0.
- [ ] **Step 2:** Run `swift test --filter Pass4FidelityTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit `feat: pass 4 as one C++ call`.

---

### Task 12: Master buffers in `TrackBuffers` (refactor, no behaviour change)

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (`masterL/R: inout [Float]` -> `masterBuffers: TrackBuffers` in both `sequencerRender`s, the chunk functions and `chunkCap`, which also takes `masterBuffers.capacity`; pass 4 still Swift: the master-lane FX and the soft clip on the buffer pointers, the Swift `MasterBusChain.process` through the chain's scratch pair (ruling 23)), `SequencerEngine.swift` (`let masterBuffers = TrackBuffers(tracks: 1, capacity: Int(GDSP_MAX_FRAMES))`), `TrackFXChain.swift` (`processTracks(..., master: TrackBuffers, ...)`), `Export/OfflineRender.swift` (its own `masterBuffers` of `OfflineRender.blockSize`)
- Migrate tests (behaviour unchanged): `AudioThreadSafetyTests`, `PipelineTests`, `SumMaskTests`, `SyncedLFOGridTests`, `Pass3FidelityTests`, `TrackFXChainTests`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, any other caller the build names.

- [ ] **Step 1:** Implement the Files list and migrate the tests.
- [ ] **Step 2:** `swift build` (no new warnings), then `swift test`. Expected: full suite PASS, every hash unchanged since Task 2, `AudioThreadSafetyTests` at zero.
- [ ] **Step 3:** Commit `refactor: master buffers in TrackBuffers`.

### Task 13: `MasterChainUnit` and the C++ path of `MasterBusChain`, with the reference path

**Files:**
- Create: `Sources/GroovyBox/DSP/MasterChainUnit.swift`
- Modify: `Sources/GroovyBox/DSP/MasterBusChain.swift`, `GroovyBox.xcodeproj`
- Test: `Tests/GroovyBoxTests/MasterBusChainCppTests.swift` (create); migrate `MasterBusTests` cases that use `TestGainEffect` to `referenceMode` (ruling 6)

**Interfaces:**
- Produces:
  - `final class MasterChainUnit` (`let handle: OpaquePointer`, `let types: [Int32]`, `init(effects: [MasterBusEffect], sampleRate: Int)`, deinit destroys).
  - `MasterBusChain`: `init(sampleRate: Int = Const.sampleRate)`; `Config` gains `var unit: MasterChainUnit?` and `var c: GDSPMasterConfig` (ruling 4; refreshed after every `edit`, the `effects` setter and `install`); a private `GDSPMasterBus *` created at init, destroyed in deinit; `var referenceMode: Bool` (setup only; ruling 20); `process(left:right:frameCount:sampleRate:)` (C++ path: acquire -> `gdsp_master_bus_adopt` + Swift bypass writes (ruling 6) -> `gdsp_master_bus_process` over the arrays; reference path: today's code verbatim on the caller's arrays); `processPass4(master: TrackBuffers, frames: Int, stepSamples: Int, fxChain: TrackFXChain, outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>, meter: MeterState)` (C++: acquire / adopt, `GDSPMasterBlock` with `fx = fxChain.referenceMode ? nil : fxChain.handle` (after running `fxChain.process(lane: masterLane)` itself in that case), peaks from a chain-owned `UnsafeMutablePointer<Float>` of 2, `meter.writePeak(index: MeterState.masterLeftIndex / masterRightIndex)`; reference: today's pass 4 in Swift, ruling 20, the Swift chain through the scratch pair of ruling 23); `adoptPending()` applies to both sides; `gainReductionDb` / `limiterGainReductionDb` per ruling 14; `busProbe() -> GDSPMasterBusProbe`, `stageProbe(_ i: Int) -> GDSPMasterStageProbe` (adopted unit; quiescent); DEBUG `latestUnitForTesting`.
- **Bus contract** (Task 10 review, finding 4; documented at `gdsp_master_bus_adopt` in `GroovyDSP.h`): `MasterChainUnit` must enforce it: the bus keeps the adopted unit between blocks, so a unit is freed only after a block has adopted its successor (the TripleBuffer release rule gives this when the unit rides in the config slot); every `acquire()` that returns true is followed by `gdsp_master_bus_adopt` before the next `gdsp_master_bus_process`; in `referenceMode` the chain adopts with a NULL unit, so the bus never holds a unit its owner may free.
- [ ] **Step 1: Write the failing tests:** `cppAndReferenceChainsAgree` (two chains built by the same `makeMasterBusChain`-style code, one in `referenceMode`, the same publishes (params, bypass toggles with resets, a rebuild via `install`) over 200 blocks of `hot` through `process(left:...)`: `bitIdentical`; the reference `busProbe().processedFrames == 0`); `processPass4Agrees` (the same through `processPass4` with a `TrackFXChain` pair, one in reference mode: outputs and meter peaks `bitIdentical`); `unitFreedOnWriterSide` (publish a chain, render, `install` another: a `weak` reference to the first `MasterChainUnit` is non-nil right after the block that adopts the second (the bus probe already names the second unit), nil after later publishes overwrite its slots); `gainReductionFromLatestUnit` (compressor engaged: `gainReductionDb` equals the stage probe's after a block; 0 for a fresh unpublished-to-audio rebuild); `effectsKeepTheirBypass` (after a render that adopts a bypass publish, `effects[i].bypass` equals the config's); `adoptPendingAppliesBoth` (quiescent: Swift effect fields such as `thresholdForTesting` and `tubeIndex` and the C++ probe both updated).
- [ ] **Step 2:** Run `swift test --filter MasterBusChainCppTests`. Expected: build failure.
- [ ] **Step 3: Implement** the Produces list. Static lazies the callback reads are touched in `SequencerEngine.warmAudioThreadGlobals()`.
- [ ] **Step 4:** `xcodegen generate`; run `MasterBusChainCppTests`, `MasterBusTests`, `MasterBusParamTests`, `MasterBusPersistenceTests`, `NewPatternTests`, `TypedParamsStressTests`. Expected: PASS.
- [ ] **Step 5:** Commit `feat: MasterBusChain runs the C++ bus`.

### Task 14: Wire pass 4 into the callback, the engine and export

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (pass 4 is one `masterBusChain.processPass4(...)` writing straight to `leftPtr` / `rightPtr`; the Swift soft clip, peaks and `memcpy` leave the callback), `SequencerEngine.swift` (`setFXReferenceForTesting` also sets `masterBusChain.referenceMode`), `Export/ExportSnapshot.swift` (the snapshot chain gets `referenceMode` from the engine before `adoptPending`), `TrackFXChain.swift` (doc comments, ruling 19)
- Migrate tests (behaviour unchanged): `AudioThreadSafetyTests`, `ConcurrentEditStressTests`, `ExportSnapshotTests`, `MasterBusParamTests` (Swift effect reads after a live render -> `stageProbe`), `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`.
- Test: create `Tests/GroovyBoxTests/MasterWiringCppTests.swift`

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `EngineRig`): `liveMasterMatchesReference` (all analog stages on with non-default params, master lane filter and stutter on, a `rebuildMasterChain` at callback 50, `valve_bypass` toggles at 100 / 140, `xform_core` and `tape_speed` changes at 180, `comp_mix` 0.6 from 200, a BPM change at 240; one rig in reference mode; 300 callbacks of 512: audible, `bitIdentical`, non-vacuity per Global Constraints); `exportLeavesLiveMasterAlone` (an export with RING OUT mid-play with a rebuild queued: the next live callback equals a twin rig's that did not export; the live bus probe unchanged); `stemsUsePortableSoftClip` (a stem export's samples equal `PortableTanh.tanh(lane) * 0.98` of the masked lane buffers); `exportEqualsPlayback` (`OfflineRenderTests.playback` against an export of the same pattern with the analog stages on: bit identical); `recordingTapSeesPass4Output` (a requested take's captured frames equal the device buffers times the master volume, as before).
- [ ] **Step 2:** Run `swift test --filter MasterWiringCppTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the Files list and migrate the tests.
- [ ] **Step 4:** `swift build` (no new warnings), then `swift test`. Expected: full suite PASS, no hash moved since Task 2 (a moved hash: do not re-record; it is a bug, Task 15 Step 3).
- [ ] **Step 5:** Commit `feat: master bus and pass 4 run in C++`.

### Task 15: Whole-app proof, zero allocations, release tripwire

**Files:** Modify `Tests/GroovyBoxTests/TrackFXPipelineIdentityTests.swift`, `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`, `Tests/GroovyBoxBench/ReleaseFidelityTests.swift`.

Also update `docs/engines/MASTER_BUS_EFFECTS.md`: it still names `vvtanhf` for the soft clip, which is the portable tanh since Task 2 (review of Tasks 1-2).

Also, from the review of Tasks 8-9: `masterStages` includes a non-finite input case per stage (NaN, a payload NaN, -NaN, +-inf, as `MasterFidelity.runNonFiniteInput`): the NaN payload's operand order is build-config sensitive, so release must be checked too.

Also, from the review of Tasks 8-9: `masterStages` must include a Valve case (its `exp2f` and `powf(x, 0.25)` sites are release-sensitive rewrites); optionally a standalone bit pin for those two sites over the bias and `mu` ranges.

- [ ] **Step 1: Write the tests.** In `TrackFXPipelineIdentityTests` (`both` extended with the master non-vacuity check): `masterEverywhere` (every reverb and delay type on some track, crush / stutter, all master stages on at non-default params, master lane filter, LFOs, BPM 97, LOOP x2, RING OUT; mix and stems), `masterHot` (the "master hot" benchmark settings), `songWithMaster` (a two-row song with a preset's master bus), `masterPresetLoadLive` (an `EngineRig` pair: `applyMasterBus` of a different preset at callback 80 and a transport restart (`rebuildMasterChain`) at 160). Each: audible, `bitIdentical` against `referenceMode` (print the peak difference anyway), differs from the analog-bypassed render. In `AudioThreadSafetyTests`, each counted from the **first** callback of a fresh engine: `masterChainFirstBlockNoAlloc` (all six stages un-bypassed before the first block), `masterRebuildFlurryNoAlloc` (an `install` between every block for 50 blocks), `masterBypassResetFlurryNoAlloc` (every analog bypass toggled each block, reset gens moving), `masterParamFlurryNoAlloc` (three `setAnalogParams` between two blocks), `stemExportWithMasterNoAlloc`, `pass4FirstBlockNoAlloc`. In `ReleaseFidelityTests`: `masterStages` (each stage type at 44.1 / 48 / 96 kHz, 3000 blocks of 512 of seeded `hot`, params re-drawn from the LCG every 50 blocks within each key's range, a reset every 500: the Swift release build against the one-stage unit, prints `RELEASE FIDELITY master <stage> <rate>: <blocks> blocks, 0 differing`), `masterFullChain` (the six-stage chain through `MasterBusChain` pairs, reference and C++, same publishes), `portableTanhRelease` (the Task 2 sweep, special values and `softClipLoopMatchesScalar` buffer lengths 1, 3, 7, 513, 4096 in release, where the loops are vectorised: `gdsp_soft_clip`, `PortableTanh.softClip` and the scalar all bit-equal).
- [ ] **Step 2:** Run the two debug suites. Expected: PASS; a failure is a bug in Tasks 3-14, fixed there.
- [ ] **Step 3:** Run every hash suite of Global Constraints. Expected: unchanged since Task 2. If one moved: prove the case `bitIdentical` through `referenceMode`, find the bug.
- [ ] **Step 4:** Run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ReleaseFidelity`. Expected: PASS, every `RELEASE FIDELITY` line 0 differing.
- [ ] **Step 5:** Commit `test: whole-app, allocation and release proof for the master bus`.

### Task 16: Docs, interleaved benchmark, verification

**Files:** Modify `docs/engines/MASTER_BUS_EFFECTS.md` (each stage runs in `Sources/GroovyDSP/Master*.cpp`, the oversampler in `Oversampler.h`; the Swift classes are the reference; "Lock-free hand-off" names `GDSPMasterConfig`, `MasterChainUnit`, `GDSPMasterBus`; "Bypass and reset on un-bypass" says the C++ bus applies them; "Export" and "Audio-thread rules" updated; the NY mix's plain-loop rounding and its measured figure; the soft clip section: the portable tanh and its accuracy), `docs/engines/TRACK_FX.md` (master lane in pass 4's C++ call), `CLAUDE.md` (pipeline: pass 4 is `gdsp_master_process` via `MasterBusChain.processPass4`, master buffers in a one-lane `TrackBuffers`, the soft clip is the portable tanh; GroovyDSP Structure: a Master bus bullet (unit, bus, `SwiftBiquad.h`, `Oversampler.h`, `PortableTanh.h`); UI-to-audio paragraph: the master chain config published as `GDSPMasterConfig` + `MasterChainUnit`; layer rule: every FX is C++ now, the Swift FX are the reference (ruling 19)), `docs/testing.md` (rows for `PortableTanhTests`, `MasterFidelityTests`, `MasterChainFidelityTests`, `Pass4FidelityTests`, `MasterBusChainCppTests`, `MasterWiringCppTests`, the new identity, allocation and release cases, `legacyMasterDifference`), `docs/plans/2026-12-09-fx-to-cpp-design.md` (status line: items 1-4 built; "VST3 notes": one bullet: the master stages call libm per sample (`tanhf` in Tape, Transformer, Valve (8 per sample, oversampled) and Console; `sinf` x4 in Tape; `log10f` and `powf(10, x)`, which Darwin may lower to `__exp10f`, in Compressor and Limiter), their biquad factories take fused sin / cos, and the master units clamp the rate to 96 kHz (Tape's delay lines): golden tests on Windows first, storage for 192 kHz; the soft clip and the oversampler taps are portable now), this plan ("Benchmark", the audit figures, the hand-check list). No manual change (nothing users see) unless the A/B shows a noticeable CPU drop (then one line in the release notes draft, not the manual).

- [ ] **Step 1:** Docs as listed.
- [ ] **Step 2: Interleaved A/B.** Build the Task 1 commit and the item head in two scratch worktrees (release); run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` A, B, A, B, A, B on an idle machine. Fill the table (median of the three means per case, change, head slower in n/3) and the `softclip` micro-benchmark lines. Expected: the master cases at or below baseline; no case slower in 3/3 by more than its run-to-run spread.
- [ ] **Step 3: tanh fallback (only if needed).** If cases are slower in 3/3 and the layout-only rebuild check (`GROOVY_BENCH_ONLY`, 5 interleaved pairs) pins the cost on the soft clip (the `softclip` micro-benchmark shows the portable tanh as the difference): first try the branch-free vectorisable form; only if that fails, switch both sides to the clamped 7/6 Pade, measure it against the portable tanh with the `APPLESWAP` harness (expected about -80 dB). A -80 dB soft clip breaks the design's -120 dB whole-app bar, so the item becomes `[?]` for the user's ear (TODO.md), not a hand-check entry the loop passes over: "the soft clip on any loud mix" with the figure. The stems switch with the mix (one soft clip, ruling 9), the `portableTanhGolden` table is regenerated from the Pade, and the hashes are re-recorded through `HashPin` with their figures. Any other real rise is a bug to fix before finishing.
- [ ] **Step 4:** Run the `groovy-verify` skill against the loop branch. Expected: `VERIFY: GREEN`.
- [ ] **Step 5:** Commit `docs: master bus and pass 4 run in C++` with the A/B summary and the hand-check entries with their figures.

**Note (Task 15 review):** a stem export still runs pass 4 (the master lane, the full master bus, the soft clip) every block and discards the result, since stems record the lane buffers. Not a regression: the Swift pass 4 did the same. Skipping it for stems is safe later (a CPU saving for stem exports only); when it lands, relax the stems expectations that the export's C++ bus ran (`AudioThreadSafetyTests.stemExportWithMasterNoAlloc`, `TrackFXPipelineIdentityTests.expectMasterRan`). TODO comment at `OfflineRender.Pass.block`.

## Hand-check list

Expected from Task 2: "Compressor MIX below 100% (NY parallel) with Tape, Transformer or Valve on: listen for any change against the last build" with the measured `APPLESWAP` figure (only if above -120 dB). The soft-clip swap is expected at about -138 dB (no entry). Task 16 Step 3 adds the soft clip only if the Pade fallback is taken. Item 2's entries (Pitch-Shift delay, Modal reverb and Per-Band delay with bypass / send toggles; a full mix through Tape, Transformer and Valve with a bypass toggle) stay on the batch list.

- **Task 2 (measured):** "Compressor MIX below 100% (NY parallel) with Tape, Transformer or Valve on: listen for any change against the last build": -78.2 dB at MIX 0.6, -80.7 dB at MIX 0.9 (threshold -24, Tape / Transformer / Valve at defaults; the compressor alone -144.5 / -150.5 dB, amplified by the stages' 20-30 Hz float32 high-passes).

## Benchmark

(Task 1 records the baseline commit; Task 16 fills the interleaved table: Case | Baseline (ms) | Head (ms) | Change | Head slower in, and the `softclip` micro-benchmark ns/sample per variant.)

Baseline commit (Task 1): `4b36ec6` (`test: benchmark cases for the master stages`).

Task 2 `softclip` micro-benchmark (release, one run, ns per sample): `vvtanhf` + `vDSP_vsmul` 0.745, portable Swift 1.634, portable C++ 1.883 (5.3 before `#pragma clang loop vectorize(enable)`: clang did not vectorise the loop on its own), clamped 7/6 Pade 0.490. The portable soft clip costs about 0.9 ns per sample more than `vvtanhf`, about 1 us per 512-frame stereo callback (about 0.1% of the 0.93 ms "master analog" mean); Task 16's interleaved A/B decides.

**Task 16 interleaved A/B (2026-12-11).** Release, `StreamingBenchmark`, run A B A B A B on an idle machine; A = the Task 1 baseline `4b36ec6`, B = the item head with every code change (`607b8a0`; later commits are tests and docs only). Baseline and Head are the median of the three means; "Head slower in" counts the interleaved pairs where B's mean was higher.

| Case | Baseline (ms) | Head (ms) | Change | Head slower in |
|---|---|---|---|---|
| Waveguide | 0.532 | 0.533 | +0.2% | 1/3 |
| PitchSweepDrum | 0.567 | 0.568 | +0.3% | 3/3 |
| DualOscNoise | 0.727 | 0.727 | +0.0% | 1/3 |
| MetallicPartials | 0.515 | 0.518 | +0.6% | 2/3 |
| MetallicPartials heavy | 1.116 | 1.125 | +0.8% | 3/3 |
| LayeredTransient | 0.613 | 0.612 | -0.0% | 2/3 |
| KarplusStrong | 1.143 | 1.145 | +0.1% | 1/3 |
| Modal | 0.505 | 0.510 | +1.1% | 3/3 |
| Modal heavy | 0.790 | 0.795 | +0.6% | 3/3 |
| FM2Op | 0.570 | 0.573 | +0.5% | 2/3 |
| FM4Op | 1.242 | 1.203 | -3.2% | 1/3 |
| FM4Op heavy | 1.578 | 1.529 | -3.1% | 1/3 |
| PhaseDist | 0.900 | 0.906 | +0.7% | 2/3 |
| VOSIM | 0.510 | 0.514 | +0.8% | 2/3 |
| VOSIM heavy | 0.731 | 0.736 | +0.7% | 3/3 |
| Pulsar | 0.360 | 0.371 | +2.9% | 3/3 |
| Stochastic | 0.296 | 0.298 | +0.7% | 3/3 |
| Scanned | 0.432 | 0.445 | +2.8% | 3/3 |
| Scanned heavy | 1.371 | 1.381 | +0.7% | 3/3 |
| QuindarTone | 0.385 | 0.404 | +4.8% | 3/3 |
| Waveguide all filters | 1.034 | 1.055 | +2.1% | 2/3 |
| Waveguide all ladders | 1.819 | 1.748 | -3.9% | 0/3 |
| Waveguide ladders switching | 1.556 | 1.514 | -2.7% | 1/3 |
| Waveguide all screams | 1.593 | 1.595 | +0.1% | 2/3 |
| Waveguide screams switching | 1.624 | 1.627 | +0.2% | 3/3 |
| Waveguide all screams top | 1.781 | 1.786 | +0.3% | 2/3 |
| Waveguide screams switching top | 1.834 | 1.809 | -1.4% | 1/3 |
| Waveguide all ladders top | 1.906 | 1.894 | -0.7% | 1/3 |
| Waveguide ladders switching top | 1.616 | 1.618 | +0.1% | 3/3 |
| Waveguide all filters steady | 0.963 | 0.971 | +0.8% | 2/3 |
| Waveguide all ladders steady | 1.697 | 1.633 | -3.8% | 1/3 |
| Waveguide all screams steady | 1.450 | 1.451 | +0.1% | 2/3 |
| Waveguide sends | 0.631 | 0.634 | +0.4% | 2/3 |
| Waveguide sends switching | 0.637 | 0.648 | +1.8% | 3/3 |
| Waveguide PerBand sends | 0.646 | 0.655 | +1.3% | 3/3 |
| Waveguide PITCH sends | 0.638 | 0.667 | +4.5% | 3/3 |
| Waveguide BBD sends | 0.657 | 0.687 | +4.5% | 3/3 |
| Waveguide WG sends | 0.634 | 0.662 | +4.5% | 3/3 |
| Waveguide delays modulated | 0.639 | 0.640 | +0.1% | 3/3 |
| Waveguide envelopes | 1.077 | 1.079 | +0.2% | 2/3 |
| Waveguide crush stutter | 0.540 | 0.542 | +0.3% | 2/3 |
| Waveguide Spring sends | 0.628 | 0.632 | +0.6% | 2/3 |
| Waveguide Diffusion sends | 0.663 | 0.663 | -0.0% | 2/3 |
| Waveguide Granular sends | 0.683 | 0.686 | +0.4% | 3/3 |
| Waveguide Plate sends | 0.608 | 0.613 | +0.8% | 3/3 |
| Waveguide Modal sends | 0.688 | 0.712 | +3.5% | 3/3 |
| Waveguide reverbs modulated | 0.675 | 0.678 | +0.5% | 3/3 |
| Waveguide master analog | 0.923 | 0.864 | -6.4% | 0/3 |
| Waveguide master hot | 0.926 | 0.869 | -6.2% | 0/3 |
| Waveguide master switching | 0.765 | 0.732 | -4.4% | 0/3 |

Mean change +0.20%, median change +0.38%. The three master cases, where the analog stages run, drop 4.4-6.4% (0/3 slower). By p99 they drop 4.9-5.9% too (master analog 1.033 -> 0.972 ms). Every run passed.

Soft-clip micro-benchmark (release, B, three runs, ns per sample): `vvtanhf` + `vDSP_vsmul` 0.741 / 0.744 / 0.773, portable Swift 1.627 / 1.633 / 1.698, portable C++ 1.871 / 1.941 / 1.952, clamped 7/6 Pade 0.486 / 0.487 / 0.508.

**Layout-only check.** Several cases with only the default master (Compressor and Limiter on, the analog stages bypassed) were slower in 3/3: QuindarTone +4.8%, the PITCH / BBD / WG sends +4.5%, Modal sends +3.5%, Pulsar +2.9%, Scanned +2.8%. Both sides were rebuilt with a layout-only change (an unused `noinline` C++ function appended to `GroovyDSP.cpp`). Then 10 of those cases plus Waveguide ran over 5 interleaved pairs (`GROOVY_BENCH_ONLY`). The means are bimodal on both sides: QuindarTone sits at 0.385 or 0.401 ms, a 4% step, and each run lands in one mode. The 3/3 medians came from B landing in the slow mode more often. Within the fast mode, over all 8 runs per side, B is +0.3% to +0.8% slower (Waveguide +0.34%, QuindarTone +0.55%, PITCH sends +0.60%, Pulsar +0.76%). That is about 2-3 us per 512-frame callback, about 0.02% of the 11.6 ms budget. The micro-benchmark puts about 1.2 us of it on the portable soft clip (1.15 ns more per sample than `vvtanhf`, 1024 samples); the rest is the C++ Compressor and Limiter at defaults against the Swift ones, or layout. It is a real but small cost on the default master, far below the run-to-run mode step. It is outweighed wherever the analog stages run.

**Pade fallback (Step 3): not taken.** No master case rose (all three -4% to -6%). The soft clip is already the branch-free, vectorised loop. Its share of the residual (about 1.2 us per callback) does not justify a -80 dB sound change and a `[?]` item. The portable tanh stays, and the soft clip gets no hand-check entry.
