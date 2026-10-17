# Pattern Undo, Copy/Paste and Clear Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Undo / Redo for pattern edits, copy / paste of a track's pattern and sound, and Clear Pattern, reached from one housekeeping button cluster and the Edit menu.

**Architecture:** A pure `PatternHistory` model stores "before" snapshots (`TrackPatternState` per touched track, pattern length, optional sound). `PatternView` reports every pattern edit through one hook before it mutates; `SequencerEngine` records it, owns the clipboard, and applies snapshots on undo / redo. A `PatternToolbar` view groups Undo / Redo, the pattern roll buttons and Copy / Paste / Clear; `GroovyBoxApp` replaces the Edit menu's undo and pasteboard groups and forwards to text fields.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing.

**Spec:** `docs/plans/2026-10-17-pattern-undo-copy-paste-design.md` (approved 2026-10-17).

## Global Constraints

- "Polytope" in user-facing strings, "GroovyBox" in code. No emojis.
- Every button in the cluster has a `.tooltip(...)` and a matching `.accessibilityLabel(...)` that say what it does and its key command; disabled buttons say why (spec "Hover text").
- Use `.tooltip(...)`, never raw `.help(...)`. Fonts via `GroovyTheme.mono()` / `.mono(...)`. Buttons `.buttonStyle(.bordered)`, `.controlSize(.small)` like `RollButtons`.
- Undo covers pattern state only (steps, velocities, notes, rhythm mode + settings, rotate offset, manual row, pattern length) plus the sound for a paste. Nothing else becomes undoable.
- History capacity 64, in memory, cleared when a pattern preset is opened.
- Clipboard in-app only. Paste copies engine + synth params, never FX, mix, name, colour, mute / solo, LFO bindings.
- Clear: Manual, steps off, velocities 1.0, notes "C2", manual row empty, offset 0, stems nil; engine, params, FX unchanged.
- Key commands: Undo Cmd+Z, Redo Shift+Cmd+Z, Copy Track Cmd+C, Paste Track Cmd+V, Clear Pattern Cmd+Delete. With a text view first responder these forward to it.
- Tests that check a published setup read `engine.streaming.lastSetups`; they never rebuild a setup by hand (CLAUDE.md Gotchas).
- Main-thread code only; the audio callback is not touched.
- `swift test` must stay green after every task (about 10 s).

## Review Focus

1. A brush stroke across several rows undoes in one step and restores every row it touched.
2. Undo after a paste that changed the engine restores the old engine, its params and republishes (the track sounds like before, LFO synth bindings resolve again).
3. Undo of an edit on a Drunk (unseeded) track restores the exact row, not a regenerated one.
4. Cmd+C / Cmd+V / Cmd+Z in the track-rename field act on the text, not the pattern.
5. Undo after a pattern-length shrink restores the steps, velocities and notes the shrink truncated.

---

### Task 1: Pattern history model

**Files:**
- Create: `Sources/GroovyBox/Models/TrackPatternState.swift`
- Create: `Sources/GroovyBox/Models/PatternHistory.swift`
- Test: `Tests/GroovyBoxTests/PatternHistoryTests.swift`

**Interfaces:**
- Produces:
  - `struct TrackPatternState: Equatable` { `mode: RhythmMode`, `offset: Int`, `steps: [Bool]`, `manualSteps: [Bool]`, `velocities: [Float]`, `notes: [String]` }.
  - `struct TrackSound: Equatable` { `engineName: String`, `params: [String: Double]` }.
  - `struct PatternHistoryEntry: Equatable` { `name: String`, `stepCount: Int`, `tracks: [String: TrackPatternState]`, `sounds: [String: TrackSound]` }.
  - `struct PatternEdit` { `name: String`, `tracks: [String]`, `coalesceKey: String?`, `includesSound: Bool` }.
  - `@Observable final class PatternHistory: @unchecked Sendable` with `static let capacity = 64`, `static let coalesceWindow: TimeInterval = 1.0`, `func shouldRecord(_ edit: PatternEdit, now: Date) -> Bool`, `func push(_ entry: PatternHistoryEntry, key: String?, now: Date)`, `func popUndo() -> PatternHistoryEntry?`, `func pushRedo(_:)`, `func popRedo() -> PatternHistoryEntry?`, `func pushUndoKeepingRedo(_:)`, `var canUndo: Bool`, `var canRedo: Bool`, `var undoName: String?`, `var redoName: String?`, `func clear()`.

Behaviour:
- `RhythmMode` must be `Equatable`; check it is (it is used in `PatternSnapshot: Equatable`, so it is).
- `shouldRecord` returns false only when `edit.coalesceKey` is non-nil, equals the key of the last push, the last push was within `coalesceWindow` of `now`, and nothing was undone or redone since that push. A stroke key (prefix `"stroke-"`) coalesces regardless of time.
- `push` appends to the undo stack, trims from the front to `capacity`, clears the redo stack and remembers `(key, now)` for coalescing.
- `popUndo` / `popRedo` reset the coalescing memory (an edit after an undo is always a new step).
- `pushUndoKeepingRedo` is what redo uses to put the inverse back on the undo stack without clearing redo.
- `clear()` empties both stacks and the coalescing memory.

- [ ] **Step 1: Write failing tests** in `PatternHistoryTests.swift` (Swift Testing, `@Suite("Pattern history")`): push then popUndo returns the entry; new push clears redo; capacity 64 keeps the newest 64; `undoName` / `redoName` follow the stacks; coalescing: same key within 0.5 s -> `shouldRecord` false, same key after 1.5 s -> true, different key -> true, after `popUndo` -> true, `"stroke-1"` after 10 s -> false, nil key -> always true; `clear()` empties everything.
- [ ] **Step 2: Run** `swift test --filter PatternHistoryTests`; expect compile failure.
- [ ] **Step 3: Implement** both files to the interfaces above. Doc comments in the repo's style (what and why, short).
- [ ] **Step 4: Run** `swift test --filter PatternHistoryTests`; expect pass. Then `swift test`; expect all green.
- [ ] **Step 5: Commit** `feat: pattern undo history model`.

---

### Task 2: Record every pattern edit; undo and redo

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Modify: `Sources/GroovyBox/Models/RollHistory.swift` (add `bumpPatternRevision(track:)`)
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift` (stroke id)
- Modify: `Sources/GroovyBox/ContentView.swift` (`openPreset` clears the pattern history)
- Test: `Tests/GroovyBoxTests/PatternUndoTests.swift`

**Interfaces:**
- Consumes: Task 1 types.
- Produces:
  - `PatternView.trackPattern(_ track: String) -> TrackPatternState?`
  - `PatternView.applyTrackPattern(_ track: String, _ state: TrackPatternState)`: writes every field exactly (no regeneration of `steps`), sets stems from `state.mode.multiStemResult()` padded and rotated by `state.offset` (as `regenerateSteps` does) or nil, sets `needsSwap`, calls `onDriftInputsChanged` when multi-stem status changed. Resizes arrays to the current `stepCount`.
  - `@ObservationIgnored var onWillEdit: ((PatternEdit) -> Void)?` on `PatternView`, and `func edit(_ e: PatternEdit, _ body: () -> Void)`: calls `onWillEdit` only at depth 0 (a depth counter, so nested mutators such as `applyBrush` -> `convertToManual` record once), then runs `body`.
  - `PatternView.strokeKey: String?` (set by the grid at stroke start, nil at end); brush edits use it as their coalesce key.
  - `SequencerEngine.patternHistory: PatternHistory`, `func undo()`, `func redo()`, `func recordEdit(_ e: PatternEdit)` (wired as `patternView.onWillEdit` in init), `func applyTrackSound(track: String, _ sound: TrackSound)`.

Edit names and keys (every pattern mutator in `PatternView` goes through `edit`):

| Mutator | Name | Tracks | Coalesce key |
|---|---|---|---|
| `toggleCell` | "Toggle Step" | track | nil |
| `applyBrush` (with `strokeKey`) | "Brush" | all tracks | `strokeKey` |
| `applyBrush` (no stroke) | "Toggle Step" | track | nil |
| `setStep` | "Edit Step" | track | `"step-<track>"` |
| `setVelocity` | "Edit Velocity" | track | `"velocity-<track>"` |
| `setNote` | "Edit Note" | track | `"pitch-<track>"` |
| `applyFill` | "Fill" | track | nil |
| `shiftManual` | "Shift" | track | nil |
| `convertToManual` | "Convert to Manual" | track | nil |
| `restorePattern` | "Randomise" (callers may pass a name) | track | nil |
| `setRhythmMode`, case changes | "Change Rhythm" | track | nil |
| `setRhythmMode`, same case | "Edit <mode display name>" | track | `"generator-<track>"` |
| `setPatternOffset` | "Rotate" | track | `"generator-<track>"` |
| `togglePhaseSource` | "Edit Phase Source" | track | nil |
| `setStepCount` | "Change Length" | all tracks | `"length"` |
| `clearTrack`, `clearAll` | "Clear" | track / all | nil |

`setNote` and `setStep` from `PitchEditor` share a key per track only if they fire as one action; to make the pitch editor's note-on (setNote then setStep) one step, `PitchEditor` wraps the pair in `patternView.edit(PatternEdit(name: "Edit Note", tracks: [track], coalesceKey: nil, includesSound: false)) { ... }`.

`recordEdit` (engine): if `patternHistory.shouldRecord(e, now: Date())`, push an entry with the current `stepCount`, `trackPattern` of each of `e.tracks`, and, when `e.includesSound`, `TrackSound(engineName:params:)` of each track.

`undo()`: pop; capture the inverse entry (same tracks / sounds, current state, same name); apply the popped entry (`setStepCount` first if it differs, then `applyTrackPattern` per track, then `applyTrackSound` per sound); push the inverse with `pushRedo`; bump `rollHistory` pattern revision of each touched track. `redo()` mirrors it with `popRedo` and `pushUndoKeepingRedo`. Applying must not record (set a flag that makes `recordEdit` ignore edits while applying).

`applyTrackSound`: resolve with `SynthEngines.named(sound.engineName)`; `patternView.setEngine`; `patternView.params[track] = engine.sanitisedParams(sound.params)`; then the existing post-switch work (`engineReplaced`: clear sound history, resolve synth slots, invalidate the setup).

Grid: in `SequencerGrid.brushChanged`, when a new stroke starts set `patternView.strokeKey = "stroke-\(UUID())"`; `resetStroke()` sets it to nil.

`ContentView.openPreset` calls `engine.patternHistory.clear()` next to `rollHistory.clearAll()`.

- [ ] **Step 1: Write failing tests** in `PatternUndoTests.swift`, on a real `SequencerEngine()` (as `RandomiseIntegrationTests` does). For each action: capture `trackPattern` of all tracks and `stepCount` before, act, check changed, `undo()`, check equal to before, `redo()`, check equal to after. Actions: toggleCell; a brush stroke over three rows (set `strokeKey`, several `applyBrush` calls, clear key) is ONE undo step; applyFill on a generated (Euclidean) track (restores the generator); shiftManual; rollPattern and stepBackPattern; setRhythmMode case change; three same-case `setRhythmMode` calls in a row are one step; setPatternOffset; setNote; togglePhaseSource; setStepCount 16 -> 8 restores truncated steps, velocities and notes; Drunk track edit restores the exact row. Also: undo after an edit clears nothing else (BPM, gain, params unchanged); a new edit after undo clears redo; the rhythm-controls revision bumps on undo; `openPreset` path clears history (test `patternHistory.clear()` call through a helper if `openPreset` is private: test the engine-level behaviour only).
- [ ] **Step 2: Run** `swift test --filter PatternUndoTests`; expect failures.
- [ ] **Step 3: Implement** as specified.
- [ ] **Step 4: Run** `swift test`; expect all green.
- [ ] **Step 5: Commit** `feat: undo and redo for pattern edits`.

---

### Task 3: Copy, paste and clear a track

**Files:**
- Create: `Sources/GroovyBox/Models/TrackClipboard.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, `Sources/GroovyBox/Sequencer/PatternView.swift`
- Test: `Tests/GroovyBoxTests/TrackCopyPasteTests.swift`

**Interfaces:**
- Consumes: Task 1 and 2 APIs.
- Produces:
  - `struct TrackClipboard: Equatable` { `pattern: TrackPatternState`, `sound: TrackSound` }.
  - `SequencerEngine.clipboard: TrackClipboard?` (observable), `func copyTrack(_ track: String)`, `func pasteTrack(_ track: String)`, `func clearPattern(_ track: String)`, `var canPaste: Bool`.
  - `PatternView.clearPattern(_ track: String)` (through `edit`, name "Clear Pattern").

Behaviour:
- `copyTrack`: clipboard = current pattern and sound of the track (value copy).
- `pasteTrack`: no-op if clipboard nil or track unknown. Record ONE edit `PatternEdit(name: "Paste Track", tracks: [track], coalesceKey: nil, includesSound: true)` via `recordEdit`, then, with recording suppressed, `applyTrackSound(track, clipboard.sound)` and `applyTrackPattern(track, clipboard.pattern)`; bump the rhythm-controls revision.
- `clearPattern` (PatternView): Manual, steps all false, velocities 1.0, notes "C2", manualSteps all false, offset 0, stems nil, `needsSwap`, drift callback if it was multi-stem. Engine and params untouched.

- [ ] **Step 1: Write failing tests:** paste of a Euclidean bass onto `perc` gives the same mode, generator settings, offset, steps, velocities, notes, engine name and params; a Polyrhythm paste has stems on the target; target FX (`patternView.trackFX`), gain, pan, panSpread, timbreDrift, displayName, customColor, muted, soloed unchanged; a synth LFO binding on the target re-resolves (`synthEngine` is the new engine's id); the target's published setup changed engine (`engine.streaming.lastSetups[idx].engine`, after `setupPublisher` is idle; see existing tests that wait with `waitUntilIdle`); undo after paste restores the old engine, params, pattern and the published setup; editing the source after copy does not change the clipboard; paste with an empty clipboard changes nothing and records nothing; clear on Manual, Euclidean and Polyrhythm tracks resets every listed field and keeps engine, params and FX; clear is undoable.
- [ ] **Step 2: Run** `swift test --filter TrackCopyPasteTests`; expect failures.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `swift test`; all green.
- [ ] **Step 5: Commit** `feat: copy, paste and clear a track's pattern`.

---

### Task 4: Housekeeping cluster and Edit menu

**Files:**
- Create: `Sources/GroovyBox/Views/PatternToolbar.swift`
- Modify: `Sources/GroovyBox/Views/RollButtons.swift` (Back icon `clock.arrow.circlepath`; Mutate / Randomise / Back tooltips per spec table)
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift` (replace the pattern `RollButtons` after `rhythmMenu` with `PatternToolbar`)
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift` (commands)
- Modify: `Sources/GroovyBox/ContentView.swift` (`.focusedSceneValue(\.selectedTrack, selectedTrack)`)
- Create: `Sources/GroovyBox/Views/PatternCommands.swift` (FocusedValues key, `Commands` struct, text-responder forwarding)
- Test: `Tests/GroovyBoxTests/PatternToolbarTests.swift`

**Interfaces:**
- Consumes: Task 2 and 3 engine API.
- Produces:
  - `struct PatternToolbar: View` (`engine`, `track`), three groups `[undo redo] [RollButtons(pattern)] [copy paste clear]`, 8 pt between groups, 4 pt inside.
  - `enum PatternToolbarText` with static funcs returning the tooltip text: `undo(name: String?)`, `redo(name: String?)`, `copy`, `paste(canPaste: Bool)`, `clear`, and the roll texts (`RollButtons` reads its tooltips from here so they are tested too). Exact strings from the spec "Hover text" table.
  - `struct PatternCommands: Commands` with `CommandGroup(replacing: .undoRedo)` (Undo <name> Cmd+Z, Redo <name> Shift+Cmd+Z) and `CommandGroup(replacing: .pasteboard)` (Cut, Copy Track Cmd+C, Paste Track Cmd+V, Clear Pattern Cmd+Delete, Select All Cmd+A). Each action first checks `NSApp.keyWindow?.firstResponder is NSText`; if so it forwards (`NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)`, `redo:`, `cut:`, `copy:`, `paste:`, `deleteToBeginningOfLine:`, `selectAll:`) and returns. Otherwise it acts on `engine` and the focused `selectedTrack` (track commands disabled when no main window is focused). Cut when not in a text field: disabled. Select All when not in a text field: disabled.
  - Register `.commands { PatternCommands(engine: engine) }` on the main `WindowGroup`.

- [ ] **Step 1: Write failing tests:** every `PatternToolbarText` string is non-empty and names its key command where the spec gives one; disabled variants explain why ("Nothing to undo", "copy a track first"); `undo(name: "Paste Track")` == "Undo Paste Track (Cmd+Z)"; text-responder detection helper (`PatternCommands.forwardsToText(firstResponder:)`) is true for an `NSTextView` and false for nil / a plain `NSView`.
- [ ] **Step 2: Run** `swift test --filter PatternToolbarTests`; expect failures.
- [ ] **Step 3: Implement.** Every button: `.buttonStyle(.bordered)`, `.controlSize(.small)`, `.tooltip(text)`, `.accessibilityLabel(text)`. Icons: undo `arrow.uturn.backward`, redo `arrow.uturn.forward`, copy `doc.on.doc`, paste `doc.on.clipboard`, clear `eraser`. Disabled tooltips still show (put `.tooltip` outside `.disabled`).
- [ ] **Step 4: Run** `swift test`; then `swift build`; then `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build CODE_SIGNING_ALLOWED=NO -quiet` (new files: run `xcodegen generate` first if the project does not glob the folder; check `project.yml`).
- [ ] **Step 5: Commit** `feat: pattern housekeeping cluster and Edit menu commands`.

---

### Task 5: Docs

**Files:** `README.md`, `TODO.md`, `docs/UI_GUIDELINES.md`, `docs/testing.md`, spec "Results" section.

- [ ] README: a short paragraph on Undo / Redo, Copy / Paste Track and Clear Pattern with their keys, in the feature list where pattern editing (brush, fills) is described.
- [ ] TODO: tick "Undo (Cmd+Z) for pattern edits" and "Copy/paste a track's pattern" plus its "Clear pattern" sub-item with "as built" notes; add follow-ups found during implementation.
- [ ] UI_GUIDELINES: the housekeeping-cluster convention (pattern actions live together after RHYTHM; every icon button has a tooltip and accessibility label naming its key command; disabled buttons explain why).
- [ ] testing.md: add the three new suites to the coverage map.
- [ ] Spec: append "Results" (what shipped, any deviations and rulings).
- [ ] Run `swift test`; commit `docs: pattern undo, copy/paste and clear`.
