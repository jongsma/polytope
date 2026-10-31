# Filter MODEL handovers: research

Date: 2026-10-30
Status: research, measured. Nothing in `Sources/` is committed; the prototypes in section 6
were uncommitted variants of `Filter.h` / `Filter.cpp` behind a test-only switch, reverted
before the commit. The measurement harness is committed as a disabled diagnostic
(`Tests/GroovyBoxTests/FilterHandoverSweepTests.swift`, runs only with
`GROOVY_HANDOVER_SWEEP=1` or `GROOVY_HANDOVER_DUMP=...`). All numbers were measured on
`fix/filter-handovers` at `7a1ca81` (main). Nobody has listened to anything described here.

Related: `docs/engines/FILTERS.md` (Switching; Seeding and clearing on switches; the ladder
seed cap of 2026-10-28), `TODO.md` (the three open handover items), the design draft
`docs/plans/2026-10-30-filter-handover-design.md`.

## 0. Summary

**The question.** A 192-pair sweep (2026-10-28) found 51 of 192 MODEL handovers into an
oscillating LADDER missing the oscillating-handover bars (peak at most +1 dB over the larger
steady peak; worst 10 ms RMS window at least -3 dB over the quieter steady level). Three
classes were on TODO.md: SVF -> LADDER dips to -52 dB at 110 Hz RES 18.5 ("looks like a real
dropout"), CLIP -> LADDER dips of -23 to -34 dB at 110 Hz RES 17, and LADDER NOTCH ring-up
overshoots to +6.78 dB from a barely ringing source.

**What the sweep found (section 2).** Over the whole matrix (every ordered pair of SVF /
LADDER / CLIP / DIODE, every TYPE and SLOPE, FREQ 60 / 110 / 440 / 1760 / 5000 Hz, RES 12 /
15 / 17 / 17.6 / 18.5 / 20, free ring and a 130 BPM kick-and-hat loop: 5760 handovers):

- **The two large TODO dip classes are not handover defects.** At 110 Hz the SVF 24 at RES
  18.5 is at -79 dBFS three seconds after it is switched on (its damping is -0.0032, so it
  rings up from the dither at about 2 dB / s) and the CLIP at RES 17 is at -53 dBFS and still
  rising. The handover itself is seamless: the recovered incoming ring follows the outgoing one
  sample for sample. The ladder then rings up from the inherited level at its own rate (RES
  18.5: -78 -> -14 dBFS in 300 ms; RES 17: -52 -> -29 dBFS in 400 ms). The "dip" is the test
  comparing against a steady level the source never reached at the switch. 704 of the 770
  free-ring misses are of this kind (632 with one side under -60 dBFS: the SVF never
  oscillates below RES 18.5 at all, its damping is positive; 72 with a source still ringing
  up).
- **66 free-ring handovers miss with both sides stationary** (58 peaks, 8 dips; 61 with dip
  windows of at least one period). They fall into two mechanisms: a per-tap **phase mismatch**
  that the LP-pair exchange cannot see (the ladder's HP 24 tap is in phase with its LP 24,
  the SVF's HP is in antiphase; the ladder's 12 dB taps sit a quarter period off; DIODE 24's
  HP sits at -68 degrees), measured and derived from the linear prototypes within 3 degrees;
  and **a seed off the incoming engine's limit cycle** (CLIP and DIODE have no free-ring cap;
  seeded 1.5 dB over its ring at RES 17 the DIODE takes 200 ms to settle, and its NOTCH leaks
  the fundamental at -18.5 dBFS against a -40 dBFS steady residue).
- **A genuine blow-up on the loop** (section 3.6, new): a seed into DIODE from SVF or CLIP
  below or just above the oscillation point, when the source's state holds a kick body rather
  than a ring, reaches **+27.5 dBFS** (|y| 23.7) for about 15 ms on DIODE NOTCH 12 at 60 Hz
  (RES 12 to 18.5; NOTCH 24 to 4.2, LP 12 to 1.5). `DiodeState::seed` puts about 8 x the
  pair into its first stage and the NOTCH mix amplifies the clipped result. The master
  limiter would catch it; on a track it is a click. 22 of 2880 loop handovers.
- **Equal-power weights are wrong here** (section 6): rings at one frequency are fully
  correlated, and sin / cos weights overshoot by up to +3 dB on every matched pair (355 and
  531 stationary misses against 66). The raised-cosine equal-gain fade is right once the
  phases match. A 512-sample fade helps (66 -> 33 with the other fixes) but was already
  rejected on CPU (`FILTERS.md` Scream CPU: 30 % max).

**Recommendation (section 7, design doc).** (A) Rotate the exchanged pair by the per-tap
phase difference, from a fixed analytic table (SVF, ladder, CLIP, DIODE mixes at the
resonance); (B) cap seeds into CLIP and DIODE at their measured free ring, as the ladder's
`ladderFreeRing` cap already does, and clear or ceiling the DIODE seed below the oscillation
point (the blow-up); (C) fix the test bars: judge against the source's level at the switch,
dip windows of at least one period, NOTCH and BP in absolute dBFS, and sources that are not
stationary excluded or run to steady. A + B take the stationary free-ring misses from 66 to
40 (37 with period windows), leave no non-NOTCH peak miss above +0.57 dB (was +3.90) and no
NOTCH one above +7.4 dB (was +21.4), remove all 22 loop blow-ups, and cost nothing per
sample.
The remaining misses are near-threshold relaxation (RES 17-18.5: the engine sits just over
its oscillation point and settles in 100-300 ms), which no crossfade can hide and which the
test bars should measure in absolute terms.

## 1. Method

### 1.1 Harness

`FilterHandoverSweepTests` (`Tests/GroovyBoxTests/FilterHandoverSweepTests.swift`), two
tests, both no-ops unless an environment variable is set:

- `sweep` (`GROOVY_HANDOVER_SWEEP=1`): for each condition x type x slope x FREQ x RES, render
  the four engines' steady outputs for 6 s and every ordered pair switched at block 258
  (2.995 s, as `screamModelSwitchWhileOscillating`). Per handover it writes one CSV row
  (`rows-<tag>.csv`) and one 10 ms RMS trace of y / a / b from 300 ms before to 1 s after
  the switch (`traces-<tag>.csv`). Narrow with `GROOVY_HANDOVER_FREQS`, `_RES`, `_COND`,
  `_TYPES`, `_SLOPES`; `GROOVY_HANDOVER_WINPERIOD=1` makes the dip window at least one period
  of FREQ. 5760 handovers take 30 s on 24 cores.
- `dump` (`GROOVY_HANDOVER_DUMP=cond:type:slope:freq:res:from:to[:toType];...`): raw float32
  of y, a and b, 0.2 s before to 1.5 s after the switch, for offline analysis.

Per row: the two existing bars (`peakDb`: peak after the switch over the larger steady peak;
`dipDb`: worst 10 ms RMS window after the switch under the quieter steady level, the last
0.5 s of each steady render), where and how long the dip is, the same dip time-aligned
against the steady renders (`dipAlignedDb`: y against the louder of a and b in the same
window), the source's level in the 0.5 s before the switch against its level at the end
(`srcPreDb` / `srcEndDb`: a source that is still ringing up differs), the destination's end
level, zero-crossing pitch estimates of the source, the post-switch output and the
destination, and the three peaks.

The analysis scripts (python, outside the repo) classify a pair as **stationary** when
`|srcEndDb - srcPreDb| < 1 dB` and both steady levels are above -60 dBFS; everything else is
"silent steady" or "source still ringing up" and cannot be judged by a ratio to a steady
level.

### 1.2 Recovering the incoming engine's ring

During a MODEL fade the outgoing engine ticks exactly as in its steady render (same input,
same dither sequence, its state untouched), so with the raised-cosine weight m(j) =
0.5 - 0.5 cos(pi j / 192) the incoming engine's own output during the fade is
`inc = (y - (1 - m) a) / m`. Fitting `a` and `inc` to a sine at FREQ over the frames with
m > 0.15 gives the incoming tap's phase lead over the outgoing tap and the amplitude
ratios: the per-tap phase table of section 3.2 is measured this way (`phasefit.py` on 84
dumps at 440 Hz RES 20).

### 1.3 Conditions

Free ring: silence in (the dither starts the oscillation). Loop: `ScreamFilterTests.loop`
(the calibrated kick every beat, the hat on the off-beat, 130 BPM) offset by 100 ms so the
switch lands 126 ms after a kick and 105 ms before the hat. Unshifted, the hat's attack falls
on the switch sample, and every loop pair then measured a hit arriving mid-fade (the first
loop run, discarded).

For the loop the two bars do not apply as written: the quieter steady *level* is the
silence between hits. The loop score uses the time-aligned dip against the quieter of the two
steady renders in the same 10 ms window, over the 330 ms to the next kick, with a -60 dBFS
floor on the ratio, and the peak bar as is.

## 2. Results: the miss table

### 2.1 Free ring, shipped code (mode 0)

2880 handovers, 770 miss the bars. By class:

| Class | Pairs | Worst |
|---|---|---|
| Silent steady (one side under -60 dBFS: the SVF below RES 18.5, every BP / NOTCH at RES 12-15, ...) | 632 | peak +33.6 dB (SVF 24 -> LADDER NOTCH 440 Hz RES 17: a ring-up from the dither against a NOTCH residue), dip -45 dB |
| Source still ringing up at the switch (SVF 24 at RES 18.5 at 110 / 440 Hz, CLIP at RES 17 at 60 / 110 Hz, ...) | 72 | dip -52.8 dB (SVF 24 -> LADDER 24 at 110 Hz RES 18.5: TODO class 1), 220 ms under the bar |
| Stationary, peak > +1 dB | 58 | +21.4 dB LADDER -> DIODE NOTCH 12, 110 Hz RES 17; +3.9 dB LADDER -> DIODE HP 12, 110 Hz RES 17 (the worst non-NOTCH) |
| Stationary, dip < -3 dB | 8 | -4.3 dB DIODE -> LADDER HP 12, 110 Hz RES 17 (20 ms); -3.5 dB LADDER -> SVF HP 24, 110 Hz RES 20 (10 ms) |

The 66 stationary misses by ordered pair and type (count, worst peak / worst dip):

| Pair, type | n | Peak | Dip |
|---|---|---|---|
| LADDER -> DIODE NOTCH | 22 | +21.4 | - |
| CLIP -> DIODE NOTCH | 9 | +7.8 | - |
| DIODE -> LADDER NOTCH | 9 | +4.6 | -3.6 |
| LADDER -> DIODE HP | 6 | +3.9 | - |
| DIODE -> CLIP BP | 5 | +2.2 | -3.2 |
| LADDER -> CLIP BP | 3 | +2.0 | - |
| LADDER -> SVF HP | 2 | - | -3.5 |
| DIODE -> LADDER HP | 2 | - | -4.3 |
| SVF -> DIODE NOTCH, CLIP -> LADDER NOTCH | 2 + 2 | +1.6, +1.2 | - |
| LADDER -> CLIP HP, CLIP -> DIODE LP, LADDER -> CLIP NOTCH, DIODE -> CLIP NOTCH | 1 each | +1.7, +1.1 | -3.7, -3.7 |

All at RES 17-20; 48 of the 66 at RES 17 or 17.6, 50 at 60 or 110 Hz. NOTCH taps account
for 46. The 2026-10-28 sweep's 51 of 192 (110 / 440 Hz, into LADDER only) were 44 silent or
ringing-up sources and 7 stationary misses (6 NOTCH ring-ups, 1 HP dip).

### 2.2 Loop, shipped code

RES 12 / 15 (no ring; the incoming engine starts partly cleared by design): 46 of 960 pairs
dip under -3 dB within 330 ms, 43 of them inside 50 ms of the switch (the hit's body has to
rebuild in the incoming engine: the curvature tests' territory, `modelSlopeSwitchSmooth` /
`screamSwitchSmooth`); 32 peak over +1 dB, 22 of them the DIODE blow-up (section 3.6).

RES 17-20: 83 of 1920 dip (worst -19.5 dB, DIODE -> SVF HP 24 at 110 Hz RES 17.6, 40 ms
after the switch, section 3.7), 32 peak (worst +26.7 dB, the blow-up).

### 2.3 TODO classes located

| TODO item | Sweep class | Diagnosis (section 3) |
|---|---|---|
| SVF -> LADDER 110 Hz RES 18.5, 24 dB: LP / HP / BP -52 dB | source still ringing up (srcPre -78.9 dBFS, srcEnd -28.2) | 3.1 |
| -14 to -19 dB on the 12 dB slope at 110 / 440 Hz | the same (SVF 12 at RES 18.5: -96 dBFS at 110 Hz after 6 s, -21.7 at 440 Hz) | 3.1 |
| CLIP -> LADDER 110 Hz RES 17: -23 to -34 dB | source still ringing up (CLIP -53 dBFS and rising; its steady at 6 s -61.7 dBFS on NOTCH, -28.5 on LP 24) | 3.1 |
| LADDER NOTCH ring-up +6.78 dB (5 kHz, SVF 24 RES 17), +5.20 (440 Hz, SVF 12 RES 18.5) | silent source (the SVF does not oscillate at RES 17; at 18.5 and 440 Hz it is at -62 dBFS at 3 s) | 3.5 |
| CLIP 12 -> LADDER NOTCH 12 +1.02 dB at 440 Hz RES 17.6 | stationary, NOTCH relaxation | 3.4 |

## 3. Diagnosis per class

### 3.1 Sources that are not at their steady level (TODO classes 1 and 2)

Dump `free LP 24 110 Hz RES 18.5 SVF -> LADDER`: the SVF 24's output is -79 dBFS in the 10
ms before the switch (its resonant section's damping is `svf24Damping(18.5)` = -0.0032, a
growth rate of 0.0032 x 2 pi 110 = 2.2 / s, so from the -120 dBFS dither it needs about 20
s to reach its level; at 440 Hz 5 s). The recovered incoming ring equals the outgoing one
through the fade (both at 1e-4). The ladder, seeded at -78 dBFS, rings up at 0.23 dB / ms to
-14 dBFS by 300 ms, its own RES 18.5 rate (the per-cycle phase drifts -16 degrees per cycle
during the ring-up: the ladder's small-signal pitch is 4.5 % under its trimmed oscillation
pitch, a separate observation). Nothing drops out. The bar compares the inherited -78 dBFS
with the SVF's level at 6 s (-28 dBFS), which the source had not reached.

Dump `free LP 24 110 Hz RES 17 CLIP -> LADDER`: the CLIP is at -52.6 dBFS and rising 0.2 dB
per 10 ms; the fade is seamless (inc tracks a within 10 %); the ladder rings up at 0.06 dB /
ms (RES 17 is 0.21 over the ladder's oscillation point, so its growth rate is small) and is
-29 dBFS at 400 ms, 11 dB under its steady -18 dBFS. The same pair at RES 18.5 (both sides
stationary, CLIP -12.7 dBFS) is seamless: peak -0.07, dip -0.44 dB, the per-cycle amplitude
within 0.1 dB of the ladder's own.

In the app this is the right behaviour: a MODEL change should not jump a quiet ring to a
loud one. What is wrong is the test's reference. **Design consequence:** bars must compare
against the source's level at the switch and the destination's own ring-up, or skip sources
that are not stationary (section 7, C).

### 3.2 Per-tap phase mismatch (stationary dips, the quarter-period classes)

The seed exchanges the engines' (lp, bp) pair, which is each engine's LP 24 phase. The tap
outputs sit at fixed phases relative to that pair at the resonance, and they differ between
engines. Derived from the linear prototypes (ladder with P = 1 / (1 + s) at s = j; SVF with
hp = -lp on a free ring; CLIP at s = j w0; DIODE at s = j w_r) and measured with the fade
recovery of 1.2 (84 dumps, 440 Hz RES 20), as the incoming tap's lead over the outgoing one:

| Tap | Phase re the pair (derived) | Measured, as a source |
|---|---|---|
| SVF LP / BP / HP (12 and 24) | 0 / +90 / 180 | reference |
| LADDER LP 24 / LP 12 | 0 / +90 (p2 = 2 bp) | LADDER -> SVF LP 12: -92 |
| LADDER HP 24 / HP 12 | 0 ((1 - P)^4 = P^4 = -1/4) / -90 (-2 bp) | LADDER -> SVF HP 24: -169 (SVF HP is 180); HP 12: -93 |
| LADDER BP 24 / BP 12 | 180 / 180 | LADDER -> SVF BP 24: -90 |
| CLIP 12 LP / BP / HP | 0 / +90 / atan2(-c1 w0, -w0^2) (180 at the oscillation point, 156 at RES 20) | CLIP -> SVF HP 12: +22 (157.7) |
| CLIP 24 LP / BP / HP | 0 / 180 / SK HP + 180 (-24 at RES 20) | CLIP -> SVF HP 24: -157 (-23) |
| DIODE 24 LP / BP / HP | 0 / 180 / atan2(-3, w_r) = -68.3 | DIODE -> SVF HP 24: -111 (-69) |
| DIODE 12 LP / HP / BP | +80.9 / 274.1 / 186.8 | DIODE -> SVF: -81, -93.4 (273.4), -97.4 (187.4) |

Every source-side measurement is within 3 degrees of the derivation. So with the LP pair
exchanged as is, LADDER <-> SVF HP 24 is a 180 degree handover (the fade passes through a
null: dip -3.5 dB at 110 Hz, -1.9 at 440), LADDER <-> SVF LP 12, HP 12 and BP 24 are 90
degree handovers (the documented -2.02 dB LP 12 case), CLIP 24 HP <-> SVF HP 24 is 157
degrees, and so on. A 90 degree mismatch costs 3 dB at the fade's midpoint, 180 degrees a
null; the 10 ms window then averages it with the rest, which is why the bars mostly still pass
at 440 Hz and miss at 110 Hz, where the 4.35 ms fade is half a period.

Incoming-side residuals after the rotation (section 6, mode 1) are 15 degrees or less except
seeds into DIODE (+26 to +47 from LADDER and SVF, -29 to -44 from CLIP) and into the
ladder's HP taps (10-50): the seeded internal state is the linear stage distribution, not the
nonlinear limit cycle's, and the DIODE's oscillation frequency depends on its amplitude (seeded
under its ring from the quieter ladder it runs sharp, over it from the louder CLIP flat;
about 6 % for 3 ms). These settle within milliseconds at RES 20 and are a seed-amplitude
question (3.3), not a phase-table one.

### 3.3 Seeds off the incoming engine's limit cycle (CLIP and DIODE, no cap)

The ladder's seed is capped at its measured free ring (2026-10-28). CLIP and DIODE are
seeded at whatever level the source's pair carries. Free-ring levels differ by up to 17 dB
between engines at the same tap and RES (free ring RMS dBFS at RES 17 / 17.6 / 18.5 / 20,
110 Hz, identical at 440 Hz):

| Tap | SVF | LADDER | CLIP | DIODE |
|---|---|---|---|---|
| LP 24 | silent / silent / -28 (still rising) / -11.7 | -20.9 / -18.1 / -16.0 / -14.0 | -28.5 / -21.4 / -15.7 / -9.6 | -25.4 / -18.3 / -12.9 / -7.7 |
| HP 12 | silent / silent / -96 / -11.7 | -15.9 / -14.1 / -13.1 / -12.4 | -21.1 / -14.5 / -9.8 / -5.5 | -8.3 / -5.5 / -6.7 / -9.1 |
| HP 24 | silent / silent / -28 / -11.7 | -19.4 / -16.0 / -13.1 / -10.2 | -24.1 / -17.5 / -12.8 / -8.4 | -10.5 / -6.9 / -7.1 / -9.0 |
| BP 24 | silent / silent / -52 / -37.7 | -46.9 / -44.1 / -41.9 / -39.8 | -52.0 / -44.9 / -38.9 / -32.3 | -51.2 / -44.1 / -38.6 / -32.6 |
| NOTCH 12 | silent / silent / silent / -55.2 | -45.7 / -38.4 / -32.8 / -27.4 | -61.7 / -41.9 / -27.9 / -16.3 | -43.1 / -29.9 / -23.4 / -16.9 |

(The SVF 12 and 24 do not oscillate below RES 18.5: `svfDamping(17.6)` = +0.0044. NOTCH and
BP taps output a harmonic residue, not the ring: the DIODE NOTCH's steady output is the
ring's third harmonic (zero crossings at 330 Hz for FREQ 110), the ladder NOTCH's its
second.)

Dump `free HP 12 110 Hz RES 17 LADDER -> DIODE`: the DIODE's fundamental starts at -3.7 dB
(1.5 dB over its steady -5.2), peaks at -3.3 at 36 ms and settles by 250 ms (|y| peak 0.868
against the DIODE's steady 0.554: the +3.9 dB miss). At RES 17 the DIODE is 2.4 % over its
oscillation point, so its amplitude relaxes with a time constant of about 100 ms.

Dump `free NOTCH 12 110 Hz RES 17 LADDER -> DIODE` (+21.4 dB): the DIODE NOTCH's steady
output is -41 to -45 dBFS (its third-harmonic residue; the fundamental at -75 dB). After the
seed the fundamental leaks at -22.5 dB and decays 0.15 dB / ms, reaching the floor at 330
ms; |y| peaks at 0.118 (-18.5 dBFS) against a steady peak of 0.010. The NOTCH mix cancels
the fundamental only on the limit cycle's stage relation; while the amplitude relaxes it
leaks in proportion. This is the same mechanism the 2026-10-28 ladder cap fixed for CLIP 24
-> LADDER NOTCH 24, on an engine with no cap.

### 3.4 NOTCH relaxation from a stationary source (CLIP -> LADDER NOTCH +1.2, CLIP -> DIODE NOTCH +7.8)

The same leak with the seed under or at the free ring: any settling of the ring's amplitude or
stage phases leaks through NOTCH, whose steady output is 20-60 dB under the ring. Measured in
absolute terms the events are modest (CLIP -> DIODE NOTCH 12 at 60 Hz RES 18.5: +7.8 dB over
a -23.4 dBFS RMS steady). With the DIODE cap (6, mode 2) it reads +7.4, with a 512 fade +5.0:
it is relaxation, not fade length.

### 3.5 NOTCH ring-up from a silent source (TODO class 3)

Dump `free NOTCH 12 440 Hz RES 18.5 SVF -> LADDER`: the SVF 12 is at -62 dBFS at 3 s; the
ladder rings up from the inherited level in 36 ms at 440 Hz and its fundamental overshoots
its limit cycle by 4.5 dB for about 40 ms (|y| peak 0.069, -23 dBFS, steady 0.038). At 5 kHz
RES 17 from the (silent) SVF 24: 7 dB on the fundamental, |y| peak 0.022 (-33 dBFS, steady
0.010). A saturating oscillator overshoots when it rings up from small signal, and the NOTCH
turns the overshoot into a bump at the fundamental. No seed can change it (there is nothing
to seed from); only an absolute bar makes sense here.

### 3.6 The loop blow-up into DIODE (new)

Loop rows whose peak exceeds 1.5 x the larger steady peak and 1.0 absolute, shipped code: 22,
all seeds into DIODE from SVF or CLIP at 60 Hz, RES 12 to 18.5: DIODE NOTCH 12 to |y| 23.7
(+27.5 dBFS, 7 cases), NOTCH 24 to 4.2, LP 12 1.5, BP 24 1.15, HP 12 3.2 (mode 3). Dump
`loop NOTCH 12 60 Hz RES 15 SVF -> DIODE`: |y| 20.8 in the first ms of the fade, 21.5 for 10
ms, 5.8 at 15 ms, 1.2 at 30 ms, back to the loop's level (0.4) by 50 ms. The same seed into
LADDER or CLIP peaks at 1.00 / 1.14 (the loop's own peaks).

Mechanism: below the oscillation point the SVF's (s1, s2) hold the kick's low-passed body,
not a ring; the seed scales it by `amount` (0.31 at RES 12, 0.77 at RES 15) and maps it at
FREQ into the DIODE's stage distribution `s[0] = (1 - 5 w_r^2) lp + w_r (6 - w_r^2) bp`
(about 8 x the pair into the first stage), the stage saturators clip, and the NOTCH 12 mix
(`diodeNotch`, coefficients of order 10) sums the clipped stages. The DIODE 24 NOTCH is
less exposed (4.2), LP 12 slightly (1.5). Above RES 16.5 the free-ring cap of section 6
(mode 2) removes it; below, the seed is uncapped. The ladder's own seed is also uncapped
below the oscillation point and reads 1.00.

### 3.7 Loop: the seeded SVF collapse (open)

Dump `loop HP 24 110 Hz RES 17.6 DIODE -> SVF`: y falls from -7 dB (5 ms after the switch)
to -28.6 dB at 40 ms and recovers to -12 by 80 ms, while both steady renders stay at -8 dB;
in the free ring the same pair steps from the DIODE's -6 dB to the SVF's -19 dB inside the
fade and then decays slowly (the SVF does not oscillate at 17.6). Two effects stack: the
DIODE's HP 24 output is 9-13 dB hotter than its LP pair at RES 17-17.6 (table 3.3: HP 24
-10.5 against LP 24 -25.4 at RES 17), so an LP-pair exchange steps the output down by that
much within 4.35 ms on every DIODE HP 24 -> SVF / LADDER handover; and under the loop the
seeded SVF 24 (second section seeded, first section not) interferes with the kick-driven
ring it inherits through its first section. The 20-30 ms collapse is real (8 pairs at 110 Hz
RES 17-17.6, both modes); its cause is not isolated. Candidates: output-level matching of the
seed (section 5.6) and seeding the SVF 24's first section.

### 3.8 Are the misses audible-scale?

- Phase-mismatch dips: a null or a 3 dB dip over 1-4 ms inside the fade, at the ring's
  level (-10 to -20 dBFS). A 180 degree handover at 60-110 Hz is a visible waveform kink and
  likely a soft tick; the 90 degree ones are probably inaudible. Cheap to fix (A).
- DIODE relaxation peaks: +3.9 dB for 40 ms at -2 dBFS peak (HP 12, RES 17) is a bump;
  the NOTCH leaks are a 110 Hz tone at -18.5 dBFS decaying over 300 ms where the steady
  output is -40 dBFS: audible on a bare track, masked under a loop. Cheap to fix (B).
- Ring-up overshoots into NOTCH: 4.5-7 dB on the fundamental for 40 ms at -23 to -33 dBFS.
  Soft, and the sound of the model singing up.
- Ring-ups from a quiet source (3.1): the ladder singing up over 300 ms. Correct behaviour.
- The DIODE blow-up: +27.5 dBFS for 15 ms. A click on the track; the master limiter
  catches the bus. Must fix.
- The loop SVF collapse: 20 dB for 20-30 ms at 110 Hz. Audible as a hiccup. Open.

## 4. Approaches researched

**Equal-gain versus equal-power crossfades.** The rule of thumb (Fink, Holters, Zölzer,
"Signal-matched power-complementary cross-fading and dry-wet mixing", DAFx 2016,
https://www.hsu-hh.de/ant/wp-content/uploads/sites/699/2017/10/Fink-Holters-Z%C3%B6lzer-2016-Signal-matched-power-complementary-cross-fading-and-dry-wet-mixing.pdf;
the Q-SYS crossfader reference, https://help.qsys.com/Content/Schematic_Library/crossfader.htm):
correlated signals are crossfaded linearly (equal gain, -6 dB at the centre: two identical
signals recover the original exactly), uncorrelated signals with equal-power weights (sin /
cos, -3 dB at the centre). Two self-oscillations at the same FREQ are fully correlated once
their phases match, and anticorrelated when they do not; equal-power weights then overshoot
+3 dB on every matched pair (measured: section 6). Fink et al. propose adapting the curve to
the measured correlation; for us the correlation is known in advance (a phase table), so the
fix is to match the phase and keep the raised-cosine equal-gain fade.

**Phase-matched seeding.** The wavetable literature matches partial phases across tables
before crossfading them (Puckette, *The Theory and Technique of Electronic Music*, wavetable
crossfading: "keep the phases of corresponding partials the same",
https://msp.ucsd.edu/techniques/latest/book-html/node27.html; the Applied Acoustics
Multiphonics crossfader manual recommends linear curves for correlated sources and constant
power for detuned ones, https://applied-acoustics.com/multiphonics-cv-3/manual/crossfader).
Our equivalent is section 3.2's table: rotate the (lp, bp) pair by the tap-phase difference
before writing it. It is exact for the linear part (measured within 3 degrees at the source)
and leaves the nonlinear residual of 3.2.

**Frequency matching.** Every engine's ring is trimmed to FREQ (`ladderPitchTrim`, the CLIP
and DIODE trims), so the steady rings agree within cents (zero-crossing estimates in the sweep
agree to 0.1 Hz). The residual is the amplitude-dependent pitch during ring-up or settle
(DIODE 6 % for a few ms; the ladder's small-signal pitch 4.5 % under its trimmed one), which
is an amplitude question.

**Crossfade length versus the ring period.** At 60 Hz the 192-sample fade is 0.26 of a
period, at 110 Hz 0.48: a phase mismatch is then a kink in one cycle rather than a dip
averaged over cycles. A longer fade (512: 1.3 periods at 110 Hz) softens it (mode 7: 46 ->
33 stationary misses) but costs CPU in proportion to its length (every fade block runs two
engines; `FILTERS.md` Scream CPU recorded 30.0 % max at 512 against the 25 % gate) and does
nothing for relaxation. Phase matching makes the length question moot for the fade itself;
the relaxation classes are 100-300 ms long and no affordable fade covers them.

**Running both models in parallel longer / holding the outgoing ring until the incoming one
is established.** The same cost as a longer fade (the outgoing engine ticks for the whole
hold) and the same effect on relaxation: the handover then happens later with the same
mismatch, unless the incoming engine is allowed to settle silently first, which delays the
model change by 100-300 ms at RES 17 and is a different product behaviour. Not prototyped.

**RMS- or output-level-matched seeding.** The pair exchange equalises the LP-pair level, not
the tap's output: DIODE's HP 24 is 9-13 dB hotter than its LP pair at RES 17-17.6, the
ladder's BP taps 30 dB quieter, and so on (table 3.3). Matching the output level means
scaling the pair by the tap-gain ratio and so seeding the incoming engine off its limit cycle
by that ratio; it then relaxes at its own rate (100-300 ms at RES 17-18.5). The level change
moves from inside the 4.35 ms fade to the engine's relaxation, which is smoother but changes
what a MODEL switch sounds like (the new model's level arrives late) and re-creates the
relaxation leaks of 3.3 on purpose. The ratios also move with RES (DIODE HP 24 / LP 24 is
5.6 x at RES 17 and 0.86 x at RES 20, from the oscillation trims), so the table would be
k-dependent per tap. Measured partially as mode 64 (limit-cycle seeding: when the source rings
at half its own free ring or more, start the incoming engine at its own free ring): see
section 6. Not recommended as the default.

**Capping at the incoming engine's free ring.** The ladder's rule since 2026-10-28, extended
to CLIP and DIODE from the measured free-ring table (mode 2). This keeps the seed on or under
the limit cycle, where the engines settle fastest and NOTCH leaks least; it also bounds the
below-threshold blow-up above RES 16.5.

## 5. Approaches not taken further

- Seeding the exact nonlinear limit-cycle stage distribution (the 3.2 residual): needs
  per-engine, per-k tables of the stage amplitudes and phases on the limit cycle; the ladder
  at k = 5 has |P| 0.67 against the seed's 0.707 per stage, 17 % on p1, which the HP mixes
  (fourth differences) amplify. Worth a follow-up if the HP handovers into LADDER at RES 17
  (dips -4.3 / -4.6 dB over 20-40 ms) are heard.
- Per-type pair conventions were tried in the SCREAM round (`FILTERS.md`: "A per-type sign
  (HP negated) was tried for CLIP 24 and measured worse"): a sign is one point of the table
  above; the table explains why that attempt could not work (CLIP 24 HP is at -24 degrees, not
  180).

## 6. Prototypes measured

All behind `gdsp_debug_filter_handover_mode` (uncommitted; bits add). Free ring, stationary
pairs (1172 of 2880), misses against the two bars:

| Mode | What | Misses | Peak > +1 | Dip < -3 | Worst non-NOTCH peak | Worst NOTCH peak | Worst dip |
|---|---|---|---|---|---|---|---|
| 0 | shipped | 66 | 58 | 8 | +3.90 LADDER -> DIODE HP 12, 110 Hz RES 17 | +21.4 LADDER -> DIODE 12, 110 Hz RES 17 | -4.28 DIODE -> LADDER HP 12, 110 Hz RES 17 |
| 1 | tap-phase rotation (table 3.2) | 63 | 58 | 5 | +3.90 | +21.4 | -4.57 DIODE -> LADDER HP 24, 110 Hz RES 17 |
| 2 | CLIP / DIODE seed capped at their free ring (first cut: CLIP 24 pairs capped at the LP 12 ring, not / sqrt 2) | 50 | 42 | 8 | +2.16 DIODE -> CLIP BP 24, 110 Hz RES 17 | +7.42 CLIP -> DIODE 12, 60 Hz RES 18.5 | -4.28 |
| 3 | 1 + 2 (first cut) | 46 | 41 | 5 | +2.16 | +7.42 | -4.57 |
| 3 | 1 + 2 with the CLIP 24 cap at the clean section's level (/ sqrt 2); the recommended set | **40** | 35 | 5 | **+0.57** LADDER -> DIODE HP 12, 60 Hz RES 17.6 | +7.42 | -4.57 |
| 35 | 3 + DIODE pair ceiling 0.1 below RES 16.5 (no effect on the free ring) | 40 | 35 | 5 | +0.57 | +7.42 | -4.57 |
| 7 | first-cut 3 + engine fade 512 | 33 | 27 | 6 | +1.96 | +5.04 | -4.55 |
| 8 | equal-power weights | 355 | 347 | 8 | +4.15 LADDER -> CLIP HP 24 | +21.4 | -4.28 |
| 9 | 1 + 8 | 531 | 526 | 5 | +4.15 | +21.4 | -4.57 |
| 67 | 3 + limit-cycle seeding (a source at half its free ring or more starts the incoming engine at its own free ring) | 56 | 35 | 21 | +2.06 LADDER -> DIODE LP 24, 60 Hz RES 20 | +7.71 SVF -> DIODE 24, 110 Hz RES 20 | -6.27 LADDER -> SVF BP 24, 440 Hz RES 18.5 |

With dip windows of at least one period (`GROOVY_HANDOVER_WINPERIOD=1`): mode 0 61 (58 /
3), mode 3 / 35 37 (35 / 2). The 10 ms window on a 60 Hz ring reads -6 to +2 dB with its
position on the cycle; 5 of the 8 dips were that, and with period windows the 60 Hz LADDER ->
SVF HP 24 dip reads -2.63 shipped and -1.87 with the rotation (the 10 ms window hid it).

Headline cases, peak / dip dB (mode 0 -> 1 -> 2 -> 3 -> 7):

| Case | 0 | 1 | 2 | 3 | 7 |
|---|---|---|---|---|---|
| LADDER -> SVF HP 24, 110 Hz RES 20 (180 degree) | -1.93 / -3.53 | -1.37 / -1.81 | -1.93 / -3.53 | -1.37 / -1.81 | -0.22 / -1.79 |
| SVF -> LADDER LP 12, 440 Hz RES 20 (quarter period, the documented -2.02) | -0.00 / -2.02 | -0.00 / -0.10 | -0.00 / -2.02 | -0.00 / -0.10 | -0.00 / -0.10 |
| LADDER -> DIODE NOTCH 12, 110 Hz RES 17 | +21.39 | +21.39 | +0.00 | +0.00 | +0.00 |
| LADDER -> DIODE HP 12, 110 Hz RES 17 | +3.90 | +3.90 | +0.02 | +0.02 | +0.02 |
| CLIP -> DIODE NOTCH 12, 60 Hz RES 18.5 | +7.81 | +7.81 | +7.42 | +7.42 | +5.04 |
| DIODE -> LADDER HP 12, 110 Hz RES 17 | -1.57 / -4.28 | / -4.27 | / -4.28 | / -4.27 | / -4.26 |
| SVF -> LADDER NOTCH 12, 440 Hz RES 20 (the +0.75 margin case) | +0.75 | +0.75 | +0.75 | +0.75 | +0.43 |
| CLIP -> LADDER NOTCH 24, 440 Hz RES 20 (the 2026-10-28 case) | -0.00 | -0.00 | -0.00 | -0.00 | -0.00 |
| LADDER -> SVF HP 24, 60 Hz RES 20 | -2.06 / -2.43 | same | same | same | same |
| DIODE -> CLIP BP 24, 110 Hz RES 17 (CLIP 24 cap) | +2.16 | +2.16 | +2.16 (first cut) / -0.18 | -0.18 | - |

The 60 Hz HP 24 case does not move on the 10 ms window (0.6 of a 16.7 ms period; with a
period window -2.63 -> -1.87). At 440 Hz RES 20 (the shipped test's grid) mode 3 leaves
the 96 `screamModelSwitchWhileOscillating` pairs at worst +0.75 / -0.10 dB (was +0.75 /
-2.02).

Classes left at mode 3 / 35 (40): LADDER -> DIODE NOTCH 14 (+4.8, relaxation at RES
17-17.6), CLIP -> DIODE NOTCH 9 (+7.4), DIODE -> LADDER NOTCH 9 (+4.6), DIODE -> LADDER HP
2 (-4.6), SVF -> DIODE NOTCH 2 (+1.6), CLIP -> LADDER NOTCH 2 (+1.2), LADDER -> CLIP NOTCH
1 (-3.7), DIODE -> CLIP NOTCH 1 (-3.7). All NOTCH but the two HP dips; all at RES 17-18.5
but 4. The BP and the remaining CLIP classes went with the CLIP 24 cap correction.

Loop (offset), RES 17-20, aligned dip against the quieter steady render within 330 ms, floor
-60 dBFS; peak over the larger steady peak:

| Mode | Dip < -3 | within 50 ms | Peak > +1 | Worst peak | Blow-ups (|y| > 1.5 x steady and > 1.0) |
|---|---|---|---|---|---|
| 0 | 83 | 64 | 32 | +26.7 SVF -> DIODE NOTCH 12, 60 Hz RES 17 | 22 (all RES) |
| 3 (first cut) | 62 | 37 | 12 | +2.96 DIODE -> LADDER HP 24, 110 Hz RES 20 | 10 (RES 12 / 15 only) |
| 19 (3 + DIODE seed cleared below RES 16.5) | 61 | 36 | 12 | +2.96 | 0 (RES 12 / 15: dips 53 -> 64, peaks 34 -> 4, worst +3.81) |
| 35 (3 + DIODE pair ceiling 0.1 below RES 16.5) | 61 | 36 | 12 | +2.96 | 0 (RES 12 / 15: dips 53, peaks 4, worst +3.81 SVF -> LADDER BP 24, 60 Hz RES 15) |

RES 12 / 15: 46 -> 53 dips (the input-driven class, unchanged by design), the blow-ups as
above. Mode 67 scales seeds up to the incoming free ring and makes 21 dips of its own
(scaling the SVF 24's second section up by 6 dB on BP 24 at RES 18.5 dips -6.3 dB while its
nonlinear damping takes the excess back): limit-cycle normalisation is rejected. Of the two
below-threshold guards, the ceiling (35) keeps the RES 12 / 15 dip count (53) where clearing
(19) raises it to 64: the pair seed still smooths input-driven switches at RES 12-15, it only
must not reach the DIODE's first stage at 8 x a kick body.

### 6.1 Existing bars under the prototypes

`ScreamFilterTests`, `LadderFilterTests`, `FilterIntegrationTests` and `FilterBankTests`
(139 tests) pass unchanged with the bank created in mode 3 and in mode 19
(`GROOVY_HANDOVER_MODE_DEFAULT`, read in `gdsp_filter_create` by the prototype): every
steady render and so every pin (`bitIdentity`, `driveZeroPinned`, `ladderBitIdentity`,
`clipPin`, `diodePin`) is untouched, because the changes act only in `seedTap`, and the
curvature bars (`modelSlopeSwitchSmooth`, `screamSwitchSmooth`, the mid-fade retargets) and
the oscillating-handover bars hold. Mode 35 is a subset of 19's effect on those schedules
(a ceiling instead of a clear); not run separately.

### 6.2 CPU

Modes 1 and 2 do their work in `seedTap`, once per MODEL / VOICE / SVF-SLOPE change per
side: the rotation is one `cos` / `sin` pair and the phase table one `atan2` for CLIP HP or
the DIODE taps; the cap one `sqrt` and a 5-point interpolation. Nothing is added per sample
or per block beyond a field copy. The release bench on the four RES 20 cases ("all screams
top", "screams switching top", "all ladders top", "ladders switching top"; `GROOVY_BENCH=1
swift test -c release ... --filter StreamingBenchmark`, the bench pointed at the mode
through the environment):

| Case | Shipped (mode 0): mean / p99 / max | Prototype (mode 3): mean / p99 / max |
|---|---|---|
| Waveguide all screams top | 16.38 / 18.25 / 21.44 % | 16.71 / 19.30 / 22.38 % |
| Waveguide screams switching top | 16.52 / 21.17 / 24.67 % | 16.84 / 22.17 / 25.60 % |
| Waveguide all ladders top | 17.32 / 19.37 / 23.97 % | 17.71 / 20.35 / 23.57 % |
| Waveguide ladders switching top | 15.16 / 20.22 / 23.17 % | 15.14 / 20.83 / 23.89 % |

Thread CPU, one run each, same machine, back to back. The differences (mean +0.3 / +0.3 /
+0.4 / -0.0 points, max +0.9 / +0.9 / -0.4 / +0.7) are inside the documented run-to-run
spread of these cases (`TODO.md`: "screams switching top" 24.74-26.4 % max over four runs, a
single-block spike to 41 %), and the "all" cases, which never switch, move as much as the
switching ones. The prototype also carries a per-block field copy and per-sample mode
branches that the shipped version would not. Expected cost: zero per sample.

## 7. Recommendations

See the design draft. In short: (A) the tap-phase rotation (mode 1), (B) the CLIP / DIODE
free-ring cap (mode 2) plus the below-threshold DIODE guard (mode 19 or 35, whichever the
loop and the curvature bars prefer), (C) the bar changes: compare against the source's level
at the switch, period-long dip windows, NOTCH and BP in absolute dBFS, non-stationary
sources excluded or rendered to steady (the SVF needs 5-20 s at RES 18.5 and never
oscillates below), and a blow-up bar on the loop (no handover peak over 1.5 x the larger
steady peak at any RES). Not recommended: equal-power weights, longer fades, holding the
outgoing engine, output-level matching by default. Open: the loop SVF collapse (3.7), the
nonlinear seed distribution (5), listening.

## 8. Files

- `Tests/GroovyBoxTests/FilterHandoverSweepTests.swift` (committed, disabled): the harness.
- Session scratch (not in the repo): `/tmp/handover-sweep/`: `rows-*.csv`, `traces-*.csv`,
  `dump/*.f32`, `phase*/dump`, `analyze.py` (miss classes), `traces.py`, `loopscore.py`,
  `compare.py` (modes), `dumps.py` (envelopes, fade recovery, per-cycle tracks),
  `phasefit.py` (the phase table).
- Superseded 2026-10-31: the implementation on `fix/filter-handovers` (`handoverTapPhase`, `clipFreeRing`, `diodeFreeRing` and the rotation / cap / ceiling in `seedTap`) replaces the prototype below; the handover-mode, equal-power and fade-length switches were not kept.
- The prototype diff (uncommitted, reverted): `Sources/GroovyDSP/Filter.h` (`handoverTapPhase`,
  `screamFreeRing`, `handoverFreeRing`, the rotation / cap / guard / limit-cycle blocks in
  `seedTap`), `Filter.cpp` (`handoverMode` copy, fade length, equal-power weights,
  `gdsp_debug_filter_handover_mode`, the `GROOVY_HANDOVER_MODE_DEFAULT` read in
  `gdsp_filter_create`), `include/GroovyDSP.h` (the declaration),
  `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (mode from the environment, trimmed
  cases).
