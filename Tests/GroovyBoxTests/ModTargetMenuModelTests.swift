import Testing
import Foundation
@testable import GroovyBox

@Suite("ModTargetMenuModel")
struct ModTargetMenuModelTests {

    @Test("only implemented targets appear; empty groups are omitted")
    func hidesUnimplemented() {
        let s = ModTargetMenuModel.sections(for: TrackFXUIState(),
                                            implemented: [.filterFreq, .gain])
        #expect(s.map(\.title) == ["Filter", "Mix"])
        #expect(s[0].entries.map(\.target) == [.filterFreq])
    }

    @Test("delay targets are grouped by type with inactive types marked")
    func delayByType() {
        var fx = TrackFXUIState()
        fx.delayType = 2  // BBD
        let all = Set(ModTarget.allCases)
        let delay = ModTargetMenuModel.sections(for: fx, implemented: all).first { $0.title == "Delay" }
        #expect(delay != nil)
        #expect(delay?.submenus.map(\.title) == ["Euclidean", "BBD", "Per-Band", "Pitch-Shift", "Waveguide"])
        let bbd = delay?.submenus.first { $0.title == "BBD" }
        #expect(bbd?.entries.contains { $0.target == .dlDrive && $0.title == "Delay drive" } == true)
        // Synced division is inactive while SYNC is off.
        #expect(bbd?.entries.contains { $0.target == .dlDivBBD && $0.title.hasSuffix("(inactive)") } == true)
        let euclid = delay?.submenus.first { $0.title == "Euclidean" }
        #expect(euclid?.entries.allSatisfy { $0.title.hasSuffix("(inactive)") } == true)
    }

    @Test("reverb groups list every type that has the target")
    func reverbByType() {
        let all = Set(ModTarget.allCases)
        let reverb = ModTargetMenuModel.sections(for: TrackFXUIState(), implemented: all)
            .first { $0.title == "Reverb" }
        #expect(reverb?.submenus.count == 6)
        let modal = reverb?.submenus.first { $0.title == "Modal" }
        #expect(modal?.entries.map(\.target).contains(.rvInharm) == true)
        #expect(modal?.entries.map(\.target).contains(.rvSize) == false)
    }
}
