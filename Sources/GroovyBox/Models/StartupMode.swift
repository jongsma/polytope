// Sources/GroovyBox/Models/StartupMode.swift
import Foundation

/// What pattern the app starts with on launch. Picked in Preferences ->
/// General. The factory default is `.lastPattern` -- DAW-typical resume
/// where you left off.
enum StartupMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case lastPattern
    case blankPattern
    case defaultPreset

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lastPattern:    return "Last pattern"
        case .blankPattern:   return "Blank pattern"
        case .defaultPreset:  return "Default preset"
        }
    }
}

/// Override for `theme.accent`. `.theme` keeps the active theme's accent;
/// `.palette(hex:)` replaces it with one of the curated `TrackPalette`
/// swatches. Chrome (window backgrounds, materials) stays semantic.
enum AccentOverride: Codable, Sendable, Equatable {
    case theme
    case palette(hex: String)
}
