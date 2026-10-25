# SCREAM Filter (Stage 3) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the SCREAM filter model (index 2) with two voicings, CLIP (Korg35-style Sallen-Key with clipping diodes in the feedback) and DIODE (Synthi-style diode ladder), on every track and the master, with old sessions bit-identical.

**Architecture:** Two new C++ engines (`Sources/GroovyDSP/Scream.h/.cpp`) join the SVF 12, SVF 24 and LADDER engines in `FilterChannel`'s tap table and nested fade stack, behind the shipped DRIVE stage at 2x. `GDSPFilterParams` gains `voice`. Swift carries `filterVoice` through state, persistence, bypass and the FILTER UI (VOICE menu last in the row).

**Tech Stack:** C++20 (GroovyDSP), Swift 6 / SwiftUI, Swift Testing.

**Spec:** `docs/plans/2026-10-19-scream-filter-design.md` (read "Sound" numeric targets and "Clarifications": priority order, CPU first). Precedent: `docs/plans/2026-10-18-ladder-filter-design.md` and `docs/engines/FILTERS.md` (ladder section: BASS boost, per-type k curves, fades, oscillation trims).

## Global Constraints

- Old sessions bit-identical: `FilterBankTests.bitIdentity`, the three `driveZeroPinned` pins and `LadderFilterTests.ladderBitIdentity` never move; all existing filter tests pass unchanged.
- C API: `GDSP_FILTER_MODEL_SCREAM = 2`; `GDSPFilterParams` appends `int32_t voice;` after `bass`; `GDSP_FILTER_VOICE_CLIP = 0`, `GDSP_FILTER_VOICE_DIODE = 1`; `gdsp_abi_version()` 6 -> 7. Hostile: unknown model -> SVF, unknown voice -> CLIP.
- C++ rules (`CLAUDE.md`): `GDSP_NONBLOCKING` on every audio-thread function incl. out-of-line definitions; no allocation / locks / exceptions on the audio thread; `-ffp-contract=off`; double state; 2x via `Halfband2x` (1x not allowed); all engine state in `FilterChannel` (no allocation on any switch); `tapRange` / `tapEngine` / `filterTap` stay the single source of the tap layout.
- Hard targets (both voicings, BASS 1 unless named): small-signal gain at FREQ per type within 3 dB of the SVF at the same slope and type at RES 0.707 / 2 / 5 / 10; passband match at RES 0.707 within 1 dB (LP at FREQ / 10, HP at FREQ x 4, BP at peak, NOTCH at FREQ / 10 and FREQ x 4, NOTCH depth at FREQ >= 30 dB); self-oscillation starts between RES 15 and 20, at RES 20 level -12...-3 dBFS, stable within 1 dB, in tune within 10 cents up to 2 kHz and 25 cents above; `syntheticKick()` through LP 100 Hz finite with peak <= 2.5 at RES 20 and <= 2.0 at RES 16, BASS {0, 1} x DRIVE {0, 1}; BASS 1 LP passband at FREQ / 10 within 1.5 dB of RES 0.5 below the oscillation start, BASS 0 monotonic drop.
- Roughness minimum (LP only: CLIP at 12 dB, DIODE at 24 dB): self-oscillating at RES 20, 440 Hz, H3 at least 15 dB above LADDER LP 24's; CLIP H2 at least -40 dB re fundamental; at RES 10 on a -12 dBFS sine at FREQ, THD at least 2x LADDER LP 24's. If roughness cannot reach these without breaking a hard target, keep the hard target and report numbers.
- Switching: MODEL / SLOPE / TYPE / VOICE through the shipped nested fade; CLIP and DIODE are separate engines (engine fade, 512 today); no spike above the larger steady peak + 1 dB on a handover while self-oscillating.
- CPU: release benchmark cases "Waveguide all filters", "all ladders", "ladders switching", "all screams" (every filter SCREAM DIODE 24, DRIVE 0.5, FREQ LFOs) and "screams switching" (MODEL LADDER <-> SCREAM and VOICE CLIP <-> DIODE every few blocks) all under the 25 % thread-CPU gate. `kEngineFade` 512 -> 192 is pre-approved if a switching case misses; cutting nonlinearity or oversampling needs the user's approval: report BLOCKED with numbers.
- Swift: `FXState.filterVoice: Int = 0`; `TrackFXUIState.filterVoice: Double = 0` (Codable key `filterVoice`, clamped 0...1 whole, in `fxGroupDoubles`, kept by `bypassedFXState()`); `filterModel` clamp 0...2; both `SequencerEngine` copies; no new `ModTarget`.
- UI: MODEL options "SVF", "LADDER", "SCREAM"; VOICE options "CLIP", "DIODE"; row order FREQ, RES, DRIVE, MODEL, SLOPE, TYPE, [BASS on LADDER or SCREAM], [VOICE on SCREAM]; VOICE tooltip exactly "SCREAM voicing: CLIP clips the resonance like a Sallen-Key with diodes, DIODE is a diode ladder". Not an LFO target, `.notMappable()`.
- Commits: `feat:` / `fix:` / `test:` / `docs:`, first line < 70 chars, ending with exactly `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`. No emojis. New `.cpp` files: `xcodegen generate` and commit the project.

## Review Focus

1. A screaming DIODE at RES 20 with DRIVE 1 on a loud snare: the output stays bounded and the scream does not lock up or go silent after the hit (no stuck nonlinear state). Pinned by `screamRecoversAfterHit` (Task 1).
2. FREQ swept by an LFO to 20 Hz on CLIP at RES 18: no blow-up, no DC build-up from the asymmetric diodes. Pinned by `clipLowCutoffSweep` (Task 1).
3. Switching VOICE while self-oscillating, then back mid-fade: no spike, no dropout below -6 dB of the smaller steady level. Pinned by `voiceSwitchWhileOscillating` (Task 2).
4. An old LADDER preset (no `filterVoice` key) opened, MODEL set to SCREAM DIODE, saved, reopened: voice round-trips and the master keeps its own. Pinned by `screamStateRoundTrip` (Task 3).
5. Master on SCREAM with BYPASS on and off: model and voice kept. Pinned by `masterScreamBypass` (Task 3).

---

### Task 1: CPU spike, C API, CLIP and DIODE engines (native slopes)

**Files:**
- Create: `Sources/GroovyDSP/Scream.h`, `Sources/GroovyDSP/Scream.cpp`; `Tests/GroovyBoxTests/ScreamFilterTests.swift`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `GroovyDSP.cpp` (ABI 7), `Filter.h` (engines, taps, `tapRange`), `Filter.cpp` (sanitize, run the new engines, fade stack sized for them), `Sources/GroovyBox/Sequencer/FXState.swift` (`filterVoice`, passed by `filterParams`), `Tests/GroovyBoxTests/Support/FilterTestSupport.swift` (`params(...voice: Int32 = 0)`, `hostileParams` covers voice, analytic helpers for the two linear models), `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` ("all screams", "screams switching"), the two ABI tests (6 -> 7), every `GDSPFilterParams(` call site
- Run: `xcodegen generate`

**Interfaces:**
- Produces (C++, `gdsp`, `Scream.h`): `struct ClipState` and `struct DiodeState` (per side, double state, `reset()`, `finite()`), each with `tick(double x, double g, double k, double bass)` returning a struct of the outputs the type mixes need; `float screamFeedback(int voice, int slope, int type, float res)`; `float screamSelect(int voice, int slope, int type, const <out> &o, double k)` (pole / node mixing plus per-type gains and oscillation trims, as `ladderSelect`).
- Produces: engine ids `kEngineClip`, `kEngineDiode` and their taps appended after the ladder's in `Filter.h` (`kFilterEngines` 5); `FilterChannel` holds `ClipState clip[2]`, `DiodeState diode[2]`; `FXState.filterVoice: Int`; `FilterTest.params(...voice:)`.

- [ ] **Step 1: CPU spike.** Implement the two engines' inner loops (native slope only: CLIP 12, DIODE 24, LP, untuned constants), wire them into the bank and the two new bench cases, and run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`. Record every case. If "all screams" misses the gate, or a switching case misses even with `kEngineFade` 192, report BLOCKED with numbers before writing more. Do not commit the spike separately.

- [ ] **Step 2: Write the failing tests** in `ScreamFilterTests.swift` (both voicings via `arguments` where shape allows; `kickBarRes20 = 2.5`, `kickBarRes16 = 2.0`):
  - `screamSmallSignal`: native slopes, LP / HP / BP / NOTCH at RES 0.707 and 5, amp 0.001, BASS 0, DRIVE 0: within 0.1 dB of each voicing's linear model at 88200 Hz at 100 / 1000 / 2000 / 8000 Hz where above -40 dB.
  - `screamMatchesSVFAtFreq`: native slopes, every type, RES 0.707 / 2 / 5 / 10, BASS 1: gain at FREQ within 3 dB of the SVF at the same slope and type.
  - `screamLevelMatchesSVF`: the passband points and NOTCH depth of the Global Constraints, RES 0.707, BASS 1.
  - `screamSelfOscillation` (110, 440, 1760, 7040 Hz; BASS 0 and 1): window, stability, tuning (10 / 25 cents).
  - `screamOscillationStart`: smallest sustaining RES on a 0.5 grid between 15 and 20 (record it).
  - `screamRoughness`: the roughness minimums of the Global Constraints vs LADDER LP 24 (record H2, H3, THD for both voicings).
  - `screamKickBounds`: RES 16 and 20 bars, BASS {0, 1} x DRIVE {0, 1}.
  - `screamBassHold`: BASS 1 hold and BASS 0 monotonic drop (LP).
  - `screamRecoversAfterHit` (Review Focus 1): DIODE RES 20 DRIVE 1, a full-scale noise burst (seededNoise, 50 ms) into self-oscillation: finite, peak <= 2.5, and the last 0.5 s of a 3 s render is back in the self-oscillation window and stable.
  - `clipLowCutoffSweep` (Review Focus 2): CLIP RES 18, FREQ triangle 20...200 Hz per block over a 220 Hz sine, 4 s: finite, |mean of last 0.5 s| < 0.01, peak <= 2.5.
  - `screamPrimeAndChunks`, `screamZeroAllocationAndHostile` (voice -1...2 in the schedule), `screamNaNInput`: as the ladder's.
  - `screamBitIdentity` (one pin per voicing, recorded on the first green run).

- [ ] **Step 3: Run them to verify they fail.** `swift test --filter ScreamFilterTests` -> compile failure or failing targets.

- [ ] **Step 4: Implement** per the Interfaces and the spec's Sound section: CLIP as a Korg35-style 2-pole Sallen-Key (two TPT one-poles with feedback through a one-pole HP, Za20 5.8 / Pi-AN5) with an asymmetric diode clipper in the feedback amplifier; DIODE as a 4-stage diode ladder with inter-stage coupling (Za20 5.10 / Pi-AN6) with per-stage saturation; both solved zero-delay with the fixed-pivot method (corrector pass allowed). BASS method, RES maps and per-type gains as the ladder's precedent. Tune constants against the tests; one-line reason per constant.

- [ ] **Step 5: Run** `swift test --filter "ScreamFilterTests|LadderFilterTests|FilterBankTests"`, then the full `swift test`, then the release benchmark (all five cases). Every existing pin unchanged.

- [ ] **Step 6: Commit** (`feat: SCREAM filter model, CLIP and DIODE voicings`, with the regenerated Xcode project).

---

### Task 2: Non-native slopes and switching

**Files:**
- Modify: `Sources/GroovyDSP/Scream.h/.cpp`, `Filter.h/.cpp` (taps for CLIP 24 and DIODE 12)
- Test: `Tests/GroovyBoxTests/ScreamFilterTests.swift`

**Interfaces:**
- Consumes: Task 1's engines, taps, `screamFeedback`, `screamSelect`, `FilterTest.params(...voice:)`.
- Produces: CLIP 24 and DIODE 12 taps; the fade stack handles all five engines.

- [ ] **Step 1: Write the failing tests:**
  - Extend `screamSmallSignal`, `screamMatchesSVFAtFreq`, `screamLevelMatchesSVF`, `screamSelfOscillation` and `screamKickBounds` to the non-native slopes (CLIP 24, DIODE 12).
  - `screamSwitchSmooth`: MODEL LADDER <-> SCREAM, VOICE CLIP <-> DIODE, SLOPE and TYPE cycled (each in its own schedule and one combined), 300 Hz sine, RES 6 and 14: curvature at most 3x steady (as `modelSlopeSwitchSmooth`).
  - `screamMidFadeRetarget`: a switch 96 samples into an active fade, step metric at most 1.5x steady (as `midFadeRetarget`).
  - `voiceSwitchWhileOscillating` (Review Focus 3): RES 20 at 440 Hz, CLIP -> DIODE -> CLIP with the second change mid-fade: peak at most the larger steady peak + 1 dB, no dip below the smaller steady level - 6 dB.
  - `screamModelSwitchWhileOscillating`: every ordered pair among SVF / LADDER / SCREAM CLIP / SCREAM DIODE at RES 20: the ladder's spike and dropout bars.

- [ ] **Step 2: Run to verify they fail.** `swift test --filter ScreamFilterTests`.

- [ ] **Step 3: Implement** CLIP 24 (resonance and clipping on the SK stage, plus a clean 2-pole, as the SVF 24 precedent) and DIODE 12 (a 2-pole tap or mix with an oscillation trim if needed, as LADDER LP 12); seeding / clearing rules for engines entering a fade, documented in code. Use the 192 fade fallback only if a switching bench case misses.

- [ ] **Step 4: Run** the three filter suites, the full `swift test`, and the release benchmark (all five cases).

- [ ] **Step 5: Commit** (`feat: SCREAM 12 and 24 dB on both voicings, click-free switches`).

---

### Task 3: Swift state, persistence, bypass and the FILTER UI

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/TrackFXUIState.swift`, `SequencerEngine.swift`, `Sources/GroovyBox/Views/FX/TrackFXSections.swift`
- Test: `Tests/GroovyBoxTests/FilterParamsTests.swift`, `MasterFXStateTests.swift`

**Interfaces:**
- Consumes: `FXState.filterVoice` (Task 1).
- Produces: `TrackFXUIState.filterVoice: Double`.

- [ ] **Step 1: Write the failing tests:**
  - `screamPresetDefaults`: a state JSON without `filterVoice` decodes to voice 0; `filterParams` of it has voice 0; a JSON with `filterModel` 2 decodes to 2 (was clamped to 1); `filterVoice` 5 clamps to 1.
  - `screamStateRoundTrip` (Review Focus 4): start from a decoded LADDER state without the key, set model 2 and voice 1 on a track and model 2 voice 0 on the master, `GroovyPreset` save and load: values match per track and master.
  - `masterScreamBypass` (Review Focus 5): master on SCREAM DIODE; bypass on: `testMasterFXState` keeps `filterModel == 2` and `filterVoice == 1` with the filter off; bypass off: same with the filter on.

- [ ] **Step 2: Run to verify they fail.** `swift test --filter "FilterParamsTests|MasterFXStateTests"`.

- [ ] **Step 3: Implement** per the Global Constraints (fields, clamps, copies, `bypassedFXState`, UI row order and copy verbatim; BASS shown while `filterModel` is 1 or 2; VOICE `LabeledMenu` at `KnobView.slotWidth` shown while `filterModel == 2`, last in the row).

- [ ] **Step 4: Run** the filter, the full `swift test`, and `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug -destination 'platform=macOS' build -quiet` (report the exit status).

- [ ] **Step 5: Commit** (`feat: SCREAM model and VOICE controls, persisted`).

---

### Task 4: Final benchmark and docs

**Files:**
- Modify: `docs/engines/FILTERS.md` (SCREAM section: both voicings, structure, nonlinearity placement and reasons, RES maps, BASS, slopes, roughness numbers vs LADDER, switching rules, tests, CPU table for all five cases), `docs/UI_GUIDELINES.md` (FILTER line), `docs/plans/2026-10-19-scream-filter-design.md` (status, Results with every target's measured number, deviations, listening checks pending), `docs/plans/2026-10-17-track-filter-design.md` (Results pointer), `TODO.md`, `docs/testing.md`, `README.md` if it lists filter models

- [ ] **Step 1: Run the release benchmark twice** (all five cases); record mean, p99 and max (wall and thread).
- [ ] **Step 2: Update the docs** above; numbers from test runs and the benchmark only; every builder choice with its reason.
- [ ] **Step 3: Commit** after a green full `swift test` (`docs: SCREAM filter results and reference`).
