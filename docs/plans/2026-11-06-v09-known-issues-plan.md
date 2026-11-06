# v0.9 Known Issues (Scanned Knob Latency, LayeredTransient Cut) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A knob drag on Scanned heavy with drift reaches its first publish within 50 ms (release, worst of 9), and LayeredTransient's body layers fade out inside their existing 50 ms instead of ending in a hard cut.

**Architecture:** Phase 1 of `StreamedSetupPublisher` reuses the per-seed level scales of the track's last fresh-scale setup (Scanned only, keyed by engine, drift and menus), so it renders only the reference note and the playing notes; phase 2 recomputes everything and stays byte-identical to a one-shot `StreamedEngines.setup`. The seed-scale step checks `isStale` before each seed. LayeredTransient gets a 5 ms raised-cosine fade at the end of each body layer, inside the layer's length, in C++ (`LTLayout` + render) and in the Swift reference together.

**Tech Stack:** Swift 6, Swift Testing, C++20 GroovyDSP (plain C API), SwiftPM.

**Spec:** `docs/plans/2026-11-05-v09-known-issues-design.md` (binding, including its "Builder-check rulings").

**Execution:** subagent-driven (already chosen). Worktree `/Users/grandcru/git/groovy-box-wt/item-known`, branch `item/v09-known-issues`. Never touch `/Users/grandcru/git/groovy-box` (main).

## Global Constraints

- Nothing new on the audio thread. `StreamedSetupPublisher` and `StreamedEngines.setup` run off it; the LayeredTransient change sits inside the existing `GDSP_NONBLOCKING` render, with no allocation, lock or new call that can block (`std::cos` on a float is fine; it is already used in the file family).
- C++ flags stay as they are (`-ffp-contract=off`, `-Wfunction-effects -Werror=function-effects`); any new out-of-line audio-thread function repeats `GDSP_NONBLOCKING`.
- Normalise before saturation: the fade sits on the layer envelope, before the mix gain, `hp`, the calibrated gain and `saturateAsym`.
- The final (phase 2 / `publishAll`) setup stays byte-identical to `StreamedEngines.setup(engine:params:drift:trackName:)` with `notes: nil`.
- Every identity guard stays unchanged, except guards that render LayeredTransient's body tail; those are re-recorded on purpose with the reason in the commit (Task 3).
- No new `.cpp` files (so no `xcodegen generate`). No emojis. Commit prefixes `fix:` / `test:` / `docs:`, first line under 70 chars. Every commit ends with:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01HiGG4KQyfgyzwJPQfmYSW3
  ```
- Tests: `swift test` (debug builds are optimised; full suite about 10 s plus). Bench: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`.

## Rulings

- Ruling: phase-1 scale reuse applies to Scanned only (`StreamedEngines.reusesSeedScales(_:)` is `engine.streamKind == GDSP_ENGINE_SCANNED`) — the spec names Scanned, every other engine already meets the 50 ms bar, and the 0.5 dB level-error test is only affordable for one engine — cost if wrong: another heavy engine later misses the bar and needs the one-line predicate widened plus its own sweep test.
- Ruling: the cache is one entry per track (`[String: ScaleCacheEntry]` in the publisher, under its `lock`), overwritten by every published setup whose scales were computed fresh (phase 2, `publishAll`, and a phase 1 that missed the cache), whatever the engine — so Scanned -> Waveguide -> Scanned misses the cache and runs a full phase 1, as the spec's "not used after an engine switch" requires — cost if wrong: one extra full phase 1 after an engine round trip (latency only).
- Ruling: the cache key is engine name, drift (exact `Float`) and the base setup's discrete params (`GDSPParams.disc`, bytewise) — the spec keys by engine and drift; adding the menus (`sc_shape`) is a strict superset that keeps a shape change (Noise vs Sine exciter, very different seed variance) from reusing scales from another exciter — cost if wrong: a shape change pays a full phase 1 (about 66 ms once), not a wrong level.
- Ruling: if the Task 1 sweep test finds a continuous Scanned key whose stale-vs-fresh scale error exceeds 0.5 dB, add that key's base slot value to the cache key (exact match), record the measured error in the test comment and the Ruling ledger, and keep the test over the remaining keys; if the failing key is `sc_brightness` (the bench knob) stop and report BLOCKED — the spec allows "another way to meet the bar" but not a level error above 0.5 dB — cost if wrong: that key's drag pays a full phase 1.
- Ruling: the level error is measured on the scale factors, `abs(20 * log10(stale_k / fresh_k))` for seeds k = 1...3, base and drifted — the scale multiplies the gain before saturation, and saturation only compresses, so the output level error is at most the scale error — cost if wrong: the bound is slightly conservative, never lax.
- Ruling: the stale check in `scales` runs once before each seed k >= 1 (before its `gdsp_calibrate_stats` render) and makes `scales` return nil — the spec's "stale checks per seed"; one check per seed is at most three 1 s renders between checks — cost if wrong: a superseded phase 2 runs up to two more renders.
- Ruling: the bench asserts `worstFirst <= 50` for all four cases; when the first 9-run measurement trips, the whole 9-run measurement runs once more, both results are printed, and only the rerun is asserted — the spec's "rerun once" for one-off spikes — cost if wrong: a real regression that only shows every other run passes once.
- Ruling: fade shape: raised cosine over the last `fadeN = min(int(sr * 0.005f), len)` samples of each layer (220 at 44.1 kHz), gain for fade index `k = j - (len - fadeN)` is `0.5f * (1.0f + cos(kSwiftPi * float(k + 1) / float(fadeN)))` (exactly 0 on the layer's last sample), multiplied into the envelope value — the spec's "about 5 ms, raised-cosine", and running on to -60 dB would lengthen the layer and change `prepare`'s pink-peak normalisation (spec ruling) — cost if wrong: a slightly duller clap tail (goes on the batch hand-check list).
- Ruling: `LTLayout` gains `int fade = 0` (`imin(int(sr * 0.005f), layerDuration)`); the render uses `imin(L.fade, L.len[l])` per layer, so a layer shortened by the hit end fades inside what is left — spec: "C++ (`LTLayout` and the render)" — cost if wrong: none beyond the fade length on truncated layers.
- Ruling: the isolated-layer test uses real params, not an out-of-range `body_layers = 1`: `body_layers 3`, `body_spread 80`, smack, tone, air and fold 0, drive 0.5 (the range minimum; 0 is out of range), body_level 1. Layer 2 then runs alone from the end of layer 1 to its own end, so its last 1 ms is isolated. The metric is the RMS of the layer's last 1 ms (44 samples) against the loudest 44-sample window RMS of the layer's span, in dB, below -40 — the spec's "energy ... below -40 dB of its peak"; the old cut sits near the envelope value exp(-0.05 / 0.018), about -24 dB, as the spec says — cost if wrong: if the red run does not fail, the test proves nothing; Step 2 of Task 3 must show it failing.
- Ruling: the whole-hit RMS bar compares against constants measured on the pre-change code in Task 3 Step 1 (defaults, and the body-only set), within 0.1 dB — the old render no longer exists afterwards — cost if wrong: none; the constants are re-measurable from the parent commit.
- Ruling: a failing identity guard is re-recorded only if its scene contains a sounding LayeredTransient track and it returns to its old hash with the fade disabled (`fade = 0` temporarily); any other failing guard is a bug to fix — the spec's anti-goal — cost if wrong: an unrelated sound change hides inside the re-record.
- Ruling: the Loop-queue line in `TODO.md` is ticked by `next-item`, not by this plan; Task 4 ticks the v0.9 known-issue lines and the Modulation system line. The queue line says "first-40 ms RMS"; the spec ruling (whole-hit RMS) governs — cost if wrong: none.
- Ruling (plan review 1): `scales` checks `stale()` at the top of every seed k >= 1 in both of its maps (the pre-saturation stats map and the outputRMS refinement map), 3 + 3 = 6 checks per `scales` call; `scalesCheckStalePerSeed` expects 4 + 6 = 10 calls (DualOscNoise, drift 0) — a refinement is up to three 1 s renders per seed, so one check per seed in the stats map alone left up to nine renders unchecked — cost if wrong: a superseded phase 2 runs on for a few renders.
- Ruling (plan review 2): `setup` ignores `reuseScales` when `notes == nil`, so `publishAll`, phase 2 and every plain `setup` call always compute fresh scales; the byte test against a one-shot setup stays — the final setup can then never carry reused scales, whatever a caller passes — cost if wrong: none.
- Ruling (plan review 3): `staleScalesBounded` checks 5 grid values per key (lower bound, 25 %, 50 %, 75 %, upper bound) and asserts the maximum pairwise error, on the default base and on the heavy base (`sc_masses` 128, `sc_sim_speed` 4), sweeping every continuous key including `sc_masses` and `sc_sim_speed` (on the heavy base the swept key overrides its heavy value); it is parameterised by key (`arguments:`) so Swift Testing runs keys in parallel. `scannedReusesScales` `#require`s that the knob moves the scales — the drag can sit anywhere in the range and the bench runs on the heavy base — cost if wrong: a slower test (about 10 s of heavy calibration spread over cores).
- Ruling (plan review 4): the bench runs first, on the parent of Task 1 (Task 1 Step 0), to record the baseline; if plain Waveguide (or Waveguide drift) fails 50 ms after the change, it is reported as a separate finding in the batch report, not treated as a Scanned problem and not fixed by raising the bar — cost if wrong: none.
- Ruling (plan review 5): fade parity: Swift's `cos(Float)` and C++ `std::cos(float)` both call libm `cosf`; even a one-ulp difference changes a fade gain <= 1 by about 6e-8 relative, on a layer already near -24 dB, so about -140 dB against the fidelity bar of -60 dB RMS and 0.1 dB peak (`StreamedFidelity.check`) — covered. Every param of the isolated-layer set is within its range (smack, tone, air 0 in 0...1; fold 0 in 0...0.8; drive 0.5 in 0.5...6; body_level 1 in 0...1; layers 3 in 3...8; spread 80 in 1...80). There are no WAV or binary golden fixtures under `Tests/`; the hash guards that render the default kit (and so the clap) are `HandoffIdentityTests`, `TrackLengthIdentityTests`, `CleanupRenderIdentityTests`, `VelocityIdentityTests`, `BackgroundExportTests`, and the `"LayeredTransient"` case of `StreamedIdentityGuardTests`; `ModulationGoldenTests` does not render the clap and must not change — cost if wrong: an unexpected guard fails and is handled by the re-record Ruling.

## Review Focus

- A knob drag that runs longer than any phase 2 (phase 2 never finishes) keeps reusing the scales from the drag's start; the level must stay within 0.5 dB across the whole range of every continuous Scanned knob (Task 1 `staleScalesBounded`).
- An engine switch, a drift change or a shape menu change mid-drag must not reuse scales from the old engine / drift / menu (Task 1 `engineSwitchRecalibratesScales`, `driftChangeRecalibratesScales`).
- A newer knob value that arrives while phase 2 is in its seed-scale step must stop it at the next seed, not after all three (Task 1 `scalesCheckStalePerSeed`).
- A LayeredTransient layer cut short by the hit end (spread 80, 8 layers, still inside 0.5 s, but also the hostile-params path) must still render finite and fade within what is left (existing `hostile` and `layouts` tests, plus the fidelity check, cover it after the change).
- The default clap (spread 8, layers overlapping) must keep its level: whole-hit RMS within 0.1 dB (Task 3 `bodyFadeKeepsLevel`).

---

### Task 1: Scanned phase-1 scale reuse and per-seed stale checks

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/StreamedEngines.swift` (`setup`, its nested `scales`, new `SeedScales`, `seedScales`, `reusesSeedScales`)
- Modify: `Sources/GroovyBox/Sequencer/StreamedSetupPublisher.swift` (cache, phase 1)
- Test: `Tests/GroovyBoxTests/CalibrationPriorityTests.swift`

**Interfaces:**
- Produces (in `StreamedEngines`):
  - `struct SeedScales: Equatable, Sendable { var base: [Float]; var drifted: [Float] }` (each `GDSP_SEED_BANK` long; seed 0 is 1).
  - `static func setup(engine: any SynthEngine, params: [String: Double], drift: Float, trackName: String, notes: Set<Int>?, isStale: (() -> Bool)?, reuseScales: SeedScales? = nil) -> GDSPTrackSetup?` — when `reuseScales` is non-nil and `notes` is non-nil (phase 1) the scale step is skipped and `seedScale` / `seedScaleDrifted` are filled from it; with `notes == nil` (`publishAll`, phase 2, every plain `setup`) `reuseScales` is ignored and the scales are always fresh (plan review 2); everything else is computed as today. The existing 4-arg / 5-arg overloads keep their behaviour (`reuseScales: nil`).
  - `static func seedScales(of setup: GDSPTrackSetup) -> SeedScales` (reads `seedScale` / `seedScaleDrifted`).
  - `static func seedScales(engine: any SynthEngine, params: [String: Double], drift: Float, trackName: String) -> SeedScales` — only the reference-note stats render and the scale step (no per-note gains, no aux); equal to `seedScales(of: setup(...))` for the same inputs. Used by the sweep test; the setup's own path must share the code, not duplicate it.
  - `static func reusesSeedScales(_ engine: any SynthEngine) -> Bool`.
- Produces (in `StreamedSetupPublisher`): `private struct ScaleCacheEntry { let engine: String; let drift: Float; let disc: [UInt8]; let scales: StreamedEngines.SeedScales }`, `private var scaleCache: [String: ScaleCacheEntry]` read and written under `lock`.

- [ ] **Step 0 (before any code): baseline bench.** Run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter calibrationLatency` on the unchanged tree and record the four `CALIB` lines for Task 2 and Task 4 (plan review 4).

- [ ] **Step 1: Write the failing tests** in `CalibrationPriorityTests` (add a helper `scannedTrack(drift: Bool)` returning the `bass` track on `ScannedEngine()` playing E1 on steps 0 and 8, with `stemA` / `stemB` all-true and `timbreDrift = 0.15` when `drift`; default Scanned params, not heavy, to keep the debug suite fast).

```swift
@Test("Scanned phase 1 reuses the last scales; phase 2 equals a one-shot setup")
func scannedReusesScales() throws {
    let (track, index) = try Self.scannedTrack(drift: true)
    // publishAll at the defaults; then invalidate with sc_brightness 0.9.
    // log = publishLogForTesting for `index`
    try #require(log.count == 2)
    let start = Self.fullScanned(track, [:])          // drift 0.15
    let want  = Self.fullScanned(track, ["sc_brightness": 0.9])
    #expect(Self.bytes(log[1].setup) == Self.bytes(want))
    #expect(Self.bytes(log[0].setup.seedScale) == Self.bytes(start.seedScale))
    #expect(Self.bytes(log[0].setup.seedScaleDrifted) == Self.bytes(start.seedScaleDrifted))
    try #require(Self.bytes(want.seedScale) != Self.bytes(start.seedScale), "the knob must move the scales, or reuse is unproven")
    let g0 = Self.floats(log[0].setup.gain), gw = Self.floats(want.gain)
    #expect(g0[Self.e1] == gw[Self.e1])
    #expect(Self.bytes(log[0].setup.base) == Self.bytes(want.base))
}

@Test("an engine switch recalibrates the scales in phase 1")
func engineSwitchRecalibratesScales() throws {
    // publishAll with the bass on WaveguideEngine (drift on), then invalidate
    // the same track on Scanned (drift on, defaults + sc_brightness 0.9).
    #expect(Self.bytes(log[0].setup.seedScale) == Self.bytes(want.seedScale))
    #expect(Self.bytes(log[0].setup.seedScaleDrifted) == Self.bytes(want.seedScaleDrifted))
}

@Test("a drift change recalibrates the scales in phase 1")
func driftChangeRecalibratesScales() throws {
    // publishAll on Scanned with timbreDrift 0.15, invalidate with 0.3 (same params).
    #expect(Self.bytes(log[0].setup.seedScaleDrifted) == Self.bytes(want.seedScaleDrifted))
}

@Test("the scale step checks isStale before every seed, in both maps")
func scalesCheckStalePerSeed() {
    // Percussion with noise (DualOscNoise), drift 0: count isStale calls on a
    // full setup with a never-stale closure; with the current structure that
    // is 4 (existing checks) + 3 (stats map, seeds 1...3) + 3 (refinement map,
    // seeds 1...3) = 10. Then for every n in 1...count, a closure that turns
    // true on its n-th call makes setup return nil.
    #expect(calls == 10)
    for n in 1...calls { #expect(result(staleAt: n) == nil, "n = \(n)") }
}

@Test("stale scales stay within 0.5 dB of fresh ones across each Scanned knob's range",
      arguments: <every continuous Scanned key: paramRanges minus discreteParams, sc_masses and sc_sim_speed included>)
func staleScalesBounded(key: String) {
    // For each base (defaults; heavy = defaults + sc_masses 128, sc_sim_speed 4),
    // drift 0.15 on track "bass": s_i = seedScales at 5 grid values of `key`
    // (lower, 25 %, 50 %, 75 %, upper; the swept key overrides the base).
    // err = max over pairs (i, j), k in 1..<GDSP_SEED_BANK, base and drifted,
    // of abs(20 * log10(s_i[k] / s_j[k])). Print the worst pair per base.
    #expect(err <= 0.5, "\(base) \(key): stale scale error \(err) dB")
}
```

Also check `seedScales(engine:...)` equals `seedScales(of: setup(...))` bytewise for the defaults (one `#expect` in `staleScalesBounded`).

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test --filter CalibrationPriorityTests`
Expected: compile errors for `seedScales` / `reuseScales`; once stubbed, `scannedReusesScales` fails on the reused-scale bytes and `scalesCheckStalePerSeed` on `calls == 10` (today 4).

- [ ] **Step 3: Implement in `StreamedEngines.swift`**

Hoist the nested `scales` / `outputRMS` so both `setup` and `seedScales(engine:...)` use them; make `scales` take the stale closure and return `[Float]?`, checking `stale()` at the top of every seed k >= 1 in both maps (stats and refinement). In `setup`, when `reuseScales` is non-nil, skip both `scales` calls (base and drifted) and fill from it; a `reuseScales` whose arrays are not `GDSP_SEED_BANK` long is ignored (compute fresh). Update the `setup` doc comment (A9 phase 1 reuse).

- [ ] **Step 4: Implement the cache in `StreamedSetupPublisher.swift`**

In `publishStreamed`, for phase 1 of a tonal engine with `StreamedEngines.reusesSeedScales(track.engine)`: look up `scaleCache[name]` under `lock`; on a hit (same `engine.name`, `drift`, and `disc` bytes of `gdspParams(engine:params:).disc`) pass its scales as `reuseScales`. After each successful publish of a setup computed with fresh scales (phase 2, a missed phase 1, and `publishAll`), store its `seedScales(of:)` in `scaleCache[name]` inside the same `lock.withLock` as the publish. `clear(_:)` removes the entry. Update the class doc comment.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter CalibrationPriorityTests`
Expected: all pass, `staleScalesBounded` prints the worst key and error. If it fails, apply the fallback Ruling (cache key) and re-run.

- [ ] **Step 6: Run the full suite**

Run: `swift test`
Expected: all green; no identity guard changes (this task changes no sound).

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/StreamedEngines.swift Sources/GroovyBox/Sequencer/StreamedSetupPublisher.swift Tests/GroovyBoxTests/CalibrationPriorityTests.swift
git commit -m "fix: reuse seed scales in Scanned phase 1, cancel per seed"
```

### Task 2: Hard 50 ms bench assert

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift:378-481` (`calibrationLatency`)

**Interfaces:**
- Consumes: Task 1's publisher (no new API).

- [ ] **Step 1: Restructure the measurement**

Move the 9-run drag loop into a local `func measure() -> (first: Double, full: Double)`. Run it; if `first > 50`, print the result with a `(spike, rerunning)` note, run it once more and print that too. Then `#expect(first <= 50, "\(name) drag-to-first-publish \(first) ms over 50 ms")` on the last measurement, for every case. Delete the old Waveguide-only `2 * 50` check and its comment; update the doc comment (hard bar, rerun rule, Scanned reuses the scales).

- [ ] **Step 2: Run the release bench for this test**

Run: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter calibrationLatency`
Expected: four `CALIB` lines, all `drag-to-first-publish` at most 50 ms (spec expects about 30 ms for Scanned heavy drift 4 notes), test passes. Record the four numbers for Task 4 next to the Task 1 Step 0 baseline. If Scanned heavy is still over 50 ms, stop and report (do not raise the bar). If Waveguide or Waveguide drift is over 50 ms (after its rerun), report it as a separate finding with the baseline numbers, not as a Scanned problem (plan review 4).

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxBench/StreamingBenchmarkTests.swift
git commit -m "test: assert 50 ms knob-drag first publish in the bench"
```

### Task 3: LayeredTransient body-layer fade (C++ and Swift reference)

**Files:**
- Modify: `Sources/GroovyDSP/LayeredTransient.h` (`LTLayout::fade`)
- Modify: `Sources/GroovyDSP/LayeredTransient.cpp` (`LTLayout::make`, stage 2 of `render`)
- Modify: `Sources/GroovyBox/SynthEngines/LayeredTransient.swift` (stage 2, the `env` buffer)
- Test: `Tests/GroovyBoxTests/LayeredStreamTests.swift`
- Re-record (only per the Ruling): `Tests/GroovyBoxTests/StreamedIdentityGuardTests.swift` (`"LayeredTransient"`), and whichever of `HandoffIdentityTests`, `TrackLengthIdentityTests`, `CleanupRenderIdentityTests`, `VelocityIdentityTests`, `BackgroundExportTests` fail (they render the default kit, clap included). No WAV or binary fixtures exist; `ModulationGoldenTests` must not change (plan review 5).

**Interfaces:**
- Produces: `LTLayout::fade` (int, samples). No API change.

- [ ] **Step 1: Measure the level constants on the unchanged code**

Add to `LayeredStreamTests`:

```swift
/// Smack, tone, air and fold off; layer 2 of 3 runs alone at its end.
static let lastLayerAlone: [String: Double] = [
    "smack_level": 0, "tone_level": 0, "air_level": 0, "fold_amt": 0, "drive": 0.5,
    "body_level": 1, "body_layers": 3, "body_spread": 80,
]
/// Whole-hit RMS of StreamedFidelity.streamed before the fade (measured on <parent commit>).
static let levelBefore: [String: Float] = ["defaults": <measured>, "fold body": <measured>]
```

Measure `rms` of `StreamedFidelity.streamed(engine, p)` over the whole hit for the defaults and for `defaultParams.merging(foldBody)`, print with full precision, paste in, and note the parent commit hash in the comment.

- [ ] **Step 2: Write the failing tests and run them**

```swift
@Test("an isolated body layer fades out below -40 dB in its last 1 ms")
func bodyLayerEndsQuiet() {
    // Layer 2 start/len from Swift's formulas (sr 44100, n 22050):
    // start = min(Int(sr * 0.004) + Int(sr * 80 * 2 / 2 / 1000), n), len = min(Int(sr * 0.05), n - start).
    // For both StreamedFidelity.streamed and StreamedFidelity.reference:
    // last = rms(y[(end - 44)..<end]); loud = max rms over 44-sample windows in start..<end.
    #expect(loud > 1e-3, "the layer must sound")
    #expect(20 * log10(last / loud) < -40, "\(which): last 1 ms \(20 * log10(last / loud)) dB")
}

@Test("the body fade keeps the whole-hit level within 0.1 dB")
func bodyFadeKeepsLevel() {
    for (name, rms0) in Self.levelBefore { /* streamed rms vs rms0 */
        #expect(abs(20 * log10(rms / rms0)) < 0.1, "\(name)")
    }
}
```

Run: `swift test --filter LayeredStreamTests`
Expected: `bodyLayerEndsQuiet` FAILS on both renders at about -24 dB (record the measured values in the test comment); `bodyFadeKeepsLevel` passes (unchanged code).

- [ ] **Step 3: Implement the fade**

C++: `LTLayout::make` sets `o.fade = imin(int(sr * 0.005f), layerDuration)`. In stage 2, `int fadeN = imin(L.fade, L.len[l])`; compute `float e = expEnvAt(j, 0.018f, sr)`; when `j >= L.len[l] - fadeN`, `e = e * (0.5f * (1.0f + std::cos(kSwiftPi * float(j - (L.len[l] - fadeN) + 1) / float(fadeN))))`; then `v = layerBp[l].process(x) * e`. Outside the window the expression is unchanged.

Swift: after `expDecayEnvelope(into: &env, ...)`, with `fadeN = min(Int(sr * 0.005), layerN)`, multiply `env[layerN - fadeN + k]` by `0.5 * (1 + cos(Float.pi * Float(k + 1) / Float(fadeN)))` for `k in 0..<fadeN` (same float operation order as the C++). Update both stage comments (the layer fades over its last 5 ms instead of a hard cut).

- [ ] **Step 4: Run the LayeredTransient tests**

Run: `swift test --filter LayeredStreamTests`
Expected: all pass: `bodyLayerEndsQuiet` (both renders, about -50 dB), `bodyFadeKeepsLevel`, `fidelity`, `layouts`, `sweep`, `hostile`, ruling F tests. Record the new values in the test comment.

- [ ] **Step 5: Run the full suite and re-record the guards by the Ruling**

Run: `swift test 2>&1 | grep -E 'failed|recorded|hash'`
For each failing identity guard: confirm its scene has a sounding LayeredTransient track; temporarily set `o.fade = 0` and the Swift `fadeN = 0`, confirm it returns to its old hash, restore; then copy the printed new hash and add "Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues)." to that guard's doc comment. Any other failure: fix, do not re-record. Re-run `swift test` until green.

- [ ] **Step 6: Run the audio-thread safety tests**

Run: `swift test --filter AudioThreadSafetyTests`
Expected: pass (zero allocations).

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyDSP/LayeredTransient.h Sources/GroovyDSP/LayeredTransient.cpp Sources/GroovyBox/SynthEngines/LayeredTransient.swift Tests/GroovyBoxTests/
git commit -m "fix: fade LayeredTransient body layers instead of a hard cut"
```

The commit body lists each re-recorded guard and says why: the body-layer tail changed on purpose (5 ms raised-cosine fade inside the 50 ms layer), nothing else; each guard was checked to return to its old hash with the fade off.

### Task 4: Docs, TODO and the gate

**Files:**
- Modify: `docs/engines/SYNTH_ENGINES.md` (line 14 "Hit length and calibration": the reuse, the per-seed cancel, the new release numbers from Task 2; the Clap section's "Streamed" paragraph and stage 2 description: the 5 ms body-layer fade)
- Modify: `Sources/GroovyBox/Models/ReleaseNotes.swift` (the DRAFT entry's `changed`: one plain-language line, no internal names, e.g. "Knob moves on heavy Scanned sounds are heard sooner, and the clap's body no longer ends with a faint tick.")
- Modify: `TODO.md` (tick lines 142 and 145 with "Done 2026-11-06 (v0.9 known issues): ..." and the measured numbers; tick line 68 "Modulation system" noting the envelope followers moved to v0.10)
- Check: the manual (`Sources/GroovyBox/Manual/Pages/`) for mentions of Scanned latency or the clap's body cut; update only if it mentions either (`grep -rn -i 'latency\|clap' Sources/GroovyBox/Manual`).

- [ ] **Step 1: Edit the docs and TODO as listed**

- [ ] **Step 2: Run the release-note tests**

Run: `swift test --filter ReleaseNotesTests`
Expected: pass (`notesAreUserFacing` bans internal names).

- [ ] **Step 3: Run the gate** (skill `groovy-verify`): build, full tests, `AudioThreadSafetyTests`, Xcode project sync (no new files, so unchanged), emoji scan, and the release bench `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` (DSP changed). Compare the LayeredTransient / default-kit bench means with the previous run; the calibrationLatency cases must pass their 50 ms assert.
Expected: green; bench means not worse beyond noise.

- [ ] **Step 4: Commit**

```bash
git add docs/engines/SYNTH_ENGINES.md Sources/GroovyBox/Models/ReleaseNotes.swift TODO.md
git commit -m "docs: v0.9 known issues done: Scanned latency, clap fade"
```

The LayeredTransient tail goes on the batch hand-check list (spec: no `Check: hand` marker on the item itself).
