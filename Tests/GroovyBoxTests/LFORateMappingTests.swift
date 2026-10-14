import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO rate knob mapping")
struct LFORateMappingTests {

    @Test("free rate: log mapping hits the ends and 1 Hz at the middle (ruling P5)")
    func freeEnds() {
        #expect(abs(LFORateMapping.hz(forNorm: 0) - 0.05) < 1e-12)
        #expect(abs(LFORateMapping.hz(forNorm: 1) - 20) < 1e-9)
        #expect(abs(LFORateMapping.hz(forNorm: 0.5) - 1) < 1e-12)
    }

    @Test("free rate: round trip and equal travel per octave")
    func freeRoundTrip() {
        for hz in [0.05, 0.1, 0.5, 1, 2.5, 7, 20] {
            #expect(abs(LFORateMapping.hz(forNorm: LFORateMapping.norm(forHz: hz)) - hz) < 1e-9)
        }
        let octave = LFORateMapping.norm(forHz: 2) - LFORateMapping.norm(forHz: 1)
        #expect(abs((LFORateMapping.norm(forHz: 8) - LFORateMapping.norm(forHz: 4)) - octave) < 1e-12)
    }

    @Test("out-of-range or invalid stored rates clamp to the knob ends (Review Focus 4)")
    func freeClamp() {
        #expect(LFORateMapping.norm(forHz: 0.01) == 0)
        #expect(LFORateMapping.norm(forHz: 50) == 1)
        #expect(LFORateMapping.norm(forHz: 0) == 0)
        #expect(LFORateMapping.norm(forHz: -3) == 0)
        #expect(LFORateMapping.norm(forHz: .nan) == 0)
        #expect(LFORateMapping.hz(forNorm: -1) == LFORateMapping.minHz)
        #expect(LFORateMapping.hz(forNorm: 2) == LFORateMapping.maxHz)
    }

    @Test("sync: eight divisions in order, any index lands on a real division (Review Focus 5)")
    func syncIndex() {
        for (i, d) in LFODivision.allCases.enumerated() {
            #expect(LFORateMapping.index(of: d) == i)
            #expect(LFORateMapping.division(atIndex: Double(i)) == d)
        }
        #expect(LFORateMapping.division(atIndex: 3.4) == .half)
        #expect(LFORateMapping.division(atIndex: 3.6) == .quarter)
        #expect(LFORateMapping.division(atIndex: -2) == .bars4)
        #expect(LFORateMapping.division(atIndex: 99) == .thirtySecond)
        #expect(LFORateMapping.division(atIndex: .nan) == .bars4)
    }

    @Test("switching sync keeps both the Hz value and the division (Review Focus 5)")
    func modeSwitchKeepsValues() {
        let lfo = LFO(rateHz: 3.3)
        lfo.division = .eighth
        lfo.rateMode = .sync
        lfo.rateMode = .free
        #expect(lfo.rateHz == 3.3)
        #expect(lfo.division == .eighth)
    }

    @Test("Hz label: two decimals below 10 Hz, one above")
    func label() {
        #expect(LFORateMapping.hzLabel(1) == "1.00 Hz")
        #expect(LFORateMapping.hzLabel(0.05) == "0.05 Hz")
        #expect(LFORateMapping.hzLabel(12.34) == "12.3 Hz")
    }
}
