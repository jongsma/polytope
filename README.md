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

## Requirements

- macOS 14.0 or newer
- Swift 6 / Xcode 16+
- Python 3.13 with numpy, scipy, soundfile installed in a local venv

### Python Setup

The synthesis engine runs in Python via PythonKit. Set up a venv in the project root:

```bash
python3.13 -m venv venv
source venv/bin/activate
pip install numpy scipy soundfile
```

---

## Quick Start

```bash
git clone https://codeberg.org/jongsma/groovy.swift.git
cd groovy.swift
swift run
```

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
