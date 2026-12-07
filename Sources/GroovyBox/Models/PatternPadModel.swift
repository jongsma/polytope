import Foundation

/// One pattern pad of the control bar (`PatternPadGrid`) as plain state, so its
/// states and VoiceOver label are tested without a view. `index` is
/// 0-based (the bank index); the pad shows `number` (1...16).
struct PatternPadModel: Equatable {
    let index: Int
    /// The callback plays this pattern.
    let isPlaying: Bool
    /// Queued to start at the playing pattern's end (never the playing
    /// pattern itself: queuing it cancels the switch).
    let isQueued: Bool
    /// Shown in the grid and the editors.
    let isSelected: Bool
    /// Any step on (the pad's content dot); empty pads are dimmed.
    let hasContent: Bool

    /// The number on the pad.
    var number: Int { index + 1 }

    /// "Pattern 3, queued, selected": the states in the order playing,
    /// queued, selected, then "empty" for a pad with no step on.
    var accessibilityLabel: String {
        var parts = ["Pattern \(number)"]
        if isPlaying { parts.append("playing") }
        if isQueued { parts.append("queued") }
        if isSelected { parts.append("selected") }
        if !hasContent { parts.append("empty") }
        return parts.joined(separator: ", ")
    }

    /// The 16 pads. `playing` and `queued` are -1 for none; a queue equal
    /// to the playing pattern (no switch, until the poll clears it, R2)
    /// shows as not queued. `content[i]` is pattern `i`'s content flag;
    /// missing entries read as empty.
    static func pads(playing: Int, queued: Int, selected: Int, content: [Bool]) -> [PatternPadModel] {
        let shownQueue = queued >= 0 && queued != playing ? queued : -1
        return (0..<Const.patternCount).map { i in
            PatternPadModel(index: i,
                            isPlaying: i == playing,
                            isQueued: i == shownQueue,
                            isSelected: i == selected,
                            hasContent: i < content.count && content[i])
        }
    }
}
