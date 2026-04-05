# Contributing to groovy.swift

Thanks for your interest in contributing. This document covers setup, workflow, and conventions.

---

## Prerequisites

- macOS 14.0 or newer
- Xcode 16+ (Swift 6)
- Python 3.13 (for synth engine, until fully ported to Swift)

---

## Setup

```bash
git clone https://codeberg.org/jongsma/groovy.swift.git
cd groovy.swift

# Python venv for synth rendering
python3.13 -m venv venv
source venv/bin/activate
pip install numpy scipy soundfile

# Build and test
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
  RhythmGenerators/  -- pluggable rhythm algorithms
  Models/            -- constants
  Views/             -- SwiftUI views
  Theme/             -- colors and fonts
  Resources/python/  -- Python synth engines (temporary)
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

1. Create a struct conforming to `RhythmGenerator` in `RhythmGenerators/`
2. Add a case to `RhythmMode` enum
3. Wire it into the UI (track selector in EditorPanel)
4. Add tests -- Euclidean patterns in particular are easy to test against known sequences

See `RHYTHM_ALGORITHMS.md` for algorithm specs.

### Adding a New Synth Engine (future)

When the `SynthEngine` protocol is built:

1. Create a struct conforming to `SynthEngine`
2. Implement `render()` returning `[Float]`
3. Define parameters with ranges and defaults
4. Register in the engine registry
5. Add tests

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

Audio output testing is manual -- run `swift run` and listen.

---

## Code Style

- Follow existing patterns in the codebase
- Use `GroovyTheme.mono()` for fonts, theme colors for UI
- No force-unwraps except where guaranteed safe (e.g. AVAudioFormat)
- Prefer value types (structs) over classes for data
- Keep files focused -- one responsibility per file

---

## License

By contributing, you agree that your contributions will be licensed under the MIT License.
