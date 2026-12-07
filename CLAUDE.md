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
swift test --filter FM2OpTests/rendersAudio # run one test
```

The SwiftPM executable product is named `Polytope` (matching the Xcode target's `PRODUCT_NAME`) so `swift run` shows the right name in the menu bar; the target and module stay `GroovyBox`, so `@testable import GroovyBox` is unchanged. An unbundled `swift run` has no app icon -- only the Xcode build does.

Debug builds from `Package.swift` are optimised (Swift `-O -assert-config Debug`, C++ `-O2`), so the full suite runs in about a minute; set `GROOVY_ONONE=1` on a command for an unoptimised lldb-friendly build. Details: `docs/testing.md` "Optimised debug builds".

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

`SequencerEngine.renderBlock` ends with `recordingTap.capture(bufferList, ...)`: the live-recording tap. It is glue into `gdsp_rec_capture`, which copies the final output buffer (after the master chain and soft clip), times the master volume (`gdsp_rec_set_gain`, set in `masterVolume.didSet`; the mixer applies volume after the callback), into a pre-allocated lock-free C++ ring while a take is requested. It never writes the output and does no I/O; `LiveRecorder` drains the ring on its serial writer queue into a `TakeFileWriter`. The tap and ring live as long as the engine, so a take outlives transport stop / start (`AudioOutput` is the device seam under `start` / `stop`; tests use `NullAudioOutput`).

Patterns reach the audio thread through a triple buffer (`PatternHandoff`, in `PatternView.swift`, on the generic `TripleBuffer`: three pre-allocated slots and one C atomic word swapped with `gdsp_atomic_exchange`; keep a `GDSPAtomic` in heap memory, never `&classProperty`). The invariant: a single UI writer, and `PatternView.publish()` after every mutation of `pending`, published once per outermost edit: inside `PatternView.edit` or `batch` a `publish()` only marks the publish due, and the outermost exit publishes, so a compound edit (undo / redo, paste, brush onto a generated row, defaults) never plays an intermediate state. Wrap any new multi-setter path in `batch`. Every publish goes out at once (the writer never waits, nothing is left to flush). The callback renders its current slot in place and adopts the newest publish (`takeNewest`) only at a step boundary, so two publishes within one step play the newest and none is lost; it never writes a slot, so old slot contents are released only on the UI thread, when the writer next overwrites them. Protection window: no copy of the playing slot, nor of an array or class reference taken from it, may live across the next `takeNewest()` (pass 1 reads track fields in place through the slot pointer). `PatternHandoff.reset` (transport start) is quiescent: only while the callback is stopped. Groove sample offsets are computed at publish, not on the audio thread. A session holds a bank of 16 rhythm-only patterns (`PatternBank.swift`: `PatternRhythm` per pattern, `TrackRhythm` per track) and one kit (sounds, FX, mix, BPM, groove, LFOs, envelope shapes); the selected pattern's working copy lives in `TrackState`'s rhythm fields and is written back to the bank only through the `SequencerPattern` accessors (`rhythm(at:)`, `setRhythm(_:at:)`, `selectPattern(_:)`, `syncSelectedRhythm()`) at publish, so never read `patterns[selectedPattern]` directly. The publish carries the whole bank plus `queuedPattern` (-1 none). Every step derives from one master clock, `position.stepsElapsed`, made pattern-local by `local = stepsElapsed - patternStart`: the master step is `local % publishedMasterLength` (set at publish), each track's step comes from `SequencerPattern.trackStep` (keep running: `local % length`; reset at the master length: `masterStep % length`), and the groove is indexed by `local % 64`, never by a track's length; synced LFOs stay on `stepsElapsed`, so their phase runs on across a switch. The callback switches pattern itself: at the first step after the playing pattern's last one, `advanceAtWrap(slot:position:)` (`PatternBank.swift`, allocation-free) picks the next song row or the queued pattern, `patternStart` moves to that step and the seed banks reset as at a master pass (`GDSP_EVENT_PASS`). Song mode rides the same publish (`song`, `songMode`, `songStartRowID`): the playing row is re-found by its id at swaps and wraps, and its row mutes are latched in `SequencerPosition.rowMuteMask` at `enterSong`. The song state goes out through the `songState` heap atomic, which the poll reads and which runs Stop via `onSongEnd` at the song end; `placeSongStart` (Play from a row) primes the clock and modulation in `prepareTransport`, quiescent only; the UI never moves the playing pattern, except a load while playing: `PatternView.playNow` publishes `playNowPattern` with a bumped `playNowGeneration`, which pass 1 adopts at the next step boundary without moving `patternStart`; transport start and exports sync `SequencerPosition.playNowGeneration` to the published one, so a stale request never fires. The step indicator is one packed heap atomic (`RenderedState`: playing pattern in the high bits, pattern-local elapsed step below, -1 stopped) that the 30 Hz poll reads (`pollAudioThread`, run from `MeterUiState` in common run-loop modes, so menus and slider drags do not stop it; it also drives page Follow while the selected pattern plays and clears a reached queue), deriving each row's playhead and the pads from it; the callback dispatches nothing. Scratch buffers are `GDSP_MAX_FRAMES` (4096) and a larger request renders in chunks; chokes follow choke groups: when a track's hit plays, pass 1 chokes the other streamed members of its `chokeGroup` at the hit's sample, and same-step hits of one group follow the `ChokeSameStep` preference (both play, or the lower track wins). Trigger envelopes: pass 1 queues `GDSP_EVENT_ENV` for trigger tracks (muted ones too); `gdsp_env_process` runs before the mix ramps and `gdsp_render`, and voices and the track filter read its buffers in sub-blocks of at most 32 samples. `SequencerEngine.warmAudioThreadGlobals()` touches lazily initialised globals before the first block, including the key paths of the `@Observable` `LFO` -- it must list every observed `LFO` property, or the first block allocates. State written by the callback is `@ObservationIgnored`, because an observed `_modify` takes the registrar's lock. `StreamedSetupPublisher` calibrates and publishes each track's setup off-thread (`publishAll` at init, `invalidate` on knob and engine changes); the callback only triggers C++ voices. A track whose engine does not stream is silent.

Every other piece of UI-to-audio state goes through the same `TripleBuffer` (`Sequencer/TripleBuffer.swift`; single writer, single reader, the reader never waits and adopts only the newest publish, so each published value is full state, never a delta): track and master FX controls (adopted once per callback at the top of `renderBlock`), each `LFO`'s `LFOConfig` (flattened routes; adopted in `tick`; `LFO.batch` publishes once), the delay and reverb configs (type, effect, full params and a UI-prepared payload such as PerBand's bank or the Euclidean layout; adopted once per block in `applyModulation`), and the `MasterBusChain` config (effects, merged params, bypass flags, per-stage reset generations; adopted at the top of `process`). The writer publishes at once; the reader reads its slot in place through `current` and never writes it, so old contents are released on the writer's thread, and no copy taken from `current` may outlive the next `acquire()`. Effect `updateParams` runs on the audio thread at adoption and must not allocate; anything that allocates moves to the static, UI-thread `prepare`. `adoptPending()` and `reset` run the reader's side from the writer and are quiescent only: call them while nothing renders that owner (export snapshot, transport start, tests). UI-facing getters (`type`, `effects`, `isBypassed`) read the writer's `latest`. Once a chain has adopted its effects, change their bypass and params only through `MasterBusChain` (`edit`, `updateParams`). `FXSendGate.target` is one word and uses a bare `GDSPAtomic`.

Verify with `AudioThreadSafetyTests`, which count malloc and free around `renderBlock` with the debug-only `gdsp_malloc_counter_begin` / `gdsp_malloc_counter_end` (Swift and C++, calling thread only; blind under Address Sanitizer, not re-entrant, compiled out of release).

Key invariant: **order matters in engines** -- normalize before saturation so drive changes character, not volume (see recent commit `d8615e5`). Apply this to any new engine.

### GroovyDSP (C++ render core)

`Sources/GroovyDSP/` is a C++20 SwiftPM/Xcode target with a plain C API (`include/GroovyDSP.h`); the Swift module does not enable C++ interop. It owns the streaming voice pool and renders every registered engine live (since B5: Waveguide, PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient, KarplusStrong, Modal, FM2Op, FM4Op, PhaseDist, VOSIM, Pulsar, Stochastic and Scanned, plus QuindarTone, which is unregistered in `SynthEngines.all` and reached only by the CAPCOM easter egg; engines with `streamKind != 0`, listed in `StreamedEngines.registry`; `StreamedKitTests.everyEngineStreams` pins this). `Sequencer/StreamingVoices.swift` wraps the opaque handle, `SynthEngines/StreamedEngines.swift` maps params to C++ slots and calibrates, `Export/OfflineRender.swift` renders exports offline through the live pipeline. The render callback calls `gdsp_render` once per block between pass 1 and pass 3, passing the `ModOffsetTable` synth rows plus a per-track engine tag (`offsetEngines`, ruling J): a row applies only to voices of the engine its slots were resolved for, so keep `LFOTarget.synthSlot` and `synthEngine` in step (`StreamedEngines.resolve`).

Layer rule: real-time work goes into C++. Swift does setup, mapping and publishing, off the audio thread. The Swift render callback is glue: it reads published state, triggers voices and calls into C++. Never add new DSP or new per-sample work to it. The Swift engine stays as the seeded reference the fidelity tests compare against.

Structure:
- **Engine table** (`EngineTable.h/.cpp`): one `EngineInfo` per append-only engine id (`GDSP_ENGINE_*`): its slot table (`SlotInfo`: key, range, knob curve, LFO-target flag; structural params are not targets), tonal flag and hit length. Tonal engines carry a `tuneSlot` (semitones, -12..12): the pool converts it to Hz (`gdsp::tunedHz`) before a voice renders, and `in.noteHz` is the tuned pitch at trigger, so voices still read Hz at that slot index. A no-note trigger plays the fallback note C2 for pitch and gain.
- **`VoiceSet`** (`Voices.h/.cpp`): each of the 32 voice slots holds one voice struct per engine, and a `switch` on the slot's engine id dispatches trigger / render / calibrate. No unions, virtual calls or function pointers. Per-engine voices live in `<Engine>.h/.cpp`; shared primitives (`DecayEnv`, `Smoother`, `Pink`, `Biquad`, `HighpassD` (the double-state output high-pass), `CutFade`, `ExactDecay` (bit-exact `expf` decay until a live decay change, then a latched `DecayEnv`), `AttackRamp` (live attack slope that never re-attacks), `streamRng`) in `DSPCore.h`.
- **`prepare`**: a per-engine setup step, run off the audio thread for each published setup, that precomputes whole-buffer constants of the Swift render (pink peaks, filter end states) into the setup's 16-float `aux`.
- **Recorder** (`Recorder.h/.cpp`, `gdsp_rec_*`, ABI 11): the live-recording ring, a single-producer (audio thread) / single-consumer (writer queue) planar stereo ring of 2^19 frames with wrapping uint32 counters (modular arithmetic only). `capture` is all or nothing per block; a full ring sets `overflowed` and stops capturing instead of blocking.
- Noise is seeded and drawn from numbered streams that `VoiceRng` mirrors bit for bit in Swift. Seeds are `gdsp_bank_seed(track, k)`: a 4-seed bank per track, picked by a per-track hit counter (`k = counter++ % 4`, reset by `gdsp_reset` and by the `GDSP_EVENT_PASS` event at each master-pattern pass); seed 0 of track 0 is `0x5EED` (`StreamedEngines.calibrationSeed`). Each seed has its own aux and a level scale, matched at calibration.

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

- `docs/engines/` -- **living as-built reference** for the sound side. Start here when touching DSP: `SYNTH_ENGINES.md` (engines), `RHYTHM_ALGORITHMS.md`, `TRACK_FX.md` (per-track chain, CRUSH, STUTTER, BYPASS; links the three below), `FILTERS.md`, `DELAY_EFFECTS.md`, `REVERB_EFFECTS.md`, `MASTER_BUS_EFFECTS.md`, `MODULATION.md` (LFOs, trigger envelopes, bindings, assign mode, timing). Keep these in sync after any DSP or modulation change. Ideas for new engines or effects are specced in `docs/plans/`, not here.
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
- Every user-visible feature updates the in-app manual (`Sources/GroovyBox/Manual/Pages/`, Part 1 in plain user language) in the same item, and Part 2 In depth for every engine, rhythm mode, filter model, delay, reverb and master stage (`ManualAnchors.*Depth`); `ManualCompletenessTests` checks engines, rhythm modes, context-help anchors and that every Part 2 section is written.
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
- **Tests must never render with unseeded randomness.** Each engine's `render` draws a random noise seed per call, so a level or threshold check on it flakes when the dice land badly (the Clap flake, fixed for one check in May, came back from the same cause). Use the seeded render. Fix a flaky test for its whole class, and add a guard.
- **`@Observable` state touched by the Swift render callback locks and allocates.** This is a Swift-side rule; C++ (GroovyDSP) has its own rules above, and the layer rule keeps real-time work there. Observed reads and writes go through the observation registrar: a write (`_modify`) takes its lock, and the first access to each key path allocates. The audio-safety work found about 105 first-block allocations from the `LFO` key paths alone. State the callback writes must be `@ObservationIgnored`. Observed state the callback only reads must be warmed in `SequencerEngine.warmAudioThreadGlobals()`, and that list must name every observed property, or the first block allocates. Verify with `AudioThreadSafetyTests`.
- **`SequencerPattern()` is silent.** Every step starts off (`rhythmMode` `.manual`), so a render test built on it hashes silence and proves nothing; the clean-up's bit-identity guard nearly shipped that way. Give render tests a fixed hit list and assert the render is audible before comparing it.
- **Polymeter tests need lengths that do not divide each other.** Three track-length tests could not fail: a 7-step clap in a 35-step master resets and keeps running on the same steps, and a 36-step hat moved the master so both groove rules agreed. Pick lengths whose ratio is not whole (6 against 35) and check the test goes red with the rule broken.
- **Array literals in an effect's stored state allocate on the audio thread.** A `[Float]` initialised from a literal (or a shared constant) in `init` or `reset()` shares its buffer, so the first in-place write on the audio thread copies it. The audio-thread-safety work found this in Waveguide, Spring, Diffusion, FDN, Plate and Tape. Allocate audio-owned arrays with `Array(repeating:count:)` (or write in place with a loop in `reset`). Lazy statics first read on the audio thread allocate there too (Valve's tube tables, the oversampler taps): build them in `init` or warm them in `warmAudioThreadGlobals`; a first-block malloc test per effect type catches it.
- **A playback reference must render whole callbacks.** LFOs are evaluated at each block's end, so a live render cut at `N` (`live(rig, samples: N)` with `N` not a multiple of 512) is not playback: it made a RING OUT export look wrong before `N`, a test was loosened to compare only up to the last block boundary, and an item was specced for a render bug that did not exist. Compare exports against `OfflineRenderTests.playback`, which renders whole callbacks and trims.
- **A test callback larger than the rig's buffers overruns them.** A song test rendered 18385 frames in one `renderBlock` into an 8192-frame test buffer list and crashed the suite with signal 11 about one run in twelve (never in the test itself). Render tests in callbacks no larger than the rig allocates (512 frames, `rig.render(samples:frames:)`); the engine chunks only up to its own scratch size, not the caller's buffers.
- **A tall item in the default (unified) toolbar is not given room.** The bar stays 52 pt and the item overflows it, and at the minimum width items silently go to the ">>" overflow menu. The control bar needs `.windowToolbarStyle(.expanded)` and is proven by `ControlBarFitTests` (a real `NSWindow`, overflow read from `NSToolbar.visibleItems`, which report a zero frame when overflowed). A test window needs `isReleasedWhenClosed = false`, or closing it crashes the test process.
- **Squash-merging stacked branches conflicts.** Once the parent branch is squashed into `main`, the child's squash conflicts with it. Check that `main`'s tree equals the parent branch (`git diff HEAD <parent>` empty), then take the child's tree with `git read-tree -u --reset <child>` and commit, instead of `git merge --squash`.
