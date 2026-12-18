# Polytope - Drum Machine & Synthesizer

**Polytope** is a native macOS drum machine and synthesizer built with SwiftUI and a C++20 real-time audio core.
Every sound is synthesized from scratch -- no samples, no loops, no external dependencies.

Internally the project is still called **GroovyBox**; on the Apple side (App
Store, TestFlight, the app you launch) it is **Polytope**. See
[Naming](#naming) below.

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
- **16 patterns per session** -- each pattern holds the rhythm only (steps, velocities, notes, rhythm mode, length) and shares one kit (sounds, FX, mix, tempo, groove, LFOs, envelopes). An 8 x 2 block of 16 pads in the middle of the toolbar selects a pattern; while playing, a click queues it and it takes over on the first step after the playing pattern's last step, so patterns of different lengths switch cleanly. Whole-pattern copy, paste and clear, one undo history across patterns
- **Song mode** -- a tracker-style song list in a side panel: up to 128 rows, each a pattern (1-16), repeats (1-64) and per-track mutes, with start and end times and a total. The PATTERN / SONG switch in the toolbar's display (Cmd+Shift+K) picks what Play plays; rows change on the exact sample, Play starts from the selected row, LOOP repeats the song, and a song exports as one file (RING OUT, up to 30 minutes) or as MIDI. Saved with presets and the session, undoable
- **Control bar** -- the native toolbar in three zones: files on the left (with export progress and the recording notice), Record, Play, a two-row display (PATTERN / SONG, TAP, BPM, groove or song clock) and the 16 pattern pads in the middle, MOD, Mixer and volume on the right. Every control fits from the minimum window width; export and recording status show as a small icon after Export (a ring while exporting, a checkmark when done) whose click shows the message, Cancel or Reveal in Finder, and only a very wide window shows the full message in the bar
- **Pattern rotation** -- shift any generated pattern to start on the offbeat
- **Preset save/load** -- full session export/import as `.groovy` JSON files
- **Sound presets** -- save a track's engine, parameters and FX chain to a built-in library and load it onto any track from the SOUND menu. Pattern presets now also keep every track's FX and the whole master bus (filter / crush / stutter, compressor, limiter, tape, transformer, valve, console bus).
- **Mutate, randomise, back** -- per track, nudge or re-roll the sound (synth parameters) or the pattern (the rhythm generator's settings) from buttons next to ENGINE and RHYTHM; Back steps through the last 16 rolls.
- **Synth engine selector** -- switch any engine to any track, knobs update dynamically
- **Polytope Manual (beta)** -- a searchable in-app manual; Help > Polytope Manual (Option-Cmd-?) opens it, and the ? buttons in the editor, Mixer, LFO Routing, Export and Preferences open it at their chapter. Part 1 (Using Polytope) covers every control; Part 2 (In depth) explains how each engine, rhythm algorithm, filter, delay, reverb and master-bus stage works
- **What's New** -- a window shown once per new build with what changed since the build you last opened and the current known issues; Help > What's New in Polytope lists every build of the current version, and the launch window's Show all expands to the same
- **Track rename** -- editable display names per lane
- **Editor panel** -- algorithm picker, per-algorithm controls, step row sub-tracks, sound knobs
- **Per-track length and pages** -- every track has its own length from 1 to 64 steps (TRACK tab). It either keeps running on its own cycle (KEEP RUNNING) or restarts when the longest track wraps (RESET AT MASTER), so a 7-step hi-hat can drift against a 16-step kick. Past 16 steps the grid shows 16 at a time: page buttons (1-16, 17-32, ...) pick the page, and FOLLOW (on by default for each session) turns the page with the playhead. FOLLOW flips only when the playhead crosses into a page, so a page you pick by hand stays until the next crossing, and the page is held while you drag a brush stroke. Cells past a track's end show stripes and cannot be edited.
- **Choke groups** -- put any track in choke group 1, 2 or 3 (CHOKE pulldown on the TRACK tab, chip in the grid) and the sounds in a group cut each other off; HIHAT and OPEN start in group 1. MONO next to it makes a new hit cut off the track's own previous hit
- **Live recording** -- Record (Cmd+R) streams the master output, exactly as heard, to a 24-bit 44.1 kHz WAV or AIFF take in Music > Polytope > Recordings while you play: knob moves, mutes, preset changes and New Session all land in one take. Takes save automatically with a "Saved" notice and Show in Finder; Settings > Recording sets the folder, the name prefix, the date format, the preset name and the format. A writer that falls behind or a full disk stops the take cleanly and keeps what was written
- **Lock-free audio thread** -- triple-buffered pattern state (adopted at step boundaries), no allocations
- **Block-based audio pipeline** -- 4-pass architecture; voices, FX and master bus render in the C++ core (GroovyDSP)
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
| Repository | `polytope` ([github.com/jongsma/polytope](https://github.com/jongsma/polytope), mirrored at [codeberg.org/jongsma/polytope](https://codeberg.org/jongsma/polytope)) |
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
git clone https://github.com/jongsma/polytope.git
cd polytope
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
3. **Per-track FX** -- one C++ call (`gdsp_fx_process_tracks`): filter, bit crusher, stutter, the gated delay and reverb per track, the track peaks, then the sum into the master buffers
4. **Master bus** -- one C++ call (`gdsp_master_process`): the master filter, crusher and stutter, the master chain, soft clip, meters and the copy to the output

All live DSP runs in the allocation-free C++ core; the Swift DSP stays as the reference the tests compare against.
The track and master filter run in the C++ filter bank (`FilterBank`), which ramps its coefficients for crackle-free sweeps during live knob changes.

### SynthEngine Protocol

Each track holds a pluggable synth engine:

```swift
protocol SynthEngine: Sendable {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float]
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

A folder map; files come and go, folders rarely do. The code keeps the old name GroovyBox (see Naming).

```
polytope/
├── Package.swift               SwiftPM package: the dev, test and CI path (`swift build`, `swift test`)
├── project.yml                 xcodegen spec for the Xcode app target (TestFlight archives)
├── GroovyBox.xcodeproj/        generated from project.yml, committed
├── GroovyBox.entitlements      App Sandbox, user-selected files, Music folder
├── Assets.xcassets/            app icon
├── Sources/
│   ├── GroovyDSP/              C++20 real-time core, plain C API in include/GroovyDSP.h
│   │                           EngineTable (engines and slots), VoicePool / Voices (streaming
│   │                           voices), one <Engine>.cpp per engine, Filter / Ladder / Scream,
│   │                           PitchShift, Envelope, Recorder, shared DSPCore.h; track FX:
│   │                           TrackFX (the lanes and pass 3), SendGate, Delay* (Delay, DelayCore,
│   │                           BBD, Euclidean, PerBand, Waveguide), Reverb* (Reverb, Diffusion, FDN,
│   │                           Granular, Modal, Plate, Spring); master bus: Master (the bus and
│   │                           pass 4), MasterCompressor / Tape / Transformer / Valve / Console /
│   │                           Limiter, Oversampler; portable math: PortableTanh, PortableMath,
│   │                           PortableMathD (the double forms), SwiftBiquad
│   └── GroovyBox/              the Swift app
│       ├── GroovyBoxApp.swift, ContentView.swift, KeyboardNavigation.swift
│       ├── Sequencer/          the audio engine: SequencerEngine (AVAudioEngine), SequencerCallback
│       │                       (render callback), PatternView (UI projection), SequencerPattern,
│       │                       StreamingVoices / StreamedSetupPublisher, FilterBank, TripleBuffer,
│       │                       TrackFXChain (Swift owner of the C++ track FX) / TrackDelay /
│       │                       TrackReverb, TrackBuffers (the per-track lanes), FX and meter state,
│       │                       grid gestures (StepGesture, brush, paging)
│       ├── SynthEngines/       Swift reference engines (SynthEngine protocol, registry) and
│       │                       StreamedEngines (param mapping and calibration for the C++ core)
│       ├── RhythmGenerators/   Euclidean, Aksak, Polyrhythm, Phase, Golomb, Drunk, Fibonacci, Cellular
│       ├── DSP/                Swift DSP: primitives of the Swift reference engines, LFO, the FX
│       │                       params and master-stage descriptors (the FX themselves are C++)
│       ├── Models/             presets, sessions, preferences, modulation (LFO targets, envelopes,
│       │                       assign mode), undo history, release notes, parameter units
│       ├── Presets/            preset browser, user library, loader, Factory/ starter patterns
│       ├── Recording/          live recording: tap, crash-safe WAV / AIFF writer, take naming, folder
│       ├── Export/             offline render through the live pipeline, WAV / AIFF / MIDI, stems,
│       │                       background export
│       ├── Manual/             the in-app manual: book, Pages/, search, navigator, Markdown renderer
│       ├── Theme/              theme tokens, typography, palettes, materials, tooltips
│       └── Views/              SwiftUI: toolbar, grid, track rows, editor panel, sound and pitch editors
│           ├── AlgorithmControls/   one control view per rhythm generator, plus Manual
│           ├── FX/                  track and master FX panel sections
│           ├── Mixer/               standalone Mixer window (Cmd+Shift+M)
│           ├── Routing/             LFO Routing window: LFOs, envelopes, bindings (Cmd+Shift+L)
│           └── Manual/              manual window and the "?" help buttons
├── Tests/
│   ├── GroovyBoxTests/         the test suite (Swift Testing, ~220 files) and Fixtures/ (stored C++ FX
│   │                           renders); map in docs/testing.md
│   └── GroovyBoxBench/         release-only CPU benchmark (GROOVY_BENCH=1)
├── docs/
│   ├── engines/                as-built references: engines, rhythms, track FX, filters, delays,
│   │                           reverbs, master bus, modulation
│   ├── plans/                  dated design, plan and research documents
│   ├── testing.md, UI_GUIDELINES.md, TESTFLIGHT.md, loops.md
├── .github/workflows/          CI (ci.yml): build, tests, app build, project and emoji
│                               checks; weekly sanitizers (sanitizers.yml)
├── scripts/ci/                 the CI checks and the sanitizer run as scripts, runnable locally
├── .claude/                    the build loop: loop.md, skills/ (next-item, spec-item,
│                               groovy-verify, babysit, gotcha-sweep), state/ (batch report)
├── CLAUDE.md                   guidance for Claude Code: architecture, rules, gotchas
├── CONTRIBUTING.md, TODO.md, LICENSE, NOTICE
```

---

## Controls

| Action | Result |
|--------|--------|
| Click step | Toggle the step. On a generated track (not Phase) this switches it to Manual, keeping its pattern; on Phase it edits the source pattern |
| Drag across steps | Paint (start on an empty step) or erase (start on an active step); works across tracks |
| FILL buttons (Manual panel) | Replace the row with 4/4, 8ths, 16ths, Offbeat, Backbeat, or Clear |
| Undo / Redo (Cmd+Z / Cmd+Shift+Z) | Step back or forward through pattern edits (clicks, strokes, fills, shift, rhythm changes, Mutate, Randomise, Back, note edits, paste, clear); up to 64 steps, cleared when a preset opens or on New Session |
| Copy / Paste Track (Cmd+C / Cmd+V) | Copy the selected track's rhythm, generator settings and sound (engine and params), and paste them onto another track; FX, mix, name and colour stay |
| New Session (Cmd+N) | File menu. Stops playback and resets to a blank session (the preference defaults: steps, rhythm modes, engines, track FX, LFOs and bindings, mixer, master bus, BPM, names, colours); preferences, master volume and the track clipboard stay. Asks first, and the answer defaults to Cancel; save first if you want the old session |
| Help > Polytope Manual (Option-Cmd-?) | Open the searchable manual |
| Help > What's New in Polytope | Show the release notes of every build of the current version (all of 0.9) |
| Clear Track (Cmd+Delete) | Empty the selected track's steps and put it in Manual mode; the sound and FX stay |
| Song panel (SONG mode) | Up / Down select a row, Option+Up / Down move it, Left / Right pattern, - / = repeats, 1-6 row mutes, Return insert, D duplicate, Delete delete, L LOOP; Cmd+Shift+K switches PATTERN / SONG |
| Pattern pads (8 x 2 in the toolbar) | Click selects (and queues while playing; Option-click does the other, swappable in Preferences); Edit menu: Copy / Paste / Clear Pattern (Option-Cmd-C / V / Delete), Previous / Next Pattern (Cmd+[ / Cmd+]), Queue Selected Pattern (Cmd+Return) |
| SHIFT `<` `>` (Manual panel) | Move the row one step earlier / later; velocities and notes move with their hits |
| INVERT / REVERSE / INVERT TO (Manual panel) | Flip every step, play the row backwards, or write this row's inverse onto another track (which becomes Manual and keeps its length) |
| Page buttons / FOLLOW | Appear when a track is longer than 16 steps. A page button shows steps 17-32 and so on; FOLLOW turns the page when the playhead crosses into one. Picking a page by hand holds until the next crossing |
| TRACK tab (editor) | LENGTH (1-64), KEEP RUNNING / RESET AT MASTER, CHOKE and MONO for the selected track. Length, reset and MONO are saved with the pattern |
| Export (Cmd+E) | Audio exports render and write in the background: the toolbar shows a ring after Export, then a checkmark; click it for the progress and Cancel, or "Exported to <folder>" with Reveal in Finder (a very wide window shows them in the bar). One export at a time; quitting during an export asks first |
| Export LENGTH | Longest track (the master length) or Full cycle (until every track lines up again; ignores empty, muted and solo-hidden tracks and is capped at 10 minutes, REPEAT included) |
| Click track name | Select for editing, opens editor panel |
| Algorithm picker | Switch rhythm algorithm for selected track |
| PLAY/STOP | Toggle playback |
| Drag BPM number | Change tempo up/down |
| Click BPM number | Type a specific tempo (Return, Tab or click away sets it, Escape cancels) |
| Volume slider | Master output volume |
| GROOVE picker | Select swing/shuffle style |
| Drag knob | Adjust synth or algorithm parameter |
| Double-click knob | Reset to midpoint |
| SAVE | Save current session as .groovy preset file |
| OPEN | Load a .groovy preset file |

---

## License

GNU General Public License v3 -- see [LICENSE](LICENSE). Copyright (c) 2026 Klaas-Jan Jongsma and Tonie van der Loon. Third-party notices: [NOTICE](NOTICE).

---

## Credits

Made by **Klaas-Jan Jongsma** and **Tonie van der Loon**.

Started as a Swift port of [Groovy Box](https://codeberg.org/tonefreak/groovy-box) (ToneFreak Digital, MIT); since rewritten.
