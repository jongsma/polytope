# TODO

## v0.5 -- vDSP + Performance

- [x] Use vDSP/Accelerate for voice mixing and saturation loops (priority: Scanned engine physics)
  - [x] Block-based audio pipeline -- 4-pass architecture (step scan, voice render, per-track FX, master bus)
  - [x] VDSPBiquad -- C-level vDSP_biquad with explicit delay arrays for crackle-free sweeps
  - [x] Block-based FX processor -- filter, bit crusher, stutter operate on buffers
  - [x] DSP utilities vectorized -- saturation, normalize, addInPlace, ramp
  - [x] SampleRef -- reference-counted sample wrapper, zero-copy voice activation
  - [x] vDSP synth engines (all 14):
    - [x] Scanned -- mass-spring Laplacian, velocity/position updates, nonlinear forces
    - [x] Modal -- mode envelope multiplications, strike processing
    - [x] Pulsar -- pulsaret window (vvsinf), oscillator, envelope application
    - [x] VOSIM -- pulse generation, noise mixing, gap fill
    - [x] LayeredTransient -- noise blending, envelope application, ring modulation, wave fold
    - [x] MetallicPartials -- partial envelope, shimmer, noise blending
    - [x] PitchSweepDrum -- freq curve (vvexpf), click transient (vvsinf), mixing
    - [x] KarplusStrong -- freq curve, harmonics/sub envelope, mixing
    - [x] FM2Op -- attack ramp (vDSP_vramp), envelope pre-computation
    - [x] WaveguideEngine -- exciter generation (vvsinf, vDSP_vramp), body/dry mix
    - [x] DualOscNoise -- wire noise mixing, head/ring envelope, fold blend
    - [x] PhaseDistortion -- envelope application, filter processing
    - [x] Stochastic -- envelope application, filter processing
    - [x] Quindar -- noise generation, filter processing
- [x] Reduce DSP allocations -- inout variants for all DSP helper functions
- [x] Add in-place DSP variants (inout [Float]) -- expDecayEnvelope, pinkNoise, whiteNoise, BiquadFilter, ramp
- [x] Fast tanh approximation for audio thread soft clipping -- vvtanhf on master bus
- [x] Voice.sample should reference SampleCache instead of copying the array
- [x] Async renderAll() on startup -- don't block main thread
- [x] Throttle currentStep UI updates to ~20Hz instead of ~86Hz
- [x] Pre-convert groove offsets to sample counts during pattern swap
- [x] Use track index instead of string comparison in audio callback
- [x] Extract magic numbers in DSP/engine code to named constants
- [x] Revisit pre-rendered sample approach -- kept: correct for step sequencer (lock-free audio thread, discrete triggers)

## v0.6 -- Effects

- [ ] Delay effects -- Euclidean, Pitch-shift, Per-band, Waveguide Network, BBD (see DELAY_EFFECTS.md)
- [ ] Reverb effects -- FDN, Spring, Diffusion, Granular, Plate, Modal (see REVERB_EFFECTS.md)
- [ ] Master bus rework -- proper limiter + compressor (runs every frame, needs vDSP)
- [ ] Warmth/color -- tape saturation or analog emulation on master bus

## v0.7 -- Apple HIG Native UI

- [ ] Native UI refresh -- adopt Apple design language while keeping Catppuccin personality
  - [ ] Replace custom KnobView with SwiftUI Slider where appropriate (standard controls feel native)
  - [ ] Use `.controlGroup` and `.bordered` button styles instead of fully custom shapes
  - [ ] Adopt `.inspector` or `.sheet` for editor panel instead of custom overlay
  - [ ] Use `.toolbar` for transport controls (play, BPM, volume) in the window toolbar
  - [ ] Evaluate NavigationSplitView for track list + editor layout
- [ ] Dynamic Type support -- create semantic font size tiers that scale
  - [ ] Grid layout is fixed-pitch by design, but labels, controls, editor text should scale
  - [ ] Use `@ScaledMetric` for padding and spacing values
- [ ] Keyboard shortcuts -- Cmd+Space for play/stop, arrow keys for track navigation
- [ ] Focus management -- proper keyboard navigation through grid and editor
- [ ] Sidebar approach for tracks -- consider a sidebar with track list instead of inline buttons
- [ ] Move MIX panel to transport bar -- mixer is a global control, not per-track editor content
- [ ] Custom per-track colors -- user-selectable accent color per lane
- [ ] Pitch editor visibility -- show for tonal engines on any track, hide for percussion engines on bass
- [ ] Engine picker should indicate tonal vs percussion (icon or label)
- [ ] Track rename click target too small -- should be the whole button area, not just the text
- [ ] Pitch editor UX -- click to enable step + set note, double-click to disable. Align with step grid above
- [ ] Stutter FX -- display current division label (1/4, 1/8, 1/16, etc.) next to LEN knob
- [ ] FM 4-operator engine -- extend 2-op with DX7-style algorithms, full TX81Z 8 waveforms, engine grouping sub-menu

## v0.8 -- Polish + Features

- [ ] Modulation system -- LFOs, Sample & Hold, envelope followers to modulate synth params (especially waveguide!)
- [ ] Timbre drift -- render a second sample with drifted synth params for multi-stem secondary voice
- [ ] Haptic feedback on interactive controls (knob drags, step toggles, BPM changes)
- [ ] Preset browser -- menu with factory presets and user presets folder, quick-load without file dialog
- [ ] MatrixEditor -- F-MTX and S-MTX per-step editing
- [ ] More bars (2, 4, 8)
- [ ] 32 and 64 steps per loop (data model supports it, UI needs work)
- [ ] Tap-tempo control
- [ ] Rethink groove/shuffle engine

## v1.0 -- Platform

- [ ] iPad layout adaptation with NavigationSplitView
- [ ] Binary app distribution
- [ ] User manual -- comprehensive guide covering the application, all rhythm generators, and all synth engines with parameter descriptions, sound design tips, and example presets

---

## Done (v0.4.0)

- [x] Export -- WAV/AIFF/MIDI with track selection, stems, bypass FX
- [x] DJ/drum FX -- real-time filter sweep, bit crusher, stutter (per-track + master)
- [x] FX panel in editor -- replaces REV/DLY placeholder tabs
- [x] Audio callback refactored for per-track stereo accumulators + FX chain

## Done (v0.3.0)

- [x] Synth engine selector -- switch engine per track, dynamic knobs
- [x] Track rename -- editable display names per lane
- [x] Clap engine rework -- four-stage signal chain (smack/body/tone/air)
- [x] Snare fixes -- wire_tone, body_mode, head_ring, wire_ring controls
- [x] Kick fix -- pre-saturation asymmetric waveshaping, drive goes to 11
- [x] KarplusStrong -- biquad lowpass in delay loop
- [x] Decay/pitch knobs -- exponential curves for fine control
- [x] Discrete param menus -- labeled dropdowns for algo/waveform selectors
- [x] LEVEL knob in sound editor
- [x] Manual mode ROTATE + step preservation fix
- [x] SoundEditor stage grouping with signal flow ordering
- [x] 7 new synth engines:
  - [x] Modal -- struck object resonance
  - [x] FM 2-operator -- 4 algorithms, TX81Z waveforms
  - [x] Waveguide -- bidirectional delay, scattering junctions, tape degradation
  - [x] VOSIM -- vocal formant pulse synthesis
  - [x] Pulsar -- periodic burst synthesis (Curtis Roads)
  - [x] Stochastic -- Xenakis probability distributions, 6 interpolation modes
  - [x] Phase Distortion -- CZ-style, 10 waveforms, dual lines, ring mod
  - [x] Scanned -- mass-spring network, 8 initial shapes
  - [x] Quindar -- Apollo comm tones (CAPCOM easter egg)
- [x] Phase source editing in grid and editor
- [x] Mixer display names
- [x] Editor panel VStack layout (no overlay)
- [x] App foreground activation, SIGQUIT fix
- [x] Sample cache: fade-out, halved render buffer, stale render skipping
- [x] Bass pitch support for tonal engines (note_hz)

## Done (v0.2.0)

- [x] 8 rhythm generators -- Euclidean, Aksak, Polyrhythm, Phase, Golomb, Drunk, Fibonacci, Cellular
- [x] Per-voice panning -- multi-stem generators pan stems left/right
- [x] Editor panel redesign -- algorithm picker, per-algorithm controls, step sub-rows
- [x] Pattern rotation offset -- ROTATE knob on all algorithm views
- [x] Preset save/load -- .groovy JSON files via SAVE/OPEN buttons
- [x] Accessibility -- VoiceOver labels, adjustable actions, Reduce Motion
- [x] Sample cache stale render skipping -- eliminates knob lag
- [x] Transport controls work while editor is open

## Done (v0.1.0)

- [x] Native Swift synth engines -- PythonKit removed entirely
  - [x] SynthEngine protocol (render, parameter list, defaults)
  - [x] DSP primitives (biquad filters, envelopes, noise, saturation, Karplus-Strong)
  - [x] 5 engines: PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient, KarplusStrong
  - [x] Default engine assignments per track
  - [x] SampleCache renders via Swift directly
  - [x] Zero Python dependency
- [x] Native sequencer engine -- AVAudioSourceNode callback, zero-lag step response
- [x] RhythmGenerator protocol -- pluggable per-track algorithms
- [x] Double-buffered pattern state -- lock-free audio thread
- [x] Pre-rendered sample cache
- [x] Step position animation -- currentStep driven by audio callback
- [x] Choke groups -- hihat chokes openhat
- [x] Thread-safe pattern swap, sample cache, and needsSwap flag
- [x] Knob drag sensitivity fix -- captures start value, consistent feel
- [x] Master volume control
- [x] BPM control -- drag up/down or click to type
