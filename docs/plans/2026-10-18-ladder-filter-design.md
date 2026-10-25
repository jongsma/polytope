# Ladder Filter (Filter Stage 2) -- Design

**Date:** 2026-10-18
**Target version:** v0.10
**Status:** implemented (listening checks pending)
**Parent spec:** `docs/plans/2026-10-17-track-filter-design.md` (stage 2 outline, shared architecture)
**Related:** `docs/plans/2026-10-18-filter-drive-design.md` (the DRIVE front end), `docs/plans/2026-10-17-filter-research.md` (sections 2.3-2.9: ladder, nonlinearities, bass loss, multimode, ZDF solving, oversampling), `docs/engines/FILTERS.md`

## Intent

A Moog-style transistor ladder as the second filter model, for **fat
basslines and kicks: the classic Moog bottom end** (user). The sound
references are the **Minimoog Model D and the Moog IIIp** (the 904A ladder).
It sits beside the stage 1 SVF on every track and on the master, chosen with
a new MODEL menu.

## Decisions (user, 2026-10-18)

| Question | Decision |
|---|---|
| What it is for | Fat basslines and kicks, the classic Moog bottom end. |
| References | Minimoog Model D and Moog IIIp. |
| Bass under resonance | **Keep the weight** by default; the BASS knob dials it back toward the vintage thinning. |
| Modes | **Keep 12 dB and the other types** (HP, BP, NOTCH) on the ladder, although the originals only had LP 24. |

Carried over from the parent spec (user, 2026-10-17): all filters including
the master use the same models; the RES knob keeps its interface scale and
each model maps it internally; DRIVE is part of the filter; ladder drift
stays in the backlog.

## Goals

- **Bottom end.** LP 24 on the ladder is darker and rounder than the SVF, and
  with BASS at its default a bassline or kick keeps its low end at any RES.
- **Moog resonance.** Resonance rises smoothly; the top of the knob
  self-oscillates into a clean, round, stable sine that tracks FREQ.
- **Moog warmth under drive.** The DRIVE front end (shipped) feeds the ladder;
  the ladder itself saturates gently in each of its four stages, so loud
  input thickens rather than clips.
- **Same behaviour as the SVF everywhere else.** Per-sample ramps, no clicks
  on any switch, works on tracks and master, in live play and export, as an
  LFO target, with the same robustness (NaN fallback, hostile params, zero
  allocation).
- **Old sessions sound the same.** Every existing session opens on the SVF at
  12 dB and is bit-identical to today.

## Non-goals

- Ladder drift (per-stage or L/R mismatch): backlog, unchanged.
- MS-20 / Diode: stage 3, its own spec.
- Fitting constants to measurements of real hardware (no hardware
  measurements in this stage; tuning is by ear against the references).
- Continuous slope morphing (LP6 / LP18, morphing between types).
- A different DRIVE design per model: the shipped DRIVE stage is the front
  end for both models unchanged.

## Anti-goals (would make this a failure even if it works)

- A ladder that thins the bass at default settings.
- Clicks or level jumps when switching MODEL or SLOPE, or when an LFO moves
  BASS.
- Any change to how an old session sounds.
- A RES knob that feels unrelated between the two models (dead for half its
  travel on one, a cliff on the other).

## Controls

The FILTER section gains two menus and one knob. Both models keep FREQ, RES,
DRIVE and TYPE as today.

| Control | Values | Default | Notes |
|---|---|---|---|
| MODEL | SVF, LADDER | SVF | Pulldown pill, same recipe as TYPE (`pulldownPill`). Switching crossfades. Not an LFO target. |
| SLOPE | 12, 24 (dB) | 12 | Pulldown pill. Applies to both models: SVF 24 is two SVFs in series; LADDER 12 / 24 come from the ladder's pole outputs. Switching crossfades. Not an LFO target. |
| BASS | 0...1, linear | 1 | Ladder only. 1 = full weight: the passband level holds at any RES. 0 = vintage: the uncompensated ladder, whose bass drops as RES rises (about -14 dB at the self-oscillation point). Shown only while MODEL is LADDER (it does nothing on the SVF). LFO target (new `ModTarget.filterBass`, group `.filter`, mappable ring and halo like the other filter knobs). Tooltip: "Ladder bass: 1 keeps the low end under resonance, 0 thins it like a vintage ladder". |
| TYPE | LP, BP, HP, NOTCH | LP | Unchanged list. On the ladder, the types come from mixing the pole outputs. |

Master view: the same section bound to the master's state; no LFO rings
(unchanged rule).

Layout: the two pills sit with the TYPE pill in the FILTER section's header
row, in the order MODEL, SLOPE, TYPE. The exact placement and whether the row
needs to wrap at the minimum window width (1080 pt) is the builder's call,
following `docs/UI_GUIDELINES.md`; the section must fit in both the TRACK and
MASTER views.

## Sound

### Ladder (LADDER)

- **Structure:** four one-pole TPT low-pass stages with global negative
  feedback k, solved zero-delay with the fixed-pivot linearisation (the same
  method as the SVF's loop nonlinearity; research 2.8 (b)), double state,
  run at 2x with the existing `Halfband2x` pair, after the shipped DRIVE
  stage. Builder's call on exactly where the per-stage nonlinearities sit,
  with research 2.4 as the guide (per-stage tanh, Huovilainen placement;
  keep the early stages nonlinear if the budget is cut).
- **Resonance mapping:** RES 0.5...20 maps to the feedback k so that, by ear
  and by measured peak gain, the knob feels like the SVF's over its normal
  range (about RES 0.5...10), and the ladder self-oscillates at the top
  (RES 20 at or past k = 4) from silence, like the SVF does from the dither.
  The exact curve is the builder's, tuned and documented; the ladder's peak
  gain at a given RES does not have to equal the SVF's.
- **Self-oscillation:** stable level (no drift over seconds), in tune with
  FREQ (within the SVF's tolerances: 5 cents up to 2 kHz, 15 cents above),
  level within the SVF's window (-12...-3 dBFS) so switching MODEL at RES 20
  is not a level jump.
- **Resonance compression:** loud input compresses the resonance instead of
  spiking, as on the SVF; a full-scale kick through LP 100 Hz at RES 20
  stays bounded (the SVF's test bar, 2.0, or a documented ladder bar).
- **BASS:** passband compensation, blended by BASS. At BASS 1 the LP 24
  passband (measured at FREQ / 10) stays within 1.5 dB of its RES 0.5 level
  for every RES up to the start of self-oscillation; at BASS 0 it is the
  plain ladder. Method is the builder's call between the research options
  (input boost by (1 + k) with partial constants, or a high-pass in the
  feedback path), chosen by ear for kicks and bass; the choice and its
  reason go in `FILTERS.md`. BASS must not push self-oscillation level out
  of the window above, and must not make loud input exceed the bounded-kick
  bar.
- **Slopes and types (ladder):** LP 24 = the fourth pole; LP 12 = the second
  pole; HP, BP and NOTCH at 12 and 24 dB by pole mixing (research 2.6; the
  standard mixing tables). Every type keeps its passband level within 1 dB
  of the corresponding SVF type at the same FREQ and RES 0.707 (so switching
  MODEL at low RES is not a level jump), with BASS at 1.

### SVF at 24 dB

Two of the stage 1 SVFs in series (the same nonlinear SVF), sharing FREQ.
The resonance sits on one of them (the builder picks which and documents
it), the other is at Q 0.707 (Butterworth-like), so RES feels the same as at
12 dB and RES 20 still self-oscillates. TYPE at 24 dB is LP into LP, HP into
HP, BP into BP, NOTCH into NOTCH. The 12 dB SVF path is unchanged and
bit-identical.

### DRIVE

The shipped DRIVE stage (32x law, asymmetry, DC blocker, ADAA blend) runs in
front of every model and slope unchanged, with its level contract. The ladder
adds its own in-stage saturation on top; the result at DRIVE 1 on the ladder
may be louder or softer than on the SVF, but a full-scale hit at DRIVE 0
must keep its peak within 1 dB on both models at LP with FREQ wide open.

### Switching

- MODEL and SLOPE changes crossfade between the old and new outputs (the old
  path keeps running through the fade; the new path starts from cleared
  state or is primed, builder's call), with the raised-cosine shape. Length
  is the builder's call (at least the existing 192 samples, longer if a
  freshly started ladder needs it to settle), documented.
- A change during an active fade must not step the output (the SVF's TYPE
  fade already has this as a TODO; the model and slope fades must not
  repeat it).
- BASS ramps per sample like DRIVE.
- TYPE changes on the ladder crossfade like on the SVF.

## Architecture

- **C++ (`Sources/GroovyDSP/`):** the ladder lives in its own files (for
  example `Ladder.h` / `Ladder.cpp`), reusing `Halfband2x`, the DRIVE stage,
  the ramps and the fades in `Filter.cpp`. `GDSPFilterParams` gains
  `slope` (12 / 24 as an enum) and `bass` (0...1); `GDSP_FILTER_MODEL_LADDER
  = 1`. `gdsp_abi_version` is bumped. Hostile values are clamped like the
  other fields (unknown model -> SVF, unknown slope -> 12, bass clamped,
  NaN -> default). Audio-thread rules from `CLAUDE.md` apply
  (`GDSP_NONBLOCKING`, no allocation, `-ffp-contract=off`). A channel holds
  state for both models so a switch never allocates.
- **Swift:** `TrackFXUIState` gains `filterModel`, `filterSlope` and
  `filterBass`; `FXState` and `FXProcessor.filterParams` pass them through;
  the master FX state carries them too. `ModTarget.filterBass` is appended
  (next index, count +1, group `.filter`).
- **Presets / migration:** new keys default to SVF / 12 / 1 when absent, so
  old files load bit-identically. No marker is needed (absent keys are the
  old behaviour). Saved files carry the new keys.
- **Export:** the exporter's filter bank runs the same code; exports start
  primed as today.

## CPU

The release benchmark's all-filters case must stay under its 25 % thread-CPU
gate with every track and the master on LADDER, 24 dB, DRIVE 0.5 and the
FREQ LFOs (add that case beside the existing SVF one). Report both cases in
the spec Results. If the ladder does not fit, say so with numbers before
cutting any of its nonlinearity.

## Testing

New (ladder, unless named):
- Small-signal response: LP 24 / LP 12 / HP / BP / NOTCH at a low test level
  match the linear ladder's analytic response (the TPT ladder at 2x) within
  0.1 dB where it is above -40 dB, at RES 0.707 and a resonant setting.
- Self-oscillation in tune and stable at RES 20 (110, 440, 1760, 7040 Hz),
  level in -12...-3 dBFS, as `selfOscillation` does for the SVF.
- BASS: at BASS 1, LP 24 passband at FREQ / 10 within 1.5 dB of RES 0.5 for
  RES up to the start of self-oscillation; at BASS 0, the passband drops
  with RES (monotonic); BASS ramped by an LFO-rate schedule does not click
  (curvature check).
- Bounded full-scale kick at RES 20, finite, under the documented bar, at
  BASS 0 and 1, DRIVE 0 and 1.
- MODEL and SLOPE switches on a ringing filter, including a switch during an
  active fade, do not click (curvature check, as `switchesSmooth`).
- Level match on switching MODEL at RES 0.707 (within 1 dB per type, open
  passband).
- SVF 24: small-signal response equals two cascaded RBJ sections at 2x
  within 0.1 dB; self-oscillates at RES 20.
- Existing SVF tests and every pinned fingerprint (stage 1 `bitIdentity`,
  the DRIVE-0 pins) unchanged: the SVF 12 path is bit-identical.
- Migration: an old preset without the new keys loads as SVF / 12 / BASS 1
  and renders bit-identically; a saved file round-trips the new keys;
  `ModTarget.filterBass` index and group.
- Zero allocation, hostile params (including bad model / slope / bass),
  NaN input fallback, chunk invariance, prime: all extended to the ladder.
- A ladder fingerprint pin, recorded on the first green run.

Listening checks (user):
- A KarplusStrong or PitchSweepDrum bassline through LADDER LP 24, FREQ
  sweep with RES 8-12: Moog bottom end, no thinning at BASS 1, vintage
  thinning as BASS goes to 0.
- A kick through LADDER LP 24 at 80-150 Hz with high RES: weight kept.
- RES 20 on the ladder: a round, playable sine.
- DRIVE sweep on the ladder: thickens, Model D-like grit at the top.
- MODEL and SLOPE switches while playing: no clicks, no level jumps.
- Old sessions sound the same.

## Docs

`docs/engines/FILTERS.md` (ladder section: structure, resonance mapping,
BASS method and reason, types by pole mixing, SVF 24, switching, tests, CPU),
`docs/UI_GUIDELINES.md` (if the menu row sets a new convention), `TODO.md`
(stage 2 done, any follow-ups), parent spec Results (pointer), this spec's
Results, `docs/testing.md`, `README.md` if it lists filter features.

## Clarifications (Claude's calls after the builder check, for review)

1. **CPU headroom and cuts.** Today's SVF all-filters case runs at about
   9.6 % mean and 13.2-13.6 % thread-CPU max against the 25 % gate, so the
   ladder has roughly 11 points. Plan an early benchmark milestone right
   after the ladder core works. Cutting any nonlinearity, or dropping the
   ladder below 2x oversampling, needs the user's approval with the numbers;
   1x is not acceptable.
2. **Priority when BASS fights the other bars.** "Start of self-oscillation"
   means the RES where k reaches 4. Order when they conflict: (a) the
   self-oscillation level window -12...-3 dBFS holds at every BASS; (b) a
   full-scale kick at RES 20 stays finite and bounded, at the SVF's 2.0 or a
   documented ladder bar no higher than 2.5; (c) the 1.5 dB passband bound
   at BASS 1, which may widen near the top of RES if (a) or (b) require it,
   documented with numbers. Prefer a method that compensates inside the loop
   (a feedback high-pass) over plain input gain, because plain input gain
   pushes loud input harder into the bars.
3. **RES feel, as a number.** The ladder LP 24's small-signal gain at fc
   at the default BASS 1, at RES 0.707, 2, 5 and 10, is within 3 dB of the
   SVF LP 12's at the same RES (about -3, 6, 14 and 20 dB), so a MODEL
   switch does not jump for material near FREQ. Self-oscillation starts
   between RES 15 and 20. This replaces "by ear" as the acceptance test for
   the curve; tuning by ear happens within it. (It replaced a BASS 0
   wording after review: at BASS 1 the input boost raised the ladder's
   peak 11-14 dB above the SVF's.)
4. **Small-signal reference.** The analytic reference is the linear TPT
   ladder at 2x with BASS 0 and DRIVE 0, compared with the rendered output
   through the halfband pair, like the SVF tests compare against RBJ at 2x
   at a low test level. BASS 1 gets its own passband test (above), not an
   analytic match.
5. **Level-match points per type.** LP: at FREQ / 10. HP: at FREQ x 4 (or
   the highest point below 0.45 fs). BP: at its peak (FREQ). NOTCH: at
   FREQ / 10 and FREQ x 4, plus a notch depth of at least 30 dB at FREQ.
   Per-type normalisation gains on the ladder's pole mixes are expected and
   allowed.
6. **SVF 24.** Each of the two SVFs has its own state and its own loop
   nonlinearity, per side; DRIVE runs once, in front of the first.
   Restructuring `FilterChannel` is fine as long as the SVF 12 output stays
   bit-identical.
7. **Overlapping fades.** A new switch during an active fade retargets from
   the current mix (no queueing, no ignored changes, no step). The builder
   may generalise the fade mixing to do this. Running both paths during a
   fade is acceptable CPU (a few milliseconds).
8. **Encoding.** `GDSPFilterParams` is built only from Swift, so appending
   fields is safe. Slope is an int enum (`GDSP_FILTER_SLOPE_12 = 0`,
   `GDSP_FILTER_SLOPE_24 = 1`). Preset keys follow the existing
   `filterType` convention (ints), with names `filterModel`, `filterSlope`
   and `filterBass`.

## Left to the builder

Placement of the per-stage nonlinearities; the RES -> k curve; the BASS
compensation method; which SVF in the 24 dB pair carries the resonance;
model / slope fade length and whether the new path is primed; the exact
layout of the menu row. Each choice is documented in `FILTERS.md` with its
reason.

## Results

> **Superseded in part (2026-10-19):** the filter character pass (`docs/plans/2026-10-19-filter-character-design.md`, see its Results) replaced the SVF-match RES rules and level matching below, the BASS method, and the ladder / SCREAM saturation described here. The Results below record the state before that pass.

Implemented on `feat/ladder-filter` (commits `e0f45c5`, `0fee74e`, `bd0f91f`, `e7e01b0`, and the docs commit). Reference: `docs/engines/FILTERS.md` (Ladder model, SVF at 24 dB, Switching). All numbers below are from test runs and the release benchmark.

### Acceptance targets

| Target | Bar | Measured |
|---|---|---|
| RES feel, LP 24 gain at fc, BASS 1, RES 0.707 / 2 / 5 / 10 | within 3 dB of the SVF | difference 0.00 / 0.00 / 0.00 / 0.01 dB |
| Every type against the SVF at FREQ (RES 0.707...10) | within 3 dB | within 0.27 dB; HP 24 +0.64...+0.67 dB |
| Oscillation start | RES 15...20 | RES 17.0 (k = 4.020); k = 4 at RES 16.5 |
| Self-oscillation pitch (RES 20) | 5 cents to 2 kHz, 15 above | +1.23 cents (110, 440 Hz), +1.21 (1760), +0.67 (7040) |
| Self-oscillation level, drift | -12...-3 dBFS, 1 dB | LP 24 -10.52, LP 12 -10.19, SVF 24 -11.67 dBFS; drift 0.01 dB or less; identical at BASS 0 and 1 |
| BASS 1 hold, FREQ / 10, RES 0.5...16 | 1.5 dB | worst 0.036 dB (RES 1) |
| BASS 0 | strictly decreasing | -4.36 / -10.35 / -12.30 / -13.06 dB at RES 0.5 / 2 / 5 / 10 |
| Bounded kick, RES 20, LP 100 Hz | 2.0 | BASS 0 0.739; BASS 1 0.951 (DRIVE 0), 1.061 (DRIVE 1); SVF 1.884 |
| Level match at RES 0.707, BASS 1 (12 / 24 dB, against the SVF at the same slope) | 1 dB | LP +0.08 / +0.05, HP -0.25 / -0.65, BP 0.00 / 0.00, NOTCH low +0.14 / +0.16, high +0.02 / +0.02 dB |
| Notch depth at FREQ | 30 dB | -108 dB |
| Small signal against the analytic linear TPT ladder | 0.1 dB | within 0.1 dB at every point above -40 dB |
| SVF 24 against two cascaded RBJ sections | 0.1 dB | 0.0114 dB worst |
| SVF 24 self-oscillation | window | -11.67 dBFS, +0.32 cents |
| MODEL / SLOPE switch curvature | 3x | 1.98x...2.71x (RES 6...18; 512 record, 192 gave 2.41x...2.60x) |
| Retarget during a fade | 1.5x | 1.075x (12), 1.032x (24) (512 record) |
| Self-oscillating handover, 12 ordered pairs | peak +1 dB, dip -3 dB | +0.00 dB, -1.23 dB worst (512 record; at 192 the 72-pair scream test has worst dip -0.4 dB) |
| MODEL switch level | 1 dB | +0.047 dB (12), -0.006 dB (24) |
| BASS ramp curvature | 3x | 1.73x |
| Pins | unchanged | `bitIdentity` and the three `driveZeroPinned` unchanged; new `ladderBitIdentity` pin (re-pinned once in the RES-feel fix round, 327630669577496872 -> 1198993200177722752, intended) |

SVF 12 is bit-identical outside TYPE fades. Inside a TYPE fade it can differ at the ulp level, because the fade mix formula changed (the generalised fade stack).

### Deviations from the spec

1. **BASS is a loop-input boost, `x (1 + BASS k)`, not the feedback high-pass** the spec preferred (Clarification 2). The high-pass couples the tuning, k and the self-oscillation level to BASS and cannot meet the 1.5 dB bar (analysis in `FILTERS.md`). The boost meets all three priority bars. It does nothing on HP and BP (weight 0) and lifts the NOTCH low side through its numerator.
2. **RES feel is matched at BASS 1** (Clarification 3, reworded after review). It first used BASS 0; with the boost the peak then sat 11-14 dB above the SVF's. The map is `k = (4 RES - 1) / (1 + RES)` to RES 10, with per-type curves for LP 12 and HP, a `(4 - k)` BP output gain, and an oscillation trim on LP 12 and HP 12.
3. **Per-type k curves instead of output gains** for LP 12 and HP: at RES 0.707 LP 12 is +3 dB at FREQ against the SVF's -3 dB, and a gain that fixes it breaks the FREQ / 10 level; an HP gain that matches the peak lifts the passband by up to 7 dB at RES 10. As a result, ladder HP at RES 0.707 has more feedback than LP.
4. **SVF 24 second stage at Q = sqrt(2) RES** (RES-derived Q), so the pair's gain at FREQ equals RES; the resonance is on the second stage (otherwise -14.7 dBFS, outside the window). Cost: a +0.65 dB passband hump at RES 0.707. `FilterChannel` holds one second-stage SVF per type per side (`svf2[4][2]`).
5. **NOTCH uses a numerator-designed mix** (not the standard tables), so ladder NOTCH 12 and 24 are nearly the same shape.
6. **Fades.** Nested retarget-from-current-mix fades. Engine changes (MODEL, SVF SLOPE) faded over 512 samples when this stage shipped; TYPE and ladder SLOPE over 192. `kEngineFade` changed to 192 in the SCREAM work (see the benchmark note below). The incoming path is cleared below RES 10 and seeded from the outgoing filter toward RES 16.5. A ladder TYPE change ramps the per-type k over one host block, while the output fade is 192 samples.
7. **UI layout.** The spec put MODEL and SLOPE with TYPE in a header row; Task 3 put all three after the knobs in the knob row (`TrackFXSections.swift`), keeping the existing section layout, each menu taking one knob slot like TYPE's LabeledMenu. The row is FREQ, RES, DRIVE, MODEL, SLOPE, TYPE, [BASS]; BASS is last so that toggling MODEL does not shift the menus (final review).
8. **Process.** Task 3's Swift plumbing was implemented before its tests; the tests were added right after and were never seen failing first.
9. **Debug API.** `gdsp_debug_ladder_feedback(res, type, slope)` and `gdsp_debug_ladder_gain(type, slope, k)` changed signature (test-only); `gdsp_debug_ladder_notch_c` was added. ABI is 6.

### Known behaviours

- Ladder HP self-oscillates 2.7 dB (12) and 4.7 dB (24) above the SVF HP at RES 20. Inside the window; no test.
- NOTCH upper skirt: at BASS 1 a second dip between 1.5 and 3 x FREQ, worst -3.88 dB (24 dB, RES 5), -3.26 dB (12 dB); at BASS 0 worst -4.37 dB. The SVF's is -0.05 to -0.23 dB. Floored at -5 dB by `notchUpperSkirt`.
- BASS 0 thins -4.4 dB at RES 0.5 (it is the vintage thinning, and gets worse with RES).
- The ladder's peak at FREQ is higher at BASS 1 than at BASS 0; MODEL switches are matched at the default BASS 1.

### Benchmark (CPU)

Release, thread CPU, gate 25 % on the max; two runs (mean / p99 / max):

| Case | Run 1 | Run 2 |
|---|---|---|
| Waveguide | 5.35 / 7.08 / 10.39 % | 5.31 / 6.92 / 9.83 % |
| Waveguide all filters (SVF) | 10.00 / 12.67 / 16.18 % | 10.18 / 12.66 / 16.33 % |
| Waveguide all ladders (LADDER 24, DRIVE 0.5, FREQ LFOs) | 14.32 / 17.47 / 21.12 % | 14.68 / 17.88 / 20.99 % |
| Waveguide ladders switching (MODEL toggled on all 7 filters every 4 blocks) | 13.86 / 19.48 / 24.79 % | 14.13 / 19.90 / 24.70 % |

All cases are under the gate. The ladder costs about 4.3-4.5 points of mean over the SVF. The switching case is the tight one (0.2-0.3 points of headroom; earlier builds measured 24.0-24.4 % and once 25.65 %). It is a worst case the UI cannot produce, because MODEL and SLOPE are menus and not LFO targets. The engine fade of 512 samples was kept by a controller ruling at this stage; 192 (one constant, `kEngineFade`) measured about 22 %. **It changed to 192 in the SCREAM work** (the spec-approved fallback): with 512 the first DIODE spike missed, "screams switching" at 30.04 % max and "ladders switching" at 27.75 %; at 192 they read 19.1-20.6 % and 20.5-21.6 %. See `docs/engines/FILTERS.md` "Switching". No nonlinearity was cut and the ladder stays at 2x.

### Pending checks (user)

Listening:
- A KarplusStrong or PitchSweepDrum bassline through LADDER LP 24, FREQ sweep with RES 8-12: Moog bottom end, no thinning at BASS 1, vintage thinning as BASS goes to 0.
- A kick through LADDER LP 24 at 80-150 Hz with high RES: weight kept.
- RES 20 on the ladder: a round, playable sine.
- DRIVE sweep on the ladder: thickens, Model D-like grit at the top.
- MODEL and SLOPE switches while playing: no clicks, no level jumps.
- Old sessions sound the same.
- BASS by ear, since it is the input boost rather than the spec's preferred method.

Manual:
- The FILTER row on LADDER is seven slots (about 520 pt) inside a horizontal ScrollView. It has not been checked by eye at the 1080 pt minimum window, in TRACK and MASTER views.
