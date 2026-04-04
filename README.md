# groovy.swift -- Random Drum Machine

**groovy.swift** is a native macOS drum machine and synthesizer built with SwiftUI.
A Swift fork of [Groovy Box](https://codeberg.org/tonefreak/groovy-box), bridging to the
Python synthesis engine via PythonKit. Every sound is synthesized from scratch using
**physical modelling** -- no samples, no loops.

---

## Features

- **6 synthesis engines** -- Kick, Snare, HiHat, Open Hat, Clap, Bass
- **Physical modelling** -- membrane waveguides, plate resonators, Karplus-Strong strings
- **FM + Analog layers** -- FM synthesis with AM/RM cross-modulation on kick and snare
- **Zero-lag sequencer** -- AVAudioSourceNode callback, changes heard on next step
- **RhythmGenerator protocol** -- pluggable per-track algorithms (manual, Euclidean, etc.)
- **Choke groups** -- open hihat choked by closed hihat
- **Pre-rendered sample cache** -- one-shot hits rendered via Python, played lock-free
- **Catppuccin Mocha theme** -- dark UI with per-track accent colors
- **Native SwiftUI** -- built for macOS 14+

---

## Getting Started (from scratch)

If you've never worked with Swift before, follow these steps.

### 1. Install Xcode

Download [Xcode](https://developer.apple.com/xcode/) from the Mac App Store (free).
It's a large download (~30 GB) -- grab a coffee.

After installing, open Xcode once and accept the license agreement.
Then open Terminal and verify the command line tools are available:

```bash
xcode-select --install   # installs CLI tools if not already present
swift --version           # should print Swift 6.x
```

### 2. Install Python 3.13

The synthesis engine currently runs in Python. Install Python 3.13 via
[Homebrew](https://brew.sh/) or from [python.org](https://www.python.org/downloads/):

```bash
# With Homebrew:
brew install python@3.13
```

### 3. Clone and set up the project

```bash
git clone https://codeberg.org/jongsma/groovy.swift.git
cd groovy.swift
```

### 4. Create a Python virtual environment

```bash
python3.13 -m venv venv
source venv/bin/activate
pip install numpy scipy soundfile
```

### 5. Build and run

```bash
swift build    # compiles the project (first build downloads dependencies)
swift run      # launches the app
```

A window should appear with the sequencer grid. Click steps to toggle
them on/off and press the play button to hear audio.

### 6. Run tests (optional)

```bash
swift test
```

### Troubleshooting

- **"No module named 'soundfile'"** -- make sure the venv is set up in the
  project root (step 4) and that Python 3.13 is installed.
- **Build errors about PythonKit** -- the first `swift build` downloads
  PythonKit automatically. Make sure you have an internet connection.
- **No audio** -- check that your system volume is up and that macOS hasn't
  blocked microphone/audio access for Terminal in System Settings > Privacy.

---

## Requirements (summary)

- macOS 14.0 or newer
- Xcode 16+ (for Swift 6 and the build toolchain)
- Python 3.13 with numpy, scipy, soundfile in a local venv

---

## Interface Overview

```
+-- Transport Bar -----------------------------------------------+
|  GROOVY BOX  [> PLAY] [RAND]  BPM ----  GROOVE v              |
+-- Sequencer Grid ----------------------------------------------+
|  KICK   # . . # . . # . . . # . . # . .                       |
|  SNARE  . . # . . . # . . . # . . . # .                       |
|  HIHAT  # # . # # # . # # # . # # # . #                       |
|  OPEN   . . . . # . . . . . . . # . . .                       |
|  CLAP   . . # . . . . . . . # . . . . .                       |
|  BASS   # . . # . . . # . . . . # . . .                       |
+-- Editor Panel ------------------------------------------------+
|  [SOUND] [PITCH] [MIXER] [REVERB] [DELAY]                      |
|  +-- Synth knobs / Track levels ----------------------------+  |
+----------------------------------------------------------------+
```

---

## Synthesis Engines

### Kick
Physical membrane waveguide + FM analog layer:
- Exponential pitch sweep -> Karplus-Strong membrane texture
- FM modulator (inharmonic ratio) adds analog warmth

### Snare
Coupled membrane oscillators + wire noise + FM/AM/RM:
- Two phase-coupled sine modes simulate top/bottom membrane
- Pink noise bandpass filter simulates snare wire

### HiHat / Open Hat
Inharmonic plate resonator + noise carrier:
- Bessel function zero-crossing ratios (circular plate modes)
- Choke group: closed hat instantly cuts open hat

### Clap
Multi-layer transient model:
- 3-8 micro-transient layers offset in time
- Simulates multiple hands and air pocket compression

### Bass
Adaptive Karplus-Strong string:
- KS waveguide for notes > 80 Hz, additive synthesis for sub-bass

---

## Architecture

### Sequencer Engine

The sequencer runs as an `AVAudioSourceNode` callback directly on the audio thread.
No buffering lag -- pattern changes take effect on the very next step.

```
UI (main thread)                Audio Thread (lock-free)
  │                                │
  │ writes to PendingPattern       │ reads ActivePattern
  │ sets needsSwap = true          │ swaps at step boundary
  │                                │ triggers pre-rendered samples
  │                                │ mixes voices, soft clips
  │                                │
  │ reads currentStep <────────────│ publishes step position
```

**Double-buffered pattern:** The UI writes to a pending copy. At each step boundary,
the audio thread swaps it in. No locks, no allocations on the audio thread.

**Pre-rendered samples:** One-shot hit audio per track is rendered via Python on a
background thread and cached. The audio callback just plays these back -- no Python
on the audio thread.

### RhythmGenerator Protocol

Each track can use a different rhythm algorithm. The protocol is simple:

```swift
protocol RhythmGenerator {
    var name: String { get }
    var stepCount: Int { get }
    func generate() -> [Bool]
}
```

Currently only manual mode is implemented. Planned algorithms include Euclidean
(Bjorklund), Aksak, Polyrhythm, Phase Shifting, and more -- see `RHYTHM_ALGORITHMS.md`.

---

## Project Structure

```
groovy.swift/
├── Package.swift                        # SPM manifest
├── Sources/GroovyBox/
│   ├── GroovyBoxApp.swift               # @main entry point
│   ├── ContentView.swift                # App shell, adaptive layout
│   ├── AudioBridge.swift                # PythonKit bridge (synth rendering only)
│   ├── Sequencer/
│   │   ├── SequencerEngine.swift        # Public API, owns AVAudioEngine
│   │   ├── SequencerCallback.swift      # Lock-free audio render callback
│   │   ├── SequencerPattern.swift       # TrackState, pattern, voice pool
│   │   ├── PatternView.swift            # @Observable UI projection
│   │   └── SampleCache.swift            # Pre-rendered hit management
│   ├── RhythmGenerators/
│   │   └── RhythmGenerator.swift        # Protocol + RhythmMode enum
│   ├── Models/
│   │   └── Constants.swift              # Tracks, steps, groove styles
│   ├── Views/
│   │   ├── TransportBar.swift           # Play/stop, BPM, groove
│   │   ├── SequencerGrid.swift          # 6-track step grid container
│   │   ├── TrackRow.swift               # Single track: 16 step cells
│   │   ├── EditorPanel.swift            # Slide-up tab editor
│   │   ├── KnobView.swift              # Rotary knob control
│   │   ├── SoundEditor.swift           # Synth parameter knobs per track
│   │   ├── MixerPanel.swift            # Track levels
│   │   └── BassPitchEditor.swift       # Vertical slider pitch editor
│   ├── Theme/
│   │   └── GroovyTheme.swift            # Catppuccin Mocha colors
│   └── Resources/python/               # Bundled Python synthesis modules
│       ├── sequencer.py
│       ├── synths.py
│       ├── fx.py
│       └── audio_engine.py
└── Tests/GroovyBoxTests/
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
| BPM display | Shows current tempo |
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
