import Foundation

/// One track's pattern state as the user sees it: rhythm mode, ROTATE
/// offset, the row as shown, and the remembered Manual row. Input and
/// output of `PatternRandomiser`, the unit `RollHistory` stores, and
/// what `PatternView.restorePattern` applies.
struct PatternSnapshot: Equatable {
    var mode: RhythmMode
    var offset: Int
    var steps: [Bool]
    var manualSteps: [Bool]
}
