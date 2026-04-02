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
- **Intelligent randomization** -- musically constrained random generation
- **Choke groups** -- open hihat choked by closed hihat
- **Per-track reverb** -- different room character per instrument
- **Gapless playback** -- continuous audio via AVAudioEngine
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

## Project Structure

```
groovy.swift/
├── Package.swift                    # SPM manifest
├── Sources/GroovyBox/
│   ├── GroovyBoxApp.swift           # @main entry point
│   ├── ContentView.swift            # App shell, adaptive layout
│   ├── AudioBridge.swift            # PythonKit bridge to sequencer
│   ├── AudioEngine.swift            # Playback state, pattern manipulation
│   ├── AudioPlayer.swift            # AVAudioEngine gapless playback
│   ├── Models/
│   │   ├── Pattern.swift            # @Observable pattern data model
│   │   └── Constants.swift          # Tracks, steps, groove styles
│   ├── Views/
│   │   ├── TransportBar.swift       # Play/stop, BPM, groove, randomize
│   │   ├── SequencerGrid.swift      # 6-track step grid container
│   │   ├── TrackRow.swift           # Single track: 16 step cells
│   │   ├── EditorPanel.swift        # Tab bar + editor content
│   │   ├── KnobView.swift          # Rotary knob control
│   │   ├── SoundEditor.swift       # Synth parameter knobs per track
│   │   └── MixerPanel.swift        # Track levels
│   ├── Theme/
│   │   └── GroovyTheme.swift        # Catppuccin Mocha colors
│   └── Resources/python/            # Bundled Python synthesis modules
│       ├── sequencer.py
│       ├── synths.py
│       ├── fx.py
│       └── audio_engine.py
└── Tests/GroovyBoxTests/
    ├── PatternTests.swift
    └── AudioEngineTests.swift
```

---

## Controls

| Action | Result |
|--------|--------|
| Click step | Toggle gate |
| Click track name | Select for editing |
| PLAY/STOP | Toggle playback |
| RAND | Randomize pattern + sounds |
| BPM slider | Adjust tempo (60-200) |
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
