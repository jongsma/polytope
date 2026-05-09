import Testing
import Foundation
@testable import GroovyBox

@Suite("ModulationMonitorState")
struct ModulationMonitorStateTests {

    @Test("Write then read round-trips per (track, kind)")
    @MainActor
    func writeReadRoundTrip() {
        let mon = ModulationMonitorState()
        mon.write(trackIndex: 2, kind: .filterFreq, offset: 0.42)
        #expect(mon.read(trackIndex: 2, kind: .filterFreq) == 0.42)
    }

    @Test("All slots default to zero")
    @MainActor
    func defaultsZero() {
        let mon = ModulationMonitorState()
        for t in 0..<6 {
            for kind in LFOParamKind.allCases {
                #expect(mon.read(trackIndex: t, kind: kind) == 0)
            }
        }
    }

    @Test("Out-of-range trackIndex is a no-op (no crash)")
    @MainActor
    func outOfRangeNoOp() {
        let mon = ModulationMonitorState()
        mon.write(trackIndex: 99, kind: .filterFreq, offset: 1.0)
        #expect(mon.read(trackIndex: 99, kind: .filterFreq) == 0)
    }

    @Test("Different (track, kind) slots are independent")
    @MainActor
    func slotsIndependent() {
        let mon = ModulationMonitorState()
        mon.write(trackIndex: 0, kind: .filterFreq, offset: 0.1)
        mon.write(trackIndex: 1, kind: .filterFreq, offset: 0.2)
        mon.write(trackIndex: 0, kind: .crushBits,  offset: 0.3)
        #expect(mon.read(trackIndex: 0, kind: .filterFreq) == 0.1)
        #expect(mon.read(trackIndex: 1, kind: .filterFreq) == 0.2)
        #expect(mon.read(trackIndex: 0, kind: .crushBits)  == 0.3)
        #expect(mon.read(trackIndex: 0, kind: .filterRes)  == 0)
    }

    @Test("SequencerEngine exposes modMonitor with zero initial state")
    @MainActor
    func engineExposesModMonitor() {
        let engine = SequencerEngine()
        #expect(engine.modMonitor.read(trackIndex: 0, kind: .filterFreq) == 0)
    }
}
