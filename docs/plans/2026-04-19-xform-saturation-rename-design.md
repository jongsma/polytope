# Transformer → Saturation Rename + CORE Preset Wiring -- Design Spec

Fix three problems with the master-bus Transformer effect:

1. The CORE preset knob (`xform_core` param) is wired in the UI but the engine
   ignores it (`TransformerSaturation.swift:74` is `_ = self.core`). All four
   presets (Neve / API / Vintage / Custom) audibly produce the same sound.
2. The CORE control is not visible in the UI at all -- the existing code maps
   the preset value to a state variable but never creates a `Menu` / `KnobView`
   for it.
3. Several knobs feel dead at typical master-bus signal levels (RESO fires
   only above 0.7 which program material rarely hits; HARM coefficient is
   conservative; AMOUNT-depth reads as subtle because the effect is
   bass-first by design).

Alongside, rename the section label from "XFORM" to "SAT" per user request
(the effect is conceptually a "saturation" master-bus module; transformer
physics is the implementation detail).

## Non-goals

- Keep the DSP model (integrate → flux saturate → differentiate). Bass-first
  saturation is what distinguishes this effect from TAPE (uniform hysteresis)
  and VALVE (triode transfer + sag).
- No preset file-format change. `xform_core` is already saved and loaded.
- No new parameters. Only rewire existing ones.
- Knob ranges and defaults stay the same.

## Changes

### A -- `Sources/GroovyBox/DSP/TransformerSaturation.swift`

Add a static CORE preset table and apply it in `process(...)`.

```swift
// Core preset table. Each entry:
//   (saturationMul, hpFreq, resonantFreq, harmMul, harmCenter)
// Index 0=Neve, 1=API, 2=Vintage, 3=Custom.
// For Custom, saturationMul/harmMul are 1.0 (knobs pass through unchanged)
// and hpFreq is overridden to nil meaning "use the user's xform_hp knob".
private static let corePresets: [(satMul: Float, hpFreq: Float, resFreq: Float,
                                   harmMul: Float, harmCenter: Float)] = [
    (1.0, 30,  9000,  1.0, 400),   // 0: Neve -- warm, generous 2nd
    (0.7, 50, 12000,  0.6, 300),   // 1: API -- punchy, tighter LF
    (1.4, 20,  7000,  1.3, 500),   // 2: Vintage -- more colour, rounder top
    (1.0, -1,  9000,  1.0, 400),   // 3: Custom -- hpFreq -1 means use knob
]
```

Two cached values tied to the preset (rebuild biquads on change):
`cachedCore: Int`, `cachedResFreq: Float`, `cachedHarmCenter: Float`.

In `process(...)`, at the top:

```swift
let preset = Self.corePresets[core]
let effectiveHpFreq = preset.hpFreq > 0 ? preset.hpFreq : Float(hpFreq)
let effectiveSat = max(0, min(1, saturation * preset.satMul))
let effectiveHarm = harmonic * preset.harmMul

// Rebuild HP biquad when effective hp changes. Use updateCoefficients to
// preserve filter state across preset switches (matches the pattern used
// in TapeMachine).
if effectiveHpFreq != cachedHP {
    cachedHP = effectiveHpFreq
    let newL = BiquadFilter.highpass(cutoff: effectiveHpFreq, sampleRate: sr)
    let newR = BiquadFilter.highpass(cutoff: effectiveHpFreq, sampleRate: sr)
    hpL.updateCoefficients(from: newL)
    hpR.updateCoefficients(from: newR)
}

// Rebuild resonant + harmonic biquads when preset changes.
if core != cachedCore {
    cachedCore = core
    cachedResFreq = preset.resFreq
    cachedHarmCenter = preset.harmCenter
    let rL = BiquadFilter.bandpass(center: preset.resFreq, bandwidth: 3000, sampleRate: sr)
    let rR = BiquadFilter.bandpass(center: preset.resFreq, bandwidth: 3000, sampleRate: sr)
    let hL = BiquadFilter.bandpass(center: preset.harmCenter, bandwidth: 600, sampleRate: sr)
    let hR = BiquadFilter.bandpass(center: preset.harmCenter, bandwidth: 600, sampleRate: sr)
    resonantL.updateCoefficients(from: rL)
    resonantR.updateCoefficients(from: rR)
    harmonicL.updateCoefficients(from: hL)
    harmonicR.updateCoefficients(from: hR)
}
```

Two further audibility fixes:

- RESO threshold lowered `0.7 → 0.3` so resonance actually fires at master-bus
  program levels:

  ```swift
  if abs(outL) > 0.3 { outL += resonantL.processSample(outL) * resonance }
  if abs(outR) > 0.3 { outR += resonantR.processSample(outR) * resonance }
  ```

- HARM mix coefficient raised `0.5 → 1.5` so the knob has perceivable reach:

  ```swift
  outL += harmL * effectiveHarm * 1.5
  outR += harmR * effectiveHarm * 1.5
  ```

- Feed `effectiveSat` (not raw `saturation`) into `fluxSaturate` so the Vintage
  preset's 1.4× multiplier actually drives the curve harder while API's 0.7×
  dials it back:

  ```swift
  fluxL = fluxSaturate(fluxL, sat: effectiveSat)
  fluxR = fluxSaturate(fluxR, sat: effectiveSat)
  ```

Remove the `_ = self.core` line (line 74) now that `core` is actually used.

### B -- `Sources/GroovyBox/Views/FXPanel.swift`

UI rename + add the CORE menu.

- Button label: `XFORM` / `XFORM OFF` → `SAT` / `SAT OFF` (~line 1013).
- Rename the existing `SAT` knob (saturation depth) to `AMOUNT` to avoid
  clash with the new section label (~line 1025).
- Add a new `xformCoreMenu` private view (same pattern as `tapeSpeedMenu`)
  showing the 4 preset names: Neve, API, Vintage, Custom.
- Insert the menu in the `xformSection` knob row between DRIVE and AMOUNT.

No changes to the `@State` variable name `xformCore` -- stays for binding
continuity. Only the UI label changes.

### C -- Nothing else

`pushAnalogState` already includes `"xform_core": xformCore` so the preset
value reaches the engine. `updateParams` already clamps `core = max(0, min(3, Int(...)))`.
The preset file format already stores `xform_core`. All the plumbing exists;
we just need to make it do something.

## Testing

Add to `Tests/GroovyBoxTests/MasterBusTests.swift`:

1. **`xformCoreSelectsPreset`.** Render the same 440 Hz sine through the
   transformer at each of the 4 `xform_core` values (0, 1, 2, 3). Compute
   the pairwise RMS difference between outputs at core=0 vs core=1 vs
   core=2. Assert each pair differs by at least 5% RMS. Proves each preset
   actually produces a distinct sound.
2. **`xformNoNaNAcrossPresets`.** Smoke test: render a burst at each preset
   with extreme params (drive=4, sat=1, resonance=0.3) and assert no
   samples are NaN/Inf. Protects against numerical issues from preset-
   dependent biquads.

No unit test for the UI label change (SwiftUI labels aren't easily tested).
Manual verification covers that.

## Risks

- **Existing presets with `xform_core` set to 1/2/3 will now sound
  different.** Before this change they all sounded like preset 0; after
  this change they produce their distinct characters. Intended behaviour
  (the knob was broken), but worth noting in the commit message.
- **RESO at lower threshold + higher HARM coefficient could introduce
  perceptible high-frequency content** at default settings on bright
  program material. If listening validation flags it as harsh, roll back
  RESO to 0.5 threshold and HARM coefficient to 1.0 in a follow-up.
- **`hpFreq` / knob interaction:** when a preset is selected (0/1/2), the
  user's HP knob is overridden. Changing HP while Neve is selected won't
  do anything audible. This matches the spec's intent (presets provide a
  coherent character; Custom mode is where the knob bites). Worth
  surfacing in the CORE menu UX -- probably not a problem for users who
  understand "preset vs custom" semantics.
