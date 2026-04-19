# Valve Amplifier Knob Responsiveness -- Design Spec

Fix three user-reported inaudible controls in the Valve master-bus effect:
BIAS, SAG (with its ATK/REL timing knobs), and EVEN. All are caused by
coefficients / scaling that don't hit audio-unit-normalised signals hard
enough.

## Evidence

Sweeping each knob end-to-end with a 440 Hz sine at 0.3 peak through the
full valve chain at default params, measuring output RMS:

| Knob    | Range     | RMS min → max   | dB delta |
|---------|-----------|------------------|----------|
| BIAS    | 0.3 → 0.8 | 0.1989 → 0.2004  | **0.065 dB** |
| SAG_AMT | 0.0 → 1.0 | 0.2097 → 0.1812  | 1.3 dB   |
| EVEN    | 0.0 → 1.0 | 0.1995 → 0.2023  | 0.13 dB  |

BIAS is effectively a decoration. EVEN barely changes level. SAG_ATK and
SAG_REL are time-constants on an effect (SAG) that itself only produces
1.3 dB of variation -- they can't be audible as downstream consequences.

## Root causes

### BIAS: `bias / mu` makes the offset inaudible on audio-unit signals

`ValveAmplifier.swift:128-129` currently:

```swift
let pos = max(vgk + bias / mu, 0)
let neg = max(-vgk + bias / mu, 0)
```

With `mu = 100` (12AX7 default) and `bias ∈ [0.3, 0.8]`, the offset
`bias / mu` lives in `[0.003, 0.008]`. When `vgk` has magnitude 0.6
(typical master-bus peak × drive), the offset is a 0.5 % perturbation.
Sweeping the full knob range changes the offset by 0.005 -- negligible.

The spec at `docs/engines/MASTER_BUS_EFFECTS.md:372-374` prescribes the
`bias / mu` formula, but its scaling assumes physical triode voltages
(bias ~1-5 V, signal ~50 mV). We've mapped audio to unit range (-1..+1),
which breaks the scaling -- on audio signals `bias / mu` reduces to a
rounding-error offset.

### SAG: gain-reduction coefficient too small

`ValveAmplifier.swift:99-100`:

```swift
let sagGainL = 1.0 / (1.0 + sagAmt * sagL)
```

`sagL` settles at the mean-absolute of the triode output, ~0.25 for a
moderate program level. At `sagAmt = 1.0` (max):

```
sagGain = 1 / (1 + 1.0 * 0.25) = 0.80  → -1.9 dB
```

At `sagAmt = 0.0`: `sagGain = 1.0` → 0 dB. So SAG_AMT covers only 1.9 dB
of gain reduction, too subtle to perceive as "pumping". Tube plate sag
should feel like 3-5 dB of dynamic bloom at max.

### SAG_ATK / SAG_REL: downstream of SAG

These are the attack/release time constants of the sag envelope follower.
They only become audibly distinct when the sag gain reduction itself has
enough range to hear the *character* of the timing. Once SAG is fixed to
produce real gain reduction, these parameters become audible
automatically -- no separate fix needed.

### EVEN: coefficient too conservative

`ValveAmplifier.swift:111-112`:

```swift
outL = outL + even * 0.1 * (outL * outL) * (outL >= 0 ? 1 : -1)
```

At `even = 1.0` and `outL = 0.3`, added distortion is
`1.0 × 0.1 × 0.3² = 0.009`, which is ~-30 dB below the fundamental.
Second-harmonic content at -30 dB is barely distinguishable on complex
material. Tube plugins typically expose 1-10 % second-harmonic content
as their "warmth" character; `0.1` coefficient gives 1 % at max, which
is at the lower bound of perceptibility.

## Fixes

All in `Sources/GroovyBox/DSP/ValveAmplifier.swift`. No new params, no
default changes, no preset format changes, no UI changes.

### Fix 1 -- BIAS applied at signal scale, centered at 0.5

In `triodeCurve`, replace:

```swift
let pos = max(vgk + bias / mu, 0)
let neg = max(-vgk + bias / mu, 0)
```

With:

```swift
let b = bias - 0.5
let pos = max(vgk + b, 0)
let neg = max(-vgk - b, 0)
```

- At `bias = 0.5` (default): `b = 0`, the curve is symmetric around zero
  -- same as the old code's near-zero behaviour. **No audible change for
  existing presets at defaults.**
- At `bias = 0.3`: `b = -0.2`, the positive half cuts off earlier
  (stronger asymmetry, stronger 3rd harmonic).
- At `bias = 0.8`: `b = +0.3`, the negative half now conducts somewhat
  (both halves conduct, softer character).

The knob's audible range of motion now matches `vgk` magnitudes (0.3-1.2
at typical program levels), so sweeping BIAS measurably shifts the
waveform symmetry.

### Fix 2 -- SAG scaled more aggressively

Replace:

```swift
let sagGainL = 1.0 / (1.0 + sagAmt * sagL)
let sagGainR = 1.0 / (1.0 + sagAmt * sagR)
```

With:

```swift
let sagGainL = 1.0 / (1.0 + 3.0 * sagAmt * sagL)
let sagGainR = 1.0 / (1.0 + 3.0 * sagAmt * sagR)
```

- At `sagAmt = 0.0`: unchanged (gain = 1.0).
- At `sagAmt = 0.3` (default) with `sagL = 0.25`: gain = 1 / (1 + 0.225)
  = 0.816 → -1.8 dB.
- At `sagAmt = 1.0`: gain = 1 / (1 + 0.75) = 0.57 → -4.9 dB.

That's real pumping at the top of the knob's range. Default still feels
present but mild. SAG_ATK and SAG_REL become audible because the
time-constants of a real gain-reduction effect are perceptible.

### Fix 3 -- EVEN coefficient boosted 5×

Replace:

```swift
outL = outL + even * 0.1 * (outL * outL) * (outL >= 0 ? 1 : -1)
outR = outR + even * 0.1 * (outR * outR) * (outR >= 0 ? 1 : -1)
```

With:

```swift
outL = outL + even * 0.5 * (outL * outL) * (outL >= 0 ? 1 : -1)
outR = outR + even * 0.5 * (outR * outR) * (outR >= 0 ? 1 : -1)
```

- At `even = 0.0`: no change (unchanged).
- At `even = 1.0`, `outL = 0.3`: added distortion = 0.045, ~-17 dB below
  fundamental. Clearly audible second-harmonic warmth.
- At `even = 0.5`, `outL = 0.3`: added 0.0225, ~-23 dB. Noticeable but
  subtle.

## Testing

Add to `Tests/GroovyBoxTests/MasterBusTests.swift`:

1. **`valveBiasAudible`** -- render the same 440 Hz sine burst at
   `valve_bias = 0.3` vs `valve_bias = 0.8`. Compute RMS of the
   difference. Must exceed some threshold (e.g., 0.01) that clearly
   distinguishes the new implementation from the old (old: essentially
   zero; fixed: clearly non-trivial).
2. **`valveSagAudible`** -- render at `valve_sag_amt = 0.0` vs
   `valve_sag_amt = 1.0`, measure RMS at both settings. The RMS at
   max sag should be at least 3 dB below min sag (tighter than the
   current ~1.3 dB gap).
3. **`valveEvenAudible`** -- render at `valve_even = 0.0` vs
   `valve_even = 1.0`. RMS of difference must exceed threshold to
   confirm the second-harmonic contribution is audibly non-zero.

These mirror the `tapeKnobAudible` test pattern already in the file.

## Non-goals

- No changes to DRIVE, TUBE preset, OUT_GAIN, MIX, or the overall
  signal-chain topology.
- No fix for `tanh(outL)` final limiter -- the user hasn't flagged it
  and at typical valve output levels (~0.3) tanh is near-linear. Leave
  alone unless they report volume drop or flattened overall character.
- No `output_transformer`, `bypass_sag` params from the spec's 12-param
  list; those are feature additions out of scope for this fix.
- Deviation from `MASTER_BUS_EFFECTS.md:372-374` BIAS formula documented
  in this spec; the formula in the docs is physically accurate for
  triode voltages but does not produce audible effect on
  audio-unit-normalised signals. Pragmatic override.

## Risks

- **BIAS behaviour changes under existing presets.** Old behaviour was
  near-zero across the full range; new behaviour is audibly different
  from 0.5 at both ends of the knob. A preset that set `bias = 0.3`
  previously produced essentially identical sound to `bias = 0.5`; after
  the fix it produces noticeably asymmetric clipping. Users reloading old
  presets will hear the change. This is the intended behaviour -- BIAS
  was a dead control and is now alive -- but worth noting in the commit
  message.
- **SAG now provides real gain reduction.** Presets with high `sag_amt`
  will now audibly duck the signal. Users may want to raise `drive` or
  `out_gain` to compensate.
- **EVEN 5× bump** may sound too harsh at `even = 1.0`. If listening
  validation reveals harshness, drop the coefficient to 0.3 instead.
