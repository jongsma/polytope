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

    func trackColor(_ trackId: String) -> Color {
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
                bass: .green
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
                bass: Color(hex: "a6e3a1")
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
                bass: Color(hex: "a6da95")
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
                bass: Color(hex: "a6d189")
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
                bass: Color(hex: "40a02b")
            )
        }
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
