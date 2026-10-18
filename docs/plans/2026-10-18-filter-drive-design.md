# Filter DRIVE Redesign -- Design

**Date:** 2026-10-18
**Target version:** v0.10, on `feat/track-filter` (merged together with stage 1)
**Status:** implemented on `feat/track-filter`
**Research:** `docs/plans/2026-10-18-filter-drive-research.md` (diagnosis, sources, options A-D, measurements)
**Parent spec:** `docs/plans/2026-10-17-track-filter-design.md`

## Goal

Make the filter DRIVE knob sound like an overdrive, the way it does on the
Elektron boxes the user knows: audible from the lower half of the knob, warm at
the bottom, crunchy in the middle, flattened at the top, without making hits
quieter. User feedback after the stage 1 listening test: "the drive circuit is
not really that audible" and does not sound good.

## Decisions (user, 2026-10-18)

| Question | Decision |
|---|---|
| Design | **Option B**: full-scale level reference, hotter 32x law, drive-scaled asymmetry for even harmonics, 25 Hz DC blocker. |
| Aliasing | **Include first-order ADAA** on the saturator. |
| Branch | Stays on `feat/track-filter`; one squash-merge with stage 1. |

## The problem (research section 1)

- The trim keeps a -12 dBFS sample at its level, but calibrated hits reach the
  filter at 0 to +3.4 dBFS. At DRIVE 1 hits come out 7-13 dB quieter, more than
  the added harmonics make up: the knob reads as a compressor.
- The lower half of the knob gives 2-7 % THD on a full-scale hit, and the body
  and tail of a hit stay clean until DRIVE 0.75.
- The tanh is symmetric: odd harmonics only, no octave on a kick or bass.

## Behaviour

### Knob law (on a full-scale hit, open LP)

| DRIVE | Character | THD (100 Hz, 0 dBFS) | Level |
|---|---|---|---|
| 0 | clean, **bit-identical to today** | 0.5 % | unchanged |
| 0.25 | warm, second-harmonic led | about 4 % | peak held |
| 0.5 | crunchy (H2 about 10 %, H3 about 10 %) | about 14 % | peak held, tails about +1.5 dB |
| 0.75 | driven | about 29 % | tails about +6 dB |
| 1 | flattened, near-square peaks | about 40 % | tails and soft hits up to about +12 dB |

The LFO target (`ModTarget.filterDrive`, 0...1) stays linear in DRIVE.

### Level contract

A 0 dBFS sample keeps its level at every DRIVE. Calibrated hits (kick, snare,
bass) keep their peak within +1 dB and their RMS within about -1.6 / +1.1 dB of
dry; quiet material rises by the stage's small-signal gain, at most +13 dB at
DRIVE 1. No signal-dependent compensation. This goes into `FILTERS.md` as the
DRIVE contract.

### Unchanged

The SVF loop and its constants (`SvfState`, `kLoopHeadroom` 2.5, `kNlDamp`
1.85, `svfDamping`), RES behaviour and self-oscillation level (-11.7 dBFS at
RES 20, at every DRIVE), the halfband, dither, fades, per-sample cutoff and R
ramps, the C API, the parameter set, presets and migration. DRIVE 0 output is
bit-identical, so old sessions sound the same.

## DSP (`Sources/GroovyDSP/Filter.cpp`, `Filter.h`)

The drive stays in front of the SVF at the 2x rate (the Analog Rytm topology),
so the ladder (stage 2) and MS-20 / Diode (stage 3) reuse it as their front end.

1. **Law:** `gain = 2^(5 d)` (1x to 32x; `kDriveMaxLog2` 4 -> 5). In tanh units
   `a = gain / H`, `H = kInputHeadroom = 4`.
2. **Asymmetry:** `bias = kDriveBias * d`, `kDriveBias = 0.5` (tanh units);
   `y = H * (tanh(gain x / H + bias) - tanh(bias)) * trim`.
3. **Trim:** referenced to the larger half-wave peak of a full-scale sample:
   `trim = trim0 * tanh(1/H) / max(tanh(a + b) - tanh(b), tanh(b) - tanh(b - a))`,
   with `trim0` today's DRIVE-0 trim. At `d = 0` this reduces to today's bits.
4. **DC blocker:** one-pole high-pass at 25 Hz at the 2x rate after the stage,
   blended in over DRIVE 0...0.1 (`w = min(1, 10 d)`; `lp += c (y - lp);
   y -= w * lp`). State per channel side, cleared in `resetDsp`. At DRIVE 0 the
   blocker is not applied (bit identity).
5. **ADAA:** first-order antiderivative anti-aliasing on the biased tanh,
   `F(u) = ln cosh(u + bias)`, `y = (F(u) - F(u1)) / (u - u1)`, midpoint
   fallback when `|u - u1| < 1e-4`; one float of state per side. ADAA changes
   DRIVE 0 output slightly, so it is bypassed when the block's DRIVE is 0 at
   both ends. Above 0 it is blended in with the blocker weight `w` over DRIVE
   0...0.1 (`t = plain + w (adaa - plain)`, pure ADAA from `w = 1`), because
   first-order ADAA is a 2-tap mean at 2x (quarter-sample delay, treble
   droop) and a hard switch steps the treble: -7.7 dB re a 12 kHz tone
   unblended, -48 dB blended at DRIVE 0.001 (`adaaSwitchSmooth`, bar -40).
   State `u1` is kept current while bypassed. `ln cosh` must be evaluated
   without overflow at large `|u|` (`|u| + log1p(exp(-2|u|)) - ln 2`).
6. **Block constants:** gain, trim, bias, `tanh(bias)` and the blocker weight
   are computed at the block ends and ramped per sample, replacing today's
   per-sample `exp2` / `tanh`. This pays for most of the new cost.
7. **Real-time rules** as in `CLAUDE.md`: `GDSP_NONBLOCKING`, no allocation,
   `-ffp-contract=off`. No gain above 1 enters the SVF loop (the stage is in
   front of it; the loop is untouched).

Open tuning range, adjusted only by ear after the first build: `kDriveBias`
0.3...0.7, law top `k` 4.5...6, blocker 20...30 Hz.

### Cost

Measured in the research harness: about +40 % of the filter's own CPU with
ADAA (block constants), about +1 % of the 512-frame budget for all 7 channels.
The release benchmark (`StreamingBenchmark`) all-filters case must stay under
its 25 % budget.

## Testing (`FilterBankTests` and friends)

Change:
- `driveLevel`: 0 dBFS 100 Hz sine, open LP, at DRIVE 0, 0.25, 0.5, 0.75, 1:
  peak within -1 / +1 dB of the input, RMS within -2 / +1 dB; THD rises
  monotonically with DRIVE; H2 above 2 % at DRIVE 0.5.
- `aliasFloor`: same test signal (12 kHz, -12 dBFS, DRIVE 1); bar -45 dB.
- `bitIdentity`: driven renders re-pinned; the DRIVE-0 pins must not move.

Add:
- Small-signal policy: -30 dBFS sine, level rise at most +13 dB at DRIVE 1.
- DC: 0 dBFS 100 Hz sine at DRIVE 1 for 1 s, mean of the last 0.5 s below
  0.005; a calibrated kick's first-50 ms mean within 0.03 of dry.
- Self-oscillation at DRIVE 1: same level window as the DRIVE-0 test.
- `resonanceBound` at DRIVE 1, bar 2.1 (the DRIVE-0 case keeps 2.0).
- DRIVE sweep smoothness: an LFO-rate sweep 0 -> 1 -> 0 across blocks, through
  the ADAA bypass switch-over, has no clicks (same curvature check as the
  existing smoothing tests).
- `adaaSwitchSmooth` (added in the final review): a 12 kHz -12 dBFS tone
  switched from DRIVE 0 to 0.001 at a block boundary stays within -40 dB of
  the DRIVE-0 render.

Unchanged and must still pass: zero allocation, hostile params, NaN fallback,
chunk invariance, every DRIVE-0 test, the stage 1 tuning margins.

Listening checks (user):
- a DRIVE sweep on the Waveguide sound at fixed FREQ / RES: the tone thickens,
  the level rises only at the top, no sub-thump;
- a kick with LP 100-150 Hz, RES 6-10, DRIVE 0.5: the boom stays as loud and
  gains its octave;
- hats with HP 6 kHz at DRIVE 1: no harsh fizz;
- the RES 20 scream at DRIVE 0 and DRIVE 1: same level;
- old sessions at DRIVE 0 sound the same.

## Docs

`docs/engines/FILTERS.md` (drive stage, DRIVE contract, knob law table,
tests), `TODO.md` (done entry), parent spec Results (a pointer to this spec),
`docs/testing.md` if tests are added.

## Non-goals

- Driving the resonance loop with DRIVE (options C and D, measured and
  rejected: the resonance flattens and the RES 20 scream drops 12 dB). An
  "inside the loop" character belongs to a model (ladder, MS-20), not to DRIVE.
- Harder front-end shapes (hard clip, diode): stage 3.
- 4x oversampling.
- A separate overdrive stage after the filter.
- Any change to the knob range, UI or presets.

## Results

Implemented in Tasks 1-3 (plan `.superpowers/sdd/2026-10-18-filter-drive-plan`).
Full suite: 1217 tests, all passing (1218 after the final review).

Measured on the 100 Hz, 0 dBFS sine through an open LP (`driveLevel`):

| DRIVE | THD | H2/H1 | Peak whole render | Peak settled | RMS vs DRIVE 0 |
|---|---|---|---|---|---|
| 0 | 0.5 % | 0.002 % | -0.11 dB | -0.17 dB | 0 dB |
| 0.25 | 4.3 % | 3.3 % | +0.07 dB | -0.69 dB | -0.64 dB |
| 0.5 | 14.5 % | 9.7 % | -0.18 dB | -1.23 dB | -1.11 dB |
| 0.75 | 29.0 % | 10.3 % | +0.25 dB | -1.29 dB | -0.92 dB |
| 1 | 38.8 % | 6.3 % | +0.67 dB | -1.27 dB | -0.94 dB |

Other measurements: small-signal rise at DRIVE 1 +12.2 dB (bar 13); alias floor
-48.5 dB with ADAA (-30.1 dB without; bar -45); sine DC mean below 1e-6 (measured 1.7e-7);
self-oscillation -11.67 dBFS at every DRIVE; resonance bound at DRIVE 1 2.010
(bar 2.1); hard DRIVE step curvature 8.18 against a bar of 16.8.

Release benchmark ("Waveguide all filters", `GROOVY_BENCH=1 swift test -c release
-Xswiftc -enable-testing --filter StreamingBenchmark`), of the 512-frame budget:

| | Wall mean | Wall p99 | Wall max | Thread CPU mean | Thread CPU max |
|---|---|---|---|---|---|
| Stage 1 (before redesign) | 7.78 % | 9.63 % | 11.43 % | 7.73 % | 11.11 % |
| After redesign | 9.66 % | 11.44 % | 38.51 % | 9.65 % | 21.01 % |
| `F(u1)` cache, run 1 | 9.63 % | 11.05 % | 13.21 % | 9.63 % | 13.21 % |
| `F(u1)` cache, run 2 | 9.64 % | 11.03 % | 13.56 % | 9.64 % | 13.56 % |

The wall max is one outlier block and is not gated.

Plain Waveguide in the same run: 5.13 % mean (5.17 % with the cache). The gate
(25 % of thread CPU max) passes. Before the cache, thread CPU max roughly
doubled and the mean cost of the filters rose from about 2.5 to about 4.5
points. The Cost estimate above (about +40 % of the filter's own CPU, about
+1 % of the budget) was missed by about 2x: the filter cost rose about +80 %,
the mean by about +2 points of budget. Likely cause: the research harness
measured ADAA with a float `F`, at +40 %; the shipped `F` is double (see
Deviation 3), and `exp` plus `log1p` in double cost about 2x.

The final review added a per-side cache of `F(u1)` (the previous sample's
`F(u)`, bit-identical; recomputed while the bias ramps and after the midpoint
fallback). Thread CPU max fell from 21.01 % to 13.2-13.6 % over two runs; the
mean did not move measurably (9.65 % to 9.63-9.64 %), so part of the max drop
may be run-to-run variance in the earlier single run. A standalone `-O2` timing
of one channel (512-frame blocks, 0.8 sine plus noise, cutoff stepping) gives
53.4 / 97.9 / 99.6 us per block at DRIVE 0 / 0.5 / 1 before the cache and
54.3 / 89.4 / 91.4 us after: the cache removes about 20 % of ADAA's overhead,
not half, because one double `F` per sample and the rest of the drive stage
remain. In the second run `FM4Op heavy` (no filters) read 25.08 %, its known
gate failure (TODO.md).

### Deviations

1. Level contract: the plan's "peak on the last 0.5 s within -1 / +1 dB" does not
   hold, because the blocker removes the asymmetry's DC once settled and lowers
   the peak by about 1.1 dB. `driveLevel` measures the peak over the whole render
   (the hit contract) and adds a settled-peak bar of -1.5 / +1 dB.
2. `biasOff` is derived from the ramped bias each sample instead of being ramped
   on its own, so zero input leaves no DC offset during a DRIVE ramp
   (`driveStepSilence`: 9.5e-7 against 2.9e-2 with the linear ramp).
3. ADAA `F` is evaluated in double. A float `F` passed the original tests but
   gave -55 dBFS error spikes on slow full-scale tones; `adaaPrecision` pins it
   (curvature ratio 1.9 with double, 16.5 with float).
4. `adaaLargeInput` primes the bank, because an unprimed bank mixes in the dry
   signal for the first 192 samples.
5. `driveDC` is a regression guard rather than a RED test: the old symmetric
   stage produces no DC either.
