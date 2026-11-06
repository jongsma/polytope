# Batch Feedback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Four changes the user asked for after testing the batch: new steps start at velocity 100, Shift-drag moves every held step's velocity by the same amount, the manual sidebar lists each chapter's sections as subchapters, and the "?" buttons are bigger and framed.

**Architecture:** All UI-thread work. A `Velocity.defaultStored` constant replaces the `1.0` writes for new steps and fresh rows; file loading keeps its `1.0` padding, so old sessions are untouched. Shift-drag is a new phase of the pure `StepGesture` model plus one `PatternView` method that offsets the held steps from a snapshot taken at drag start. Subchapters come from a line scan of each page's level-2 headings (`ManualSection`), with a derived scroll id for headings that have no `{#anchor}`; `ManualNavigator` gains `select(_:)` and the expanded set.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing. No C++ or audio-thread change.

**Spec:** `docs/plans/2026-11-03-batch-feedback-design.md`

## Global Constraints

- Default velocity is "the stored value 100/127" (`Float(100) / 127`), for steps switched on by click, brush, fill, the row transforms, steps a generator creates, and new or cleared tracks (including `SequencerPattern()` and Clear).
- "Sessions and presets saved before this change keep their stored velocities and sound exactly as before." (Velocities are always saved and `GroovyPreset` decode requires them, so there is no "file without velocities" case to handle.)
- Shift-drag: "relative: 80 and 110 become 90 and 120, clamped to 1..127 per step"; "One drag is one undo step"; "Shift-drag starts only on a held step and only while Shift is down"; "Vertical scale as the single-step drag (about 1 unit per point)". The VELOCITY knob stays.
- Plain click, brush and the single-step hold-and-drag keep working as they do now. Nothing new on the audio thread.
- Manual: "chapters start collapsed except the one showing"; disclosure list; clicking a subchapter opens its page at that section; search and the "?" buttons keep working.
- "?" buttons: larger, framed in the style of the editor's tab buttons; still one per surface.
- `VelocityIdentityTests` is never edited or re-recorded. No emojis. Commit prefix `feat:` (docs task `docs:`). A new file under `Sources/` needs `xcodegen generate` and the regenerated `GroovyBox.xcodeproj` committed (this plan adds none; test files are SwiftPM-only).
- The plan file itself is not committed.

## Rulings

- Ruling: generators write no velocities; a generated hit plays the stored velocity of its step, which is 100/127 on any new or cleared track (the array default) — writing 100 on every off-to-on step in `regenerateSteps` would wipe edited velocities on Randomise / Rotate / Back (`randomiseRotateBackKeepsVelocitiesOnHits` pins that they follow their hits) — cost if wrong: in an old session (stored 1.0 everywhere) a generator's new hits play at 127, not 100.
- Ruling: loaded-file padding stays 1.0 (`loadPreset` both `resized(..., default: 1.0)` calls, `applyTrackPattern`'s pad, `GroovyPreset` decode) — the spec keeps old files exactly — cost if wrong: off steps past an old file's saved length switch on via a generator at 127 instead of 100.
- Ruling (plan review 1): `clearTrack` (the Clear button) also writes `Velocity.defaultStored` to every step's velocity, as `clearRow` (Clear Pattern, Clear All, New Pattern) does — the spec says cleared tracks start at 100, and a generator later run on a cleared row must not read old velocities — cost if wrong: Clear loses edited velocities, which undo restores.
- Ruling (plan review 2): `newStepsStartAtDefault` spells out each of click, brush, fill and invert as code that first stores 40 units on the step and switches it off, so the test proves the write, not the fresh-array default; a generator case on a row with edited velocities expects them preserved — cost if wrong: a test that passes without the change.
- Ruling (plan review 3): `offsetVelocity` compares each target's new value against the current stored value (not the snapshot) to decide what changed, so dragging back to delta 0 writes the originals again — cost if wrong: a drag back to its start leaves the steps at the last offset.
- Ruling (plan review 4): `selectedRowID` returns `sectionID` only when `section(sectionID)?.pageID == pageID`, else `pageID`; clicking the already-selected subchapter row again does not re-scroll (the List does not call the selection setter for an unchanged row); only `open()` (a "?" button or a link) re-scrolls to the same section — cost if wrong: a user must pick another row and come back to re-scroll.
- Ruling (plan review 5): the `DisclosureGroup` is tagged with the page id as well as its label row, so selecting the chapter row works whichever view the List treats as the row; the subchapter look and chapter-row selection go on the hand check — cost if wrong: a chapter row that cannot be selected, caught by hand.
- Ruling (plan review 6): no "file without velocities" path: `GroovyPreset` decode (`GroovyPreset.swift:234`) requires `velocities` and every save writes them, so the plan makes no claim about such files — cost if wrong: none; such a file fails to decode today and still does.
- Ruling: the VELOCITY knob's double-click reset stays at 127 — not in the spec, no scope creep — cost if wrong: a one-line change later.
- Ruling: guard hashes do not move: `CleanupRenderIdentityTests.guardPattern()` sets an explicit velocity on every on step, `BackgroundExportTests` renders that same pattern, `TrackLengthIdentityTests` and `VelocityIdentityTests.oldSessionFullVelocityMix` load full-length velocity arrays from JSON through `loadPreset` (unchanged), and the other `VelocityIdentityTests` force 1.0 — if any guard moves, stop and find the leak; never re-record — cost if wrong: a re-record would hide an old-session sound change.
- Ruling: Shift-press on a step that is held no longer toggles at press; it waits: release without moving beyond `moveTolerance` lets it go (as today, at release), a move beyond it starts the group drag — the drag must start on a held step without first un-holding it — cost if wrong: un-hold happens on mouse-up instead of mouse-down, not noticeable.
- Ruling: Shift-press on an on step that is not held toggles it held at press, exactly as today, and ignores the rest of that gesture ("a Shift-drag that starts elsewhere does nothing new") — cost if wrong: the user must Shift-click first, then Shift-drag.
- Ruling: the group drag offsets from a snapshot of the held steps' units taken at drag start (`delta` from the engage point, not cumulative), so dragging past the clamp and back restores the original spread — cost if wrong: none; cumulative clamping would flatten the spread.
- Ruling: Shift is read only at press; the drag runs until mouse-up even if Shift is let go — matches how the grid reads modifiers today (`NSEvent.modifierFlags` at press) — cost if wrong: a user who releases Shift mid-drag keeps dragging the group.
- Ruling: the group drag reuses `.endVelocity` for its end and adds no new readout; held steps already show their values — cost if wrong: none.
- Ruling: subchapters are level-2 headings only (level-3 "How it works" / "What the knobs do" repeat under every engine and would triple the list) — cost if wrong: a later change adds level 3.
- Ruling: a level-2 heading without `{#anchor}` gets the scroll id `"<pageID>--<n>"` (`n` = 1-based ordinal among the page's level-2 headings); explicit anchors are used as they are — adding 98 hand anchors would churn every page — cost if wrong: derived ids change when a heading is inserted above, harmless as nothing stores them.
- Ruling: selecting or opening a page expands it; other chapters keep whatever state the user gave them (no auto-collapse) — cost if wrong: the list grows longer during a session.
- Ruling: section titles are the heading text as written; a test asserts no level-2 heading holds inline markup, so no `ManualMarkdown.inline` runs at page init (keeps `chapterTitlesDoNotParse` true) — cost if wrong: a future marked-up heading fails that test and needs a strip.
- Ruling: the "?" frame copies the inactive tab button exactly (`.mono(.subheadline, weight: .bold)`, 12 pt horizontal / 8 pt vertical padding, `RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08))`, secondary foreground) on all five surfaces — cost if wrong: a styling tweak judged by hand.

## Review Focus

- Shift-drag that starts on an on step that is not held: must hold it at press and change no velocity (test `shiftDragFromUnheldStepOnlyHolds`, Task 2).
- Group drag where a held step was switched off mid-gesture (another device or undo): skipped, no crash (test `offsetSkipsStepsThatNoLongerPlay`, Task 2).
- Plain single-step hold-and-drag on a held step without Shift still edits that one step only (test `plainHoldOnHeldStepEditsOneStep`, Task 2).
- An old session loaded and then edited by click: stored velocities elsewhere stay 1.0, the new step is 100 (test `oldSessionKeepsStoredVelocities`, Task 1).
- Opening a "?" anchor whose section is a subchapter selects that subchapter row and expands its chapter; a search result selection clears the subchapter (tests `openSectionSelectsSubchapter`, `selectPageClearsSection`, Task 3).

---

### Task 1: Default velocity 100

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/Velocity.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift:55`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (`setStep` ~585, `applyBrush` ~621 and ~632, `writeRow` ~843, `clearRow` ~523, `clearTrack` (also resets every velocity to `Velocity.defaultStored`), and the doc comments that say "full velocity" for new steps: ~499, ~584, ~620, ~741, ~777, ~814, ~837)
- Test: `Tests/GroovyBoxTests/VelocityEditTests.swift` (new tests), and the existing pins listed in Step 5

**Interfaces:**
- Produces: `Velocity.defaultUnits: Int` (= 100), `Velocity.defaultStored: Float` (= `Velocity.stored(units: 100)`, i.e. `Float(100) / 127`).

- [ ] **Step 1: Write the failing tests** in `VelocityEditTests.swift` (use the file's `makeEngine`, `track`, `manualRow` helpers):

```swift
@Test func newStepsStartAtDefault() throws {
    let engine = makeEngine(); let pv = engine.patternView
    let d = Velocity.defaultStored
    #expect(d == Float(100) / 127)
    // new track
    #expect(SequencerPattern().tracks.allSatisfy { $0.velocities.allSatisfy { $0 == d } })
    // click
    pv.toggleCell(track: "kick", step: 2); #expect(track(pv, "kick").velocities[2] == d)
    // brush
    pv.strokeKey = "stroke-T"; pv.applyBrush(track: "snare", step: 5, active: true); pv.strokeKey = nil
    #expect(track(pv, "snare").velocities[5] == d)
    // fill
    pv.applyFill(track: "hihat", .eighths)   // use an existing StepFill case
    let hat = track(pv, "hihat")
    #expect(hat.steps.indices.filter { hat.steps[$0] }.allSatisfy { hat.velocities[$0] == d })
    // invert, invert onto
    pv.invertManual(track: "openhat")
    #expect(track(pv, "openhat").velocities[0] == d)
    pv.invertManual(track: "kick", onto: "clap")
    #expect(track(pv, "clap").velocities[0] == d)
    // generator on a fresh track
    pv.setRhythmMode(track: "bass", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
    let bass = track(pv, "bass")
    #expect(bass.steps.contains(true))
    #expect(bass.steps.indices.filter { bass.steps[$0] }.allSatisfy { bass.velocities[$0] == d })
}

/// Store 40 units on `step`, then switch it off, so a path that leaves the
/// old value behind fails.
private func primeOff(_ pv: PatternView, _ name: String, _ step: Int) {
    pv.setStep(track: name, step: step, active: true)
    pv.setVelocity(track: name, steps: [step], units: 40, gestureKey: nil)
    pv.setStep(track: name, step: step, active: false)
    #expect(track(pv, name).velocities[step] == Velocity.stored(units: 40))
}

@Test func newStepOverwritesOldVelocity() {
    let engine = makeEngine(); let pv = engine.patternView
    let d = Velocity.defaultStored
    // click
    primeOff(pv, "kick", 2)
    pv.toggleCell(track: "kick", step: 2)
    #expect(track(pv, "kick").velocities[2] == d)
    // brush
    primeOff(pv, "snare", 5)
    pv.strokeKey = "stroke-T"; pv.applyBrush(track: "snare", step: 5, active: true); pv.strokeKey = nil
    #expect(track(pv, "snare").velocities[5] == d)
    // fill (.eighths switches step 0 on)
    primeOff(pv, "hihat", 0)
    pv.applyFill(track: "hihat", .eighths)
    #expect(track(pv, "hihat").velocities[0] == d)
    // invert (empty row: step 0 turns on)
    primeOff(pv, "openhat", 0)
    pv.invertManual(track: "openhat")
    #expect(track(pv, "openhat").velocities[0] == d)
    // invert onto (source kick step 7 is off, so clap step 7 turns on)
    primeOff(pv, "clap", 7)
    pv.invertManual(track: "kick", onto: "clap")
    #expect(track(pv, "clap").velocities[7] == d)
}

@Test func generatorKeepsEditedVelocities() throws {
    let engine = makeEngine(); let pv = engine.patternView
    pv.setRhythmMode(track: "bass", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
    let hit = try #require(track(pv, "bass").steps.firstIndex(of: true))
    pv.setVelocity(track: "bass", steps: [hit], units: 50, gestureKey: nil)
    pv.setRhythmMode(track: "bass", mode: .euclidean(EuclideanGenerator(k: 5, n: 16)))
    // a generator writes no velocities: the edited value stays on its step,
    // untouched steps stay at the default
    #expect(track(pv, "bass").velocities[hit] == Velocity.stored(units: 50))
    let others = (0..<16).filter { $0 != hit }
    #expect(others.allSatisfy { track(pv, "bass").velocities[$0] == Velocity.defaultStored })
}

@Test func clearGivesDefault() {
    let engine = makeEngine(); let pv = engine.patternView
    manualRow(pv, "kick", length: 16, on: [3])
    pv.setVelocity(track: "kick", steps: [3], units: 40, gestureKey: nil)
    pv.clearPattern("kick")
    #expect(track(pv, "kick").velocities.allSatisfy { $0 == Velocity.defaultStored })
    manualRow(pv, "snare", length: 16, on: [4])
    pv.setVelocity(track: "snare", steps: [4], units: 40, gestureKey: nil)
    pv.clearTrack("snare")
    #expect(track(pv, "snare").velocities.allSatisfy { $0 == Velocity.defaultStored })
}

@Test func oldSessionKeepsStoredVelocities() throws {
    let p = try TrackLengthIdentityTests.loadedPattern(TrackLengthIdentityTests.old32())
    let snare = try #require(p.trackIndex(for: "snare"))
    #expect(p.tracks[snare].velocities[4] == 1.0)
    #expect(p.tracks[snare].velocities.prefix(32).allSatisfy { $0 == 1.0 })
    // then a click on the loaded session: only the new step is 100
    let engine = makeEngine(); let pv = engine.patternView
    pv.loadPreset(try GroovyPreset.decode(from: TrackLengthIdentityTests.old32()))
    pv.toggleCell(track: "snare", step: 5)
    #expect(track(pv, "snare").velocities[5] == Velocity.defaultStored)
    #expect(track(pv, "snare").velocities[4] == 1.0)
}
```

- [ ] **Step 2: Run** `swift test --filter VelocityEditTests` — expected: FAIL (`defaultStored` undefined).

- [ ] **Step 3: Implement.** Add the two constants to `Velocity`. Replace the new-step `1.0` writes listed under Files with `Velocity.defaultStored`. Do not touch `applyTrackPattern`'s pad, the two `loadPreset` pads, `GroovyPreset` decode, `regenerateSteps`, or `velocity(track:step:)`'s fallback (Rulings). Update the doc comments to say "velocity 100" instead of "full velocity" for new steps.

- [ ] **Step 4: Guard check.** Run `swift test --filter "CleanupRenderIdentityTests|TrackLengthIdentityTests|BackgroundExportTests|VelocityIdentityTests"` — expected: all PASS with unchanged hashes. If any fails, stop: do not re-record; find which `1.0` change reaches the fixture.

- [ ] **Step 5: Update the "new steps are 127" pins.** Run `swift test`; change only assertions that pin the default of a new or untouched step from `1.0` / `127` to `Velocity.defaultStored` / `Velocity.defaultUnits`. Known ones: `SequencerPatternTests.swift:24-28` (rename to "Default velocities are 100/127"), `PatternViewBrushTests.swift:169,182,188,193,215`, `RowTransformTests.swift:124,237`, `VelocityEditTests.swift:158` (then `setVelocity(... units: 100 ...)` for the no-op), `:312`, `:349-350`, `TrackPanelTests.swift:149`. Any other failure that is not such a pin is a bug: fix the code, not the test.

- [ ] **Step 6: Run** `swift test` — expected: all PASS.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Sequencer Tests/GroovyBoxTests
git commit -m "feat: new steps and fresh tracks start at velocity 100"
```
Body: name the guards checked unchanged and why (explicit velocities / loaded arrays).

---

### Task 2: Shift-drag velocity on held steps

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/StepGesture.swift`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (held-steps section, after `heldVelocityUnits`)
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift` (`hit`, `perform`, `resetGesture`)
- Test: `Tests/GroovyBoxTests/StepGestureTests.swift`, `Tests/GroovyBoxTests/VelocityEditTests.swift`

**Interfaces:**
- Produces:
  - `StepCellInfo.held: Bool` (declared `var held: Bool = false`, last, so existing initialisers compile).
  - `StepGesture.Action.beginHeldVelocity` and `.offsetHeldVelocity(delta: Int)`; the group drag ends with the existing `.endVelocity`.
  - `PatternView.heldUnits() -> [Int: Int]` — units of each held step that plays a hit (on, in length); empty when nothing is held.
  - `PatternView.offsetVelocity(track: String, from start: [Int: Int], by delta: Int, gestureKey: String?)` — for each step in `start` that still plays a hit, writes `Velocity.stored(units: min(127, max(1, start[step]! + delta)))`; one `edit` named "Edit Velocity" with `coalesceKey: gestureKey ?? "velocity-\(track)"`, `includesSound: false`; no edit when nothing changes; never toggles, converts or touches `heldSteps`.

- [ ] **Step 1: Write the failing gesture tests** in `StepGestureTests.swift` (`heldOn = StepCellInfo(brushOn: true, playsHit: true, units: 80, held: true)`):

```swift
@Test func shiftDragOnHeldStepOffsetsGroup() {
    var g = StepGesture()
    #expect(g.press(cell: c, info: heldOn, at: p, time: 0, shift: true) == [.select(c)])
    #expect(g.move(to: c, at: at(0, -3), time: 0.05) == [])                // inside tolerance
    #expect(g.move(to: c, at: at(0, -5), time: 0.1) == [.beginHeldVelocity]) // engages, delta 0 here
    #expect(g.move(to: c, at: at(0, -15), time: 0.2) == [.offsetHeldVelocity(delta: 10)])
    #expect(g.move(to: GridCell(row: 0, step: 9), at: at(40, -15), time: 0.3) == []) // same delta, cells ignored
    #expect(g.move(to: c, at: at(0, 5), time: 0.4) == [.offsetHeldVelocity(delta: -10)])
    #expect(g.holdElapsed(time: 0.5) == [])
    #expect(g.release(time: 0.6) == [.endVelocity])
}

@Test func shiftClickOnHeldStepReleasesIt() {
    var g = StepGesture()
    _ = g.press(cell: c, info: heldOn, at: p, time: 0, shift: true)
    #expect(g.move(to: c, at: at(2, 2), time: 0.1) == [])
    #expect(g.release(time: 0.5) == [.toggleHeld(c)])
}

@Test func shiftDragFromUnheldStepOnlyHolds() {
    var g = StepGesture()
    #expect(g.press(cell: c, info: on, at: p, time: 0, shift: true) == [.select(c), .toggleHeld(c)])
    #expect(g.move(to: c, at: at(0, -40), time: 0.1) == [])
    #expect(g.release(time: 0.2) == [])
}

@Test func plainHoldOnHeldStepEditsOneStep() {
    var g = StepGesture()
    _ = g.press(cell: c, info: heldOn, at: p, time: 0, shift: false)
    #expect(g.holdElapsed(time: 0.3) == [.beginVelocity(c, units: 80)])
    #expect(g.move(to: c, at: at(0, -10), time: 0.4) == [.setVelocity(c, units: 90)])
}

@Test func cancelEndsGroupDrag() {
    var g = StepGesture()
    _ = g.press(cell: c, info: heldOn, at: p, time: 0, shift: true)
    _ = g.move(to: c, at: at(0, -10), time: 0.1)
    #expect(g.cancel() == [.endVelocity])
    var h = StepGesture()
    _ = h.press(cell: c, info: heldOn, at: p, time: 0, shift: true)
    #expect(h.cancel() == [])   // pending Shift-click on a held step: no toggle
}
```

Note: `plainHoldOnHeldStepEditsOneStep` emits `.clearHeld` first at press (existing behaviour) — assert only the hold and move results, as above.

- [ ] **Step 2: Write the failing `PatternView` tests** in `VelocityEditTests.swift`:

```swift
@Test func offsetMovesHeldStepsByOneAmount() {
    let engine = makeEngine(); let pv = engine.patternView
    manualRow(pv, "kick", length: 16, on: [3, 5])
    pv.setVelocity(track: "kick", steps: [3], units: 80, gestureKey: nil)
    pv.setVelocity(track: "kick", steps: [5], units: 110, gestureKey: nil)
    pv.toggleHeld(track: "kick", step: 3); pv.toggleHeld(track: "kick", step: 5)
    engine.patternHistory.clear()
    let start = pv.heldUnits()
    #expect(start == [3: 80, 5: 110])
    for delta in [5, 10] { pv.offsetVelocity(track: "kick", from: start, by: delta, gestureKey: "stroke-velocity-G") }
    #expect(Velocity.units(track(pv, "kick").velocities[3]) == 90)
    #expect(Velocity.units(track(pv, "kick").velocities[5]) == 120)
    pv.offsetVelocity(track: "kick", from: start, by: 30, gestureKey: "stroke-velocity-G")
    #expect(Velocity.units(track(pv, "kick").velocities[5]) == 127)
    pv.offsetVelocity(track: "kick", from: start, by: -90, gestureKey: "stroke-velocity-G")
    #expect(Velocity.units(track(pv, "kick").velocities[3]) == 1)
    #expect(Velocity.units(track(pv, "kick").velocities[5]) == 20)
    #expect(pv.heldSteps == HeldSteps(track: "kick", steps: [3, 5]))
    // back to delta 0 restores the originals within the same drag
    pv.offsetVelocity(track: "kick", from: start, by: 10, gestureKey: "stroke-velocity-G")
    pv.offsetVelocity(track: "kick", from: start, by: 0, gestureKey: "stroke-velocity-G")
    #expect(Velocity.units(track(pv, "kick").velocities[3]) == 80)
    #expect(Velocity.units(track(pv, "kick").velocities[5]) == 110)
    pv.offsetVelocity(track: "kick", from: start, by: -90, gestureKey: "stroke-velocity-G")
    let kick = pv.pending.trackIndex(for: "kick")!
    #expect(pv.handoff.slot(pv.handoff.published).pointee.tracks[kick].velocities[5] == Velocity.stored(units: 20))
    engine.undo()      // one drag, one undo step
    #expect(Velocity.units(track(pv, "kick").velocities[3]) == 80)
    #expect(Velocity.units(track(pv, "kick").velocities[5]) == 110)
    #expect(!engine.patternHistory.canUndo)
}

@Test func offsetSkipsStepsThatNoLongerPlay() {
    // held 3 and 5, then step 5 switched off by setStep, offset +10: only 3 moves, no crash
}
```

Write the second test's body: hold 3 and 5, snapshot, `pv.setStep(track: "kick", step: 5, active: false)` (this clears the held set, which is fine: the snapshot is the input), offset +10, expect step 3 changed by 10 and step 5's stored velocity unchanged.

- [ ] **Step 3: Run** `swift test --filter "StepGestureTests|VelocityEditTests"` — expected: FAIL (new members undefined).

- [ ] **Step 4: Implement the model.** In `StepGesture` add two phases: `shiftPending(cell, pressPoint)` and `heldVelocity(anchorY, delta)`. `press` with `shift`: no cell / no info / `!playsHit` → `[]`, phase ignored (as today); `info.held` → `[.select(cell)]`, phase `shiftPending`; otherwise `[.select(cell), .toggleHeld(cell)]`, phase ignored (as today). `move` in `shiftPending`: within `moveTolerance` (same `hypot` test as `pending`) → `[]`; beyond → `[.beginHeldVelocity]`, phase `heldVelocity(anchorY: point.y, delta: 0)`. `move` in `heldVelocity`: `delta = Int(((anchorY - point.y) / pointsPerUnit).rounded())`, emit `.offsetHeldVelocity(delta:)` only when it changed. `holdElapsed`: nothing in either phase. `release`: `shiftPending` → `[.toggleHeld(cell)]`; `heldVelocity` → `[.endVelocity]`. `cancel`: `heldVelocity` → `[.endVelocity]`, `shiftPending` → `[]`. Update the type's doc comment with the Shift rules.

- [ ] **Step 5: Implement `heldUnits()` and `offsetVelocity(...)`** in `PatternView` with the signatures above (clamp per step; skip steps that are off or past the length; a step is a target when its new value differs from its *current* stored value, never from the snapshot; no `edit` when there is no target).

- [ ] **Step 6: Wire the grid.** `SequencerGrid.hit` sets `held: patternView.heldSteps?.track == track && patternView.heldSteps?.steps.contains(step) == true`. Add `@State private var heldDragStart: (track: String, units: [Int: Int])?` (or a small struct). `perform`: `.beginHeldVelocity` → `velocityKey = "stroke-velocity-\(UUID())"`, snapshot `(heldSteps.track, patternView.heldUnits())`; `.offsetHeldVelocity(let delta)` → `patternView.offsetVelocity(track:from:by:gestureKey: velocityKey)`; `.endVelocity` and `resetGesture()` also clear `heldDragStart`. Do not call `onHoldSteps` for the drag.

- [ ] **Step 7: Run** `swift test` — expected: all PASS (including `AudioThreadSafetyTests`; nothing touches the callback).

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Sequencer Sources/GroovyBox/Views/SequencerGrid.swift Tests/GroovyBoxTests
git commit -m "feat: Shift-drag moves every held step's velocity together"
```

---

### Task 3: Manual subchapters

**Files:**
- Modify: `Sources/GroovyBox/Manual/ManualMarkdown.swift` (line scan next to `headingAnchors`)
- Modify: `Sources/GroovyBox/Manual/ManualBook.swift` (`ManualSection`, `ManualPage.sections`, `ManualPage.sectionIDsByBlock`)
- Modify: `Sources/GroovyBox/Manual/ManualNavigator.swift`
- Modify: `Sources/GroovyBox/Views/Manual/ManualWindow.swift`, `Sources/GroovyBox/Views/Manual/ManualBlockView.swift`
- Test: `Tests/GroovyBoxTests/ManualNavigatorTests.swift`, `Tests/GroovyBoxTests/ManualBookTests.swift`

**Interfaces:**
- Produces:
  - `struct ManualSection: Identifiable, Equatable, Sendable { let id: String; let pageID: String; let title: String }` — `id` is the heading's `{#anchor}`, else `"\(pageID)--\(n)"`.
  - `ManualMarkdown.sectionHeadings(_ markdown: String) -> [(text: String, anchor: String?)]` — level-2 headings outside fences, in order (reuse the private `heading(_:)`).
  - `ManualPage.sections: [ManualSection]` (stored, built in `init` from the scan; no parse).
  - `ManualPage.sectionIDsByBlock: [Int: String]` — block index of each level-2 heading in `blocks` to its section id (parses the page).
  - `ManualBlockView(block:sectionID:)` — `sectionID: String? = nil`; the heading view ids itself with `anchor ?? sectionID`.
  - `ManualNavigator`: `var expandedPageIDs: Set<String>` (starts `[pageID]`), `private(set) var sectionID: String?`, `var selectedRowID: String` (returns `sectionID` only when `section(sectionID)?.pageID == pageID`, else `pageID`), `func select(_ rowID: String)`, `func section(_ id: String) -> ManualSection?`.

- [ ] **Step 1: Write the failing tests.** In `ManualNavigatorTests.swift`, extend the fixture page `p1` to `"# One\nIntro.\n## S {#s1}\nText.\n## Plain\nMore.\n### Deep\nX."`, then:

```swift
@Test func sectionsAreLevelTwoHeadings() {
    let nav = navigator()
    #expect(nav.pages[0].sections == [
        ManualSection(id: "s1", pageID: "p1", title: "S"),
        ManualSection(id: "p1--2", pageID: "p1", title: "Plain"),
    ])
    #expect(nav.pages[1].sections.isEmpty)
}

@Test func selectSectionOpensPageAtSection() {
    let nav = navigator(); nav.pageID = "p2"
    nav.select("p1--2")
    #expect(nav.pageID == "p1")
    #expect(nav.sectionID == "p1--2")
    #expect(nav.selectedRowID == "p1--2")
    #expect(nav.scrollRequest?.anchor == "p1--2")
    #expect(nav.expandedPageIDs.contains("p1"))
    let token = nav.scrollRequest?.token
    nav.select("p1--2")
    #expect(nav.scrollRequest?.token != token)   // model level only: the List does not re-call the setter for the selected row, so in the app only open() re-scrolls
}

@Test func staleSectionIsNotSelected() {
    let nav = navigator(); nav.select("p1--2")
    nav.pageID = "p2"          // page changed without select (e.g. a binding)
    #expect(nav.selectedRowID == "p2")
}

@Test func selectPageClearsSection() {
    let nav = navigator(); nav.select("p1--2")
    nav.select("p2")
    #expect(nav.pageID == "p2"); #expect(nav.sectionID == nil); #expect(nav.selectedRowID == "p2")
    nav.select("nope")
    #expect(nav.pageID == "p2")
}

@Test func openSectionSelectsSubchapter() {
    let nav = navigator(); nav.pageID = "p2"
    nav.open("s1")
    #expect(nav.selectedRowID == "s1")
    #expect(nav.expandedPageIDs.contains("p1"))
    nav.open("p2")
    #expect(nav.sectionID == nil)
}

@Test func startsWithOnlyShownChapterExpanded() {
    #expect(navigator().expandedPageIDs == ["p1"])
}
```

In `ManualBookTests.swift`:

```swift
@Test func everySectionIsASubchapterThatScrolls() {
    for page in ManualBook.pages {
        var headings: [(Int, String, String?)] = []
        for (i, block) in page.blocks.enumerated() {
            if case .heading(2, let text, let anchor) = block { headings.append((i, text, anchor)) }
        }
        #expect(page.sections.map(\.title) == headings.map(\.1), "\(page.id)")
        for (section, (i, _, anchor)) in zip(page.sections, headings) {
            #expect(section.pageID == page.id)
            #expect(section.id == (anchor ?? page.sectionIDsByBlock[i]), "\(page.id) \(section.title)")
        }
    }
    // selecting each one opens its page at it
    let nav = ManualNavigator(pages: ManualBook.pages)
    for section in ManualBook.pages.flatMap(\.sections) {
        nav.select(section.id)
        #expect(nav.pageID == section.pageID && nav.scrollRequest?.anchor == section.id)
    }
}

@Test func sectionIDsAreUniqueInBook() {
    // derived ids (sections without their own anchor) must not collide with any anchor or each other
    let derived = ManualBook.pages.flatMap { page in
        page.sections.map(\.id).filter { !page.headingAnchors.contains($0) }
    }
    let ids = ManualBook.allAnchors() + derived
    #expect(Set(ids).count == ids.count)
}

@Test func sectionTitlesHoldNoMarkup() {
    for s in ManualBook.pages.flatMap(\.sections) {
        #expect(!s.title.contains { "`*[_".contains($0) }, "\(s.id)")
    }
}
```

`ManualBookTests` is not `@MainActor` today; mark the new navigator test `@MainActor`. `chapterTitlesDoNotParse` must still pass (sections are built without a parse).

- [ ] **Step 2: Run** `swift test --filter "ManualNavigatorTests|ManualBookTests"` — expected: FAIL (types undefined).

- [ ] **Step 3: Implement the model** (`sectionHeadings`, `ManualSection`, `sections`, `sectionIDsByBlock`, navigator members). `select`: a page id sets `pageID`, `sectionID = nil`, inserts into `expandedPageIDs`, no scroll request (the page starts at its top, as a sidebar pick does today); a section id sets `pageID`, `sectionID`, inserts the page, and issues a scroll request with a new token; anything else changes nothing. `open`: as today, plus `sectionID = location.anchor` when that anchor is one of the page's section ids (else nil) and the page inserted into `expandedPageIDs`. Build a `[String: ManualSection]` lookup once in `init` (`@ObservationIgnored`).

- [ ] **Step 4: Implement the view.** Sidebar selection binding: get `navigator.selectedRowID`, set `navigator.select($0)` for non-nil. Non-search list: per part `Section`, per page with sections a `DisclosureGroup(isExpanded:)` bound to `expandedPageIDs` membership, label `row(page)` (tagged `page.id`), the `DisclosureGroup` itself also `.tag(page.id)`, children `Text(section.title).font(.mono(.body)).tag(section.id)`; pages without sections keep the plain `row(page)`. Search results unchanged (page rows). Detail: `ManualBlockView(block: block, sectionID: page.sectionIDsByBlock[offset])` — compute the map once per body pass (`let ids = page.sectionIDsByBlock`).

- [ ] **Step 5: Run** `swift test` — expected: all PASS.

- [ ] **Step 6: Hand check (recorded for the user's batch test):** `swift run`, open Help > Polytope Manual: chapters start collapsed except the one showing; clicking a chapter row selects and shows that page; expanding Sound lists its sections; clicking one opens the page at that section; a "?" button opens its chapter expanded with the section selected.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Manual Sources/GroovyBox/Views/Manual Tests/GroovyBoxTests
git commit -m "feat: manual sidebar lists each chapter's sections"
```

---

### Task 4: Bigger, framed "?" buttons

**Files:**
- Modify: `Sources/GroovyBox/Views/Manual/ManualHelpButton.swift`

**Interfaces:** none new; the five call sites (`EditorPanel`, `MixerWindow`, `RoutingWindowView`, `ExportView`, `PreferencesView`) are unchanged.

- [ ] **Step 1: Restyle the label** per the "?" Ruling: `Image(systemName: "questionmark")`, `.font(.mono(.subheadline, weight: .bold))`, `.foregroundStyle(Color.secondary)`, `.padding(.horizontal, 12)`, `.padding(.vertical, 8)`, background `RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08))`, `.contentShape(RoundedRectangle(cornerRadius: 8))`; keep `.buttonStyle(.plain)`, tooltip and accessibility label. Update the doc comment ("framed, in the style of the editor's tab buttons").

- [ ] **Step 2: Run** `swift build && swift test --filter ManualContextHelpTests` — expected: PASS. Look is judged by hand (spec).

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/Manual/ManualHelpButton.swift
git commit -m "feat: bigger framed manual help buttons"
```

---

### Task 5: Docs, manual text and release note

**Files:**
- Modify: `Sources/GroovyBox/Manual/Pages/GridPage.swift` (line 9 "full velocity" -> "velocity 100 (of 127), leaving room for accents"; the Velocity section ~line 33: add Shift-drag on a held step; line 66 Clear Pattern "full velocity" -> "velocity 100"; wherever the Clear button (FILL Clear / Clear) is described, say it also sets every velocity back to 100)
- Modify: `Sources/GroovyBox/Manual/Pages/RhythmPage.swift` (lines 55, 72: "full velocity" -> "velocity 100"; add that a generator's new hits play each step's stored velocity, 100 on a new track, if the paragraph on generators needs it — one sentence at most)
- Modify: `Sources/GroovyBox/Manual/Pages/TrackPage.swift` (VELOCITY section: mention Shift-drag as the relative alternative; the knob still sets one value; reset stays 127)
- Modify: `Sources/GroovyBox/Manual/Pages/KeyboardShortcutsPage.swift` (row: `| Shift-drag on a held step | Move every held step's velocity up or down by the same amount |`)
- Modify: `Sources/GroovyBox/Manual/Pages/AboutPage.swift` (line 15: chapters open to their sections; click a section to jump to it)
- Modify: `Sources/GroovyBox/Models/ReleaseNotes.swift` (DRAFT 0.8.0 (3): the Velocity entry says new steps start at 100 so there is room for accents up to 127; the VELOCITY knob entry adds "or Shift-drag a held step to move them all by the same amount"; the manual entry mentions chapters list their sections; the "?" wording stays)
- Modify: `docs/UI_GUIDELINES.md` (gesture bullets ~298-330: the Shift-press-on-held-step rules and the group drag; ~588 VELOCITY knob paragraph: Shift-drag alternative; ~605 manual window: disclosure sidebar with subchapters, collapsed except the one showing; ~607 context help: framed tab-button style replaces "no background", 24x24 removed)
- Modify: `docs/testing.md` (rows for `StepGestureTests`, `VelocityEditTests`, `ManualNavigatorTests`, `ManualBookTests`, `SequencerPatternTests` default velocity)

- [ ] **Step 1: Edit the texts above.** User-facing copy says "Polytope"; no emojis; no developer terms in Part 1 (`part1HasNoDeveloperText`).

- [ ] **Step 2: Run** `swift test --filter "Manual|ReleaseNotes"` then `swift test` — expected: all PASS (every link resolves, no placeholder, subset kept).

- [ ] **Step 3: Grep** `grep -rn "full velocity" Sources/GroovyBox/Manual/Pages Sources/GroovyBox/Models/ReleaseNotes.swift` — expected: only mentions of old sessions / 127 as the top value, none saying new steps start at full velocity.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Manual/Pages Sources/GroovyBox/Models/ReleaseNotes.swift docs/UI_GUIDELINES.md docs/testing.md
git commit -m "docs: default velocity 100, Shift-drag, manual subchapters"
```

---

### Final gate

- [ ] Run the `groovy-verify` gate (build, full tests, `AudioThreadSafetyTests`, Xcode project sync — no new source files, so `xcodegen generate` should leave `GroovyBox.xcodeproj` unchanged — emoji scan). Confirm `VelocityIdentityTests`, `CleanupRenderIdentityTests`, `TrackLengthIdentityTests` and `BackgroundExportTests` pass with no edits to their hashes (`git diff main -- Tests/GroovyBoxTests/{VelocityIdentityTests,CleanupRenderIdentityTests,TrackLengthIdentityTests,BackgroundExportTests}.swift` empty).
