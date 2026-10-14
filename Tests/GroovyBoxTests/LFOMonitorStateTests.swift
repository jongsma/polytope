import Testing
import Foundation
@testable import GroovyBox

@Suite("LFOMonitorState")
struct LFOMonitorStateTests {

    @Test("publish copies each LFO's raw phase and the bar position")
    func publishRoundTrip() {
        let mon = LFOMonitorState()
        let lfos = (0..<4).map { LFO(phase: Double($0) * 0.2 + 0.1) }
        lfos[2].phaseOffset = 0.5   // the raw phase is published, not the offset one
        mon.publish(lfos: lfos, barPosition: 0.375)
        for i in 0..<4 { #expect(mon.phase(lfo: i) == Double(i) * 0.2 + 0.1) }
        #expect(mon.barPosition == 0.375)
    }

    @Test("defaults are zero; invalid indices read 0")
    func defaults() {
        let mon = LFOMonitorState()
        #expect(mon.barPosition == 0)
        #expect(mon.phase(lfo: 0) == 0)
        #expect(mon.phase(lfo: -1) == 0)
        #expect(mon.phase(lfo: 4) == 0)
    }

    @Test("more LFOs than slots: extra ones are ignored, no crash")
    func extraLFOs() {
        let mon = LFOMonitorState()
        mon.publish(lfos: (0..<6).map { _ in LFO(phase: 0.5) }, barPosition: 0)
        #expect(mon.phase(lfo: 3) == 0.5)
    }

    @Test("bar position: 16 sixteenth steps per bar")
    func barPositionSteps() {
        #expect(LFOMonitorState.barPosition(step: 0, sampleInStep: 0, stepSamples: 100) == 0)
        #expect(LFOMonitorState.barPosition(step: 4, sampleInStep: 0, stepSamples: 100) == 0.25)
        #expect(LFOMonitorState.barPosition(step: 8, sampleInStep: 50, stepSamples: 100) == 8.5 / 16)
        #expect(LFOMonitorState.barPosition(step: 16, sampleInStep: 0, stepSamples: 100) == 0)   // second bar
        #expect(LFOMonitorState.barPosition(step: 23, sampleInStep: 0, stepSamples: 100) == 7.0 / 16)
    }

    @Test("bar position before the first block or with no step length is 0 (Review Focus 2)")
    func barPositionDegenerate() {
        #expect(LFOMonitorState.barPosition(step: -1, sampleInStep: 0, stepSamples: 100) == 0)
        #expect(LFOMonitorState.barPosition(step: 3, sampleInStep: 5, stepSamples: 0) == 0)
    }

    @Test("bar position stays in 0..<1, including at the end of a step (Review Focus 1)")
    func barPositionRange() {
        for steps in [12, 16, 24] {
            for s in 0..<steps {
                for sample in [0, 99, 100, 150] {
                    let b = LFOMonitorState.barPosition(step: s, sampleInStep: sample, stepSamples: 100)
                    #expect(b >= 0 && b < 1, "step \(s) sample \(sample)")
                }
            }
        }
    }
}
