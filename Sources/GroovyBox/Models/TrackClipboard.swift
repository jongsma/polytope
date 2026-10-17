import Foundation

/// A copied track: its pattern and its sound (engine and params). Mix,
/// FX, name and colour are not part of it.
struct TrackClipboard: Equatable {
    var pattern: TrackPatternState
    var sound: TrackSound
}
