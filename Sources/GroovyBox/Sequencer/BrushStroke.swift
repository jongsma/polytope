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
