import Foundation
@testable import GroovyBox

// MARK: - Test support

extension SequencerPattern {
    /// Every track at length `n` (tests; the app sets lengths per track).
    /// Also updates `publishedMasterLength`, so a by-value pattern handed
    /// straight to `sequencerRender` (no publish) plays the new length.
    mutating func setTrackLengths(_ n: Int) {
        for i in tracks.indices { tracks[i].length = min(max(n, 1), Const.maxSteps) }
        publishedMasterLength = max(1, masterLength)
    }
}

extension PatternView {
    /// Every track at length `n`, as one undo step and one publish (tests).
    func setAllLengths(_ n: Int) {
        let names = pending.tracks.map(\.name)
        edit(PatternEdit(name: "Track Length", tracks: names, coalesceKey: nil, includesSound: false)) {
            for name in names { setLength(n, for: name) }
        }
    }
}
