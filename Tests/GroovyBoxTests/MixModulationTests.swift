import Testing
import Foundation
@testable import GroovyBox

@Suite("Mix modulation")
struct MixModulationTests {

    /// One voice on track 0 playing a constant 1.0 sample, block of 256.
    private func render(ramps: [TrackMixRamp], pan: Float = 0, panRole: Float = 0,
                        gain: Float = 1) -> (l: [Float], r: [Float]) {
        let n = 256
        var pool = VoicePool()
        let sample = SampleRef([Float](repeating: 1, count: 4096))
        _ = pool.activate(trackIndex: 0, sample: sample, velocity: 1, gain: gain,
                          pan: pan, panRole: panRole, triggerFrame: 0)
        var tl = [[Float]](repeating: [Float](repeating: 0, count: n), count: Const.tracks.count)
        var tr = tl
        var tmp = [Float](repeating: 0, count: n)
        var pl = tmp, pr = tmp
        renderVoices(voicePool: &pool, trackBufL: &tl, trackBufR: &tr, tempBuf: &tmp,
                     panBufL: &pl, panBufR: &pr, fadeRamp: [Float](repeating: 1, count: VoicePool.fadeSamples),
                     mixRamps: ramps, frameCount: n)
        return (tl[0], tr[0])
    }

    private var idle: [TrackMixRamp] { [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count) }

    @Test("inactive ramps render exactly like the old path")
    func inactiveIdentical() {
        let out = render(ramps: idle, pan: 0.3, gain: 0.8)
        // Old path: L = 0.8 * min(1, 1 - 0.3), R = 0.8 * min(1, 1 + 0.3)
        #expect(out.l.allSatisfy { $0 == 0.8 * (1 - Float(0.3)) })
        #expect(out.r.allSatisfy { $0 == 0.8 })
    }

    @Test("gain ramp goes linearly from gain0 to gain1 across the block")
    func gainRamp() {
        var ramps = idle
        ramps[0] = TrackMixRamp(active: true, gain0: 1, gain1: 0, pan0: 0, pan1: 0, spread0: 0, spread1: 0)
        let out = render(ramps: ramps)
        #expect(abs(out.l[0] - 1) < 1e-6)
        #expect(abs(out.l[128] - 0.5) < 1e-6)
        #expect(out.l[255] < 0.01)
        // Monotone, no jumps.
        for i in 1..<256 { #expect(out.l[i] <= out.l[i - 1]) }
    }

    @Test("pan delta moves single-stem voices; spread delta moves stems by role")
    func panAndSpread() {
        var ramps = idle
        ramps[0] = TrackMixRamp(active: true, gain0: 1, gain1: 1, pan0: -1, pan1: -1, spread0: 0, spread1: 0)
        let hardLeft = render(ramps: ramps)
        #expect(hardLeft.r.allSatisfy { $0 == 0 })
        // Stem B (role +1) at base pan +0.2, spread delta +0.8 -> pan +1 (hard right).
        ramps[0] = TrackMixRamp(active: true, gain0: 1, gain1: 1, pan0: -1, pan1: -1, spread0: 0.8, spread1: 0.8)
        let stemB = render(ramps: ramps, pan: 0.2, panRole: 1)
        #expect(stemB.l.allSatisfy { abs($0) < 1e-6 }, "stems ignore the pan delta and take the spread delta")
    }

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
