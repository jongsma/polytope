import Testing
import Foundation
@testable import GroovyBox

@Suite("ModOffsetTable")
struct ModOffsetTableTests {

    @Test("starts at zero, add accumulates, zero clears")
    func addAndZero() {
        let t = ModOffsetTable(trackCount: 6)
        #expect(t.offset(track: 2, target: .dlFeedback) == 0)
        t.add(0.25, track: 2, target: .dlFeedback)
        t.add(0.5, track: 2, target: .dlFeedback)
        #expect(t.offset(track: 2, target: .dlFeedback) == 0.75)
        #expect(t.offset(track: 1, target: .dlFeedback) == 0)
        t.zero()
        #expect(t.offset(track: 2, target: .dlFeedback) == 0)
    }

    @Test("out-of-range track is ignored")
    func outOfRange() {
        let t = ModOffsetTable(trackCount: 2)
        t.add(1, track: 5, target: .gain)
        t.add(1, track: -1, target: .gain)
        #expect(t.offset(track: 5, target: .gain) == 0)
        #expect(!t.modulation(track: 5).hasAnyOffset)
    }

    @Test("modulation view reads the track's row")
    func viewReadsRow() {
        let t = ModOffsetTable(trackCount: 3)
        t.set(-0.4, track: 1, target: .rvSize)
        let m = t.modulation(track: 1)
        #expect(m[.rvSize] == -0.4)
        #expect(m[.rvMix] == 0)
        #expect(m.hasAnyOffset)
        #expect(!t.modulation(track: 0).hasAnyOffset)
        #expect(FXModulation.zero[.rvSize] == 0)
    }

    @Test("accumulateLFOs routes a binding to its target")
    func accumulateRoutes() {
        let t = ModOffsetTable(trackCount: 6)
        // Square at phase 0 outputs -1 for the first half cycle.
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: 2, kind: .dlFeedback), amount: 0.5)]
        let off = LFO(enabled: false, rateHz: 1, shape: .square)
        off.bindings = [LFOBinding(target: LFOTarget(trackIndex: 2, kind: .dlFeedback), amount: 0.5)]
        accumulateLFOs(lfos: [lfo, off], table: t, frameCount: 512, bpm: 120)
        #expect(t.offset(track: 2, target: .dlFeedback) == -0.5)
        accumulateLFOs(lfos: [lfo, off], table: t, frameCount: 512, bpm: 120)
        #expect(t.offset(track: 2, target: .dlFeedback) == -0.5, "table is zeroed each call, not summed across blocks")
    }

    @Test("stutterLen modulation changes the loop length")
    func stutterLenModulation() {
        // stepSamples 100, LEN 4 -> 400-sample loop; offset +1 -> LEN 16 -> 1600.
        func run(offset: Double) -> [Float] {
            var st = FXState()
            st.stutterOn = true
            st.stutterLen = 4
            var l = (0..<1000).map { Float($0) }
            var r = l
            let table = ModOffsetTable(trackCount: 1)
            let bank = FilterBank(sampleRate: 44100)
            table.set(offset, track: 0, target: .stutterLen)
            let m = table.modulation(track: 0)
            FXProcessor.process(left: &l, right: &r, count: 1000, state: &st, stepSamples: 100,
                                filter: bank, channel: 0,
                                modulation: m.hasAnyOffset ? m : nil)
            return l
        }
        #expect(run(offset: 0)[464] == 64)   // replaying the captured loop
        #expect(run(offset: 1)[464] == 464)  // still capturing the longer loop
    }

    @Test("stutterLen offset with stutter off leaves audio untouched")
    func stutterOffUntouched() {
        var st = FXState()
        var l = (0..<256).map { Float($0) }
        var r = l
        let table = ModOffsetTable(trackCount: 1)
        table.set(1, track: 0, target: .stutterLen)
        FXProcessor.process(left: &l, right: &r, count: 256, state: &st, stepSamples: 100,
                            filter: FilterBank(sampleRate: 44100), channel: 0,
                            modulation: table.modulation(track: 0))
        #expect(l == (0..<256).map { Float($0) })
    }
}
