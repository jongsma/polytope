# Ladder Fatness and DIODE Top Stage Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the ladder its weight back (shelf at FREQ / 2, +1.6 dB output, raised RES table, hotter stages) and add a pumping compressor plus asymmetric distortion to SCREAM DIODE, faded in over RES 17-20.

**Architecture:** C++ only in `Sources/GroovyDSP` (Ladder.h/.cpp, Scream.h/.cpp, Filter.h/.cpp); tests in `LadderFilterTests.swift` and `ScreamFilterTests.swift`; analytic test models in `Support/FilterTestSupport.swift`.

**Tech Stack:** C++20, Swift Testing.

**Spec:** `docs/plans/2026-10-21-ladder-fatness-diode-top-design.md`; research `docs/plans/2026-10-21-ladder-fatness-diode-top-research.md` (measurement method section 1, options A.3, stage B.1-B.3).

## Global Constraints

- Ladder: BASS shelf corner FREQ / 2; fixed output gain 1.2 on every ladder tap, outside the loop; prominence table -3 / 7 / 12 / 23 dB at RES 0.5 / 5 / 10 / 15 (top 16.5-20 unchanged; k is the analytic inverse, one k per engine); stage headroom 1.2 at DRIVE 0 to 1.0 at DRIVE 1.
- DIODE stage: on the DIODE taps' sum at 2x after the diode ladder, before the existing output stages; feedforward peak compressor sidechained from the drive stage output (pre-BASS): threshold -12 dBFS, 10:1, 6 dB soft knee, attack 1 ms, release 180 ms, make-up +3 dB, gain computed per output frame in float; then an asymmetric rational soft clip (knees 0.6 / 0.9) and a 25 Hz DC blocker; blend `t = clamp((RES - 17) / 3, 0, 1)` ramped per sample, exactly 0 below RES 17; state per side in `FilterChannel`, cleared with DIODE, in `finite()`, seeded or cleared on handovers like other DIODE state. Release and make-up are named constants (listening ranges 150-250 ms, 0...+5 dB).
- Hard bars: kick upper bounds (2.0 at RES 16, 2.5 at RES 20, BASS {0,1} x DRIVE {0,1}), tuning on the undriven tail, oscillation start RES 16-17.5, switch / handover bars, finite / zero allocation / NaN / chunk / prime, the audio-thread malloc-counter tests, CPU under 25 % in two consecutive bench runs, SVF and CLIP pins unchanged. `ladderBitIdentity` and the DIODE pin re-recorded (state it in the commit).
- Windows the hotter ladder misses (prominence at 0 dBFS, cutoff move) are widened to the measured value with the reason "user chose the hotter ladder (F2)".
- C++ rules (CLAUDE.md): `GDSP_NONBLOCKING`, no allocation / locks, `-ffp-contract=off`. Nobody claims to have listened. Commits `feat:` / `fix:` / `test:` / `docs:`, < 70 chars, ending with exactly `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`. No emojis.

## Review Focus

1. A RES LFO sweeping DIODE across 16-20 on a loop: no click when the stage fades in or out, no pumping artefact at RES 17. Pinned by `diodeTopFadeSmooth` (Task 2).
2. DIODE at RES 20 with BASS 0 and DRIVE 1 on a loud snare: bounded, scream recovers. Pinned by `diodeTopLoudSnare` (Task 2).
3. Switching MODEL or VOICE into DIODE at RES 20 mid-loop: no level spike from a cold compressor envelope. Pinned by `diodeTopHandover` (Task 2).
4. The ladder at DRIVE 1 on hats: aliasing recorded and capped. Pinned by `ladderAliasDrive1` (Task 1).
5. Old LADDER presets at RES 2 still sound weightier than before, not quieter: pinned by the new weight bars (Task 1).

---

### Task 1: Ladder weight (F1 + F3 + F2)

**Files:** Modify `Sources/GroovyDSP/Ladder.h/.cpp`, `Filter.h/.cpp` (shelf corner), `Tests/GroovyBoxTests/Support/FilterTestSupport.swift` (analytic model: gain, table), `LadderFilterTests.swift`.

- [ ] **Step 1: Write the failing tests:** `ladderWeightVsSVF` (LP FREQ 150, RES 2 and 8, DRIVE 0, calibrated kick and KarplusStrong C2 bass: LADDER 24 30-200 Hz energy within -1...+2 dB of SVF 24); `ladderKickAttack` (first 50 ms of the kick at least the shipped value + 1.5 dB; record the shipped value from the current code before changing it); `ladderBassHarmonics` (bass harmonic density at least +4 dB over the shipped ladder, same method as research A.1.2); `ladderAliasDrive1` (12 kHz, -12 dBFS, DRIVE 1: record and cap at measured + 1 dB); update `ladderResLaw` targets to the new table; re-anchor the BASS 0 floor to the new RES 0.5 point.
- [ ] **Step 2: Run** `swift test --filter LadderFilterTests` -> new tests fail.
- [ ] **Step 3: Implement** per Global Constraints; widen the two missed windows with the measured value and reason.
- [ ] **Step 4: Run** the ladder / scream / filter-bank / audio-thread suites, the full `swift test`, the release benchmark twice.
- [ ] **Step 5: Commit** (`feat: ladder weight: shelf, gain, RES table, hotter stages`; re-pin stated).

### Task 2: DIODE top-of-RES compressor and distortion

**Files:** Modify `Sources/GroovyDSP/Scream.h/.cpp`, `Filter.h/.cpp` (state, blend, seeding), `ScreamFilterTests.swift`.

- [ ] **Step 1: Write the failing tests** (130 BPM kick-and-hat loop through DIODE LP, research B.2 method): `diodeTopPumping` (gain reduction 1.7 / 5 / 10 dB within 2 dB at RES 17.5 / 18.5 / 20; scream back within 1 dB of its pre-kick level before the next kick); `diodeTopHarmonics` (scream alone at RES 20: H2 and H3 above -30 dB); `diodeTopOffBelow17` (blend exactly 0: output at RES 16.9 equals the stage-bypassed render); `diodeTopFadeSmooth` (Review Focus 1, curvature at most 3x); `diodeTopLoudSnare` (Review Focus 2: finite, under the 2.5 bar, recovers); `diodeTopHandover` (Review Focus 3: handover bars); kick bounds at RES 20 re-run; DIODE DRIVE 1 alias under -35 dB.
- [ ] **Step 2: Run** `swift test --filter ScreamFilterTests` -> new tests fail.
- [ ] **Step 3: Implement** per Global Constraints.
- [ ] **Step 4: Run** the suites, the full `swift test`, the release benchmark twice, the Xcode build (exit status).
- [ ] **Step 5: Commit** (`feat: DIODE top-of-RES pumping compressor and drive`; re-pin stated).

### Task 3: Docs

**Files:** `docs/engines/FILTERS.md` (ladder: shelf, gain, table, headroom; DIODE top stage), the spec (status, Results with every measured number, widened windows, deviations), `TODO.md` (listening checks; the F2 setting can be taken back), `docs/testing.md`.

- [ ] **Step 1: Update** the docs; numbers from test runs and the benchmark; nobody claims to have listened.
- [ ] **Step 2: Commit** after a green full `swift test` (`docs: ladder weight and DIODE top results`).
