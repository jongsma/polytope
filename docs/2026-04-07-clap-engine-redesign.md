# LayeredTransient Clap Engine Redesign -- Design Spec

**Goal:** Rewrite the clap synth engine with a four-stage signal chain (smack, body, tone, air) for punchy 808-style default sound with range to dial in looser acoustic claps.

**Scope:** Replace the `LayeredTransient` engine implementation and update its parameters. No protocol changes, no new files -- just rewrite the render method and params.

---

## Four-Stage Signal Chain

### Stage 1: Smack (0-2ms)

The initial transient crack. White noise burst, bandpass filtered at 1.5 kHz with tight bandwidth (~800 Hz). Exponential decay at ~0.0015s. Very short, punchy.

- **Parameter:** `smack_level` (0...1, default 0.8)

### Stage 2: Body (2-15ms)

The multi-hit clap texture. Multiple staggered noise bursts (pink 65% + white 35%), each bandpass filtered around 1 kHz. Each layer's bandpass center varies slightly (+/- 6% per layer) for natural variation.

Layers are evenly spread over `body_spread` milliseconds. No amplitude falloff between layers -- all hit at equal intensity.

- **Parameters:**
  - `body_layers` (3...8, default 4) -- number of staggered hits
  - `body_spread` (1...25 ms, default 8) -- time spread between first and last layer
  - `body_level` (0...1, default 0.7)

Each layer: ~32ms of noise, exponential decay at 0.008s, bandpass center 1000 Hz * (1 + layer * 0.06), bandwidth 1500 Hz.

### Stage 3: Tone (15-60ms)

The pitched color of the clap. Resonant bandpass-filtered noise at `tone_freq`. Gives brightness or darkness to the sound.

- **Parameters:**
  - `tone_freq` (800...3000, default 1200) -- center frequency
  - `tone_decay` (0.01...0.12, default 0.04)
  - `tone_level` (0...1, default 0.5)

Generator: pink noise through a narrow bandpass (bandwidth = tone_freq * 0.5) at tone_freq.

### Stage 4: Air (60-200ms)

Room response / sustain tail. Highpassed noise (cutoff 2 kHz) with longer decay. Keeps the sound from being too dry.

- **Parameters:**
  - `air_decay` (0.03...0.25, default 0.09)
  - `air_level` (0...1, default 0.3)

Generator: white noise, highpass at 2 kHz, exponential decay at air_decay.

### Output Chain

1. Sum all four stages
2. Wave fold (if fold_amt > 0.01)
3. Asymmetric saturation with drive
4. Highpass at 120 Hz
5. Normalize

- **Parameters:**
  - `drive` (0.5...4, default 2.0)
  - `fold_amt` (0...0.8, default 0.1)

---

## Parameter Summary

| Parameter | Range | Default | Stage |
|-----------|-------|---------|-------|
| smack_level | 0...1 | 0.8 | Smack |
| body_layers | 3...8 | 4 | Body |
| body_spread | 1...25 | 8 | Body |
| body_level | 0...1 | 0.7 | Body |
| tone_freq | 800...3000 | 1200 | Tone |
| tone_decay | 0.01...0.12 | 0.04 | Tone |
| tone_level | 0...1 | 0.5 | Tone |
| air_decay | 0.03...0.25 | 0.09 | Air |
| air_level | 0...1 | 0.3 | Air |
| drive | 0.5...4 | 2.0 | Output |
| fold_amt | 0...0.8 | 0.1 | Output |

---

## UI Grouping

The SoundEditor knobs should be grouped by stage. Since SoundEditor currently renders all params in a flat sorted list, we need the parameter keys to sort into the correct visual groups. Prefix naming handles this:

```
1_smack_level
2_body_layers, 2_body_spread, 2_body_level
3_tone_freq, 3_tone_decay, 3_tone_level
4_air_decay, 4_air_level
5_drive, 5_fold_amt
```

The SoundEditor already strips underscores and uppercases the label, so `2_body_layers` displays as `2 BODY LAYERS`. The numeric prefix groups them visually in sort order.

Alternative: Add stage separator labels to SoundEditor when the prefix number changes. This is a small UI enhancement -- render a stage header ("SMACK", "BODY", "TONE", "AIR", "OUTPUT") before each group.

---

## Testing

- Engine renders non-silent output with default params (existing test pattern)
- Engine renders correct sample count
- Smack level 0 removes initial transient
- Air level 0 produces a dry clap (no tail)
- Body layers 3 vs 8 produces different density
- Output is louder than current engine at matched gain settings

---

## Files Changed

- `Sources/GroovyBox/SynthEngines/LayeredTransient.swift` -- complete rewrite of render(), defaultParams, paramRanges
- `Sources/GroovyBox/Views/SoundEditor.swift` -- add stage group headers based on param key prefix
