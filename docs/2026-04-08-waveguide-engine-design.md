# Waveguide Engine -- Design Spec

**Goal:** Add a bidirectional delay line waveguide engine with scattering junctions, configurable exciter, and nonlinear feedback for a wide range of sounds from pipes to plucked strings to weird feedback textures.

**Scope:** New `WaveguideEngine` synth engine. Tonal (responds to `note_hz`).

---

## Signal Flow

```
Exciter -> [inject at position] -> Forward Delay Line -> Junction B (LP filter + reflection)
                                                              |
                                                              v
              Junction A (scatter + nonlinearity) <- Backward Delay Line
                    |
                    v
               [re-inject into forward line]

Output tapped from forward line
```

Two delay lines form a loop. The total loop length = sampleRate / pitch. Forward and backward lines can have asymmetric lengths (detune) for inharmonic timbres.

## Exciter Types

| # | Type | Generation | Character |
|---|------|------------|-----------|
| 0 | Noise burst | White noise * attack envelope | Plucked/struck, broadband |
| 1 | Impulse | Single sample spike + short noise tail | Sharp click, metallic |
| 2 | Filtered noise | Pink noise through bandpass at pitch | Breathy, blown, pipe-like |
| 3 | Sine burst | Sine at pitch * short envelope | Tonal strike, bell-like |

## Junction Processing

**Junction B (far end):**
- Lowpass filter controlled by `wg_brightness` (maps to cutoff as fraction of Nyquist)
- Reflection coefficient = `wg_damping`
- Energy that doesn't reflect is lost (models radiation/absorption)

**Junction A (near end):**
- Scattering coefficient `wg_scatter`: 0 = full reflection (closed end), 1 = full transmission (open/lost)
- Nonlinearity `wg_nonlin`: soft clipping in the feedback path (tanh waveshaping)
- At high nonlin values, the feedback distorts and generates new harmonics

## Parameters

13 parameters plus note_hz override for bass track:

| Parameter | Range | Default | Group | Description |
|-----------|-------|---------|-------|-------------|
| wg_pitch | 20-4000 | 220 | WG | Base pitch in Hz (overridden by note_hz) |
| wg_excite | 0-3 | 0 | WG | Exciter type (discrete: noise/impulse/filtered/sine) |
| wg_attack | 0.0005-0.1 | 0.005 | WG | Exciter duration in seconds |
| wg_brightness | 0.05-1 | 0.7 | WG | Junction B lowpass (1=open/bright, 0.05=very dark) |
| wg_damping | 0.8-0.9999 | 0.98 | WG | Loop feedback / sustain |
| wg_scatter | 0-1 | 0.1 | WG | Junction A scattering (0=closed end, 1=fully open/lost) |
| wg_nonlin | 0-1 | 0 | WG | Nonlinearity in feedback (tanh waveshaping) |
| wg_detune | 0-0.1 | 0 | WG | Forward/backward length asymmetry |
| wg_position | 0.01-0.99 | 0.5 | WG | Exciter injection point (0=end, 1=end, 0.5=middle) |
| wg_body | 0-1 | 0.2 | WG | Body resonance bandpass mix |
| wg_drive | 0.5-11 | 1.5 | WG | Output saturation |
| wg_hp | 10-800 | 30 | WG | Highpass cutoff |
| wg_mix | 0-1 | 0.8 | WG | Wet (waveguide) / dry (exciter) mix |

Ranges are deliberately wide for extreme sound design:
- `wg_damping` goes to 0.9999 for near-infinite sustain
- `wg_nonlin` at 1.0 produces heavy distortion in the loop
- `wg_detune` at 0.1 makes heavily inharmonic metallic tones
- `wg_brightness` at 0.05 produces extremely dark, thuddy tones
- `wg_pitch` goes down to 20 Hz for sub-bass drones
- `wg_attack` goes up to 100ms for long blown excitations

## Implementation Notes

### Delay Line

Two circular buffers sized to `sampleRate / pitch`. The forward line length is `baseLength * (1 + detune/2)`, backward is `baseLength * (1 - detune/2)`. Use linear interpolation for fractional delay lengths.

### Lowpass in Loop

Single-pole lowpass at junction B: `y = brightness * x + (1 - brightness) * y_prev`. Simple, efficient, and the brightness parameter directly controls the coefficient.

### Nonlinearity

At junction A: `sample = tanh(sample * (1 + nonlin * 4))` when nonlin > 0. Scales from clean reflection to heavy saturation.

### Body Resonance

Bandpass filter at the pitch frequency applied to the output and mixed in at `wg_body` level. Adds warmth and reinforces the fundamental.

### Pitch / note_hz

Like FM2Op and Modal: `let pitch = Float(params["note_hz"] ?? params["wg_pitch"] ?? 220)`.

## Files

- Create: `Sources/GroovyBox/SynthEngines/WaveguideEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift` (add to all)
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift` (add "wg" to stageOrder)
- Create: `Tests/GroovyBoxTests/WaveguideTests.swift`

## Testing

- Engine renders non-silent output (covered by generic test)
- Correct sample count (covered by generic test)
- All 4 exciter types render without crashing
- High damping produces longer sustain than low damping
- Brightness affects spectral content (high brightness = more high-frequency energy)
- Detune > 0 produces different output than detune = 0
