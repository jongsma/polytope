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

    @Test("Sound section lists the streamed engine's params with keys")
    func soundSectionListsStreamedParams() {
        let engine = WaveguideEngine()
        let keys = StreamedEngines.slotKeys(for: engine) ?? []
        let menu = ModTargetMenuModel.SoundMenu(
            engineName: engine.name,
            params: keys.map { (key: $0, title: StreamedEngines.fullTitle(for: $0)) })
        let sound = ModTargetMenuModel.sections(for: TrackFXUIState(), sound: menu)
            .first { $0.title == "Sound" }
        #expect(sound?.entries.count == 12)
        #expect(sound?.entries.allSatisfy { $0.target == .synth && $0.param != nil } == true)
        #expect(sound?.entries.contains { $0.param == "wg_brightness" && $0.title == "WG BRIGHTNESS" } == true)
    }

    @Test("an engine without Sound params has no Sound section (ruling 9)")
    func noSoundSectionWithoutParams() {
        let engine = UnstreamedTestEngine()
        let menu = ModTargetMenuModel.SoundMenu(engineName: engine.name, params: nil)
        let sections = ModTargetMenuModel.sections(for: TrackFXUIState(), sound: menu)
        #expect(sections.first { $0.title == "Sound" } == nil)
        #expect(!sections.isEmpty, "the other groups are still offered")
    }

    @Test("Mix hides the pan control the track's stems leave silent (A12)")
    func mixHidesSilentPan() {
        func mix(_ multiStem: Bool) -> [ModTarget]? {
            ModTargetMenuModel.sections(for: TrackFXUIState(), multiStem: multiStem)
                .first { $0.title == "Mix" }?.entries.map(\.target)
        }
        #expect(mix(true) == [.gain, .panSpread])
        #expect(mix(false) == [.gain, .pan])
    }

    @Test("fullTitle keeps the whole key")
    func fullTitleExamples() {
        #expect(StreamedEngines.fullTitle(for: "smack_level") == "SMACK LEVEL")
        #expect(StreamedEngines.fullTitle(for: "fold_amt") == "FOLD AMT")
        #expect(StreamedEngines.fullTitle(for: "drive") == "DRIVE")
        #expect(StreamedEngines.fullTitle(for: "op1_level") == "OP1 LEVEL")
    }

    @Test("Sound menu titles are unique for every streamed engine")
    func soundMenuTitlesUnique() {
        for entry in StreamedEngines.registry {
            guard let synth = TestEngines.named(entry.name),
                  let keys = StreamedEngines.targetKeys(for: synth) else {
                Issue.record("no engine or keys for \(entry.name)")
                continue
            }
            let titles = keys.map(StreamedEngines.fullTitle(for:))
            #expect(Set(titles).count == titles.count, "duplicate titles in \(entry.name)")
        }
    }
}
