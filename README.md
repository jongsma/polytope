# groovy.swift -- Drum Machine & Synthesizer

**groovy.swift** is a native macOS drum machine and synthesizer built with SwiftUI.
Every sound is synthesized from scratch -- no samples, no loops, no external dependencies.

A Swift fork of [Groovy Box](https://codeberg.org/tonefreak/groovy-box) by ToneFreak Digital.

---

## Features

- **5 synthesis engines** -- PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient, KarplusStrong
- **SynthEngine protocol** -- pluggable engines per track, any engine on any lane
- **Zero-lag sequencer** -- AVAudioSourceNode callback, changes heard on next step
- **RhythmGenerator protocol** -- pluggable per-track rhythm algorithms
- **Choke groups** -- hihat chokes openhat
- **Lock-free audio thread** -- double-buffered pattern state, no allocations
- **Native DSP** -- biquad filters, Karplus-Strong, pink noise, saturation, wave-folding
- **Catppuccin Mocha theme** -- dark UI with per-track accent colors
- **No external dependencies** -- pure Swift, no Python, no PythonKit

---

## Getting Started

### 1. Install Xcode

Download [Xcode](https://developer.apple.com/xcode/) from the Mac App Store (free).
After installing, open it once to accept the license, then verify in Terminal:

```bash
xcode-select --install   # installs CLI tools if not already present
swift --version           # should print Swift 6.x
```

### 2. Clone, build, and run

```bash
git clone https://codeberg.org/jongsma/groovy.swift.git
cd groovy.swift
swift build    # first build takes a moment
swift run      # launches the app
```

A window appears with the sequencer grid. Click steps to toggle them
on/off and press the play button to hear audio.

### 3. Run tests (optional)

```bash
swift test
```

### Requirements

- macOS 14.0 or newer
- Xcode 16+ (for Swift 6)

That's it. No Python, no venv, no pip install.

---

## Architecture

### Sequencer Engine

The sequencer runs as an `AVAudioSourceNode` callback directly on the audio thread.
No buffering lag -- pattern changes take effect on the very next step.

```
UI (main thread)                Audio Thread (lock-free)
  |                                |
  | writes to PendingPattern       | reads ActivePattern
  | sets needsSwap = true          | swaps at step boundary
  |                                | triggers pre-rendered samples
  |                                | mixes voices, soft clips
  |                                |
  | reads currentStep <------------| publishes step position
```

**Double-buffered pattern:** The UI writes to a pending copy. At each step boundary,
the audio thread swaps it in. No locks, no allocations on the audio thread.

**Pre-rendered samples:** One-shot hit audio per track is rendered by Swift synth
engines and cached. The audio callback plays these back from the voice pool.

### SynthEngine Protocol

Each track holds a pluggable synth engine:

```swift
protocol SynthEngine: Sendable {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float]
}
```

Default engines: PitchSweepDrum (kick), DualOscNoise (snare), MetallicPartials
(hihat/openhat), LayeredTransient (clap), KarplusStrongEngine (bass).

### RhythmGenerator Protocol

Each track can use a different rhythm algorithm:

```swift
protocol RhythmGenerator {
    var name: String { get }
    var stepCount: Int { get }
    func generate() -> [Bool]
}
```

Currently only manual mode. Planned: Euclidean, Aksak, Polyrhythm, Phase Shifting,
and more -- see `RHYTHM_ALGORITHMS.md`.

---

## Synthesis Engines

| Engine | Subtitle | Technique |
|--------|----------|-----------|
| PitchSweepDrum | Analog kick | Pitch-dropping sine + KS membrane + click + sub |
| DualOscNoise | Snare wire | Coupled sine modes + bandpass pink noise |
| MetallicPartials | Cymbal | Inharmonic partials at Bessel ratios + noise |
| LayeredTransient | Hand clap | Staggered noise bursts + body resonance |
| KarplusStrong | Plucked string | KS delay line + sub osc + pitch bend |

See `SYNTH_ENGINES.md` for full signal chains and parameter tables.
See `NEW_SYNTH_ENGINES.md` for planned engines (FM, Subtractive, Modal, etc.).

---

## Project Structure

```
groovy.swift/
├── Package.swift
├── Sources/GroovyBox/
│   ├── GroovyBoxApp.swift
│   ├── ContentView.swift
│   ├── DSP/                             # Shared DSP primitives
│   │   ├── DSPFilters.swift             # Biquad LP/HP/BP
│   │   ├── DSPEnvelope.swift            # Exponential decay
│   │   ├── DSPNoise.swift               # White + pink noise
│   │   ├── DSPSaturation.swift          # Asymmetric sat, wave-fold, clip
│   │   ├── DSPKarplus.swift             # Karplus-Strong synthesis
│   │   └── DSPUtils.swift               # Normalize, mix, ramp
│   ├── SynthEngines/                    # Pluggable synth engines
│   │   ├── SynthEngine.swift            # Protocol + registry
│   │   ├── PitchSweepDrum.swift
│   │   ├── DualOscNoise.swift
│   │   ├── MetallicPartials.swift
│   │   ├── LayeredTransient.swift
│   │   └── KarplusStrongEngine.swift
│   ├── Sequencer/                       # Audio-thread sequencer
│   │   ├── SequencerEngine.swift        # Public API, AVAudioEngine
│   │   ├── SequencerCallback.swift      # Lock-free render callback
│   │   ├── SequencerPattern.swift       # TrackState, pattern, voices
│   │   ├── PatternView.swift            # @Observable UI projection
│   │   └── SampleCache.swift            # Pre-rendered hits
│   ├── RhythmGenerators/
│   │   └── RhythmGenerator.swift
│   ├── Models/
│   │   └── Constants.swift
│   ├── Views/
│   │   ├── TransportBar.swift
│   │   ├── BPMControl.swift
│   │   ├── SequencerGrid.swift
│   │   ├── TrackRow.swift
│   │   ├── EditorPanel.swift
│   │   ├── KnobView.swift
│   │   ├── SoundEditor.swift
│   │   ├── MixerPanel.swift
│   │   └── BassPitchEditor.swift
│   └── Theme/
│       └── GroovyTheme.swift
└── Tests/GroovyBoxTests/
    ├── DSPTests.swift
    ├── SynthEngineTests.swift
    ├── SequencerPatternTests.swift
    ├── SequencerEngineTests.swift
    └── RhythmGeneratorTests.swift
```

---

## Controls

| Action | Result |
|--------|--------|
| Click step | Toggle gate (heard on next playhead pass) |
| Click track name | Select for editing, opens editor panel |
| PLAY/STOP | Toggle playback |
| Drag BPM number | Change tempo up/down |
| Click BPM number | Type a specific tempo |
| Volume slider | Master output volume |
| GROOVE picker | Select swing/shuffle style |
| Drag knob | Adjust synth parameter |
| Double-click knob | Reset to midpoint |

---

## License

MIT License -- see [LICENSE](LICENSE) for details.

---

## Credits

Built by **Klaas-Jan Jongsma**
Forked from [Groovy Box](https://codeberg.org/tonefreak/groovy-box) by ToneFreak Digital
