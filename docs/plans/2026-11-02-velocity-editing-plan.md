# Velocity Editing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Set step velocity the Elektron way: hold one on-step and drag, or Shift-click several on-steps and turn a VELOCITY knob on the TRACK tab; new steps start at 127, and velocity maps to gain on a 24 dB decibel-linear curve.

**Architecture:** A pure `StepGesture` state machine (click / brush / hold / velocity drag / Shift-hold) that `SequencerGrid` only wires to `PatternView`. `PatternView` gains a held-step set, a units-based multi-step `setVelocity` with a per-gesture undo key, full velocity on newly switched-on steps, and velocity-follows-hit under Rotate. The curve is one inline function in GroovyDSP applied once per hit in `handleTrigger` (`VoicePool.cpp`), never per sample; MIDI export rounds. A full-velocity identity guard is pinned before the C++ change.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, C++20 GroovyDSP (plain C API).

**Spec:** `docs/plans/2026-11-02-velocity-editing-design.md` (binding, including "Claude's calls" and the anti-goals).

## Global Constraints

- Stored velocity stays `Float` 0..1; the UI scale is 1..127 units, stored as `Float(units) / 127` (127 -> exactly `1.0`), never below `1/127`.
- Curve: gain dB = `-24 * (127 - n) / 126` with `n = v * 127` clamped to `1...127`; `v >= 1` returns exactly `1.0f` (bit identity); `v <= 0` returns `0` (silent, as today). 127 -> 0 dB, 64 -> -12 dB, 1 -> -24 dB.
- Nothing new on the audio thread except that one per-hit gain mapping inside `handleTrigger` (already `GDSP_NONBLOCKING`; the helper is marked too). No Swift callback change.
- Every velocity write goes through `PatternView.edit` (one publish per outermost edit). One drag or one knob drag = one undo step, named `"Edit Velocity"`.
- A velocity edit never toggles a step, never changes another step, never converts a generated row to Manual.
- Hold time `0.3 s`, movement tolerance `4 pt`, drag scale `1 unit per pt` vertical (up = louder), min 1 / max 127.
- Newly switched-on steps (click, brush, Pitch-editor note-on, fill, Invert, Invert To) get velocity `1.0`.
- MIDI export: `n / 127` exports as `n` (rounded), clamped `1...127`.
- New source files: `Sources/GroovyBox/Sequencer/StepGesture.swift`, `Sources/GroovyBox/Sequencer/Velocity.swift` -> run `xcodegen generate` and commit `GroovyBox.xcodeproj` with the task that adds each.
- User-facing text says "Polytope" where it names the app; no emojis; fonts via `.mono(...)`; colour tokens per `docs/UI_GUIDELINES.md`.
- Commit prefixes `feat:` (code), `test:` (test-only). First line < 70 chars. Do not commit this plan.

## Rulings

- Ruling: the curve lives in C++ (`gdsp::velocityGain` in `DSPCore.h`, applied in `handleTrigger` where `v.velocity` is set) and is exposed as an unmarked `gdsp_velocity_gain(float)` C function for tests only — layer rule (real-time work in C++), once per hit, and the Swift event queue keeps carrying the raw stored velocity (so `TrackLengthScheduleTests`, which decodes step numbers from `e.velocity`, stays valid) — cost if wrong: a one-line move.
- Ruling: `gdsp_abi_version()` stays 7 — no struct or existing signature changes, only one added function — cost if wrong: bump a constant and two tests.
- Ruling: the existing identity guards (`CleanupRenderIdentityTests`, `TrackLengthIdentityTests`, `BackgroundExportTests`) hold fixture velocities below 1 (0.6..0.9) that no real session could contain, so the deliberate curve change moves their hashes; they are re-recorded in Task 5, and the anti-goal "old sessions render bit-identically" is proven by a new full-velocity guard (`VelocityIdentityTests`) pinned in Task 2, before any `Sources/` change of this item, which must stay green unchanged through Task 5 — the spec's premise (old sessions hold 127 everywhere) is true for real sessions, false for the test fixtures; pinning first keeps the proof honest — cost if wrong: an unintended sound change in a re-recorded guard hides; mitigated because Task 5 may re-record only guards whose fixture contains a velocity < 1, and only after the full-velocity guard passes.
- Ruling: hold and Shift-hold apply only to steps that play a hit (`isStepActive`), within the track length; paint/erase still decides from `brushState` (Phase source) as today — spec "only steps that are on can be held" — cost if wrong: Phase rows behave oddly on a held source step; edge case.
- Ruling: a press-and-hold on an off step paints it on at the press (Done-when 1 of the gesture list wins over the spec's "toggles on release" aside) and nothing further happens while held — the anti-goal says switching on feels exactly as today — cost if wrong: one branch in `press`.
- Ruling: a plain (non-Shift) press anywhere in the grid, including a past-end cell or a gap, emits only `.clearHeld` beyond its normal actions; on a past-end cell or outside every cell it emits `.clearHeld` and nothing else — spec "a plain click elsewhere clears the held set" and "a press past the track's length does nothing" (to the pattern) — cost if wrong: held set survives a stray click.
- Ruling: a pending press on an on step that is released at or after `holdTime` without moving does nothing (it was a hold with no drag), even if the hold timer has not fired yet; a move beyond tolerance after `holdTime` (timer late) enters velocity mode, not a brush — the decision is by time, so a late main-thread timer cannot turn a hold into a toggle — cost if wrong: rare surprise toggles.
- Ruling: in velocity mode the drag is measured from the pointer position at the moment the hold engaged, not from the press point — up to 4 pt of jitter would otherwise jump the value — cost if wrong: none.
- Ruling: a single-step hold-drag is transient: it shows the outline and readout only while dragging and does not join the held set — spec "Releasing ends the edit" — cost if wrong: user Shift-clicks instead.
- Ruling: the held set lives in `PatternView` (`var heldSteps: HeldSteps?`, observed; the callback never reads it) — PatternView is the single funnel for pattern edits, so "editing the pattern otherwise clears it" is a check in `edit` plus `applyTrackPattern` (undo / redo / paste) and `loadPreset` (row-change rule: plan review 2) — cost if wrong: move a struct to the grid.
- Ruling: Shift-click on an on step of another track selects that track and starts a new held set there; Shift-click on an off or past-end step does nothing; Shift never brushes or toggles — spec "belongs to the selected track" — cost if wrong: one branch.
- Ruling: switching track clears the held set (`ContentView.onChange(of: selectedTrack)` unless the held set's track is the new one); a page change by the page pills clears it; a Follow page turn during playback does not — otherwise the held set would vanish every page turn while playing — cost if wrong: one call site.
- Ruling: Escape order: superseded by plan review 5.
- Ruling: the editor switches to the TRACK tab (closing the PITCH and RHYTHM views) when the held set goes from empty to non-empty (`EditorPanel.onChange(of: patternView.heldSteps != nil, initial: true)`), and Shift-click opens the editor — spec; later Shift-clicks do not re-switch if the user changed tab — cost if wrong: one condition.
- Ruling: undo key per gesture: the grid drag and the knob drag use a fresh `"stroke-velocity-<UUID>"` key (the `stroke-` prefix folds at any speed in `PatternHistory`); knob arrow keys, VoiceOver adjust and double-click reset have no gesture and fall back to the time-window key `"velocity-<track>"` — `KnobView` has no editing-ended callback for those — cost if wrong: a held arrow key makes one undo step per second of pauses.
- Ruling: `KnobView` gets one new optional parameter `onEditingChanged: ((Bool) -> Void)?` (true at drag start, false at drag end); the greyed look is `.disabled(true)` plus `.opacity(0.4)` at the call site, the value reads `--` — no new knob feature beyond what this item needs — cost if wrong: restyle one call site.
- Ruling: the knob shows the first held step (step order) that is still on and played; turning it writes that value to every held step (absolute) — spec — cost if wrong: none.
- Ruling: under Rotate (`setPatternOffset`, and every offset change per plan review 6) velocities rotate within the length by the offset delta so an edited velocity moves with its hit; other generator knob changes (which move hits arbitrarily) do not move velocities, and notes are untouched — spec names Rotate / Offset only — cost if wrong: velocity stays at a position after a pulses change, as today.
- Ruling: Phase rows: `applyBrush(active: true)` sets `velocities[step] = 1.0` at the source step index — the brush writes the source there — cost if wrong: a shifted-stem hit keeps an old velocity.
- Ruling: `setStep(active: true)` (Pitch editor note-on, and the engine passthrough) also resets velocity to 1.0 — it is a click that switches a step on — cost if wrong: one line.
- Ruling: held-step look: an outer ring in the track colour, 1.5 pt, drawn 2 pt outside the cell (`.padding(-2)`, plan review 7) so it reads against both a bright cell and the background; readout: `Text("\(units)")` in `.mono(.caption, weight: .bold)`, `.monospacedDigit()`, `Color.primary`, on a `.regularMaterial` capsule centred on the cell, for held steps and the dragged step only; brightness still follows velocity — spec leaves the look to the builder; the ring cannot use the cell's own border (same colour as a full-velocity fill) — cost if wrong: restyle, judged by hand.
- Ruling: VoiceOver: a held or dragged step reads "<NAME> step 5, on, held, velocity 96"; the VELOCITY knob is labelled "Velocity of held steps", value `"<n>"` or "No steps held" — spec — cost if wrong: copy edit.
- Ruling: no fine-drag modifier and no keyboard velocity editing on the grid — spec non-goals — cost if wrong: none.

- Ruling (plan review 1): Tasks keep their order; Tasks 3 and 4 add `CleanupRenderIdentityTests`, `TrackLengthIdentityTests`, `BackgroundExportTests` and `VelocityIdentityTests` to their verification step, which must pass unchanged — those tasks change pattern editing only, so any guard move there is a bug, and Task 5 stays the one place hashes move — cost if wrong: none, the gate catches it.
- Ruling (plan review 2): `edit` (outermost) and `applyTrackPattern` clear `heldSteps` only when the held track's `steps`, `length` or `patternOffset` differ after the edit from before it; `loadPreset` always clears. This replaces the `editingVelocity` flag — a choke-group or other non-row edit keeps the held set — cost if wrong: a stale held step; the knob only reads held steps that are still on and played.
- Ruling (plan review 3): `setVelocity(track:steps:units:gestureKey:)` writes only steps that are played and on (`isPlayedStep && steps[i]`) — `isPlayedStep` only checks the length — cost if wrong: none.
- Ruling (plan review 4): every on cell gets `.accessibilityAction(named: "Hold for velocity")` calling `toggleHeld` then `onHoldSteps`, so VoiceOver users reach the VELOCITY knob — cost if wrong: one action.
- Ruling (plan review 5): Escape order is LFO assign > held steps > Export sheet > Editor (`AssignmentBanner` takes Escape first); Shift-click works unchanged during assign mode — cost if wrong: reorder.
- Ruling (plan review 6): velocities follow every offset change, not just Rotate: `setPatternOffset` rotates by the delta, `regenerateSteps(trackIndex:)` rotates by `clampedOffset - oldOffset` when a length change clamps the offset, and `applyRhythmMode` switching to Manual rotates by `-oldOffset` (Manual restores unrotated `manualSteps` with offset 0) — cost if wrong: a velocity lands off its hit after Manual or a shorter length.
- Ruling (plan review 7): held ring is `.padding(-2)` with a 1.5 pt line, so rings on neighbouring cells (spacing 4) do not touch; judged in the hand check — cost if wrong: restyle.
- Ruling (plan review 8): `TrackPanel` sets `velocityKnobKey = nil` in `.onChange(of: patternView.heldSteps)`, so a cancelled knob drag (no `onEnded`) cannot fold later arrow-key edits into its undo step — cost if wrong: one merged undo step.
- Ruling (plan review 9): the batch report must say: the existing identity guards (Cleanup, TrackLength, BackgroundExport) were re-recorded for their below-1 fixture velocities; the new `VelocityIdentityTests`, pinned before any Sources change and never re-recorded, proves old sessions (all 127) render unchanged.

## Questions for the user

None.

## Review Focus

1. A press on an on step held still past 0.3 s and released without moving: the step must stay on and its velocity unchanged, with no undo step (Task 1 test `holdWithoutDragDoesNothing`; Task 3 test `unchangedVelocityLeavesNoUndoStep`).
2. A velocity drag that crosses into a neighbouring cell or another row: only the held step changes, nothing toggles (Task 1 test `velocityDragIgnoresCells`).
3. A held set whose steps get switched off by undo or a fill: the knob must not show or write them (Task 3 tests `heldClearedByOtherEdits`, `heldClearedByUndo`).
4. Rotate on a generated row of length 12 with an edited velocity on the last hit: the velocity wraps with the hit inside 12, not 64 (Task 3 test `rotateMovesVelocityWithHit`).
5. Velocity 0 in a hand-edited preset stays silent, and velocity exactly 1.0 is bit-exact gain 1.0 (Task 5 test `curvePoints`).

---

### Task 1: Gesture model

**Files:**
- Create: `Sources/GroovyBox/Sequencer/StepGesture.swift`
- Test: `Tests/GroovyBoxTests/StepGestureTests.swift`
- Modify: `GroovyBox.xcodeproj` (via `xcodegen generate`)

**Interfaces:**
- Consumes: `GridCell` (`BrushStroke.swift`), `BrushStroke(start:startState:)`, `BrushStroke.extend(to:) -> [GridCell]`.
- Produces:

```swift
/// What the grid knows about the cell under a press. nil = past the
/// track's end or outside every cell.
struct StepCellInfo: Equatable {
    var brushOn: Bool    // PatternView.brushState: paint (false) or erase (true)
    var playsHit: Bool   // PatternView.isStepActive: can be held
    var units: Int       // Velocity.units of the step, 1...127
}

struct StepGesture {
    static let holdTime: TimeInterval = 0.3
    static let moveTolerance: CGFloat = 4
    static let pointsPerUnit: CGFloat = 1

    enum Action: Equatable {
        case clearHeld
        case select(GridCell)                     // onCellClick(track, column)
        case beginStroke                          // fresh stroke key: one undo step
        case brush(GridCell, active: Bool)
        case beginVelocity(GridCell, units: Int)  // fresh gesture key, readout on
        case setVelocity(GridCell, units: Int)
        case endVelocity                          // readout off, key cleared
        case toggleHeld(GridCell)                 // Shift-click
    }

    /// The step being velocity-dragged, nil otherwise.
    var velocityCell: GridCell? { get }

    mutating func press(cell: GridCell?, info: StepCellInfo?, at point: CGPoint,
                        time: TimeInterval, shift: Bool) -> [Action]
    mutating func move(to cell: GridCell?, at point: CGPoint, time: TimeInterval) -> [Action]
    mutating func holdElapsed(time: TimeInterval) -> [Action]
    mutating func release(time: TimeInterval) -> [Action]
    mutating func cancel() -> [Action]
}
```

Phases (private): idle, ignored, painting/erasing (a `BrushStroke`), pending (on-step press: start cell, info, press point, press time, last point), velocity (cell, anchor y, current units).

Transitions:
- `press`, shift: `info?.playsHit == true` -> `[.select(c), .toggleHeld(c)]`, else `[]`; phase ignored.
- `press`, no shift, `info == nil` -> `[.clearHeld]`; ignored.
- `press`, `!info.brushOn` -> `[.clearHeld, .select(c), .beginStroke, .brush(c, active: true)]`; painting.
- `press`, `info.brushOn` -> `[.clearHeld, .select(c)]`; pending.
- `move` in pending: distance from press point `> moveTolerance`: if `time - pressTime >= holdTime && playsHit` -> enter velocity (anchor = this point's y) and emit `.beginVelocity`; else `[.beginStroke, .brush(start, active: false)]` then the stroke's `extend(to:)` cells as `.brush(_, active: false)`; within tolerance and `time - pressTime >= holdTime && playsHit` -> `.beginVelocity` (anchor = this point's y). Remember the last point.
- `holdElapsed` in pending with `time - pressTime >= holdTime && playsHit` -> `[.beginVelocity(start, units)]`, anchor = last point's y; otherwise `[]`.
- `move` in velocity: `units = clamp(start + Int(((anchorY - point.y) / pointsPerUnit).rounded()), 1, 127)`; emit `.setVelocity` only when it differs from the current value. The cell argument is ignored.
- `move` while painting/erasing: extend the stroke as `SequencerGrid.brushChanged` does today (nil cell -> `[]`).
- `release` in pending: `time - pressTime < holdTime` -> `[.beginStroke, .brush(start, active: false)]`; else `[]`. In velocity -> `[.endVelocity]`. Else `[]`. Always back to idle.
- `cancel`: velocity -> `[.endVelocity]`, else `[]`; idle. A pending press is dropped (no toggle).

- [ ] **Step 1: Write the failing tests** in `StepGestureTests.swift` (`@Suite("Step gesture")`), with `let on = StepCellInfo(brushOn: true, playsHit: true, units: 100)`, `let off = StepCellInfo(brushOn: false, playsHit: false, units: 127)`, `let c = GridCell(row: 0, step: 3)`, `let p = CGPoint(x: 50, y: 50)`:
  - `pressOffPaintsAtPress`: `press(c, off, p, 0, false) == [.clearHeld, .select(c), .beginStroke, .brush(c, active: true)]`; `release(0.1) == []`.
  - `quickReleaseOnTurnsOff`: `press(c, on, p, 0, false) == [.clearHeld, .select(c)]`; `release(0.2) == [.beginStroke, .brush(c, active: false)]`.
  - `earlyMoveBrushes`: press on at 0; `move(GridCell(row: 0, step: 5), p + (30, 0), 0.1)` == `[.beginStroke, .brush(c, false), .brush((0,4), false), .brush((0,5), false)]`; `release(0.2) == []`.
  - `jitterInsideToleranceIsStillAClick`: press on; `move(c, p + (3, 0), 0.1) == []`; `release(0.2)` toggles off.
  - `stillPressEntersVelocity`: press on at 0; `holdElapsed(0.3) == [.beginVelocity(c, units: 100)]`; `velocityCell == c`; `move(c, y - 10, 0.5) == [.setVelocity(c, units: 110)]`; `move(c, y + 20, 0.6) == [.setVelocity(c, units: 80)]`; `release(0.7) == [.endVelocity]`; no `.brush` anywhere.
  - `velocityClamps`: from units 100, move up 200 pt -> 127; down 400 pt -> 1; a further move down emits `[]`.
  - `velocityDragIgnoresCells`: in velocity mode, `move(GridCell(row: 2, step: 9), ...)` emits only `.setVelocity` for `c`.
  - `velocityAnchorsAtHoldPoint`: press at y 50, move to y 53 at 0.1 (within tolerance, `[]`), `holdElapsed(0.3)`, `move(c, y 53, 0.4) == []`.
  - `lateTimerMoveEntersVelocity`: press on at 0, `move(c, y - 10, 0.35)` -> first action `.beginVelocity(c, units: 100)`, no `.brush`.
  - `holdWithoutDragDoesNothing`: press on at 0, `release(0.5) == []` (no hold timer call).
  - `holdOnPhaseSourceWithoutHitDoesNotEnterVelocity`: `info = StepCellInfo(brushOn: true, playsHit: false, units: 127)`, `holdElapsed(0.3) == []`, `release(0.2)` still toggles off when < holdTime.
  - `pastEndDoesNothing`: `press(c, nil, p, 0, false) == [.clearHeld]`; then `move`, `holdElapsed(0.3)`, `release(0.5)` all `[]`.
  - `shiftClickTogglesHeld`: `press(c, on, p, 0, true) == [.select(c), .toggleHeld(c)]`; `holdElapsed(0.3) == []`; `move` far `== []`; `release == []`.
  - `shiftOnOffStepDoesNothing`: `press(c, off, p, 0, true) == []`.
  - `cancelDropsPendingToggle`: press on, `cancel() == []`; in velocity mode `cancel() == [.endVelocity]`.

- [ ] **Step 2: Run** `swift test --filter StepGestureTests` — expected: build failure, `StepGesture` not defined.

- [ ] **Step 3: Implement `StepGesture` in `Sources/GroovyBox/Sequencer/StepGesture.swift`** as specified above (pure value type, `import CoreGraphics` / `Foundation`, no UI, no pattern access). Run `xcodegen generate`.

- [ ] **Step 4: Run** `swift test --filter StepGestureTests` — expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/StepGesture.swift Tests/GroovyBoxTests/StepGestureTests.swift GroovyBox.xcodeproj
git commit -m "feat: step gesture model for click, brush and velocity hold"
```

### Task 2: Pin the full-velocity identity guard

**Files:**
- Test: `Tests/GroovyBoxTests/VelocityIdentityTests.swift` (new, test-only)

**Interfaces:**
- Consumes: `CleanupRenderIdentityTests.guardPattern()`, `.hash(_:)`, `.check(_:_:_:)`, `.expectAudible(_:_:)`, `TrackLengthIdentityTests.old32()`, `.loadedPattern(_:)`, `ExportTestSupport.render(...)` (same arguments as `CleanupRenderIdentityTests.render`).
- Produces: `VelocityIdentityTests` (`@Suite("Velocity identity")`, `@MainActor`) with `fullVelocityMix`, `fullVelocityStems`, `oldSessionFullVelocityMix`. Must stay green, unchanged, through every later task.

- [ ] **Step 1: Write the tests.** `static func fullVelocity(_ p: SequencerPattern) -> SequencerPattern` sets every track's `velocities` to all `1.0`. `fullVelocityMix` / `fullVelocityStems`: render `fullVelocity(guardPattern())` with `steps: 16, dry: false, tail: .ringOut`, output `.mix` / `.stems`; `expectAudible`; `check` against a placeholder `0`. `oldSessionFullVelocityMix`: `fullVelocity(loadedPattern(old32()))`, 32 steps, `.mix`. Header comment: recorded on the base of item/velocity-editing before any `Sources/` change; the proof that sessions at full velocity render bit-identically through the velocity curve; never re-record for this item.
- [ ] **Step 2: Run** `swift test --filter VelocityIdentityTests` — expected: three failures printing `got 0x...`.
- [ ] **Step 3: Paste the printed hashes** into the three `check` calls (confirm `git diff --stat Sources/` is empty first).
- [ ] **Step 4: Run** `swift test --filter VelocityIdentityTests` twice — expected: PASS both times.
- [ ] **Step 5: Commit**

```bash
git add Tests/GroovyBoxTests/VelocityIdentityTests.swift
git commit -m "test: pin full-velocity render hashes before the curve"
```

### Task 3: Velocity units, held set and velocity edits in PatternView

**Files:**
- Create: `Sources/GroovyBox/Sequencer/Velocity.swift`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (`edit` ~381, `applyTrackPattern` ~406, `setVelocity` ~761, `setPatternOffset` ~1017, `loadPreset` ~1037)
- Modify: `Sources/GroovyBox/Export/MIDIExporter.swift:56`
- Modify: `GroovyBox.xcodeproj` (via `xcodegen generate`)
- Test: `Tests/GroovyBoxTests/VelocityEditTests.swift` (new), `Tests/GroovyBoxTests/MIDIExporterTests.swift`

**Interfaces:**
- Consumes: `PatternView.edit`, `isPlayedStep`, `rotatedWithin`, `PatternHistory` coalescing (`stroke-` prefix).
- Produces:

```swift
enum Velocity {
    static let maxUnits = 127
    /// Stored 0...1 -> 1...127, rounded.
    static func units(_ stored: Float) -> Int
    /// 1...127 (clamped) -> Float(units) / 127; 127 -> exactly 1.0.
    static func stored(units: Int) -> Float
}

/// Steps held for the VELOCITY knob: one track, ascending step order.
struct HeldSteps: Equatable {
    var track: String
    var steps: [Int]
}

// PatternView
var heldSteps: HeldSteps?                       // observed; never read by the callback
func toggleHeld(track: String, step: Int)       // played + on steps only; another track replaces the set; removing the last step sets nil
func clearHeldSteps()
func heldVelocityUnits() -> Int?                // first held step still played and on, else nil
func setVelocity(track: String, steps: [Int], units: Int, gestureKey: String?)
```

`setVelocity(track:steps:units:gestureKey:)`: writes `Velocity.stored(units:)` to every listed step that `isPlayedStep` and is on, skipping steps already at that value; no edit at all when nothing changes; one `edit(PatternEdit(name: "Edit Velocity", tracks: [track], coalesceKey: gestureKey ?? "velocity-\(track)", includesSound: false))`; does not convert, toggle, or clear `heldSteps`. The existing `setVelocity(track:step:velocity:)` stays (tests use it) and also must not clear `heldSteps`. `edit` (outermost) and `applyTrackPattern` clear `heldSteps` only when the held track's `steps`, `length` or `patternOffset` changed (compare before / after); `loadPreset` always clears. Offset changes move velocities (plan review 6): `setPatternOffset` rotates `velocities` within the length by `newOffset - oldOffset`; `regenerateSteps(trackIndex:)` rotates by `clampedOffset - oldOffset` when it clamps; `applyRhythmMode` to Manual rotates by `-oldOffset`. MIDI: `UInt8(Velocity.units(track.velocities[stepIdx]))`.

- [ ] **Step 1: Write the failing tests** (`@Suite("Velocity edits") @MainActor`, using `SequencerEngine()` + `loadDefaultsFromEngines()` where undo is involved; kick at length 12 and hihat at 16 for polymeter):
  - `unitsRoundTrip`: `Velocity.stored(units: 127) == 1.0`; `stored(units: 64) == Float(64) / 127`; `stored(units: 0) == Float(1) / 127`; `stored(units: 200) == 1.0`; `units(1.0) == 127`; `units(0.5) == 64`; `units(0) == 1`; for n in 1...127 `units(stored(units: n)) == n`.
  - `setsExactlyTheRequestedSteps`: kick on at 0, 3, 7, step 5 off; `setVelocity(track: "kick", steps: [3, 5, 7], units: 64, gestureKey: nil)`; velocities at 3 and 7 `== Float(64)/127`, step 5's velocity unchanged; every other kick velocity and every other track's `trackPattern` unchanged; `steps(for: "kick")` unchanged; `rhythmMode` unchanged.
  - `pastEndIgnored`: kick length 12, `setVelocity(steps: [20], units: 10, ...)` leaves `velocities[20]` and leaves no undo step.
  - `generatedRowStaysGenerated`: Euclid on kick, set velocity on a hit, `rhythmMode` still Euclid and steps unchanged.
  - `reachesPublishedPattern`: after the edit, `pv.handoff.slot(pv.handoff.published).pointee.tracks[kick].velocities[3] == Float(64)/127` and `publishCountForTesting` grew by exactly 1.
  - `gestureIsOneUndoStep`: key `"stroke-velocity-A"`, three calls (units 90, 80, 70) on `[3, 7]`; `engine.undo()` restores all of the track's velocities; `!canUndo`; `redoName == "Edit Velocity"`. A second gesture with key `"stroke-velocity-B"` is a second undo step.
  - `unchangedVelocityLeavesNoUndoStep`: setting units 127 on a step at 1.0 -> `!canUndo`.
  - `toggleHeldRules`: Shift-holding an off step or a past-end step does nothing; on steps 7 then 3 -> `steps == [3, 7]`; toggling 3 again -> `[7]`; toggling 7 -> `nil`; holding a hihat step replaces the set with `HeldSteps(track: "hihat", steps: [s])`.
  - `heldVelocityIsFirstInStepOrder`: held [3 at 90, 7 at 40] -> `heldVelocityUnits() == 90`.
  - `velocityEditKeepsHeld`: `setVelocity` on the held steps leaves `heldSteps` as it was.
  - `heldClearedByOtherEdits`: held set, then `applyFill`, `applyBrush`, `clearTrack` each -> `heldSteps == nil`; `setLength` on the held track -> `nil`.
  - `heldKeptByNonRowEdits`: held set on kick, `setChokeGroup(2, for: "kick")` and a brush on hihat -> `heldSteps` unchanged.
  - `heldClearedByUndo`: held set, `engine.undo()` -> `nil`; `loadPreset` -> `nil`.
  - `rotateMovesVelocityWithHit`: kick length 12, Euclid k 3 n 12, set velocity units 50 on its last hit `h`; `setPatternOffset(1)`; the hit now at `(h + 1) % 12` is on and has `Float(50)/127`; `velocities[12...]` unchanged; offset back to 0 restores it to `h`.
  - `offsetResetsMoveVelocityBack`: same setup with offset 3 (velocity now at `(h + 3) % 12`); switching to `.manual` puts the velocity back at `h`; separately, at offset 10 a `setLength(8)` that clamps the offset to 7 rotates the velocity by -3 within the new length.
  - `MIDIExporterTests.velocityRounds`: a step at `Float(64)/127` exports note-on `data2 == 64`; at `0.5` exports `64` (truncation gave 63); at `1.0` exports 127.
- [ ] **Step 2: Run** `swift test --filter "VelocityEditTests|MIDIExporterTests"` — expected: build failure (`Velocity`, `HeldSteps` undefined).
- [ ] **Step 3: Implement** `Velocity.swift` (`Velocity`, `HeldSteps`), the `PatternView` members and changes above, and the MIDI rounding. Run `xcodegen generate`.
- [ ] **Step 4: Run** `swift test --filter "VelocityEditTests|MIDIExporterTests|PatternUndoTests|PatternViewBrushTests|RowTransformTests|CleanupRenderIdentityTests|TrackLengthIdentityTests|BackgroundExportTests|VelocityIdentityTests"` — expected: PASS, identity guards unchanged (plan review 1).
- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/Velocity.swift Sources/GroovyBox/Sequencer/PatternView.swift Sources/GroovyBox/Export/MIDIExporter.swift Tests/GroovyBoxTests/VelocityEditTests.swift Tests/GroovyBoxTests/MIDIExporterTests.swift GroovyBox.xcodeproj
git commit -m "feat: held steps and per-gesture velocity edits"
```

### Task 4: Newly switched-on steps start at 127

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` — `setStep` (~509), `applyBrush` (~537, both the Phase branch and the row branch), `applyFill` (~663), `invertManual(track:)` (~698), `invertManual(track:onto:)` (~735)
- Test: `Tests/GroovyBoxTests/PatternViewBrushTests.swift`, `Tests/GroovyBoxTests/RowTransformTests.swift`

**Interfaces:**
- Consumes: nothing new. Produces: no new API; the rule "a step that goes off -> on in these functions gets `velocities[i] = 1.0`; steps already on, steps switched off and steps past the length keep their velocity".

- [ ] **Step 1: Write / update the tests:**
  - New `brushOnResetsVelocity`: set kick step 3 on, velocity 0.3, brush it off, brush it on -> velocity `1.0`. Same through `toggleCell` and `setStep(active: true)`.
  - New `brushOffKeepsVelocity`: brushing step 3 off leaves 0.3.
  - Rename `fillKeepsVelocitiesAndNotes` -> `fillResetsNewStepsOnly`: bass step 0 off with stored velocity 0.3 and step 4 on with velocity 0.5; `applyFill(.fourOnFloor)` -> step 0 (off -> on) has `1.0`, step 4 (stayed on) keeps 0.5; the note at step 1 is unchanged.
  - `RowTransformTests`: new `invertResetsNewStepsOnly` (kick length 7 via `sevenStep`, set velocity 0.4 at an off step 3 first; after Invert step 3 has `1.0`, step 20 (hidden) keeps 0.6); new `invertToResetsNewStepsOnly` (openhat target: a step off -> on gets `1.0`, a step that was on and stays on keeps its value, steps past length 12 unchanged). Update `invertToTwelve`'s `t.velocities == before.velocities` to compare only indices `12..<64` plus the target steps that were already on; keep every other assertion.
  - New `phaseBrushOnResetsVelocity`: Phase row, brush source step 2 on with velocity 0.3 stored there -> `1.0`.
- [ ] **Step 2: Run** `swift test --filter "PatternViewBrushTests|RowTransformTests"` — expected: the new tests FAIL (velocity stays 0.3 / 0.4).
- [ ] **Step 3: Implement** the rule in the five functions (compare old and new row per index inside the length).
- [ ] **Step 4: Run** `swift test --filter "PatternViewBrushTests|RowTransformTests|VelocityEditTests|PatternUndoTests|PitchEditor|CleanupRenderIdentityTests|TrackLengthIdentityTests|BackgroundExportTests|VelocityIdentityTests"` — expected: PASS, identity guards unchanged (plan review 1).
- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/PatternView.swift Tests/GroovyBoxTests/PatternViewBrushTests.swift Tests/GroovyBoxTests/RowTransformTests.swift
git commit -m "feat: newly switched-on steps start at velocity 127"
```

### Task 5: Decibel velocity curve in GroovyDSP

**Files:**
- Modify: `Sources/GroovyDSP/DSPCore.h` (add `velocityGain`), `Sources/GroovyDSP/VoicePool.cpp:123`, `Sources/GroovyDSP/include/GroovyDSP.h` + `Sources/GroovyDSP/GroovyDSP.cpp` (add `gdsp_velocity_gain`)
- Modify: `Tests/GroovyBoxTests/StreamingVoicePoolTests.swift` (`panAndMixRamp`), re-record `Tests/GroovyBoxTests/CleanupRenderIdentityTests.swift`, `TrackLengthIdentityTests.swift`, `BackgroundExportTests.swift` hashes as needed
- Test: `Tests/GroovyBoxTests/VelocityCurveTests.swift` (new)
- Docs: `docs/engines/SYNTH_ENGINES.md` (a short "Velocity" paragraph near the voice-pool / gain description: the formula and points)

**Interfaces:**
- Produces: `namespace gdsp { inline float velocityGain(float v) GDSP_NONBLOCKING; }` — `v >= 1 -> 1.0f`, `v <= 0 -> 0.0f`, else `n = max(v * 127, 1)`, `db = -24 * (127 - n) / 126`, `return std::pow(10.0f, db / 20.0f)` (float math, no FMA by flags); `extern "C" float gdsp_velocity_gain(float velocity);` (unmarked, tests only). `handleTrigger`: `v.velocity = gdsp::velocityGain(e.velocity);`. The two render paths (`renderVoice` ramp and fixed) are unchanged and keep multiplying `v.velocity`.

- [ ] **Step 1: Write the failing tests** (`@Suite("Velocity curve")`):
  - `curvePoints`: `gdsp_velocity_gain(1.0).bitPattern == Float(1).bitPattern`; `gdsp_velocity_gain(0) == 0`; `20*log10(gain(Float(64)/127))` within 0.1 of -12; of `Float(1)/127` within 0.1 of -24; monotonic increasing over `n = 1...127`.
  - `renderedHitGain`: using `StreamingVoicePoolTests.Pool`, `.setup(.sineBurst)` and `.trigger()`, render one 512-frame block per velocity `1.0`, `Float(64)/127`, `Float(1)/127` on fresh pools; peak(|l|) ratio vs the 1.0 render in dB is `0 ± 0.1`, `-12 ± 0.1`, `-24 ± 0.1`.
  - Update `panAndMixRamp`: replace `0.4` with `0.5 * gdsp_velocity_gain(0.8)` and the ramp's `0.8 * x` with `gdsp_velocity_gain(0.8) * x`.
- [ ] **Step 2: Run** `swift test --filter "VelocityCurveTests|StreamingVoicePoolTests"` — expected: build failure (`gdsp_velocity_gain` undefined).
- [ ] **Step 3: Implement** the helper, the C wrapper and the one-line `handleTrigger` change.
- [ ] **Step 4: Run** `swift test --filter "VelocityCurveTests|StreamingVoicePoolTests|VelocityIdentityTests|AudioThreadSafetyTests|TrackLengthScheduleTests"` — expected: PASS; `VelocityIdentityTests` passes with its Task 2 hashes untouched (if it fails, stop: the curve is not identity at 1.0).
- [ ] **Step 5: Re-record the moved guards.** Run `swift test --filter "CleanupRenderIdentityTests|TrackLengthIdentityTests|BackgroundExportTests"`. For each failing case confirm its fixture holds a velocity below 1 (all three use `guardPattern()` or fixtures with 0.6..0.9 velocities); paste the printed hashes; add one line to each file's header comment: "Re-recorded for the velocity curve (velocity editing item); full-velocity identity is `VelocityIdentityTests`." A failing case whose fixture is all 1.0 is a bug: stop and fix the curve instead.
- [ ] **Step 6: Run the full suite** `swift test` — expected: PASS. Run the release benchmark `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` and compare the mean and p99 with a run on the item's base commit (`git stash`-free: run it on `main` in its own checkout or note the base numbers first); expected: no measurable change (one `pow` per hit). Record both means in the commit body.
- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyDSP Tests/GroovyBoxTests/VelocityCurveTests.swift Tests/GroovyBoxTests/StreamingVoicePoolTests.swift Tests/GroovyBoxTests/CleanupRenderIdentityTests.swift Tests/GroovyBoxTests/TrackLengthIdentityTests.swift Tests/GroovyBoxTests/BackgroundExportTests.swift docs/engines/SYNTH_ENGINES.md
git commit -m "feat: decibel-linear velocity curve over 24 dB"
```

### Task 6: Wire the grid: gesture, held outline, readout, Escape

**Files:**
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift` (replace `brushChanged` / `resetStroke` with gesture wiring; page pills clear the held set; new `onHoldSteps` parameter)
- Modify: `Sources/GroovyBox/Views/TrackRow.swift` (`TrackRow` gets `draggedStep: Int?`; `MultiStepCell` gets `isHeld: Bool`, `readout: Int?`)
- Modify: `Sources/GroovyBox/ContentView.swift` (pass `onHoldSteps`; Escape order; `onChange(of: selectedTrack)` clears a held set of another track)
- Modify: `docs/UI_GUIDELINES.md` ("Step grid: brush input": click / hold / velocity / Shift rules, held ring and readout; Escape cascade line ~604)
- Test: `Tests/GroovyBoxTests/VelocityEditTests.swift` (accessibility text)

**Interfaces:**
- Consumes: `StepGesture`, `StepCellInfo`, `PatternView.heldSteps`, `toggleHeld`, `clearHeldSteps`, `setVelocity(track:steps:units:gestureKey:)`, `brushState`, `isStepActive`, `velocity(track:step:)`, `Velocity.units`.
- Produces: `SequencerGrid.init(..., onHoldSteps: (String) -> Void)`; `static func MultiStepCell.accessibilityText(label: String, step: Int, isActive: Bool, readout: Int?) -> String` (e.g. `"KICK step 5, on, held, velocity 96"`; without readout unchanged `"KICK step 5, on"`). `static let MultiStepCell.holdActionName = "Hold for velocity"`; `static func MultiStepCell.offersHoldAction(isActive: Bool) -> Bool` (true only for on cells).

Wiring in `SequencerGrid`: keep `@GestureState dragging`, `isNewGesture`, `strokePage` and `engine.holdsPage` exactly as today. Replace `stroke` / `strokeIgnored` with `@State var gesture = StepGesture()`, `@State var gestureGeneration = 0`, `@State var velocityKey: String?`, `@State var dragged: (track: String, step: Int)?` (as a small `Equatable` struct). On a new gesture: read `NSEvent.modifierFlags.contains(.shift)`, hit-test the start, build `StepCellInfo` (nil when outside or `step >= length`), call `press`, bump `gestureGeneration`, and start `Task { @MainActor in try? await Task.sleep(for: .seconds(StepGesture.holdTime)); guard generation matches else { return }; perform(gesture.holdElapsed(time: now)) }`. Later events call `move`; `onEnded` calls `release` then the reset; the `dragging == false` path calls `cancel` then the reset. Times: `value.time.timeIntervalSinceReferenceDate` for events, `Date().timeIntervalSinceReferenceDate` in the timer. `perform(_:)` maps actions: `.clearHeld` -> `clearHeldSteps()`; `.select` -> `onCellClick(track, column)`; `.beginStroke` -> `patternView.strokeKey = "stroke-\(UUID())"`; `.brush` -> `applyBrush` at the stroke page's absolute step; `.beginVelocity` -> `velocityKey = "stroke-velocity-\(UUID())"`, set `dragged`; `.setVelocity` -> `setVelocity(track:steps:[abs]:units:gestureKey: velocityKey)`; `.endVelocity` -> clear both; `.toggleHeld` -> `toggleHeld` then `onHoldSteps(track)`. Page pill buttons call `patternView.clearHeldSteps()` before `selectPage`.

`TrackRow`: a cell is held when `heldSteps?.track == track && steps.contains(step)`; `readout = Velocity.units(velocity)` when held or `step == draggedStep`. Ring and readout per the Rulings. On cells that are on, `.accessibilityAction(named: "Hold for velocity")` calls `patternView.toggleHeld` then `onHoldSteps(track)` (plan review 4); `TrackRow` takes `onHoldSteps: () -> Void`.

`ContentView`: `onHoldSteps: { track in selectedTrack = track; showEditor = true }`; Escape: a branch `if engine.patternView.heldSteps != nil { clearHeldSteps(); return .handled }` right after the LFO-assign branch (plan review 5); `.onChange(of: selectedTrack) { _, new in if engine.patternView.heldSteps?.track != new { engine.patternView.clearHeldSteps() } }`.

- [ ] **Step 1: Write the failing tests:** `cellAccessibilityText` (`MultiStepCell.accessibilityText(label: "KICK", step: 4, isActive: true, readout: 96) == "KICK step 5, on, held, velocity 96"`; `readout: nil` -> `"KICK step 5, on"`; off -> `"KICK step 5, off"`); `holdActionName` (`MultiStepCell.holdActionName == "Hold for velocity"`, the constant the action uses; on and off cells: `MultiStepCell.offersHoldAction(isActive:)` true / false).
- [ ] **Step 2: Run** `swift test --filter "StepGestureTests|VelocityEditTests"` — expected: build failure (no `accessibilityText`).
- [ ] **Step 3: Implement** the wiring, the cell look, the ContentView changes, and the UI_GUIDELINES updates.
- [ ] **Step 4: Run** `swift build` and `swift test` — expected: PASS. Hand check with `swift run`: click on/off, brush, hold-drag up/down with readout, Shift-click several, Escape twice, past-end press, FOLLOW while held, held rings on adjacent cells stay separate, Escape during LFO assign cancels assign first.
- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/SequencerGrid.swift Sources/GroovyBox/Views/TrackRow.swift Sources/GroovyBox/ContentView.swift docs/UI_GUIDELINES.md Tests/GroovyBoxTests
git commit -m "feat: hold a step and drag to set its velocity"
```

### Task 7: VELOCITY knob on the TRACK tab

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift` (add `var onEditingChanged: ((Bool) -> Void)? = nil`; call `true` where `dragStartValue` is first set, `false` in `onEnded`)
- Modify: `Sources/GroovyBox/Views/TrackPanel.swift` (`velocitySection` after CHOKE, with a `Divider()`)
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift` (switch to TRACK when a held set appears)
- Modify: `docs/UI_GUIDELINES.md` ("TRACK tab"), `TODO.md` (remove the backlog line "Velocity painting with the brush" and mark the tester-B "Velocity" sub-item done)
- Test: `Tests/GroovyBoxTests/TrackPanelTests.swift`

**Interfaces:**
- Consumes: `heldSteps`, `heldVelocityUnits()`, `setVelocity(track:steps:units:gestureKey:)`, `Velocity`.
- Produces: `static func TrackPanel.velocityDisplay(_ units: Int?) -> String` (`"--"` for nil, else `"\(units)"`), `static func TrackPanel.velocityUnits(_ knob: Double) -> Int` (rounded, clamped 1...127).

`velocitySection`: `KnobView(label: "VELOCITY", displayLabel: velocityDisplay(units), value: Binding(get: { Double(units ?? 127) }, set: { write velocityUnits($0) to heldSteps.steps with key velocityKnobKey }), range: 1...127, color: color, detents: 127, help: "Velocity of the held steps (1-127). Shift-click steps that are on to hold them", accessibilityUsesDisplayLabel: true, accessibilityLabelOverride: "Velocity of held steps", resetValue: 127, onEditingChanged: { velocityKnobKey = $0 ? "stroke-velocity-\(UUID())" : nil })`, `.disabled(units == nil)`, `.opacity(units == nil ? 0.4 : 1)`, accessibility value "No steps held" when nil. Writes only when `heldSteps?.track == track`. `@State private var velocityKnobKey: String?` in `TrackPanel`, set to nil in `.onChange(of: patternView.heldSteps)` (plan review 8).

`EditorPanel`: `.onChange(of: patternView.heldSteps != nil, initial: true) { _, held in if held { activeTab = .track; showPitch = false; showAlgorithm = false } }`.

- [ ] **Step 1: Write the failing tests** in `TrackPanelTests`: `velocityDisplay(nil) == "--"`, `velocityDisplay(96) == "96"`; `velocityUnits(63.6) == 64`, `velocityUnits(0) == 1`, `velocityUnits(300) == 127`; `velocityKnobWritesAllHeld` (engine with kick on at 2, 5, 9 at units 100/60/127, held [2, 5]; one knob drag simulated as `setVelocity(track: "kick", steps: [2, 5], units: 40, gestureKey: "stroke-velocity-K")` twice (40, then 30) -> both 30, step 9 unchanged, one undo step).
- [ ] **Step 2: Run** `swift test --filter TrackPanelTests` — expected: build failure.
- [ ] **Step 3: Implement** the knob parameter, the section, the tab switch, and the docs / TODO edits.
- [ ] **Step 4: Run** `swift build && swift test` — expected: PASS. Hand check: Shift-click opens the editor on TRACK; knob greyed with nothing held; turning sets all held; one Cmd+Z undoes a whole knob drag; clicking the knob does not clear the held set.
- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/KnobView.swift Sources/GroovyBox/Views/TrackPanel.swift Sources/GroovyBox/Views/EditorPanel.swift docs/UI_GUIDELINES.md TODO.md Tests/GroovyBoxTests/TrackPanelTests.swift
git commit -m "feat: VELOCITY knob for held steps on the TRACK tab"
```

### Task 8: Verification gate

- [ ] Run the `groovy-verify` gate (build, full tests, `AudioThreadSafetyTests`, Xcode project sync for the two new files, emoji scan, release benchmark since `Sources/GroovyDSP` changed). Expected: all green; `VelocityIdentityTests` hashes unchanged since Task 2 (`git log -p Tests/GroovyBoxTests/VelocityIdentityTests.swift` shows only the Task 2 commit).
