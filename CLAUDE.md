# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**Naming: the shipped app is Polytope, the codebase is GroovyBox.** Users see "Polytope" (App Store listing "Polytope: Drum Machine", menu bar, `Polytope.app`, the SwiftPM `Polytope` product), and the repository is named after the app too (`polytope`, https://github.com/jongsma/polytope, mirrored to https://codeberg.org/jongsma/polytope, renamed from `groovy.swift`); the module/target/source folder (`GroovyBox`), Xcode project, bundle id (`com.tonefreak.groovybox`), Application Support folder and `.groovy` preset extension all keep the old name on purpose. Use "Polytope" in user-facing strings, "GroovyBox" in code. Never change the bundle id, session folder, or preset extension. Full table: README.md "Naming".

Polytope (codebase GroovyBox) -- native macOS drum machine and synthesizer (SwiftUI + AVFoundation, with a C++20 real-time render core, GroovyDSP). Swift and C++, no external dependencies. Runs on macOS 14+; building needs Xcode 26+ (Swift 6.3+, the macOS 26 SDK; see `CONTRIBUTING.md`). Started as a Swift port of the Python Groovy Box; no Python remains.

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

The full as-built tour (every hand-off, C++ unit, ABI number and fixture family) is `docs/architecture.md`; read the part you touch before changing the render path, a hand-off or a C++ unit. What follows are the rules that must hold and why.

### Audio thread

The sequencer is an `AVAudioSourceNode` render callback (`Sequencer/SequencerCallback.swift`, driven by `SequencerEngine`), a 4-pass block pipeline: (1) step scan and voice triggers, (2) C++ voice render (`gdsp_render`) into the `TrackBuffers` lanes, (3) one C++ call for every track's FX and the master sum (`gdsp_fx_process_tracks`), (4) one C++ call for the master lane, master bus, soft clip, peaks and the copy to the device (`gdsp_master_process`). The live-recording tap (`gdsp_rec_capture`) copies the final output into a lock-free ring.

- **Nothing on the audio thread may allocate, lock, bridge to Objective-C or touch Swift runtime features that allocate.** A glitch or priority inversion is audible. All buffers are allocated up front; scratch is `GDSP_MAX_FRAMES` (4096) and larger requests render in chunks. Prove it with `AudioThreadSafetyTests` (debug-only malloc counter, calling thread only, blind under Address Sanitizer).
- **Layer rule: real-time work goes into C++ (GroovyDSP).** Swift does setup, mapping and publishing off the audio thread; the Swift callback is glue that reads published state, triggers voices and calls into C++. Never add DSP or per-sample work to it. The Swift synth engines stay as the seeded reference the C++ voices are compared against; the FX exist only in C++.
- **State the callback writes is `@ObservationIgnored`**, and every observed property it reads (all of `LFO`'s) is listed in `SequencerEngine.warmAudioThreadGlobals()`, because the observation registrar locks and allocates on first access.

### UI-to-audio hand-off

Every piece of UI-to-audio state (patterns, FX controls, LFO configs, delay, reverb and master-bus configs) goes through `TripleBuffer` (`Sequencer/TripleBuffer.swift`): one writer, one reader, the reader never waits and adopts only the newest publish.

- **Each publish is full state, never a delta**, because intermediate publishes can be skipped.
- **Publish once per outermost edit.** `PatternView.publish()` follows every mutation of `pending`; inside `PatternView.edit` or `batch` it only marks the publish due, so a compound edit (undo, paste, defaults) never plays half-done. Wrap any new multi-setter path in `batch`.
- **The reader never writes its slot, and no copy taken from it may outlive the next `takeNewest()` / `acquire()`**, so old contents are freed on the writer's thread, not the audio thread.
- **Adoption runs on the audio thread and must not allocate.** Anything that allocates (C++ unit creation: `DelayUnit`, `ReverbUnit`, `MasterChainUnit`; static `prepare` steps) happens on the writer's thread before the publish.
- **`reset`, `adoptPending()`, `PatternHandoff.reset` and `placeSongStart` are quiescent only**: call them while nothing renders that owner (transport start, export snapshot, tests).
- Keep a `GDSPAtomic` in heap memory, never `&classProperty`.

### Patterns and timing

A session holds 16 rhythm-only patterns (`PatternBank.swift`) and one kit. The selected pattern's working copy lives in `TrackState`'s rhythm fields and reaches the bank only through the `SequencerPattern` accessors (`rhythm(at:)`, `setRhythm(_:at:)`, `selectPattern(_:)`, `syncSelectedRhythm()`); never read `patterns[selectedPattern]` directly. Every step derives from one clock, `position.stepsElapsed` (see the tempo gotcha below); the callback switches patterns itself at the wrap (`advanceAtWrap`), and the UI never moves the playing pattern except through `PatternView.playNow`. Details, including song mode, chokes and trigger envelopes: `docs/architecture.md`.

### GroovyDSP (C++ render core)

`Sources/GroovyDSP/` is a C++20 target with a plain C API (`include/GroovyDSP.h`); the Swift module does not enable C++ interop. It owns the voice pool (one struct per engine per slot, dispatched by a `switch`: no unions, virtual calls or function pointers), the track FX lanes, delays, reverbs, the master bus and the recorder.

- **LFO rows apply only to voices of the engine their slots were resolved for**, so keep `LFOTarget.synthSlot` and `synthEngine` in step (`StreamedEngines.resolve`).
- **Noise is seeded** from numbered streams that `VoiceRng` mirrors bit for bit in Swift (`gdsp_bank_seed(track, k)`, a 4-seed bank per track).
- **A change to how an effect sounds is made once, in C++, and proven by the stored fixtures** (`Tests/GroovyBoxTests/Fixtures/`, `docs/testing.md` "Stored C++ fixtures"): dump with the old code (`GROOVY_FIXTURE_DUMP=<dir>`, never under `Tests/`), change, dump again, compare (`GROOVY_FIXTURE_COMPARE=<dirA>:<dirB> swift test --filter FixtureCompareTests/compareDumps`), then re-record on purpose (`GROOVY_RECORD_FIXTURES=1 GROOVY_FIXTURE_REASON="<why>" swift test --filter <suite>`). In the commit, per family: re-recorded key count, largest `movedDB`, largest full-render difference, every key above -60 dB by name. An exact-hash failure after a macOS or toolchain update with no code change means re-record with a reason naming the update. The `release-*` families re-record in the release run.

C++ rules:
- Flags: `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects -ffp-contract=off` (no fused multiply-add: the engine voices mirror the Swift reference engines' float arithmetic, and the FX fixtures were recorded without it, so turning it on would move them).
- Every audio-thread function is marked `GDSP_NONBLOCKING` (`[[clang::nonblocking]]`), and an out-of-line definition repeats the marker. Setup functions (create, destroy, publish, calibrate, prepare, render_hit, reset) are unmarked and never run on the audio thread.
- All storage is allocated at create time; the debug allocation counter (`AllocCounter.cpp`) backs the zero-allocation tests.
- Normalise before saturation, so drive changes character, not volume: per-note calibration gain is fixed per voice; knob changes ramp, they do not rescale. Apply this to any new engine.
- New `.cpp` files are picked up by SwiftPM automatically; the Xcode project needs `xcodegen generate`.
- CPU benchmark (release only): `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter "StreamingBenchmark|ReleaseFidelity"` (own target `GroovyBoxBench`); every `RELEASE FIXTURE` line must be at or below -120 dB.

### Engines, generators, UI, presets

- `SynthEngine` (`SynthEngines/SynthEngine.swift`, registered in `SynthEngines.all`) and `RhythmGenerator` (`RhythmGenerators/RhythmGenerator.swift`, wrapped by `RhythmMode`) are the plugin surfaces; `CONTRIBUTING.md` has the registration steps. Tonal engines read `params["note_hz"]` and offset it by their Tune param (`*_tune`, semitones).
- UI is SwiftUI with `@Observable`; `PatternView` is the projection the UI binds to. New views use `@Environment(\.theme)` and semantic system colours (`GroovyTheme` is legacy); fonts use `GroovyTheme.mono()`. `docs/UI_GUIDELINES.md` is the reference.
- **Master bus chain order is fixed:** `Compressor -> Tape -> Transformer -> Valve -> Console Bus -> Limiter` (`SequencerEngine.makeMasterBusChain`; the C++ unit takes the same order from the `MasterStage` kinds). Dynamics tame transients before colouration, and the limiter is always last as the safety ceiling.
- Presets: `Models/GroovyPreset.swift` (`.groovy` JSON); exports in `Export/`.

## Docs layout

- `docs/engines/` -- **living as-built reference** for the sound side. Start here when touching DSP: `SYNTH_ENGINES.md` (engines), `RHYTHM_ALGORITHMS.md`, `TRACK_FX.md` (per-track chain, CRUSH, STUTTER, BYPASS; links the three below), `FILTERS.md`, `DELAY_EFFECTS.md`, `REVERB_EFFECTS.md`, `MASTER_BUS_EFFECTS.md`, `MODULATION.md` (LFOs, trigger envelopes, bindings, assign mode, timing). Keep these in sync after any DSP or modulation change. Ideas for new engines or effects are specced in `docs/plans/`, not here.
- `docs/UI_GUIDELINES.md` -- **living reference** for UI work. Start here when touching any view: colour tokens, theme system, control patterns, spacing, accessibility, per-track vs master state. Update it in the same PR when you establish a new UI convention.
- `docs/plans/` -- dated design/plan/spec/migration docs (`YYYY-MM-DD-<topic>-design.md` / `-plan.md` / `-redesign.md`). **Put any new spec, plan, design, or migration doc here**, not under `docs/` root and not under a `superpowers/` subdir. Useful for motivation and prior decisions; not authoritative about current code.
- `docs/architecture.md` -- the detailed as-built tour of the render path, hand-offs and C++ units behind the Architecture rules above.
- `docs/testing.md` -- current test-suite coverage map and conventions (Swift Testing).
- Root: `README.md`, `CONTRIBUTING.md`, `TODO.md`. The engine specs in `MASTER_BUS_EFFECTS.md` / `DELAY_EFFECTS.md` / `REVERB_EFFECTS.md` show each effect's C++ unit, its params and which shared C++ primitives to reuse rather than reinvent -- consult before adding a new effect.

## Loops

New work is specced with the user first (`spec-item`: design in `docs/plans/`, "Done when", an entry in the `TODO.md` "Loop queue"); the loop (`/loop`, skill `next-item`) then plans, builds, reviews and verifies each queue item on a loop branch without asking, and the user tests the batch before it is merged. Skills in `.claude/skills/`; how it works: `docs/loops.md`. The verification gate is `groovy-verify`.

## Conventions

- Commit prefixes: `feat:`, `fix:`, `refactor:`, `style:`, `docs:`, `chore:`, `test:` (first line <70 chars). Squash-merge feature branches to `main`; a loop batch lands as one commit per item (rebased onto `main`, then fast-forwarded; `docs/loops.md`).
- Push to `origin` (the fork), never upstream. `origin` fetches from GitHub (the primary) and has two push URLs, GitHub and the Codeberg mirror, so one `git push` updates both; after a merge on GitHub itself, pull and push to update the mirror.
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
- **A click test can pass with the click still there.** In the knob glide work, four length-step cases read clean on the snapping code: a step of a whole number of input periods (Per-Band BASE 10 -> 1000 ms, FDN PREDELAY 12 -> 60 ms at 1 kHz) jumps to an identical sample, a reverb tail at the default DECAY buried the snap, and a Waveguide drag moved too little to show. Pick steps that are not whole periods, keep the tail short, and assert each snap case is red on the old code (the `ratio >= 2 M` companion check in `KnobGlideClickTests`).
- **Key presses in a popover reach the grid's `.onKeyPress` handlers.** SwiftUI delivers them to every ancestor view, so Return in the track-rename field also toggled step 1. Grid key handlers must return `.ignored` while a text field is first responder (`KeyboardNavigation.gridHandlesKeys`).
- **Tests must check what the app actually published, not rebuild it.** A CAPCOM rename test built its own setup by hand and passed while the app never published one. Assert on the real output (e.g. `streaming.lastSetups`). The same goes for a test's frozen copy of production code: a `swiftPass4` copy in the master tests drifted from the real `processPass4` while both still passed; call the production function (or pin the copy against it).
- **Tests must never render with unseeded randomness.** Each engine's `render` draws a random noise seed per call, so a level or threshold check on it flakes when the dice land badly (the Clap flake, fixed for one check in May, came back from the same cause). Use the seeded render. Fix a flaky test for its whole class, and add a guard.
- **`@Observable` state touched by the Swift render callback locks and allocates.** This is a Swift-side rule; C++ (GroovyDSP) has its own rules above, and the layer rule keeps real-time work there. Observed reads and writes go through the observation registrar: a write (`_modify`) takes its lock, and the first access to each key path allocates. The audio-safety work found about 105 first-block allocations from the `LFO` key paths alone. State the callback writes must be `@ObservationIgnored`. Observed state the callback only reads must be warmed in `SequencerEngine.warmAudioThreadGlobals()`, and that list must name every observed property, or the first block allocates. Verify with `AudioThreadSafetyTests`.
- **`SequencerPattern()` is silent.** Every step starts off (`rhythmMode` `.manual`), so a render test built on it hashes silence and proves nothing; the clean-up's bit-identity guard nearly shipped that way. Give render tests a fixed hit list and assert the render is audible before comparing it.
- **Polymeter tests need lengths that do not divide each other.** Three track-length tests could not fail: a 7-step clap in a 35-step master resets and keeps running on the same steps, and a 36-step hat moved the master so both groove rules agreed. Pick lengths whose ratio is not whole (6 against 35) and check the test goes red with the rule broken.
- **Array literals in Swift audio-thread state allocate on the audio thread.** A `[Float]` initialised from a literal (or a shared constant) in `init` or `reset()` shares its buffer, so the first in-place write on the audio thread copies it; the audio-thread-safety work found this in six Swift effects (since moved to C++). Allocate audio-owned Swift arrays with `Array(repeating:count:)` (or write in place with a loop in `reset`). Lazy statics first read on the audio thread allocate there too: build them in `init` or warm them in `warmAudioThreadGlobals`; a first-block malloc test in `AudioThreadSafetyTests` catches it.
- **A playback reference must render whole callbacks.** LFOs are evaluated at each block's end, so a live render cut at `N` (`live(rig, samples: N)` with `N` not a multiple of 512) is not playback: it made a RING OUT export look wrong before `N`, a test was loosened to compare only up to the last block boundary, and an item was specced for a render bug that did not exist. Compare exports against `OfflineRenderTests.playback`, which renders whole callbacks and trims.
- **A test callback larger than the rig's buffers overruns them.** A song test rendered 18385 frames in one `renderBlock` into an 8192-frame test buffer list and crashed the suite with signal 11 about one run in twelve (never in the test itself). Render tests in callbacks no larger than the rig allocates (512 frames, `rig.render(samples:frames:)`); the engine chunks only up to its own scratch size, not the caller's buffers.
- **A tall item in the default (unified) toolbar is not given room.** The bar stays 52 pt and the item overflows it, and at the minimum width items silently go to the ">>" overflow menu. The control bar needs `.windowToolbarStyle(.expanded)` and is proven by `ControlBarFitTests` (a real `NSWindow`, overflow read from `NSToolbar.visibleItems`, which report a zero frame when overflowed). A test window needs `isReleasedWhenClosed = false`, or closing it crashes the test process.
- **Benchmark runs in separate sessions differ by several percent.** Item 1 of FX to C++ looked up to 4% slower on cases with no FX at all when the after run came hours after the baseline; an interleaved A/B (both commits built in scratch worktrees, runs alternated A, B, A, B, A, B, median of the means) showed +0.2%. Judge a CPU change only from interleaved runs, and rerun any case that is slower in every pair in the reversed order (B, A): in clean-up A one case read +3.4% in A-then-B pairs and was faster in 4 of 4 B-then-A pairs.
- **Apple vector routines cannot be reproduced in portable C++.** `vDSP_vramp` differs from its own documented formula (`A + n*B`) in most samples, and `vDSP_vsmsa` / `vDSP_vma` / `vvtanhf` round differently from separate IEEE operations, so the C++ send gate missed -120 dB (a PitchShift splice turned the last bit into -70 dB). Where a C++ port must match a Swift reference (the synth engines), replace any vDSP / vForce routine that is more than one IEEE operation per element with a plain loop written identically in Swift and C++ (ramps as `start + Float(i) * step`), measure the sound change, and put anything above -120 dB on the hand-check list. Through the master Tape / Transformer / Valve stages (20-30 Hz float32 high-passes, Tape's hysteresis) a last-bit change upstream does not stay small: first read as about -80 dB, it measured up to -46 dB on Tape renders and -27 dB on hot chains sample for sample in clean-up B (levels unchanged; see the Darwin libm gotcha below), so a port feeding the master bus must be bit identical; -120 dB is no fallback there.
- **Large scratch inline in a hot per-lane struct costs CPU on every lane.** Three `GDSP_MAX_FRAMES` arrays held by value in each track lane's send gate (48 KB per lane) made cases with no delay at all up to 4% slower; pointing them at storage allocated at create fixed it. Keep hot per-lane state compact. A no-FX case that is slower in 3/3 interleaved runs can also be code layout: rebuild both sides with a layout-only change and rerun that case (`GROOVY_BENCH_ONLY`) before calling it a cost.
- **Darwin rewrites libm calls, so an engine voice port must be written so it gets the same rewrites (FX sites call `PortableMath.h` / `PortableTanh.h` instead).** It binds the engine voices, the ports that still match a Swift reference. In the former Swift reverbs, `sin(x)` and `cos(x)` of one value in one block are fused into `__sincosf_stret`, which differs from separate `sinf` / `cosf` by an ulp in about 1.3% of arguments; `pow(2, x)` becomes `exp2f` and `pow(x, 2)` becomes `x * x`. The item 3 ports first missed this (Spring, Modal, Per-Band, Granular), and through the master analog stages one ulp becomes about -80 dB. Keep such C++ calls adjacent and in their current form (for an engine voice, the same form as its Swift reference), pin each such site with a bit-pattern coefficient test, and prove release builds with `ReleaseFidelityTests` against the `release-*` fixtures (the optimiser decides the rewrites). Since post-migration clean-up B the FX sites of this kind (the biquad factories, Spring's rotation, Modal's bank, the Per-Band crossover, Valve's and Granular's `2^x`, the master stages' per-sample tanh, and the whole master path's log10, 10^x, exp and Tape's sin) call `PortableMath.h` / `PortableTanh.h` and no longer depend on the rewrites: never put a libm call back there (`PortableMathTests.noDarwinLibmAtPortableSites`). The "-80 dB" was optimistic: swapping the tanh for one that differs in the last bit moved Tape renders by up to -46 dB and hot chains by up to -27 dB sample for sample, with levels unchanged (under 0.03 dB); Tape's hysteresis and high-Q Modal modes never reconverge after a last-bit change, so judge such a change by level and by ear, not by the sample difference.
- **Raising a rate cap exposes constants fixed in samples.** When the FX rate cap went from 96 to 192 kHz, Tape's wow line still read at a fixed 256-sample offset, so the wow depth, which scales with the rate, ran past it and flat-topped at 96 and 192 kHz; the 192 kHz task had first claimed that no FX constant was rate-derived. When a unit's rate range grows, check every length fixed in samples (read offsets, ring sizes, guard margins, block-count constants) against the new top rate, and prove the unit at the capacity edges of that rate, not at defaults (`HighRateFXTests`).
- **A test must not clear process-wide test state.** Swift Testing runs suites in parallel in one process; a fixture-store test that called `removeAll()` on the shared written-keys set wiped another suite's keys mid-record, so `duplicateKeyInOneRecordRunThrows` failed about one run in several. Scope such state per test (per directory, under the lock) instead of resetting it globally.
- **Release builds GroovyDSP at `-Os`, which does not unroll small per-channel loops.** The PITCH delay kept its two channels' state in indexed arrays, so at `-Os` every sample stored and reloaded it on the feedback path (and a MIX-ramp ternary compiled to two discarded divides); the debug `-O2` build hid it. For a hot per-sample loop over channels, keep each channel's state in locals (an always-inline per-channel step) and profile the release build, not debug.
- **Squash-merging stacked branches conflicts.** Once the parent branch is squashed into `main`, the child's squash conflicts with it. Check that `main`'s tree equals the parent branch (`git diff HEAD <parent>` empty), then take the child's tree with `git read-tree -u --reset <child>` and commit, instead of `git merge --squash`.
