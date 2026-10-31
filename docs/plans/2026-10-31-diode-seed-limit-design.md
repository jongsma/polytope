# FREQ-aware DIODE seed limit: design (2026-10-31)

Status: **implemented 2026-10-31** on `fix/filter-handovers` (tests `a89dace`, FREQ-aware limit `eed3f74`, unrotated seed below RES 16.5 `48e11f1`; results in `2026-10-30-filter-handover-design.md` Results B3; not yet listened to). Approved 2026-10-31 (user; every recommendation taken, option 2 included; see
"Open questions", each with its decision). Plan: `2026-10-31-diode-seed-limit-plan.md`.
Amends `2026-10-30-filter-handover-design.md` section B / Results B2 on branch
`fix/filter-handovers` (336b202). Research: `2026-10-31-diode-seed-limit-research.md`.
Nobody has listened.

## Why

The branch's DIODE seed limit is a function of RES alone (0.1 ceiling at and below RES
16.5, a taper to 0.084 at 17, the free ring above). It closed the 110 Hz loop dips into
DIODE HP in the band RES 16.6-17 but, measured over the whole grid, deepened 440 Hz loop
dips below both main and the branch (SVF -> DIODE HP 12 at RES 16.8 -13.3 dB for 80 ms,
main -5.6) and brought back the free-ring LADDER -> DIODE HP burst at RES 16.6 (+11.8 dB at
440-880 Hz). The research found why no RES-only limit works at every FREQ: the DIODE's own
level is the same at every FREQ, but the speed at which it recovers from a wrong seed is
proportional to FREQ (the ring's growth is 1.3 dB/s at 60 Hz and 37 dB/s at 1760 Hz at RES
16.6). At 110 Hz an under-seed (the free ring) dips for 50-140 ms, so the ceiling must stay
near 0.1; at 440 Hz and up the free ring is reached within one period window and the
ceiling only buys an over-seed that DIODE's HP taps (5 x per unit pair, the ladder's 1.6 x)
turn into a burst and the input-driven ring into a cancellation.

## What changes

### 1. The limit (`Sources/GroovyDSP/Filter.h`, `FilterChannel::seedTap`)

For a seed into DIODE (`te == kEngineDiode`), replacing the `lim` expression:

```
ceilT  = !(res > 16.5) ? 0.1 : max(0, 0.1 - 0.032 (res - 16.5))      // the branch's taper
hz     = exp(logHz)                                                   // the ramped FREQ, as the tick's g
lim    = max(diodeFreeRing(res), ceilT * min(1, 150 / hz), 0.01)
```

- Below 150 Hz `min(1, 150 / hz)` is 1 and the limit is the branch's, bit for bit (at 150 Hz up to rounding of `exp(log)`): the
  0.1 ceiling, the taper, and the free ring above RES 17.04. Every existing DIODE bar
  (`diodeSeedBlowUp` at 60 Hz, `diodeSeedCapped` and `diodeSeedBandDips` at 110 Hz) and
  its margin is unchanged by construction.
- Above 150 Hz the ceiling falls as 150 / FREQ (0.068 at 220 Hz, 0.034 at 440, 0.017 at
  880, 0.003 at 5000) until the free ring or the 0.01 floor binds. Where the free ring
  binds (RES 17.04 and up on the branch; from lower RES at higher FREQ) nothing changes.
- The 0.01 floor binds in a narrow place. Under the law the limit is at least 0.033 at 440 Hz
  and 0.0165 at 880 Hz at every RES, so a floor of 1e-4 or 0.02 changes nothing at either; it
  binds where `0.1 * 150 / FREQ` and the free ring are both under 0.01: from about 1.5 kHz up at
  every RES at or below 16.5 (the free ring is 0 there; limApplied is 0.01 at 1760 and 5000 Hz for
  RES 12, 15 and 16.5) and just above 16.5, to about RES 16.56; at RES 16.6 the free ring (0.0152)
  binds (`limApplied` of `lims-c150.csv`). It keeps the loop from ringing up from nothing there:
  floor 0.015 (the research's c150f) fails 42 cells against 41, the extra one SVF -> DIODE
  HP 12 at 1760 Hz RES 16.5 under the loop (`compare.py`). The 1e-4 and 0.02 figures an
  earlier version cited (4 more cells at 880 Hz RES 16.6, +2.1 dB at the 440 Hz burst) come from
  the constant-limit table (research 2.2), where the limit does not fall with FREQ; they do
  not bear on the law's floor.
- NaN RES or FREQ: `!(res > 16.5)` keeps the ceiling, `min(1, 150 / NaN)` is NaN and
  `fmax(ring, NaN)` returns the other argument, so the limit stays finite; a NaN pair is
  caught by the existing `finite()` guard as today. `hz` from `logHz` is the same ramped
  state the tick uses, so a seed mid-ramp follows the value then, as `res` does.
- No new state, no allocation, seed-time only; the function stays `GDSP_NONBLOCKING`
  (`std::exp` is already used on the audio thread). The comment block above the limit is
  rewritten to say what the research found (rate, not level) and to carry the figures.

### 2. Option: unrotated seeds into DIODE at and below the oscillation point

A separable change to design A's rule, recommended but the user's call (open question 3):

```
th = (amount > 0 && !(te == kEngineDiode && !(res > 16.5))) ? phi_from - phi_to : 0
```

At and below RES 16.5 the DIODE does not ring on its own; its ring on an input is driven
and phase-locked by that input, and a seed rotated into the free-ring phase cancels it
until the input re-locks (CLIP -> DIODE HP 12 at 110 Hz RES 12: main -2.9, branch -13.2
for 20 ms, unrotated -0.3). Above 16.5 the rotation stays: there the free ring is the case
it was designed for and it wins at 60 and 220 Hz. RES 10 and below are bit-identical either
way (`amount` 0). This changes the rotated-seed fingerprints only for pairs into DIODE at
RES 10-16.5, which no pin records (`handoverSeedPathPins` is at RES 5 / 10 / 20).

### 3. Tests (`ScreamFilterTests`, `FilterHandoverSweepTests`)

Existing, unchanged and expected bit-identical: `diodeSeedBlowUp` (worst 1.0011 x),
`diodeSeedCapped` (+0.80 / +0.74 dB, NOTCH -13.7 / -13.9 against the floor),
`diodeSeedBandDips` (margin 0.15 dB at RES 16.9), `clip24SeedCap`, `screamFreeRingTable`,
`handoverSeedPathPins`, and the five pins (`bitIdentity`, `driveZeroPinned`,
`ladderBitIdentity`, `screamBitIdentity` clip / diode). Verified in the research with the
law hardcoded: the five filter suites (167 tests) green, with and without option 2.

New:

- `diodeSeedFreqBand` (the FREQ-spanning test): the loop handover into DIODE HP 12 / 24
  from SVF / CLIP / LADDER at 440 and 880 Hz, RES 16.5 / 16.6 / 16.8 / 17 / 17.3, on
  `measure`'s `dipQuietDb` with the bar shipped main's figure minus 3 dB per case (constants
  recorded as `diodeBandMainDips` is, from `rows-main`), and the post-switch peak floored at
  0.1 within +1 dB of the larger steady peak or of main's own reading where main exceeds
  +1. Red on 336b202 (440 Hz RES 16.8 SVF / CLIP HP 12: -13.3 / -10.6 against -8.6; 880 Hz
  RES 16.8 CLIP HP 24 peak +1.1), green with the law. Cells the law leaves outside the bar
  are listed in the test's comment and excluded by name, not by loosening the bar: SVF ->
  DIODE HP 24 at 440 Hz RES 17 / 17.3 (-8.0 / -3.9 against main's -0.6 / 0.0) and 880 Hz RES
  16.8 (-10.0 against -5.8), SVF -> HP 24 peak +1.4 / +1.5 at 440 Hz RES 16.5 / 16.6 (main
  +0.7). These are the branch's today.
- `diodeSeedFreeRingBand`: the free-ring handover LADDER -> DIODE HP 12 / 24 at 440, 880 and
  1760 Hz, RES 16.6 and 16.8, peak within +1 dB (floor 0.1). Red on 336b202 (+11.8 / +11.2
  / +10.2 at RES 16.6; +4.8 / +4.2 / +3.2 at 16.8), green with the law (+0.0; 16.8 under +1
  from 440 Hz). 110 and 220 Hz at RES 16.8 stay at +6.4 / +2.4 (main +7.5 / +6.2) and are
  not in the test: they are the taper's price for the band dips, on the listening list.
- With option 2: `diodeSeedUnrotatedBelowOsc`: SVF / CLIP -> DIODE HP 12 and BP 12 / 24 at
  110 Hz RES 12 and 15 on the loop, `dipQuietDb` within 3 dB of main (main -2.9 / -7.3 /
  -0.9 / -0.0 ...), red on the branch (-13.2 / -10.4 / -7.4 / -11.0), green unrotated. The
  two cells it leaves (CLIP -> DIODE BP 24 / HP 24 at RES 15, -6.3 / -8.3 for 20 ms) are
  named and excluded.
- `diodeRingUp` (committed with this draft): the ring-up diagnostic, env-gated.
- The sweep's default grid gains 220 and 880 Hz, and its printed summary floors the dip
  count at -40 dBFS (quieter steady level), as the research did; the CSV keeps every row.

### 4. Docs

`FILTERS.md` (the Switching bullet: the law and the rate finding), the handover design's
Results (a "B3" section with the grid table from research 2.1), `TODO.md` (e) restated
against the grid, the listening checklist (the residual cells by name, the 110 / 220 Hz RES
16.8 free-ring HP peaks), `testing.md` (the new tests).

## Pins

Unchanged and verified green with the law hardcoded: `bitIdentity`, `driveZeroPinned`,
`ladderBitIdentity`, `screamBitIdentity` (clip, diode), `handoverSeedPathPins` (RES 5 / 10
identity and the RES 20 fingerprint: at RES 20 the free ring binds at every FREQ, and the
rotation option does not reach RES > 16.5). RES 10 and below stay bit-identical (`amount`
0, pair 0, the limit never scales a zero pair).

## CPU

Seed-time only (once per MODEL change into DIODE): one `exp`, one division, two
`fmin` / `fmax`. No per-sample or per-block work. The Task 5 bench (four RES 20 cases) is
run once on the implementation; no movement expected, the gate is the existing one.

## Acceptance targets

- The three existing DIODE bars and `clip24SeedCap`: bit-identical readings.
- `diodeSeedFreqBand`, `diodeSeedFreeRingBand` (and `diodeSeedUnrotatedBelowOsc` with
  option 2) green, red on 336b202.
- The grid sweep (research 1.1, audible cells): at most 41 failures (37 with option 2),
  the per-row counts of research 2.1, no cell worse than main by more than 3 dB on
  `dipQuietDb` except the ones named in research 5, no loop peak over 1.5 x anywhere.
- Full `swift test` green; `AudioThreadSafetyTests` green.

## Compatibility

Against the branch: identical below 150 Hz (at 150 Hz up to rounding) and wherever the free ring binds; between,
a smaller seed into DIODE: in the band RES 16.5-17.04 the ceiling falls from the taper
toward the free ring, and at and below RES 16.5 (free ring 0) it falls from 0.1 at 150 Hz
to the 0.01 floor at 1.5 kHz and above. Against main: the blow-up class stays closed; the
loop dips at 110 Hz RES 12 / 15 (the rotation) remain unless option 2 is taken.

## Open questions (each with a recommendation and the user's decision, 2026-10-31)

1. **The corner, 150 Hz.** 110 Hz (p = 1.5) fails 45, 180 Hz 44, 150 Hz 41; 150 Hz is also
   the lowest value that leaves the 110 Hz bars bit-identical. Recommendation: 150 Hz, p =
   1 (no `pow`).
   **Decision:** 150 Hz, power 1: `lim = max(diodeFreeRing(RES), taper(RES) * min(1, 150 Hz
   / FREQ), 0.01)`, FREQ = `exp(logHz)`.
2. **The floor, 0.01.** 0.015 (the free ring's RES 16.6 value) fails 42 against 41 (the
   research's c150f; verified with `compare.py`, the extra cell SVF -> DIODE HP 12 at
   1760 Hz RES 16.5 under the loop). The floor binds from about 1.5 kHz up at every RES at or
   below 16.5 and to about RES 16.56 (see above); the constant-limit figures for 1e-4 and 0.02 (research 2.2) are not evidence
   for it. Recommendation: 0.01.
   **Decision:** 0.01.
3. **Option 2, unrotated seeds into DIODE at and below RES 16.5.** It amends design A, so it
   is a separate decision and a separate commit with its own test. It takes the count from
   41 to 37, fixes six of the seven 110 Hz RES 12 / 15 loop cells, and costs three one-window
   -3.1 to -3.5 dB dips at 60 Hz (SVF -> DIODE HP 24, RES 12-16.5) against main's -0.0 to
   -0.6. Recommendation: take it; it is the physically right rule (an input-driven ring has
   the input's phase, not the free ring's), and the 60 Hz cost is one period window.
   **Decision:** take it, as a separate commit with its own test (`diodeSeedUnrotatedBelowOsc`).
4. **The -40 dBFS dip floor in the bars.** The fix report's worst cell (CLIP -> DIODE BP 24
   at 440 Hz RES 16.8, -18.4 dB) is a -55 dBFS ring under a -52 dBFS one. Recommendation:
   adopt the floor for the new tests' case lists and the sweep's summary line; keep the CSV
   complete and keep the existing tests' cases as they are (all above the floor).
   **Decision:** adopt it. The floor is the research's: the quieter of the source's level in
   the 0.5 s before the switch and the destination's steady level (`min(srcPreDb, dstEndDb)`),
   at or above -40 dBFS.
5. **The residual cells.** 41 (37) audible cells still miss a bar; 22 are main's own
   (NOTCH relaxation at RES 17.6-20, 60-220 Hz; LADDER -> DIODE HP at RES 16.8, 110-220 Hz)
   and the rest are the branch's (research 5). Recommendation: accept, name them in the
   tests and on the listening checklist, and let the ear decide before another round; a
   tap-gain-matched seed (research 4, "not prototyped") is the next lever if the HP bursts
   at 110 / 220 Hz RES 16.8 are audible.
   **Decision:** accept; name the residual cells on the listening checklist in `TODO.md`, no
   further chasing in this round.
6. **The thin margins** (band test 0.15 dB at RES 16.9, `diodeSeedCapped` 0.20 dB). The law
   does not move them (bit-identical at 110 Hz). Recommendation: leave them; widening means
   re-tuning the taper's 0.084 end point, which the band and the cap bound from both sides
   (B2), and the FREQ law does not change that trade at 110 Hz.
   **Decision:** leave them.
7. **The new tests' grid.** 440 and 880 Hz (loop), 440 / 880 / 1760 Hz (free ring).
   Recommendation: those, at the five RES points; 220 Hz is on the branch's reading already
   (2 fails at RES 16.8 on main, branch and law alike) and 5000 Hz passes everything.
   **Decision:** those: 440 / 880 Hz on the loop and 440 / 880 / 1760 Hz on the free ring, RES
   16.5 / 16.6 / 16.8 / 17 / 17.3, each case list cut by the -40 dBFS floor (decision 4).

### Notes from writing the plan (2026-10-31)

Checked against the research's sweep CSVs (`rows-main`, `rows-branch`, `lims-c150`,
`lims-c150nr2`; session scratch, section 7 of the research):

- **The free-ring test at 440 Hz RES 16.6 does not go to +0.0.** Under the law LADDER ->
  DIODE HP 12 / 24 there reads +6.3 / +6.1 dB on the floored peak (limit 0.033; branch and
  main +11.8 / +11.5-11.6); +0.0 holds from 880 Hz up (880 Hz +0.4 / +0.3, 1760 Hz -0.0 /
  -0.3). The cell is under the -40 dBFS floor (the DIODE's own HP output there is -66 / -69
  dBFS RMS, it has not rung up by 6 s), so it is not one of the 1822 audible cells and the
  counts stand; decision 4 drops it from `diodeSeedFreeRingBand`, and it goes on the
  listening checklist by name. RES 16.5 drops out at every FREQ the same way (dither level).
- **`diodeSeedUnrotatedBelowOsc` covers HP 24 too.** Section 3 lists HP 12 and BP 12 / 24 but
  excludes "CLIP -> DIODE HP 24 at RES 15"; the plan takes HP 12 / 24 and BP 12 / 24 from SVF
  and CLIP at RES 12 and 15 (16 cases), which brings in SVF -> DIODE HP 24 at RES 12 (one of
  the seven 110 Hz cells: -3.53 on the branch against main's -0.10, -0.10 unrotated), and
  excludes CLIP -> DIODE BP 24 and HP 24 at RES 15 by name.
- **The worst loop dip against main under the law alone** is CLIP -> DIODE BP 12 at 110 Hz
  RES 15, -11.0 dB (40 ms, main -0.0), not the -10.3 of research 2.1's table (CLIP -> DIODE
  HP 12 at RES 12, -13.2 against main's -2.9); both are fixed by option 2. With option 2 the
  worst is -8.3 dB (CLIP -> DIODE HP 24 at 110 Hz RES 15), as the research says.

## Results

Implemented as specified: the FREQ-aware limit (`eed3f74`) and the unrotated seed below RES 16.5
(`48e11f1`). The grid counts, readings, cost tables, CPU and the listening checklist are in
`2026-10-30-filter-handover-design.md`, Results "B3". Audible grid cells failing a bar
(1822): shipped main 161, the branch before this work 57, the law 41, the law with the
unrotated rule 37. Nobody has listened.
