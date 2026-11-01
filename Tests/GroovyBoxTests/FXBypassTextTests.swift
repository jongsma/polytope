import Testing
import AppKit
@testable import GroovyBox

@Suite("FX bypass text")
struct FXBypassTextTests {
    @Test func masterCopy() {
        #expect(FXBypassText.buttonTooltip(.master, displayName: "KICK", bypassed: false)
            == "Bypass the master FILTER, CRUSH and STUTTER")
        #expect(FXBypassText.buttonTooltip(.master, displayName: "KICK", bypassed: true)
            == "Enable the master FILTER, CRUSH and STUTTER")
        #expect(FXBypassText.balloonLabel(.master, displayName: "KICK") == "Master FX bypassed")
    }

    @Test func trackCopy() {
        #expect(FXBypassText.buttonTooltip(.track("kick"), displayName: "KICK", bypassed: false)
            == "Bypass all KICK FX")
        #expect(FXBypassText.buttonTooltip(.track("kick"), displayName: "KICK", bypassed: true)
            == "Enable all KICK FX")
        #expect(FXBypassText.balloonLabel(.track("kick"), displayName: "KICK") == "KICK FX bypassed")
    }

    @Test func textUsesDisplayName() {
        #expect(FXBypassText.buttonTooltip(.track("kick"), displayName: "Boom", bypassed: false)
            == "Bypass all Boom FX")
        #expect(FXBypassText.balloonLabel(.track("kick"), displayName: "Boom") == "Boom FX bypassed")
    }

    @Test func marks() {
        #expect(BypassedMark.masterText == "M")
        #expect(NSImage(systemSymbolName: BypassedMark.trackSymbol, accessibilityDescription: nil) != nil)
    }
}
