# Filter Character Pass Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give LADDER and SCREAM their own character (own RES laws, creamy ladder saturation, BASS as a shelf with a -8 dB floor, rougher CLIP and DIODE, SLOPE jumping to the native slope) and drop the SVF matching, with the SVF and old sessions unchanged.

**Architecture:** C++ changes in `Sources/GroovyDSP/Ladder.h/.cpp`, `Scream.h/.cpp` and `Filter.h/.cpp` (RES laws, one k per engine, saturators, BASS input path); Swift changes only for the SLOPE jump on the MODEL / VOICE menus and the analytic test models. Tests move from SVF-match bars to the research's per-model character bars.

**Tech Stack:** C++20 (GroovyDSP), Swift 6 / SwiftUI, Swift Testing.

**Spec:** `docs/plans/2026-10-19-filter-character-design.md` (read its Clarifications). Numeric targets: `docs/plans/2026-10-19-filter-character-research.md` section 3 (tables 3.1-3.5) with the measurement method of section 1; options and constants: section 4 (L2, B1 + B3, C2, D3, 4.4 way 1); recommendation: section 6.

## Global Constraints

- SVF unchanged: `FilterBankTests.bitIdentity` and the three pins in `driveZeroPinned` never move (all SVF). `ladderBitIdentity`, the CLIP and DIODE SCREAM pins are re-recorded (intended), and each re-pin is stated in its commit.
- RES laws, `t = RES / 16.5` clamped to 1, existing quadratic tops to RES 20: LADDER `k = 4 t^0.8`; CLIP `k = 2.667 t`; DIODE `k = 18.39 t^0.6`. One k per engine for every type and slope; HP / BP / NOTCH levels from output gains only.
- Ladder saturation (research L2): output-side (Huovilainen) stage saturation, `kHeadroom` about 1.75 at DRIVE 0, tied to DRIVE down to about 1.0 at DRIVE 1; fitted k-dependent pitch trim; make-up gain at RES 20. Rational tanh on the output pivots allowed for CPU.
- BASS on LADDER and DIODE: loop input `x (1 + b0 k) + (1 - b0) BASS k LP1(x)`, `LP1` a one-pole at about FREQ / 4, `b0` chosen so BASS 0 loses at most 8 dB at the oscillation point. CLIP keeps its full-band boost.
- SCREAM: CLIP forward-path asymmetric saturator (Korg35 style) and feedback knees about 1.25 / 1.9 (C2); DIODE input saturator (VCS3 style), stage headroom about 12 with a pitch trim, hotter loop saturator with make-up (D3).
- SLOPE jump: only from the MODEL and VOICE menu bindings (track and master views); LADDER and DIODE -> 24 (`filterSlope` 1), CLIP -> 12 (0), SVF unchanged; never on preset load, session restore, sound-preset paste, pattern paste or undo. SLOPE tooltip exactly "12 / 24 dB; LADDER and DIODE are natively 24, CLIP 12".
- Priority (spec Clarification 2): hard bars win — kick upper bounds (2.0 at RES 16, 2.5 at RES 20, BASS {0,1} x DRIVE {0,1}), finite / bounded / zero allocation / NaN fallback / chunk invariance / prime, switch curvature and handover bars, oscillation start RES 16-17.5, tuning on the undriven tail (LADDER 5 cents to 2 kHz, 15 above; SCREAM 10 / 25), CPU under the 25 % thread-CPU gate in two consecutive runs, SVF pins. A research section 3 window may be widened when it cannot be met with a hard bar: record the measured number and reason in the spec Results; stop only if a hard bar cannot be met.
- C++ rules (`CLAUDE.md`): `GDSP_NONBLOCKING` incl. out-of-line definitions; no allocation / locks; `-ffp-contract=off`; double state; 2x via `Halfband2x`.
- Agents measure; nobody claims to have listened. Commits `feat:` / `fix:` / `test:` / `docs:`, first line < 70 chars, ending with exactly `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`. No emojis.
- Release benchmark: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`, at least twice per task that changes DSP; record every run.

## Review Focus

1. A loud kick through a resonant LADDER (RES 12-16) at BASS 1 and DRIVE 1: the ring is damped by the hit and nothing exceeds the kick bars (the new saturation and make-up gains interact). Pinned by `ladderLoudKickRing` (Task 2).
2. A BASS LFO swept 0...1 on DIODE LP at RES 10-16: no step, level change bounded by the -8 dB floor. Pinned by `diodeBassSweep` (Task 3).
3. A FREQ LFO on the new ladder at RES 15: the level-dependent cutoff does not chatter or click when the sweep crosses the input's harmonics. Pinned by `ladderFreqSweepSmooth` (Task 2).
4. An old LADDER preset saved at SLOPE 12 reopens at 12 (no jump on load), and picking LADDER in the menu jumps to 24. Pinned by `slopeJumpOnlyFromMenu` (Task 5).
5. TYPE + SLOPE stepped together on LADDER and DIODE at RES 14: no tick (the former known issue). Pinned by the existing `ladderSlopeTypeStep` / `diodeSlopeTypeStep` with their `withKnownIssue` rows turned into plain `<= 3x` assertions (Task 1).

---

### Task 1: One native RES law per engine, SVF matching removed

**Files:**
- Modify: `Sources/GroovyDSP/Ladder.h/.cpp` (`ladderFeedback`), `Scream.h/.cpp` (`screamFeedback`), `Filter.cpp` (one k per engine; no k change on a tap-only change within an engine)
- Modify: `Tests/GroovyBoxTests/Support/FilterTestSupport.swift` (`ladderDb`, `screamDb`, `screamK` to the new laws), `LadderFilterTests.swift`, `ScreamFilterTests.swift`

**Interfaces:**
- Produces: `float ladderFeedback(float res)` and `float screamFeedback(int voice, float res)` (type and slope arguments removed); per-type output gains stay in `ladderGain` / `screamSelect`.

- [ ] **Step 1: Write the failing tests:** `ladderResLaw` and `screamResLaw`: small-signal prominence (peak at FREQ minus passband at FREQ / 10, BASS 0 so the boost does not enter) at RES 5 / 10 / 15 matches research 3.5's table within 1 dB per engine (LADDER +4.1 / +9.6 / +23, CLIP +3.0 / +7.6 / +18, DIODE +2.7 / +6.9 / +20); `kIsPerEngine`: `gdsp_debug_ladder_feedback` / `gdsp_debug_scream_feedback` return the same k for every type and slope; turn the `withKnownIssue` rows of `ladderSlopeTypeStep` and `diodeSlopeTypeStep` into plain `<= 3x` assertions. Delete `ladderPeakMatchesSVF`, `ladderTypesMatchSVFAtFreq`, `modelSwitchAtFreq`, `screamMatchesSVFAtFreq` and the RES 0.707 cross-model level-match points (they encode the dropped rule); keep NOTCH depth >= 30 dB.
- [ ] **Step 2: Run** `swift test --filter "LadderFilterTests|ScreamFilterTests"` -> the new tests fail.
- [ ] **Step 3: Implement** the laws (Global Constraints), one ramped k per engine (`kLadder`, `kClip`, `kDiode`) that a tap-only change does not move, debug probes updated, analytic test models updated. Oscillation start stays within RES 16-17.5.
- [ ] **Step 4: Run** the filter suites, full `swift test` (SVF pins unchanged), the release benchmark twice.
- [ ] **Step 5: Commit** (`feat: one native RES law per filter engine`; re-pins stated).

### Task 2: Creamy ladder (output-side saturation, DRIVE-tied headroom, pitch trim, make-up)

**Files:** Modify `Sources/GroovyDSP/Ladder.h/.cpp`, `Filter.cpp` (DRIVE into the ladder headroom); Test `LadderFilterTests.swift`

**Interfaces:** Consumes Task 1's `ladderFeedback(res)` and `kLadder`. Produces `LadderState::tick(x, g, k, bass, headroom)` (headroom from DRIVE).

- [ ] **Step 1: Write the failing tests** (research 3.1 bars, measured as section 1 does; LADDER 24, FREQ 1000, BASS 1): `ladderPassbandCompression` (100 Hz at 0 dBFS: -0.7...-2.0 dB; THD 3-8 %, H3-led, H2 below -60 dB); `ladderCutoffMovesWithLevel` (RES 5: response maximum at 0 dBFS 0.3-0.8 octave below small signal); `ladderRingDampedByBody` (prominence at 0 dBFS, RES 10, in -6...0 dB); `ladderRes15Peak` (small-signal peak at FREQ re input <= +22 dB); `ladderOscillationDampedByInput` (RES 20 oscillation RMS with a 0 dBFS sine at FREQ / 4 at least 6 dB below undriven); `ladderDriveDeepens` (THD at DRIVE 1 > DRIVE 0.5 > DRIVE 0 at 0 dBFS); `ladderLoudKickRing` (Review Focus 1: kick through RES 12 / 16, BASS 1, DRIVE 1: under the kick bars, ring RMS after the hit lower than at small signal); `ladderFreqSweepSmooth` (Review Focus 3: FREQ triangle 100...2000 Hz per block on a 0 dBFS 110 Hz saw, RES 15: curvature at most 3x the unswept render). Existing self-oscillation (undriven tail tuning, -12...-5 dBFS), start and kick tests must keep passing.
- [ ] **Step 2: Run** `swift test --filter LadderFilterTests` -> new tests fail.
- [ ] **Step 3: Implement** research L2 per Global Constraints; fit the pitch trim against the undriven self-oscillation; make-up gain only above the oscillation point.
- [ ] **Step 4: Run** the filter suites, full `swift test`, the release benchmark twice ("all ladders" must stay under 25 %; use the rational tanh for the output pivots if not).
- [ ] **Step 5: Commit** (`feat: creamy ladder: level-dependent saturation`; re-pin stated).

### Task 3: BASS shelf and BASS 0 floor

**Files:** Modify `Sources/GroovyDSP/Ladder.h/.cpp`, `Scream.cpp` (DIODE), `Filter.h/.cpp` (one-pole state per side, cleared with the engine, ramped); Test `LadderFilterTests.swift`, `ScreamFilterTests.swift`

**Interfaces:** Consumes Tasks 1-2. Produces the BASS input path of Global Constraints on LADDER and DIODE; CLIP unchanged.

- [ ] **Step 1: Write the failing tests:** `bassFloor` (LADDER, CLIP, DIODE; LP at their native slope; 100 Hz small signal: BASS 0 loss at most 8 dB at every RES on the 0.5 grid up to 16.5, monotonic in RES); `bassHoldShelf` (BASS 1, FREQ / 10 within 1 dB of RES 0.5 up to RES 16, LADDER and DIODE); `clipToDiodeAtBass0` (BASS 0, RES 10, 100 Hz: CLIP vs DIODE within 5 dB); `diodeBassSweep` (Review Focus 2: BASS triangle 0...1 per block on DIODE LP RES 10 and 16: curvature at most 3x steady, level change at most 8 dB); `screamBass0Levels` and `diodeHighResTrim` re-recorded to the new behaviour.
- [ ] **Step 2: Run** the scream and ladder suites -> new tests fail.
- [ ] **Step 3: Implement** per Global Constraints (`b0` per engine, documented).
- [ ] **Step 4: Run** the filter suites, full `swift test`, the release benchmark twice.
- [ ] **Step 5: Commit** (`feat: BASS as a low shelf with a -8 dB floor`).

### Task 4: Rougher SCREAM (CLIP forward saturator and knees; DIODE input, stages, loop)

**Files:** Modify `Sources/GroovyDSP/Scream.h/.cpp`; Test `ScreamFilterTests.swift`

**Interfaces:** Consumes Tasks 1-3.

- [ ] **Step 1: Write the failing tests** (research 3.2 / 3.3 / 3.4 bars): `clipPassbandGrit` (THD 3-8 %, H2 above -35 dB at 0 dBFS); `clipPeakHarmonics` (RES 10 peak at 0 dBFS: H2 and H3 above -30 dB re H1); `clipOscillationPushedByInput` (at least 10 dB); `diodePassbandGrit` (THD 2-6 %, H3-led); `diodeWeakUntilTop` (prominence +2...+5 / +6...+10 / +16...+24 dB at RES 5 / 10 / 15); `diodeRingOverridden` (prominence at 0 dBFS, RES 10, -12...-4 dB); `diodeSlopeVsLadder` (1.2 FREQ at least 2 dB, 4 FREQ at least 3 dB above LADDER 24); `diodePitchPulledByInput` (RES 20 pitch with a -6 dBFS sine at FREQ / 4: 5-40 cents flat); `modelsAreDistinct` (research 3.4: 55 Hz saw at 0 dBFS, RES 5: pairwise centroid at least 20 % apart and harmonic levels at least 3 dB apart for the 24 dB trio and the 12 dB trio). Keep `aliasFloor`-style checks for CLIP's new forward saturator (alias floor at most -45 dB on the 12 kHz test signal).
- [ ] **Step 2: Run** `swift test --filter ScreamFilterTests` -> new tests fail.
- [ ] **Step 3: Implement** C2 and D3 per Global Constraints; pitch trims for the new DIODE stages; make-up gains where the self-oscillation window needs them.
- [ ] **Step 4: Run** the filter suites, full `swift test`, the release benchmark twice (all cases).
- [ ] **Step 5: Commit** (`feat: rougher CLIP and DIODE voicings`; re-pins stated).

### Task 5: SLOPE jump, docs, final benchmark

**Files:** Modify `Sources/GroovyBox/Views/FX/TrackFXSections.swift` (MODEL and VOICE menu bindings; SLOPE tooltip), `docs/engines/FILTERS.md`, `docs/UI_GUIDELINES.md`, `TODO.md`, `docs/testing.md`, `docs/plans/2026-10-19-filter-character-design.md` (status, Results with every target's measured number and any widened window), `docs/plans/2026-10-18-ladder-filter-design.md` and `docs/plans/2026-10-19-scream-filter-design.md` (Results pointers); Test `FilterParamsTests.swift`

- [ ] **Step 1: Write the failing test** `slopeJumpOnlyFromMenu` (Review Focus 4): selecting LADDER through the MODEL menu binding sets `filterSlope` 1; selecting SCREAM with VOICE DIODE sets 1 and CLIP sets 0; SVF leaves it; a saved LADDER state at slope 0 survives `GroovyPreset` save / load and `applyAllTrackFX` at 0. Put the menu-selection logic in a testable function (e.g. `TrackFXUIState.selectingModel(_:)` / `selectingVoice(_:)` returning the new state) called by the bindings.
- [ ] **Step 2: Run** `swift test --filter FilterParamsTests` -> fails.
- [ ] **Step 3: Implement** the jump and the tooltip per Global Constraints; update the docs listed above (FILTERS.md LADDER and SCREAM sections rewritten for the laws, saturation, BASS, defaults; the SVF-match rules and tests removed; the k-ramp known issue closed; listening checks: the ladder's cream and RES 15, CLIP vs DIODE at BASS 0, roughness, SLOPE jump, the 8-slot row).
- [ ] **Step 4: Run** full `swift test`, the Xcode build (`xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug -destination 'platform=macOS' build -quiet`, report exit status), the release benchmark twice (record every case of every run).
- [ ] **Step 5: Commit** (`feat: SLOPE follows the filter model` and `docs: filter character results`).
