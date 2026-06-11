# Testing -- groovy.swift

The test suite lives in `Tests/GroovyBoxTests/` and uses Swift Testing
(`import Testing`, `@Suite`, `@Test`, `#expect`). One legacy XCTest placeholder
(`GroovyBoxTests.swift`) remains; new tests should use Swift Testing.

## Running tests

```bash
swift test                                      # full suite
swift test --filter SequencerPatternTests       # one suite
swift test --filter FM2OpTests.testRender       # one test
swift test --parallel                           # parallel (default for Swift Testing)
```

Tests run against the `GroovyBox` target via `@testable import GroovyBox`, so
internal types are reachable from test code.

## Coverage map

Pure-logic modules are unit-tested. Audio rendering is verified by asserting
non-silent output and correct sample counts rather than bit-exact waveforms.

| Suite | Area | What's tested |
|-------|------|---------------|
| `DSPTests` | `DSP/` primitives | Biquad low/high/band-pass response, envelopes, noise, saturation, wave-fold, ramp |
| `SynthEngineTests` | `SynthEngines/` registry | All engines registered, `defaultParams` keys match `paramRanges`, non-silent output, correct sample count |
| `ClapEngineTests`, `FM2OpTests`, `WaveguideTests`, `VosimTests`, `PulsarTests`, `StochasticTests`, `PhaseDistTests`, `ScannedTests` | Per-engine detail | Signal-chain specifics: discrete param labels, parameter sensitivity, algorithm/waveform variations |
| `RhythmGeneratorTests` | `RhythmGenerators/` | Known patterns (Euclidean clave/cinco/bossa, Aksak presets, Golomb rulers, cellular Wolfram rules, Fibonacci positions) |
| `RotationTests` | Pattern rotation | Offset 0 is identity; positive/negative offsets rotate correctly on single-stem and multi-stem generators |
| `SequencerPatternTests` | `Sequencer/` data model | Default 16 steps x 6 tracks, track manipulation, groove sample conversion |
| `SequencerEngineTests` | Engine lifecycle | Starts not-playing, `initBridge` readiness, start/stop, pattern swap flag |
| `EngineSelectorTests` | Track engine swapping | `TrackState` display name, changing engine clears stale params, defaults repopulate |
| `PresetTests` | `.groovy` save/load | `RhythmMode` Codable round-trip for every mode, full session round-trip |
| `FXTests` | Per-track FX | Filter / bit crusher / stutter produce different output from bypass, block-vs-sample equivalence |
| `DelayTests` | `DSP/` delays | `DSPCircularBuffer` read/write, Euclidean/BBD/PerBand/PitchShift/Waveguide delay processors produce tails |
| `ReverbTests` | `DSP/` reverbs | `ReverbPrimes` tables, FDN/Spring/Diffusion/Granular/Plate/Modal reverb tails and decay |
| `MasterBusTests` | `DSP/MasterBusChain` | Empty chain is passthrough; compressor/limiter gain reduction; Tape/Transformer/Valve/Console saturation character |
| `TapeWowFlutterTests` | `DSP/TapeMachine` wow/flutter | Calibration: flutter depth 0.001 -> <0.4% pitch deviation; wow depth 0.003 -> <0.9%; cross-speed consistency; stability ordering (speed 0 > speed 2); transient-coupled flutter boost (loud > quiet) |
| `PipelineTests` | `Sequencer/SequencerCallback` | 4-pass pipeline end-to-end on a synthetic `AudioBufferList` |
| `AudioExporterTests` | `Export/AudioExporter` | Correct sample count per tempo/steps, stem-vs-master consistency, bypass-FX option |
| `MIDIExporterTests` | `Export/MIDIExporter` | Percussion track note mapping, variable-length quantity encoding, tempo meta event |

SwiftUI views (`Views/`) are not unit-tested -- verify them by running
`swift run` and driving the UI manually.

## Writing new tests

1. Create `<Area>Tests.swift` (or extend an existing suite) under
   `Tests/GroovyBoxTests/`.
2. Use the Swift Testing form: `@Suite("Name") struct Foo { @Test(...) func bar() { #expect(...) } }`.
3. For DSP work, assert against properties rather than bit-exact output: correct
   length, finite samples (no NaN/Inf), non-silent peak (`peak > 0.01`),
   parameter sensitivity (changing a knob changes the output), and RMS bounds
   after filters.
4. For rhythm generators, compare against a known boolean pattern -- these are
   deterministic and easy to hand-verify.
5. For anything that touches the audio thread, test via the public API
   (`SequencerEngine`, `PatternView`) rather than invoking the render callback
   directly; use `PipelineTests` as the template if you need to drive an
   `AudioBufferList`.

Audio quality is verified by ear. If the output sounds like Vogon poetry,
something has gone terribly wrong.
