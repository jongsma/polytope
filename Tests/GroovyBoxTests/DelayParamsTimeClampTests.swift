import Testing
@testable import GroovyBox

@Suite("TrackFXUIState delay time clamp")
struct DelayParamsTimeClampTests {
    @Test("Unsynced dl_time is clamped to the selected type's TIME knob", arguments: [1, 2, 4])
    func clampsToTypeRange(type: Int) throws {
        let range = try #require(ModTarget.dlTime.knob(delayType: type)).range
        var fx = TrackFXUIState()
        fx.delayType = Double(type)
        fx.dlSyncEuclid = false; fx.dlSyncBBD = false; fx.dlSyncPitch = false

        fx.dlTime = 1500
        #expect(fx.delayParams(bpm: 120)["dl_time"] == min(1500, range.upperBound))
        fx.dlTime = 1
        #expect(fx.delayParams(bpm: 120)["dl_time"] == range.lowerBound)
        fx.dlTime = 100
        #expect(fx.delayParams(bpm: 120)["dl_time"] == 100)
    }

    @Test("1500 ms from Pitch-Shift plays at 250 ms on Euclidean")
    func pitchShiftTimeOnEuclidean() {
        var fx = TrackFXUIState()
        fx.delayType = 4
        fx.dlSyncPitch = false
        fx.dlTime = 1500
        #expect(fx.delayParams(bpm: 120)["dl_time"] == 1500)
        fx.delayType = 1
        fx.dlSyncEuclid = false
        #expect(fx.delayParams(bpm: 120)["dl_time"] == 250)
        #expect(fx.dlTime == 1500, "the stored value is untouched")
    }

    @Test("Synced dl_time still follows the division, not the knob clamp")
    func syncedUnaffected() {
        var fx = TrackFXUIState()
        fx.delayType = 1
        fx.dlSyncEuclid = true
        fx.dlTime = 1500
        let expected = DelayDivision.msAt(index: Int(fx.dlDivEuclid), bpm: 120)
        #expect(fx.delayParams(bpm: 120)["dl_time"] == expected)
    }
}
