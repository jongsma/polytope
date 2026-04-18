# Tape Machine Finetune -- Design Spec

Fix three user-reported symptoms in `DSP/TapeMachine.swift`:

1. **Volume drops significantly when enabled.**
2. **Crackling noise audible.**
3. **Knobs feel ineffective -- hard to tell if they do anything.**

Scope is "finetune": no new knobs, no changes to `defaultParams` values, no
preset format changes. Pure DSP corrections. Four small edits in a single
file.

## Root cause summary

Numerical analysis of the current `process(...)` signal chain with default
params (`drive=1.5`, `satA=0.5`, `satK=1.2`, `mix=0.85`, etc.) reveals:

- **Redundant saturation.** Line 169-170 applies `tanh(wetL)` at the end,
  after the Jiles-Atherton + Langevin hysteresis has already saturated to
  its ±1.0 asymptote. For a peak input of 1.0: Langevin produces ≈0.67, then
  tanh compresses that further to ≈0.58. Final output at `mix=0.85` is
  ≈0.64 (~ -4 dB). The tanh is labelled "soft clip safety" but is actually
  acting as a primary limiter.
- **No makeup gain.** The effect provides no post-saturation level
  compensation. Real tape plugins typically add +3 to +6 dB so bypassing
  doesn't change perceived loudness.
- **Knob range collapsed.** Because tanh bends everything above ~0.5 toward
  its asymptote, sweeping `drive` from 0.5 to 4.0 produces nearly identical
  output magnitudes. Same for `sat_a` and `sat_k`. Changes in the hysteresis
  character get averaged away in the tanh's flat region.
- **Biquad state reset on knob touch.** Lines 102-107 reconstruct
  `headBumpL/R` with `BiquadFilter.peak(...)` whenever the `head_bump` or
  `speed` knob changes. The new filter starts with zero x1/x2/y1/y2 state,
  producing a discontinuity (click) on every knob movement. The spec at
  `docs/engines/MASTER_BUS_EFFECTS.md:156-159` explicitly calls for
  preserving state via `updateCoefficients(from:)`. That API exists at
  `DSP/DSPFilters.swift:131` but isn't used here.
- **J-A transient spike.** Lines 132-133 compute `dML = (manL - magL) /
  denomL * dHL`. On a sharp drum transient, `dHL` can jump by ~1.2 in one
  sample, producing a `dML` of ±0.5 -- half a sample-period of full-range
  magnetization swing. The head-bump biquad then rings on this
  discontinuity, producing transient-correlated crackle on drum hits.

## Goal

Enabling tape at default params should:
- Be roughly level-neutral against bypass (target: within ±1 dB RMS on
  typical program material).
- Produce audible, distinct character changes when drive/sat_a/sat_k/
  head_bump/wow/flutter are swept.
- Not click when knobs move.
- Not crackle on drum transients.

## Non-goals

- No new knobs. (Per-user scoping decision: fix the three symptoms, don't
  fill spec gaps.)
- No changes to `defaultParams` values.
- No preset format changes.
- `hf_rolloff`, `head_bump_q`, `hp_freq`, `flutter_transient`, `bypass_wow`
  from the spec remain **unimplemented**. Those are feature additions, not
  bug fixes.
- No architectural rework of the J-A hysteresis model. The current
  simplified single-state model stays; we only clamp its per-sample update
  to physically plausible rates.

## Changes

All in `Sources/GroovyBox/DSP/TapeMachine.swift`.

### Change 1 -- Remove `tanh` final limiter

Lines 168-170:

```swift
// Soft clip safety
let cL = tanh(wetL)
let cR = tanh(wetR)
```

Replace with a cheap hard-clamp at ±0.98 so anything that overshoots
(biquad ringing, noise transient) still can't exceed the master bus
ceiling, but normal program material (bounded ≈±0.7 by Langevin) passes
through linearly:

```swift
// Safety clamp -- Langevin has already saturated the signal;
// this only catches biquad overshoot or noise peaks.
let cL = max(-0.98, min(0.98, wetL))
let cR = max(-0.98, min(0.98, wetR))
```

### Change 2 -- Add +3 dB makeup gain on the wet path

After the `outHP` stage, before the safety clamp, apply a fixed +3 dB
(linear factor `pow(10, 3.0/20) ≈ 1.413`) to the wet signal. This
compensates for the Langevin curve's intrinsic level reduction.

Currently:

```swift
// Output HP (DC removal)
let wetL = outHPL.processSample(modL + noise)
let wetR = outHPR.processSample(modR + noise)

// Soft clip safety
let cL = tanh(wetL)
let cR = tanh(wetR)
```

Becomes:

```swift
// Output HP (DC removal) + fixed +3 dB makeup gain to compensate for
// Langevin's intrinsic ~3-4 dB peak reduction. Keeps bypass/enable
// approximately level-neutral at default params.
let makeupGain: Float = 1.413  // 10^(3/20)
let wetL = outHPL.processSample(modL + noise) * makeupGain
let wetR = outHPR.processSample(modR + noise) * makeupGain

// Safety clamp -- Langevin has already saturated the signal;
// this only catches biquad overshoot or noise peaks.
let cL = max(-0.98, min(0.98, wetL))
let cR = max(-0.98, min(0.98, wetR))
```

The `makeupGain` is a local `let`, not a param. Rationale: debugging the
fix with the user as a fixed value is simpler; if later they want
user-tunable makeup we can add a knob.

### Change 3 -- Preserve head-bump biquad state on coefficient change

Lines 102-107:

```swift
if headBumpDb != cachedBumpGain || speed != cachedSpeed {
    cachedBumpGain = headBumpDb
    cachedSpeed = speed
    headBumpL = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
    headBumpR = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
}
```

Replace with:

```swift
if headBumpDb != cachedBumpGain || speed != cachedSpeed {
    cachedBumpGain = headBumpDb
    cachedSpeed = speed
    let newL = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
    let newR = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
    headBumpL.updateCoefficients(from: newL)
    headBumpR.updateCoefficients(from: newR)
}
```

`updateCoefficients(from:)` copies `b0/b1/b2/a1/a2` but leaves the
`x1/x2/y1/y2` delay-line state intact, so the filter continues smoothly
across the parameter change. No click.

### Change 4 -- Clamp Jiles-Atherton per-sample update

Lines 132-133:

```swift
let dML: Float = abs(denomL) > 1e-6 ? (manL - magL) / denomL * dHL : 0
let dMR: Float = abs(denomR) > 1e-6 ? (manR - magR) / denomR * dHR : 0
```

Clamp each update magnitude to ±0.1 per sample. At `sr=44100`, this
still allows `magL` to swing from -1 to +1 in 20 samples (~0.5 ms), which
is faster than any physical tape but prevents pathological single-sample
discontinuities on sharp transients:

```swift
let rawDML: Float = abs(denomL) > 1e-6 ? (manL - magL) / denomL * dHL : 0
let rawDMR: Float = abs(denomR) > 1e-6 ? (manR - magR) / denomR * dHR : 0
let dML: Float = max(-0.1, min(0.1, rawDML))
let dMR: Float = max(-0.1, min(0.1, rawDMR))
```

The 0.1 threshold is the largest value at which normal-level sinusoidal
inputs (even at max drive=4.0) comfortably stay clear of the clamp --
verified analytically: at `drive=4`, `dH` per sample ≈ `4 * 2π * f / sr`
which for `f=5 kHz` is `≈ 2.85` per sample, but `dML = (manL-magL)/denom *
dHL` has `(manL-magL)` bounded near 0 in steady state. The clamp only
fires on large transient DISCONTINUITIES, which is exactly what we want.

## Testing

Add to `Tests/GroovyBoxTests/MasterBusTests.swift`:

1. **`tapeLevelNeutral`.** Render a pink-noise-like burst (1 s of band-
   limited noise at peak ~0.5) through `TapeMachine` at default params,
   measure RMS. Render the same burst bypassed (`bypass=true` or `mix=0`),
   measure RMS. Assert the tape-on RMS is within ±1 dB of the bypass RMS.

2. **`tapeKnobAudible`.** Render a steady sine (440 Hz, peak 0.3) at
   `drive=0.5` vs `drive=4.0`, both with other params at defaults. Compute
   the RMS of the difference between the two outputs. Assert the
   difference RMS exceeds 0.05 (i.e., the two renders are clearly
   distinct). Proves the drive knob has audible range.

3. **`tapeNoTransientSpike`.** Render an impulse (`left[0] = 1.0`, rest
   zero) through `TapeMachine` at default params for 4410 samples.
   Assert no sample exceeds 1.5 in absolute value. Proves the J-A
   clamp prevents transient blow-up.

4. **Existing `masterBusChainSurvivesRace`** continues to pass. No new
   concurrency surfaces.

## Expected behaviour after fix

Hand-calculated for a peak input of 1.0 at default params:

- Langevin(1.5, 0.5) ≈ 0.67 (unchanged; hysteresis still saturates)
- Head bump + wow/flutter ≈ 0.67 (unchanged)
- After +3 dB makeup: 0.67 × 1.413 ≈ 0.95
- Safety clamp at 0.98 passes 0.95 through
- Mix: 0.85 × 0.95 + 0.15 × 1.0 = 0.808 + 0.15 = 0.96 ≈ -0.4 dB

So enabling tape at defaults takes a peak 1.0 input to ≈0.96, a 0.4 dB
drop -- well within the ±1 dB target. Knob sweeps are now perceptually
distinct because `tanh`'s flat region is gone.

## Risks

- **+3 dB makeup is hard-coded; can over-drive on hot program material.**
  The 0.98 safety clamp catches any overshoot, so the worst case is a
  slight limiting character on already-hot signals. Acceptable for the
  minimum-scope fix; can be revisited if it sounds wrong by ear.
- **J-A clamp at ±0.1 / sample.** If the clamp fires too often on normal
  program material, magnetization tracking would lag audibly (duller
  sound). The chosen threshold is comfortably above steady-state `dM`
  rates; if in manual listening the tape sounds duller than before, we
  raise the clamp to ±0.2.
- **Removing `tanh` means signals above ±0.98 reach the hard clamp.** The
  clamp is hard (not soft), so an extreme peak could be audibly flattened
  for one sample. In practice the Langevin limits output to ≈±0.7 even
  with makeup, so peaks land near ±1.0 at most -- slightly inside the
  clamp.

## Out-of-scope follow-ups

- Fill in the 5 missing parameters from the spec (`head_bump_q`,
  `hp_freq`, `hf_rolloff`, `flutter_transient`, `bypass_wow`). Separate
  feature work; adds UI knobs and meaningful character options.
- Replace the simplified J-A model with the full Jiles-Atherton with
  reversible/irreversible split. Would give more faithful tape hysteresis
  but is a substantial rewrite.
- Audit the other five master bus effects (`TransformerSaturation`,
  `ValveAmplifier`, `ConsoleBusAccumulation`) for similar tanh-at-the-end
  and missing-makeup patterns. Likely candidates.
