# Contributing to Polytope

Thanks for your interest in contributing. This document covers setup, workflow, and conventions.

## Naming

**Polytope is the product. GroovyBox is the codebase.** "GroovyBox" was taken on the App Store, so the shipped app was renamed; *Polytope* -- Xenakis's term for "many places" -- suits a machine holding 14 synthesis engines and 8 rhythm generators better anyway. The code was deliberately not renamed. See [`docs/TESTFLIGHT.md`](docs/TESTFLIGHT.md) ("Why Polytope") for the naming rationale.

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

Rule of thumb: anything a user reads says **Polytope**; anything in code, build config, or on-disk storage says **GroovyBox**. Do not rename the session folder or the `.groovy` extension -- existing users' sessions and presets would stop loading.

---

## Prerequisites

- macOS 14.0 or newer to **run** the app (deployment target).
- Xcode 26+ (Swift 6.3+) to **build** -- the macOS 26 SDK is required because `Sources/GroovyBox/Theme/Materials.swift` references `.glassEffect()` behind `if #available(macOS 26.0, *)`. The runtime fallback to `.regularMaterial` keeps macOS 14 / 15 users covered, but the symbol still needs to resolve at compile time, so older Xcode (which ships an older SDK) won't build.

A C++20 toolchain is needed for the `GroovyDSP` render core; the Xcode command line tools that come with Xcode 26+ include it. Nothing extra to install.

No external dependencies. No Python, no pip, no venv.

---

## Setup

```bash
git clone https://github.com/jongsma/polytope.git
cd polytope
swift build
swift test
```

---

## Branching Strategy

**main** -- stable, working code. Always builds and passes tests.

**feat/<name>** -- new features and larger changes. Branch from main, squash-merge back.

**fix/<name>** -- bug fixes. Branch from main, squash-merge back.

### Workflow

1. For a new feature, get the spec and plan approved first (see [Design Workflow](#design-workflow-spec-plan-implement) below)
2. Create a branch from main: `git checkout -b feat/my-feature`. If you do not have push access, fork the repository on GitHub and branch in your fork
3. Make your changes, commit frequently
4. Run tests before pushing: `swift test`
5. Push your branch: `git push -u origin feat/my-feature` (to your fork, if you work from one), then open a pull request on GitHub. GitHub is the primary repository; the Codeberg copy is a read-only mirror and takes no pull requests
6. When done, squash-merge to main for a clean history
7. Delete the feature branch after merge

### Commit Messages

Use conventional commit prefixes:

```
feat:     new feature
fix:      bug fix
refactor: code restructure without behavior change
style:    UI/visual changes only
docs:     documentation changes
chore:    maintenance (gitignore, dependencies, cleanup)
test:     test additions or fixes
```

Keep the first line under 70 characters. Add detail in the body if needed.

### Outside contributions

Every push to `main` and every pull request is built and tested by CI on a GitHub machine (`.github/workflows/ci.yml`; what it runs is in [docs/testing.md](docs/testing.md#ci)). Runs for pull requests from outside contributors wait until a maintainer approves them.

CI fails on compiler warnings, so build without them before you open a pull request (flags in [docs/testing.md](docs/testing.md#warnings-are-errors)). A green check means the tests pass. It does not mean the code is safe. A maintainer reads the diff on GitHub before checking a pull request out, building it or merging it, and takes extra care with `Package.swift`, `project.yml`, the Xcode project, `.github/`, `scripts/`, `.claude/` and `CLAUDE.md`, because those can run code or steer tools on the maintainer's machine. Changes there are welcome; expect questions about them.

---

## Design Workflow: Spec, Plan, Implement

Every new feature goes through the same three gates: a written **spec**, then a written **implementation plan**, then the code. Each gate needs approval before the next one starts. The spec settles *what* we build and why; the plan settles *how*, task by task; the code follows the plan. This keeps decisions reviewable before they are expensive to change, and leaves a record of why the code looks the way it does.

### When it is required

Pick the lightest path that fits. When in doubt, take the heavier one.

| Kind of change | Examples | What you write |
|---|---|---|
| **Feature** (required: spec + plan) | A new synth engine, rhythm algorithm or effect; anything touching the audio callback, `SequencerEngine`, the save format (`.groovy`, `.groovysound`, session) or persistence; a new UI surface or convention; anything spanning several subsystems or more than a few files | `docs/plans/YYYY-MM-DD-<topic>-design.md`, then `docs/plans/YYYY-MM-DD-<topic>-plan.md` |
| **Bounded change** (short design, no docs) | A one-file fix with a known cause, a new knob on an existing engine, a tooltip or copy change, a small refactor | A few sentences of design in the issue or PR description, agreed before you code |
| **Spike** (findings only) | "Can we render voices in real time?", "Is X fast enough?" | `docs/plans/YYYY-MM-DD-<topic>-spike.md` with the question, what you measured and a recommendation. Spike code is throwaway and is not merged. |

A bounded change that turns out bigger than expected (new state, a second subsystem, a format change) moves up to the feature path. Stop and write the spec; do not finish it as a bounded change.

All of these docs live in `docs/plans/` -- not in `docs/` root and not in a subfolder. Use the date you start the design in the file name; the plan keeps the spec's date and topic so they sort together.

### 1. Spec (`-design.md`)

Write the spec after the idea is understood (questions answered, two or three approaches weighed) and before any code. It covers:

- **Header:** date, `Status:` line (`draft`, `approved YYYY-MM-DD`, `implemented YYYY-MM-DD (plan: ...)`), source (the request, issue or tester feedback it answers), and related earlier docs.
- **Goal:** what the user can do afterwards, in a sentence or two, and what success looks like.
- **Decisions:** a table of the questions settled while designing and the answer to each.
- **Design:** model, audio path, UI and persistence -- whatever the feature touches. Name the files and types involved. Call out audio-thread rules, backwards compatibility of saved files, and the naming rules (Polytope for users, GroovyBox in code).
- **Testing:** what the tests prove and what has to be checked by ear or by hand.
- **Out of scope:** what this deliberately does not do.

Get the spec reviewed and approved, then set its `Status:` to approved. Write no plan until it is.

### 2. Implementation plan (`-plan.md`)

The plan turns the approved spec into tasks someone with no context could execute. It starts with:

- **Goal, architecture, tech stack** and a link to the spec.
- **Global constraints:** the project-wide rules every task must obey, copied with exact values (audio-thread rules, compatibility guarantees, naming, commit format).
- **Rulings:** any place the plan deliberately deviates from or sharpens the spec, with the reason. These go back into the spec when the work lands.
- **Review focus:** the inputs or failure modes most likely to hurt a user that the spec does not spell out, each pinned to a test in the task that owns the code.

Then the tasks. Each task is the smallest unit worth its own review and ends in something testable on its own:

- **Files:** exact paths to create, modify and test.
- **Interfaces:** what it consumes from earlier tasks and produces for later ones (names, signatures, types).
- **Steps:** write the failing test (with the actual test code), run it and see it fail, implement (with the actual code), run it and see it pass, commit. No "TBD", no "add error handling", no "similar to Task 3".

Self-review the plan against the spec before handing it over: every spec requirement maps to a task, names and signatures agree across tasks, nothing is a placeholder. Get the plan approved before writing code.

### 3. Implementation

- Work on a `feat/<topic>` branch from `main`, one task at a time, in plan order, test first.
- **Review every task before starting the next:** does it match the task (nothing missing, nothing extra), and is it well built? Fix what the review finds, then re-review the fix.
- Review the whole branch once all tasks are done, before merging.
- If implementation shows the plan is wrong, record the decision (what you changed and why) instead of silently diverging; it goes into the spec's rulings at the end.
- Audio changes are checked by ear as well as by tests: `swift run` and listen to what the plan's manual checks list.

AI-assisted work (for example with Claude Code) follows the same gates: the spec and plan are approved by a human before code is written, and each task is implemented and reviewed separately.

### 4. Finishing

Before merging, in the same branch:

- Update the docs the feature touches: `README.md` (only when what it says changes), `TASKS.md` (tick the item; `Closes #N` in the commit for the issue it finishes; any gaps found go to the maintainer as new issues), the engine references in `docs/engines/` for DSP changes, and `docs/UI_GUIDELINES.md` for new UI conventions.
- Set the spec's `Status:` to `implemented YYYY-MM-DD (plan: docs/plans/...)` and copy any rulings made along the way into it.
- Run `swift test`, then squash-merge to `main`.

---

## Project Structure

A folder map; files come and go, folders rarely do. The code keeps the old name GroovyBox (see [Naming](#naming)).

```
polytope/
├── Package.swift               SwiftPM package: the dev, test and CI path (`swift build`, `swift test`)
├── project.yml                 xcodegen spec for the Xcode app target (TestFlight archives)
├── GroovyBox.xcodeproj/        generated from project.yml, committed
├── GroovyBox.entitlements      App Sandbox, user-selected files, Music folder
├── Assets.xcassets/            app icon
├── CMakeLists.txt              CLion project for the C++ core (IDE only, not part of any build)
├── Sources/
│   ├── GroovyDSP/              C++20 real-time core, plain C API in include/GroovyDSP.h
│   │                           EngineTable (engines and slots), VoicePool / Voices (streaming
│   │                           voices), one <Engine>.cpp per engine (FM.cpp holds both FM
│   │                           engines), Filter / Ladder / Scream, PitchShift, Envelope, Recorder,
│   │                           shared DSPCore.h; track FX: TrackFX (the lanes and pass 3),
│   │                           SendGate, Delay* (Delay, DelayCore, BBD, Euclidean, PerBand,
│   │                           Waveguide), Reverb* (Reverb, Diffusion, FDN, Granular, Modal,
│   │                           Plate, Spring); master bus: Master (the bus and pass 4),
│   │                           MasterCompressor / Tape / Transformer / Valve / Console /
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
│       ├── Resources/          app icon image and the NOTICE bundled with the app
│       ├── Theme/              theme tokens, typography, palettes, materials, tooltips
│       └── Views/              SwiftUI: toolbar, grid, track rows, editor panel, sound and pitch editors
│           ├── AlgorithmControls/   one control view per rhythm generator, plus Manual
│           ├── FX/                  track and master FX panel sections
│           ├── Mixer/               the mixer column on the grid rows (Cmd+Shift+M shows or hides it)
│           ├── Routing/             LFO Routing window: LFOs, envelopes, bindings (Cmd+Shift+L)
│           └── Manual/              manual window and the "?" help buttons
├── Tests/
│   ├── GroovyBoxTests/         the test suite (Swift Testing, ~310 files) and Fixtures/ (stored C++ FX
│   │                           renders); map in docs/testing.md
│   └── GroovyBoxBench/         release-only CPU benchmark (GROOVY_BENCH=1)
├── docs/
│   ├── architecture.md         the as-built tour of the render path and the C++ units
│   ├── engines/                as-built references: engines, rhythms, track FX, filters, delays,
│   │                           reverbs, master bus, modulation
│   ├── plans/                  dated design, plan and research documents
│   ├── testing.md, UI_GUIDELINES.md, TESTFLIGHT.md, loops.md, DONE.md
├── .github/workflows/          CI (ci.yml): build, tests, app build, project and emoji
│                               checks; weekly sanitizers (sanitizers.yml)
├── scripts/ci/                 the CI checks and the sanitizer run as scripts, runnable locally
├── scripts/roadmap.sh          writes ROADMAP.md from the open GitHub issues
├── .claude/                    the build loop: loop.md, skills/ (next-item, spec-item,
│                               groovy-verify, babysit, gotcha-sweep), state/ (batch report)
├── CLAUDE.md                   guidance for Claude Code: architecture, rules, gotchas
├── CONTRIBUTING.md, README.md, LICENSE, NOTICE
├── ROADMAP.md, TASKS.md         the issues copied for Codeberg; the loop queue
```

---

## Architecture Notes

### Audio Thread

The sequencer runs as an `AVAudioSourceNode` callback on the audio thread. Code in `Sequencer/SequencerCallback.swift` must be:

- Lock-free (no mutexes, no semaphores)
- Allocation-free (no array creation, no string operations)
- No Objective-C bridging

Pattern changes go through a triple buffer (`PatternHandoff` on `TripleBuffer`), adopted at step boundaries.

### Adding a New Rhythm Algorithm

A new algorithm or engine is a feature: write and get approval for its spec and plan first (see [Design Workflow](#design-workflow-spec-plan-implement)). The steps below are what the plan's tasks will cover.

1. Create a struct conforming to `RhythmGenerator` (and `Equatable`) in `RhythmGenerators/`
2. Add a case to `RhythmMode` enum in `RhythmGenerator.swift`
3. Add the `name`, `generate()`, and `==` cases to `RhythmMode`
4. For multi-stem generators, implement `generateMultiStem() -> MultiStemResult` and add to `multiStemResult()`
5. Create a controls view in `Views/AlgorithmControls/` (knobs, sliders, presets)
6. Add the controls view to `EditorPanel.algorithmControlsView` and the new mode to `EditorPanel.rhythmOptions` + `EditorPanel.rhythmModeId(_:)` (the twin RHYTHM/ENGINE pulldowns at the editor header).
7. Add tests -- compare output against known patterns

See the existing generators (e.g. `EuclideanGenerator.swift`) for the pattern.

### Adding a New Synth Engine

A new algorithm or engine is a feature: write and get approval for its spec and plan first (see [Design Workflow](#design-workflow-spec-plan-implement)). The steps below are what the plan's tasks will cover.

1. Create a struct conforming to `SynthEngine` in `SynthEngines/`
2. Implement `name`, `subtitle`, and `render(sampleCount:sampleRate:params:)` returning `[Float]`
3. Define `defaultParams` and `paramRanges` (keys must match)
4. For tonal engines: read `params["note_hz"]` for pitch (set by bass track per-step)
5. For discrete params (algorithm/waveform selectors): add `discreteParams` with labels
6. Prefix param keys with a short engine code (e.g. `wg_`, `pu_`, `st_`) for SoundEditor grouping
7. Add to `SynthEngines.all` and add the prefix to `SoundEditor.stageOrder`
8. Add tests verifying non-silent output and correct sample count

**Streamed engines (C++).** Every engine is rendered live by `Sources/GroovyDSP/`; the Swift engine stays as the seeded reference the fidelity tests compare against. A new engine must stream: an engine with `streamKind == 0` is silent. To stream an engine, in addition to the steps above:

1. Port the render loop to C++ in `Sources/GroovyDSP/` as a per-voice streaming class. Parameters are a plain struct: one float per continuous param (in the engine's slot order), one int per discrete param. Every audio-thread function is `GDSP_NONBLOCKING` (repeat the marker on out-of-line definitions); the build fails on any call that could block.
2. Register the engine in `Engines.cpp` and the voice pool, and add its enum value to `GroovyDSP.h`.
3. Set `streamKind` on the Swift engine and add its slot keys to `StreamedEngines` so `gdspParams`, calibration (`setup`) and LFO "Sound" targets resolve.
4. Calibrate: gain is `1 / pre-saturation peak` per note, fixed per voice, applied before saturation.
5. Add a fidelity test against the Swift `render` (deterministic cases to -60 dB RMS, noise cases by envelope and peak), plus the no-allocation and no-click sweep checks.
6. Re-run the release benchmark and record the numbers in the batch's spec.

Engines are either **percussion** (unpitched) or **tonal** (respond to `note_hz`).
See `docs/engines/SYNTH_ENGINES.md` for current engine specs.

### Adding or Changing an Effect

Track FX, delays, reverbs, the send gate and the master stages exist only in C++ (`Sources/GroovyDSP/`); there is no Swift copy to keep in step. Their sound is pinned by stored renders in `Tests/GroovyBoxTests/Fixtures/` (`docs/testing.md`, "Stored C++ fixtures").

- **A new effect or type:** write the C++ unit (wired into the lane or the master bus as its siblings are; Swift only maps params and publishes), add the knob table rows and their `ModTarget` pins, and add fixture cases in the family's suite (for example `DelayFixtureTests`) that call `Fixture.expect`. Record the new cases with `GROOVY_RECORD_FIXTURES=1 GROOVY_FIXTURE_REASON="<new effect>" swift test --filter <the suite>`, then run the suite again without the variables. A new key is stored with its reason and no `movedDB` (it has nothing to move from); `FixtureBudgetTests.everyEntryIsProvenOrExplained` accepts it on the reason.
- **A deliberate sound change**, in this order: dump with the old code first (`GROOVY_FIXTURE_DUMP=$S/before swift test --filter <the suite>`, `$S` a scratch directory, never under `Tests/`), change the C++, dump again (`GROOVY_FIXTURE_DUMP=$S/after ...`), and compare the two (`GROOVY_FIXTURE_COMPARE=$S/before:$S/after swift test --filter FixtureCompareTests/compareDumps`: the full-render difference per key, and per family the count, the largest difference and every key above -60 dB). Then re-record with a reason: `GROOVY_RECORD_FIXTURES=1 GROOVY_FIXTURE_REASON="<why>" swift test --filter <the suite>`. Only the moved cases are written, each with the reason and its `movedDB`. `movedDB` is a lower bound (it sees the captured points only); the -60 dB hand-check decision comes from the compare. In the commit, per family: the number of re-recorded keys, the largest `movedDB`, the largest full-render difference, and every key above -60 dB by name (those go on the hand-check list). Then re-pin the whole-app export hashes the change moved (`docs/testing.md`, "Identity guards"). A change that also moves the release build re-records the `release-*` families in the release run (`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ReleaseFidelity`).
- **A change that must not move the sound** (refactor, optimisation): the fixtures must pass untouched, and the release check (`--filter "StreamingBenchmark|ReleaseFidelity"`) must print every `RELEASE FIXTURE` line at or below -120 dB.
- **No libm in any FX file.** Every GroovyDSP file that is not an engine voice (filter, track FX, envelopes, delays, Pitch-Shift, reverbs, send gate, master) calls `PortableMath.h` (float), `PortableMathD.h` (double forms) or `PortableTanh.h`, never libm (`sin`, `cos`, `tan`, `tanh`, `exp`, `exp2`, `log`, `log1p`, `log10`, `pow`, `atan2` and the rest, in any spelling), so every platform renders the same bits; only IEEE-exact calls (`sqrt`, `floor`, `ceil`, `fabs`, `fmin`, `fmax`, `round`, `trunc`, `fmod`, `copysign`, `lround`, `lrint`, `nearbyint`) are allowed, and `<complex>`, Accelerate, vDSP and vForce are banned. `PortableMathTests.noDarwinLibmAtPortableSites` reads every non-voice file from the directory (the voice list is `PortableMathTests.voiceFiles`), so a new file is pinned by default. A call whose arguments are all constants becomes a bit-pattern literal of today's Darwin value, marked `// portable-literal: <name>` on the line before it, with a `static_assert` on the argument's bits and a row in `PortableLiteralTests` (the literal is the authority). An exemption is only for a per-sample site that stays over the CPU budget after one attempt to make it cheaper, recorded in `PortableMathTests.exemptions` by exact text, count and a reason with its measured cost; today there are four (the filter's FREQ-ramp prewarp, the ladder's `ladderTanhXdX`, Granular's grain window, Plate's MOD sine) and the voice-curve test seam.
- **A master stage recovers from a non-finite input.** Its reset clears every recursive state, and at the end of its block the stage checks its input-facing recursive states (`allFinite` / `biquadFinite`, `Master.h`) and runs that reset when one is non-finite. A new state goes into both, and the stage into `MasterNaNRecoveryTests`.
- **Block ramps use `delay::Ramp`** (`DelayCore.h`): each value computed from the ramp's start (`rampAt`), landing exactly on the target. Never accumulate `value += step` over a block.
- Update the effect's reference doc under `docs/engines/`.

---

## Testing

```bash
swift test                              # run all tests
swift test --filter SequencerPatternTests  # run one suite
```

Write tests for:
- Data structures and pattern manipulation
- Rhythm algorithm output (compare against known patterns)
- Engine API (state changes, not audio output)

Audio output testing is manual -- run `swift run` and listen. If the output sounds like Vogon poetry, something has gone terribly wrong.

---

## Code Style

- Follow existing patterns in the codebase
- For UI, follow `docs/UI_GUIDELINES.md` -- it is the authoritative reference for colour tokens, theming, control patterns, spacing, and accessibility. When your change establishes a new UI convention, update that doc in the same PR.
- No force-unwraps except where guaranteed safe (e.g. AVAudioFormat)
- Prefer value types (structs) over classes for data
- Keep files focused -- one responsibility per file

---

## Adding a new theme variant

1. Add a case to `ThemeVariant` in `Sources/GroovyBox/Theme/Theme.swift` and fill in its `displayName`.
2. Add a branch to `ThemeVariant.makeTheme()` returning a `Theme` with the palette (accent, destructive, and six track colours).
3. Add a test row in `Tests/GroovyBoxTests/ThemeTests.swift` with `#expect` calls on the canonical hex values, following the existing Mocha / Latte examples.
4. The Preferences window's theme picker (`Cmd+,` -> General) lists variants via `ThemeVariant.allCases`, so no UI plumbing is needed.

Palette choices for new themes: theme only overrides accent and track colours. Chrome stays OS-driven. Keep track-colour contrast within WCAG AA against both light and dark `controlBackgroundColor`.

---

## Tooltips

Every new interactive control (`Button`, `Menu`, `KnobView` call site,
`Toggle`, custom press-able view, etc.) MUST attach a `.tooltip(...)`
modifier with a brief, mac-HIG-style description.

- Use `.tooltip(...)`, NOT `.help(...)` -- the custom modifier honours
  the user's `Preferences.tooltipsEnabled` toggle.
- Style: terse, ~50-80 chars typical, 120 max. Format: "What it does
  (units / range hint)". Include the keyboard shortcut for toolbar
  items, e.g. `"Save preset (⌘S)"`.
- Engine knobs get their tooltip automatically from the engine's
  `paramHelp` dictionary -- when adding a new engine param, add an
  entry to `paramHelp` alongside `defaultParams`.

PR checklist:
- [ ] Every new interactive control has a `.tooltip(...)`.
- [ ] Every new engine param has a `paramHelp` entry.

---

## License

By contributing, you agree that your contributions are licensed under the GNU General Public License v3 (see `LICENSE`), and that the copyright holders may also distribute them as part of Polytope on the Mac App Store and TestFlight.
