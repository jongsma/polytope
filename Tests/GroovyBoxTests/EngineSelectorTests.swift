import Testing
@testable import GroovyBox

@Suite("Engine Selector Tests")
struct EngineSelectorTests {

    @Test("TrackState has displayName defaulting to nil")
    func trackStateDisplayName() {
        let track = TrackState(name: "kick", stepCount: 16)
        #expect(track.displayName == nil)
    }

    @Test("TrackState.label returns default when displayName is nil")
    func labelDefault() {
        let track = TrackState(name: "kick", stepCount: 16)
        #expect(track.label == "KICK")
    }

    @Test("TrackState.label returns displayName when set")
    func labelCustom() {
        var track = TrackState(name: "kick", stepCount: 16)
        track.displayName = "TOM"
        #expect(track.label == "TOM")
    }

    @Test("TrackState.label returns default for empty displayName")
    func labelEmpty() {
        var track = TrackState(name: "kick", stepCount: 16)
        track.displayName = ""
        #expect(track.label == "KICK")
    }

    @Test("Default engine for kick is PitchSweepDrum")
    func defaultEngine() {
        let track = TrackState(name: "kick", stepCount: 16)
        #expect(track.engine.name == "PitchSweepDrum")
    }

    @Test("All engines are available for selection")
    func allEnginesAvailable() {
        #expect(SynthEngines.all.count >= 5)
        let names = SynthEngines.all.map { $0.name }
        #expect(names.contains("PitchSweepDrum"))
        #expect(names.contains("DualOscNoise"))
        #expect(names.contains("MetallicPartials"))
        #expect(names.contains("LayeredTransient"))
        #expect(names.contains("KarplusStrong"))
    }

    @Test("Each engine has non-empty subtitle")
    func engineSubtitles() {
        for engine in SynthEngines.all {
            #expect(!engine.subtitle.isEmpty, "\(engine.name) has empty subtitle")
        }
    }
}
