# 2-Operator FM Synthesis Engine -- Design Spec

**Goal:** Add a 2-operator FM synthesis engine with Yamaha-style algorithm selection and TX81Z waveform subset.

**Scope:** New `FM2OpEngine` synth engine. No UI changes needed -- the existing SoundEditor dynamically renders params and the engine picker shows it automatically.

---

## Algorithms

4 algorithms selectable via a Yamaha-style numbered parameter:

| # | Routing | Description |
|---|---------|-------------|
| 1 | Op2 -> Op1 | Serial FM -- classic modulator/carrier |
| 2 | Op2(fb) -> Op1 | Serial + Op2 self-feedback for richer harmonics |
| 3 | Op1 + Op2 | Parallel -- additive, two independent tones |
| 4 | Op1 + Op2(fb) | Parallel + Op2 feedback for noise/texture |

## Waveforms

4 waveforms per operator (TX81Z essential subset):

| # | Waveform | Formula | Character |
|---|----------|---------|-----------|
| 0 | Sine | sin(x) | Pure, clean FM |
| 1 | Half sine | max(0, sin(x)) | Brighter, odd harmonics |
| 2 | Abs sine | abs(sin(x)) | Octave up, even harmonics |
| 3 | Squared sine | sin(x)^2 | Softer, mellower |

The 4-operator FM engine (future) will use the full TX81Z set of 8 waveforms.

## Parameters

14 parameters, grouped by prefix for SoundEditor display:

| Parameter | Range | Default | Group | Description |
|-----------|-------|---------|-------|-------------|
| fm_algo | 1-4 | 1 | FM | Algorithm number |
| fm_pitch | 40-2000 | 220 | FM | Base pitch in Hz |
| fm_attack | 0.001-0.05 | 0.003 | FM | Attack ramp time |
| fm_drive | 0.5-11 | 1.5 | FM | Output saturation drive |
| fm_hp | 20-400 | 30 | FM | Highpass filter cutoff |
| op1_freq | 0.5-16 | 1.0 | OP1 | Frequency ratio to base pitch |
| op1_wave | 0-3 | 0 | OP1 | Waveform (0=sine, 1=half, 2=abs, 3=squared) |
| op1_level | 0-1 | 1.0 | OP1 | Output level (carrier level) |
| op1_decay | 0.01-2.0 | 0.3 | OP1 | Amplitude envelope decay |
| op2_freq | 0.5-16 | 2.0 | OP2 | Frequency ratio to base pitch |
| op2_wave | 0-3 | 0 | OP2 | Waveform |
| op2_level | 0-1 | 0.8 | OP2 | Modulation depth (serial) or carrier level (parallel) |
| op2_decay | 0.01-2.0 | 0.2 | OP2 | Amplitude envelope decay |
| op2_feedback | 0-1 | 0 | OP2 | Self-feedback amount (active in algos 2 and 4) |

## Signal Flow

```
Base frequency = fm_pitch

Op2:
  freq = fm_pitch * op2_freq
  waveform = selected by op2_wave
  envelope = attack ramp (fm_attack) * exponential decay (op2_decay)
  if algo 2 or 4: apply self-feedback (previous sample * op2_feedback * 2pi)

Op1:
  freq = fm_pitch * op1_freq
  waveform = selected by op1_wave
  envelope = attack ramp (fm_attack) * exponential decay (op1_decay)

Routing:
  algo 1: carrier = op1_wave(op1_phase + op2_output * op2_level * 2pi)
  algo 2: same as 1 but op2 has self-feedback
  algo 3: output = op1_output * op1_level + op2_output * op2_level
  algo 4: same as 3 but op2 has self-feedback

Output chain:
  asymmetric saturation (fm_drive)
  highpass filter (fm_hp)
  normalize
```

## Waveform Function

A single function maps waveform index to sample value:

```swift
func fmWaveform(_ phase: Float, _ wave: Int) -> Float {
    let s = sin(phase)
    switch wave {
    case 1: return max(0, s)           // half sine
    case 2: return abs(s)              // abs sine
    case 3: return s * s               // squared sine
    default: return s                  // pure sine
    }
}
```

## UI Notes

- Algorithm and waveform params are integers but rendered as knobs (values snap to whole numbers). Integer picker UI is a future v0.6 improvement.
- SoundEditor groups by prefix: FM, OP1, OP2. The stageOrder list needs `"fm"`, `"op1"`, `"op2"` added.
- Box grouping around parameter sections is deferred to v0.6 UI redesign.

## Files

- Create: `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift` (add to `SynthEngines.all`)
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift` (add `"fm"`, `"op1"`, `"op2"` to stageOrder)

## Testing

- Engine renders non-silent output with defaults (covered by existing generic test)
- Engine returns correct sample count (covered by existing generic test)
- Params match paramRanges keys (covered by existing generic test)
- Algorithm 1 (serial) produces different output than algorithm 3 (parallel)
- Waveform 0 (sine) produces different output than waveform 2 (abs sine)
