import Testing
import Foundation
@testable import GroovyBox

/// `TrackFXUIState.fxControls` (the publish path's direct conversion) must
/// equal `toFXState().controls` (the reference conversion) for any state,
/// and `FXControls.bypassed()` must match `FXState.bypassed()`.
@Suite("FX controls conversion")
struct FXControlsConversionTests {
    static var states: [TrackFXUIState] {
        var a = TrackFXUIState()
        a.filterOn = true
        a.filterType = 2
        a.filterFreq = 437.5
        a.filterRes = 7.25
        a.filterDrive = 0.6
        a.filterModel = 1
        a.filterSlope = 1
        a.filterBass = 0.3
        var b = TrackFXUIState()
        b.filterOn = true
        b.filterModel = 2
        b.filterVoice = 1
        b.crushOn = true
        b.crushRate = 12
        b.crushBits = 3
        b.stutterOn = true
        b.stutterLen = 16
        var c = TrackFXUIState()
        c.crushOn = true
        c.crushRate = 7.9      // fractional Doubles truncate like `Int(_:)`
        c.stutterLen = 2.6
        c.filterFreq = 20000
        return [TrackFXUIState(), a, b, c]
    }

    @Test func fxControlsEqualsToFXStateControls() {
        for s in Self.states {
            #expect(s.fxControls == s.toFXState().controls)
        }
    }

    @Test func bypassedMatchesFXStateBypassed() {
        for s in Self.states {
            #expect(s.fxControls.bypassed() == s.toFXState().bypassed().controls)
        }
    }

    @Test func defaultsEqualFreshState() {
        #expect(FXControls.defaults == FXState().controls)
        #expect(TrackFXUIState().fxControls == FXControls.defaults)
    }
}
