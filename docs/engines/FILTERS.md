# Filters

Reference for the track and master filter. Spec:
`docs/plans/2026-10-17-track-filter-design.md`; plan:
`docs/plans/2026-10-17-track-filter-plan.md`. Stage 1 (the SVF) is implemented, and
the DRIVE redesign (`docs/plans/2026-10-18-filter-drive-design.md`) is implemented.

## Overview

The filter runs in C++ (`Sources/GroovyDSP/Filter.h`, `Filter.cpp`) as a
`GDSPFilterBank`: 7 stereo channels, one per track plus one for the master.
The live render callback and the offline exporter each own a bank (Swift
owner: `Sequencer/FilterBank.swift`). Signal order per track is
filter -> crush -> stutter -> delay -> reverb; the master filter, crush and
stutter run on the summed bus before the master chain.

Export calls the same bank on one long buffer. `FilterBank.prime` /
`gdsp_filter_prime` (setup only) snaps a channel's state to the params without
processing audio, so exports (and live playback after `resetFXState`) start
fully filtered. Enabling a filter during playback fades in over 192 samples.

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
  of `kFade = 192` samples (64-sample linear fades clicked).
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

## Parameters

| Parameter | Range | Notes |
|---|---|---|
| FREQ | 20...20000 Hz | Exponential knob and LFO curve (`ParamCurve.exponential`) |
| RES | 0.5...20 | 0.5...10 is Q with damping R = 1/(2Q), from 1 to 0.05; 10...20 maps R from 0.05 down to -0.01, which self-oscillates from the dither |
| DRIVE | 0...1 | 0 is clean; 1 is 32x into the saturator (`2^(5 d)`). `ModTarget.filterDrive`, an LFO target in the `.filter` group |
| TYPE | LP, HP, BP, NOTCH | `filterType` 0, 1, 2, 3 |

## Migration

- `filterType` codes 0...2 are unchanged; 3 (NOTCH) is new and the UI clamp
  allows it.
- `filterDrive` defaults to 0, so old files sound the same.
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
`ModOffsetTableTests`. Sound quality is checked by ear (spec, manual checks).
CPU: `StreamingBenchmark` "Waveguide all filters" (release only), of the
512-frame budget: with the ADAA `F(u1)` cache, wall-clock mean 9.63 %, p99
11.05 %, thread CPU max 13.21 % (13.56 % in a second run; gate 25 % on thread
CPU max). Before the cache, after the DRIVE redesign: wall-clock mean 9.66 %,
p99 11.44 %, wall-clock max 38.51 % (one outlier block, not gated), thread CPU
max 21.01 %. Stage 1 had wall mean 7.78 %, max 11.43 %, thread CPU max 11.11 %.

## Planned

- **Stage 2:** transistor ladder (12 / 24 dB, BASS), MODEL and SLOPE menus.
- **Stage 3:** MS-20 with a Diode option (Synthi AKS target).
