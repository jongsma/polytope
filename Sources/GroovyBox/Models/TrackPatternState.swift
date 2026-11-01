import Foundation

/// One track's pattern as undo/redo and copy/paste see it: the rhythm
/// settings plus the per-step data the grid edits, and the track's
/// length and reset choice (R7), so undo and paste carry both.
struct TrackPatternState: Equatable {
    var mode: RhythmMode
    var offset: Int
    var steps: [Bool]
    var manualSteps: [Bool]
    var velocities: [Float]
    var notes: [String]
    var length: Int = Const.steps
    var resetAtMaster: Bool = false
}

/// One track's sound at a point in history: the engine and its params.
/// Stored by engine name so a restore can switch engines back.
struct TrackSound: Equatable {
    var engineName: String
    var params: [String: Double]
}
