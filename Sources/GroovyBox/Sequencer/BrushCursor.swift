import Foundation

/// The pointer shape over the step grid: what a plain press on the hovered
/// cell would do. Pure model; `SequencerGrid` sets the matching `NSCursor`.
enum BrushCursor: Equatable {
    /// A press paints the step on.
    case pencil
    /// A press erases it (or holds it for velocity).
    case eraser
    /// No brush: past the track's end, outside every cell, or assigning.
    case none

    /// The cursor for `info` (`PatternView.stepCellInfo`, the same facts the
    /// press gesture reads). Phase rows follow their source through
    /// `brushOn`. Shift and held steps are ignored.
    static func forHover(info: StepCellInfo?, assigning: Bool) -> BrushCursor {
        guard !assigning, let info else { return .none }
        return info.brushOn ? .eraser : .pencil
    }
}
