import Testing
@testable import GroovyBox

@Suite("PatternView Track FX UI State")
struct PatternViewTrackFXTests {

    @Test("trackFX returns default state for unknown tracks")
    func defaultsForUnknown() {
        let pv = PatternView()
        let state = pv.trackFX("unknown_track")
        #expect(state.reverbType == 0)
        #expect(state.delayType == 0)
        #expect(state.filterOn == false)
    }

    @Test("setTrackFX persists state for the given track only")
    func setIsolatesPerTrack() {
        let pv = PatternView()

        var snareState = pv.trackFX("snare")
        snareState.reverbType = 1  // FDN
        snareState.rvDecay = 4.2
        pv.setTrackFX("snare", snareState)

        // Snare sees its update
        #expect(pv.trackFX("snare").reverbType == 1)
        #expect(pv.trackFX("snare").rvDecay == 4.2)

        // Kick is unaffected
        #expect(pv.trackFX("kick").reverbType == 0)
        #expect(pv.trackFX("kick").rvDecay == 2.5)  // default
    }

    @Test("setTrackFX on one track does not leak to another")
    func noLeakAcrossTracks() {
        let pv = PatternView()

        // Kick: enable filter
        var kickState = pv.trackFX("kick")
        kickState.filterOn = true
        kickState.filterType = 2
        pv.setTrackFX("kick", kickState)

        // Snare: delay type 3 (Per-Band)
        var snareState = pv.trackFX("snare")
        snareState.delayType = 3
        snareState.dlBands = 4
        pv.setTrackFX("snare", snareState)

        // Verify independence
        #expect(pv.trackFX("kick").filterOn == true)
        #expect(pv.trackFX("kick").delayType == 0)
        #expect(pv.trackFX("snare").filterOn == false)
        #expect(pv.trackFX("snare").delayType == 3)
        #expect(pv.trackFX("snare").dlBands == 4)
    }

    @Test("customColor getter and setter round-trip")
    func customColorRoundTrip() {
        let pv = PatternView()
        // Default: every track has nil customColor
        #expect(pv.customColor(for: "kick") == nil)
        // Set, read back
        pv.setCustomColor(track: "kick", hex: "#FF6B35")
        #expect(pv.customColor(for: "kick") == "#FF6B35")
        // Clear, read back nil
        pv.setCustomColor(track: "kick", hex: nil)
        #expect(pv.customColor(for: "kick") == nil)
    }
}
