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
            for kind in ModTarget.allCases {
                #expect(mon.read(trackIndex: t, kind: kind) == 0)
            }
        }
    }

    @Test("Every target has its own slot; publish copies the table")
    @MainActor
    func fullTablePublish() {
        let mon = ModulationMonitorState()
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        table.set(0.3, track: 4, target: .dlFeedback)
        table.set(-0.2, track: 4, target: .panSpread)
        mon.publish(from: table)
        #expect(mon.read(trackIndex: 4, kind: .dlFeedback) == 0.3)
        #expect(mon.read(trackIndex: 4, kind: .panSpread) == -0.2)
        #expect(mon.read(trackIndex: 4, kind: .rvSize) == 0)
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

    // MARK: - modulationLookup range

    @Test("modulationLookup range sums abs depths over enabled LFOs only")
    @MainActor
    func lookupRangeSumsEnabledDepths() {
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 1, kind: .filterFreq)
        engine.lfos[0].enabled = true
        engine.lfos[0].bindings = [LFOBinding(target: target, amount: 0.25)]
        engine.lfos[1].enabled = true
        engine.lfos[1].bindings = [
            LFOBinding(target: target, amount: -0.5),
            LFOBinding(target: LFOTarget(trackIndex: 1, kind: .filterRes), amount: 0.9),
            LFOBinding(target: LFOTarget(trackIndex: 2, kind: .filterFreq), amount: 0.9),
        ]
        engine.lfos[2].enabled = false
        engine.lfos[2].bindings = [LFOBinding(target: target, amount: 0.3)]

        let m = engine.modulationLookup(trackIndex: 1, kind: .filterFreq)()
        #expect(m?.bound == true)
        #expect(m?.reachDown == 0.75 && m?.reachUp == 0.75)
    }

    @Test("modulationLookup range is zero when only disabled LFOs bind")
    @MainActor
    func lookupRangeZeroWhenDisabled() {
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 0, kind: .crushBits)
        engine.lfos[3].enabled = false
        engine.lfos[3].bindings = [LFOBinding(target: target, amount: 0.6)]
        let m = engine.modulationLookup(trackIndex: 0, kind: .crushBits)()
        #expect(m?.bound == true)
        #expect(m?.reachDown == 0 && m?.reachUp == 0)
    }

    @Test("modulationLookup range is zero for an enabled LFO at depth 0")
    @MainActor
    func lookupRangeZeroAtZeroDepth() {
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 4, kind: .crushRate)
        engine.lfos[0].enabled = true
        engine.lfos[0].bindings = [LFOBinding(target: target, amount: 0)]
        let m = engine.modulationLookup(trackIndex: 4, kind: .crushRate)()
        #expect(m?.bound == true)
        #expect(m?.reachDown == 0 && m?.reachUp == 0)
    }
}
