# Filter Character Pass (LADDER and SCREAM) -- Design

**Date:** 2026-10-19
**Status:** implemented (listening checks pending)
**Branch:** `feat/scream-filter` (contains the unmerged ladder work; both merge together after the user's listening test)
**Research:** `docs/plans/2026-10-19-filter-character-research.md` (diagnosis measured on the real code, hardware background, numeric targets in section 3, options in section 4, recommendation in section 6)
**Supersedes, where they conflict:** the RES-feel and level-match rules of `docs/plans/2026-10-18-ladder-filter-design.md` (Clarifications 3 and 5, controller rulings on per-type k curves) and `docs/plans/2026-10-19-scream-filter-design.md` (the same rules for SCREAM), and the BASS method of both.

## Why

The user's listening test (2026-10-19): "There is a massive volume drop just
switching between clip and diode voices in the scream model [BASS was down].
The Ladder filter whistles too much for a Moog filter with only 15 RES. In
general the cutoff behaviour/sound between the 3 models is very similar,
especially between the SVF and Ladder filter. I am missing the creaminess of
the Ladder filter completely."

The research confirmed all four on the real code: every model is linear at
drum levels (no compression, the same 0.5 % THD), CLIP is the SVF within
0.1 dB, the ladder's BASS 1 boost lifts its ring by (1 + k) so RES 15 sits at
+33 dB, and DIODE at BASS 0 drops 25 dB where CLIP drops 4. The cause was the
earlier rulings that matched every model to the SVF.

## Decisions (user, 2026-10-19)

| Question | Decision |
|---|---|
| How the models relate | **Own character.** Each model sounds like itself; switching models may change level and feel, like swapping hardware filters. The SVF matching is dropped. |
| Plan | **The research recommendation as written** (section 6), including a ladder cutoff that moves with level (a loud hit closes it about half an octave, as on hardware). |
| SLOPE on model change | **Jump to the native slope**: LADDER and DIODE 24, CLIP 12, SVF unchanged. The user can change SLOPE afterwards. |
| BASS | Stays (default 1 keeps the low end; down = vintage thinning), but no model may drop more than about 8 dB at BASS 0. |

## What changes

1. **One native RES law per engine** (research 3.5), replacing the per-type
   curves and the SVF match:
   - LADDER `k = 4 t^0.8`, CLIP `k = 2.667 t`, DIODE `k = 18.39 t^0.6`,
     `t = RES / 16.5` clamped to 1, with the existing quadratic tops to RES 20.
   - HP / BP / NOTCH levels come from output gains, not from separate k curves.
   - One k per engine means a TYPE or SLOPE change no longer ramps k, which
     removes the TYPE + SLOPE tick on LADDER and DIODE (the two
     `withKnownIssue` rows become plain assertions).
2. **Ladder creaminess** (research 4.1 option L2): output-side saturation in
   the stages (Huovilainen), so the poles move with level; `kHeadroom` about
   1.75, tied to DRIVE down to about 1.0 at DRIVE 1; a fitted k-dependent pitch
   trim so the undriven scream stays in tune; make-up gain at RES 20. A rational
   tanh on the output pivots is allowed if the CPU gate needs it.
3. **BASS as a low shelf** (research option B1) at about FREQ / 4 on LADDER and
   DIODE, replacing the full-band (1 + k) input boost, plus a BASS 0 loss floor
   of -8 dB at the oscillation point on every model (B3).
4. **SCREAM roughness:**
   - CLIP: a Korg35-style forward-path asymmetric saturator and hotter feedback
     knees (about 1.25 / 1.9) (C2).
   - DIODE: a VCS3-style input saturator, stage headroom about 12 with a pitch
     trim, a hotter loop saturator with make-up gain (D3).
5. **SLOPE jump:** in the Swift UI state, a MODEL or VOICE change writes the
   native slope into `filterSlope` (one shot). No new persisted state; old
   files are unchanged. The SLOPE tooltip says "12 / 24 dB; LADDER and DIODE
   are natively 24, CLIP 12".

The SVF does not change. Old sessions (all SVF) stay bit-identical.

## Acceptance targets

The numeric bars are the tables in research **section 3** (3.1 LADDER, 3.2
CLIP, 3.3 DIODE, 3.4 cross-model distinctness, 3.5 RES laws), measured with
the method stated there. They replace the SVF-match tests
(`ladderPeakMatchesSVF`, `ladderTypesMatchSVFAtFreq`, `modelSwitchAtFreq`, the
SCREAM equivalents and the RES 0.707 cross-model level-match points). In short:

- **LADDER:** passband compresses -0.7...-2.0 dB at 0 dBFS with 3-8 % THD
  (H3-led); the response maximum at RES 5 moves down 0.3-0.8 octave at
  0 dBFS; small-signal prominence +4...+7 / +8...+12 / +18...+24 dB at RES 5 /
  10 / 15; peak at FREQ at most +22 dB at RES 15; input damps the RES 20
  oscillation by at least 6 dB; BASS 1 holds FREQ / 10 within 1 dB to RES 16;
  BASS 0 loss at most -8 dB.
- **CLIP:** passband THD 3-8 % with H2 above -35 dB; strong H2 / H3 at the peak;
  RES 20 rough and within -10...-4 dBFS.
- **DIODE:** passband THD 2-6 %; weak resonance until the top (+2...+5 / +6...+10 /
  +16...+24 dB at RES 5 / 10 / 15); input pulls the RES 20 pitch flat by
  5-40 cents; BASS 0 loss at most -8 dB; CLIP -> DIODE step at BASS 0 at most
  5 dB.
- **Distinct:** at the same knobs the models differ in spectral centroid by at
  least 20 % and in harmonic levels by at least 3 dB (research 3.4).
- **Kept hard bars:** kick bounds (re-checked at DRIVE 1 with the make-up
  gains), finite and bounded under hostile params, zero allocation, NaN
  fallback, chunk invariance, prime, switch curvature and handover bars,
  oscillation start between RES 16 and 17.5, tuning on the undriven tail
  (5 cents to 2 kHz on LADDER, 10 cents on SCREAM; 15 / 25 above), CPU under
  the 25 % thread-CPU gate (the "all ladders" case is expected near 21-23 %).
- **Pins:** `bitIdentity` and the three `driveZeroPinned` never move;
  `ladderBitIdentity`, the CLIP and DIODE pins are re-recorded.

## Order and listening

Build in the research order, one reviewed task each: (1) RES laws and the
one-k refactor, (2) ladder saturation, (3) BASS shelf and floor, (4) SCREAM
roughness, (5) SLOPE jump, docs and benchmark. The constants (headroom 1.75,
shelf at FREQ / 4, knees, stage headroom) are measured starting points, not
fits to hardware: the user's listening test after the build decides the final
tuning. Agents report measurements only and never claim to have listened.

## Clarifications (Claude's calls after the builder check, for review)

1. **Pins that never move are SVF-only.** `driveZeroPinned` is one test with
   three SVF renders (noise BP, self-oscillation LP, kick LP), and `bitIdentity`
   is SVF; none exercises LADDER or SCREAM. Every LADDER and SCREAM pin is
   re-recorded.
2. **Priority when bars conflict.** The kept hard bars win (kick upper bounds,
   finite, allocation, switch smoothness, oscillation start, tuning on the
   undriven tail, CPU, SVF pins). A research section 3 window may be widened
   when it cannot be met with a hard bar, with the measured numbers and the
   reason recorded in the spec Results; do not stop for that. Stop and report
   only if a hard bar cannot be met. "Peak at FREQ re input at RES 15 at most
   +22 dB" and "prominence +18...+24 dB" are compatible (prominence is re the
   passband); if they are not on the built filter, the peak bar wins.
3. **BASS formula on LADDER and DIODE.** The shelf carries BASS and the floor
   carries the BASS 0 end: loop input = `x (1 + b0 k) + (1 - b0) BASS k LP1(x)`,
   with `LP1` the one-pole at about FREQ / 4 and `b0` chosen so BASS 0 loses
   at most 8 dB at the oscillation point. Priority: the BASS 0 floor and the
   BASS 1 hold at FREQ / 10 (1 dB to RES 16) are the targets; the research's
   B1 trough and peak numbers (measured at `b0 = 0`) are guidance and may move.
   CLIP keeps its current full-band boost (its BASS 0 loss is already about
   -4 dB).
4. **Kick bars are upper bounds only** (no minimum kick level). Make-up gain
   is required where the self-oscillation level window needs it, optional for
   kick level.
5. **No Swift reference filter.** The C++ is the only filter implementation;
   the Swift analytic models in `FilterTestSupport` (`ladderDb`, `screamDb`)
   are updated to the new laws, there is no Swift port to keep in step.
6. **SLOPE jump only from the user's menu choice.** The hook sits on the MODEL
   and VOICE menu bindings in `TrackFXSections.swift` (track and master views)
   and never fires on preset load, session restore, sound-preset paste,
   pattern paste or undo; a test loads a saved LADDER at 12 dB and checks it
   stays at 12.

## Non-goals

- Changing the SVF.
- Hardware fitting, drift, oversampling above 2x (the research shows 2x is
  enough).
- New controls.

## Docs

`docs/engines/FILTERS.md` (LADDER and SCREAM sections rewritten for the new
laws, saturation, BASS, defaults; the matching rules and their tests removed),
`docs/UI_GUIDELINES.md` (a MODEL switch may change level and resonance; SLOPE
jumps to the native slope), `TODO.md` (the k-ramp known issue closed, the
listening checks), this spec's Results, and a Results pointer in the ladder
and SCREAM specs.

## Results

Implemented on `feat/scream-filter` in five reviewed tasks (commits `338c358` laws,
`306654d`..`a3d2fb7` ladder saturation, `50233e4`..`fa3e096` BASS shelf, `c858d35`..`c6054e8`
rougher SCREAM, then the SLOPE jump and docs). Reference: `docs/engines/FILTERS.md`.
Every number below is a measurement from the tests or the benchmark. **Nobody has listened:
no constant here was tuned, chosen or confirmed by ear, and the listening checks at the end
are pending for the user.**

### Deviations from the spec and the research (honest list)

1. **The power laws were replaced by inverse-prominence curves** (Task 1 ruling). The spec's
   `k = 4 t^0.8` (LADDER), `2.667 t` (CLIP) and `18.39 t^0.6` (DIODE) do not produce research
   3.5's prominence table: they give LADDER +0.2 / +8.8 / +24.0, CLIP -2.1 / +3.5 / +16.8 and
   DIODE +0.4 / +9.6 / +25.0 dB at RES 5 / 10 / 15 (a dead lower half of the knob; the table's
   LADDER column is `4 / (4 - k)`, the lift over k = 0, not over the passband). Each engine's k
   is now the closed-form inverse of a log-linear (in dB) target prominence curve through the
   table points and a RES 0.5 anchor, reaching kOsc at RES 16.5, with the existing tops to RES
   20. One k per engine is kept. DIODE's anchor is its existing RES 0.5 value (k = 5.46,
   -6.02 dB), not k = 0 (at k = 0, FREQ / 10 is already -3.8 dB and the BASS hold failed by
   3.1 dB). Measured prominence at BASS 0: LADDER +4.00 / +9.51 / +22.92, CLIP 12 +2.93 /
   +7.52 / +17.92, DIODE 24 +2.58 / +6.79 / +19.91 dB. Cost if wrong: the RES curve shape is
   table-defined; a retune is a table edit.
1b. **Smootherstep BASS weights in fades** (`fadeShapeC2`, Task 1 ruling): with one k and raised-cosine BASS weights the DIODE type steps still read 2.96...4.11x; the C2 shape gives at most 2.41x. The output crossfade weights are unchanged.
2. **A 5x curvature bar for cross-model switches** below RES 10 (`modelSlopeSwitchSmooth`;
   3x at RES 14): an incoming engine starts cleared and the unmatched models crossfade into a
   nearly straight stretch, which collapses the metric's windowed median. RES 6 reads 4.04x;
   a hard switch reads 2487x; the pre-character code read up to 4.00x at neighbouring points.
   The waveform is smooth. A real soft click in that one case would pass; the listening check
   covers MODEL switches.
3. **LADDER saturation is an output-side blend, not pure Huovilainen** (`kOutSat`). Pure L2
   measured no passband compression (-0.13 dB, 0.95 % THD at RES 10, the research's own 4.1
   note), so the output term is blended: 0.4 first (compression -0.74 dB), then **0.2** after
   the BASS shelf (RES 10 -0.848 dB, THD 4.16 %; RES 2 -1.474 dB, 6.05 %). Pole motion is kept
   (0.57 octave edge move, 78.9 dB quench of the RES 20 oscillation) but is less than a
   literal Huovilainen ladder.
4. **Widened windows** (the measured number and the reason; all are soft-bar trade-offs, no
   hard bar was touched):
   - `ladderRingDampedByBody`: prominence at 0 dBFS, RES 10 floor -6 -> **-7.5 dB** (measured
     -7.05). Prominence -6 needs H >= 2.0, the passband bars need H <= 1.8 at the 0.4 blend;
     the passband bars carry the creaminess and won (soft-bar trade-off).
   - Cutoff move: widened to 0.3...1.3 octave in Task 2 (1.17 measured with an ill-conditioned
     argmax metric), then **narrowed back to the research's 0.3...0.8** by redefining the metric
     as the upper -3 dB edge (0.569 octave: 1061 -> 715 Hz).
   - `notchUpperSkirt` floor -5 -> **-6 dB** (worst -5.17 dB, 24 dB RES 5).
   - `screamBass0Levels` re-recorded: DIODE band (-9.5, -6.5) (measured -7.29 / -7.59 / -8.03
     / -8.67 dB at RES 10 / 16 / 18 / 20), CLIP unchanged (-3.41 / -4.25 / -4.52 / -5.32).
   - Research 3.4 centroid 20 %: **holds against the SVF only** (ratios 1.61...2.02); LADDER vs
     DIODE and LADDER vs CLIP read 1.04. Cause: the power centroid of a 55 Hz saw is set by the
     fundamental and the resonance, and 3.5's laws give the three engines nearly the same RES 5
     prominence (conflicting research windows 3.4 and 3.5; soft-bar trade-off).
   - Research 3.4 harmonic distance LADDER 12 vs CLIP 12: bar 3 -> **2 dB**, measured 2.30
     (soft-bar trade-off: CLIP's forward saturator and hotter knees compress it toward the
     ladder; forward saturator off 2.66; separating them needs research C3, out of scope).
   - Research 3.3 slope near the corner: the same-RES readings are -2.01 / +2.17 dB (bars +2 /
     +3 over LADDER 24); the test now compares at matched prominence (LADDER RES 7.5): +2.62 dB
     at 4 x FREQ (bar +2), -0.88 dB at 1.2 x FREQ (bar -1.5).
   - Research 3.3 DIODE RES 20 H3 above -32 dB: **-35.35 dB** (overdrive 5.0 reaches only
     -34.1 dB at -67 cents of detune and tuning is a hard bar). The roughness bar against the
     LADDER (+15 dB, measured +15.9) passes.
   - Research 3.2 CLIP RES 20 scream window: CLIP 24 is held to -12...-3 dBFS (measured -9.6)
     and 19 kHz is excluded from the level-over-FREQ test (-11.9 dBFS, 0.1 dB from the floor).
5. **Make-up as knee scaling on SCREAM** (`clipKneeScale` 1 -> 1.6, `diodeKneeScale` 1 -> 2.0
   over RES 16.5...20) instead of an output gain: the loop is homogeneous, so scaling the knees
   restores the scream level (CLIP -10.7 -> -6.6 dBFS, DIODE -15.4 -> -9.3) while the passband
   and a kick keep their level. An output make-up first built for CLIP lifted the passband and
   BASS 0 level by up to 6 dB above RES 16.5.
6. **CLIP's knees open with FREQ and CLIP attenuates its output above the oscillation point.**
   The FREQ-dependent knee opening (`kClipKneeG`, x 1.9 at 19 kHz at the tick's g, x 2.7 on the raw g) is an anti-alias measure
   that is not in the research: without it the CLIP alias floor at DRIVE 1 read -42.7 dB
   (bar -45); now -64.8 / -61.9 / -46.1 dB at DRIVE 0 / 0.5 / 1. It raised the RES 20 scream
   level with FREQ by up to +9 dB, so `clipOutAtt` (gain at most 1, after the loop) flattens it:
   CLIP 12 -6.6 / -6.7 / -7.2 / -8.7 dBFS at 440 / 7000 / 12000 / 19000 Hz. **Side effect: a
   kick through CLIP at RES 20 loses about 0.7 / 2.2 / 5.5 dB at FREQ 7 / 12 / 19 kHz** against
   RES 16.5 (coordinator's figures, not re-measured).
7. **The RES 20 LADDER make-up is oscillation-only (final review fix).** The make-up first
   built (x1.50 H0 / H at k = 5, on the outputs only) lifted the whole output: a held 0 dBFS
   100 Hz sine at RES 20 (LP 24, FREQ 1000, BASS 1) left **+2.44 dB (DRIVE 0) / +5.42 dB
   (DRIVE 1)** above its input, a RES LFO across 16-20 pumped the level, and LADDER BASS 0 read
   -5.28 dB at RES 20, inverting the Moog behaviour asked for. Ruling: drop the 1.50 (kTop 1.0)
   and keep the H0 / H DRIVE-levelling factor. That factor alone on the outputs still read
   **+1.90 dB** at DRIVE 1 (-1.08 at DRIVE 0), over the +1 dB bar, so `LadderState::tick` now
   also divides its input by the make-up: a linear passband passes exactly, and only the
   self-oscillation (no input) is lifted. In effect the ladder runs at headroom H m above the
   oscillation point, so DRIVE's headroom effect fades out towards RES 20 (the drive stage still
   drives). Measured: held tone **-1.08 / -2.00 dB** at DRIVE 0 / 1 (`ladderRes20HeldTone`, bar
   +1 dB); RES 20 oscillation **-14.0 dBFS** (LP 12 -13.7) at every FREQ, BASS and DRIVE, in
   the widened window -16...-5 (research 4.1; was -10.5 in -12...-3), so the ladder screams
   3.5 dB quieter than before and 4.7...7.4 dB under SCREAM; BASS 0 at 100 Hz -7.53 / -7.79 /
   -8.80 dB at RES 16.5 / 18 / 20; kick peaks at RES 20 0.74...0.75 (was up to 1.22); input
   damps the oscillation by 79.0 dB. `ladderBitIdentity` did not move (its render runs at
   RES 12, where the make-up is 1). LP 12's `1 / (k - 3)` oscillation trim also lowers its
   passband: a held tone at RES 20 reads -5.95 dB on LP 12 (was -2.43 with the old make-up).
8. **DIODE BASS 0 is -8.67 dB at RES 20** (-8.03 at RES 18): over the -8 dB bar above the
   oscillation point by the loop saturator's gain reduction; the bar and test grid stop at the
   oscillation point (RES 16.5: -7.61 dB). `b0` of about 0.42 would hold -8 everywhere
   (a listening choice). CLIP at RES 10 BASS 0 loses -3.41 dB, outside research 3.2's -4...-8
   window by 0.6 dB (CLIP's BASS path is unchanged).
9. **BASS shelf constants**: `b0` 0.27 (LADDER) / 0.38 (DIODE) leave margin under -8 dB (the
   research's 0.25 / 0.37 give exactly -8 dB at DC). RES 15 prominence at BASS 1 reads +16.6 dB
   re the passband, under research 3.1's +18...+24; inherent to the shelf (the peak bar wins,
   Clarification 2).
10. **The saw centroid and saw RMS are blind to asymmetry.** They cannot separate CLIP from
    LADDER 12 (the distortion lands on harmonics a saw already has). The pairwise
    `clipVsLadder12Asymmetry` measure does: H2 re H1 of a sine at FREQ, RES 10, 0 dBFS, CLIP -29.4
    dB vs LADDER -123.9 dB; passband H2 at 100 Hz -32.5 vs -95.3 dB (bar 20 dB apart).
11. **DIODE alias at DRIVE 1** (12 kHz tone, FREQ 19 kHz) reads **-36.6 dB** (base -53.7, LADDER
    -38.7), caused by the loop headroom 3.5 (6: -46.5, 3.0: -30.6). No bar existed; the test
    ceiling is -35 dB.
12. **The quiet-kick ring comparison** (Review Focus 1) was reformulated in Task 3: the loud
    kick at DRIVE 1 is compared with a linear reference fed the drive stage's own output
    (loud -46.19 dB, linear -40.48 dB at RES 12) and, restored after review, bounded against
    the quiet kick (`loud < quiet + 1 dB`; measured +0.43 dB, as the drive stage's harmonics of
    a loud kick land on FREQ).
13. **Other thin margins**: DIODE RES 10 THD 2.11x LADDER (bar 2x), prominence at 0 dBFS -11.78
    dB (floor -12), pitch pull -6.65 cents (window 5-40), CLIP peak H2 -29.43 dB (bar -30),
    RES 10 compression -0.848 dB (bar -0.7); `clipHighFreqHandover` cannot discriminate the
    seed-g bug it guards (the crossfade absorbs it), so that fix is by construction only.
14. **`kDiodeTrimGMax`** was corrected to `tan(pi 12000 / 88200)` = 0.4555 to match its
    documented intent; DIODE tuning above 12 kHz shifts by 2.1 cents (inside the bars).
15. **DIODE RES 20 tuning at 12 kHz fails the 25-cent bar and has no test row** (final review).
    Zero-crossing counts (the tests' autocorrelation reads a pure 12 kHz sine -25.7 cents and a
    pure 7040 Hz sine +4.6, so it cannot judge this range): DIODE -3.6 / -12.7 / -42.9 cents at
    7040 / 10000 / 12000 Hz; above about 14 kHz it sits near 14.7 kHz whatever FREQ is. CLIP
    -10.0 / -19.3 / -25.1 cents at 7040 / 10000 / 12000 Hz. Recorded in FILTERS.md as known.

### Acceptance targets (measured)

| Target | Bar | Measured |
|---|---|---|
| LADDER prominence RES 5 / 10 / 15 (BASS 0) | +4...+7 / +8...+12 / +18...+24 dB | +4.00 / +9.51 / +22.92 |
| LADDER passband compression, 0 dBFS, 100 Hz, RES 10 / 2 | -0.7...-2.0 dB, 3-8 % THD, H3-led | -0.848 / -1.474 dB, 4.16 / 6.05 %, H3 -27.7 / -24.4, H2 -96.6 / -95.7 dB |
| LADDER cutoff move at 0 dBFS (RES 5) | 0.3...0.8 octave | 0.569 (-3 dB edge) |
| LADDER peak at FREQ re input, RES 15, small signal | at most +22 dB | +16.61 |
| LADDER input damps the RES 20 oscillation | at least 6 dB | 78.9 dB |
| LADDER BASS 1 hold FREQ / 10 to RES 16 | within 1 dB | 0.28 dB |
| LADDER BASS 0 loss at the oscillation point | at most -8 dB | -7.54 dB (RES 16.5); -8.80 dB at RES 20 (deviation 7) |
| LADDER RES 20 held tone, 0 dBFS 100 Hz, DRIVE 0 / 1 | at most input + 1 dB | -1.08 / -2.00 dB (deviation 7) |
| LADDER RES 20 oscillation level | -16...-5 dBFS (widened, deviation 7) | -14.0 (LP 12 -13.7), every DRIVE |
| CLIP passband THD, H2 | 3-8 %, H2 above -35 dB | 5.39 %, H2 -32.5 dB |
| CLIP RES 20 level | -10...-4 dBFS | -6.60 (CLIP 24 -9.63, window -12...-3) |
| DIODE passband THD | 2-6 % | 2.80 %, H3 -31.1 dB |
| DIODE prominence RES 5 / 10 / 15 | +2...+5 / +6...+10 / +16...+24 dB | +2.58 / +6.79 / +19.91 |
| DIODE input pulls the RES 20 pitch | -5...-40 cents | -6.65 cents re FREQ |
| DIODE BASS 0 loss | at most -8 dB | -7.61 dB (RES 16.5), -8.67 dB at RES 20 (deviation 8) |
| CLIP -> DIODE step at BASS 0 | at most 5 dB | 3.80 / 3.87 dB (research measured 20.7) |
| Distinct models | centroid 20 %, 3 dB harmonic | against the SVF only; deviations 4 and 10 |
| Oscillation start | RES 16...17.5 | 17.0 (every engine, slope and voice) |
| Tuning on the undriven tail | LADDER 5 / 15 cents, SCREAM 10 / 25 | LADDER +0.04 / +4.2 (110 / 7040 Hz); CLIP +0.53 / -5.01; DIODE 0.04 / 1.04 (autocorrelation, which reads a pure 7040 Hz sine +4.6; zero crossings: LADDER -0.43, CLIP -10.0, DIODE -3.6 at 7040; DIODE -42.9 at 12 kHz, deviation 15) |
| Kick bounds (RES 16 / 20, BASS and DRIVE 0 / 1) | 2.0 / 2.5 (LADDER 2.0) | LADDER 0.74...1.00; CLIP 1.07 / 1.39; DIODE 0.74 / 0.90 |
| TYPE + SLOPE step, ladder and DIODE, RES 6 / 14 | at most 3x (former known issue) | at most 2.41x (LADDER HP 24 -> LP 12, was 3.99x) |
| Pins | SVF pins never move | `bitIdentity`, `driveZeroPinned` unchanged; `ladderBitIdentity`, `clipPin`, `diodePin` re-recorded |

### Benchmark

Release, `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`
on the final code (the committed bench, plus an uncommitted diagnostic that recorded the CPU
core, see below), four runs of all 25 cases, thread CPU mean / p99 / max %, gate: max under 25 %.
The six Waveguide cases (no filter, then the filter cases) in every run:

| Case | Run 1 | Run 2 | Run 3 | Run 4 |
|---|---|---|---|---|
| Waveguide (no filter) | 5.19 / 6.00 / 7.46 | 5.20 / 6.02 / 7.79 | 5.20 / 6.02 / 6.92 | 5.20 / 6.02 / 7.26 |
| all filters | 9.79 / 11.13 / 13.03 | 9.81 / 11.17 / 13.38 | 9.80 / 11.13 / 13.63 | 9.80 / 11.15 / 12.90 |
| all ladders | 14.50 / 15.71 / 18.51 | 14.52 / 15.81 / 19.45 | 14.52 / 15.81 / 18.53 | 14.50 / 15.73 / 19.13 |
| ladders switching | 13.28 / 16.90 / 20.07 | 13.29 / 16.90 / 19.85 | 13.28 / 16.93 / 19.97 | 13.29 / 16.97 / 18.75 |
| all screams | 14.85 / 16.37 / 19.68 | 14.83 / 16.26 / 18.70 | 14.82 / 16.25 / 19.40 | 14.83 / 16.28 / 18.51 |
| screams switching | 14.77 / 17.85 / 20.88 | 14.77 / 17.89 / 21.60 | 15.62 / 19.46 / 21.64 | 14.79 / 17.92 / 21.71 |

The other 19 cases (engines without a filter, heavy variants), thread CPU max %, mean and p99
equal the earlier records in every run:

| Case | Run 1 | Run 2 | Run 3 | Run 4 |
|---|---|---|---|---|
| PitchSweepDrum | 8.21 | 8.08 | 8.93 | 8.68 |
| DualOscNoise | 10.50 | 9.95 | 17.76 | 11.78 |
| MetallicPartials | 11.15 | 7.84 | 7.86 | 7.47 |
| MetallicPartials heavy | 13.98 | 19.28 | 14.26 | 13.49 |
| LayeredTransient | 8.96 | 8.90 | 8.90 | 9.03 |
| KarplusStrong | 14.86 | 15.28 | 13.92 | 14.28 |
| Modal | 6.90 | 6.92 | 7.08 | 6.42 |
| Modal heavy | 10.60 | 10.72 | 10.46 | 10.67 |
| FM2Op | 7.24 | 7.10 | 7.50 | 6.93 |
| FM4Op | 14.40 | 15.29 | 15.14 | 14.85 |
| FM4Op heavy | 17.74 | 18.02 | 20.37 | 17.73 |
| PhaseDist | 12.67 | 12.91 | 13.98 | 13.44 |
| VOSIM | 6.64 | 7.49 | 7.55 | 7.30 |
| VOSIM heavy | 10.38 | 9.49 | 15.52 | 9.98 |
| Pulsar | 5.31 | 4.91 | 5.68 | 5.55 |
| Stochastic | 4.56 | 4.47 | 10.50 | 14.02 |
| Scanned | 6.13 | 6.19 | 6.20 | 5.92 |
| Scanned heavy | 20.64 | **26.23 (gate miss)** | 19.73 | 17.80 |
| QuindarTone | 5.88 | 5.80 | 5.95 | 6.07 |

- **Gate:** every filter case is under 25 % in all four runs (largest: "screams switching"
  21.71, "all ladders" 19.45, "all screams" 19.68). Runs 1, 3 and 4 passed all 25 cases, so
  runs 3 and 4 are two consecutive green runs; run 2 failed on one non-filter case, "Scanned
  heavy" at 26.23 %, with its mean (13.42) and p99 (15.80) unchanged. The means and p99 of
  every filter case equal Task 4's (all screams 14.82-14.85 / 16.25-16.37).
- **The "all screams" spikes did not reproduce.** Task 4 saw 31.7 / 22.6 / 27.0 % in its last
  three runs (mean 14.8, p99 16.3), Task 1 30.7 and 30.0. In these four final runs "all screams"
  read 19.68 / 18.70 / 19.40 / 18.51 %. The recurring single-callback spikes moved to other
  cases (Scanned heavy 26.23 in run 2, 20.64 in run 1, FM4Op heavy 20.37 and DualOscNoise
  17.76 in run 3), which have no filter, so they are not a SCREAM cost.
- **CPU core diagnostic** (diagnostic only; the gate rule and the committed bench are unchanged,
  the diagnostic was a throwaway patch and is not committed). The M2 Ultra has 24 CPUs;
  `ioreg` lists cpu0-3 and cpu12-15 as cluster type E (efficiency) and cpu4-11 and cpu16-23 as P
  (performance). `pthread_cpu_number_np` was read at the start and the end of every timed
  callback (500 000 callbacks per run):
  - **The callbacks essentially never ran on an E core:** 0 / 2 / 3 / 1 of 500 000 in runs 1-4
    started on one. E-core migration therefore does not explain the spikes.
  - The only callbacks over 25 % of the budget were in run 2, "Scanned heavy" blocks 17898 and
    17899 (3.045 ms = 26.2 % thread CPU, wall 3.69 ms, core 5 -> 15; then 2.37 ms, wall 2.48 ms,
    core 15 -> 22). Both are P cores, but the thread **moved to a different P core inside the
    callback** and the wall time exceeds the CPU time by 0.65 ms, the signature of a
    preemption or migration (cold caches on the new core inflate the CPU time too). The
    run 1 "Scanned heavy" block 6685 (2.40 ms, wall 2.97 ms) also moved, core 17 -> 6.
  - Every filter-case callback over 20 % ran on one P core from start to end (a few hopped
    one core inside the 20-23 cluster with no wall excess). "Screams switching" in run 3 ran
    slower as a whole (mean 15.62 against 14.77, p99 19.46), so many of its blocks crossed
    20 %; they sit on cores 4-6 and 20-23 and are real cost, not outliers.
  - **Limits of the finding:** the "all screams" spike itself never occurred while the
    diagnostic ran, so it is confirmed only for the spikes that did occur (migration between P
    cores, no E core, no per-sample cause). A repeat of "all screams" at 25 %+ with the core
    recorded would settle it. The gate (max of per-callback thread CPU) stays flaky on this
    machine; a p99 gate or a best-of-three would be steadier. Not changed without the user.


### Listening checks (pending, for the user)

Nobody has listened. These are measured starting points; the constants (headroom 1.75,
output blend 0.2, shelf corner FREQ / 4, `b0`, knees 1.25 / 1.9 and 1.5 / 2.5, input
saturator 1.5, stage 12, loop 3.5, knee-scale tops 1.6 / 2.0) are all open.

- Ladder creaminess at RES 10-15 (not whistly, still alive) and the 0.2 output blend against
  a heavier 0.4.
- A RES LFO across 16-20 on the ladder at DRIVE 1 (the make-up is now oscillation-only, so it
  should no longer pump the level; and the ladder's RES 20 scream is 3.5 dB quieter than before).
- Quiet material, RES <= 10: A/B the three models (LADDER, CLIP, DIODE are alike in small-signal
  shape by construction; if they sound alike, spread the research 3.5 law tables per engine).
- CLIP vs LADDER distinctness at the same knobs (the 12 dB pair, separated only by H2 in the
  measurements).
- CLIP vs DIODE at BASS 0.
- DIODE at high RES (the passband falls 28-50 dB for HP and NOTCH at RES 17-20) and the DIODE
  BASS 0 level at RES 18-20.
- A kick through CLIP at RES 20 and FREQ above 7 kHz (the output attenuation).
- MODEL and VOICE switches while playing, and the SLOPE jump on each menu choice (and that
  loading an old LADDER session at 12 dB keeps 12).
- The 8-slot SCREAM FILTER row by eye at the 1080 pt minimum window, in TRACK and MASTER
  views.
- Old sessions unchanged.
