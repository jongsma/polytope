# SCREAM Filter (Filter Stage 3) -- Design

**Date:** 2026-10-19
**Target version:** v0.10
**Status:** implemented (listening checks pending)
**Branch:** `feat/scream-filter`, stacked on `feat/ladder-filter` (not yet merged)
**Parent spec:** `docs/plans/2026-10-17-track-filter-design.md` (stage 3 outline, shared architecture)
**Builds on:** `docs/plans/2026-10-18-ladder-filter-design.md` (MODEL / SLOPE / BASS, generalised fades, level-match rules), `docs/plans/2026-10-18-filter-drive-design.md` (DRIVE front end)
**Research:** `docs/plans/2026-10-17-filter-research.md` (2.3 table rows "Diode ladder" and "Sallen-Key", 2.4, 2.5, 2.8, 2.9; references St06, PEB19, Za20 5.8 / 5.10, Pi-AN5 / AN-6, FC10, CF08)

## Intent

The third filter model, **the ladder's rowdy brother** (user): the
**overdrive and rough, screaming resonance** of the user's EMS Synthi AKS
filter, with a Korg MS-20 style voicing beside it. It keeps a bit of the real
character but **stays within reason**, so the scream does not drown the drum.
The point is a clear distinction between the three filters: SVF clean and
musical, LADDER round and fat, SCREAM rough and aggressive.

## Decisions (user, 2026-10-19)

| Question | Decision |
|---|---|
| What it is for | The overdrive and rough screaming resonance of the Synthi AKS filter. |
| How wild | Keep a bit of the character, but within reason: the counterpart to the ladder, distinct from it, not swamping the drum. |
| Structure | **One** new MODEL entry with a switch inside it between the MS-20 voicing and the Diode voicing. |
| Names | Model **SCREAM** (from the user's "Screaming diode"); voicings **CLIP** (MS-20 style) and **DIODE** (Synthi style). No brand names in the UI (App Store). |

Carried over (user, earlier specs): every filter model works on all tracks
and the master; the RES knob keeps its scale and each model maps it; DRIVE is
part of the filter; old sessions sound the same; drift stays in the backlog.

## Goals

- **Distinct, rough character.** At the same knob settings SCREAM sounds
  clearly dirtier than LADDER: its resonance clips and distorts (odd and even
  harmonics), its self-oscillation is a rough, harmonically rich tone rather
  than a sine, and DRIVE pushes it into grit sooner.
- **Two voicings.**
  - **CLIP** (MS-20 style): a 2-pole Sallen-Key filter (the Korg35 topology)
    with clipping diodes in the resonance feedback, so the resonance clips
    asymmetrically and screams; nasal and aggressive.
  - **DIODE** (Synthi style): a 4-stage diode ladder (stages coupled, not
    buffered), squelchier and looser than the Moog ladder, with an easy, loud,
    rough self-oscillation.
- **Within reason.** The scream sits near the other models' levels; a
  full-scale kick through a screaming SCREAM stays bounded; switching to or
  from SCREAM is not a level jump at low RES.
- **Same behaviour as the other models everywhere else.** Per-sample ramps, no
  clicks on any switch (including CLIP <-> DIODE), tracks and master, live and
  export, LFO targets, NaN fallback, hostile params, zero allocation.

## Non-goals

- Random or drifting pitch (the real Synthi's instability): drift stays in the
  backlog for all models. Any level-dependent detune that falls out of the
  nonlinear model is fine, within the tuning bars below.
- Fitting constants to measurements of the user's Synthi AKS or an MS-20 (by
  ear against the descriptions in the research; a hardware fit can come later).
- New knobs beyond the VOICE switch.
- Changing the SVF or LADDER sound.

## Anti-goals

- A SCREAM that sounds like the ladder with more RES (no distinct character).
- A scream that drowns the drum: self-oscillation or resonant peaks far louder
  than the other models.
- Clicks or level jumps on MODEL, SLOPE, TYPE or VOICE switches.
- Any change to old sessions.

## Controls

| Control | Values | Default | Notes |
|---|---|---|---|
| MODEL | SVF, LADDER, SCREAM | SVF | SCREAM is new (index 2). Crossfades like the other model switches. |
| VOICE | CLIP, DIODE | CLIP | New `LabeledMenu`, shown only while MODEL is SCREAM. Crossfades. Not an LFO target. |
| SLOPE | 12, 24 | 12 | Applies to SCREAM: CLIP is natively 12 dB, DIODE natively 24 dB; the other slope of each is the builder's call (see Sound), documented. |
| TYPE | LP, HP, BP, NOTCH | LP | All four on both voicings (the user chose all types for the ladder; same rule). |
| BASS | 0...1 | 1 | Now shown on LADDER and SCREAM. Same meaning: 1 keeps the low end under resonance, 0 is the authentic thinning. |
| FREQ, RES, DRIVE | unchanged | | |

**Row order (Claude's call, so switching never moves a control under the
pointer):** FREQ, RES, DRIVE, MODEL, SLOPE, TYPE, [BASS on LADDER or SCREAM],
[VOICE on SCREAM]. Going LADDER -> SCREAM only adds VOICE at the end;
SVF -> SCREAM adds BASS and VOICE at the end. The menus never move. VOICE
tooltip: "SCREAM voicing: CLIP clips the resonance like a Sallen-Key with
diodes, DIODE is a diode ladder".

The master view shows the same section bound to the master's state, with no
LFO rings (unchanged rule).

## Sound

Both voicings run inside the existing 2x halfband loop, behind the shipped
DRIVE stage, with double state, solved zero-delay (fixed-pivot linearisation,
as SVF and LADDER; a corrector pass is allowed as on the ladder). Placement of
the nonlinearities is the builder's, guided by research 2.4: the clipping
diodes in CLIP's feedback path (asymmetric, the source of the uneven
resonance); per-stage saturation in DIODE.

### Numeric targets (both voicings, BASS 1 unless named)

- **RES feel and level match** (same rules as the ladder, so switching models
  is not a jump): small-signal gain at FREQ for every type within 3 dB of the
  SVF at the same slope and type at RES 0.707, 2, 5 and 10; passband level
  match at RES 0.707 within 1 dB at the ladder's points (LP at FREQ / 10, HP
  at FREQ x 4, BP at its peak, NOTCH at FREQ / 10 and FREQ x 4; NOTCH depth at
  FREQ at least 30 dB).
- **Self-oscillation:** starts between RES 15 and 20; at RES 20 from silence it
  sustains, level within -12...-3 dBFS (the other models' window), stable
  (last 0.5 s within 1 dB of the 0.5 s before), in tune within 10 cents up to
  2 kHz and 25 cents above (looser than LADDER's 5 / 15: rough is allowed,
  out of tune is not).
- **Roughness (the distinction, measured):** at RES 20 self-oscillating at
  440 Hz, the third harmonic is at least 15 dB above LADDER's under the same
  conditions, and the second harmonic is at least -40 dB re the fundamental
  (asymmetry present) for CLIP. At RES 10 on a -12 dBFS sine at FREQ, SCREAM's
  THD is at least 2x LADDER's. The builder documents the measured numbers for
  both voicings.
- **Within reason:** a full-scale kick (`syntheticKick()`) through LP 100 Hz
  at RES 20 stays finite with peak at most 2.5 at BASS 0 and 1, DRIVE 0 and 1;
  at RES 16 (resonant, not yet oscillating) at most 2.0.
- **BASS:** at BASS 1, LP passband at FREQ / 10 within 1.5 dB of its RES 0.5
  level for every RES below the oscillation start; at BASS 0 it drops with RES
  (monotonic). Method is the builder's (the ladder's loop-input boost is the
  precedent), documented.

### Slopes

- CLIP 12 is the native 2-pole Sallen-Key. CLIP 24 is the builder's call (for
  example the SK into a second, clean 2-pole at Q 0.707, as the SVF 24 does),
  with the resonance and clipping on the SK stage.
- DIODE 24 is the native 4-stage diode ladder. DIODE 12 is the builder's call
  (a 2-pole tap or mix of the ladder, as the ladder's LP 12), with an
  oscillation trim if needed so its scream level stays in the window.
- Every slope / type meets the numeric targets above.

### Switching

MODEL, SLOPE, TYPE and VOICE changes all use the shipped nested crossfade
(retarget from the current mix): engine changes (including CLIP <-> DIODE,
which are separate engines) use the engine fade length (512 when written; 192 since the SCREAM work, Results deviation 1), TYPE
uses 192. The rules for clearing or seeding the incoming engine follow the
ladder's precedent; the builder documents them for SCREAM.

## Architecture

- **C++:** new files for the two voicings (for example `Scream.h` /
  `Scream.cpp`, or one file per voicing), reusing `Halfband2x`, the DRIVE
  stage, ramps and the fade stack. `GDSP_FILTER_MODEL_SCREAM = 2`;
  `GDSPFilterParams` appends `int32_t voice;` (`GDSP_FILTER_VOICE_CLIP = 0`,
  `GDSP_FILTER_VOICE_DIODE = 1`); `gdsp_abi_version()` 6 -> 7. Hostile values:
  unknown model -> SVF (unchanged), unknown voice -> CLIP. `FilterChannel`
  holds state for all engines (no allocation on any switch). The tap table
  grows with the new engines (`tapRange` / `tapEngine` / `filterTap` stay the
  single source).
- **Swift:** `FXState.filterVoice: Int = 0`, `TrackFXUIState.filterVoice:
  Double = 0` (Codable key `filterVoice`, clamped 0...1, in `fxGroupDoubles`),
  model clamp widened to 0...2, both `SequencerEngine` copies, `bypassedFXState`
  keeps it, `filterParams` passes it. No new `ModTarget`.
- **Presets:** absent `filterVoice` -> CLIP; absent model unchanged (SVF).
  Old sessions bit-identical.
- **Export:** unchanged path (primed bank).

## CPU

Add a release-benchmark case "Waveguide all screams" (every track and the
master on SCREAM, DIODE, 24 dB, DRIVE 0.5, FREQ LFOs). Its thread-CPU max must
stay under the 25 % gate. If it does not, stop and report numbers; cutting
nonlinearity or oversampling needs the user's approval. The existing cases
("all filters", "all ladders", "ladders switching") must still pass.

## Testing

New (SCREAM, both voicings unless named), in a new `ScreamFilterTests.swift`:
small-signal response against each voicing's linear model at 2x (0.1 dB where
above -40 dB, low test level, BASS 0, DRIVE 0); RES feel and level match vs
the SVF; self-oscillation (110, 440, 1760, 7040 Hz) start, window, stability
and tuning; roughness vs LADDER; kick bounds; BASS hold and BASS 0 drop;
switches (MODEL into and out of SCREAM, VOICE, SLOPE, TYPE, including during
an active fade and while self-oscillating) without clicks, spikes or dropouts;
prime and chunk invariance; zero allocation, hostile params (including bad
voice), NaN fallback; a SCREAM fingerprint pin per voicing. Swift: old preset
defaults (voice CLIP), round trip with the master keeping its own voice,
bypass keeping model and voice, model clamp 0...2. All existing pins
(`bitIdentity`, `driveZeroPinned`, `ladderBitIdentity`) unchanged.

Listening checks (user): a drum loop through SCREAM CLIP and DIODE with a FREQ
sweep at RES 8-14 (rough, aggressive, clearly unlike the ladder); RES 20 on
both voicings (a rough scream that does not drown the drum); DRIVE sweep
(grit early); MODEL A/B between LADDER and SCREAM while playing (no jumps);
VOICE switch while playing; old sessions unchanged.

## Docs

`docs/engines/FILTERS.md` (SCREAM section: both voicings, structure,
nonlinearity placement, RES map, BASS, slopes, roughness numbers, switching,
tests, CPU), `docs/UI_GUIDELINES.md` (FILTER line), `TODO.md`, `docs/testing.md`,
`README.md` if it lists filter models, parent spec Results pointer, this
spec's Results.

## Clarifications (Claude's calls after the builder check, for review)

1. **CPU first.** Plan a CPU spike before anything else: a minimal CLIP and
   DIODE inner loop in the bank, benchmarked in release, before tests, Swift or
   UI work. Every existing benchmark case ("all filters", "all ladders",
   "ladders switching") must still pass with the larger channel. Dropping
   `kEngineFade` from 512 to 192 is pre-approved if a switching case misses
   the gate (it was the ladder's documented fallback); cutting nonlinearity or
   oversampling still needs the user's approval.
2. **Priority when targets conflict.** Hard: tuning, the self-oscillation
   window and stability, the kick bounds, the 3 dB RES-feel / level match and
   the old-session pins. Roughness is a minimum to tune by ear above: the
   roughness bars are measured on LP only (LP 12 for CLIP, LP 24 for DIODE)
   and the H2 bar applies to CLIP only (DIODE may be symmetric). If roughness
   cannot reach its bars without breaking a hard target, keep the hard target
   and report the numbers.
3. **Live engines in a fade.** The existing nested fade stack's capacity is
   kept; any number of engines may run while their weights are non-zero
   (three is a legal worst case during a retarget). Add a release-benchmark
   case "Waveguide screams switching" that toggles MODEL between LADDER and
   SCREAM and VOICE between CLIP and DIODE every few blocks on every filter;
   it must pass the gate (with the 192 fallback if needed). A self-oscillating
   DIODE handing over during a retarget is covered by the switch tests
   (no spike above the larger steady peak + 1 dB, as for the ladder).

## Left to the builder

Placement of the nonlinearities in each voicing; the RES -> feedback maps;
the BASS method; CLIP 24 and DIODE 12 constructions; seeding / clearing rules
on switches into SCREAM; constants (diode asymmetry, headroom). Each choice is
documented in `FILTERS.md` with its reason and measured numbers.


## Results

> **Superseded in part (2026-10-19):** the filter character pass (`docs/plans/2026-10-19-filter-character-design.md`, see its Results) replaced the SVF-match RES rules and level matching below, the BASS method, and the ladder / SCREAM saturation described here. The Results below record the state before that pass.

Implemented on `feat/scream-filter` (commits `a7815c6`, `492c35c`, `990d680`,
`3284e78`, `5322c74`, `d79c5fe`, `7f06b3f`, `15d0a8e`, then the docs). Reference:
`docs/engines/FILTERS.md` "SCREAM model" and "Scream CPU" (full tables there).
Full `swift test`: 1271 tests, 141 suites, all pass, one known issue (the
ladder TYPE + SLOPE step, below). ABI 7.

### Numeric targets (measured by the tests' own method)

| Target | CLIP 12 | CLIP 24 | DIODE 12 | DIODE 24 | Bar |
|---|---|---|---|---|---|
| Small signal vs linear model (worst) | 0.012 | 0.011 | 0.013 | 0.012 dB | 0.1 |
| Gain at FREQ vs SVF, LP / HP / BP, RES 0.707-10 (worst) | 0.00 | 0.01 | 0.00 | 0.02 dB | 3 |
| NOTCH depth | -133.2 | -163.1 | -137.0 | -137.3 dB | < -30 |
| Level match, RES 0.707, worst of five points | 0.00 | 0.00 | 0.21 | 0.62 dB | 1 |
| Oscillation start (RES) | 17.0 | 17.0 | 17.0 | 17.0 | 15...20 |
| Self-osc level at 440, RES 20 (BASS 0 = 1) | -7.50 | -10.51 | -10.81 | -10.72 dBFS | -12...-3 |
| Self-osc cents 110 / 440 / 1760 / 7040 | -0.1 / -0.1 / -0.2 / +2.7 | -0.1 / -0.1 / -0.2 / +2.6 | -5.0 / -4.9 / -3.6 / +19.8 | -5.0 / -4.9 / -3.6 / +19.4 | 10 (to 2 kHz) / 25 |
| Drift | <= 0.001 | <= 0.001 | <= 0.018 | <= 0.015 dB | 1 |
| Kick RES 16, worst BASS x DRIVE | 1.522 | 1.258 | 1.445 | 1.099 | 2.0 |
| Kick RES 20, worst | 1.571 | 1.300 | 0.876 | 1.170 | 2.5 |
| BASS 1 hold, RES 0.5...16 (max dev) | 0.18 | 0.09 | 0.05 | 0.06 dB | 1.5 |
| BASS 0 at RES 0.5 / 2 / 5 / 10 | 0 / -3.15 / -3.82 / -4.04 | -1.28 / -3.57 / -4.03 / -4.19 | -12.4 / -20.1 / -23.0 / -24.3 | -16.2 / -22.3 / -24.2 / -25.0 dB | monotonic |
| H2 / H3 at RES 20, 440 Hz | -31.2 / -33.5 | - | - | -170 / -35.3 dB | H2 >= -40 (CLIP); H3 >= -37.5 |
| THD at RES 10, -12 dBFS | 3.63 % (10.2x) | | | 0.897 % (2.53x) | >= 2x LADDER (0.354 %) |

The roughness bars are measured on CLIP 12 and DIODE 24 only (spec Clarification
2). LADDER LP 24 in the same test: H2 -168.6, H3 -52.5 dB, THD 0.354 %. Switching
(bar 3x curvature, 1.5x mid-fade, +1 / -3 dB oscillating handovers) and the
other tables are in `FILTERS.md`. Pins: `clipPin` 13740001810760567627, `diodePin`
15059268086310736340; `bitIdentity`, the three `driveZeroPinned` pins and
`ladderBitIdentity` unchanged.

### Benchmark (CPU)

Three release runs, thread CPU max (gate 25 %): all screams 19.10 / 18.75 / 19.85;
screams switching 21.55 / 21.34 / 20.48; ladders switching 19.06 / 19.27 / 20.57;
all ladders 19.15 / 26.73 (miss) / 18.22; all filters 24.39 / 13.27 / 13.29;
Waveguide 6.82 / 7.17 / 7.19. Means: 14.45 (screams), 14.21 (screams switching),
14.10 (ladders), 9.76 (all filters), 5.20 (Waveguide). The 26.73 is a one-block
spike in one run, with mean and p99 unchanged; "Scanned heavy" had one of 33.34 %
in run 3. See `FILTERS.md` "Scream CPU" for the table.

### Deviations from the spec

1. **`kEngineFade` is 192, not 512** (pre-approved fallback, Clarification 1).
   The first DIODE spike missed at 512 ("screams switching" 30.04 %, "ladders
   switching" 27.75 %). This also changes the ladder's engine fades; its spec is
   updated.
2. **DIODE needed CPU cuts that were not nonlinearity or oversampling:** one
   division per elimination, one elimination per tick, float `tanh` for pivot
   gains, and a rational soft clipper `x (27 + x^2) / (27 + 9 x^2)` on the stage
   diodes (within 0.024 of tanh). The stage saturation is nearly inactive at the
   scream (headroom 30, chosen so it does not detune the coupled poles: headroom
   2 measured -180 cents); DIODE's roughness comes from the loop tanh driven past
   oscillation and from the coupled topology.
3. **Oscillation trims cut the HP and NOTCH passbands at high RES (DIODE, by
   ruling).** Hann-probe curve (dB): HP @ 4 x FREQ -2.2 / -12.5 / -24.7 / -36.9
   at RES 17 / 18 / 19 / 20; NOTCH @ FREQ / 10 -3.4 / -14.7 / -22.7 / -28.3;
   NOTCH @ 4 x FREQ -6.2 / -22.0 / -36.1 / -47.6. A MODEL switch to DIODE HP or
   NOTCH at RES 17-20 is a level jump. Without the trims DIODE HP screamed at
   +7.0 dBFS and NOTCH at +5.7. CLIP HP -5 dB at RES 20 (the ladder's HP 12 trim
   is -6 dB). Listening check.
4. **DIODE at BASS 0 is about -16 dB at RES 0.5** (min k 5.46) and -25 to
   -35 dB at RES 10-20 (measured, 0.001 sine at 100 Hz, FREQ 1000, LP 24:
   -24.8 dB at RES 10, -25.6 at 16, -28.5 at 18, -35.5 at 20; CLIP -4.2 to
   -4.7); by ruling. A BASS LFO on DIODE LP is a large level sweep. Listening check.
5. **DIODE LP 12 is (y2 + y4) / 2, not the y2 tap** (the ladder's precedent):
   y2 alone broke the RES 16 kick bar (2.24 against 2.0). Cost: +3.6 dB at FREQ / 2
   at RES 0.707 against the SVF 12.
6. **DIODE HP is `s^4 + 3 s^3`, not a pure `s^4`** (the coupled ladder's slow
   transition left 4 x FREQ 3.3 dB under the SVF 24); the stopband is 18 dB per
   octave.
7. **CLIP 24 rotation pair is LP's for every type** (a per-type sign measured
   worse); CLIP 24 HP -> LP while screaming at 50 Hz peaks +0.97 dB (bar +1).
8. **Seeding.** The clean section of CLIP 24 is seeded (`seedClipClean`), not
   cleared. Scream fades rescale each tap from the mix's BASS boost to its own;
   the ladder keeps its shared boost because of its pin.
9. **Test design.** `screamSwitchSmooth` compares against the largest steady
   curvature among the configs the schedule visits, not the SVF LP 12 the ladder
   test uses (CLIP HP alone reads 2.6 steady; the "spike" is a smooth resonant
   burst).
10. **Process.** The CPU spike grew into the implementation; the constants were
    tuned with a scratch C++ harness before `ScreamFilterTests` was written, so
    the first Task 1 tests were not seen failing first (mutations were run
    after). The DIODE trim test was re-recorded with a Hann probe when the
    rectangular window turned out to leak.
11. **Debug API.** `gdsp_debug_scream_feedback` was added (test-only).

### Known behaviours and issues

- Ladder: a simultaneous TYPE + SLOPE step HP 24 -> LP 12 reads 3.99x its steady
  curvature (per-block k ramp corner); recorded with `withKnownIssue` in
  `ladderSlopeTypeStep`; TODO entry. The cleanest fix moves `ladderBitIdentity`.
  `withKnownIssue` swallows a failure of any size, so the test also asserts a
  hard bound outside it, `lp.got <= 5 * lp.base` (measured 3.99x, 4.73 / 1.19).
- Ladder HP self-oscillates 2.7 / 4.7 dB above the SVF HP at RES 20 (unchanged).
- DIODE roughness margin is thin (H3 2.2 dB over the bar, THD 2.53x against 2x);
  DIODE 7040 Hz is +19.4 cents (bar 25).
- The bench max shows single-block spikes (see Benchmark).

### DIODE SLOPE + TYPE step (final review)

The ladder's k-ramp corner (TODO.md, `LadderFilterTests.ladderSlopeTypeStep`) is
also in DIODE. `ScreamFilterTests.diodeSlopeTypeStep` reuses
`LadderFilterTests.slopeTypeStep` on SCREAM params (FREQ 800): DIODE HP 12 ->
LP 24 3.20x its steady curvature at RES 14 (2.73x at RES 6), LP 24 -> HP 12
3.24x (2.72x), HP 24 -> LP 12 2.79x / 2.44x, HP 24 -> NOTCH 12 1.83x / 2.35x;
CLIP worst 1.96x. The HP 12 <-> LP 24 rows at RES 14 are a known issue with a 5x
hard bound; the rest are asserted at <= 3x. One fix for ladder and DIODE.

### Pending checks (user)

Listening:
- A drum loop through SCREAM CLIP and DIODE with a FREQ sweep at RES 8-14 (rough,
  aggressive, clearly unlike the ladder).
- RES 20 on both voicings: a rough scream that does not drown the drum.
- DRIVE sweep: grit early.
- MODEL A/B between LADDER and SCREAM while playing: no jumps.
- VOICE switch while playing.
- DIODE HP / NOTCH at RES 17-20: the level drop (28-48 dB) on a MODEL switch.
- DIODE at BASS 0: -16 dB at RES 0.5, -25 to -35 dB at RES 10-20; a BASS LFO
  on DIODE LP at RES 10-20 is a large level sweep.
- A RES LFO on DIODE HP across 16-20 (the trimmed level step at the oscillation
  point).
- The ladder TYPE + SLOPE tick: HP 24 <-> LP 12 while playing.
- Old sessions unchanged.

Manual: the SCREAM FILTER row is 8 slots; not checked by eye at
the 1080 pt minimum window, in TRACK and MASTER views.
