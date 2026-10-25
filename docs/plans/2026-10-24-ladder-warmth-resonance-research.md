# Ladder warmth and resonance character at RES 15-20: research

Date: 2026-10-24
Status: research, not approved. Nothing in `Sources/` or `Tests/` was changed. Every
number below was measured on the branch's C++ (`feat/audio-thread-safety` at `fe02fa6`)
with a throwaway harness compiled against a scratch copy of `Sources/GroovyDSP`, and on
variants of that copy with one or more constants or expressions changed. The harness,
the copies, the measurement scripts and the rendered A/B files are in the session
scratchpad (paths in section 8); none of it is in the repo. Nobody has listened to
anything described here.

Related: `docs/plans/2026-10-21-ladder-fatness-diode-top-research.md` and `-design.md`
(the previous round), `docs/plans/2026-10-19-filter-character-research.md` (hardware
background), `docs/plans/2026-10-18-ladder-filter-design.md`, `docs/engines/FILTERS.md`.

## 0. Summary

**The complaint.** After the ladder weight round and the DIODE top stage the user says:
"a bit of improvement but still I am not happy. With the resonance between 15 and 20 both
SVF and Ladder sound extremely similar. I am missing the warmth in the Ladder filter."

**Diagnosis (measured, section 2).** Between RES 15 and 20 the two filters are, to the
ear's resolution, the same device: a near-sinusoidal resonator at FREQ on a flat passband,
whose ring is limited by a tanh to the same level. Concretely, at RES 15 the LADDER 24
peak has Q 22.7 against the SVF 12's 24.7 and the SVF 24's 38.4; at RES 16 Q 68.5 against
35.1 / 60.6; the passband under the peak agrees within 1-2 dB (BASS 1 restores the Moog's
1 / (1 + k) loss by design); the RES 20 self-oscillation sits at -12.4 dBFS against the
SVF's -11.7, is a pure sine on both (H2 below -150 dB, H3 -51 against -62 dB), and is in
tune within 1 cent on both. On a 130 BPM kick loop at LP FREQ 150 the ring level just
before the next kick is identical to within 0.2 dB at every RES from 15 to 17 (-25 dBFS)
and within 0.5 dB at RES 20 (-12 dBFS), and the 10 ms envelopes are the same from 150 ms
after each hit onward. What is left of the ladder's own behaviour is second-order: the
kick's peak is 0.78 instead of 2.0-2.2 (the ladder compresses the resonant overshoot, the
SVF adds +6 dB), its first 10 ms are 6-8 dB softer, it is 4-5 dB quieter overall, its ring
is quenched by a 0 dBFS tone where the SVF's survives (-157 against -50 dBFS), and its
ring pitch bends up to -10 cents only during the loud peak. None of that reads as warmth;
it reads as "the SVF, quieter and softer". Two further facts matter: (a) at FREQ 150 the
ladder at RES 17 is *not* an oscillator on real material (from silence it reaches only
-82 dBFS after 4 s; at 1 kHz -31 dBFS after 2 s), so the whole 15-18 range is a linear
high-Q ring on both filters; and (b) the stage saturation that every round has relied on
for "warmth" cannot produce audible harmonics on a kick or bass through an LP at 100-300
Hz, because the harmonics it makes are odd and sit above FREQ, where the ladder's own 24
dB slope removes them: a hot-stage variant (headroom 0.5) measured 29 % THD on a 0 dBFS
sine but only compression on the drums (kick peak 0.36, RMS -4 dB, 200-800 Hz content 40
dB under the body, bass harmonics *down* 3.6 dB). The ladder today has zero even-order
content (symmetric stages, H2 below -160 dB), exactly like the SVF.

**Why prior rounds fell short (section 3).** Each round made the ladder equal the SVF on
one more axis and verified it with a test bar: per-type peak match (Oct 18), one-k law
with the same prominence targets and oscillation window (Oct 19), BASS shelf restoring
the passband, a pitch trim removing the amplitude-dependent detune of the free ring, an
oscillation make-up pinning the ring at the SVF's level, then low-band parity within
-1.5...+2 dB of the SVF 24 (Oct 21). The one "warmth" lever every round pulled, hotter
in-loop tanh stages, is the one that physics denies on this material. The DIODE got the
dynamic behaviour (pump, swell, asymmetric clip) the user then liked; the ladder got none.

**Proposals (section 5, ranked).** (1) Asymmetric stage pairs (transistor mismatch):
even harmonics in the passband and on the ring (ring H2 -41 / -35 dB, passband H2 at 0
dBFS -28 / -23 dB for half / full strength), with the Moog's level-dependent bias shift
as a side effect; bars hold; +5 % ladder CPU with a Pade offset tanh; needs an 8 Hz
output high-pass for the ring's DC. (2) Envelope-coupled feedback, "breathing" resonance:
k ducks with the drive-stage envelope above RES 15 so each hit pushes the loop under its
oscillation point and the ring swells back over the beat; reuses the DIODE top's detector.
(3) A faster rise of k above RES 16.5 (t^0.6 instead of t^2): the ladder sings from RES
17 (-18.6 dBFS, onset 0.7 s at 150 Hz instead of never) where the SVF is still a linear
ring until 18.5; one line. (4) Thermal pitch sag: the ring's pitch falls 2-4 cents over
the first second after it blooms and recovers when quenched; zero CPU. (5) The measured
negatives: hotter stages and a "ladder-native DRIVE" (loop-input gain) give compression,
level loss and aliasing, not warmth, at LP FREQ 100-300. Two novel ideas: the breathing
resonance (2) and the thermal sag (4); a third, RES-dependent bass loss (the ring "eats"
the body, the Moog trait BASS 1 hides), is offered as a listening option only.

**Recommended first prototype (section 7).** (1) at half strength with the Pade pivot +
(3) + (2) at depth 0.12-0.15 + (4) at -4 cents with the static part re-trimmed, plus the
output high-pass. Measured as a combined variant: every hard bar holds (kick bound 0.71 /
0.75 at RES 20, held tone +0.03 / -1.21 dB, oscillation -12.4 dBFS, start RES 17.0, alias
-29.5 dB), ring H2 -41 dB, passband H2 -28 dB at 0 dBFS, the RES 17 ring sustains at -18.6
dBFS, the ring before the next kick at RES 18.5 rises from -22.3 to -15.2 dBFS, the RES 20
kick peak falls 1.00 -> 0.87 and the envelope after it shows the swell (-17 -16 -13 -13
-13 dBFS at 30 ms steps against -11 -13 -11 -12 -12). CPU in the harness +26 % on the
ladder channel as prototyped (+80 ns per stereo frame), of which the breathing's per-2x
recomputation is half; it must be brought to about +12 % (k per frame, detector gated
above RES 15) to keep "all ladders" under the 25 % gate.

## 1. Method

- Material: the shipped calibrated hits rendered through `gdsp_calibrate_seeded` /
  `gdsp_render_hit` with the engines' default params and seed 0x5EED (kick PitchSweepDrum,
  peak 1.00, RMS -11.8 dBFS over 1 s; snare DualOscNoise, peak 1.47; KarplusStrong bass at
  C2 65.4 Hz, peak 1.03, RMS -10.0), the tests' synthetic kick (150 -> 50 Hz) for the kick
  bound, sines, an impulse of 0.001 with the dither render subtracted (small-signal
  response), and a 130 BPM loop of 16 kicks followed by silence.
- Filter: `gdsp_filter_create` / `prime` / `process` in 512-frame blocks, mono in on both
  sides, left out. Engines SVF12 (the default), SVF24, LAD24 (what MODEL = LADDER gives).
  LP, BASS 1, DRIVE 0 unless named. FREQ 150 for kick and bass, 1000 for sines and snare.
- Measures: Hann DFT at exact frequencies (amplitude units), 10 ms RMS envelopes, ring
  pitch by zero crossings (steady) or by the spectral peak near FREQ (12 % window; the
  100 ms windows resolve 10 Hz, so a "0.0 cents" there means within 10 Hz, not within a
  cent), band energies 30-200 / 200-800 / 800-3000 Hz (dB re the dry hit's band, and
  absolute dBFS), 1/3-octave spectral distance from the SVF 24 (dS24), Q from the -3 dB
  width of the small-signal peak.
- CPU: wall time of 60 s of -20 dBFS noise through one channel at RES 20, best of three;
  the whole channel (halfband, drive, ladder) costs about 310 ns per stereo frame on this
  machine, the SVF 12 about 125.

## 2. Diagnosis: why SVF and LADDER converge at RES 15-20

### 2.1 Small-signal response: the same resonator

Impulse 0.001, LP, FREQ 1000, BASS 1, 2 s, dither subtracted. Q from the -3 dB width.

| RES | engine | peak Hz | peak dB | Q | 0.1 F | 0.5 F | 0.85 F | 2 F | 4 F |
|---|---|---|---|---|---|---|---|---|---|
| 14 | SVF12 | 999.5 | +25.7 | 19.0 | +0.1 | +2.5 | +11.0 | -9.6 | -23.6 |
| 14 | SVF24 | 999.5 | +26.3 | 28.6 | +0.1 | +2.2 | +9.3 | -21.9 | -47.8 |
| 14 | LAD24 | 972.0 | +21.1 | 17.7 | +1.5 | +1.7 | +9.1 | -19.3 | -41.7 |
| 15 | SVF12 | 999.5 | +28.0 | 24.7 | +0.1 | +2.5 | +11.1 | -9.6 | -23.6 |
| 15 | SVF24 | 999.5 | +28.9 | 38.4 | +0.1 | +2.2 | +9.3 | -21.9 | -47.8 |
| 15 | LAD24 | 978.0 | +23.2 | 22.7 | +1.5 | +1.7 | +8.8 | -19.1 | -41.6 |
| 16 | SVF12 | 1000.0 | +31.1 | 35.1 | +0.1 | +2.5 | +11.1 | -9.6 | -23.6 |
| 16 | SVF24 | 1000.0 | +32.8 | 60.6 | +0.1 | +2.2 | +9.3 | -21.9 | -47.8 |
| 16 | LAD24 | 993.0 | +32.9 | 68.5 | +1.5 | +1.6 | +8.1 | -18.8 | -41.4 |
| 16.5 | SVF12 | 1000.0 | +33.2 | 44.4 | | | | | |
| 16.5 | SVF24 | 1000.0 | +35.6 | 83.3 | | | | | |
| 16.5 | LAD24 | oscillates (k = 4): tail -84 dBFS after 2 s | | | | | | | |
| 17 | SVF12 | 1000.0 | +35.9 | 60.6 | | | | | |
| 17 | SVF24 | 1000.0 | +39.8 | 125 | | | | | |
| 17 | LAD24 | oscillates: tail -25 dBFS after 2 s | | | | | | | |

The RES law (research 3.5, kept by every round since) puts the three engines on the same
prominence targets, so from RES 14 up the ladder's peak has the SVF's Q and, from RES 16,
the SVF's height. The passband under the peak differs by 1-2 dB (the BASS 1 shelf holds
it) and the slope above FREQ differs (ladder 4 poles, SVF 12 two), which on a kick or
bass at FREQ 150 is 40 dB below the body and inaudible. There is no 15-20 range in which
the two *linear* filters differ by more than a dB where the material is.

### 2.2 Self-oscillation: the same sine, at the same level, starting at nearly the same knob

From silence, LP, BASS 1, 4 s; last 1 s analysed; onset = time to reach -30 dBFS.

| FREQ | RES | engine | level dBFS | pitch cents | H2 | H3 | onset s |
|---|---|---|---|---|---|---|---|
| 150 | 17 | SVF12 / SVF24 | -130 / -130 (none) | | | | |
| 150 | 17 | LAD24 | -82 (still rising, 10 dB/s) | | | | none in 4 s |
| 150 | 17.5 | LAD24 | -24.9 | -0.02 | -161 | -70 | 2.44 |
| 150 | 18.5 | SVF12 | -85 (rising) | | | | none in 4 s |
| 150 | 18.5 | SVF24 | -29.4 | -0.01 | -137 | -98 | 3.66 |
| 150 | 18.5 | LAD24 | -18.4 | -0.01 | -170 | -59 | 0.70 |
| 150 | 20 | SVF12 / SVF24 | -11.7 / -11.7 | +0.08 | -162 / -171 | -61.6 | 1.38 / 1.42 |
| 150 | 20 | LAD24 | -12.4 | +0.04 | -174 | -51.2 | 0.26 |
| 1000 | 17 | LAD24 | -31.0 | -0.01 | -154 | -82 | (-84 at 0.5 s, -50 at 1 s) |
| 1000 | 18.5 | SVF12 / SVF24 | -21.7 / -16.6 | +0.08 / +0.26 | | -82 / -72 | 1.68 / 0.55 |
| 1000 | 18.5 | LAD24 | -18.4 | -0.01 | -167 | -59 | 0.09 |
| 1000 | 20 | SVF12 / SVF24 | -11.7 | +0.78 | | -61.6 | 0.17 |
| 1000 | 20 | LAD24 | -12.4 | +0.04 | -176 | -51 | 0.03 |

Both are pure sines (no even harmonics at all; the ladder's H3 is 10 dB higher but still
-51 dB), both are in tune, both land at -12 dBFS at RES 20 (the make-up and the SVF's
`kNlDamp` were each set to that window). The ladder starts at 17 and the SVF at 18.5,
but at drum FREQs the ladder's growth rate between 17 and 18 is so small (10 dB/s at 150
Hz) that on a loop it behaves like a decaying ring, i.e. like the SVF. The two filters
reach the top of the knob as the same oscillator.

### 2.3 Resonance against input level: the ladder ducks harder, which the ear reads as "less"

Sine at FREQ / 4 (250 Hz) at FREQ 1000, LP, RES 20; ring = component near 1000 Hz in the
last second; IM = component at 750 Hz (H3 of the tone, lifted by the resonance's skirt).

| input dBFS | SVF12 ring | SVF24 ring | LAD24 ring | LAD24 ring pitch | SVF12 IM 750 | LAD24 IM 750 |
|---|---|---|---|---|---|---|
| -40 | -9.8 | -9.8 | -9.4 | 0 | -152 | -139 |
| -24 | -9.8 | -9.8 | -9.5 | 0 | -110 | -92 |
| -12 | -10.0 | -10.0 | -10.4 | -3.5 c | -74 | -56 |
| -6 | -10.9 | -10.9 | -14.8 | -10.4 c | -56 | -39 |
| 0 | -49.6 | -43.4 | -157 | (gone) | -39 | -17 |

At RES 18.5 the ladder's ring is gone at -6 dBFS input and the SVF 12's at -6 too (SVF 24
at 0). So both duck; the ladder ducks 4 dB more at -6 dBFS and completely at 0 dBFS, and
it bends the ring flat by a few cents while doing so. Its intermodulation of a loud tone
with the resonance is 17-22 dB stronger than the SVF's, but these products sit 30-45 dB
under the ring. These are the ladder's genuine traits today; they are small and they live
only in the top 6 dB of the material.

### 2.4 Drums: the same envelope after 150 ms, a softer start

Kick (PitchSweepDrum), LP FREQ 150, BASS 1, DRIVE 0. "env" = 10 ms RMS at 0 / 50 / 100 /
200 / 300 / 500 ms (dBFS); 200-800 is the band re the dry kick and in absolute dBFS.

| RES | engine | peak | RMS | env | ring at 500 ms | 200-800 re dry / abs | dS24 |
|---|---|---|---|---|---|---|---|
| 15 | SVF12 | 2.14 | -8.5 | -4.7 +1.1 -3.1 -9.5 -16.0 -64.8 | -65 | -2.6 / | 2.6 |
| 15 | SVF24 | 2.00 | -9.4 | -7.0 +1.7 -4.5 -9.3 -17.7 -60.2 | -60 | -9.3 / | 0 |
| 15 | LAD24 | 0.78 | -13.5 | -13.1 -7.7 -6.1 -8.8 -17.4 -69.8 | -70 | +1.4 / -55.7 | 4.1 |
| 17 | SVF12 | 2.18 | -8.4 | -4.6 +1.2 -2.9 -9.4 -15.9 -46.3 | -46 | -2.3 / | 2.5 |
| 17 | SVF24 | 2.03 | -9.3 | -6.9 +1.8 -4.4 -9.2 -17.6 -35.7 | -36 | -8.8 / | 0 |
| 17 | LAD24 | 0.79 | -13.4 | -12.9 -7.7 -6.1 -8.9 -17.4 -66.2 | -66 | +1.7 / -55.4 | 4.8 |
| 18.5 | SVF12 | 2.21 | -8.1 | -4.5 +1.3 -2.6 -9.1 -14.9 -22.1 | -22 | -2.0 / | 2.5 |
| 18.5 | SVF24 | 2.05 | -8.8 | -6.7 +1.9 -4.2 -9.0 -16.2 -18.5 | -19 | -7.9 / | 0 |
| 18.5 | LAD24 | 0.87 | -12.4 | -11.9 -6.6 -5.6 -9.0 -17.2 -20.3 | -20 | +1.2 / -55.9 | 3.3 |
| 20 | SVF12 | 2.24 | -7.0 | -4.4 +1.4 -2.4 -8.4 -11.2 -11.8 | -12 | -0.4 / | 1.9 |
| 20 | SVF24 | 2.07 | -7.7 | -6.6 +1.9 -4.1 -8.6 -12.5 -11.8 | -12 | -4.4 / | 0 |
| 20 | LAD24 | 1.00 | -10.0 | -10.2 -4.7 -5.6 -9.1 -11.5 -12.4 | -12 | +12.5 / -44.5 | 5.6 |

The ring after the hit has the same level and decay on all three at every RES; the
ladder's ring pitch at 200-500 ms reads the same 150 Hz (within the 10 Hz resolution).
The only differences are in the first 100 ms: the SVF's resonance adds a +6 dB overshoot
(peak 2.0-2.2 on a 1.0 kick) that the ladder's input stage compresses away (0.78-1.00),
and the ladder's first 10 ms are 6-8 dB softer. The ladder's 200-800 Hz content is 10 dB
above the SVF 24's but at -55 dBFS, 40 dB under the body: inaudible under a kick.

130 BPM kick loop, 10 ms envelope from the ninth kick every 30 ms, and the ring 20 ms
before the tenth kick ("pre"):

| RES | engine | envelope (dBFS) | pre |
|---|---|---|---|
| 17 | SVF12 | -4 3 0 -1 -4 -6 -11 -11 -11 -11 -16 -19 -17 -19 -18 | -26.6 |
| 17 | SVF24 | -7 2 -1 -2 -3 -7 -11 -10 -11 -11 -18 -19 -17 -18 -18 | -24.8 |
| 17 | LAD24 | -13 -10 -8 -4 -5 -9 -11 -10 -11 -10 -17 -20 -16 -17 -18 | -25.4 |
| 18.5 | SVF12 | -4 3 0 -1 -4 -5 -11 -11 -10 -10 -15 -17 -16 -17 -17 | -21.7 |
| 18.5 | SVF24 | -6 2 -1 -2 -3 -7 -10 -10 -10 -10 -16 -16 -15 -15 -16 | -18.1 |
| 18.5 | LAD24 | -12 -9 -7 -4 -5 -8 -11 -10 -11 -10 -17 -20 -16 -17 -18 | -22.3 |
| 20 | SVF12 | -3 3 0 -1 -4 -5 -10 -9 -9 -9 -11 -12 -11 -11 -11 | -12.2 |
| 20 | SVF24 | -4 2 -1 -2 -3 -7 -10 -9 -9 -9 -13 -12 -11 -11 -12 | -11.9 |
| 20 | LAD24 | -9 -7 -5 -4 -4 -8 -11 -10 -10 -9 -11 -13 -11 -12 -12 | -12.7 |

From 150 ms after each kick the three envelopes are the same numbers. On a FREQ sweep
60 -> 6000 Hz over the loop at RES 17 the ladder is 7-8 dB quieter while FREQ is in the
kick (dS24 7.8 / 7.7 / 7.0 for the first 1.5 s) and converges to within 0.5 dB above it
(dS24 3-5, the slope). On a RES sweep 12 -> 20 over the loop the ladder sits 4.5-5 dB
under the SVF 24 throughout with the same shape (peak 0.94 against 2.06).

Bass (KarplusStrong C2) at FREQ 150: LAD24 RMS -10.9 / -10.8 / -10.2 / -8.6 dBFS at RES
15 / 17 / 18.5 / 20 against SVF24 -7.3 / -7.3 / -7.2 / -6.8; 200-800 Hz re dry: LAD24
-8.6 / -7.5 / -6.1 / -1.1 against SVF12 -4.8 and SVF24 -12.9 (absolute LAD24 -41.7 ...
-34.2 dBFS). The ladder gives the bass note no more harmonics than the SVF 12 does.

Snare at FREQ 1000: at RES 15-17 the ladder is the SVF 24 with a 1.5 dB different
balance (dS24 2.3-4.1); from 18.5 all three are a 1 kHz sine tail at -16...-19 dBFS.

### 2.5 Why in-loop saturation cannot supply the warmth here

A hot-stage variant (headroom 0.5 at DRIVE 0, i.e. the Minimoog mixer at 8; the
oscillation reference scaled to keep the make-up ratio) was measured to settle the
question the previous rounds kept open:

| | shipped (H 1.2) | H 0.7 | H 0.5 |
|---|---|---|---|
| 0 dBFS 100 Hz passband, RES 2: level / THD / H3 | -0.9 dB / 11.5 % / -19 dB | -4.3 / 23.5 % / -13 | -6.9 / 28.9 % / -11.6 |
| kick RES 17: peak / RMS / first 10 ms | 0.79 / -13.4 / -12.9 | 0.49 / -15.7 / -17.6 | 0.36 / -17.5 / -20.7 |
| kick RES 17: 200-800 Hz absolute | -55.4 dBFS | -51.7 | -50.4 |
| bass RES 17: 200-800 Hz re dry | -7.5 | -9.5 | -11.2 |
| RES 20 oscillation | -12.4 dBFS | -17.1 | -20.0 |
| alias, 12 kHz -12 dBFS, DRIVE 1 | -29.1 dB | -21.6 | -20.0 |

Hotter stages halve the kick's peak and take 2-4 dB off its level, raise its 200-800 Hz
content by 5 dB to a level still 35 dB under the body, take harmonics *away* from the bass
note (the 24 dB slope removes what the saturation adds above FREQ, and the compression
takes the peaks that carried the note's own H3), and cost 8 dB of alias floor. The
mechanism is symmetric, so everything it adds is odd-order and above FREQ. For a low-pass
at 100-300 Hz the only harmonic content that survives the filter is even-order (H2 of a
50-150 Hz body lands at 100-300 Hz) and the difference tones of the ring with the body,
and the shipped ladder, like the SVF, has none of either (H2 below -160 dB on a 0 dBFS
sine). That is the structural reason the ladder has not become warm through any of the
headroom changes, and why the user's ear is right.

## 3. What the prior rounds tried and why it did not deliver warmth

| round | ladder change | effect on distinctness at RES 15-20 |
|---|---|---|
| 2026-10-18 ladder filter | TPT ladder, loop saturator on u only, per-type k curves matching the SVF's peak at FREQ (gain = RES) | the ladder was defined as the SVF's peak with four poles; RES 15 whistled at +33 dB |
| 2026-10-18 DRIVE | shared pre-filter biased tanh stage with ADAA and trim | even harmonics exist only at DRIVE above 0 and identically on both models |
| 2026-10-19 character | one-k law on the same prominence targets for all engines; Huovilainen output blend 0.2 (poles move with level); headroom 1.75 tied to DRIVE; pitch trim removing the amplitude detune of the free ring; make-up pinning the ring in the SVF's level window; BASS shelf + floor restoring the passband | made the ladder "closes when hit" at 0 dBFS, then compensated away the three traits that are audible at any level: the passband loss, the ring's detune and the ring's level difference |
| 2026-10-21 fatness | shelf FREQ / 2, +1.6 dB output gain, raised law table, headroom 1.2 / 0.8; test bar "30-200 Hz within -1.5...+2 dB of the SVF 24" | low-band and level parity with the SVF; the hotter stages added 11 % THD on a 0 dBFS sine and nothing on drums (that round measured it and said so) |
| 2026-10-21 DIODE top | pumping compressor, asymmetric clip, faded in over RES 17-20 | gave the DIODE, not the ladder, the one dynamic behaviour the user liked |

Each step was measured and each hit its bars; the bars were parity bars. The remaining
hypothesis in every round, that a hotter in-loop tanh makes a ladder warm, is true for a
Minimoog with the cutoff open on a saw and false for a drum through an LP at 150 Hz
(section 2.5). The hardware sources agree with the measurement: Huovilainen's statement
that "the warmth is determined by the input amplitude" [Hu04] is about a bright source
through an open filter; the Oyama DAFx-26 comparison finds the nonlinear differences
between models in the cutoff shift and the harmonic content of the *earlier* stages
[Oy26], both of which sit above FREQ for our material.

## 4. What a transistor ladder does at high resonance that an SVF does not

From the hardware sources (full list in the references) and the measurements above:

1. **Even harmonics from pair mismatch.** The ladder's stages are differential pairs; a
   Vbe mismatch of a few mV against 2 Vt of about 52 mV gives each stage a slightly
   asymmetric tanh, so it rectifies: even harmonics and a DC shift that grows with level.
   Early Moog filters hand-matched every pair, later ones only the top and bottom pairs,
   and the Analogue Systems RS100 manual notes the mismatch is "most noticeable at high
   resonance or during self-oscillation" [AS-RS100]. Our model is perfectly symmetric.
2. **Level-dependent bias shift and pitch.** Rectified DC inside the loop moves the
   operating points of the other stages, so the ring's pitch and the cutoff depend on
   the level and on the recent history of the signal, not only instantaneously.
3. **Passband loss 1 / (1 + k).** -14 dB at the oscillation point [SS96, Za20]. BASS 1
   restores it on purpose (kicks); BASS 0 keeps -7.5 dB.
4. **Self-oscillation that is a clean sine, damped and detuned by input.** The four
   poles filter the ring's own harmonics (ours: H3 -51 dB, as the hardware), and loud
   input damps it ("resonance drops as amplitude rises" [E490]); ours does this harder
   than the SVF (2.3) but only in the top 6 dB.
5. **Slow behaviour.** Thermal drift of Vt and of the matched pairs, and recovery of the
   ring after a loud hit at a rate set by how far above the threshold the loop sits, give
   a hardware ring a pitch and level that move over hundreds of milliseconds. Ours is
   frozen (section 2.2: pitch +0.04 cents, level constant to 0.1 dB).

Of these, (1) and (2) are absent from the model, (3) is defeated by BASS 1, (4) is
present but weak, (5) is absent. The proposals below add (1), (2) and (5) and make (4)
and the top of the RES law more decisive.

## 5. Proposals, ranked

Every variant below was built on a scratch copy and measured with the same scripts as
section 2. "Bars" = the hard bars in `LadderFilterTests` and `FilterBankTests` as the
harness reproduces them: synthetic kick at RES 20 FREQ 100 under 2.0 (DRIVE 0 and 1),
held 0 dBFS 100 Hz tone at RES 20 at most +1 dB re input, RES 20 oscillation in -16...-5
dBFS, oscillation start at RES 16...17.5, alias at DRIVE 1 under -28.2 dB, passband THD
3...12 %.

### P1. Asymmetric stage pairs (transistor mismatch): even harmonics and bias shift

**What.** Each of the five saturators (u and y1...y4) gets a fixed bias b_i in units of
H: the pivot gain becomes `(tanh(x + b) - tanh b) / ((1 - tanh^2 b) x)`, unity slope at
0 so the small-signal filter, the RES law, the oscillation threshold and every linear
test are untouched; the positive and negative half-waves then compress at different
levels. Biases alternate in sign between stages like real mismatch: {u 0.15, y1 +0.30,
y2 -0.25, y3 +0.20, y4 -0.30} ("full") and half of that ("half", about 4-8 mV re 52 mV,
a badly but plausibly matched ladder).

**Measured.**

| | shipped | half | full |
|---|---|---|---|
| RES 20 free ring: H2 / H3 / pitch | -177 / -51 dB / +0.04 c | -41 / -51 / -0.49 c | -35 / -52 / -2.0 c |
| RES 17.5 / 18.5 free ring H2 | -161 / -170 | -51 / -45 | -45 / -39 |
| 0 dBFS 100 Hz passband: H2 / H3 / THD | -166 / -19 / 11.5 % | -28.3 / -19.1 / 12.1 % | -22.6 / -19.3 / 13.5 % |
| kick RES 20: 200-800 re dry / dS24 | +12.5 / 5.6 | +15.7 / 6.7 | +19.4 / 8.0 |
| kick RES 17: first 10 ms | -12.9 dBFS | -13.0 | -12.6 |
| bars: kick bound D0 / D1, held tone D0 / D1, osc, alias | 0.77 / 0.89, +0.82 / -0.56, -12.4, -29.1 | 0.82 / 0.95, +0.80 / -0.58, -12.4, -29.6 | 0.88 / 1.02, +0.72 / -0.63, -12.4, -28.5 |
| output DC with the RES 20 ring (ring RMS 0.24) | 0.000 | -0.0125 | -0.024 |
| CPU, ladder channel, libm tanh / Pade offset tanh | 310 ns | +31 % / +5 % | +40 % / (not built) |

**Why it is warm and distinct.** It is the only mechanism found that puts harmonic
content *below* FREQ: H2 of a 50-150 Hz body at 100-300 Hz, H2 of the ring, and ring x
body difference tones, at -22...-28 dB on loud passband material and -35...-41 dB on the
ring, levels in the range the DRIVE 1 bias already uses (-24 dB). It also gives the ring a
level-dependent DC and pitch shift (the bias shift), so a hit bends the ring and the loop
re-settles afterwards. The SVF stays perfectly symmetric. The character applies at every
RES, not only 15-20, which is where the user hears the ladder on bass lines too.

**Where.** `LadderState::tick` (`Ladder.h`): replace `ladderPivot(y_i * ih)` with an
`asymPivot(x, b_i, tanh b_i, 1 - tanh^2 b_i)` built on the same [7/6] Pade polynomial
(`padeTanh(x + b) - tb`, clamped to +-1 beyond |x| 4.97), and the libm `tanhXdX(u * ih)`
with its offset form; `kBias[5]` as constants with the measured `tanh` values precomputed.
The pitch trim (`ladderPitchTrim`) is re-fitted for the half-strength bias (-0.49 cents at
RES 20 today). Add an 8 Hz one-pole high-pass (double state, `HighpassD` form) on the LP
taps in `ladderSelect` or on `p4` before the mixes: the ring's DC is -38 dBFS at RES 20
with the half biases, which is the hardware's "resonance thump" through a coupling
capacitor, and must not reach a compressor or the master bus. HP / BP mixes have no DC
term and need nothing.

**CPU.** +5 % on the ladder channel with the Pade form (measured 0.87 against 0.83 s per
60 s), i.e. about +15 ns per stereo frame; libm tanh on all five pivots is +31...40 % and
is not an option (the "ladders switching" bench has about 2 points of headroom).

**Risk.** The DC (handled by the HP); H2 at -28 dB on a 0 dBFS sine is audible as colour on
sustained tones through a wide-open ladder, which is the intent but is a global change
for existing LADDER presets; `ladderBitIdentity` re-recorded; the alias floor at DRIVE 1
moved -29.1 -> -29.6 (half) / -28.5 (full) against the -28.2 bar, so full strength has no
margin and half is the recommendation.

**Verify.** Measurement: ring H2 in -45...-35 dB at RES 20 and the passband H2 in
-32...-25 dB at 0 dBFS (new bars), DC after the HP under -60 dBFS, all existing bars. Ear:
the C2 bass and the kick at LP FREQ 100-200, RES 12-20, against the SVF: thicker low
mids, the ring with a "body"; a held pad-like source if the user has one.

### P2. Envelope-coupled feedback: a resonance that ducks on the hit and swells back

**What.** Above RES 15 the loop's k is reduced by the drive-stage peak envelope the
DIODE top stage already measures (`DiodeTop::detect`, attack 1 ms, release 180 ms, on
the drive output, pre-BASS): `k_eff = k (1 - d t min(env, 1))`, `t = clamp((RES - 15) /
5)`, with the BASS floor, shelf and NOTCH terms computed from `k_eff` so the passband
compensation follows it exactly (otherwise the passband pumps by (1 + k) / (1 + k_eff)).
A 0 dBFS hit at RES 20 pulls k from 5 to 4.4 (d 0.12) or 3.75 (d 0.25): the loop drops to
or under its oscillation point for the hit and climbs back as the envelope releases, so
the ring dies into the kick and blooms out of its tail. This is the novel idea in the
list that the hardware does only by accident (recovery of a loop just above threshold);
here it is deliberate and tempo-shaped like the DIODE's pump the user liked.

**Measured** (130 BPM loop, LP FREQ 150; "pre" = ring 20 ms before the next kick).

| RES | shipped: envelope / pre | d 0.12 | d 0.25 |
|---|---|---|---|
| 18.5 | -12 -9 -7 -4 -5 -8 -11 -10 -11 -10 -17 -20 -16 -17 -18 / -22.3 | ... -17 -20 -16 -18 -18 / -25.3 | ... -17 -20 -16 -17 -18 / -25.5 |
| 20 | -9 -7 -5 -4 -4 -8 -11 -10 -10 -9 -11 -13 -11 -12 -12 / -12.7 | -12 -9 -6 -4 -4 -8 -11 -10 -11 -10 -15 -14 -13 -12 -13 / -13.1 | -13 -10 -8 -5 -5 -9 -11 -10 -11 -10 -17 -20 -15 -15 -14 / -14.8 |

Kick at RES 20: peak 1.00 -> 0.90 (0.12) / 0.78 (0.25); ring 300 / 500 ms after it -11.5
/ -12.4 -> -15.1 / -13.1 (0.12) and -17.1 / -14.0 (0.25). Bars: kick bound 0.69 / 0.74
(0.12) and 0.60 / 0.57 (0.25), held tone +0.28 / -0.97 and -0.53 / -3.05 dB, oscillation,
start, alias and passband THD unchanged (the free ring has no input, so the envelope is
0). At RES 18.5 with d 0.25 the ring no longer survives the loop at all (pre -25.5, the
RES 15 figure) and sings only in gaps; d 0.12 keeps it at -25.3. CPU +12 % as prototyped
(the detector on every frame and k_eff recomputed per 2x sample and side); computing
k_eff once per frame and gating the detector above RES 15 should bring it to about +5 %.

**Why distinct.** The SVF's ring at RES 20 sits at -12 dBFS through the whole loop with a
3 dB dip; the breathing ladder's drops 5 dB into every kick and swells back over the beat.
It is the one proposal that changes what the user hears at RES 18-20 on a loop rather than
in a spectrum.

**Where.** `Filter.cpp`: run `DiodeTop::detect` when the ladder plays and RES is above 15
(today: DIODE above 17; `topRuns`), compute a per-side `LadderStep` from `k_eff` in
`gdsp_filter_process` (the fading path in `tapsOne` takes the same step), leave
`ladderMakeup` and `ladderPitchTrim` on `k_eff` (they are functions of k). The depth and
the RES onset are two constants; the release could share the DIODE top's 180 ms or take
its own (250 ms reads more as a swell at 120-140 BPM).

**Risk.** Stereo: each side has its own detector (as the DIODE top) and so its own k; a
hard-panned track is fine, a centred one gets identical envelopes. The master filter's
"drum" is the whole mix, so a master LADDER at RES 18+ breathes with everything. A
k-dependent `ladderOscTrim` on the 12 dB mixes and the BP gain `(4 - k)` move with
`k_eff`, which is correct (they are the loop's). Handovers (`seedTap`) read `k`; they
should read the current `k_eff`.

**Verify.** Bars like the DIODE top's: ring duck at the kick and swell before the next
kick on the 130 BPM loop (about 4...6 dB at RES 20, under 1 dB at RES 15), no sample
steps on RES triangles 14...20, no passband pump on a held tone with a kick on top
(within 0.5 dB of the shipped). Ear: the kick loop at RES 18-20, then the same on the SVF.

### P3. Steeper k above the oscillation point: the ladder sings from 17

**What.** `ladderFeedback`: `4 + (kTop - 4) t^0.6` instead of `t^2` over RES 16.5...20 (k
4.3 at 17, 4.66 at 18.5, 5 at 20; today 4.02 / 4.33 / 5).

**Measured.** Free ring at RES 17 / 17.5 / 18.5: -18.6 / -16.5 / -14.3 dBFS (today -31 /
-24.9 / -18.4 at 1 kHz after 2 s; at 150 Hz -82 / -24.9 / -18.4 after 4 s) with onset at
150 Hz 0.73 / 0.51 / 0.36 s (today none in 4 s / 2.44 / 0.70). Kick at RES 17: ring at 500
ms -21.2 dBFS (today -66.2; SVF24 -35.7); loop pre-kick ring at 17: -23.2 (today -25.4),
at 18.5: -14.2 (today -22.3; SVF24 -18.1). Bars unchanged (start still 17.0 from silence;
RES 16.5 tail -116 dBFS; RES 20 identical to today). One line, zero CPU.

**Why distinct.** It moves the ladder's oscillator behaviour into the knob range the user
plays, 17-18.5, where the SVF 12 is still a linear ring (its R reaches 0 at RES 18.3) and
the SVF 24 only just starts. With P2 it also gives the breathing something to breathe at
RES 17-18.

**Risk.** RES 17-18 on existing sessions gets a louder ring (that is the complaint). The
HP 24 -> SVF oscillating handover dip (bar -3 dB) is at RES 20 and does not move.

### P4. Thermal pitch sag (novel): a ring that settles flat and recovers when quenched

**What.** A slow one-pole (tau 0.3 s at 2x) of |u| / H in `LadderState` scales g by
`1 - c min(therm, 1)`: the ring's pitch falls as it stays loud and recovers when a hit
quenches it; the static part at the free-running level is folded into
`ladderPitchTrim` so the free RES 20 tail stays within the 5-cent bar and only the
dynamic 2-4 cents remains. Thermal drift of Vt and of the matched pairs is the hardware
source; the amplitude dependence is a stand-in for the 904A's "tracks sharp" and the
E490's "sweet spot" between level and resonance [E490].

**Measured.** c = 0.0058: pitch after onset from silence (RES 20, 440 Hz, 100 ms windows)
-0.0, -2.0, -2.9, -3.5, -4.0, -4.3, -4.5, -4.7, -4.8, -4.9, -5.0 cents; c = 0.004: -0.3,
-1.9, -2.5, -3.0, -3.3, -3.5, -3.6, -3.8, -3.8, -3.9 (steady -4.04 at RES 20, -2.1 at 17,
-3.25 at 18.5). Everything else identical to the shipped ladder (bars, kick, loop; CPU
+4 % in the harness noise, within its noise). The SVF's ring pitch after onset: +0.9 then
0.0 forever.

**Why distinct.** A free-running analog oscillator moves; the SVF's does not. On a loop
each bloom of the ring starts near pitch and sags a few cents over the beat, which is the
kind of cue the ear files under "analog" without naming it.

**Risk.** The pitch bars (5 cents to 2 kHz, 15 above) must be read on the trimmed static
pitch; c at 0.004 with the static part trimmed leaves +-2 cents of motion. One double per
side; nothing on the audio-thread rules.

### P5. Output-tap even-harmonic generator (alternative to P1, outside the loop)

`y_lp += a (bp24^2 - lp8(bp24^2))` with `bp24 = p2 - 2 p3 + p4` (already computed in
`ladderSelect`) and `a` keyed to RES above 12: H2 of the ring and ring x body difference
tones with no effect on the loop, the law, the pitch or the bars, and a one-pole for the
DC. Not prototyped. It gives the spectrum of P1 without its bias shift and its global
passband colour; cheaper to tune, but it is a waveshaper on the output and would not
survive a comparison with P1 by ear if P1 is built. Keep as the fallback if P1's DC or
alias margins turn out to be a problem.

### P6. RES-dependent bass loss (the ring eats the body): listening option

Scale the BASS shelf's restoration by `(1 - 0.4 t)` above RES 15 so BASS 1 holds the
passband fully up to RES 15 and lets it fall to about -4 dB at RES 20, the Minimoog's
trait the fatness round deliberately overrode. Not prototyped (two constants in
`gdsp_filter_process`'s `LadderStep`). It is the one change that would make the ladder's
*linear* shape differ from the SVF's in 15-20, and it is the opposite of "weight", so it
is an A/B for the user, not a recommendation. BASS 0 already gives -7.5 dB at every RES.

### P7. Measured negatives

- **Hotter stages** at any headroom (section 2.5): compression, level loss, alias, no
  harmonics on drums at LP 100-300 Hz. Do not pull this lever again for warmth.
- **Ladder-native DRIVE** (loop-input gain instead of the pre-filter stage, the Minimoog
  mixer): algebraically the hot-stage variant; the same numbers apply at low FREQ. It could
  still be a DRIVE character for FREQ above 500 Hz (snares, hats), where the odd harmonics
  pass; out of scope for this complaint.
- **Ring in the knee of every stage** (rounder, harmonic-rich ring): not possible in a
  ladder: at k = 5 the loop node u sits at 0.86 H but the LP output is u / k, so stages 2-4
  are linear for the ring whatever H is, and the four poles remove the ring's harmonics
  (hardware: a Moog's self-oscillation is a sine). The ring can only get harmonics from
  asymmetry (P1 / P5) or from the input (intermodulation, 2.3).
- **Feedback-path band limiting / half-sample delay**: shifts the peak frequency and
  width by amounts the pitch trim and the law already absorb; not pursued.

## 6. The two novel ideas, stated plainly

1. **Breathing resonance (P2).** The resonance is coupled to the track's own envelope:
   every hit pushes the ladder under its oscillation point and the ring swells back
   over the beat, deeper the higher RES is set. It is the DIODE top stage's pump moved
   inside the loop, free of a compressor, and it uses the detector that already runs.
2. **Thermal sag (P4).** The ring's pitch is a slow function of how long and how loud it
   has been ringing, so each bloom starts in tune and settles flat by a few cents, and a
   quench resets it. Zero cost, one state variable, instantly non-digital against the
   SVF's frozen sine.

A third, smaller one, the RES-dependent bass loss (P6), is honest to the hardware but
works against the weight the user asked for last week; it is listed for the A/B only.

## 7. Recommended first prototype: P1 (half) + P3 + P2 (0.12-0.15) + P4 (0.004) + output HP

Built as one variant (`v8combo`: Pade asymmetric pivots at half strength, law top t^0.6,
breathing depth 0.15 from RES 15, thermal c 0.004; the output HP and the pitch re-trim
are not in the prototype, so its DC and static pitch are reported raw). Measured:

| | shipped | prototype | SVF24 |
|---|---|---|---|
| kick bound RES 20, DRIVE 0 / 1 (bar 2.0) | 0.77 / 0.89 | 0.71 / 0.75 | |
| held 0 dBFS tone RES 20, DRIVE 0 / 1 (bar +1) | +0.82 / -0.56 | +0.03 / -1.21 | |
| RES 20 oscillation level / pitch / H2 / H3 | -12.4 / +0.04 c / -177 / -51 | -12.4 / -4.04 c (to trim) / -41 / -51 | -11.7 / +0.08 / -171 / -62 |
| oscillation start (RES 16.5 / 17 / 17.5 tails) | -116 / -36.4 / -24.9 | -116 / -18.6 / -16.5 | none until 18.5 |
| alias DRIVE 1 (bar -28.2) | -29.1 | -29.5 | |
| passband 0 dBFS: THD / H2 / H3 | 11.5 % / -166 / -19 | 12.1 % / -28.3 / -19.1 | |
| kick RES 17: ring at 500 ms / 200-800 re dry | -66.2 / +1.7 | -32.7 / +1.6 | -35.7 / -8.8 |
| kick RES 18.5: ring at 500 ms / 200-800 / peak | -20.3 / +1.2 / 0.87 | -15.2 / +8.6 / 0.85 | -18.5 / -7.9 / 2.05 |
| kick RES 20: peak / env 300, 500 ms / 200-800 | 1.00 / -11.5, -12.4 / +12.5 | 0.87 / -16.8, -13.2 / +11.7 | 2.07 / -12.5, -11.8 / -4.4 |
| loop RES 18.5: envelope / pre | -12 -9 -7 -4 -5 -8 -11 -10 -11 -10 -17 -20 -16 -17 -18 / -22.3 | -14 -9 -6 -4 -5 -9 -11 -10 -11 -10 -17 -19 -15 -16 -14 / -15.2 | -6 2 -1 -2 -3 -7 -10 -10 -10 -10 -16 -16 -15 -15 -16 / -18.1 |
| loop RES 20: envelope / pre | -9 -7 -5 -4 -4 -8 -11 -10 -10 -9 -11 -13 -11 -12 -12 / -12.7 | -13 -9 -6 -4 -5 -8 -11 -10 -11 -10 -17 -16 -13 -13 -13 / -13.1 | -4 2 -1 -2 -3 -7 -10 -9 -9 -9 -13 -12 -11 -11 -12 / -11.9 |
| bass RES 18.5: RMS / 200-800 re dry | -10.2 / -6.1 | -10.1 / -5.5 | -7.2 / -12.9 |
| output DC with the RES 20 ring | 0.000 | -0.0125 (before the HP) | |
| CPU, ladder channel | 310 ns / frame | +26 % (+80 ns) as prototyped | 125 ns |

What the user would hear against today: at RES 15-16 the same filter plus even harmonics
on loud passband material (P1); at 17 a ladder that sings where the SVF rings; at 18-20
a ring that ducks 4-5 dB into each kick and swells back, with H2 at -41 dB and a pitch
that settles by 2-4 cents. What stays the same: the small-signal shape (same Q as the
SVF), the ring level at RES 20, the kick weight and low band of the fatness round.

Order of work, so each step can be listened to and taken back alone: P3 (one line), then
P1 half with the HP and the re-fitted pitch trim, then P2 at 0.12 with the per-frame
k_eff, then P4. CPU target for the whole set: at most +12 % on the ladder channel (the
"all ladders" bench is at 22.5 % against the 25 % gate; P1 +5 %, P4 under 2 %, P2 must
land under 5 % after the per-frame rewrite, which the DIODE top's +26 ns suggests it can).

Tests to add: ring H2 window at RES 20 and passband H2 window at 0 dBFS; DC after the HP;
RES 17 free-ring level in -22...-15 dBFS; loop duck and swell depth at RES 20 (4...6 dB)
and at RES 15 (under 1 dB); RES triangle 14...20 click check; pitch sag range after onset
(-1...-4 cents) with the static pitch within 5 cents; `ladderBitIdentity` re-recorded;
the two RES 20 bench cases run with LADDER tracks.

## 8. Scratchpad artefacts (not in the repo)

**Update 2026-10-25:** the renders and the harness below are gone with the scratchpad. The measurements that mattered live on in `LadderFilterTests` (see the design's Results and `docs/engines/FILTERS.md` "Ladder tests"); nothing here is recoverable.

Harness, scripts and variants are under
`/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/`
(`harness/harness.cpp`, `mkvar.py` builds the variants from `base/`, `m1.py`...`m9.py`,
`bars.py`, `wav.py`). A/B renders (16-bit mono WAV, all scaled by 0.4 so the SVF's 2.2
peaks do not clip; compare at equal gain), 130 BPM kick loop at LP FREQ 150, BASS 1,
DRIVE 0, for `svf24`, `ladder_shipped`, `ladder_combo` (the section 7 prototype, libm
build), `ladder_combo_nobreathe` and `ladder_asym_only` (P1 full):

- `/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/wav/kickloop_res15_<variant>.wav`
- `/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/wav/kickloop_res17_<variant>.wav`
- `/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/wav/kickloop_res18.5_<variant>.wav`
- `/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/wav/kickloop_res20_<variant>.wav`
- `/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/wav/bass_res18.5_<svf24|ladder_shipped|ladder_combo>.wav`
- `/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/wav/sweep60-3000_res18.5_<svf24|ladder_shipped|ladder_combo>.wav`
- `/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/wav/snare_f1000_res17_<svf24|ladder_shipped|ladder_combo>.wav`

The scratchpad is session-specific; copy anything worth keeping before the session ends.

## 9. Resonance harshness follow-up (2026-10-24, same day)

The user listened to the section 8 renders: "the combo versions sound a whole lot better",
but the ladder's resonance should be "a bit less harsh"; if that works the ladder is done.
Same method as above; `combo` below is the section 7 prototype (`v8combo`), measured on
the 130 BPM kick loop at LP FREQ 150, the C2 bass, the 60-3000 Hz sweep on the loop and
the snare at FREQ 1000.

### 9.1 What is measurably harsher in the combo than in the shipped ladder and the SVF 24

| measure | SVF24 | shipped | combo | note |
|---|---|---|---|---|
| ring x body sideband at ring +52 Hz, re ring, RES 18.5 / 20 (100-400 ms after a kick) | -50.6 / -52.5 | -25.6 / -34.5 | **-20.8 / -23.4** | the kick's pitch is 52 Hz, so this is a 52 Hz beat on the ring: the roughness band |
| the same, RES 17 | -48.4 | -24.8 | -21.8 | |
| ring before the next kick, RES 18.5 / 20 | -18.1 / -11.9 | -22.3 / -12.7 | **-15.2** / -13.1 | the law top makes the RES 18.5 ring 7 dB louder than shipped and 3 dB louder than the SVF |
| free ring at RES 17 | none | -31 dBFS (1 kHz, after 2 s) | -18.6 | sings where the SVF does not (intended) |
| ring H2 / H3 / H5 re ring on the loop, RES 20 | -92 / -67 / -124 | -59 / -59 / -114 | -48 / -76 / -122 | H2 is the added warmth; H3 and above did not rise |
| bass RES 18.5: ring H3 re ring | -91.5 | -69.2 | -58.9 | +10 dB, from the louder ring (law top alone reads -56.6) |
| snare FREQ 1000 RES 17: 2-5 kHz band | -89 dBFS | -85 | -72.5 | the louder 1 kHz ring's H2 / H3 land in the presence band; -72 dBFS is faint |
| loop 2-5 kHz band, RES 20 | -158 dBFS | -160 | -131 | breathing's detector ripple (1 ms attack follows the 52 Hz body) modulating k: inaudible level, but a dirty loop |
| sweep RES 18.5, 2-5 kHz per 0.5 s, first 1.5 s | -141 / -146 / -136 | -147 / -146 / -135 | -114 / -104 / -94 | same cause; still -94 dBFS or lower |
| output DC with the RES 20 ring | 0 | 0 | -0.0125 (-38 dBFS) | the asymmetry's rectified DC; no HP in the combo |
| ring attack and swell | | | no overshoot above the steady ring in any 5 ms envelope; the swell is monotonic | not the cause |

Attribution by single-change builds (ring +52 Hz sideband re ring at RES 20): shipped
-34.5; asymmetry alone -26.6 (+8 dB); breathing alone -30.9 (+3.6); law top alone -34.5
(0, but it raises the ring itself); asymmetry + law + thermal -26.4; all four -23.4. So the
harshness that can be measured is (a) ring x body intermodulation at the kick's pitch,
3-8 dB stronger than shipped and 25-30 dB stronger than the SVF, coming from the
asymmetric input pair (even-order x*y term) and secondarily from the breathing; (b) a ring
that is 3 dB louder than the SVF's at RES 18.5; and (c) broadband but inaudible products
from the breathing's unsmoothed detector. The ring's upper harmonics, its attack, and the
presence band are not the cause (all at or below -72 dBFS, mostly below -100).

### 9.2 Softening variants (all on top of the combo; all add an 8 Hz one-pole HP on the LP 24 tap)

| variant | change | +52 Hz sideband re ring, RES 18.5 / 20 | ring before next kick, 18.5 / 20 | RES 17 free ring | loop 2-5 kHz, RES 20 | bass H3 re ring |
|---|---|---|---|---|---|---|
| combo (reference) | | -20.8 / -23.4 | -15.2 / -13.1 | -18.6 | -131 | -58.9 |
| s_hp | HP only | -20.8 / -23.4 | -15.3 / -13.2 | -18.6 | -131 | -58.9 |
| s_det | breathing detector: attack 5 ms (was 1), release 300 ms (was 180), 15 ms one-pole on the envelope before k | -20.4 / -22.0 | -16.5 / -14.0 | -18.6 | **-159** | -59.6 |
| s_symu | input pair symmetric (bias on u = 0), stage outputs keep their biases | -22.6 / -25.6 | -15.2 / -13.2 | -18.6 | -131 | -58.3 |
| s_law08 | k above 16.5: t^0.8 instead of t^0.6 (k 4.2 / 4.57 / 5 at RES 17 / 18.5 / 20) | -20.5 / -23.4 | -16.7 / -13.2 | -20.5 | -134 | -60.4 |
| **s_all** | s_det + s_symu + s_law08 | **-24.1 / -24.4** | **-18.8 / -14.0** | -20.5 | -159 | -60.7 |
| s_allmk | s_all + oscillation make-up reference 1.47 (was 1.75): ring 1.6 dB lower | -23.3 / -22.3 | -21.0 / -15.9 | -20.9 | -160 | -61.6 |

A feedback-path low-pass or slew limit was not built: the diagnosis shows the ring's
upper harmonics unchanged (H3 -76 dB, H5 -122 dB re ring at RES 20) and the presence band
at -72 dBFS or lower, so there is nothing for it to remove, and it would detune the loop
(a one-pole at 8 x FREQ moves the oscillation point to k about 3.6 and the pitch 6 % flat,
both needing a re-fit of the law and the trim).

Hard bars (harness readings; bars in brackets):

| variant | kick RES 20 D0 / D1 [2.0] | held tone D0 / D1 [+1 dB] | RES 20 osc dBFS [-16...-5] | start: RES 16.5 / 17 tails [16...17.5] | alias D1 [-28.2] | pitch at RES 20 (static, before re-trim) | THD / H2 at 0 dBFS |
|---|---|---|---|---|---|---|---|
| combo | 0.71 / 0.75 | +0.03 / -1.21 | -12.4 | -116 / -18.6 | -29.5 | -4.04 c | 12.1 % / -28.3 |
| s_hp | 0.66 / 0.68 | -0.00 / -1.24 | -12.4 | -116 / -18.6 | -29.5 | -4.04 | 12.1 / -28.3 |
| s_det | 0.66 / 0.68 | +0.03 / -1.20 | -12.4 | -116 / -18.6 | -29.5 | -4.04 | 12.1 / -28.3 |
| s_symu | 0.66 / 0.68 | +0.00 / -1.25 | -12.4 | -116 / -18.6 | -29.1 | -3.80 | 11.9 / -31.0 |
| s_law08 | 0.66 / 0.68 | -0.00 / -1.24 | -12.4 | -116 / -20.5 | -29.5 | -4.04 | 12.1 / -28.3 |
| s_all | 0.66 / 0.68 | +0.03 / -1.20 | -12.4 | -116 / -20.5 | -29.1 | -3.80 | 11.9 / -31.0 |
| s_allmk | 0.61 / 0.62 | -0.23 / -1.53 | -14.0 | -116 / -20.9 | -29.1 | -3.80 | 11.9 / -31.0 |

The ring H2 at RES 20 is -41.2 dB (combo, s_det, s_law08) and -44.7 dB (s_symu, s_all,
s_allmk); the passband H2 at 0 dBFS -28.3 and -31.0 dB. The static pitch offset (-3.8 to
-4.0 cents) is the thermal sag's steady part, to be folded into `ladderPitchTrim` as
section 5 P4 says; the 5-cent bar is then read on the trimmed pitch. CPU, ladder channel
in the harness (60 s of noise at RES 20, best of three): shipped 0.86 s, combo 1.08-1.10,
every s_ variant 1.07-1.11, i.e. unchanged by the softening; the +25 % is still the
prototype's per-2x-sample breathing (section 7's +12 % target stands).

What s_all keeps from the combo: the passband and ring H2 (-31 / -45 dB), the breathing
(ring ducks 5-6 dB into each kick at RES 20 and swells back, now over about 300 ms), the
RES 17 singing (-20.5 dBFS free ring), the thermal sag. What it changes: the ring at RES
18.5 sits at the SVF 24's level (-18.8 against -18.1 dBFS) instead of 3 dB above it, the
intermodulation at the kick's pitch is back at the shipped ladder's level (-24.1 / -24.4
against shipped -25.6 / -34.5 and combo -20.8 / -23.4), the breathing no longer leaves
broadband products, and the ring's DC is blocked.

### 9.3 Recommendation

Take **s_all**: symmetric input pair with the four stage-output biases kept, law top t^0.8,
breathing detector with 5 ms attack, 300 ms release and a 15 ms envelope smoother, and the
8 Hz HP on the LP taps. It removes everything the measurement could attribute to the
harshness except the part that is the ladder's own (the shipped ladder's intermodulation
is already 10-20 dB above the SVF's; that is the transistor pair doing its job). If the
user still wants the ring quieter, s_allmk (make-up reference 1.47) takes 1.6 dB off the
ring at every RES above 16.5 (RES 20 oscillation -14.0 dBFS, inside the window; the HP 24
-> SVF oscillating handover dip, bar -3 dB, must be re-measured, it was -0.65 dB at
reference 1.75 and -3.29 at 1.2). Renders for the ear are listed in 9.4.

Bars to add on top of section 7's: ring x body sideband at +52 Hz re ring at RES 20 on the
loop at most -22 dB (s_all -24.4; the SVF is -52, the shipped ladder -34.5); loop 2-5 kHz
band at RES 20 under -150 dBFS (the breathing must not leave products); RES 18.5 ring before
the next kick within 2 dB of the SVF 24's.

### 9.4 Renders (same scaling and material as section 8)

`/private/tmp/claude-501/-Users-grandcru-git-groovy-box/130f33ae-d692-4092-8e32-645491e49368/scratchpad/wav/`:
`kickloop_res17_<v>.wav`, `kickloop_res18.5_<v>.wav`, `kickloop_res20_<v>.wav`,
`bass_res18.5_<v>.wav`, `sweep60-3000_res18.5_<v>.wav` for `<v>` in `ladder_combo`,
`ladder_soft_det`, `ladder_soft_symu`, `ladder_soft_all`, `ladder_soft_allmk` (and the
section 8 `svf24` and `ladder_shipped` references).

## References

- [Hu04] A. Huovilainen, "Non-linear digital implementation of the Moog ladder filter",
  DAFx-04. https://dafx.de/paper-archive/2004/P_061.PDF (tanh(V / 2 Vt) stages, 2x
  oversampling, resonance tuning compensation; "the 'warmth' is determined by the input
  amplitude", as quoted in the 2026-10-19 research).
- [VH06] V. Välimäki, A. Huovilainen, "Oscillator and filter algorithms for virtual analog
  synthesis", Computer Music Journal 30(2), 2006 (simplifications of [Hu04]; cited through
  the Aalto listing https://aaltodoc.aalto.fi/items/08b88f1e-4cc4-4dee-a53f-8aa63c5c5da4, not
  retrieved today).
- [DV14] S. D'Angelo, V. Välimäki, "Generalized Moog ladder filter: Part I, Linear analysis
  and parameterization" and "Part II, Explicit nonlinear model through a novel delay-free
  loop implementation method", IEEE/ACM TASLP 22(12), 2014 (Part II: a delay-free loop
  method that keeps the linear response around an operating point). Their 2013 ICASSP paper
  was not located today.
- [He06] T. Hélie, "On the use of Volterra series for real-time simulations of weakly
  nonlinear analog audio devices: application to the Moog ladder filter", DAFx-06; and
  "Volterra series and state transformation for real-time simulations of audio circuits
  including saturations: application to the Moog ladder filter", IEEE TASLP 2010.
  https://dafx.de/paper-archive/details/EfFL_ieSE86iALnDmKHyNg (alias-free truncated
  series; too costly for this product, kept as the reference for the even-order terms).
- [Oy26] H. Oyama, "Quantifying nonlinear behavior in digital Moog ladder filters",
  DAFx-26. https://www.dafx.de/paper-archive/2026/papers/DAFx26_paper_29.pdf (linear
  response comparisons hide nonlinear differences; earlier-stage nonlinearities carry the
  harmonic behaviour; boundary-only saturation loses the cutoff shift).
- [SS96] T. Stilson, J. O. Smith, "Analyzing the Moog VCF with considerations for digital
  implementation", ICMC 1996. https://ccrma.stanford.edu/~stilti/papers/moogvcf.pdf
- [Za20] V. Zavalishin, "The Art of VA Filter Design", rev. 2.1.2 (ladder DC gain 1 / (1 +
  k), compensation, loop saturation). https://www.discodsp.net/VAFilterDesign_2.1.2.pdf
- [AS-RS100] Analogue Systems RS100 / RS100S manual (pair matching: early Moog filters
  hand-matched every pair, later only the top and bottom pairs; mismatch "most noticeable
  at high resonance or during self-oscillation").
  https://www.analoguesystems.co.uk/images/AS_manuals/RS100S.pdf
- [E490] Synthesis Technology E490 manual ("the output amplitude drops as resonance rises,
  and resonance drops as amplitude rises"; the level / resonance sweet spot).
  https://synthtech.com/docs/E490_manual.pdf
- [SOS-AJH] Sound On Sound, AJH MiniMod Transistor Ladder Filter review (emphasis weakens
  at low cutoff). https://www.soundonsound.com/reviews/ajh-synth-minimod-transistor-ladder-filter
- [SOS-Diva], [KVR-Diva] as in the 2026-10-21 research (Diva's ZDF ladder "deep and
  squelchy"; u-he on feedback attenuation at the bottom end).
  https://www.soundonsound.com/reviews/uhe-diva , https://www.kvraudio.com/forum/viewtopic.php?p=5628749
- [Moog-forum] Moog Music forum, "non-linear resonance" (resonance disappears as cutoff
  falls on a Minimoog). https://forum.moogmusic.com/t/non-linear-resonance/15416
- Measured here: the scratch harness over the branch's `Sources/GroovyDSP` and the
  variants listed in section 8.
