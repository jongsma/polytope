# TODO

## Done

- [x] Native sequencer engine -- AVAudioSourceNode callback, zero-lag step response
- [x] RhythmGenerator protocol -- pluggable per-track algorithms
- [x] Double-buffered pattern state -- lock-free audio thread
- [x] Pre-rendered sample cache -- Python synths rendered to one-shots
- [x] Step position animation -- currentStep driven by audio callback
- [x] Choke groups -- hihat chokes openhat

## High Priority

- [ ] Port synthesis from Python to native Swift
  - [ ] SynthEngine protocol (render, parameter list, defaults)
  - [ ] Default assignments (kick=membrane, snare=coupled membrane, etc.)
  - [ ] Allow switching engine per track (e.g. Karplus-Strong on every lane)
  - [ ] Extensible for future engines
  - [ ] Remove PythonKit dependency entirely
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
- [ ] Add pattern save/load
- [ ] Rhythm algorithm implementations (see RHYTHM_ALGORITHMS.md)
  - [ ] Euclidean (Bjorklund) with presets (Clave, Son, Bossa, etc.)
  - [ ] Aksak (additive grouping) with block builder UI
  - [ ] Polyrhythm (dual euclidean overlay)
  - [ ] Phase shifting (Reich-style)
  - [ ] Eccentric: Golomb ruler, Drunk drummer, Fibonacci, Cellular automaton
- [ ] FXPanel views -- reverb and delay parameter knobs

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

## Medium Priority

- [ ] ExportMenu -- WAV/MIDI export
- [ ] MatrixEditor -- F-MTX and S-MTX per-step editing
- [ ] More bars (2, 4, 8)
- [ ] 32 and 64 steps per loop (data model supports it, UI needs work)
- [ ] BPM slider/tap-tempo control

## Low Priority

- [ ] iPad layout adaptation with NavigationSplitView
- [ ] DJ/drum FX -- filter sweep, bit crusher, stutter
- [ ] Rethink groove/shuffle engine
- [ ] Revisit pre-rendered sample approach when building SynthEngine protocol
- [ ] Binary app distribution
