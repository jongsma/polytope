# Groovy Box -- Random Drum Machine

**Groovy Box** is a generative drum machine and synthesizer built entirely in Python.  
Every sound is synthesized from scratch using **physical modelling** -- no samples, no loops.

![Groovy Box Screenshot](images/brand_logo.png)

---

## Features

- **6 synthesis engines** -- Kick, Snare, HiHat, Open Hat, Clap, Bass
- **Physical modelling** -- membrane waveguides, plate resonators, Karplus-Strong strings
- **FM + Analog layers** -- FM synthesis with AM/RM cross-modulation on kick and snare
- **F-MTX** -- per-step gate, velocity, reverb send, delay send
- **S-MTX** -- per-step synth parameter morphing (up to 8 parameters per track)
- **Intelligent randomization** -- musically constrained random generation
- **Choke groups** -- open hihat choked by closed hihat (toggleable)
- **Per-track reverb** -- different room character per instrument
- **Gapless playback** -- continuous audio stream via sounddevice
- **Piano keyboard** -- bass note editing with scale fill
- **Multi-format export** -- Mix WAV, Stem WAVs, Kit samples, Mix MIDI, Stem MIDIs

---

## Requirements

- Python 3.10 or newer
- [sounddevice](https://python-sounddevice.readthedocs.io/) (strongly recommended for gapless playback)

Install all dependencies:

```bash
pip install customtkinter numpy scipy sounddevice soundfile Pillow
```

| Package | Version | Notes |
|---------|---------|-------|
| customtkinter | >= 5.2.0 | Dark-themed GUI |
| numpy | >= 1.24.0 | Audio processing |
| scipy | >= 1.10.0 | Filters, convolution |
| sounddevice | >= 0.4.6 | Gapless audio (recommended) |
| soundfile | >= 0.12.1 | 24-bit WAV export (optional) |
| Pillow | >= 9.0.0 | Logo display (optional) |

---

## Quick Start

```bash
git clone https://codeberg.org/YOUR_USERNAME/groovy-box.git
cd groovy-box
pip install -r requirements.txt
python main.py
```

---

## Interface Overview

```
+-- Title Bar ---------------------------------------------------+
|  GROOVY BOX  [> PLAY] [RAND]  BPM ---- GROOVE v  PAT Rnd/Euc  |
+-- Sequencer ---------------------------------------------------+
|  KICK   [M][S]  # . . # . . # . . . # . . # . .               |
|  SNARE  [M][S]  . . # . . . # . . . # . . . # .               |
|  HIHAT  [M][S]  # # . # # # . # # # . # # # . #               |
|  OPEN   [M][S]  . . . . # . . . . . . . # . . .               |
|  CLAP   [M][S]  . . # . . . . . . . # . . . . .               |
|  BASS   [M][S]  # . . # . . . # . . . . # . . .               |
+-- Matrix (F-MTX / S-MTX) -------------------------------------+
|  GATE # . . # . . # . . . # . . # . .    [F-MTX] [S-MTX]      |
|  VEL  | . . | . . | . . . | . . | . .                         |
|  REV  . . . | . . . . . . | . . . . .                         |
|  DLY  . | . . . | . . | . . . . . | .                         |
+-- Editor Tabs -------------------------------------------------+
|  [SOUND] [PITCH] [MIXER] [REVERB] [DELAY]                      |
|  +-- Synth knobs -------------------------------------------+  |
|  |  PITCH: Body Freq  Pitch Drop  Pitch Time  ...           |  |
|  |  FM/ANA: FM Ratio  FM Depth  FM Decay  Analog Mix  ...   |  |
|  +----------------------------------------------------------+  |
+-- Sidebar --+
|  Mix WAV    |
|  Stems      |
|  Kit WAV    |
|  Mix MIDI   |
|  Stems MIDI |
+-------------+
```

---

## Synthesis Engines

### Kick
Physical membrane waveguide + FM analog layer:
- Exponential pitch sweep -> Karplus-Strong membrane texture
- FM modulator (inharmonic ratio) adds analog warmth
- AM/RM cross-modulation available in S-MTX

### Snare
Coupled membrane oscillators + wire noise + FM/AM/RM:
- Two phase-coupled sine modes simulate top/bottom membrane
- Pink noise bandpass filter simulates snare wire
- FM layer adds vintage analog character
- AM depth = amplitude modulation between membranes
- RM depth = ring modulation (metallic/digital tones)

### HiHat / Open Hat
Inharmonic plate resonator + noise carrier:
- Bessel function zero-crossing ratios (circular plate modes)
- Noise-dominant design: high `inharmonicity` = less bell-like
- Choke group: closed hat instantly cuts open hat

### Clap
Multi-layer transient model:
- 3-8 micro-transient layers offset in time
- Simulates multiple hands and air pocket compression

### Bass
Adaptive Karplus-Strong string:
- KS waveguide for notes > 80 Hz
- Additive synthesis for sub-bass
- Sub oscillator, harmonic partials, lowpass filter

---

## Matrix Editor

### F-MTX (FX Matrix)
Per-step control over effects:
| Row | Parameter | Range |
|-----|-----------|-------|
| GATE | Step on/off | click to toggle |
| VEL | Velocity | 0-100% |
| REV | Reverb send | 0-50% |
| DLY | Delay send | 0-100% |

Drag cells up/down to adjust values. Lock button updates all steps at once.

### S-MTX (Synth Matrix)
Per-step synth parameter morphing -- up to 8 parameters per track:

| Track | Parameters |
|-------|------------|
| Kick | Analog Mix, FM Depth, FM Ratio, FM Decay, Drive, Body Decay, Sub Level, Asymmetry |
| Snare | Wire Mix, Analog Mix, FM Depth, AM Depth, RM Depth, Drive, Head Decay, Coupling |
| Bass | Pitch Bend, Harmonics, Drive, LP Cutoff, Sub Level, KS Feedback, KS Brightness, Asymmetry |

Drag any cell to morph that parameter on that step. Each hit can have a completely different timbre.

---

## Export

| Option | Format | Details |
|--------|--------|---------|
| Mix WAV | Stereo 24-bit | 4 bars, all FX included |
| Stems WAV | Stereo 24-bit x 6 | One file per track |
| Kit WAV | Stereo 24-bit | One-shot per drum sound + per note for bass |
| Mix MIDI | MIDI format 1 | GM drums ch10 + bass ch1 (patch 33) |
| Stems MIDI | MIDI format 1 x 6 | One file per track |

Kit export is S-MTX aware: if different steps have different synth parameters, each unique sound is exported as a separate sample (`kit_snare_s1.wav`, `kit_snare_s5.wav`, etc.)

---

## Controls

| Action | Result |
|--------|--------|
| Click step | Toggle gate |
| Click track name | Select for editing |
| Drag matrix cell | Adjust parameter value |
| Shift + drag | Fine control (10x slower) |
| Double-click knob | Reset to default |
| RAND | Full randomize (pattern + sounds) |
| M button | Mute track |
| S button | Solo track |
| F-MTX / S-MTX | Switch matrix mode |

---

## Project Structure

```
groovy-box/
├── main.py              # Entry point
├── sequencer.py         # Pattern data model, render pipeline, synth params
├── synths.py            # All synthesis engines (physical modelling)
├── fx.py                # Reverb IR generation and convolution
├── audio_engine.py      # Gapless playback via sounddevice
│
├── gui/                 # UI package (customtkinter)
│   ├── __init__.py      # Exports GroovyBoxApp
│   ├── app_shell.py     # Main app coordinator, playback, save/export
│   ├── theme.py         # Colors, fonts, UI constants
│   ├── transport_bar.py # Title bar, play/stop, BPM, groove selector
│   ├── seq_grid.py      # Sequencer grid with inline FX/velocity panels
│   ├── seq_canvas.py    # Single track row (16 step cells)
│   ├── editor_panel.py  # Tab bar + SOUND/PITCH/MIXER/REVERB/DELAY panels
│   ├── matrix_editor.py # F-MTX and S-MTX per-step editors
│   ├── knob_panel.py    # Rotary knob widgets + FX knob panel
│   ├── param_panel.py   # Parameter categories per track
│   ├── piano_grid.py    # Bass note piano keyboard
│   ├── sidebar.py       # Save and clear buttons
│   └── save_menu.py     # Export handlers (WAV, MIDI)
│
├── tests/               # Unit tests (pytest)
└── docs/                # Design specs and plans
```

---

## Platform Support

| Platform | Status | Notes |
|----------|--------|-------|
| macOS | Full support | sounddevice recommended, afplay fallback |
| Windows | Full support | sounddevice recommended, PowerShell fallback |
| Linux | Full support | sounddevice recommended, aplay fallback |

---

## License

MIT License -- see [LICENSE](LICENSE) for details.

---

## Credits

Built by **ToneFreak Digital**  
Physical modelling synthesis, no samples used.
