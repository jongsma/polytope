# Scanned Noise first-publish latency: plan

Spec: `docs/plans/2026-12-12-perf-and-gate-design.md`, item C.

## Where the time goes

Baseline, release, `calibrationLatency` (worst of 9 per run), 2026-12-13 on
this branch's base: Scanned heavy drift (Pluck, phase 1 reuses the cached
scales) 17.2 / 42.0 ms at 1 / 4 notes; the same with the Noise exciter
90.1 / 115.5 ms. Scanned heavy renders a 1 s hit in about 4 ms, and almost
all of phase 1 is whole-hit renders:

| per param set (base, and drifted with drift) | renders |
|---|---|
| reference note C2 (gain and seed 0's pre-saturation RMS) | 1 |
| each playing note other than C2 | 1 each |
| seed scales: pre-saturation stats, seeds 1...3 | 3 |
| seed scales: refinement (target, then up to 2 per seed) | up to 7 |

With drift every row runs twice. The refinement is the bulk of the Noise
extra (up to 14 of 24 renders at 1 note). Without it a phase 1 is
`(2 + 3) x 2 = 10` renders at 1 note and `(5 + 3) x 2 = 16` at 4 notes.

## Approaches

1. **Coarse first publish, exact second (chosen first).** Phase 1 of a
   Noise setup keeps the first guess of `Calibration.scales`, the
   pre-saturation RMS ratio `pre[0] / pre[k]`, and skips the refinement;
   phase 2 (all 21 notes) is unchanged and computes the exact scales, so the
   final setup stays byte-identical to a one-shot calibration and the 0.5 dB
   level bar holds by construction. The earlier try (fix batch 0.9.2 (7))
   measured this guess at up to 3.0 dB off the exact scale across the Noise
   grid, which failed that batch's phase-1 bar; this spec puts the bar on
   the final publish.
2. **Rung 2, if rung 1 misses the latency bar:** compute the base and the
   drifted half of a setup on two threads (they are independent; the C
   calibration entries are setup functions on caller-owned state).
3. Rejected without a new try, from the 0.9.2 (7) measurements: a short
   calibration window with or without a correction (holds 0.5 dB only from
   about 0.8 s and saves about 6 %), a table keyed by the knobs (the Noise
   level moves up to 21.6 dB across `sc_nonlin`, jointly with brightness,
   masses and speed; a table would need a dense multi-dimensional grid and
   could not be shown to hold 0.5 dB, while rung 1 needs no table).

## The step between the stages

The seed scale (and the calibrated gain) are latched per voice at trigger
(`handleTrigger`); a later publish of the same base params changes no
sounding voice. So the phase-2 publish cannot step a voice's level: a hit
started under phase 1 renders bit-identically whether or not phase 2 lands
during it, and only hits triggered after it take the exact scale. That is
stronger than a ramp; a test proves it (below), and the Scanned
`StreamedSmoothing` checks stay green.

## Rulings

1. Coarse scales apply only in phase 1 (`notes != nil`), only for the shapes
   that do not reuse (`!reusesSeedScales`, i.e. Scanned Noise), and only
   when no `reuseScales` were passed. Phase 2 and `publishAll` are exact.
2. Coarse scales never enter the publisher's `scaleCache` (it feeds exact
   reuse): the cache write becomes `reuse == nil && !coarse`.
3. The level bar is the final publish: the exact `setup` is unchanged, so
   the existing level-match and byte-identity tests pin it. The coarse
   error is measured and printed (and bounded loosely so a regression
   shows), not held to 0.5 dB.
4. The Noise `calibrationLatency` cases are asserted at 50 ms (1 note) and
   70 ms (4 notes), with the case's existing spike-rerun rule.
5. If neither rung meets both latency bars after a fair try, no code stays:
   the As built below records the figures and only this plan is committed.

## Tests

- `CalibrationPriorityTests.noiseShapeRecalibratesScales` becomes: phase 1
  carries the coarse scales (equal to the pre-saturation ratio, and not the
  exact ones, so the test can tell), phase 2 is byte-identical to a one-shot
  setup, and nothing coarse is cached.
- `coarseScalesBounded`: the Noise grid of every continuous knob (defaults
  and heavy, drift 0.15), print the worst coarse error against the exact
  scale.
- `phaseTwoNeverStepsASoundingVoice`: a Scanned heavy Noise voice of seed
  k >= 1 triggered under the phase-1 setup, phase 2 published mid-hit: the
  hit is bit-identical to the same hit with no republish; a second hit after
  the publish takes the exact scale.
- Bench: assert the two Noise cases (50 / 70 ms), median of at least three
  runs reported.

## As built

Rung 1 alone met both bars but with little margin on this (loaded, load
average about 7) machine: release `calibrationLatency`, worst of 9 per run,
three runs: 1 note 45.2 (after a 74.2 spike rerun) / 46.0 / 45.0 ms, median
45.2; 4 notes 66.7 / 63.0 / 65.7 ms, median 65.7. An asserted gate that close
would flake, so rung 2 went in too (ruling 6).

Rung 1 + 2, three runs: 1 note 18.8 / 22.1 / 19.8 ms, median 19.8 (was
90.1); 4 notes 37.3 / 38.2 / 37.0 ms, median 37.3 (was 115.5). Drag to the
final publish 243-271 ms (was 329-354), setup unchanged (about 214 ms).

Levels: the final publish is the unchanged exact calibration (byte-identical
to a one-shot `setup`, `noiseShapeRecalibratesScales`), so 0 dB against
today. Coarse phase-1 error against exact, worst over the 5-point grid of
each continuous knob, defaults and heavy, drift 0.15 (`coarseScalesBounded`,
bounded at 6 dB): `sc_nonlin` 3.02, `sc_drive` 0.99, `sc_damping` 0.47,
`sc_masses` 0.44, `sc_sim_speed` 0.39, `sc_body_decay` 0.37, `sc_brightness`
0.34, `sc_stiffness` 0.26, `sc_tune` 0.24, `sc_hp` 0.19, `sc_strike` and
`sc_strike_pos` 0.18 dB. That error lasts only until phase 2 lands and
applies only to hits of seeds 1...3 triggered in between.

Step between stages: `phaseTwoNeverStepsASoundingVoice` proves a hit started
under phase 1 is bit-identical with phase 2 published mid-hit (it goes red
when the mid-hit publish carries different params), and the next hit of the
same seed takes the exact scale.

Rulings added while building:

6. Rung 2 (two threads for the base and drifted halves) applies only to a
   coarse phase 1 with drift, so every other setup keeps its serial path and
   its exact `isStale` call order (`scalesCheckStalePerSeed`). The C
   calibration entries keep all state on the caller's stack or heap, so two
   threads are safe; `isStale` must then be thread-safe (the publisher's is a
   lock-guarded read; documented on `setup`).
7. The cache guard (ruling 2) is defensive: Noise never reuses (and the
   cache is keyed by the menus, `sc_shape` included), so no test can make a
   cached coarse scale audible; the planned "superseded phase 1" cache test
   was dropped because it could not fail.
8. `calibrationLatency` honours `GROOVY_BENCH_ONLY` (case names), so the
   Noise cases can be rerun alone.

Review (Fable, nothing Critical or Important). Minor test fixes applied:
`noiseShapeRecalibratesScales` compares every gain and aux field of the
coarse phase 1 with a serial phase-1 setup (red when `gainDrifted` is filled
from the base half; the same mutation on `auxDrifted` cannot go red, because
Scanned prepares no aux and every slot is 1); the untestable "nothing coarse
cached" claim left the test title (phase 2 overwrites the cache), kept as a
comment; `coarseScalesBounded` requires `sc_nonlin` to miss by more than
1 dB, so the grid cannot pass vacuously; the second half of
`phaseTwoNeverStepsASoundingVoice` lets every hit ring out (90 blocks)
before the next trigger, so the measured level difference is the measured
hit's own scale.

Possible later refinement, measured by the reviewer and not taken: one
multiplicative correction step on the coarse scales cuts the `sc_nonlin`
worst from 3.02 to 1.19 dB at about double the phase-1 time. Listed for the
hand check: if a fast `sc_nonlin` drag on Scanned heavy Noise with drift
sounds uneven hit to hit before the drag settles, this is the next step.
