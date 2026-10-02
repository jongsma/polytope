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
