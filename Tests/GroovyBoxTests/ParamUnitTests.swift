import Testing
import Foundation
@testable import GroovyBox

/// D1: every engine param has a unit and a formatted readout.
@Suite("ParamUnit")
struct ParamUnitTests {
    @Test func everyParamHasAUnit() {
        for e in SynthEngines.all + SynthEngines.hidden {
            #expect(Set(e.paramUnits.keys) == Set(e.paramRanges.keys), "\(e.name)")
            for (key, unit) in e.paramUnits {
                #expect((unit == .choice) == (e.discreteParams[key] != nil), "\(e.name).\(key)")
                guard let r = e.paramRanges[key] else { continue }
                for v in [r.lowerBound, r.upperBound, e.defaultParams[key] ?? r.lowerBound] {
                    let s = e.paramReadout(key, value: v)
                    #expect(s?.isEmpty == false, "\(e.name).\(key)")
                }
            }
        }
    }

    @Test func formats() {
        #expect(ParamUnit.seconds.readout(0.12, range: 0...1, labels: nil) == "120ms")
        #expect(ParamUnit.seconds.readout(0.002, range: 0...1, labels: nil) == "2.00ms")
        #expect(ParamUnit.seconds.readout(1.5, range: 0...8, labels: nil) == "1.50s")
        #expect(ParamUnit.seconds.readout(0.999, range: 0...8, labels: nil) == "999ms")
        #expect(ParamUnit.seconds.readout(0.9996, range: 0...8, labels: nil) == "1.00s")
        #expect(ParamUnit.hz.readout(250, range: 0...1000, labels: nil) == "250Hz")
        #expect(ParamUnit.hz.readout(1200, range: 0...8000, labels: nil) == "1.2kHz")
        #expect(ParamUnit.ms.readout(8, range: 1...80, labels: nil) == "8.00ms")
        #expect(ParamUnit.percent.readout(0.45, range: 0...1, labels: nil) == "45.0%")
        #expect(ParamUnit.percentFine.readout(0.9999, range: 0.99...0.9999, labels: nil) == "99.99%")
        #expect(ParamUnit.multiplier.readout(2.5, range: 0.5...11, labels: nil) == "2.50x")
        #expect(ParamUnit.count.readout(4.9, range: 1...16, labels: nil) == "4")
        #expect(ParamUnit.semitones.readout(12, range: 0...24, labels: nil) == "12.0 st")
        #expect(ParamUnit.tune.readout(1, range: -12...12, labels: nil) == "+1.0 st")
        #expect(ParamUnit.number.readout(2, range: 1...3, labels: nil) == "2.00")
        #expect(ParamUnit.choice.readout(3, range: 1...4, labels: ["A", "B", "C", "D"]) == "C")
        #expect(ParamUnit.choice.readout(9, range: 1...4, labels: ["A", "B", "C", "D"]) == "9")
    }

    @Test func engineAwareKeys() {
        #expect(LayeredTransient().paramUnits["body_spread"] == .ms)
        #expect(ModalEngine().paramUnits["body_spread"] == .number)
    }

    @Test func fxFormatterUnchanged() {
        #expect(KnobReadout.format(45, unit: "%") == "45.0%")
        #expect(KnobReadout.format(1234, unit: "Hz") == "1.2kHz")
        #expect(KnobReadout.format(250, unit: "ms") == "250ms")
        #expect(KnobReadout.format(-3, unit: "dB") == "-3.00dB")
    }
}
