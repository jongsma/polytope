import SwiftUI

enum ThemeVariant: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case catppuccinLatte
    case catppuccinFrappe
    case catppuccinMacchiato
    case catppuccinMocha

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:              return "System"
        case .catppuccinLatte:     return "Catppuccin Latte"
        case .catppuccinFrappe:    return "Catppuccin Frappé"
        case .catppuccinMacchiato: return "Catppuccin Macchiato"
        case .catppuccinMocha:     return "Catppuccin Mocha"
        }
    }
}

struct Theme: Equatable, Sendable {
    let variant: ThemeVariant
    let accent: Color
    let destructive: Color
    let kick: Color
    let snare: Color
    let hihat: Color
    let openhat: Color
    let clap: Color
    let bass: Color
    /// Preferred system appearance for this theme. `nil` = follow OS.
    /// Catppuccin variants are complete colour schemes designed around a
    /// fixed background shade, so we force the matching ColorScheme on
    /// their selection rather than letting the chrome fight the palette.
    let preferredColorScheme: ColorScheme?
    /// Primary window / panel background. System uses the semantic
    /// windowBackgroundColor so the app tracks OS appearance. Catppuccin
    /// variants use their canonical "base" hex so the palette lands as
    /// intended without a generic macOS dark/light underneath.
    let background: Color
    /// One shade deeper than `background`. Secondary panel fills, nested
    /// card backgrounds, tab bar strips. Corresponds to Catppuccin's
    /// "mantle" layer.
    let mantle: Color
    /// Deepest visible chrome (one step darker than `mantle`):
    /// pressed-state button fills, inset text fields. Corresponds to
    /// Catppuccin's "crust" layer.
    let crust: Color

    func trackColor(_ trackId: String, custom: String? = nil) -> Color {
        if let hex = custom, TrackPalette.isValidHex(hex) {
            return Color(hex: hex)
        }
        switch trackId {
        case "kick":    return kick
        case "snare":   return snare
        case "hihat":   return hihat
        case "openhat": return openhat
        case "clap":    return clap
        case "bass":    return bass
        default:        return accent
        }
    }
}

extension ThemeVariant {
    func makeTheme() -> Theme {
        switch self {
        case .system:
            return Theme(
                variant: .system,
                accent: .accentColor,
                destructive: .red,
                kick: .orange,
                snare: .yellow,
                hihat: .cyan,
                openhat: .blue,
                clap: .purple,
                bass: .green,
                preferredColorScheme: nil,
                background: Color(nsColor: .windowBackgroundColor),
                mantle: Color.secondary.opacity(0.08),
                crust: Color.secondary.opacity(0.15)
            )
        case .catppuccinMocha:
            return Theme(
                variant: .catppuccinMocha,
                accent: Color(hex: "fab387"),
                destructive: Color(hex: "f38ba8"),
                kick: Color(hex: "fab387"),
                snare: Color(hex: "f9e2af"),
                hihat: Color(hex: "89dceb"),
                openhat: Color(hex: "74c7ec"),
                clap: Color(hex: "cba6f7"),
                bass: Color(hex: "a6e3a1"),
                preferredColorScheme: .dark,
                background: Color(hex: "1e1e2e"),
                mantle: Color(hex: "181825"),
                crust: Color(hex: "11111b")
            )
        case .catppuccinMacchiato:
            return Theme(
                variant: .catppuccinMacchiato,
                accent: Color(hex: "f5a97f"),
                destructive: Color(hex: "ed8796"),
                kick: Color(hex: "f5a97f"),
                snare: Color(hex: "eed49f"),
                hihat: Color(hex: "91d7e3"),
                openhat: Color(hex: "7dc4e4"),
                clap: Color(hex: "c6a0f6"),
                bass: Color(hex: "a6da95"),
                preferredColorScheme: .dark,
                background: Color(hex: "24273a"),
                mantle: Color(hex: "1e2030"),
                crust: Color(hex: "181926")
            )
        case .catppuccinFrappe:
            return Theme(
                variant: .catppuccinFrappe,
                accent: Color(hex: "ef9f76"),
                destructive: Color(hex: "e78284"),
                kick: Color(hex: "ef9f76"),
                snare: Color(hex: "e5c890"),
                hihat: Color(hex: "99d1db"),
                openhat: Color(hex: "85c1dc"),
                clap: Color(hex: "ca9ee6"),
                bass: Color(hex: "a6d189"),
                preferredColorScheme: .dark,
                background: Color(hex: "303446"),
                mantle: Color(hex: "292c3c"),
                crust: Color(hex: "232634")
            )
        case .catppuccinLatte:
            return Theme(
                variant: .catppuccinLatte,
                accent: Color(hex: "fe640b"),
                destructive: Color(hex: "d20f39"),
                kick: Color(hex: "fe640b"),
                snare: Color(hex: "df8e1d"),
                hihat: Color(hex: "04a5e5"),
                openhat: Color(hex: "209fb5"),
                clap: Color(hex: "8839ef"),
                bass: Color(hex: "40a02b"),
                preferredColorScheme: .light,
                background: Color(hex: "eff1f5"),
                mantle: Color(hex: "e6e9ef"),
                crust: Color(hex: "dce0e8")
            )
        }
    }
}


extension Theme {
    /// The queued pattern pad's fill (`PatternPad`): orange in System and
    /// each Catppuccin variant's built-in peach. Fixed per variant, never
    /// the user-overridable `accent` (`withAccent` leaves it alone), so a
    /// queued pad never matches the playing green (`bass`) and keeps
    /// `.black` text readable.
    var queued: Color {
        switch variant {
        case .system: return .orange
        case .catppuccinMocha: return Color(hex: "fab387")
        case .catppuccinMacchiato: return Color(hex: "f5a97f")
        case .catppuccinFrappe: return Color(hex: "ef9f76")
        case .catppuccinLatte: return Color(hex: "fe640b")
        }
    }

    /// Returns a copy of this theme with `accent` replaced. Used by the
    /// Preferences accent-override flow. Chrome (window backgrounds,
    /// materials, mantle, crust) stays identical -- only `accent` is
    /// replaced.
    func withAccent(_ newAccent: Color) -> Theme {
        Theme(
            variant: variant,
            accent: newAccent,
            destructive: destructive,
            kick: kick,
            snare: snare,
            hihat: hihat,
            openhat: openhat,
            clap: clap,
            bass: bass,
            preferredColorScheme: preferredColorScheme,
            background: background,
            mantle: mantle,
            crust: crust
        )
    }
}

private struct ThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue: Theme = ThemeVariant.system.makeTheme()
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeEnvironmentKey.self] }
        set { self[ThemeEnvironmentKey.self] = newValue }
    }
}

extension Color {
    /// Initialise from a hex string like "fab387". Used by the Catppuccin
    /// theme palettes; not for use in views (per UI_GUIDELINES.md, every
    /// `Color(hex: "...")` call in a view is a bug -- views consume the
    /// theme via `@Environment(\.theme)` instead).
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
