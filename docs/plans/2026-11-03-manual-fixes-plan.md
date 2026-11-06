# Fixes From the Manual Work (Section A) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Correct the eleven behaviours the manual writers found wrong (BBD runaway feedback, TAPE MIX comb, SPRING DRIVE loudness, WGUIDE pitch, Golomb 7 / 8, the hidden VALVE TUBE choice, four wrong tooltips, hidden limiter knobs, silent Save / Open failures, stale engine notes, the manual text).

**Architecture:** Each DSP fix is local to one existing Swift effect in `Sources/GroovyBox/DSP/` (BBD, Tape, Spring, Waveguide delay); no new stage, no C++ change. UI fixes touch the FX sections, the dynamics panel and ContentView; Save / Open move into a testable `PresetFileIO` enum. Docs and manual follow last.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, Accelerate. No GroovyDSP change.

**Spec:** `docs/plans/2026-11-03-fixes-stability-design.md`, section **A** plus the "Builder-check rulings" for A1-A9 and the beta rule. Read CLAUDE.md first (Gotchas: gain inside a feedback loop, normalise before saturation, tests must check what the app publishes).

## Global Constraints

- Beta rule (user, 2026-11-03): fixes may change how existing presets and sessions sound; the batch report says what changed (Task 11 writes that list).
- Swift 6, macOS 14+, no external dependencies. No emojis anywhere. Use "Polytope" in user-facing strings, "GroovyBox" in code.
- Audio thread (the FX `process` methods run in the render callback's pass 3): no allocation, no locks, no ObjC bridging, no new lazy globals. Everything new is preallocated in `init` or is a scalar.
- A1 ruling: in-loop saturator `tanh(D*x)/D` (slope 1 at every DRIVE), today's makeup moved to the wet output so the first echo keeps today's level; same for chip 3's hard clip. Test: FDBK 0.9, TIME 250 ms, DRIVE 3 decays below -60 dB within 30 s.
- A2 ruling: dry path delayed at every MIX value; the single-peak test sets flutter to 0.
- A3 ruling: the "do NOT divide by drive (d8615e5)" comment is overturned; compensation measured at a -12 dBFS input; RMS spread < 1.5 dB across DRIVE.
- A4 ruling: retune per block from the current IMPED so the strongest mode of pair (lines 0 and 3) lands at FREQ; the other pair keeps its preset interval; computed off the per-sample path. Test: Unison and Fifth at IMPED 1, 2, 4, peak within 3 % of FREQ, searched within half an octave.
- A5: order 7 = `0 1 4 10 18 23 25`, order 8 = `0 1 4 9 15 22 32 34`, fitted to the track length as today.
- A9 ruling: saving is a testable function; the title changes only after a successful write.
- Identity guards: only the guards listed under "Guards that move" may change, each re-recorded in the commit of the fix that moves it, with the reason in the commit body. Any other guard that moves is a bug.
- Commits: prefix `fix:` (every task, docs included), first line < 70 chars, end with the session's attribution lines. Never commit this plan file.
- No new source file is planned. If an implementer adds one under `Sources/`, run `xcodegen generate` and commit `GroovyBox.xcodeproj` with it.

## Rulings

- Ruling: the four effects stay Swift and are fixed in place; no C++ port — they are existing Swift FX called from pass 3, the spec asks for corrections not a port, and the added per-sample work is one multiply (BBD, Spring) and one ring-buffer write + read (Tape) — cost if wrong: a later C++ port of the FX carries these fixes over by hand.
- Ruling (A1): the wet makeup `D / denom` is a per-block scalar, not ramped — under DRIVE modulation today's `denom` already steps per block inside the saturator, so this is no new step — cost if wrong: a faint zipper on a fast DRIVE LFO, fixable with a `BlockRamp`.
- Ruling (A1): `OfflineRenderTests.ringOutCapped` relied on BBD FDBK 0.9 never dying. It moves to TIME 1365 ms (the BBD's longest), where 0.9 per repeat takes about 80 s to fall 54 dB, still past the 30 s cap — the test is about the cap, not about BBD runaway — cost if wrong: if the kick's repeats fall faster than estimated the test fails and needs a longer-lived source (Task 1 Step 6 checks).
- Ruling (A2): the dry delay uses the same `CircularBuffer` write-then-`read(offset: 256)` convention as the wet read, so both paths sit on the same sample (255 samples effective, as the wet path is today) — cost if wrong: a 1-sample offset still combs above 20 kHz only.
- Ruling (A2): `TapeMachine mix=0 is dry signal` is rewritten to expect the dry signal 255 samples late; bypass stays an undelayed pass-through — the spec delays the dry at every MIX; bypass is not MIX — cost if wrong: toggling TAPE shifts the mix by 5.8 ms (it already did at MIX 100 %).
- Ruling (A3): makeup `g(D) = tanh(0.25 * 1.2) / tanh(0.25 * D)`, all `Float`, multiplying the saturator output; it is peak-normalised at -12 dBFS (0.25) and referenced to the default DRIVE 1.2, so `g(1.2)` is exactly 1 and default-DRIVE Spring renders stay bit-identical — cost if wrong: hotter inputs at low DRIVE come out up to about +1 dB louder than at high DRIVE (above the -12 dBFS calibration point).
- Ruling (A3): the makeup ramps per sample with a `BlockRamp` under DRIVE modulation (like TONE), steps never — cost if wrong: none beyond one ramp per block.
- Ruling (A4): "strongest mode" is the pair's lowest mode, from the closed form below. For lines A (self-coefficient `+c`) and B (`-c`) with frequencies `fA`, `fB`, the lossless pair's modes satisfy `Z * tan(pi f / fA) + tan(pi f / fB) = 0`; at `Z = 1` the lowest is `1 / (1/fA + 1/fB)` (what the manual measured). That root is the pitch the pair is heard at (at `Z = 1` the pair is one loop with all harmonics of it) — cost, measured: at high IMPED on Unison the octave-up mode is +5.5 dB above the FREQ peak (IMPED 4); the spectral test (peak at FREQ within half an octave) still holds.
- Ruling (A4): each pair is retuned by its own root: pair (0, 3) so its lowest mode is `FREQ * r0` (`r0 = 1`), pair (1, 2) so its lowest mode is `FREQ * r1` — this is "keeps its preset interval" (Fifth: the second pair rings a fifth above FREQ), and the existing 15-cent test on the Fifth's second resonance keeps its meaning — cost if wrong: Custom / Metal second-pair intervals differ from a uniform-scale reading; by ear only.
- Ruling (A4): IMPED modulation moves the line lengths now, so it glides like FREQ (snap only when both `off.freq` and `off.impedance` are 0), and gets a no-click test — cost if wrong: zipper under IMPED LFO.
- Ruling (A5): on 16 steps the hit counts do not change (order 7: 4, order 8: 5); only positions move (order 7 `0 1 4 10`, order 8 `0 1 4 9 15`). The builder-check note "fewer hits" does not hold; recorded, no action.
- Ruling (A6): the menu shows the tube names from `ValveAmplifier`'s table: 12AX7, 12AU7, EF86, 6SL7, Custom (tags 0-4), labelled TUBE, placed after DRIVE like TAPE's SPEED — cost if wrong: a label tweak.
- Ruling (A8): DYNAMICS bypasses the compressor only (`comp_bypass`), so its button hides only the compressor half; the LIM knobs and meter stay visible; the button's tooltip says so — cost if wrong: a layout tweak.
- Ruling (A9): `PresetFileIO` lives in `Models/GroovyPreset.swift` (no new file, no xcodegen), returns `ExportFailure?` (file name + reason, reused from export), reason = `error.localizedDescription` as the export alert does; Open failures leave the session untouched — cost if wrong: a reason string reads technical (decode errors).
- Ruling: the release bench (`StreamingBenchmark`) does not exercise BBD, Tape, Spring or the Waveguide delay (it runs delay type 1 and reverb type 1); it is run as the gate (no regression), with no new bench case — the added work is per block or one scalar op per sample — cost if wrong: an unmeasured cost in those four effects, bounded by the code shape.
- Ruling (plan review 1): SPRING ramps DRIVE and the makeup together with two `BlockRamp`s (`driveRamp`, `makeupRamp`, same `modulated` flag and frames, as `toneRamp` / `toneCoeffRamp`), so the tanh argument and its compensation never disagree within a block; `k` is calibrated against a mutant that steps both per block. `driveMakeup` uses one shared Float expression for both tanh calls, so `g(1.2) == 1` exactly — cost if wrong: a guard (`spring-default`) moves and the step catches it.
- Ruling (plan review 2): the (1.003, 0.997) pair has `q > 1`, so its root lies near 0.4985 in `(0.5/q, 0.5)`; the known-values test asserts `lo < x < hi` with the plan's own bracket, not `(0.5, 1)` — cost if wrong: a correct root fails the test.
- Ruling (plan review 3): WGUIDE computes its `presetChanged` / `impedanceChanged` flags before `cachedPreset` / `cachedImpedance` are overwritten; `reset()` sets `cachedImpedance = -1`; the Task 4 report gives the level of the 2 x FREQ mode against the FREQ peak for Unison at IMPED 4 — cost if wrong: a stale `pairScale` after a preset change or reset.
- Ruling (plan review 4): the BBD decay test also asserts that the output peak falls in the first echo window, never later — a later peak would mean a repeat grew — cost if wrong: none.
- Ruling (plan review 5): `ringOutCapped` has no fallback; the report records the measured first-echo level and the last-second peak at TIME 1365 — cost if wrong: if it ends before the cap, the controller picks a new source.
- Ruling (plan review 6): `tapeHalfMixSinglePeak` sets `tape_wow: 0` as well as flutter 0, so the read offset is exactly 256 — cost if wrong: none.
- Ruling (plan review 7): the SPRING level test drives both channels with the same sine (`driveReverbModulated` with no offsets), so `monoIn` sits at the -12 dBFS calibration point — cost if wrong: none.
- Ruling (plan review 8): `tubeChoiceIsSaved` also checks the live `ValveAmplifier` in the loaded chain through a new internal `var tubeIndex: Int { tubeIdx }` — tests must check what the app plays (CLAUDE.md gotcha) — cost if wrong: none.
- Ruling: no `docs/engines` fact outside the spec's list (Waveguide engine description, kick / snare / hat default tables, tape parameter table, plus the sections Tasks 1-8 change) is rewritten — CLAUDE.md asks docs to follow DSP changes, and the spec names the stale parts — cost if wrong: other stale notes stay until found.

## Guards that move

`Tests/GroovyBoxTests/ModulationGoldenTests.swift` (bit-identity fingerprints of each effect alone):

| Guard | Moves in | Why |
|---|---|---|
| `bbd-default` | Task 1 | FDBK 0.5 passes the loop saturator, which changes (A1) |
| `bbd-pt2399-lfo` | Task 1 | FDBK 0.85 through chip 3's clip (A1) |
| `spring-tight` | Task 3 | DRIVE 2.7 gets level compensation (A3) |
| `waveguide-default` | Task 4 | line lengths retuned (A4) |
| `waveguide-metal` | Task 4 | line lengths retuned (A4) |

Must stay bit-identical: `spring-default` (DRIVE 1.2, makeup exactly 1), every other golden case, `CleanupRenderIdentityTests`, `TrackLengthIdentityTests`, `VelocityIdentityTests`, `FMBitIdentityTests`, `BackgroundExportTests` and every other hashed render (default sessions have delay and reverb off and TAPE bypassed, and no guard uses Golomb 7 or 8). Re-record procedure: run the case, copy the printed fingerprint into `expected`, and say in the commit body which guard moved and the fix that moved it. Never re-record a guard not in the table.

## Review Focus

1. LFO on a changed parameter (BBD DRIVE / FDBK, Spring DRIVE, Waveguide IMPED) must not click — Task 3 adds `(2, .rvDrive)` to `rampedNoClicks`, Task 4 adds `(5, .dlImpedance)` to `lineLengthNoClicks`.
2. Re-enabling TAPE mid-play must not replay stale dry audio from before the bypass — Task 2 test `resetClearsDryLine`.
3. Hot input (full scale) into BBD at FDBK 0.9, DRIVE 3 on every chip must still die away and never exceed its first echo — Task 1 test uses amplitude 1.0 on all four chips.
4. Waveguide at the FREQ knob's extremes (40 Hz, 2000 Hz) on every preset and IMPED 1 / 4 stays finite and bounded (lines get shorter after retuning) — Task 4 test `extremesStayFinite`.
5. A failed Open must leave the current session (name and pattern) untouched, and a failed Save must not rename the window — Task 8 tests.

---

### Task 1: BBD feedback always dies away (A1)

**Files:**
- Modify: `Sources/GroovyBox/DSP/BBDDelay.swift` (`saturate`, `process` hoists, wet mix lines 379 / 412)
- Test: `Tests/GroovyBoxTests/BBDDelayTests.swift`, `Tests/GroovyBoxTests/ModulationGoldenTests.swift`, `Tests/GroovyBoxTests/OfflineRenderTests.swift` (`ringOutCapped`)

**Interfaces:** Produces nothing other tasks use.

- [ ] **Step 0: Baseline bench (for Task 9).** On the untouched branch run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` and keep the mean and p99 columns in the task report.
- [ ] **Step 1: Write the failing test** in `BBDDelayTests`:

```swift
@Test("FDBK 0.9 at DRIVE 3 dies below -60 dB within 30 s", arguments: [0, 1, 2, 3])
func feedbackDiesAway(chip: Int) {
    let e = BBDDelay(sampleRate: 44100)
    e.updateParams(["dl_chip": Double(chip), "dl_time": 250, "dl_feedback": 0.9,
                    "dl_drive": 3, "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0, "dl_mix": 1])
    var sig = [Float](repeating: 0, count: 44100 * 30)
    let burst = renderSine(freq: 200, amp: 1.0, seconds: 0.1)
    sig.replaceSubrange(0..<burst.count, with: burst)
    let out = driveDelayEngine(e, signal: sig)
    let peak = out.map(abs).max()!
    let lastSecond = out.suffix(44100).map(abs).max()!
    #expect(peak > 0.05)
    // The loudest sample lies in the first echo (250 ms after the 0.1 s burst), never later.
    let peakIndex = out.indices.max { abs(out[$0]) < abs(out[$1]) }!
    #expect(peakIndex < Int(0.40 * 44100), "chip \(chip): peak at \(peakIndex)")
    #expect(lastSecond < peak * 0.001, "chip \(chip): \(20 * log10(lastSecond / peak)) dB")
}
```

- [ ] **Step 2: Run** `swift test --filter BBDDelayTests.feedbackDiesAway`. Expected: FAIL on every chip (sustains).
- [ ] **Step 3: Implement.** In `saturate`: chips 0-2 return `tanhApprox(x * drive) / drive`; chip 3 returns `max(-1.2, min(1.0, x * drive)) / drive`. Drop the `denom` parameter from `saturate`. In `process` hoist `let wetGain = drive / (0.5 * (drive + tanhApprox(drive)))` (today's denominator) and multiply `wetL` / `wetR` by it just before the mix (after the chip-3 DC blocker). Rewrite both saturator comments: slope 1 at every DRIVE keeps the loop gain at FDBK (CLAUDE.md gotcha), makeup now outside the loop, first echo unchanged.
- [ ] **Step 4: Run** `swift test --filter BBDDelayTests`. Expected: all pass, including both "Drive level discipline" tests (at FDBK 0 the output is mathematically unchanged).
- [ ] **Step 5: Re-record** `bbd-default` and `bbd-pt2399-lfo` in `ModulationGoldenTests` (run `swift test --filter ModulationGoldenTests`, copy the two printed fingerprints). All other cases must pass unchanged.
- [ ] **Step 6: Move `ringOutCapped`** to `$0.dlTime = 1365` (keep FDBK 0.9, MIX 1) and update its comment (repeats now die, but take about 80 s at this TIME). Run `swift test --filter OfflineRenderTests`. Expected: PASS (`file.left.count == N + 30 * Const.sampleRate`). Record in the task report the measured first-echo level and the peak of the last second before the cap (a one-off probe, not committed). No fallback: if it ends early, stop and report.
- [ ] **Step 7: Run** `swift test`. Expected: green except nothing; `DelayStabilityTests`, `DelayModulationTests`, `AudioThreadSafetyTests` unchanged.
- [ ] **Step 8: Commit** `fix: BBD feedback loop gain never exceeds FDBK` with a body naming the two re-recorded guards and the `ringOutCapped` change.

### Task 2: TAPE MIX blends without comb filtering (A2)

**Files:**
- Modify: `Sources/GroovyBox/DSP/TapeMachine.swift` (`init`, `reset`, `process`)
- Test: `Tests/GroovyBoxTests/MasterBusTests.swift` (new tests next to `tapeMachineDryMix`, which is rewritten)

**Interfaces:** Produces nothing other tasks use.

- [ ] **Step 1: Write the failing tests** in `MasterBusTests`:
  - `tapeHalfMixSinglePeak`: TapeMachine, params defaults with `tape_flutter: 0`, `tape_wow: 0`, `tape_noise: 0`, `tape_mix: 0.5`, `bypass = false`; 4096 frames, impulse 0.5 at index 100 on both channels. Let `p` = index of max |left|. Expect `abs(p - 355) <= 3`; `max |left[0..<340]| < 1e-3 * |left[p]|` (nothing before the aligned peak); and no second copy: `max |left[(p+200)..<(p+300)]| < 0.25 * |left[p]|`.
  - `tapeMachineDryMix` (rewrite): constant 0.5 input, `tape_mix: 0`, 1024 frames: `left[i] == 0` for `i < 255`, `abs(left[i] - 0.5) < 0.001` for `i >= 255`.
  - `resetClearsDryLine`: MIX 0, process 1024 frames of 0.8, call `reset()`, process 1024 frames of 0: every output sample is exactly 0.
- [ ] **Step 2: Run** `swift test --filter MasterBusTests`. Expected: `tapeHalfMixSinglePeak` and the rewritten dry test FAIL.
- [ ] **Step 3: Implement.** Add `private var dryLineL, dryLineR: CircularBuffer` (capacity 260, allocated in `init`), cleared in `reset()`. In the sample loop write `dryL` / `dryR` into them and read `read(offset: Int(nominalDelay))` as `alignedDryL` / `alignedDryR`, used only in the final blend `alignedDry * (1 - mix) + c * mix`. The input envelope follower keeps the undelayed dry. Replace the "Headroom" comment's neighbours with a short note that the dry is aligned to the wet read (as in `ValveAmplifier`).
- [ ] **Step 4: Run** `swift test --filter "MasterBusTests|TapeWowFlutterTests|MasterBusParamTests"`. Expected: PASS, including "Tape enable/bypass is roughly level-neutral" and "Tape makeup is calibrated"; if a level test moves out of its band, report the measured number (the comb removal is the cause) and stop for the controller.
- [ ] **Step 5: Commit** `fix: TAPE delays its dry path so MIX does not comb`. No golden guard covers Tape; say so in the body.

### Task 3: SPRING DRIVE changes character, not level (A3)

**Files:**
- Modify: `Sources/GroovyBox/DSP/SpringReverb.swift` (fields, `reset`, `process` lines 249-251)
- Test: `Tests/GroovyBoxTests/ReverbCalibrationTests.swift`, `Tests/GroovyBoxTests/ReverbModulationTests.swift`, `Tests/GroovyBoxTests/ModulationGoldenTests.swift`

**Interfaces:**
- Produces: `static func driveMakeup(_ drive: Float) -> Float` on `SpringReverb` (internal), `tanh(0.25 * 1.2) / tanh(0.25 * drive)` in `Float`.

- [ ] **Step 1: Write the failing tests.**
  - In `ReverbCalibrationTests`: `@Test("Spring DRIVE keeps the level within 1.5 dB at -12 dBFS") func springDriveLevelFlat()`: for DRIVE in `[0.5, 1.0, 1.2, 2.0, 3.0]`, a fresh `SpringReverb` with defaults and `rv_mix: 1`, input `renderSine(freq: 220, amp: 0.25, seconds: 2)` on both channels via `driveReverbModulated(e, signal:, offsets: { _ in [] })`, so `monoIn` is the -12 dBFS calibration point; RMS of the output over `0.5 s..2 s`; expect `max(dB) - min(dB) < 1.5`.
  - `@Test func springMakeupIsOneAtDefault() { #expect(SpringReverb.driveMakeup(1.2) == 1) }`.
  - `driveMakeup` body uses one Float helper for both calls, e.g. `func t(_ d: Float) -> Float { tanh(0.25 * d) }; return t(1.2) / t(drive)`.
- [ ] **Step 2: Run** `swift test --filter ReverbCalibrationTests`. Expected: the level test FAILS (span several dB), the makeup test does not compile.
- [ ] **Step 3: Implement.** `let saturated = tanh(monoIn * driveNow) * makeupNow`, with `driveNow` / `makeupNow` from two new ramps `private var driveRamp = BlockRamp()` and `private var makeupRamp = BlockRamp()`, both begun with `modulated: off.drive != 0` and the same frames (targets `drive` and `Self.driveMakeup(drive)`), advanced together per sample and landed together, exactly as `toneRamp` / `toneCoeffRamp`; reset both in `reset()` and on `fresh`. Unmodulated, both use their block values directly. Replace the "do NOT divide by drive afterwards (see d8615e5)" comment: the old comment is overturned by A3 (2026-11-03); the gain is level compensation measured at -12 dBFS, so DRIVE changes grit, not level; it is exactly 1 at the default 1.2.
- [ ] **Step 4: Run** `swift test --filter "ReverbCalibrationTests|ReverbTests"`. Expected: PASS.
- [ ] **Step 5: Add `(2, .rvDrive, k)`** to `ReverbModulationTests.rampedNoClicks`. Calibrate `k` by the file's mutation procedure: measure the shipped ratio and a mutant that steps both drive and makeup per block (no ramps); `k` = geometric mean of the two; record both numbers in the doc comment table. Run `swift test --filter ReverbModulationTests`. Expected: PASS (and `targetIsAudible` for `(2, .rvDrive)` still passes).
- [ ] **Step 6: Re-record** `spring-tight` only. `spring-default` must pass unchanged; if it moves, the makeup is not exactly 1 at 1.2: fix the code, do not re-record.
- [ ] **Step 7: Commit** `fix: SPRING DRIVE is level-compensated` naming the moved guard.

### Task 4: WGUIDE rings at FREQ (A4)

**Files:**
- Modify: `Sources/GroovyBox/DSP/WaveguideDelay.swift` (new static helper, cache fields, read-offset block lines 159-202)
- Test: `Tests/GroovyBoxTests/WaveguideDelayTests.swift`, `Tests/GroovyBoxTests/DelayModulationTests.swift`, `Tests/GroovyBoxTests/ModulationGoldenTests.swift`

**Interfaces:**
- Produces: `static func pairRoot(impedance: Double, ratioA: Double, ratioB: Double) -> Double` on `WaveguideDelay` (internal): the lowest mode of a lossless pair, as a fraction `x` of line A's frequency (mode = `x * fA`), where line A takes `+c` (line 0, line 1) and line B takes `-c` (line 3, line 2).

Algorithm (the tests do not determine it): with `q = ratioA / ratioB`, solve `f(x) = Z * tan(pi * x) + tan(pi * x * q) = 0`. If `abs(ratioB / ratioA - 1) < 1e-9` return 0.5. Otherwise `f` is strictly increasing on `(lo, hi)` with `lo = min(0.5, 0.5 / q)`, `hi = min(max(0.5, 0.5 / q), 1.0)`, from minus infinity to a positive value; bisect 50 times in `Double` starting from `lo + 1e-12 ... hi - 1e-12`. No allocation.

- [ ] **Step 1: Write the failing tests.**
  - `pairRootSeriesAtUnitImpedance`: `abs(WaveguideDelay.pairRoot(impedance: 1, ratioA: 1, ratioB: 3) - 0.75) < 1e-6` and for `(1, 1.006)` `abs(x - 1 / (1 + 1 / 1.006)) < 1e-6`.
  - `pairRootKnownValues`: Fifth pair (1, 3) at Z 2 is in `0.82...0.84`, at Z 4 in `0.89...0.91`; equal ratios return 0.5; for pairs (1.5, 2.0) and (1.003, 0.997) at Z 1, 2, 4 the root satisfies `lo < x < hi` with the bracket above (for (1.003, 0.997), `q > 1`: about 0.4985, inside `(0.5/q, 0.5)`) and `abs(f(x)) < 1e-6`.
  - `@Test("strongest ring sits at FREQ", arguments: [(0, 1.0), (0, 2.0), (0, 4.0), (1, 1.0), (1, 2.0), (1, 4.0)]) func ringsAtFreq(preset: Int, imped: Double)`: for FREQ in `[220, 440]`, params `dl_freq`, `dl_preset`, `dl_impedance`, `dl_loss: lossForDecay(2.0)`, `dl_drive: 1`, `dl_mix: 1`; `ringNoise`, `dominantFreq(out, lo: freq / sqrt(2), hi: freq * sqrt(2))`; expect `abs(found / freq - 1) < 0.03`.
  - `extremesStayFinite`: every preset, IMPED 1 and 4, FREQ 40 and 2000, `ring(engine, seconds: 1)`: all finite, `max |out| < 4`.
- [ ] **Step 2: Run** `swift test --filter WaveguideDelayTests`. Expected: `ringsAtFreq` FAILS (Fifth Z 1 near 165 / 330 Hz), `pairRoot` tests do not compile.
- [ ] **Step 3: Implement.** Add `pairRoot`. Add `private var cachedImpedance: Float = -1` (set back to -1 in `reset()`) and `private var pairScale: (Double, Double) = (1, 1)`. Compute `let presetChanged = preset != cachedPreset`, `let impedanceChanged = impedance != cachedImpedance` before anything overwrites the caches. The recompute condition becomes `presetChanged || freq != cachedFreq || impedanceChanged`; inside it, when `presetChanged || impedanceChanged`, set `pairScale.0 = pairRoot(Z, r[0], r[3])`, `pairScale.1 = pairRoot(Z, r[1], r[2])`; the period of line `i` becomes `sr * k / (freq * ratios[i])` with `k = pairScale.0` for lines 0 and 3, `pairScale.1` for lines 1 and 2 (damper compensation and clamps unchanged). The snap rule's `unmod` becomes `off.freq == 0 && off.impedance == 0`, and `glide` also starts when `off.impedance != 0`. Update the file header (presets ring with each pair's lowest mode on `FREQ * ratio` of its first line) and the junction comment with the mode equation.
- [ ] **Step 4: Run** `swift test --filter WaveguideDelayTests`. Expected: all pass, including the kept `tuningAccuracy` (the Fifth's second pair now rings at `1.5 * FREQ` by design; rename its description to "Fifth second pair rings at 1.5 x FREQ within 15 cents") and `unisonBeatsAboveOneKilohertz`. If "Wet level matches dry at mix 1" fails, recalibrate only `inputGain` (report the measured wet / dry dB); any other failure is a bug.
- [ ] **Step 4b: Report** (one-off probe, not committed): for Unison at IMPED 4, FREQ 220, the level of the 2 x FREQ peak in dB against the FREQ peak.
- [ ] **Step 5: Add `(5, .dlImpedance)`** to `DelayModulationTests.lineLengthNoClicks` arguments; it uses the waveguide input and `waveguideSpikeLimit`. Run `swift test --filter DelayModulationTests`. Expected: PASS (if it fails, the IMPED glide is missing, fix the code).
- [ ] **Step 6: Re-record** `waveguide-default` and `waveguide-metal`. Run `swift test`. Expected: green.
- [ ] **Step 7: Commit** `fix: WGUIDE pairs ring at FREQ at every IMPED` naming the two moved guards.

### Task 5: Golomb orders 7 and 8 are true rulers (A5)

**Files:**
- Modify: `Sources/GroovyBox/RhythmGenerators/GolombGenerator.swift` (rulers table, `private` dropped from `rulers`)
- Test: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`

- [ ] **Step 1: Write the failing tests:** `golombAllDistancesDistinct` (for each order 4...8, the `n*(n-1)/2` pairwise differences of `GolombGenerator.rulers[order]!` form a set of that size); `golombOrder7And8Marks` (`GolombGenerator(order: 7, totalSteps: 26).generate()` is on exactly at `[0, 1, 4, 10, 18, 23, 25]`, order 8 at 35 steps exactly at `[0, 1, 4, 9, 15, 22, 32, 34]`, and order 8 at 16 steps exactly at `[0, 1, 4, 9, 15]`).
- [ ] **Step 2: Run** `swift test --filter RhythmGeneratorTests`. Expected: FAIL.
- [ ] **Step 3: Implement:** order 7 = `[0, 1, 4, 10, 18, 23, 25]`, order 8 = `[0, 1, 4, 9, 15, 22, 32, 34]`; `static let rulers` (internal).
- [ ] **Step 4: Run** `swift test --filter "RhythmGeneratorTests|PatternRandomiserTests|PresetTests|ManualCompletenessTests"`. Expected: PASS.
- [ ] **Step 5: Commit** `fix: Golomb orders 7 and 8 use optimal rulers`.

### Task 6: VALVE TUBE menu (A6)

**Files:**
- Modify: `Sources/GroovyBox/Views/FX/AnalogSections.swift` (`ValveSection`), `Sources/GroovyBox/Views/FX/MasterAnalogUIState.swift` (drop the "No UI control yet" comment), `Sources/GroovyBox/Models/GroovyPreset.swift` (drop "has no control yet" from the `analogRanges` comment), `Sources/GroovyBox/DSP/ValveAmplifier.swift` (expose `static var tubeCount: Int { tubeMus.count }` and `var tubeIndex: Int { tubeIdx }`)
- Test: `Tests/GroovyBoxTests/MasterBusPersistenceTests.swift`

**Interfaces:**
- Produces: `static let tubeOptions: [(name: String, tag: Double)]` on `ValveSection` = `[("12AX7", 0), ("12AU7", 1), ("EF86", 2), ("6SL7", 3), ("Custom", 4)]`.

- [ ] **Step 1: Write the failing tests:** `tubeMenuCoversTubeTable` (`ValveSection.tubeOptions.map(\.tag) == (0..<ValveAmplifier.tubeCount).map(Double.init)`); `tubeChoiceIsSaved` (source `SequencerEngine`, `var a = MasterAnalogUIState(); a.valveBypass = false; a.valveTube = 3; source.setAnalogParams(a.toParams())`; encode `GroovyPreset.from(patternView:engine:)`, decode, `applyLoaded` into a new engine; expect `target.analogParamsCache["valve_tube"] == 3`, `MasterAnalogUIState(fromParams: target.analogParamsCache).valveTube == 3`, and, after `target.prepareTransport(limiterCeiling: -0.3)`, `(target.masterBusChain.effects.first { $0 is ValveAmplifier } as? ValveAmplifier)?.tubeIndex == 3`).
- [ ] **Step 2: Run** `swift test --filter MasterBusPersistenceTests`. Expected: FAIL (no `tubeOptions`).
- [ ] **Step 3: Implement** `private var tubeMenu: some View { LabeledMenu(label: "TUBE", selection: $analog.valveTube, options: Self.tubeOptions) }` placed after the DRIVE knob; add a `.tooltip("Valve type -- gain and matching of the tube pair")` on it (CONTRIBUTING tooltip rule).
- [ ] **Step 4: Run** `swift test --filter "MasterBusPersistenceTests|MasterAnalogUIStateTests"`. Expected: PASS.
- [ ] **Step 5: Commit** `fix: VALVE gets a TUBE menu`.

### Task 7: Tooltips and limiter visibility (A7, A8)

**Files:**
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift:402`, `Sources/GroovyBox/Views/FX/TrackFXSections.swift:99` and `:142`, `Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift:29`, `Sources/GroovyBox/Views/DynamicsPanel.swift`
- Test: `Tests/GroovyBoxTests/` new tests in the existing `KarplusRedesignTests.swift` and `MasterBusPersistenceTests.swift` (or the suite that tests `DynamicsUIState`)

**Interfaces:**
- Produces: `enum DynamicsSection { case compressor, limiter }` and `static func sections(bypassed: Bool) -> [DynamicsSection]` on `DynamicsPanel` (`[.compressor, .limiter]`, or `[.limiter]` when bypassed).

- [ ] **Step 1: Write the failing tests:** `KarplusStrongEngine().paramHelp["harmonics"]` contains `"2nd and 3rd"`; `DynamicsPanel.sections(bypassed: true) == [.limiter]` and `sections(bypassed: false) == [.compressor, .limiter]`.
- [ ] **Step 2: Run** them. Expected: FAIL.
- [ ] **Step 3: Implement the copy (exact text):**
  - Drunk: `"Drunk -- each step plays with chance DENSITY; a new roll only on REROLL or a DENSITY change"`
  - CRUSH RATE: `"Sample-rate reduction: holds each sample for RATE samples (1 = no reduction, 44 = about 1 kHz)"`
  - STUTTER LEN: `"Stutter loop length: repeats the last LEN steps (shown as a fraction of 16 steps)"`
  - KS harmonics: `"2nd and 3rd harmonic level (0-0.5)"`
  - DYNAMICS button tooltip: bypassed `"Enable the compressor (the limiter is always on)"`, else `"Bypass the compressor (the limiter stays on)"`.
- [ ] **Step 4: Implement the layout:** the body iterates `Self.sections(bypassed:)`: the compressor group (COMP label, six knobs, GR meter, divider) only for `.compressor`, the limiter group (LIM label, DRIVE, CEILING, limiter meter) always.
- [ ] **Step 5: Run** `swift test`. Expected: green (`ManualContextHelpTests` included). Check by grep that the four old strings are gone: `grep -rn "random walk\|1–44 kHz\|1/N of a step\|Odd harmonic level" Sources` prints nothing.
- [ ] **Step 6: Commit** `fix: tooltips match the code, limiter knobs stay visible`.

### Task 8: Save and Open failures show a message (A9)

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (new `PresetFileIO` at the end), `Sources/GroovyBox/ContentView.swift` (`savePreset`, `openPreset`, one `@State`, one `.alert`)
- Test: `Tests/GroovyBoxTests/PresetNameAndModalToneTests.swift` (or a new `@Suite` inside `MasterBusPersistenceTests.swift`; no new test file needed)

**Interfaces:**
- Produces:

```swift
@MainActor
enum PresetFileIO {
    /// Encodes the session named after `url`, writes it, then sets the title. nil on success.
    static func save(engine: SequencerEngine, to url: URL) -> ExportFailure?
    /// Reads and decodes `url`, then loads it. nil on success; a failure leaves the session untouched.
    static func open(url: URL, into engine: SequencerEngine, limiterCeiling: Float?) -> ExportFailure?
}
```

- [ ] **Step 1: Write the failing tests:**
  - `saveFailureKeepsTitle`: `engine.patternView.presetName = "Before"`; save to `tempDir/missing-folder/x.groovy`; result non-nil, `fileName == "x.groovy"`, `!reason.isEmpty`, `presetName == "Before"`.
  - `saveSuccessRenames`: save to `tempDir/Groove.groovy`: nil, file exists, `presetName == "Groove"`, and the decoded file's `name == "Groove"`.
  - `openCorruptFileLeavesSession`: write `Data("not json".utf8)` to `bad.groovy`; set a step on and `presetName = "Keep"`; open: non-nil with `fileName == "bad.groovy"` and non-empty reason; `presetName == "Keep"`, the step is still on.
  - `openMissingFileFails`: a path that does not exist returns a failure with non-empty reason.
- [ ] **Step 2: Run** them. Expected: FAIL (no `PresetFileIO`).
- [ ] **Step 3: Implement** `PresetFileIO`: `save` builds `var preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)`, sets `preset.name = GroovyPreset.displayName(for: url)`, `try preset.encode().write(to: url, options: .atomic)`, and only then sets `engine.patternView.presetName`; `open` reads and decodes before calling `engine.openLoaded(...)`. Errors become `ExportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription)`.
- [ ] **Step 4: Wire ContentView:** `@State private var fileFailure: (title: String, failure: ExportFailure)?`; `savePreset` / `openPreset` keep their panels and call `PresetFileIO`, setting `fileFailure` to `("Could not save the pattern", f)` / `("Could not open the pattern", f)`; one `.alert(fileFailure?.title ?? "", isPresented:)` with an OK button and message `"\(f.fileName): \(f.reason)"`, as `ExportView` does. Remove both `print` calls.
- [ ] **Step 5: Run** `swift test`. Expected: green.
- [ ] **Step 6: Commit** `fix: Save and Open failures show an alert`.

### Task 9: DSP gate (release bench and audio-thread safety)

- [ ] **Step 1:** `swift test --filter AudioThreadSafetyTests` on its own. Expected: PASS.
- [ ] **Step 2:** `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`; compare means and p99 with Task 1 Step 0. Expected: within noise (the bench does not run the changed effects; see Rulings). Record both tables in the task report for Task 11.
- [ ] **Step 3:** No commit unless something needed fixing (then `fix:` with the reason).

### Task 10: Stale engine notes and changed FX in docs/engines (A10)

**Files:** `docs/engines/SYNTH_ENGINES.md`, `docs/engines/MASTER_BUS_EFFECTS.md`, `docs/engines/DELAY_EFFECTS.md`, `docs/engines/REVERB_EFFECTS.md`, `docs/engines/RHYTHM_ALGORITHMS.md`

- [ ] **Step 1: Stale parts (spec list), code wins:** the Waveguide engine description against `Sources/GroovyDSP/Waveguide.cpp|.h` and `SynthEngines/WaveguideEngine.swift`; the kick, snare and hihat default tables against `SynthEngines.defaultEngines` and each engine's `defaultParams`; the tape parameter table against `TapeMachine.defaultParams`, `updateParams` clamps and `TapeSection` ranges.
- [ ] **Step 2: Changed behaviour:** BBD saturator and makeup (Task 1), tape dry alignment (Task 2), spring DRIVE compensation (Task 3), waveguide mode equation and retune (Task 4), Golomb orders 7 / 8 (Task 5, drop "orders 4-6 are Golomb rulers"), valve TUBE menu (Task 6), KS HARMONICS (Task 7).
- [ ] **Step 3:** `grep -rn "2D/(D\|256 samples after\|do not divide by drive\|1/(1/f1" docs/engines` prints nothing stale. Commit `fix: engine notes match the code`, listing in the body each table corrected.

### Task 11: Manual follows the fixes, sound-change list (A11)

**Files:** `Sources/GroovyBox/Manual/Pages/DepthDelaysPage.swift` (BBD FDBK / DRIVE lines 71-72, WGUIDE line 151 and the FREQ bullet), `DepthMasterBusPage.swift` (line 62 tape comb sentence, valve TUBE bullet, limiter line 160), `MasterBusPage.swift` (TUBE, limiter visible with DYNAMICS off), `FXPage.swift` (BBD FDBK, SPRING DRIVE, WGUIDE FREQ, CRUSH RATE, STUTTER LEN), `DepthReverbsPage.swift` (spring DRIVE), `RhythmPage.swift:147` and `DepthRhythmPage.swift:152` (Golomb 7 / 8; Drunk wording if it says "each pass"), `SoundPage.swift` (KS HARMONICS, if it names odd harmonics), `PresetsSessionsPage.swift` (one sentence: a failed Save or Open shows the file and the reason); `docs/plans/2026-11-03-fixes-stability-design.md` (new "Results (A)" section at the end of section A).

- [ ] **Step 1:** Rewrite each listed passage to match Tasks 1-8 in the manual's existing voice (plain words, numbers from the code). Then `grep -rn "above 1 for any DRIVE\|comb-filter colour\|lower than either line\|repeat a few distances\|three hits in a row\|each pass" Sources/GroovyBox/Manual` prints nothing.
- [ ] **Step 2:** `swift test --filter "Manual"`. Expected: PASS (completeness, context help, links).
- [ ] **Step 3:** Add "Results (A)" to the design doc: one line per sound change for the batch report (BBD repeats now die at every FDBK below 1, first echo unchanged; TAPE below MIX 100 % no longer combs, dry 5.8 ms later; SPRING at DRIVE other than 1.2 changes level (quantify from the Task 3 test numbers); WGUIDE pitch moves up to FREQ at every IMPED (Fifth at IMPED 1 was a fourth low); Golomb 7 / 8 positions), the guards re-recorded, the Task 9 bench means, and the hand-check list (by ear: BBD, TAPE, SPRING, WGUIDE).
- [ ] **Step 4:** Full gate (`groovy-verify`): `swift build`, `swift test`, emoji scan. Commit `fix: manual describes the fixed FX and Save errors`.
