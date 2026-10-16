import Testing
import Foundation
@testable import GroovyBox

@Suite("Mix modulation")
struct MixModulationTests {

    private var idle: [TrackMixRamp] { [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count) }

    @Test("computeMixRamps: offset engages, ramps from rest, then returns to rest")
    func mixRampReturnsToRest() {
        var pattern = SequencerPattern()
        pattern.tracks[1].gain = 1.0
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        var ramps = idle

        table.set(-0.5, track: 1, target: .gain)  // 1.0 = 2/3 travel -> 1/6 travel = 0.25
        computeMixRamps(pattern: pattern, table: table, ramps: &ramps)
        #expect(ramps[1].active)
        #expect(ramps[1].gain0 == 1.0)                // starts at rest
        #expect(abs(ramps[1].gain1 - 0.25) < 1e-6)
        #expect(!ramps[0].active)

        table.zero()
        computeMixRamps(pattern: pattern, table: table, ramps: &ramps)
        #expect(ramps[1].active, "one more block to glide back")
        #expect(abs(ramps[1].gain0 - 0.25) < 1e-6)
        #expect(ramps[1].gain1 == 1.0)

        computeMixRamps(pattern: pattern, table: table, ramps: &ramps)
        #expect(!ramps[1].active, "settled: back on the bit-identical path")
    }
}
