# Contributing to groovy.swift

Thanks for your interest in contributing. This document covers setup, workflow, and conventions.

**A note on names:** the app ships as **Polytope**, but the codebase is still **GroovyBox** (module, target, source folder, Xcode project, bundle id). Use "Polytope" in anything a user reads and "GroovyBox" in code. See the [Naming](README.md#naming) table in the README.

---

## Prerequisites

- macOS 14.0 or newer to **run** the app (deployment target).
- Xcode 26+ (Swift 6.3+) to **build** -- the macOS 26 SDK is required because `Sources/GroovyBox/Theme/Materials.swift` references `.glassEffect()` behind `if #available(macOS 26.0, *)`. The runtime fallback to `.regularMaterial` keeps macOS 14 / 15 users covered, but the symbol still needs to resolve at compile time, so older Xcode (which ships an older SDK) won't build.

No external dependencies. No Python, no pip, no venv.

---

## Setup

```bash
git clone https://codeberg.org/jongsma/groovy.swift.git
cd groovy.swift
swift build
swift test
```

---

## Branching Strategy

**main** -- stable, working code. Always builds and passes tests.

**feature/<name>** -- new features and larger changes. Branch from main, squash-merge back.

**fix/<name>** -- bug fixes. Branch from main, squash-merge back.

### Workflow

1. Create a branch from main: `git checkout -b feature/my-feature`
2. Make your changes, commit frequently
3. Run tests before pushing: `swift test`
4. Push your branch: `git push -u origin feature/my-feature`
5. When done, squash-merge to main for a clean history
6. Delete the feature branch after merge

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

---

## Project Structure

```
Sources/GroovyBox/
  Sequencer/         -- audio engine (lock-free callback, pattern state)
  RhythmGenerators/  -- pluggable rhythm algorithms (8 generators + protocol)
  Models/            -- constants
  Views/             -- SwiftUI views
    AlgorithmControls/ -- per-algorithm parameter views
  Theme/             -- colors and fonts
  DSP/               -- shared DSP primitives (filters, noise, saturation)
  SynthEngines/      -- pluggable synthesis engines
Tests/GroovyBoxTests/
```

---

## Architecture Notes

### Audio Thread

The sequencer runs as an `AVAudioSourceNode` callback on the audio thread. Code in `Sequencer/SequencerCallback.swift` must be:

- Lock-free (no mutexes, no semaphores)
- Allocation-free (no array creation, no string operations)
- No Python calls
- No Objective-C bridging

Pattern changes go through a double-buffer swap at step boundaries.

### Adding a New Rhythm Algorithm

1. Create a struct conforming to `RhythmGenerator` (and `Equatable`) in `RhythmGenerators/`
2. Add a case to `RhythmMode` enum in `RhythmGenerator.swift`
3. Add the `name`, `generate()`, and `==` cases to `RhythmMode`
4. For multi-stem generators, implement `generateMultiStem() -> MultiStemResult` and add to `multiStemResult()`
5. Create a controls view in `Views/AlgorithmControls/` (knobs, sliders, presets)
6. Add the controls view to `EditorPanel.algorithmControlsView` and the new mode to `EditorPanel.rhythmOptions` + `EditorPanel.rhythmModeId(_:)` (the twin RHYTHM/ENGINE pulldowns at the editor header).
7. Add tests -- compare output against known patterns

See the existing generators (e.g. `EuclideanGenerator.swift`) for the pattern.

### Adding a New Synth Engine

1. Create a struct conforming to `SynthEngine` in `SynthEngines/`
2. Implement `name`, `subtitle`, and `render(sampleCount:sampleRate:params:)` returning `[Float]`
3. Define `defaultParams` and `paramRanges` (keys must match)
4. For tonal engines: read `params["note_hz"]` for pitch (set by bass track per-step)
5. For discrete params (algorithm/waveform selectors): add `discreteParams` with labels
6. Prefix param keys with a short engine code (e.g. `wg_`, `pu_`, `st_`) for SoundEditor grouping
7. Add to `SynthEngines.all` and add the prefix to `SoundEditor.stageOrder`
8. Add tests verifying non-silent output and correct sample count

Engines are either **percussion** (unpitched) or **tonal** (respond to `note_hz`).
See `SYNTH_ENGINES.md` for current engine specs.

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

By contributing, you agree that your contributions will be licensed under the MIT License.
