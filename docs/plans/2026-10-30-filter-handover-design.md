# Filter MODEL handovers -- Design

**Date:** 2026-10-30
**Status:** approved 2026-10-30 (user; every recommendation taken, see Decisions). Plan: `docs/plans/2026-10-30-filter-handover-plan.md`. Implemented 2026-10-31 on `fix/filter-handovers` (Results below), awaiting the user's listening check; nobody has listened.
**Branch:** `fix/filter-handovers` (from `main` at `7a1ca81`)
**Source:** the three open handover items on TODO.md after the 2026-10-28 ladder seed cap
(SVF -> LADDER dips to -52 dB at 110 Hz RES 18.5, CLIP -> LADDER dips of -23 to -34 dB at
110 Hz RES 17, LADDER NOTCH ring-up overshoots to +6.78 dB), widened to the whole handover
matrix.
**Research:** `docs/plans/2026-10-30-filter-handover-research.md` (the sweep, section 2; the
diagnosis per class, 3; approaches, 4; prototypes, 6).
**Related:** `docs/engines/FILTERS.md` (Switching; Seeding and clearing on switches; Seed
cap), `docs/plans/2026-10-19-scream-filter-design.md` (the seeding rules).

## Why

The research measured every ordered MODEL handover (SVF / LADDER / CLIP / DIODE, every TYPE
and SLOPE, 60-5000 Hz, RES 12-20, free ring and a drum loop: 5760 handovers) and found:

1. The two large TODO dip classes are the test, not the filter: the source (SVF 24 at RES
   18.5, CLIP at RES 17, at 110 Hz) is 25-50 dB under its eventual level when the switch
   lands, the handover is seamless, and the ladder then sings up from the inherited level at
   its own rate. 704 of the 770 free-ring misses are sources that are silent or still ringing
   up; the bars compare against a level the source never had.
2. Of the 66 misses with both sides stationary, two mechanisms account for the ones that are
   not near-threshold relaxation: the exchanged (lp, bp) pair carries the LP 24 phase, and
   the tap outputs of the four engines sit at different fixed phases relative to it (the
   ladder's HP 24 in phase with its LP, the SVF's HP in antiphase; the ladder's 12 dB taps a
   quarter period off; DIODE 24's HP at -68 degrees), so LADDER <-> SVF HP 24 is a 180
   degree crossfade through a null; and CLIP and DIODE have no free-ring cap, so a seed from a
   louder engine starts them over their limit cycle and the DIODE at RES 17 takes 200 ms to
   settle, leaking its fundamental through NOTCH at -18.5 dBFS (LADDER -> DIODE NOTCH 12
   +21.4 dB over its steady residue).
3. A genuine blow-up: a seed into DIODE from an SVF or CLIP whose state holds a kick body
   (below or just over the oscillation point, under a loop) reaches +27.5 dBFS for 15 ms on
   DIODE NOTCH 12 at 60 Hz. `DiodeState::seed` puts about 8 x the pair into the first stage.
4. Equal-power weights are wrong for phase-locked rings (+3 dB on every matched pair);
   longer fades were already rejected on CPU and do nothing for relaxation.

The prototypes for 2 and 3 take the stationary free-ring misses from 66 to 40 (37 with
period-long dip windows; no non-NOTCH peak miss above +0.57 dB, from +3.90), the loop
blow-ups from 22 to 0, the loop peaks over +1 dB at RES
17-20 from 32 to 12 (worst +26.7 -> +2.96 dB), leave every steady render bit-identical, and
add nothing per sample.

## Decisions (user, 2026-10-30)

1. **A and B are adopted**: the tap-phase rotation and the CLIP / DIODE free-ring caps.
   Seed-time changes only; every pin holds. The one narrow regression (DIODE -> LADDER HP 24
   at 110 Hz RES 17: dip -3.74 -> -4.57 dB, a seed-distribution transient the rotation
   exposes) is accepted and belongs to decision 4.
2. **Below the oscillation point the DIODE seed is ceilinged (0.1 in y4 units), not
   cleared.** Both remove every blow-up; clearing raised the RES 12 / 15 input-driven loop
   dips from 53 to 64, the ceiling keeps them at 53.
3. **The handover bars change** as in C: stationary sources or the source's level at the
   switch, dip windows of at least one period, NOTCH and BP in absolute dBFS, a loop
   blow-up bar. The bars are corrected first, so A and B are measured against them.
4. **Near-threshold relaxation (RES 17-18.5 NOTCH leaks up to +7.4 dB, HP transients to
   -4.6 dB, 100-300 ms; 38 of the 40 remaining stationary misses) is a follow-up after
   listening**, pinned by absolute bars so it stays visible (research 5: seeding the
   nonlinear limit-cycle stage distribution per engine and k).
5. **No output-level / RMS-matched seeding.** The tap levels differ by up to 13 dB between
   engines for the same ring; matching them seeds the incoming engine off its limit cycle by
   design and moves the level change from the 4 ms fade to a 100-300 ms glide. The
   limit-cycle variant measured worse (research mode 67).
6. **The loop DIODE -> SVF HP 24 collapse at 110 Hz RES 17-17.6 (-20 dB for 20-30 ms at 40
   ms, research 3.7) stays open on TODO.md.** Not fixed by A or B; cause not isolated
   (candidates: the DIODE HP 24's 9-13 dB output excess over its LP pair, the SVF 24's
   unseeded first section carrying the kick-driven ring).

## What changes

### A. Tap-phase-matched seeding (`Filter.h`, `FilterChannel::seedTap`)

After the pair (lp, bp) is read from the outgoing tap and scaled by `amount`, rotate it so
the incoming tap's output leaves the fade in the outgoing tap's phase: with phi_T the phase
lead of tap T's output over its engine's pair at the resonance (table below), advance the
pair by theta = phi_from - phi_to:

    lp' = lp cos theta + bp sin theta
    bp' = bp cos theta - lp sin theta

(bp leads lp by a quarter period, so this is a phase advance of the ring.) The table, from
the linear prototypes (research 3.2; measured at the source within 3 degrees):

| Engine | LP | HP | BP | NOTCH |
|---|---|---|---|---|
| SVF 12 / 24 | 0 | 180 | +90 | 0 |
| LADDER 24 | 0 | 0 | 180 | 0 |
| LADDER 12 | +90 | -90 | 180 | 0 |
| CLIP 12 (k = kClip) | 0 | atan2(-c1 w0, -w0^2), c1 = 2 - (1 - beta) k, w0 = sqrt(1 + beta k) | +90 | 0 |
| CLIP 24 | 0 | CLIP 12's HP + 180 | 180 | 0 |
| DIODE 24 | 0 | atan2(-3, w_r) = -68.3 | 180 | 0 |
| DIODE 12 | atan2(1.5 w_r, 1 - 0.5 w_r^2) = +80.9 | 180 + atan2(5 w_r, 1 - w_r^2) = 274.1 | 90 + atan2(3 w_r, 1 - w_r^2) = 186.8 | 0 |

NOTCH taps carry no fundamental (the ring is handed over as is). Only CLIP's HP depends on
k (the oscTrim and type gains are positive reals and do not enter). The 12 dB ladder taps'
entries follow from P = 1 / (1 + s) at s = j: LP 12 = P^2 u = 2 bp, HP 12 = (1 - P)^2 u =
-2 bp, HP 24 = (1 - P)^4 u = P^4 u = lp, BP 24 = P^2 (1 - P)^2 u = -lp.

Cost: one `cos` / `sin` and at most one `atan2` per side per engine change. Nothing on the
steady path.

### B. Free-ring caps for CLIP and DIODE, and the below-threshold DIODE ceiling (`Filter.h`)

As the ladder's `ladderFreeRing` cap (2026-10-28): after the rotation, a seed into CLIP or
DIODE is capped at the engine's measured free-ring amplitude in the pair's units (phase
kept). Measured 2026-10-30 at 110 and 440 Hz (identical within 0.1 dB), peak amplitude from
the free-ring RMS of the pair's own tap:

| RES | 16.5 | 17 | 17.6 | 18.5 | 20 |
|---|---|---|---|---|---|
| CLIP (LP 12 output units; CLIP 24 pairs: / sqrt 2) | 0 | 0.076 | 0.170 | 0.328 | 0.662 |
| DIODE (y4 state units) | 0 | 0.076 | 0.172 | 0.320 | 0.582 |

Implementation choice (open to the implementer): a fit in k like `ladderFreeRing` (the
research prototype interpolated the table on RES, which is what `seedTap` has at hand as
`res`), measured at the engine's `screamFeedback` k so the cap follows the knob exactly.

Below the oscillation point (RES < 16.5, where the free ring is 0 and the cap is off) the
DIODE's seed pair is ceilinged at 0.1 in y4 units (the table's DIODE free ring at RES 17.15).
This is the blow-up guard: `DiodeState::seed` scales the pair by up to 8 x into its first
stage, and a kick body in the source's state (not a ring) then clips the stages and the
NOTCH 12 mix sums the result at +27.5 dBFS. The ceiling leaves input-driven switches at RES
12-15 as smooth as today (loop dips 53 in both) and removes all 22 blow-ups. The ladder's and
CLIP's seeds stay uncapped below the oscillation point (they read 1.00 / 1.14 on the same
schedule, the loop's own peaks).

Amended in the final fix wave (2026-10-31, Results "B2"): above RES 16.5 the ceiling does
not step to the free ring (0.015 at RES 16.6) but tapers, linear in RES, from 0.1 at 16.5
to 0.084 at 17, and the DIODE limit is the larger of the taper and the free ring (they
cross at RES 17.042). The step made loop dips into DIODE HP up to 19 dB deeper than shipped
in the band RES 16.6-17.

### C. Test bars (`ScreamFilterTests`, `LadderFilterTests`, `FilterHandoverSweepTests`)

- **Stationary sources only, or the source's level at the switch.** The oscillating-handover
  tests keep RES 20, where every engine rings within 3 s at 440 Hz. Any new bar below RES 20
  or at 110 Hz must either render the source to steady (the SVF 24 at RES 18.5 needs about
  5 s at 440 Hz and 20 s at 110 Hz; below RES 18.5 the SVF never oscillates, its damping is
  positive) or measure the dip against the source's RMS in the 0.5 s before the switch.
- **Dip windows of at least one period of FREQ** (10 ms is 0.6 of a 60 Hz period and reads
  -6 to +2 dB with its position; 5 of the 8 stationary dips in the sweep were that).
- **NOTCH and BP in absolute terms.** Their steady output is a harmonic residue 20-60 dB
  under the ring, so "+21 dB over the steady peak" was a -18.5 dBFS tone. Bar: the
  post-switch peak at most max(larger steady peak + 1 dB, -20 dBFS) on NOTCH and BP, or a
  separate dBFS bar per RES.
- **A loop bar.** `screamModelSwitchWhileOscillating`-style schedules on
  `ScreamFilterTests.loop` offset so the switch lands between hits, RES 12 / 15 / 17 / 18.5
  / 20, 60 and 110 Hz, every ordered pair into DIODE (the blow-up class) and the DIODE -> SVF
  HP 24 case: no post-switch peak over 1.5 x the larger steady peak, and once 3.7 is
  understood an aligned-dip bar.
- Keep the two existing bars at 440 Hz RES 20 (they read +0.75 / -0.10 dB after A + B,
  from +0.75 / -2.02).
- The diagnostic sweep stays disabled (environment-gated) and documented in
  `docs/testing.md`.

### What does not change

- Every steady render: A and B act in `seedTap` only. `bitIdentity`, `driveZeroPinned`,
  `ladderBitIdentity`, `clipPin`, `diodePin` hold (research 6.1: the four filter suites pass
  with the prototype on).
- The fade: raised-cosine equal-gain, 192 samples, nested retargeting. Equal-power weights
  measured 355-531 stationary misses against 66; a 512 fade helps (46 -> 33) at a CPU cost
  already measured over the gate (`FILTERS.md` Scream CPU).
- The ladder's own seed cap, `ladderRingDc` and the seeded output high-pass.
- Ring-ups from a quiet or silent source: the incoming engine sings up from the inherited
  level at its own rate. This is correct and stays; only the bars change.
- The seeding amount law (0 at RES 10 to 1 at RES 16.5) and the shelf seeds.

## CPU budget and how to meet it

A and B run once per engine change per side (two sides): about 20 flops, one `sqrt`, one
`cos` / `sin` pair and at most one `atan2`. Per sample and per block nothing is added (the
prototype's per-block mode copy and its branches do not ship). The release bench on the four
RES 20 cases (research 6.2, one run each): "screams switching top" 16.52 / 21.17 / 24.67 %
(mean / p99 / max) shipped against 16.84 / 22.17 / 25.60 % with the prototype, "ladders
switching top" 15.16 / 20.22 / 23.17 against 15.14 / 20.83 / 23.89, and the two non-switching
"all ... top" cases move by the same +0.3-0.4 points of mean: inside the documented
run-to-run spread (24.7-26.4 % max on "screams switching top"). The gate stays 25 % max and
its known marginal case stays marginal; nothing in this design changes the per-sample work.

## Compatibility

- Presets and sessions: no parameter, key or format changes.
- Sound: a MODEL / VOICE / SVF-SLOPE change at RES 10 and above starts the incoming engine
  in a different phase (A) and, for CLIP and DIODE above RES 16.5 or into DIODE below it, at a
  lower level (B) than today. Handovers at RES 10 and below are untouched (amount 0; the
  rotation of a zero pair is zero).
- Pins: none move. The oscillating-handover test values change (recorded in `FILTERS.md`).
- Export (`StreamedExport`): the same C++, the same behaviour offline.

## Acceptance targets

### Existing bars that must keep holding

Everything in `ScreamFilterTests`, `LadderFilterTests`, `FilterIntegrationTests`,
`FilterBankTests` as they stand (139 tests), the five pins, `AudioThreadSafetyTests` (no
allocation: the table is constants and arithmetic), the release bench gate.

### New bars

| Bar | Measured with the prototype (mode 35) | Target |
|---|---|---|
| `screamModelSwitchWhileOscillating`, 96 pairs, 440 Hz RES 20 | peak +0.75 dB, dip -0.10 dB | +1 / -3 (unchanged), record the values |
| LADDER -> SVF HP 24 at 110 Hz RES 20 (the 180 degree case) | dip -1.81 dB (was -3.53) | > -3 |
| SVF -> LADDER LP 12 at 440 Hz RES 20 (the quarter-period case) | dip -0.10 dB (was -2.02) | > -1 |
| LADDER -> DIODE HP 12 / 24 at 110 Hz RES 17 | peak +0.02 dB (was +3.90) | <= +1 |
| LADDER -> DIODE NOTCH 12 at 110 Hz RES 17 | peak +0.00 dB (was +21.4) | <= +1 |
| Loop blow-up bar: every pair into DIODE at 60 and 110 Hz, RES 12 / 15 / 17 / 18.5 / 20, switch between hits | no peak over 1.5 x the larger steady peak (was 23.7 absolute) | 1.5 x |
| DIODE -> CLIP BP 24 at 110 Hz RES 17 (the CLIP 24 cap at the clean section's level) | peak -0.18 dB (was +2.16) | <= +1 |
| Stationary free-ring sweep (diagnostic record, not a test): misses with period windows | 37 of 1172 (was 61): 35 NOTCH relaxation peaks at RES 17-18.5 (worst +7.4), 2 HP dips (-4.6) | record |

## Non-goals

- Seeding the nonlinear limit-cycle stage distribution (Decision 4).
- Output-level matching (Decision 5).
- Fade length, fade shape, parallel running, holding the outgoing engine.
- The SVF's slow ring-up at RES 18.5 (seconds at 110 Hz) and its silence below: a RES-law
  question, not a handover one. Noted for the user: the SVF only self-oscillates from RES
  18.5, the ladder from 17, CLIP and DIODE from 16.5.

## Listening checks (user)

- A MODEL cycle SVF -> LADDER -> CLIP -> DIODE -> SVF on a free ring at RES 20, 110 Hz, each
  TYPE at 24 dB: no tick on the HP 24 steps (the 180 degree case), no bump into DIODE.
- The same at RES 17 on NOTCH: the DIODE and ladder NOTCH blooms (relaxation, Decision
  4): audible or not on a bare track, under the loop.
- The kick loop at FREQ 60, RES 15, DIODE NOTCH 12, switching SVF -> DIODE: no click (the
  blow-up).
- DIODE -> SVF HP 24 at 110 Hz RES 17.6 under the loop (Decision 6).

## Docs

`docs/engines/FILTERS.md` (Switching: the phase table and the scream caps, the bar
changes; Seeding and clearing on switches; the test tables), `docs/testing.md` (the
diagnostic suite), `TODO.md` (close the three items, add 4 and 6), `README.md` only if the
oscillation-start RES per model is worth a line.

## Results (implemented 2026-10-31)

Status: implemented, awaiting the user's listening check. Nobody has listened; every
figure below is measured by test or sweep. Commits `f7a99ca`..`da45c23` on
`fix/filter-handovers`, and the final fix wave (`cbc7388`..; B2 below). Baselines are named
per figure: "shipped" is `main` at `a198c40` (the DSP before this branch, measured with this
branch's harness), "Task 3" is `5ff2672` (rotation, no caps), "branch" is `9cb1e36` (caps
with the stepped DIODE ceiling), "final" is the tapered ceiling. Seed-time only: the five pins (`bitIdentity`, `driveZeroPinned`,
`ladderBitIdentity`, `clipPin`, `diodePin`) are unchanged; no param, preset or session
change.

### Reclassified

The two large "dropout" items on TODO.md (SVF -> LADDER at -52 dB, CLIP -> LADDER at
-23..-34 dB) were test artefacts: sources still ringing up at the switch, not dropouts.
The bars now measure against the source's own level (`handoverBars`).

### C. Bars (Tasks 1-2)

Peak against the larger steady post-switch peak, floored at -20 dBFS for new bars
(`peakFloor`, 0 on the pre-existing ones, which a floor would loosen by 3-15 dB); dip over
windows of at least one period of FREQ against the quieter of the source's pre-switch level
and the destination's steady level; an `Issue` if the source is not stationary. Existing
tests unchanged to under 0.002 dB. A pure 60 Hz sine reads -0.59 dB in a 10 ms window, a
20 Hz one -6.14.

### A. Tap-phase rotation (Task 3)

| Case | Before | After |
|---|---|---|
| LADDER -> SVF HP 24, 110 Hz RES 20 (peak / dip dB) | -1.94 / -3.53 | -1.37 / -1.81 |
| LADDER -> SVF HP 24, 60 Hz RES 20 (period window) | -2.06 / -2.63 | -2.06 / -1.87 |
| SVF -> LADDER LP 12, 440 Hz RES 20 | 0.00 / -2.02 | 0.00 / -0.10 |
| `screamModelSwitchWhileOscillating`, 96 pairs worst | +0.75 / -2.02 | +0.75 / -1.16 (HP 24 LADDER -> SVF) |
| `ladderHpSeededHandoverKick` HP 24 / LP 24 | -2.57 / -2.41 | -1.90 / -2.41 |

Free-ring sweep (1172 stationary pairs): misses 66 (shipped, the research's 10 ms windows) -> 63 (research mode 1 reproduced:
63, worst dip -4.57 DIODE -> LADDER HP 24, 110 Hz RES 17). The 180 degree class is
narrowed, not closed (its 440 Hz sibling reads -1.16, not 0). The rotation alone added
three loop bursts into DIODE HP 12 at 60 Hz RES 15 / 17 (up to 1.84 x steady), covered by B.

### B. Caps and the DIODE ceiling (Task 4)

`diodeSeedBlowUp` (red before): worst 23.68 against a 1.09 steady peak (SVF -> DIODE NOTCH
12, RES 17), after 1.0005 x (branch; 1.0011 x in the final build, with RES 16.8 added). `diodeSeedCapped` HP 12 / 24 +3.90 / +3.40 -> +0.02 / +0.04 dB;
`clip24SeedCap` +2.16 without the / sqrt 2, -0.18 / -2.20 with it. Sweep, period windows:

| | Shipped (`a198c40`) | Task 3 | Branch (`9cb1e36`) | Final (taper) |
|---|---|---|---|---|
| Stationary free-ring misses (of 1172) | 61 | 60 | 37 | 43 |
| Peaks > +1 | 58 (worst +21.39 LADDER -> DIODE NOTCH 12, 110 Hz RES 17) | 58 | 35 (all NOTCH, RES 17-20; worst +7.42 CLIP -> DIODE NOTCH 12, 60 Hz RES 18.5) | 41 (the 35, plus 6 LADDER -> DIODE NOTCH at RES 17 that read +2.4...+6.2 re a 0.010 steady peak, -13.7 or lower against the -20 dBFS floor) |
| Dips < -3 | 3 | 2 | 2 (DIODE -> LADDER HP 24 / 12, 110 Hz RES 17: -4.57 / -4.27; shipped -3.74 / -4.28) | 2 (the same) |
| Loop blow-ups | 22 | 23 | 0 | 0 |
| Loop peaks > +1 dB | 64 | 67 | 16 (worst +3.81 SVF -> LADDER BP 24, 60 Hz RES 15) | 16 |
| Loop dips < -3 dB under the quieter steady render | 157 | | 145 | 145 |

Grid: every ordered pair, type and slope, 60 / 110 / 440 / 1760 / 5000 Hz, RES 12 / 15 / 17 /
17.6 / 18.5 / 20, period windows (`GROOVY_HANDOVER_WINPERIOD=1`), re-run 2026-10-31 on all
three builds (the Task 3 column is Task 4's report). The shipped column replaces the
research's 66 / 22, which used 10 ms windows.

DIODE ceiling curvature, 96 input-driven cases at RES 12-15: 0.49-1.20 x the unceilinged
value; worst LP into DIODE 2.43 x (CLIP 12 LP -> DIODE, RES 15), all LP cases under 3 x;
`screamSwitchSmooth` RES 6 / 14 worst 2.56 x.

Cost of B, against shipped `a198c40` (corrected 2026-10-31; the first version compared
some rows against Task 3 and counted steady level differences as dips). Under the loop the
capped seed arrives at the engine's free ring, quieter than a loud source. Two dip metrics,
both time-aligned per 10 ms window: re the louder steady render ("aligned", which also
reads a steady level difference between the engines as a dip) and re the quieter ("under
both", the design's -3 dB bar in time-aligned form). Shipped / branch / final:

| Case (loop) | Aligned | Under both |
|---|---|---|
| LADDER -> DIODE HP 12, 110 Hz RES 17.6 | -12.95 / -12.53 / -12.53 | -11.82 / -11.40 / -11.40 |
| LADDER -> DIODE HP 12, 110 Hz RES 17 | -5.13 / -11.08 / -9.41 | 0.00 / -1.56 / -1.95 |
| SVF -> DIODE HP 12, 110 Hz RES 15 | -23.78 / -24.17 / -24.17 | -18.32 / -15.04 / -15.04 |
| CLIP -> DIODE HP 24, 440 Hz RES 17 | -5.10 / -4.73 / -3.58 | +0.21 / +0.86 / +0.87 |
| SVF -> DIODE HP 24, 440 Hz RES 17 | -3.70 / -8.82 / -14.19 | -0.57 / -8.03 / -14.05 |

So: RES 17.6 and RES 15 are not regressions against shipped on these rows (the "-5.90 ->
-12.53" and "-18.31 -> -24.17" of the first version were against Task 3); the review's DIODE
HP rows at RES 17.3 and up read as shipped within 0.5 dB, but elsewhere in the band sweep
(B2) seven handovers at RES 16.5 and 17.1-17.6 dip more than 3 dB deeper than shipped, all
10-33 ms long, branch and final alike: worst SVF -> DIODE BP 24 at 110 Hz RES 17.6 -3.24 ->
-12.23 under both, SVF -> DIODE BP 12 there -10.08 -> -15.39, CLIP -> DIODE HP 24 at 440 Hz
RES 16.5 -0.21 -> -7.58; RES 17 into DIODE HP is deeper on the aligned metric (LADDER HP 12 about 4 dB in
the final build) and, at 440 Hz, SVF -> DIODE HP 24 is 13.5 dB deeper under both. The
"three net new dips" count of the first version is withdrawn: on the aligned metric 2059 of
the loop handovers read under -3 on shipped and 2063 on the branch, nearly all of them
steady level differences; under both, 157 shipped, 145 branch, 145 final. The band RES
16.6-17, which the first grid skipped, is in B2.

### B2. The tapered DIODE ceiling (final fix wave, 2026-10-31)

The final review found the DIODE limit stepping from the 0.1 ceiling (RES <= 16.5) to the
free ring (0.015 at RES 16.6, 0.046 at 16.8): the loop dips into DIODE HP just above the
oscillation point were the deepest of the change (LADDER -> DIODE HP 12, 110 Hz RES 16.6:
aligned -3.3 shipped, -22.0 branch, for 70 ms). The limit is now `max(free ring, 0.1 -
0.032 (RES - 16.5))` above RES 16.5: 0.1 at 16.5, 0.084 at 17, crossing the free ring at
RES 17.042 (0.0827); above that the free ring alone binds, so RES 17.1 and up and RES 16.5
and below are unchanged (the five pins and the seed-path fingerprints did not move).

How it was chosen. A constant limit L above RES 16.5 (sweep, L = 0.02 ... 0.1) showed the
conflict: the 110 Hz loop dips into DIODE HP come within 3 dB of shipped only for L near
0.1 at RES 16.6-16.9 (L 0.08: -3.86 SVF -> HP 24, bar -3.12), while `diodeSeedCapped` at RES
17 allows at most about 0.0855 (L 0.085 +0.89 dB, 0.09 +1.34, 0.1 +2.13; bar +1) and the
SVF -> DIODE HP 24 dip there needs at least about 0.082 (0.08 -4.22, 0.085 -3.58; bar
-4.03). So the limit at RES 17 must sit in 0.082-0.0855, and near 0.1 below 16.9. Linear in
RES and linear in log level differ by under 0.1 dB over that 1.5 dB range; linear in RES
read 0.02-0.04 dB better on the band test's margins and was kept. The end point 0.084
balances the two narrowest margins: band test 0.15 dB (RES 16.9, SVF -> HP 24 -3.20 against
-3.35), `diodeSeedCapped` 0.20 dB (HP 12 +0.80).

Tests: `diodeSeedBandDips` (new; red on `9cb1e36` with 17 issues at RES 16.6-17.0) bars the
loop dip into DIODE HP 12 / 24 at 110 Hz from SVF / CLIP / LADDER at RES 16.6 ... 17.3
(step 0.1) at shipped's per-case dip minus 3 dB, on the "under both" metric. The design's
own -3 dB bar is not reachable: RES 17.2 / 17.3 sit on the free-ring cap (LADDER -> DIODE HP
24 -3.63 / -4.80), which `diodeSeedCapped` holds. `diodeSeedBlowUp` gains RES 16.8 (inside
the taper): worst 1.0011 x (LADDER -> DIODE HP 12, RES 16.8). `diodeSeedCapped` HP 12 / 24
+0.80 / +0.74 dB (branch +0.02 / +0.04), NOTCH 12 / 24 -13.7 / -13.9 against the floor.
`clip24SeedCap` -0.18 / -2.20 (unchanged).

The band (RES 16.5-17.6; SVF / CLIP / LADDER into DIODE, every type and slope at 60 / 110 /
440 Hz: 72 loop and 72 free-ring handovers per RES). Loop: the worst dip under both steady
renders, and how many handovers dip more than 3 dB deeper than shipped. Free ring: the
worst peak over the larger steady peak floored at -20 dBFS, and how many exceed +1 dB.
Shipped / branch / final:

| RES | Loop worst dip | Loop, > 3 dB deeper than shipped | Free worst peak | Free peaks > +1 |
|---|---|---|---|---|
| 16.5 | -9.7 / -7.6 / -7.6 | 0 / 1 / 1 | under the floor | 0 / 0 / 0 |
| 16.6 | -9.5 / **-19.3** / -2.4 | 0 / 13 / 0 | +11.8 / 0.0 / **+11.8** | 2 / 0 / 2 |
| 16.7 | -10.2 / -18.0 / -6.0 | 0 / 15 / 3 | +8.0 / +5.1 / +8.0 | 4 / 2 / 4 |
| 16.8 | -15.3 / -16.8 / **-18.4** | 0 / 8 / 5 | +7.5 / +1.0 / +6.4 | 4 / 0 / 4 |
| 16.9 | -10.4 / -7.1 / -8.0 | 0 / 4 / 0 | +7.8 / +7.8 / +7.8 | 9 / 3 / 7 |
| 17.0 | -9.0 / -8.0 / **-14.1** | 0 / 4 / 3 | +3.9 / +0.1 / +0.8 | 6 / 0 / 0 |
| 17.1 | -8.0 / -7.2 / -7.2 | 0 / 1 / 1 | +3.0 / +0.2 / +0.2 | 8 / 0 / 0 |
| 17.3 | -8.9 / -4.8 / -4.8 | 0 / 1 / 1 | +2.6 / +0.3 / +0.3 | 6 / 0 / 0 |
| 17.6 | -13.9 / -15.4 / -15.4 | 0 / 4 / 4 | +0.7 / +0.6 / +0.6 | 0 / 0 / 0 |

The review's rows (110 Hz loop, aligned dip, shipped / branch / final): LADDER -> DIODE HP
12 at RES 16.6 -3.3 / -22.0 / -6.4, 16.8 -3.7 / -21.7 / -7.8, 17 -5.1 / -11.1 / -9.4; CLIP ->
DIODE HP 24 at 16.6 -9.6 / -20.7 / -9.6, 16.8 -10.6 / -27.3 / -10.6; SVF -> DIODE HP 24 at
16.6 -10.4 / -23.8 / -10.4; SVF -> DIODE HP 12 at 16.6 -10.2 / -17.3 / -10.2; LADDER -> DIODE
HP 24 at 16.6 -3.8 / -11.7 / -3.8. (The LADDER -> HP 12 aligned figures stay 3-4 dB under
shipped because the output reaches the quieter DIODE level sooner; under both it reads
-0.0 ... -1.95.)

What the taper costs, against the branch:
- Free ring, LADDER -> DIODE HP 12 / 24 at RES 16.6-16.9 overshoot again, close to shipped:
  440 Hz RES 16.6 +11.8 dB (0.52 against a 0.13 steady peak; shipped +11.8, branch -0.05),
  110 Hz RES 16.8 +6.4 / +6.1 (shipped +7.5 / +7.4, branch +1.0). Every limit that meets the
  loop bar at RES 16.6-16.9 brings these back: even a constant 0.03, far under what the
  loop bar needs, reads +5.5 dB for the worst free-ring peak at RES 16.6. No test bars the free ring between RES 16.5 and
  17.
- Loop at 440 Hz: a larger seed deepens some dips there, against shipped and branch: CLIP ->
  DIODE BP 24 at RES 16.8 -2.07 / -6.54 / -18.36 dB (140 ms), SVF -> DIODE HP 12 at 16.8
  -5.60 / -7.42 / -13.30 (80 ms), SVF -> DIODE HP 24 at RES 17 -0.57 / -8.03 / -14.05 (20 ms).
  In the band RES 16.6-17.0 the count deeper than shipped by 3 dB falls from 44 (branch) to 11
  (final), but the worst of them is deeper.

### B3. The FREQ-aware DIODE limit (2026-10-31)

Spec `2026-10-31-diode-seed-limit-design.md`, research `2026-10-31-diode-seed-limit-research.md`,
plan `2026-10-31-diode-seed-limit-plan.md`. B2's limit depended on RES alone and was tuned
at 110 Hz; over the whole grid it deepened 440 / 880 Hz loop dips below both shipped and the
branch and brought back the free-ring LADDER -> DIODE HP burst at RES 16.6. Two changes, both
inside `seedTap` (seed time only), tests first (`a89dace`, red):

1. `eed3f74`: the DIODE limit is `max(diodeFreeRing(RES), taper(RES) * min(1, 150 / hz), 0.01)`,
   `hz = exp(double(logHz))`; CLIP unchanged. Below 150 Hz the factor is exactly 1 (at 150 Hz up to rounding of `exp(log)`), so
   a seed there is bit-identical to B2 (`diodeSeedLowFreqPin`, recorded before the change).
2. `48e11f1`: the seed into DIODE is not rotated at and below RES 16.5 (`th = 0` when
   `te == kEngineDiode && !(res > 16.5)`); rotated from RES 16.6 as before.

Audible grid cells (min of source and destination level at or above -40 dBFS; 1822 of them,
FREQ 60 / 110 / 220 / 440 / 880 / 1760 / 5000, RES 12 ... 20, every type and slope, free
ring and loop) failing any bar (peak above +1 dB floored, loop blow-up above 1.5 x, dip more
than 3 dB deeper than shipped `a198c40`). Shipped main / branch (B2, `336b202`) / the law
(`eed3f74`) / the law with the unrotated rule (`48e11f1`). The law and law + rule columns are
the per-row counts of the Task 2 and Task 3 grid runs (identical to the research's `rec` and
`rec+nr`); every row not listed is 0 on all four.

| FREQ | RES | n | main | branch | law | law + rule |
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
| 440 | 16.5 / 16.6 / 16.8 / 17 / 17.3 | 18 / 18 / 26 / 26 / 26 | 2 / 2 / 2 / 2 / 0 | 2 / 1 / 4 / 1 / 1 | 1 / 1 / 0 / 1 / 1 | 0 / 1 / 0 / 1 / 1 |
| 880 | 16.6 / 16.8 / 17 | 22 / 26 / 26 | 2 / 2 / 2 | 2 / 4 / 0 | 0 / 1 / 0 | 0 / 1 / 0 |
| 1760 | 16.6 / 16.8 / 17 | 22 / 26 / 26 | 2 / 2 / 2 | 2 / 2 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |
| 5000 | 16.6 / 16.8 | 25 / 26 | 3 / 2 | 2 / 2 | 1 / 0 | 1 / 0 |
| 5000 | 17.6 | 28 | 1 | 0 | 0 | 0 |
| all | | 1822 | 161 | 57 | 41 | 37 |

Worst cells, audible (Task 2 and 3 compare runs): worst loop dip against main, branch -13.5 dB
(raw dip -14.1 dB under both steady renders, main -0.6; 20 ms, SVF -> DIODE HP 24 at 440 Hz RES 17), law -11.0 (CLIP -> DIODE BP 12 at 110 Hz
RES 15, 40 ms), law + rule -8.3 (CLIP -> DIODE HP 24 at 110 Hz RES 15, 20 ms); worst floored
peak +7.4 dB (free CLIP -> DIODE NOTCH 12 at 60 Hz RES 18.5; main +7.8); worst loop blow-up
1.18 x (SVF -> DIODE HP 24 at 440 Hz RES 16.6; main 30.79 x at 60 Hz RES 16.5, branch 1.13 x).

Test readings (red on the branch before, green after; `-40 dBFS` floor asserted per case):
- `diodeSeedFreqBand`: red 440 Hz RES 16.5 CLIP -> HP 24 dip -7.58 (bar -3.21); 440 Hz RES 16.8 SVF
  -> HP 12 -13.30 and CLIP -> HP 12 -10.63 (bar -8.6); 880 Hz RES 16.8 CLIP -> HP 24 peak
  +1.06. Green: tightest dip 440 Hz RES 16.6 SVF -> HP 12 -2.71 (bar -3.36), tightest peak 440 Hz
  RES 16.8 LADDER -> HP 12 +0.87; 440 Hz RES 16.5 CLIP -> HP 24 -0.47; 440 Hz RES 16.8 SVF /
  CLIP -> HP 12 -7.42 / -5.69; 880 Hz RES 16.8 CLIP -> HP 24 peak -0.70.
- `diodeSeedFreeRingBand`: red 880 Hz RES 16.6 +11.19 / +11.07 (HP 12 / 24), 1760 Hz RES 16.6
  +10.23 / +10.13, 440 Hz RES 16.8 +4.81 / +4.73, 880 Hz RES 16.8 +4.24 / +4.04, 1760 Hz RES 16.8
  +3.24 / +3.16; green: 880 Hz RES 16.6 +0.43 / +0.32, 440 Hz RES 16.8 +0.00. The cell 440 Hz RES
  16.6 is outside the list (below the floor): LADDER -> DIODE HP 12 / 24 there reads +6.3 / +6.1
  (main +11.8 / +11.5), because the DIODE barely rings in 6 s; it is on the listening checklist.
- `diodeSeedUnrotatedBelowOsc` (Task 3): red on six cases, RES 12 SVF -> HP 12 -10.45 (bar -10.31),
  CLIP -> HP 12 -13.16 (-5.91), SVF -> HP 24 -3.53 (-3.10), RES 15 CLIP -> HP 12 -7.45 (-3.94),
  CLIP -> BP 12 -11.01 (-3.01), SVF -> BP 24 -7.15 (-3.00); green; quietest case -32.0 dBFS.
  `diodeSeedFreqBand` 440 Hz RES 16.5 loop SVF -> HP 24 floored peak +1.37 -> +0.58 (main +0.67),
  so its exclusion was dropped.
- `diodeSeedTopFreqFinite` (19 kHz, RES 16.5 / 16.8): worst 1.05 x the larger steady peak (bound
  1.5), green before and after. The floor binds at RES 16.5 here (and at every lower RES from about 1.5 kHz up); at RES 16.8 the free ring does.
- `diodeSeedBlowUp` worst peak over the larger steady peak per RES 12 / 15 / 16.5 / 16.8 / 17:
  0.958 / 0.997 / 1.0004 / 1.0011 / 1.0004. `screamSwitchSmooth` RES 14 (bar 3), combined
  1.77 -> 1.43 (MODEL 2.56 / 1.38, VOICE 1.96 / 1.44, TYPE 1.77 / 1.59 / 1.89 / 2.17). All pins
  unchanged (`diodeSeedLowFreqPin`, `handoverSeedPathPins`, the five bit-identity pins).

Cost against shipped `a198c40` that remains (the 37 cells of law + rule, 22 free-ring and 15 loop;
`dipQuietDb`, shipped main in brackets):
- Free ring, 22 cells, 18 of which are shipped's own NOTCH relaxation into DIODE at RES 17.6-20, 60-220
  Hz (worst CLIP -> NOTCH 12 at 60 Hz RES 18.5 +7.4, main +7.8; LADDER -> NOTCH 24 at 110 Hz RES 20
  +3.3), and the four LADDER -> DIODE HP 12 / 24 cells at RES 16.8: 110 Hz +6.4 / +6.1 (main +7.5 /
  +7.4), 220 Hz +2.4 / +2.3 (main +6.2 / +5.9). These are the taper's price; the next lever is the
  tap-gain-matched seed (research 4).
- Loop, 15 cells: the rule's 60 Hz cost, SVF -> DIODE HP 24 at RES 12 / 15 / 16.5, one 17 ms window
  at -3.1 / -4.1 / -3.9 dB (main -0.0 / -0.6 / -0.4); CLIP -> DIODE HP 24 at 110 Hz RES 15 -8.3 for 20
  ms (main -0.0) and at 220 Hz RES 15 -8.3 for 10 ms; CLIP -> DIODE BP 24 at 110 Hz RES 15 -6.3 (20
  ms, main -0.0); SVF -> DIODE HP 24 at 440 Hz RES 17 / 17.3 -8.0 / -3.9 (main -0.6 / -0.0), at 880
  Hz RES 16.8 -10.0 (main -5.8) and its peak at 440 Hz RES 16.6 +1.5 (main +0.7, blow-up 1.18 x);
  CLIP -> DIODE HP 24 at 220 Hz RES 17.6 -6.3; CLIP -> DIODE NOTCH 12 at 110 Hz RES 17.6 -6.2; SVF ->
  DIODE NOTCH 24 at 60 Hz RES 17.6 -4.7 (33 ms) and at 220 Hz RES 18.5 -7.4; LADDER -> DIODE HP 12 at 5000
  Hz RES 16.6 +1.2 (main +1.1).

Where it does better than shipped: 161 audible failures become 37; the 440 / 880 / 1760 Hz free
and loop cells at RES 16.5-17 that B2 made worse (440 Hz RES 16.8 SVF -> DIODE HP 12 -13.3 -> -7.4,
shipped -5.6; 880 Hz RES 16.6 free LADDER -> DIODE HP 12 +11.2 -> +0.4; 440 Hz RES 16.6 +11.8 ->
+6.3) are inside or near the bars. Nobody has listened, so none of this is claimed to sound better.

CPU (this round, release bench, `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing
--filter StreamingBenchmark`, three runs of the four RES 20 cases; thread CPU mean / p99 / max %):

| Case | Shipped | Run 1 | Run 2 | Run 3 | Mean of 3 (shipped delta) |
|---|---|---|---|---|---|
| all screams top | 16.38 / 18.25 / 21.44 | 16.48 / 20.36 / 23.42 | 16.47 / 20.06 / 22.94 | 16.73 / 20.69 / 23.42 | 16.56 (+0.18) |
| screams switching top | 16.52 / 21.17 / 24.67 | 17.13 / 22.87 / 27.48 | 16.47 / 21.50 / 26.69 | 16.91 / 22.60 / 27.89 | 16.84 (+0.32) |
| all ladders top | 17.32 / 19.37 / 23.97 | 17.97 / 21.42 / 35.89 | 17.44 / 21.54 / 24.54 | 17.70 / 21.67 / 25.83 | 17.70 (+0.38) |
| ladders switching top | 15.16 / 20.22 / 23.17 | 15.20 / 21.01 / 26.14 | 14.74 / 20.65 / 26.37 | 15.12 / 21.37 / 25.13 | 15.02 (-0.14) |

Run 1 read two means above 0.5 point over shipped (screams switching +0.61, all ladders top
+0.65); "all ladders top" never seeds a handover, so that is machine noise, and runs 2 and 3
sit inside 0.5 point on all four (run 2 -0.42 to +0.12, run 3 -0.04 to +0.39). The max column is spike-driven as in B2: the
two switching cases read 25.1-27.9 against the 25 % gate on all three runs, and cases the change
does not touch tripped 25 % too (run 1: "all ladders" 38.39, "all ladders top" 35.89,
MetallicPartials heavy 31.43; run 2: "screams switching" 25.11; run 3: "all ladders top"
25.83). Not tuned; the change is seed-time only (one `exp` per side per MODEL change into
DIODE). Worth a check on device.

### CPU (Task 5)

Release bench, thread CPU mean / p99 / max %, shipped against two runs:

| Case | Shipped | Run 1 | Run 2 |
|---|---|---|---|
| all screams top | 16.38 / 18.25 / 21.44 | 16.77 / 19.51 / 23.47 | 16.77 / 19.61 / 26.94 |
| screams switching top | 16.52 / 21.17 / 24.67 | 16.87 / 22.25 / 25.91 | 16.83 / 22.23 / 38.84 |
| all ladders top | 17.32 / 19.37 / 23.97 | 17.76 / 20.41 / 23.96 | 17.61 / 20.57 / 23.24 |
| ladders switching top | 15.16 / 20.22 / 23.17 | 15.07 / 21.01 / 27.10 | 14.99 / 21.04 / 25.09 |

Means moved at most +0.44 point. The max column is spike-driven: "ladders switching top"
read 27.10 / 25.09 against 23.17 shipped (0.7 over the 25 % gate on one run), and cases the
change does not touch tripped the 25 % expectation in the same runs. Ruled acceptable on
means and p99; worth a check on device.

### Pre-existing, found on the way

BP alternation SVF / LADDER <-> DIODE at RES 12-15 reads 5-16 x the steady curvature with or
without the ceiling (29 cases over 3 x with it); no test covers it.

### Listening checklist (user, with `swift run`)

See TODO.md; it lists the switches below. Nobody has listened. The residual cells by name (the
37 of law + rule; 22 are shipped main's own):

- Switching into DIODE under the loop at 440-880 Hz, RES 16.5-17.3: the B2 deep dips are gone
  (440 Hz RES 16.8 CLIP -> DIODE BP 24 -18.4 and SVF -> HP 12 -13.3 -> -7.4, main -5.6); shallower dips
  remain, named below (SVF -> HP 24 at 440 Hz RES 17 -8.0, at 880 Hz RES 16.8 -10.0).
- Free ring LADDER -> DIODE HP 12 / 24: at 880-1760 Hz RES 16.6-16.8 no burst (+11.2 -> +0.4); at
  440 Hz RES 16.6, where the DIODE barely rings, +6.3 / +6.1 (main +11.8); at 110 / 220 Hz RES 16.8
  +6.4 / +6.1 and +2.4 / +2.3 (main +7.5 / +7.4, +6.2 / +5.9: the taper's price; next lever the
  tap-gain-matched seed, research 4).
- The rule's cost: SVF -> DIODE HP 24 at 60 Hz RES 12 / 15 / 16.5 under the loop, one 17 ms window
  at -3.1 / -4.1 / -3.9 dB (main -0.0 / -0.6 / -0.4); CLIP -> DIODE HP 24 at 110 Hz RES 15 -8.3 for
  20 ms (main -0.0) and at 220 Hz RES 15 -8.3 for 10 ms.
- The branch's remaining loop cells: CLIP -> DIODE BP 24 at 110 Hz RES 15 (-6.3, 20 ms); SVF -> DIODE
  HP 24 at 440 Hz RES 17 / 17.3 (-8.0 / -3.9, main -0.6 / -0.0), at 880 Hz RES 16.8 (-10.0, main
  -5.8), and its +1.5 dB peak at 440 Hz RES 16.6 (main +0.7); CLIP -> DIODE HP 24 at 220 Hz RES 17.6
  (-6.3); CLIP -> DIODE NOTCH 12 at 110 Hz RES 17.6 (-6.2); SVF -> DIODE NOTCH 24 at 60 Hz RES 17.6
  (-4.7, 33 ms) and at 220 Hz RES 18.5 (-7.4); LADDER -> DIODE HP 12 at 5000 Hz RES 16.6 (+1.2, main
  +1.1).
- Shipped main's own free-ring NOTCH relaxation into DIODE at RES 17.6-20, 60-220 Hz (18 cells:
  worst CLIP -> NOTCH 12 at 60 Hz RES 18.5 +7.4, main +7.8; LADDER -> NOTCH 24 at 110 Hz RES 20 +3.3).
- Switches into DIODE at RES 12-15: any dulling from the ceiling.
- Kept from before, not changed by this round: LADDER -> DIODE HP 12 at 110 Hz RES 17 under the loop: -9.4 dB aligned (shipped -5.1), -1.95 under both; DIODE -> LADDER HP 24 at 110 Hz RES 17 (-4.57 dB;
  shipped -3.74); LADDER <-> SVF HP 24 (formerly a 180 degree crossfade through silence); the CPU
  on device ("ladders switching top" max 25-27 % on the bench, spike-driven).
