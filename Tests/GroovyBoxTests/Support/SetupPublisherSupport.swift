import Foundation
@testable import GroovyBox

/// Single-pattern forms of the publisher's entry points for tests that
/// publish free-standing tracks: stems (R6) and playing notes come from
/// the tracks themselves, as before multiple patterns. App code passes the
/// all-pattern values (`SequencerEngine.invalidateSetup`, `republishAll`).
extension StreamedSetupPublisher {
    func publishAll(tracks: [TrackState], userParams: [String: [String: Double]]) {
        publishAll(tracks: tracks, userParams: userParams,
                   multiStem: Set(tracks.filter { $0.stemA != nil && $0.stemB != nil }.map(\.name)))
    }

    func invalidate(track: TrackState, userParams: [String: Double]) {
        invalidate(track: track, userParams: userParams,
                   multiStem: track.stemA != nil && track.stemB != nil,
                   playingNotes: Self.playingNotes(track))
    }
}
