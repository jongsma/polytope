# Spring Reverb Finetune -- Design Spec

Address three user-reported symptoms in `DSP/SpringReverb.swift`:

1. **Overall wet level is too quiet** -- the reverb is hardly noticeable.
2. **DECAY knob has no audible impact** -- short and long settings sound the same.
3. **DRIVE is a volume knob, not character** -- the `/ drive` tail on the saturator cancels its own gain, matching the bug pattern already fixed elsewhere (commit `d8615e5`).

Scope is "finetune": no new knobs, no architecture change, no param-range or default changes (and therefore no preset-format change). Pure DSP corrections plus a stereo routing fix.

## Root causes

### a. RT60 constant wrong (primary cause of symptoms 1 and 2)

Line 61:

```swift
let feedback = exp(-3.0 * avgChainLength / (Float(decayS) * sr))
```

The correct RT60 decay constant is `ln(1000) = 6.908`, not `3.0`. With `3.0`, the
formula actually computes RT26 (time to -26 dB) rather than RT60. Audit
confirms every other reverb in the codebase (`FDNReverb`, `DiffusionReverb`,
`PlateReverb`, `WaveguideDelay`) uses the correct `6.908`.

Numerical effect at the default round-trip length (`avgChainLength ≈ 889`
samples at `tension=0.5`, sampleRate=44100):

| `rv_decay` setting | current `feedback` | actual RT60 (current) | fixed `feedback` | actual RT60 (fixed) |
|---|---|---|---|---|
| 0.5 s | 0.886 | ~1.15 s | 0.757 | 0.50 s |
| 2.0 s | 0.970 | ~4.60 s | 0.933 | 2.00 s |
| 8.0 s | 0.992 | ~17.3 s | 0.983 | 8.00 s |

Two consequences:

- The knob's effective range was compressed -- even `0.5` produced a full
  second of tail, so short/long settings all sounded like "medium long."
  Fixing the constant widens the perceived range and makes the knob match
  its label.
- At high `rv_decay`, the loop gain was very close to 1.0 (0.992) with the
  damping lowpass as the only thing bounding it. Some wet energy was
  getting lost to aggressive lowpass damping rather than returning in the
  feedback path, contributing to the "hardly noticeable" feel.

### b. Damping lowpass cutoff too low (amplifies symptoms 1 and 2)

Line 67:

```swift
let dampCoeff = 0.05 + damping * 0.25
```

At default `damping=0.3`, `dampCoeff = 0.125`, cutoff ≈ 877 Hz. The reverb
tail loses every frequency above ~900 Hz almost immediately, so the wet
signal reads as a dull low rumble -- quiet and indistinct. Changing the
decay knob mostly changes the length of that rumble, which is hard to hear.

Widening to `0.05 + damping * 0.5` gives default cutoff ≈ 1.5 kHz and knob
reach up to ~2.5 kHz, restoring the upper mids in the tail.

### c. Drive-as-volume bug

Line 78:

```swift
let saturated = tanh(monoIn * drive) / drive
```

At `drive = 3.0` and peak inputs, output peak falls to ~0.33. Drive
attenuates instead of adding character. Drop the `/ drive` to match the
house rule established in `d8615e5`.

### d. Stereo routing wastes spring 1

Lines 114-115:

```swift
let wetL = springOuts[0] * 0.6 + wet * 0.4
let wetR = springOuts[2] * 0.6 + wet * 0.4
```

Three parallel springs, but only 0 and 2 contribute to the stereo taps.
Spring 1 only gets mixed in via the 40% mono `wet` share. Replacing with:

```swift
let wetL = (springOuts[0] + springOuts[1]) * 0.5
let wetR = (springOuts[1] + springOuts[2]) * 0.5
```

uses all three and perceptibly thickens the wet signal on both sides.
(Spring 1 appearing on both channels is fine -- real three-spring tanks
share a common mounting with significant mechanical cross-coupling.)

## Changes (exact)

All in `Sources/GroovyBox/DSP/SpringReverb.swift`:

1. Line 60 comment: `exp(-3.0 * chainLen / (decayS * sr))` -> `exp(-6.908 * chainLen / (decayS * sr))`.
2. Line 61 code: `-3.0` -> `-6.908`.
3. Line 67: `0.05 + damping * 0.25` -> `0.05 + damping * 0.5`.
4. Line 78: `tanh(monoIn * drive) / drive` -> `tanh(monoIn * drive)`.
5. Lines 114-115: replace L/R tap formulas with the all-three-springs average shown above.

## Non-goals

- No new knobs.
- No change to default values of `rv_decay`, `rv_damping`, `rv_drive`,
  `rv_mix`. Existing presets still load and produce sound within the same
  conceptual range -- just louder and more audibly different across the
  knob sweeps.
- No change to allpass stage count (still 4 per spring), no predelay, no
  resonance comb, no wobble LFO. Those are character upgrades to consider
  if the above still leaves the spring feeling thin after listening.
- No change to other reverbs -- the audit confirmed `FDN`, `Diffusion`,
  `Plate`, and `Waveguide` all use the correct `6.908`.

## Testing

Add to `Tests/GroovyBoxTests/ReverbTests.swift` (existing suite):

1. **RT60 sanity at two settings.** Impulse through the reverb at
   `rv_decay=0.5` and `rv_decay=4.0`, measure the sample index where the
   envelope falls below `1/1000 * peak`. The 4.0 case must be at least
   4x later than the 0.5 case (wide tolerance -- we are not aiming for
   exact RT60 because the damping LP and bounce cross-coupling skew the
   curve, but the ratio should be roughly proportional to the decay
   setting).
2. **Drive adds level instead of removing it.** Render same impulse at
   `rv_drive=0.5` and `rv_drive=3.0`. Peak at `drive=3.0` must be `>=`
   peak at `drive=0.5` (the saturator may compress peaks slightly at
   high drive, but it must not *attenuate* them overall). RMS at
   `drive=3.0` should be measurably higher.
3. **Stereo uses all three springs (smoke test).** Wet-only render with
   asymmetric input (click on L only): both L and R wet outputs must be
   non-silent. Currently this passes because of the mono `wet` share;
   the test is a guard against a future regression that might split the
   springs strictly L/R only.
4. **Existing ReverbTests continue to pass.** No decay-shape or RMS
   assertion should regress -- the spring-specific assertions in the
   current file (if any) may need threshold adjustments since the tail
   is now louder; update those in the same commit.

## Risks

- **Loop stability at `rv_decay=8.0`.** With the new constant, feedback
  caps at ~0.983. Combined with the damping LP (max `dampCoeff = 0.55` =>
  cutoff ~3.8 kHz), the loop should still converge. If a long-tail impulse
  test shows unbounded growth, back the damping mapping down to
  `* 0.4` and re-test. The existing `rv_drive` saturator is outside the
  feedback path so it does not help here.
- **Short-decay artifacts.** At `rv_decay=0.5`, feedback drops to 0.757.
  That is a large per-round-trip attenuation; the wet tail may feel
  abruptly truncated compared to the current behavior. This is correct
  (it now actually is a 0.5 s tail) but users with existing presets will
  hear a change. Document this in the commit message.

## Out-of-scope follow-ups

- Allpass stage count 4 -> 8 for deeper dispersion ("boing"). Separate
  effort; consider if the spring still feels thin after this pass.
- Predelay, resonance comb, wobble LFO per `docs/engines/REVERB_EFFECTS.md`
  spec. Larger effort adding three new knobs.
- A general audit of perceived loudness across all six reverbs so the
  MIX knob means roughly the same thing regardless of reverb type.
