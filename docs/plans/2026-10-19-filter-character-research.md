# Filter Character Research: why SVF, LADDER and SCREAM sound alike, and what to change

Date: 2026-10-19
Status: research, not approved. Nothing in `Sources/` or `Tests/` was changed; every
number below comes from a throwaway C++ harness compiled against the branch's
`Sources/GroovyDSP` (and, for the variants, against a scratch copy of it), since deleted.
Branch: `feat/scream-filter` (ladder and SCREAM unreleased).

Related: `docs/plans/2026-10-17-filter-research.md` (background and references),
`docs/plans/2026-10-18-ladder-filter-design.md`, `docs/plans/2026-10-19-scream-filter-design.md`,
`docs/engines/FILTERS.md`.

## 0. Summary

The user's three complaints are confirmed on the real code and have four shared causes.

1. **Every model was tuned to the SVF.** The RES map of every ladder and scream type
   solves "gain at FREQ = RES" (the SVF's Q law), the output gains level-match the SVF
   at four points, and CLIP at BASS 1 is *linearly identical* to the SVF (the shape
   tables in 1.2 agree to 0.1 dB at every frequency). The design specs asked for this
   so that a MODEL switch is not a level jump. The price is that at small signal the
   three models have the same peak at the same knob position, and the ladder's 12 dB
   default tap is a broad 2-pole hump that no Moog has.
2. **Nothing but the resonant peak ever saturates at drum levels.** The ladder's stage
   headroom (2.75, a knee at about +9 dBFS) leaves a full-scale hit at 36 % of the
   knee: the passband of every model is linear within 0.5 dB at 0 dBFS and its THD
   (0.5 %) is the DRIVE-0 `4 tanh(x/4)` stage, identical on all models. DRIVE does not
   change this: the drive stage normalises its output, so DRIVE 1 waveshapes the input
   and leaves the ladder's own saturation depth unchanged (1.3). The ladder also has
   no level-dependent cutoff by construction (input-only tanh keeps the poles fixed).
3. **The RES law front-loads the resonance.** Because the peak must equal the SVF's
   up to RES 10, the ladder is at k = 3.55 (89 % of the way to oscillation) at half
   the knob and k = 3.90 at RES 15. The small-signal peak at RES 15 is +33 dB, 5 dB
   *more* than the SVF's at the same position, and the BASS 1 input boost lifts that
   ring 14 dB above what a hardware ladder produces at the same k (1.4). A Minimoog at
   75 % Emphasis is near its oscillation threshold too, but its ring is bounded by the
   stage saturation at a level comparable to the signal, and its passband drops with it.
4. **BASS 0 is the uncompensated circuit**, so the loss at RES 10 is -13 dB on the
   ladder and -25 dB on DIODE; the CLIP -> DIODE switch at BASS 0 drops 20.7 dB (1.5).

Recommendation (section 6): give each model a native RES law with one k per engine
(which also removes the TYPE + SLOPE k-ramp corner for free), lower the ladder's stage
headroom and add the Huovilainen output-side saturation so its cutoff and resonance
move with level, replace the full-band BASS boost with a low shelf that restores the
bass without lifting the peak, floor the BASS 0 loss at -8 dB on every model, add an
input saturator to both SCREAM voicings and hotter clipping, default SLOPE to the
model's native slope on a MODEL / VOICE change, and re-pin. CPU fits with margin.

## 1. Diagnosis on the real code

Method: LP, FREQ 1000, 44.1 kHz, 512-frame blocks, channel primed, mono sine of 1.5 s,
Hann-windowed DFT over the last 0.5 s; gain in dB re the input amplitude. "Passband" is
the probe at 100 Hz (FREQ / 10), "peak" the probe at FREQ. Engines: SVF 12 / 24, ladder
12 / 24 (LAD), SCREAM CLIP 12 / 24, SCREAM DIODE 12 / 24 (DIO). Drum levels: the
calibrated hits reach the filter at about 0 dBFS (snare +3.4 dBFS), so the columns
-12 / -6 / 0 / +3.4 dBFS are the operating range; -60 dBFS is the small-signal reference.

### 1.1 Passband at BASS 1: linear and identical on every model

Gain at 100 Hz re input, BASS 1, RES 10 (RES 2 and 15 are within 0.05 dB of these rows):

| Engine | -60 dBFS | -12 | -6 | 0 | +3.4 | THD at 0 dBFS |
|---|---|---|---|---|---|---|
| SVF 12 | +0.10 | +0.09 | +0.06 | -0.04 | -0.19 | 0.56 % |
| SVF 24 | +0.10 | +0.09 | +0.06 | -0.04 | -0.19 | 0.55 % |
| LAD 12 | +0.18 | +0.19 | +0.22 | +0.30 | +0.26 | 1.38 % |
| LAD 24 | +0.09 | +0.07 | -0.01 | -0.34 | -0.94 | 1.88 % |
| CLIP 12 | +0.10 | +0.09 | +0.06 | -0.05 | -0.22 | 3.05 % |
| CLIP 24 | +0.10 | +0.09 | +0.06 | -0.05 | -0.22 | 3.15 % |
| DIO 12 | +0.18 | +0.17 | +0.14 | +0.04 | -0.12 | 0.56 % |
| DIO 24 | +0.10 | +0.09 | +0.06 | -0.04 | -0.20 | 0.52 % |

This confirms the controller's "within 0.6 dB, essentially linear". The 0.5 % THD is
the DRIVE-0 input stage (`4 tanh(x / 4)`), present on every model; DIODE adds nothing
to it, LADDER 24 adds 1.4 points (its stage tanh at 36 % of the knee), CLIP adds
2.5 points from its feedback clipper. There is no passband compression and no model-
specific colour at the level the drums arrive at.

### 1.2 Small-signal shape: the models are the same filter

Gain in dB at f / FREQ, BASS 1, amplitude 0.001:

RES 2:

| Engine | 0.1 | 0.25 | 0.5 | 0.7 | 0.85 | 1.0 | 1.2 | 1.5 | 2.0 | 4.0 |
|---|---|---|---|---|---|---|---|---|---|---|
| SVF 12 | 0.1 | 0.5 | 2.1 | 4.2 | 5.9 | 6.0 | 2.6 | -3.3 | -10.0 | -23.7 |
| CLIP 12 | 0.1 | 0.5 | 2.1 | 4.2 | 5.9 | 6.0 | 2.6 | -3.3 | -10.0 | -23.7 |
| LAD 12 | 0.2 | 1.2 | 4.6 | 8.3 | 8.5 | 6.0 | 2.5 | -1.4 | -5.9 | -16.8 |
| DIO 12 | 0.2 | 1.3 | 5.4 | 10.5 | 10.1 | 6.0 | 1.9 | -2.1 | -6.2 | -15.3 |
| SVF 24 | 0.1 | 0.5 | 2.0 | 4.0 | 6.0 | 6.0 | -0.6 | -10.5 | -22.1 | -47.9 |
| CLIP 24 | 0.1 | 0.5 | 2.0 | 4.0 | 6.0 | 6.0 | -0.6 | -10.5 | -22.1 | -47.9 |
| LAD 24 | 0.1 | 0.6 | 2.8 | 6.6 | 10.0 | 6.0 | -1.3 | -8.7 | -17.3 | -39.0 |
| DIO 24 | 0.1 | 0.7 | 3.2 | 8.0 | 12.2 | 6.0 | -1.3 | -8.3 | -16.1 | -35.4 |

RES 10:

| Engine | 0.1 | 0.25 | 0.5 | 0.7 | 0.85 | 1.0 | 1.2 | 1.5 | 2.0 | 4.0 |
|---|---|---|---|---|---|---|---|---|---|---|
| SVF 12 | 0.1 | 0.6 | 2.5 | 5.8 | 10.8 | 20.0 | 6.8 | -2.0 | -9.6 | -23.6 |
| CLIP 12 | 0.1 | 0.6 | 2.5 | 5.8 | 10.8 | 20.0 | 6.8 | -2.0 | -9.6 | -23.6 |
| LAD 12 | 0.2 | 1.1 | 4.5 | 9.6 | 17.1 | 20.0 | 10.1 | 3.9 | -1.3 | -12.4 |
| DIO 12 | 0.2 | 1.1 | 4.4 | 9.6 | 17.6 | 20.0 | 9.4 | 3.3 | -1.7 | -11.2 |
| SVF 24 | 0.1 | 0.6 | 2.2 | 4.9 | 9.1 | 20.0 | 2.1 | -9.8 | -21.9 | -47.8 |
| CLIP 24 | 0.1 | 0.6 | 2.2 | 4.9 | 9.1 | 20.0 | 2.1 | -9.8 | -21.9 | -47.8 |
| LAD 24 | 0.1 | 0.5 | 2.4 | 5.8 | 11.6 | 20.0 | 3.8 | -5.4 | -14.6 | -36.3 |
| DIO 24 | 0.1 | 0.6 | 2.5 | 6.1 | 12.3 | 20.0 | 4.1 | -4.7 | -13.2 | -32.7 |

Findings:

- **CLIP is the SVF.** At BASS 1 CLIP 12 and SVF 12 agree to 0.1 dB at every point,
  as do CLIP 24 and SVF 24 (`FILTERS.md` says so: "with it CLIP at BASS 1 is linearly
  identical to the SVF 12"). The only CLIP character is the clipper on `k y`, and at
  RES 2 the clipper's argument at 0 dBFS is about 0.5 against knees of 2.5 / 3.75.
- **LAD 24 and DIO 24 are within 2 dB of each other everywhere** and differ from the
  SVF 24 only in the shoulder (0.7...0.85 FREQ: +2.6...+4 dB more) and in the first
  two octaves of the stopband. The peak is pinned to the SVF's by the RES maps.
- **LAD 12 is not a Moog response.** The second-pole tap of a resonant 4-pole loop has
  a broad hump (0.5 FREQ: +4.6 dB at RES 2, against +2.1) and a 12 dB slope that is
  shallower than the SVF's near the corner (2 FREQ: -5.9 against -10.0). With SLOPE
  defaulting to 12, "LADDER" first sounds like a softer SVF. The same holds for DIODE 12.

### 1.3 Level dependence at the peak, and why DRIVE does not help

Gain at FREQ re input, BASS 1 (compression re small signal in parentheses), RES 10:

| Engine | -60 dBFS | -24 | -12 | -6 | 0 | +3.4 | H3 at 0 dBFS |
|---|---|---|---|---|---|---|---|
| SVF 12 | +20.0 | +17.5 (-2.5) | +12.2 (-7.8) | +8.9 (-11.1) | +5.4 (-14.6) | +3.4 (-16.7) | -35.7 dB |
| SVF 24 | +20.0 | +17.0 (-3.0) | +11.3 (-8.7) | +7.9 (-12.1) | +4.2 (-15.8) | +2.0 (-18.0) | -37.7 |
| LAD 12 | +20.0 | +17.8 (-2.2) | +11.9 (-8.1) | +7.7 (-12.3) | +2.7 (-17.3) | -0.4 (-20.4) | -26.9 |
| LAD 24 | +20.0 | +13.9 (-6.1) | +6.1 (-13.9) | +1.4 (-18.7) | -3.9 (-23.9) | -7.1 (-27.1) | -44.1 |
| CLIP 12 | +20.0 | +16.2 (-3.8) | +10.4 (-9.6) | +7.1 (-12.9) | +3.9 (-16.1) | +2.1 (-17.9) | -26.7 (H2 -26.8) |
| CLIP 24 | +20.0 | +14.0 (-6.0) | +7.6 (-12.4) | +4.3 (-15.8) | +1.0 (-19.1) | -0.9 (-20.9) | -42.6 (H2 -35.9) |
| DIO 12 | +20.0 | +15.3 (-4.7) | +7.6 (-12.4) | +2.7 (-17.3) | -2.8 (-22.8) | -6.0 (-26.1) | -23.0 |
| DIO 24 | +20.0 | +11.3 (-8.7) | +2.8 (-17.2) | -2.3 (-22.3) | -7.9 (-27.9) | -11.2 (-31.2) | -35.3 |

So the *peak* does compress on every model, and the ladder compresses it most (its
peak at 0 dBFS sits 3.9 dB below the input, the SVF's 5.4 dB above). This part is
Moog-like: a hot hit at FREQ is damped. The problem is the contrast with 1.1: the body
of the drum is untouched while the ring in the decay recovers its full +20...+33 dB.

DRIVE does not drive the ladder. LAD 24 at RES 10, 0 dBFS, peak re input: DRIVE 0
-3.94 dB, DRIVE 0.5 -3.96, DRIVE 1 -3.88; the small-signal gain rises (+1.7 / +12.3 dB
at DRIVE 0.5 / 1) because the drive stage's small-signal gain rises, but a full-scale
hit leaves the drive stage at the same peak (its trim holds a 0 dBFS peak) and the
stage tanh at the same 36 % of its knee. On a Minimoog "drive" is the mixer feeding the
ladder harder; here it is a normalised pre-shaper. Both are useful; only the second
exists.

### 1.4 Resonance law: where the knob puts you, and the BASS lift of the ring

Peak at FREQ minus passband at FREQ / 10 (dB), BASS 1, three input levels:

| Engine | RES 5, small / -12 / 0 dBFS | RES 10 | RES 15 | RES 16 |
|---|---|---|---|---|
| SVF 12 | +13.9 / +10.4 / +4.7 | +19.9 / +12.1 / +5.4 | +27.9 / +13.1 / +5.8 | +30.9 / +13.3 / +5.9 |
| SVF 24 | +13.9 / +9.7 / +3.6 | +19.9 / +11.3 / +4.2 | +28.8 / +12.2 / +4.6 | +32.5 / +12.3 / +4.7 |
| LAD 12 | +13.8 / +10.1 / +2.1 | +19.8 / +11.7 / +2.4 | +33.7 / +12.8 / +2.6 | +41.7 / +13.0 / +2.6 |
| LAD 24 | +13.9 / +5.4 / -3.7 | +19.9 / +6.1 / -3.6 | +32.7 / +6.5 / -3.5 | +38.1 / +6.6 / -3.5 |
| CLIP 12 | +13.9 / +9.3 / +3.8 | +19.9 / +10.3 / +4.0 | +32.5 / +10.9 / +4.1 | +39.1 / +11.0 / +4.1 |
| DIO 24 | +13.9 / +2.3 / -7.9 | +19.9 / +2.7 / -7.9 | +31.9 / +3.0 / -7.8 | +35.8 / +3.0 / -7.8 |

Three things follow.

- **Half the knob is spent on the last 11 % of feedback.** `ladderFeedback` (LP 24)
  gives k = 1.07 / 2.33 / 3.17 / 3.55 at RES 0.707 / 2 / 5 / 10, then 3.90 at RES 15 and
  4.0 at 16.5. The small-signal peak re passband is 4 / (4 - k): +9 dB at RES 2, +20 dB
  at RES 10, +33 dB at RES 15. The feedback law was dictated by the SVF match, and the
  SVF's own 10...20 segment (R from 0.05 to -0.01) is where its knob is dead and then
  sudden (it oscillates from RES 18.5; ladder, CLIP and DIODE from 17.0, see 1.6).
- **At RES 15 the ladder has a larger small-signal peak than the SVF** (+33 against
  +28 dB), because its 10...16.5 segment is linear in k while the SVF's R law flattens.
- **BASS 1 lifts the ring by (1 + k) in absolute terms.** The loop input is x (1 + k).
  At FREQ the loop's own gain is 1 / (4 - k), so the peak re *input* is
  (1 + k) / (4 - k) with the boost against 1 / (4 - k) without: at k = 3.9 that is +33
  against +20 dB, a 13.8 dB louder ring than a hardware ladder at the same feedback,
  on top of a passband that the hardware would have dropped by 14 dB. Hardware
  resonance "replaces" the body; here it is stacked on top of an untouched body. The
  spec's BASS goal (keep the kick's weight) is right; the full-band boost is the wrong
  tool for it (option in 4.1).

### 1.5 BASS 0: confirmed, and the CLIP -> DIODE drop

Passband (100 Hz) re input at BASS 0, small signal; the loss is level-independent:

| RES | LAD 12 | LAD 24 | CLIP 12 | CLIP 24 | DIO 12 | DIO 24 |
|---|---|---|---|---|---|---|
| 2 | -7.8 | -10.4 | -3.2 | -3.6 | -19.9 | -22.1 |
| 10 | -12.2 | -13.1 | -4.1 | -4.2 | -24.1 | -24.8 |

The user's "massive volume drop" switching CLIP -> DIODE with BASS turned down is
20.7 dB at RES 10 (and 16.7 dB at RES 2). The mechanism is DC gain 1 / (1 + k) with the
diode ladder needing k up to 18.4 for oscillation against the transistor ladder's 4
(Stilson-Smith, Zavalishin 5.1 and 5.10). Below BASS 1 the shapes also diverge: at
BASS 0 the ladder has a Moog-like trough under the peak (LAD 24, RES 5: 0.5 FREQ
-9.9 dB, 0.85 FREQ -0.1, FREQ +1.6), which is the character the vintage thinning is
supposed to give; at BASS 1 that trough is filled in.

### 1.6 Oscillation onset, level and pitch

Tail RMS (dBFS) from silence after 3 s at FREQ 440, LP:

| Engine | RES 17 | 17.5 | 18 | 18.5 | 19 | 20 | pitch at 20 |
|---|---|---|---|---|---|---|---|
| SVF 12 | -123 | -121 | -118 | -50 | -15.7 | -11.7 | +0.3 cents |
| SVF 24 | -123 | -120 | -58 | -16.6 | -14.3 | -11.7 | +0.3 |
| LAD 12 | -26.8 | -14.6 | -12.0 | -10.7 | -10.1 | -10.2 | +1.2 |
| LAD 24 | -32.7 | -20.0 | -16.7 | -14.4 | -12.7 | -10.5 | +1.2 |
| CLIP 12 | -23.5 | -17.6 | -14.1 | -11.8 | -10.0 | -7.5 | -0.1 |
| DIO 24 | -20.9 | -15.7 | -13.2 | -12.0 | -11.3 | -10.7 | -4.9 |

All as documented. The ladder's RES 20 sine has H3 at -52 dB (round, as the spec
asked); CLIP's has H2 -31 / H3 -33 dB and DIODE's H3 -35 dB (`FILTERS.md`). The
SVF's dead zone 10...18.5 and the others' start at 17 are a knob-feel mismatch of their
own, but the per-model law in section 3 removes the need to match them.

### 1.7 Spectral difference at the same knobs (saw and kick)

Band-limited 55 Hz saw, LP FREQ 1000, RES 5, BASS 1, DRIVE 0. Spectral centroid of
the output harmonics (Hz), output peak, and the level of harmonic 18 (990 Hz, at FREQ):

| Engine | centroid at -12 dBFS | at 0 dBFS | peak at 0 dBFS | H18 at 0 dBFS |
|---|---|---|---|---|
| input | 209 | 209 | 1.00 | -30.4 |
| SVF 12 | 278 | 214 | 1.67 | -19.8 |
| SVF 24 | 246 | 196 | 1.56 | -19.6 |
| LAD 12 | 363 | 187 | 1.60 | -28.1 |
| LAD 24 | 278 | 133 | 1.10 | -34.9 |
| CLIP 12 | 242 | 164 | 1.36 | -27.7 |
| CLIP 24 | 204 | 141 | 1.25 | -30.6 |
| DIO 12 | 363 | 170 | 1.46 | -33.7 |
| DIO 24 | 283 | 139 | 1.19 | -34.9 |

At -12 dBFS the resonance dominates and the ladder / diode outputs are *brighter* than
the SVF's (the broader shoulder of 1.2). At 0 dBFS the ladder compresses its peak away
and comes out darker (centroid 133 against 196 Hz, peak 1.10 against 1.56); but LAD 24,
CLIP 24 and DIO 24 land within 6 % of each other (133 / 141 / 139 Hz). The kick test
(`syntheticKick`, 0 dBFS, LP 100 Hz, RES 10, BASS 1) tells the same story: peaks
SVF 12 1.68, SVF 24 1.54, LAD 12 1.51, LAD 24 0.91, CLIP 12 1.39, CLIP 24 1.07,
DIO 12 1.13, DIO 24 0.81; the tails (0.3...0.6 s) are all -35 to -40 dBFS.

### 1.8 Where the k-ramp tick comes from

`ladderFeedback(res, type, slope)` is per type and slope because each curve solves
"gain at FREQ = RES" for its own mix. A TYPE or SLOPE change therefore changes the
target k, which `gdsp_filter_process` ramps linearly over one host block (a slope
corner at the block start), while HP 24 passes the loop node `u`, which follows k at
once (`FILTERS.md` Switching). The per-type curves exist only to match the SVF per
type; with one k per engine the corner disappears (measured 1.73x / 2.26x in the
known-issue record). Section 4.4 covers this.

## 2. What makes the hardware sound the way it does

### 2.1 Moog transistor ladder (Minimoog Model D, modular 904A)

- **Where the saturation sits.** Each ladder stage is a differential pair, and the
  current through it follows tanh(V / 2 Vt) with Vt the thermal voltage (about 26 mV
  at room temperature; 2 Vt about 52 mV). Huovilainen derives the stage equation from
  this and notes that in such a model "there are no extra coefficients that would need
  to be tuned by ear - the 'warmth' is determined by the input amplitude" [Hu04]. The
  saturation knee is a circuit constant and the playing level decides how far into it
  the signal sits; the signal fed to the ladder bases is tens of millivolts, of the
  same order as 2 Vt, which is why the hardware is never in its linear region at
  playing levels. The Minimoog's overdrive habits (mixer channels above 5, the external-
  input feedback trick) and the clones' "overdrive" jumpers (AJH MiniMod: input "can
  be substantially overdriven via a jumper" [MG-AJH]; Synthtech E490: a distortion
  switch adds 2x gain before the ladder "for overdriven Moog sounds", and its input
  attenuators are set "so that two inputs at noon won't overdrive the filter" [E490])
  show that normal operation is the region where a doubling of input is audible as
  tone, not level.
- **Level-dependent cutoff and resonance.** In the full Huovilainen form the stage is
  y' = wc (tanh(x) - tanh(y)): the saturation of the stage's *own* output term lowers
  the effective pole frequency as the level rises, so a hot signal closes the filter
  (Oyama's SPICE comparison measured a 427-cent cutoff discrepancy for a model that
  saturates only at the boundary [Oy26], and finds that keeping the nonlinearity in
  the earlier stages preserves the harmonic behaviour). The Synthtech E490 manual puts
  the resonance side plainly: "the output amplitude drops as resonance rises, and
  resonance drops as amplitude rises", and describes a "sweet spot" between input level
  and resonance for the classic sound [E490]. Parker et al. observe the same on the
  MS-20 ("self-oscillation being damped with increased input level") [PEB19].
- **Passband.** DC gain 1 / (1 + k): -14 dB at the oscillation point [SS96, Za20].
  Moog hardware does not compensate (the Moon 504 has a jumper; Korg added
  compensation to the minilogue xd after complaints). The Minimoog also has a weaker
  resonance at low cutoff: the AJH review notes "the reduction of emphasis at low
  frequencies is an important factor in the Minimoog's bass sounds" [SOS-AJH], and the
  904A "self-resonance starts around 72 Hz" [E490]. Both are the feedback path's AC
  coupling, a fixed-frequency high-pass in the feedback (the structure the ladder spec
  preferred for BASS and the builder set aside for the 1.5 dB passband bar).
- **Resonance on the knob.** The service manual sets the threshold trimmer so that
  self-oscillation begins at Emphasis 7...8 of 10 (one procedure: "just barely
  self-oscillating" at 7.5); reissue owners report 7.1...7.9 [Moog-forum]. So 75 % of
  the knob is at or just under the threshold, like our RES 15 (k = 3.9). What differs is
  what that threshold sounds like: the ring is bounded by the stage saturation at a
  level comparable to the signal, the passband has dropped by about 14 dB, and the
  ring's harmonics are low (the four stages filter them): a round "ping" inside a
  thinner body, not a whistle over an untouched one.
- **Self-oscillation.** Starts cleanly, is a near sine (odd harmonics 40 dB or more
  down), tracks the cutoff CV (the 904A "tracks sharp above about 400 Hz" [E490]), and
  is pulled flat and damped by loud input.
- **Model D against 904A.** Same ladder (Moog's 1966 904A design, matched 2N3392
  pairs in the clones [MG-Modcan]); the Minimoog's mixer gain structure drives it
  harder, the modular's input attenuators sit cleaner. The user's two references span
  "driven" and "clean" versions of one circuit, which argues for making the ladder's
  own saturation depth reachable by the track level and by DRIVE rather than picking
  one.

### 2.2 EMS VCS3 / Synthi AKS (diode ladder)

- **Topology.** Four capacitors coupled through diode pairs with no buffers between
  stages (Fontana-Civolani model it as a nonlinear filter network and compare against
  PSpice [CF08, FC10]). The coupling gives a soft knee: "a 12 dB slope in the first
  octave above the cutoff frequency, and an 18 dB slope above that", so calling it a
  plain 18 dB/oct filter "is, to some extent, wrong" [SOS-VCS3]; the 1974 revision went
  to 24 dB and many players preferred the earlier one.
- **Resonance ("Response").** Raising it "significantly depresses the low frequency
  gain", which is why EMS described the filter as a mix of low-pass and band-pass
  [SOS-VCS3]: the diode ladder's bass loss is larger than the Moog's because it needs
  k about 18 for oscillation. The resonance is weak and broad until near the top and
  then "noisy, uncertain" near self-oscillation; sweeping self-oscillation "changes the
  timbre and lowers the pitch as resonance rises" [SOS-VCS3], which is the per-stage
  diode saturation detuning the coupled poles as the amplitude grows (exactly the
  effect `kStageHeadroom = 30` was chosen to suppress).
- **Overdrive.** "With zero resonance, it still has a slightly nasal character, and
  it distorts the signal significantly" [SOS-VCS3]: the Synthi's input stage and the
  diodes themselves distort the whole signal, not only the resonance. This is the
  "overdrive and rough screaming resonance" the user hears on their AKS.

### 2.3 Korg MS-20 (Korg35, then OTA)

- **Two revisions, two placements.** Stinchcombe's SPICE study [St06]: the early
  Korg35 filter has a single back-to-back diode pair "in the main gain element of the
  forward path", so "no matter where we are in the spectrum ... as the signal
  magnitude is increased the gain drops" - it distorts everything (the manual: "The
  VCF will over-drive/distort in all modes"). The later OTA filter has strings of three
  diodes in the *feedback* gain element: "the only region affected by the increasing
  DC offset is that around the cut-off frequency (the 'corner')"; the Korg35 limiter
  has a gain of about 58 before the diodes conduct, the OTA version only 4, so the
  early one is the harsher.
- **Asymmetry.** The Korg35's resonance "is asymmetrical, being stronger for the
  negative half of the signal than for the positive half"; the measured ringing is
  "about 1.7 kHz" on the positive half and "around 2 kHz" on the negative [St06]: the
  signal modulates both cutoff and resonance within a cycle. That is the source of the
  even harmonics and of the "screaming" ring.
- **Input overrides the resonance.** "At low drive settings, the filter is mostly
  linear and has a clean resonance. When increasing the drive level, the sound starts
  to 'break up' ... At even higher drive level, the incoming signal starts to take over
  and pushes the resonance away" [KS20]; [PEB19] measures the same damping.
- **Against the Moog.** 12 dB/oct (two cascaded one-poles, k = 2 for oscillation), so
  the slope is gentler, the peak broader, the clipping hard and asymmetric, and the
  oscillation a clipped tone rather than a sine.

### 2.4 What this means for the three models here

The shipped CLIP is the *linear* OTA-revision MS-20 with a soft clipper: at BASS 1 it
is the SVF plus a resonance clipper that barely conducts at drum levels. The shipped
DIODE suppresses the two things that make a Synthi a Synthi (stage-diode detune and
input overdrive) to meet the tuning bar. The shipped ladder has the Moog topology but
its saturation knee sits above full scale and its poles cannot move, so it behaves as
a linear 4-pole with a damped peak. The models are alike because they were made alike.

## 3. Numeric character targets per model

All at FREQ 1000 unless stated, LP, BASS 1, measured with the harness method of
section 1 (small signal 0.001; drum levels -12 / -6 / 0 dBFS; the +3.4 dBFS snare level
where a bar says so). "Prominence" is peak at FREQ minus passband at FREQ / 10. The
RES law targets assume the knob range 0.5...20 with RES 20 self-oscillating on every
model and the oscillation starting between RES 16 and 17.5.

### 3.1 LADDER (native slope 24)

*Superseded in part by `2026-10-24-ladder-warmth-resonance-design.md`: the "H2 below -60 dB" passband target no longer holds (the stage outputs are asymmetric by design, H2 about -33 dB) and the frozen ring pitch is replaced by the thermal sag (+3.7 cents early, settling in about a second).*

| Target | Bar | Shipped |
|---|---|---|
| Passband compression at 100 Hz, 0 dBFS | -0.7...-2.0 dB (and -1.5...-4.5 at +3.4) | -0.34 / -0.94 |
| Passband THD at 0 dBFS | 3...8 %, H3-led, H2 below -60 dB | 1.9 % |
| Level-dependent cutoff: frequency of the response maximum at RES 5, 0 dBFS against small signal | moves down 0.3...0.8 octave | 0 (fixed poles) |
| Prominence, small signal, RES 5 / 10 / 15 | +4...+7 / +8...+12 / +18...+24 dB | +13.9 / +19.9 / +32.7 |
| Prominence at 0 dBFS, RES 10 | -6...0 dB (the ring sits inside the body) | -3.6 |
| Peak at FREQ re input, small signal, RES 15 | at most +22 dB (no (1 + k) lift of the ring) | +32.8 |
| Oscillation start | RES 16...17.5 | 17.0 |
| RES 20: level / pitch / H3 | -12...-5 dBFS / 5 cents to 2 kHz, 15 above / below -40 dB | -10.5 / +1.2 / -52 |
| Oscillation damped by input: RES 20 oscillation RMS with a 0 dBFS sine at FREQ / 4 present, re the undriven level | -6 dB or more | not measured |
| BASS 1 passband at FREQ / 10 | within 1 dB of RES 0.5 for RES up to 16 | 0.04 |
| BASS 1 trough under the peak (0.25...0.7 FREQ), RES 10 | allowed -1...-5 dB | +0.5...+5.8 (hump) |
| BASS 0 passband loss | -8 dB at most at any RES, monotonic | -13.1 at RES 10 |
| Distinctness against SVF 24 (same knobs, small signal, RES 5) | at least 2 dB apart at 0.7 FREQ and at 2 FREQ | +1.4 / +6.6 |
| Saw test (section 1.7) centroid at 0 dBFS against SVF 24 | at least 25 % lower | 32 % lower |

### 3.2 SCREAM CLIP (native slope 12)

| Target | Bar | Shipped |
|---|---|---|
| Passband THD at 0 dBFS (forward-path distortion, "all modes") | 3...8 %, H2 above -35 dB | 3.1 %, H2 -62 dB |
| Prominence at 0 dBFS, RES 10 | -2...+4 dB (break-up region) | +4.0 |
| Peak at FREQ, 0 dBFS, RES 10: H2 / H3 re H1 | above -30 / -30 dB | -26.8 / -26.7 |
| Oscillation start | RES 16...17.5 | 17.0 |
| RES 20: level / pitch / H2 / H3 | -10...-4 dBFS / 10 cents to 2 kHz / above -30 / above -30 dB | -7.5 / -0.1 / -31 / -33 |
| Oscillation pushed away by input: RES 20 with a 0 dBFS sine at FREQ / 4 present | -10 dB or more | not measured |
| Small-signal shape against SVF 12, RES 5 | within 1 dB (it is a 2-pole; the character is nonlinear) | 0.0 |
| BASS 0 passband loss | -4...-8 dB at RES 10 (already inside) | -4.1 |

### 3.3 SCREAM DIODE (native slope 24)

| Target | Bar | Shipped |
|---|---|---|
| Passband THD at 0 dBFS (input stage) | 2...6 %, H3-led | 0.52 % |
| Prominence, small signal, RES 5 / 10 / 15 | +2...+5 / +6...+10 / +16...+24 dB (weak until the top) | +13.9 / +19.9 / +31.9 |
| Prominence at 0 dBFS, RES 10 | -12...-4 dB (input overrides the resonance) | -7.9 |
| Slope near the corner | 1.2 FREQ at least 2 dB above LAD 24, 4 FREQ at least 3 dB above | +0.3 / +3.6 |
| Oscillation start | RES 16...17.5 | 17.0 |
| RES 20: level / pitch / H3 | -10...-4 dBFS / 10 cents to 2 kHz, 25 above (trimmed) / above -32 dB | -10.7 / -4.9 / -35 |
| Pitch pulled flat by input: RES 20 oscillation pitch with a -6 dBFS sine at FREQ / 4 present | -5...-40 cents (the Synthi's "uncertain" pitch, bounded) | about 0 |
| BASS 0 passband loss | -8 dB at most at any RES, monotonic | -24.8 at RES 10 |
| CLIP -> DIODE level step at BASS 0, RES 10, 100 Hz | at most 5 dB | 20.7 |

### 3.4 Cross-model distinctness

Same knobs (LP, FREQ 1000, RES 5, BASS 1, DRIVE 0), 55 Hz saw at 0 dBFS: the three
24 dB models (SVF 24, LAD 24, DIO 24) and the three 12 dB models pairwise differ in
spectral centroid by at least 20 % and in harmonic levels (RMS over harmonics 1...48)
by at least 3 dB. Shipped: LAD 24 / CLIP 24 / DIO 24 centroids 133 / 141 / 139 Hz.

### 3.5 Proposed RES laws

One k per engine (no per-type curves; output gains normalise HP / BP / NOTCH levels
as clarification 5 of the ladder spec allows). With t = RES / 16.5 clamped to 1 and
kOsc the engine's oscillation point:

| Model | Law to RES 16.5 | 16.5...20 | k at RES 2 / 5 / 10 / 15 | Small-signal prominence at RES 5 / 10 / 15 |
|---|---|---|---|---|
| LADDER | k = 4 t^0.8 | quadratic to 5 (as now) | 0.74 / 1.54 / 2.68 / 3.70 | +4.1 / +9.6 / +23 dB |
| CLIP | k = 2.667 t | quadratic to 1.12 kOsc (as now) | 0.32 / 0.81 / 1.62 / 2.42 | +3.0 / +7.6 / +18 dB (Q = sqrt(1 + beta k) / (2 - (1 - beta) k)) |
| DIODE | k = 18.39 t^0.6 | quadratic to 3 kOsc (as now) | 5.2 / 9.0 / 13.6 / 17.4 | +2.7 / +6.9 / +20 dB ((1 + k) / (K0 - k) re passband 1) |

Each law reaches kOsc at RES 16.5 and keeps "RES 20 self-oscillates"; the exponents
spread the peak over the knob (the Minimoog's Emphasis pot is roughly linear in
feedback, which is p = 1; p = 0.8 lifts the low end of the knob a little so the SVF's
default RES 2 is not flat on the ladder). The SVF keeps its law (old sessions). The
defaults in section 3.1...3.3 assume these laws; if the user wants RES 10 hotter, raise
p toward 0.6, the prominence then reads about +13 dB at RES 10 on the ladder.

## 4. Options

Variant numbers come from a scratch copy of the C++ with one constant or one form
changed; nothing else was touched. "Make-up" means a gain applied only above the
oscillation point (the existing `oscTrim` form, 1 below kOsc), so it never changes the
passband or the kick bars.

### 4.1 LADDER

**Option L1: hotter stages, same form (lower `kHeadroom`).** Measured LP 24, BASS 1:

| kHeadroom | passband at 0 / +3.4 dBFS | THD at 0 dBFS | prominence RES 10 at -12 / 0 dBFS | RES 20 level | kick peak (100 Hz, RES 10) | saw centroid at 0 dBFS |
|---|---|---|---|---|---|---|
| 2.75 (shipped) | -0.34 / -0.94 dB | 1.9 % | +6.1 / -3.6 dB | -10.5 dBFS | 0.91 | 133 Hz |
| 1.75 | -0.97 / -2.64 | 5.4 % | +3.1 / -6.7 | -14.4 | 0.65 | 107 |
| 1.0 | -3.68 / -6.60 | 17.5 % | -1.0 / -8.7 | -19.3 | 0.42 | 86 |
| 0.5 | -9.05 / -12.4 | 32 % | -5.9 / -9.3 | -25.3 | 0.23 | 73 |

1.75 lands in the section 3.1 bars for compression and THD; 1.0 is Model-D-at-mixer-8
territory and should be the DRIVE 1 end, not the default. Pitch is unchanged (+1.2
cents at every H: the poles do not move). Costs: the oscillation level falls with H
(20 log(H / 2.75)), so a make-up of +4 dB at RES 20 (ramped from kOsc) is needed to
stay in the window, or the ladder's window is widened to -16...-5 dBFS; the stage tanh
costs nothing extra. No level-dependent cutoff, so it meets only part of 3.1.

**Option L2: Huovilainen form (output-side saturation, poles move with level).** The
stage becomes y' = wc (tanh(in / H) - tanh(y / H)) and the fixed-pivot solve takes a
per-stage pole gain g sig_y (one extra tanh(x)/x per stage, evaluated after the solve
and carried to the next sample). Measured LP 24, BASS 1:

| Variant | passband at 0 dBFS | THD at 0 dBFS | shape at RES 5, 0 dBFS (0.5 / 0.7 / 1.0 FREQ) | prominence RES 10 at -12 / 0 | RES 20 level / pitch | kick peak | ns per stereo frame |
|---|---|---|---|---|---|---|---|
| shipped | -0.34 | 1.9 % | +1.4 / +0.2 / -4.0 | +6.1 / -3.6 | -10.5 / +1.2 c | 0.91 | 350 |
| OT, H 2.75 | -0.04 | 0.41 % | +3.1 / +1.9 / -3.3 | +6.8 / -3.2 | -7.8 / -71 c | 1.16 | about 490 |
| OT, H 1.0 | -0.06 | 6.4 % | +0.4 / -3.2 / -6.6 (max at 0.25 FREQ) | -0.3 / -11.6 | -16.6 / -71 c | 0.56 | 494 |

The output tanh is what moves the cutoff: at 0 dBFS the response maximum at RES 5
moves from FREQ to about 0.5 FREQ (H 2.75) or 0.25 FREQ (H 1.0), the Moog "closes when
hit" trait, and the passband stays within 0.1 dB because the input and output
saturations cancel in the passband (tanh(x) - tanh(y) with y about x). The costs are
real: (a) the self-oscillation detunes with its own amplitude, -8.6 / -18.5 / -44 / -71
cents at RES 17.5 / 18 / 19 / 20 at every FREQ (110, 440, 1760 Hz within 3 cents of each
other), so a pitch trim that is a function of k (as `clipG` / `diodeG` do, fitted to
this curve rather than linear) brings the undriven oscillation back inside 5 cents,
while a loud hit still bends it, as hardware does; (b) +40 % ladder tick (4 extra libm
tanh; the DIODE's rational `softXdX` on the output pivots would cut most of it);
(c) with H 1.0 the oscillation level needs +5 dB make-up.

A middle form, output tanh on stages 1 and 2 only (Oyama: the earlier stages carry
the harmonic behaviour), was not measured; expect about half the cutoff motion for
+20 % tick.

**Option L3: level reference instead of headroom.** Keep H 2.75 and scale the ladder's
input by 2.75 / H_target before the loop and the output by its inverse. This is
algebraically L1 (tanh(x / H) H = (1 / a) tanh(a x) with a = 1 / H) and buys nothing
except that DRIVE could move `a` (a "mixer into the ladder" DRIVE, the Minimoog
behaviour), which L1 and L2 can also do by making H a function of DRIVE:
H = 2.75 at DRIVE 0 down to 1.0 at DRIVE 1, ramped like the drive constants. This is
how to make the Model D (driven) and the 904A (clean) both reachable (2.1).

**BASS, three options (any ladder option needs one):**

- *B1, shelf-BASS (measured).* Replace x (1 + BASS k) by x + BASS k LP1(x) with a
  one-pole at FREQ / 4 (tracking g): the low passband is restored, the peak is not
  lifted. LP 24 small signal, shelf at FREQ / 4, dB at 0.1 / 0.25 / 0.5 / 0.7 / 0.85 /
  1.0 / 2.0 FREQ: RES 5: -0.5 / -2.2 / -3.5 / -1.5 / +3.8 / +4.8 / -26.4; RES 10: -0.5 /
  -2.2 / -3.7 / -2.1 / +2.7 / +10.4 / -26.2 (shipped RES 10: +0.1 / +0.5 / +2.4 / +5.8 /
  +11.6 / +20.0 / -14.6). With the shelf at FREQ / 2.5: RES 10 -0.2 / -0.8 / -1.3 / +0.4
  / +5.2 / +12.8. So the peak re input drops 7...10 dB, a Moog-like 1...4 dB trough
  appears under it, and FREQ / 10 holds within 0.5 dB. The shelf is outside the loop:
  tuning, oscillation level and the kick bars are untouched. One one-pole per side.
  (The same shelf on DIODE at RES 10: -0.5 / -2.4 / -4.4 / -3.2 / +1.6 / +8.1 / -30.0.)
- *B2, feedback high-pass at a fixed low corner* (Minimoog AC coupling, Vital's 20 Hz):
  authentic, restores DC gain below the corner only, kills resonance at low FREQ. The
  builder's analysis of a FREQ-tracking variant stands (tuning and k couple to BASS); a
  fixed 40...60 Hz corner avoids most of that but makes a kick at FREQ 60...100 lose
  its resonance, which is the one place this drum machine wants it. Not recommended as
  the default; could be the BASS 0 end.
- *B3, floor the BASS 0 loss.* boost = 1 + k (b0 + (1 - b0) BASS), with b0 set per
  model so that the loss at kOsc is -8 dB: loss = (1 + b0 k) / (1 + k); ladder
  b0 = 0.25 (k = 4), DIODE b0 = 0.37 (k = 18.4), CLIP 0 (already -4 dB). BASS 0 then
  reads -8 dB at the oscillation point on every model (vintage thinning that is still
  usable), and the CLIP -> DIODE step at BASS 0 becomes 4 dB. Combine with B1: the
  shelf carries BASS, the floor carries the BASS 0 end.

**Recommendation for the ladder:** L2 on all four stages with H 1.75 (or L1 at 1.75 if
the CPU margin after SCREAM's additions is wanted elsewhere), H tied to DRIVE
(2.75 -> 1.0), B1 + B3, the section 3.5 law, RES-20 make-up and a fitted pitch trim.
Expected numbers (interpolating L1 1.75 and OT 1.0): passband -1 dB at 0 dBFS, THD
about 5 %, response maximum down about half an octave at 0 dBFS, prominence at RES
10 about +10 dB small / -5 dB at 0 dBFS, ring at RES 15 about +20 dB re input.

### 4.2 SCREAM CLIP

**Option C1: hotter clipper only (measured, knees 1.0 / 1.5 instead of 2.5 / 3.75).**
CLIP 12 at RES 10: prominence at -12 / 0 dBFS +6.0 / +0.2 dB (shipped +10.3 / +4.0);
passband THD at 0 dBFS 6.8 % with H2 about -31 dB re H1 at the peak; RES 20 level
-15.5 dBFS (needs +8 dB make-up), pitch -0.1 cents; kick peak 0.88 (shipped 1.39); saw
centroid 135 Hz (shipped 164). Harder and more asymmetric, cheap, but the passband is
still the SVF below the knee.

**Option C2: Korg35 forward-path saturator (not measured).** An asymmetric tanh with
headroom about 1.5...2 on the Sallen-Key input (after the DRIVE stage, before the
loop) so the whole signal distorts ("over-drive/distort in all modes"), plus C1's
knees at about 1.25 / 1.9 (a 1.5 : 1 asymmetry, as now). Stinchcombe's two revisions
suggest exactly these two knobs: forward-path diodes for all-frequency grit, feedback
diodes for the clipped corner. One more tanh per tick (about +15 % on 265 ns).
Oscillation pitch is unaffected (the SK's clipper changes damping only); the
oscillation level needs the C1 make-up. Expected: passband THD 4...7 %, H2 -30...-35
dB, prominence at 0 dBFS near 0 dB, a clipped scream at RES 20.

**Option C3: CLIP 24 as two clipping sections.** Today CLIP 24 is the SK into a clean
Q 0.707 section. Making the second section the same clipping SK (resonance split as
the SVF 24 does) would make CLIP 24 less of a copy of SVF 24, at the cost of a second
clipper per side and a new 24 dB seed mapping. Lower priority than C2.

### 4.3 SCREAM DIODE

**Option D1: hotter loop saturator only (measured, `kLoopHeadroom` 6 -> 1.5).**
DIODE 24 at RES 10: prominence at -12 / 0 dBFS -7.9 / -19.5 dB (shipped +2.7 / -7.9);
passband THD at 0 dBFS 1.3 % (0.5 at RES 10 on the shipped); RES 20 level -22.8 dBFS
(needs +12 dB make-up), pitch +0.7 cents; kick peak 0.28 (shipped 0.81). The input
overrides the resonance completely at full scale, the MS-20 / Synthi trait, but the
passband hardly distorts (the loop saturator sees x (1 + k) - k y4, which is about x in
the passband) and the kick is 10 dB quieter than on the other models: too far.

**Option D2: hotter stage diodes only (measured, `kStageHeadroom` 30 -> 6).** Passband
THD at 0 dBFS 0.52 % (unchanged: in the passband the stages see small differences);
prominence at -12 / 0 dBFS +1.7 / -8.9 (shipped +2.7 / -7.9); RES 20 level -10.5 dBFS
but pitch -131 cents at 440 Hz and -114 at 1760 (shipped -4.9 / -3.6), with the
amplitude-dependence the Synthi is known for. A fixed trim at kOsc...kTop recovers
the undriven pitch; hits then bend it. At headroom 12...15 the detune is -16 cents
(`FILTERS.md`), a cheaper compromise.

**Option D3: input saturator plus moderate stage diodes (not measured).** Put the
VCS3's input overdrive where it is in the circuit: a tanh with headroom about 1.5 on x
before the loop sum (after DRIVE), so the passband distorts at drum levels (expected
THD 3...6 % at 0 dBFS, H3-led), with `kStageHeadroom` 12 and a fitted pitch trim, and
`kLoopHeadroom` 3 with +6 dB make-up so the scream still screams and the input damps
it by about 10 dB at full scale. One more tanh per tick (float, about +12 % on 323 ns).
Combine with B1 + B3 (the -8 dB floor is what fixes the user's CLIP -> DIODE drop)
and the t^0.6 law of 3.5 so the resonance stays weak until the top, as on the Synthi.

**Recommendation for SCREAM:** C2 for CLIP, D3 for DIODE, B3 on both, B1 on DIODE.

### 4.4 The k-ramp corner (TYPE + SLOPE tick)

Three ways, in order of preference:

1. **One k per engine.** With the native laws of 3.5 the per-type `feelK` curves have
   no reason to exist (they only matched the SVF's peak per type). `ladderFeedback`,
   `screamFeedback` lose their type and slope arguments; HP / BP / NOTCH levels are set
   by output gains (`ladderGain` already carries BP and HP gains). A TYPE or SLOPE
   change then changes no k, so there is no ramp and no corner; `FILTERS.md` records
   1.73x / 2.26x for this case against the 3x bar. The `ladderBitIdentity`, `clipPin`
   and `diodePin` move anyway with the new sound.
2. **Raised-cosine k ramp on tap changes.** Keep per-type k but, when `t.tap != c.tap`,
   ramp k with `fadeShape` over `kEngineFade` samples (store `kFrom`, `kTo`, `kLeft`
   per engine in `FilterChannel`; the per-block linear ramp stays for RES knob moves).
   No corner at either end; a RES change during the ramp retargets from the current k.
   More state, same per-sample cost.
3. **k per fade entry** (the TODO's suggestion) is not possible with one engine
   instance per channel: two taps of one engine cannot run at two k's at once. It
   would need a second ladder instance during fades (CPU: the switching bench is the
   tight case, 20.5...21.6 %).

Take 1; it is the fix that costs nothing and simplifies the code.

### 4.5 CPU

Harness, one channel, LP, RES 5, DRIVE 0.5, FREQ ramping, ns per stereo frame. One
channel at 350 ns per frame is 1.5 % of the 11.61 ms budget per 512-frame block, so the
bench's 7 channels cost about 10.8 %, consistent with "all ladders" 14.1 % mean against
9.8 % for the SVF:

| Engine | shipped | with the option |
|---|---|---|
| SVF 12 / 24 | 183 / 235 | unchanged |
| LAD 12 / 24 | 350 / 350 | L1 350; L2 (4 output tanh, libm) 494; L2 with rational pivots about 400 (estimate) |
| CLIP 12 / 24 | 265 / 278 | C2 about 300 (one float tanh) |
| DIO 12 / 24 | 323 / 324 | D3 about 360 (one float tanh) |

"All ladders" would go from 19.2 % max to about 23 % with libm L2 and about 21 % with
rational pivots; "ladders switching" (19.1...20.6 %) similarly. "All screams" and
"screams switching" (21.6 % max) gain about 1 point. Everything stays under the 25 %
gate, but the bench's single-block spikes (26.7 % once on "all ladders") mean the p99
should be the number to watch; a p99 gate was already suggested in `FILTERS.md`.
Oversampling stays at 2x: the alias products of the hotter saturators are low-passed
by the stages after them (ladder) or by the 4-pole after the input stage (DIODE); the
CLIP forward saturator is the exposed one, and its `aliasFloor` test (12 kHz, DRIVE 1,
-45 dB bar) must be re-run with it; 4x is not needed on the evidence here.

## 5. Defaults: SLOPE and MODEL

Yes: SLOPE should follow the model's native slope when MODEL or VOICE changes,
LADDER -> 24, SCREAM DIODE -> 24, SCREAM CLIP -> 12, SVF -> unchanged (12 is its
history). Reasons: 1.2 shows the 12 dB taps of the ladder and the diode ladder are the
least characteristic outputs those circuits have, and the user's first impression of
"LADDER" today is the p2 tap matched to the SVF 12. Mechanism, with the shared SLOPE
control kept: in the Swift UI state, a MODEL or VOICE change writes the native slope
into `filterSlope` (one shot; the user can change SLOPE afterwards, and that choice
persists in the preset like today, since the file stores the slope explicitly). No
new state, no per-model slope memory, old files unchanged (they are SVF). The master
view uses the same state. The C++ needs nothing. A tooltip line on SLOPE ("12 / 24 dB;
LADDER and DIODE are natively 24, CLIP 12") makes the jump explicable.

## 6. Recommendation

1. **Give each engine one native RES law** (3.5) and drop the per-type k curves and
   the SVF match (user ruling: own character, switching may change level). This fixes
   the whistle at RES 15 (peak +20...+23 dB instead of +33), spreads the knob, and
   removes the TYPE + SLOPE k-ramp corner outright (4.4, way 1).
2. **Ladder:** Huovilainen output-side saturation (L2) with `kHeadroom` 1.75, H tied
   to DRIVE down to 1.0, a fitted k-dependent pitch trim and a RES-20 make-up gain.
   This gives passband compression and odd harmonics at drum levels, a cutoff that
   closes about half an octave on a full-scale hit, and a ring that is damped by the
   body it rides on. Rational tanh for the output pivots if the bench asks for it.
3. **BASS:** shelf-BASS (B1) at FREQ / 4 on LADDER and DIODE instead of the full-band
   input boost, plus a BASS 0 loss floor of -8 dB at the oscillation point on every
   model (B3). The kick keeps its weight, the ring stops being lifted by (1 + k), a
   Moog-like trough appears under the peak, and the CLIP -> DIODE drop at BASS 0 falls
   from 20.7 dB to about 4 dB.
4. **SCREAM:** CLIP gets a Korg35-style forward-path asymmetric saturator and hotter
   feedback knees (C2); DIODE gets a VCS3-style input saturator, stage diodes at
   headroom about 12 with a pitch trim, and a hotter loop saturator with make-up (D3).
5. **Defaults:** SLOPE snaps to the native slope on MODEL / VOICE changes (section 5).
6. **Tests:** replace the SVF-match tests (`ladderPeakMatchesSVF`,
   `ladderTypesMatchSVFAtFreq`, the scream equivalents and the RES 0.707 level-match
   points) with the section 3 character bars, add the input-damping and
   pitch-pull measurements, keep the hard bars (kick bounds, finite, zero allocation,
   switch curvature, old-session pins), re-record `ladderBitIdentity`, `clipPin`,
   `diodePin`, and keep `bitIdentity` and `driveZeroPinned` untouched (the SVF path
   does not change).
7. **Order of work:** laws and one-k refactor first (cheap, measurable, fixes two
   complaints), then the ladder saturation, then BASS, then SCREAM; a listening check
   after each step against the user's Minimoog / Synthi references, because the
   headroom and shelf corner (1.75, FREQ / 4) are measured starting points, not fitted
   to hardware.

Concerns: the output-side saturation makes the ladder's self-oscillation pitch
amplitude-dependent (a trim covers the undriven case; a hit bends it, as hardware
does, but the 5-cent test bar must then be read on the undriven tail); the hotter
saturators lower every self-oscillation level and need the make-up gains, which the
kick and resonance-bound tests must re-check at DRIVE 1; the CPU margin on "all
ladders" shrinks from about 6 to about 2...4 points with libm tanh on the output
pivots; and the SVF keeps its law, so a MODEL switch at the same RES will now change
level and resonance, which is the ruling but will need a line in the UI docs.

## References

Measured here: scratch harness over `Sources/GroovyDSP` (Filter, Ladder, Scream), and
scratch variants of `Ladder.h` (`kHeadroom`, output-side tanh) and `Scream.h`
(`kHeadPos` / `kHeadNeg`, `kLoopHeadroom`, `kStageHeadroom`).

- [Hu04] A. Huovilainen, "Non-linear digital implementation of the Moog ladder
  filter", DAFx-04. https://dafx.de/paper-archive/2004/P_061.PDF (quotes: "the 'warmth'
  is determined by the input amplitude"; tanh(V / 2 Vt) differential pair; five tanh
  per sample; half-sample delay and 2x oversampling for the resonance tuning).
- [SS96] T. Stilson, J. O. Smith, "Analyzing the Moog VCF with considerations for
  digital implementation", ICMC 1996. https://ccrma.stanford.edu/~stilti/papers/moogvcf.pdf
- [Za20] V. Zavalishin, "The Art of VA Filter Design", rev. 2.1.2 (5.1 ladder DC gain,
  5.4 compensation, 5.8 Sallen-Key, 5.10 diode ladder, 6.3 loop saturation).
  https://www.discodsp.net/VAFilterDesign_2.1.2.pdf
- [DV14] S. D'Angelo, V. Valimaki, "Generalized Moog ladder filter", parts I and II,
  IEEE/ACM TASLP 22(12), 2014.
- [Oy26] H. Oyama, "Quantifying nonlinear behavior in digital Moog ladder filters:
  cross-implementation comparison and common-core ablation", DAFx-26.
  https://www.dafx.de/paper-archive/2026/papers/DAFx26_paper_29.pdf (SPICE reference;
  boundary-only saturation loses self-oscillation sustain and the cutoff shift, quoted
  as 427 cents in `2026-10-17-filter-research.md`; earlier-stage nonlinearities
  preserve the harmonic behaviour).
- [St06] T. E. Stinchcombe, "A study of the Korg MS10 & MS20 filters", 2006.
  http://www.timstinchcombe.co.uk/synth/MS20_study.pdf (sections 4 and 5: asymmetric
  ringing 1.7 / 2 kHz; forward-path diodes distort all frequencies, feedback diodes
  only the corner; limiter gains 58 and 4).
- [PEB19] J. D. Parker, F. Esqueda, A. Bergner, "Modelling of nonlinear state-space
  systems using a deep neural network", DAFx-19 (MS-20 rev. 2; self-oscillation damped
  by input level). https://dafx.de/paper-archive/2019/DAFx2019_paper_42.pdf
- [CF08] M. Civolani, F. Fontana, "A nonlinear digital model of the EMS VCS3
  voltage-controlled filter", DAFx-08; [FC10] F. Fontana, M. Civolani, IEEE TASLP 18(4),
  2010. https://dafx.de/paper-archive/details/y9N6dG2Rw_L1-hVzFviCrw
- [E490] Synthesis Technology E490 manual (904A-derived ladder): "the output amplitude
  drops as resonance rises, and resonance drops as amplitude rises"; self-resonance
  from about 72 Hz, tracks sharp above about 400 Hz; distortion switch adds 2x gain;
  input attenuators set so two inputs at noon do not overdrive.
  https://synthtech.com/docs/E490_manual.pdf
- [SOS-AJH] Sound On Sound, AJH Synth MiniMod Transistor Ladder Filter review
  ("the reduction of emphasis at low frequencies is an important factor in the
  Minimoog's bass sounds"; AJH self-oscillation "stronger" than the Minimoog's).
  https://www.soundonsound.com/reviews/ajh-synth-minimod-transistor-ladder-filter
- [MG-AJH] ModularGrid, AJH MiniMod Transistor Ladder Filter (overdrive jumper).
  https://modulargrid.net/e/modules/view/4798
- [MG-Modcan] ModularGrid, Modcan 904A Lowpass 44A (matched 2N3392 pairs, 1 V/oct
  tracking of self-oscillation). https://modulargrid.net/c/modcan-904a-lowpass-44a
- [Moog-forum] Moog Music forum threads on the Model D Emphasis threshold
  (self-oscillation at 7...8; calibration "just barely self-oscillating" at 7.5).
  https://forum.moogmusic.com/viewtopic.php?p=192187
- [SOS-VCS3] Sound On Sound, EMS VCS3 Retrozone and XILS-3 review (12 dB first octave
  then 18 dB; "Response" depresses low-frequency gain; nasal at zero resonance,
  distorts significantly; noisy and uncertain near self-oscillation; pitch lowers as
  resonance rises; 1974 change to 24 dB).
  https://www.soundonsound.com/reviews/ems-vcs3-retrozone ,
  https://www.soundonsound.com/reviews/xils-lab-xils-3
- [KS20] Kassutronics KS-20 filter notes (MS-20 clone: nonlinear resonance path;
  "the incoming signal starts to take over and pushes the resonance away").
  https://modulargrid.net/e/kassutronics-ks-20-filter
- [MI20] Mutable Instruments Ripples (OTA reference, resonance "overdrive" above 5 V).
  https://pichenettes.github.io/mutable-instruments-documentation/modules/ripples_2020/
