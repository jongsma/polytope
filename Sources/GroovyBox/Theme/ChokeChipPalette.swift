import SwiftUI

/// Fixed fill colours for the grid's choke group chips, one per group and
/// the same in every theme (black text sits on them). Saturated system
/// tones from `TrackPalette`, so they read as a different thing from the
/// pastel Catppuccin track colours, and none is the red of mute, the
/// yellow of solo or the orange of the accent. Each passes WCAG AA
/// (4.5:1) with black text.
enum ChokeChipPalette {
    /// "#RRGGBB" per group, index 0 = group 1.
    private static let hexes = ["#00C7BE", "#FF2D55", "#AF52DE"]  // Mint, Pink, Purple
    private static let colors = hexes.map { Color(hex: $0) }

    /// The chip colour's hex for `group`, nil for 0 (none) or out of range.
    static func hex(group: Int) -> String? {
        guard group >= 1, group <= hexes.count else { return nil }
        return hexes[group - 1]
    }

    /// The chip colour for `group`, nil for 0 (none) or out of range.
    static func color(group: Int) -> Color? {
        guard group >= 1, group <= colors.count else { return nil }
        return colors[group - 1]
    }
}
