# Filter follow-ups (section C) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Land the five filter follow-ups: an honest all-filters bench (C4), skip per-sample control math when nothing ramps (C2, bit-identical), RING OUT export primed with block-0 modulation (C1), tolerance-based filter identity plus two new test families (C3), and always-on seeded ladder drift (C5).

**Architecture:** All DSP changes stay in `Sources/GroovyDSP/Filter.cpp` / `Filter.h` / `Ladder.h` (layer rule: real-time work in C++). C1 is a Swift-side setup change in `Export/OfflineRender.swift` (off the audio thread). C2 is proven bit-identical with FNV guards recorded on the base commit before any C2 code exists; C3 then swaps every filter-unit FNV pin for a tolerance-based reference; C5 changes the ladder's sound on purpose and re-records only the ladder references, with a drift-bypass hook proving drift is the only change.

**Tech Stack:** Swift 6, Swift Testing, C++20 (GroovyDSP, plain C API), SwiftPM; release bench target `GroovyBoxBench`.

**Spec:** `docs/plans/2026-11-03-fixes-stability-design.md`, section C (items 1-5; item 6 closed, no change) and the "Builder-check rulings" lines C1, C ordering, C5 drift.

## Global Constraints

- C++ flags: `-std=c++20 -fno-exceptions -fno-rtti -Werror=function-effects -ffp-contract=off`. Every audio-thread function is `GDSP_NONBLOCKING`, out-of-line definitions repeat it. No allocation, locks or ObjC on the audio thread; setup functions (create, reset, prime) stay unmarked.
- C1: "export (RING OUT) primes its filters with block-0 modulation; Play does not reset the live filters (that would cut ringing tails), so Play is unchanged."
- C ordering: "C2 lands and is proven bit-identical before C5; the C2 test uses the SVF and SCREAM and a ladder render taken before drift. C3's tolerance-based identity replaces libm pinning. B's no-change guards run before C5."
- C5: "a static per-stage cutoff mismatch of about +-1 percent and a left / right mismatch of about +-0.5 percent, seeded per track; the master filter has its own seed. No slow walk." Always on, no control.
- Done when: RING OUT export with a FREQ LFO starts with the modulated coefficient on block 0; C2 bit-identical (SVF, SCREAM, ladder before drift); drift differs L / R and between tracks but repeats per track seed; bench shows no slowdown and a C2 gain.
- Commit prefixes: `refactor:` (C2, C4), `fix:` (C1), `test:` (C3), `feat:` (C5); final docs `docs:`. First line under 70 chars. End each message with the session's attribution lines.
- No new file under `Sources/` is planned. If an implementer adds one, run `xcodegen generate` and commit the project. Test files are SwiftPM-only (no Xcode test target).
- No emojis. Work only in `/Users/grandcru/git/groovy-box-wt/item-filter` (branch `item/filter-followups`).
- A failing guard is never re-recorded unless the task names it as an intended change; any other failure is a regression (superpowers:systematic-debugging).

## Rulings

- Ruling: C4 lands first and also adds three steady bench cases ("Waveguide all filters steady", "all ladders steady", "all screams steady": no FREQ LFOs) — every existing filter case has a FREQ LFO, so FREQ ramps every block and C2's path never runs there; without steady cases the required "C2 gain" cannot be measured — cost if wrong: three more bench cases (about a minute of bench time).
- Ruling: the "before" bench is taken after C4 (same DSP as base, corrected cases), three release runs; "after" is three runs after C2 and three after C5. "No slowdown" and "gain" are defined by the plan-review ruling 11 below — cost if wrong: a small real slowdown passes as noise.
- Ruling: C2 is all-or-nothing per block: a block is `steady` when no control ramps (logHz, r, r24, k, bass, kClip, kDiode, res, all drive constants, ladder headroom), no fade runs after `startFade`, and the on-gain is settled at 1 with the filter on. Steady blocks compute the per-frame controls on frame 0 only and reuse them; every other block runs today's code unchanged — the spec says "when nothing ramps", and one flag is easy to prove bit-identical — cost if wrong: an LFO on FREQ (the common case) gains nothing from C2.
- Ruling: in a steady block the on-gain mix keeps today's expression with `onMix = fadeShape(1.0f)` computed once per block (not the literal 1.0f), and the output stays `dry + (wet - dry) * onMix` — `dry + (wet - dry) * 1` is not always bit-equal to `wet` — cost if wrong: none (one cos per block).
- Ruling: `sanitize` computes `screamFeedback` only for the target's scream voicing (none for SVF / LADDER) unless a fade runs or starts in this block, when both are computed as today; a voicing skipped in a block keeps `c.kX` unramped and is flagged stale, and is rebuilt as `screamFeedback(v, c.res)` before anything reads it. This is bit-identical because `screamFeedback` clamps RES to [0.5, 20] itself, so `screamFeedback(v, c.res)` equals the value the old code landed on. `gdsp_filter_prime` (setup) computes both — cost if wrong: a stale k on a MODEL / VOICE switch, caught by the switching guard.
- Ruling: C2's guards are FNV pins of both channels, recorded on the unmodified code in the C2 task before any C2 code is written; C3 (after C5, plan review 5) later converts them to tolerance references with the other filter pins — bit-exact proof is needed on this machine, libm independence afterwards — cost if wrong: none beyond re-recording.
- Ruling: C1 primes only RING OUT, only track channels (the master filter has no LFO path), by running `accumulateLFOs` once on `exportCopy()` copies of the snapshot LFOs with block 0's frame count, BPM and `gridSteps`, then `prime` per track with `filterParams(state:modulation:)` (nil when the row has no offset, as the callback does). LOOP keeps today's prime (its warm-up makes block 0 moot and keeps LOOP guards unchanged); Play is unchanged (builder ruling) — cost if wrong: a free S&H LFO that wraps inside block 0 draws a different random value in the copy than in block 0 (rare, S&H export is already non-deterministic), so its first block still ramps.
- Ruling: C3's tolerance identity stores a summary per render (per channel: 64 window RMS values, 64 point samples, 64 window peaks |x| and 64 window peaks |x[n] - x[n-1]|; plan review 6), compared with `|got - ref| <= 1e-4 + 1e-3 * |ref|`. It replaces `FilterBankTests.bitIdentity`, `LadderFilterTests.ladderBitIdentity`, `ScreamFilterTests.screamBitIdentity` (both voicings) and the C2 guards. Export-level FNV guards (`CleanupRenderIdentityTests`, `HandoffIdentityTests`, `TrackLengthIdentityTests`, `VelocityIdentityTests`, `BackgroundExportTests`) stay exact — the spec names only the filter test, and those are the project's established bit-identity pattern — cost if wrong: a DSP change below 1e-4 slips past the filter unit guards (the export guards still catch it), and export guards still move with libm.
- Ruling: `resonanceBound` at more frequencies keeps today's bars (peak < 2.0 at DRIVE 0, < 2.1 at DRIVE 1) for every model; a cell over its bar is not widened: it is wrapped in `withKnownIssue` with the measured peak and gets a TODO.md line under the filter follow-ups — no human can approve a new bar — cost if wrong: a real overshoot stays open, but visible.
- Ruling: drift = per channel, per side, per stage multiplier on the ladder's integrator gain, `m[s][i] = (1 + d_i) (1 + e_s)`. `d_i` uniform in +-1 % drawn per stage, then its mean over the 4 stages removed and, if any `|d_i|` then exceeds 1 %, all four scaled down by `0.01 / max|d_i|` (zero mean and the +-1 % range both hold: stage spread without a per-track pitch offset); `e_left = +e`, `e_right = -e`, e uniform in +-0.25 % (L / R mismatch up to 0.5 %, mono pitch centred). Seed `0xD21F7000 + channel` through `Rng`, so tracks 0-5 and the master (channel `GDSP_MAX_TRACKS`) each have their own. Drawn at `gdsp_filter_create`, stored in `GDSPFilterBank`, so `gdsp_filter_reset` / `prime` and a fresh export bank keep the same drift as the live bank (export matches playback) — cost if wrong: width or spread differs from what the user meant; two constants (`kDriftStage = 0.01`, `kDriftSide = 0.0025`) to retune by ear.
- Ruling: drift multiplies `g` inside `LadderState::tickPre` per stage (`g_i = g * m[i]` in that stage's `d_i` and `a_i`); with all multipliers 1.0 the product is exact, so a new debug hook `gdsp_debug_filter_bypass_drift` reproduces the pre-drift ladder bit for bit — proves drift is the only change — cost if wrong: four extra multiplies per ladder tick.
- Ruling: after C5, a ladder characterisation test that fails only because one side's cutoff moved (pitch, level or handover bars measured on the left channel) switches to `FilterTest.nominalBank()` (drift bypassed) with a one-line reason; pins re-record; anything else is a regression. Drift itself is covered by its own tests plus one drift-on RES 20 stability check and one drift-on SVF -> LADDER handover at the existing bar — those tests measure the nominal circuit's law, and drift is a per-track deviation — cost if wrong: characterisation tests no longer see drift.
- Ruling (plan review 1): the stale-k flag is cleared only where `c.kX` was written from a computed value, i.e. when `t.hasKX` (the copy from `t`) or by the rebuild from `c.res`; a copy of the carried `t.kX = c.kX` leaves it set. The switching guard gains a fresh bank on SVF at block 0 then SCREAM at block 1, and on again at block 44 with SVF then SCREAM at block 45 — the unprimed and re-primed paths are where a wrongly cleared flag would let an unramped stale k through — cost if wrong: none (two guard cells).
- Ruling (plan review 3): in a steady block the drive constant adds (`ds.gain/trim/bias/w += dd.*`) run on frame 0 like the control lines and are skipped only from frame 1 on, so a -0.0 turned +0.0 by the first add matches today bit for bit — cost if wrong: none.
- Ruling (plan review 4): the switching schedule also varies DRIVE `[0, 0.3, 1][(b / 9) % 3]` and BASS `[0.6, 1][(b / 13) % 2]`, so the drive skip, ADAA bypass at DRIVE 0, `biasRamps` and `dhLad` all run under the guards — cost if wrong: none.
- Ruling (plan review 5): C5 lands before C3 (Task 4 is C5, Task 5 is C3), so the ladder pins are still FNV when drift lands and `driftBypassReproducesNominal` proves bit for bit; C3 then records its tolerance references from the drift-on renders — cost if wrong: none (order only; commit prefixes unchanged).
- Ruling (plan review 6): `FilterReference.summary` adds per-window peak |x| and per-window peak |x[n] - x[n-1]| (128 more values per channel, same tolerance), and the sensitivity check adds a one-sample click (+0.05 at one index) and a fade-length mutation (the off switch one block later), each of which must FAIL — RMS and points alone can miss a click — cost if wrong: none.
- Ruling (plan review 7): off-after-fade transparency asserts bit-equality from the fade's end inside block 20 (sample `20 * 512 + 193` on), not only from block 21 — cost if wrong: if the measured end is a sample later, the implementer reports the exact index rather than moving it silently.
- Ruling (plan review 8): `ringOutFirstBlockMatchesStaticAtBlockZeroCutoff` also asserts the static run's primed cutoff (`gdsp_debug_filter_cutoff_hz`) bit-equals `m0` — the `==` on the first block is only meaningful when both runs see the same Float — cost if wrong: none.
- Ruling (plan review 10): the hand check and FILTERS.md name the audible side effect: a self-oscillating ladder heard in mono beats at the L / R pitch difference (about 2.2 Hz at 440 Hz, 22 Hz at 4.4 kHz at the full 0.5 %); `driftRes20Stable` measures each channel separately against the nominal bank — cost if wrong: the user is surprised by the beating; one constant (`kDriftSide`) to lower.
- Ruling (plan review 11): a C2 "gain" needs max(after means) < min(before means) over the three runs and at least 5 % lower, backed where possible by a direct steady-vs-ramp timing of `gdsp_filter_process` (one channel, 20 000 blocks, release); "no slowdown" means every case's mean at most min(+0.3 points, +5 %) over its before mean, every max under the 25 % gate — cost if wrong: a real gain under 5 % is reported as no gain.
- Ruling: Play stays unchanged and the spec Done-when's "at Play" is satisfied by the builder ruling (no Play test) — cost if wrong: the first live block after Play may still ramp from the previous cutoff, as today.

## Review Focus

1. A MODEL or VOICE switch into SCREAM right after RES moved while SCREAM was inactive (stale `kClip` / `kDiode`) must sound exactly as before: Task 2's switching guard.
2. The filter toggled off and back on in a run of steady blocks (on-gain fading in and out) must neither click nor change: Task 2's switching guard plus Task 5's off-after-fade transparency.
3. A RING OUT export with a free-running (not synced) sine LFO on FREQ must prime to the same value block 0 uses: Task 3's free-LFO case.
4. One long `process` call against 512-frame blocks on a steady filter must stay equal (the steady path recomputes on frame 0 of each call): the existing `chunkInvariance`, plus a ladder and DIODE variant in Task 2.
5. A fresh export bank must carry the live bank's drift (export matches playback), and `reset` must not reseed it: Task 4's `driftSurvivesResetAndNewBank`.

---

### Task 1: C4 — bench adds FREQ LFOs instead of replacing; steady cases

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (case list line 19-27, name parsing near line 64-77, `allLFOs` near line 212-222, case comment block)

**Interfaces:**
- Produces: bench case names "Waveguide all filters steady", "Waveguide all ladders steady", "Waveguide all screams steady" (later tasks cite them).

- [ ] **Step 1:** `allLFOs` becomes `lfos + filterLFOs` for every filter case (synth LFOs kept), and the filter LFOs are left out for names ending in " steady". Parse " steady" like " top" (strip the suffix before the `base.hasSuffix` checks). Add the three steady names to `arguments` and one comment line describing them.
- [ ] **Step 2:** `swift build --build-tests` passes; `swift test --filter StreamingBenchmark` passes (skipped without `GROOVY_BENCH`).
- [ ] **Step 3: Before bench (3 runs).** Run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark 2>&1 | grep BENCH` three times. Keep the output in `/tmp/filter-bench-before-{1,2,3}.txt` (outside the repo). Expected: every case passes the 25 % gate (as today); if a filter case now fails the gate because the synth LFOs were added, stop and report (that is a finding, not a C4 fix).
- [ ] **Step 4: Commit**

```bash
git add Tests/GroovyBoxBench/StreamingBenchmarkTests.swift
git commit -m "refactor: bench all-filters adds FREQ LFOs to synth LFOs"
```

The commit body lists the three new steady cases and why (C2 measurement).

---

### Task 2: C2 — skip per-sample control math when nothing ramps (bit-identical)

**Files:**
- Create: `Tests/GroovyBoxTests/FilterSteadyIdentityTests.swift`
- Modify: `Tests/GroovyBoxTests/Support/FilterTestSupport.swift` (add `renderStereo`)
- Modify: `Sources/GroovyDSP/Filter.cpp` (`Targets`, `sanitize`, `gdsp_filter_prime`, `gdsp_filter_process`)
- Modify: `Sources/GroovyDSP/Filter.h` (`FilterChannel`: two stale flags)
- Modify: `docs/engines/FILTERS.md` (a short "Steady blocks" note under "Switching" or the CPU section)

**Interfaces:**
- Produces: `FilterTest.renderStereo(_ input: [Float], params: GDSPFilterParams, block: Int = 512, bank: FilterBank = FilterBank(sampleRate: sr), channel: Int = 0, schedule: ((Int) -> GDSPFilterParams)? = nil) -> (left: [Float], right: [Float])` (same input on both sides; Tasks 4 and 5 use it).
- Produces: `FilterSteadyIdentityTests.cases: [(name: String, params: GDSPFilterParams)]` and `FilterSteadyIdentityTests.switchingSchedule(_ b: Int) -> GDSPFilterParams` (Task 4 re-records the ladder ones, Task 5 converts their pins).
- Produces in C++: `Targets sanitize(const GDSPFilterParams &p, float sr, bool bothScream)`; `Targets` gains `bool hasKClip, hasKDiode`; `FilterChannel` gains `bool kClipStale = true, kDiodeStale = true`.

- [ ] **Step 1: Write the guards on the unmodified code.** `FilterSteadyIdentityTests` (Swift Testing, `@Suite("Filter steady identity")`), input `FilterBankTests.seededNoise(seed: 42, count: T.sr)` (2 s for the schedule), hash `FMBitIdentityTests.fnv(left + right)` of `renderStereo`. Parameterised `steadyRender(case:)` over these steady params (held every block):

| name | model / voice / slope / type | FREQ | RES | DRIVE | BASS |
|---|---|---|---|---|---|
| svf12 | SVF, 12, BP | 1500 | 12 | 0.6 | 1 |
| svf24 | SVF, 24, LP | 800 | 14 | 0 | 1 |
| ladder24 | LADDER, 24, LP | 800 | 18 | 0.3 | 0.5 |
| ladder12notch | LADDER, 12, NOTCH | 1200 | 6 | 0 | 1 |
| clip24 | SCREAM CLIP, 24, HP | 600 | 17 | 0.5 | 1 |
| diode24 | SCREAM DIODE, 24, LP | 500 | 18.5 | 0.5 | 1 |

  plus `switchingRender()` with `switchingSchedule(b)`: FREQ `300 + Float(b / 4) * 90` (steady 4-block spans), RES `[2, 9, 14, 18.5][(b / 3) % 4]`, model `[SVF, LADDER, SCREAM][(b / 7) % 3]`, voice `(b / 5) % 2`, slope `(b / 6) % 2`, type `(b / 11) % 4`, DRIVE `[0, 0.3, 1][(b / 9) % 3]`, BASS `[0.6, 1][(b / 13) % 2]`, `on` false for `40...43`; blocks 0 and 1 are SVF then SCREAM (fresh bank), blocks 44 and 45 SVF then SCREAM (plan review 1). Each test also asserts the render is audible (`rmsDb > -60`) and prints the hash on mismatch. Add `chunkInvarianceSteady(case:)` for ladder24 and diode24: one call of the whole input equals 512-frame blocks (both channels, `==`).
- [ ] **Step 2: Record.** Run `swift test --filter FilterSteadyIdentity` on the unmodified C++; copy the printed hashes into the expected table (the source comment says: recorded on the base commit of this item, before C2; ladder entries are pre-drift). Run again: PASS.
- [ ] **Step 3: Implement the scream-k skip.** `sanitize(p, sr, bothScream)`: `kClip` only when `bothScream` or (model SCREAM and voice CLIP), `kDiode` likewise; set `hasK*`. In `gdsp_filter_process`, before the `!c.primed || rampsDisabled` copy: `fading = t.tap != (c.primed ? c.tap : t.tap) || (c.primed && c.nFades > 0)`; a voicing is needed when `fading` or its engine is `tapEngine(t.tap)`. Needed and missing in `t`: `screamFeedback(v, t.res)`. Not needed: `t.kX = c.kX`, `c.kXStale = true`. After the copy and before `startFade`: needed and stale: `c.kX = screamFeedback(v, c.res)` and clear the flag; where the copy wrote `c.kX`, clear the flag only when `t.hasKX` (plan review 1). `gdsp_filter_prime` calls `sanitize(..., true)` and clears both flags.
- [ ] **Step 4: Implement the steady skip.** After `startFade`, compute `steady` per the Rulings (all `d*` zero, `dd` all zero, `dhLad == 0`, `c.nFades == 0`, `c.on && c.onGain >= 1.0f`). In the drive chunk loop run the `ds += dd` adds (gain, trim, bias, w) on frame 0 of the block and skip them from frame 1 on when the drive does not ramp (plan review 3). In the frame loop compute the block from the `c.logHz += dLog` line through the `x.cs` / `x.ds` setup only when `!steady || i == 0`; hoist `onMix` (`fadeShape(1.0f)`) and `breathT` / `x.topT` likewise. The per-frame breathing (`breathRuns`, per side `ladderStep` with `kEffScale`), the DIODE top detector and gain computer stay per frame. No other change; every non-steady block runs today's statements in today's order.
- [ ] **Step 5: Verify bit-identity.** `swift test --filter "FilterSteadyIdentity|FilterBankTests|LadderFilterTests|ScreamFilterTests|FilterHandoverSweep|FilterIntegration|CleanupRenderIdentity|HandoffIdentity"` → all PASS with no pin changed. Then `swift test` (full suite) → PASS, including `AudioThreadSafetyTests` and the filter `zeroAllocation` tests.
- [ ] **Step 6: After-C2 bench (3 runs)** as in Task 1 Step 3, into `/tmp/filter-bench-c2-{1,2,3}.txt`. Expected per plan review 11: the steady cases' max(after) < min(before) and at least 5 % lower; no case over min(+0.3 points, +5 %). Also time `gdsp_filter_process` directly (release, one channel, 20 000 blocks of 512, steady params against the same params with FREQ ramping) and record both. If the steady gain is absent, profile (`instruments` or a counted loop) and report; do not commit a claimed gain.
- [ ] **Step 7: Docs.** FILTERS.md: a few lines on steady blocks (what is skipped, bit-identical, the scream-k stale rule) and the before / after-C2 means of the steady and all-filters cases.
- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyDSP/Filter.cpp Sources/GroovyDSP/Filter.h Tests/GroovyBoxTests/FilterSteadyIdentityTests.swift Tests/GroovyBoxTests/Support/FilterTestSupport.swift docs/engines/FILTERS.md
git commit -m "refactor: skip filter control math on steady blocks"
```

The body states: bit-identical (guards recorded before the change, every existing pin unchanged) and the bench means.

---

### Task 3: C1 — RING OUT primes track filters with block-0 modulation

**Files:**
- Modify: `Sources/GroovyBox/Export/OfflineRender.swift` (a static helper, call before `renderRingOut`)
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyDSP/Filter.cpp` (debug accessor)
- Modify: `Tests/GroovyBoxTests/OfflineRenderTests.swift` (new tests)
- Modify: `Tests/GroovyBoxTests/CleanupRenderIdentityTests.swift` (re-record `lfoFilter` only; and any other export guard named in Step 5)

**Interfaces:**
- Produces: `float gdsp_debug_filter_cutoff_hz(const GDSPFilterBank *b, int32_t channel)` = `exp(c.logHz)` (0 for a bad channel; setup-only, unmarked).
- Produces: `static func blockZeroModulation(lfos: [LFO], bpm: Double, gridSteps: Double, frames: Int) -> ModOffsetTable` and `static func primeTrackFilters(_ snapshot: ExportSnapshot, modulation: ModOffsetTable)` on `OfflineRender` (internal, testable).

- [ ] **Step 1: Write the failing tests** in `OfflineRenderTests`:
  - `ringOutPrimesBlockZeroModulation`: guard pattern (`CleanupRenderIdentityTests.guardPattern()`), kick filter LADDER 24 LP 800 RES 12 (as `CleanupRenderIdentityTests.filtered`), one synced sine LFO (quarter, `phaseOffset` 0.25, amount 0.5) on kick `.filterFreq`. Expected `m0 = FXProcessor.filterParams(state:modulation:)` cutoff from `blockZeroModulation` on independent copies. After `primeTrackFilters`, `gdsp_debug_filter_cutoff_hz(bank, kick)` equals `m0` within 1e-4 relative and differs from the unmodulated 800 by more than 1 %.
  - `ringOutFirstBlockMatchesStaticAtBlockZeroCutoff`: RING OUT kick stem with that LFO, against RING OUT kick stem with no LFO and `filterFreq = m0`; the first `OfflineRender.blockSize` samples are `==` on both channels (block 0 then has no ramp in either). Also assert the static run's primed cutoff bit-equals `m0` (`gdsp_debug_filter_cutoff_hz` on the snapshot bank, plan review 8). Assert the first block is audible.
  - `ringOutPrimesFreeLFO`: the same with a free sine LFO at 2 Hz, phase 0.3: prime equals block 0's cutoff (Review Focus 3).
  - `loopPrimeUnchanged`: a LOOP export with the LFO hashes the same before and after (record on the unmodified code first, as Task 2 Step 2).
- [ ] **Step 2:** Run `swift test --filter OfflineRender` → the two priming tests FAIL (cutoff 800 / first block differs), `loopPrimeUnchanged` passes.
- [ ] **Step 3: Implement.** `blockZeroModulation` runs `accumulateLFOs(lfos: lfos.map { $0.exportCopy() }, table:, frameCount: frames, bpm:, gridSteps:)` on a fresh `ModOffsetTable(trackCount: Const.tracks.count)`. In `render`, `case .ringOut:` calls both helpers with `pattern.bpm`, `pass.position.gridSteps(afterFrames: OfflineRender.blockSize)` and `OfflineRender.blockSize` before `pass.renderRingOut`. `primeTrackFilters` re-primes every track channel (`modulation.hasAnyOffset ? modulation : nil`, as the callback); the master channel keeps the snapshot's prime. LOOP and dry are untouched. Add the C accessor.
- [ ] **Step 4:** `swift test --filter OfflineRender` → PASS.
- [ ] **Step 5: Re-record intended changes only.** Run `swift test`. Expected failures: `CleanupRenderIdentityTests.lfoFilter` (RING OUT with FREQ LFOs). Any other failing guard must be a RING OUT export with an LFO on a filter target (check its setup); re-record those and list them; anything else is a regression. Update the guard's doc comment: "re-recorded for C1 (RING OUT primes with block-0 modulation)".
- [ ] **Step 6: Docs.** FILTERS.md (switching / export priming paragraph) and the manual's export note if it describes priming (`Sources/GroovyBox/Manual/Pages/` — grep "RING OUT"); one sentence each.
- [ ] **Step 7: Commit**

```bash
git commit -am "fix: RING OUT primes track filters with block-0 modulation"
```

(Add the new test files explicitly if any.) Body: re-recorded guards and why; Play unchanged per builder ruling.

---

### Task 4: C5 — ladder drift, always on (before C3, plan review 5)

**Files:**
- Modify: `Sources/GroovyDSP/Ladder.h` (`tickPre` takes the stage multipliers)
- Modify: `Sources/GroovyDSP/Filter.h` (`GDSPFilterBank`: `double drift[GDSP_FILTER_CHANNELS][2][4]`, `bool driftBypassed`)
- Modify: `Sources/GroovyDSP/Filter.cpp` (draw at create, pass per side via `TickCtx`, debug hooks)
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (debug hooks)
- Create: `Tests/GroovyBoxTests/LadderDriftTests.swift`
- Modify: `Tests/GroovyBoxTests/Support/FilterTestSupport.swift` (`nominalBank()`), ladder FNV pins and export guards that use the ladder
- Modify: `docs/engines/FILTERS.md` (new "Drift" subsection under Ladder model), `Sources/GroovyBox/Manual/Pages/DepthFiltersPage.swift` (one sentence in the ladder depth section)

**Interfaces:**
- Consumes: `FilterTest.renderStereo` and `FilterSteadyIdentityTests` (Task 2).
- Produces: `LadderOut LadderState::tickPre(double xin0, double gt, double k, double m, double ih, double thermA, const double *gm) GDSP_NONBLOCKING` (`gm` = 4 stage multipliers); `void gdsp_debug_filter_bypass_drift(GDSPFilterBank *b, int32_t bypass)`; `float gdsp_debug_filter_drift(const GDSPFilterBank *b, int32_t channel, int32_t side, int32_t stage)` (the multiplier; 1 for bad indices); `FilterTest.nominalBank() -> FilterBank` (drift bypassed).

- [ ] **Step 1: Guards before drift.** Run the full suite and confirm green: B's no-change guards (`HandoffIdentityTests`, `CleanupRenderIdentityTests`, `TrackLengthIdentityTests`, `VelocityIdentityTests`, `BackgroundExportTests`, `ModulationGoldenTests`) and every filter FNV pin. Copy the ladder FNV pins (`ladderBitIdentity`, FilterSteadyIdentity `ladder24`, `ladder12notch`, `switching`) to `...Nominal` constants; they stay as the drift-bypassed expectation, bit for bit.
- [ ] **Step 2: Write the failing tests** in `LadderDriftTests` (LADDER 24 LP, FREQ 1000, RES 12, seeded noise, `renderStereo`):
  - `driftLeftRightDiffer`: `rms(L - R) / rms(L) > 1e-3` on a drift-on bank; on `nominalBank()` the same ratio is `< 1e-4` (dither only). (If the measured drift-on ratio is under 1e-3, report the measurement; the bar is 10x the nominal ratio at minimum.)
  - `driftDiffersBetweenTracks`: channels 0 and 1 of one bank, same input: left outputs differ by `rms ratio > 1e-3`; channel `FilterBank.masterChannel` differs from every track channel's (multiplier tables via `gdsp_debug_filter_drift` not all equal).
  - `driftRepeatsPerSeed`: channel 3 of two fresh banks: both channels `==`.
  - `driftSurvivesResetAndNewBank`: after `reset(channel:)` and `prime`, the multiplier table equals a fresh bank's (Review Focus 5).
  - `driftRanges`: every multiplier within `[1 - 0.0126, 1 + 0.0126]`; per channel and side, the 4 stage terms have mean within 1e-9 of 0 after dividing out the side term (`m[s][i] / mean_i m[s][i]`), and left and right side terms are opposite (`mean_i m[0][i] - 1 == -(mean_i m[1][i] - 1)` within 1e-9).
  - `driftBypassReproducesNominal`: with `gdsp_debug_filter_bypass_drift(bank.handle, 1)`, the ladder renders hash (FNV) to their `...Nominal` pins, bit for bit.
  - `driftRes20Stable`: drift on, every ladder TYPE x SLOPE at RES 20, 3 s of silence then the kick: finite, and each channel's ring level separately within 1 dB of the nominal bank's same channel (plan review 10).
- [ ] **Step 3:** Run `swift test --filter LadderDrift` → FAIL (symbols missing / L == R).
- [ ] **Step 4: Implement.** `tickPre`: `g_i = g * gm[i]` in that stage's `d_i` and `a_i`; nothing else changes (with `gm` all 1.0 the arithmetic is exact). `gdsp_filter_create` draws the table per the Rulings (`Rng(0xD21F7000ull + channel)`, `bipolar()`; `kDriftStage = 0.01`, `kDriftSide = 0.0025`). `TickCtx` gets `const double *gm[2]`, set per block to `b->drift[channel][s]` or a static all-ones table when `driftBypassed`; both `tickPre` call sites pass `x.gm[s]`. Hooks are setup-only. No allocation on the audio path; `GDSP_NONBLOCKING` unchanged on `tickPre`.
- [ ] **Step 5:** `swift test --filter LadderDrift` → PASS.
- [ ] **Step 6: Re-record intended changes only.** Run `swift test`. Expected to change: the ladder FNV pins (`ladderBitIdentity`, FilterSteadyIdentity `ladder24` / `ladder12notch` / `switching`) and export guards whose renders put a LADDER filter on (`CleanupRenderIdentityTests.steadyFilter`, `.lfoFilter`: kick on LADDER). Re-record each after checking its render enables the ladder; the SVF `bitIdentity`, the scream pins and the non-ladder steady guards must not move. Ladder characterisation tests failing only on a drifted side switch to `nominalBank()` per the Rulings, with a one-line reason; list every switched test in the commit body. Anything else: regression.
- [ ] **Step 7: After-C5 bench (3 runs)** into `/tmp/filter-bench-c5-{1,2,3}.txt`. Expected (plan review 11): every case at most min(+0.3 points, +5 %) over before (Task 1), ladder cases included; max under 25 %.
- [ ] **Step 8: Docs.** FILTERS.md "Drift": the multiplier law, ranges, seeds (per channel, master its own), no walk, always on, bypass hook for tests, the measured L / R ratio, and the mono beating of a self-oscillating ladder (about 2.2 Hz at 440 Hz, 22 Hz at 4.4 kHz at the full 0.5 %). Manual: one plain sentence that each track's ladder (and the master's) has its own small, fixed analog mismatch, slightly different left and right.
- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyDSP Tests/GroovyBoxTests docs/engines/FILTERS.md Sources/GroovyBox/Manual/Pages/DepthFiltersPage.swift
git commit -m "feat: seeded per-track ladder drift, always on"
```

Body: drift law; re-recorded guards and why (ladder renders, beta rule); tests moved to the nominal bank.

---

### Task 5: C3 — tolerance-based filter identity, off-after-fade, resonanceBound grid

**Files:**
- Create: `Tests/GroovyBoxTests/Support/FilterReference.swift`
- Modify: `Tests/GroovyBoxTests/FilterBankTests.swift` (`bitIdentity`, new tests), `LadderFilterTests.swift` (`ladderBitIdentity`), `ScreamFilterTests.swift` (`screamBitIdentity`), `FilterSteadyIdentityTests.swift`
- Modify: `docs/testing.md` (identity conventions: filter-unit references vs export FNV guards)

**Interfaces:**
- Consumes: the drift-on FNV pins and the `...Nominal` pins (Task 4); `renderStereo` (Task 2).
- Produces: `enum FilterReference { static func summary(_ x: [Float]) -> [Float]; static func summary(stereo: (left: [Float], right: [Float])) -> [Float]; static func check(_ name: String, _ got: [Float], _ ref: [Float]) }` — `summary` over 64 equal windows: their RMS, the samples at `i * n / 64 + n / 128`, their peak |x| and their peak |x[n] - x[n-1]| (256 values per channel); `check` expects equal counts and `|g - r| <= 1e-4 + 1e-3 * |r|` per entry, and on failure prints `got` as a Swift array literal for re-recording.

- [ ] **Step 1: Record references on the current code** (the pins as Task 4 left them). Add the reference arrays (one `static let` per render; mono summaries for the existing three tests, stereo for the C2 guards and the `...Nominal` ladder renders) and switch each pinned test, and `driftBypassReproducesNominal`, to `FilterReference.check`. Keep the FNV asserts in the same run once to prove the references come from the pinned output, then delete the FNV asserts and constants. One history line per reference ("tolerance reference recorded in C3 from the render pinned at <old hash>").
- [ ] **Step 2: Prove sensitivity.** Each of these temporary mutations must make `check` FAIL, then revert: the bitIdentity schedule's RES 12 -> 12.05; a one-sample click (+0.05 added to one output sample mid-render); a fade-length mutation (the switching schedule's off switch one block later).
- [ ] **Step 3: Off-after-fade transparency.** `offAfterFadeIsTransparent(model:)` over SVF 12, SVF 24, LADDER 24, CLIP 24, DIODE 24 (RES 15, DRIVE 1, FREQ 400): `renderStereo` with on for blocks 0...19, off from block 20; from sample `20 * 512 + 193` on (the fade's end inside block 20), both channels `==` the input bit for bit (plan review 7). Expected: PASS; if the exact end is off by a sample, report the measured index.
- [ ] **Step 4: resonanceBound grid.** `resonanceBoundGrid(model:cutoff:)`: the five models above, cutoffs 20, 60, 100, 440, 1000, 5000, 12000, 19845 Hz, RES 20, LP, `syntheticKick()`; finite and peak < 2.0; `resonanceBoundGridDriven` the same at DRIVE 1, peak < 2.1. A failing cell follows the `withKnownIssue` ruling (measured peak in the issue comment, TODO.md line).
- [ ] **Step 5:** `swift test --filter "FilterBankTests|LadderFilterTests|ScreamFilterTests|FilterSteadyIdentity|LadderDrift"` → PASS; full `swift test` → PASS.
- [ ] **Step 6: Commit**

```bash
git add Tests/GroovyBoxTests docs/testing.md TODO.md
git commit -m "test: tolerance-based filter identity, off fade, RES 20 grid"
```

---

### Task 6: Final verification and docs

**Files:**
- Modify: `docs/plans/2026-11-03-fixes-stability-design.md` (a "Results (C)" section after section C), `TODO.md` (tick the Filter follow-ups queue line with date and plan path), `docs/engines/FILTERS.md` (bench table: before / after-C2 / after-C5 means)

- [ ] **Step 1:** Run the `groovy-verify` skill (build, full tests, audio-thread safety, Xcode sync, emoji scan, release bench). Expected: all green; Xcode project unchanged (no new source files).
- [ ] **Step 2:** Results (C) lists: what each item did, bit-identity evidence for C2, the re-recorded guards per commit, tests moved to the nominal bank, the bench table (three runs each), any `withKnownIssue` cell, and "Hand check: C5 ladder drift by ear, including the mono beating of a self-oscillating ladder (about 2.2 Hz at 440 Hz, 22 Hz at 4.4 kHz)" for the user.
- [ ] **Step 3: Commit**

```bash
git add docs/plans/2026-11-03-fixes-stability-design.md TODO.md docs/engines/FILTERS.md
git commit -m "docs: filter follow-ups results"
```
