# FREQ-aware DIODE Seed Limit Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the DIODE seed limit fall with FREQ above 150 Hz (the 440-1760 Hz loop dips and free-ring bursts the RES-only taper brought back), leave every reading at and below 150 Hz bit-identical, and stop rotating seeds into DIODE at and below the oscillation point, without changing any steady render.

**Architecture:** C++ only, inside `FilterChannel::seedTap` (`Sources/GroovyDSP/Filter.h`): the DIODE `lim` expression (Task 2) and the tap-phase angle `th` (Task 3). Nothing per sample or per block, no new state, no new probe. Tests in `Tests/GroovyBoxTests/ScreamFilterTests.swift` on the shared `FilterHandoverSweepTests.measure` (as `diodeSeedBandDips`), plus two small changes to the disabled `sweep`. The FREQ-spanning bars go in red first (Task 1), the law turns them green (Task 2), the rotation rule is its own commit with its own bar (Task 3), docs and the bench last (Task 4).

**Tech Stack:** C++20 (`-std=c++20 -fno-exceptions -fno-rtti -ffp-contract=off`, `GDSP_NONBLOCKING` = `[[clang::nonblocking]]`), Swift Testing, `FilterHandoverSweepTests.measure` / `params` / `render` / `Engine`, `ScreamFilterTests.loop`, `fingerprint(_:)` (`DSPProbeHelpers.swift`).

**Spec:** `docs/plans/2026-10-31-diode-seed-limit-design.md` (approved 2026-10-31; What changes 1-4, Pins, Acceptance targets, the seven decisions and "Notes from writing the plan"); research `docs/plans/2026-10-31-diode-seed-limit-research.md` (grid 2.1, rate 3.2, candidates 4, residuals 5). The research's per-cell figures quoted below come from its sweep CSVs in the session scratch (`.../scratchpad/sw/`: `rows-main.csv` = shipped `a198c40`, `rows-branch.csv` = 336b202, `lims-c150.csv` = the law, `lims-c150nr2.csv` = the law with Task 3); they are reference, not repo files.

## Global Constraints

- **Pins never move:** `bitIdentity`, `driveZeroPinned` (FilterBankTests), `ladderBitIdentity` (LadderFilterTests), `screamBitIdentity` with `clipPin` / `diodePin` (ScreamFilterTests), and `handoverSeedPathPins` (`seedPathPinRes20` / `seedPathPinLowRes`). `handoverSeedPathPins` does **not** legitimately change in any task: its RES 20 pairs sit where the free ring binds at every FREQ (`diodeFreeRing(20)` 0.582 against a taper of 0), its RES 5 / 10 pairs have seed amount 0 (pair 0, `th` 0), and Task 3 only reaches RES 10-16.5. A moved pin is a bug, never a re-record. Every task runs `swift test --filter "FilterBankTests|LadderFilterTests|ScreamFilterTests|FilterIntegrationTests"` and the pins must be green.
- **Seed-time only:** all new arithmetic runs inside `seedTap`, once per side per MODEL change into DIODE. Nothing new in `tapsOne`, the frame loop of `gdsp_filter_process`, `mixWeights` or `advanceFades`.
- **C++ rules (CLAUDE.md):** `seedTap` stays `GDSP_NONBLOCKING`; no allocation, locks or ObjC bridging; `-ffp-contract=off` (write the expression as below, no hand-fused forms); `std::exp`, `std::fmin`, `std::fmax` only; no `pow`. Nothing in Swift but tests.
- **Spec constants:** the taper `taper(RES) = !(RES > 16.5) ? 0.1 : max(0, 0.1 - 0.032 (RES - 16.5))`; FREQ `hz = exp(double(logHz))` (the ramped value the tick's g uses, `Filter.cpp` `x.g = std::tan(piOverOs * std::exp(double(c.logHz)))`); corner 150 Hz, power 1; floor 0.01; `lim = max(diodeFreeRing(RES), taper(RES) * min(1, 150 / hz), 0.01)` for `te == kEngineDiode`, CLIP unchanged (`cap`). Task 3: `th = 0` when `te == kEngineDiode && !(res > 16.5)`.
- **Bars of the new tests:** dip = `measure`'s `dipQuietDb` at or above shipped main's per-case figure minus 3 dB; peak = `20 log10(yPeak / max(aPeak, bPeak, 0.1))` at most `max(1, main's own floored peak)`; a case is in a list only if `min(srcPreDb, dstEndDb) >= -40` dBFS (decision 4), asserted per case, never filtered silently. Cells the law leaves outside a bar are excluded by name in the test, not by loosening it.
- **CPU gate:** 25 % max on the release bench; means within 0.5 point of the handover design's Task 5 runs.
- **Compatibility:** no param keys, no `GDSPFilterParams` change, no preset or session change.
- **Commits:** `test:` / `fix:` / `docs:`, first line under 70 characters, no emojis, ending with exactly `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01HiGG4KQyfgyzwJPQfmYSW3`. Branch `fix/filter-handovers`. Do not push. Nobody claims to have listened.

## Review Focus

1. A seed into DIODE at FREQ <= 150 Hz must be bit-identical to 336b202 (`min(1, 150 / hz)` is exactly 1 there, `ceil * 1.0` exact, and the 0.01 floor never binds under the taper). Pinned in Task 1 (`diodeSeedLowFreqPin`, recorded before the change) and held in Tasks 2-3.
2. At the top of the FREQ range (`kMaxHzFraction * sr`, about 19-20 kHz) `150 / hz` is under 0.008 and the 0.01 floor binds: the loop handover must stay finite and bounded. Pinned in Task 2 (`diodeSeedTopFreqFinite`).
3. Seeds into CLIP must not move (the new term is inside the DIODE branch only). Held by `clip24SeedCap` and the four CLIP pairs of `handoverSeedPathPins` at RES 20 in every task.
4. Both sides of the RES 16.5 rotation boundary: unrotated at RES 12 / 15 / 16.5 into DIODE, rotated from 16.6. Pinned by `diodeSeedUnrotatedBelowOsc` (Task 3) below, `diodeSeedFreqBand` at RES 16.6 / 16.8 and `diodeSeedBandDips` above; Task 3 must not move either of the latter.
5. A switch at RES 10 and below: amount 0, so neither the limit nor the rotation rule can change it. Held by `handoverSeedPathPins` (`seedPathPinLowRes`).

---

### Task 1: The FREQ-spanning bars (red) and the sweep

**Files:**
- Modify: `Tests/GroovyBoxTests/ScreamFilterTests.swift` (after `diodeSeedBandDips`, before `clip24SeedCap`)
- Modify: `Tests/GroovyBoxTests/FilterHandoverSweepTests.swift` (`sweep`: the default FREQ list and the summary line)

**Interfaces:**
- Consumes: `FilterHandoverSweepTests.measure(_:cond:type:slope:freq:res:steady:from:to:) -> (Row, String)` (`Row.dipQuietDb`, `dipQuietLenMs`, `yPeak`, `aPeak`, `bPeak`, `srcPreDb`, `dstEndDb`), `FilterHandoverSweepTests.params` / `render` / `Engine`, `ScreamFilterTests.loop(hat:beats:tail:)`, `fingerprint(_:)`.
- Produces: `diodeFreqBandMainDips`, `diodeFreqBandMainPeaks`, `diodeFreqBandExcluded`, `diodeSeedFreqBand`, `diodeSeedFreeRingBand`, `diodeSeedLowFreqPin` / `diodeLowFreqPin`, and a static helper `ScreamFilterTests.flooredPeakDb(_ r: FilterHandoverSweepTests.Row) -> Float` (`20 log10(max(yPeak, 1e-12) / max(aPeak, bPeak, 0.1))`). Task 2 turns the two band tests green; Task 3 adds a third test of the same shape.

- [ ] **Step 1: The main tables.** Shipped `main` (a198c40), the research sweep (`rows-main.csv`), loop, into DIODE HP, per FREQ and RES as [slope 12: SVF, CLIP, LADDER; slope 24: SVF, CLIP, LADDER] (the `diodeBandMainDips` order and comment style):

```swift
static let diodeFreqBandMainDips: [Float: [Float: [Float]]] = [
    440: [16.5: [-0.74, -0.30, -1.41, -1.01, -0.21, -1.62], 16.6: [-0.36, -0.55, -1.66, -2.18, -0.21, -2.31],
          16.8: [-5.60, -5.60, -0.37, -15.31, -0.13, -0.18], 17.0: [-0.35, -0.31, 3.62, -0.57, 0.21, 0.59],
          17.3: [-1.03, 0.01, 4.84, -0.01, 2.32, 0.91]],
    880: [16.5: [-0.35, 0.00, -0.19, -0.36, -0.02, -0.10], 16.6: [-0.83, -0.25, -0.37, -1.77, 0.00, -0.50],
          16.8: [-6.82, 1.91, 1.26, -5.83, -1.03, 0.00], 17.0: [-2.37, 2.93, 3.44, -5.22, 2.70, 0.42],
          17.3: [2.12, 4.83, 4.85, 0.69, 3.34, 0.88]],
]
static let diodeFreqBandMainPeaks: [Float: [Float: [Float]]] = [   // floored peak, dB
    440: [16.5: [1.19, 0.10, -0.16, 0.67, 1.37, -0.41], 16.6: [1.14, 0.07, 0.35, 0.75, 1.56, -0.46],
          16.8: [0.84, -0.11, 0.22, 0.22, 0.83, -0.49], 17.0: [0.08, 0.16, 0.22, 0.09, -0.15, 0.12],
          17.3: [-0.03, -0.04, -0.05, 0.01, -0.31, -0.10]],
    880: [16.5: [0.02, 0.08, -0.61, 0.02, 0.00, -0.19], 16.6: [0.02, 0.01, 0.01, 0.01, 0.01, -0.05],
          16.8: [-0.30, -0.05, 0.37, -1.23, -0.90, 0.10], 17.0: [0.22, 0.36, 0.19, 0.08, -0.69, 0.07],
          17.3: [-0.52, -0.59, 0.19, -0.27, 0.07, -0.57]],
]
/// The law's residual cells (research 5; the branch's today), excluded by name: "freq/res/slope/from/bar".
static let diodeFreqBandExcluded: Set<String> = ["440/17.0/24/SVF/dip", "440/17.3/24/SVF/dip", "880/16.8/24/SVF/dip",
                                                 "440/16.5/24/SVF/peak", "440/16.6/24/SVF/peak"]
```

The key is built as `"\(Int(freq))/\(res)/\(slope == 1 ? 24 : 12)/\(from.name)/dip"` (Swift prints 17 as `17.0`). The comment above the set gives each cell's figures: law -8.0 / -3.9 against main -0.6 / -0.0 (440 Hz RES 17 / 17.3), -10.0 against -5.8 (880 Hz RES 16.8), peak +1.4 / +1.5 against main +0.7 (440 Hz RES 16.5 / 16.6).

- [ ] **Step 2: Write the failing tests.**

```swift
@Test("a handover into DIODE HP 12 / 24 near the oscillation point at 440 / 880 Hz (loop) dips at most 3 dB deeper than shipped main and peaks within +1 dB",
      arguments: [Float(440), 880], [Float(16.5), 16.6, 16.8, 17.0, 17.3])
func diodeSeedFreqBand(freq: Float, res: Float)
```

Body in `diodeSeedBandDips`' shape (the loop offset 100 ms, steady renders of the four engines per slope, `measure(x, cond: "loop", type: Self.hp, ...)` from SVF / CLIP / LADDER to `.diode`), and per case: `#expect(min(r.srcPreDb, r.dstEndDb) >= -40)` (the floor; the quietest case reads -25.6 dBFS); unless excluded, `#expect(r.dipQuietDb >= mainDip - 3)` and `#expect(Self.flooredPeakDb(r) <= max(1, mainPeak))`; messages name FREQ, RES, source, slope, the reading, `dipQuietLenMs` and the bar.

```swift
@Test("a free-ring handover LADDER -> DIODE HP 12 / 24 near the oscillation point (440-1760 Hz) starts at the DIODE's level: floored peak within +1 dB",
      arguments: [(Float(440), Float(16.8)), (440, 17.0), (440, 17.3), (880, 16.6), (880, 16.8), (880, 17.0), (880, 17.3),
                  (1760, 16.6), (1760, 16.8), (1760, 17.0), (1760, 17.3)])
func diodeSeedFreeRingBand(freq: Float, res: Float)
```

6 s of silence, `measure(silence, cond: "free", type: Self.hp, slope:, ...)` LADDER -> DIODE at both slopes; the floor `#expect` as above; `#expect(Self.flooredPeakDb(r) <= 1)`. The comment names what the floor cuts from decision 7's grid: RES 16.5 at every FREQ (dither level, -95 to -118 dBFS) and 440 Hz RES 16.6 (the DIODE's own HP output -66 / -69 dBFS at 6 s; the law reads +6.3 / +6.1 there, branch +11.8 / +11.5, main +11.8 / +11.6: on the listening list), and that 110 / 220 Hz RES 16.8 (+6.4 / +2.4 with the law, main +7.5 / +6.2) are the taper's price, out of scope.

```swift
@Test("seeds into DIODE at 60 and 110 Hz are pinned (the FREQ-aware limit is the branch's at and below 150 Hz)")
func diodeSeedLowFreqPin()
```

Loop handovers (`loopHandoverSchedule`-style input, switch at block 258) SVF / CLIP / LADDER -> DIODE HP 12, HP 24 and NOTCH 12 at 110 Hz RES 16.8 and at 60 Hz RES 17 (18 renders, concatenated); `#expect(fingerprint(y) == Self.diodeLowFreqPin)`. Record the pin on this commit's C++ (b091cf3) before any change; the comment says so.

- [ ] **Step 3: The sweep** (`FilterHandoverSweepTests.sweep`): default FREQs `[60, 110, 220, 440, 880, 1760, 5000]`; after the existing summary print a second line counting the same misses over rows with `min(srcPreDb, dstEndDb) >= -40` ("... of N audible (-40 dBFS floor)"). The CSV keeps every row.
- [ ] **Step 4: Run** `swift build`, then `swift test --filter "ScreamFilterTests/diodeSeedFreqBand|ScreamFilterTests/diodeSeedFreeRingBand|ScreamFilterTests/diodeSeedLowFreqPin"`. Expected (336b202 readings):
  - `diodeSeedFreqBand` FAILS at four cells, the other cases green: 440 Hz RES 16.5 CLIP -> HP 24 dip -7.58 (bar -3.21); 440 Hz RES 16.8 SVF -> HP 12 -13.30 and CLIP -> HP 12 -10.63 (bar -8.60); 880 Hz RES 16.8 CLIP -> HP 24 peak +1.06 (bar +1).
  - `diodeSeedFreeRingBand` FAILS at 440 Hz RES 16.8 (+4.81 / +4.73, HP 12 / 24), 880 Hz RES 16.6 (+11.19 / +11.07) and 16.8 (+4.24 / +4.04), 1760 Hz RES 16.6 (+10.23 / +10.13) and 16.8 (+3.24 / +3.16); green at RES 17 / 17.3 (at most +0.68).
  - `diodeSeedLowFreqPin` green (just recorded). Any floor `#expect` failing means the case list is wrong: stop and report.
- [ ] **Step 5: Run** `swift test --filter "FilterBankTests|LadderFilterTests|ScreamFilterTests|FilterIntegrationTests"`: the pins green, only the two band tests red; and `GROOVY_HANDOVER_SWEEP=1 GROOVY_HANDOVER_FREQS=440 GROOVY_HANDOVER_RES=16.8 GROOVY_HANDOVER_COND=loop swift test --filter FilterHandoverSweepTests/sweep` prints both summary lines.
- [ ] **Step 6: Commit** `test: FREQ-spanning DIODE seed bars (red), sweep grid` (body: the red readings above; the suite is red in these two tests until Task 2).

### Task 2: The FREQ-aware DIODE limit

**Files:**
- Modify: `Sources/GroovyDSP/Filter.h` (`FilterChannel::seedTap`: the `lim` expression and the comment block above it, today `te != kEngineDiode ? cap : !(double(res) > 16.5) ? 0.1 : std::fmax(cap, 0.1 - 0.032 * (double(res) - 16.5))`)
- Modify: `Tests/GroovyBoxTests/ScreamFilterTests.swift` (`diodeSeedTopFreqFinite`; the readings in the band tests' comments)

**Interfaces:**
- Consumes: `diodeFreeRing(float)` (`Scream.h`), `FilterChannel::logHz`, `res`; Task 1's tests.
- Produces: the law; Tasks 3-4 rely on the readings recorded here.

- [ ] **Step 1: Write the failing-or-guarding test** `diodeSeedTopFreqFinite`: SVF / CLIP / LADDER -> DIODE HP 12 and NOTCH 12 on the loop at FREQ 19000 Hz, RES 16.5 and 16.8: output finite, post-switch peak at most 1.5 x the larger steady peak (`diodeSeedBlowUp`'s bound). Run it on 336b202: expected green (it guards the floor, it is not a red test); record the readings.
- [ ] **Step 2: Implement** in `seedTap`, for `te == kEngineDiode` only (the `exp` is not evaluated for CLIP):

```cpp
constexpr double kDiodeSeedCornerHz = 150.0, kDiodeSeedFloor = 0.01;
const double taper = !(double(res) > 16.5) ? 0.1 : std::fmax(0.0, 0.1 - 0.032 * (double(res) - 16.5));
const double hz = std::exp(double(logHz));
lim = std::fmax(std::fmax(cap, taper * std::fmin(1.0, kDiodeSeedCornerHz / hz)), kDiodeSeedFloor);
```

Rewrite the comment block: the DIODE's own level is FREQ-independent (0.119 / 0.160 / 0.27 / 0.47 y4 at RES 17.3 / 17.6 / 18.5 / 20, within 3 % from 60 to 5000 Hz); its recovery rate in dB/s is proportional to FREQ (RES 16.6: 1.3 / 9.6 / 37 dB/s at 60 / 440 / 1760 Hz; RES 16.8: 12 / 85 / 170 at 60 / 440 / 880 Hz), so the ceiling the 110 Hz band needs (the taper) is an over-seed above a few hundred Hz that DIODE's HP taps (5.1 / 4.2 x per unit pair, the ladder's 1.6 / 1.3) turn into a burst and the loop into a cancellation; the ceiling falls as 150 / FREQ (0.068 at 220 Hz, 0.034 at 440, 0.017 at 880) to the free ring or the 0.01 floor; bit-identical below 150 Hz (at 150 Hz up to rounding); the figures it fixes (440 Hz RES 16.8 SVF -> HP 12 -13.3 -> -7.4, main -5.6; LADDER -> HP 12 free ring 880 Hz RES 16.6 +11.2 -> +0.4) and where the 0.01 floor binds (from about 1.5 kHz up at every RES at or below 16.5 and to about RES 16.56; 0.015 fails 42 cells against 41). Keep the existing figures for the 0.1 ceiling and the taper.
- [ ] **Step 3: Run** `swift build`; `swift test --filter "ScreamFilterTests/diodeSeedFreqBand|ScreamFilterTests/diodeSeedFreeRingBand|ScreamFilterTests/diodeSeedLowFreqPin|ScreamFilterTests/diodeSeedTopFreqFinite"` -> all green. Expected readings (`lims-c150.csv`): band, tightest dip 440 Hz RES 16.6 SVF -> HP 12 -2.71 (bar -3.36), tightest peak 440 Hz RES 16.8 LADDER -> HP 12 +0.87 (bar +1); the fixed cells 440 Hz RES 16.5 CLIP -> HP 24 -0.47, RES 16.8 SVF / CLIP -> HP 12 -7.42 / -5.69, 880 Hz RES 16.8 CLIP -> HP 24 peak -0.70. Free ring: worst 880 Hz RES 16.6 HP 12 +0.43, 440 Hz RES 16.8 +0.00. A reading off these by more than 0.05 dB means the expression differs from the research's: compare with the spec constants before going on. Record the readings in the tests' comments.
- [ ] **Step 4: Run** `swift test --filter "FilterBankTests|LadderFilterTests|ScreamFilterTests|FilterIntegrationTests"` -> green: the five pins, `handoverSeedPathPins` and `diodeSeedLowFreqPin` unchanged; `diodeSeedBlowUp` (worst 1.0011 x), `diodeSeedCapped` (+0.80 / +0.74, NOTCH under the floor), `diodeSeedBandDips` (margin 0.15 dB at RES 16.9) and `clip24SeedCap` green at their recorded readings (all at 60-110 Hz or into CLIP). `screamSwitchSmooth` (800 Hz, RES 6 / 14) switches into DIODE above 150 Hz, so its RES 14 seed limit falls from 0.1 to 0.019: it must stay green; record its readings before and after in the commit body. Then `swift test --filter AudioThreadSafetyTests` and the full `swift test` -> green.
- [ ] **Step 5: The grid** (acceptance target, research 1.1 grid): with `S=/private/tmp/claude-501/-Users-grandcru-git-groovy-box/1bc832e2-335b-4164-87f6-0d38f57ce678/scratchpad`, run `GROOVY_HANDOVER_SWEEP=1 GROOVY_HANDOVER_WINPERIOD=1 GROOVY_HANDOVER_FREQS=60,110,220,440,880,1760,5000 GROOVY_HANDOVER_RES=12,15,16.5,16.6,16.8,17,17.3,17.6,18.5,20 GROOVY_HANDOVER_OUT=$S/sw GROOVY_HANDOVER_TAG=law swift test --filter FilterHandoverSweepTests/sweep`, then `awk -F, 'NR==1 || $7=="DIODE"' $S/sw/rows-law.csv > $S/sw/lims-law.csv` and `cd $S && python3 compare.py c150 law --cells=law`. Expected: 1822 audible cells, `law` 41 failures with the per-row counts of `c150` (research 2.1 "rec"), worst loop blow-up 1.18 x. If `rows-main.csv` or `compare.py` is gone, regenerate main's CSV per research 1.1 (a temporary worktree at a198c40 outside the repo, with the branch's `FilterHandoverSweepTests.swift` and stub debug functions) and recompute the bars of research 1.2; do not commit any of it.
- [ ] **Step 6: Commit** `fix: DIODE seed limit falls with FREQ above 150 Hz` (body: the law, the red -> green readings, the grid count 57 -> 41, pins unchanged, seed-time only).

### Task 3: Unrotated seeds into DIODE at and below RES 16.5

**Files:**
- Modify: `Sources/GroovyDSP/Filter.h` (`seedTap`: the `th` line and the tap-phase comment above it)
- Modify: `Tests/GroovyBoxTests/ScreamFilterTests.swift` (`diodeBelowOscMainDips`, `diodeSeedUnrotatedBelowOsc`; drop `"440/16.5/24/SVF/peak"` from `diodeFreqBandExcluded`)

**Interfaces:**
- Consumes: Task 1's helper and shape, Task 2's law.
- Produces: the rotation rule; the final readings Task 4 records.

- [ ] **Step 1: Write the failing test.** Main's loop dips at 110 Hz into DIODE as [HP 12: SVF, CLIP; HP 24: SVF, CLIP; BP 12: SVF, CLIP; BP 24: SVF, CLIP]:

```swift
static let diodeBelowOscMainDips: [Float: [Float]] = [
    12: [-7.31, -2.91, -0.10, -16.15, -3.02, -2.24, 0.72, -5.84],
    15: [-18.32, -0.94, 0.00, -0.01, -6.79, -0.01, 0.00, 0.00],
]

@Test("below the oscillation point a seed into DIODE keeps the source's phase (the ring is input-driven): SVF / CLIP -> DIODE HP and BP at 110 Hz, RES 12 / 15, loop, dips at most 3 dB deeper than shipped main",
      arguments: [Float(12), 15])
func diodeSeedUnrotatedBelowOsc(res: Float)
```

Same shape as `diodeSeedFreqBand` (types HP and BP, both slopes, sources SVF and CLIP; the floor `#expect`, quietest -32.0 dBFS; dip bar main - 3). Excluded by name, with their figures: CLIP -> DIODE BP 24 at RES 15 (-6.29 for 20 ms, main -0.00; the branch's too) and CLIP -> DIODE HP 24 at RES 15 (-8.27 for 20 ms, main -0.01; the rule's cost, branch -0.00).
- [ ] **Step 2: Run** `swift test --filter ScreamFilterTests/diodeSeedUnrotatedBelowOsc` -> FAILS at six cells (Task 2's build is the branch's at 110 Hz): RES 12 SVF -> HP 12 -10.45 (bar -10.31), CLIP -> HP 12 -13.16 (-5.91), SVF -> HP 24 -3.53 (-3.10); RES 15 CLIP -> HP 12 -7.45 (-3.94), CLIP -> BP 12 -11.01 (-3.01), SVF -> BP 24 -7.15 (-3.00).
- [ ] **Step 3: Implement** `const double th = (amount > 0.0 && !(te == kEngineDiode && !(double(res) > 16.5))) ? handoverTapPhase(from) - handoverTapPhase(t) : 0.0;` and extend the comment: at and below RES 16.5 the DIODE does not ring on its own, its ring on an input is phase-locked to that input, and a seed rotated into the free-ring phase cancels it until the input re-locks (CLIP -> DIODE HP 12 at 110 Hz RES 12: main -2.9, rotated -13.2 for 20 ms, unrotated -1.0); above 16.5 the rotation stays (it wins at 60 and 220 Hz there); unrotated everywhere into DIODE failed 49 grid cells against 41.
- [ ] **Step 4: Run** the test -> green (`lims-c150nr2.csv`: RES 12 -1.02 / -0.96 / -0.10 / -15.59 / 0.00 / -0.83 / 0.72 / -5.85, RES 15 -0.33 / -1.46 / 0.00 / (excl.) / 0.00 / 0.00 / 0.00 / (excl.); thinnest 3.0 dB). `diodeSeedFreqBand` stays green with the 440 Hz RES 16.5 SVF -> HP 24 peak no longer excluded (+0.58 unrotated, main +0.67); `diodeSeedFreeRingBand`, `diodeSeedBandDips`, `diodeSeedCapped` unchanged (RES above 16.5); `diodeSeedLowFreqPin` and `handoverSeedPathPins` unchanged. `diodeSeedBlowUp` (60 Hz RES 12 / 15 / 16.5 now unrotated into DIODE) and `screamSwitchSmooth` (RES 14) must stay green; record their readings. Then the filter suites, `AudioThreadSafetyTests`, full `swift test` -> green.
- [ ] **Step 5: The grid** as Task 2 Step 5 with `GROOVY_HANDOVER_TAG=law-nr` and `python3 compare.py c150nr2 law-nr --cells=law-nr`: expected 37 failures, the per-row counts of `c150nr2` (research 2.1 "rec+nr"), worst dip against main -8.3 dB (CLIP -> DIODE HP 24 at 110 Hz RES 15), and the accepted cost: SVF -> DIODE HP 24 at 60 Hz RES 12 / 15 / 16.5 -3.13 / -4.06 / -3.88 for one 17 ms window (main -0.00 / -0.59 / -0.41).
- [ ] **Step 6: Commit** `fix: keep the source's phase seeding DIODE below RES 16.5` (body: the rule, red -> green, 41 -> 37, the 60 Hz cost, pins unchanged).

### Task 4: Bench, docs and the listening checklist

**Files:**
- Modify: `docs/engines/FILTERS.md` ("Seeding and clearing on switches": the DIODE limit paragraph, today "Above RES 16.5 the ceiling tapers ... TODO.md, filter handovers (a)-(e)"; its "Tests" paragraph: the three new tests, `diodeSeedLowFreqPin`, `diodeSeedTopFreqFinite`)
- Modify: `docs/testing.md` (`ScreamFilterTests` row: the new tests and the -40 dBFS case floor; `FilterHandoverSweepTests` row: the default grid, the audible summary line, `diodeRingUp` with `GROOVY_DIODE_RINGUP=1`, the record now including `2026-10-31-diode-seed-limit-research.md`)
- Modify: `docs/plans/2026-10-30-filter-handover-design.md` (Results: a new "B3. The FREQ-aware DIODE limit (2026-10-31)" after B2, with research 2.1's grid table restated for main / branch / law / law + rule from the Task 2-3 runs, the readings of Tasks 1-3, and the CPU table; its listening checklist replaced by the one below)
- Modify: `docs/plans/2026-10-31-diode-seed-limit-design.md` (Status: implemented, with the commits; a short Results pointing to B3)
- Modify: `TODO.md` (the handover `[x]` line: the FREQ law and the rule, counts 161 / 57 / 37 of 1822 audible cells; open item (e) restated against the grid; the listening checklist)

- [ ] **Step 1: Bench** `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`, twice; record mean / p99 / max of "Waveguide all screams top", "Waveguide screams switching top", "Waveguide all ladders top", "Waveguide ladders switching top" against the handover design's Task 5 table (shipped 16.38 / 18.25 / 21.44, 16.52 / 21.17 / 24.67, 17.32 / 19.37 / 23.97, 15.16 / 20.22 / 23.17 %). Means within 0.5 point; max under the 25 % gate. The change runs once per MODEL change into DIODE, so a mean shift above 0.5 point is a bug (look for the `exp` outside `seedTap`); a max over 25 % on one run with means in line is the spike behaviour B2's runs showed (25.09-38.84): run a third time and report it, do not tune.
- [ ] **Step 2: Docs** per the Files list, with the measured numbers from Tasks 1-3 and the bench; the cost tables restated against shipped `a198c40` on the research grid (TODO (e) and B3: what remains worse than shipped, cell by cell, from the `law-nr` compare). Nobody claims to have listened.
- [ ] **Step 3: Listening checklist** (TODO.md, replacing the handover list's DIODE lines; B3 the same), for the user with `swift run`, the residual cells by name (the 37 of `law-nr`; 22 are shipped main's own):
  - Switching into DIODE under the loop at 440-880 Hz, RES 16.5-17.3: the deep dips are gone (440 Hz RES 16.8 SVF -> HP 12 -13.3 -> -7.4, main -5.6).
  - Free ring LADDER -> DIODE HP 12 / 24: at 880-1760 Hz RES 16.6-16.8 no burst (+11.2 -> +0.4); at 440 Hz RES 16.6, where the DIODE barely rings, +6.3 / +6.1 (main +11.8); at 110 / 220 Hz RES 16.8 +6.4 / +6.1 and +2.4 / +2.3 (main +7.5 / +7.4, +6.2 / +5.9: the taper's price; next lever the tap-gain-matched seed, research 4).
  - The rule's cost: SVF -> DIODE HP 24 at 60 Hz RES 12 / 15 / 16.5 under the loop, one 17 ms window at -3.1 / -4.1 / -3.9 dB (main -0.0 / -0.6 / -0.4); CLIP -> DIODE HP 24 at 110 Hz RES 15 -8.3 for 20 ms (main -0.0) and at 220 Hz RES 15 -8.3 for 10 ms.
  - The branch's remaining loop cells: CLIP -> DIODE BP 24 at 110 Hz RES 15 (-6.3, 20 ms); SVF -> DIODE HP 24 at 440 Hz RES 17 / 17.3 (-8.0 / -3.9, main -0.6 / -0.0), at 880 Hz RES 16.8 (-10.0, main -5.8), and its +1.5 dB peak at 440 Hz RES 16.6 (main +0.7); CLIP -> DIODE HP 24 at 220 Hz RES 17.6 (-6.3); CLIP -> DIODE NOTCH 12 at 110 Hz RES 17.6 (-6.2); SVF -> DIODE NOTCH 24 at 60 Hz RES 17.6 (-4.7, 33 ms) and at 220 Hz RES 18.5 (-7.4); LADDER -> DIODE HP 12 at 5000 Hz RES 16.6 (+1.2, main +1.1).
  - Shipped main's own free-ring NOTCH relaxation into DIODE at RES 17.6-20, 60-220 Hz (18 cells: worst CLIP -> NOTCH 12 at 60 Hz RES 18.5 +7.4, main +7.8; LADDER -> NOTCH 24 at 110 Hz RES 20 +3.3).
  - Keep the existing entries that this round does not change (DIODE -> LADDER HP 24 at 110 Hz RES 17; LADDER <-> SVF HP 24; the CPU on device).
- [ ] **Step 4: Run** the full `swift test` (green), then **commit** `docs: FREQ-aware DIODE seed limit results, listening list`.

---

## Self-review notes

- Spec coverage: What changes 1 (Task 2), 2 (Task 3, decision 3), 3 tests (Tasks 1-3; the sweep grid and summary in Task 1), 4 docs (Task 4); Pins (Global Constraints, every task); CPU (Task 4 Step 1); Acceptance targets: bit-identical existing bars (`diodeSeedLowFreqPin` plus their recorded readings), the new tests red then green, the grid counts 41 / 37 (Task 2-3 Step 5), full suite and `AudioThreadSafetyTests` (every task).
- Decisions: 1-2 the spec constants; 3 Task 3; 4 the per-case floor `#expect` and the sweep line; 5 Task 4 Step 3; 6 no task touches the 110 Hz margins; 7 the band tests' arguments, cut by the floor (440 Hz RES 16.6 and RES 16.5 out of the free-ring list; design "Notes from writing the plan").
- Type consistency: `flooredPeakDb`, `diodeFreqBandMainDips` / `MainPeaks` / `Excluded`, `diodeBelowOscMainDips`, `diodeLowFreqPin` are defined in Tasks 1 / 3 and named the same everywhere; `measure` and `Row` fields are the existing ones.
- Proportion: the plan carries the constants the implementer cannot derive (main's figures live in a scratch CSV), signatures, bars and expected readings; test bodies follow `diodeSeedBandDips`.
