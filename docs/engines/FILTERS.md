# Filters -- As-Built Reference

> **As-built sync: 2026-11-07.** Checked against `Sources/GroovyDSP/Filter.h`,
> `Filter.cpp`, `Ladder.h`, `Ladder.cpp`, `Scream.h`, `Scream.cpp`,
> `Sources/GroovyBox/Sequencer/FilterBank.swift`, the FX controls and the filter
> tests. Design history (stage plans, the character pass, ladder fatness, ladder
> warmth, the handover work, the filter follow-ups) lives in `docs/plans/` and git;
> this file describes the current code. Open listening checks and known gaps are
> in the GitHub issues, milestone v0.10 (#2 to #8; copy in `ROADMAP.md`).

Every track and the master have one stereo filter with three models: **SVF** (a
nonlinear state-variable filter, the default), **LADDER** (a transistor ladder)
and **SCREAM** (two rough voicings, **CLIP** and **DIODE**). Each model offers LP,
HP, BP and NOTCH at 12 or 24 dB. A DRIVE stage sits in front of every model. The
whole filter runs in C++ at twice the sample rate.

Design docs, for motivation and the full measurement records:
`2026-10-17-track-filter-design.md` (SVF), `2026-10-18-filter-drive-design.md`,
`2026-10-18-ladder-filter-design.md`, `2026-10-19-scream-filter-design.md`,
`2026-10-19-filter-character-design.md`, `2026-10-21-ladder-fatness-diode-top-design.md`,
`2026-10-24-ladder-warmth-resonance-design.md`, `2026-10-30-filter-handover-design.md`,
`2026-10-31-diode-seed-limit-design.md`, `2026-11-03-fixes-stability-design.md`
(filter follow-ups C1-C5) and `2026-11-04-trigger-envelopes-design.md`.

The LADDER sound was tuned by ear and approved by the user on 2026-10-25. Most other
constants are measured starting points, not hardware fits.

---

## Architecture

- **Bank.** `GDSPFilterBank` holds `GDSP_FILTER_CHANNELS` = 7 stereo channels: the 6
  tracks, then the master (channel `GDSP_MAX_TRACKS`). Each C++ `GDSPTrackFX` chain
  owns one (the live chain, and one per export); `FilterBank`
  (`Sequencer/FilterBank.swift`) borrows it through `gdsp_fx_filter_bank`.
- **Signal order.** Per track: filter -> crush -> stutter -> delay -> reverb. The
  master filter, crush and stutter run on the summed bus before the master chain.
- **Per call.** `gdsp_filter_process` takes one block's targets (`GDSPFilterParams`).
  The filter ramps every continuous control from the previous block's value to the
  new one per sample, so a knob drag or an LFO never steps. `left` and `right` must
  be distinct buffers.
- **Oversampling.** Each side is upsampled by an elliptic polyphase IIR halfband pair
  (`Halfband2x` in `DSPCore.h`, 8 coefficients, transition 0.06: flat within 0.0001 dB
  to 20 kHz at 44.1 kHz). The drive stage, dither and every model run at 2x.
- **Per tick.** Upsample -> DRIVE stage -> dither -> model (or models, in a crossfade)
  -> downsample. The drive stage runs a chunk of 32 frames ahead of the filters
  (`kDriveChunk`). This saves CPU and changes no output bit.
- **Dither.** -120 dBFS noise (`kDither = 1e-6`), seeded per channel
  (`0x5EEDF117 + channel`), enters before the model, so a filter at or past its
  oscillation point starts ringing from silence. One RNG feeds L and R, so the sides
  differ by that noise and self-oscillation starts in a different phase per side.
- **On / off.** Switching the filter on or off crossfades over `kFade` = 192 samples
  (raised cosine). A filter that is off and fully faded leaves the audio untouched
  bit for bit, and starts from cleared state when switched on.
- **Double state.** Every model keeps its integrator state in double, for low cutoffs.
- **Portable math.** Every transcendental in the filter (`Filter.cpp`, `Filter.h`,
  `Ladder.*`, `Scream.*`) is portable (`PortableMath.h`, the double forms in
  `PortableMathD.h`, `PortableTanh.h`; portable libm follow-up Tasks 9-10), so a build
  off macOS renders the same bits, except two final exemptions on libm, listed by exact
  text with their cost in `PortableMathTests.exemptions`: the FREQ-ramp prewarp
  `std::tan(piOverOs * std::exp(double(c.logHz)))` in `Filter.cpp` (per frame while FREQ
  ramps; the portable pair, even batched, cost up to +2.9 % on the ramping bench cases,
  "Steady blocks" below) and the ladder's input pivot `ladderTanhXdX` (`Ladder.h`,
  `std::tanh(x) / x`; the portable form cost +1.7 to +5.0 % on the ladder cases).
  Constant-argument calls are bit-pattern literals of the Darwin value (DRIVE trims,
  DIODE phases, CLIP trim, ladder headroom log; `PortableLiteralTests`).

---

## Drive stage

The same stage feeds every model (`DriveStage` with `applyDrivePlain` / `applyDriveAdaa` in
`Filter.cpp`; the ADAA path runs in `adaaChunk`):

    y = H * (tanh(g x / H + b) - tanh(b)) * trim

- `H = kInputHeadroom = 4`; gain `g = 2^(5 d)` (DRIVE 0 to 1 is 1x to 32x, +30 dB);
  bias `b = kDriveBias * d` with `kDriveBias = 0.5` (tanh units), which adds even
  harmonics.
- `trim` references the larger half-wave peak of a full-scale sample, so a 0 dBFS
  sample keeps its level at every DRIVE.
- A 25 Hz one-pole DC blocker (`kDcHz`) removes the asymmetry's DC. It is blended in
  over DRIVE 0 to 0.1.
- **ADAA.** The biased tanh is anti-aliased with first-order antiderivative
  anti-aliasing (`F = ln cosh`, evaluated in double, overflow-free; midpoint `tanh`
  fallback when `|u - u1| < 1e-4`). Each 32-frame drive chunk computes `F` for all its
  samples first, in one vectorised loop over the branch-free portable exp and log1p
  (`adaaChunk`; the same bits as the branched ones), and `F(u1 + bias)` is the previous
  sample's `F` unless the bias moved. ADAA blends in with
  the blocker weight over DRIVE 0 to 0.1, so switching on just above 0 does not step
  the treble. Once fully in, it adds a half-sample (2x-rate) delay and a treble droop
  of `cos(pi f / 2 fs)`: -0.56 dB at 10 kHz, -1.49 dB at 16 kHz.
- **DRIVE 0 is exact.** At DRIVE 0 at both block ends the stage is `4 tanh(x / 4)`
  with no bias, no blocker and no ADAA: about -0.17 dB and 0.5 % H3 on a full-scale
  sine. This was bit-identical to the stage 1 SVF until the drive's tanh became the
  portable one (portable libm follow-up Task 10); `driveZeroPinned` now pins that render.
- Gain, trim, bias and blocker weight are computed at both block ends and ramped per
  sample. `tanh(bias)` is recomputed from the ramped bias each sample, so silence in
  leaves no DC during a DRIVE ramp.

Measured on a 100 Hz sine at 0 dBFS through an open LP (`driveLevel`):

| DRIVE | Character | THD | H2/H1 | Peak (whole render) | RMS re DRIVE 0 |
|---|---|---|---|---|---|
| 0 | clean | 0.5 % | 0.002 % | -0.11 dB | 0 dB |
| 0.25 | warm, second-harmonic led | 4.3 % | 3.3 % | +0.07 dB | -0.64 dB |
| 0.5 | crunchy | 14.5 % | 9.7 % | -0.18 dB | -1.11 dB |
| 0.75 | driven | 29.0 % | 10.3 % | +0.25 dB | -0.92 dB |
| 1 | flattened, near-square peaks | 38.8 % | 6.3 % | +0.67 dB | -0.94 dB |

Level contract: a hit keeps its peak within +-1 dB at every DRIVE. A sustained tone
settles about 1.2 dB lower once the blocker removes the DC. Quiet material rises by
the stage's small-signal gain (a -30 dBFS sine: -0.10 / +1.45 / +6.25 / +12.2 dB at
DRIVE 0.25 / 0.5 / 0.75 / 1); there is no signal-dependent compensation. A DRIVE 1
sine has a mean under 1e-6. SVF alias floor (12 kHz at -12 dBFS, LP 19 kHz, RES 10,
DRIVE 1): -48.5 dB (bar -45).

Tunable by ear if needed: `kDriveBias` 0.3 to 0.7, the law top (the 5 in `2^(5 d)`)
4.5 to 6, the blocker 20 to 30 Hz.

---

## Models

### 1. SVF -- nonlinear state-variable filter

**12 dB.** A trapezoidal (TPT) state-variable filter (`SvfState` in `Filter.h`).
Its linear response equals the RBJ biquad evaluated at twice the sample rate.

- **Nonlinear damping.** `k = 2R + 2 kNlDamp (1 - tanh(v1 / H) / (v1 / H))` with
  `H = kLoopHeadroom = 2.5` and `kNlDamp = 1.85`, linearised with the previous
  sample's band output. Small signals see the linear SVF; loud resonance gets more
  damping, which compresses it, bounds self-oscillation and adds odd harmonics.
  The pivot `tanh(x) / x` is `portableTanhXdX` (`PortableMathD.h`, the portable double
  form, in Estrin's arrangement for latency on the recursive path).
- **RES -> R** (`svfDamping`). RES 0.5 to 10 is Q, with `R = 1 / (2Q)` (1 down to
  0.05). RES 10 to 20 runs R linearly from 0.05 to -0.01, so the top of the knob
  self-oscillates from the dither.
- **Top-of-RES trim** (`svf12Trim`, fix batch 0.9.2 (7)). Above a knee at RES 19, SVF 12's
  output (every type) is scaled by `1 - eps DRIVE t`, `t = (RES - 19) / (20 - 19)`,
  `eps = 0.0115`: 1 at RES 20 DRIVE 0, 0.9885 at RES 20 DRIVE 1. It is computed at both
  block ends from the ramped RES and DRIVE and ramped per sample like the drive
  constants. DRIVE 0 and RES up to 19 are exactly 1, so they render as without the trim
  (`driveZeroPinned`, `svfTrimConfinedToTop`); SVF 24 is not trimmed. Why: a full-scale
  kick at 440 Hz, RES 20, DRIVE 1 peaked 2.114 against the 2.1 bound; with the trim it
  peaks 2.0898 (`resonanceBoundGridDriven`). Raising R instead (more damping above the
  knee) was tried first: the smallest step that keeps the DRIVE 1 self-oscillation above
  -12 dBFS (+0.0005 at RES 20) only reaches 2.112, and the 2.09 target needed +0.0065,
  which drops the DRIVE 1 ring to -16 dBFS (`selfOscillationDriven` bar: within 1 dB of
  DRIVE 0).
- **BP** is normalised to a 0 dB peak (`bpGain = 2 max(R, kMinBpR)`, `kMinBpR` 0.025,
  Q 20), so a self-oscillating BP sits about 26 dB under LP.
- **Self-oscillation.** RES 20 rings at -11.67 dBFS at DRIVE 0, -11.72 at DRIVE 0.5 and
  -11.77 at DRIVE 1 (the top-of-RES trim; -11.67 at every DRIVE before it). It rises
  toward the top of the range (-8.6 dBFS at 15 kHz; checked by ear, accepted).

**24 dB.** Two TPT SVFs in series per side: `svfBw` at Q 0.707, then the resonant
stage. DRIVE runs once, in front. The resonance is on the second stage, so nothing
filters the self-oscillation: SVF 24 rings at SVF 12's level and pitch. The second
stage runs at `Q = sqrt(2) RES` up to RES 10 (`svf24Damping`), which makes the pair's
gain at FREQ equal RES as on SVF 12. Above RES 10 its R runs linearly to SVF 12's
-0.01. Cost: a +0.65 dB hump in the RES 0.707 passband. Each type keeps its own second
stage (`svf2[4][2]`), so a TYPE fade gives each chain its own input. Small-signal
error against two cascaded RBJ sections at 2x: 0.0114 dB at worst.

**Level dependence.** Resonance compresses with level by design, already at the
default RES on loud material. Gain at FREQ in dB (LP, 1 kHz sine at FREQ, DRIVE 0):

| RES | -20 dBFS | -12 dBFS | -6 dBFS | 0 dBFS | linear |
|---|---|---|---|---|---|
| 2 (default) | +5.93 | +5.48 | +4.43 | +2.50 | +6.02 |
| 4 | +11.38 | +9.59 | +7.25 | +4.33 | +12.04 |
| 10 | +16.04 | +12.21 | +8.88 | +5.39 | +20.00 |

This was checked by ear on 2026-11-03 and kept.

**Thin margins.** The damping constants pass a 527-point grid in only 43 places. The
kick bound peaks at 1.884 against 2.0, and the binding small-signal case (HP, Q 2,
-20 dBFS) reads 0.090 dB against 0.100. Any DSP change to the SVF needs a re-sweep
of `kLoopHeadroom` and `kNlDamp`. The DRIVE 1 bound holds at SVF 12 440 Hz only with
the top-of-RES trim (2.0898 against 2.1).

### 2. LADDER -- transistor ladder

Code: `Ladder.h`, `Ladder.cpp`, and the model logic in `Filter.h` / `Filter.cpp`.
Natively 24 dB.

#### Structure

- Four TPT one-pole low-pass stages with global negative feedback `k`, solved with a
  fixed-pivot linearisation plus one corrector pass (pass 1 with the previous
  sample's gains, then the gains are re-evaluated and pass 2 solves again).
- **Saturation.** Each stage integrates `g (H tanh(v / H) - so(y) y)` with the output
  term `so(y) y = (1 - a) y + a H tanh(y / H)`, `a = kOutSat = 0.2`. The stage 1 input
  is the feedback sum, so its tanh also bounds self-oscillation. The output-side part
  moves the poles with level: the upper -3 dB edge of a RES 5 response falls 0.92
  octave at 0 dBFS, and the ladder gets creamier under drive. A pure output-side form
  (`a = 1`) was measured to cancel in the passband, hence the blend.
- **Asymmetric stage outputs.** The four stage-output saturators carry a fixed bias
  in units of H on y1 to y4, `kBias = {+0.12, -0.10, +0.10, -0.12}`, alternating so
  the rectified DC partly cancels in pairs. The bias is normalised so the
  small-signal response is untouched. It gives even harmonics: a 0 dBFS passband tone
  reads H2 -31.45 / -31.04 dB at RES 2 / 10 (THD 11.83 / 11.44 %, still H3-led), the
  RES 20 ring H2 -44.4 dB, H3 -51.3 dB. The research's stronger set
  `{+0.15, -0.125, +0.10, -0.15}` failed the bass-weight and handover bars.
- **Pivots.** The output pivots use `ladderPivot`, a [7/6] Pade of tanh(x)/x, for CPU;
  the loop saturator u keeps a full tanh, libm's (`ladderTanhXdX`: a portable libm
  exemption, as the portable form costs CPU on the ladder's recursive solve).
- **Headroom tied to DRIVE.** `H(d) = 1.2 (0.8 / 1.2)^d` (`kHeadroom0` 1.2,
  `kHeadroom1` 0.8, ramped per sample). THD of a 0 dBFS 100 Hz tone (RES 2) is 11.5 %
  at DRIVE 0 and 31.2 % at DRIVE 1 (`ladderDriveRange`, bar 2.5x). Cost: the ladder
  aliases at -29.2 dB at DRIVE 1 (12 kHz at -12 dBFS, LP 19 kHz, RES 10;
  `ladderAliasDrive1`).
- **Output gain.** Every tap is multiplied by `kOutGain` = 1.2 (+1.6 dB) outside the
  loop, so the ladder's low band meets the SVF 24's. A MODEL switch SVF <-> LADDER
  therefore steps up to 2 dB (`modelSwitchLevel`).
- **8 Hz output high-pass.** The asymmetry rectifies, so one 8 Hz one-pole high-pass
  per side (`FilterChannel::ladHp`) runs on the ladder's output sum at 2x. In a fade it
  runs on the normalised ladder sum. Output DC on the RES 20 ring: -2.5e-5 (LP 24).
  40 Hz re 100 Hz: -0.076 dB (`ladderHpLowEnd`).
- **Drift.** A small fixed component mismatch per channel (see "Ladder drift" below).

#### RES -> k

`ladderFeedback(res)`: one k for every type and slope, so a TYPE or SLOPE change
never moves k. Up to RES 15, k is the closed-form inverse of a target small-signal
prominence `P = (1 + k) / (4 - k)` (so `k = (4P - 1) / (1 + P)`), with the target in
dB linear in RES between the table points. k runs linearly from RES 15 to 4 at RES
16.5, then `k = 4 + t^0.8`, `t = (RES - 16.5) / 3.5`, to 5 at RES 20.

| RES | 0.5 | 5 | 10 | 15 | 16.5 | 17 | 18.5 | 20 |
|---|---|---|---|---|---|---|---|---|
| target prominence (dB) | -3 | +7 | +12 | +23 | | | | |
| k | 1.07 | 2.46 | 3.00 | 3.67 | 4.0 | 4.21 | 4.64 | 5.0 |

The `t^0.8` top is steep just past 16.5, so the ladder wakes up in the first notches:
RES 17 already rings (free ring -20.88 dBFS, `ladderRes17Sings`, bar -24 to -17) while
RES 16.5 stays silent. Because RES 0.5 is k = 1.07, BASS 0 at RES 0.5 sits about
-4.1 dB under flat. At BASS 1 the RES 15 peak reads +16.6 dB re input
(`ladderRes15Peak`, bar +22).

#### Self-oscillation

- **Start and level.** Rings from RES 17.0 (bar 16 to 17.5). RES 20 rings at
  **-13.95 dBFS** on LP 24 (LP 12 -13.65; window -16 to -5), the same at BASS 0 and 1
  and at every DRIVE.
- **Oscillation make-up** (`ladderMakeup`): 1 up to k = 4, then linear in k to
  `kMakeupRef / H` at k = 5, `kMakeupRef` = 1.47 (the user's "quieter ring overall",
  2026-10-25). `LadderState::tickPre` divides its input by it and multiplies its
  outputs by it, so a passband tone passes at its level and only the ring, which has
  no input, is lifted. Above the oscillation point the ladder therefore runs at an
  effective headroom of 1.47 at every DRIVE. It scales outputs, not feedback, so it
  cannot make the loop self-sustain. A held 0 dBFS tone at RES 20 stays within +1 dB
  of its input (`ladderRes20HeldTone`).
- **12 dB and BP trims.** LP 12 and HP 12 carry `ladderOscTrim` = `1 / (k - 3)` above
  k = 4 (exactly 1 below); BP carries `(4 - k)` (24) or `(4 - k) / 2` (12) with a floor
  of 0.05. These type gains read the frame's steady k, not the breathing k_eff.
- **Pitch trim** (`ladderPitchTrim`). The output term lowers the poles in proportion
  to the ring's amplitude, which depends on k only. A g ratio
  `1 + e (A + e (B + C e))`, `e = k - 4`, with A / B / C = 21.1769 / -16.0489 /
  6.2087 cents (exactly 1 for k <= 4) holds the settled tail within 0.1 cents from RES
  17 to 20 at every DRIVE and FREQ (worst residual -0.095 cents at RES 17: re-fit it
  if k, the sag or the biases change). Settled RES 20 pitch: +0.02 / +0.02 / +0.03
  cents at 110 / 440 / 1760 Hz. At 7040 Hz the tests' autocorrelation `PitchMeasure`
  reads +4.2, its own bias (it reads a pure 7040 Hz sine +4.6 cents sharp); zero
  crossings read -0.43 cents at 7040 Hz and -1.9 at 12 kHz.
- A 0 dBFS sine at FREQ / 4 quenches the RES 20 ring by 79 dB.

#### Breathing resonance (RES above 15)

Above RES 15 the feedback follows the programme: a hit ducks the ring and it swells
back over the beat.

- **Detector, per side** (`FilterChannel::breath[2]`): a linear peak follower on
  `max(|even|, |odd|)` of the drive-stage output, attack 5 ms, release 300 ms
  (`kBreathReleaseS`), then a 15 ms smoother `envS`. It is the ladder's own state, not
  the DIODE top stage's, because both run in a DIODE <-> LADDER fade.
- **Depth.** `t = clamp((RES - 15) / 5, 0, 1)`,
  `k_eff = k (1 - kBreathDepth t min(envS, 1))`, `kBreathDepth` 0.15. Computed once per
  frame per side. The BASS floor, shelf and NOTCH numerator, the pitch trim and the
  make-up follow k_eff; the type gains do not (on k_eff the 12 dB trims swelled each
  hit by about 1.5 dB).
- **Gating.** It runs only while the ladder has weight and RES is above 15 at a block
  end; otherwise its state is cleared and the render is bit-equal to the bypassed one
  (`ladderBreathOffBelow15`). A fade into an oscillating ladder starts with a cold
  detector. On the master channel the whole mix drives it.
- **Measured**, 130 BPM kick loop, LP 24, FREQ 150, BASS 1, DRIVE 0, RES 20: the ring
  300 ms after a kick reads -17.56 dBFS against -13.96 bypassed (duck 3.60 dB,
  `ladderBreathing`, bar 3 dB); the ring before the next kick is within 2 dB of the
  free ring. The make-up following k_eff also dips the output about 1 dB inside the
  hit. 2-5 kHz energy stays within +3.5 dB of the bypassed render and +3 dB of SVF 24
  (`ladderBreathClean`; the measurement floor is about -126 dB).

#### Thermal pitch sag

`LadderState::therm` is a one-pole of `|u| / H` (tau 0.3 s at 2x), and the tick
lowers g by `kThermCents * min(therm, 1)` with `kThermCents` = 0.004 (6.9 cents at
therm 1). It only lowers g, so it cannot make the loop self-sustain. The settled part
is folded into the pitch trim; what is heard is the dynamic part: a ring blooming
after a quench starts sharp and sags over about a second (+3.74 cents early against
settled at 440 Hz, RES 20; `ladderPitchSag`, bar 2 to 4). A handover seeds `therm` at 0.

#### Ladder drift

Every ladder runs a small, fixed component mismatch, always on (filter follow-ups C5).
SCREAM and the SVF have no drift.

- **Law.** Per channel, side s and stage i, the stage's integrator gain is multiplied
  by `m[s][i] = (1 + d_i)(1 + e_s)` (`LadderState::tickPre`, `gm`). `d_i` is uniform in
  +-1 % (`kDriftStage`), drawn per side and stage, with its mean over the four stages
  removed (and all four scaled back if one then exceeds 1 %), so there is stage spread
  without a per-track pitch offset. `e_left = +e`, `e_right = -e`, e uniform in
  +-0.25 % (`kDriftSide`): an L / R mismatch of up to 0.5 %, mono pitch centred.
- **Seeds.** `Rng(0xD21F7000 + channel)`, drawn once in `gdsp_filter_create` into
  `GDSPFilterBank::drift`. Each track and the master has its own table. Reset, prime
  and a fresh export bank draw the same table, so export matches playback. There is
  no walk over time.
- **L / R.** On LADDER 24 LP, FREQ 1000, RES 12 with noise, rms(L - R) / rms(L) ranges
  from 1.9e-3 (track 0) to 2.4e-2 (track 1) against 1.9e-6 with drift bypassed
  (`driftLeftRightDiffer`). A self-oscillating ladder heard in mono beats at the L / R
  pitch difference: at 440 Hz, 0.14 Hz (kick), 1.60 (snare), 1.11 (hihat), 1.56
  (openhat), 1.63 (clap), 0.54 (bass) and 0.25 Hz (master); at most about 2.2 Hz at
  the full 0.5 %.
- **RES 20.** On track 0's channel, the ring of every TYPE and SLOPE stays within 1 dB
  of the nominal bank on each side, except NOTCH (1.0 to 1.9 dB, bar 2.5;
  `driftRes20Stable`): NOTCH passes only the ring's residual at its zero.
- **NOTCH depth.** The ladder NOTCH's zero at FREQ relies on four matched stages, so
  drift leaves a residual. Over all 7 channels and both sides the null reads -28.1 to
  -35.8 dB (12 dB) and -26.2 to -34.4 dB (24 dB) at RES 10, against -58 nominal, and
  -38.8 to -64.9 dB at RES 0.707 (`ladderNotchDepthDrift`, bar -25 dB). The nominal
  law keeps its -30 dB bar on a drift-bypassed bank (`ladderNotchDepth`).
- **Seeded NOTCH handover.** The ladder seed cap is fitted to the nominal free ring,
  so a screaming CLIP into LADDER NOTCH at 110 Hz overshoots with drift on: worst CLIP
  12 at RES 17.6 +2.11 dB, CLIP 24 at RES 18.5 +1.48 dB. `ladderNotchSeedCapDrift`
  bars them at +2.4 / +1.75 dB (accepted by ruling) and fails if the worst falls back
  under +1.
- **Test hooks.** `gdsp_debug_filter_bypass_drift` runs the nominal circuit (all
  multipliers 1, bit-identical to the pre-drift ladder); `gdsp_debug_filter_drift`
  reads one multiplier. Tests that measure the nominal law use `T.nominalBank()`.
- Cost: four multiplies per tick, within bench noise.

#### BASS: low shelf with a floor

BASS is a low shelf on the loop input, not a full-band boost:

    x (1 + w b0 k) + w (1 - b0) BASS k LP1(x)

`w` is the type's BASS weight (LP 1, the other types 0, crossfaded in fades), `LP1` a
TPT one-pole at **FREQ / 2** (`BassShelf`, per side, coefficient ramped with FREQ),
`b0 = kBassFloor = 0.27`. NOTCH carries BASS in its numerator instead,
`B = 1 + k (b0 + (1 - b0) BASS)`.

- BASS 1 holds FREQ / 10 within 0.28 dB of RES 0.5 up to RES 16 (`bassHoldShelf`).
- BASS 0 at 100 Hz (LP 24, FREQ 1000): -4.02 / -4.98 / -6.25 / -6.79 / -7.32 / -7.53 dB
  at RES 0.5 / 2 / 5 / 10 / 15 / 16.5, then -7.79 / -8.80 dB at RES 18 / 20
  (`bassFloor`, `ladderBass0Levels`).
- The input path keeps tuning, k and the oscillation level independent of BASS, which
  a feedback high-pass would not.
- Kick through the ladder at RES 16 / 20, BASS 0 / 1, DRIVE 0 / 1: peaks 0.74 to 0.93
  (`ladderKickBound`, bar 2.0).

#### Types by pole mix

`ladderSelect` mixes the pole outputs p1 to p4 and the loop input u, then applies the
type gain and `kOutGain`:

| Type | Mix | Gain |
|---|---|---|
| LP 24 | p4 | 1 |
| LP 12 | p2 | `ladderOscTrim` |
| HP 24 | u - 4 p1 + 6 p2 - 4 p3 + p4 | 1.0808 (+0.675 dB) |
| HP 12 | u - 2 p1 + p2 | 1.0320 (+0.27 dB) x `ladderOscTrim` |
| BP 24 | p2 - 2 p3 + p4 | (4 - k), floor 0.05 |
| BP 12 | p1 - p2 | (4 - k) / 2, floor 0.05 |
| NOTCH | numerator form, below | 1 |

- BP holds a 0 dB peak at every RES, like the SVF's.
- **NOTCH** is `(1 + s^2)(s^2 + c s + B)` over the ladder's denominator, with
  `c12 = 2.89` and `c24 = 2.65` (matched to the SVF at FREQ / 10 and 4 x FREQ), so
  NOTCH 12 and 24 are nearly the same shape. The standard form had no free DC term for
  BASS. Nominal depth at FREQ: about -80 dB at RES 0.707, -58 dB at RES 10 (bar -30).
- **NOTCH upper skirt.** At BASS 1 the second zero pair at `sqrt(1 + BASS k)` gives a
  second dip between 1.5 and 3 x FREQ: worst -5.17 dB (24 dB, RES 5), -4.41 at RES 10
  (`notchUpperSkirt`, floor -6 dB). The SVF's minimum there is -0.05 to -0.23 dB.

### 3. SCREAM -- CLIP and DIODE

Code: `Scream.h`, `Scream.cpp`, and the engine logic in `Filter.h` / `Filter.cpp`. The
VOICE menu picks one of two engines. Both run at 2x after the shared drive stage and
dither, with double state, and both evaluate their unit-cutoff prototype with TPT.

#### CLIP (Sallen-Key, 12 dB native)

- **Topology.** A Korg35-style Sallen-Key: LP1 feeds a second stage `y` with feedback
  `+ HP(clip(k y)) - beta k y`. `D = s^2 + c1 s + w0^2`, `c1 = 2 - (1 - beta) k`,
  `w0^2 = 1 + beta k`, `kBeta` = 0.25. The integrators run at `g / w0` (`clipG`) so the
  resonance stays at FREQ. It self-oscillates from `k0 = 2 / (1 - beta)` = 2.667.
- **Feedback clipper.** An asymmetric diode clipper, knees +1.25 / -1.9. It changes
  only the damping term, so it cannot move `w0`: the scream stays in tune. It is
  bounded with slope <= 1 (the CLAUDE.md loop-gain rule). The asymmetry makes the even
  harmonics.
- **Forward saturator** (`ClipState::forward`): asymmetric rational curve, knees +1.5 /
  -2.5, on the drive output before BASS. Outside the loop, slope 1 at 0 and at most 1.
- **Knees open with FREQ** (`kClipKneeG` 2.5: `m = 1 + 2.5 g^2` at the tick's g), an
  anti-alias measure: CLIP alias floor at DRIVE 0 / 0.5 / 1 (12 kHz tone, FREQ 19 kHz)
  -64.8 / -61.9 / -46.1 dB (`clipAliasFloor`, bar -45). ADAA is not possible inside the
  implicit loop solve.
- **Beta and BASS.** The unclipped `beta k y` path thins the bass at BASS 0
  (`1 / (1 + beta k)`); BASS restores it with a full-band boost `x (1 + BASS beta k)` on
  LP (weight 0 on the other types).
- **Solver.** Closed form in `y` with the clipper's gain held (fixed pivot), plus one
  corrector pass. The denominator is floored at 0.05; the RES law never reaches it
  (top k 3.47).
- **Mixes.** LP `y`; HP `u - c1 v + (c1 - w0^2) y`; BP `max(c1, 0.028 w0) (v - y)`;
  NOTCH `u - c1 (v - y)`.
- **CLIP 24.** Each type's Sallen-Key output feeds a clean linear TPT SVF at FREQ, Q
  0.707 (`CleanStage`, one per type and side, `FilterChannel::clipPost`). One clipping
  Sallen-Key serves both slopes, so a SLOPE change inside CLIP never restarts the loop.
  The Sallen-Key runs at `Q' = sqrt(2) RES` up to RES 10.
- **Output attenuation above the oscillation point** (`clipOutAtt`,
  `1 / (1 + kClipKneeG g^2 t)`): the opening knees would otherwise lift the scream up to
  +9 dB at high FREQ. RES 20 scream level: CLIP 12 -6.6 / -6.7 / -7.2 / -8.7 dBFS at
  440 / 7000 / 12000 / 19000 Hz; CLIP 24 -9.6 / -9.7 / -10.0 dBFS to 12 kHz
  (`clipScreamLevelFlatOverFreq`). A kick at RES 20 loses about 0.7 / 2.2 / 5.5 dB at
  FREQ 7 / 12 / 19 kHz against RES 16.5.
- **Character.** Passband THD 5.39 % (H2 -32.5, H3 -26.8 dB) at 0 dBFS, RES 10, 100 Hz;
  RES 20 scream H2 / H3 -24.8 / -26.9 dB.

#### DIODE (coupled diode ladder, 24 dB native)

- **Topology.** `y_i' = f(y_{i-1} - y_i) - f(y_i - y_{i+1})`, `y_0 = u`: unbuffered stages
  that load each other, looser and squelchier than the transistor ladder.
  `L = s^4 + 7 s^3 + 15 s^2 + 10 s + 1`, `D = L + k`. It oscillates at
  `w_r = sqrt(10 / 7)` from `K0 = 901 / 49` = 18.39.
- **Nonlinearity.** An input saturator (symmetric rational, headroom 1.5, outside the
  loop); the loop saturator `u = H_loop tanh(xin - k y4)`, `H_loop` 3.5, which bounds
  the scream without moving the poles; and four stage diodes with the rational soft
  clipper `x (27 + x^2) / (27 + 9 x^2)` at stage headroom 12. Stage saturation detunes,
  which a g-dependent pitch trim takes out.
- **Solver.** Fixed pivot, tridiagonal elimination with the loop closed in `u`, one
  corrector pass on the loop saturator's gain only, one division per elimination,
  float pivot gains (`tanhXdXfast`, a [9/10] Pade), double state.
- **Mixes** (basis `u, y1..y4`). LP 24 `y4`. HP 24 `1.15 (s^4 + 3 s^3)` (4 x FREQ at
  -0.62 dB re the SVF 24, an 18 dB / oct stopband). BP
  `max(K0 - k, 0.0028 K0) / w_r^2 s^2`. NOTCH `(s^2 + w_r^2)(s^2 + 5.4 s + B)`,
  `B = (1 + bassK) / w_r^2`.
- **DIODE 12** mixes other numerators of the same ladder: LP 12 `(y2 + y4) / 2`
  (`y2` alone broke the kick bar), HP 12 `u - 2 y1 - 4 y2 + 14 y3 - 9 y4`
  `= s^2 (s^2 + 5 s + 1)`, BP 12 `y1 - 2 y2 + y3` normalised like BP 24, NOTCH 12 the
  NOTCH 24 form with `c = 5.57`.
- **BASS** is the ladder's low shelf on the input after the input saturator, with LP1
  at **FREQ / 4** and `b0` 0.38. BASS 1 holds FREQ / 10 within 0.09 dB.
- **Character.** Passband THD 2.80 % (H3 -31.1 dB); RES 20 scream -9.30 dBFS, pitch
  within 1.04 cents to 7040 Hz. DIODE alias at DRIVE 1 below the top stage (12 kHz,
  FREQ 19 kHz, RES 10): -36.6 dB (`diodeAliasFloor`, ceiling -35).

#### DIODE top-of-RES stage

A pumping compressor and clipper on the DIODE output at the top of RES (`DiodeTop` in
`Scream.h`, applied in `Filter.cpp`). SCREAM DIODE only.

- **Placement.** On the sum of the DIODE taps at 2x, after `screamSelect` and before
  the halfband. In a MODEL or VOICE fade it acts on the DIODE taps' normalised mix and
  fades out with the engine.
- **Sidechain.** A peak follower on the drive-stage output (before the DIODE input
  saturator and BASS), one step per output frame, so the incoming drum ducks the
  scream.
- **Compressor.** Threshold -12 dBFS, ratio 10:1, soft knee 6 dB, attack 1 ms, release
  `kReleaseS` 180 ms, make-up `kMakeupDb` +3 dB, then a 0.5 ms one-pole on the gain
  reduction (`kCornerS`), which removes the bend at hit onsets.
- **Clipper.** Asymmetric rational soft clip, knees 0.6 / 0.9, blended as
  `v + t (clip(v) - v - dc)`; a 25 Hz DC blocker acts on the clipper's difference term
  only.
- **Blend.** `t = clamp((RES - 17) / 3, 0, 1)`, per frame. Below RES 17 at both block
  ends the stage is skipped and its state reset: output bit-equal to the bypassed
  render. The detector runs on any engine while the blend is above 0, so a handover
  into DIODE finds a warm envelope.
- **Measured** (130 BPM kick-and-hat loop, DIODE LP 24, FREQ 150): gain reduction at the
  kick 1.72 / 5.15 / 10.30 dB at RES 17.5 / 18.5 / 20; RES 20 scream H2 / H3 -28.3 /
  -24.6 dB.

#### RES law, trims and BASS levels

- **One native law per voicing** (`screamFeedback(voice, res)`), independent of TYPE
  and SLOPE. Up to RES 15, k is the closed-form inverse of a target prominence (CLIP
  `P = Q(k)`, DIODE `P = (1 + k) / (K0 - k)`), dB linear in RES between the table
  points; then linear to the oscillation point at RES 16.5, then quadratic to the top
  (`kClipTop` 1.3, `kDiodeTop` 3.0 times the oscillation k) at RES 20. DIODE's bottom is
  k = 5.46, not 0: at k = 0 its coupled poles spread too far for FREQ to mean the
  corner.

  | RES | 0.5 | 2 | 5 | 10 | 15 | 16.5 | 20 |
  |---|---|---|---|---|---|---|---|
  | CLIP target (dB) | -6.0 | | +3.0 | +7.6 | +18 | | |
  | CLIP k | 0 | 0.636 | 1.554 | 1.987 | 2.453 | 2.667 | 3.467 |
  | DIODE target (dB) | -6.0 | | +2.7 | +6.9 | +20 | | |
  | DIODE k | 5.463 | 6.975 | 10.19 | 12.35 | 16.63 | 18.39 | 55.16 |

- **Pitch trims** ramp from 1 at the oscillation point: CLIP +24 cents at RES 20;
  DIODE a quadratic in g (`diodeTrimAtTop`, g clamped at `kDiodeTrimGMax` 0.4555, 12 kHz).
- **Level trims** at RES 20 (HP / NOTCH carry the clipped loop node): CLIP HP 0.56,
  NOTCH 0.4; DIODE HP 0.13, NOTCH 0.041; DIODE 12 LP 0.55, HP 0.1, NOTCH 0.041.
- **Make-up is a knee scale**, not an output gain: the loop is homogeneous, so scaling
  the knees (`clipKneeScale` 1 -> 1.6, `diodeKneeScale` 1 -> 2.0 over RES 16.5 to 20)
  restores the scream's level while the passband and a kick keep theirs.
- **Self-oscillation** starts at RES 17.0 on every voicing and slope. RES 20 level per
  type (440 Hz, LP / HP / BP / NOTCH, dBFS): CLIP 12 -6.60 / -5.45 / -32.2 / -16.3,
  CLIP 24 -9.63 / -8.42 / -32.3 / -32.9, DIODE 24 -9.30 / -9.38 / -35.6 / -19.8,
  DIODE 12 -9.56 / -9.62 / -35.4 / -19.7.
- **BASS 0 at 100 Hz** (LP 24, FREQ 1000): DIODE -6.30 / -7.28 / -7.61 dB at RES 0.5 /
  10 / 16.5 and -8.67 dB at RES 20; CLIP -0.07 / -3.41 / -4.33 dB at RES 0.5 / 10 /
  16.5. CLIP -> DIODE at BASS 0 steps about 3.9 dB at RES 10.
- **DIODE HP / NOTCH at high RES.** At RES 20 their passband is 28-50 dB down (HP at
  4 x FREQ -38.7, NOTCH at FREQ / 10 -28.3 dB), so a MODEL switch to them at RES 17-20
  is a level jump. Accepted by ruling.
- **Kick peaks** at RES 16 | RES 20 (BASS x DRIVE worst; bars 2.0 | 2.5): CLIP 12
  1.07 | 1.39, CLIP 24 0.95 | 1.18, DIODE 24 0.74 | 0.90, DIODE 12 0.80 | 0.77. The
  filter has no ceiling of its own; a hot SCREAM track can exceed full scale before the
  master bus, whose limiter is the ceiling.

---

## Switching (MODEL, SLOPE, TYPE, VOICE)

- **Taps.** Each (model, slope, type) output is a tap: 0-3 SVF 12, 4-7 SVF 24, 8-15
  ladder (12 then 24 dB), 16-23 CLIP (12 then 24), 24-31 DIODE (12 then 24). There are
  five engines, each with its own state: SVF 12, SVF 24, ladder, CLIP, DIODE. Types,
  and the slopes of the ladder, CLIP and DIODE, are outputs of one running engine.
- **Nested fades.** Every change pushes a fade `{tap, left, len}` onto a stack of up to
  8 (`kMaxFades`). The weights start from `wBase` and each fade blends toward its tap
  with a raised-cosine position. The mix that was playing keeps evolving under a new
  fade, so a change during a fade retargets with no step and no slope corner. With
  more than 8 overlapping changes (only possible with blocks under 64 frames) the
  oldest fade freezes into `wBase`.
- **Lengths.** `kFade` = 192 samples for TYPE and for a SLOPE inside one running
  engine; `kEngineFade` = 192 for a change of engine (MODEL, VOICE, SVF SLOPE). 512
  measured slightly smoother for single engine switches but missed the CPU gate when
  every filter switched engine in one block.
- **Old paths keep running.** During a fade every engine with weight ticks and only
  taps with weight are summed; the steady path is the single-engine code. SVF 12 is
  bit-identical to the original filter outside TYPE fades (`bitIdentity`).
- **BASS in fades.** The BASS boost weights follow a smootherstep (C2) shape
  (`fadeShapeC2`). In SCREAM fades each tap's output is rescaled from the mix's boost to
  its own (`screamBassComp`). The ladder keeps one shared boost (rescaling it per tap
  would move `ladderBitIdentity`; open in issue #7).

### Seeding the incoming engine

A running engine is never touched: an engine that already has weight keeps running,
so a SLOPE or TYPE change inside LADDER, CLIP or DIODE, or a change back to an engine
still fading out, never restarts a loop. A non-running incoming engine is cleared
below RES 10 and seeded from the loudest-weighted tap, scaled by
`clamp((RES - 10) / 6.5)` (full from RES 16.5). Without a seed a resonant filter rings
up from the dither (a 0.1 s dropout); a full seed adds transients to input-driven
switches.

- **The pair.** Every engine reads and writes its resonance as a pair (lp, bp) at FREQ,
  bp a quarter period ahead (`readSeed` / `seed` per engine; ladder
  `y4 = lp, y3 = lp + bp, y2 = 2 bp, y1 = 2 bp - 2 lp`; SVF `s2 = lp, s1 = bp`; the SVF
  24's first stage is not seeded; CLIP 24's pair is the clean section's output, rotated
  by 90 degrees and scaled by 1 / sqrt 2 into the Sallen-Key).
- **Tap-phase rotation.** Each tap's output has its own phase against the pair, so
  `seedTap` rotates the pair by `phi_from - phi_to` (`handoverTapPhase`; e.g. SVF HP
  180, LADDER 12 LP +90, DIODE 24 HP -68.3, NOTCH 0 everywhere). A nested retarget
  rotates by the loudest-weighted tap's phase.
- **Free-ring caps.** A seed into the ladder is capped at its measured free ring
  (`ladderFreeRing`, a fit through 0.0854 / 0.1135 / 0.1385 / 0.1639 H at RES 17 /
  17.6 / 18.5 / 20); every SCREAM source rings louder than the ladder, and the excess
  overshot through NOTCH (CLIP 24 -> LADDER NOTCH 24 at RES 20 was +3.95 dB, now
  +0.00). Seeds into CLIP and DIODE are capped at their free ring (`clipFreeRing`,
  `diodeFreeRing`: 0 / 0.076 / 0.170 / 0.328 / 0.662 and 0 / 0.076 / 0.172 / 0.320 /
  0.582 at RES 16.5 / 17 / 17.6 / 18.5 / 20, linear between).
- **DIODE seed limit.** Into DIODE the limit is the largest of the free ring, a taper
  `taper(RES) * min(1, 150 / hz)` and a floor of 0.01 (y4 units). `taper` is 0.1 at and
  below RES 16.5 and `max(0, 0.1 - 0.032 (RES - 16.5))` above. The 0.1 ceiling stops a
  kick body in the source's state from clipping the DIODE stages; the `150 / hz` factor
  stops fast ring-ups from overshooting at high FREQ. Below RES 16.5 the seed into
  DIODE is not rotated (the source holds a kick body there, not a ring).
- **Ladder output high-pass.** A handover into a ringing ladder starts the 8 Hz
  high-pass on the seeded ring's estimated DC (`ladderRingDc`) instead of 0.
- **Other state.** The BASS shelf is copied exactly between LADDER and DIODE and
  estimated from SVF or CLIP; DIODE's top-stage smoother is seeded from its static gain
  reduction; `seedClipClean` starts an incoming CLIP 24 clean section at the steady
  state the running Sallen-Key drives.
- **Results.** Over 96 ordered pairs (every model and slope, LP / HP / BP / NOTCH, 440
  Hz, RES 20; `screamModelSwitchWhileOscillating`) the worst peak is +0.75 dB (NOTCH 12
  SVF -> LADDER, bar +1) and the worst dip -1.16 dB (HP 24 LADDER -> SVF, bar -3).
  Switch curvature stays under 3x the steady curvature at RES 14 for every MODEL,
  VOICE, SLOPE and TYPE switch (under 5x below RES 10, where the incoming engine starts
  cleared). The handover cases still open are listed in issue #5.

---

## Steady blocks

A block is steady when no control ramps (FREQ, R, R24, ladder k, BASS, the CLIP and
DIODE k, RES, every drive constant, the ladder headroom), no fade runs after
`startFade`, and the filter is on at full on-gain (filter follow-ups C2).

- A steady block computes the per-frame controls (`g`, damping, BP gains, the ladder
  and SCREAM steps, shelf gains, the top-stage blend, the on-gain mix) on frame 0 only
  and reuses them; the drive adds its zero steps on frame 0 only. While FREQ does not
  ramp, `g` is computed once per block (`gSteady`, the portable exp and tan). While it
  ramps, `g` is computed per frame with libm's exp and tan (a portable libm exemption:
  the portable pair cost CPU on every FREQ ramp), so a ramp's `g` and the steady `g`
  at the same FREQ can differ in the last bit.
- The per-frame breathing detector and the DIODE top stage's detector and gain
  computer still run every frame.
- **Scream k.** A voicing's k is computed only when its engine plays or a fade runs or
  starts in the block; otherwise it is held unramped and flagged stale (`kClipStale` /
  `kDiodeStale`) and rebuilt as `screamFeedback(voice, res)` before anything reads it.
  `gdsp_filter_prime` computes both.
- Every steady and switching render is bit-identical to the code before the skip
  (`FilterSteadyIdentityTests`). The skip saved 3.6-7 % of mean CPU on the steady bench cases.
- `gdsp_debug_filter_steady_blocks` counts steady calls (debug builds).

---

## Envelope modulation

Trigger envelopes (modulation slice G) move the four filter targets (FREQ, RES, DRIVE,
BASS) inside the block, in C++.

- **Entry point.** Track lanes of the C++ track-FX chain (`gdsp_fx_process_lane`)
  always call `gdsp_filter_process_env` with the block's params (LFO applied), the
  four knob positions `norm[4]` (`ParamCurve.normalise(base) + LFO offset`,
  unclamped; both from `gdsp_fx_filter_targets`, the port of
  `FXProcessor.filterParams` / `filterNorms`) and the voice pool's handle. While no envelope routed to
  the track's filter is non-zero this block (`gdsp_env_routes_filter`), it runs one
  call, exactly as `gdsp_filter_process`. The master lane calls
  `gdsp_filter_process`.
- **Sub-blocks.** Otherwise the block runs in sub-blocks of at most 32 samples
  (`GDSP_ENV_SUBBLOCK`), also cut at every envelope trigger in the block. Each routed
  target with a non-zero envelope offset becomes
  `knobValue(norm + envOffset(end - 1), law)`, in double and cast once. The filter's
  own per-call ramp then glides between sub-block targets, so a knob lags the envelope
  by at most 32 samples and never steps.
- **Blended LFO ramp.** The block's own change (LFO or knob drag) still ramps over the
  whole block: the bank keeps the previous call's targets and knob positions, and each
  sub-block except the last interpolates from them (FREQ in log Hz, the others
  linearly; a routed target in knob space, under its envelope offset). The last
  sub-block lands exactly on the block's targets. A target with no envelope offset and
  no change keeps its param bit for bit. Pinned by
  `EnvelopeModulationTests.lfoRampUnchangedByEnvelope`.
- **Knob laws.** C++ constants (`kFilterLaws` in `Envelope.h`) pinned to
  `ModTarget.knob` by `filterKnobLawsMatchModTarget`: FREQ 20 to 20000 exponential, RES
  0.5 to 20, DRIVE 0 to 1, BASS 0 to 1, all linear.

---

## Export and priming

Each export builds its own bank and runs it block by block through the live pipeline
(`OfflineRender`, bank built by `makeExportSnapshot`). Drift tables come from the
channel seeds, so they match playback.

- `gdsp_filter_prime` (setup only) snaps a channel's state to the params with no fade
  and no ramp, so an export starts fully filtered. The snapshot primes every channel
  with the unmodulated knobs.
- **RING OUT** re-primes every track filter to block 0's LFO targets (LFOs computed on
  export copies), so a FREQ LFO starts on its block-0 cutoff with no ramp
  (`ringOutPrimesBlockZeroModulation`). A track whose filter an envelope with a TRIGGER
  moves (`OfflineRender.envelopeFilterTracks`) is armed instead
  (`gdsp_filter_arm_prime`): it primes itself to the targets of the first sub-block it
  processes, envelope included (`EnvelopeExportTests.ringOutPrimeIncludesEnvelope`,
  `ringOutEqualsPlayback`).
- **LOOP** keeps the snapshot's prime (its warm-up makes block 0 moot), and the master
  channel always keeps it (it has no LFO path).

---

## Parameters

Per track and for the master (`FXState` / `TrackFXUIState`; the C API is
`GDSPFilterParams`).

| Parameter | Range | Default | Notes |
|---|---|---|---|
| FILTER | on / off | off | 192-sample crossfade |
| FREQ | 20 to 20000 Hz | 1000 | Exponential knob and LFO curve. C++ clamps to 20 Hz to 0.45 x the sample rate (19845 Hz at 44.1 kHz). LFO and envelope target |
| RES | 0.5 to 20 | 2 | SVF: Q up to 10, self-oscillating 10 to 20. LADDER and SCREAM map it to their own k. LFO and envelope target |
| DRIVE | 0 to 1 | 0 | 1x to 32x into the saturator. LFO and envelope target |
| MODEL | SVF, LADDER, SCREAM | SVF | `filterModel` 0, 1, 2; menu |
| SLOPE | 12, 24 dB | 12 | `filterSlope` 0, 1; every model; menu. Jumps to the native slope when MODEL or VOICE is picked |
| TYPE | LP, HP, BP, NOTCH | LP | `filterType` 0 to 3; menu |
| BASS | 0 to 1 | 1 | LADDER and SCREAM only. 1 holds the passband under resonance, 0 is the plain circuit. LFO and envelope target |
| VOICE | CLIP, DIODE | CLIP | `filterVoice` 0, 1; SCREAM only; menu |

Menus are not LFO or envelope targets. The C API clamps hostile values: NaN or
out-of-range numbers clamp, an unknown model falls back to SVF, an unknown slope to
12, an unknown voice to CLIP, NaN BASS to 1. Decoded presets clamp each field to the
ranges above.

---

## UI

The FILTER row (`FilterSection` in `Views/FX/TrackFXSections.swift`, track and MASTER
views) is FREQ, RES, DRIVE, MODEL, SLOPE, TYPE, then BASS while MODEL is LADDER or
SCREAM, then VOICE while MODEL is SCREAM. BASS and VOICE come last so toggling MODEL
never moves the menus. The menus show only while the filter is on; during LFO assign
mode the knobs show dimmed even when it is off.

**SLOPE follows the model.** Picking a model in the MODEL menu, or a voice in the VOICE
menu, sets SLOPE to the native slope: LADDER and DIODE 24, CLIP 12; SVF leaves it
(`TrackFXUIState.selectingModel` / `selectingVoice`, reached only through
`filterModelBinding` / `filterVoiceBinding`). Preset load, session restore, paste and
undo never go through them, so an old LADDER saved at 12 dB reopens at 12
(`slopeJumpOnlyFromMenu`).

---

## Persistence

- `filterType` 0 to 3; `filterDrive`, `filterModel`, `filterSlope`, `filterBass` and
  `filterVoice` decode with defaults (0, SVF, 12, 1, CLIP) when absent, so old files
  load and render as before (`oldPresetDefaults`).
- `GroovyPreset.filterCurve` (value 2) marks files saved with the exponential FREQ
  knob. A file without it has its FREQ LFO binding amounts converted once on load
  (`ParamMigration.convertFilterFreqBindings`).
- `GroovyPreset.masterFX` holds the master's filter, crush and stutter
  (`PatternView.masterFXKey`); a file without it loads the master all off.

---

## Tests

- `FilterBankTests`: the C API (response, notch, self-oscillation, resonance bounds on
  a 5-engine x 8-FREQ grid, the DRIVE contract, alias floors, ADAA, smoothness, prime,
  zero allocation, hostile params, NaN input, chunk invariance, `bitIdentity` and
  `driveZeroPinned`).
- `LadderFilterTests`: the ladder, SVF 24 and switching; `ladderBitIdentity` pin.
- `LadderDriftTests`: L / R and per-track drift, seeds, bypass, RES 20 stability.
- `ScreamFilterTests`: CLIP and DIODE, the top stage, handovers and seeding
  (`handoverBars`, the free-ring and DIODE seed tests); `screamBitIdentity(voice:)`.
- `FilterSteadyIdentityTests`: the steady-block skip is bit-identical.
- `FilterParamsTests`, `MasterFXStateTests`: curves, targets, migration, state and
  round-trips. `FilterIntegrationTests`: a C++ track lane (`TrackFXChain`) and export.
- `EnvelopeModulationTests`, `EnvelopeExportTests`, `OfflineRenderTests`: envelope
  sub-blocks, knob laws and export priming.
- `FilterHandoverSweepTests`: diagnostic sweeps, run only with `GROOVY_HANDOVER_SWEEP=1`
  and related variables.
- CPU: `StreamingBenchmark` (release only) has "all filters", "all ladders", "all
  screams", their "steady" and "top" (RES 20) variants and the "switching" cases. With
  every track and the master filtered, LADDER costs about 6 and SCREAM about 5 points of
  mean callback CPU over the SVF (9.4 %). The worst case, every filter switching MODEL at
  RES 20 in one block, has a max near 25 % of the budget and a p99 around 23.5 % (the
  gate is p99 < 25 %); the UI menus cannot produce it.

Sound quality is checked by ear; the open listening checks are in issues #2 and #3.

---

## Known issues

- **High-RES tuning.** DIODE at RES 20 reads -12.7 / -42.9 cents at 10 / 12 kHz (zero
  crossings); above about 14 kHz its scream sits near 14.7 kHz whatever FREQ is. CLIP
  reads -10 to -25 cents from 7 to 16 kHz. No test row covers these.
- **DIODE folds near Nyquist.** At RES 20 the DIODE loop's saturators fold at -15 to
  -23 dB re the scream for FREQ 12-19 kHz; the top stage adds no fold of its own
  (`diodeTopScreamAlias`).
- **Ladder at DRIVE 1** aliases at -29.2 dB (above the DIODE's -35 dB ceiling).
- **NOTCH with drift** is shallower (as little as -26 dB at RES 10), and drifted seeded
  NOTCH handovers overshoot up to +2.11 dB (see Ladder drift).
- **Handovers.** A few switches into and out of DIODE and LADDER NOTCH near the
  oscillation point still dip or overshoot past their bars; issue #5 lists each case.
