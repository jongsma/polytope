import Testing
import SwiftUI
@testable import GroovyBox

@Suite("Theme Tests")
struct ThemeTests {

    @Test("ThemeVariant has five cases in a stable order")
    func variantCases() {
        #expect(ThemeVariant.allCases == [
            .system,
            .catppuccinLatte,
            .catppuccinFrappe,
            .catppuccinMacchiato,
            .catppuccinMocha,
        ])
    }

    @Test("ThemeVariant display names match the spec")
    func displayNames() {
        #expect(ThemeVariant.system.displayName == "System")
        #expect(ThemeVariant.catppuccinLatte.displayName == "Catppuccin Latte")
        #expect(ThemeVariant.catppuccinFrappe.displayName == "Catppuccin Frappé")
        #expect(ThemeVariant.catppuccinMacchiato.displayName == "Catppuccin Macchiato")
        #expect(ThemeVariant.catppuccinMocha.displayName == "Catppuccin Mocha")
    }

    @Test("ThemeVariant raw values are stable and lowercase")
    func rawValues() {
        #expect(ThemeVariant.system.rawValue == "system")
        #expect(ThemeVariant.catppuccinLatte.rawValue == "catppuccinLatte")
        #expect(ThemeVariant.catppuccinFrappe.rawValue == "catppuccinFrappe")
        #expect(ThemeVariant.catppuccinMacchiato.rawValue == "catppuccinMacchiato")
        #expect(ThemeVariant.catppuccinMocha.rawValue == "catppuccinMocha")
    }

    @Test("Each variant produces a Theme whose variant matches")
    func variantRoundTrip() {
        for variant in ThemeVariant.allCases {
            let theme = variant.makeTheme()
            #expect(theme.variant == variant)
        }
    }

    @Test("System theme accent follows system accent colour")
    func systemAccent() {
        let theme = ThemeVariant.system.makeTheme()
        #expect(theme.accent == Color.accentColor)
    }

    @Test("Catppuccin Mocha matches canonical palette values")
    func mochaPalette() {
        let t = ThemeVariant.catppuccinMocha.makeTheme()
        #expect(t.accent == Color(hex: "fab387"))
        #expect(t.destructive == Color(hex: "f38ba8"))
        #expect(t.kick == Color(hex: "fab387"))
        #expect(t.snare == Color(hex: "f9e2af"))
        #expect(t.hihat == Color(hex: "89dceb"))
        #expect(t.openhat == Color(hex: "74c7ec"))
        #expect(t.clap == Color(hex: "cba6f7"))
        #expect(t.bass == Color(hex: "a6e3a1"))
    }

    @Test("Catppuccin Latte matches canonical palette values")
    func lattePalette() {
        let t = ThemeVariant.catppuccinLatte.makeTheme()
        #expect(t.accent == Color(hex: "fe640b"))
        #expect(t.destructive == Color(hex: "d20f39"))
        #expect(t.kick == Color(hex: "fe640b"))
        #expect(t.snare == Color(hex: "df8e1d"))
        #expect(t.hihat == Color(hex: "04a5e5"))
        #expect(t.openhat == Color(hex: "209fb5"))
        #expect(t.clap == Color(hex: "8839ef"))
        #expect(t.bass == Color(hex: "40a02b"))
    }

    @Test("trackColor returns the correct per-lane colour")
    func trackColorLookup() {
        let t = ThemeVariant.catppuccinMocha.makeTheme()
        #expect(t.trackColor("kick") == t.kick)
        #expect(t.trackColor("snare") == t.snare)
        #expect(t.trackColor("hihat") == t.hihat)
        #expect(t.trackColor("openhat") == t.openhat)
        #expect(t.trackColor("clap") == t.clap)
        #expect(t.trackColor("bass") == t.bass)
    }

    @Test("trackColor falls back to accent for unknown ids")
    func trackColorFallback() {
        let t = ThemeVariant.catppuccinMocha.makeTheme()
        #expect(t.trackColor("unknown") == t.accent)
        #expect(t.trackColor("") == t.accent)
    }

    @Test("Two different Catppuccin variants produce different accents")
    func variantAccentsDiffer() {
        let mocha = ThemeVariant.catppuccinMocha.makeTheme()
        let latte = ThemeVariant.catppuccinLatte.makeTheme()
        #expect(mocha.accent != latte.accent)
    }

    @Test("Environment default theme is the System variant")
    func environmentDefault() {
        let env = EnvironmentValues()
        #expect(env.theme.variant == .system)
    }
}
