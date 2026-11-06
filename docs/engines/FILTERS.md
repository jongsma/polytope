# Filters

Reference for the track and master filter. Spec:
`docs/plans/2026-10-17-track-filter-design.md`; plan:
`docs/plans/2026-10-17-track-filter-plan.md`. Stage 1 (the SVF) is implemented, the DRIVE redesign
(`docs/plans/2026-10-18-filter-drive-design.md`) is implemented, and so is stage 2,
the transistor ladder with MODEL, SLOPE and BASS
(`docs/plans/2026-10-18-ladder-filter-design.md`). Stage 3, the SCREAM model with
its CLIP and DIODE voicings, is implemented too
(`docs/plans/2026-10-19-scream-filter-design.md`).
The filter character pass (`docs/plans/2026-10-19-filter-character-design.md`, Results there)
then reworked the LADDER and SCREAM RES laws, saturation, BASS and roughness; nothing in it
was tuned or confirmed by ear. The ladder warmth and resonance pass
(`docs/plans/2026-10-24-ladder-warmth-resonance-design.md`, Results there) added asymmetric
stage outputs, an 8 Hz output high-pass, the `t^0.8` law top, the breathing resonance above
RES 15 and a thermal pitch sag; it is likewise measured only and awaits the listening
checklist in `TODO.md`. A by-ear tuning round (2026-10-25, the user's verdict on the warmth
pass: "a tad more warmth, a tiny bit less whistling, especially on the master") moved stage
3's bias to +0.10 and seeds the output high-pass on a handover; the user then chose "quieter
ring overall", so the make-up reference is the fallback 1.47 (every ring above RES 16.5 about
1.5 dB down; see "Asymmetric stage outputs" and "Oscillation make-up"). The user listened
to that version on 2026-10-25 and approved the sound.

## Overview

The filter runs in C++ (`Sources/GroovyDSP/Filter.h`, `Filter.cpp`) as a
`GDSPFilterBank`: 7 stereo channels, one per track plus one for the master.
The live render callback and the offline exporter each own a bank (Swift
owner: `Sequencer/FilterBank.swift`). Signal order per track is
filter -> crush -> stutter -> delay -> reverb; the master filter, crush and
stutter run on the summed bus before the master chain.

Export runs its own fresh bank block by block through the live pipeline
(`OfflineRender`, with the bank built by `makeExportSnapshot`).
`FilterBank.prime` / `gdsp_filter_prime` (setup only) snaps a channel's state
to the params without processing audio, so exports start fully filtered. RING OUT re-primes the track filters with block 0's LFO offsets (computed on copies of the export LFOs), so a FREQ LFO starts on its block-0 cutoff with no ramp; LOOP keeps the unmodulated prime (its warm-up makes block 0 moot) and Play is unchanged. Enabling a filter during playback fades in over 192 samples. MODEL, SLOPE and TYPE changes crossfade too (see Switching).

## SVF model

- **Topology.** Trapezoidal (TPT) state-variable filter, 12 dB, run at 2x the
  sample rate through an elliptic polyphase IIR halfband pair (`Halfband2x` in
  `DSPCore.h`, 8 coefficients, transition 0.06). Its linear response equals the
  RBJ biquad evaluated at twice the sample rate.
- **Nonlinear damping.** The in-loop saturation is an amplitude-dependent
  damping: `k = 2R + 2 * kNlDamp * (1 - tanh(v1/H)/(v1/H))` with
  `H = SvfState::kLoopHeadroom = 2.5` and `kNlDamp = 1.85`, solved per sample
  with the previous sample's linearisation (fixed pivot). At small signals it is
  the linear SVF; loud resonance gets more damping (compression, bounded
  self-oscillation, odd harmonics).
- **Drive stage.** Before the SVF, after upsampling (`DriveStage` in
  `Filter.cpp`): `y = H * (tanh(g x / H + b) - tanh(b)) * trim` with
  `kInputHeadroom H = 4`, gain `g = 2^(5 d)` (1x to 32x), bias `b = kDriveBias * d`
  (`kDriveBias = 0.5`, tanh units), then a 25 Hz one-pole DC blocker
  at the 2x rate (`kDcHz`) blended in over DRIVE 0...0.1. The trim references the larger
  half-wave peak of a full-scale sample, so a 0 dBFS sample keeps its level at
  every DRIVE. Gain, trim, bias and blocker weight are computed at the block
  ends and ramped per sample. `biasOff = tanh(bias)` is derived from the ramped
  bias each sample (not ramped on its own), so silence in leaves no DC offset
  during a DRIVE ramp. The saturator is first-order ADAA (see DRIVE contract).
- **Ramps and fades.** Cutoff, R, drive and the type mix ramp per sample across
  the block. Type changes and on / off switches crossfade with a raised-cosine
  of `kFade = 192` samples (64-sample linear fades clicked). With the ladder
  stage the type fade is part of the general fade stack (see Switching).
- **Dither.** -120 dBFS noise (`kDither = 1e-6`) enters before the SVF, so a
  filter with negative damping starts oscillating from silence.

- **DRIVE 0 is not a bypass.** The drive stage is `4 tanh(x/4)` at DRIVE 0
  (about -0.17 dB and 0.5% H3 at full scale). DRIVE 0 takes the exact special
  case (`gain 1`, no bias, no blocker, no ADAA), so its output is bit-identical
  to the stage 1 filter; `driveZeroPinned` pins three renders recorded before
  the redesign.
- **Stereo dither.** One RNG per channel feeds L and R, so the two sides differ
  by -120 dBFS noise and self-oscillation starts in a different phase per side.

Tuning note: the margins are thin. The kick bound peaks at 1.884 against 2.0
(5.8% margin); the binding small-signal case is HP at Q 2, -20 dBFS: 0.090 dB
against 0.100 dB (10% margin). Any DSP change to the filter needs a re-sweep of
`kLoopHeadroom` and `kNlDamp` (43 of 527 grid points passed).

### Level dependence

Resonance compresses with level by design, already at the default RES on loud
material. Measured gain at fc in dB (LP, fc 1 kHz, sine at fc, steady state,
DRIVE 0):

| RES | -20 dBFS | -12 dBFS | -6 dBFS | -2 dBFS | 0 dBFS | linear |
|---|---|---|---|---|---|---|
| 2 (default) | +5.93 | +5.48 | +4.43 | +3.22 | +2.50 | +6.02 |
| 4 | +11.38 | +9.59 | +7.25 | +5.32 | +4.33 | +12.04 |
| 10 | +16.04 | +12.21 | +8.88 | +6.52 | +5.39 | +20.00 |

Follow-up if this sounds too squashed by ear: scale the nonlinear damping with
resonance (`kNlDamp * max(0, 1 - R/0.25)`, so RES <= 2 stays linear while RES 20
keeps bounded self-oscillation) and re-sweep.

### DRIVE contract

Redesign spec: `docs/plans/2026-10-18-filter-drive-design.md`. The knob is
audible from the lower half and shapes harmonics, not level.

Knob law, measured on a 100 Hz sine at 0 dBFS through an open LP (`driveLevel`).
Peak is over the whole 1 s render, settled is the last 0.5 s, RMS is relative to
DRIVE 0 over the last 0.5 s:

| DRIVE | Character | THD | H2/H1 | Peak (whole) | Peak (settled) | RMS |
|---|---|---|---|---|---|---|
| 0 | clean, bit-identical to stage 1 | 0.5 % | 0.002 % | -0.11 dB | -0.17 dB | 0 dB |
| 0.25 | warm, second-harmonic led | 4.3 % | 3.3 % | +0.07 dB | -0.69 dB | -0.64 dB |
| 0.5 | crunchy | 14.5 % | 9.7 % | -0.18 dB | -1.23 dB | -1.11 dB |
| 0.75 | driven | 29.0 % | 10.3 % | +0.25 dB | -1.29 dB | -0.92 dB |
| 1 | flattened, near-square peaks | 38.8 % | 6.3 % | +0.67 dB | -1.27 dB | -0.94 dB |

Level contract as built:

- A hit keeps its peak: the whole-render peak stays within -1 / +1 dB of the
  input at every DRIVE. RMS stays within -2 / +1 dB of DRIVE 0.
- A sustained tone settles about 1.2 dB lower once the 25 Hz blocker removes the
  asymmetry's DC; `driveLevel` bounds the settled peak at -1.5 / +1 dB.
- Quiet material rises by the stage's small-signal gain: a -30 dBFS sine gains
  -0.10 / +1.45 / +6.25 / +12.2 dB at DRIVE 0.25 / 0.5 / 0.75 / 1 (bar: at most
  13 dB, more than 6 dB at DRIVE 1). No signal-dependent compensation.
- No DC: a DRIVE 1 sine has mean below 1e-6 (measured 1.7e-7); a calibrated kick's first 50 ms
  mean moves 0.014 against a bar of 0.03.
- RES 20 self-oscillation sits at -11.67 dBFS at DRIVE 0, 0.5 and 1; the
  resonance bound at DRIVE 1 is 2.010 (bar 2.1).

ADAA: the biased tanh is anti-aliased with first-order antiderivative
anti-aliasing, `F = ln cosh`, `y = (F(u) - F(u1)) / (u - u1)`, with a midpoint
`tanh` fallback when `|u - u1| < 1e-4`. `F` is evaluated in double, overflow-free
(`|v| + log1p(exp(-2|v|))`): a float `F` gave -55 dBFS error spikes on slow
full-scale tones (`adaaPrecision`). `F(u1)` is cached per side (the previous
sample's `F(u)`, bit-identical), recomputed only while the bias ramps or after
the midpoint fallback. ADAA is bypassed when the block's DRIVE is 0 at both
ends (its history `u1` is kept current) and blended in with the blocker weight
`w` over DRIVE 0...0.1 (`t = plain + w (adaa - plain)`), so switching on just
above 0 does not step the treble (`adaaSwitchSmooth`: -48 dB re a 12 kHz tone
at DRIVE 0.001, -7.7 dB with a hard switch; bar -40). Alias floor (12 kHz,
-12 dBFS, LP 19 kHz, RES 10, DRIVE 1): -48.5 dB against a bar of -45 (-30.1 dB
before ADAA). ADAA adds a half-sample (2x-rate) delay and a treble droop of
`cos(pi f / 2 fs)` (`fs` the sample rate) once fully in (DRIVE >= 0.1):
-0.14 dB at 5 kHz, -0.56 dB at 10 kHz, -0.82 dB at 12 kHz, -1.49 dB at 16 kHz
(review measurement, matching the 2-tap formula).

Tunable by ear: `kDriveBias` 0.3...0.7, law top (the `5` in `2^(5 d)`)
4.5...6, blocker 20...30 Hz.

## Ladder model

Spec: `docs/plans/2026-10-18-ladder-filter-design.md` (Results there carry the
acceptance numbers). Code: `Sources/GroovyDSP/Ladder.h`, `Ladder.cpp`, and the
model / slope / fade logic in `Filter.h`, `Filter.cpp`. MODEL = LADDER selects it
per track and for the master; the SVF stays the default.

### Structure and nonlinearity

Reworked by the filter character pass (`docs/plans/2026-10-19-filter-character-design.md`;
its Results carry every measured number and deviation). All constants are measured
starting points; none was tuned or confirmed by ear.

- Four TPT one-pole low-pass stages with global negative feedback `k`, double
  state, run at 2x inside the same `Halfband2x` pair as the SVF, after the
  unchanged DRIVE stage and dither.
- **Saturation is partly on the stage outputs (Huovilainen style).** Each stage
  integrates `g (H tanh(v / H) - so(y) y)` with the output term
  `so(y) y = (1 - a) y + a H tanh(y / H)`. `a = kOutSat` is **0.2** (the spec
  and research asked for the pure output form, `a = 1`; see below). A level-dependent
  output term moves the poles, so a loud signal lowers the cutoff and
  the ladder gets "creamy" under drive. The stage 1 input is the feedback sum, so
  its tanh is also the loop saturator that bounds self-oscillation. Five saturator
  gains per tick (u, y1, y2, y3, y4).
- **Why a blend and not pure output-side.** Pure Huovilainen (`a = 1`) was measured
  to cancel in the passband: at LP 24, FREQ 1000, 0 dBFS, 100 Hz, RES 10 it gave
  -0.13 dB compression and 0.95 % THD against the bars of -0.7...-2.0 dB and 3-8 %.
  The blend was first 0.4 (compression -0.74 dB), then 0.2 once the BASS shelf
  (below) lifted the passband (RES 10 -0.848 dB, THD 4.16 %, H3 -27.7 dB, H2 -96.6 dB;
  RES 2 -1.47 dB, 6.05 %). The poles still move: the upper -3 dB edge of the RES 5
  response falls 0.57 octave at 0 dBFS (1061 -> 715 Hz), and a 0 dBFS sine at FREQ / 4
  quenches the RES 20 oscillation by 78.9 dB. Cost: less pole motion than a literal
  Huovilainen ladder. **Listening check pending: the creaminess at RES 10-15 and the
  0.2 weight.**
- **Headroom tied to DRIVE.** `H(d) = 1.2 (0.8 / 1.2)^d` (`ladderHeadroom`, log-linear
  between `kHeadroom0` and `kHeadroom1`): **1.2 at DRIVE 0, 0.8 at DRIVE 1**, ramped per
  sample with the DRIVE constants. The shipped ladder ran 1.75 -> 1.0. Ladder fatness
  (2026-10-21) chose the hotter 1.2 at DRIVE 0 ("F2", user's call, for the ear), and the
  DRIVE 1 end went 1.0 -> 0.8 in review to restore DRIVE's range: with 1.2 -> 1.0 the
  DRIVE span had shrunk to a third. THD of a 0 dBFS 100 Hz tone (LP, FREQ 1000, RES 2)
  is 11.5 % at DRIVE 0 and 31.2 % at DRIVE 1, 2.71x (`ladderDriveRange`, bar 2.5x).
  Cost: the ladder aliases more at DRIVE 1 (12 kHz -12 dBFS tone, LP 19 kHz, RES 10:
  **-29.2 dB**, was -38.7 shipped and -34.9 at headroom 1.0; `ladderAliasDrive1`, capped
  1 dB over the measurement). That is above the DIODE's -35 dB ceiling; bright material
  at full DRIVE is on the listening list. Both ends are single constants (`Ladder.h`).
- **Pitch trim.** The output term lowers the poles in proportion to the oscillation
  amplitude (in units of H), which depends on k only. A g ratio `1 + e (A + B e)`,
  `e = k - 4` (`ladderPitchTrim`; exactly 1 for k <= 4) holds the undriven tail. Since the
  thermal sag (below) the trim is a cubic, `21.1769 e - 16.0489 e^2 + 6.2087 e^3` cents
  (`kA`, `kB`, `kC`; it was `11.5 e - 3.9 e^2`), re-fitted on the 440 Hz tail at five points,
  RES 17 / 17.5 / 18 / 19 / 20 (e 0.2108 / 0.3671 / 0.5077 / 0.7640 / 1.0). With the sag and
  the old trim the tail read -1.650 / -2.163 / -2.527 / -3.117 / -3.699 cents; the shipped
  residuals are -0.095 / +0.053 / +0.058 / -0.061 / +0.018 cents. The plan's two-term form
  left up to 0.34 cents (over the 0.1 tolerance), because the settled sag follows the ring
  amplitude, which rises steeply just above the oscillation point. The worst residual (RES 17)
  is within 0.005 cents of the tolerance: re-fit if k, the sag or the biases change (bars 5
  cents to 2 kHz, 15 above).
- **Oscillation make-up** (`ladderMakeup`): 1 up to k = 4, then linear in k to
  `kMakeupRef / H` at k = 5, where **`kMakeupRef` = 1.47** since the by-ear tuning of
  2026-10-25 (below; it was 1.75, the pre-F2 DRIVE 0 headroom,
  not `kHeadroom0` 1.2; at DRIVE 0 it is now 1.75 / 1.2 at k = 5, not 1). Referencing the
  old 1.75 keeps the RES 20 oscillation at the level the oscillating-handover bars were
  set for: with the reference at 1.2 the oscillation fell to -15.7 dBFS and an
  oscillating LADDER HP 24 -> SVF switch dipped -3.29 dB (hard bar -3). Effect: the
  ladder runs at an effective headroom `H m` of 1.75 at RES 20 at every DRIVE, so F2's
  extra saturation fades out towards RES 20. The figures below are from before F2 (H0 was
  1.75); the F2 values are in the next paragraph. `LadderState::tickPre` divides its input by it and
  multiplies the returned taps by it, so a passband tone passes at its level (exactly,
  while the ladder is linear) and only the self-oscillation, which has no input, is
  lifted: the ladder runs at headroom `H m`, so above the oscillation point DRIVE's
  headroom effect fades out towards RES 20 (the drive stage still drives). It holds the
  RES 20 oscillation at -14.0 dBFS at every DRIVE (LP 24; LP 12 -13.7). State and
  feedback never see it, so it cannot make the loop self-sustain. **Final review fix:**
  the earlier make-up (`1.50 H0 / H`, outputs only) lifted the whole output, so a held
  0 dBFS 100 Hz tone at RES 20 (LP 24, FREQ 1000, BASS 1) left +2.44 dB (DRIVE 0) /
  +5.42 dB (DRIVE 1) above its input, a RES LFO across 16-20 pumped the level, and BASS 0
  read -5.28 dB at RES 20. Then: -1.08 / -2.00 dB (`ladderRes20HeldTone`, bar +1 dB; since the ladder fatness pass +0.83 / +0.03 dB). The
  H0 / H factor alone on the outputs read +1.90 dB at DRIVE 1, hence the input division.
  The oscillation is 3.5 dB quieter than before (was -10.5 dBFS) and 4.7...7.4 dB under
  SCREAM's. LP 12 keeps its `1 / (k - 3)` trim, which also lowers its passband: a held
  tone at RES 20 reads -5.95 dB on LP 12 (DRIVE 0). **Listening check pending.**
  **After F2 and `kMakeupRef`:** RES 20 oscillation -12.43 dBFS (LP 24), -12.14 (LP 12),
  pitch +0.04 cents at 110 / 440 Hz, +0.05 at 1760 Hz (7040 Hz +4.2, the meter's own
  bias; superseded by the sag and the cubic trim, see Self-oscillation); held 0 dBFS tone at RES 20 +0.83 / +0.03 dB re input at DRIVE 0 / 1 (bar +1 dB,
  thin); oscillating LADDER HP 24 -> SVF dip -0.65 dB; worst oscillating handover dip
  -1.69 dB. The oscillation is 3 dB louder than the F2 headroom alone would give.
  **By-ear tuning (2026-10-25):** the user chose "quieter ring overall" for the whistle on
  the master, so `kMakeupRef` is the documented fallback **1.47**. Free ring at 440 Hz, LP
  24: -20.88 / -15.98 / -13.95 dBFS at RES 17 / 18.5 / 20 (from -20.46 / -14.89 / -12.42);
  LP 12 -16.44 / -14.04 / -13.65. Oscillating LADDER HP 24 -> SVF dip -1.91 dB (bar -3).
  Two bars moved: `ladderRing185VsSvf` (the RES 18.5 kick-loop ring before kick 10, -20.78
  against SVF 24 -18.09) is re-anchored to -4...+1 dB re SVF 24 (the user's decision
  overrules its old floor), and `ladderBreathClean` (below). The make-up follows the
  breathing's k_eff: a hit also lowers m, so the output dips about 1 dB in the hit (LP 24 at
  20 / 40 / 60 ms after a kick, RES 20: -0.89 / -0.95 / -0.97 dB re bypassed; -1.3 / -1.7 at
  1.75). On the steady k that dip goes to 0 and the 300 ms duck from 3.6 to 3.2 dB, so the
  make-up keeps k_eff (the breathing the user has heard).
- **Asymmetric stage outputs (warmth, 2026-10-24).** Design:
  `docs/plans/2026-10-24-ladder-warmth-resonance-design.md`. The four stage-output
  saturators carry a fixed bias in units of H on y1...y4: **{+0.12, -0.10, +0.10, -0.12}**
  (`LadderState::kBias`; stage 3 was +0.08 until the by-ear tuning of 2026-10-25), alternating
  in sign so the DC they rectify partly cancels in pairs.
  The loop input u stays symmetric. With a bias b the pivot is
  `(padeTanh(x + b) - tanh b) / ((1 - tanh^2 b) x)` (`1 - tb x` for `|x| < 1e-4`), so it is
  1 at x = 0 and the small-signal response is untouched (`ladderSmallSignal` still 0.1 dB);
  `padeTanh` is the [7/6] Pade of `ladderPivot`, clamped to +-1 from `|x| >= 4.9718`. The
  asymmetry gives the ladder even harmonics: a 0 dBFS passband tone reads H2 -31.45 / -31.04 dB
  at RES 2 / 10 (THD 11.83 % / 11.44 %, still H3-led, under the 12 % cap), and the RES 20 ring
  reads H2 -44.4 dB, H3 -51.3 dB (with stage 3 at +0.08: -32.9 / -32.5, 11.76 / 11.36 %,
  ring H2 -46.6). The stronger set the research proposed (`s_all`: {+0.15, -0.125, +0.10,
  -0.15}) is **not shipped**: it failed `ladderWeightVsSVF` at RES 8 (bass -1.532 dB, bar
  -1.5) and the HP 24 oscillating handover (+1.16 / +1.26 dB, bar +1), so the designated
  softer fallback went in. **By-ear tuning (2026-10-25):** per stage, from the fallback,
  stage 3 at +0.10 (the research's value) adds 1.5 dB passband H2 and 2.2 dB ring H2 for
  0.021 dB of bass weight and the least handover cost; stage 1 at +0.15 adds as much but
  drove the CLIP -> LADDER HP 24 handover to +1.19 dB (with the HP zeroed on the handover;
  worth re-measuring now the HP is seeded); stage 2 at -0.125 takes 2 dB of H2
  away (opposite-sign stages cancel each other's H2); stage 4 at -0.15 adds 0.5 dB passband
  H2 and none on the ring. A uniform scale of the fallback by 1.1 / 1.2 read the bass weight
  -1.509 / -1.523 and the CLIP -> LADDER HP 24 handover +0.98 / +1.15 dB. Of the bass's
  -1.494 dB re SVF 24 at RES 8 (fallback), the asymmetry costs 0.145 dB (symmetric stages
  -1.349) and the 8 Hz HP 0.122 (HP off -1.372). Stage 3 at +0.10 reads -1.515, and the
  controller relaxed that one floor of `ladderWeightVsSVF` (bass, RES 8) from -1.5 to -1.6 dB
  rather than trim the output gain to the threshold (a first pass shipped `kOutGain` 1.203
  for it; reverted). Kick -0.411 / -0.506, bass -1.010 / -1.515 at RES 2 / 8. Still about
  0.5 dB less passband H2 than `s_all`. **Not yet compared by ear.**
- **8 Hz output high-pass.** The asymmetry rectifies, so the oscillation and loud passband
  tones carry DC. One 8 Hz high-pass per side (`FilterChannel::ladHp[2]`, `hpTick`,
  coefficient `1 - exp(-2 pi 8 / (2 sr))` per block) runs on the ladder engine's output sum
  at 2x. In a MODEL / TYPE fade it runs in the fade path on the **normalised** ladder sum
  (sum / weight, high-pass, times weight): on the weighted sum the filter's state tail was cut
  off when the ladder left a fade, and the switching schedule read 5.4 x / 5.8 x the steady
  curvature. Output DC on the RES 20 ring: -2.5e-5 (LP 24) / -1.8e-5 (LP 12). 40 Hz re
  100 Hz: -0.07 dB (`ladderHpLowEnd`; -0.076 since stage 3's bias, 2026-10-25). **Sub-heavy
  kicks at FREQ 60-100 are on the listening list.**
  **Seeded on a handover (2026-10-25):** a handover into a ringing ladder (`seedTap`) starts
  the high-pass on the seeded ring's DC instead of 0. `ladderRingDc` estimates it to second
  order: the seed puts the ring at the oscillation point's phase distribution (stage i
  amplitude `a 2^((4 - i) / 2)`); each asymmetric term carries the mean `-tb_i a_i^2 / (2 H)`;
  each stage balances its input and output terms at DC and u's mean is `-k m4`. The
  amplitude is capped at `kRingAmp sqrt(k - 4) H` with `kRingAmp` 0.16 (measured at RES 20),
  since a louder seed settles to the free ring within milliseconds while the HP would hold
  the excess for 20 ms. (The seeded ring itself is capped at the measured free ring,
  `ladderFreeRing`, since 2026-10-28; see "Seed cap" below. The DC estimate keeps the sqrt law
  it was tuned with, which sits under the free ring below RES 20.) u's tanh, which compresses u's DC, is not modelled, and
  the estimate under-reads (LP 24 / HP 24 -0.0024 / -0.121 against -0.0036 / -0.134 measured
  at RES 20, make-up 1.47), the safe side. The HP 24 mix carries 43 % of the ring's RMS as DC
  (LP 24 1.5 %). Peak over the larger steady peak at RES 20, seeded / zeroed HP, from SVF 24
  / CLIP 24 / DIODE 24 (`ladderHpSeededOnHandover`, bar +1), before the seed cap: HP 24
  +0.00 / +1.41, +0.00 / +0.18, -0.05 / -0.03 dB; NOTCH 24 +0.00 / +5.68, +3.95 / +6.89,
  -0.50 / -0.53. With the cap (seeded HP): HP 24 +0.00 / -0.00 / -0.13, NOTCH 24 +0.00 /
  +0.00 / -0.42 dB.
  **Seed cap (2026-10-28).** CLIP 24 -> LADDER NOTCH 24 at +3.95 dB (440 Hz, RES 20) was a
  known issue, "mostly not DC" because no fixed HP seed fixed it. Root cause: the seed carried
  the outgoing ring's level, and every scream source is louder than the ladder's free ring
  (state amplitude at RES 20: free ring 0.197, seeded from SVF 0.251, DIODE 24 0.318, CLIP 24
  0.355, CLIP 12 0.50). The ladder cannot hold the excess, which decays within about 5 ms,
  inside the fade, and NOTCH turns it into an overshoot: its mix sums pole outputs some 14 x
  its own output that cancel the ring at FREQ, so its steady peak is tiny (0.070 ladder, 0.045
  CLIP 24, against 0.29 / 0.47 on LP 24), and the excess ring's residual and rectified DC (a^2:
  the pre-HP NOTCH mean read -0.2 to -0.38 in the first period against -0.10 steady, the HP
  seeded at -0.087) stand well above it. The DC, then, but a decaying DC that tracks the
  transient, so no fixed HP state could match it. Capped, the incoming ladder starts at its
  own ring with the outgoing phase. The cap is `ladderFreeRing(k) H`, a fit sqrt(e) (c0 + c1 e
  + c2 e^2), e = k - 4, to the measured free ring's fourth-pole peak: 0.0854 / 0.1135 / 0.1385
  / 0.1639 H at RES 17 / 17.6 / 18.5 / 20, identical within 0.3 % at 110, 440, 1760 and 5000
  Hz (fit error under 2e-5). A first version capped at `kRingAmp`'s sqrt law, 14 / 6 / 2 %
  under the ring at RES 17 / 18.5 / 20: a seed under the ladder's own level rings up into
  NOTCH and overshoots (110 Hz CLIP 24 -> NOTCH 24 at RES 18.5 +1.24 dB, CLIP 12 -> NOTCH 12 at
  RES 17.6 +1.02; `ladderNotchSeedCapBelowTop` pins both). NOTCH is now in
  `screamModelSwitchWhileOscillating` (96 ordered pairs, 440 Hz RES 20).
  Measured at 110 and 440 Hz, RES 17 / 17.6 / 18.5 / 20, every source (SVF, CLIP, DIODE) into
  every ladder type and slope (192 pairs), peak / dip, uncapped -> fitted cap: 440 Hz RES 20
  NOTCH 24 CLIP +3.95 -> +0.00 dB; 110 Hz RES 20 NOTCH 24 CLIP +6.46 -> +0.00, NOTCH 12 CLIP
  +4.86 -> -1.86, HP 24 SVF +1.18 -> +0.00, HP 12 SVF +1.45 -> -0.10; 110 Hz RES 18.5 NOTCH 12
  CLIP +4.07 / -4.19 -> -2.86 / -0.33, NOTCH 24 CLIP +0.01 -> +0.00; 110 Hz RES 17.6 NOTCH 12
  CLIP +0.49 -> +0.49. The cap adds no failure over the uncapped seed. Narrower margins: 440
  Hz RES 20 NOTCH 12 SVF +0.16 -> **+0.75** dB (bar +1; the ladder's own NOTCH 12 waveform
  after a seed, the HP's under-read DC included) and LP 12 SVF dip -0.93 -> **-2.02** dB (bar
  -3: the ladder LP 12 taps p2, which the seed puts a quarter period ahead of the SVF's LP, so
  the two rings cross-fade 90 degrees apart; the louder seed hid it). 51 of the 192 pairs miss a
  bar with or without the cap, all below RES 20 or at 110 Hz, and the cap leaves them as they were:
  NOTCH ring-ups from a barely ringing source (up to +5.20 dB, 440 Hz SVF 12 RES 18.5; 440 Hz
  RES 17.6 CLIP 12 -> NOTCH 12 +1.02), SVF -> LADDER dips (to -52.8 dB at 110 Hz RES 18.5, 24
  dB) and CLIP -> LADDER dips at 110 Hz RES 17 (-23 to -34 dB); all on TODO.md. The two dip
  classes were reclassified on 2026-10-31 as test artefacts, not dropouts: the source was
  still ringing up at the switch (see the filter handover design's Results). Below the
  oscillation point the cap is off (0), so non-oscillating handovers and every steady
  render (all pins) are unchanged. A 0 dBFS kick on the switch into LADDER HP 24 / LP 24 reads -3.19
  / -2.45 dB (`ladderHpSeededHandoverKick`). Below the oscillation point the seed is 0, so
  every other handover is unchanged.
- **CPU:** the output pivots y1...y4 use `ladderPivot`, a [7/6] Pade tanh(x)/x that is
  continuous with 1/|x| beyond |x| 4.97 (relative error 1e-6 at |x| 3); the loop
  saturator u keeps libm. With libm on all five pivots "ladders switching" missed the
  25 % gate twice (30.7 / 28.7 %).
- Solver: fixed-pivot linearisation plus one corrector pass (pass 1 with the previous
  sample's gains, then the gains are re-evaluated and pass 2 solves again; pass 2's
  gains carry to the next sample). The plain previous-sample method made the
  self-oscillation sharp in proportion to frequency.

### RES -> k

`ladderFeedback(res)` in `Ladder.cpp`: **one k per engine for every type and slope**,
so a TYPE or SLOPE change no longer moves k (the former k-ramp corner is gone). The
SVF-match rule (peak gain at FREQ equals RES, per type) is dropped: a MODEL switch may
change level and resonance, and `ladderPeakMatchesSVF`, `ladderTypesMatchSVFAtFreq` and
`modelSwitchAtFreq` were deleted.

The spec asked for power laws (`k = 4 t^0.8`, `t = RES / 16.5`). They were a derivation
error: under the stated measurement they give LADDER RES 5 / 10 / 15 prominence of only
+0.2 / +8.8 / +24.0 dB (a dead lower half of the knob). Ruling (Task 1): each engine's k
is the closed-form inverse of a target small-signal prominence curve
(`P = (1 + k) / (4 - k)` for the ladder, so `k = (4 P - 1) / (1 + P)`), the target being
log-linear in dB through the research 3.5 points and a RES 0.5 anchor, reaching kOsc = 4
at RES 16.5 (the original table was -12.04 dB at RES 0.5 with k = 0, 4.1 / 9.6 / 23 dB
at RES 5 / 10 / 15; ladder fatness F3 raised it, below); the top from 4 to 5 over RES
16.5...20 was quadratic and is now `4 + t^0.8` (below). k is clamped to [0, kOsc] below 16.5.

**Ladder fatness F3 (2026-10-21):** the table is now **-3 / 7 / 12 / 23 dB at RES 0.5 /
5 / 10 / 15** (was -12 / 4.1 / 9.6 / 23); the top 16.5-20 was unchanged then (see below for the 2026-10-24 top). RES 0.5 is no
longer k = 0 but k = 1.07, so at BASS 0 its passband sits about -4.1 dB under flat
(`(1 + b0 k) / (1 + k)`); RES 2 sits about -4 dB at FREQ instead of -9. Reason: the old
law put the ladder 10-16 dB below the SVF at FREQ for the same knob.

| RES | 0.5 | 5 | 10 | 15 | 16.5 | 20 |
|---|---|---|---|---|---|---|
| k | 1.07 | 2.46 | 3.00 | 3.669 | 4.0 | 5.0 |
| target prominence | -3 | +7 | +12 | +23 | | |

(k from the closed form at the table points; `ladderResLaw` checks the measured
prominence against them.)

**Law top, ladder warmth (2026-10-24):** over RES 16.5...20 with `t = (RES - 16.5) / 3.5`,
**`k = 4 + t^0.8`** (`kTopK` = 5 at the end), replacing the quadratic top. k is 4.21 / 4.64 /
5.0 at RES 17 / 18.5 / 20 (the quadratic gave about 4.02 / 4.33 / 5.0). The design text quoted
4.20 / 4.57; 4.57 does not follow from its own formula, and the formula is what shipped.
The curve is steep just above 16.5 (infinite slope at the start of the top), so the knob
feels as if the ladder wakes up in the first notches past 16.5: RES 17 already sings
(free ring -20.5 dBFS, `ladderRes17Sings`) while RES 16.5 stays silent (-108 dBFS), and the
last stretch to 20 changes slowly. RES 17-18 is where the character of a RES sweep or LFO
now lives. **Knob feel is on the listening list.**

(Prominence is the peak at FREQ minus the passband at FREQ / 10, so the readings sit
0.1 dB under the table.) At BASS 1 the shelf lifts the passband and the RES 15 peak
re the passband reads +16.6 dB, under research 3.1's +18...+24 window; the peak re
input is at most +22 dB as Clarification 2 prioritises (`ladderRes15Peak`, +16.61).

### Self-oscillation (RES 20)

Identical at BASS 0 and 1 (the loop has no input, so BASS cannot move it), and at
DRIVE 0 and 1 (the make-up restores the reference headroom `kMakeupRef` = 1.47, so the
free oscillation is the same render). Starts at RES 17.0 from silence (hard bar
16...17.5); with the 2026-10-24 law top it sings clearly at RES 17 (**-20.5 dBFS**, bar
-24...-17; RES 16.5 reads -108; -20.88 since the make-up 1.47). Level **-13.95 dBFS** at
RES 20 since the by-ear tuning of 2026-10-25 (make-up 1.47; LP 12 -13.65). Before it: -12.4
(LP 24 -12.46...-12.09 over BASS and DRIVE after the warmth pass; slope 12 about -12.1; it was
-14.0 / -13.7 before ladder fatness F2 and the 1.75 reference), window -16...-5 dBFS
(research 4.1; was -12...-3 when the make-up added +3.5 dB). Pitch at RES
20 on the settled tail (after the sag and the cubic trim): +0.02 / +0.02 / +0.03 /
+4.2 cents at 110 / 440 / 1760 / 7040 Hz on the tests'
autocorrelation `PitchMeasure`, which reads a pure 7040 Hz sine +4.6 cents sharp;
counting zero crossings the ladder reads -0.43 cents at 7040 Hz and -1.9 at 12 kHz. A
0 dBFS sine at FREQ / 4 damps it by 79.0 dB (bar 6 dB). LP 12 and HP 12 carry the oscillation trim `1 / (k - 3)` above k = 4
(exactly 1 below), as before. Ring spectrum at RES 20, 440 Hz: H2 -44.4 dB, H3 -51.3 dB
(`ladderRingH2`; -46.6 before stage 3's bias went to +0.10; the pre-warmth ring had H2
absent). The ring is pure at the start and
gains its character through the breathing and the sag below.

### Breathing resonance (RES above 15)

Ladder warmth, part 4 (spec: `docs/plans/2026-10-24-ladder-warmth-resonance-design.md`).
Above RES 15 the ladder's feedback gain follows the programme: a hit ducks the ring and it
swells back over the beat, like a real ladder whose loop gain sags under load.

- **Detector, per side** (`FilterChannel::breath[2]`, `LadderBreath { env, envS }`): the
  DIODE top detector's form (linear, `kEnvCap` 1e4, denormal flush) on
  `max(|even|, |odd|)` of the **drive-stage output** (after DRIVE, before BASS and the
  ladder), **attack 5 ms, release 300 ms**, then a **15 ms smoother** `envS`. It is the
  ladder's own state, not `DiodeTop`'s, because both engines run during a DIODE <-> LADDER
  fade. Named listening constants: `kBreathDepth` 0.15 and `kBreathReleaseS` 0.3; the attack
  and the smoother are not (a 1 ms attack following a 52 Hz kick body put k-ripple products
  at -91 dB in the 2-5 kHz band).
- **Depth:** `t = clamp((RES - 15) / 5, 0, 1)`, `k_eff = k (1 - 0.15 t min(envS, 1))`, so
  the full 15 % at RES 20 and nothing at 15. Computed **once per frame per side**, never per
  2x sample (`ladderStep(k_eff, ...)`, a per-side `LadderStep`).
- **k_eff and BASS:** the BASS floor, the shelf amount and `bassK` (NOTCH numerator) are
  built from `k_eff`, so the passband does not pump by `(1 + k) / (1 + k_eff)` on every hit.
  The ladder tick receives `k_eff`, so `ladderPitchTrim` and `ladderMakeup` follow it.
- **Type gains on the steady k:** `ladderSelect` evaluates `ladderGain` / `ladderOscTrim`
  (the 12 dB mixes' oscillation-level trim `1 / (k - 3)`, the BP's `(4 - k)`) on the frame's
  steady k (`LadderStep::kOut`), not on `k_eff`. On `k_eff` the trim became an output gain
  that followed the detector, so on LP 12 / HP 12 each hit swelled the ring by about 1.5 dB
  before it ducked (final review, Important 1; derived +1.75 dB at RES 20 against LP 24's
  -2.33). Measured on the loop at RES 20, breathing on minus bypassed (30 ms windows centred
  20 / 40 / 60 ms after a kick; 10 ms ending at 300 ms), before / after the fix:
  LP 12 +1.16 / +1.30 / +1.49, -5.95 -> -1.26 / -1.78 / -1.81, -8.12 dB; HP 12
  +1.41 / +1.36 / +0.57, -1.59 -> -0.94 / -1.65 / -2.69, -3.74 dB (LP 24, unchanged:
  -1.27 / -1.68 / -1.68, -4.42). Pinned by `ladderBreathing12` (no swell in the hit, the
  300 ms ring at least 2 dB under the bypassed render). Below RES 15 `kOut == k_eff` bit for
  bit, so no pin moved. `seedTap` reads the make-up from
  `k * kEffScale[s]`: `FilterChannel::kEffScale` is a per-side `double` ratio k_eff / k, exactly
  1.0 when the breathing is off (a stored absolute k would read 0 on a fresh channel and break
  the bit-identity of the k-only seed).
- **Gating:** the detector and step run only while the ladder has weight (steady tap or any
  fading ladder tap) and RES is above 15 at a block end (`breathGate` per block, `breathRuns`
  per frame); otherwise the state is cleared and the render is bit-equal to the bypassed one
  (`ladderBreathOffBelow15`: RES 12, 14.9, 15 and a 12...15 triangle). A MODEL fade into an
  oscillating ladder starts with a cold detector, so the first hit ducks the seeded ring.
- **Master channel:** the "drum" there is the whole mix, so a master LADDER above RES 15
  breathes with every hit, as the master DIODE pumps. Intended (spec Decision 4).
- **2-5 kHz products (`ladderBreathClean`):** the oscillation make-up follows k_eff, so the
  breathing also moves a gain around a filter with memory (input / m(t), output x m(t)),
  which amplitude-modulates the ring and the kick. That is the whole excess over the
  bypassed render (constant m): identical in every loop window, 1.5-2.5 kHz, about 110 dB
  under the ring. It moves with the reference (on - bypassed -0.46 / +0.26 / +0.75 / +1.53
  / +2.64 dB at 1.75 / 1.70 / 1.65 / 1.60 / 1.47; measured, not derived). On the steady k it
  reads -0.26 but the in-hit dip goes, so the make-up keeps k_eff and the bar is +3.5 dB over
  bypassed, +3 over SVF 24, still 33 dB under the 1 ms-attack prototype (-91.2).
- **Measured**, 130 BPM kick loop, LP 24, FREQ 150, BASS 1, DRIVE 0 (10 ms windows):

| Reading | Value | Bar / reference |
|---|---|---|
| RES 20 ring 300 ms after a kick, breathing on / bypassed | -17.56 / -13.96 dBFS (duck 3.60 dB, make-up 1.47; -17.02 / -12.60, 4.42 dB at 1.75) | >= 3 dB under the bypassed render (`ladderBreathing`) |
| RES 20 ring before the next kick | -14.2 dBFS | for reference (no bar; see below) |
| free ring at RES 20 | -12.45 dBFS | pre-kick within 2 dB of it (-14.1) |
| ring before the next kick, RES 18.5 | -20.78 dBFS vs SVF 24 -18.09 (make-up 1.47; -18.53 at 1.75) | -4...+1 dB re the SVF (`ladderRing185VsSvf`, re-anchored by the user's decision; -14.6 without the breathing at 1.75) |
| kick peak on the loop | 0.85 (bypassed 0.99) | |
| ring x body sideband at +52 Hz | -25.7 dB re the ring | < -22 |
| 2-5 kHz band, RES 20 | -124.23 dB (bypassed -126.86, SVF 24 -126.34) at make-up 1.47; -126.4 / -125.3 / -126.3 at 1.75 | relative: <= bypassed + 3.5 dB and <= SVF + 3 dB (was +0.5 / +1; see below) |
| curvature of a 14...20 RES triangle | 1.28 (steady 1.25; bypassed 1.49) | 3 x |
| handover SVF 24 / DIODE 24 -> LADDER at RES 20 | peak 0.8518 / 0.8522 vs steady 0.8514; ring -8.30 | steady |

  Two bars were changed from the plan and are deliberate. The duck bar is relative only: the
  plan's absolute bar (the 300 ms ring under the ring before the next kick) read 2.79 dB on a
  10 ms window that sits on a ring x kick-body beat, which swings neighbouring windows by up
  to 6 dB, and on a 30 ms window centred at 300 ms, wide enough to cover the beat, it reads
  0.24 dB, so it measured the beat, not the breathing (Task 3 shipped it at 2.5 dB; dropped in
  the final fix wave, final review Minor 2). The check against the bypassed render shares the
  beat in both renders. The 2-5 kHz bar
  is relative, because this measurement's floor is about -126 dB even for the SVF 24 (the
  research harness read -158); the 1 ms-attack detector still fails it at -91.

### Thermal pitch sag

Ladder warmth, part 5. A real ladder's pitch sags a few cents as the stages heat under a
sustained ring. `LadderState::therm` is a one-pole of `|u| / H` (tau 0.3 s at the 2x rate,
`TickCtx::thermA = 1 / (0.3 * 2 sr)` per block) updated after pass 2, and the tick scales the
cutoff coefficient: `g *= 1 - kThermCents min(therm, 1)` with `kThermCents` = 0.004. It
only lowers g, so it cannot make the loop self-sustain. `reset()` clears it (a handover seeds
it 0, so a seeded ring starts up to about 3.7 cents sharp and sags, like a fresh bloom) and
`finite()` checks it.

- **Sag:** the RES 20 ring at 440 Hz reads +3.74 cents between 0.1-0.2 s relative to the
  settled 3-4 s (bar 2...4; `ladderPitchSag`). Before the sag it read +0.81 (the bloom's own
  amplitude detune).
- **Static part:** the settled `therm` is a function of k only, so it is folded into
  `ladderPitchTrim` (the cubic in RES -> k above), re-fitted so the settled tail stays within
  0.1 cents of in tune from RES 17 to 20 at every DRIVE and FREQ. What stays audible is the
  dynamic part: a ring blooming after a quench starts sharp and sags over about a second, and
  a loud hit resets it.

### Drift (filter follow-ups C5)

Every ladder runs a small, fixed component mismatch, always on:

- **Law.** Per channel, side s and stage i, the stage's integrator gain is
  multiplied by `m[s][i] = (1 + d_i)(1 + e_s)` inside `LadderState::tickPre`
  (its `d_i` and `a_i`). `d_i` is uniform in +-1 % (`kDriftStage`), drawn per
  side and stage. Its mean over the four stages is removed, and if a term then
  exceeds 1 %, all four are scaled back to 1 %. So there is stage spread
  without a per-track pitch offset. `e_left = +e`, `e_right = -e`, with e
  uniform in +-0.25 % (`kDriftSide`): an L / R mismatch of up to 0.5 %, mono
  pitch centred. Every multiplier is within 1 +- 0.0126.
- **Seeds.** `Rng(0xD21F7000 + channel)`, drawn once in `gdsp_filter_create`
  and stored in `GDSPFilterBank::drift`. Each track and the master
  (channel `GDSP_MAX_TRACKS`) has its own table. `gdsp_filter_reset`,
  `prime` and a fresh export bank keep the same table, so export matches
  playback. There is no walk over time.
- **Test hooks.** `gdsp_debug_filter_bypass_drift` runs the nominal circuit
  (all multipliers 1.0, the pre-drift ladder bit for bit:
  `driftBypassReproducesNominal`). `gdsp_debug_filter_drift` reads one
  multiplier. Characterisation tests that measure the nominal law on one channel use
  `FilterTest.nominalBank()`.
- **Measured.** On LADDER 24 LP, FREQ 1000, RES 12 with seeded noise,
  rms(L - R) / rms(L) per channel ranges from 1.9e-3 (track 0, -54 dB) to
  2.4e-2 (track 1, -32 dB), against 1.9e-6 with drift bypassed (dither only);
  `driftLeftRightDiffer` asserts the minimum over all channels. The RES 20 ring
  of every TYPE and SLOPE stays within 1 dB of the nominal bank on each
  channel, except NOTCH (1.0-1.9 dB): its output there is the ring's residual
  at the notch zero, and the per-stage mismatch leaves more of it.
- **NOTCH is shallower.** The ladder NOTCH is a pole mix whose zero at FREQ
  relies on four matched stages, so the per-stage mismatch (not a cutoff
  shift) leaves a residual. Over all 7 channels and both sides the null at
  FREQ reads -28.1...-35.8 / -26.2...-34.4 dB at RES 10 (12 / 24 dB) against
  -58 nominal, and -39.5...-64.9 / -38.8...-55.7 dB at RES 0.707 against -80.
  `ladderNotchDepthDrift` bars every channel and side at -25 dB; the nominal
  law keeps its -30 dB bar on the nominal bank. Part of the hand check.
- **Seeded handover overshoot.** A screaming CLIP into LADDER NOTCH at 110 Hz
  overshoots the +1 dB handover bar with drift on: the seed cap is fitted to
  the nominal free ring. Worst over all 7 channels and both sides: CLIP 12 at
  RES 17.6 +2.11 dB (track 0 right; nominal +0.49), CLIP 24 at RES 18.5 +1.48
  dB (track 3 left; +1.10...+1.48 on four channels; nominal +0.00).
  `ladderNotchSeedCapDrift` checks every channel and side against bars of
  +2.4 / +1.75 dB, accepted by ruling (final review), and fails if the worst
  falls back under +1, so the overshoot neither grows nor passes silently.
- **Audible side effect.** A self-oscillating ladder heard in mono beats at
  the L / R pitch difference: up to about 2.2 Hz at 440 Hz (22 Hz at 4.4 kHz) at the full 0.5 %; the tracks as seeded beat at 0.14 Hz (kick), 1.60 (snare), 1.11 (hihat), 1.56 (openhat), 1.63 (clap), 0.54 (bass) and 0.25 Hz (master) at 440 Hz. This is part of the hand check.
- **CPU.** Four multiplies per ladder tick. Release bench, thread-CPU means over three runs, before
  C2 / after C2 / after C5: "all ladders" 15.61 / 15.66 / 15.53 %, "all ladders steady" 15.18 /
  14.48 / 14.60 %, "ladders switching" 13.52 / 13.64 / 13.50 %, "all ladders top" 16.84 / 16.70 /
  16.83 %. Direct `gdsp_filter_process` LADDER 24 steady: 181.5 µs per block after C2 and 182.3 µs
  after C5.

### BASS: low shelf with a floor

BASS is a low shelf on the loop input, not a full-band boost. The loop input is

    x (1 + w b0 k) + w (1 - b0) BASS k LP1(x)

`w` is the type's BASS weight (LP 1, others 0, crossfaded with the smootherstep weights
in fades), `LP1` a TPT one-pole low-pass at **FREQ / 2 on the ladder (FREQ / 4 on DIODE; ladder
fatness F1 moved the ladder's corner up from FREQ / 4 so the shelf no longer leaves a
trough at 0.25-0.85 x FREQ, where a kick's body sits)** (`BassShelf`, per engine and side,
double state, coefficient ramped with FREQ; tick, clear and seeding rules in
`Filter.h`) and `b0` the floor: **0.27 on LADDER (0.38 on DIODE)**, chosen so BASS 0
loses at most 8 dB at the oscillation point. NOTCH keeps its numerator low-side term,
`B = 1 + k (b0 + (1 - b0) BASS)`.

- **BASS 1** holds FREQ / 10 within 1 dB of RES 0.5 up to RES 16: worst 0.28 dB
  (`bassHoldShelf`).
- **BASS 0 floor** (`bassFloor`, LP 24, 100 Hz, re the ladder's flat passband, input x
  output gain 1.2): -4.02 / -4.98 / -6.25 / -6.79 / -7.32 / -7.46 / -7.53 dB at RES 0.5 / 2
  / 5 / 10 / 15 / 16 / 16.5, monotonic (RES 0.5 is k = 1.07 since the raised RES table). Above the
  oscillation point it follows the floor's `(1 + b0 k) / (1 + k)` (-8.1 dB at k = 5)
  plus the loop saturator's gain reduction (`ladderBass0Levels`: -7.53 / -7.79 / -8.80 dB
  at RES 16.5 / 18 / 20; 0.8 dB past -8 at RES 20, like DIODE's -8.67).
- Research 3.1 trough (BASS 1, RES 10, re FREQ / 10): minimum -1.58 dB at 0.35 FREQ,
  inside the -1...-5 dB window.
- Why not the feedback high-pass the first ladder spec preferred: it couples tuning, k
  and the oscillation level to BASS; the input path keeps all three independent.
- BASS is an LFO target (`ModTarget.filterBass`, group `.filter`) and ramps per sample.
- Kick bar (`ladderKickBound`, bar 2.0, RES 16 / 20, BASS 0 / 1, DRIVE 0 / 1, both
  slopes, FREQ 100): peaks 0.74...0.93, the largest LP 12 at RES 16, BASS 1, DRIVE 0;
  RES 20 reads 0.74...0.89 (LP 24 BASS 1 DRIVE 1; with the old make-up up to 1.22 on LP
  24). The test asserts RES 20 LP 24; the RES 16 and LP 12 figures are a one-off sweep.
  `ladderLoudKickRing` (RES 12, DRIVE 1): loud -46.19 dB, quiet -46.62 dB, linear
  reference -40.48 dB. The quiet-kick comparison is a bounded assertion
  (`loud < quiet + 1 dB`): the drive stage's harmonics of a loud kick land on FREQ.

### Types by pole mix

`ladderSelect` mixes the pole outputs `p1...p4` and the input `u`. **Every tap (LP /
HP / BP / NOTCH, 12 and 24) is also multiplied by a fixed output gain
`LadderState::kOutGain` = 1.2 (+1.6 dB), outside the loop** (ladder fatness F1; the
analytic `ladderMix` test model carries it). A MODEL switch SVF <-> LADDER therefore
steps up to 2 dB (`modelSwitchLevel` bar widened 1 -> 2 dB; measured 1.66 / 1.31). Output
gains (`ladderGain`) normalise the level, before that:

| Type | Mix | Gain |
|---|---|---|
| LP 24 | p4 | none |
| LP 12 | p2 | 1 below k = 4, then `ladderOscTrim` (1 / (k - 3)) |
| HP 24 | u - 4 p1 + 6 p2 - 4 p3 + p4 | 1.0808 (+0.675 dB) |
| HP 12 | u - 2 p1 + p2 | 1.0320 (+0.27 dB), then `ladderOscTrim` |
| BP 24 | p2 - 2 p3 + p4 | (4 - k), floor 0.05 |
| BP 12 | p1 - p2 | (4 - k) / 2, floor 0.05 |
| NOTCH | numerator form, below | 1 |

- The BP gain holds the peak at 0 dB at every RES, like the SVF's normalised BP
  (the floor mirrors the SVF's `kMinBpR`). The HP gains split the error between
  4 x FREQ and the top of the passband.
- **NOTCH is not the standard table.** With `t_m = (1 - P)^m P^(4-m)` the output
  is `t4 + c (t3 + t1) + (1 + B) t2 + B t0`, i.e. the numerator
  `(1 + s^2)(s^2 + c s + B)` over the ladder's denominator, with
  `B = 1 + BASS k`. `c = 2` and `B = 1` is the standard `1 - 2P + 2P^2`. The
  standard N^2 for 24 dB measured -3.2 dB against the SVF at 4 x FREQ, has no
  free DC term for BASS to lift, and N (12 dB) is wider than the SVF notch. The
  tuned values are `c12 = 2.89` (analytic match to the SVF 12 at 4 x FREQ) and
  `c24 = 2.65`. As a result ladder NOTCH 12 and 24 are nearly the same shape.
  Depth at FREQ is -108 dB (bar 30 dB).
- **Known: NOTCH upper skirt.** At BASS 1 the notch has a second dip between
  1.5 and 3 x FREQ, worst -3.88 dB (24 dB, RES 5, at 1.5 kHz; 12 dB -3.26 dB;
  RES 10 -2.87 / -3.61 dB). At BASS 0 it is 0.4-0.6 dB deeper (worst -4.37 dB),
  so it is mostly the notch's own skirt. The SVF's minimum over the same range
  is -0.05 to -0.23 dB. `notchUpperSkirt` floors it at -6 dB (widened from -5: with the native RES law the second zero pair sits at `sqrt(1 + BASS k)` with a smaller k at RES 5 / 10; worst readings -5.17 dB at 24 dB RES 5, -4.41 at RES 10, -4.44 / -3.74 at 12 dB).
- There is no level match against the SVF any more (dropped with the SVF-match rule): a
  MODEL switch may change level and resonance. The BP is still normalised to a 0 dB peak at
  every RES, like the SVF's.

## SCREAM model

Spec: `docs/plans/2026-10-19-scream-filter-design.md` (Results there carry the
acceptance numbers). Code: `Sources/GroovyDSP/Scream.h`, `Scream.cpp`, and the
engine / tap / fade logic in `Filter.h`, `Filter.cpp`. MODEL = SCREAM is the
ladder's rowdy brother: a rough, clipping, screaming resonance. VOICE picks one
of two engines, **CLIP** (a Korg35-style Sallen-Key with a clipping diode
amplifier in the resonance feedback, natively 12 dB) and **DIODE** (a coupled
four-stage diode ladder, natively 24 dB). Both run at 2x inside the same
`Halfband2x` pair, after the unchanged DRIVE stage and dither, with double
state. The unit-cutoff prototypes are evaluated with TPT, so a test's linear
model is the analog H(s) at `s = j w_res tan(pi f / 2 fs) / tan(pi FREQ / 2 fs)`.
Every constant is set by measurement against the research descriptions
(listening checks are pending); none is fitted to hardware.

### CLIP (Sallen-Key, 12 dB native)

- **Topology.** LP1 feeds a second stage `LP2 = y` with a feedback path
  `+ HP(clip(k y)) - beta k y`. `D = s^2 + c1 s + w0^2`, `c1 = 2 - (1 - beta) k`,
  `w0^2 = 1 + beta k`. The resonance sits at `w0`, so the integrators run at
  `g / w0` (`clipG`) to keep the resonance at FREQ.
- **Nonlinearity.** An asymmetric diode clipper in the feedback amplifier, now with
  knees +1.25 / -1.9 (1.52 : 1; was 2.5 / 3.75), plus the forward saturator on the drive
  output (see Character below). The feedback clipper changes only the damping
  term, so it cannot move `w0` and the scream stays in tune. It is bounded and
  has slope <= 1, which the Gotcha on loop gain in CLAUDE.md requires. The
  asymmetry is the source of the even harmonics.
- **Beta.** `kBeta = 0.25` is an unclipped DC negative-feedback path. It is the
  source of the BASS 0 thinning (`1 / (1 + beta k)`), and BASS 1 restores it
  with `x (1 + BASS beta k)`. At BASS 1 the passband matches the SVF's at FREQ / 10;
  the peak no longer matches (CLIP has its own RES law).
- **Solver.** Closed form in `y` with the clipper's gain held (fixed pivot),
  plus one corrector pass. The denominator is floored at 0.05; the RES map
  never reaches it (it would need k > 7.5 at 0.45 fs, the top k is 2.99).
- **Mixes.** LP `y`; HP `u - c1 v + (c1 - w0^2) y`; BP `max(c1, 0.028 w0) (v - y)`
  (the floor mirrors the SVF's); NOTCH `u - c1 (v - y)`.
- **CLIP 24** (the builder's call): each type's Sallen-Key output feeds a clean
  linear TPT SVF at FREQ, Q 0.707 (`CleanStage`, one per type and side, in
  `FilterChannel::clipPost`). The type is the same: LP, HP, BP x 2R, NOTCH =
  LP + HP. This is the spec's "the SK into a second, clean 2-pole at Q 0.707",
  with the resonance and clipping on the SK. One clipping SK serves both
  slopes (one engine), so a slope change inside CLIP never restarts the loop.
  The SK runs at `Q' = sqrt(2) RES` up to RES 10 (kept from the SVF-match era;
  with the native law CLIP 24 is no longer matched to the SVF 24). The BASS
  boost goes on the SK input, LP only. The scream keeps the SK's tuning and
  sits 3 dB under CLIP 12 (-9.63 against -6.60 dBFS) with its harmonics filtered.

### DIODE (coupled diode ladder, 24 dB native)

- **Topology.** `y_i' = f(y_{i-1} - y_i) - f(y_i - y_{i+1})`, `y_0 = u`: the
  stages load each other (no buffers), which is what makes it looser and
  squelchier than the Moog ladder. `L = s^4 + 7 s^3 + 15 s^2 + 10 s + 1`,
  `D = L + k`. It oscillates at `w_r = sqrt(10 / 7)` when `k = 901 / 49 = 18.39`
  (research 2.5 gives 17-18).
- **Nonlinearity.** Three places (headrooms in Character below). The loop saturator
  `u = H_loop tanh(xin - k y4)` (`H_loop` 3.5, was 6; `xin` the loop input after the
  input saturator and BASS) bounds the scream without moving the poles (it acts on the
  forward gain). The four stage diodes use a rational soft clipper
  `x (27 + x^2) / (27 + 9 x^2)` (reaches 1 with zero slope at |x| = 3, within 0.024 of
  tanh) as an optimisation: one division instead of a libm tanh. Stage saturation
  moves the coupled poles (it detunes), so the stage headroom is a trade: now 12 (was
  30) with a g-dependent pitch trim. The input saturator sits outside the loop.
- **Solver.** Fixed pivot, tridiagonal elimination with the loop closed in `u`,
  one corrector pass on the loop saturator's gain only. The four stage gains
  use the previous sample's values (their headroom keeps them near 1). One
  division per elimination (projective: every reciprocal comes from one
  `1 / (D1 D2 D3 D4)`), float `tanh` for the pivot gains, double state. These
  were done for CPU (Scream CPU, below) without removing a saturator or the 2x.
- **RES map.** One native k per engine for every type and slope (RES law section
  below); `K0 = 18.39`, top 3.0 x K0 = 55.2 at RES 20.
- **Mixes** (basis `u, y1..y4`). LP 24 `y4`. HP 24 `1.15 (s^4 + 3 s^3)`: a pure
  `s^4` left the 4 x FREQ level 3.3 dB under the SVF 24 (the coupled ladder's
  slow transition); this keeps 4 x at -0.62 dB and the passband top at +1.2 dB
  at the cost of an 18 dB / oct stopband, in character with the diode LP's
  gentle slope. BP `max(K0 - k, 0.0028 K0) / w_r^2 s^2`. NOTCH
  `(s^2 + w_r^2)(s^2 + 5.4 s + B)`, `B = (1 + BASS k) / w_r^2`.
- **DIODE 12** (the builder's call): other numerators of the same ladder. The
  stage numerators `n1 = s^3 + 5 s^2 + 6 s + 1`, `n2 = s^2 + 3 s + 1`,
  `n3 = s + 1`, `n4 = 1` and `u` (which carries `L`) span every numerator up to
  `s^4`.
  - **LP 12 = (y2 + y4) / 2** `= 1 + 1.5 s + 0.5 s^2`. The ladder's precedent
    (`y2` alone) broke the kick bar: `|N(j w_r)|` is 3.61, and a kick through
    RES 16, BASS 1, DRIVE 1 peaked at 2.24 against 2.0. The mean has `|N|` 1.82
    and peaks at 1.44. The cost is the shape against the SVF 12 at RES 0.707 (pre-pass, old RES 0.707 k):
    **+3.6 dB at FREQ / 2** (`y2` alone: +2.0) and +0.4 dB at 2 x FREQ.
  - HP 12 `u - 2 y1 - 4 y2 + 14 y3 - 9 y4 = s^2 (s^2 + 5 s + 1)`; matches the
    SVF 12 HP at 4 x FREQ within 0.05 dB at RES 0.707 with no output gain (pre-pass, old RES 0.707 k).
  - BP 12 `y1 - 2 y2 + y3 = s n2`, normalised by
    `max(K0 - k, 0.0028 K0) / (w_r |n2|)`.
  - NOTCH 12 uses DIODE 24's form with `c = 5.57`, fitted to the SVF 12 at
    FREQ / 10 and 4 x FREQ.
  - The RES map is the shared native law (the per-type "gain at FREQ equals RES" maps
    were dropped with the SVF-match rule).

### DIODE top-of-RES stage (pumping compressor and distortion)

Spec: `docs/plans/2026-10-21-ladder-fatness-diode-top-design.md` (Results there).
Code: `DiodeTop` in `Scream.h`, applied in `Filter.cpp`. SCREAM DIODE only (not CLIP,
not the ladder). Requested as "analog compression and distortion when the diode model is
chosen and the RES is fully open". **Listening check pending.**

- **Placement.** On the sum of the DIODE taps at 2x, after `screamSelect` and before the
  halfband. During a MODEL or VOICE fade it acts on the DIODE taps' normalised mix and
  the weight is multiplied back in, so the stage fades out with the engine.
- **Sidechain.** A feedforward peak follower on the drive stage's output (after DRIVE and
  dither, before the DIODE input saturator and BASS), one step per output frame on
  max(|even|, |odd|) of the two 2x samples. The incoming drum therefore ducks the scream.
  Input capped with `fmin` (1e4) so a NaN or infinity cannot poison the envelope.
- **Compressor constants:** threshold -12 dBFS, ratio 10:1, soft knee 6 dB, attack 1 ms,
  **release `kReleaseS` 180 ms (listening range 150-250)**, **make-up `kMakeupDb` +3 dB
  (range 0...+5)**. Gain computer per output frame in float (`fastLog2` / `fastExp2`,
  under 1e-4 dB error); the gain is `exp2((t makeup - t GR) log2(10) / 20)`, so t = 0 is
  exactly 1.
- **GR smoother** (beyond the spec): a 0.5 ms one-pole on GR in dB (`kCornerS`). The
  one-pole attack's slope steps at an onset, and on a hat the LP removes, the scream
  bent with nothing to mask it. Steady loop curvature at RES 20 fell from 12.4x RES 16's
  to 2.5x (2.7 absolute; stage bypassed 1.45x); GR peaks and recovery moved under 0.01 dB.
- **Clipper.** Asymmetric rational soft clip (`softClipf`), knees 0.6 positive / 0.9
  negative, flat beyond 3x the knee, blended as `v + t (clip(v) - v - dc)`.
- **DC blocker** (25 Hz, the drive blocker's coefficient at 2x) acts on the clipper's
  **difference term only** (deviation from the spec's whole-output blocker): the offset
  comes only from the asymmetry, and a whole-output 25 Hz high-pass would cost about 1 dB
  at 50 Hz at RES 20.
- **Fade-in.** `t = clamp((RES - 17) / 3, 0, 1)`, evaluated per frame, with `c.res`
  ramped per sample like k. Below RES 17 the stage is skipped and its state reset: it
  contributes exactly nothing (output bit-equal to the bypassed render).
- **State** per side in `FilterChannel::top[2]` (envelope, applied gain, GR smoother,
  DC blocker), cleared with the DIODE engine, in `finite()`. The detector and smoother run
  on every engine while RES is above 17 (the drive output is shared), so a handover into
  DIODE finds a warm envelope; `computeGain` runs only while DIODE plays, and `seedTap`
  into DIODE seeds the smoother from `DiodeTop::staticGr()` and clears the blocker.
- **Debug API (test-only):** `gdsp_debug_filter_diode_gr` (side 0's applied GR in dB
  times t), `gdsp_debug_filter_bypass_diode_top` (bypass per bank).
- **Measured** (130 BPM kick-and-hat loop, DIODE LP 24, FREQ 150, BASS 1, DRIVE 0): GR
  at the kick 1.72 / 5.15 / 10.30 dB at RES 17.5 / 18.5 / 20 (targets 1.7 / 5 / 10, 2 dB);
  scream alone at RES 20 H2 / H3 -28.3 / -24.6 dB (bar above -30); scream level -7.8 /
  -9.0 / -8.1 dBFS LP 24 / HP 24 / LP 12. On the kick-only loop the GR left before the next
  kick is 0.08 / 0.23 / 0.45 dB (bar 1); with the hat 0.32 / 0.96 / 1.93 dB (the research
  found 1.7 at RES 20).
- **CPU.** The stage costs about 26 ns per stereo frame at RES 20. The DIODE loop pivot's
  tanh branched on the argument size and mispredicted every cycle of the RES 20 scream
  (about 30 ns, 7 %); `tanhXdXfast` (a [9/10] Pade, Estrin evaluation) removed that
  (DIODE LP 24 at RES 20: 396-405 -> 360-367 ns per stereo frame bypassed, 431-435 ->
  386-387 with the stage). The benchmark gained "Waveguide all screams top" and
  "Waveguide screams switching top" (RES 20 on every track and the master); see the
  spec Results for every run and the one marginal max-gate case.
- **Aliasing at RES 20 (pre-existing).** The scream alone at RES 20, LP 24, folds at
  -22.8 / -43.2 / -57.4 / -98.2 dB re the scream at FREQ 12 / 7 / 5 / 3 kHz and
  -20.1 / -16.9 dB at 17 / 19 kHz (Hann FFT, worst bin). The DIODE loop's saturators at
  2x produce this: the stage bypassed reads the same within 0.5 dB, and the clipper adds
  no fold of its own (`diodeTopScreamAlias`, bar: stage at most 1 dB over bypassed). With
  the clipper engaged under the band at RES 17.5, DRIVE 1 (HP 24 FREQ 20 Hz, 12 kHz tone)
  the alias reads -46.2 dB (bypassed -47.0; bar -35). A bright scream near Nyquist is on
  the TODO list.

### RES law, oscillation trims and BASS

Reworked by the filter character pass (`docs/plans/2026-10-19-filter-character-design.md`).
Nothing here was tuned or confirmed by ear; listening checks are pending.

- **One native RES law per engine** (`screamFeedback(voice, res)`): k does not depend on
  TYPE or SLOPE, so those changes no longer ramp k, and the SVF-match rule (gain at
  FREQ equals RES) is dropped together with its tests. As for the ladder, each k is the
  closed-form inverse of a target prominence curve (CLIP `P = Q(k)`, DIODE
  `P = (1 + k) / (K0 - k)`), log-linear in dB through the research 3.5 points and a RES
  0.5 anchor, reaching kOsc at RES 16.5; the quadratic tops to RES 20 are unchanged
  (the spec's power laws were a derivation error, see the Results of the character spec).
  The DIODE anchor is its existing RES 0.5 value k = 5.46 (-6.02 dB), not k = 0: at k = 0
  the coupled poles spread so far that FREQ / 10 is already -3.8 dB.

  | RES | 0.5 | 2 | 5 | 10 | 15 | 16.5 | 20 |
  |---|---|---|---|---|---|---|---|
  | CLIP k | 0 | 0.636 | 1.554 | 1.987 | 2.453 | 2.667 | 2.987 |
  | DIODE k | 5.463 | 6.975 | 10.19 | 12.35 | 16.63 | 18.39 | 55.16 |

  Prominence at BASS 0, native slope (target in brackets): CLIP 12 +2.93 / +7.52 /
  +17.92 dB [3.0 / 7.6 / 18] and DIODE 24 +2.58 / +6.79 / +19.91 dB [2.7 / 6.9 / 20] at
  RES 5 / 10 / 15.
- **Oscillation trims** keep the scream inside the level window and in tune, ramping
  from 1 at the oscillation point to full at RES 20. Pitch: CLIP +24 cents (the hotter
  knees detune it), DIODE a g-dependent quadratic trim (`diodeTrimAtTop`; stage headroom
  12 detunes the untrimmed scream -68.6 ... +18.6 cents from 110 to 10000 Hz). Level
  (HP / NOTCH output gains): CLIP HP 0.56, NOTCH `kClipNotchOscGain` 0.4; DIODE HP 0.13,
  NOTCH 0.041, DIODE 12 LP 0.55, HP 0.1, NOTCH 0.041. **Make-up is a knee scale**, not
  an output gain: the loop is homogeneous, so scaling the knees brings the scream back
  to level exactly like a make-up gain while the passband and a kick keep their level
  (`clipKneeScale` 1 -> 1.6, `diodeKneeScale` 1 -> 2.0 over RES 16.5...20).
- **High-RES passband (DIODE HP and NOTCH): accepted by ruling** (unchanged by the
  character pass beyond a re-recorded RES 20 row). At RES 20 a DIODE HP / NOTCH passband
  is 28-50 dB down (HP @ 4 x FREQ -38.72, NOTCH @ FREQ / 10 -28.32, NOTCH @ 4 x FREQ
  -50.22 dB, `diodeHighResTrim`): **a MODEL switch to DIODE HP or NOTCH at RES 17-20 is a
  level jump.** Below RES 16.5 the trims are exactly 1. Listening check pending
  ("DIODE at high RES").
- **CLIP output attenuation above the oscillation point** (`clipOutAtt`, a true
  output gain `1 / (1 + kClipKneeG g^2 t)`, at most 1): needed because the knees open
  with FREQ (below) and the scream level otherwise rose up to +9 dB at the clamp. A kick
  at RES 20 therefore loses about 0.7 / 2.2 / 5.5 dB at FREQ 7 / 12 / 19 kHz against
  RES 16.5 (coordinator's figures, not re-measured). Scream level over FREQ
  (`clipScreamLevelFlatOverFreq`, RES 20): CLIP 12 -6.6 / -6.7 / -7.2 / -8.7 dBFS at 440 /
  7000 / 12000 / 19000 Hz (spread 2.1 dB); CLIP 24 -9.6 / -9.7 / -10.0 dBFS at 440 / 7000 /
  12000 Hz (-11.9 at 19 kHz is 0.1 dB from the -12 floor, so 19 kHz is left out of the test).
- **BASS on DIODE is the ladder's low shelf** (`x (1 + w b0 k) + w (1 - b0) BASS k
  LP1(x)`, LP1 at FREQ / 4, `b0` 0.38, see the Ladder BASS section), on the input
  after the DIODE input saturator. **CLIP keeps its full-band
  boost** `x (1 + BASS beta k)` (weight 1 on LP, 0 on the other types, crossfaded with
  the fade). BASS 1 holds FREQ / 10 within 0.09 dB (DIODE, `bassHoldShelf`; CLIP within
  0.18 / 0.09 dB at 12 / 24 from the earlier measurement).
- **BASS 0 level at 100 Hz** (LP 24, FREQ 1000, `bassFloor`): DIODE -6.30 / -6.64 /
  -7.09 / -7.28 / -7.54 / -7.59 / -7.61 dB at RES 0.5 / 2 / 5 / 10 / 15 / 16 / 16.5;
  CLIP -0.07 / -1.27 / -2.77 / -3.41 / -4.06 / -4.24 / -4.33 dB. Above the oscillation
  point DIODE reads -8.03 / -8.67 dB at RES 18 / 20 (`screamBass0Levels`): **over the
  -8 dB bar by 0.7 dB at RES 20** (the loop saturator's gain reduction there; a `b0` of
  about 0.42 would hold -8 everywhere, a listening choice). CLIP at RES 10 loses -3.41
  dB, outside research 3.2's -4...-8 window by 0.6 dB (CLIP's BASS path is untouched).
  CLIP -> DIODE at BASS 0 steps 3.80 / 3.87 dB at RES 10 for every slope pair (bar 5; the
  research measured 20.7 dB before). A BASS LFO swept 0...1 on DIODE LP
  (`diodeBassSweep`): curvature 1.05x / 1.07x steady, level span 6.24 / 6.48 dB at
  RES 10 / 16 (bar 8 dB). Listening check pending ("CLIP vs DIODE at BASS 0").

### Character: saturators and knees

Constants are measured starting points, not hardware fits.

- **CLIP forward saturator** (`ClipState::forward`): an asymmetric rational tanh-like
  curve, knees +1.5 / -2.5, on the drive output before the BASS boost and the
  Sallen-Key. It is outside the loop with slope 1 at 0 and at most 1 everywhere, so it
  cannot affect stability or pitch; the small-signal response is the linear model
  within 0.1 dB. The asymmetry is in the knee form (a |x|^3 term), not a bias.
  **Feedback knees** 2.5 / 3.75 -> 1.25 / 1.9; overdrive at RES 20 `kClipTop` 1.12 -> 1.3.
  Measured: passband THD 5.39 % (H2 -32.5, H3 -26.8 dB) at 0 dBFS, RES 10, 100 Hz;
  peak harmonics at FREQ H2 / H3 -29.43 / -28.53 dB (0.6 dB margin on H2); RES 20 H2 /
  H3 -24.8 / -26.9 dB; scream -6.60 dBFS (CLIP 24 -9.63); pitch +0.53 / +0.49 / -0.12 /
  -5.01 cents at 110 / 440 / 1760 / 7040 Hz.
- **CLIP knees open with FREQ** (`kClipKneeG` 2.5: `m = 1 + 2.5 g^2`, +0.2 % at 1 kHz,
  +9 % at 7 kHz, x 1.9 at 19 kHz at the tick's g, `clipG`; the raw-g figures are +0.3 % /
  +16 % / x 2.7): an anti-alias measure, not in the
  research. Without it the CLIP alias floor at DRIVE 1 (12 kHz tone, FREQ 19 kHz) read
  -42.7 dB against the -45 bar; with it -64.8 / -61.9 / -46.1 dB at DRIVE 0 / 0.5 / 1
  (`clipAliasFloor`). The clipper is inside the implicit loop solve, so ADAA was not
  possible.
- **DIODE input saturator** (`DiodeState::input`): symmetric rational curve, headroom
  1.5, outside the loop. **Stage headroom 12** (was 30), **loop headroom 3.5** (was 6;
  the research said 3, which gave prominence at 0 dBFS -12.9 dB and -30.6 dB alias; 4.0
  gave RES 10 THD 0.37 % against the 2x-LADDER bar; 3.5 is the only grid point meeting
  both, with thin margins). DIODE passband THD 2.80 % (H3 -31.1, H2 -98 dB); prominence at
  0 dBFS, RES 10 -11.78 dB (floor -12); RES 20 -9.30 dBFS, pitch 0.04 / 0.00 / 0.16 /
  1.04 cents. A -6 dBFS sine at FREQ / 4 pulls the oscillation pitch -6.65 cents (window
  5-40).
- **DIODE alias at DRIVE 1** (12 kHz tone, FREQ 19 kHz, RES 10): **-36.6 dB** (base
  -53.7, the LADDER then read -38.7; it now reads -29.2 at DRIVE 1, see the Ladder
  headroom), caused by the loop headroom 3.5; it has no bar of its own and the test
  ceiling is -35 dB (`diodeAliasFloor`). DRIVE 0 / 0.5 read -67 dB. **This holds below the
  top-of-RES stage only.** At RES 20 the DIODE loop itself folds at -15...-23 dB near
  Nyquist (FREQ 12-19 kHz, bypassed stage identical); see "DIODE top-of-RES stage".
- **Roughness against LADDER** (`screamRoughness`, RES 20 H3 and RES 10 THD at 440 Hz,
  -12 dBFS): LADDER H3 -51.22 dB, THD 0.21 %; CLIP H3 -26.85 dB (+24.4), THD 2.40 %
  (11.7x); DIODE H3 -35.35 dB (+15.9, bar 15), THD 0.43 % (2.11x, bar 2x).
- **Distinctness (research 3.4)** (55 Hz saw, 0 dBFS, LP, FREQ 1000, RES 5, BASS 1,
  power centroid to 20 kHz): 24 dB SVF / LADDER / DIODE 195.7 / 101.0 / 96.8 Hz; 12 dB
  SVF / LADDER / CLIP 214.1 / 128.1 / 133.2 Hz. **The 20 % centroid bar holds against
  the SVF only** (ratios 1.61...2.02) and fails between LADDER and the SCREAM voicings
  (1.04): the centroid of a low saw is set by the fundamental and the resonance, and
  research 3.5's laws give the three engines nearly the same RES 5 prominence (4.1 /
  3.0 / 2.7 dB). The harmonic-distance bar was widened 3 -> 2 dB for LADDER 12 vs CLIP
  12 (measured 2.30; soft-bar trade-off, CLIP's forward saturator and hotter knees
  compress it toward the ladder; separating them needs research C3, two clipping
  sections, out of scope). **The saw centroid and saw RMS are blind to asymmetry** (the
  distortion lands on harmonics a saw already has), so CLIP vs LADDER 12 is separated by
  H2 instead (`clipVsLadder12Asymmetry`: a sine at FREQ at RES 10, 0 dBFS, H2 re H1 CLIP
  -29.4 dB vs LADDER -123.9 dB; passband H2 at 100 Hz -32.5 vs -95.3 dB, bar 20 dB
  apart). **Superseded 2026-10-24:** the ladder now has even harmonics (asymmetric stage
  outputs), so the test compares the even/odd balance instead, see Ladder tests. DIODE differs from LADDER by 7 dB in harmonic levels (up to 20 dB near
  FREQ). Listening check pending ("CLIP vs LADDER distinctness").
- **DIODE slope near the corner** (research 3.3 +2 / +3 dB over LADDER 24 at 1.2 / 4 x
  FREQ) widened: at matched prominence (LADDER RES 7.5, 6.8 dB both) 4 x FREQ is +2.62 dB
  and 1.2 x FREQ -0.88 dB (bars +2 and -1.5); same-RES readings are -2.01 / +2.17 dB.
  **DIODE RES 20 H3** reads -35.35 dB against the research's -32 (widened; the four
  coupled poles filter the saturator's harmonics, overdrive 5.0 reaches only -34.1 dB
  at -67 cents of detune, and tuning is a hard bar).
- **GMax constant** (`kDiodeTrimGMax` 0.4555 = tan(pi 12000 / 88200)): corrected to match its
  documented intent; it shifts DIODE tuning by 2.1 cents above 12 kHz, inside the bars.
- **RES 20 tuning above 7040 Hz: known, untested.** The tests' autocorrelation
  `PitchMeasure` is unreliable this high (a pure sine reads +4.6 cents at 7040 Hz and
  -25.7 at 12 kHz), so these are zero-crossing counts over 1 s (a pure sine reads within
  0.004 cents). DIODE, both slopes and BASS: -3.6 / -12.7 / -42.9 cents at 7040 / 10000 /
  12000 Hz, so a 12 kHz row fails the 25-cent bar and was not added. Above about 14 kHz
  the DIODE scream sits near 14.7 kHz whatever FREQ is (+84 cents at 14 kHz, -147 at
  16 kHz). CLIP: -10.0 / -19.3 / -25.1 / -21.4 / -10.4 cents at 7040 / 10000 / 12000 /
  14000 / 16000 Hz. The 7040 Hz readings in this document (CLIP -5.01, DIODE +1.04) are
  autocorrelation readings.

### Measured behaviour (kept hard bars)

`ScreamFilterTests`, BASS 1 unless named. Small signal against each voicing's linear
model within the 0.1 dB bar (not re-measured by the character pass); NOTCH
depth below -30 dB at RES 0.707 / 2 / 5 / 10; oscillation start RES 17.0 on all four
voicing / slope combinations (hard bar 16...17.5); kick peaks at RES 16 | RES 20 (bars
2.0 | 2.5, BASS x DRIVE worst): CLIP 12 1.07 | 1.39, CLIP 24 0.95 | 1.18, DIODE 24
0.74 | 0.90, DIODE 12 0.80 | 0.77. Self-oscillation level per type at RES 20 (440 Hz,
LP / HP / BP / NOTCH dBFS): CLIP 12 -6.60 / -5.45 / -32.2 / -16.3, CLIP 24 -9.63 /
-8.42 / -32.3 / -32.9, DIODE 24 -9.30 / -9.38 / -35.6 / -19.8, DIODE 12 -9.56 / -9.62 /
-35.4 / -19.7 (window -12...-3). `screamRecoversAfterHit` and `clipLowCutoffSweep`
still pass their bars.

Level and ceiling: the filter has no hard ceiling of its own. A hot SCREAM track can
exceed full scale before the master bus (CLIP 12 kick peak 1.39 at RES 20); the master
chain's brickwall limiter is the ceiling.

### Seeding and clearing on switches

Rules shared with the ladder (see Switching), now over five engines. A running
state is never touched: an engine that has weight (for the SVF 24, its type's
second section) keeps running, so a SLOPE or TYPE change inside LADDER, CLIP or
DIODE, and a change back to an engine still fading out, never restart a loop.
A non-running incoming engine is seeded from the loudest-weighted tap by
`clamp((RES - 10) / 6.5)`, 0 below RES 10 (cleared) and 1 from RES 16.5. Every
engine reads and writes its resonance as a pair (lp, bp) at FREQ, bp a quarter
period ahead at equal size:

- **CLIP:** `ClipState::seed` sets `y = lp`, `s y = w0 bp`, and the feedback HP
  integrator to `LP(z)`, `z = min(k, 2 + beta k) y`; LP1 starts cleared.
  `readSeed` uses `yLast` / `vLast` (`bp = (v - y) / w0`), which are
  output-neutral.
- **DIODE:** `DiodeState::seed` sets `y_i = n_i(j w_r) y4` and the loop pivot
  gain to `K0 / k` above the oscillation point. `readSeed`: `lp = y4`,
  `bp = (y3 - y4) / w_r`.
- **CLIP 24:** the pair is the clean section's output; read as
  `(lp, bp) -> (-bp, lp) / sqrt2`, the inverse when written into the SK. When
  CLIP is already running and its CLIP 24 tap has no weight, `seedClipClean`
  starts the incoming type's clean section at the steady state the SK's
  resonance drives (a clear below RES 10). It resets before it writes, so stale
  state cannot arise. Without it, a screaming CLIP 24 TYPE change dipped
  -1.99 dB (LP -> HP at 50 Hz); with it -0.59.
- **BASS shelf state.** LADDER and DIODE each keep a `BassShelf` (one-pole at FREQ / 4)
  per side. Between the two shelf engines the state is copied exactly; from SVF or CLIP
  it is the low-pass estimate scaled by the resonance seed's amount. Measured
  against the clear-only and full-estimate policies on the switching schedules
  (worst ratio 2.72x, bar 3x). A CLIP seed is converted through `clipOutAtt` at the
  tick's g (`FilterChannel::gLast`); `clipHighFreqHandover` (12 and 19 kHz) cannot
  discriminate the raw-g version (the crossfade absorbs the 2.8 dB seed mismatch), so
  the fix is kept for correctness only.
- **Tap-phase rotation and free-ring caps (2026-10-31, filter handover design).**
  The pair is the loudest-weighted tap's, but each tap's output carries its own
  phase against the (lp, bp) ring. `seedTap` rotates the pair by
  `theta = phi_from - phi_to` (`lp' = lp cos theta + bp sin theta`, `bp' = bp cos
  theta - lp sin theta`; skipped for theta 0 or a zero pair, so RES 10 and below
  and every zero-angle pair are bit-identical) using `handoverTapPhase`, in
  degrees: SVF LP 0 / HP 180 / BP +90; LADDER 24 LP 0 / HP 0 / BP 180; LADDER 12
  LP +90 / HP -90 / BP 180; CLIP 12 LP 0 / BP +90 / HP `atan2(-c1 w0, -w0^2)`
  (`c1 = 2 - (1 - beta) k`, `w0 = sqrt(1 + beta k)`: 180 at RES 16.5, 156 at RES
  20); CLIP 24 LP 0 / BP 180 / HP (CLIP 12 HP + 180); DIODE 24 LP 0 / BP 180 /
  HP -68.3; DIODE 12 LP +80.9 / BP 186.8 / HP 274.1; NOTCH 0 on every engine. A
  nested retarget rotates by the loudest-weighted tap's phase, not `c.tap`'s.
  After the rotation a seed into CLIP or DIODE is capped at the engine's free
  ring (`clipFreeRing`, `diodeFreeRing`: RES 16.5 / 17 / 17.6 / 18.5 / 20 =
  0 / 0.076 / 0.170 / 0.328 / 0.662 for CLIP in LP 12 output units, a CLIP 24
  pair / sqrt 2; 0 / 0.076 / 0.172 / 0.320 / 0.582 for DIODE in y4 units; linear
  in RES; the CLIP table is the 110 / 440 Hz measurement, where `clipOutAtt` is
  about 1), phase kept. Into DIODE a limit applies that is the larger of three terms:
  the free ring (`diodeFreeRing`), a taper term `taper(RES) * min(1, 150 / hz)`
  and a floor of 0.01 (y4 units), where `taper(RES)` is 0.1 at and below RES 16.5
  and `max(0, 0.1 - 0.032 (RES - 16.5))` above (0.084 at RES 17, zero from RES
  19.625) and `hz = exp(logHz)` is the ramped FREQ the tick's g uses. The filter computes g once per block when the block's FREQ step is 0, which is bit-identical to computing it per tick (`gSteady` in `Sources/GroovyDSP/Filter.cpp`). The 0.1 ceiling
  exists because a kick body in the source's state, not a ring, clipped the DIODE
  stages (SVF -> DIODE NOTCH 12, 60 Hz, RES 15 under the loop reached |y| 21.5). The
  taper is linear in RES, and the DIODE limit is continuous in RES (the free ring
  and the taper cross at RES 17.042 at and below 150 Hz); a step to the free ring
  (0.015 at RES 16.6) made loop dips into DIODE HP up to 19 dB deeper than shipped.
  The `150 / hz` factor (2026-10-31, `docs/plans/2026-10-31-diode-seed-limit-design.md`)
  is 1 below 150 Hz (at 150 Hz up to rounding), so a seed there is bit-identical to the RES-only taper
  (`diodeSeedLowFreqPin`); above it the ceiling falls with FREQ, because the DIODE
  rings up at a rate proportional to FREQ and a large seed overshoots. At 19 kHz
  the factor is under 0.008, so the limit is the 0.01 floor or the free ring (the
  floor binds at every RES at or below 16.5 from about 1.5 kHz up, and to about RES 16.56; at RES 16.8 the free ring, 0.046, is larger). CLIP's
  limit is unchanged (the free-ring cap). The seed is also unrotated when it enters
  DIODE at and below RES 16.5 (`th = 0` there; rotated from RES 16.6): below the
  oscillation point the source's state is a kick body, not a ring, so a tap-phase
  rotation has nothing to match; leaving it unrotated removed 4 of the 41 failing
  audible grid cells (`diodeSeedUnrotatedBelowOsc`; research 2.1, `rec+nr`).
  What the caps, the taper and the rule cost against shipped (a few deeper loop dips
  at 60-880 Hz, the free-ring LADDER -> DIODE HP bursts at RES 16.6-16.9 left
  smaller than shipped but not gone) is on TODO.md, filter handovers (a)-(e), and
  in the handover design Results B3. The cap reads the ramped RES at the seed, which may be mid-ramp on a
  preset load. Seed-time only; no steady path moved (the five pins are unchanged).
  The per-type sign tried before (next bullet) was a one-number version of this
  and measured worse.
- **Phase pair for every type is LP's (before 2026-10-31).** A per-type sign (HP negated, as the
  SVF's `hp = -lp`) was tried for CLIP 24 and measured worse (CLIP 24 HP ->
  DIODE 24 HP dip -0.8 dB against -0.4, DIODE -> CLIP -0.5 against -0.1). Each
  engine's HP / BP / NOTCH relate to the pair in their own way, so no per-type
  phase is exact across engines.
- **BASS rescale in scream fades.** The loop input carries the fade-weighted
  mean of the types' BASS boosts. In an LP -> HP fade, the HP tap starts with
  LP's boost (DIODE: `1 + k`, about 18x at RES 14), and the falling boost made
  a resonant burst (DIODE 12 TYPE at RES 14 read 3.05x its steady curvature,
  with BASS 0 0.91). In scream fades each tap's output is rescaled from the
  mix's boost to its own, `(1 + bassK w_type) / (1 + boost k)` (`beta k` for
  CLIP; for DIODE the DC boost per k is `w (b0 + (1 - b0) BASS)`; for CLIP 24 before
  the clean section: `screamBassComp`). The boost weights follow a smootherstep (C2)
  shape in fades (`fadeShapeC2`): with one k and raised-cosine weights DIODE type steps
  still read 2.96...4.11x. Result: DIODE
  12 TYPE RES 14 2.07x, DIODE 24 TYPE 2.06x (2.58x). The steady path is
  untouched. The ladder keeps its shared boost; rescaling it per tap would move `ladderBitIdentity` (TODO.md).

### Tests

`ScreamFilterTests` (see `docs/testing.md`), both voicings and both slopes
unless named. Switch curvature (switched / steady, bar 3x), RES 6 / 14:

| Switch | RES 6 | RES 14 |
|---|---|---|
| model, CLIP 12 | 1.71x | 1.29x |
| model, DIODE 24 | 2.41x | 2.41x |
| voice, slope 12 | 2.16x | 1.63x |
| voice, slope 24 | 2.48x | 1.85x |
| slope inside CLIP | 1.08x | 1.09x |
| slope inside DIODE | 1.18x | 1.09x |
| type, CLIP 12 | 1.66x | 1.73x |
| type, CLIP 24 | 2.23x | 2.15x |
| type, DIODE 12 | 2.55x | 2.07x |
| type, DIODE 24 | 2.23x | 2.06x |
| combined | 2.06x | 1.39x |

The "steady" reference is the largest steady curvature of the configs the
schedule visits, not the SVF LP 12 the ladder test uses: CLIP 12 HP alone reads
2.6 steady, and a waveform dump showed the "spike" in CLIP LP <-> HP at BASS 1
is a smooth resonant burst after the boost change; a click reads 50 or more.
Mid-fade retarget (32-frame blocks, back after 96 samples, bar 1.5x): 1.000x
LADDER 12 -> CLIP 12, 1.156x LADDER 24 -> DIODE 24, 1.232x CLIP 12 -> DIODE 12,
1.033x DIODE 24 -> CLIP 24, 1.024x SVF 24 -> CLIP 24, 1.259x SVF 12 -> DIODE 12.
Oscillating handovers (RES 20, 440 Hz; peak against the larger steady peak,
bar +1 dB; worst 10 ms dip against the quieter steady, bar -3 dB), every
ordered pair of SVF / LADDER / CLIP / DIODE at both slopes: worst peak +0.12 dB
(24 dB DIODE -> CLIP), worst dip -0.13 dB; with LP, HP, BP and NOTCH in
`screamModelSwitchWhileOscillating` (96 ordered pairs, NOTCH since the ladder seed
cap, 2026-10-28) the worst is peak +0.75 dB (NOTCH 12 SVF -> LADDER) and dip
-2.02 dB (LP 12 SVF -> LADDER), at 440 Hz. VOICE CLIP -> DIODE -> CLIP while oscillating, back mid-fade
(bar +1 / -6 dB): peak +0.06 dB, dip -0.37 dB at worst (CLIP 24 / DIODE 12: peak -0.36 dB, dip -0.37 dB). `clip24TypeWhileOscillating`
(50 and 440 Hz): HP -> LP peaked +0.97 dB at 50 Hz before the character pass (**0.03 dB under its +1 dB
bar**; pre-pass figure, not re-measured) (+0.80 dB of it is CLIP 24's own HP / LP mix, present before the seed).

Filter handover tests (2026-10-31; figures: `docs/plans/2026-10-30-filter-handover-design.md`
Results). `handoverBars` replaces the 10 ms windows: the peak reads against the
larger steady peak after the switch (floored at `peakFloor`, which every caller
states: -20 dBFS for the new NOTCH / BP bars, 0 for the pre-existing ones), the dip over windows of
`max(10 ms, one period of FREQ)` against the quieter of the source's level in the
0.5 s before the switch and the destination's steady level, and an `Issue` is
recorded if the source is not stationary (a pure 60 Hz sine reads -0.6 dB in a
10 ms window; a 20 Hz one -6.1). New: `tapPhaseTable`, `clipHpTapPhase`,
`hp24PhaseMatchedHandover` (LADDER -> SVF HP 24, 110 Hz RES 20: dip -3.53 ->
-1.81), `lp12PhaseMatchedHandover` (SVF -> LADDER LP 12 440 Hz: -2.02 -> -0.10),
`handoverSeedPathPins` (fingerprints of the seed path: the zero-angle pairs at RES
20 and every pair at RES 5 / 10; the RES 20 value was re-recorded when the caps
landed, since four of its pairs enter CLIP / DIODE), `midFadeRetargetRotated` (SVF HP 24 ->
LADDER HP 24 -> CLIP HP 24 with the second change inside the fade; a one-period
sliding window catches a rotation by `c.tap`: -5.1 dB), `screamFreeRingTable`,
`diodeSeedCapped` (HP 12 / 24 +0.80 / +0.74 dB with the taper, +0.04 at worst before it, NOTCH under the floor),
`clip24SeedCap` (unfloored; DIODE / LADDER BP 24 -> CLIP BP 24 -0.18 / -2.20,
+2.16 without the / sqrt 2), `diodeSeedBlowUp` (RES 12 / 15 / 16.5 / 16.8 / 17, SVF /
LADDER / CLIP into DIODE NOTCH, LP, HP at both slopes on the kick-and-hat loop,
peak under 1.5 x the larger steady peak: worst before 23.68 / 1.09, after 1.0011 x),
`diodeSeedBandDips` (the tapered DIODE ceiling: SVF / CLIP / LADDER into DIODE HP 12 /
24 at 110 Hz on the loop, RES 16.6-17.3, dip under both steady renders within 3 dB
of shipped `a198c40`'s per-case figure; worst margin 0.15 dB at RES 16.9);
`diodeSeedFreqBand` (the FREQ-aware limit, 2026-10-31: SVF / CLIP / LADDER into DIODE HP 12 / 24
at 440 / 880 Hz on the loop, RES 16.5-17.3, dip within 3 dB of shipped's per-case figure and
floored peak within `max(1, shipped's)`; red on `336b202` with 440 Hz RES 16.8 SVF -> HP 12
-13.30 against a -8.6 bar, tightest green dip 440 Hz RES 16.6 SVF -> HP 12 -2.71 against -3.36),
`diodeSeedFreeRingBand` (free-ring LADDER -> DIODE HP 12 / 24 at 440-1760 Hz, RES 16.6-17.3, floored
peak within +1 dB: 880 Hz RES 16.6 +11.19 red, +0.43 green), `diodeSeedUnrotatedBelowOsc` (SVF /
CLIP into DIODE HP and BP, 12 / 24, at 110 Hz RES 12 / 15, the seed unrotated below RES 16.5;
red on the six cases the rule fixes, e.g. RES 12 CLIP -> HP 12 -13.16 against a -5.91 bar),
`diodeSeedLowFreqPin` (seeds into DIODE at 110 Hz RES 16.8 and 60 Hz RES 17 fingerprinted
before the change, so the FREQ-aware limit is bit-identical to the RES-only taper below
150 Hz, and at 150 Hz up to rounding) and `diodeSeedTopFreqFinite` (19 kHz, RES 16.5 / 16.8, HP 12 and NOTCH 12: worst 1.05 x the
larger steady peak, bound 1.5; green before and after). The two band tests and the unrotated test
assert a -40 dBFS floor per case (`min(srcPreDb, dstEndDb)`; the quietest `diodeSeedUnrotatedBelowOsc` case reads -32.0) and name
the cells the law leaves outside a bar. `screamSwitchSmooth` at RES 14 (bar 3): combined 1.77 -> 1.43.
`screamModelSwitchWhileOscillating` now reads peak +0.75 dB (NOTCH 12 SVF ->
LADDER) and dip -1.16 dB (HP 24 LADDER -> SVF, 440 Hz); it was -2.02 (LP 12 SVF
-> LADDER). The 180 degree class is narrowed, not closed.

Pins (re-recorded by the character pass: `clipPin` 11840324233866048634, `diodePin` 15598534626916987923 (since re-recorded: 16189696343920220047 after the DIODE top stage); before it 13740001810760567627 / 15059268086310736340), from a
schedule that cycles TYPE every 8 blocks and steps RES 12...20 past the
oscillation point (first recorded when the BASS rescale was added). `bitIdentity` and the three
`driveZeroPinned` pins (all SVF) never moved; `ladderBitIdentity` is re-recorded
(3232674499150411838 after ladder fatness; it was 7386156954947851880).

## Scream CPU

Release benchmark (same command as Ladder CPU), thread CPU, gate 25 % on the
max. DIODE needs the most per tick, so the cases run DIODE 24 ("all screams":
every track and the master on SCREAM, DIODE, 24 dB, DRIVE 0.5, FREQ LFOs;
"screams switching": every 4 blocks all 7 filters step through
LADDER -> SCREAM CLIP -> SCREAM DIODE at 24 dB, so every change is an engine
crossfade).

Decisions that came out of the spike:

- **`kEngineFade` is now 192** (was 512). With 512 the first DIODE spike missed
  in "screams switching" at 30.0 % max (p99 26.4 %: every fade block runs two
  engines for the whole block) and "ladders switching" read 27.75 %. The 192
  fallback the spec pre-approved took "screams switching" to 22.8-24.1 % in the spike runs (final figures below). The
  ladder's earlier ruling to keep 512 is superseded (see Switching).
- DIODE was cut from 128 ns to 84 ns per stereo tick pair (ladder 71 ns) without
  removing a saturator or the 2x: one division per elimination, one
  elimination per tick, float `tanh` for pivot gains, and the rational soft
  clipper on the stages.

Three runs of the final code at `kEngineFade` 192, thread CPU mean / p99 / max %
(gate: max under 25 %), then the wall-clock mean / max against the 11.61 ms budget
for runs 1, 2, 3:

| Case | Run 1 | Run 2 | Run 3 | Wall mean / max (runs 1 ; 2 ; 3) |
|---|---|---|---|---|
| Waveguide | 5.20 / 6.04 / 6.82 | 5.19 / 6.02 / 7.17 | 5.19 / 6.01 / 7.19 | 5.21 / 6.82 ; 5.20 / 7.17 ; 5.20 / 7.35 |
| Waveguide all filters | 9.76 / 11.08 / 24.39 | 9.77 / 11.10 / 13.27 | 9.75 / 11.08 / 13.29 | 9.77 / 31.64 ; 9.78 / 13.27 ; 9.76 / 13.29 |
| Waveguide all ladders | 14.10 / 15.93 / 19.15 | 14.10 / 15.95 / 26.73 (miss) | 14.12 / 16.02 / 18.22 | 14.11 / 19.22 ; 14.11 / 35.71 ; 14.13 / 18.22 |
| Waveguide ladders switching | 13.00 / 16.65 / 19.06 | 12.98 / 16.61 / 19.27 | 12.97 / 16.58 / 20.57 | 13.01 / 19.06 ; 12.99 / 19.27 ; 12.98 / 20.57 |
| Waveguide all screams | 14.45 / 15.98 / 19.10 | 14.45 / 15.98 / 18.75 | 14.45 / 16.01 / 19.85 | 14.46 / 19.11 ; 14.46 / 18.75 ; 14.46 / 19.85 |
| Waveguide screams switching | 14.21 / 17.59 / 21.55 | 14.20 / 17.56 / 21.34 | 14.22 / 17.58 / 20.48 | 14.22 / 21.55 ; 14.21 / 21.34 ; 14.23 / 20.48 |

Outputs are `/tmp/bench1.txt`, `bench2.txt`, `bench3.txt` (not committed); the
command is the one above, about 9 minutes a run. All 25 cases are in each run;
in run 1 every non-filter engine case passed (worst max 18.94 % thread,
KarplusStrong); run 3's "Scanned heavy" max was 33.34 % (miss).

- **SCREAM costs 4.3-4.4 points of mean over the SVF, the same as the ladder**
  (all screams 14.45 against all ladders 14.10-14.12, all filters 9.75-9.77).
  Both SCREAM cases passed in all three runs, thread max 18.75-21.55 %.
- **The max gate shows single-block spikes on this machine, in one run each,
  with mean and p99 unchanged.** Run 2: "all ladders" 26.73 % thread (35.71 %
  wall) missed the gate, its mean (14.10) and p99 (15.95) equal to runs 1 and 3
  (max 19.15 / 18.22). Run 1: "all filters" 24.39 % (31.64 % wall, it passed).
  Run 3: "Scanned heavy" 33.34 % (a non-filter engine, gate missed). Earlier SCREAM
  work saw the same on one "all screams" block (36.0 %) and one "ladders
  switching" block (28.2 %), each in one run only. Cause not
  identified: the gate uses thread-CPU time, which excludes preemption (the
  wall figure, 31-36 %, shows preemption in addition), and the ladder cases read
  18-20 % in the other runs ("all ladders" 19.15 / 18.22, "ladders switching"
  19.06-20.57). Gating the benchmark on the max stays flaky;
  a p99 gate or a best-of-three could replace it. Nothing was changed for them.
- "Screams switching" is the tightest filter case, 20.5-21.6 % max, 3.4 points of
  headroom; "ladders switching" fell from 24.7-24.8 % (512) to 19.1-20.6 % (192).

### Final record after the character pass

Four runs of the final code (thread CPU mean / p99 / max %, gate max under 25 %):
"all filters" 9.79-9.81 / 11.13-11.17 / 12.90-13.63, "all ladders" 14.50-14.52 / 15.71-15.81 /
18.51-19.45, "ladders switching" 13.28-13.29 / 16.90-16.97 / 18.75-20.07, "all screams"
14.82-14.85 / 16.25-16.37 / 18.51-19.68, "screams switching" 14.77-15.62 / 17.85-19.46 /
20.88-21.71. Every filter case is under the gate in every run; three of the four runs passed
all 25 cases (run 2 missed on "Scanned heavy", a case without a filter, 26.23 %). The
character pass cost no mean CPU (the means equal Task 4's and the earlier SCREAM record).
Single-callback max spikes recur on this machine with mean and p99 unchanged; with the CPU
core recorded, the spiking callbacks ran on P cores (an intra-callback move between P cores
with wall time above CPU time), never on an E core. All four runs are tabulated in the Results
of `docs/plans/2026-10-19-filter-character-design.md`.

## SVF at 24 dB

- Two TPT SVFs in series per side: `svfBw` (Q 0.707) first, then the resonant
  stage. DRIVE runs once, in front. TYPE at 24 dB uses the same type in both.
- **The resonance is on the second stage.** If the resonant stage came first the
  Q 0.707 stage after it would cut the self-oscillation by 3 dB, to -14.7 dBFS,
  outside the -12...-3 window. With the resonant stage last, SVF 24 oscillates
  at exactly SVF 12's level and pitch (-11.67 dBFS, +0.32 cents).
- **The second stage runs at Q = sqrt(2) RES** up to RES 10 (`svf24Damping`).
  The Q 0.707 stage is -3 dB at FREQ, so this makes the pair's gain at FREQ
  equal RES, the same as SVF 12. Above RES 10, R runs
  linearly to the SVF 12 value at RES 20. Cost: the RES 0.707 passband has a
  +0.65 dB hump (Q 1 against Q 0.707).
- One second-stage SVF per type per side (`svf2[4][2]`), because on a TYPE fade
  each type's chain needs its own input; a shared stage would have to mix its
  input across types. A steady SVF 24 ticks two SVFs.
- Small-signal against two cascaded RBJ sections at 2x: worst 0.0114 dB (bar
  0.1) for LP, HP and BP at RES 0.707 and 5.

## Switching (MODEL, SLOPE, TYPE)

- **Taps.** Each (model, slope, type) is a tap: 0-3 SVF 12, 4-7 SVF 24, 8-15
  ladder (slope and type outputs of one running ladder), 16-19 CLIP 12, 20-23
  CLIP 24, 24-27 DIODE 12, 28-31 DIODE 24. There are five engines (SVF 12,
  SVF 24, ladder, CLIP, DIODE), each with its own state; the two slopes of CLIP
  share one engine, as do the two of DIODE and of the ladder.
- **Nested fades.** Every change pushes a fade `{tap, left, len}` onto a stack of
  up to 8. The weights are `w = wBase`, then for each fade
  `w = (1 - m) w + m [tap]` with `m` the raised-cosine position. The mix that
  was playing keeps evolving under the new fade, so a change during a fade
  retargets from the current mix with no step and no slope corner. A finished
  fade replaces everything under it. With more than 8 overlapping changes (only
  possible with blocks under 64 frames) the oldest fade freezes. "Freeze the
  mix and restart" was tried first and left a weight-slope corner (3.5x curvature
  on a SVF 24 BP -> SVF 12 NOTCH -> SVF 24 NOTCH sequence; nesting gives 1.4x).
  This also fixed the old TYPE double-change step.
- **Lengths.** `kEngineFade = 192` samples when the engine changes (MODEL,
  VOICE, or SVF SLOPE), and 192 for TYPE and for a SLOPE that is a tap of one
  running engine (ladder, CLIP, DIODE). It was 512 until the SCREAM work (see
  Engine fade and CPU). Sweep of `modelSlopeSwitchSmooth` (bar 3x curvature; this is the sweep that
  compares 512 and 192): 512 gave 1.98 / 2.62 /
  2.60 / 2.71 at RES 6 / 12 / 14 / 18; 192 gave 2.51 / 2.60 / 2.41 / 2.57.
  Single switches are smoother at 512 (SVF 12 LP -> SVF 24 LP 1.90x against
  2.59x). TYPE fades of 512 on SVF 24 were worse (3.17x at RES 18), so TYPE
  stays at 192. (History: before the one-k rule a ladder TYPE change also ramped the
  per-type k over one host block; that ramp is gone, see Closed below.)
- **Old paths keep running.** During a fade every engine with weight ticks and
  only taps with weight are summed. The steady path is the single-engine code.
  SVF 12 is bit-identical to the pre-ladder filter outside TYPE fades (pins
  `bitIdentity`, `driveZeroPinned` unchanged); inside a TYPE fade it can differ at
  the ulp level, because the mix formula changed.
- **Priming.** A fully cleared incoming path fails at self-oscillation (it rings
  up from the -120 dBFS dither: a 10 ms dropout of -89 to -114 dB lasting about
  0.1 s); a fully seeded one adds transients to input-driven switches. The
  chosen rule: the incoming path is cleared below RES 10 and seeded from the
  loudest-weighted outgoing filter's (lp, bp) state, scaled from 0 at RES 10 to
  1 at RES 16.5. State mapping at FREQ: ladder y4 = lp, y3 = lp + bp, y2 = 2 bp,
  y1 = 2 bp - 2 lp; back lp = y4, bp = y3 - y4; SVF s2 = lp, s1 = bp. The SVF
  24's first stage is not seeded. Over the 12 ordered pairs of SVF 12 / 24 and
  ladder 12 / 24 at RES 20 the worst 10 ms dip was -1.23 dB and the peak stayed
  +0.00 dB over the larger steady peak (the 512-fade record; at 192 the 96
  ordered pairs of `screamModelSwitchWhileOscillating` have a worst dip of -2.02
  dB and peak +0.75 dB since the ladder seed cap, 2026-10-28; 440 Hz only).
- **Engine fade and CPU.** `kEngineFade` was 512 through the ladder stage, kept
  on a controller ruling although "ladders switching" was the tightest case
  (24.7-24.8 % against the 25 % gate). **It changed to 192 in the SCREAM work**,
  the pre-approved fallback, because the first DIODE spike missed with 512:
  "screams switching" 30.04 % max (p99 26.4 %: every fade block runs two engines
  for the whole block) and "ladders switching" 27.75 %. At 192 the ladders
  switching case reads 19.1-20.6 % max and screams switching 20.5-21.6 % (Scream
  CPU). The bench
  toggles MODEL on all 7 filters in the same block every 4 blocks, which the UI
  cannot produce (MODEL, SLOPE and VOICE are menus, not LFO targets). The
  curvature sweep above shows 192 is nearly as smooth as 512 for the ladder; the
  cost is the single-switch smoothness noted there. The ladder CPU table below
  is the 512 record and is kept for history.
- **Closed: ladder and DIODE TYPE + SLOPE step.** Until the character pass a
  simultaneous TYPE and SLOPE step ramped the per-type k over one host block and rang
  near Nyquist (ladder HP 24 <-> LP 12 3.99x its steady curvature; DIODE HP 12 <->
  LP 24 3.20x at RES 14). With one k per engine the ramp is gone. `ladderSlopeTypeStep`
  and `diodeSlopeTypeStep` are plain `<= 3x` assertions: ladder HP 24 -> LP 12 1.91x /
  2.41x at RES 6 / 14 (was 3.99x), HP 24 -> NOTCH 12 1.67x / 1.72x; DIODE HP 24 -> LP
  12 2.41x / 2.00x, HP 12 -> LP 24 1.89x / 2.06x, LP 24 -> HP 12 1.91x / 2.07x. DIODE
  needed the smootherstep BASS weights as well (above).
- **Cross-model switch bar.** `modelSlopeSwitchSmooth` uses a 5x curvature bar below RES
  10 (an incoming engine starts cleared) and 3x at RES 14. With unmatched models the
  crossfaded waveform runs nearly straight for about 30 samples, which collapses the
  metric's windowed median; RES 6 reads 4.04x, a hard switch reads 2487x, and the
  pre-character code read up to 4.00x at neighbouring points (it passed by phase luck).

### Steady blocks (filter follow-ups C2)

- **What is skipped.** A block is steady when no control ramps (FREQ, RES, the
  SVF / ladder / scream feedback, BASS, every drive constant, the ladder headroom),
  no fade runs after `startFade`, and the filter is on at full on-gain. A steady
  block computes the per-frame controls (`g`, damping, BP gains, `ladderStep`,
  CLIP / DIODE steps, shelf gains, the top-stage blend, the on-gain mix) on frame 0
  only and reuses them. The drive's zero steps are added on frame 0 only whenever
  the drive does not ramp. Every other block runs the old code unchanged. The
  per-frame breathing, the DIODE top detector and its gain computer still run every
  frame.
- **Scream k.** `sanitize` computes `screamFeedback` only for the target's scream
  voicing, and for both while a fade runs or starts. A voicing that is not
  computed is held unramped and flagged stale (`kClipStale` / `kDiodeStale`).
  Before anything reads it again, it is rebuilt as `screamFeedback(voice, res)`,
  the value the old ramp landed on (`screamFeedback` clamps RES itself). The flag
  is cleared only where k was written from a computed value. `gdsp_filter_prime`
  computes both.
- **Bit-identical.** `FilterSteadyIdentityTests` (six steady engines, a switching
  schedule over every control including the unprimed SVF -> SCREAM paths, and
  chunk invariance) was pinned on the code before C2. Those pins and every
  existing filter and export pin are unchanged.
- **CPU.** Release bench, thread-CPU means over three runs before / after C2:
  "all filters steady" 9.14 / 8.81 %, "all ladders steady" 15.18 / 14.48 %, "all
  screams steady" 14.02 / 13.04 %, "all filters" (FREQ LFOs) 9.57 / 9.52 %. No
  case is slower by more than 0.13 points. Direct `gdsp_filter_process` timing
  (one channel, 512-frame blocks, DRIVE 0.5), steady µs per block before / after:
  SVF 12 90.4 / 83.5, LADDER 24 190.9 / 181.5, DIODE 24 169.6 / 153.2. With FREQ
  ramping every block the time is within 1.5 percent (97.2 / 97.1, 200.9 / 203.0,
  181.0 / 183.6). Against the plan's gain bar (max of the after runs below the min
  of the before runs and at least 5 percent lower), only "all screams steady"
  (-7.0 %) is a gain; "all ladders steady" (-4.6 %) and "all filters steady"
  (-3.6 %) separate cleanly but stay under 5 %. Every set of three runs, before
  and after, had one or two single-callback max spikes over the 25 % gate in
  varying cases (up to 32.6 %) with mean and p99 unchanged, as recorded under
  Scream CPU.
- **Bench record (filter follow-ups).** Thread-CPU means over three release runs
  each: before (after C4's corrected cases), after C2, after C5 (ladder drift):

| Case | before (C4) | after C2 | after C5 |
|---|---|---|---|
| Waveguide all filters | 9.57 | 9.52 | 9.35 |
| Waveguide all ladders | 15.61 | 15.66 | 15.53 |
| Waveguide ladders switching | 13.52 | 13.64 | 13.50 |
| Waveguide all screams | 14.53 | 14.32 | 14.27 |
| Waveguide screams switching | 14.59 | 14.51 | 14.51 |
| Waveguide all screams top | 16.23 | 15.92 | 15.89 |
| Waveguide screams switching top | 16.22 | 16.03 | 16.08 |
| Waveguide all ladders top | 16.84 | 16.70 | 16.83 |
| Waveguide ladders switching top | 14.42 | 14.34 | 14.41 |
| Waveguide all filters steady | 9.14 | 8.81 | 8.83 |
| Waveguide all ladders steady | 15.18 | 14.48 | 14.60 |
| Waveguide all screams steady | 14.02 | 13.04 | 13.13 |

## Ladder tests

`LadderFilterTests` (see `docs/testing.md`). Bars and measured values after the
character pass (LP 24, FREQ 1000, DRIVE 0 unless stated):

| Test | Measured | Bar |
|---|---|---|
| `ladderSmallSignal` (analytic linear TPT ladder at 2x) | within 0.1 dB | 0.1 dB |
| `ladderResLaw` prominence RES 5 / 10 / 15 | targets +7 / +12 / +23 dB (no new measured figures recorded; the old law read +4.00 / +9.51 / +22.92) | within 1 dB of the targets |
| `ladderPassbandCompression` 0 dBFS 100 Hz, RES 10 / 2 | -2.18 / -2.49 dB, THD 11.36 / 11.76 %, H2 -32.5 / -32.9 dB (window -35...-27) | -0.7...-2.6 dB, 3-12 % (F2-widened from -2.0, 8 %) |
| `ladderCutoffMovesWithLevel` (upper -3 dB edge, RES 5) | 0.92 octave (1135 -> 599 Hz) | 0.3...0.95 (F2-widened from 0.8) |
| `ladderRingDampedByBody` prominence at 0 dBFS RES 10 | -8.71 dB | -8.8...0 (widened from -6, then -7.5 by F2) |
| `ladderRes15Peak` peak re input, small signal | +16.61 dB | <= +22 |
| Self-oscillation start / level / pitch | sings at RES 17 (-20.48 dBFS; RES 16.5 -108), RES 20 -12.46...-12.09 dBFS, settled-tail pitch +0.02 / +0.03 cents to 1760 Hz, +4.2 at 7040 (autocorrelation; +4.6 is its own bias) | 16...17.5, -16...-5, 5 / 15 cents |
| `ladderRes20HeldTone` 0 dBFS 100 Hz, RES 20, DRIVE 0 / 1 | +0.08 / -0.76 dB re input (as of the breathing; +0.83 / +0.03 before the warmth pass) | at most +1 dB |
| `bassFloor` / `bassHoldShelf` | -7.53 dB at RES 16.5 / 0.28 dB | -8 dB / 1 dB |
| `ladderKickBound` | 0.74...0.93 (RES 20, after the warmth pass: 0.739...0.740 at BASS 0 / 1, DRIVE 0 / 1; RES 16 and LP 12 from the earlier one-off sweep) | 2.0 |
| `ladderWeightVsSVF` 30-200 Hz re SVF 24, kick RES 2 / 8; bass RES 2 / 8 (shipped -2.89 / -3.35; -3.11 / -3.65) | -0.41 / -0.50; -0.99 / -1.494 dB (the bass at RES 8 is the thinnest bar: 0.006 dB) | -1.5...+2 dB |
| `ladderKickAttack` first 50 ms, RES 2 / 8 (shipped -14.12 / -11.56 dBFS) | -12.75 / -12.21 dBFS (warmth pass; was -12.61 / -12.07) | >= shipped + 1.0 / - 1.0 |
| `ladderBassHarmonics` C2 bass harmonic density, RES 2 / 8 (shipped -19.21 / -7.48) | -19.61 / -11.20 dB (warmth pass; was -18.63 / -10.55) | >= shipped - 1 / measured - 1 |
| `ladderDriveRange` THD 0 dBFS 100 Hz, RES 2 | 11.5 % (DRIVE 0) / 31.2 % (DRIVE 1), 2.71x | >= 2.5x |
| `ladderAliasDrive1` 12 kHz -12 dBFS, LP 19 kHz, RES 10, DRIVE 1 | -29.30 dB (was -29.20) | < -28.20 |
| `ladderSlopeTypeStep` RES 6 / 14 | 1.91x / 2.41x worst | 3x |
| `modelSlopeSwitchSmooth` | 4.04x at RES 6, under 3x at RES 14 | 5x / 3x |
| Low-cutoff sweep | unchanged bars | peak 2.0, tail mean 0.01 |
| `ladderRes17Sings` | RES 17 free ring -20.48 dBFS; k 4.21 / 4.64 / 5.0 at RES 17 / 18.5 / 20; RES 16.5 -107.95 | -24...-17; RES 16.5 < -60 |
| `ladderRing185VsSvf` kick loop, RES 18.5, ring before the next kick | -20.78 dBFS vs SVF 24 -18.09 (make-up 1.47) | -4...+1 dB (was within 2 dB and > -19.3) |
| `ladderRingH2` ring at RES 20, 440 Hz | H2 -46.62, H3 -51.30 dB | H2 -50...-38, H3 <= -45 |
| `ladderOutputDc` RES 20 ring, LP 24 / LP 12 | -2.5e-5 / -1.8e-5 | < 1e-3 |
| `ladderHpLowEnd` 40 Hz re 100 Hz, sub-heavy | -0.068 dB | -0.3...+0.05 |
| `ladderBreathing` duck / free ring / peak | 3.60 dB under the bypassed render (-17.56 vs -13.96), pre-kick -14.95 vs free -13.95, peak 0.80 (make-up 1.47; 4.42 dB, -14.2 vs -12.45, 0.85 at 1.75) | >= 3 dB under bypassed; within 2 dB of free |
| `ladderBreathing12` LP 12 / HP 12, RES 20, on minus bypassed | hit (20 / 40 / 60 ms) LP -1.26 / -1.78 / -1.81, HP -0.94 / -1.65 / -2.69; 300 ms -8.12 / -3.74 dB | hit <= 0; 300 ms <= -2 |
| `ladderBreathOffBelow15` | bit-equal to bypassed at RES 12 / 14.9 / 15 and a 12...15 triangle | equal |
| `ladderBreathFadeSmooth` RES triangle 14...20 | curvature 1.28 | 3 x |
| `ladderBreathHandover` SVF / DIODE -> LADDER at RES 20 | peak 0.8518 / 0.8522 vs steady 0.8514 | steady |
| `ladderRingSideband` +52 Hz re the ring | -25.7 dB | < -22 |
| `ladderBreathClean` 2-5 kHz band, RES 20 | -126.4 (bypassed -125.3, SVF 24 -126.3) | relative: bypassed + 0.5, SVF + 1 dB |
| `ladderPitchSag` early vs settled, 440 Hz, RES 20 | +3.74 cents (0.81 without the sag) | 2...4 |
| Handover into LADDER HP 24 at RES 20 (SVF / CLIP / DIODE) | +0.00 / +0.00 / -0.09 dB (+0.85 / +0.84 / -0.04 before the output HP was seeded, 2026-10-25; -0.13 for DIODE before the tap-phase rotation) | +1 |

Also widened by ladder fatness F2 ("user chose the hotter ladder"): `modelSwitchLevel`
1 -> 2 dB, `diodeSlopeVsLadder` rematched (ladder RES 4.9) with the shoulder floor -1.8,
`screamRoughness` DIODE THD ratio 2x -> 1.1x (1.17x).

Ladder warmth (2026-10-24) re-anchored three SCREAM cross-model bars, which compared the
ladder against symmetric references: `modelsAreDistinct` LADDER 12 vs CLIP 12 is 1.5 dB
(measured 1.90; all other pairs stay 2.0), `clipVsLadder12Asymmetry` compares the even/odd
balance (H2 - H3) at the peak (CLIP 12 exceeds LADDER 12's by 4.11 dB, bar 2.11) with
LADDER 12's H2 windows kept (peak -40...-25 dB, passband -30.42...-25 dB), and
`screamRoughness` compares odd-order THD (ladder 0.37 %, DIODE 0.43 %, CLIP 1.48 %).

Also prime, chunk invariance, zero allocation, hostile params (model, slope,
bass), NaN input and a ladder fingerprint pin (`ladderBitIdentity`), re-recorded twice
by the warmth pass: 3232674499150411838 -> 17481475387346411544 (asymmetric stages and
the 8 Hz high-pass) -> 9050741285180740274 (thermal sag and the cubic trim). The SVF
(`bitIdentity`, `driveZeroPinned`), CLIP (`clipPin`) and DIODE (`diodePin`) pins did not
move. The breathing leaves the pin unchanged (its schedule is at RES 12, below the gate).

SCREAM's tests are in the SCREAM model section above.

Debug API (test-only, in `GroovyDSP.h`): `gdsp_debug_ladder_feedback(res, type,
slope)` (type and slope are ignored since the one-k rule), `gdsp_debug_ladder_gain(type,
slope, k)`, `gdsp_debug_ladder_notch_c`.

## UI

The FILTER row is FREQ, RES, DRIVE, MODEL, SLOPE, TYPE, [BASS], [VOICE]: seven
slots on LADDER and eight on SCREAM (three knobs, three menus, BASS, VOICE) inside a
horizontal ScrollView. BASS shows while MODEL is LADDER or SCREAM and VOICE (CLIP /
DIODE, default CLIP) only while MODEL is SCREAM and the filter is on; both come last so
that toggling MODEL never moves the menus. VOICE tooltip: "SCREAM voicing: CLIP clips
the resonance like a Sallen-Key with diodes, DIODE is a diode ladder". SLOPE tooltip:
"12 / 24 dB; LADDER and DIODE are natively 24, CLIP 12".
The spec put the menus in a header row with TYPE; the existing section layout
(pills after the knobs) was kept instead, and each menu takes one knob slot
like TYPE's LabeledMenu. MODEL, SLOPE and VOICE are not LFO targets.

**SLOPE follows the model.** Picking a model in the MODEL menu, or a voice in the VOICE
menu, jumps SLOPE to the native slope: LADDER and DIODE 24 (`filterSlope` 1), CLIP 12
(0), SVF leaves it. The user can change SLOPE afterwards. The logic is
`TrackFXUIState.selectingModel(_:)` / `selectingVoice(_:)`, reached only through the
`filterModelBinding` / `filterVoiceBinding` menu bindings (`FXControls.swift`, used by
the track and master views); preset load, session restore, sound-preset paste, pattern
paste and undo never go through them, so an old LADDER saved at 12 dB reopens at 12
(`slopeJumpOnlyFromMenu`). No new persisted state. **Not yet checked by eye at the 1080 pt
minimum window** (manual check, TRACK and MASTER views; the SCREAM row of eight slots is
the widest).

## Ladder CPU

The 512-fade record from the ladder stage (kept for history; the current figures,
at `kEngineFade` 192, are in Scream CPU above). Release benchmark, `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`,
thread CPU against the 25 % gate (the "wall" figures are the callback time
against the 11.61 ms budget). Two runs, mean / p99 / max thread CPU:

| Case | Run 1 | Run 2 | Wall mean / max (runs 1, 2) |
|---|---|---|---|
| Waveguide (no filters) | 5.35 / 7.08 / 10.39 % | 5.31 / 6.92 / 9.83 % | 5.36 / 10.39, 5.31 / 9.84 % |
| Waveguide all filters (SVF 12, DRIVE 0.5, FREQ LFOs) | 10.00 / 12.67 / 16.18 % | 10.18 / 12.66 / 16.33 % | 10.00 / 16.18, 10.19 / 16.34 % |
| Waveguide all ladders (LADDER 24, DRIVE 0.5, FREQ LFOs) | 14.32 / 17.47 / 21.12 % | 14.68 / 17.88 / 20.99 % | 14.32 / 21.13, 14.69 / 21.00 % |
| Waveguide ladders switching (MODEL toggled on all 7 filters every 4 blocks) | 13.86 / 19.48 / 24.79 % | 14.13 / 19.90 / 24.70 % | 13.87 / 24.80, 14.13 / 24.70 % |

The ladder adds about 4.3-4.5 points of mean CPU over the SVF. All cases are
under the gate. The switching case has only about 0.2-0.3 points of headroom
(earlier runs measured 24.0-24.4 %, and a pre-optimisation build missed once
at 25.65 %). The max is noisy (the SVF case's max has ranged 14.8-21.9 % across
runs). The SCREAM work took the 192 fallback.

**Ladder warmth (2026-10-24), RES 20 cases.** The breathing runs only above RES 15, so the
RES 2 cases above did not see it (they read within noise of the pre-warmth baseline). Two
bench cases at RES 20 were added to `StreamingBenchmarkTests`: "Waveguide all ladders top"
(every track and the master on the ladder) and "Waveguide ladders switching top" (MODEL
toggled on all filters, the worst case). Pre-change (cdcc5e0, same cases): all ladders top
15.3-15.9 / 18.5-18.7 / 23.3-23.4 % (mean / p99 / max), switching top 14.1-14.3 / 19.0-19.2 /
23.1-23.5 %. The branch before the optimisation pass: switching top 16.3-16.8 / 22.9-23.8 /
27.4-27.7 %, all ladders top 19.4-20.4 / 21.1-23.7 / 24.7-28.9 %.

A profile of the filter bank alone put the +4.9 points at the breathing +3.2 (latency, not
arithmetic: k_eff needs both drive samples of the frame, and the frame's first ladder tick
waited on the whole drive chain), the asymmetric pivots +0.9, the thermal sag +0.9 and the
8 Hz high-pass +0.1. The perf pass (commit 7c5964c, output bit-identical, every pin
unchanged) runs the drive stage a chunk of 32 frames ahead of the filters in
`gdsp_filter_process` (the left and right buffers must not alias) and hoists the trim,
make-up and 1 / h of each frame into `LadderState::tickPre`.

After the pass (four runs, mean / p99 / max, % of budget):

| Case | Before the pass | After the pass |
|---|---|---|
| ladders switching top | 16.5 / 23.3 / 27.5 | 14.9-15.1 / 20.9-21.1 / 24.5-25.8 |
| all ladders top | 19.9 / 22.4 / 24.7-28.9 | 17.6-17.7 / 21.0-21.2 / 25.0-26.4 |

Mean and p99 are well under 25 %. The max is within 0-1.4 points of the bar and noisy: the
unchanged "screams switching top" ranged 26.0-48.8 % in the same runs. Both cases are
accepted under lever (d) (controller ruling 2026-10-25): the worst case is every track
switching MODEL at RES 20, which menus do not do, and the remaining cost is the in-loop
asymmetric pivots and thermal sag on the loop-carried chain, which no bit-identical change
shortens. **Watch on device:** glitches when every track switches MODEL at RES 20, and older
iPads have less headroom than this machine. Full tables: the design doc's Results.

## Envelope modulation

Trigger envelopes (modulation slice G, `docs/plans/2026-11-04-trigger-envelopes-design.md`) move the four filter targets (FREQ, RES, DRIVE, BASS) per sub-block, in C++:

- **Entry point.** Track channels always call `gdsp_filter_process_env` (`FilterBank.processEnv`) with the block's params (LFO applied), the four knob positions `norm[4]` (`ParamCurve.normalise(base) + LFO offset`, unclamped; `FXProcessor.filterNorms`) and the voice pool's handle. While no envelope routed to the track's filter is non-zero this block (`gdsp_env_routes_filter`), it runs the single-call body, exactly as `gdsp_filter_process`; the master channel calls `gdsp_filter_process`.
- **Sub-blocks.** Otherwise the block runs in sub-blocks `[a, b)` of at most 32 samples (`GDSP_ENV_SUBBLOCK`), also cut at every envelope trigger offset of the block. Each routed target is set to `knobValue(clamp(norm + envOffset(b - 1)), law)` in double and cast once; a target whose envelope offset is exactly 0 keeps its param bit for bit. The filter's own per-call ramp then glides between sub-block targets, so a knob lags the envelope by at most 32 samples and never steps. The block's own change (LFO, knob drag) is interpolated across the sub-blocks from the previous block's values (FREQ in log Hz, the others linearly; routed targets in knob space), so an LFO still ramps over the whole block.
- **Knob laws.** C++ constants pinned to `ModTarget.knob` by `EnvelopeModulationTests.filterKnobLawsMatchModTarget` (`gdsp_debug_env_filter_knob`): FREQ 20...20000 exponential, RES 0.5...20 linear, DRIVE 0...1, BASS 0...1.
- **RING OUT prime.** RING OUT primes every track filter to block 0's LFO targets (C1), except a channel an envelope with a TRIGGER moves (`OfflineRender.envelopeFilterTracks`): that channel is armed (`gdsp_filter_arm_prime`) and primes itself, with no ramp, to the targets of the first sub-block it processes, envelope included. LOOP keeps the snapshot's prime. Pinned by `EnvelopeExportTests.ringOutPrimeIncludesEnvelope` and `ringOutEqualsPlayback`.

## Parameters

| Parameter | Range | Notes |
|---|---|---|
| FREQ | 20...20000 Hz | Exponential knob and LFO curve (`ParamCurve.exponential`) |
| RES | 0.5...20 | SVF: 0.5...10 is Q with damping R = 1/(2Q), from 1 to 0.05; 10...20 maps R from 0.05 down to -0.01, which self-oscillates from the dither. The ladder and SCREAM map RES to their native feedback k instead (see RES -> k) |
| DRIVE | 0...1 | 0 is clean; 1 is 32x into the saturator (`2^(5 d)`). `ModTarget.filterDrive`, an LFO target in the `.filter` group |
| TYPE | LP, HP, BP, NOTCH | `filterType` 0, 1, 2, 3 |
| MODEL | SVF, LADDER, SCREAM | `filterModel` 0, 1, 2; menu, not an LFO target |
| VOICE | CLIP, DIODE | `filterVoice` 0, 1, default CLIP; SCREAM only (shown while MODEL is SCREAM); menu, not an LFO target |
| SLOPE | 12, 24 dB | `filterSlope` 0, 1; applies to all models; menu, not an LFO target; jumps to the model's native slope when MODEL or VOICE is picked (LADDER, DIODE 24; CLIP 12; SVF unchanged) |
| BASS | 0...1, default 1 | `filterBass`; ladder and SCREAM (shown while MODEL is LADDER or SCREAM); `ModTarget.filterBass`, an LFO target in the `.filter` group |

## Migration

- `filterType` codes 0...2 are unchanged; 3 (NOTCH) is new and the UI clamp
  allows it.
- `filterDrive` defaults to 0, so old files sound the same.
- `filterModel` / `filterSlope` / `filterBass` default to SVF / 12 / 1 when absent,
  so old files load and render as before (`oldPresetDefaults`). The C API gained
  `slope` and `bass` fields (ABI 6); hostile values fall back (unknown model ->
  SVF, unknown slope -> 12, NaN bass -> 1, bass clamped to 0...1).
- SCREAM added `voice` (ABI 7); an absent `filterVoice` loads as CLIP, an unknown
  voice falls back to CLIP, and the model clamp widened to 0...2 (a wild model 5
  in an old file now clamps to SCREAM, where it clamped to LADDER before; the
  `oldPresetDefaults` expectation changed 1 -> 2). Old sessions stay SVF and
  bit-identical (`bitIdentity`, `driveZeroPinned`, `ladderBitIdentity`).
- `GroovyPreset.filterCurve` marks files saved with the exponential FREQ knob
  (value 2). A file without it has its FREQ LFO binding amounts converted once on
  load (`ParamMigration.convertFilterFreqBindings`); a re-saved file carries the marker and
  is not converted again.
- `GroovyPreset.masterFX` holds the master's filter / crush / stutter
  (`PatternView.masterFXKey`). A file without it loads the master all off.

## Tests

`FilterBankTests` (C API: response, notch, self-oscillation, resonance bound,
drive level, alias floor, smoothness, zero allocation, hostile params, NaN
input falls back to dry, bit identity, chunk invariance; DRIVE cases:
`driveZeroPinned`, `driveLevel`, `driveSmallSignal`, `driveDC`,
`selfOscillationDriven`, `resonanceBoundDriven`, `aliasFloor` (-45 dB),
`driveSweepSmooth`, `adaaSwitchSmooth`, `adaaLargeInput`, `driveStepSilence`, `adaaPrecision`), `FilterParamsTests`
(curves, targets, migration), `FilterIntegrationTests` (the `FXProcessor` path,
export), `MasterFXStateTests` (master state, persistence, BYPASS held on load), `FXTests`, `ModTargetTests`,
`ModOffsetTableTests`, `LadderFilterTests` (ladder, SVF 24 and switching, see Ladder tests),
`ScreamFilterTests` (CLIP and DIODE, see SCREAM model; `FilterParamsTests` and
`MasterFXStateTests` carry the SCREAM state, round-trip and bypass). Sound quality is checked by ear (spec, manual checks).
CPU (DRIVE-round record; current figures are in the "Ladder CPU" table above, all filters 16.18 / 16.33 % max): `StreamingBenchmark` "Waveguide all filters" (release only), of the
512-frame budget: with the ADAA `F(u1)` cache, wall-clock mean 9.63 %, p99
11.05 %, thread CPU max 13.21 % (13.56 % in a second run; gate 25 % on thread
CPU max). Before the cache, after the DRIVE redesign: wall-clock mean 9.66 %,
p99 11.44 %, wall-clock max 38.51 % (one outlier block, not gated), thread CPU
max 21.01 %. Stage 1 had wall mean 7.78 %, max 11.43 %, thread CPU max 11.11 %.

## Planned

- Drift (per-stage and L/R mismatch) for the ladder and SCREAM stays in the
  backlog.
- Listening checks for the character pass (see the character spec Results).
