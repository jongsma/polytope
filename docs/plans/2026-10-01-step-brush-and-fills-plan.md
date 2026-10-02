# Step Brush, Fills, and Shift Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Paint/erase steps by dragging across the sequencer grid, add one-click fill presets and `<` / `>` shift buttons to the Manual rhythm panel, and convert generated tracks to Manual when touched (Phase excepted).

**Architecture:** Three pure value types (`StepFill`, `BrushStroke` + `GridCell`, `GridHitTester`) hold all logic and are unit-tested. `PatternView` gains the single set of mutation methods (`brushState`, `applyBrush`, `convertToManual`, `toggleCell`, `applyFill`, `shiftManual`). The grid replaces 96 per-cell `Button`s with one `DragGesture` on `SequencerGrid` that hit-tests against measured row frames.

**Tech Stack:** Swift 6, SwiftUI (`@Observable`), Swift Testing. Build/test with `swift build` / `swift test` from the repo root.

**Spec:** `docs/plans/2026-10-01-step-brush-and-fills-design.md` -- read it before starting; this plan implements it.

## Global Constraints

- macOS 14 deployment target; SwiftPM is the dev path (`swift build`, `swift test`). Do not edit `project.yml` or the Xcode project.
- No emojis anywhere (code, comments, docs, commit messages).
- Fonts: `.font(.mono(...))` only. Colours from the theme / semantic colours; no `Color(hex:)` in views.
- Every interactive control gets a `.tooltip(...)` (CONTRIBUTING tooltip rule).
- User-facing strings say "Polytope", never "GroovyBox". (No new user-facing app-name strings are expected in this plan.)
- Commit prefixes `feat:` / `fix:` / `refactor:` / `test:` / `docs:`, first line under 70 chars, ending with the line `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Work on branch `feat/step-brush-and-fills` (already checked out). Do not push.
- Nothing in this plan touches the audio callback. Pattern writes go through `PatternView` (`pending` + `needsSwap`) only.

## Review Focus

1. **A stroke that leaves the grid and comes back** (pointer passes over the pill column or the gap between rows mid-drag) should keep painting, with no gap or crash when it re-enters. Pinned by `BrushStrokeTests.resumesAfterGap` in Task 2.
2. **Clicks on track pills and M/S chips** must keep working with a parent drag gesture on the grid. Not unit-testable; pinned by the manual-verification step in Task 5.
3. **32- and 64-step patterns** (grid shows 16): fills and shift must cover the full length, brushing only the visible 16. Pinned by `PatternViewBrushTests.fillCoversFullLength` and `shiftWrapsAt32` in Task 4.
4. **Phase source shorter than the step count** (source is 8 long, step count 16): brushing step 12 must be a silent no-op, not a crash. Pinned by `PatternViewBrushTests.phaseOutOfRangeIsNoOp` in Task 4.
5. **Switching a generated track with a ROTATE offset back to Manual via the picker** must leave Manual with offset 0 (Manual invariant). Pinned by `PatternViewBrushTests.pickerToManualClearsOffset` in Task 4.

---

## File Structure

| File | Status | Responsibility |
|---|---|---|
| `Sources/GroovyBox/Sequencer/StepFill.swift` | Create | Fill presets and their step rule |
| `Sources/GroovyBox/Sequencer/BrushStroke.swift` | Create | `GridCell`; stroke paint/erase value, visited set, line interpolation |
| `Sources/GroovyBox/Sequencer/GridHitTester.swift` | Create | Point -> `GridCell` from measured row frames |
| `Sources/GroovyBox/Sequencer/PatternView.swift` | Modify | Brush / fill / shift / convert mutations; Manual offset invariant; legacy load bake; remove `rotateManualSteps` |
| `Sources/GroovyBox/Views/TrackRow.swift` | Modify | `MultiStepCell` becomes non-button with accessibility; row reports cell-area frame |
| `Sources/GroovyBox/Views/SequencerGrid.swift` | Modify | Owns the drag gesture, current stroke, frames preference |
| `Sources/GroovyBox/ContentView.swift` | Modify | Return key calls `toggleCell` |
| `Sources/GroovyBox/Views/EditorPanel.swift` | Modify | Mini step lane calls `toggleCell` |
| `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift` | Modify | FILL + SHIFT groups, knob removed |
| `Tests/GroovyBoxTests/StepFillTests.swift` | Create | |
| `Tests/GroovyBoxTests/BrushStrokeTests.swift` | Create | |
| `Tests/GroovyBoxTests/GridHitTesterTests.swift` | Create | |
| `Tests/GroovyBoxTests/PatternViewBrushTests.swift` | Create | |
| Docs (Task 7) | Modify | `docs/UI_GUIDELINES.md`, `docs/engines/RHYTHM_ALGORITHMS.md`, `README.md`, `docs/testing.md`, `TODO.md` |

---

### Task 1: StepFill

**Files:**
- Create: `Sources/GroovyBox/Sequencer/StepFill.swift`
- Test: `Tests/GroovyBoxTests/StepFillTests.swift`

**Interfaces:**
- Produces: `enum StepFill: CaseIterable, Hashable` with cases `fourOnFloor, eighths, sixteenths, offbeat, backbeat, clear`; `var label: String`; `var help: String`; `func pattern(count: Int) -> [Bool]`.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import GroovyBox

@Suite("StepFill")
struct StepFillTests {
    /// 0-based indices that are on.
    private func hits(_ pattern: [Bool]) -> [Int] {
        pattern.indices.filter { pattern[$0] }
    }

    @Test("Each fill on 16 steps")
    func sixteen() {
        #expect(hits(StepFill.fourOnFloor.pattern(count: 16)) == [0, 4, 8, 12])
        #expect(hits(StepFill.eighths.pattern(count: 16)) == [0, 2, 4, 6, 8, 10, 12, 14])
        #expect(hits(StepFill.sixteenths.pattern(count: 16)) == Array(0..<16))
        #expect(hits(StepFill.offbeat.pattern(count: 16)) == [2, 6, 10, 14])
        #expect(hits(StepFill.backbeat.pattern(count: 16)) == [4, 12])
        #expect(hits(StepFill.clear.pattern(count: 16)).isEmpty)
    }

    @Test("Fills scale with pattern length")
    func otherLengths() {
        #expect(hits(StepFill.fourOnFloor.pattern(count: 12)) == [0, 4, 8])
        #expect(hits(StepFill.backbeat.pattern(count: 12)) == [4])
        #expect(hits(StepFill.offbeat.pattern(count: 32)) == [2, 6, 10, 14, 18, 22, 26, 30])
        #expect(StepFill.fourOnFloor.pattern(count: 32).count == 32)
    }

    @Test("Degenerate lengths")
    func degenerate() {
        #expect(StepFill.fourOnFloor.pattern(count: 1) == [true])
        #expect(StepFill.offbeat.pattern(count: 1) == [false])
        #expect(StepFill.clear.pattern(count: 1) == [false])
        #expect(StepFill.sixteenths.pattern(count: 0).isEmpty)
    }

    @Test("Every fill has a label and help text")
    func labels() {
        #expect(StepFill.allCases.map(\.label) == ["4/4", "8ths", "16ths", "Offbeat", "Backbeat", "Clear"])
        for fill in StepFill.allCases {
            #expect(!fill.help.isEmpty)
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter StepFillTests`
Expected: build failure, `cannot find 'StepFill' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import Foundation

/// One-click fill presets for the Manual rhythm panel. A fill replaces
/// the row's on/off steps over the full pattern length; velocities and
/// notes are left alone (see `PatternView.applyFill`).
enum StepFill: CaseIterable, Hashable {
    case fourOnFloor, eighths, sixteenths, offbeat, backbeat, clear

    var label: String {
        switch self {
        case .fourOnFloor: return "4/4"
        case .eighths: return "8ths"
        case .sixteenths: return "16ths"
        case .offbeat: return "Offbeat"
        case .backbeat: return "Backbeat"
        case .clear: return "Clear"
        }
    }

    var help: String {
        switch self {
        case .fourOnFloor: return "Four-on-the-floor: every 4th step from step 1. Replaces the row."
        case .eighths: return "Eighths: every 2nd step from step 1. Replaces the row."
        case .sixteenths: return "Sixteenths: every step. Replaces the row."
        case .offbeat: return "Offbeat: every 4th step from step 3 (the off-beat hats). Replaces the row."
        case .backbeat: return "Backbeat: every 8th step from step 5 (snare on 2 and 4). Replaces the row."
        case .clear: return "Clear every step in the row."
        }
    }

    /// (start, interval) in 0-based steps; nil for `clear`.
    private var rule: (start: Int, interval: Int)? {
        switch self {
        case .fourOnFloor: return (0, 4)
        case .eighths: return (0, 2)
        case .sixteenths: return (0, 1)
        case .offbeat: return (2, 4)
        case .backbeat: return (4, 8)
        case .clear: return nil
        }
    }

    /// Step `i` is on when `i >= start && (i - start) % interval == 0`.
    func pattern(count: Int) -> [Bool] {
        guard count > 0 else { return [] }
        guard let rule else { return [Bool](repeating: false, count: count) }
        return (0..<count).map { $0 >= rule.start && ($0 - rule.start) % rule.interval == 0 }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter StepFillTests`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/StepFill.swift Tests/GroovyBoxTests/StepFillTests.swift
git commit -m "feat: StepFill presets for the Manual panel

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: GridCell and BrushStroke

**Files:**
- Create: `Sources/GroovyBox/Sequencer/BrushStroke.swift`
- Test: `Tests/GroovyBoxTests/BrushStrokeTests.swift`

**Interfaces:**
- Produces:
  - `struct GridCell: Hashable { let row: Int; let step: Int }`
  - `struct BrushStroke` with `init(start: GridCell, startState: Bool)`, `let value: Bool`, `let start: GridCell`, `mutating func extend(to target: GridCell) -> [GridCell]`.
- Contract: `init` marks `start` visited and does NOT return it; the caller applies `start` itself. `extend` returns cells newly reached since the last target (interpolated along the line, in stroke order), skipping visited cells, and always advances the "last" position to `target`.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import GroovyBox

@Suite("BrushStroke")
struct BrushStrokeTests {
    private func c(_ row: Int, _ step: Int) -> GridCell { GridCell(row: row, step: step) }

    @Test("First cell decides paint vs erase")
    func paintOrErase() {
        #expect(BrushStroke(start: c(0, 0), startState: false).value == true)
        #expect(BrushStroke(start: c(0, 0), startState: true).value == false)
    }

    @Test("A click with no movement yields no further cells")
    func clickIsOneCell() {
        var stroke = BrushStroke(start: c(2, 5), startState: false)
        #expect(stroke.start == c(2, 5))
        #expect(stroke.extend(to: c(2, 5)).isEmpty)
    }

    @Test("A fast horizontal jump fills the skipped cells")
    func horizontalJump() {
        var stroke = BrushStroke(start: c(0, 0), startState: false)
        #expect(stroke.extend(to: c(0, 5)) == [c(0, 1), c(0, 2), c(0, 3), c(0, 4), c(0, 5)])
    }

    @Test("Each cell is applied once, even when revisited")
    func onceEach() {
        var stroke = BrushStroke(start: c(0, 0), startState: false)
        _ = stroke.extend(to: c(0, 3))
        #expect(stroke.extend(to: c(0, 1)).isEmpty)
        #expect(stroke.extend(to: c(0, 0)).isEmpty)
        #expect(stroke.extend(to: c(0, 4)) == [c(0, 4)])
    }

    @Test("A diagonal across rows interpolates a connected line")
    func diagonal() {
        var stroke = BrushStroke(start: c(0, 0), startState: false)
        #expect(stroke.extend(to: c(2, 4)) == [c(1, 1), c(1, 2), c(2, 3), c(2, 4)])
    }

    @Test("Moving left and up works the same as right and down")
    func reverseDirection() {
        var stroke = BrushStroke(start: c(3, 6), startState: true)
        #expect(stroke.extend(to: c(3, 3)) == [c(3, 5), c(3, 4), c(3, 3)])
        #expect(stroke.extend(to: c(1, 3)) == [c(2, 3), c(1, 3)])
    }

    @Test("A stroke resumes from its last cell after leaving the grid")
    func resumesAfterGap() {
        // The grid skips extend() while the pointer is outside every cell
        // (hit-test returns nil); on re-entry the line is drawn from the
        // last cell reached, so the cells in between are still painted.
        var stroke = BrushStroke(start: c(0, 0), startState: false)
        _ = stroke.extend(to: c(0, 2))
        #expect(stroke.extend(to: c(0, 6)) == [c(0, 3), c(0, 4), c(0, 5), c(0, 6)])
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter BrushStrokeTests`
Expected: build failure, `cannot find 'GridCell' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import Foundation

/// A cell of the sequencer grid: `row` indexes `Const.tracks`, `step`
/// is the 0-based step.
struct GridCell: Hashable {
    let row: Int
    let step: Int
}

/// One brush stroke over the grid. The first cell decides whether the
/// stroke paints (it was off) or erases (it was on); every cell the
/// stroke reaches afterwards is reported once so the caller can set it
/// to `value`. Pure value type -- no UI, no pattern access.
struct BrushStroke {
    /// The state every touched cell is set to.
    let value: Bool
    /// The cell the stroke started on. The caller applies it itself.
    let start: GridCell

    private var last: GridCell
    private var visited: Set<GridCell>

    init(start: GridCell, startState: Bool) {
        self.value = !startState
        self.start = start
        self.last = start
        self.visited = [start]
    }

    /// Cells newly reached moving from the previous position to
    /// `target`, including the cells in between (so a fast drag leaves
    /// no holes), in stroke order. Already-visited cells are skipped.
    mutating func extend(to target: GridCell) -> [GridCell] {
        let dr = target.row - last.row
        let ds = target.step - last.step
        let n = max(abs(dr), abs(ds))
        defer { last = target }
        guard n > 0 else { return [] }
        var reached: [GridCell] = []
        for i in 1...n {
            let t = Double(i) / Double(n)
            let cell = GridCell(row: last.row + Int((Double(dr) * t).rounded()),
                                step: last.step + Int((Double(ds) * t).rounded()))
            if visited.insert(cell).inserted {
                reached.append(cell)
            }
        }
        return reached
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter BrushStrokeTests`
Expected: PASS (7 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/BrushStroke.swift Tests/GroovyBoxTests/BrushStrokeTests.swift
git commit -m "feat: BrushStroke with gap-filling across grid cells

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: GridHitTester

**Files:**
- Create: `Sources/GroovyBox/Sequencer/GridHitTester.swift`
- Test: `Tests/GroovyBoxTests/GridHitTesterTests.swift`

**Interfaces:**
- Consumes: `GridCell` (Task 2).
- Produces: `struct GridHitTester { let rows: [CGRect]; let steps: Int; let spacing: CGFloat; func cell(at point: CGPoint) -> GridCell? }`. `rows[i]` is the cell-area frame of row `i` (order of `Const.tracks`); a missing row is `CGRect.null`.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
import CoreGraphics
@testable import GroovyBox

@Suite("GridHitTester")
struct GridHitTesterTests {
    // 16 steps, 4 pt spacing, 316 pt wide: pitch = (316 + 4) / 16 = 20,
    // cell width 16, gap 4. Rows 20 pt tall with a 4 pt gap.
    private let tester = GridHitTester(
        rows: [CGRect(x: 100, y: 0, width: 316, height: 20),
               CGRect(x: 100, y: 24, width: 316, height: 20)],
        steps: 16, spacing: 4)

    @Test("A point inside a cell maps to that cell")
    func insideCell() {
        #expect(tester.cell(at: CGPoint(x: 105, y: 10)) == GridCell(row: 0, step: 0))
        #expect(tester.cell(at: CGPoint(x: 120, y: 10)) == GridCell(row: 0, step: 1))
        #expect(tester.cell(at: CGPoint(x: 415, y: 10)) == GridCell(row: 0, step: 15))
        #expect(tester.cell(at: CGPoint(x: 105, y: 30)) == GridCell(row: 1, step: 0))
    }

    @Test("A horizontal gap maps to the cell on its left")
    func horizontalGap() {
        #expect(tester.cell(at: CGPoint(x: 117, y: 10)) == GridCell(row: 0, step: 0))
    }

    @Test("Vertical gaps and points outside the area map to nil")
    func outside() {
        #expect(tester.cell(at: CGPoint(x: 105, y: 22)) == nil)   // between rows
        #expect(tester.cell(at: CGPoint(x: 99, y: 10)) == nil)    // pill column
        #expect(tester.cell(at: CGPoint(x: 416, y: 10)) == nil)   // past the last cell
        #expect(tester.cell(at: CGPoint(x: 105, y: -1)) == nil)   // beat-marker strip
    }

    @Test("A wider leading pill (larger Dynamic Type) still maps correctly")
    func widerPill() {
        let shifted = GridHitTester(rows: [CGRect(x: 140, y: 0, width: 316, height: 20)],
                                    steps: 16, spacing: 4)
        #expect(shifted.cell(at: CGPoint(x: 145, y: 10)) == GridCell(row: 0, step: 0))
        #expect(shifted.cell(at: CGPoint(x: 105, y: 10)) == nil)
    }

    @Test("Missing rows and zero steps never match")
    func degenerate() {
        let missing = GridHitTester(rows: [.null], steps: 16, spacing: 4)
        #expect(missing.cell(at: CGPoint(x: 0, y: 0)) == nil)
        let empty = GridHitTester(rows: [CGRect(x: 0, y: 0, width: 100, height: 20)],
                                  steps: 0, spacing: 4)
        #expect(empty.cell(at: CGPoint(x: 5, y: 5)) == nil)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter GridHitTesterTests`
Expected: build failure, `cannot find 'GridHitTester' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import CoreGraphics

/// Maps a point in the sequencer grid's coordinate space to a cell.
/// Built from the measured cell-area frame of each row (never from
/// hard-coded layout constants), so a wider track pill under a larger
/// Dynamic Type size does not break hit-testing.
struct GridHitTester {
    /// Cell-area frame per row, in `Const.tracks` order. `.null` for a
    /// row that has not reported its frame yet.
    let rows: [CGRect]
    /// Number of step columns drawn per row.
    let steps: Int
    /// Horizontal spacing between cells.
    let spacing: CGFloat

    /// The cell under `point`, or nil outside every cell area (the gap
    /// between rows, the pill column, the beat-marker strip). A point
    /// in the gap between two cells counts as the cell on its left.
    func cell(at point: CGPoint) -> GridCell? {
        guard steps > 0 else { return nil }
        guard let row = rows.firstIndex(where: { frame in
            !frame.isNull && point.y >= frame.minY && point.y < frame.maxY
        }) else { return nil }
        let frame = rows[row]
        guard point.x >= frame.minX, point.x < frame.maxX else { return nil }
        let pitch = (frame.width + spacing) / CGFloat(steps)
        let step = min(Int((point.x - frame.minX) / pitch), steps - 1)
        return GridCell(row: row, step: step)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter GridHitTesterTests`
Expected: PASS (5 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/GridHitTester.swift Tests/GroovyBoxTests/GridHitTesterTests.swift
git commit -m "feat: GridHitTester maps grid points to cells

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: PatternView brush, fill, shift, convert

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`
  - Mutations section (around `toggleStep`, line ~121)
  - `setRhythmMode` manual branch (line ~219-228)
  - private `rotated(_:by:)` helper (line ~335)
  - `loadPreset` (line ~367, after `rhythmMode` is assigned, line ~394)
- Test: `Tests/GroovyBoxTests/PatternViewBrushTests.swift`

**Interfaces:**
- Consumes: `StepFill` (Task 1).
- Produces (all on `PatternView`, used by Tasks 5 and 6):
  - `func brushState(track: String, step: Int) -> Bool`
  - `func applyBrush(track: String, step: Int, active: Bool)`
  - `func convertToManual(track: String)`
  - `func toggleCell(track: String, step: Int)`
  - `func applyFill(track: String, _ fill: StepFill)`
  - `func shiftManual(track: String, by amount: Int)` (positive = right: step `i` moves to `i + amount`)
- Keep `toggleStep`, `togglePhaseSource`, `setStep` (used by `SequencerEngine`, `PitchEditor`, tests). Keep `rotateManualSteps` for now; Task 6 removes it with its only caller.

Behaviour (from the spec):
- `brushState`: Phase rows read `source[step]` (false if `step >= source.count`); all other rows read `steps[step]`.
- `applyBrush`: no-op if `brushState == active` (no write, no conversion). Phase: set `source[step]`, regenerate (out-of-range step is a no-op). Manual: set step, `manualSteps = steps`. Any other mode: `convertToManual` then set the step.
- `convertToManual`: keep displayed `steps`; `rhythmMode = .manual`; `stemA = stemB = nil`; `patternOffset = 0`; `manualSteps = steps`; `needsSwap = true`; fire `onDriftInputsChanged` if the track was multi-stem.
- `applyFill` / `shiftManual`: convert first if the track is not Manual. Fill replaces `steps` only. Shift rotates `steps`, `velocities`, `notes`. Both sync `manualSteps`.
- `setRhythmMode(.manual)`: also set `patternOffset = 0`.
- `loadPreset`: a Manual track gets `patternOffset = 0` (its saved `steps` are already as displayed).

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import GroovyBox

/// Reference box so the drift hook can record calls.
private final class BrushHookRecorder {
    var calls: [String] = []
}

@Suite("PatternView brush, fill, and shift")
struct PatternViewBrushTests {
    private func idx(_ pv: PatternView, _ track: String) -> Int {
        pv.pending.trackIndex(for: track)!
    }

    private func hits(_ steps: [Bool]) -> [Int] {
        steps.indices.filter { steps[$0] }
    }

    @Test("Brushing a Manual row sets the step and keeps manualSteps in sync")
    func brushManual() {
        let pv = PatternView()
        pv.applyBrush(track: "kick", step: 3, active: true)
        #expect(pv.steps(for: "kick")[3])
        #expect(pv.pending.tracks[idx(pv, "kick")].manualSteps == pv.steps(for: "kick"))
        pv.applyBrush(track: "kick", step: 3, active: false)
        #expect(!pv.steps(for: "kick")[3])
    }

    @Test("Brushing a generated row converts it to Manual with exactly the displayed steps")
    func brushConvertsGenerated() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.setPatternOffset(track: "kick", offset: 2)
        let shown = pv.steps(for: "kick")
        let target = shown.firstIndex(of: false)!

        pv.applyBrush(track: "kick", step: target, active: true)

        guard case .manual = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Manual"); return
        }
        var expected = shown
        expected[target] = true
        #expect(pv.steps(for: "kick") == expected)
        #expect(pv.patternOffset(for: "kick") == 0)
        #expect(pv.pending.tracks[idx(pv, "kick")].manualSteps == expected)
    }

    @Test("A brush that changes nothing does not convert a generated row")
    func noOpDoesNotConvert() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        let on = pv.steps(for: "kick").firstIndex(of: true)!
        pv.applyBrush(track: "kick", step: on, active: true)
        guard case .euclidean = pv.rhythmMode(for: "kick") else {
            Issue.record("should still be Euclidean"); return
        }
    }

    @Test("Converting Polyrhythm drops its stems and fires the drift hook")
    func convertPolyrhythm() {
        let pv = PatternView()
        let rec = BrushHookRecorder()
        pv.onDriftInputsChanged = { rec.calls.append($0) }
        pv.setRhythmMode(track: "kick", mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)))
        rec.calls.removeAll()

        let shown = pv.steps(for: "kick")
        pv.toggleCell(track: "kick", step: shown.firstIndex(of: false)!)

        #expect(pv.stemA(for: "kick") == nil)
        #expect(pv.stemB(for: "kick") == nil)
        #expect(rec.calls == ["kick"])
    }

    @Test("Brushing a Phase row edits its source and keeps Phase")
    func brushPhase() {
        let pv = PatternView()
        let source = [Bool](repeating: false, count: 16)
        pv.setRhythmMode(track: "kick", mode: .phase(PhaseGenerator(source: source, offset: 2)))
        #expect(pv.brushState(track: "kick", step: 0) == false)

        pv.applyBrush(track: "kick", step: 0, active: true)

        guard case .phase(let gen) = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Phase"); return
        }
        #expect(gen.source[0])
        #expect(pv.brushState(track: "kick", step: 0) == true)
    }

    @Test("Brushing past a short Phase source is a silent no-op")
    func phaseOutOfRangeIsNoOp() {
        let pv = PatternView()
        let source = [Bool](repeating: false, count: 8)
        pv.setRhythmMode(track: "kick", mode: .phase(PhaseGenerator(source: source, offset: 1)))
        let before = pv.steps(for: "kick")
        #expect(pv.brushState(track: "kick", step: 12) == false)
        pv.applyBrush(track: "kick", step: 12, active: true)
        #expect(pv.steps(for: "kick") == before)
        guard case .phase(let gen) = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Phase"); return
        }
        #expect(gen.source.count == 8)
    }

    @Test("toggleCell flips a cell and flips it back")
    func toggleCell() {
        let pv = PatternView()
        pv.toggleCell(track: "snare", step: 4)
        #expect(pv.steps(for: "snare")[4])
        pv.toggleCell(track: "snare", step: 4)
        #expect(!pv.steps(for: "snare")[4])
    }

    @Test("A fill replaces steps but keeps velocities and notes")
    func fillKeepsVelocitiesAndNotes() {
        let pv = PatternView()
        pv.applyBrush(track: "bass", step: 1, active: true)
        pv.setVelocity(track: "bass", step: 0, velocity: 0.3)
        pv.setNote(track: "bass", step: 1, note: "E2")

        pv.applyFill(track: "bass", .fourOnFloor)

        #expect(hits(pv.steps(for: "bass")) == [0, 4, 8, 12])
        #expect(pv.velocity(track: "bass", step: 0) == Double(Float(0.3)))
        #expect(pv.notes(for: "bass")[1] == "E2")
        #expect(pv.pending.tracks[idx(pv, "bass")].manualSteps == pv.steps(for: "bass"))
    }

    @Test("A fill covers the full pattern length, not just the visible 16")
    func fillCoversFullLength() {
        let pv = PatternView()
        pv.setStepCount(32)
        pv.applyFill(track: "kick", .fourOnFloor)
        #expect(hits(pv.steps(for: "kick")) == [0, 4, 8, 12, 16, 20, 24, 28])
    }

    @Test("A fill on a generated row converts it to Manual")
    func fillConverts() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.applyFill(track: "kick", .backbeat)
        guard case .manual = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Manual"); return
        }
        #expect(hits(pv.steps(for: "kick")) == [4, 12])
    }

    @Test("Shift moves steps, velocities and notes together and wraps")
    func shiftMovesEverything() {
        let pv = PatternView()
        pv.applyBrush(track: "bass", step: 0, active: true)
        pv.applyBrush(track: "bass", step: 15, active: true)
        pv.setVelocity(track: "bass", step: 0, velocity: 0.3)
        pv.setNote(track: "bass", step: 0, note: "E2")

        pv.shiftManual(track: "bass", by: 1)

        #expect(hits(pv.steps(for: "bass")) == [0, 1])          // 15 wrapped to 0
        #expect(pv.velocity(track: "bass", step: 1) == Double(Float(0.3)))
        #expect(pv.notes(for: "bass")[1] == "E2")
        #expect(pv.pending.tracks[idx(pv, "bass")].manualSteps == pv.steps(for: "bass"))

        pv.shiftManual(track: "bass", by: -1)
        #expect(hits(pv.steps(for: "bass")) == [0, 15])
        #expect(pv.notes(for: "bass")[0] == "E2")
    }

    @Test("Shift wraps over the full length at 32 steps")
    func shiftWrapsAt32() {
        let pv = PatternView()
        pv.setStepCount(32)
        pv.applyBrush(track: "kick", step: 31, active: true)
        pv.shiftManual(track: "kick", by: 1)
        #expect(hits(pv.steps(for: "kick")) == [0])
    }

    @Test("Switching to Manual via the picker clears the rotate offset")
    func pickerToManualClearsOffset() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.setPatternOffset(track: "kick", offset: 3)
        pv.setRhythmMode(track: "kick", mode: .manual)
        #expect(pv.patternOffset(for: "kick") == 0)
    }

    @Test("A legacy preset with a Manual offset loads with the same steps and offset 0")
    func legacyManualOffsetBaked() {
        var steps = [Bool](repeating: false, count: 16)
        steps[2] = true
        steps[6] = true
        let preset = GroovyPreset(
            bpm: 120,
            groove: "Straight",
            stepCount: 16,
            bassNotes: [String](repeating: "C2", count: 16),
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: steps,
                    velocities: [Float](repeating: 1.0, count: 16),
                    gain: 1.0,
                    muted: false,
                    patternOffset: 2,
                    panSpread: 0.6,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .manual),
                    synthParams: [:],
                    engineName: "DualOscNoise"
                )
            ]
        )
        let pv = PatternView()
        pv.loadPreset(preset)

        #expect(pv.steps(for: "kick") == steps)
        #expect(pv.patternOffset(for: "kick") == 0)

        // No compounding: one shift moves every hit exactly one step.
        pv.shiftManual(track: "kick", by: 1)
        #expect(hits(pv.steps(for: "kick")) == [3, 7])
    }
}
```

Before running: check the `GroovyPreset` initializer label list against `Sources/GroovyBox/Models/GroovyPreset.swift` and `PresetTests.presetEngineAndName` (which builds one the same way). If the initializer requires more labels, add them with the defaults that test uses.

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter PatternViewBrushTests`
Expected: build failure, `value of type 'PatternView' has no member 'applyBrush'` (and the other new members).

- [ ] **Step 3: Make `rotated` generic**

In `PatternView.swift`, replace the private helper

```swift
    private func rotated(_ arr: [Bool], by amount: Int) -> [Bool] {
```

with

```swift
    private func rotated<T>(_ arr: [T], by amount: Int) -> [T] {
```

The body is unchanged. Existing `[Bool]` callers keep compiling.

- [ ] **Step 4: Add the brush / fill / shift API**

Add directly after `toggleStep(track:step:)` in the "Mutations" section:

```swift
    // MARK: - Brush, fill, shift

    /// The state a brush stroke decides paint vs erase from: Phase's
    /// source step for Phase rows, the step itself for every other row.
    func brushState(track: String, step: Int) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        if case .phase(let gen) = pending.tracks[idx].rhythmMode {
            return step < gen.source.count && gen.source[step]
        }
        guard step < pending.tracks[idx].steps.count else { return false }
        return pending.tracks[idx].steps[step]
    }

    /// Set one cell to `active` the way the brush does. No-op when the
    /// cell is already in that state (no write, no conversion). Phase
    /// rows edit their source; Manual rows set the step; any other
    /// generated row is converted to Manual first.
    func applyBrush(track: String, step: Int, active: Bool) {
        guard let idx = pending.trackIndex(for: track) else { return }
        guard brushState(track: track, step: step) != active else { return }

        if case .phase(var gen) = pending.tracks[idx].rhythmMode {
            guard step < gen.source.count else { return }
            gen.source[step] = active
            pending.tracks[idx].rhythmMode = .phase(gen)
            regenerateSteps(trackIndex: idx)
            return
        }
        guard step < pending.tracks[idx].steps.count else { return }
        if !isManual(trackIndex: idx) {
            convertToManual(track: track)
        }
        pending.tracks[idx].steps[step] = active
        pending.tracks[idx].manualSteps = pending.tracks[idx].steps
        needsSwap = true
    }

    /// Flip one cell -- a one-cell brush stroke. Used by clicks, the
    /// Return key, and VoiceOver.
    func toggleCell(track: String, step: Int) {
        applyBrush(track: track, step: step, active: !brushState(track: track, step: step))
    }

    /// Turn a generated track into a Manual one that plays exactly what
    /// it showed: rotation baked into `steps`, offset 0, stems dropped.
    func convertToManual(track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let wasMultiStem = isMultiStem(trackIndex: idx)
        pending.tracks[idx].rhythmMode = .manual
        pending.tracks[idx].stemA = nil
        pending.tracks[idx].stemB = nil
        pending.tracks[idx].patternOffset = 0
        pending.tracks[idx].manualSteps = pending.tracks[idx].steps
        needsSwap = true
        if wasMultiStem { onDriftInputsChanged?(track) }
    }

    /// Replace the row's on/off steps with `fill` over the full pattern
    /// length. Velocities and notes stay where they are.
    func applyFill(track: String, _ fill: StepFill) {
        guard let idx = pending.trackIndex(for: track) else { return }
        if !isManual(trackIndex: idx) { convertToManual(track: track) }
        pending.tracks[idx].steps = fill.pattern(count: pending.stepCount)
        pending.tracks[idx].manualSteps = pending.tracks[idx].steps
        needsSwap = true
    }

    /// Rotate the row by `amount` steps (positive = later). Velocities
    /// and notes move with their hits.
    func shiftManual(track: String, by amount: Int) {
        guard let idx = pending.trackIndex(for: track) else { return }
        if !isManual(trackIndex: idx) { convertToManual(track: track) }
        pending.tracks[idx].steps = rotated(pending.tracks[idx].steps, by: amount)
        pending.tracks[idx].velocities = rotated(pending.tracks[idx].velocities, by: amount)
        pending.tracks[idx].notes = rotated(pending.tracks[idx].notes, by: amount)
        pending.tracks[idx].manualSteps = pending.tracks[idx].steps
        needsSwap = true
    }

    private func isManual(trackIndex idx: Int) -> Bool {
        if case .manual = pending.tracks[idx].rhythmMode { return true }
        return false
    }
```

- [ ] **Step 5: Manual offset invariant in `setRhythmMode`**

In `setRhythmMode`, in the `if case .manual = mode { ... }` branch, add `pending.tracks[idx].patternOffset = 0` right after `pending.tracks[idx].steps = pending.tracks[idx].manualSteps`:

```swift
        if case .manual = mode {
            let wasMultiStem = isMultiStem(trackIndex: idx)
            pending.tracks[idx].steps = pending.tracks[idx].manualSteps
            pending.tracks[idx].patternOffset = 0
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
            needsSwap = true
            if wasMultiStem { onDriftInputsChanged?(track) }
            return
        }
```

- [ ] **Step 6: Bake legacy Manual offsets in `loadPreset`**

In `loadPreset`, directly after `pending.tracks[idx].rhythmMode = mode`, add:

```swift
            // Presets save `steps` as displayed (rotation applied). Manual
            // has no offset of its own any more, so drop a legacy one --
            // playback is identical and later edits no longer compound it.
            if case .manual = mode {
                pending.tracks[idx].patternOffset = 0
            }
```

(`SessionPersistence.restoreOrSeed` restores through `loadPreset`, so the session path is covered too.)

- [ ] **Step 7: Run the new tests**

Run: `swift test --filter PatternViewBrushTests`
Expected: PASS (15 tests).

- [ ] **Step 8: Run the full suite**

Run: `swift test`
Expected: all tests pass (was 583 before this branch, plus the new ones). If an existing test asserted that Manual keeps a nonzero `patternOffset`, it encodes the old buggy behaviour: update it to expect 0 and say so in the commit message.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Sequencer/PatternView.swift Tests/GroovyBoxTests/PatternViewBrushTests.swift
git commit -m "feat: PatternView brush, fill, shift, convert-to-Manual

Manual now has a single source of truth: patternOffset is always 0 and
manualSteps tracks steps, fixing rotate -> click -> rotate compounding.
Legacy presets with a Manual offset load with identical steps.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: Grid brush gesture

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift` (cell `ForEach` at lines ~100-130; `MultiStepCell` at ~160-227)
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift` (whole file, 53 lines)
- Modify: `Sources/GroovyBox/ContentView.swift` (Return handler, lines ~61-68)
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift` (mini lane button action, lines ~307-316)

**Interfaces:**
- Consumes: `GridCell`, `BrushStroke` (Task 2); `GridHitTester` (Task 3); `PatternView.brushState`, `applyBrush`, `toggleCell` (Task 4).
- Produces: `struct CellAreaFramesKey: PreferenceKey` (`[String: CGRect]`); `SequencerGrid.coordinateSpaceName: String`.

No unit tests for SwiftUI layout here: the logic under the gesture is already covered by Tasks 2-4. Verification is a build plus the manual check in Step 7.

- [ ] **Step 1: `MultiStepCell` stops being a Button**

In `TrackRow.swift`, replace the `MultiStepCell` stored properties' last line and its `body`:

Replace

```swift
    let cursorColor: Color
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            RoundedRectangle(cornerRadius: 8)
                .fill(fillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            isCursor && cursorVisible ? cursorColor : Color.clear,
                            lineWidth: 1.5
                        )
                )
        }
        .buttonStyle(.plain)
    }
```

with

```swift
    let cursorColor: Color
    /// VoiceOver label, e.g. "KICK step 5, on".
    let accessibilityText: String
    /// VoiceOver activate. Pointer input is handled by the grid's brush
    /// gesture (`SequencerGrid`), not by the cell.
    let onActivate: () -> Void

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(fillColor)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(borderColor, lineWidth: borderWidth)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        isCursor && cursorVisible ? cursorColor : Color.clear,
                        lineWidth: 1.5
                    )
            )
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onActivate() }
    }
```

- [ ] **Step 2: `TrackRow` passes the new cell arguments and reports its cell-area frame**

In `TrackRow.body`, replace the cell `HStack(spacing: 4) { ForEach ... }` block (from `HStack(spacing: 4) {` through its closing `.opacity(isSilenced ? 0.4 : 1)`) with:

```swift
            HStack(spacing: 4) {
                ForEach(0..<Const.steps, id: \.self) { step in
                    let isActive = patternView.isStepActive(track: track, step: step)
                    let velocity = patternView.velocity(track: track, step: step)
                    let stemAOn = stemASteps.map { step < $0.count && $0[step] } ?? false
                    let stemBOn = stemBSteps.map { step < $0.count && $0[step] } ?? false
                    let isMultiStem = stemASteps != nil

                    MultiStepCell(
                        isActive: isActive,
                        velocity: velocity,
                        isCurrent: step == currentStep,
                        isBeat: step % 4 == 0,
                        color: trackColor,
                        isMultiStem: isMultiStem,
                        stemAOn: stemAOn,
                        stemBOn: stemBOn,
                        isCursor: isSelected && step == cursorStep,
                        cursorVisible: cursorVisible,
                        cursorColor: theme.accent,
                        accessibilityText: "\(label) step \(step + 1), \(isActive ? "on" : "off")",
                        onActivate: {
                            patternView.toggleCell(track: track, step: step)
                            onCellClick(step)
                        }
                    )
                }
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: CellAreaFramesKey.self,
                        value: [track: geo.frame(in: .named(SequencerGrid.coordinateSpaceName))]
                    )
                }
            )
            .opacity(isSilenced ? 0.4 : 1)
```

At the bottom of `TrackRow.swift`, add:

```swift
/// Each row's cell-area frame in the grid's coordinate space, keyed by
/// track name. `SequencerGrid` builds its `GridHitTester` from these.
struct CellAreaFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}
```

If the compiler rejects `static let defaultValue` under Swift 6 concurrency checking, use `static var defaultValue: [String: CGRect] { [:] }` instead.

- [ ] **Step 3: `SequencerGrid` owns the brush gesture**

Replace `Sources/GroovyBox/Views/SequencerGrid.swift` with:

```swift
import SwiftUI

struct SequencerGrid: View {
    let patternView: PatternView
    /// Read here rather than passed in as an `Int`: `currentStep` changes on
    /// every step while playing, and reading it in the parent's body would
    /// re-render the whole ContentView (including EditorPanel, whose engine
    /// submenu AppKit dismisses when rebuilt).
    let engine: SequencerEngine
    let selectedTrack: String
    let onSelectTrack: (String) -> Void
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (String, Int) -> Void
    @Environment(\.theme) private var theme

    /// Coordinate space the rows report their cell-area frames in and the
    /// brush gesture reads locations in.
    static let coordinateSpaceName = "SequencerGrid"

    @State private var cellAreaFrames: [String: CGRect] = [:]
    /// The stroke in progress, nil between strokes.
    @State private var stroke: BrushStroke?
    /// True when the current drag started outside every cell; the whole
    /// drag is then ignored.
    @State private var strokeIgnored = false

    var body: some View {
        let currentStep = engine.currentStep
        VStack(spacing: 0) {
            // Beat markers
            HStack(spacing: 4) {
                Color.clear.frame(width: 76)
                ForEach(0..<Const.steps, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(step == currentStep
                              ? theme.accent
                              : (step % 4 == 0
                                 ? Color.primary.opacity(0.16)
                                 : Color.primary.opacity(0.08)))
                        .frame(height: 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6)

            // Track rows fill remaining space equally
            ForEach(Const.tracks, id: \.self) { track in
                TrackRow(
                    track: track,
                    patternView: patternView,
                    isSelected: track == selectedTrack,
                    currentStep: currentStep,
                    onSelect: { onSelectTrack(track) },
                    cursorStep: cursorStep,
                    cursorVisible: cursorVisible,
                    onCellClick: { step in onCellClick(track, step) }
                )
                .padding(.vertical, 2)
            }
        }
        .padding(.vertical, 4)
        .coordinateSpace(name: Self.coordinateSpaceName)
        .onPreferenceChange(CellAreaFramesKey.self) { frames in
            cellAreaFrames = frames
        }
        .gesture(
            DragGesture(minimumDistance: 0,
                        coordinateSpace: .named(Self.coordinateSpaceName))
                .onChanged { value in brushChanged(value) }
                .onEnded { _ in
                    stroke = nil
                    strokeIgnored = false
                }
        )
    }

    private var hitTester: GridHitTester {
        GridHitTester(rows: Const.tracks.map { cellAreaFrames[$0] ?? .null },
                      steps: Const.steps, spacing: 4)
    }

    /// Start or continue a stroke. The pattern is written only when the
    /// stroke reaches a new cell (and `applyBrush` skips cells already in
    /// the target state), never once per pointer event.
    private func brushChanged(_ value: DragGesture.Value) {
        let tester = hitTester
        if stroke == nil {
            guard !strokeIgnored else { return }
            guard let start = tester.cell(at: value.startLocation) else {
                strokeIgnored = true
                return
            }
            let track = Const.tracks[start.row]
            let newStroke = BrushStroke(
                start: start,
                startState: patternView.brushState(track: track, step: start.step))
            stroke = newStroke
            onCellClick(track, start.step)
            patternView.applyBrush(track: track, step: start.step, active: newStroke.value)
        }
        guard var current = stroke, let cell = tester.cell(at: value.location) else { return }
        for reached in current.extend(to: cell) {
            patternView.applyBrush(track: Const.tracks[reached.row],
                                   step: reached.step,
                                   active: current.value)
        }
        stroke = current
    }
}
```

If the compiler reports that the `onPreferenceChange` closure cannot mutate main-actor state from a `@Sendable` closure, wrap the body: `MainActor.assumeIsolated { cellAreaFrames = frames }` (SwiftUI delivers preference changes on the main thread).

- [ ] **Step 4: Return key uses `toggleCell`**

In `ContentView.swift`, replace the `.onKeyPress(.return)` body:

```swift
                    .onKeyPress(.return) {
                        let mode = engine.patternView.rhythmMode(for: selectedTrack)
                        if case .manual = mode {
                            engine.patternView.toggleStep(track: selectedTrack, step: cursorStep)
                        } else if case .phase = mode {
                            engine.patternView.togglePhaseSource(track: selectedTrack, step: cursorStep)
                        }
                        return .handled
                    }
```

with

```swift
                    .onKeyPress(.return) {
                        engine.patternView.toggleCell(track: selectedTrack, step: cursorStep)
                        return .handled
                    }
```

- [ ] **Step 5: Editor mini lane uses `toggleCell`**

In `EditorPanel.swift` `editorStepRow`, replace the button action

```swift
                Button {
                    if editable {
                        let mode = patternView.rhythmMode(for: selectedTrack)
                        if case .phase = mode {
                            patternView.togglePhaseSource(track: selectedTrack, step: step)
                        } else {
                            patternView.toggleStep(track: selectedTrack, step: step)
                        }
                    }
                } label: {
```

with

```swift
                Button {
                    if editable {
                        patternView.toggleCell(track: selectedTrack, step: step)
                    }
                } label: {
```

(The existing `editable` gating is unchanged.)

- [ ] **Step 6: Build and run the full suite**

Run: `swift build 2>&1 | grep -E "error:|Build complete"` then `swift test`
Expected: `Build complete!`, all tests pass.

- [ ] **Step 7: Manual verification in the app (report results; do not skip silently)**

Run `swift run` and check, writing down pass/fail for each:
1. Click a Manual cell: toggles. Click again: toggles back.
2. Drag across a row from an empty cell: paints every cell, including when dragging fast. Drag from an active cell: erases.
3. Drag diagonally across several rows: paints a connected line in every row crossed.
4. Start a drag on the beat-marker strip or padding: nothing changes.
5. Click a track pill (selects the track), double-click it (identity popover), click M and S chips (toggle) -- all still work.
6. Drag across a Euclidean row: it becomes Manual (badge disappears, editor shows the Manual panel) with its pattern intact apart from painted cells.
7. Drag across a Phase row: it stays Phase and its pattern updates.
8. Keyboard: arrows move the cursor, Return toggles the cursor cell.
9. VoiceOver (Cmd+F5): a cell reads like "KICK step 5, off"; VO-Space toggles it.
10. System Settings > Accessibility > Display > Text Size at a larger size: repeat 1-3. If hit-testing is off (the wrong cell paints), stop and report it -- that is the spec's trigger for fallback approach B.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Views/TrackRow.swift Sources/GroovyBox/Views/SequencerGrid.swift Sources/GroovyBox/ContentView.swift Sources/GroovyBox/Views/EditorPanel.swift
git commit -m "feat: brush gesture paints and erases across grid rows

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Manual panel FILL and SHIFT

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift` (whole file, 27 lines)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (delete `rotateManualSteps`, line ~343)

**Interfaces:**
- Consumes: `StepFill` (Task 1); `PatternView.applyFill`, `PatternView.shiftManual` (Task 4).
- `EditorPanel` constructs `ManualControls(track:patternView:color:)`; keep that initializer shape.

- [ ] **Step 1: Replace `ManualControls`**

```swift
import SwiftUI

struct ManualControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            group("FILL") {
                ForEach(StepFill.allCases, id: \.self) { fill in
                    Button(fill.label) {
                        patternView.applyFill(track: track, fill)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tooltip(fill.help)
                }
            }

            group("SHIFT") {
                Button {
                    patternView.shiftManual(track: track, by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Shift pattern one step earlier")
                .tooltip("Shift the row one step earlier. The first step wraps to the end; velocities and notes move with their hits.")

                Button {
                    patternView.shiftManual(track: track, by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Shift pattern one step later")
                .tooltip("Shift the row one step later. The last step wraps to the start; velocities and notes move with their hits.")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                content()
            }
        }
    }
}
```

(`color` is unused now but stays in the initializer so `EditorPanel` is untouched.)

- [ ] **Step 2: Delete `rotateManualSteps` from `PatternView`**

Remove the whole method:

```swift
    func rotateManualSteps(track: String, offset: Int) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let baseSteps = pending.tracks[idx].manualSteps
        pending.tracks[idx].steps = rotated(baseSteps, by: offset)
        pending.tracks[idx].patternOffset = offset
        needsSwap = true
    }
```

Run: `command grep -rn "rotateManualSteps" Sources Tests`
Expected: no output.

- [ ] **Step 3: Build and run the full suite**

Run: `swift build 2>&1 | grep -E "error:|Build complete"` then `swift test`
Expected: `Build complete!`, all tests pass.

- [ ] **Step 4: Manual verification (report results)**

`swift run`, select a Manual track:
1. The panel shows FILL (4/4, 8ths, 16ths, Offbeat, Backbeat, Clear) and SHIFT (< >); no ROTATE knob.
2. 4/4 on the kick gives steps 1, 5, 9, 13; Offbeat gives 3, 7, 11, 15; Clear empties the row.
3. Fill 4/4 on the snare, then press > twice: hits land on 3, 7, 11, 15 (the tester's clip).
4. Hover each button: tooltip shows.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift Sources/GroovyBox/Sequencer/PatternView.swift
git commit -m "feat: FILL and SHIFT in the Manual panel, replacing ROTATE

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: Docs

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `docs/engines/RHYTHM_ALGORITHMS.md`
- Modify: `README.md` (Controls section, `## Controls`)
- Modify: `docs/testing.md` (coverage table)
- Modify: `TODO.md`

- [ ] **Step 1: `docs/UI_GUIDELINES.md`** -- add a section `### Step grid: brush input` next to the existing control-pattern sections:

```markdown
### Step grid: brush input

Step cells are not `Button`s. `SequencerGrid` owns one
`DragGesture(minimumDistance: 0)` and hit-tests it with `GridHitTester`
against each row's measured cell-area frame (`CellAreaFramesKey`
preference) -- never against hard-coded layout constants, so Dynamic
Type can widen the track pill safely.

- The first cell decides paint (it was off) or erase (it was on); every
  cell the stroke reaches, in any row, is set once (`BrushStroke`).
- A click is a one-cell stroke. Return and VoiceOver call
  `PatternView.toggleCell`, the same path.
- Write to the pattern only when the stroke reaches a new cell whose
  state differs, never per pointer event.
- Each cell keeps an accessibility label ("KICK step 5, on"), the
  button trait, and an accessibility action.
- Controls that must stay clickable inside a row (track pill, M/S) remain
  `Button`s; SwiftUI gives them priority over the grid gesture.
```

- [ ] **Step 2: `docs/engines/RHYTHM_ALGORITHMS.md`** -- the file has no Manual section yet. Insert this as the first entry under `## Algorithms`, directly before `### Euclidean (Bjorklund)`:

```markdown
### Manual

Steps are entered directly: click, drag to paint or erase (across rows),
Return on the keyboard cursor, or VoiceOver activate.

- **Fills** (Manual panel): 4/4, 8ths, 16ths, Offbeat, Backbeat, Clear.
  A fill replaces the row's on/off steps over the full pattern length;
  velocities and notes stay put. Rule: step `i` is on when
  `i >= start && (i - start) % interval == 0` (`StepFill`).
- **Shift** (`<` / `>`): rotates the row one step; velocities and notes
  move with their hits. Manual has no ROTATE knob and its
  `patternOffset` is always 0 -- `steps` is the single source of truth.
- **Touching a generated track converts it to Manual**, keeping exactly
  what it showed (rotation baked in). Phase is the exception: clicking
  or brushing a Phase row edits its source pattern and it stays Phase.
- **Files:** `AlgorithmControls/ManualControls.swift`,
  `Sequencer/StepFill.swift`, `Sequencer/BrushStroke.swift`,
  `Sequencer/GridHitTester.swift`, `PatternView` (`applyBrush`,
  `applyFill`, `shiftManual`, `convertToManual`, `toggleCell`).
```

Then, in `## Pattern Rotation`, replace the sentences "Each algorithm control view has a ROTATE knob." and "Manual mode is unaffected." with: "Each generated algorithm's control view has a ROTATE knob. Manual uses SHIFT buttons instead and keeps no offset (`patternOffset` is always 0)."

- [ ] **Step 3: `README.md`** -- in the `## Controls` table, replace the row

```markdown
| Click step | Toggle gate (manual mode only) |
```

with

```markdown
| Click step | Toggle the step. On a generated track (not Phase) this switches it to Manual, keeping its pattern; on Phase it edits the source pattern |
| Drag across steps | Paint (start on an empty step) or erase (start on an active step); works across tracks |
| FILL buttons (Manual panel) | Replace the row with 4/4, 8ths, 16ths, Offbeat, Backbeat, or Clear |
| SHIFT `<` `>` (Manual panel) | Move the row one step earlier / later; velocities and notes move with their hits |
```

- [ ] **Step 4: `docs/testing.md`** -- add these rows to the coverage table directly after the `RotationTests` row:

```markdown
| `StepFillTests` | `Sequencer/StepFill` | Each fill at 16/12/32/1 steps; Clear is empty; labels and help text |
| `BrushStrokeTests` | `Sequencer/BrushStroke` | Paint vs erase from the first cell; each cell once; gap filling horizontally, diagonally, in reverse, and after leaving the grid |
| `GridHitTesterTests` | `Sequencer/GridHitTester` | Point to cell; horizontal gap maps left; vertical gap / outside map to nil; wider leading pill still maps |
| `PatternViewBrushTests` | `PatternView` brush / fill / shift | Manual brush syncs `manualSteps`; generated rows convert to Manual with displayed steps; no-op brush keeps generated mode; Polyrhythm drops stems + fires drift hook; Phase edits source (short source is a no-op); fills keep velocities/notes and cover 32 steps; shift moves steps/velocities/notes and wraps; Manual offset is always 0, including legacy presets |
```

- [ ] **Step 5: `TODO.md`** -- under the v0.9 section add a ticked item, and under v0.10 add the deferred follow-ups:

```markdown
- [x] Step brush, fills, and shift (beta feedback, 2026-10-01). Drag paints/erases across rows; Manual panel FILL (4/4, 8ths, 16ths, Offbeat, Backbeat, Clear) and SHIFT `<` `>` replace ROTATE; touching a generated track converts it to Manual (Phase edits its source). Fixes Manual rotate compounding. Spec: `docs/plans/2026-10-01-step-brush-and-fills-design.md`.
```

```markdown
- [ ] Undo (Cmd+Z) for pattern edits -- a stray click can now convert a generated track to Manual, losing its generator settings.
- [ ] Transform section for Manual rows, starting with Invert (flip every step).
- [ ] Show steps beyond 16 in the grid (32/64-step patterns are edited blind today; fills and shift already cover the full length).
- [ ] Velocity painting with the brush.
- [ ] Brush cursor for the step grid.
```

- [ ] **Step 6: Commit**

```bash
git add docs/UI_GUIDELINES.md docs/engines/RHYTHM_ALGORITHMS.md README.md docs/testing.md TODO.md
git commit -m "docs: step brush, fills, and shift

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```
