# Ladder Warmth and Resonance Character -- Design

**Date:** 2026-10-24
**Status:** implemented 2026-10-25 on `feat/ladder-warmth`; by-ear tuned and approved by the user 2026-10-25 (plan: `docs/plans/2026-10-24-ladder-warmth-resonance-plan.md`); approved 2026-10-24
**Branch:** continue on `feat/audio-thread-safety` (stacked on the filter work; everything merges together after the listening test)
**Source:** user, 2026-10-24, after the ladder weight round and the DIODE top stage: "a bit of improvement but still I am not happy. With the resonance between 15 and 20 both SVF and Ladder sound extremely similar. I am missing the warmth in the Ladder filter." After the research renders: "the combo versions sound a whole lot better", then "a bit less harsh", then on the softened variant: "this sounds good".
**Research:** `docs/plans/2026-10-24-ladder-warmth-resonance-research.md` (diagnosis section 2, prior rounds 3, proposals 5, prototype 7, harshness follow-up 9). The approved variant is the research's `s_all`; `s_allmk` is the fallback.
**Related:** `docs/plans/2026-10-21-ladder-fatness-diode-top-design.md` (the previous round, whose weight bars stay), `docs/plans/2026-10-19-filter-character-design.md`, `docs/engines/FILTERS.md`.

## Why

The research measured that between RES 15 and 20 the LADDER and the SVF are the same
device to the ear: the same resonator (RES 15: Q 22.7 against 24.7 / 38.4, passband
within 1-2 dB), the same oscillator (RES 20: -12.4 against -11.7 dBFS, both pure sines
with H2 below -150 dB, both in tune within a cent), and the same ring between kicks on a
130 BPM loop (identical within 0.2 dB at RES 15-17). Every earlier round had made the
ladder equal the SVF on one more axis and pinned it with a parity bar, and the one lever
every round pulled for warmth, hotter in-loop tanh stages, cannot work on a kick or bass
through an LP at 100-300 Hz: its harmonics are odd and above FREQ, where the ladder's own
slope removes them (a headroom-0.5 variant gave 29 % THD on a sine and only compression on
drums). The shipped ladder has zero even-order content, like the SVF.

The approved prototype adds what a transistor ladder has and the model lacked: even
harmonics from pair mismatch (which survive a low cutoff), a resonance that ducks into
each hit and swells back, an oscillator that sings from RES 17 where the SVF still rings
linearly, and a ring whose pitch settles like a free-running analog oscillator. The
harshness the user heard in the first prototype was measured as ring x body
intermodulation at the kick's pitch (-20.8 / -23.4 dB re the ring at RES 18.5 / 20, against
-25.6 / -34.5 shipped) and a RES 18.5 ring 3 dB above the SVF's; the softened variant
returns both to the shipped ladder's and the SVF's levels while keeping the warmth.

## Decisions (user, 2026-10-24)

| Question | Decision |
|---|---|
| Direction | **The research's `s_all`**: asymmetric stage outputs with a symmetric input pair, 8 Hz output high-pass, law top t^0.8, breathing resonance with the smoothed slow detector, thermal pitch sag with its static part trimmed out. |
| Ring level | **Oscillation make-up reference stays 1.75** (RES 20 ring -12.4 dBFS). `s_allmk` (reference 1.47, ring 1.6 dB lower everywhere above RES 16.5) is the fallback if the user wants it quieter after listening; it is one constant. |
| Not taken | Full-strength asymmetry (alias margin 0.3 dB, IM +8 dB); the asymmetric input pair; law top t^0.6 (RES 18.5 ring 3 dB over the SVF); a feedback-path low-pass (nothing to remove, detunes the loop); hotter stages; a ladder-native DRIVE; RES-dependent bass loss (listening option only, not in this design). |
| Controls | No new controls, no param keys, no UI change. All constants internal. |

## What changes

All of it is in C++ under `Sources/GroovyDSP/` (the layer rule: real-time work in C++;
Swift publishes nothing new). Every function on the audio path is `GDSP_NONBLOCKING`,
allocates nothing, and is compiled with `-ffp-contract=off` like the rest of the target.
No saturator inside the loop self-sustains: the new pivots have unity slope at 0; their
local slope peaks at 1/n (1.0145) at x = -b, and the describing-function gain stays at or
below 1 (final review, Minor 1). The breathing only lowers k, the thermal term only lowers
g, and the make-up stays on the outputs.

### 1. Asymmetric stage pairs (`Ladder.h`, `LadderState::tick`)

- Each stage-output pivot y1...y4 becomes an asymmetric tanh with a fixed bias in units
  of the headroom H: `kBias[4] = {+0.15, -0.125, +0.10, -0.15}` (alternating signs like
  mismatched pairs; about 4-8 mV against 2 Vt of 52 mV). The input pair u (the feedback
  sum, the loop saturator) **stays symmetric** (`tanhXdX`, libm, as today): the research's
  `s_symu` measured 2-3 dB less ring x body intermodulation than biasing u, with the
  warmth kept.
- Pivot gain: `asymPivot(x, b, tb, n) = (padeTanh(x + b) - tb) / (n x)`, with
  `tb = tanh b` and `n = 1 - tb^2` precomputed constants per stage, and `1 - tb x` for
  `|x| < 1e-4`. `padeTanh` is the same [7/6] Pade polynomial as `ladderPivot`, returning
  +-1 beyond `|x| >= 4.9718` (where the rational form reaches 1, so it is continuous).
  Dividing by `n` gives **unity small-signal slope**, so the linear response, the RES law,
  the oscillation threshold (k = 4), `ladderSmallSignal` and the law tests are unchanged;
  only the two half-waves compress at different levels.
- Effect (measured, half strength): ring H2 -44.7 dB at RES 20 (shipped -177), passband
  H2 -31.0 dB on a 0 dBFS 100 Hz tone (shipped -166), H3 and above unchanged, THD 11.9 %
  (shipped 11.5 %), alias at DRIVE 1 -29.1 dB (shipped -29.1), kick bounds and held-tone
  bar inside. The rectified DC inside the loop also shifts the operating point with
  level (the Moog "bias shift"), which is why the pitch trim is re-fitted (part 5) and
  the output is high-passed (part 2).
- `ladderPivot` stays for reference and tests; `tanhXdX` stays on u.

### 2. 8 Hz output high-pass (`Filter.h` `FilterChannel`, `Filter.cpp` `tapsOne`)

- One TPT / one-pole high-pass per side at **8 Hz**, double state, on the **ladder
  engine's output sum** in `tapsOne`, both the steady path (the single tap) and the fade
  path (the weighted sum of the ladder's taps), at the 2x rate before the halfband.
  Coefficient from the sample rate per block (`1 - exp(-2 pi 8 / (2 sr))`, 5.7e-4 at
  88.2 kHz), not a hard-coded constant.
- Which taps: all of them, by placing it after `ladderSelect`. LP 24 and LP 12 carry the
  ring's DC directly (measured -0.0125 with the RES 20 ring, -38 dBFS); HP 24 / HP 12 /
  BP mixes have a zero DC coefficient sum in the linear model, but with per-stage
  asymmetric DC shifts the sum is not exactly zero, and NOTCH's `B t0` term passes DC, so
  one filter on the sum is the simple and complete answer. Cost 2 flops per 2x sample.
- Side effect: -0.65 dB at 20 Hz, -0.17 dB at 40 Hz, under 0.05 dB from 80 Hz; the kick's
  30-200 Hz band moves by less than 0.2 dB (bar -1.5...+2 dB re SVF 24). If listening says
  the sub lost weight, 5 Hz (-0.27 dB at 20 Hz, DC settles in about 30 ms instead of 20)
  is the alternative; see Open questions.
- State: `ladHp[2]` in `FilterChannel`, cleared by `resetEngine(kEngineLadder)`, in
  `finite()`, started at 0 on a handover into the ladder (`seedTap`; the seeded
  resonance pair carries no DC).

### 3. RES law top: t^0.8 above the oscillation point (`Ladder.cpp`, `ladderFeedback`)

- `return 4.0f + (kTopK - 4.0f) * std::pow(t, 0.8f);` for RES 16.5...20 (was `t * t`):
  k = 4.20 / 4.57 / 5.0 at RES 17 / 18.5 / 20 (was 4.02 / 4.33 / 5.0). Below 16.5 and at
  20 nothing changes; `pow` runs per block in `sanitize`, as `ladderLawK` already does.
- Effect (measured): free ring at RES 17 / 17.5 / 18.5 -20.5 / -17.8 / -14.9 dBFS at
  every FREQ (shipped -31 / -24.9 / -18.4 at 1 kHz after 2 s, and no onset in 4 s at
  150 Hz); onset at 150 Hz 1.0 / 0.6 / 0.4 s; ring before the next kick on the 130 BPM
  loop at RES 18.5 -18.8 dBFS (shipped -22.3, SVF 24 -18.1). Oscillation still starts at
  RES 17.0 from silence (RES 16.5 tail -116 dBFS), inside the 16...17.5 bar.

### 4. Breathing resonance (`Filter.h` `FilterChannel`, `Filter.cpp` `gdsp_filter_process` / `tapsOne`)

- Per side, a peak detector on the **drive-stage output** (after DRIVE, before BASS and
  the ladder, the same signal the DIODE top stage detects): `env` with **attack 5 ms,
  release 300 ms**, then a one-pole **15 ms smoother** `envS`. The ladder gets its **own**
  two-float state (`LadderBreath { float env, envS; }` or two arrays in `FilterChannel`),
  not `DiodeTop`'s: the DIODE's detector keeps 1 / 180 ms and its gain-computer
  semantics, and during a DIODE <-> LADDER fade both engines run at once.
- Per frame and side: `t = clamp((res - 15) / 5, 0, 1)` from the per-sample ramped
  `c.res`, `k_eff = k (1 - d t min(envS, 1))` with **depth d = 0.15**; a `LadderStep`
  (k, floor, shelf, bassK) is built from `k_eff` **per side**, so the BASS floor and shelf
  amounts and the NOTCH numerator's `bassK` follow `k_eff` exactly (otherwise the
  passband would pump by `(1 + k) / (1 + k_eff)` on every hit). Both 2x ticks of the frame
  use it. `LadderState::tick` receives `k_eff`, so `ladderPitchTrim` and `ladderMakeup`
  (functions of k) follow it; `ladderSelect` receives `k_eff` for the BP gain `(4 - k)`
  and `ladderOscTrim`. *(Superseded by the final fix wave: `ladderSelect` receives the
  frame's steady k for the type gains; see Results, "Final fix wave".)* The computation is **once per frame**, not per 2x sample as in the
  prototype (that was half of its CPU).
- Gating: the detector and the per-side step run only while the ladder engine has
  weight (steady tap or any fading ladder tap) **and** RES is above 15 at either block
  end; otherwise `k_eff == k` bit for bit and the states are cleared, so below RES 15 the
  breathing contributes exactly nothing (a test asserts this). A ladder that enters above
  RES 15 by a MODEL fade starts with a cold detector: the ring then blooms in over the
  fade, which is the right behaviour for a handover into an oscillating ladder (the
  seeded pair carries the oscillation, the first hit ducks it).
- Effect (measured, 130 BPM loop, LP FREQ 150, RES 20): the ring drops from -14.0 dBFS
  before a kick to -19.8 after it and swells back over the beat; kick peak 1.00 -> 0.85;
  at RES 18.5 the ring sits at -18.8 before the next kick; at RES 15 nothing. With the
  5 ms / 300 ms / 15 ms detector the loop's 2-5 kHz band stays at -159 dBFS (the first
  prototype's 1 ms attack following the kick's 52 Hz body put k ripple products at -131).
- Interactions: the DIODE top stage is untouched (own detector, own gating above 17). On
  the master channel the "drum" is the whole mix, so a master LADDER above RES 15 breathes
  with every hit, as the master DIODE pumps; that is the intended behaviour. Stereo: each
  side has its own detector, as the DIODE top; a centred source gets identical envelopes.
  Handovers: `seedTap` reads the ladder's output-unit scale `ladM` from the make-up at
  the current `k_eff` of that side.

### 5. Thermal pitch sag (`Ladder.h`, `LadderState`)

- One double per `LadderState`, `therm`, a one-pole of `|u| / H` with **tau 0.3 s** at the
  2x rate (coefficient `1 / (0.3 s * 2 sr)`, 3.8e-5 at 88.2 kHz, passed per block like
  `h`), and `g *= 1 - 0.004 min(therm, 1)` (**c = 0.004**, -6.9 cents at `therm` 1; the
  free RES 20 ring settles near 0.55, about -3.8 cents with the asymmetry's -0.5).
- **Static part folded into `ladderPitchTrim`**: the trim's `A`, `B` (cents per `e = k -
  4`) are re-fitted so that the free-running tail at 440 Hz, measured after 3 s at RES 17 /
  17.5 / 18 / 19 / 20, is within 0.1 cents, exactly the procedure that produced the
  current `11.5 e - 3.9 e^2`. The settled `therm` is a function of k only (the ring
  amplitude in units of H is), so one curve still holds at every DRIVE and FREQ. What
  remains audible is the dynamic part: a ring that blooms after a quench starts up to
  about 3.5 cents above its settled pitch and sags there over about a second; a loud hit
  resets it. The existing pitch bars (5 cents to 2 kHz, 15 above) are read on the settled
  tail, as today.
- Cleared with `reset()`, included in `finite()`, seeded 0 on a handover (the ring then
  starts in tune and sags, like a fresh bloom).

### 6. Oscillation make-up reference (`Ladder.h`, `LadderState::kMakeupRef`)

- **Stays 1.75**: RES 20 ring -12.4 dBFS (LP 24), held 0 dBFS tone at RES 20 +0.03 / -1.20
  dB re input at DRIVE 0 / 1, oscillating LADDER HP 24 -> SVF handover dip -0.65 dB.
- Fallback `s_allmk`: `kMakeupRef = 1.47`. Measured: RES 20 ring -14.0 dBFS (window
  -16...-5), ring before the next kick -21.0 / -15.9 dBFS at RES 18.5 / 20, kick bounds
  0.61 / 0.62, held tone -0.23 / -1.53 dB, every other bar unchanged. The swap is the one
  constant plus: re-measure `modelSwitchWhileOscillating` (the HP 24 -> SVF dip was -3.29
  dB at reference 1.2, bar -3; 1.47 sits between and must be checked), re-record
  `ladderBitIdentity`, and update the FILTERS.md figures. Decide after listening to the
  shipped build; do not ship both.

### What does not change

The SVF, CLIP and DIODE paths (their pins stay), the drive stage, the halfband, the BASS
shelf corner (FREQ / 2) and floor (0.27), the output gain 1.2, the stage headroom 1.2 /
0.8 and its DRIVE law, the RES law below 16.5, the fade and seeding machinery, the
`GDSPFilterParams` layout, the C API, the UI, the preset format.

## CPU budget and how to meet it

Reference: the ladder channel (halfband, drive, ladder) costs about 310 ns per stereo
frame in the research harness; the SVF 12 about 125. The release bench has "all
ladders" at 22.2-22.5 % and "ladders switching" at 22.6-24.4 % against the 25 % gate, and
the ladder's own share is about 4.5 points of that. Target: **at most +12 % on the ladder
channel** (about +37 ns per stereo frame), which is about +1.1 points on the bench cases.

| part | measured in the prototype | design | expected |
|---|---|---|---|
| asymmetric pivots | +5 % with the Pade offset form (+31...40 % with libm tanh, rejected) | Pade, constants `tb`, `n` precomputed; u stays libm as today | +5 % |
| thermal sag | within noise (+1 %) | one one-pole and one multiply per 2x sample | +1 % |
| output HP | within noise | 2 flops per 2x sample per side | +1 % |
| breathing | +12 % (detector on every frame, k_eff and BASS terms recomputed per 2x sample and side) | detector only above RES 15 with the ladder playing; k_eff and the per-side `LadderStep` once per frame; nothing per 2x sample | +3...5 % (the DIODE top's detector measured about +15...26 ns with a gain computer the ladder does not need) |
| total | +25 % (prototype) | | **+10...12 %** |

Plan to verify: add two bench cases that run LADDER tracks at RES 20 ("Waveguide all
ladders top", "Waveguide ladders switching top", mirroring the DIODE's two) so the
breathing and the law top are on the bench, and keep the existing RES 2 cases, where the
breathing must cost nothing because it is gated. Gate: every case under 25 % max on two
consecutive runs. If "ladders switching top" misses by under a point as "screams
switching top" did, the same controller ruling applies (mean and p99 far under the gate,
worst case beyond what the menus do), but the first lever is to make the breathing's
detector run per frame on `max(|ve|, |vo|)` of one side when the input is mono (not
attempted here; only if needed).

## Compatibility

- No param keys, no `GDSPFilterParams` change, no preset or session format change. Every
  existing LADDER preset keeps its FREQ / RES / DRIVE / BASS / TYPE / SLOPE values.
- Old sessions sound different on LADDER tracks, by design: even harmonics on loud
  passband material at every RES (H2 -31 dB on a 0 dBFS tone, falling with level, so
  about -40 dB at a drum body), a ring that sings from RES 17 and is 3-7 dB louder at RES
  17-18.5, a resonance that ducks on each hit and swells back above RES 15, and a ring
  pitch that settles by a few cents. Below RES 15 on quiet material the change is the
  passband H2 only. SVF, CLIP and DIODE tracks are bit-identical to today (their pins
  prove it).
- Pins: `ladderBitIdentity` re-recorded once (and again if the fallback make-up is
  taken). `bitIdentity`, `driveZeroPinned` (SVF), `screamBitIdentity` (CLIP and DIODE),
  `diodePin` untouched; the DIODE top keeps its own detector, so a DIODE track's render
  does not change.
- The research's renders and harness lived in a session scratchpad that no longer exists;
  the plan rebuilds the measurements as Swift tests in `LadderFilterTests` with the
  existing helpers (calibrated hits through `StreamedFidelity.streamed`, the 130 BPM loop
  builder from the DIODE top tests), which is where they belong anyway.

## Acceptance targets

Measured as the research does (LP 24, FREQ 1000 for sines, FREQ 150 for kick and bass,
BASS 1, DRIVE 0 unless named; the 130 BPM kick loop for the breathing). Research figures
for `s_all` in brackets.

### Existing bars that must keep holding

- `ladderSmallSignal` within 0.1 dB of the analytic linear TPT ladder (unity-slope
  pivots, unchanged below the knee); `ladderResLaw` prominence at RES 5 / 10 / 15 within
  1 dB of +7 / +12 / +23 dB (law below 16.5 unchanged); `ladderRes15Peak` at most +22 dB.
- Oscillation start between RES 16 and 17.5 [17.0; RES 16.5 tail -116 dBFS, RES 17 tail
  -20.5]; RES 20 level in -16...-5 dBFS [-12.4; fallback -14.0]; pitch within 5 cents to
  2 kHz and 15 above on the settled tail after the re-fitted trim [to measure; the
  unfitted prototype read -3.8 cents]; a 0 dBFS sine at FREQ / 4 damps the RES 20 ring by
  at least 6 dB [quenched to -34 dBFS].
- `ladderRes20HeldTone` at most +1 dB re input at DRIVE 0 and 1 [+0.03 / -1.20].
- `ladderKickBound` 2.0 at RES 20, BASS 0 / 1, DRIVE 0 / 1 [harness 0.66 / 0.68 at BASS 1;
  the test's own unprimed figure to be recorded].
- `ladderPassbandCompression`: -0.7...-2.6 dB and THD 3...12 % at 0 dBFS, RES 10 / 2
  [11.6 / 11.9 %: 0.1 point of margin at RES 2; if the fitted constants push it over,
  widen the cap to 13 % with the reason "stage asymmetry", the research's full-strength
  variant read 13.5 %].
- `ladderAliasDrive1` under -28.2 dB [-29.1]; `ladderDriveRange` at least 2.5x [to
  re-measure; the asymmetry adds the same H2 at both DRIVE ends].
- `ladderWeightVsSVF` 30-200 Hz within -1.5...+2 dB of SVF 24 on kick and bass at RES 2 /
  8 [the HP costs under 0.2 dB]; `ladderKickAttack`, `ladderBassHarmonics` no-regression
  bars as recorded [RES 2 / 8 are below the breathing and the law top; only H2 changes].
- `bassFloor` -8 dB, `bassHoldShelf` 1 dB, `ladderBass0Levels`; `ladderCutoffMovesWithLevel`
  0.3...0.95 octave; `ladderRingDampedByBody` -8.8...0 dB.
- Switching: `modelSlopeSwitchSmooth`, `typeRetargetSmooth`, `midFadeRetarget`,
  `ladderSlopeTypeStep` 3x, `modelSwitchLevel` 2 dB, `modelSwitchWhileOscillating` dip
  above -3 dB [-0.65 at reference 1.75; re-measure at 1.47 if the fallback is taken],
  `screamModelSwitchWhileOscillating` and the SCREAM handover bars into and out of LADDER.
- `screamRoughness` (DIODE THD at least 1.1x the ladder's) and `diodeSlopeVsLadder`
  [re-measure; the ladder's THD moves 11.5 -> 11.9 %].
- Prime, chunk invariance (long call equals 512-frame blocks, so the per-frame k_eff and
  per-block coefficients must not depend on the block length), zero allocation (`gdsp_malloc_counter`),
  hostile params, NaN input falls back to dry, `finite()` covers the new state.

### New bars

| bar | window | research |
|---|---|---|
| ring H2 re H1, free RES 20 ring at 440 Hz | -50...-38 dB | -44.7 |
| ring H3 re H1, free RES 20 ring | at most -45 dB (no new odd content) | -51.3 |
| passband H2 re H1, 0 dBFS 100 Hz, RES 2, DRIVE 0 | -35...-27 dB | -31.0 |
| output DC with the free RES 20 ring, after the HP (mean over 1 s) | under -60 dBFS | -38 before the HP |
| free ring at RES 17 after 3 s, 440 Hz | -24...-17 dBFS | -20.5 |
| ring 20 ms before the next kick, 130 BPM loop, RES 18.5 | within 2 dB of SVF 24's at the same knobs | -18.8 vs -18.1 |
| breathing at RES 20 on the loop: ring 60 ms after the kick re the ring before it; ring before the next kick re the undriven free ring | at least 4 dB under; within 1.5 dB | 5.8 dB; -14.0 vs -12.4 |
| breathing at RES 15 on the loop | ring envelope within 1 dB of the design with the detector forced off (and k_eff bit-equal to k below 15) | 0 |
| RES triangle 14...20 per block on the loop | largest sample-to-sample curvature within 3x the steady RES 20's (the DIODE top's bar) | to measure |
| ring x body sideband at ring +52 Hz re ring, 100-400 ms after a kick, RES 20 | at most -22 dB | -24.4 (shipped -34.5, SVF -52.5) |
| loop 2-5 kHz band, RES 20 | under -150 dBFS | -159 |
| pitch sag: ring 100 ms after onset from silence (RES 20, 440 Hz) re its pitch at 3 s | +1...+4 cents | +3.5 |
| HP: a 40 Hz 0 dBFS tone at FREQ 1000, RES 2 | within 0.3 dB of today | -0.17 by design |
| bench: "all ladders top", "ladders switching top" (RES 20), and the existing RES 2 cases | under 25 % max, two consecutive runs; RES 2 cases within 0.5 point of today | |

Nobody claims to have listened until the user has.

## Non-goals

- Changing the SVF, CLIP or DIODE paths, the drive stage, or BASS's corner and floor.
- New controls or param keys; a "ladder DRIVE" that bypasses the pre-filter stage.
- A different linear shape in RES 15-20 (same Q as the SVF by the law; the RES-dependent
  bass loss stays a listening option outside this design).
- Hotter stages, a feedback-path low-pass, full-strength asymmetry (all measured and
  rejected in the research).

## Listening checks (user)

Ladder against SVF on the kick loop at RES 15 / 17 / 18.5 / 20 (singing from 17, the duck
and swell at 18.5-20, the ring level at 18.5), the C2 bass at RES 12-20 (even harmonics,
no roughness), a FREQ sweep over the loop at RES 18.5, hats and a snare at FREQ 1000 and
RES 17 (presence band), the make-up reference 1.75 against 1.47 if the ring still feels
loud, the HP at 8 Hz on a sub-heavy kick (weight), a master LADDER above RES 15 on a full
pattern (the whole mix breathes), MODEL switches into and out of an oscillating LADDER.

## Docs

`docs/engines/FILTERS.md` (ladder structure: asymmetric stage outputs and the symmetric
input pair, the output HP, the law table's top, breathing, thermal sag, re-fitted trim;
Self-oscillation figures; Ladder tests table; Ladder CPU with the two new bench cases;
the sentence "H2 is absent (the stages are symmetric)" and the "+0.04 cents" pitch
figures go), `docs/testing.md` (new tests), `README.md` and `TODO.md` (design cycle
close-out), this spec's Results. Superseded bars to mark: the 2026-10-19 character
research's "H2 below -60 dB" passband target (3.1) and its "ring pitch frozen" figures; the
2026-10-21 design's ladder weight bars stay as they are (they still hold). The 2026-10-24
research doc's section 8 render list is marked as gone with the scratchpad.

## Decisions on open questions (user, 2026-10-24)

| Question | Decision |
|---|---|
| Make-up reference 1.75 (ring -12.4 dBFS at RES 20) or 1.47 (-14.0)? | **Keep 1.75.** 1.47 stays a documented fallback (`LadderState::kMakeupRef`, one constant plus the `modelSwitchWhileOscillating` re-check and a bit-identity re-record), judged by ear in the app. |
| Breathing depth 0.15 and release 300 ms? | **Keep both** as named listening constants (`kBreathDepth`, `kBreathReleaseS`), tuned by ear after the build; the attack (5 ms) and the smoother (15 ms) are not listening constants. |
| HP corner 8 Hz (-0.65 dB at 20 Hz) or 5 Hz? | **Keep 8 Hz.** Add a listening check with a sub-heavy kick (FREQ 60-100, RES 2, BASS 1) against the shipped build. |
| Master-channel LADDER above RES 15 breathes with the whole mix? | **Keep it** (as the master DIODE pumps), with one listening check on a full pattern. |
| THD cap at RES 2 (11.9 % against 12 %)? | **Do not widen the cap.** If the final constants cross 12 %, trim the stage biases to {+0.12, -0.10, +0.08, -0.12} (about 1 dB less H2) and re-measure the H2 windows. |

## Results

### Baseline (before Task 1, branch feat/ladder-warmth at cdcc5e0)

`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`,
two runs on an otherwise idle machine, whole callback, 6 tracks, 24 voices, budget 11.61 ms
(mean / p99 / max, ms; the max column is noisy, one run hit 7.4 ms on a scheduler stall, and the
benchmark's own 25 % max bar tripped on several cases in both runs, ladder and scream alike):

| Case | Run 1 | Run 2 |
|---|---|---|
| Waveguide all filters | 1.247 / 1.450 / 1.757 | 1.237 / 1.446 / 1.602 |
| Waveguide all ladders | 1.957 / 2.183 / 4.414 | 1.946 / 2.194 / 4.077 |
| Waveguide ladders switching | 1.722 / 2.302 / 2.829 | 1.731 / 2.322 / 7.442 |
| Waveguide all screams top | 2.202 / 2.474 / 3.916 | 2.177 / 2.483 / 4.055 |
| Waveguide screams switching top | 2.078 / 2.698 / 2.957 | 2.095 / 2.712 / 3.110 |

Pins (all unchanged by Task 1): `ladderBitIdentity` 3232674499150411838, `clipPin`
11840324233866048634, `diodePin` 16189696343920220047, `driveZeroKickPin` 15428883427178877890.
`LadderFilterTests` and `ScreamFilterTests` green.

### Task 1: law top t^0.8

- k = 4 + t^0.8 gives 4.21 / 4.64 / 5.0 at RES 17 / 18.5 / 20. The 4.20 / 4.57 stated in
  part 3 do not follow from its own formula at 18.5; the formula is what shipped.
- Free ring at RES 17 after 3 s at 440 Hz: -20.5 dBFS (research -20.5); RES 16.5 stays silent.
- 130 BPM kick loop, RES 18.5, ring before the next kick: -14.6 dBFS (shipped -22.3, SVF 24
  -18.1). The research's -18.8 comes from the full s_all, whose breathing resonance (Task 3)
  lowers k above RES 15; the 2 dB bar against the SVF is re-checked after Task 3.

### Task 2: asymmetric stage outputs, 8 Hz output high-pass

- **Fallback biases shipped** {+0.12, -0.10, +0.08, -0.12} (controller ruling). With the s_all
  biases {+0.15, -0.125, +0.10, -0.15}, two hard bars failed. The LP FREQ 150 bass weight at
  RES 8 read -1.532 dB re SVF 24 (bar -1.5): the asymmetry cost 0.18 dB and the HP 0.12 dB.
  A self-oscillating handover into LADDER HP 24 peaked +1.16 / +1.26 dB (SVF / CLIP -> LADDER;
  bar +1): the ring's rectified DC appears at once while the output HP starts at 0.
- Final readings (fallback biases + HP):
  - Ring at RES 20, 440 Hz: H2 -46.6 dB, H3 -51.3 dB (s_all: -44.7 / -51.3).
  - Passband H2 -32.9 / -32.5 dB at RES 2 / 10 (s_all -31.0 / -30.6). THD 11.76 % / 11.36 %,
    compression -2.49 / -2.18 dB, H3-led.
  - Alias at DRIVE 1: -29.30 dB (cap -28.2).
  - Self-oscillation pitch: -0.15 cents to 1760 Hz, +4.1 at 7040 (the meter's bias). Level
    -12.46...-12.09 dBFS.
  - Output DC on the RES 20 ring: -2.5e-5 (LP 24) and -1.8e-5 (LP 12). 40 Hz re 100 Hz: -0.07 dB.
  - Weight re SVF 24, kick at RES 2 / 8: -0.41 / -0.51 dB. Bass: -0.99 / -1.496 dB.
  - Kick attack at RES 2 / 8: -12.75 / -12.21 dBFS. Bass HD: -19.61 / -11.20 dB. Held tone at
    RES 20: +0.79 / -0.01 dB. Kick peaks: 0.739...0.875.
  - Handover into LADDER HP 24 at RES 20: +0.85 / +0.82 / -0.04 dB (from SVF / CLIP / DIODE).
- Re-anchored, ladder asymmetry by design:
  - `clipVsLadder12Asymmetry` (fix round 1). At the peak, CLIP 12's even/odd balance (H2 - H3)
    exceeds LADDER 12's by 4.11 dB (-0.90 against -5.00), so the bar is 2.11 dB. LADDER 12's
    peak H2 window stays -40...-25 dB (it reads -30.9). In the passband the balance does not
    separate them (CLIP -5.69 against LADDER -4.83, a -0.86 dB gap). There, LADDER 12's H2 is
    held to -30.42...-25 dB instead: the measured -27.42 +-3 dB, capped at the old ceiling.
  - `screamRoughness` compares odd-order THD: ladder 0.37 %, DIODE 0.43 % (1.18 x).
  - `modelsAreDistinct`: the LADDER 12 vs CLIP 12 bar is 1.5 dB (measured 1.90 dB).
- Fade path: the HP runs on the ladder taps' sum over their weight, and the weight is applied
  afterwards. On the plain weighted sum, its state's tail was cut off when the ladder left a
  fade: the switching schedule read 5.4 x / 5.8 x the steady curvature at RES 6 / 14.
- Pins: `ladderBitIdentity` 3232674499150411838 -> 17481475387346411544 (re-recorded). SVF
  `bitIdentity`, `driveZeroPinned`, `clipPin` and `diodePin` are unchanged.

### Task 3: breathing resonance

- Implemented as part 4 says: per side a detector on max(|ve|, |vo|) of the drive output
  (5 ms attack, 300 ms release, linear) and a 15 ms smoother, `k_eff = k (1 - 0.15 t
  min(envS, 1))`, the per-side `LadderStep` (floor, shelf, bassK) from `k_eff`, once per
  frame, only while the ladder has weight and RES is above 15 at a block end. Nothing runs
  per 2x sample. `seedTap` reads the make-up at `k_eff` per side (`kEffScale`, the ratio
  k_eff / k, exactly 1 when the breathing is off, so the k-only seed stays bit-identical).
- 130 BPM kick loop, LP 24 FREQ 150, BASS 1, DRIVE 0, RES 20 (10 ms windows, beat 9):
  ring 300 ms after the kick -17.01 dBFS, before the next kick -14.13 (research s_all -18 /
  -14.0), free ring -12.45 (research -12.5). The duck is 2.88 dB, so the plan's 3 dB bar
  misses. The 300 ms window sits on the ring x kick-body beat: 280 / 300 / 320 / 340 ms
  read -10.6 / -17.0 / -12.5 / -18.1. The test bar is 2.5 dB (named constant, reported).
  Re the breathing bypassed, the ring at 300 ms is 4.5 dB lower (-17.0 vs -12.5). Kick peak
  on the loop 0.85 (bypassed 0.99; research 1.00 -> 0.85).
- RES 18.5 ring 20 ms before kick 10: -18.53 dBFS against SVF 24 -18.09 (research -18.8 vs
  -18.1). `ladderRing185VsSvf` is back at the 2 dB bar.
- Ring x body sideband at +52 Hz, RES 20: -25.7 dB re the ring (-29.3 before this task;
  research s_all -24.4, bar -22).
- Loop 2-5 kHz band at RES 20: the plan's -150 dBFS bar does not carry over to the test's
  measurement. On it the SVF 24 reads -126.3 (research -158) and the bypassed ladder
  -125.3; the breathing reads -126.4. The test bar is relative: at most 0.5 dB over the
  bypassed ladder and 1 dB over the SVF 24. A 1 ms attack with no smoother reads -91.2.
- RES triangle 14...20 per 32-frame block on the loop: curvature 1.28 against the steady
  RES 20's 1.25 (bar 3 x; the same sweep with the breathing bypassed 1.49).
- Handover SVF 24 / DIODE 24 -> LADDER at RES 20 on kick 9: peak 0.8518 / 0.8522 against
  the steady ladder's 0.8514, ring 150 ms after the switch -8.30 / -8.30 dBFS against
  -8.30.
- Other bars: weight re SVF 24 at RES 8, bass -1.4956 dB (unchanged: the breathing is
  gated off). Self-oscillating handover into LADDER HP 24: +0.85 / +0.82 dB (from SVF /
  CLIP; unchanged, since the free ring has no input). Kick bound at RES 20: 0.739...0.740.
  Held tone at RES 20: +0.08 / -0.76 dB at DRIVE 0 / 1 (research +0.03 / -1.20).
- Below RES 15 the breathing is bit-equal to the bypassed render (RES 12, 14.9 and 15, and
  a 12...15 triangle). Pins unchanged: `ladderBitIdentity` 17481475387346411544, SVF
  `bitIdentity`, `driveZeroPinned`, `clipPin`, `diodePin`.

### Task 4: thermal pitch sag, pitch trim re-fitted

- Implemented as part 5 says: `LadderState::therm`, a one-pole of `|u| / H` after pass 2
  with `thermA = 1 / (0.3 s * 2 sr)` per block (`TickCtx`), `g = g0 trim(k) (1 - 0.004
  min(therm, 1))`, the trim evaluated on the k the tick receives (k_eff while the breathing
  runs). `reset()` clears it (so `seedTap` seeds it 0), `finite()` checks it.
- Sag: the free RES 20 ring at 440 Hz, pitch over 0.1-0.2 s re 3-4 s: +3.74 cents
  (research +3.5; before this task +0.81, the bloom's own amplitude detune).
- Trim re-fit on the 440 Hz tail (3-4 s of a 4 s render from silence), e = k - 4 from
  `T.ladderK`. With the sag and the old trim 11.5 e - 3.9 e^2, the tail read (RES / e /
  cents): 17 / 0.2108 / -1.650, 17.5 / 0.3671 / -2.163, 18 / 0.5077 / -2.527, 19 / 0.7640
  / -3.117, 20 / 1.0 / -3.699 (before the sag: -0.078 / -0.074 / -0.054 / -0.049 /
  -0.153). The plan's two-term least-squares fit (A -6.954, B +3.391, so 18.454 e - 7.291
  e^2) left -0.337 / -0.073 / +0.120 / +0.200 / -0.155 cents, over the 0.1 tolerance: the
  settled sag follows the ring's amplitude, which rises steeply just above the
  oscillation point. A cubic term (free per tick) meets it: shipped trim 21.1769 e -
  16.0489 e^2 + 6.2087 e^3 cents, residuals -0.095 / +0.053 / +0.058 / -0.061 / +0.018
  (monotonic on 0...1). Deviation from the plan's `kA`, `kB` form, reported.
- `ladderSelfOscillation` on the settled tail, every slope / BASS / DRIVE: +0.02 / +0.02 /
  +0.03 cents at 110 / 440 / 1760 Hz, +4.21...+4.24 at 7040 (`PitchMeasure`'s own bias).
- Thin margins: weight re SVF 24 at RES 8, bass -1.4942 dB (bar -1.5; was -1.4956); kick
  RES 2 / 8 -0.41 / -0.50, bass RES 2 -0.99. Self-oscillating handover into LADDER HP 24:
  +0.851 / +0.836 dB from SVF / CLIP (bar +1; was +0.848 / +0.823).
- Ring H2 / H3 -46.62 / -51.30 dB. RES 17 free ring -20.48 dBFS, RES 16.5 -107.95.
  Breathing loop: ring at 300 ms -17.02 vs before the next kick -14.23 (duck 2.79 dB, bar
  2.5), free ring -12.45, peak 0.852, bypassed 300 ms -12.60.
- `ladderBitIdentity` re-recorded: 17481475387346411544 -> 9050741285180740274. SVF
  `bitIdentity`, `driveZeroPinned`, `clipPin`, `diodePin` unchanged.

### Task 5: RES 20 ladder bench cases and the 25 % gate

*Superseded in part: "No code under `Sources/` changed" held for this section only; the perf
pass below changed `Sources/` (bit-identical).*

Two cases added to `StreamingBenchmarkTests` ("Waveguide all ladders top", "Waveguide ladders
switching top"). Release bench, two runs, whole callback, budget 11.61 ms (mean / p99 / max, ms
and % of budget). No code under `Sources/` changed; all pins unchanged. The max column is noisy
(one scream case went 39.6 % -> 21.6 % between runs).

| Case | Baseline (2 runs, ms) | Run 1 | Run 2 |
|---|---|---|---|
| all filters | 1.247 / 1.450 / 1.757; 1.237 / 1.446 / 1.602 | 1.134 / 1.299 / 1.502 (9.8 / 11.2 / 12.9 %) | 1.124 / 1.282 / 1.520 (9.7 / 11.0 / 13.1 %) |
| all ladders (RES 2) | 1.957 / 2.183 / 4.414; 1.946 / 2.194 / 4.077 | 1.932 / 2.247 / 2.869 (16.6 / 19.4 / 24.7 %) | 1.952 / 2.219 / 2.474 (16.8 / 19.1 / 21.3 %) |
| ladders switching | 1.722 / 2.302 / 2.829; 1.731 / 2.322 / 7.442 | 1.722 / 2.416 / 3.035 (14.8 / 20.8 / 26.1 %) | 1.629 / 2.153 / 2.551 (14.0 / 18.5 / 22.0 %) |
| all screams | n/a | 1.846 / 2.171 / 2.689 (15.9 / 18.7 / 23.2 %) | 1.782 / 1.946 / 2.268 (15.4 / 16.8 / 19.5 %) |
| screams switching | n/a | 1.840 / 2.284 / 2.726 (15.8 / 19.7 / 23.5 %) | 1.793 / 2.192 / 2.579 (15.4 / 18.9 / 22.2 %) |
| all screams top | 2.202 / 2.474 / 3.916; 2.177 / 2.483 / 4.055 | 2.025 / 2.386 / 4.593 (17.4 / 20.6 / 39.6 %) | 1.943 / 2.174 / 2.508 (16.7 / 18.7 / 21.6 %) |
| screams switching top | 2.078 / 2.698 / 2.957; 2.095 / 2.712 / 3.110 | 2.142 / 2.895 / 3.431 (18.5 / 24.9 / 29.6 %) | 2.055 / 2.694 / 3.152 (17.7 / 23.2 / 27.2 %) |
| all ladders top (new) | n/a | 2.368 / 2.748 / 3.351 (20.4 / 23.7 / 28.9 %) | 2.254 / 2.452 / 2.866 (19.4 / 21.1 / 24.7 %) |
| ladders switching top (new) | n/a | 1.951 / 2.767 / 3.175 (16.8 / 23.8 / 27.4 %) | 1.890 / 2.655 / 3.218 (16.3 / 22.9 / 27.7 %) |

- RES 2 ladders (breathing gated off) are within noise of the baseline (mean +0.0...-0.02 ms);
  SVF and SCREAM cases within noise.
- All ladders top: mean +0.3 ms over RES 2 (+3 points), max under 25 % in run 2 only (24.7 %).
- Ladders switching top: max 27.4 / 27.7 % in both runs, over the 25 % bar by about 2.5 points;
  mean 16.3...16.8 %, p99 22.9...23.8 %. Its sibling "screams switching top" (existing, DIODE round
  ruling) shows the same max (26.8 % at baseline, 27.2...29.6 % now) and p99 (23.3 % baseline).
  Levers (a) already holds (breathing detector and step build run only when `breathRuns`);
  (b) needs t == 0 and never applies at RES 20; (c) would save one detector per frame; none was
  applied. Lever (d) needs a miss under one point; left to the controller.

#### Task 5 follow-up: pre-change comparison and lever (c)

Same bench, two runs each (mean / p99 / max, % of budget). Pre-change = a scratch worktree at
cdcc5e0 with only the two new cases added (removed afterwards). The machine drifts between
sessions (RES 2 "all ladders" mean reads 15.2 % there, 16.6...17.2 % on the branch), so
compare the top cases against the same session's RES 2 case.

| Case | cdcc5e0 run 1 / run 2 | Branch (Task 4) run 1 / run 2 | Branch + lever (c) run 1 / run 2 |
|---|---|---|---|
| all ladders (RES 2) | 15.3 / 18.5 / 21.6; 15.2 / 18.5 / 22.3 | 16.6 / 19.4 / 24.7; 16.8 / 19.1 / 21.3 | 17.2 / 19.9 / 24.1; 16.7 / 19.8 / 24.3 |
| all ladders top | 15.9 / 18.7 / 23.4; 15.3 / 18.5 / 23.3 | 20.4 / 23.7 / 28.9; 19.4 / 21.1 / 24.7 | 18.6 / 22.1 / 26.0; 18.7 / 22.1 / 26.8 |
| ladders switching top | 14.3 / 19.2 / 23.5; 14.1 / 19.0 / 23.1 | 16.8 / 23.8 / 27.4; 16.3 / 22.9 / 27.7 | 15.8 / 22.3 / 29.2; 15.7 / 22.1 / 29.4 |
| screams switching top | 16.7 / 21.8 / 25.7; 16.3 / 21.2 / 24.9 | 18.5 / 24.9 / 29.6; 17.7 / 23.2 / 27.2 | 17.6 / 23.2 / 28.8; 17.8 / 23.4 / 28.3 |

- The old ladder's "ladders switching top" max was under 25 % (23.5 / 23.1), so the miss is not
  a pre-existing worst case. Mean +2.1...2.5 points and p99 +3.7...4.6 points over cdcc5e0
  (the machine's own drift is about +1 point; "screams switching top", unchanged code, moved
  +1.8 mean / +2.5 p99 over the same runs).
- Lever (c) (one breathing detector per frame when both input samples are equal, side 1 copies
  side 0) was tried: all pins and the full suite stayed green, but the bench shows no gain
  beyond noise (mean -0.9 / -0.6, max up). It was reverted; no Sources change is shipped.

#### Task 5 perf pass (bit-identical)

Profile: a standalone release-flag (`-O2 -ffp-contract=off`) C++ bench of the filter bank alone
(7 channels, LP 24 RES 20, DRIVE 0.5, kick plus noise), A/B builds disabling one piece at a time.
Filter-only cost vs cdcc5e0: all ladders top 11.8 % -> 16.7 % of budget, switching top 10.4 ->
13.0 %. Of the +4.9 points: breathing about +3.2, asymmetric pivots +0.9, thermal sag +0.9, 8 Hz
HP +0.1. The breathing cost was not its arithmetic: a variant that ran the detector and rebuilt
`LadderStep` with the scale forced to a constant 1.0 cost nothing, the same with `1 + 0 * envS`
cost the full 3.2 points (same output hash). The cost was latency: k_eff needs both drive samples
of the frame (max of |even|, |odd|, and the odd one waits on the even one's ADAA and dither), so
the frame's first ladder tick waited on the whole drive chain. The fade path's per-2x work (one
ladder tick, the tap sum, `yl / wl`, one `hpTick`) is not doubled and was not a measurable cost.

Changes (all output bit-identical; filter bench hashes unchanged, every pin unchanged):
- The drive runs a chunk (32 frames) ahead of the filters in `gdsp_filter_process`: upsampler,
  drive, ADAA and dither in the same order, stored, then the filter frames. Filter bench: all
  ladders top 16.7 -> 14.1 %, switching top 13.0 -> 11.3 %.
- `LadderState::tickPre`: g0 `ladderPitchTrim`(k), `ladderMakeup` and 1 / h are computed once
  per frame per side into `LadderStep` instead of in each of the two 2x ticks (same expressions,
  same order). Filter bench: 14.1 -> 13.5 %, 11.3 -> 10.9 %.
- The frame's shared `ladderStep` is not built while the breathing builds one per side (neutral).
- Tried, no gain, not shipped: carrying the thermal factor 1 - c min(therm, 1) in the state.

Release bench after the pass (mean / p99 / max, % of budget), two rounds of two runs:

| Case | Round 1 run 1 / run 2 | Round 2 run 1 / run 2 |
|---|---|---|
| all filters | 9.8 / 12.4 / 15.4; 9.7 / 12.2 / 15.0 | 9.8 / 12.2 / 15.3; 10.0 / 11.7 / 15.1 |
| all ladders (RES 2) | 16.2 / 19.4 / 23.2; 16.1 / 19.5 / 22.8 | 16.2 / 19.5 / 22.7; 16.7 / 19.2 / 23.1 |
| ladders switching | 14.1 / 19.8 / 24.2; 13.9 / 19.5 / 23.0 | 13.8 / 18.7 / 22.0; 14.0 / 19.6 / 23.6 |
| all screams | 15.3 / 18.6 / 21.6; 15.1 / 18.6 / 22.4 | 15.2 / 18.6 / 22.1; 15.2 / 18.6 / 23.3 |
| screams switching | 15.2 / 19.7 / 24.3; 15.1 / 19.7 / 24.8 | 15.2 / 19.8 / 24.0; 15.1 / 19.9 / 23.4 |
| all screams top | 16.6 / 19.8 / 23.7; 16.6 / 20.1 / 24.8 | 16.7 / 20.1 / 23.5; 17.1 / 20.1 / 22.5 |
| screams switching top | 16.8 / 22.0 / 28.5; 16.7 / 21.8 / 26.0 | 16.8 / 22.2 / 48.8; 16.8 / 22.0 / 26.7 |
| all ladders top | 17.7 / 21.2 / 25.0; 17.6 / 21.1 / 25.6 | 17.6 / 21.1 / 26.4; 17.6 / 21.0 / 25.1 |
| ladders switching top | 15.1 / 21.0 / 25.0; 14.9 / 21.1 / 25.8 | 15.0 / 20.9 / 25.5; 15.1 / 21.0 / 24.5 |

(Round 1 run 1's two ladder top maxes read 25.01 / 25.02 %.) Against the branch before the pass:
ladders switching top mean 16.5 -> 15.0, p99 23.3 -> 21.0, max 27.5 -> 24.5...25.8; all ladders
top mean 19.9 -> 17.6, p99 22.4 -> 21.1, max 24.7...28.9 -> 25.0...26.4. Against cdcc5e0 (14.3
/ 19.2 / 23.5 switching top) the residue is about +0.7 mean / +1.8 p99, mostly the asymmetric
pivots' and the thermal sag's work on the ladder's own loop-carried chain, which a bit-identical
change cannot shorten.

Lever (d), recorded: worst case, every track switching MODEL at RES 20; mean and p99 under the
gate; controller ruling 2026-10-25. "Ladders switching top" met the max bar in one run (24.5 %).
"All ladders top" (every track and the master on the ladder at RES 20) did not in any of the
four runs (25.0...26.4 %, mean 17.6, p99 21.1), so it is recorded under the same ruling. Its
max sits within noise of the bar: the unchanged "screams switching top" spans 26.0...48.8 %
over the same runs.

### Summary: what shipped, deviations, pins

Commits `d9145d4` (law top), `0834f4f` / `2692da3` (asymmetry, HP), `da680aa` (breathing),
`02acddf` (sag, trim), `bac6132` / `32357c1` (bench cases and the lever (c) record), `7c5964c`
(perf pass). Nobody has listened; every figure is a measurement from `LadderFilterTests` and
the release bench (the research harness and renders are gone with the scratchpad).

Deviations from the spec text:

- **Law top:** `k = 4 + t^0.8` over RES 16.5...20 gives k = 4.21 / 4.64 / 5.0 at RES 17 /
  18.5 / 20. Part 3's 4.57 at RES 18.5 does not follow from its own formula. The curve is steep
  just above 16.5, so the first notches past 16.5 do most of the work (knob feel is on the
  listening list).
- **Stage biases:** the fallback {+0.12, -0.10, +0.08, -0.12} shipped, not {+0.15, -0.125,
  +0.10, -0.15}. The first set failed `ladderWeightVsSVF` at RES 8 (bass -1.532 dB, bar -1.5)
  and the HP 24 handover bar (+1.16 / +1.26 dB). The 8 Hz output high-pass runs in the fade
  path on the normalised ladder sum (sum / weight, HP, times weight), because the plain
  weighted sum cut off the filter's state tail when the ladder left a fade (5.4 x / 5.8 x the
  steady curvature).
- **Breathing:** the per-side state is `double kEffScale[2]` (k_eff / k), not `float
  kEffLast[2]`, to keep the seed bit-identical. `ladderBreathing`'s duck bar is relative only
  (at least 3 dB under the bypassed render, measured 4.42); the absolute bar (2.5 dB, measured
  2.79) was dropped in the final fix wave. `ladderSelect`'s type gains read the steady k, not
  k_eff (final fix wave, below);
  `ladderBreathClean` is relative (<= bypassed + 0.5 dB and <= SVF 24 + 1 dB; the absolute
  -150 dBFS bar cannot be met by this measurement, the SVF 24 reads -126.3).
- **Thermal sag:** the pitch trim has three terms, `21.1769 e - 16.0489 e^2 + 6.2087 e^3`
  cents, because the plan's two-term form left up to 0.34 cents against a 0.1 tolerance.
  Five fit points (RES 17 / 17.5 / 18 / 19 / 20; e 0.2108 / 0.3671 / 0.5077 / 0.7640 / 1.0)
  read -1.650 / -2.163 / -2.527 / -3.117 / -3.699 cents with the sag and the old trim; the
  shipped residuals are -0.095 / +0.053 / +0.058 / -0.061 / +0.018. To repeat the fit: force
  the 440 Hz tail (3-4 s of a 4 s render from silence) at those five points, solve for the
  correction in e, and check the residuals.
- **Tests re-anchored (ladder asymmetry by design):** `modelsAreDistinct` LADDER 12 vs CLIP 12
  at 1.5 dB (measured 1.90); `clipVsLadder12Asymmetry` on the even/odd balance (H2 - H3);
  `screamRoughness` on odd-order THD.
- **CPU:** both RES 20 ladder bench cases are accepted under lever (d). Pre-change (cdcc5e0)
  switching top was 14.1-14.3 / 19.0-19.2 / 23.1-23.5 % (mean / p99 / max); the branch before
  the perf pass 16.3-16.8 / 22.9-23.8 / 27.4-27.7; after it 14.9-15.1 / 20.9-21.1 /
  24.5-25.8. All ladders top: pre-change 15.3-15.9 / 18.5-18.7 / 23.3-23.4; before the pass
  19.4-20.4 / 21.1-23.7 / 24.7-28.9; after 17.6-17.7 / 21.0-21.2 / 25.0-26.4.
- **Make-up:** `kMakeupRef` stays 1.75; 1.47 (ring -14.0 dBFS instead of -12.4) remains the
  documented fallback, not shipped.

Pins: `ladderBitIdentity` 3232674499150411838 -> 17481475387346411544 (Task 2) ->
9050741285180740274 (Task 4). SVF `bitIdentity` / `driveZeroPinned`, `clipPin`
11840324233866048634 and `diodePin` 16189696343920220047 unchanged throughout. Full suite at
the end of Task 6: 1343 tests in 142 suites passed.

### Final fix wave (final review)

- **Type gains on the steady k (Important 1).** `ladderSelect` evaluated `ladderGain` /
  `ladderOscTrim` on k_eff, so on LP 12 / HP 12 the oscillation-level trim `1 / (k - 3)` rose
  on each hit (derived +1.75 dB at RES 20) and the ring swelled into the hit. `LadderStep`
  now carries `kOut` (the frame's steady k), which both the steady and the fade path pass to
  `ladderSelect`; k_eff stays for the loop, the BASS floor / shelf / bassK, the pitch trim
  and the make-up, and `seedTap` (which reads the pole state in make-up units and no type
  gain) is unchanged. Measured on the kick loop at RES 20, breathing on minus bypassed, dB
  (30 ms windows centred 20 / 40 / 60 ms after kick 9; 10 ms ending at 300 ms):

  | Slope | Before (k_eff) hit / 300 ms | After (steady k) hit / 300 ms |
  |---|---|---|
  | LP 12 | +1.16 / +1.30 / +1.49; -5.95 | -1.26 / -1.78 / -1.81; -8.12 |
  | HP 12 | +1.41 / +1.36 / +0.57; -1.59 | -0.94 / -1.65 / -2.69; -3.74 |
  | LP 24 (unchanged) | -1.27 / -1.68 / -1.68; -4.42 | the same |

  At RES 18.5, LP 12's 300 ms duck went 2.23 -> 3.90 dB and HP 12's 2.38 -> 4.03.
  `ladderBreathing12` pins it (no swell in the hit, 300 ms at least 2 dB under bypassed; it
  fails on the k_eff form). Below RES 15 `kOut == k_eff`: every pin unchanged
  (`ladderBitIdentity` 9050741285180740274).
- **Duck bar (Minor 2):** `ladderBreathing` keeps only the relative bar (3 dB under the
  bypassed render, measured 4.42). The absolute bar read 2.79 dB on a beating 10 ms window
  and 0.24 dB on a 30 ms window centred at 300 ms, so it was measuring the beat.
- **`ladderPitchSag` floor** 1 -> 2 cents (measured 3.74; 0.81 without the sag).
- Comments: `asymPivot` (local slope 1/n = 1.0145 at x = -b, describing-function gain at or
  below 1), `kTopK`, `kMakeupRef`, the `therm` 0.55 source; `LadderState::tick` (no callers)
  removed; `gdsp_filter_process` states that left and right must not alias.

### By-ear tuning 2026-10-25

The user's verdict on the branch: "A tad bit more warmth and a tiny bit less whistling and we
are good. Especially on the filter on the master track I can hear it. Individual tracks sound
good with the new filter." Later: the sub (BASS turned up) "sounded insane", so the low end is
a reference to protect (within about 0.3 dB; BASS shelf, floor, bassK and the HP corner
untouched). Nobody has listened to the result below.

**What whistles (measured, temporary probe, not committed).** A master-style mix (kick on
quarters, snare on 2 and 4, hats on eighths and sixteenths, the C2 bass on the offbeats, -1
dBFS peak, 130 BPM) through LP 24 and LP 12 at FREQ 300 / 800 / 2000 / 5000, RES 12...20,
against the SVF and the pre-branch ladder (`cdcc5e0`, a temporary worktree):

- The whistle is the ring between hits at RES 17-18.5, which the `t^0.8` law top made sing.
  Ring band (f0 +-2 %) re the whole mix, LP 24 at RES 18.5, FREQ 300 / 800 / 2000 / 5000:
  -11.6 / -10.1 / -9.2 / -8.5 dB, pre-branch -12.2 / -13.0 / -12.4 / -11.1 (SVF 24 -6.9 /
  -4.7 / -5.1 / -4.2). The ring in the gap 20 ms before each kick, re the mix RMS: LP 24
  -3.2 / -4.2 / -6.4 / -8.5 dB (pre-branch -5.3 / -7.1 / -9.0 / -11.5), LP 12 0.0 / +0.1 /
  -2.1 / -4.4 (pre-branch -2.0 / -2.2 / -3.9 / -6.7; SVF 12 -1.6 / -5.5 / -5.1 / -6.5). So
  on the mix the ladder's ring sits 2-3 dB higher in the gaps than before the branch, and LP
  12's ring sits at the mix's own RMS. At RES 17 the ring band is 2-5 dB above pre-branch,
  at RES 20 the breathing makes it 2 dB quieter than pre-branch.
- Purity: the free ring (the 4-beat tail) reads H2 -46...-49 dB, H3 -51...-57 on LP 24 (SVF
  24: H2 under -115, a pure sine; the pre-branch ladder H2 -69...-79). LP 12's ring is richer
  (H2 -35...-38, H3 -37...-41).
- Breathing on the dense mix: it holds. 40 ms into each kick the ring at f0 sits 9-25 dB
  under its level in the gap; against the bypassed breathing the gap ring is 1.5-6.5 dB lower
  at RES 17-20 (LP 24, 800 Hz, RES 18.5: -16.2 against -14.0 dBFS). It swells in the gaps,
  not through the hits.
- No narrow high-frequency tones from the filter: the 3-18 kHz peaks (prominence up to
  45 dB) are the hats' partials, the same through the SVF and the pre-branch ladder.

**Whistle levers (none committed).** On the mix and on single tracks:

| Lever | Mix ring in the gap, RES 18.5, 800 / 2000 / 5000 Hz | Single track |
|---|---|---|
| `kMakeupRef` 1.47 | -1.6 / -2.2 / -1.2 dB (LP 24) | free ring -0.4 / -1.07 / -1.51 dB at RES 17 / 18.5 / 20; kick loop RES 18.5 before kick 10 -20.76 dBFS |
| `kBreathDepth` 0.2 | -0.9 / -1.1 / -0.8 dB | kick loop RES 18.5 pre-kick ring -5.0 dB |
| `kBreathReleaseS` 0.5 | -0.4 / -0.4 / -0.3 dB | kick loop RES 18.5 pre-kick ring -3.6 dB |

All three fail `ladderRing185VsSvf` (the RES 18.5 kick-loop ring 20 ms before kick 10 above
-19.3 dBFS and within 2 dB of SVF 24's -18.09; it read -18.53). 1.47 also fails
`ladderBreathClean` (+2.65 dB over the bypassed render, bar +0.5), and with the output HP
zeroed on a handover it pushed SVF 24 -> LADDER HP 24 to +1.35 dB (fixed by the HP seed
below). The make-up holds both bars only down to about 1.70 (1.68: margins 0.32 / 0.05 dB),
where the ring moves 0.2 dB. So `kMakeupRef` stayed 1.75 in the first pass, and the only
whistle change was the ring's added H2 (+2.2 dB, below). Superseded: the user chose 1.47
("Follow-up" below). No lever touches only the master: the master's filter is
the same engine on the summed mix.

**Shipped.**

- **Stage 3 bias +0.08 -> +0.10** (the research's value; `kBias` {+0.12, -0.10, +0.10,
  -0.12}). Per stage from the fallback: stage 3 +0.10 passband H2 +1.5 dB, ring H2 +2.2 dB,
  bass weight -0.021 dB, CLIP -> LADDER HP 24 handover +0.87 (HP zeroed); stage 1 +0.15 H2
  +1.7 / +2.6, weight -0.035, handover +1.19 (fails); stage 2 -0.125 H2 -2.0 / -3.9 (the
  alternating signs cancel), weight +0.026; stage 4 -0.15 H2 +0.46 / -0.18, weight -0.007.
  Uniform scale x1.1 / x1.2: weight -1.509 / -1.523, handover +0.98 / +1.15, passband H2
  +0.8 / +1.55.
- **Output gain `kOutGain` 1.2 -> 1.203** (+0.022 dB; reverted in the follow-up). `ladderWeightVsSVF`'s bass at RES 8
  read -1.494 (bar -1.5): the asymmetry costs it 0.145 dB (symmetric stages -1.349), the 8 Hz
  HP 0.122 (HP off -1.372), the rest is the ladder against the SVF. Stage 3 at +0.10 read
  -1.515; the trim makes up the extra asymmetry loss, -1.493.
- **The output HP seeded on a handover** (`ladderRingDc`, `LadderState::kRingAmp` 0.16,
  `seedTap`): the HP 24 mix carries 42 % of the RES 20 ring's RMS as DC. SVF 24 / CLIP 24 ->
  LADDER HP 24 at RES 20: +0.85 / +0.84 dB before, +0.90 / +0.88 with stage 3 and a zeroed
  HP, +0.00 / +0.00 seeded (`ladderHpSeededOnHandover`, new, bar +0.3; it fails on the zeroed
  HP). The cap at the ladder's own ring matters: uncapped, CLIP -> LADDER HP 24 read +1.59.

**Before / after, single track** (kick and bass from the calibrated hits):

| Figure | Before | After |
|---|---|---|
| `ladderWeightVsSVF` kick RES 2 / 8 | -0.408 / -0.502 | -0.390 / -0.484 |
| `ladderWeightVsSVF` bass RES 2 / 8 (bar -1.5) | -0.990 / -1.494 | -0.989 / -1.493 |
| `ladderHpLowEnd` 40 re 100 Hz (bar -0.3) | -0.064 | -0.076 |
| Sub kick 40-80 Hz, BASS 1, LP 24 FREQ 60 / 80 / 100, RES 2 | -4.151 / -0.878 / -0.330 | -4.125 / -0.853 / -0.307 |
| Same, RES 8 | -1.728 / +0.391 / +0.061 | -1.702 / +0.416 / +0.081 |
| Passband RES 2 / 10: H2 dB | -32.92 / -32.53 | -31.45 / -31.04 |
| Passband RES 2 / 10: THD % (cap 12) | 11.77 / 11.36 | 11.83 / 11.44 |
| Passband compression RES 2 / 10 dB | -2.49 / -2.18 | -2.49 / -2.18 |
| Free ring 440 Hz RES 20: level, H2, H3 | -12.44, -46.62, -51.30 | -12.42, -44.39, -51.33 |
| Free ring RES 17 / 18.5 dBFS | -20.48 / -14.91 | -20.46 / -14.89 |
| `ladderRing185VsSvf` (> -19.3) | -18.53 | -18.56 |
| Kick loop RES 18.5 / 20, ring before the next kick | -21.57 / -14.76 | -21.90 / -14.73 |
| `ladderBreathClean` on - bypassed (bar 0.5) | -1.1 | -0.46 |
| Handover into LADDER HP 24 from SVF / CLIP (bar +1) | +0.85 / +0.84 | +0.00 / +0.00 |
| LADDER HP 24 -> SVF dip (bar -3) | -0.70 | -0.67 |

**Master-style mix, after** (ring band re mix, LP 24 RES 18.5, 300 / 800 / 2000 / 5000 Hz):
-11.8 / -10.2 / -9.3 / -8.4 dB (before -11.6 / -10.1 / -9.2 / -8.5); the gap ring re mix
RMS -3.3 / -4.3 / -6.7 / -8.7 (before -3.2 / -4.2 / -6.4 / -8.5); free-ring H2 -44.3...-47.0
dB on LP 24 (before -46.5...-49.3), LP 12 unchanged. The level of the whistle is unchanged;
it is 2 dB less pure on LP 24.

Pins: `ladderBitIdentity` 9050741285180740274 -> 6037931092791676055 (stage 3 bias, output
gain). SVF `bitIdentity`, `driveZeroPinned`, `clipPin` and `diodePin` unchanged.
`FilterTest.ladderOutGain` mirrors 1.203.

**Follow-up (user decision and review, commits after `ab1468c`).**

- **User decision: "quieter ring overall".** `kMakeupRef` 1.75 -> 1.47. Free ring at 440
  Hz, LP 24, RES 17 / 18.5 / 20: -20.46 / -14.89 / -12.42 -> -20.88 / -15.98 / -13.95 dBFS
  (LP 12 -16.02 / -12.95 / -12.12 -> -16.44 / -14.04 / -13.65; RES 20 window -16...-5).
  Master-style mix, the ring in the gap re the mix RMS, LP 24 at 300 / 800 / 2000 / 5000 Hz:
  RES 17 -9.97 / -21.20 / -23.96 / -30.82 -> -10.51 / -21.95 / -24.28 / -26.97 (the 5 kHz
  value is a low-level, unstable reading); RES 18.5 -3.21 / -4.48 / -6.87 / -8.85 -> -8.13 /
  -5.99 / -8.66 / -9.95; RES 20 -1.06 / -1.72 / -2.74 / -4.13 -> -1.70 / -3.19 / -4.86 /
  -7.12. LP 12 RES 18.5 -0.04 / -0.14 / -2.50 / -4.69 -> -4.85 / -1.38 / -4.02 / -5.57.
  Oscillating handovers: worst peak +0.16 dB (bar +1), worst dip -1.91 (LADDER HP 24 -> SVF,
  was -0.67; bar -3).
- `ladderRing185VsSvf` (overruled by the user): -20.78 dBFS against SVF 24 -18.09, now a
  guard at -4...+1 dB re SVF 24 (was above -19.3 and within 2 dB).
- `ladderBreathClean`: +2.64 dB over the bypassed render at 1.47 (bar 0.5). The cause: the
  make-up follows k_eff, so the breathing moves a gain around a filter with memory (input /
  m(t), output x m(t)) and amplitude-modulates the ring and the kick; the bypassed render
  has a constant m. Identical in every window of the loop, 1.5-2.5 kHz, 110 dB under the
  ring. With the make-up on the steady k it reads -0.26, but the in-hit dip goes (LP 24
  20 / 40 / 60 ms after a kick at RES 20: -0.89 / -0.95 / -0.97 dB re bypassed -> +0.05 /
  -0.04 / -0.04; 300 ms duck 3.60 -> 3.16 dB; LP 12 / HP 12 at 300 ms -6.30 / -3.40 ->
  -6.17 / -2.31). That dip is part of the breathing the user has heard (1.3-1.7 dB at 1.75),
  so the make-up keeps k_eff and the bar is re-anchored: +3.5 dB over bypassed, +3 over SVF
  24 (it reads +2.11 there). On - bypassed by reference: -0.46 / +0.26 / +0.75 / +1.53 /
  +2.64 at 1.75 / 1.70 / 1.65 / 1.60 / 1.47 (measured, not derived).
- Breathing bars after: `ladderBreathing` 300 ms duck 3.60 dB (bar 3; 4.40 at 1.75), pre-kick
  -14.95 vs free -13.95 (bar 2); `ladderBreathing12` LP 12 / HP 12 at 300 ms -6.30 / -3.40
  (bar -2), in the hit at most -0.53.
- **Review 1:** `kOutGain` back to 1.2 (and `FilterTest.ladderOutGain`); the controller
  relaxed `ladderWeightVsSVF`'s bass RES 8 floor to -1.6 dB (reads -1.515; kick -0.411 /
  -0.506, bass RES 2 -1.010). `ladderHpLowEnd` -0.067.
- **Review 3:** `seedTap`'s NOTCH bassK reads k_eff, as the playing path.
- **Review 5:** `ladderRingDc` against the measured DC at the new bias (RES 20, 440 Hz, HP
  off, make-up 1.47, a = 0.162 H): LP 24 -0.0024 vs -0.0036, HP 24 -0.121 vs -0.134 (43 % of
  the ring's RMS). It under-reads (u's tanh compression of its DC is not modelled), the
  safe side.
- **Review 6:** `ladderHpSeededOnHandover` runs HP 24 and NOTCH 24 from SVF 24 / CLIP 24 /
  DIODE 24 (bar +1); seeded / zeroed HP: HP +0.00 / +1.41, +0.00 / +0.18, -0.05 / -0.03;
  NOTCH +0.00 / +5.68, +3.95 / +6.89, -0.50 / -0.53. CLIP -> LADDER NOTCH 24 is a known
  issue (pre-existing; the uncapped amplitude reads +8.82, a 1.4 x DC estimate +2.43 but
  SVF -> HP +0.64, so most of it is not DC). `ladderHpSeededHandoverKick`: a 0 dBFS kick on
  the switch into LADDER HP 24 / LP 24, -3.19 / -2.45 dB (bar +1).
- Pins: `ladderBitIdentity` 6037931092791676055 -> 17920244592291908783 (the output gain;
  its RES 12 render does not reach the make-up). SVF `bitIdentity`, `driveZeroPinned`,
  `clipPin`, `diodePin` unchanged.

### Listening checklist (for the user; nobody has listened)

Each against the SVF and, where it matters, against the pre-change build (`cdcc5e0`):

1. Kick loop at LP FREQ 150, RES 15 / 17 / 18.5 / 20: singing from 17, the duck and swell at
   18.5-20, the ring level at 18.5. RES knob feel just above 16.5 (steep start of the `t^0.8`
   top).
2. C2 bass at RES 12-20: even harmonics, no roughness.
3. FREQ sweep 60-3000 Hz over the loop at RES 18.5.
4. Snare at FREQ 1000 and hats at RES 17 (presence band).
5. A sub-heavy kick at FREQ 60-100, RES 2, BASS 1: the 8 Hz high-pass must not thin it
   (Decision 3).
6. A master-channel LADDER above RES 15 on a full pattern (Decision 4).
7. MODEL switches into and out of an oscillating LADDER at RES 20.
8. The make-up reference 1.75 against the documented fallback 1.47 if the ring feels loud
   (Decision 1), and the breathing depth / release (Decision 2: `kBreathDepth` 0.15,
   `kBreathReleaseS` 0.3). By-ear tuning 2026-10-25: the user chose 1.47 ("quieter ring
   overall"); listen to it on the master and on single tracks.
9. DRIVE 1 on bright material (the alias cap, unchanged margin).
9a. Breathing on LP 12 and HP 12 at RES 18.5-20 on the kick loop: the ring must duck into
    each hit as on LP 24, not swell (type gains on the steady k since the final fix wave).
10. Warmth against the research's `s_all`: the shipped biases are the softer fallback with
    stage 3 at the research's +0.10 since the by-ear tuning of 2026-10-25, about 0.5 dB less
    passband H2 than `s_all`. Stage 1 at +0.15 failed only the HP 24 handover with the HP
    zeroed; now the HP is seeded it is worth re-measuring.
11. CPU on device: the worst case (every track switching MODEL at RES 20) peaks about 25 % on
    the bench machine; watch for glitches there, especially on older iPads.
