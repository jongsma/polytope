import Testing
import Foundation
@testable import GroovyBox

/// `sequencerRender`'s optional per-track sum mask: a masked track still
/// renders (FX, choke, meter) but stays out of the master sum, so offline
/// export can take a subset mix and per-track stems from one render.
@Suite("Sum mask")
struct SumMaskTests {
    static let kick = Const.tracks.firstIndex(of: "kick")!

    static func kickPattern() -> SequencerPattern {
        var p = SequencerPattern()
        for t in p.tracks.indices {
            for s in p.tracks[t].steps.indices { p.tracks[t].steps[s] = false }
        }
        for s in [0, 4, 8, 12] { p.tracks[kick].steps[s] = true }
        return p
    }

    /// Renders 16 steps in 512-frame blocks; returns the master peak, the
    /// kick track buffer peak after the first block, and the master output.
    static func run(mask: [Bool]?) -> (masterPeak: Float, kickPeak: Float, master: [Float]) {
        let rig = AudioThreadSafetyTests.Rig(pattern: kickPattern())
        rig.sumMask = mask
        let total = 16 * SequencerPosition.stepSamples(bpm: rig.pattern.bpm)
        var master: [Float] = []
        var kickPeak: Float = 0
        var done = 0, block = 0
        while done < total {
            let n = min(512, total - done)
            rig.setFrames(n)
            rig.render(frames: n)
            master += UnsafeBufferPointer(start: rig.left, count: n)
            if block == 0 {
                kickPeak = rig.trackBuffers.left(kick)[0..<n].map { abs($0) }.max() ?? 0
            }
            done += n; block += 1
        }
        return (master.map { abs($0) }.max() ?? 0, kickPeak, master)
    }

    @Test func maskedTrackLeavesMaster() {
        var mask = [Bool](repeating: true, count: Const.tracks.count)
        mask[Self.kick] = false
        let r = Self.run(mask: mask)
        #expect(r.masterPeak < 1e-6)
        #expect(r.kickPeak > 0.01)
    }

    @Test func nilMaskMatchesAllTrue() {
        let a = Self.run(mask: nil)
        let b = Self.run(mask: [Bool](repeating: true, count: Const.tracks.count))
        #expect(a.masterPeak > 0.01)
        #expect(a.master == b.master)
    }
}
