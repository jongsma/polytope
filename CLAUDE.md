# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**Naming: the shipped app is Polytope, the codebase is GroovyBox.** Users see "Polytope" (App Store listing "Polytope: Drum Machine", menu bar, `Polytope.app`, the SwiftPM `Polytope` product); the repo (`groovy.swift`), module/target/source folder (`GroovyBox`), Xcode project, bundle id (`com.tonefreak.groovybox`), Application Support folder and `.groovy` preset extension all keep the old name on purpose. Use "Polytope" in user-facing strings, "GroovyBox" in code. Never change the bundle id, session folder, or preset extension. Full table: README.md "Naming".

`groovy.swift` / GroovyBox -- native macOS drum machine and synthesizer (SwiftUI + AVFoundation, with a C++20 real-time render core, GroovyDSP). Swift and C++, no external dependencies. Requires macOS 14+ and Swift 6 (Xcode 16+). Swift fork of the Python-based Groovy Box; any references to Python, `pip`, or tkinter in older docs (e.g. `docs/testing.md`) are stale and do not apply to this codebase.

## Build, Run, Test

```bash
swift build
swift run                                   # launch the app
swift test                                  # run full test suite
swift test --filter SequencerPatternTests   # run one suite
swift test --filter FM2OpTests.testRender   # run one test
```

The SwiftPM executable product is named `Polytope` (matching the Xcode target's `PRODUCT_NAME`) so `swift run` shows the right name in the menu bar; the target and module stay `GroovyBox`, so `@testable import GroovyBox` is unchanged. An unbundled `swift run` has no app icon -- only the Xcode build does.

Debug builds from `Package.swift` are optimised (Swift `-O -assert-config Debug`, C++ `-O2`), so the full suite runs in about 10 s; set `GROOVY_ONONE=1` on a command for an unoptimised lldb-friendly build. Details: `docs/testing.md` "Optimised debug builds".

There is no lint step configured. Tests live under `Tests/GroovyBoxTests/`; audio output is verified manually by running the app.

### Building the .app (TestFlight packaging)

`swift build` / `swift test` remain the dev and CI path -- the SwiftPM package (`Package.swift`) is the source of truth for development. SwiftPM cannot, however, archive a signable, sandboxed `.app` bundle for App Store Connect / TestFlight, which needs an Xcode *application* target. So an Xcode project now also exists, generated from `project.yml` via [xcodegen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen          # one-time
xcodegen generate              # regenerate GroovyBox.xcodeproj after editing project.yml
open GroovyBox.xcodeproj       # Product > Archive, then Organizer > Distribute
```

The app target in `project.yml` compiles the *same* `Sources/GroovyBox` files directly (it does not depend on the SwiftPM executable). Both `project.yml` and the generated `GroovyBox.xcodeproj` are committed, so opening the project does not require xcodegen installed -- but if you change `project.yml` you must re-run `xcodegen generate` and commit the result. Signing is Automatic (the real `DEVELOPMENT_TEAM` is filled in once Apple Developer enrollment clears); the sandbox entitlements live in `GroovyBox.entitlements`. The full upload runbook is `docs/TESTFLIGHT.md`. Rationale: TestFlight archiving needs an app target, and a committed xcodegen-generated project was chosen over the pure-SwiftPM ideal for ease-of-use (no Xcode project to hand-maintain).

## Architecture

### Audio pipeline (lock-free, allocation-free)

The sequencer is an `AVAudioSourceNode` render callback (`Sources/GroovyBox/Sequencer/SequencerCallback.swift`) driven by `SequencerEngine`. Inside that callback nothing may allocate, lock, bridge to Objective-C, or call into Swift runtime features that could allocate. All buffers are pre-allocated scratch buffers owned by `SequencerEngine`; all DSP uses `vDSP`/Accelerate.

The callback is a **4-pass block pipeline** per audio buffer:

1. **Step scan** -- advance `SequencerPosition`, detect step boundaries, trigger streamed C++ voices.
2. **Voice render** -- streamed voice render (`gdsp_render`) into per-track stereo accumulators (`trackBufL` / `trackBufR`).
3. **Per-track FX** -- filter, bit crusher, stutter, delay, reverb (`FXState`, `DelayProcessor`, `ReverbProcessor`).
4. **Master bus** -- sum tracks, run `MasterBusChain` (SSL-style compressor + NY parallel mix + brickwall limiter + analog saturation stages), soft clip.

Patterns reach the audio thread through two pre-allocated slots (`PatternHandoff`, in `PatternView.swift`) and two C atomics (`GDSPAtomic`, `gdsp_atomic_load` / `gdsp_atomic_store`, acquire / release; keep a `GDSPAtomic` in heap memory, never `&classProperty`). The invariant: a single UI writer, and `PatternView.publish()` after every mutation of `pending`, published once per outermost edit: inside `PatternView.edit` or `batch` a `publish()` only marks the publish due, and the outermost exit publishes, so a compound edit (undo / redo, paste, brush onto a generated row, defaults) never plays an intermediate state. Wrap any new multi-setter path in `batch`. A publish made while the callback has not yet acknowledged the previous one is marked dirty and flushed by the 30 Hz poll (`pollAudioThread`, run from `MeterUiState` in common run-loop modes, so menus and slider drags do not stop it). The callback renders its current slot in place and adopts a newly published slot only at a step boundary, and acknowledges at the end of the callback; old slot contents are released only on the UI thread. Groove sample offsets are computed at publish, not on the audio thread. Every step derives from one master clock, `position.stepsElapsed`: the master step is `stepsElapsed % publishedMasterLength` (set at publish), each track's step comes from `SequencerPattern.trackStep` (keep running: `stepsElapsed % length`; reset at the master length: `masterStep % length`), and the groove is indexed by `stepsElapsed % 64`, never by a track's length. The step indicator is a heap atomic (`renderedElapsed`, the callback's `stepsElapsed`) that the poll reads, deriving each row's playhead from it; the callback dispatches nothing. Scratch buffers are `GDSP_MAX_FRAMES` (4096) and a larger request renders in chunks; chokes follow choke groups: when a track's hit plays, pass 1 chokes the other streamed members of its `chokeGroup` at the hit's sample, and same-step hits of one group follow the `ChokeSameStep` preference (both play, or the lower track wins). `SequencerEngine.warmAudioThreadGlobals()` touches lazily initialised globals before the first block, including the key paths of the `@Observable` `LFO` -- it must list every observed `LFO` property, or the first block allocates. State written by the callback is `@ObservationIgnored`, because an observed `_modify` takes the registrar's lock. `StreamedSetupPublisher` calibrates and publishes each track's setup off-thread (`publishAll` at init, `invalidate` on knob and engine changes); the callback only triggers C++ voices. A track whose engine does not stream is silent.

Verify with `AudioThreadSafetyTests`, which count malloc and free around `renderBlock` with the debug-only `gdsp_malloc_counter_begin` / `gdsp_malloc_counter_end` (Swift and C++, calling thread only; blind under Address Sanitizer, not re-entrant, compiled out of release).

Key invariant: **order matters in engines** -- normalize before saturation so drive changes character, not volume (see recent commit `d8615e5`). Apply this to any new engine.

### GroovyDSP (C++ render core)

`Sources/GroovyDSP/` is a C++20 SwiftPM/Xcode target with a plain C API (`include/GroovyDSP.h`); the Swift module does not enable C++ interop. It owns the streaming voice pool and renders every registered engine live (since B5: Waveguide, PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient, KarplusStrong, Modal, FM2Op, FM4Op, PhaseDist, VOSIM, Pulsar, Stochastic and Scanned, plus QuindarTone, which is unregistered in `SynthEngines.all` and reached only by the CAPCOM easter egg; engines with `streamKind != 0`, listed in `StreamedEngines.registry`; `StreamedKitTests.everyEngineStreams` pins this). `Sequencer/StreamingVoices.swift` wraps the opaque handle, `SynthEngines/StreamedEngines.swift` maps params to C++ slots and calibrates, `Export/OfflineRender.swift` renders exports offline through the live pipeline. The render callback calls `gdsp_render` once per block between pass 1 and pass 3, passing the `ModOffsetTable` synth rows plus a per-track engine tag (`offsetEngines`, ruling J): a row applies only to voices of the engine its slots were resolved for, so keep `LFOTarget.synthSlot` and `synthEngine` in step (`StreamedEngines.resolve`).

Layer rule: real-time work goes into C++. Swift does setup, mapping and publishing, off the audio thread. The Swift render callback is glue: it reads published state, triggers voices and calls into C++. Never add new DSP or new per-sample work to it. The Swift engine stays as the seeded reference the fidelity tests compare against.

Structure:
- **Engine table** (`EngineTable.h/.cpp`): one `EngineInfo` per append-only engine id (`GDSP_ENGINE_*`): its slot table (`SlotInfo`: key, range, knob curve, LFO-target flag; structural params are not targets), tonal flag and hit length. Tonal engines carry a `tuneSlot` (semitones, -12..12): the pool converts it to Hz (`gdsp::tunedHz`) before a voice renders, and `in.noteHz` is the tuned pitch at trigger, so voices still read Hz at that slot index. A no-note trigger plays the fallback note C2 for pitch and gain.
- **`VoiceSet`** (`Voices.h/.cpp`): each of the 32 voice slots holds one voice struct per engine, and a `switch` on the slot's engine id dispatches trigger / render / calibrate. No unions, virtual calls or function pointers. Per-engine voices live in `<Engine>.h/.cpp`; shared primitives (`DecayEnv`, `Smoother`, `Pink`, `Biquad`, `HighpassD` (the double-state output high-pass), `CutFade`, `ExactDecay` (bit-exact `expf` decay until a live decay change, then a latched `DecayEnv`), `AttackRamp` (live attack slope that never re-attacks), `streamRng`) in `DSPCore.h`.
- **`prepare`**: a per-engine setup step, run off the audio thread for each published setup, that precomputes whole-buffer constants of the Swift render (pink peaks, filter end states) into the setup's 16-float `aux`.
- Noise is seeded (`0x5EED`, `StreamedEngines.calibrationSeed`) and drawn from numbered streams that `VoiceRng` mirrors bit for bit in Swift.

C++ rules:
- Flags: `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects -ffp-contract=off` (no fused multiply-add, because Swift never fuses and the ports mirror Swift's float arithmetic).
- Every audio-thread function is marked `GDSP_NONBLOCKING` (`[[clang::nonblocking]]`), and an out-of-line definition must repeat the marker. Setup functions (create, destroy, publish, calibrate, prepare, render_hit, reset) are unmarked and never run on the audio thread.
- No allocation, locks or ObjC bridging on the audio thread. All storage is allocated at create time. A debug allocation counter (`AllocCounter.cpp`) backs the zero-allocation tests.
- Normalise before saturation: per-note calibration gain is fixed per voice; knob changes ramp, they do not rescale.
- New `.cpp` files are picked up by SwiftPM automatically; the Xcode project needs `xcodegen generate` (and links `libc++.tbd` via `project.yml`).
- CPU benchmark (release only): `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` (own target `GroovyBoxBench`, because `GroovyBoxTests` does not build in release).

### Pluggable engines and generators

Two protocols define the plugin surfaces:

- `SynthEngine` (`Sources/GroovyBox/SynthEngines/SynthEngine.swift`) -- `render(sampleCount:sampleRate:params:) -> [Float]`, plus `defaultParams`, `paramRanges`, optional `discreteParams` for menu-style selectors. Registered in `SynthEngines.all`; default track assignments in `SynthEngines.defaultEngines`. Tonal engines read `params["note_hz"]` (injected per step from the bass pitch editor) and offset it by their Tune param (`*_tune`, semitones); percussion engines ignore both.
- `RhythmGenerator` (`Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift`) -- wrapped by the `RhythmMode` enum. Multi-stem generators (Polyrhythm, Phase) return `MultiStemResult` with two sub-patterns and their OR; stems are panned L/R.

When adding either, see `CONTRIBUTING.md` for the exact registration steps (enum case, picker option, controls view, tests).

DSP primitives for the Swift reference engines and the Swift FX are shared in `Sources/GroovyBox/DSP/`. Prefer the `inout` variants (e.g. `expDecayEnvelope(into:)`, `pinkNoise(into:)`, `BiquadFilter.processInPlace`) to avoid allocations; `BiquadFilter.updateCoefficients(from:)` changes coefficients without resetting state. The track and master filter runs in C++ (`Sources/GroovyDSP/Filter.cpp`, wrapped by `Sequencer/FilterBank.swift`), which ramps its coefficients per sample, so a live knob drag does not crackle.

### UI

SwiftUI with `@Observable`. `PatternView` is the observable projection the UI binds to; it holds `pending: SequencerPattern` and per-track `params`. `ContentView` composes `TransportBar`, `SequencerGrid`, and `EditorPanel` (algorithm picker + per-algorithm controls + `SoundEditor` + `FXPanel`). The mixer lives in a standalone `Window` scene (`Views/Mixer/MixerWindow.swift`) toggled via Cmd+Shift+M. Theme: `GroovyTheme` (Catppuccin Mocha) is legacy for un-migrated panels; new views use `@Environment(\.theme)` + semantic system colours. Always use `GroovyTheme.mono()` for fonts (typography migration is a separate v0.7 sub-project).

### Master bus chain order

`MasterBusChain` runs effects in a fixed physical-signal-flow order: `Compressor -> Tape -> Transformer -> Valve -> Console Bus -> Limiter`. Preserve this ordering when editing the chain -- dynamics tame transients before coloration, limiter is always last as the safety ceiling.

### Presets

`Models/GroovyPreset.swift` is the Codable save format (`.groovy` JSON). `Export/` handles WAV/AIFF/MIDI export with optional per-stem and FX-bypass options.

## Docs layout

- `docs/engines/` -- **living reference** for synth engines, rhythm algorithms, delay, reverb, and master-bus effects. Start here when touching DSP: `SYNTH_ENGINES.md`, `RHYTHM_ALGORITHMS.md`, `DELAY_EFFECTS.md`, `REVERB_EFFECTS.md`, `MASTER_BUS_EFFECTS.md`, `FILTERS.md`, `NEW_SYNTH_ENGINES.md` (unimplemented engine proposals marked `[DONE]` when shipped). Keep these in sync after any DSP change.
- `docs/UI_GUIDELINES.md` -- **living reference** for UI work. Start here when touching any view: colour tokens, theme system, control patterns, spacing, accessibility, per-track vs master state. Update it in the same PR when you establish a new UI convention.
- `docs/plans/` -- dated design/plan/spec/migration docs (`YYYY-MM-DD-<topic>-design.md` / `-plan.md` / `-redesign.md`). **Put any new spec, plan, design, or migration doc here**, not under `docs/` root and not under a `superpowers/` subdir. Useful for motivation and prior decisions; not authoritative about current code.
- `docs/testing.md` -- current test-suite coverage map and conventions (Swift Testing).
- Root: `README.md`, `CONTRIBUTING.md`, `TODO.md`. The engine specs in `MASTER_BUS_EFFECTS.md` / `DELAY_EFFECTS.md` / `REVERB_EFFECTS.md` show the exact protocol shape and which DSP primitives to reuse rather than reinvent -- consult before adding a new effect.

## Loops

New work is specced with the user first (`spec-item`: design in `docs/plans/`, "Done when", an entry in the `TODO.md` "Loop queue"); the loop (`/loop`, skill `next-item`) then plans, builds, reviews and verifies each queue item on a loop branch without asking, and the user tests the batch before it is merged. Skills in `.claude/skills/`; how it works: `docs/loops.md`. The verification gate is `groovy-verify`.

## Conventions

- Commit prefixes: `feat:`, `fix:`, `refactor:`, `style:`, `docs:`, `chore:`, `test:` (first line <70 chars). Squash-merge feature branches to `main`.
- Push to `origin` (the fork), never upstream.
- No emojis anywhere -- in code, output, or docs -- unless the user explicitly asks.
- New features follow the spec -> plan -> implementation workflow in `CONTRIBUTING.md` ("Design Workflow"): approved spec, then approved plan, then code. Spec, plan and spike docs go in `docs/plans/` (not `docs/` root, not a `superpowers/` subdirectory). Engine reference docs live in `docs/engines/`.
- When finishing a design cycle, update relevant markdown (README.md, TODO.md, and any engine doc under `docs/engines/`).
- Prefer structs over classes for data; avoid force-unwraps except where guaranteed safe (e.g. `AVAudioFormat`).
- The `Waveguide` engine is the quality benchmark for new engines -- A/B against it.

## Gotchas

Lessons from real mistakes in this repo. Add an entry only for a mistake that actually happened. The loops (`next-item`, `babysit`, `gotcha-sweep`) add, adjust and prune entries themselves, in the commit that hit the mistake; outside a loop, ask the user first.

- **Param keys are not unique across engines.** `body_freq` exists in Modal, PitchSweepDrum and DualOscNoise. Any rename or migration of param or LFO-binding keys must be engine-aware: an engine-blind rename broke the kick and snare pitch LFO bindings (Tune round, fixed by `ParamMigration.bindingKey(_:engineName:)`).
- **Key engine tables by the engine type's `name`, never a typed string.** `ParamMigration` was keyed "Vosim" while the engine is "VOSIM", so old VOSIM sessions silently lost their Tune knob. A test now checks every table key against `SynthEngines.all`.
- **Gain above 1 inside a feedback loop makes it self-sustain.** KarplusStrong's in-loop drive had 1.6x gain at the default, so the string never decayed and Ring was inaudible. A saturator inside a loop must have slope <= 1 at its operating point (now `(tanh(g*x + b) - tanh(b)) / g`).
- **Anything tempo-synced derives from the sequencer's step grid, not from BPM.** `stepSamples` is rounded to whole samples, so a clock running off the exact BPM drifts against the beat (the synced-LFO drift; fixed via `SequencerPosition.stepsElapsed`).
- **Click sweeps hide smoothing under noise.** VOSIM's default breath noise set the curvature floor, so no knob could prove smoothing. Run `StreamedSweep` / `StreamedSmoothing` checks with the engine's noise params at 0 (except for the noise slot itself).
- **Key presses in a popover reach the grid's `.onKeyPress` handlers.** SwiftUI delivers them to every ancestor view, so Return in the track-rename field also toggled step 1. Grid key handlers must return `.ignored` while a text field is first responder (`KeyboardNavigation.gridHandlesKeys`).
- **Tests must check what the app actually published, not rebuild it.** A CAPCOM rename test built its own setup by hand and passed while the app never published one. Assert on the real output (e.g. `streaming.lastSetups`).
- **`@Observable` state touched by the Swift render callback locks and allocates.** This is a Swift-side rule; C++ (GroovyDSP) has its own rules above, and the layer rule keeps real-time work there. Observed reads and writes go through the observation registrar: a write (`_modify`) takes its lock, and the first access to each key path allocates. The audio-safety work found about 105 first-block allocations from the `LFO` key paths alone. State the callback writes must be `@ObservationIgnored`. Observed state the callback only reads must be warmed in `SequencerEngine.warmAudioThreadGlobals()`, and that list must name every observed property, or the first block allocates. Verify with `AudioThreadSafetyTests`.
- **`SequencerPattern()` is silent.** Every step starts off (`rhythmMode` `.manual`), so a render test built on it hashes silence and proves nothing; the clean-up's bit-identity guard nearly shipped that way. Give render tests a fixed hit list and assert the render is audible before comparing it.
- **Polymeter tests need lengths that do not divide each other.** Three track-length tests could not fail: a 7-step clap in a 35-step master resets and keeps running on the same steps, and a 36-step hat moved the master so both groove rules agreed. Pick lengths whose ratio is not whole (6 against 35) and check the test goes red with the rule broken.
- **Squash-merging stacked branches conflicts.** Once the parent branch is squashed into `main`, the child's squash conflicts with it. Check that `main`'s tree equals the parent branch (`git diff HEAD <parent>` empty), then take the child's tree with `git read-tree -u --reset <child>` and commit, instead of `git merge --squash`.
