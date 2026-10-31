# FREQ-aware DIODE seed limit: research (2026-10-31)

Status: research for `2026-10-31-diode-seed-limit-design.md` (draft). Branch
`fix/filter-handovers` at 336b202 (the tapered DIODE ceiling); baseline shipped `main`
a198c40. Follows `2026-10-30-filter-handover-research.md`, the design's Results B2 and the
final fix report. Nobody has listened to any of it.

## 0. Summary

- The DIODE seed limit today is a function of RES alone: a 0.1 ceiling (y4 units) at and
  below RES 16.5, a taper to 0.084 at RES 17, the free ring above. It fixed the 110 Hz loop
  dips into DIODE HP but deepened 440 Hz loop dips below both main and the branch and
  brought back the free-ring LADDER -> DIODE HP burst at RES 16.6.
- Measured over the whole grid (7 FREQ x 10 RES x 4 types x 2 slopes, free ring and loop,
  SVF / CLIP / LADDER into DIODE: 3360 handovers, 1822 of them at an audible level), under
  13 constant limits (43,680 handovers) and 10 candidate laws, against main and the branch.
- Diagnosis: the DIODE's free-ring amplitude in y4 units does not depend on FREQ (0.119 /
  0.160 / 0.27 / 0.47 at RES 17.3 / 17.6 / 18.5 / 20, within 3 % from 60 to 5000 Hz). What
  depends on FREQ is the rate at which the DIODE moves toward its own level: the ring's
  growth or decay in dB per second is proportional to FREQ (RES 16.6: 1.3 dB/s at 60 Hz, 9.6
  at 440, 37 at 1760; RES 16.8: 12 / 85 / 170). A seed X dB off the DIODE's own level costs a
  dip or a burst of X dB lasting X / rate: hundreds of ms at 110 Hz, where an under-seed
  (the free ring, 0.015-0.046) needed the 0.1 ceiling, and a few ms at 880 Hz, where the
  ceiling only buys an over-seed that the HP taps turn into a burst (the DIODE's HP 12 / 24
  output is 5.1 / 4.2 x its pair, the ladder's 1.6 / 1.3 x) and, on the loop, into a
  cancellation against the input-driven ring. The right amplitude is the same at every FREQ
  (the DIODE's own level, 0.03-0.1 on the loop in the band); the right *ceiling* is not.
- Recommendation: `lim = max(diodeFreeRing(RES), ceiling(RES) * min(1, 150 Hz / FREQ))`,
  floored at 0.01, with `ceiling` the branch's taper (0.1 at and below RES 16.5, 0.084 at
  17, 0 beyond 17.6). Bit-identical to the branch below 150 Hz, and at 150 Hz up to rounding (so every existing bar
  and margin is unchanged) and above RES 17.04 (the free ring binds). Audible-cell failures
  over the grid: main 161, branch 57, recommendation 41; the 440 Hz loop dips and the
  free-ring bursts are gone. A second, separable finding: the tap-phase rotation (design A)
  hurts seeds into DIODE at and below the oscillation point, where the DIODE's ring phase
  is set by the input; leaving those seeds unrotated takes the count to 37 and the worst
  loop regression against main from -10.3 dB to -8.3 dB.

## 1. Method

### 1.1 Harness

`FilterHandoverSweepTests` (the branch's, `GROOVY_HANDOVER_WINPERIOD=1`), run on three
builds in temporary worktrees outside the repo (removed afterwards):

- main a198c40 with the branch's tests and two stub debug functions;
- the branch 336b202;
- an explore worktree on 336b202 with a per-bank debug hook in `seedTap` that selects the
  DIODE seed limit law (`gdsp_debug_filter_handover_mode`), records the pre-limit pair
  amplitude, the limit applied and g at the seed (`gdsp_debug_filter_last_seed`), and reads
  the DIODE's own (lp, bp) pair (`gdsp_debug_filter_diode_pair`); plus a `diodeLimitSweep`
  test that renders every cell once per limit. None of this is on the branch; the only test
  committed from this round is `diodeRingUp` (section 3.2), which needs no hook.

Grid: FREQ 60 / 110 / 220 / 440 / 880 / 1760 / 5000 Hz; RES 12 / 15 / 16.5 / 16.6 / 16.8 /
17 / 17.3 / 17.6 / 18.5 / 20; LP / HP / BP / NOTCH at 12 and 24 dB; free ring (silence in,
dither start) and the 130 BPM kick-and-hat loop; SVF / CLIP / LADDER into DIODE. 3360
handovers per build, switched at 3 s of a 6 s render. Constant limits L = 1e-4, 0.01, 0.02,
0.03, 0.046, 0.06, 0.084, 0.1, 0.15, 0.2, 0.3, 0.5 and unlimited (1e9), applied to the
rotated pair in place of the branch's law: 43,680 handovers.

### 1.2 Bars

Per handover, the bars the branch's tests use, on the sweep's metrics:

- peak: the post-switch peak over the larger steady peak floored at 0.1 (-20 dBFS), at most
  +1 dB (`diodeSeedCapped`'s bar);
- blow-up: the post-switch peak at most 1.5 x the larger steady peak (`diodeSeedBlowUp`);
- dip: `dipQuietDb` (the worst period-long window after the switch under the quieter of the
  two steady renders in that window) at least shipped main's value minus 3 dB
  (`diodeSeedBandDips`' bar). The design's absolute -3 dB is also reported where it matters.

A cell is counted only if the quieter of the two steady levels (0.5 s RMS) is at or above
-40 dBFS. The sweep's earlier counts had no such floor; a -18 dB "dip" under a -55 dBFS BP
24 ring (CLIP -> DIODE BP 24 at 440 Hz RES 16.8, the fix report's worst case, steady peaks
0.017 / 0.0047) is silence under silence, and the free-ring cells at RES 12-16.5 are at
dither level (-100 dBFS) where "blow-ups" of 1.5 x mean nothing. 1822 of the 3360 cells are
audible by this floor; the counts below are over those.

### 1.3 What was measured per cell

Besides the bars: the source's pair amplitude before the limit (`seedA`, after `amount` and
the rotation), the limit applied, g at the seed, the DIODE's own (lp, bp) pair at the switch
sample on the same input (what the seed "should" be: the DIODE's own state), and the DIODE's
LP 24 steady peak around the switch.

## 2. Results

### 2.1 Main, branch and the recommendation by FREQ and RES

Audible cells failing any bar (peak, blow-up, dip under main - 3). "rec" is the recommended
law (section 4, `c150`); "rec+nr" adds the unrotated seeds at and below RES 16.5.

| FREQ | RES | n | main | branch | rec | rec+nr |
|---|---|---|---|---|---|---|
| 60 | 12 / 15 / 16.5 / 16.6 / 16.8 / 17 / 17.3 | 24 / 24 / 18 / 18 / 18 / 22 / 26 | 6 / 11 / 9 / 9 / 7 / 6 / 8 | 0 everywhere | 0 everywhere | 1 / 1 / 1 / 0 / 0 / 0 / 0 |
| 60 | 17.6 / 18.5 / 20 | 28 / 31 / 39 | 7 / 6 / 4 | 3 / 3 / 3 | 3 / 3 / 3 | 3 / 3 / 3 |
| 110 | 12 / 15 | 24 / 24 | 0 / 6 | 3 / 4 | 3 / 4 | 0 / 2 |
| 110 | 16.5 / 16.6 / 16.8 / 17 / 17.3 | 18 / 18 / 22 / 22 / 26 | 4 / 4 / 6 / 6 / 4 | 0 / 0 / 2 / 0 / 0 | 0 / 0 / 2 / 0 / 0 | 0 / 0 / 2 / 0 / 0 |
| 110 | 17.6 / 18.5 / 20 | 28 / 31 / 44 | 2 / 3 / 3 | 1 / 3 / 3 | 1 / 3 / 3 | 1 / 3 / 3 |
| 220 | 12 / 15 | 24 / 24 | 0 / 1 | 1 / 0 | 0 / 2 | 0 / 1 |
| 220 | 16.5 / 16.6 / 16.8 / 17 / 17.3 | 18 / 18 / 22 / 26 / 26 | 2 / 2 / 4 / 4 / 2 | 0 / 0 / 2 / 0 / 0 | 0 / 0 / 2 / 0 / 0 | 0 / 0 / 2 / 0 / 0 |
| 220 | 17.6 / 18.5 / 20 | 28 / 33 / 44 | 2 / 1 / 3 | 1 / 2 / 3 | 1 / 2 / 3 | 1 / 2 / 3 |
| 440 | 12 / 15 | 23 / 21 | 1 / 2 | 0 / 0 | 0 / 0 | 0 / 0 |
| 440 | 16.5 / 16.6 / 16.8 / 17 / 17.3 | 18 / 18 / 26 / 26 / 26 | 2 / 2 / 2 / 2 / 0 | 2 / 1 / **4** / 1 / 1 | 1 / 1 / **0** / 1 / 1 | 0 / 1 / 0 / 1 / 1 |
| 440 | 17.6 and up | | 0 | 0 | 0 | 0 |
| 880 | 16.6 / 16.8 / 17 | 22 / 26 / 26 | 2 / 2 / 2 | 2 / **4** / 0 | **0** / 1 / 0 | 0 / 1 / 0 |
| 1760 | 16.6 / 16.8 / 17 | 22 / 26 / 26 | 2 / 2 / 2 | 2 / 2 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |
| 5000 | 16.6 / 16.8 | 25 / 26 | 3 / 2 | 2 / 2 | 1 / 0 | 1 / 0 |
| 5000 | 17.6 | 28 | 1 | 0 | 0 | 0 |
| all | | 1822 | **161** | **57** | **41** | **37** |

Every other row is 0 on all four builds. Worst cells, audible, loop:

| Build | Worst dip against main (raw dip, length) | Worst peak (floored) | Worst loop blow-up |
|---|---|---|---|
| main | - | +29.8 dB, SVF -> DIODE NOTCH 12 at 60 Hz RES 16.5 | 30.8 x (same cell) |
| branch | -13.5 dB against main (raw dip -14.1 dB, main -0.6; 20 ms), SVF -> DIODE HP 24 at 440 Hz RES 17 | +11.2, free LADDER -> DIODE HP 12 at 880 Hz RES 16.6 (main +11.2) | 1.13 x |
| rec | -10.3 dB (-13.2, 20 ms), CLIP -> DIODE HP 12 at 110 Hz RES 12 (shared with the branch) | +7.4, free CLIP -> DIODE NOTCH 12 at 60 Hz RES 18.5 (main +7.8) | 1.18 x |
| rec+nr | -8.3 dB (-8.3, 20 ms), CLIP -> DIODE HP 24 at 110 Hz RES 15 | +7.4 (same) | 1.18 x |

### 2.2 Constant limits: failures per L by FREQ and RES (audible cells, both conditions)

The rows that decide the law. L across: 1e-4, 0.01, 0.02, 0.03, 0.046, 0.06, 0.084, 0.1,
0.15, 0.2, 0.3, 0.5, unlimited. Bold: the row minimum.

| FREQ | RES | n | failures per L |
|---|---|---|---|
| 60 | 16.6 | 18 | 3, 1, 1, **0, 0, 0, 0, 0, 0, 0**, 5, 6, 8 |
| 60 | 17 | 22 | 7, 1, 1, 1, **0, 0, 0, 0, 0, 0**, 3, 5, 8 |
| 60 | 17.6 | 28 | 18, 16, 14, 12, 10, 10, 7, 4, **1**, 3, 2, 5, 8 |
| 60 | 18.5 | 31 | 17, 17, 15, 13, 13, 13, 13, 7, 6, **3, 3, 3**, 5 |
| 110 | 12 | 24 | 3, 4, 4, 4, 4, **2, 2**, 3, **2, 2, 2**, 3, 3 |
| 110 | 15 | 24 | **0**, 1, 2, 7, 8, 8, 4, 4, 4, 3, 1, 6, 6 |
| 110 | 16.6 | 18 | 6, 6, 6, 5, 4, 2, 1, **0, 0, 0**, 2, 4, 4 |
| 110 | 16.8 | 22 | 8, 6, 6, 6, 4, 4, 3, **2, 2, 2**, 4, 6, 6 |
| 110 | 17 | 22 | 10, 10, 10, 9, 7, 2, **0**, 2, 2, 2, 3, 4, 6 |
| 110 | 17.3 | 26 | 11, 16, 14, 11, 11, 9, 3, **1**, 2, 2, 2, 2, 4 |
| 220 | 16.8 | 22 | 4, 4, 4, 4, **0**, 2, 2, 2, 2, 2, 2, 4, 5 |
| 220 | 17 | 26 | 8, 8, 8, 9, 4, **0, 0**, 2, 2, 2, 3, 2, 5 |
| 440 | 16.5 | 18 | 2, 2, **1, 1, 1, 1, 1**, 2, 1, 3, 2, 3, 3 |
| 440 | 16.6 | 18 | 2, 2, **1, 1, 1, 1, 1, 1**, 3, 2, 1, 2, 2 |
| 440 | 16.8 | 26 | 10, 11, 11, 4, **0**, 3, 4, 3, 2, 3, 3, 3, 4 |
| 440 | 17 | 26 | 8, 8, 8, 8, 5, 3, **1**, 3, 3, 3, 4, 5, 4 |
| 440 | 17.3 | 26 | 8, 8, 8, 8, 6, 2, **1, 1, 1, 1, 1, 1, 1** |
| 880 | 16.6 | 22 | 4, **0**, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2 |
| 880 | 16.8 | 26 | 8, 9, 8, 3, **1**, 3, 3, 4, 3, 4, 4, 3, 3 |
| 880 | 17 | 26 | 8, 8, 8, 6, 2, **0, 0**, 2, 2, 2, 2, 2, 2 |
| 1760 | 16.6 | 22 | 4, 4, **2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2** |
| 1760 | 16.8 | 26 | 8, 8, 7, 2, **0**, 2, 2, 2, 2, 2, 2, 2, 2 |
| 5000 | 16.8 | 26 | 8, 6, 3, **0, 0, 0**, 2, 2, 2, 2, 2, 2, 2 |
| all | | 1822 | 456, 371, 325, 271, 203, 161, 112, 90, 87, 97, 118, 144, 183 |

Reading: at RES 16.8 the best constant limit is 0.1-0.2 at 110 Hz (the taper's 0.09) and
0.046 (the free ring) at 220 Hz and above; at RES 17 it is 0.084 at 110 Hz and 0.06-0.084
above; at RES 16.6, 0.1 at 110 Hz, 0.01-0.02 at 880 Hz and above. No constant limit beats
the branch (57); the branch is at or within two cells of the row minimum everywhere except
440 / 880 Hz at RES 16.8 and 880-5000 Hz at RES 16.6. Above RES 17.3 the free-ring cap is
the row minimum at 110-440 Hz and anything at or above half of it passes at 880 Hz and up.

### 2.3 The DIODE's own level, free ring and loop

The DIODE's own (lp, bp) pair amplitude at the switch sample (3 s in), y4 units, median over
types and slopes:

| RES | 60 | 110 | 220 | 440 | 880 | 1760 | 5000 Hz |
|---|---|---|---|---|---|---|---|
| free 16.6 | 0 | 0 | 0 | 0 | 0.0003 | 0.015 | 0.016 |
| free 16.8 | 0 | 0 | 0.042 | 0.046 | 0.046 | 0.046 | 0.046 |
| free 17 | 0.0004 | 0.076 | 0.076 | 0.076 | 0.076 | 0.076 | 0.076 |
| free 17.3 | 0.119 | 0.118 | 0.119 | 0.119 | 0.118 | 0.119 | 0.120 |
| free 17.6 | 0.162 | 0.160 | 0.159 | 0.161 | 0.160 | 0.158 | 0.161 |
| free 18.5 | 0.267 | 0.276 | 0.280 | 0.272 | 0.275 | 0.273 | 0.269 |
| free 20 | 0.470 | 0.453 | 0.451 | 0.467 | 0.482 | 0.484 | 0.489 |
| loop 15 | 0.091 | 0.014 | 0.041 | 0.040 | 0.040 | 0.039 | 0.039 |
| loop 16.6 | 0.066 | 0.057 | 0.013 | 0.050 | 0.054 | 0.030 | 0.041 |
| loop 16.8 | 0.072 | 0.068 | 0.028 | 0.073 | 0.081 | 0.043 | 0.081 |
| loop 17 | 0.099 | 0.090 | 0.058 | 0.041 | 0.105 | 0.045 | 0.069 |
| loop 17.6 | 0.091 | 0.200 | 0.174 | 0.153 | 0.187 | 0.161 | 0.143 |
| loop 20 | 0.444 | 0.467 | 0.469 | 0.466 | 0.490 | 0.494 | 0.489 |

The free ring is FREQ-independent once reached (RES 17.3 and up: within 3 %; the
`kDiodeRing` table's 0.076 at RES 17 and 0.172 at 17.6 are peaks of the same ring). In the
band 16.6-17 it has not been reached at 3 s at low FREQ (section 3.2). On the loop the
DIODE's own level in the band is 0.03-0.1 at every FREQ.

The sources' pairs on the loop (median, after `amount` and the rotation, before the limit)
are 3-20 x larger than the DIODE's own: at RES 16.8, SVF 1.61 / 1.08 / 0.85 / 0.73 / 0.75 /
0.74 / 0.74, CLIP 0.91 / 0.51 / 0.44 / 0.43 / 0.42 / 0.42 / 0.42, LADDER 0.24 / 0.24 / 0.18
/ 0.19 / 0.18 / 0.18 / 0.18 (60 ... 5000 Hz). The pair's units are each engine's LP 24
output, and for the same output the DIODE needs far less state: its loop saturator
compresses, and its taps amplify. The seed into DIODE is therefore a limit problem at every
FREQ: the source's pair is never the right amplitude, only the ceiling is.

Tap output per unit pair, free ring at RES 17.6 (identical at 110 / 440 / 1760 Hz):

| Tap | CLIP | LADDER | DIODE | LADDER / DIODE |
|---|---|---|---|---|
| LP 12 / 24 | 1.00 / 1.00 | 1.45 / 0.99 | 1.83 / 1.08 | 0.79 / 0.91 |
| HP 12 / 24 | 1.57 / 1.57 | 1.61 / 1.34 | 5.06 / 4.16 | 0.32 / 0.32 |
| BP 12 / 24 | 0.05 / 0.07 | 0.05 / 0.05 | 0.05 / 0.06 | 0.95 / 0.93 |
| NOTCH 12 / 24 | 0.07 / 0.00 | 0.12 / 0.12 | 0.29 / 0.28 | 0.40 / 0.43 |

A pair-norm-matched seed into DIODE HP starts the output 3.1 x (+9.9 dB) louder than the
ladder's; into NOTCH 2.4 x. That is the +11.8 dB free-ring burst (LADDER -> DIODE HP 12 at
440 Hz RES 16.6: the ladder rings at 0.133, the DIODE's own HP output there is 0.0009, so the
burst is judged against the ladder's level) and the reason `diodeSeedCapped` reads +0.80 dB
with the cap at the DIODE's own ring.

## 3. Diagnosis: why the right limit depends on FREQ

### 3.1 Not the free ring's amplitude

Candidate 1 (the DIODE's free-ring amplitude in state units depends on g) is false above
RES 17.3 (section 2.3: within 3 %) and moot below: there the ring is not reached in the
render at low FREQ, and on the loop the level is input-driven and FREQ-flat.

### 3.2 The rate: the ring's growth in dB/s is proportional to FREQ

`diodeRingUp` (committed, `GROOVY_DIODE_RINGUP=1`): DIODE LP 24 on silence from dither,
y4 RMS per second of a 12 s render. Growth rates and the time to reach the limit cycle:

| RES | 60 Hz | 110 | 220 | 440 | 880 | 1760 |
|---|---|---|---|---|---|---|
| 16.6 | 1.3 dB/s, not by 12 s | 2.5, not by 12 s | 5, not by 12 s | 9.6, at 10 s | 19, at 5 s | 37, at 3 s |
| 16.8 | 12, at 11 s | 22, at 6 s | 43, at 4 s | 85, at 3 s | 170, at 2 s | 300, at 2 s |
| 17 | 32, at 5 s | 60, at 3 s | 100, at 2 s | 200, at 2 s | at 1.5 s | at 1 s |
| 17.3 | 55, at 3 s | at 2 s | at 2 s | at 1.5 s | at 1.5 s | at 1 s |

(The limit cycle: -39.3 dBFS RMS at RES 16.6, -29.8 at 16.8, -25.4 at 17, -21.2 at 17.3,
-18.3 at 17.6.) The rate doubles with FREQ at fixed RES: the loop's gain margin is per
period, so in dB per second it scales with FREQ, and with (RES - 16.5) near the point. The
same holds for a decay toward the ring from above, faster because the loop saturator binds.

So a seed that sits X dB from the DIODE's own level costs X dB for X / rate seconds, and
the input (on the loop) shortens that only as fast as it drives the ring. At 110 Hz RES
16.8 (22 dB/s), seeding the free ring (0.046) where the loop holds the DIODE at 0.068-0.1
dips 3-7 dB for 50-140 ms (the band issue the taper fixed); at 440 Hz (85 dB/s) the same
under-seed is inside one period window. Conversely the taper's 0.09 at 440 Hz RES 16.8 is
6 dB over the free ring and 2 dB over the loop level: the excess decays within 20-40 ms at
440 Hz, but through DIODE HP's 5 x tap it starts as a burst (free ring: +4.8 / +4.7 dB,
LADDER -> HP 12 / 24, main +5.6 / +5.5, the free ring cap +0.2), and on the loop it lands in
the input-driven ring's phase space.

### 3.3 The loop: cancellation, not level

On the loop the dip under a mid-size seed is not monotone in L. SVF -> DIODE HP 24 at 440
Hz RES 17 (SVF pair 0.092 rotated, DIODE own 0.041): L <= 0.03 reads -0.2 to -0.6 dB,
0.046 -4.2, 0.06 -8.3, 0.084 -14.1 (20 ms), 0.1 and up -11.1; main (unrotated, unlimited)
-0.6. SVF -> DIODE HP 12 at 440 Hz RES 16.8 (pair 0.73): 1e-4 -8.0 (60 ms), 0.046 -7.5,
0.084 -12.5 (90 ms), 0.3 -1.6, 0.5 -0.8; main -5.6. A seed near the DIODE's own level but
in the wrong phase cancels the input-driven ring until the input re-locks it; a seed far
above it dominates and the input locks to the seed; a seed far below rings up. The phase
the seed lands in is the rotated source phase (design A), which is right for a free ring
and has no meaning for an input-driven one.

This is the whole of the 110 Hz RES 12 / 15 story (7 branch cells deeper than main by 3
dB, e.g. CLIP -> DIODE HP 12 at RES 12: main -2.9, branch -13.2 for 20 ms): with the
rotation off for seeds into DIODE, the same cells read -0.33 / -1.46 (SVF / CLIP, HP 12 at
RES 15) against -15.0 / -7.4 rotated; main itself read -18.3 / -0.9 there (unlimited). The
unrotated seed is not generally better: over the grid the branch law unrotated into DIODE
fails 62 cells against 57, losing one or two per row at 60 Hz and 220 Hz above the
oscillation point, where the rotation does its job. Unrotated at and below RES 16.5 only,
where the DIODE's ring is input-driven, wins everywhere it changes anything: 41 -> 37 with
the recommended law (section 4).

### 3.4 Kick body, stage-1 gain, fade length

- The kick body in the source's state (candidate 2) is what makes the sources' pairs 3-20 x
  the DIODE's own and what the 8 x stage-1 mapping turns into the NOTCH 12 blow-up at 60
  Hz; the ceiling handles both, at every FREQ (`diodeSeedBlowUp`'s 75 cases read at most
  1.0011 x under the recommendation, as on the branch). The body also explains the few cells
  where an unlimited seed is best at 440 Hz (continuity of the passband, SVF -> HP 12 at
  RES 16.8: 0.5 reads -0.8); it is not needed for the bars.
- The stage-1 gain (candidate 3) sets the blow-up class, not the FREQ dependence: the
  stages' headroom (12) is not reached by a pair under 1, and the seeded state is consistent
  for a ring at FREQ at every FREQ.
- The 192-sample fade (candidate 4) is 4.4 ms; the dips measured here last 20-140 ms. The
  window (10 ms, or one period) is part of why high FREQ "passes anything": a transient
  shorter than the window does not register. That is the bar's shape, not the DSP's.

### 3.5 What a RES-only limit cannot do

The ceiling the band needs at 110 Hz (0.1-0.2 at RES 16.8) is twice the free ring, and the
free ring (0.046) is what 220 Hz and up need. No single value serves both (section 2.2), so
the taper traded 440 Hz for 110 Hz. The limit must fall with FREQ, from the taper at low
FREQ toward the free ring above a few hundred Hz, because that is where the recovery time
drops below the window.

## 4. Candidates measured

All seed-time only, allocation-free, in `seedTap`; every candidate leaves RES 10 and below
bit-identical (`amount` 0) and, where the free ring binds, the branch unchanged. Audible
cells failing any bar (of 1822); the band rows are in 2.1.

| Candidate | Definition | Fails | Notes |
|---|---|---|---|
| branch | 0.1 (RES <= 16.5), taper to 0.084 at 17, free ring above | 57 | the baseline |
| branch, unrotated into DIODE | same limit, no tap-phase rotation for DIODE targets | 62 | wins at 110 and 440 Hz, loses at 60 and 220 Hz |
| best constant L | 0.15 everywhere | 87 | section 2.2 |
| c220nr | `max(ring, ceil * min(1, 220 / FREQ))`, floor 0.02, unrotated | 56 | fixes 440 Hz, pays at 60 and 220 Hz |
| **c150 (recommended)** | `max(ring, ceil * min(1, 150 / FREQ))`, floor 0.01, rotated | **41** | identical to the branch below 150 Hz (at 150 Hz up to rounding) |
| c150, unrotated | same, no rotation into DIODE | 49 | |
| c110p15 | `max(ring, ceil * min(1, (110 / FREQ)^1.5))`, floor 0.01 | 45 | too sharp: 2 new fails each at 220 Hz RES 16.5 / 16.6 |
| c180 | f_ref 180 Hz, floor 0.01 | 44 | 880 Hz RES 16.6 bursts back (2) |
| c150f | f_ref 150, floor 0.015 | 42 | |
| c150hi | c150 with the FREQ law only above RES 16.5 | 41 | trades 220 Hz RES 15 for RES 12 |
| **c150 + nr(<= 16.5) (recommended option)** | c150, rotation skipped for DIODE targets at and below RES 16.5 | **37** | fixes 110 Hz RES 12 / 15 |

`ceil(RES)` is the branch's taper, `0.1` at and below RES 16.5 and `max(0, 0.1 - 0.032
(RES - 16.5))` above; `ring` is `diodeFreeRing(RES)`; FREQ is the ramped cutoff (`exp(logHz)`
in `seedTap`, the same value the tick's g comes from). With p = 1 there is no `pow`: one
`exp`, one division, two `fmin` / `fmax` per seed.

Not prototyped, and why:

- Seeding from the source's output level (tap gain matched) rather than the pair norm: it
  is the right idea for the free ring (section 2.3's gains make the LADDER -> DIODE HP
  burst exactly the 3.1 x gain ratio), but on the loop the DIODE's HP output per unit pair
  is 14 x (the input's direct path), so "output level" is not a property of the pair there,
  and a tap-gain table per engine, type and slope is a larger change than the limit; the
  limit at the free ring already starts the DIODE at its own output level. Deferred.
- Limiting only the stage-1 input: the blow-up is a state inconsistency the ceiling already
  removes; scaling s[0] alone would detune the seeded ring.
- An energy-based limit: the pair norm is the ring's energy; the problem is not the measure
  but the ceiling's FREQ dependence.
- A 2-D free-ring table in (RES, g): the free ring does not depend on g (3.1).

## 5. The recommendation against the bars

`c150`, rotated (the law alone):

- Blow-up: `diodeSeedBlowUp`'s 75 cases (60 Hz, RES 12 / 15 / 16.5 / 16.8 / 17) worst
  1.0011 x, as on the branch (60 Hz is under 150 Hz: bit-identical). Over the audible grid
  the worst loop peak is 1.18 x (SVF -> DIODE HP 24 at 440 Hz RES 16.6; main 1.08 x, the
  branch 1.13 x), under the 1.5 x bar.
- `diodeSeedCapped` (110 Hz RES 17): +0.80 / +0.74 dB, NOTCH -13.7 / -13.9: bit-identical
  to the branch. `diodeSeedBandDips` (110 Hz): bit-identical, margin 0.15 dB at RES 16.9.
  `clip24SeedCap` untouched. The five pins and `handoverSeedPathPins` hold: the filter
  suites (167 tests) are green with the law hardcoded, both with and without the rotation
  option.
- Audible cells worse than main by more than the bars allow (dip under main - 3 dB): 16,
  of which 14 are the branch's already (110 Hz RES 12 / 15 loop HP and BP from SVF / CLIP,
  6; 440 Hz HP 24 from SVF at RES 17 / 17.3, -8.0 / -3.9 against -0.6 / 0.0; 880 Hz HP 24
  from SVF at RES 16.8, -10.0 against -5.8; 220 Hz HP 24 from CLIP at RES 17.6; NOTCH at 110
  Hz RES 17.6, 60 Hz RES 17.6, 220 Hz RES 18.5 under the free-ring cap) and 2 new: SVF /
  CLIP -> DIODE HP 12 at 220 Hz RES 15, -8.7 / -8.3 dB for one 10 ms window against main's
  0.0 (the ceiling there is 0.068; 0.1 passes, 0.03-0.084 fail, the rotation again). The
  branch's dip regressions it fixes: SVF / CLIP -> DIODE HP 12 at 440 Hz RES 16.8 (-13.3 /
  -10.6 -> within 3 dB of main's -5.6), CLIP -> HP 24 at 440 Hz RES 16.5 and 220 Hz RES 12.
  Peaks: no audible cell exceeds +1 dB where main did not, except SVF -> DIODE HP 24 at 440
  Hz RES 16.5 / 16.6 (+1.4 / +1.5 against main's +0.7, blow-up 1.17 x) which the branch has
  too (+1.0 / +1.1).
- The free-ring bursts of the band: LADDER -> DIODE HP 12 / 24 at RES 16.6, 440-5000 Hz,
  read +0.0 / +0.0 (880 Hz: limit 0.01, main +11.2) and at RES 16.8 +2.4 / +2.3 at 220 Hz
  (main +6.2 / +5.9), under +1 from 440 Hz up; the 110 Hz RES 16.8 pair stays at +6.4 /
  +6.1 (main +7.5 / +7.4), the taper's price for the band dips.

With the rotation option (`c150 + nr`): 37 fails; the 110 Hz RES 12 / 15 cells come back to
within 3 dB of main except two (CLIP -> DIODE BP 24 and HP 24 at RES 15, -6.3 / -8.3 for
20 ms); three new SVF -> DIODE HP 24 cells at 60 Hz RES 12 / 15 / 16.5 read -3.1 / -3.5 /
-3.5 against main's -0.0 / -0.6 / -0.4, one period window each. Worst loop regression
against main -8.3 dB.

## 6. CPU

The law adds, per handover seed into DIODE (once per MODEL change, off the per-sample
path): one `exp` (FREQ from `logHz`), one division, two `fmin` / `fmax`. `seedTap` already
calls `cos`, `sin`, `sqrt` and the ladder's make-up there. Nothing per sample or per block
changes; the Task 5 bench ("ladders switching top" and the three other RES 20 cases) is not
expected to move and should be run once on the implementation as Task 5 did.

## 7. Files

- Measurements: the sweep CSVs were written to the session scratchpad and are reproduced by
  the branch's `FilterHandoverSweepTests` (`sweep`, with `GROOVY_HANDOVER_FREQS=60,110,220,
  440,880,1760,5000 GROOVY_HANDOVER_RES=12,15,16.5,16.6,16.8,17,17.3,17.6,18.5,20
  GROOVY_HANDOVER_WINPERIOD=1`) on each build, and `diodeRingUp`. The constant-limit and
  candidate sweeps need the explore hook (section 1.1), which was not committed; the design
  lists what the implementation's tests must measure instead.
- `Tests/GroovyBoxTests/FilterHandoverSweepTests.swift`: `diodeRingUp` (this round),
  `measure` (unchanged).
- Design: `docs/plans/2026-10-31-diode-seed-limit-design.md`.
