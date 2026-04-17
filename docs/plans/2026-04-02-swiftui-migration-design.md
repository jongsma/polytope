# SwiftUI Migration Design

**Date:** 2026-04-02
**Status:** Draft

## Overview

Migrate Groovy Box from customtkinter (Python) to a native SwiftUI application. The migration follows an incremental approach: split the Python GUI first, then build SwiftUI views using the split modules as a blueprint, bridging to the existing Python audio engine via PythonKit. Audio and DSP modules are ported to Swift in a later phase.

## Goals

- Native macOS app with SwiftUI
- Designed for universal deployment (macOS + iPad) from the start, but iPad won't ship until the audio engine is ported to Swift
- Clean, modern UI using SwiftUI's native design language — dark theme, retain track color identity
- Incremental migration — always have a working app
- Path toward Audio Unit plugin and iPad deployment in future phases

## Non-Goals (This Spec)

- Porting synths.py / fx.py / sequencer.py to Swift (future phase)
- Audio Unit plugin implementation (future phase)
- iPad App Store deployment (future phase)
- Figma/Paper.app design mockups (will iterate on designs during implementation)

## Branching Strategy

- **gui.py split:** directly on `main` (refactor, not a feature)
- **SwiftUI migration:** `feature/swiftui-migration` branch
- GitHub Flow naming: `feature/`, `bugfix/`, `hotfix/` prefixes

---

## Phase 1: Python GUI Split

Split `gui.py` (~1,800 lines) into focused modules. Each module maps 1:1 to a SwiftUI View.

### Component Map

| New Python Module | Responsibility | SwiftUI View |
|---|---|---|
| `app_shell.py` | Top-level layout, Pattern ownership, render thread, playback coordination | `ContentView` |
| `transport_bar.py` | Play/stop, BPM, groove selector, pattern style, randomize | `TransportBar` |
| `seq_grid.py` | 6-track sequencer grid container | `SequencerGrid` |
| `seq_canvas.py` | Single track row — 16 step cells, velocity bars, position indicator (exists) | `TrackRow` |
| `editor_panel.py` | Tab bar + container for SOUND/PITCH/MIXER/REVERB/DELAY tabs | `EditorPanel` |
| `matrix_editor.py` | F-MTX (gate/vel/rev/dly) + S-MTX (per-step synth params) (exists) | `MatrixEditor` |
| `knob_panel.py` | Rotary knobs for synth parameters per track (exists) | `KnobPanel` |
| `param_panel.py` | Vertical bar parameter editor (exists) | `ParamPanel` |
| `piano_grid.py` | Bass note keyboard, scale/octave selector (exists) | `PianoGrid` |
| `sidebar.py` | Track levels, reverb/delay globals | `Sidebar` |
| `save_menu.py` | Export menu — WAV/MIDI/stems (exists) | `ExportMenu` |

### Ownership Model

`app_shell.py` owns the `Pattern` and `GaplessPlayer` instances, passing references down to child modules. No more single god-class.

---

## Phase 2: SwiftUI Application Architecture

### Project Structure

```
GroovyBox/
├── GroovyBox.xcodeproj
├── GroovyBox/
│   ├── GroovyBoxApp.swift              # @main entry point
│   ├── ContentView.swift               # App shell, layout, owns state
│   │
│   ├── Models/
│   │   ├── Pattern.swift               # Pattern data model (@Observable)
│   │   └── AudioBridge.swift           # PythonKit bridge
│   │
│   ├── Views/
│   │   ├── TransportBar.swift
│   │   ├── SequencerGrid.swift
│   │   ├── TrackRow.swift
│   │   ├── EditorPanel.swift
│   │   ├── MatrixEditor.swift
│   │   ├── KnobPanel.swift
│   │   ├── ParamPanel.swift
│   │   ├── PianoGrid.swift
│   │   ├── Sidebar.swift
│   │   └── ExportMenu.swift
│   │
│   ├── Theme/
│   │   └── GroovyTheme.swift           # Colors, fonts, track colors
│   │
│   └── Resources/
│       └── python/                     # Bundled Python modules
│           ├── sequencer.py
│           ├── synths.py
│           ├── fx.py
│           └── audio_engine.py
│
├── GroovyBoxTests/
└── GroovyBoxUITests/
```

### State Management

- `Pattern` as an `@Observable` class mirroring the Python `Pattern` fields:
  - `steps: [String: [Bool]]` (track -> 16 bools)
  - `velocities: [String: [Double]]` (track -> 16 floats)
  - `params: [String: [String: Double]]` (track -> param -> value)
  - `reverb: [String: Double]`, `delay: [String: Double]`
  - `revSteps: [String: [Double]]`, `dlySteps: [String: [Double]]`
  - `bassNotes: [String]` (16 note names)
  - `gains: [String: Double]`
- `ContentView` owns the `Pattern` and `AudioBridge`
- Child views receive bindings via `@Bindable`

### Layout Strategy

- **macOS:** Horizontal layout — sequencer grid top, editor panel + sidebar bottom (similar to current)
- **iPad landscape:** Same horizontal layout
- **iPad portrait:** Adaptive — stacked or tabbed navigation
- Use SwiftUI geometry readers or `NavigationSplitView` for adaptive switching

### Design Language

- SwiftUI native components and patterns (materials, spacing, SF Symbols)
- **Catppuccin Mocha** color palette as the base theme — soft pastels on dark backgrounds, easy on the eyes
  - Base/surface/overlay backgrounds from Mocha (e.g. `#1e1e2e`, `#313244`, `#45475a`)
  - Text colors from Mocha (text `#cdd6f4`, subtext `#a6adc8`, overlay `#6c7086`)
  - Track colors mapped to Catppuccin accent palette:
    - Kick: Peach (`#fab387`)
    - Snare: Yellow (`#f9e2af`)
    - Hihat: Sky (`#89dceb`)
    - Openhat: Sapphire (`#74c7ec`)
    - Clap: Mauve (`#cba6f7`)
    - Bass: Green (`#a6e3a1`)
  - UI accents: Peach (primary actions), Red (`#f38ba8`) for destructive actions
- Let SwiftUI handle polish — no custom chrome where native components work
- Support Catppuccin Latte as a light mode option in the future

---

## Phase 3: PythonKit Bridge

### AudioBridge Responsibilities

`AudioBridge.swift` manages the Python runtime and exposes three operations:

1. **`renderPattern(pattern:bpm:gains:) -> [Float]`**
   - Serializes Swift `Pattern` to a Python dict
   - Calls `sequencer.render_pattern()` via PythonKit
   - Returns stereo audio buffer as `[Float]`

2. **`startPlayback()` / `stopPlayback()`**
   - Manages audio playback via `AVAudioEngine` (replaces Python `GaplessPlayer`)

3. **`exportWAV(pattern:path:)` / `exportMIDI(pattern:path:)`**
   - File export via Python `save_menu` functions

### Data Flow

```
Swift Pattern (@Observable)
    → AudioBridge serializes to Python dict
    → PythonKit calls sequencer.render_pattern()
    → Returns numpy array → copied to Swift [Float] buffer
    → AVAudioEngine plays the buffer
```

### Key Decision

`AVAudioEngine` replaces `sounddevice`/`GaplessPlayer` on the Swift side from day one. The Python `GaplessPlayer` is a thin wrapper — `AVAudioEngine` is the native equivalent and required for future AU plugin work.

---

## Phase 4: Migration Order

Build order prioritizes a playable app as early as possible.

### Step 1 — Skeleton + Audio
- Xcode project setup with PythonKit dependency
- `ContentView` with basic layout
- `Pattern.swift` model
- `AudioBridge` + `AVAudioEngine` playback
- **Goal:** app launches and plays a hardcoded pattern

### Step 2 — Core Interaction
- `TransportBar` (play/stop, BPM, randomize)
- `SequencerGrid` + `TrackRow` (toggle steps, visualize pattern)
- **Goal:** usable beat sequencer — toggle steps and hear results

### Step 3 — Sound Shaping
- `EditorPanel` with tab switching
- `KnobPanel` (synth parameters)
- `ParamPanel` (vertical bar alternative)
- `MatrixEditor` (per-step FX and synth morphing)
- **Goal:** full sound design capability

### Step 4 — Pitch + Mix
- `PianoGrid` (bass note selection)
- `Sidebar` (track levels, reverb/delay globals)
- **Goal:** complete mixing and pitch control

### Step 5 — Export + Polish
- `ExportMenu` (WAV/MIDI/stems export)
- `GroovyTheme` refinement
- iPad layout adaptation and testing
- **Goal:** feature parity with Python app

---

## Future Phases (Out of Scope)

These are documented for context but are not part of this spec:

1. **Swift Audio Port** — port synths.py, fx.py, sequencer.py to Swift using Accelerate framework and AVAudioEngine
2. **Remove PythonKit** — once all audio is native Swift, drop the Python dependency
3. **Audio Unit Plugin** — expose Groovy Box as an AU instrument plugin
4. **iPad Deployment** — App Store release once audio runs natively

---

## Risks and Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| PythonKit latency too high for real-time | Audio glitches | Pre-render bars (same pattern as current `_bg_render`), not sample-by-sample |
| PythonKit bundling complexity | Hard to distribute | Document Python runtime bundling; accept dev-only for now |
| SwiftUI Canvas performance for TrackRow/MatrixEditor | Laggy UI on complex patterns | Profile early; fall back to `CALayer` if needed |
| numpy/scipy not available on iOS | Blocks iPad | Expected — iPad deployment is gated on Swift audio port |

## Dependencies

- **Swift/Xcode:** Xcode 16+, Swift 6, macOS 15+ deployment target
- **PythonKit:** SPM package for Python interop
- **AVAudioEngine:** Apple framework, ships with macOS/iOS
- **Python runtime:** Bundled with app for development; system Python acceptable during dev
- **Existing Python modules:** synths.py, fx.py, sequencer.py, audio_engine.py (read-only during this phase)