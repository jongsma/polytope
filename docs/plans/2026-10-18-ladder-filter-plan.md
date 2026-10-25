# Ladder Filter (Stage 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Moog-style transistor ladder as filter MODEL 1, a SLOPE menu (12 / 24 dB on both models) and a BASS knob, on every track and the master, with old sessions bit-identical.

**Architecture:** The ladder is a new C++ unit (`Sources/GroovyDSP/Ladder.h/.cpp`) driven from `Filter.cpp` behind the shipped DRIVE stage, inside the existing 2x halfband loop; `GDSPFilterParams` gains `slope` and `bass`. Model and slope switches use a generalised crossfade that retargets from the current mix. Swift carries three new FX fields through `FXState`, `TrackFXUIState` (persisted), the master state, `ModTarget.filterBass` and the FILTER section UI.

**Tech Stack:** C++20 (GroovyDSP), Swift 6 / SwiftUI, Swift Testing.

**Spec:** `docs/plans/2026-10-18-ladder-filter-design.md` (read its "Clarifications" section: it carries the numeric acceptance targets). Background: `docs/plans/2026-10-17-filter-research.md` sections 2.3-2.9, `docs/engines/FILTERS.md`.

## Global Constraints

- Old sessions bit-identical: SVF at 12 dB output must not change. `FilterBankTests.bitIdentity`, `driveZeroPinned` (three pins) and every existing filter test pass unchanged; never re-pin them.
- New fields default to SVF / 12 dB / BASS 1 when absent (Swift and C++).
- C API: `GDSP_FILTER_MODEL_LADDER = 1`; `GDSP_FILTER_SLOPE_12 = 0`, `GDSP_FILTER_SLOPE_24 = 1`; `GDSPFilterParams` appends `int32_t slope; float bass;` after `drive`; `gdsp_abi_version()` 5 -> 6. Hostile values: unknown model -> SVF, unknown slope -> 12, bass clamped to 0...1, NaN bass -> 1.
- C++ rules (`CLAUDE.md`): `GDSP_NONBLOCKING` on every audio-thread function including out-of-line definitions, no allocation / locks / exceptions on the audio thread, `-ffp-contract=off`, double state for the ladder. A channel holds state for both models (no allocation on a switch). Ladder runs at 2x through the existing `Halfband2x`; 1x is not allowed.
- Self-oscillation (ladder, RES 20): in tune within 5 cents up to 2 kHz, 15 cents above; level -12...-3 dBFS; stable (last 0.5 s within 1 dB of the 0.5 s before).
- RES feel: ladder small-signal peak gain at fc, at the default BASS 1, at RES 0.707 / 2 / 5 / 10 within 3 dB of the SVF's (about -3 / 6 / 14 / 20 dB); self-oscillation starts between RES 15 and 20. (Note: this replaced a BASS 0 definition after review; at BASS 1 the input boost raised the peak 11-14 dB above the SVF's.)
- BASS: default 1. At BASS 1, LP 24 passband at FREQ / 10 within 1.5 dB of its RES 0.5 level for every RES below the self-oscillation start (may widen near the top only if the two bars below require it, documented with numbers). At BASS 0 the passband drops monotonically with RES. Prefer in-loop compensation (feedback high-pass) over plain input gain.
- Bars, in priority order: (a) self-oscillation window holds at every BASS; (b) full-scale kick (the `syntheticKick()` in `FilterBankTests`) through LP 100 Hz at RES 20 finite and peak below 2.0, or a documented ladder bar no higher than 2.5, at BASS 0 and 1, DRIVE 0 and 1; (c) the BASS 1.5 dB bound.
- Level match on MODEL switch, RES 0.707, BASS 1, small signal: LP at FREQ / 10, HP at FREQ x 4, BP at its peak, NOTCH at FREQ / 10 and FREQ x 4, each within 1 dB of the SVF at the same slope; NOTCH depth at FREQ at least 30 dB. Per-type normalisation gains on the ladder mixes are allowed.
- Switching: MODEL / SLOPE / ladder TYPE changes crossfade raised-cosine, at least 192 samples; a change during an active fade retargets from the current mix (no step, no queue, no ignored change). BASS ramps per sample.
- `ModTarget.filterBass`: index 48, `count` 48 -> 49, group `.filter`, display name "Filter bass", knob range 0...1.
- Persistence keys `filterModel`, `filterSlope`, `filterBass` on `TrackFXUIState`, `Double` like `filterType`.
- CPU: release benchmark all-filters cases under the 25 % thread-CPU gate; if the ladder case misses, stop and report numbers (cuts need the user's approval).
- UI copy: "MODEL" menu options "SVF", "LADDER"; "SLOPE" options "12", "24"; BASS tooltip exactly "Ladder bass: 1 keeps the low end under resonance, 0 thins it like a vintage ladder". User-facing name is Polytope. No emojis anywhere.
- Commits: `feat:` / `fix:` / `test:` / `docs:`, first line under 70 chars, ending with exactly
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and
  `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`.
- New `.cpp` files: run `xcodegen generate` and commit the regenerated `GroovyBox.xcodeproj`.

## Review Focus

1. An LFO on FREQ sweeping a resonant ladder (RES 15-20) through the bottom of the range (20-60 Hz) on a bassline: no blow-up, no NaN fallback chatter, no DC. Pinned by `ladderLowCutoffSweep` (Task 1).
2. Switching MODEL while the old model is self-oscillating at RES 20: the fade must not produce a level spike above the larger of the two outputs. Pinned by `modelSwitchWhileOscillating` (Task 2).
3. An old preset opened, then MODEL changed and saved, then reopened: the three new keys round-trip and the master keeps its own model. Pinned by `ladderStateRoundTrip` (Task 3).
4. The master filter on LADDER with BYPASS toggled: bypass and un-bypass must restore the ladder, not the SVF. Pinned by `masterLadderBypass` (Task 3).
5. Export of a session using the ladder starts primed (no fade-in) and equals live chunked rendering. Pinned by `ladderPrimeAndChunks` (Task 1).

---

### Task 1: Ladder core in C++, C API fields, Swift param plumbing, early benchmark

**Files:**
- Create: `Sources/GroovyDSP/Ladder.h`, `Sources/GroovyDSP/Ladder.cpp`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (enums, struct fields), `Sources/GroovyDSP/GroovyDSP.cpp` (ABI 6), `Sources/GroovyDSP/Filter.cpp` / `Filter.h` (sanitize new fields; channel holds ladder state; when model is LADDER run the ladder instead of the SVF; no model-switch fade yet: a model change in this task snaps)
- Modify: `Sources/GroovyBox/Sequencer/FXState.swift` (`filterModel: Int = 0`, `filterSlope: Int = 0`, `filterBass: Float = 1`; `filterParams` passes them, `bass` unmodulated for now), every `GDSPFilterParams(` call site (4: sources and tests)
- Modify: `Tests/GroovyBoxTests/Support/FilterTestSupport.swift` (`params(...)` gains `model: Int32 = 0, slope: Int32 = 0, bass: Float = 1`), `Tests/GroovyBoxTests/GroovyDSPScaffoldTests.swift`, `GroovyDSPFoundationTests.swift` (ABI 6)
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (new case "Waveguide all ladders": as "Waveguide all filters" but `filterModel = 1`, `filterSlope = 1`)
- Create: `Tests/GroovyBoxTests/LadderFilterTests.swift`
- Run: `xcodegen generate`

**Interfaces:**
- Produces (C++, namespace `gdsp`, `Ladder.h`): `float ladderFeedback(float res)` (RES 0.5...20 -> k); `struct LadderState` (per side, double state, `reset()`, `finite()`) with `LadderOut tick(double x, double g, double k, double bass)`; `struct LadderOut { double u, p1, p2, p3, p4; }` (loop input and the four pole outputs); `float ladderSelect(int type, int slope, const LadderOut &o)` (pole mixing plus per-type normalisation).
- Produces (C++): `FilterChannel` holds `LadderState ladder[2]` beside `svf[2]`; `resetDsp()` clears both.
- Produces (Swift): `FXState.filterModel: Int`, `.filterSlope: Int`, `.filterBass: Float`; `FilterTest.params(on:type:cutoff:res:drive:model:slope:bass:)`.

- [ ] **Step 1: Write the failing tests** in `LadderFilterTests.swift` (suite "Ladder filter"; `T = FilterTest`; ladder = `model: 1`):
  - `ladderSmallSignal` (arguments: LP24, LP12, HP24, BP24 at RES 0.707 and RES 5, amp 0.001): rendered tone gain at 100 / 1000 / 2000 / 8000 Hz (fc 1000, BASS 0, DRIVE 0) within 0.1 dB of the linear TPT ladder's analytic response at 88200 Hz with the same pole mix, wherever that response is above -40 dB. Put the analytic helper `ladderDb(type:slope:fc:k:f:rate:)` in `FilterTestSupport.swift` beside `rbjDb`.
  - `ladderPeakMatchesSVF`: small-signal (amp 0.001) peak gain at fc 1000 for RES 0.707, 2, 5, 10 on LADDER LP 24 at BASS 1 within 3 dB of the SVF LP 12 at the same RES.
  - `ladderSelfOscillation` (arguments 110, 440, 1760, 7040 Hz): same assertions as `FilterBankTests.selfOscillation`, model 1, at BASS 0 and BASS 1.
  - `ladderOscillationStart`: from silence, RES 15 at 440 Hz either sustains or not; RES 20 sustains; the smallest sustaining RES on a 0.5 grid is between 15 and 20 (record it in the report).
  - `ladderBassHold`: LP 24, fc 1000, tone at 100 Hz amp 0.01: at BASS 1, level within 1.5 dB of the RES 0.5 level for RES 0.5, 2, 5, 10 and every 0.5 step up to below the oscillation start; at BASS 0, level strictly decreasing over RES 0.5, 2, 5, 10.
  - `ladderKickBound`: `FilterBankTests`' synthetic kick through LP 100 Hz RES 20, for BASS {0, 1} x DRIVE {0, 1}: finite, peak below the documented ladder bar `LadderFilterTests.kickBar` (2.0, or up to 2.5 with a comment giving the reason).
  - `ladderLevelMatchesSVF` (slope 12 and 24): the spec's level-match points (Global Constraints) within 1 dB at RES 0.707, BASS 1, amp 0.01; NOTCH depth at fc at least 30 dB.
  - `ladderLowCutoffSweep` (Review Focus 1): bass-range noise burst then a 220 Hz sine, LP 24 RES 18, FREQ scheduled per block on a triangle 20...200 Hz, 4 s: output finite, last 0.5 s mean below 0.01, peak below `kickBar`.
  - `ladderPrimeAndChunks` (Review Focus 5): a primed ladder channel's first 512 samples of an impulse match a warmed-up one within 1e-4 (as `primeStartsWithoutFade`); one long call equals 512-frame blocks bit for bit at LADDER BP 24 RES 12 DRIVE 0.6 BASS 0.5.
  - `ladderZeroAllocationAndHostile`: as `zeroAllocation` and `hostileParams` with model cycling through -1...3, slope -1...2, bass through the hostile list; finite, bounded below 10, no allocation.
  - `ladderNaNInput`: as the SVF NaN test on the ladder.
  - `ladderBitIdentity`: a fixed ladder render pinned (`pinnedFingerprint`), recorded on the first green run.
  - `bassRampSmooth`: BASS scheduled per block on a triangle 0...1 at RES 10 on a 110 Hz sine: `maxCurvatureSpikeRatio` at most 3x the unmodulated BASS 0.5 render.

- [ ] **Step 2: Run them to verify they fail**
  Run: `swift test --filter LadderFilterTests` -> compile failure (no `model:` / `slope:` / `bass:` params, no `ladderDb`).

- [ ] **Step 3: Implement**
  - API, sanitize, ABI and Swift plumbing per Global Constraints and Interfaces. `FXState.filterParams` sets `model`, `slope`, `bass` from the state (bass modulation comes in Task 3).
  - Ladder: four one-pole TPT stages with global negative feedback k, solved zero-delay with the fixed-pivot linearisation (per-stage `tanh(x)/x` gains taken from the previous sample, then the linear loop in closed form, research 2.8 (b)), per-stage tanh placement per research 2.4, a loop saturator bounding self-oscillation. BASS compensation blended by `bass` (prefer the feedback high-pass, research 2.5). `ladderFeedback` maps RES so the peak / oscillation-start targets hold. Tune constants against the tests; document each constant with a one-line reason.
  - In `filterOne`, after `applyDrive`, run `ladder[s].tick` when the model is LADDER, else the SVF path exactly as today (SVF 12 bits unchanged). SLOPE 24 on the SVF is Task 2: until then, model 0 ignores `slope`.
  - Benchmark case "Waveguide all ladders" in `StreamingBenchmarkTests.swift`.

- [ ] **Step 4: Run the tests**
  Run: `swift test --filter LadderFilterTests` then `swift test --filter FilterBankTests` (all pass, no SVF pin changed), then the full `swift test`.

- [ ] **Step 5: Run the early benchmark**
  Run: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`
  Expected: "Waveguide all ladders" thread-CPU max under 25 %. Record both all-filters cases in the report. If it misses, commit what passes and report BLOCKED with the numbers; do not cut nonlinearity.

- [ ] **Step 6: Commit** (`feat: transistor ladder filter model in C++`; the regenerated Xcode project included).

---

### Task 2: SVF 24 dB and model / slope crossfades

**Files:**
- Modify: `Sources/GroovyDSP/Filter.cpp`, `Filter.h` (second SVF per side for 24 dB; generalised fade)
- Test: `Tests/GroovyBoxTests/LadderFilterTests.swift`, `Tests/GroovyBoxTests/FilterBankTests.swift`

**Interfaces:**
- Consumes: `LadderState`, `ladderSelect`, `ladderFeedback`, `FilterChannel::ladder[2]` from Task 1; `FilterTest.params(...model:slope:bass:)`.
- Produces: `FilterChannel` gains `SvfState svf2[2]` (second SVF of the 24 dB pair, own state and loop nonlinearity) and a fade state that mixes the current path with the previous mix; both cleared or primed by `resetDsp` / `gdsp_filter_prime`.

- [ ] **Step 1: Write the failing tests**
  - `svf24SmallSignal` (LP, HP, BP; RES 0.707 and 5; amp 0.001 or 0.1 as in `smallSignal`): within 0.1 dB of two cascaded RBJ sections at 88200 Hz, the resonant one at the RES-derived Q and the other at Q 0.707, wherever above -40 dB (the resonant stage is the builder's documented choice).
  - `svf24SelfOscillation` (440 Hz): RES 20 at slope 24 sustains, in tune, level in -12...-3 dBFS.
  - `svf12Unchanged`: `FilterBankTests.bitIdentity` and `driveZeroPinned` still pass (no new test code; listed so the reviewer checks the pins did not move).
  - `modelSlopeSwitchSmooth`: as `switchesSmooth`, with model, slope and type cycling every few blocks on a 300 Hz sine at RES 6; curvature at most 3x the steady render; includes changes 64 samples apart (inside an active fade).
  - `midFadeRetarget`: switch SVF -> LADDER, then back to SVF 96 samples later (mid-fade): the output never steps (largest sample-to-sample difference at most 1.5x the steady signal's).
  - `modelSwitchWhileOscillating` (Review Focus 2): SVF at RES 20 self-oscillating at 440 Hz, switch to LADDER RES 20: peak during the fade at most the larger of the two steady peaks + 1 dB.
  - `modelSwitchLevel`: at RES 0.707, BASS 1, a 100 Hz tone through LP at fc 1000: the RMS after a MODEL switch is within 1 dB of before.

- [ ] **Step 2: Run them to verify they fail**
  Run: `swift test --filter LadderFilterTests` -> `svf24*` and the switch tests fail (slope ignored, model snaps).

- [ ] **Step 3: Implement** SVF 24 per the Interfaces and the spec (DRIVE once in front; TYPE at 24 dB = same type in both stages); the generalised fade: on any MODEL / SLOPE / TYPE change, the outgoing signal is the current mixed output (old paths keep running until their weight reaches 0), the incoming path starts primed or cleared (builder's call, documented), raised-cosine over a length of at least 192 samples (builder's call, documented); a new change during a fade retargets from the current mix. Fix the SVF TYPE-fade double-change step on the way if the generalised fade covers it, and mark that TODO.md item done if so.

- [ ] **Step 4: Run the tests**
  Run: `swift test --filter LadderFilterTests`, `swift test --filter FilterBankTests` (no pin moved), then the full `swift test`.

- [ ] **Step 5: Commit** (`feat: SVF 24 dB and click-free model and slope switches`).

---

### Task 3: Swift state, persistence, master, BASS LFO target and the FILTER UI

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` (fields `filterModel: Double = 0`, `filterSlope: Double = 0`, `filterBass: Double = 1`; `toFXState`; `fxGroupDoubles`; Codable keys and `read`; clamps model 0...1, slope 0...1, bass 0...1)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (the track and master copies at about :406 and :476 also copy the three fields)
- Modify: `Sources/GroovyBox/Models/ModTarget.swift` (`filterBass`, see Global Constraints), `Sources/GroovyBox/Sequencer/FXState.swift` (`bass` modulated by `m[.filterBass]`)
- Modify: `Sources/GroovyBox/Views/FX/TrackFXSections.swift` (FilterSection: MODEL and SLOPE `LabeledMenu`s beside TYPE, same width and `.notMappable()`; BASS `ModKnobView` after DRIVE, shown only while `filterModel == 1`, `showsModulation: !isMasterView`)
- Test: `Tests/GroovyBoxTests/FilterParamsTests.swift`, `Tests/GroovyBoxTests/MasterFXStateTests.swift`, `Tests/GroovyBoxTests/ModTargetTests.swift`, `TrackFXGroupEqualityTests` (must stay green)

**Interfaces:**
- Consumes: `FXState.filterModel / filterSlope / filterBass` and `FXProcessor.filterParams` from Task 1.
- Produces: `TrackFXUIState.filterModel / filterSlope / filterBass: Double`; `ModTarget.filterBass`.

- [ ] **Step 1: Write the failing tests**
  - `oldPresetDefaults` (FilterParamsTests): decoding a `TrackFXUIState` JSON without the three keys gives 0 / 0 / 1, and `FXProcessor.filterParams` of its `toFXState()` has model 0, slope 0, bass 1.
  - `ladderStateRoundTrip` (Review Focus 3): encode a state with model 1, slope 1, bass 0.3 for a track and model 0 / slope 1 for the master (`PatternView.masterFXKey`), decode via `GroovyPreset`, the values match per track and master.
  - `masterLadderBypass` (Review Focus 4, MasterFXStateTests): master on LADDER; toggling `masterFXBypassed` on then off pushes a master `FXState` whose `filterModel` is 1 again.
  - `filterBassTarget` (ModTargetTests): `ModTarget.filterBass` index 48, `ModTarget.count == 49`, group `.filter`, range 0...1; `filterParams` with a `filterBass` modulation offset of -0.5 on base 1 gives bass 0.5.
  - Existing tests that enumerate `ModTarget` counts or groups updated to 49.

- [ ] **Step 2: Run them to verify they fail**
  Run: `swift test --filter "FilterParamsTests|MasterFXStateTests|ModTargetTests"` -> compile failures / wrong values.

- [ ] **Step 3: Implement** per Files and Global Constraints (copy, option labels and tooltip verbatim). Existing default sessions must produce identical `FXState` for the SVF fields.

- [ ] **Step 4: Run the tests**
  Run: the filter above, then the full `swift test`; build the Xcode target once (`xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build -quiet`, or report if the environment cannot).

- [ ] **Step 5: Commit** (`feat: ladder MODEL, SLOPE and BASS controls, persisted`).

---

### Task 4: Final benchmark and docs

**Files:**
- Modify: `docs/engines/FILTERS.md` (ladder section: structure, nonlinearity placement, RES -> k curve with measured peaks and oscillation start, BASS method and reason, pole-mix types and normalisation gains, SVF 24 and which stage resonates, fade design and length, tests, CPU for both all-filters cases)
- Modify: `docs/plans/2026-10-18-ladder-filter-design.md` (status implemented; Results: measured numbers per acceptance target, deviations, benchmark)
- Modify: `docs/plans/2026-10-17-track-filter-design.md` (Results: one-line pointer to the ladder spec)
- Modify: `TODO.md` (stage 2 done; follow-ups), `docs/testing.md` (`LadderFilterTests`), `docs/UI_GUIDELINES.md` (only if the menu row set a new convention), `README.md` (only if it lists filter features)

- [ ] **Step 1: Run the release benchmark**
  Run: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` twice.
  Expected: both all-filters cases under the 25 % thread-CPU gate; record mean, p99 and max (wall and thread) for both runs.

- [ ] **Step 2: Update the docs** listed above. Numbers come from test runs and the benchmark, not from the research doc.

- [ ] **Step 3: Commit** after a green full `swift test` (`docs: ladder filter results and reference`).
