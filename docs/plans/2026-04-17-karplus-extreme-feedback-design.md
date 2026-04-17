# Karplus-Strong Extreme Feedback -- Design Spec

Extend the `KarplusStrongEngine` so the `ks_feedback` knob can produce the full
range from polite pluck to screaming self-oscillation. Today the knob barely
affects sustain because the Karplus loop stops running after 0.25 s regardless
of feedback, and the loop has no nonlinearity to keep >= 1.0 feedback stable.

## Goals

- Let `ks_feedback` audibly approach and cross 1.0 without blowing up.
- Let the engine actually ring for long notes when feedback is high.
- Add in-loop saturation so extreme feedback has character (growl, wire buzz,
  Extended Karplus-Strong), not just longer decay.
- No existing preset should sound meaningfully different with defaults loaded.

## Non-goals

- No changes to the `additiveBass` sub-80 Hz fallback -- it is not a feedback
  loop, so in-loop drive has nothing to saturate. The new `ks_loop_drive` knob
  silently has no effect below 80 Hz.
- No UI / SoundEditor changes beyond the automatic knob appearing for the new
  param (SoundEditor reads `paramRanges` and renders knobs dynamically).
- No preset format changes. Old presets load; new param takes its default.

## Changes

### 1. `Models/Constants.swift`

Raise the Karplus render-window ceiling:

```swift
static let karplusMaxRenderRatio: Float = 0.80   // was 0.25
```

The existing exponential tail-fade past `maxRender` stays intact -- it is now
only used for notes longer than 0.8 s of render buffer, and acts as a safety
net rather than the primary decay shape.

### 2. `SynthEngines/KarplusStrongEngine.swift`

Widen `ks_feedback` and add `ks_loop_drive`:

```swift
let defaultParams: [String: Double] = [
    // ... unchanged keys ...
    "ks_feedback": 0.985,           // unchanged
    "ks_loop_drive": 0.15,          // NEW -- tiny dirt by default
    // ... unchanged keys ...
]

let paramRanges: [String: ClosedRange<Double>] = [
    // ... unchanged keys ...
    "ks_feedback": 0.95...1.01,     // was 0.95...0.999
    "ks_loop_drive": 0...1,         // NEW
    // ... unchanged keys ...
]
```

In `render(...)`, read the new param and pass it through:

```swift
let ksLoopDrive = Float(params["ks_loop_drive"] ?? 0.15)
// ...
var ks = karplusStrong(
    frequency: noteHz, sampleCount: n, sampleRate: sampleRate,
    feedback: ksFeedback, brightness: ksBrightness,
    loopDrive: ksLoopDrive                              // NEW
)
```

### 3. `DSP/DSPKarplus.swift`

Add `loopDrive` parameter (defaulted for source-compatibility with any future
callers) and insert an asymmetric tanh saturator inside the feedback loop,
after the loop filter and feedback gain:

```swift
func karplusStrong(
    frequency: Float,
    sampleCount: Int,
    sampleRate: Int,
    feedback: Float = 0.99,
    brightness: Float = 0.75,
    loopDrive: Float = 0                // NEW
) -> [Float] {
    // ... existing setup unchanged ...

    for i in 0..<maxRender {
        let current = delayLine[readPos]
        let averaged = brightness * current + (1 - brightness) * prev
        prev = averaged
        let filtered = loopFilter.processSample(averaged)
        var fed = filtered * feedback
        if loopDrive > 0 {
            // Asymmetric tanh, matches the house asymmetricSaturation shape
            // but applied sample-at-a-time inside the delay loop.
            let bias = 0.25 * loopDrive
            let gain = 1 + 4 * loopDrive
            fed = tanh((fed + bias) * gain) - tanh(bias)
        }
        output[i] = current
        delayLine[readPos] = fed
        readPos = (readPos + 1) % delay
    }

    // ... existing tail-fade unchanged ...
}
```

The saturator is the stability mechanism for `ks_feedback >= 1.0`. With
`loopDrive = 0` the loop behaviour is bit-identical to today.

`additiveBass` (sub-80 Hz branch) is **not** modified.

## Signal-flow summary

```
noise burst exciter
  -> delay line
       ^
       |  [feedback loop]
       |     <- one-pole average -> biquad lowpass -> * feedback -> tanh(loopDrive) ->
       |                                                            ^^^^^^^^^^^^^^^^^^
       |                                                            NEW: asymmetric,
       |                                                            bypassed when drive = 0
  -> output tap
```

## Testing

Add to the Karplus engine tests (likely `SynthEngineTests` or a new
`KarplusEngineTests` suite):

1. **Extreme stability.** `ks_feedback = 1.005`, `ks_loop_drive = 0.5`,
   render 2 s at default note. Assert all samples finite
   (no NaN, no Inf) and peak <= 1.5. Proves the in-loop saturator keeps
   feedback >= 1.0 bounded.
2. **Short notes unchanged.** Render 0.2 s at `ks_feedback = 0.985`,
   `ks_loop_drive = 0`. Every sample must be bit-identical to a saved
   reference buffer from the pre-change engine. Proves the first 0.2 s
   (entirely inside the old 0.25 s window) has not drifted -- only the
   tail beyond that window is newly ringing.
3. **Drive-zero is a true no-op.** Same as above but at `ks_feedback =
   0.998` and across 0.4 s: samples inside the old window (< 0.25 s of
   render) must be bit-identical; samples after it will naturally differ
   because the loop now runs instead of tail-fading. Proves `loopDrive =
   0` bypasses the saturator cleanly.
4. **Existing sample-count / non-silent tests in `SynthEngineTests`
   continue to pass** for the new default `ks_loop_drive = 0.15`.

## Risks and mitigations

- **High feedback + high brightness + zero drive -> potential blow-up.** The
  loop filter still attenuates high frequencies, so this should be damped,
  but test case 1 covers it. If stability fails at `loopDrive = 0` with
  `feedback = 1.01`, we either (a) clamp feedback to 0.999 when drive is 0,
  or (b) always run a minimal tanh even at drive = 0. Decide after running
  test 1.
- **Preset drift.** Existing `.groovy` presets omit `ks_loop_drive`, so they
  load with the new default (0.15) and will sound very slightly dirtier than
  before. This is acceptable (per user decision) but worth calling out in
  the commit message.

## Out-of-scope follow-ups

- A separate UI affordance (colour, warning, detent) for `ks_feedback >= 1.0`
  so users know they are in self-oscillation territory.
- Exposing `loopDrive` as a modulation target in the future modulation
  system (v0.8).
- Reworking `additiveBass` to be an actual resonant filter / Karplus variant
  so sub-80 Hz notes respond to feedback as a loop gain. Separate effort.
