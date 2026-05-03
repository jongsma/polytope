import SwiftUI

/// Curated palette for the per-track colour picker. The 12 entries below
/// are SwiftUI's named colour set resolved to fixed hex so saved values
/// stay stable across themes / light-dark mode. Lives in `Theme/` so the
/// view layer never needs to call `Color(hex:)` directly (per the
/// `Theme.swift` convention against `Color(hex:)` in views).
enum TrackPalette {
    struct Entry: Sendable {
        let label: String
        /// Canonical "#RRGGBB" with leading hash, upper-case.
        let hex: String
        /// Pre-resolved `Color(hex:)` so view code can consume the typed
        /// value directly.
        let color: Color
    }

    static let entries: [Entry] = [
        Entry(label: "Red",    hex: "#FF3B30", color: Color(hex: "FF3B30")),
        Entry(label: "Orange", hex: "#FF9500", color: Color(hex: "FF9500")),
        Entry(label: "Yellow", hex: "#FFCC00", color: Color(hex: "FFCC00")),
        Entry(label: "Mint",   hex: "#00C7BE", color: Color(hex: "00C7BE")),
        Entry(label: "Green",  hex: "#34C759", color: Color(hex: "34C759")),
        Entry(label: "Cyan",   hex: "#32ADE6", color: Color(hex: "32ADE6")),
        Entry(label: "Blue",   hex: "#007AFF", color: Color(hex: "007AFF")),
        Entry(label: "Indigo", hex: "#5856D6", color: Color(hex: "5856D6")),
        Entry(label: "Purple", hex: "#AF52DE", color: Color(hex: "AF52DE")),
        Entry(label: "Pink",   hex: "#FF2D55", color: Color(hex: "FF2D55")),
        Entry(label: "Brown",  hex: "#A2845E", color: Color(hex: "A2845E")),
        Entry(label: "Gray",   hex: "#8E8E93", color: Color(hex: "8E8E93"))
    ]

    /// True if `s` is a valid `#RRGGBB` (or `RRGGBB`) hex string.
    /// Accepts both upper- and lower-case digits.
    static func isValidHex(_ s: String) -> Bool {
        let cleaned = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard cleaned.count == 6 else { return false }
        return cleaned.allSatisfy { $0.isHexDigit }
    }
}
