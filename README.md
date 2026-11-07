# Polytope - Drum Machine & Synthesizer

**Polytope** is a native macOS drum machine and synthesizer built with SwiftUI and a C++20 real-time audio core.
Every sound is synthesized from scratch -- no samples, no loops, no external dependencies.

Internally the project is still called **GroovyBox**; on the Apple side (App
Store, TestFlight, the app you launch) it is **Polytope**. See
[Naming](#naming) below.

A Swift and C++ fork of [Groovy Box](https://codeberg.org/tonefreak/groovy-box) by ToneFreak Digital.

---

## Features

- **8 rhythm algorithms** -- Euclidean, Aksak, Polyrhythm, Phase, Golomb, Drunk Drummer, Fibonacci, Cellular Automaton
- **Per-voice panning** -- multi-stem generators (Polyrhythm, Phase) pan stems left/right
- **14 synthesis engines** -- from analog kick to FM synthesis to Xenakis stochastic noise
- **SynthEngine protocol** -- pluggable engines per track, any engine on any lane
- **Live voices** -- a real-time C++ render core streams every synth engine, so LFOs can sweep their Sound knobs (Tune included) inside a hit. Every continuous Sound knob is an LFO target, except the few structural ones that set a hit's layout (the clap's `body_layers`, `body_spread` and `air_start`, Modal's `body_modes`, Scanned's `sc_masses`); menu params are held per hit
- **Trigger envelopes** -- 4 envelopes (ENV 1-4) in the LFO Routing window, each started by one track's hits (muted tracks too) or by hits picked on the grid (Selected hits), with ATTACK CURVE, ATTACK, DECAY, SUSTAIN, RELEASE and GATE (steps), scaled by velocity, and up to 4 bindings to the same targets as an LFO. Sound knobs and track filters follow each hit within 32 samples; the other FX and the mixer once per block. A small tag on the trigger track's name lists the envelopes it drives
- **LFO modulation** -- 4 LFOs, each with up to 4 bindings to any track FX knob, track level, pan or pan spread, or a Sound (synth) knob of a live engine. Each binding has a signed amount set by dragging on the knob in assign mode, can be switched off in the LFO window without losing its target and amount, and each LFO has a bipolar / unipolar switch. The LFO window picks the shape with icon buttons, sets the rate on a knob (free Hz, or note values with SYNC) and the start phase on a second knob, and shows a live one-bar display of the LFO output with a playhead
- **Zero-lag sequencer** -- AVAudioSourceNode callback, changes heard on next step
- **Pattern rotation** -- shift any generated pattern to start on the offbeat
- **Preset save/load** -- full session export/import as `.groovy` JSON files
- **Sound presets** -- save a track's engine, parameters and FX chain to a built-in library and load it onto any track from the SOUND menu. Pattern presets now also keep every track's FX and the whole master bus (filter / crush / stutter, compressor, limiter, tape, transformer, valve, console bus).
- **Mutate, randomise, back** -- per track, nudge or re-roll the sound (synth parameters) or the pattern (the rhythm generator's settings) from buttons next to ENGINE and RHYTHM; Back steps through the last 16 rolls.
- **Synth engine selector** -- switch any engine to any track, knobs update dynamically
- **Polytope Manual (beta)** -- a searchable in-app manual; Help > Polytope Manual (Option-Cmd-?) opens it, and the ? buttons in the editor, Mixer, LFO Routing, Export and Preferences open it at their chapter. Part 1 (Using Polytope) covers every control; Part 2 (In depth) explains how each engine, rhythm algorithm, filter, delay, reverb and master-bus stage works
- **What's New** -- a window shown once per new build with what changed since the build you last opened and the current known issues; Help > What's New in Polytope reopens it
- **Track rename** -- editable display names per lane
- **Editor panel** -- algorithm picker, per-algorithm controls, step row sub-tracks, sound knobs
- **Per-track length and pages** -- every track has its own length from 1 to 64 steps (TRACK tab). It either keeps running on its own cycle (KEEP RUNNING) or restarts when the longest track wraps (RESET AT MASTER), so a 7-step hi-hat can drift against a 16-step kick. Past 16 steps the grid shows 16 at a time: page buttons (1-16, 17-32, ...) pick the page, and FOLLOW (on by default for each session) turns the page with the playhead. FOLLOW flips only when the playhead crosses into a page, so a page you pick by hand stays until the next crossing, and the page is held while you drag a brush stroke. Cells past a track's end show stripes and cannot be edited.
- **Choke groups** -- put any track in choke group 1, 2 or 3 (CHOKE pulldown on the TRACK tab, chip in the grid) and the sounds in a group cut each other off; HIHAT and OPEN start in group 1
- **Live recording** -- Record (Cmd+R) streams the master output, exactly as heard, to a 24-bit 44.1 kHz WAV or AIFF take in Music > Polytope > Recordings while you play: knob moves, mutes, preset changes and New Pattern all land in one take. Takes save automatically with a "Saved" notice and Show in Finder; Settings > Recording sets the folder, the name prefix, the date format, the preset name and the format. A writer that falls behind or a full disk stops the take cleanly and keeps what was written
- **Lock-free audio thread** -- double-buffered pattern state, no allocations
- **Block-based audio pipeline** -- 4-pass architecture with vDSP/Accelerate throughout
- **Master bus dynamics** -- SSL-style compressor with parallel compression (NY mix) and brickwall limiter
- **5 delay effects** -- Euclidean multi-tap, BBD/PT2399, Per-Band dispersive, Pitch-Shift shimmer, Waveguide resonator
- **6 reverb effects** -- FDN hall, Spring, Schroeder Diffusion, Granular cloud, Dattorro Plate, Modal resonator
- **Analog emulation on master bus** -- Tape Machine (hysteresis + wow/flutter), Transformer Saturation (flux model), Valve Amplifier (triode + plate sag), Console Bus (slew + density + air)
- **Filter** -- a nonlinear state-variable filter, a Moog-style transistor ladder (warm asymmetric stages, a resonance that breathes with the beat above RES 15 and sags in pitch as it rings), or the rough, clipping SCREAM (MODEL; SCREAM has a CLIP Sallen-Key and a DIODE ladder voicing, VOICE), 12 / 24 dB (SLOPE), LP / HP / BP / NOTCH, with DRIVE, a BASS control on the ladder and SCREAM that keeps the low end under resonance, and self-oscillation at the top of RES, on every track and the master
- **Filter bank in C++** -- the track and master filter run in the GroovyDSP filter bank (`FilterBank`), with per-sample coefficient ramps for crackle-free sweeps
- **Native DSP** -- biquad filters, Karplus-Strong, pink noise, saturation, wave-folding
- **Accessibility** -- VoiceOver labels, adjustable actions, Reduce Motion support
- **Catppuccin Mocha theme** -- dark UI with per-track accent colors
- **No external dependencies** -- Swift for the app, C++20 for the real-time render core (GroovyDSP), no Python, no PythonKit

---

## Naming

**Polytope is the product. GroovyBox is the codebase.** "GroovyBox" was taken
on the App Store, so the shipped app was renamed; *Polytope* -- Xenakis's term
for "many places" -- suits a machine holding 14 synthesis engines and 8 rhythm
generators better anyway. The code was deliberately not renamed. See
`docs/TESTFLIGHT.md` for the naming rationale.

| Where | Name |
|---|---|
| App name users see -- menu bar, Dock, Finder, window title | **Polytope** (`PRODUCT_NAME` in `project.yml`) |
| App Store / TestFlight listing | **Polytope: Drum Machine** |
| App bundle on disk | `Polytope.app` |
| SwiftPM executable (`swift run`) | `Polytope` (product in `Package.swift`) |
| Bundle identifier | `com.tonefreak.groovybox` -- **never change it**: a new id means a new App Store record and loses the TestFlight history |
| Repository | `groovy.swift` |
| Swift module, SwiftPM target, source folder | `GroovyBox` (`Sources/GroovyBox`, `@testable import GroovyBox`) |
| Test target | `GroovyBoxTests` |
| Xcode project and target | `GroovyBox.xcodeproj`, target `GroovyBox` (from `project.yml`) |
| Session folder | `~/Library/Application Support/GroovyBox/` (inside the sandbox container for the Xcode build) |
| Preset file extension | `.groovy` |

Rule of thumb: anything a user reads says **Polytope**; anything in code,
build config, or on-disk storage says **GroovyBox**. Do not rename the
session folder or the `.groovy` extension -- existing users' sessions and
presets would stop loading.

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
- Xcode 16+ (for Swift 6 and its C++20 compiler; nothing else to install)

That's it. No Python, no venv, no pip install. Don't Panic.

---

## Architecture

### Sequencer Engine

The sequencer runs as an `AVAudioSourceNode` callback directly on the audio thread.
No buffering lag -- an edit is adopted at the next step boundary, or after one 30 Hz poll plus one step if the previous publish has not been taken yet.

```
UI (main thread)                Audio Thread (lock-free)
  |                                |
  | edits pending pattern          | renders its current slot
  | publish() into a free slot     | adopts a new slot at a step boundary
  |                                | triggers streamed C++ voices
  |                                | mixes voices with per-voice pan
  |                                | soft clips output
  |                                |
  | reads currentStep <------------| publishes step position
```

**Two-slot pattern hand-off:** After every edit the UI calls `publish()`, which copies the pattern into the free one of two pre-allocated slots and publishes its index with a C atomic. The audio thread switches to the new slot at a step boundary and acknowledges it at the end of the callback. If the previous publish is not yet acknowledged, the edit is marked dirty and the 30 Hz poll publishes it later. No locks, no allocations on the audio thread.

**Streamed voices:** Every engine is rendered live by the C++ core (GroovyDSP).
`StreamedSetupPublisher` calibrates and publishes each track's setup off-thread.

### Block-Based Audio Pipeline

The audio callback uses a 4-pass architecture with pre-allocated scratch buffers:

1. **Step scan** -- advance position, detect step boundaries, trigger voices
2. **Voice render** -- streamed voice render (`gdsp_render`) into per-track stereo accumulators
3. **Per-track FX** -- apply filter, bit crusher, stutter per track (the master has its own filter, crusher and stutter)
4. **Master bus** -- sum tracks, apply master FX, soft clip output

The Swift DSP uses `vDSP`/Accelerate, and the C++ core is allocation-free on the audio thread.
The track and master filter run in the C++ filter bank (`FilterBank`), which ramps its coefficients for crackle-free sweeps during live knob changes.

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

Available algorithms:

| Algorithm | Display Name | Parameters |
|-----------|-------------|------------|
| EuclideanGenerator | Euclidean (Bjorklund) | k (beats), n (steps) + presets |
| AksakGenerator | Aksak | groups of 2s and 3s + presets |
| PolyrhythmGenerator | Polyrhythm | dual k/n euclidean overlay |
| PhaseGenerator | Phase (Reich) | source pattern + offset |
| GolombGenerator | Golomb | order 4-8 |
| DrunkGenerator | Drunk Drummer | density 0-1 (stochastic) |
| FibonacciGenerator | Fibonacci | begin, end (Fibonacci values, wrapped mod step count) |
| CellularGenerator | Cellular Automaton | Wolfram rule 0-255 + presets |

All algorithms support a rotation offset to shift the generated pattern to start
on the offbeat. Multi-stem generators (Polyrhythm, Phase) produce two sub-track
patterns with per-voice panning. The combined OR of both stems drives the main
step grid.

---

## Synthesis Engines

### Percussion Engines

These engines produce unpitched sounds. They can be assigned to any track.

| Engine | Subtitle | Technique |
|--------|----------|-----------|
| PitchSweepDrum | Analog kick | Pitch-dropping sine + KS membrane + click + sub. Drive goes to 11. |
| DualOscNoise | Snare wire | Coupled sine modes + bandpass pink noise |
| MetallicPartials | Cymbal | Inharmonic partials at Bessel ratios + noise |
| LayeredTransient | Hand clap | Four-stage: smack + body layers + tone + air tail |
| Stochastic | Xenakis probability | 4 distributions, 6 interpolation modes, bit crush, wave fold |

### Tonal Engines

These engines respond to per-step pitch (`note_hz`). On the bass track, each step can have a different note via the pitch editor.

| Engine | Subtitle | Technique |
|--------|----------|-----------|
| KarplusStrong | Plucked string | KS delay line + sub osc + pitch bend |
| Modal | Struck resonance | Tunable sinusoidal modes with inharmonicity + strike noise |
| FM2Op | 2-op FM synth | 4 algorithms, TX81Z waveforms, serial/parallel routing |
| FM4Op | 4-op FM synth | 8 routing algorithms, 8 sine-derived waveforms, per-op self-feedback |
| Waveguide | Bidirectional delay | Coupled delay lines, scattering junctions, tape degradation |
| VOSIM | Vocal formant | Squared-sine pulse trains, dual formants, vowel synthesis |
| Pulsar | Periodic burst | Windowed pulsarets, duty cycle, formant mix, masking LFO |
| PhaseDist | CZ-style phase dist | 10 distortion waveforms, dual lines, ring modulation |
| Scanned | Mass-spring network | Physics-simulated wavetable, 8 initial shapes, nonlinear springs |

See `docs/engines/SYNTH_ENGINES.md` for full signal chains and parameter tables.

### About the Quindar Tone

During the Apollo program, NASA used two short tones to mark the beginning and
end of ground-to-capsule transmissions. The 2525 Hz "intro" tone signaled the
start, and the 2475 Hz "outro" tone signaled the end. Named after the Quindar
company that built the equipment, these tones became one of the most
recognizable sounds of the space age. They continued into the early Space
Shuttle missions before being phased out, then made a comeback when SpaceX
re-introduced them for Dragon Crew Capsule communications and NASA adopted
them again for the Orion capsule on Artemis missions. Our QuindarTone engine
recreates them -- not because a drum machine needs comm tones, but because
some sounds are too iconic not to synthesize. If you know who to call, you might find it.

---

## Project Structure

```
groovy.swift/
├── Package.swift
├── Sources/GroovyDSP/            C++20 real-time render core (C API in include/GroovyDSP.h)
├── Sources/GroovyBox/
│   ├── GroovyBoxApp.swift
│   ├── ContentView.swift
│   ├── DSP/                             # Shared DSP primitives
│   │   ├── DSPFilters.swift             # BiquadFilter (+ highpassDouble)
│   │   ├── DSPEnvelope.swift            # Exponential decay (+ inout variant)
│   │   ├── DSPNoise.swift               # White + pink noise (+ inout variants)
│   │   ├── DSPSaturation.swift          # Asymmetric sat, wave-fold (vDSP)
│   │   ├── DSPKarplus.swift             # Karplus-Strong synthesis
│   │   └── DSPUtils.swift               # Normalize
│   ├── SynthEngines/                    # Pluggable synth engines
│   │   ├── SynthEngine.swift            # Protocol + registry
│   │   ├── PitchSweepDrum.swift
│   │   ├── DualOscNoise.swift
│   │   ├── MetallicPartials.swift
│   │   ├── LayeredTransient.swift
│   │   ├── KarplusStrongEngine.swift
│   │   ├── ModalEngine.swift
│   │   ├── FM2OpEngine.swift
│   │   ├── FM4OpEngine.swift
│   │   ├── WaveguideEngine.swift
│   │   ├── VosimEngine.swift
│   │   ├── PulsarEngine.swift
│   │   ├── StochasticEngine.swift
│   │   ├── PhaseDistEngine.swift
│   │   ├── ScannedEngine.swift
│   │   └── QuindarTone.swift            # Easter egg (CAPCOM)
│   ├── Sequencer/                       # Audio-thread sequencer
│   │   ├── SequencerEngine.swift        # Public API, AVAudioEngine
│   │   ├── SequencerCallback.swift      # Block-based render callback (4-pass pipeline)
│   │   ├── SequencerPattern.swift       # TrackState, pattern, voices
│   │   ├── FXState.swift                # Per-track + master FX state
│   │   ├── PatternView.swift            # @Observable UI projection
│   │   └── StreamedSetupPublisher.swift  # Off-thread setup calibration
│   ├── RhythmGenerators/                # Pluggable rhythm algorithms
│   │   ├── RhythmGenerator.swift        # Protocol + RhythmMode enum
│   │   ├── EuclideanGenerator.swift
│   │   ├── AksakGenerator.swift
│   │   ├── PolyrhythmGenerator.swift
│   │   ├── PhaseGenerator.swift
│   │   ├── GolombGenerator.swift
│   │   ├── DrunkGenerator.swift
│   │   ├── FibonacciGenerator.swift
│   │   └── CellularGenerator.swift
│   ├── Models/
│   │   ├── Constants.swift
│   │   └── GroovyPreset.swift          # Codable preset format
│   ├── Views/
│   │   ├── TransportBar.swift
│   │   ├── BPMControl.swift
│   │   ├── ExportStatusItem.swift       # Toolbar export progress, Cancel, Reveal in Finder
│   │   ├── RecordButton.swift           # Toolbar Record button, elapsed time, saved-take notice
│   │   ├── SequencerGrid.swift
│   │   ├── TrackRow.swift
│   │   ├── EditorPanel.swift
│   │   ├── AlgorithmPicker.swift
│   │   ├── AlgorithmControls/
│   │   │   ├── EuclideanControls.swift
│   │   │   ├── AksakControls.swift
│   │   │   ├── PolyrhythmControls.swift
│   │   │   ├── PhaseControls.swift
│   │   │   ├── GolombControls.swift
│   │   │   ├── DrunkControls.swift
│   │   │   ├── FibonacciControls.swift
│   │   │   ├── CellularControls.swift
│   │   │   └── ManualControls.swift
│   │   ├── KnobView.swift
│   │   ├── SoundEditor.swift
│   │   ├── FX/                          # FX panel shell + sections
│   │   │   ├── FXPanel.swift            # Shell: layout + engine pushes
│   │   │   ├── FXControls.swift         # FXPillButton, LabeledMenu
│   │   │   ├── TrackFXSections.swift    # Filter / Crush / Stutter
│   │   │   ├── DelaySection.swift
│   │   │   ├── ReverbSection.swift
│   │   │   ├── AnalogSections.swift     # Tape / Xform / Valve / Bus
│   │   │   └── MasterAnalogUIState.swift
│   │   ├── BassPitchEditor.swift
│   │   └── Mixer/                       # Standalone Mixer window (Cmd+Shift+M)
│   │       ├── MixerWindow.swift
│   │       ├── ChannelStrip.swift
│   │       ├── MasterStrip.swift
│   │       ├── VerticalFader.swift
│   │       ├── MeterView.swift
│   │       └── PanSpreadIndicator.swift
│   ├── Manual/                          # In-app manual: pages, search, navigator
│   ├── Presets/                         # Preset browser, library, factory starters
│   ├── Recording/
│   │   ├── RecordingTap.swift           # Swift wrapper of the C++ recording ring (master-output tap)
│   │   ├── TakeFileWriter.swift         # Streaming 24-bit WAV / AIFF writer, crash-safe header patches
│   │   ├── TakeNaming.swift             # Take names, date formats, " 2" on a clash
│   │   ├── LiveRecorder.swift           # Record / Stop, the writer queue, notices
│   │   └── RecordingFolder.swift        # Recordings folder, bookmark, fallback
│   ├── Export/
│   │   ├── OfflineRender.swift          # Export render through the live pipeline (LOOP / RING OUT)
│   │   ├── ExportSnapshot.swift         # Private DSP state for one export; TAIL choice
│   │   ├── ExportLFOFit.swift           # LFO fit note for looping exports
│   │   ├── AudioExporter.swift          # WAV/AIFF writing, mix and stems
│   │   ├── ExportProgress.swift         # Render progress and cancel, shared with the render
│   │   ├── BackgroundExport.swift       # Render and write an export off the main thread
│   │   ├── ExportController.swift       # App-level export state: phase, progress, quit guard
│   │   ├── ExportView.swift             # Export UI
│   │   └── MIDIExporter.swift           # MIDI file export
│   └── Theme/
│       └── GroovyTheme.swift
└── Tests/GroovyBoxTests/
    ├── DSPTests.swift
    ├── SynthEngineTests.swift
    ├── SequencerPatternTests.swift
    ├── SequencerEngineTests.swift
    ├── RhythmGeneratorTests.swift
    ├── RotationTests.swift
    ├── PresetTests.swift
    ├── EngineSelectorTests.swift
    ├── ClapEngineTests.swift
    ├── FM2OpTests.swift
    ├── FM4OpTests.swift
    ├── WaveguideTests.swift
    ├── VosimTests.swift
    ├── PulsarTests.swift
    ├── StochasticTests.swift
    ├── PhaseDistTests.swift
    ├── ScannedTests.swift
    ├── FXTests.swift
    ├── PipelineTests.swift
    ├── AudioExporterTests.swift
    └── MIDIExporterTests.swift
```

---

## Controls

| Action | Result |
|--------|--------|
| Click step | Toggle the step. On a generated track (not Phase) this switches it to Manual, keeping its pattern; on Phase it edits the source pattern |
| Drag across steps | Paint (start on an empty step) or erase (start on an active step); works across tracks |
| FILL buttons (Manual panel) | Replace the row with 4/4, 8ths, 16ths, Offbeat, Backbeat, or Clear |
| Undo / Redo (Cmd+Z / Cmd+Shift+Z) | Step back or forward through pattern edits (clicks, strokes, fills, shift, rhythm changes, Mutate, Randomise, Back, note edits, paste, clear); up to 64 steps, cleared when a preset opens or on New Pattern |
| Copy / Paste Track (Cmd+C / Cmd+V) | Copy the selected track's pattern, generator settings and sound (engine and params), and paste them onto another track; FX, mix, name and colour stay |
| New Pattern (Cmd+N) | File menu. Stops playback and resets the session to a blank pattern (the preference defaults: steps, rhythm modes, engines, track FX, LFOs and bindings, mixer, master bus, BPM, names, colours); preferences, master volume and the track clipboard stay. Asks first, and the answer defaults to Cancel; save first if you want the old pattern |
| Help > Polytope Manual (Option-Cmd-?) | Open the searchable manual |
| Help > What's New in Polytope | Show the current build's release notes |
| Clear Pattern (Cmd+Delete) | Empty the selected track's steps and put it in Manual mode; the sound and FX stay |
| SHIFT `<` `>` (Manual panel) | Move the row one step earlier / later; velocities and notes move with their hits |
| INVERT / REVERSE / INVERT TO (Manual panel) | Flip every step, play the row backwards, or write this row's inverse onto another track (which becomes Manual and keeps its length) |
| Page buttons / FOLLOW | Appear when a track is longer than 16 steps. A page button shows steps 17-32 and so on; FOLLOW turns the page when the playhead crosses into one. Picking a page by hand holds until the next crossing |
| TRACK tab (editor) | LENGTH (1-64), KEEP RUNNING / RESET AT MASTER, and CHOKE for the selected track. Length and reset are saved with the pattern |
| Export (Cmd+E) | Audio exports render and write in the background: the toolbar shows a progress bar and Cancel, then "Exported to <folder>" with Reveal in Finder. One export at a time; quitting during an export asks first |
| Export LENGTH | Longest track (the master length) or Full cycle (until every track lines up again; ignores empty, muted and solo-hidden tracks and is capped at 10 minutes, REPEAT included) |
| Click track name | Select for editing, opens editor panel |
| Algorithm picker | Switch rhythm algorithm for selected track |
| PLAY/STOP | Toggle playback |
| Drag BPM number | Change tempo up/down |
| Click BPM number | Type a specific tempo |
| Volume slider | Master output volume |
| GROOVE picker | Select swing/shuffle style |
| Drag knob | Adjust synth or algorithm parameter |
| Double-click knob | Reset to midpoint |
| SAVE | Save current session as .groovy preset file |
| OPEN | Load a .groovy preset file |

---

## License

MIT License -- see [LICENSE](LICENSE) for details.

---

## Credits

Built by **Klaas-Jan Jongsma**
Forked from [Groovy Box](https://codeberg.org/tonefreak/groovy-box) by ToneFreak Digital
