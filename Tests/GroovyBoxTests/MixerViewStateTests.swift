import Testing
import Foundation
@testable import GroovyBox

@Suite("MixerViewState Tests")
struct MixerViewStateTests {

    init() {
        // Ensure clean state before tests run
        UserDefaults.standard.removeObject(forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds")
    }

    @Test("linearToDb maps 1.0 to 0 dB")
    func linearToDbUnity() {
        #expect(abs(MixerViewState.linearToDb(1.0)) < 0.001)
    }

    @Test("linearToDb maps 0.5 to approximately -6.02 dB")
    func linearToDbHalf() {
        let db = MixerViewState.linearToDb(0.5)
        #expect(abs(db - (-6.0206)) < 0.01)
    }

    @Test("linearToDb maps 2.0 to approximately +6.02 dB")
    func linearToDbTwo() {
        let db = MixerViewState.linearToDb(2.0)
        #expect(abs(db - 6.0206) < 0.01)
    }

    @Test("linearToDb maps 0.0 to -infinity (clamped by caller)")
    func linearToDbZero() {
        let db = MixerViewState.linearToDb(0.0)
        #expect(db == -.infinity || db < -120)
    }

    @Test("Initial state has all meters at -60 dB")
    func initialState() {
        let meter = MeterState()
        let vs = MixerViewState(meterState: meter)
        for m in vs.trackMeters {
            #expect(m.currentDb == -60)
            #expect(m.peakHoldDb == -60)
        }
        #expect(vs.masterLeft.currentDb == -60)
        #expect(vs.masterRight.currentDb == -60)
    }

    @Test("A single tick with a peak writes through to currentDb")
    func tickCapturesPeak() {
        let meter = MeterState()
        meter.resetAll()
        meter.writePeak(index: MeterState.kickIndex, value: 1.0) // 0 dB
        let vs = MixerViewState(meterState: meter)
        vs.tickForTesting(dt: 1.0 / 30.0)
        #expect(abs(vs.trackMeters[0].currentDb) < 0.1)
        #expect(abs(vs.trackMeters[0].peakHoldDb) < 0.1)
    }

    @Test("Peak-hold stays at captured level for the configured duration")
    func peakHoldPersists() {
        let meter = MeterState()
        meter.resetAll()
        let vs = MixerViewState(meterState: meter, peakHoldDurationForTesting: 1.0)

        // Capture peak
        meter.writePeak(index: MeterState.kickIndex, value: 1.0)
        vs.tickForTesting(dt: 1.0 / 30.0)
        let capturedDb = vs.trackMeters[0].peakHoldDb
        #expect(capturedDb > -1.0)  // Should be near 0 dB

        // Silent for 0.67 seconds (20 ticks), should stay held
        meter.writePeak(index: MeterState.kickIndex, value: 0.0)
        for _ in 0..<20 {
            vs.tickForTesting(dt: 1.0 / 30.0)
        }
        #expect(abs(vs.trackMeters[0].peakHoldDb - capturedDb) < 0.5)  // Still at captured level
    }

    @Test("Peak-hold releases after the configured duration")
    func peakHoldReleases() {
        let meter = MeterState()
        meter.resetAll()
        let vs = MixerViewState(meterState: meter, peakHoldDurationForTesting: 0.1)

        // Capture peak
        meter.writePeak(index: MeterState.kickIndex, value: 1.0)
        vs.tickForTesting(dt: 1.0 / 30.0)
        let capturedDb = vs.trackMeters[0].peakHoldDb
        #expect(capturedDb > -1.0)  // Should be near 0 dB

        // Silent for 0.33 seconds, should release
        meter.writePeak(index: MeterState.kickIndex, value: 0.0)
        for i in 0..<10 {
            vs.tickForTesting(dt: 1.0 / 30.0)
            if i == 9 {
                // After 10 ticks, should be significantly decayed
                #expect(vs.trackMeters[0].peakHoldDb < (capturedDb - 5.0))
            }
        }
    }

    @Test("Current level decays towards silence at release rate")
    func currentDecays() {
        let meter = MeterState()
        meter.resetAll()
        let vs = MixerViewState(meterState: meter)
        meter.writePeak(index: MeterState.kickIndex, value: 1.0)
        vs.tickForTesting(dt: 1.0 / 30.0)
        meter.writePeak(index: MeterState.kickIndex, value: 0.0)
        // One full second of silence -> 30 ticks -> ~30 dB drop at 30 dB/s
        for _ in 0..<30 {
            vs.tickForTesting(dt: 1.0 / 30.0)
        }
        let db = vs.trackMeters[0].currentDb
        #expect(db < -20 && db > -40)
    }

    @Test("Default peak-hold duration is 2.0 seconds when no preference set")
    func defaultHoldDuration() {
        // Ensure clean slate before test
        UserDefaults.standard.removeObject(forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds")
        // Force a read with no value set
        let vs = MixerViewState(meterState: MeterState())
        // Verify default is used
        #expect(vs.peakHoldDurationForTesting == 2.0)
    }
}
