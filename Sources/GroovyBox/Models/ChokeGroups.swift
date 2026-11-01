import Foundation

/// User choke groups: tracks in the same group cut each other off. Group
/// 0 is none; 1...`count` are the groups. Keyed by track id (the
/// `Const.tracks` name), never the display name.
enum ChokeGroups {
    /// Number of groups (not counting 0, none).
    static let count = 3

    /// The group a track starts in: the two hats choke each other, as on
    /// a classic drum machine; every other track is in none.
    static func defaultGroup(forTrack id: String) -> Int {
        switch id {
        case "hihat", "openhat": return 1
        default: return 0
        }
    }

    /// `group` limited to 0...`count`.
    static func clamped(_ group: Int) -> Int {
        min(max(group, 0), count)
    }
}

/// What happens when two sounds in one choke group hit on the same step.
/// An app-wide preference (`Preferences.chokeSameStep`), not saved in
/// presets. "Lower track" is the one with the higher `Const.tracks` index
/// (lower in the grid).
enum ChokeSameStep: String, CaseIterable, Sendable {
    case bothPlay
    case lowerWins

    var displayName: String {
        switch self {
        case .bothPlay: return "Both play"
        case .lowerWins: return "Lower track wins"
        }
    }
}
