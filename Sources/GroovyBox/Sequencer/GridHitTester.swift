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
