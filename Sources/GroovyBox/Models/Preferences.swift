import Foundation
import SwiftUI

/// App-wide preferences. Centralised wrapper around UserDefaults under the
/// `com.tonefreak.groovybox.preferences.*` namespace. Views bind to these
/// directly (via `@Bindable`); each property write-through persists to
/// UserDefaults.
///
/// MVP scope: theme, hide-mini-step-lane override, mixer peak-hold
/// duration, and respect Reduce Motion. Future work (logged in TODO.md):
/// expert mode, session defaults, per-track engine defaults, audio device
/// picker, export defaults, startup behaviour.
@Observable
@MainActor
final class Preferences {
    static let shared = Preferences()

    private static let prefix = "com.tonefreak.groovybox.preferences."
    static let themeKey = prefix + "theme"
    static let peakHoldKey = prefix + "peakHoldSeconds"
    static let hideStepLaneKey = prefix + "hideMiniStepLane"
    static let respectReduceMotionKey = prefix + "respectReduceMotion"
    static let tooltipsEnabledKey = prefix + "tooltipsEnabled"

    /// Selected theme variant raw value. Defaults to `.system`.
    var themeRawValue: String {
        didSet { UserDefaults.standard.set(themeRawValue, forKey: Self.themeKey) }
    }

    /// Mixer peak-hold duration in seconds. Range 0.5...5.0; live-read by
    /// `MeterUiState`.
    var peakHoldSeconds: Double {
        didSet { UserDefaults.standard.set(peakHoldSeconds, forKey: Self.peakHoldKey) }
    }

    /// When true, the editor's mini step lane is hidden even for rhythm
    /// modes that normally show it (manual / phase / polyrhythm). Default
    /// false -- the lane stays visible for those modes. Algorithmic modes
    /// always hide the lane regardless of this setting.
    var hideMiniStepLane: Bool {
        didSet { UserDefaults.standard.set(hideMiniStepLane, forKey: Self.hideStepLaneKey) }
    }

    /// When true (default), the app honours macOS's Reduce Motion setting
    /// and suppresses non-essential animation. When false, animations
    /// always run regardless of the OS setting.
    var respectReduceMotion: Bool {
        didSet { UserDefaults.standard.set(respectReduceMotion, forKey: Self.respectReduceMotionKey) }
    }

    /// When true (default), interactive controls show tooltips on
    /// hover via the `.tooltip(_:)` view modifier. When false, all
    /// `.tooltip(...)` calls are no-ops.
    var tooltipsEnabled: Bool {
        didSet { UserDefaults.standard.set(tooltipsEnabled, forKey: Self.tooltipsEnabledKey) }
    }

    private init() {
        let defaults = UserDefaults.standard
        themeRawValue = defaults.string(forKey: Self.themeKey)
            ?? ThemeVariant.system.rawValue
        let storedPeakHold = defaults.double(forKey: Self.peakHoldKey)
        peakHoldSeconds = storedPeakHold > 0 ? storedPeakHold : 2.0
        hideMiniStepLane = defaults.bool(forKey: Self.hideStepLaneKey)
        // Bool defaults to false on first read; we want true.
        if defaults.object(forKey: Self.respectReduceMotionKey) == nil {
            respectReduceMotion = true
            defaults.set(true, forKey: Self.respectReduceMotionKey)
        } else {
            respectReduceMotion = defaults.bool(forKey: Self.respectReduceMotionKey)
        }
        // Bool defaults to false on first read; we want true.
        if defaults.object(forKey: Self.tooltipsEnabledKey) == nil {
            tooltipsEnabled = true
            defaults.set(true, forKey: Self.tooltipsEnabledKey)
        } else {
            tooltipsEnabled = defaults.bool(forKey: Self.tooltipsEnabledKey)
        }
    }

    /// Resolved theme variant. Falls back to `.system` if the persisted
    /// raw value doesn't map to a known variant.
    var themeVariant: ThemeVariant {
        ThemeVariant(rawValue: themeRawValue) ?? .system
    }
}

/// Environment key for the shared Preferences object so views can pull it
/// without going through the singleton directly. Defaults to `.shared`.
private struct PreferencesEnvironmentKey: @preconcurrency EnvironmentKey {
    @MainActor
    static var defaultValue: Preferences { Preferences.shared }
}

extension EnvironmentValues {
    var preferences: Preferences {
        get { self[PreferencesEnvironmentKey.self] }
        set { self[PreferencesEnvironmentKey.self] = newValue }
    }
}
