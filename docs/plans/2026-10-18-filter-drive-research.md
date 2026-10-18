# Filter DRIVE -- why it is weak, and what to build instead

**Date:** 2026-10-18
**Branch:** `feat/track-filter` (stage 1 SVF shipped; this is a follow-up)
**Status:** research, for review. No code changed.
**Spec / prior research:** `docs/plans/2026-10-17-track-filter-design.md`,
`docs/plans/2026-10-17-filter-research.md`, `docs/engines/FILTERS.md`.

## Summary

The DRIVE knob is weak for one main reason: its level trim is anchored at
-12 dBFS while every calibrated hit reaches the filter at 0 dBFS or above. The
saturation is there (6.7 % THD at DRIVE 0.5, 30 % at 1 on a full-scale sine),
but the trim turns it into a level drop of 7-13 dB on hits, so the knob reads as
"quieter and a bit duller", a compressor, not an overdrive. Secondary reasons:
the knob law is too polite in its lower half, and the symmetric tanh gives odd
harmonics only.

Recommendation (section 4): keep the drive in front of the SVF, re-anchor the
trim to full scale so a 0 dBFS sample keeps its level at every DRIVE, raise the
law from 16x to 32x, add a small drive-proportional asymmetry (even harmonics)
with a 25 Hz DC blocker behind it, and optionally first-order ADAA on the tanh.
DRIVE 0 stays bit-identical; the SVF loop, RES behaviour, self-oscillation level
and the two thin tuning margins are untouched. Measured cost: +12 % of the
filter's CPU (+40 % with ADAA), about +0.3 % (+1 %) of the 512-frame budget for
all 7 channels.

Driving the loop itself (trim after the filter, or a drive-scaled loop headroom)
was measured and rejected: it flattens the resonance, drops the self-oscillation
level by 12 dB and makes a resonant kick quieter as DRIVE goes up.

## Method

All numbers come from the real C++ code. A throwaway harness
(`scratchpad/drive_harness.cpp`, build and raw outputs `out_*.txt` next to it)
links every `Sources/GroovyDSP/*.cpp` object, plus `Filter.cpp` under renamed
symbols as the reference, and a copy of the filter with a configurable drive
stage. The copy in its "shipped" configuration is bit-identical to `Filter.cpp`
(FNV hashes equal at DRIVE 0, 0.5 and 1), and every candidate below is
bit-identical to shipped at DRIVE 0 (hashes checked on a sine, on RES 20
self-oscillation and on the kick), except the ADAA variant, see 3.2.

Material: the default kit rendered through `gdsp_calibrate` + `gdsp_render_hit`
with the engines' Swift `defaultParams` at velocity 1, track gain 1, i.e. what
`FXProcessor` hands the filter (filter is first in the per-track chain,
`SequencerCallback.swift` pass 3): kick (PitchSweepDrum), snare (DualOscNoise),
hat (MetallicPartials), bass (KarplusStrong at C2) and the Waveguide benchmark
sound. Sines at 100 Hz (THD, bin-exact, 65536-point Hann), 12 kHz and 5 kHz
(aliasing). RMS on drums is the first 50 ms (the hit), peak is the whole hit.
Compiler flags as `Package.swift` (`-O2 -ffp-contract=off -fno-exceptions
-fno-rtti`, Apple clang 21).

## 1. Diagnosis

### 1.1 What reaches the filter (hypothesis 2: confirmed)

| source (velocity 1) | peak dBFS | RMS first 50 ms | crest |
|---|---|---|---|
| kick | 0.00 | -3.0 | 3.0 dB |
| snare | +3.38 | -5.8 | 9.1 dB |
| hat | +0.22 | -13.3 | 13.5 dB |
| bass (KS, C2) | +0.25 | -3.5 | 3.7 dB |
| Waveguide (benchmark) | -6.02 | -18.7 | 12.7 dB |

Calibration normalises each hit's pre-saturation peak to 1.0 (`gdsp_calibrate`
returns `1/peak`), velocity and track gain default to 1, and the engines' own
saturators keep peaks near 0 dBFS (the snare's post-saturation peak is above
full scale). At velocity 0.5 the kick still peaks at -1.3 dBFS: the engine drive
compresses velocity, so the filter sees near-full-scale hits almost always.

The shipped trim `trim = 0.25 / (H tanh(g 0.25 / H))` holds a -12 dBFS sample
at its level. A full-scale sample is then clipped at `4 tanh(g/4) * trim`:
-0.6 / -2.2 / -5.7 / -9.7 dB at DRIVE 0.25 / 0.5 / 0.75 / 1. On the kit:

| shipped, open LP (19 kHz, RES 0.5), change vs dry in dB | DRIVE 0.25 | 0.5 | 0.75 | 1 |
|---|---|---|---|---|
| kick peak / RMS | -0.3 / -0.4 | -1.8 / -1.5 | -5.3 / -4.1 | -9.0 / -7.3 |
| snare peak / RMS | -1.4 / -0.5 | -4.1 / -1.5 | -8.8 / -3.6 | -13.0 / -5.9 |
| hat peak / RMS (vs DRIVE 0) | -0.3 / -0.2 | -1.4 / -0.7 | -3.8 / -1.9 | -6.7 / -3.1 |
| bass peak / RMS | -0.7 / -0.4 | -2.3 / -1.5 | -5.9 / -3.9 | -9.9 / -6.9 |
| kick, LP 120 Hz RES 4, RMS vs DRIVE 0 | -0.2 | -1.0 | -2.9 | -5.6 |
| snare, BP 1.5 kHz RES 6, peak / RMS vs DRIVE 0 | -0.6 / -0.3 | -2.1 / -1.1 | -4.8 / -2.9 | -6.8 / -3.9 |

This is the complaint: turning DRIVE up makes every hit quieter, by more than the
added harmonics make it louder. Confirmed.

### 1.2 Headroom (hypothesis 1: partly)

The stage is `H tanh(g x / H)` with H = 4; only the ratio `a = g/H` matters for
the shape (0.25 at DRIVE 0 to 4 at DRIVE 1), H by itself is not the problem.
Measured THD of the shipped stage alone (100 Hz sine, open LP):

| input | DRIVE 0 | 0.25 | 0.5 | 0.75 | 1 |
|---|---|---|---|---|---|
| -12 dBFS | 0.0 % | 0.1 % | 0.5 % | 2.0 % | 6.8 % |
| 0 dBFS | 0.5 % | 2.0 % | 6.7 % | 17.3 % | 30.1 % |

On a full-scale hit the lower half of the knob is polite (2-7 %), and the hit's
body and tail (which sit 6-20 dB below the peak) are effectively clean until
DRIVE 0.75. So "nearly linear until the top quarter" is true for everything
below the peaks, and at the peaks the distortion that exists is masked by the
level drop of 1.1. The law needs to be hotter (section 4), not H smaller.

### 1.3 Symmetry (hypothesis 3: confirmed)

H2 is 0.0 % in every shipped measurement; tanh is odd. There is no even-order
content and no rectification, so no "thickening" of a kick's fundamental by its
octave, and the top of the knob is a plain square-ish wave (H3 27 %, H5, H7 ...).

### 1.4 Pre-filter placement (hypothesis 4: partly)

Harmonics that fall above the cutoff are removed, as in any pre-filter overdrive:
on the bass through LP 400 Hz RES 3, the 800-2400 Hz band share does not change
with DRIVE (-0.1 dB at DRIVE 1); on the kick through LP 120 Hz RES 4 it does
(+24 dB in the 240-720 Hz band at DRIVE 1), because H2 and H3 of a 50-100 Hz
body are in or near the passband. That is the expected and wanted behaviour
(the Analog Rytm has exactly this topology, section 2.1); the LP tames the fizz.

The resonance is not driven by DRIVE in the shipped design. The loop's own
nonlinearity (`kNlDamp`) only sees the trimmed input, and the trim keeps that at
the -12 dBFS reference or lower. The resonant peak gain at fc (LP 1 kHz, RES 4,
0 dBFS sine at fc) falls from +4.3 dB to +0.2 dB with DRIVE 1, but only because
the stage output level fell; self-oscillation level (-11.7 dBFS at RES 20) and
the full-scale kick bound (1.884 on the test's kick) are unchanged at every
DRIVE. Section 3.3 measures what happens when the loop is driven; it is not what
we want.

### 1.5 Two more findings

- The shipped `driveStage` evaluates `exp2` and `tanh` per oversampled sample
  (per channel side) for the trim. Computing the stage at the block ends and
  ramping the scalars costs nothing audible and is where the budget for the
  changes below comes from (section 3.5).
- `kDither` and the type / on-off fades are not involved; the SVF and the
  halfband are unchanged in every option below.

## 2. What makes filter drive sound good

### 2.1 Elektron

- **Analog Rytm MKII** (manual, AMP page, parameter OVR): "Overdrive sets the
  overdrive (gain increase boost of the amp), located before the multimode
  filter in the signal path" [El-ARM]. Each voice has "1 x analog overdrive
  circuit" and "1 x 2-pole analog multimode filter" [El-AR]. Forum users report
  the overdrive as bypassed at 0 and engaged from 1 [El-geek]. So the Rytm
  drive the user loves is: a gain boost into an analog clipper, *before* an
  analog filter whose OTA stages saturate on their own when hit hard, with no
  level compensation (VOL is a separate knob on the same page).
- **Analog Four** (manual, as quoted on Elektronauts): "Increasing positive
  values gives a clipping distortion after Filter 1. Increasing negative values
  also distorts the signal, but with a softer overdrive inside the filter"
  [El-A4q]. Review: "After the ladder filter, the signal passes through an
  overdrive circuit that has soft and hard clipping options"; at extreme values
  "volume is reduced quite a bit" [xlr8r]. The "inside the filter" variant is
  the OTA/ladder stage saturation; the clipping variant is a separate stage; the
  level is not compensated and can drop at the extremes (which is what our
  shipped stage does everywhere).
- **Digitakt II OS 1.10** made the overdrive routable: the user picks whether
  "overdrive distortion and ... base-width filter [are] placed before or after"
  the filter [SonicState]. Elektron's own default and the Rytm design is
  before.

Takeaways: a clipper before the filter is the Elektron drum sound; "drive the
filter" on an analog box means the hot signal also pushes the filter's own
stages, which in an SVF means the resonance compresses (section 2.4); loudness
goes up with drive on hardware and the user compensates with VOL.

### 2.2 Saturator shapes: OTA / transistor pair, diode, ladder

- The OTA input stage of an SVF (SEM, Ripples, the Rytm's 2-pole) and the Moog
  ladder's differential pairs are `tanh(x / 2 Vt)` nonlinearities; Huovilainen's
  ladder has one per stage plus one at the input [Hu04]; Oyama's SPICE
  comparison shows that saturating only at the signal boundary (JUCE) keeps the
  linear response but loses the large-signal cutoff shift and self-oscillation
  damping [Oy26]. tanh is the right shape for the "inside the filter" character
  and it is what we have.
- Diode clippers (MS-20 rev. 2 feedback diodes, op-amp clippers) have an
  exponential knee: harder, more high-order harmonics per dB of gain, more
  aliasing per dB of gain [St06, Za20 5.8]. That is stage 3 material (the
  MS-20 / Diode model), not the SVF's front end.
- For a front-end drive the shape matters less than the knee position relative
  to the material's peaks and the level policy: tanh at `a = 2` (full-scale
  sample 2 units into tanh) gives 20 % THD; `a = 8` gives 40 % and a near
  square. The knob law sets `a`.

### 2.3 Asymmetry and even harmonics

A symmetric saturator produces odd harmonics only. Even-order content comes
from asymmetry: the Korg35's forward-path diode pair (Stinchcombe measured
different resonance ringing on the two half-cycles) [St06], a slightly
mismatched diode pair (OB-Xd / sst-filters) [research 2.3], the tube stage's
operating point [PY09]. The usual digital form is a bias inside the saturator
with the static offset removed, `tanh(u + b) - tanh(b)`; this repo already uses
it in the KarplusStrong loop and `saturateAsym` in `DSPCore.h` uses a gain
mismatch instead. Both rectify the signal: an asymmetric curve turns envelope
into DC, which (i) the LP output passes to the master and (ii) a coupling
capacitor removes in hardware. Any asymmetry needs a DC blocker behind it
(section 3.2 measures how much and at what frequency).

What it buys: at low drive an asymmetric stage is H2-dominant (a quadratic term
near the bias point), so "warm" settings add the octave of a kick's body and a
bass note rather than a fifth-plus-octave (H3). At high drive H3 takes over
again. Measured in section 3.2: H2 3 % / 10 % / 10 % / 6 % at DRIVE 0.25 / 0.5
/ 0.75 / 1 on a full-scale sine, with 24 % total THD at -12 dBFS at DRIVE 1
against 7 % for the symmetric shipped stage.

### 2.4 Pre-loop vs in-loop drive

Saturation in the feedback path bounds the loop gain (Rossum 1992 [Ro92],
Zavalishin 6.3 [Za20]); with a saturator in the loop, a hot input compresses
the resonant peak and damps self-oscillation ("being damped with increased
input level" on the MS-20 [PEB19]). Lazzarini and Timoney's driven SVF: at half
drive "reduced filter peaking ... a somewhat steeper rolloff"; at full drive
"no resonance at the cutoff frequency and significant high frequency
attenuation" [LT21]. The shipped SVF already has this behaviour through
`kNlDamp` (the "Level dependence" table in `FILTERS.md`), tuned at DRIVE 0 with
thin margins.

Driving the loop harder with DRIVE (options C and D in section 3) therefore
does exactly what the literature says: the peak flattens and self-oscillation
gets quieter relative to the signal. For a drum machine whose main resonant use
is a high-RES LP on a kick, that is the wrong trade: it makes the kick's boom
quieter with DRIVE (measured -4 to -6 dB). The Rytm topology, clipper before a
filter whose loop keeps its own fixed saturation, is the one to keep.

### 2.5 Level behaviour

- Hardware: no compensation. Rytm OVR is literally a gain boost [El-ARM]; the
  A4's clipper drops level at the extremes [xlr8r]; VCV's VCF drive is
  `(1 + d)^5` into the input with no trim [research 3.4].
- Software with compensation: Vital post-multiplies by `1/sqrt(drive)`
  (diode) and `1/sqrt((drive - 1) 0.5 + 1)` (ladder): half the gain is given
  back, so small signals still rise by half the drive in dB and clipped peaks
  fall by the other half [research 2.3].
- This repo's invariant for engines, "normalise before saturation so drive
  changes character, not volume", is about the *calibrated hit*: the hit's
  level must not move with the knob. For a filter drive the only
  signal-independent trim that achieves this on 0 dBFS-calibrated hits is a
  full-scale reference: a 0 dBFS sample keeps its level at every DRIVE. Peaks
  are then held, the body thickens (RMS up to about +1 dB on the kit at
  DRIVE 1 with the asymmetric stage, +2.5 dB without), and material below full
  scale rises by the stage's small-signal gain, `a / tanh(a)` times the
  drive-0 trim: +1.5 dB at DRIVE 0.5, +12 dB at DRIVE 1 (32x law with bias;
  +18 dB without bias). That rise *is* the overdrive behaviour (tails and soft
  hits come up and distort), it is what the Rytm does, and the law's ceiling
  and the asymmetry bound it. An RMS-matched trim would have to be
  signal-dependent (rejected: it is a compressor).

### 2.6 Transients

A memoryless clipper has no dynamics; the dynamic behaviour of real overdrives
comes from coupling capacitors after asymmetric stages (bias shift: the
rectified DC of a loud transient charges the cap and the operating point
recovers over the time constant) [PY09]. The asymmetric stage plus a 25 Hz
one-pole DC blocker reproduces the first-order version of this for free: a
kick's rectified offset becomes a short sub-bump that recovers in ~6 ms; a
sustained note settles to zero DC. Measured in 3.2.

### 2.7 Aliasing: 2x vs ADAA

At 2x (88.2 kHz) odd harmonics of a 12 kHz tone from the 7th up fold back into
the band (84 kHz folds to 4.2 kHz), and a hard-driven tanh has them at
-17 dB (H7 of a square). The halfband (transition 0.06, elliptic) removes what
lands above 22.05 kHz after folding, but not these. Hats are the realistic
worst case; sines at 12 kHz are the test's.

First-order antiderivative antialiasing (ADAA) [PZL16, BEPV17] replaces
`f(u)` by `(F(u_n) - F(u_{n-1})) / (u_n - u_{n-1})` with `F = ln cosh` for
tanh, which attenuates the folded harmonics by a 6 dB/oct sinc-like weighting.
Its half-sample delay is harmless here because the stage is in front of the
loop, not inside it (research 2.9 was about delay inside the loop). It costs
one extra transcendental per oversampled sample (`ln cosh(u) = |u| + log1p(exp
(-2|u|)) - ln 2`). Measured: 12-18 dB lower alias floor at DRIVE 1 (3.4). 4x
oversampling would double the whole filter's cost for a similar gain; not
worth it.

## 3. Options

All options keep: the SVF (`SvfState`, `kLoopHeadroom` 2.5, `kNlDamp` 1.85,
`svfDamping`), the halfband, the dither, the fades, the per-sample ramps, and
the C API. All are bit-identical to today at DRIVE 0 (checked), except as
noted for ADAA. The drive stage stays in `filterOne` before the SVF at the 2x
rate, so the ladder (stage 2) and MS-20 / Diode (stage 3) reuse it as their
front end unchanged; their in-stage saturators are the "inside the filter" part.

Knob law notation: `a(d) = 0.25 * 2^(k d)` is how far a full-scale sample goes
into tanh; shipped k = 4 (a = 4, gain 16x); proposed k = 5 (a = 8, gain 32x).

### 3.1 Option A: full-scale trim and a hotter law (minimal fix)

Code (`Filter.cpp` only): `kDriveMaxLog2 4 -> 5`; trim becomes
`trim0 * tanh(1/H) / tanh(gain/H)` where `trim0` is today's DRIVE-0 trim
(1.0013), so DRIVE 0 is the same bits and a 0 dBFS sample keeps its level at
every DRIVE. Compute the stage once per block (both ends) and ramp gain and trim
per sample instead of `exp2` + `tanh` per sample.

Sound: the same tanh, no longer quieter. Hits keep their peak, get a flatter
top and a louder body; tails come up a lot at the top of the knob.

| A, 100 Hz sine | DRIVE 0.25 | 0.5 | 0.75 | 1 |
|---|---|---|---|---|
| 0 dBFS: THD / H2 / H3 | 2.7 / 0 / 2.7 % | 11.3 / 0 / 11.2 % | 27.1 / 0 / 25.1 % | 38.7 / 0 / 31.7 % |
| 0 dBFS: peak / RMS change | -0.2 / +0.1 dB | -0.2 / +0.8 | -0.2 / +1.9 | -0.2 / +2.5 |
| -12 dBFS: THD, level change | 0.2 %, +0.7 dB | 1.0 %, +3.6 | 5.1 %, +9.0 | 17.4 %, +12.9 |
| -30 dBFS small-signal gain | +0.8 dB | +3.9 | +10.4 | +17.8 |

| A, kit (open LP), peak / RMS vs dry | 0.25 | 0.5 | 0.75 | 1 |
|---|---|---|---|---|
| kick | +0.2 / +0.1 | +0.2 / +0.9 | +0.2 / +2.0 | +2.2 / +2.5 |
| snare (peaks at +3.4 dBFS) | -1.1 / 0.0 | -2.8 / +1.1 | -3.5 / +3.3 | -2.9 / +4.7 |
| hat | +0.3 / -0.9 | +1.1 / +0.9 | +2.7 / +4.3 | +3.4 / +7.2 |
| bass | -0.2 / +0.1 | -0.3 / +1.0 | -0.4 / +2.4 | -0.4 / +3.0 |
| Waveguide (-6 dBFS source) | +3.1 / -0.9 | +5.1 / +1.5 | +8.0 / +5.9 | +9.3 / +9.1 |
| kick LP 120 RES 4, RMS vs DRIVE 0 | +0.1 | +0.6 | +1.2 | +1.4 |

Resonance: self-oscillation -11.7 dBFS at every DRIVE (unchanged). Test kick
bound (LP 100 Hz RES 20): 1.884 / 1.93 / 2.09 / 2.34 / 2.41 at DRIVE 0 / 0.25
/ 0.5 / 0.75 / 1: at DRIVE 0 untouched; above 0.5 the squared-up kick drives
the resonance harder and the peak passes the 2.0 bar the test applies at
DRIVE 0 (still bounded and finite; the loop does its job). Aliasing (12 kHz,
LP 19 kHz RES 10): -12 dBFS DRIVE 1 -41.8 dB (shipped -69, test bar -50);
0 dBFS DRIVE 1 -13.9 dB (shipped -19.9). CPU: 131 vs 122 ns per stereo frame
(+7 %) with block constants.

Risks: odd-only (no warmth); hats and tails rise +7 dB RMS at DRIVE 1 (hot);
the alias test fails at the current bar; kick bound above 2.0 at DRIVE > 0.5.

### 3.2 Option B (recommended): A plus asymmetry and a DC blocker, optional ADAA

Code (`Filter.cpp`, `FilterChannel`):

- `DriveStage` gains `bias = kDriveBias * d` (kDriveBias 0.5, in tanh units),
  `biasOff = tanh(bias)`, and the trim references the larger of the two
  half-wave peaks: `trim = trim0 * tanh(1/H) / max(tanh(a + b) - tanh(b),
  tanh(b) - tanh(b - a))` with `a = gain / H`. At d = 0, `b = 0` and the
  expressions reduce to today's bits.
- `applyDrive`: `y = H * (tanh(gain x / H + bias) - biasOff) * trim`.
- A one-pole high-pass at 25 Hz at the 2x rate after the stage, blended in
  with DRIVE (`w = min(1, 10 d)`, so DRIVE 0 is untouched): `lp += c (y - lp);
  y -= w * lp`. Two floats of state per channel side, reset in `resetDsp`.
  This is the coupling capacitor of 2.6; the engines use the same idea
  (`hp_freq` 28-30 Hz after their saturators).
- Stage constants once per block, ramped per sample (gain, trim, bias,
  biasOff, w).
- Optional ADAA on the tanh: `F(u) = ln cosh(u + bias)`, `y = (F(u) -
  F(u1)) / (u - u1)`, midpoint fallback below `|u - u1| < 1e-4`. One float of
  state per side. ADAA changes the DRIVE 0 output in the 4th decimal (the
  hashes differ), so it must be bypassed when the block's DRIVE is 0 at both
  ends to keep old files bit-identical; the switch at DRIVE 0+ is ~-60 dB and
  inaudible.

Sound: warm at the bottom (H2-led, no level change), crunchy in the middle,
flattened at the top; kicks and bass get their octave; peaks are held, the kit
stays at its level, soft material comes up by at most +12 dB. The DC blocker
gives a short bias-shift bump on transients and no DC on sustained notes.

| B (bias 0.5, DC 25 Hz), 100 Hz sine | DRIVE 0.25 | 0.5 | 0.75 | 1 |
|---|---|---|---|---|
| 0 dBFS: THD / H2 / H3 | 4.2 / 3.3 / 2.7 % | 14.5 / 9.7 / 10.5 % | 29.1 / 10.3 / 24.4 % | 40.1 / 6.3 / 32.0 % |
| 0 dBFS: peak / RMS change | +0.1 / -0.8 dB | -0.2 / -1.2 | +0.2 / -1.0 | +0.7 / -1.1 |
| -12 dBFS: THD / H2 / H3 | 1.0 / 0.9 / 0.2 % | 4.3 / 4.2 / 0.9 % | 12.7 / 12.1 / 3.7 % | 23.8 / 18.3 / 13.5 % |
| -12 dBFS: level change | -0.1 dB | +1.3 | +5.4 | +9.1 |
| -30 dBFS small-signal gain | -0.1 dB | +1.5 | +6.3 | +12.2 |

| B, kit (open LP), peak / RMS vs dry | 0.25 | 0.5 | 0.75 | 1 |
|---|---|---|---|---|
| kick | +0.4 / -0.7 | +0.4 / -1.0 | +0.7 / -0.8 | +0.8 / -0.9 |
| snare (peaks at +3.4 dBFS) | -2.2 / -0.9 | -3.0 / -1.2 | -3.2 / 0.0 | -3.0 / +1.1 |
| hat | -0.4 / -1.6 | -0.4 / -1.2 | +0.5 / +1.1 | +0.9 / +3.4 |
| bass | +0.2 / -1.1 | -1.0 / -1.6 | -0.4 / -0.8 | +0.2 / -0.7 |
| Waveguide (-6 dBFS source) | +2.3 / -1.5 | +3.4 / -0.4 | +5.7 / +3.0 | +7.7 / +5.9 |
| kick LP 120 RES 4: RMS vs DRIVE 0, 240-720 Hz share | -0.4, -2.8 dB | -0.8, +4.9 | -0.8, +21.6 | -1.0, +33.8 |
| bass LP 400 RES 3: RMS vs DRIVE 0 | -0.9 | -1.4 | -0.6 | -0.3 |
| snare BP 1.5 kHz RES 6: peak / RMS vs DRIVE 0 | -1.5 / -0.6 | -3.7 / -1.4 | -1.9 / +0.6 | +2.1 / +4.4 |
| hat HP 6 kHz RES 4: peak / RMS vs DRIVE 0 | -0.3 / -0.1 | -0.3 / +0.3 | +0.5 / +2.1 | +0.4 / +3.9 |

(The kit's RMS sits within -1.6 / +1.1 dB of dry at every DRIVE for kick, snare
and bass; the hat and the quiet Waveguide sound rise at the top. The "-1 dB"
on the kick is the asymmetry: the negative half-wave sets the trim, the positive
one clips earlier.)

DC after the stage (open LP), mean over the whole hit / over the first 50 ms /
energy below 20 Hz relative to total:

| | kick DRIVE 1 | snare DRIVE 1 | bass DRIVE 1 |
|---|---|---|---|
| dry | -0.004 / +0.013 / -33 dB | +0.009 / +0.065 / -18 dB | +0.051 / +0.075 / -17 dB |
| bias 0.5, no blocker | -0.210 / -0.277 / -9.5 dB | -0.027 / -0.233 / -11 dB | -0.139 / -0.336 / -15 dB |
| bias 0.5, 5 Hz | -0.002 / -0.131 / -20 dB | 0.000 / -0.117 / -14 dB | 0.000 / -0.188 / -29 dB |
| bias 0.5, 25 Hz | 0.000 / -0.016 / -30 dB | 0.000 / -0.029 / -23 dB | -0.001 / -0.068 / -42 dB |
| bias 0.5, 40 Hz | 0.000 / -0.001 / -33 dB | 0.000 / -0.017 / -27 dB | 0.000 / -0.051 / -45 dB |

Without a blocker the asymmetry puts -0.2 to -0.34 of DC on every hit (a
sub-thump per hit into the master compressor); 5 Hz is not enough; 25 Hz brings
every case to or below the dry material's own sub-20 Hz content; 40 Hz starts
to cost kick fundamental (kick RMS -1.1 dB vs -0.9 at 25 Hz; a one-pole at 25 Hz
is -0.9 dB at 52 Hz, only while DRIVE > 0.1). Bias 0.3 instead of 0.5 gives
H2 2 / 6 / 6 / 4 % and +14.5 dB small-signal gain at DRIVE 1; 0.5 is the better
trade (more warmth, less loudness rise). A knob curve `d^0.8` makes the bottom
quarter hotter (THD 5.9 % at 0.25) at the cost of linearity for the LFO; not
recommended, the law already reaches 14 % at the midpoint.

Resonance: self-oscillation -11.7 dBFS at every DRIVE (unchanged); resonant
peak gain at fc (LP 1 kHz RES 4, measured on the bias 0.5 / 5 Hz variant, the
blocker frequency does not reach 1 kHz): -6 dBFS input +7.2 / +7.3 / +7.8 / +9.1 /
+9.5 dB, 0 dBFS +4.3 / +4.1 / +3.9 / +3.8 / +3.7 dB at DRIVE 0 / 0.25 / 0.5 /
0.75 / 1 (the loop compresses the squared-up input slightly more; no
flattening). Test kick bound (LP 100 Hz RES 20): 1.884 / 1.847 / 1.893 / 2.011
/ 2.010; the DRIVE-0 margin is untouched, DRIVE 1 sits at the bar (with the
40 Hz blocker 1.970). Real kick (PitchSweepDrum): 2.198 at DRIVE 0 to 2.04 at
DRIVE 1. Self-oscillation is not ducked more or less than today.

Aliasing (worst non-harmonic bin above 1 kHz, relative to the fundamental):

| 12 kHz sine | -12 dBFS, DRIVE 0.5 / 1 | -6 dBFS, 0.5 / 1 | 0 dBFS, 0.5 / 1 |
|---|---|---|---|
| shipped | -131 / -69 dB | -101 / -41 | -69 / -20 |
| A | -118 / -42 | -84 / -22 | -55 / -14 |
| B | -92 / -30 | -65 / -21 | -42 / -13 |
| B + ADAA | -95 / -48 | -82 / -36 | -59 / -26 |

The current test (12 kHz at -12 dBFS, DRIVE 1, bar -50 dB) passes only with the
polite shipped law. With the 32x law and asymmetry the stage is a hard clipper
at DRIVE 1 (a = 8), and 2x cannot hold -50 dB on a full-drive 12 kHz tone; ADAA
gets to -48 dB at the test level and is 12-18 dB better everywhere. On the hat
through the open LP the >15 kHz and 18-22 kHz band shares do not change with
DRIVE in any variant (a crude proxy: a noise hat masks its own aliasing).

CPU (ns per stereo frame, 20 s noise, LP 800 RES 4 DRIVE 0.7, 2x, both sides;
relative to `Filter.cpp` as shipped, 122 ns):

| variant | ns / frame | vs shipped |
|---|---|---|
| shipped with block constants (no sound change) | 122 | 0 % |
| A, block constants | 131 | +7 % |
| B (bias + 25 Hz blocker), per-sample constants as today | 168 | +37 % |
| B, block constants | 137 | +12 % |
| B + ADAA, block constants | 171 | +40 % |

The 7 filter channels plus modulation measured 2.5 % of the 512-frame budget
in the release benchmark (7.78 % with filters vs 5.31 % without), so B adds
about +0.3 % of the budget, B + ADAA about +1 %.

Risks:

- Not bit-identical for DRIVE > 0 (by design): the `FilterBankTests` hash
  pins for driven renders change; DRIVE 0 pins stay.
- `driveLevel` as written (peak within 1 dB and RMS within -1/+3 dB on a
  -12 dBFS sine) encodes the old policy and must be rewritten (section 4).
- `aliasFloor` needs ADAA or a lower bar (section 4).
- The kick bound at DRIVE 1 is at the 2.0 bar on the test kick (2.011); the
  test runs at DRIVE 0 where nothing changed. If a DRIVE-1 bound is wanted,
  use 2.1 or the 40 Hz blocker.
- The 25 Hz blocker's phase and -0.9 dB at 52 Hz apply only while DRIVE > 0.1.
- Snare peaks above 0 dBFS are clipped down to about -3 dB re today at any
  DRIVE above 0.25: that is the overdrive working (today they fall 13 dB).
- `Halfband2x`, fades, ramps and the loop are untouched, so the smoothness
  tests are unaffected except for the blended-in blocker, which is linear.

### 3.3 Option C: drive the loop (trim after the SVF)

Code: keep today's DRIVE-0 trim before the SVF and apply the remaining
full-scale trim after the SVF (`wet *= post`), so the loop sees the hot
clipped signal and its own saturation (`kNlDamp`) engages with DRIVE. This is
the A4's "softer overdrive inside the filter" and the Lazzarini-Timoney driven
SVF. Measured (32x law, no bias):

| C | DRIVE 0 | 0.25 | 0.5 | 0.75 | 1 |
|---|---|---|---|---|---|
| resonant peak gain at fc, 0 dBFS, RES 4 | +4.3 dB | +0.9 | -1.0 | -1.1 | -0.9 |
| self-oscillation level, RES 20 | -11.7 dBFS | -18.4 | -22.9 | -23.9 | -23.9 |
| real kick bound, LP 100 RES 20 | 2.20 | 1.52 | 1.31 | 1.34 | 1.35 |
| kick LP 120 RES 4, RMS vs DRIVE 0 | 0 | -2.5 | -3.9 | -3.8 | -3.7 |
| hat HP 6 kHz RES 4, RMS vs DRIVE 0 | 0 | -1.7 | -2.0 | +0.3 | +2.9 |

It does what the literature says (peak flattens, oscillation damps) and it is
the wrong thing here: the resonant kick gets 4 dB quieter with DRIVE, the
scream at RES 20 loses 12 dB, and the user's approved RES behaviour changes
with every DRIVE setting. Same THD and level numbers as A on the open LP. CPU as
A plus one multiply. Rejected. (A split trim, half before and half after, gives
half of each effect: self-oscillation -19 dB, kick -3 dB. Also rejected.)

### 3.4 Option D: loop headroom scaled with DRIVE

Code: `kLoopHeadroom / (1 + 3 d)` at the `sigma` update, trim before the loop
as in B. Equivalent to C by scaling: self-oscillation -16.5 / -19.6 / -21.9 /
-23.7 dBFS at DRIVE 0.25 / 0.5 / 0.75 / 1, kick LP 120 RES 4 RMS -2.1 / -3.5 /
-4.3 / -4.8 dB, resonant peak gain at 0 dBFS +1.6 / -0.2 / -1.4 / -2.5 dB.
Does not add gain inside the loop (the damping term only grows), so it cannot
self-sustain, but it changes the loop constants away from the tuned values for
every DRIVE > 0. Rejected for the same reasons as C. If an "inside the filter"
overdrive is ever wanted it should be a MODEL property (an OTA-SVF with
integrator-input tanh, or the ladder's per-stage tanh), not a function of the
DRIVE knob.

### 3.5 Not pursued

- Harder shapes (hard clip, diode) at the front end: more aliasing per dB of
  drive at 2x, and the diode character belongs to stage 3.
- 4x oversampling: doubles the filter's cost for the same ~12-18 dB alias
  improvement ADAA gives at +28 %.
- A separate per-track OVERDRIVE stage after the filter (Digitakt II "after"
  routing): a product question, not a fix for this knob.

## 4. Recommendation

Implement option B:

1. **Law:** `gain = 2^(5 d)` (1x to 32x). In plain terms on a full-scale hit:
   DRIVE 0 clean (bit-identical to today); 0.25 warm, 4 % THD, second-harmonic
   led, no level change; 0.5 crunchy, 14 % THD (H2 10 %, H3 10 %), peaks held,
   body unchanged, tails +1.5 dB; 0.75 driven, 29 % THD, tails +6 dB; 1
   flattened, 40 % THD (H3 32 %), near-square peaks, tails and soft hits
   +12 dB and themselves distorting (24 % THD at -12 dBFS). The LFO target
   stays linear in `d`.
2. **Asymmetry:** `bias = 0.5 d` in tanh units, static offset subtracted.
3. **Level policy:** full-scale reference. A 0 dBFS sample keeps its level at
   every DRIVE (`trim = trim0 * tanh(1/H) / peak(a, b)`, `trim0` today's
   DRIVE-0 value). Calibrated hits keep their peak within +1 dB and their RMS
   within -1.6 / +1.1 dB (kick, snare, bass, measured); quiet material rises by
   the small-signal gain, at most +12.2 dB at DRIVE 1. No signal-dependent
   compensation. Document this in `FILTERS.md` as the DRIVE contract.
4. **DC blocker:** one-pole high-pass, 25 Hz, at the 2x rate, after the stage,
   blended in over DRIVE 0 to 0.1.
5. **ADAA:** first-order on the tanh, bypassed when the block's DRIVE is 0 at
   both ends. Include it if the +28 % filter cost (about +0.7 % of the budget
   for 7 channels) is acceptable; it is the only way to keep an alias bar near
   -50 dB at the test level. Without it, set the bar to -28 dB and note it.
6. **Stage constants per block,** ramped per sample (gain, trim, bias, biasOff,
   blocker weight), replacing the per-sample `exp2` / `tanh`.
7. **Untouched:** `SvfState`, `kLoopHeadroom`, `kNlDamp`, `svfDamping`,
   `Halfband2x`, dither, fades, ramps, C API, `ModTarget.filterDrive` range.

Tests to change or add (`FilterBankTests`):

- `driveLevel`: 0 dBFS 100 Hz sine, open LP: peak within -1 / +1 dB at every
  DRIVE; RMS within -2 / +1 dB; THD monotonic in DRIVE; H2 > 2 % at DRIVE 0.5
  (asymmetry present); DRIVE 0 output bit-identical to the pinned hash.
- Small-signal policy pin: -30 dBFS sine, level rise <= +13 dB at DRIVE 1.
- DC: 0 dBFS 100 Hz sine at DRIVE 1 for 1 s, mean of the last 0.5 s below
  0.005; the kick's first-50 ms mean within 0.03 of dry.
- `aliasFloor`: -45 dB with ADAA at the current test signal; -28 dB without.
- `resonanceBound`: keep at DRIVE 0 (bar 2.0); optionally add DRIVE 1 with
  bar 2.1.
- Self-oscillation level test: add DRIVE 1 (same -12 / -3 dBFS window; measured
  -11.7).
- Bit identity: re-pin the driven renders; the DRIVE-0 pins must not move.
- Zero allocation and hostile params: unchanged, should still pass.

Listening checks (the ones from the spec, plus): a DRIVE sweep on the Waveguide
benchmark sound at fixed FREQ / RES (tone thickens, level rises at the top, no
sub-thump); kick with LP 100-150 Hz RES 6-10 and DRIVE 0.5 (boom stays as loud,
gains its octave); hats with HP 6 kHz at DRIVE 1 (fizz: decide ADAA by ear);
RES 20 scream with DRIVE 0 vs 1 (same level); old sessions at DRIVE 0 (same).

Open tuning knobs, in order of likely adjustment by ear: `kDriveBias` (0.3 to
0.7), the law's top (k = 4.5 to 6; k = 6 gives +23 dB on tails, too hot), the
blocker frequency (20 to 30 Hz).

## References

- [El-ARM] Elektron, Analog Rytm MKII User Manual, AMP page, OVR: "sets the
  overdrive (gain increase boost of the amp), located before the multimode
  filter in the signal path". Official PDF:
  https://www.elektron.se/wp-content/uploads/2026/10/Analog-Rytm-MKII-User-Manual_ENG_OS1.74_260930.pdf
  (download page https://www.elektron.se/support-downloads/analog-rytm-mkii).
- [El-AR] Analog Rytm MKII voice: 1 x analog overdrive circuit, 1 x 2-pole
  analog multimode filter per voice (spec sheets, e.g.
  https://www.ctrl-mod.com/products/analog-rytm).
- [El-geek] "Geek question regarding Overdrive", Elektronauts (overdrive out
  of the chain at 0, engaged from 1; user report):
  https://www.elektronauts.com/t/geek-question-regarding-overdrive/114211
- [El-A4q] Analog Four MKI manual OVERDRIVE wording as quoted on Elektronauts
  ("positive ... clipping distortion after Filter 1", "negative ... softer
  overdrive inside the filter"; MKII sign convention disputed in the thread):
  https://www.elektronauts.com/t/isnt-the-analog-four-the-most-incredible-and-deep-instrument-from-elektron-so-far/167283?page=26
- [xlr8r] Analog Four review (overdrive after the ladder, soft and hard
  clipping, level drops at extreme settings): https://xlr8r.com/?p=76922
- [SonicState] Digitakt II / Digitone II OS 1.10: routable overdrive before or
  after the filter: https://www.sonicstate.com/news/2025/09/10/-elektron-upgrades/
- [Hu04] A. Huovilainen, "Non-linear digital implementation of the Moog ladder
  filter", DAFx-04.
- [Oy26] H. Oyama, "Quantifying nonlinear behavior in digital Moog ladder
  filters", DAFx-26. https://www.dafx.de/paper-archive/2026/papers/DAFx26_paper_29.pdf
- [LT21] V. Lazzarini, J. Timoney, "Linear and nonlinear digital filters from
  the analog and beyond", CMJ 45(2), 2021. https://doi.org/10.1162/COMJ_a_00599
- [Za20] V. Zavalishin, "The Art of VA Filter Design", rev. 2.1.2, ch. 4-6.
- [Ro92] D. Rossum, "Making digital filters sound 'analog'", ICMC 1992.
- [PEB19] Parker, Esqueda, Bergner, DAFx-19 (MS-20 self-oscillation damped by
  input level). https://dafx.de/paper-archive/2019/DAFx2019_paper_42.pdf
- [St06] T. Stinchcombe, "A study of the Korg MS10 & MS20 filters", 2006.
  http://www.timstinchcombe.co.uk/synth/MS20_study.pdf
- [PY09] J. Pakarinen, D. T. Yeh, "A review of digital techniques for modeling
  vacuum-tube guitar amplifiers", CMJ 33(2), 2009 (bias shift, coupling
  capacitors, even harmonics).
- [PZL16] J. Parker, V. Zavalishin, E. Le Bivic, "Reducing the aliasing of
  nonlinear waveshaping using continuous-time convolution", DAFx-16.
- [BEPV17] S. Bilbao, F. Esqueda, J. Parker, V. Valimaki, "Antiderivative
  antialiasing for memoryless nonlinearities", IEEE SPL 24(7), 2017.
- Vital (GPL-3, read only): `post_multiply_ = 1/sqrt(drive)` in
  `diode_filter.cpp`, `1/sqrt((drive-1)*0.5+1)` in `ladder_filter.cpp`.
- VCV Rack Fundamental VCF (GPL-3, read only): drive `(1 + d)^5`, no trim.
- Repo: `docs/plans/2026-10-17-filter-research.md` sections 2.3, 2.9, 2.12,
  3.4; `Sources/GroovyDSP/KarplusStrong.cpp` (`tanh(g x + b) - tanh(b)` loop
  drive); `DSPCore.h` `saturateAsym`.

## Appendix: harness

`/private/tmp/claude-501/-Users-grandcru-git-groovy-box/a9ce1cd0-d2a6-4e4f-963e-fc60f925697a/scratchpad/drive_harness.cpp`,
outputs `out_sines.txt`, `out_alias.txt`, `out_drums.txt`, `out_res.txt`,
`out_cpu.txt`, `out_round2.txt`, `out_cpu2.txt` in the same directory. Modes:
`identity levels sines alias drums res cpu round2 cpu2`. Build: compile
`Sources/GroovyDSP/*.cpp` with the package flags, `Filter.cpp` a second time
with `-Dgdsp_filter_*=orig_filter_*`, link with the harness. The harness is
throwaway and not part of the repo; the numbers above are its output on
2026-10-18.
