# TODO

## v0.2 -- Rhythm Algorithms + Editor Redesign

- [x] Rhythm algorithm implementations
  - [x] Euclidean (Bjorklund) with presets (Clave, Son, Bossa, etc.)
  - [x] Aksak (additive grouping) with block builder UI
  - [x] Polyrhythm (dual euclidean overlay)
  - [x] Phase shifting (Reich-style)
  - [x] Eccentric: Golomb ruler, Drunk drummer, Fibonacci, Cellular automaton
- [x] Per-voice panning -- multi-stem generators pan stems left/right
- [x] Editor panel redesign -- slide-up panel as unified track editor
  - [x] Show selected track's step row at top -- edit pattern and sound together
  - [x] Multi-stem sub-rows (SOURCE/SHIFT/RESULT for Phase, STEM A/B/RESULT for Poly)
  - [x] Rhythm algorithm controls -- per-track generator selector + params
    - [x] Dynamic UI that swaps controls based on selected RhythmMode
    - [x] AlgorithmPicker for switching between 9 modes
    - [x] Euclidean: k/n sliders + preset picker
    - [x] Aksak: block builder (tap 2/3 to add groups) + presets
    - [x] Drunk: density slider + reroll button
    - [x] Phase: offset + pan spread + timbre drift knobs
    - [x] Polyrhythm: dual k/n + pan spread + timbre drift
    - [x] Golomb: order slider
    - [x] Cellular: rule slider + preset buttons
  - [x] Algorithm badge on track row labels
  - [x] Multi-stem merged grid view (source/secondary/overlap differentiation)
- [x] Accessibility -- VoiceOver labels, adjustable actions, Reduce Motion
- [x] Pattern rotation offset -- shift any generated pattern to start on offbeat
- [x] Preset save/load -- .groovy files via SAVE/OPEN buttons

## v0.3 -- New Synth Engines

- [ ] Synth engine selector -- switch engine per track from editor UI
- [ ] Knobs update dynamically based on selected engine's parameters
- [ ] DualOscNoise wire_tone fix -- bandpass too wide and ring decays too fast, parameter barely audible
- [ ] PitchSweepDrum asym fix -- effect masked by high drive + normalize, needs stronger asymmetry curve
- [ ] LayeredTransient (clap) rework -- sound quality and output level too low, needs punchier transients
- [ ] Waveguide engine -- true bidirectional delay line with scattering junctions
- [ ] New synthesis engines (see NEW_SYNTH_ENGINES.md)
  - [ ] Modal -- struck object resonance (lowest complexity, good for percussion)
  - [ ] FM 2-operator -- classic DX-style
  - [ ] Subtractive -- analog-style (sawtooth/square + resonant filter)
  - [ ] Phase Distortion -- Casio CZ-style
  - [ ] Pulsar -- periodic burst synthesis (Curtis Roads)
  - [ ] VOSIM -- vocal formant pulses
  - [ ] Stochastic -- probability distribution synthesis (Xenakis-inspired)
  - [ ] Scanned -- mass-spring network
  - [ ] FM 4-operator -- extend 2-op with serial/parallel algorithms
  - [ ] Quindar -- Apollo-era comm tones (2525 Hz intro / 2475 Hz outro, ~250ms sine burst)

## v0.4 -- Effects + Export

- [ ] FXPanel views -- reverb and delay parameter knobs
- [ ] MatrixEditor -- F-MTX and S-MTX per-step editing
- [ ] ExportMenu -- WAV/MIDI export
- [ ] DJ/drum FX -- filter sweep, bit crusher, stutter

## v0.5 -- Performance + Polish

- [ ] Reduce DSP allocations -- pre-allocate buffers or use ContiguousArray in synth engines
- [ ] Add in-place DSP variants (inout [Float]) to avoid temp array creation
- [ ] Use vDSP/Accelerate for voice mixing and saturation loops
- [ ] Fast tanh approximation for audio thread soft clipping
- [ ] Voice.sample should reference SampleCache instead of copying the array
- [ ] Async renderAll() on startup -- don't block main thread
- [ ] Throttle currentStep UI updates to ~20Hz instead of ~86Hz
- [ ] Pre-convert groove offsets to sample counts during pattern swap
- [ ] Use track index instead of string comparison in audio callback
- [ ] Extract magic numbers in DSP/engine code to named constants
- [ ] More bars (2, 4, 8)
- [ ] 32 and 64 steps per loop (data model supports it, UI needs work)
- [ ] Tap-tempo control
- [ ] Rethink groove/shuffle engine
- [ ] Revisit pre-rendered sample approach (now that SynthEngine protocol exists)
- [ ] Timbre drift -- render a second sample with drifted synth params for multi-stem secondary voice
- [ ] Haptic feedback on interactive controls (knob drags, step toggles, BPM changes)

## v0.6 -- Apple HIG Native UI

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

## v1.0 -- Platform

- [ ] iPad layout adaptation with NavigationSplitView
- [ ] Binary app distribution

---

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
