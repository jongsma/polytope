# TODO

## High Priority

- [ ] Port synthesis engine from Python to native Swift/AVAudioEngine
- [ ] Pluggable synth engines per track -- any engine on any lane
  - [ ] SynthEngine protocol (render, parameter list, defaults)
  - [ ] Default assignments (kick=membrane, snare=coupled membrane, etc.)
  - [ ] Allow switching engine per track (e.g. Karplus-Strong on every lane)
  - [ ] Extensible for future engines (subtractive, FM, wavetable, etc.)
- [ ] Add pattern save/load
- [ ] Modular rhythm algorithms -- pluggable RhythmGenerator protocol (see RHYTHM_ALGORITHMS.md)
  - [ ] Euclidean (Bjorklund) with presets (Clave, Son, Bossa, etc.)
  - [ ] Aksak (additive grouping) with block builder UI
  - [ ] Polyrhythm (dual euclidean overlay)
  - [ ] Phase shifting (Reich-style)
  - [ ] Eccentric: Golomb ruler, Drunk drummer, Fibonacci, Cellular automaton
- [ ] FXPanel views -- reverb and delay parameter knobs
- [x] Step position animation -- sync currentStep to playback

## Medium Priority

- [ ] ExportMenu -- WAV/MIDI export via Python
- [ ] MatrixEditor -- F-MTX and S-MTX per-step editing
- [ ] More bars (2, 4, 8)
- [ ] 32 and 64 steps per loop

## Low Priority

- [ ] iPad layout adaptation with NavigationSplitView
- [ ] DJ/drum FX -- filter sweep, bit crusher, stutter
- [ ] Rethink groove/shuffle engine
- [ ] Revisit pre-rendered sample approach when building SynthEngine protocol
- [ ] Binary app distribution
