# 0.9.2: BPM Field Hang and Typing -- Plan

**Spec:** `docs/plans/2026-11-10-bpm-field-hang-092-design.md` (binding).

**Worktree:** `/Users/grandcru/git/groovy-box-wt/item-092`, branch `item/bpm-field-092` (from `main`).

**Constraints:** no audio-thread change; the meter shows the same values at the same rate. No emojis. Commits `fix:` / `test:` / `docs:` / `chore:`, each ending with the session's Co-Authored-By and Claude-Session lines.

## Tasks

1. **Isolate the meter.** New `MasterOutputMeter` view (in `TransportToolbar.swift`) takes `MeterUiState` and reads `masterLeft` / `masterRight` in its own body. `TransportToolbar` passes `engine.meterUiState` (a stored `let`, not a tracked read) and no longer reads meter values. Audit of other always-visible chrome (below) needs no further change.
2. **Edit model.** `BPMEdit` (value type, `Views/BPMControl.swift`): `begin(bpm:)`, `type(_:)` (digits only, at most 3), `commit() -> Double?`, `cancel()`, static `clamp` and `dragged(from:translationHeight:)`. `BPMControl` holds it in `@State`, focuses the field with `@FocusState`, and wires Return (`onSubmit`), Escape (`onExitCommand` + `onKeyPress(.escape)`), and focus loss (Tab, clicking away) to the model.
3. **Tests.** `BPMControlTests`: observation-tracking seam on `TransportToolbar.body`, `BPMControl.body` and `MasterOutputMeter.body` against a meter write; edit-model tests for commit, cancel, clamp, focus loss after Return / Escape, typing filter and drag.
4. **Release.** `project.yml` 0.9.2 (6), `xcodegen generate`, ReleaseNotes entry, manual and README wording for the BPM field, a UI_GUIDELINES rule on high-rate reads.

## Audit: other high-rate observable reads in always-visible chrome

- `ContentView` body: reads `engine.isPlaying`, `isReady`, `paging` (written only on change, so once per page), never `currentStep`. Fine.
- `SequencerGrid` reads `currentStep` itself by design (comment in the file); it is the playhead, so it must redraw per step. Fine.
- `TransportToolbar`: `ExportController.shared.phase` changes a few times per export; the 10 Hz `fraction` is read only by `ExportStatusItem`. `recorder.phase` changes per take; the elapsed time is unobserved and read in a `TimelineView` inside `RecordButton`. Fine.
- `DynamicsPanel` polls its own meters at 30 Hz into local state, but it is the master FX panel (not always visible) and its own view already. Fine.
- Only the master meter read was in a shared body.

## Rulings

- Ruling: test the isolation with `withObservationTracking` around a direct `.body` evaluation, then write to `meterUiState.masterLeft` and assert the change handler did not fire (and did fire for `MasterOutputMeter`, the positive control) — SwiftUI re-evaluates a body exactly when an observed read made during it changes, so this is the same signal a body-evaluation counter would give, without hosting a window or a toolbar in tests — cost if wrong: if `ToolbarItemGroup` built its content lazily the toolbar test would pass vacuously; guarded by running it red against the old toolbar first.
- Ruling: the meter view takes the `MeterUiState` object, not the four `Float`s — passing values would mean reading them in the parent body again — cost if wrong: none.
- Ruling: the edit state is one value type (`BPMEdit`) with one `isEditing` flag driving one `if` branch; `commit()` and `cancel()` are no-ops once closed — the field can only appear once, and the focus loss that follows Return or Escape (the field leaving the hierarchy) cannot commit a second time or commit after a cancel — cost if wrong: a stale value could be committed after Escape; covered by a test.
- Ruling: invalid or empty text closes the field without changing the tempo — there is no value to clamp; "closes in every case" wins over keeping a bad entry open — cost if wrong: a user who typed nothing sees the old tempo, which is what Escape does anyway.
- Ruling: typing is filtered to digits, at most three — every legal tempo (40-300) is a whole three-digit-or-fewer number and the display is whole numbers; a typed "t" or space cannot reach the tempo — cost if wrong: no fractional BPM by typing (drag and TAP still give fractional values, as before).
- Ruling: the current value is selected by focusing the field through `@FocusState` in the field's `onAppear` (NSTextField selects all its text when it becomes first responder); `TextField(text:selection:)` needs macOS 15 and the app supports 14 — cost if wrong: the caret lands at the end instead of selecting; typing then appends, a hand check catches it.
- Ruling: if the field has not gained focus 0.3 s after it appears, it closes (commit, which is a no-op for unchanged text) — a field that never got focus would never get a focus loss either and could stay open forever, and the spec says it always closes — cost if wrong: on a very slow first responder change the field closes before typing; the user clicks again.
- Ruling: the number and the field share one fixed-width frame — toolbar items under `.glassEffect` relayout when an item changes size, and swapping a `Text` for a 40 pt field changed the item's width; a constant size removes that from the suspected focus/layout loop — cost if wrong: none visible, the width fits "300".
- Ruling: Escape is caught both by `onExitCommand` and `.onKeyPress(.escape)` returning `.handled` (the rename popover's pattern) — so ContentView's window-level Escape cascade (close editor, clear held steps) does not also run — cost if wrong: Escape in the field could also close the editor panel.
- Ruling: Return in the field cannot toggle a grid step: the grid's handlers already return `.ignored` while an `NSTextView` (the field editor) is first responder (`KeyboardNavigation.gridHandlesKeys`, Gotchas) — no new code — cost if wrong: Return toggles the cursor step; hand check.
- Ruling: the tempo binding still routes through `engine.setBPM` (RESYNC-CRITICAL comment) and is only written on commit and drag — cost if wrong: BPM-locked delays drift.
- Ruling: the hang itself is not reproduced; the fix removes the 30 Hz rebuild and the layout and focus churn it drove, and the hand check on macOS 26 confirms — cost if wrong: the hang survives on macOS 26; next step is a `sample` of the hung process from the tester.

## Addition (user-approved during the build): What's New lists the 0.9 series

- Ruling: Help > What's New shows every entry whose major.minor equals the current build's (`BuildID.minorSeries`, padded so 1 == 1.0), up to the current build, newest first, each under its group title; headline "Beta 0.9 -- 3 builds" when more than one — the user asked that the whole 0.9.x history be readable in one place — cost if wrong: a long window; the newest build stays on top.
- Ruling: the launch window keeps its unseen-builds selection; `WhatsNew.expandedSelection` returns the Help selection when it has more than one entry and differs, and the presenter's `showAll()` swaps it in ("Show all of 0.9", leading end of the bottom bar) — launch stays short for regular testers — cost if wrong: none, one click.
- Ruling: known issues and Coming next still come from the newest entry of whatever selection shows — unchanged rule — cost if wrong: none.
