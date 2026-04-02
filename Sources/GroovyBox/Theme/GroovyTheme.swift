import SwiftUI

enum GroovyTheme {
    // Catppuccin Mocha base colors
    static let base = Color(hex: "11111b")
    static let mantle = Color(hex: "181825")
    static let crust = Color(hex: "11111b")
    static let surface0 = Color(hex: "313244")
    static let surface1 = Color(hex: "45475a")
    static let surface2 = Color(hex: "585b70")
    static let overlay0 = Color(hex: "6c7086")
    static let overlay1 = Color(hex: "7f849c")
    static let text = Color(hex: "cdd6f4")
    static let subtext0 = Color(hex: "a6adc8")
    static let subtext1 = Color(hex: "bac2de")

    // Track colors (Catppuccin Mocha accents)
    static let kick = Color(hex: "fab387")     // Peach
    static let snare = Color(hex: "f9e2af")    // Yellow
    static let hihat = Color(hex: "89dceb")    // Sky
    static let openhat = Color(hex: "74c7ec")  // Sapphire
    static let clap = Color(hex: "cba6f7")     // Mauve
    static let bass = Color(hex: "a6e3a1")     // Green

    // UI accents
    static let accent = Color(hex: "fab387")   // Peach (primary)
    static let destructive = Color(hex: "f38ba8") // Red

    // Pad colors
    static let padInactive = Color(hex: "1e1e2e")
    static let padBeat = Color(hex: "181825")

    // Functional colors
    static let activeStep = Color(hex: "fab387")
    static let inactiveStep = Color(hex: "313244")
    static let playingStep = Color(hex: "a6e3a1")

    // Font helpers
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func trackColor(_ track: String) -> Color {
        switch track {
        case "kick": return kick
        case "snare": return snare
        case "hihat": return hihat
        case "openhat": return openhat
        case "clap": return clap
        case "bass": return bass
        default: return text
        }
    }
}

extension Color {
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
