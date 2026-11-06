# Row Transforms (Invert, Reverse, Invert To) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A TRANSFORM group in the Manual panel with INVERT, REVERSE and an INVERT TO menu, each one undoable pattern edit.

**Architecture:** Three new `PatternView` mutators next to `shiftManual`, built exactly like it (`edit` -> optional `convertToManual` -> `dropKeptStems` -> write the first `length` steps -> sync `manualSteps` -> `publish` -> drift hook). One generic helper `reversedWithin` next to `rotatedWithin`. `ManualControls` gets a third group. No new source file, nothing on the audio thread.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing.

**Spec:** `docs/plans/2026-11-02-row-transforms-design.md` (binding, including "Claude's calls").

## Global Constraints

- Steps past a track's length are never changed, on the source or the target.
- No change to sound, FX, choke group, length, reset choice, velocities or notes of either track, except: Reverse moves velocities and notes with their steps.
- Every operation goes through `PatternView.edit` (one publish, one undo step). Nothing new on the audio thread.
- Invert To: target step `i` (for `i` in `0..<targetLength`) = `!source[i % sourceLength]`; the target keeps its length and becomes Manual; the source is untouched.
- Undo names: `"Invert"`, `"Reverse"`, `"Invert to <target display name>"`.
- No emojis. Commit prefix `feat:`. "Polytope" in user-facing text.

## Rulings

- Ruling: no new source file; the three mutators and `reversedWithin` go in `PatternView.swift` beside `shiftManual` / `rotatedWithin`, tests in a new `Tests/GroovyBoxTests/RowTransformTests.swift` — the code is ~40 lines and mirrors `shiftManual`, and test files are not in the Xcode project, so `xcodegen generate` is not needed — cost if wrong: a later move into a helper file, trivial.
- Ruling: INVERT TO is a plain action `Menu("Invert To")` with `.menuStyle(.button)`, `.buttonStyle(.bordered)`, `.controlSize(.small)`, `.fixedSize()`, so it looks like its neighbour buttons; menu items are plain `Button`s with each other track's `displayName`, no checkmarks, no value shown — it performs and does not stay "set", so the value-showing pill pulldown (`pulldownLabel`) would mislead; smallest UI that meets the spec — cost if wrong: restyle one view.
- Ruling: menu lists `Const.tracks` minus the current track, in grid order, muted or not, any length (spec) — cost if wrong: none expected.
- Ruling: Invert and Reverse keep shiftManual's `if !isManual { convertToManual }` guard even though the panel only shows on Manual rows — keeps the three row writes identical and safe if ever called from elsewhere — cost if wrong: none (unreachable from the UI).
- Ruling: Invert and Reverse drop kept Polyrhythm stems on the source (they write the row, like Fill/Shift); Invert To drops them only on the target, and reads the source's combined `steps` without touching its stems — spec — cost if wrong: a migrated source would lose panning on Invert To.
- Ruling: `invertManual(track:onto:)` with `target == track` or an unknown name returns without an edit (no undo step) — the menu never offers it; a guard costs one line — cost if wrong: none.
- Ruling: Invert and Invert To leave the velocity and note arrays alone, so a newly switched-on step plays the velocity stored at its position (1.0 unless edited) — spec as written. The later velocity-editing item in this batch makes newly switched-on steps start at velocity 127; that item must update `invertManual(track:)` and `invertManual(track:onto:)` (and their tests here) to set velocity 127 on steps that go off -> on — cost if wrong: inverted steps play an old, possibly quiet velocity.
- Ruling: tooltips and accessibility labels are inline strings in `ManualControls` as SHIFT's are, not tested — matches the existing panel — cost if wrong: copy edit.

## Review Focus

1. Invert To onto a target longer than the source: steps 16..19 must wrap to source 0..3, not read the source's hidden stored steps 16..19 (test sets those hidden steps different, and must go red with `i % sourceLength` replaced by `i`).
2. A 1-step row: Invert flips step 0 only; Reverse changes nothing and leaves no undo step (`finishEdit` discards the empty push).
3. A 64-step row (`Const.maxSteps`): Reverse swaps 0 with 63 without running off the array.
4. Invert To with the track itself as target is a no-op with no undo step.
5. Invert To from a migrated source with kept stems: source keeps its stems and steps; target gets the inverse of the combined row.

---

### Task 1: PatternView transforms and tests

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (after `shiftManual`, ~line 696; helper after `rotatedWithin`, ~line 940)
- Create: `Tests/GroovyBoxTests/RowTransformTests.swift`

**Interfaces:**
- Produces:
  - `func invertManual(track: String)` — edit "Invert", tracks `[track]`.
  - `func reverseManual(track: String)` — edit "Reverse", tracks `[track]`.
  - `func invertManual(track: String, onto target: String)` — edit `"Invert to \(displayName(for: target))"`, tracks `[target]` only.
  - `func reversedWithin<T>(_ arr: [T], length: Int) -> [T]` — first `min(max(length,0), arr.count)` entries reversed, rest as is.
  - All: `coalesceKey: nil, includesSound: false`; finish with `manualSteps = steps`, `publish()`, then `onDriftInputsChanged?(name)` if `dropKeptStems` returned true.

- [ ] **Step 1: Write the failing tests** in `RowTransformTests.swift` (`@Suite("Row transforms") @MainActor struct RowTransformTests`; reuse the `track`/`hits` helpers' shape from `TrackLengthEditTests`; undo tests build `SequencerEngine()` + `loadDefaultsFromEngines()` and compare `pv.trackPattern(_)` of every `Const.tracks` entry before / after `engine.undo()`, after `engine.patternHistory.clear()`).

  Fixture `sevenStep(pv)`: kick `setLength(32)`, steps on at 1, 2, 5, 20, 30; velocity 0.3 at step 1, note "E2" at step 1, velocity 0.6 at step 20; then `setLength(7)`.
  - `invertSevenSteps`: after `invertManual(track: "kick")`, `hits == [0, 3, 4, 6, 20, 30]`; `velocities` and `notes` arrays equal to before; length 7; `manualSteps == steps`.
  - `reverseSevenSteps`: after `reverseManual`, `hits == [1, 4, 5, 20, 30]` (5->1, 2->4, 1->5); velocity 0.3 and note "E2" now at step 5; step 20 velocity still 0.6; entries 7..<64 of steps, velocities and notes identical to before.
  - `invertTwiceRestores`, `reverseTwiceRestores`: `trackPattern("kick")` equal to the start.
  - `invertIsOneUndoStep`, `reverseIsOneUndoStep`: one undo restores all tracks, `canUndo == false`, redo name `"Invert"` / `"Reverse"`.
  - `invertOneStep` (Review Focus 2): length 1, step 0 off -> after Invert on; Reverse leaves `trackPattern` equal and `patternHistory.canUndo == false` (engine-based).
  - `reverseSixtyFour` (Review Focus 3): length 64, steps 0 and 10 on -> `hits == [53, 63]`.

  Fixture `source16(pv)`: hihat Manual, `setLength(32)`, steps on at 0, 3, 5, 10, 15 and hidden 16, 17, 18, 19 (so hidden != steps 0..3 inverse), then `setLength(16)`; capture `src = steps(for: "hihat")`.
  - `invertToTwelve`: openhat `setLength(32)`, step 25 on, velocity 0.4 at step 2, `setLength(12)`; `invertManual(track: "hihat", onto: "openhat")`; for `i in 0..<12` `steps[i] == !src[i % 16]`; step 25 still on, 12..<64 otherwise as before; openhat velocities, notes, length 12, choke group unchanged; `trackPattern("hihat")` unchanged.
  - `invertToTwenty`: openhat length 20 (set step 30 on at length 32 first); for `i in 0..<20` `steps[i] == !src[i % 16]`; explicitly `hits(openhat).filter { $0 >= 16 && $0 < 20 } == [17, 18]` (src 0 on, 1-2 off, 3 on; hidden src 16-19 all on would give `[]`) — this is the assertion that goes red if the source is read at `i`; step 30 still on.
  - `invertToGeneratedTarget`: clap `setLength(12)`, `setRhythmMode(.euclidean(EuclideanGenerator(k: 3, n: 12)))`; after Invert To, `rhythmMode(for: "clap") == .manual`, steps formula holds over 0..<12, length 12.
  - `invertToEmptyAndFullSource`: empty source -> target all on over its length; full source (Fill 16ths) -> target all off.
  - `invertToIsOneUndoStep`: one undo restores every track; `canUndo == false`; redo name `"Invert to \(pv.displayName(for: "openhat"))"`.
  - `invertToSelfIsNoOp` (Review Focus 4): `invertManual(track: "hihat", onto: "hihat")` changes nothing, `canUndo == false`.
  - `invertToFromKeptStems` (Review Focus 5): `TrackLengthPersistenceTests.load(TrackLengthIdentityTests.old16())`, Invert To from "clap" onto "kick": clap `stemA != nil` and `trackPattern("clap")` unchanged; kick steps = inverse of clap's combined `steps` (wrapped) over kick's length.
  - `invertDropsKeptStems`: same fixture with drift recorder; `invertManual(track: "clap")` -> stems nil and recorder contains "clap" (pattern of `fillDropsKeptStems`).

- [ ] **Step 2: Run** `swift test --filter RowTransformTests` — Expected: build FAIL, `invertManual` / `reverseManual` not found.

- [ ] **Step 3: Implement** the four members listed in Interfaces in `PatternView.swift`. Invert: `steps[i].toggle()` for `i in 0..<length`. Reverse: `reversedWithin` on steps, velocities and notes with the track's length. Invert To: guard target exists, `target != track`; read `src = steps` and `srcLen = length` of the source before the edit; inside `edit`: `if !isManual(target) convertToManual(track: target)`, `dropKeptStems(target)`, `row[i] = !src[i % srcLen]` for `i in 0..<targetLength`. Doc comments in the style of `shiftManual`.

- [ ] **Step 4: Run** `swift test --filter RowTransformTests` — Expected: all PASS.

- [ ] **Step 5: Red check (CLAUDE.md polymeter gotcha).** Temporarily change `i % srcLen` to `i`; run `swift test --filter RowTransformTests/invertToTwenty`; Expected: FAIL. Temporarily make Invert loop over `steps.indices`; `invertSevenSteps` must FAIL. Revert both; rerun: PASS. Record both red results in the task report.

- [ ] **Step 6: Run** `swift test` — Expected: all pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Sequencer/PatternView.swift Tests/GroovyBoxTests/RowTransformTests.swift
git commit -m "feat: Invert, Reverse and Invert To for Manual rows"
```

### Task 2: TRANSFORM group in ManualControls, docs, release note

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift`
- Modify: `docs/engines/RHYTHM_ALGORITHMS.md` (Manual section, lines ~15-28), `README.md` (control table, after the SHIFT row ~385), `docs/testing.md` (add a `RowTransformTests` row after `PatternViewBrushTests`), `docs/UI_GUIDELINES.md` (one line: an action menu among small bordered buttons uses `.buttonStyle(.bordered)` + `.controlSize(.small)`, not the value pulldown; reference `ManualControls` INVERT TO), `Sources/GroovyBox/Models/ReleaseNotes.swift` (DRAFT entry `new:`).

**Interfaces:**
- Consumes: `invertManual(track:)`, `reverseManual(track:)`, `invertManual(track:onto:)`, `displayName(for:)`, `Const.tracks`.

- [ ] **Step 1: Add** `group("TRANSFORM")` after SHIFT in `ManualControls.body` holding:
  - `Button("Invert")` -> `invertManual(track:)`; `.bordered`, `.small`; `accessibilityLabel("Invert pattern")`; tooltip `"Flip every step in the row: hits become rests and rests become hits."`
  - `Button("Reverse")` -> `reverseManual(track:)`; `accessibilityLabel("Reverse pattern")`; tooltip `"Play the row backwards. Velocities and notes move with their hits."`
  - `Menu("Invert To")` per the menu ruling, items `ForEach(Const.tracks.filter { $0 != track }, id: \.self) { Button(patternView.displayName(for: $0)) { patternView.invertManual(track: track, onto: $0) } }`; `accessibilityLabel("Invert pattern onto another track")`; tooltip `"Write the inverse of this row onto another track, which becomes a Manual row and keeps its length. This row stays as it is."`

- [ ] **Step 2: Build and run** `swift build` — Expected: success. `swift run` and check by hand: TRANSFORM shows on a Manual row, INVERT TO lists five tracks, choosing one rewrites it and Cmd+Z undoes it.

- [ ] **Step 3: Docs.** RHYTHM_ALGORITHMS Manual section: a **Transforms** bullet (Invert, Reverse within the length, Invert To with the `i % sourceLength` rule, target becomes Manual and keeps its length, velocities and notes stay except Reverse moves them, one undo step) and add `invertManual`, `reverseManual` to the Files line. README control table: one row `INVERT / REVERSE / INVERT TO (Manual panel)`. Release note line in the DRAFT entry `new:` after the FILL/SHIFT line: `"TRANSFORM in the Manual panel: Invert flips every step, Reverse plays the row backwards, and Invert To writes this row's inverse onto another track (a closed hi-hat into the open hi-hat's gaps)."`

- [ ] **Step 4: Run** `swift test` and the emoji scan from `groovy-verify` — Expected: all pass, no emojis.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift docs/engines/RHYTHM_ALGORITHMS.md README.md docs/testing.md docs/UI_GUIDELINES.md Sources/GroovyBox/Models/ReleaseNotes.swift
git commit -m "feat: TRANSFORM group in the Manual panel"
```

## Plan review (2026-11-02), applied

- Ruling (plan review 1): call the real helper `dropKeptStems(trackIndex: tIdx)`; `hadStems` for Invert To comes from the target index only.
- Ruling (plan review 2): Invert and Invert To read rows through `pending.resized(..., to: Const.maxSteps, default: false)` (as `applyFill` does) before indexing, and guard `sourceLength >= 1` before `%`.
- Ruling (plan review 3): add `invertToTargetKeptStems` -- `old16` fixture, Invert To from "kick" onto "clap": clap's stems are nil, the drift recorder contains "clap", kick's pattern is unchanged.
- Ruling (plan review 4): `invertToTwelve` cannot catch a wrap bug (16-step source, i % 16 == i); `invertToTwenty` is the wrap test. Say so in a comment.
- Ruling (plan review 5): the TODO.md backlog line was already moved into the Loop queue when the item was specced; the loop ticks the queue line. No task edits TODO.md.
