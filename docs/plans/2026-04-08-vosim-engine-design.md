# VOSIM Engine -- Design Spec

**Goal:** Add a VOSIM (Voice Simulation) engine producing vocal formant sounds from squared-sine pulse trains.

**Scope:** New `VosimEngine` synth engine. Tonal (responds to `note_hz`).

---

## Signal Flow

```
Per pitch period:
  Fire N squared-sine pulses at formant1 frequency (amplitude decays per pulse)
  + Fire N squared-sine pulses at formant2 frequency (same decay, scaled by f2_level)
  + Breathy noise during pulses
  Silence fills remainder of pitch period (controlled by vo_mix)

Repeat for duration of sample.
Overall amplitude envelope (vo_body_decay) shapes the output.
```

Each pulse is one half-cycle of sin^2: `sin(pi * formant * t)^2` for `t` in `[0, 1/formant]`, then zero. Pulses are concatenated within the burst. The burst repeats at the pitch rate.

## Parameters

12 parameters:

| Parameter | Range | Default | Group | Description |
|-----------|-------|---------|-------|-------------|
| vo_pitch | 20-1000 | 120 | VO | Fundamental pitch (overridden by note_hz) |
| vo_formant1 | 200-5000 | 800 | VO | First formant frequency |
| vo_formant2 | 200-5000 | 1200 | VO | Second formant frequency |
| vo_f2_level | 0-1 | 0.4 | VO | Second formant mix level |
| vo_pulses | 1-8 | 4 | VO | Number of pulses per burst |
| vo_pulse_decay | 0.3-1 | 0.7 | VO | Amplitude decay across pulses |
| vo_brightness | 0-1 | 0.5 | VO | Pulse shaping (higher = sharper harmonics) |
| vo_body_decay | 0.05-1 | 0.25 | VO | Overall amplitude envelope decay |
| vo_noise | 0-0.5 | 0.05 | VO | Breathy noise level |
| vo_drive | 0.5-11 | 1.5 | VO | Output saturation |
| vo_hp | 20-400 | 40 | VO | Highpass cutoff |
| vo_mix | 0-1 | 0.9 | VO | Pulse/silence ratio |

## Files

- Create: `Sources/GroovyBox/SynthEngines/VosimEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift` (add to all)
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift` (add "vo" to stageOrder)
- Create: `Tests/GroovyBoxTests/VosimTests.swift`
