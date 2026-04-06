# TODO

## v0.2 -- Rhythm Algorithms + Editor Redesign

- [ ] Rhythm algorithm implementations (see RHYTHM_ALGORITHMS.md)
  - [ ] Euclidean (Bjorklund) with presets (Clave, Son, Bossa, etc.)
  - [ ] Aksak (additive grouping) with block builder UI
  - [ ] Polyrhythm (dual euclidean overlay)
  - [ ] Phase shifting (Reich-style)
  - [ ] Eccentric: Golomb ruler, Drunk drummer, Fibonacci, Cellular automaton
- [ ] Editor panel redesign -- slide-up panel as unified track editor
  - [ ] Show selected track's step row at top -- edit pattern and sound together
  - [ ] Rhythm algorithm controls -- per-track generator selector + params
    - [ ] Dynamic UI that swaps controls based on selected RhythmMode
    - [ ] Manual: step grid only (current behavior)
    - [ ] Euclidean: k/n sliders + preset picker
    - [ ] Aksak: block builder (tap 2/3 to add groups)
    - [ ] Drunk: density slider + reroll button
    - [ ] etc. -- each algorithm defines its own control layout
  - [ ] Synth engine selector -- switch engine per track
  - [ ] Knobs update dynamically based on selected engine's parameters
- [ ] Add pattern save/load

## v0.3 -- New Synth Engines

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
- [ ] Debounce knob drag -- throttle SampleCache.invalidate to ~5Hz instead of 50Hz
- [ ] Throttle currentStep UI updates to ~20Hz instead of ~86Hz
- [ ] Pre-convert groove offsets to sample counts during pattern swap
- [ ] Use track index instead of string comparison in audio callback
- [ ] Extract magic numbers in DSP/engine code to named constants
- [ ] More bars (2, 4, 8)
- [ ] 32 and 64 steps per loop (data model supports it, UI needs work)
- [ ] Tap-tempo control
- [ ] Rethink groove/shuffle engine
- [ ] Revisit pre-rendered sample approach (now that SynthEngine protocol exists)

## v1.0 -- Platform

- [ ] iPad layout adaptation with NavigationSplitView
- [ ] Binary app distribution

---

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
