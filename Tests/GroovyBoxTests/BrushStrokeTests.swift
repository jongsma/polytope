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
