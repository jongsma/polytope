// Tests/GroovyBoxTests/StartupModeTests.swift
import Testing
@testable import GroovyBox

@Suite("StartupMode")
struct StartupModeTests {
    @Test("StartupMode raw values round-trip via init?(rawValue:)")
    func startupModeRawValues() {
        for mode in StartupMode.allCases {
            #expect(StartupMode(rawValue: mode.rawValue) == mode)
        }
    }

    @Test("AccentOverride.theme has no associated colour")
    func accentOverrideTheme() {
        let override = AccentOverride.theme
        if case .palette = override {
            Issue.record("expected .theme")
        }
    }

    @Test("AccentOverride.palette stores hex string")
    func accentOverridePaletteHex() {
        let override = AccentOverride.palette(hex: "#FF3B30")
        if case .palette(let hex) = override {
            #expect(hex == "#FF3B30")
        } else {
            Issue.record("expected .palette")
        }
    }

    @Test("StartupMode displayName matches the picker labels")
    func startupModeDisplayNames() {
        #expect(StartupMode.lastPattern.displayName == "Last pattern")
        #expect(StartupMode.blankPattern.displayName == "Blank session")
        #expect(StartupMode.defaultPreset.displayName == "Default preset")
    }
}
