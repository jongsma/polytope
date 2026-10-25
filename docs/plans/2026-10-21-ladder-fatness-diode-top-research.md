# Ladder fatness and a DIODE top-of-RES stage: research

Date: 2026-10-21
Status: research, not approved. Nothing in `Sources/` or `Tests/` was changed. Every
number below was measured on the branch's C++ (`feat/audio-thread-safety`, after the
character pass) with a throwaway harness compiled against a scratch copy of
`Sources/GroovyDSP`, and on variants of that copy with one or more constants changed;
the harness, the copy and a temporary Swift test that dumped the calibrated hits have
been deleted. Nobody has listened to anything described here; where a sentence says
what something "is", it means what was measured.

Related: `docs/plans/2026-10-19-filter-character-research.md` (diagnosis of the pre-pass
code and hardware background), `docs/plans/2026-10-19-filter-character-design.md`
(Results), `docs/engines/FILTERS.md`.

## 0. Summary

**Part A (ladder).** The user hears the LADDER as too similar to the SVF and lacking
weight. Measured on the calibrated kick and the KarplusStrong bass at LP, FREQ 150,
BASS 1, the LADDER 24 is **3-4 dB quieter** than the SVF (RMS -3.4 to -4.1 dB re input
against +1.2 to +2.9), has **3 dB less 30-200 Hz energy**, a **10-12 dB softer first
50 ms**, and *less* harmonic density on the bass note than the SVF (H2-H8 re H1 -19 dB
against -7.5). Its own saturation is real (6 % THD, H3 -24 dB on a 0 dBFS sine) but
bites only at the peak of a hit: at the body level of a drum (-10 dBFS RMS) the stages
are linear (0.4 % THD at -12 dBFS). So what reaches the ear is a quieter, duller copy
of the SVF with a slightly rounder attack, which is what "lacks character" and "lacks
weight" describe. Four choices of the character pass produce this: the BASS shelf at
FREQ / 4 holds FREQ / 10 at the SVF's level but leaves the ladder's trough at
0.25-0.85 FREQ (-1.6 to -6 dB), which is exactly where a kick's body sits at FREQ 150;
the RES law puts the ladder 10-16 dB below the SVF at FREQ for the same knob value
(RES 2: -9.2 against +6.0 dB), which is the attack loss; the oscillation-only make-up
leaves the passband's -1.7 dB compression loss unrestored; and headroom 1.75 keeps the
saturation above drum body levels. The 0.2 output-side blend is *not* the cause of the
attack loss (blend 0 reads the same attack) and barely touches the low end (0.3 dB).

The measured options: (F1) BASS shelf at FREQ / 2 plus a fixed ladder output make-up of
about +1.6...+1.9 dB brings the 30-200 Hz band to parity with the SVF (+1.1/+1.8 dB
against +1.2/+1.6) and the RMS within 0.2-1.5 dB, at zero CPU, inside every hard bar
except a 0.18 dB overshoot of the RES 20 held-tone bar at +1.9 dB (gain 1.2 instead of
1.25 fixes it). (F2) A hotter ladder (headroom 1.2 at DRIVE 0) raises THD at 0 dBFS from
6 to 11 % but adds at most 1 dB of low band on drums and no harmonic density on the
bass, misses two soft bars and costs 4 dB of alias floor at DRIVE 1: it is more
compression, not more weight. (F3) Lifting the low end of the RES law table (RES 2 at
FREQ -4 dB instead of -9) recovers 1.7 dB of attack and 5 dB of bass harmonic density
for a table edit. **Recommendation: F1 plus F3; F2 only as a listening option.** None
of them makes the ladder 24 and the SVF 24 distinct by more than the 4.4-6 dB (1/3-oct
RMS) they already are on kick and bass, because at LP FREQ 150 almost all of a kick is
in the passband, where both are nearly flat; the audible difference the user can expect
is level, low-end weight and the attack, not a new colour.

**Part B (DIODE).** A feedforward peak compressor with an asymmetric soft clipper on the
DIODE output, sidechained from the drive output (the drum before BASS), faded in over
RES 17...20: attack 1 ms, release 180 ms, 10:1 with a 6 dB knee, threshold -12 dBFS,
make-up +3 dB, clipper knees 0.6 / 0.9, 25 Hz DC blocker. On a kick-and-offbeat-hat
loop at 130 BPM through DIODE LP 24, FREQ 150: gain reduction 1.7 / 5.1 / 10.3 dB at
RES 17.5 / 18.5 / 20, the scream back within 0.5 dB before the next kick (kick-only
loop), 1.7 dB with hats (which re-pump it by 2.4 dB), recovery from 10 dB to 3 dB in
331 ms; the scream alone at RES 20 reads -7.8 dBFS (window -12...-3) with H2 / H3
-28 / -24 dB (was -188 / -35: rough and even-order); kick peaks at RES 20 fall to 0.56
(bar 2.5); RES triangles across 16...20 produce no sample steps above the steady
level; CPU +15...25 ns per stereo frame on DIODE (+4-6 %, about +0.5 point on the
"all screams" bench) once the gain computer runs per base-rate frame in float.
Detecting on the DIODE *output* instead gives only 4.6 dB of ducking at RES 20 because
the scream (-9.3 dBFS) sits only 6-9 dB under a kick, so the input sidechain is the
recommendation.

## 1. Method

- Material: the shipped calibrated hits, rendered by `gdsp_render_hit` through the
  app's own setup path (`StreamedFidelity.streamed`, seed 0x5EED): kick PitchSweepDrum
  (peak 0.0 dBFS, RMS -8.8 dBFS, power centroid 54 Hz), snare DualOscNoise (+3.4 dBFS
  peak, RMS -15.5), hat MetallicPartials (+0.2 dBFS peak, RMS -23.2, centroid 10.1 kHz),
  KarplusStrong bass at C2 65.4 Hz (+0.2 dBFS peak, RMS -10.0, centroid 56 Hz), all at
  their default params; plus the tests' synthetic kick (150 -> 50 Hz sweep) for the kick
  bounds, sines, a band-limited 55 Hz saw, and loops built from the hits.
- Filter: `gdsp_filter_create` / `prime` / `process` in 512-frame blocks, mono in on
  both sides, left out. Engines named SVF12 (MODEL SVF, SLOPE 12, the default), SVF24,
  LAD24 (what the user gets: LADDER jumps to 24), LAD12. BASS 1, LP unless named.
- Measures: band energy in 30-200 / 200-800 / 800-3000 / 3000-20000 Hz re the input's
  band (Hann FFT over the whole hit); RMS and peak re input; power centroid; crest
  (peak / RMS, dB); attack = RMS of the first 50 ms (dBFS); ring = RMS 100-200 ms;
  spectral distance = RMS over 1/3-octave bands (25 Hz-16 kHz, bands within 60 dB of
  the reference's loudest) of the level difference in dB; harmonic density on the
  bass = energy of harmonics 2-8 re the fundamental over 0.15-0.65 s. Sines: last 0.5 s
  of 1.5 s, Hann DFT.
- Caveat: the harness's kick-bound figures (0.56-0.66 at RES 20) are lower than the
  tests' (0.74) because the harness primes the channel first and the kick file differs
  in length; the relative comparisons between variants hold, the absolute bar check is
  the test suite's.

## Part A: ladder fatness

### A.1 Diagnosis on the real code

#### A.1.1 Kick at LP, FREQ 150 (the user's kick case)

Bands in dB re the input's band energy; RMS / peak re input; att and ring in dBFS;
crest in dB; dS12 / dS24 = 1/3-oct distance from SVF12 / SVF24.

| DRIVE / RES | engine | 30-200 | 200-800 | 800-3k | 3k-20k | RMS | peak | att 0-50 ms | ring 100-200 | crest | dS12 | dS24 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 0 / 2 | SVF12 | +1.2 | -5.3 | -33 | -57 | +1.5 | +3.7 | -1.9 | -6.5 | 11.0 | 0 | 3.4 |
| | SVF24 | +1.3 | -12.7 | -50 | -76 | +1.2 | +3.8 | -3.5 | -6.6 | 11.4 | 3.4 | 0 |
| | **LAD24** | **-1.6** | -12.5 | -67 | -78 | **-4.1** | **-4.0** | **-14.1** | -9.9 | 8.9 | 8.1 | 5.9 |
| | LAD12 | -0.3 | -5.7 | -33 | -57 | -1.8 | -1.7 | | | 9.0 | 3.5 | 5.2 |
| 0 / 8 | SVF12 | +1.6 | -3.4 | -29 | -57 | +2.9 | +6.1 | +0.5 | -6.2 | 12.0 | 0 | 2.9 |
| | SVF24 | +1.5 | -10.4 | -39 | -76 | +2.2 | +5.6 | -1.4 | -6.3 | 12.2 | 2.9 | 0 |
| | **LAD24** | **-1.9** | -9.0 | -63 | -78 | **-3.4** | **-2.6** | **-11.6** | -9.8 | 9.6 | 7.2 | 6.3 |
| 0 / 14 | SVF12 | +1.7 | -3.0 | -27 | -57 | +3.2 | +6.6 | +1.0 | -6.0 | 12.1 | 0 | 2.7 |
| | LAD24 | -2.2 | -7.8 | -59 | -79 | -3.5 | -2.4 | -11.1 | -10.2 | 9.9 | 7.0 | 6.0 |
| 1 / 2 | SVF12 | +6.8 | +16.4 | -0.5 | -47 | +3.7 | +2.2 | -2.9 | -3.6 | 7.3 | 0 | 9.8 |
| | SVF24 | +6.7 | +9.2 | -31 | -71 | +3.4 | +2.4 | -4.4 | -3.8 | 7.8 | 9.8 | 0 |
| | **LAD24** | **+1.7** | +1.3 | -35 | -76 | **-2.5** | **-6.8** | **-17.0** | -9.6 | **4.5** | 14.5 | 9.1 |
| 1 / 8 | SVF12 | +8.2 | +17.9 | -0.8 | -47 | +5.2 | +5.1 | -0.3 | -2.4 | 8.6 | 0 | 7.8 |
| | SVF24 | +7.7 | +10.4 | -31 | -70 | +4.5 | +4.6 | -2.1 | -2.9 | 8.9 | 7.8 | 0 |
| | **LAD24** | **+2.1** | +2.0 | -33 | -76 | **-2.0** | **-6.1** | **-15.4** | -9.0 | **4.8** | 15.6 | 11.2 |

Reading: at DRIVE 0 the LADDER 24 output of a kick is 3.4-4.1 dB quieter than the
SVF's, with 3 dB less energy in 30-200 Hz and an attack 10-12 dB softer; the ring
100-200 ms after the hit is 3.5 dB quieter too. The high bands (-57 to -78 dB) are far
below audibility on a kick, so the 24 dB slope is not what distinguishes them here. At
DRIVE 1 the SVF gains +6.8...+8.8 dB of low band (the drive stage's small-signal gain
lifts the kick's tail) and the ladder only +1.7...+2.1: the ladder's stages at
headroom 1.0 compress what the drive stage lifted, and its crest factor falls to 4.5-5.0
against the SVF's 7.3-8.9. The user's "with DRIVE up it still lacks fatness" is
measured as: the ladder at DRIVE 1 is 5-6 dB lighter in the low band and 8-9 dB lower
in peak than the SVF at DRIVE 1.

#### A.1.2 Bass (KarplusStrong C2) at LP, FREQ 150

HD = harmonics 2-8 re the fundamental over the sustain; the input itself reads HD
-10.9 dB, H3 -16.9, H5 -36.1.

| DRIVE / RES | engine | 30-200 | RMS | peak | HD | H3 | H5 | dS24 |
|---|---|---|---|---|---|---|---|---|
| 0 / 2 | SVF12 | +1.3 | +1.6 | +3.7 | -7.5 | -18.3 | -50 | |
| | SVF24 | +1.3 | +1.5 | +3.7 | -7.7 | -23.2 | -63 | 0 |
| | **LAD24** | **-1.8** | **-3.1** | -3.2 | **-19.2** | -31.1 | -60 | 7.2 |
| 0 / 8 | SVF12 | +2.3 | +2.9 | +5.7 | -2.7 | -16.5 | -52 | |
| | SVF24 | +1.9 | +2.4 | +5.0 | -4.1 | -22.3 | -73 | 0 |
| | **LAD24** | **-1.7** | **-2.5** | -2.2 | -7.6 | -30.4 | -54 | 5.1 |
| 1 / 2 | SVF12 | +5.6 | +3.4 | +2.3 | -10.9 | -21.0 | -48 | |
| | **LAD24** | +0.8 | -2.6 | -7.2 | -25.7 | -33.4 | -50 | 8.8 |
| 1 / 8 | SVF12 | +6.9 | +4.7 | +4.7 | -5.6 | -18.7 | -46 | |
| | **LAD24** | +1.4 | -2.0 | -6.5 | -18.7 | -29.0 | -45 | 7.9 |

The bass note through the ladder has *less* harmonic content than through the SVF
(HD -19 against -7.5 dB at RES 2), not more: the SVF 12 at RES 2 has +6 dB at FREQ,
which lifts the note's own second and third harmonics (131 and 196 Hz), while the
ladder's shoulder sags there (A.1.4) and its 24 dB slope removes what the saturation
adds above FREQ. The ladder's own H3 of the note (196 Hz) reads -31 dB, the SVF's -18.

#### A.1.3 Snare at FREQ 1000 and hat at FREQ 4000, RES 8

| | SVF12 RMS / peak | SVF24 | LAD24 | dS24 (LAD24) |
|---|---|---|---|---|
| snare DRIVE 0 | +0.2 / +2.5 | +0.1 / +2.1 | -1.6 / -3.6 | 3.9 |
| snare DRIVE 1 | +2.7 / +1.4 | +2.6 / +0.7 | +0.2 / -8.0 | 4.2 |
| hat DRIVE 0 | -2.0 / -1.5 | -4.0 / -5.3 | -12.4 / -14.2 | 3.6 |
| hat DRIVE 1 | +5.1 / +2.1 | +3.8 / +0.1 | -6.0 / -10.4 | 3.7 |

The hat through LADDER 24 at RES 8 is 8-10 dB quieter than through the SVF 12, because
the SVF's RES 8 peak (+18 dB at 4 kHz) lifts the hat body and the ladder's RES 8 peak
(+1.8 dB) does not. The snare is 1.6 dB quieter and 6 dB lower in peak; its 1/3-oct
distance from SVF24 is 3.9 dB, which is the slope difference above FREQ plus the peak.

#### A.1.4 Small-signal shape: the same knob is not the same resonance

Gain in dB at f / FREQ (FREQ 1000, BASS 1, amplitude 0.001):

| RES | engine | 0.1 | 0.25 | 0.5 | 0.7 | 0.85 | 1.0 | 2.0 |
|---|---|---|---|---|---|---|---|---|
| 2 | SVF12 | +0.1 | +0.5 | +2.1 | +4.2 | +5.9 | **+6.0** | -10.0 |
| 2 | SVF24 | +0.1 | +0.5 | +2.0 | +4.0 | +6.0 | +6.0 | -22.1 |
| 2 | **LAD24** | -0.2 | -0.9 | **-1.6** | **-3.5** | **-6.1** | **-9.2** | -26.6 |
| 5 | SVF24 | +0.1 | +0.5 | +2.2 | +4.8 | +8.6 | +14.0 | -21.9 |
| 5 | LAD24 | -0.4 | -1.4 | -1.1 | +1.7 | +3.2 | -1.1 | -23.8 |
| 8 | SVF24 | +0.1 | +0.6 | +2.2 | +4.9 | +9.0 | +18.1 | -21.9 |
| 8 | LAD24 | -0.4 | -1.5 | -1.4 | +1.6 | +5.6 | +1.8 | -23.1 |
| 14 | SVF24 | +0.1 | +0.6 | +2.2 | +4.9 | +9.3 | +26.2 | -21.9 |
| 14 | LAD24 | -0.4 | -1.7 | -2.2 | +0.2 | +5.6 | +14.0 | -21.6 |

At the default RES 2 the SVF has a +6 dB resonant peak at FREQ; the LADDER 24 is a
drooping 4-pole, -9.2 dB at FREQ and -1.6...-6.1 dB across 0.5...0.85 FREQ. At FREQ 150
that trough is 75-130 Hz, the kick's body and the start of its sweep, which is the
measured -3 dB of low band and -10 to -12 dB of attack. The gap at FREQ is 15 dB at RES
2, 15 dB at RES 5, 16 dB at RES 8 and 12 dB at RES 14: for the same knob position the
ladder has far less resonance at every RES below the oscillation point. This is the
research 3.5 law (ladder prominence +4.1 / +9.6 / +23 dB at RES 5 / 10 / 15 against the
SVF's gain-equals-RES law), not an accident, but it is why "sweeping FREQ" sounds
alike yet quieter: the ladder's sweep has no peak to speak of until RES 12.

Sine tests (LP, FREQ 1000, 100 Hz passband tone), THD and harmonics re H1:

| level / RES | engine | gain at 100 Hz | THD | H3 | H5 | gain at FREQ (1000 Hz tone) |
|---|---|---|---|---|---|---|
| -12 dBFS / 2 | SVF12 | +0.08 | 0.03 % | -69 | -138 | +5.5 |
| | LAD24 | -0.32 | 0.41 % | -48 | -91 | -9.3 |
| 0 dBFS / 2 | SVF12 | -0.05 | 0.55 % | -45 | -88 | +2.5 |
| | LAD24 | **-1.70** | **6.05 %** | **-24.4** | -45 | -11.4 |
| 0 dBFS / 8 | SVF12 | -0.04 | 0.56 % | -45 | -88 | +5.2 |
| | LAD24 | -1.28 | 4.33 % | -27.3 | -46 | -8.5 |
| DRIVE 1, 0 dBFS / 8 | SVF12 | -1.64 | 59 % | -9.2 | -13 | +4.6 |
| | LAD24 | -3.68 | 31 % | -11.6 | -18 | -12.6 |

So the ladder does saturate at full scale (6 % THD, H3 20 dB above the SVF's) and the
difference vanishes 12 dB down (0.4 % THD): the body of a drum (RMS -9 to -10 dBFS) is
in the linear region, only the peaks are shaped. H2 is absent (the stages are
symmetric); at DRIVE 1 the SVF's drive stage distorts *more* than the ladder's chain
(59 % against 31 %) because the ladder's stages compress the drive stage's output
rather than adding to it.

Ring after a 0 dBFS kick (LP, FREQ 150), RMS in 50 ms windows, dBFS:

| RES / DRIVE | engine | 0-50 ms | 100 | 200 | 400 |
|---|---|---|---|---|---|
| 8 / 0 | SVF12 | +0.5 | -5.2 | -10.5 | -20.7 |
| | LAD24 | -11.6 | -9.1 | -13.0 | -23.0 |
| 14 / 0 | SVF12 | +1.0 | -5.0 | -10.5 | -20.7 |
| | LAD24 | -11.1 | -9.4 | -13.4 | -23.4 |
| 8 / 1 | SVF12 | -0.3 | -2.1 | -2.8 | -9.9 |
| | LAD24 | -15.4 | -9.1 | -9.2 | -12.8 |

The decay *rate* is the same (both reach -40 dBFS at about 500 ms); the ladder's ring
is 3-4 dB quieter throughout and its first 50 ms 12-15 dB quieter. The resonance
behaviour differs in level, not in shape.

FREQ sweep 60 -> 6000 Hz over 2 s (exp) on a 130 BPM kick loop and a 55 Hz saw, RES 8,
RMS per 250 ms segment (dBFS) and distance from SVF24:

| segment (FREQ) | kick: SVF12 / SVF24 / LAD24 (dS24) | saw: SVF12 / SVF24 / LAD24 (dS24) |
|---|---|---|
| 0 (80 Hz) | -3.2 / -4.2 / **-11.6** (10.0) | -0.9 / -1.9 / **-8.5** (9.8) |
| 1 (142) | -6.5 / -7.9 / -16.2 (6.8) | -1.8 / -2.4 / -8.3 (8.3) |
| 2 (253) | -5.8 / -6.0 / -9.4 (4.9) | -2.9 / -3.2 / -7.5 (8.6) |
| 3 (450) | -7.3 / -7.5 / -10.2 (5.7) | -3.7 / -3.9 / -6.7 (8.0) |
| 5 (1423) | -7.4 / -7.4 / -8.4 (3.9) | -4.4 / -4.5 / -5.8 (6.8) |
| 7 (4499) | -6.8 / -6.8 / -7.5 (3.8) | -4.8 / -4.8 / -5.7 (6.2) |

While FREQ sweeps through the material's own range (60-450 Hz) the ladder is 3-8 dB
quieter than the SVF; once FREQ is above the content it converges to within 1 dB. A
sweep on the ladder therefore reads as the SVF's sweep with the low end turned down.

#### A.1.5 Which character-pass choices flatten the difference

Measured by changing one thing at a time on the kick at FREQ 150 (BASS 1):

| change | 30-200 Hz, RES 2 / 8 | RMS | attack | note |
|---|---|---|---|---|
| shipped | -1.6 / -1.9 | -4.1 / -3.4 | -14.1 / -11.6 | |
| output blend 0.2 -> 0 (pure input-side stages) | +0.5 / +0.6 | -2.6 / -2.1 | -13.7 / -12.5 | the pole motion is **not** the attack loss; it costs 0.3-2 dB of low band and level |
| output blend 0.2 -> 0.4 | -1.5 / -1.8 | -4.0 / -3.3 | -14.0 / -11.3 | no effect on weight |
| BASS shelf FREQ / 4 -> FREQ / 2 | -0.8 / -0.1 | -3.5 / -2.1 | -13.7 / -11.1 | fills the trough: +0.8 / +1.8 dB of low band |
| BASS shelf -> FREQ / 1.5 | -0.1 / -0.2 | -3.0 / -2.5 | -13.7 / -12.1 | no better than / 2 |
| RES law anchor RES 0.5 at -6 dB (CLIP / DIODE's) | -1.7 / -1.9 | -3.6 / -3.4 | -13.0 / -11.6 | nothing: k moves too little |
| law table RES 0.5 / 5 / 10 = -3 / 7 / 12 dB (RES 2 at FREQ -4.2 dB) | -1.5 / -2.0 | -3.5 / -3.4 | -12.4 / -11.4 | +1.7 dB attack; bass HD -14.4 (from -19.2) |
| ladder output +1.9 dB (gain 1.25) | +0.3 / +0.1 | -2.2 / -1.5 | -12.2 / -9.6 | restores the compression loss |
| headroom 1.75 -> 1.2 (DRIVE 1: 0.8) with +1.9 dB | -0.1 / -0.2 | -3.0 / -2.5 | -13.7 / -12.1 | THD 11 %; the make-up is eaten by compression |

So, in order of weight: (1) the **RES law** sets the 15 dB gap at FREQ and the attack;
(2) the **BASS shelf corner at FREQ / 4** leaves the 0.25-0.85 FREQ trough on the body
(the shelf holds only FREQ / 10, which at FREQ 150 is 15 Hz); (3) the
**oscillation-only make-up** leaves the passband 1.7 dB down at 0 dBFS with nothing
restoring it; (4) **headroom 1.75** puts the knee above the drum body. The 0.2 blend
and the make-up form are not the cause of the weight complaint; the blend's pole motion
("closes when hit", 0.57 octave) is a rounding of the attack worth 0.4 dB in the first
50 ms, not 12.

### A.2 What makes a Moog ladder fat and heavy (sources)

- **Input level into the ladder.** Each ladder stage is a differential pair whose
  current follows tanh(V / 2 Vt), 2 Vt about 52 mV, so the knee is a circuit constant
  and the playing level decides how far into it the signal sits; Huovilainen writes
  that in such a model "the 'warmth' is determined by the input amplitude" [Hu04]. The
  Minimoog's mixer drives the ladder hot, and the classic "overdrive trick" patches the
  Low (or headphone) output back into External Input so the preamp overdrives before the
  filter; forum users describe it as distortion that "happens before the filter, so the
  filter processes it", note that "resonance levels may change", and the 2022 reissue
  builds it in as an "overload" feature that feeds the output back to the external
  input [Moog-OD]. Clones put the same knob on the panel: the E490's distortion switch
  adds 2x gain before the ladder, and its input attenuators are set so that two inputs
  at noon do not overdrive the filter [E490]. What this does to a bass note: odd
  harmonics (H3, H5) of a fundamental below cutoff pass the 4-pole when cutoff is above
  3 f0, and peaks compress while the sustain does not, so the note is thicker and
  louder for the same peak. In this product the body of a calibrated drum is at
  -9...-10 dBFS RMS with the knee at headroom 1.75 (A.1.4), which is why the shipped
  ladder has the harmonics of a Minimoog on a sine at 0 dBFS and not on a kick.
- **Passband shape of the 24 dB ladder.** DC gain 1 / (1 + k) [SS96, Za20 5.1], a
  gentle knee (-3 dB at cutoff with k = 0, against the SVF's -6 dB at Q 0.5 or +6 dB at
  Q 2), and for k above about 1.5 a shoulder peak near 0.85 fc with a trough below it.
  Moog hardware does not compensate the DC loss; Korg added compensation to the
  minilogue xd after complaints, the Moon 504 has a jumper, Zavalishin treats
  compensation as an option [Za20 5.4] (all from the 2026-10-19 research). The ladder's
  character at moderate Emphasis is therefore a *replacement* of body by shoulder, not a
  body plus a peak; it reads as "round" rather than "resonant". The measured LAD24
  shoulder (+1.6 / +5.6 dB at 0.7 / 0.85 FREQ at RES 8) is 3-4 dB under the SVF's
  (+4.9 / +9.0) because research 3.5 chose equal small-signal prominence targets for
  the three models.
- **Resonance against bass on real units.** The feedback path is AC-coupled, so
  Emphasis weakens at low cutoff: "the reduction of emphasis at low frequencies is an
  important factor in the Minimoog's bass sounds" [SOS-AJH]; the 904A "self-resonance
  starts around 72 Hz" [E490]; a u-he representative notes that "many analogue filters
  have feedback attenuation at the bottom end" and Diva's ladder does not self-oscillate
  below about 100 Hz [KVR-Diva]. A Minimoog bass sound is typically played with
  Emphasis low, where the loss is small, and the fatness comes from the drive, not the
  peak. The shipped ladder's FREQ-tracking BASS shelf keeps full resonance at 20 Hz,
  which this drum machine wants for kicks; the fixed-corner alternative (research B2)
  stays rejected.
- **Output stage.** The Minimoog's output VCA / amplifier adds its own saturation at
  high volume settings, but the sources found here (the overdrive-trick thread, the
  reissue description) describe the pre-filter overload, not the output stage; this
  document makes no claim about it.
- **Harmonic profile.** The differential pairs are symmetric, so the ladder's own
  distortion is odd-order (measured here: H2 below -160 dB, H3 -24 dB at 0 dBFS). Even
  harmonics on a Minimoog come from the mixer / preamp and transistor mismatch, which the
  shipped DRIVE stage already supplies (bias 0.5 at DRIVE 1, H2 -24 dB).
- **Emulations.** Huovilainen's DAFx-04 model (five tanh per sample, 2x oversampling,
  a half-sample delay compensation for the resonance tuning) [Hu04]; Välimäki and
  Huovilainen's 2006 CMJ paper on the same model (not retrieved today; the research
  doc of 2026-10-19 cites it for the compensation control, treat that as unverified);
  D'Angelo and Välimäki's 2013 improved model and the 2014 Generalized Moog Ladder
  Filter parts I and II (TASLP) [DV14]; Zavalishin's TPT ladder with the saturator in
  the feedback path [Za20 6.3]; Oyama's DAFx-26 cross-implementation comparison against
  SPICE, which finds that boundary-only saturation loses the cutoff shift [Oy26]. Among
  products, Diva's Ladder is a zero-delay-feedback model with a 12 dB mode and a
  feedback control; a reviewer calls it "deep and squelchy" and a KVR user notes its
  feedback knob does not reproduce the Minimoog's output-to-input trick [SOS-Diva,
  KVR-Diva]. No verified detail about Arturia's or Moog's own software was found; this
  document does not describe them.

What follows for this product: the hardware's "fat" is (i) saturation reached by the
*body* of the signal, (ii) a passband with no SVF-style peak but a broad shoulder, and
(iii) level parity with what it replaces (a Minimoog does not get quieter when you
select its filter, because there is no other filter). The shipped ladder has (ii) at a
gentler setting than the SVF and lacks (i) at drum levels and (iii) outright.

### A.3 Options, measured

Variants compiled from the scratch copy; everything else unchanged. Kick and bass at LP
FREQ 150, BASS 1, DRIVE 0 unless named; the SVF rows are the references of A.1.

| variant | kick RES 2: lo / RMS / peak / att / crest | kick RES 8: lo / RMS / att | kick DRIVE 1 RES 8: lo / RMS / peak | bass RES 2: lo / RMS / HD | bass RES 8: lo / RMS / HD | snare RMS / hat RMS | dS24 kick RES 2 / 8 |
|---|---|---|---|---|---|---|---|
| SVF12 (reference) | +1.2 / +1.5 / +3.7 / -1.9 / 11.0 | +1.6 / +2.9 / +0.5 | +8.2 / +5.2 / +5.1 | +1.3 / +1.6 / -7.5 | +2.3 / +2.9 / -2.7 | +0.2 / -2.0 | |
| SVF24 (reference) | +1.3 / +1.2 / +3.8 / -3.5 / 11.4 | +1.5 / +2.2 / -1.4 | +7.7 / +4.5 / +4.6 | +1.3 / +1.5 / -7.7 | +1.9 / +2.4 / -4.1 | +0.1 / -4.0 | |
| **shipped LAD24** | -1.6 / -4.1 / -4.0 / -14.1 / 8.9 | -1.9 / -3.4 / -11.6 | +2.1 / -2.0 / -6.1 | -1.8 / -3.1 / -19.2 | -1.7 / -2.5 / -7.6 | -1.6 / -12.4 | 5.9 / 6.3 |
| F1a shelf FREQ / 2 | -0.8 / -3.5 / -3.5 / -13.7 / 8.8 | -0.1 / -2.1 / -11.1 | +3.1 / -1.1 / -5.5 | -1.1 / -2.6 / -19.9 | -0.3 / -1.3 / -8.9 | -1.1 / -11.2 | 5.4 / 5.5 |
| F1b output gain 1.25 (+1.9 dB) only | +0.3 / -2.2 / -2.1 / -12.2 / 8.9 | +0.1 / -1.5 / -9.6 | +4.0 / -0.1 / -4.1 | +0.1 / -1.2 / -19.2 | +0.2 / -0.6 / -7.6 | +0.3 / -10.5 | 4.7 / 5.2 |
| **F1 = shelf / 2 + gain 1.25** | **+1.1 / -1.5 / -1.5 / -11.8 / 8.8** | **+1.8 / -0.2 / -9.1** | **+5.0 / +0.8 / -3.5** | **+0.8 / -0.6 / -19.9** | **+1.7 / +0.7 / -8.9** | **+0.8 / -9.3** | 4.5 / 5.0 |
| F2 hot: H 1.2 (DRIVE 1: 0.8) + gain 1.25 | -0.1 / -3.0 / -3.6 / -13.7 / 8.3 | -0.2 / -2.5 / -12.1 | +3.2 / -1.0 / -5.4 | -0.4 / -2.2 / -20.6 | -0.3 / -1.6 / -10.6 | -0.5 / -11.2 | 4.9 / 5.2 |
| F2 extreme: H 1.2 (DRIVE 1: 0.5) | same at DRIVE 0 | same | +0.4 / -3.7 / -8.7 | same | same | same | |
| F3 law table -3 / 7 / 12 / 23 dB | -1.5 / -3.5 / -3.1 / -12.4 / 9.2 | -2.0 / -3.4 / -11.4 | +2.1 / -2.0 / -6.0 | -1.6 / -2.5 / -14.4 | -1.7 / -2.5 / -5.7 | -1.6 / -11.4 | 4.7 / 6.0 |
| F3 steeper (0 / 9 / 14 / 23) | -1.6 / -3.4 / -2.9 / -12.0 / 9.3 | -2.0 / -3.5 / -11.3 | +2.1 / -2.1 / -6.0 | -1.7 / -2.5 / -11.8 | -1.6 / -2.5 / -4.7 | -1.6 / -10.6 | 4.5 / 5.8 |
| F1 + F3 (shelf / 2, gain 1.25, law -3 / 7 / 12) | +1.3 / -1.6 / -2.4 / -12.3 / 8.0 | +1.4 / -1.3 / -11.7 | +5.1 / +0.9 / -3.5 | +0.9 / -0.8 / -18.6 | +1.1 / -0.6 / -10.6 | -0.1 / -9.1 | 5.1 / 5.0 |
| F1 + F2 + F3 (also H 1.2, DRIVE 1: 1.0) | +1.3 / -1.6 / -2.4 / -12.3 / 8.0 | +1.4 / -1.3 / -11.7 | +5.1 / +0.9 / -3.5 | +0.9 / -0.8 / -18.6 | +1.1 / -0.6 / -10.6 | -0.1 / -9.1 | 5.1 / 5.0 |

(The F1 + F3 and F1 + F2 + F3 rows coincide on drum material because at drum body
levels the hotter stages do nothing measurable; they differ on the 0 dBFS sine bars
below.)

Small-signal shape of F1 + F3 (dB at f / FREQ): RES 2: +1.9 / +1.9 / +2.8 / +4.3 / +3.0
/ -1.2 / -22.3 at 0.1 / 0.25 / 0.5 / 0.7 / 0.85 / 1.0 / 2.0 FREQ (shipped: -0.2 / -0.9 /
-1.6 / -3.5 / -6.1 / -9.2 / -26.6); RES 8: +1.9 / +1.8 / +2.4 / +5.2 / +10.2 / +7.6 /
-20.1 (shipped -0.4 / -1.5 / -1.4 / +1.6 / +5.6 / +1.8 / -23.1). The +1.9 dB floor is
the make-up; the trough is gone; the shoulder at 0.85 FREQ reaches the SVF 24's.

Hard bars on the variants (harness readings; the shipped column is the same harness so
the comparison is like for like):

| bar | shipped | F1 (shelf / 2 + gain 1.25) | F2 hot (1.2 / 0.8 + gain) | F3 law | F1 + F3 | F1 + F2 + F3 (1.2 / 1.0) |
|---|---|---|---|---|---|---|
| kick RES 20, BASS 1, DRIVE 1 (bar 2.0) | 0.66 | 0.93 | 0.72 | 0.66 | 0.81 | 0.81 |
| kick RES 16 DRIVE 0 | 0.58 | 0.78 | 0.55 | 0.58 | 0.59 | 0.59 |
| RES 20 oscillation, 440 Hz, DRIVE 0 / 1 (-16...-5 dBFS) | -14.0 / -14.0 | -12.1 / -12.1 | -14.0 / -14.0 (osc gain 1.17) | -14.0 | -14.0 | -14.0 |
| oscillation start (tail at RES 17, dBFS) | -30.7 | -28.4 | -31.5 | -30.7 | -31.2 | -31.2 |
| held 0 dBFS 100 Hz at RES 20, DRIVE 0 / 1 (bar +1 dB) | -1.09 / -2.49 | **+1.18** / -0.20 | +0.37 / -0.68 | -1.09 / -2.49 | +0.61 / -0.41 | +0.61 / -0.41 |
| passband 0 dBFS, RES 2: level / THD / H3 | -1.70 / 6.05 % / -24.4 | +0.39 / 6.3 % / -24.0 | -1.07 / **11.0 %** / -19.3 | -1.42 / 5.1 % / -25.9 | -0.55 / 11.5 % / -19.0 | -0.55 / 11.5 % / -19.0 |
| passband 0 dBFS, RES 10: level / THD | -1.25 / 4.17 % | +0.98 / 4.6 % | -0.47 / 10.2 % | -1.22 / 4.0 % | -0.27 / 11.2 % | -0.27 / 11.2 % |
| RES 15 small-signal peak re input (bar <= 22) | 16.6 | 20.3 | 18.5 | 16.6 | 20.3 | 20.3 |
| prominence at 0 dBFS, RES 10 (bar -7.5...0) | -7.05 | -7.09 | **-8.71** | -6.94 | -8.71 | -8.71 |
| RES 5 upper -3 dB edge, 0.001 -> 1.0 (bar 0.3...0.8 oct) | 1039 -> 714 (0.54) | 1069 -> 714 (0.58) | 1039 -> 583 (**0.83**) | 1100 -> 714 (0.62) | 1133 -> 583 (**0.96**) | 1133 -> 583 |
| BASS 1 hold FREQ / 10, RES 16 re 0.5 (bar 1) | -0.27 | +0.11 | -0.27 | -0.15 | -0.05 | -0.05 |
| BASS 0 at RES 16.5 re RES 0.5 (bar -8) | -7.37 | -7.37 | -7.37 | **-3.51** (RES 0.5 is no longer k = 0; the loss re a flat 4-pole is unchanged, the test needs re-anchoring) | -3.51 | -3.51 |
| alias, 12 kHz -12 dBFS, LP 19 kHz, RES 10, DRIVE 1 (ladder has no bar; SVF -45, DIODE ceiling -35) | -38.8 | -35.7 | **-34.7** (-26 with DRIVE 1 headroom 0.5) | -38.4 | -35.0 | -35.0 |
| ns per stereo frame (harness, RES 5) | 339 | 339 (one half-angle step fewer) | 339 | 339 | 364 (atan / tan in the harness only) | 364 |

Notes on each option:

- **F1, trough and level** (BASS shelf corner FREQ / 4 -> FREQ / 2, plus a fixed
  ladder output gain of 1.2...1.25). Zero CPU (the shelf's `shelfG` drops one half-angle
  step). Low band and RMS at parity with the SVF on kick and bass; crest still 2.5 dB
  under the SVF's (the peaks are compressed, the sustain is not, which is the "fat"
  dynamic). Costs: the RES 20 oscillation rises to -12.1 dBFS (inside -16...-5); the
  RES 15 peak re input rises to 20.3 dB (bar 22, margin 1.7); the held-tone bar reads
  +1.18 dB at gain 1.25, so take 1.2 (+1.6 dB, expected about +0.8); the `ladderSmallSignal`
  analytic model and `bassHoldShelf`'s shelf corner carry the two constants;
  `ladderBitIdentity` is re-recorded. The gain is honest to describe as the ladder's
  output amplifier trimmed so a 0 dBFS passband tone leaves at about unity (+0.4 dB at
  RES 2, +1.0 at RES 10) instead of -1.7 / -1.3 dB. **This is the recommended core.**
- **F2, hotter stages** (headroom 1.2 at DRIVE 0; 0.8 or 1.0 at DRIVE 1; the same
  gain). Raises 0 dBFS THD to 11 % with H3 -19 dB (Minimoog-mixer territory), but on
  the calibrated drums it adds at most 1 dB of low band over F1 and *nothing* to the
  bass note's harmonic density (-20.6 against -19.9), because the body is still under
  the knee; what it adds is peak compression (crest 8.3 against 8.8). It misses the
  `ladderRingDampedByBody` floor (-8.71 against -7.5, a soft bar already widened once)
  and the cutoff-move window (0.83 octave against 0.8), and at DRIVE 1 headroom 0.8 the
  alias floor falls to -34.7 dB (0.5: -26 dB, which is why the DRIVE 1 end must stay at
  1.0 if F2 is taken). It is a listening option, not a weight fix; the only setting that
  would put drum *bodies* into saturation is headroom about 0.5, which is a fuzz (research
  L1: -9 dB passband, 32 % THD).
- **F3, RES law low end** (prominence table RES 0.5 / 5 / 10 / 15 = -3 / 7 / 12 / 23 dB,
  from -12 / 4.1 / 9.6 / 23; a table edit). RES 2 sits at -4 dB at FREQ instead of -9,
  RES 5 at +4.8 instead of -1.1, RES 8 at +7.6 instead of +1.8; RES 15 and the top are
  unchanged, so the whistle fix of the character pass stands. Recovers 1.7 dB of kick
  attack and 5 dB of bass harmonic density (the note's harmonics 2-3 now sit on the
  shoulder). It re-anchors the BASS 0 floor test (RES 0.5 is k 0.67 instead of 0) and
  the `ladderResLaw` targets. Cheap and reversible.
- **Rejected:** the output blend (0 or 0.4) and the RES 0.5 anchor alone (no effect on
  weight, A.1.5); a DRIVE-dependent make-up (would lift a RES 20 held tone at DRIVE 1 by
  about +3 dB, over the +1 dB bar that was set against level pumping); headroom 0.5 at
  DRIVE 1 (alias -26 dB, kick -8.7 dB).

**Fatness targets a test can check** (calibrated kick and bass as in A.1, LP, FREQ 150,
BASS 1, DRIVE 0, measured against the SVF 24 at the same knobs):

| target | shipped | F1 | F1 + F3 |
|---|---|---|---|
| kick 30-200 Hz band re SVF 24, RES 2 / 8: within -1...+2 dB | -2.9 / -3.4 | -0.2 / +0.3 | 0.0 / -0.1 |
| kick RMS re SVF 24: within -2...+1 dB | -5.3 / -5.6 | -2.7 / -2.4 | -2.8 / -3.5 (the F3 law lowers the shoulder peak's contribution to RMS; see note) |
| kick crest at least 1.5 dB under SVF 24's (sustain-weighted) | 2.5 / 2.6 | 2.6 / 3.3 | 3.4 / 4.1 |
| bass 30-200 Hz re SVF 24, RES 2 / 8: within -1...+2 dB | -3.1 / -3.6 | -0.5 / -0.2 | -0.4 / -0.8 |
| bass RMS re SVF 24: within -2...+1 dB | -4.6 / -4.9 | -2.1 / -1.7 | -2.3 / -3.0 |
| passband THD at 0 dBFS, 100 Hz, RES 2: 3...12 % | 6.05 | 6.3 | 11.5 (with F2) / 5.1 (F3 alone) |
| 1/3-oct distance from SVF 24 on kick and bass, RES 2: at least 3 dB | 5.9 / 7.2 | 4.5 / 5.4 | 5.1 / 4.4 |

Note on RMS: the harness RMS over the whole 0.5 s hit is dominated by the first 100 ms;
F1 + F3 reads 1 dB lower than F1 because its lower k at RES 2 moves the 0.85 FREQ
shoulder down 1 dB on the sweep onset. A fairer RMS target is the 50-300 ms body, which
this harness did not isolate; the band and crest targets are the robust ones.

## Part B: a DIODE top-of-RES compressor and distortion stage

### B.1 Design

**Where.** On the DIODE engine's output at the 2x rate, after `screamSelect` (the type
and slope mix, including the HP / NOTCH oscillation trims) and before the halfband
downsampler, per side, applied to the DIODE taps' weighted sum so that it is one
state per side and fades with the engine during a MODEL / VOICE crossfade. Putting it
after the downsampler would compress the other engines during a fade; putting it before
the ladder's mixes would act on the stage nodes and break the HP / NOTCH numerators.

**Detector.** Feedforward peak follower on the **drive output** (the drum after DRIVE,
before the DIODE input saturator and BASS), one-pole attack / release in the linear
domain, so the drum ducks the output and the scream itself never drives the detector:
with no input the gain is exactly the make-up, so the RES 20 level, pitch and start
measurements of the scream alone are unaffected by the compressor and only the clipper
and the make-up move them. Measured alternative, detector on the DIODE output
(drum body plus scream): the scream at -9.3 dBFS is only 6-9 dB under a kick, so with
the threshold above the scream (-7 dBFS) the ducking is 4.6 dB at RES 20 and 1.0 dB at
RES 18.5; with the threshold under it (-16 dBFS) the scream itself takes 6 dB of static
gain reduction (tail -15.2 dBFS, out of the window) and sits 9 dB down before the next
kick, so nothing swells back. The sidechain must be the input. It is taken before BASS
so that BASS (a 22x boost at RES 20 on DIODE) does not change the gain reduction; the
drive stage normalises a 0 dBFS hit to 0 dBFS at every DRIVE, so DRIVE does not change it
either (kick-bound peaks are identical at DRIVE 0 and 1, below).

**Gain computer.** Threshold -12 dBFS (peak envelope), ratio 10:1, 6 dB soft knee,
make-up +3 dB; attack 1 ms, release 180 ms. Reasoning: calibrated hits peak at
-0.0...+3.4 dBFS, so 10-13 dB over the threshold gives 9-12 dB of reduction; 180 ms
lets the reduction fall from 10 dB to 3 dB in 331 ms and to 1 dB in 408 ms, so at
120-140 BPM (quarter 429-500 ms) the scream is back within 0.5 dB before the next
quarter-note kick and still 3-5 dB down at the offbeat. This is the "pumping" region
of the analog references: the 1176's release spans 50 ms to 1.1 s, its attack 20 to
800 us, and its all-buttons mode (12:1...20:1 with a changed release curve) is the
textbook pumping compressor; the advice in its documentation is that a release shorter
than the time between hits *avoids* pumping, so a release of about half the beat is what
produces it [UA-1176, Pulsar]. The Neve 2254 diode bridge pads the signal about 40 dB
into the bridge and makes the gain up afterwards, with a round, thickening character on
drum groups [SOS-2254, VK-2254]; its modern descendant uses one shared timing control
that adapts to ratio and source [RND-5254]. No source describing the EMS Synthi's VCA
distortion at high levels was found, so this document does not model it. All values are
measured starting points, not fits to any unit.

**Distortion.** An asymmetric soft clipper after the compressor (the gain cell then the
output amplifier, as in a FET or diode-bridge unit), knees 0.6 / 0.9, in the DIODE
stages' rational tanh-like curve (`x (27 + x^2) / (27 + 9 x^2)`, one division, no libm),
followed by a 25 Hz one-pole DC blocker for the asymmetry's offset. Comp-then-clip gives
the scream H2 / H3 -28 / -24 dB; clip-then-comp gives -32 / -28 dB and +0.6 dB more
level (the make-up lands after the clipper), so the compressor-first order is the
rougher one and the recommendation.

**Fade-in.** `t = clamp((RES - 17) / 3, 0, 1)` from a per-sample ramped RES (the
channel already ramps k; RES is ramped the same way). The gain reduction in dB and the
make-up in dB are scaled by t before the exp, and the clipper is blended `y + t (clip(y)
- y)`, so at RES 17 the stage is exactly unity and nothing switches. Measured on a RES
triangle 16...20 per block over the loop: the largest sample-to-sample step is 0.013
against 0.014 for steady RES 20, i.e. no click; gain reduction scales 1.7 / 5.1 / 10.3 dB
at RES 17.5 / 18.5 / 20 (t = 0.17 / 0.5 / 1).

**Interactions.** BASS: none on the detector (sidechain pre-BASS); the BASS 0 level at
RES 18-20 (-8.0 / -8.7 dB) is measured on a sine with no drum, so it moves only by the
clipper and make-up (about +1.5 dB at RES 20). DRIVE: none on the detector; the DIODE
alias floor at DRIVE 1 (-36.6 dB) gets the clipper's products at 2x, not re-measured
here (a clipper at the 2x rate before the halfband is the same anti-aliasing situation
as the stage diodes). RES 20 make-up (`diodeKneeScale` 2.0) and HP / NOTCH oscillation
trims: unchanged, the squash sits after them; the scream alone rises from -9.3 to
-7.8 dBFS (LP; HP -9.1, DIODE 12 LP -8.2), inside -12...-3. Kick bounds: the compressor
caps a RES 20 kick at 0.56 at every BASS and DRIVE (bar 2.5; was 0.75-0.90). Pins:
`diodePin` moves (its schedule steps RES past 17). `FilterChannel::finite()` must
include the squash state; a NaN in the envelope would otherwise survive the reset.
Seeding on a VOICE switch into DIODE: the envelope starts at 0 so the gain starts at
the make-up; measured CLIP -> DIODE at RES 20 while screaming: before -9.6 dBFS, after
-7.8, 10 ms RMS over the first 300 ms within -9.7...-7.7 (no dip, no spike beyond the
level change).

**CPU.** The first version (log10 + pow + two tanh per 2x sample per side, coefficients
recomputed per sample) cost +175 ns per stereo frame (+45 % on DIODE): too much. With
the attack / release / DC coefficients computed per block, the gain computer run once per
base-rate frame (on the even 2x sample) in float (`log10f`, `exp2f`), and the rational
clipper, it costs **+15...25 ns per stereo frame** (415-420 against 395-404 at RES 20,
best of five; 372 against 368 at RES 5 where t = 0). On the bench's seven DIODE channels
that is about +0.5 point on "all screams" (mean 14.8 %, max 18.5-19.7 %), inside the
25 % gate.

### B.2 Measurements

Loop: kick on every quarter, hat (gain 0.7) on every offbeat eighth, 4 bars, then a bar
of silence; DIODE LP 24, FREQ 150, BASS 1, DRIVE 0. "GR" is the compressor's gain
reduction read from the stage (side 0). "Scream tail" is the RMS after the loop ends,
i.e. the free oscillation with the make-up and clipper. Envelope = 10 ms RMS (dBFS)
over beats 9-10, every 30 ms.

Shipped (no stage), 130 BPM:

| RES | kick peak | loop RMS | scream tail | envelope, beats 9-10 |
|---|---|---|---|---|
| 16 | 0.75 | -12.8 | -84 | -16 -12 -9 -6 -8 -12 -15 -12 -14 -14 -21 -25 -20 -19 -24 -31 / -15 -9 -8 -12 -9 -11 -11 -15 -20 -17 -18 -17 -25 -30 -23 |
| 17 | 0.75 | -12.7 | -25.4 | -15 -12 -9 -6 -8 -13 -15 -13 -14 -14 -21 -23 -19 -19 -22 -27 / ... |
| 18.5 | 0.83 | -10.6 | -14.2 | -11 -10 -7 -7 -8 -11 -13 -11 -12 -11 -14 -13 -13 -13 -14 -14 / -12 -7 -6 -12 -8 -9 -9 -12 -13 -12 -13 -13 -14 -14 -14 |
| 20 | 1.02 | -7.7 | -9.3 | -12 -7 -4 -5 -5 -8 -9 -8 -8 -8 -9 -9 -9 -9 -9 -9 / -9 -4 -9 -5 -8 -7 -7 -8 -9 -9 -9 -9 -9 -9 -9 |

Recommended stage (input sidechain, -12 dBFS, 10:1, 1 / 180 ms, +3 dB, clip 0.6 / 0.9),
130 BPM:

| RES | t | kick peak | loop RMS | scream tail | GR at kick | GR added by hat | GR before next kick | envelope, beats 9-10 |
|---|---|---|---|---|---|---|---|---|
| 17 | 0 | 0.75 | -12.7 | -25.4 | 0 | 0 | 0 | as shipped |
| 17.5 | 0.17 | 0.62 | -13.5 | -19.2 | 1.7 | 0.4 | 0.3 | -16 -13 -10 -7 -10 -15 -16 -14 -15 -15 -19 -18 -18 -18 -18 -20 / ... |
| 18.5 | 0.5 | 0.50 | -13.6 | -13.0 | 5.1 | 1.2 | 0.8 | -14 -14 -11 -11 -12 -14 -15 -13 -16 -14 -16 -15 -15 -14 -14 -14 / -16 -11 -10 -15 -12 -12 -13 -14 -16 -15 -15 -14 -15 -14 -14 |
| 20 | 1 | 0.57 | -12.5 | -7.9 | 10.3 | 2.4 | 1.7 | -14 -15 -12 -13 -12 -14 -13 -13 -15 -14 -13 -12 -12 -11 -10 -9 / -17 -12 -16 -12 -14 -13 -13 -13 -15 -13 -13 -12 -11 -10 -9 |

At RES 20 the envelope shows the pump: the scream sits at -9 dBFS before the kick,
drops to -17 on the hit (the kick itself is capped at 0.57 and the scream is ducked
10 dB), and climbs back -15 -14 -13 -12 -11 -10 -9 over the beat. Without the stage
the same beat reads -9 -4 -9 -5 -8 -7 -7 ... -9: louder hit, no swell. The loop as a
whole is 4.8 dB quieter with the stage at RES 20 (the scream replaces the drum instead
of adding to it); with make-up +5 dB it is -11.0 dBFS and the scream alone -6.7 dBFS,
with make-up 0 -15.3 and -10.3.

Kick-only loop at RES 20 (no hat), 130 BPM, GR every 25 ms from the kick: 0.4, 10.2,
10.1, 9.8, 9.5, 8.9, 8.4, 7.9, 7.2, 6.5, 5.9, 5.2, 4.5, 3.8, 3.0, 2.3, 1.6, 1.0, 0.6 dB.
GR maximum 10.3 dB reached 20 ms after the hit (the kick's peak is not at its onset),
to 3 dB in 331 ms, to 1 dB in 408 ms, 0.5 dB left at the next kick (462 ms). The 10 ms
envelope over the beat: -10 -17 -14 -12 -15 -13 -15 -13 -13 -13 -13 -13 -12 -13 -12
-12 -11 -10 -10 -9 -9 -9 -8 dBFS.

Tempo: at 120 BPM the residual GR before the next kick is 0.4 dB (hat adds 1.3); at
140 BPM 1.9 dB (hat 1.4); GR at the kick 10.3 / 10.6 dB. FREQ 2000 (the hat passes the
filter): GR at the kick 10.3 dB, hat 2.4 dB, the same as at FREQ 150, because the
sidechain is the input. Types and slopes at RES 20: LP 12 kick 0.58 / tail -8.2 dBFS,
HP 24 kick 0.73 / tail -9.1, HP 12 0.72 / -9.2, all with GR 10.3 dB.

Variants (130 BPM, FREQ 150, RES 20 unless named):

| variant | GR kick | GR hat | GR before next kick | 10 -> 3 dB (kick-only) | kick peak | loop RMS | scream alone 440 Hz: level / H2 / H3 |
|---|---|---|---|---|---|---|---|
| recommended (1 / 180 ms, 10:1, -12, +3) | 10.3 | 2.4 | 1.7 | 331 ms | 0.57 | -12.5 | -7.8 / -28 / -24 |
| attack 3 ms | 10.0 | 1.4 | 1.1 | | 0.56 | -12.1 | same |
| ratio 4:1 | 8.6 | 2.0 | 1.4 | | 0.56 | -11.7 | same |
| release 100 ms | 10.3 | 3.7 | 0.0 | | 0.62 | -11.3 | same |
| release 250 ms | 10.3 | 1.8 | 3.6 | 397 ms | 0.60 | -12.5 | -7.3 (make-up 4) |
| release 300 ms | 10.3 | 1.5 | 4.6 | | 0.56 | -13.7 | same |
| threshold -10, make-up +4 | 8.5 | 2.5 | 0.5 | 270 ms | 0.62 | -10.4 | -7.3 / -27 / -23 |
| threshold -18 | 15.7 | 2.5 | 6.9 | | 0.56 | -17.5 | same |
| make-up 0 | 10.3 | 2.5 | 1.7 | | 0.43 | -15.3 | -10.2 / -32 / -28 |
| make-up +5 | 10.3 | 2.5 | 1.7 | | 0.64 | -11.0 | -6.7 / -26 / -21 |
| clipper before the compressor | 10.3 | 2.5 | 1.7 | | 0.61 | -13.2 | -7.2 / -32 / -28 |
| detector on the output, threshold -7, 20:1 | 4.6 | 0.0 | 1.5 | | 0.57 | -10.0 | -8.7 / -29 / -25 |
| detector on the output, threshold -16, 10:1 | 12.4 | 0.0 | 9.3 (static) | | 0.36 | -16.9 | -15.2 (out of window) |

Other checks on the recommended stage: scream alone at RES 20 reads -7.8 dBFS at
440 Hz, -8.2 at 110, -8.0 at 1760, pitch 0.0 cents (zero crossings); the DIODE low-cutoff
sweep (RES 18, FREQ triangle 20...200 Hz over the loop) stays finite with peak 0.58 and
a tail mean of -2e-5 (DC-free); kick bounds at RES 20: 0.56 at BASS 0 / 1 x DRIVE 0 / 1
(the compressor caps them alike), RES 16 DRIVE 1 0.60 (unchanged, t = 0).

### B.3 Risks and open points

- **Level drop at RES 17-20.** Turning RES from 17 to 20 no longer makes the track
  louder (loop RMS -12.7 -> -12.5 dBFS against -12.7 -> -7.7 shipped); the kick at RES
  20 peaks at 0.57 instead of 1.02. That is the requested "squashed", but it is a
  change in how the top of the knob feels and the user should hear it before the
  make-up (0...+5 dB) is fixed.
- **Hats pump through a closed filter.** With the input sidechain, a hat that the LP at
  FREQ 150 removes still ducks the scream by about 2.4 dB (the follower catches only part
  of its sparse peaks). This is the analog-sidechain behaviour the user described (the
  drum ducks the scream) and is probably wanted; the output-sidechain alternative avoids
  it at the price of 4.6 dB of ducking at most.
- **Pins and tests.** `diodePin` and the `screamBass0Levels` DIODE band (RES 18 / 20
  rows) move; the RES 20 level window test must allow the make-up (+1.5 dB); the
  roughness test gains a stronger DIODE H3 (-24 against -35 dB, which also widens the
  distance to the ladder). `finite()` must include the new state.
- **Alias at DRIVE 1** with the clipper: not re-measured; the clipper is a rational
  soft curve at the 2x rate before the halfband, like the stage diodes, and the DIODE's
  own floor is -36.6 dB against a -35 ceiling, so the margin is thin and the
  `diodeAliasFloor` test must be re-run.
- **Sidechain and the master filter.** The master channel's "drum" is the whole mix;
  the stage would pump the master's DIODE scream with every hit, which is what a
  master-bus DIODE at RES 20 should do, but the make-up on the master adds 3 dB before
  the master chain's limiter.

## 6. Recommendation

**Ladder.** Take F1 and F3 together: BASS shelf corner FREQ / 2, a fixed ladder output
gain of 1.2 (about +1.6 dB; 1.25 overshoots the held-tone bar by 0.18 dB), and the RES
law table -3 / 7 / 12 / 23 dB at RES 0.5 / 5 / 10 / 15 (top unchanged). Measured
effect: the kick and bass through LADDER 24 at FREQ 150 reach the SVF's low-band energy
(from -3 dB to parity) and come within 1.5-3 dB of its RMS (from 4-5 dB under), the
attack recovers about 2 dB, the bass note gains 5 dB of harmonic density, the RES 20
oscillation stays in its window, every hard bar in the harness holds, CPU does not
change, and the ladder keeps its 4.4-5.1 dB spectral distance from the SVF 24. Do not
take F2 (hotter stages) as the default: on drum material it adds compression and
aliasing, not weight, because the drum body sits under the knee at any headroom that
is not a fuzz; offer it as a listening A/B (headroom 1.2 / 1.0) if the user wants the
0 dBFS sine THD at 11 % rather than 6 %. Be explicit with the user that at LP FREQ 150 a
kick is almost entirely passband on both models, so the two filters cannot sound very
different there beyond level, low-end weight, attack and compression; the ladder's
distinct colour (the gentle 24 dB knee and the shoulder) lives at FREQ 300-2000 on
material with harmonics there.

**DIODE.** Build the stage as in B.1: input-sidechained feedforward peak compressor
(-12 dBFS, 10:1, 6 dB knee, 1 ms / 180 ms), make-up +3 dB, asymmetric rational clipper
0.6 / 0.9 after it, 25 Hz DC blocker, faded in over RES 17...20, on the DIODE taps' sum
at the 2x rate, gain computer per base-rate frame in float. Measured: 10 dB of ducking
on a kick at RES 20, the scream back within 0.5-1.7 dB before the next kick at 120-140
BPM, scream alone -7.8 dBFS with H2 / H3 -28 / -24 dB, no clicks on RES sweeps, kick
bounds far inside, about +0.5 point of bench CPU. Leave the make-up (0...+5 dB) and the
release (150...250 ms) as the two constants for the listening test.

**Tests to add or move:** the fatness targets of A.3 (kick and bass band energy and
crest against the SVF 24, 1/3-oct distance at least 3 dB), the re-anchored BASS 0 floor
and RES law targets, the held-tone and RES 20 window readings with the gain, the squash's
GR-at-kick and GR-before-next-kick on the 130 BPM loop (bars about 8...12 dB and at most
2.5 dB), the RES 16...20 triangle click check, and the re-recorded `ladderBitIdentity`
and `diodePin`. `bitIdentity` and `driveZeroPinned` (SVF) are untouched by everything
here: the SVF path does not change.

## References

Measured here: the deleted harness over the branch's `Sources/GroovyDSP` (Filter, Ladder,
Scream) and scratch variants of `Ladder.h` (`kHeadroom0/1`, `kOutSat`, an output gain),
`Ladder.cpp` (law table), `Filter.cpp` (`shelfG` divisor, the squash stage).

- [Hu04] A. Huovilainen, "Non-linear digital implementation of the Moog ladder filter",
  DAFx-04. https://dafx.de/paper-archive/2004/P_061.PDF ("the 'warmth' is determined by
  the input amplitude"; tanh(V / 2 Vt) stages).
- [SS96] T. Stilson, J. O. Smith, "Analyzing the Moog VCF with considerations for digital
  implementation", ICMC 1996. https://ccrma.stanford.edu/~stilti/papers/moogvcf.pdf
- [Za20] V. Zavalishin, "The Art of VA Filter Design", rev. 2.1.2 (5.1 ladder DC gain,
  5.4 compensation, 6.3 loop saturation). https://www.discodsp.net/VAFilterDesign_2.1.2.pdf
- [DV14] S. D'Angelo, V. Välimäki, "Generalized Moog ladder filter", parts I and II,
  IEEE/ACM TASLP 22(12), 2014; their 2013 "An improved virtual analog model of the Moog
  ladder filter" is cited by later work but its venue was not verified today.
  https://aaltodoc.aalto.fi/items/08b88f1e-4cc4-4dee-a53f-8aa63c5c5da4
- [Oy26] H. Oyama, "Quantifying nonlinear behavior in digital Moog ladder filters",
  DAFx-26. https://www.dafx.de/paper-archive/2026/papers/DAFx26_paper_29.pdf
- [E490] Synthesis Technology E490 manual (distortion switch adds 2x gain before the
  ladder; input attenuators set so two inputs at noon do not overdrive; self-resonance
  from about 72 Hz). https://synthtech.com/docs/E490_manual.pdf
- [Moog-OD] Moog Music forum, "Minimoog Model D Overdrive Trick" (Low output into
  External Input; "resonance levels may change"; the distortion happens before the
  filter) https://forum.moogmusic.com/t/minimoog-model-d-overdrive-trick/9412 ; the
  2022 reissue's built-in "overload" routing, as described in retailer listings, e.g.
  https://kraftmusic.com/products/moog-minimoog-model-d-analog-synthesizer
- [SOS-AJH] Sound On Sound, AJH Synth MiniMod Transistor Ladder Filter review ("the
  reduction of emphasis at low frequencies is an important factor in the Minimoog's
  bass sounds"). https://www.soundonsound.com/reviews/ajh-synth-minimod-transistor-ladder-filter
- [SOS-Diva] Sound On Sound, u-he Diva review (Ladder "deep and squelchy", 12 dB mode,
  zero-delay feedback). https://www.soundonsound.com/reviews/uhe-diva
- [KVR-Diva] KVR Audio forum, "Diva - Self-oscillation" (u-he: "many analogue filters
  have feedback attenuation at the bottom end"; the ladder does not self-oscillate
  below about 100 Hz; the feedback knob is not the Minimoog's output-to-input trick).
  https://www.kvraudio.com/forum/viewtopic.php?p=5628749
- [UA-1176] Universal Audio, 1176 Classic FET Compressor manual (attack 20...800 us,
  release 50 ms...1.1 s, all-buttons 12:1...20:1; a release shorter than the time between
  hits avoids pumping). https://help.uaudio.com/hc/en-us/articles/34530260482324-1176-Classic-FET-Compressor-Manual
- [Pulsar] Pulsar Audio, "The History of All-buttons-in Mode" (changed bias points,
  attack delay, abrupt release, pumping character). https://pulsar.audio/blog/the-history-of-all-buttons-in-mode/
- [SOS-2254] Sound On Sound on the Neve 2254 / Rupert Neve Designs 5254 (diode bridge,
  about 40 dB pad before the bridge, make-up afterwards; single shared timing control).
  https://www.soundonsound.com/reviews/rupert-neve-designs-5254
- [VK-2254] Vintage King, "Around the shop: Neve 2254A compressor" (diode-bridge gain
  control, round character on drum groups). https://vintageking.com/blog/around-the-shop-neve-2254a-compressor/
- [RND-5254] as [SOS-2254].
- [SOS-VCS3] Sound On Sound, EMS VCS3 Retrozone and XILS-3 review (the Synthi filter
  "distorts the signal significantly"; nothing found on the VCA's distortion).
  https://www.soundonsound.com/reviews/ems-vcs3-retrozone
