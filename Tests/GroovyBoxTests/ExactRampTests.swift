import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Post-migration clean-up B, quirk 4: the block ramp shared by the delays
/// and the reverbs (`gdsp::delay::Ramp`, `DelayCore.h`) no longer
/// accumulates its step. Sample `i` (1-based) of an `n`-frame ramp is
/// `start + i * ((target - start) / n)` below `n` and exactly the target
/// from `n` on (`rampAt`), so a ramp lands on its target and holds it
/// however often it is called. Driven through the `gdsp_debug_ramp` seam.
@Suite("Block ramps land exactly on their targets")
struct ExactRampTests {
    static func ramp(mode: Int32 = 0, _ start: Float, _ target: Float, frames: Int, calls: Int) -> [Float] {
        var out = [Float](repeating: .nan, count: calls)
        gdsp_debug_ramp(mode, start, target, Int32(frames), Int32(calls), &out)
        return out
    }

    struct Case: Sendable {
        var start: Float
        var target: Float
        var frames: Int
    }

    static let frameCounts = [1, 7, 221, 512, 1000, 4096]

    /// The hand cases, then 20,000 seeded ones with start and target in
    /// [-2, 2] and 1...4096 frames.
    static let cases: [Case] = {
        var all: [Case] = []
        for (s, t) in [(Float(0), Float(1)), (1, 0), (0.3, 0.7)] {
            for n in frameCounts { all.append(Case(start: s, target: t, frames: n)) }
        }
        var rng = SplitMix64(seed: 0xE4AC7)
        for _ in 0..<20_000 {
            let s = Float.random(in: -2...2, using: &rng)
            let t = Float.random(in: -2...2, using: &rng)
            let n = Int.random(in: 1...4096, using: &rng)
            all.append(Case(start: s, target: t, frames: n))
        }
        return all
    }()

    @Test("a ramp's last sample is its target, bit for bit, and the others follow start + i * step")
    func landsOnTarget() {
        var missed = 0
        var firstMiss = ""
        var offFormula = 0
        var firstOff = ""
        for c in Self.cases {
            let out = Self.ramp(c.start, c.target, frames: c.frames, calls: c.frames)
            if out[c.frames - 1].bitPattern != c.target.bitPattern {
                missed += 1
                if firstMiss.isEmpty {
                    firstMiss = "\(c.start) -> \(c.target) over \(c.frames) frames ends on \(out[c.frames - 1])"
                }
            }
            // The same IEEE operations in Swift, which never fuses.
            let step = (c.target - c.start) / Float(c.frames)
            for i in 0..<(c.frames - 1) {
                let want = c.start + Float(i + 1) * step
                if out[i].bitPattern != want.bitPattern {
                    offFormula += 1
                    if firstOff.isEmpty {
                        firstOff = "\(c.start) -> \(c.target) over \(c.frames) frames, sample \(i): \(out[i]), expected \(want)"
                    }
                }
            }
        }
        #expect(missed == 0, "\(missed) of \(Self.cases.count) ramps miss their target; first: \(firstMiss)")
        #expect(offFormula == 0, "\(offFormula) samples off start + i * step; first: \(firstOff)")
    }

    /// Review focus 3: a ramp called more often than its frame count (Spring
    /// and Modal call several per sample) holds the target.
    @Test("a ramp called past its end holds the target")
    func holdsTargetPastEnd() {
        var bad = 0
        var first = ""
        for c in Self.cases {
            let out = Self.ramp(c.start, c.target, frames: c.frames, calls: c.frames + 5)
            for v in out.suffix(6) where v.bitPattern != c.target.bitPattern {
                bad += 1
                if first.isEmpty { first = "\(c.start) -> \(c.target) over \(c.frames) frames: \(v) past the end" }
            }
        }
        #expect(bad == 0, "\(bad) values past the end are off the target; first: \(first)")
    }

    @Test("a ramp never turns back")
    func monotonic() {
        var bad = 0
        var first = ""
        for c in Self.cases {
            let out = Self.ramp(c.start, c.target, frames: c.frames, calls: c.frames + 5)
            var prev = c.start
            for (i, v) in out.enumerated() {
                let back = c.start <= c.target ? v < prev : v > prev
                if back {
                    bad += 1
                    if first.isEmpty {
                        first = "\(c.start) -> \(c.target) over \(c.frames) frames: sample \(i) is \(v) after \(prev)"
                    }
                }
                prev = v
            }
        }
        #expect(bad == 0, "\(bad) samples turn back; first: \(first)")
    }

    /// Ruling 6: `snap` and `land` leave a ramp that returns its value from
    /// `next()`. Mode 1: an unprimed `beginBlock` snaps and its caller still
    /// calls `next()` every sample. Mode 2: a finished ramp, landed, then
    /// snapped elsewhere.
    @Test("next() after a snap or a land returns the snapped value")
    func snapHolds() {
        for c in Self.cases.prefix(400) {
            let calls = c.frames + 5
            let unprimed = Self.ramp(mode: 1, c.start, c.target, frames: c.frames, calls: calls)
            #expect(unprimed.allSatisfy { $0.bitPattern == c.target.bitPattern },
                    "unprimed beginBlock to \(c.target) over \(c.frames) frames: \(unprimed.prefix(3))")
            let snapped = Self.ramp(mode: 2, c.start, c.target, frames: c.frames, calls: calls)
            #expect(snapped.allSatisfy { $0.bitPattern == c.start.bitPattern },
                    "land then snap(\(c.start)) after \(c.frames) frames: \(snapped.prefix(3))")
            // Mode 3: reset() part-way (after frames / 2 calls) holds the
            // value the ramp had reached.
            let half = c.frames / 2
            let step = (c.target - c.start) / Float(c.frames)
            let held = half == 0 ? c.start : c.start + Float(half) * step
            let afterReset = Self.ramp(mode: 3, c.start, c.target, frames: c.frames, calls: calls)
            #expect(afterReset.allSatisfy { $0.bitPattern == held.bitPattern },
                    "reset after \(half) of \(c.frames) frames: \(afterReset.prefix(3)), expected \(held)")
        }
    }

    /// A ramp begun over no frames (or a negative count) is a one-frame
    /// ramp: its first value is already the target.
    @Test("an empty ramp is on its target at once", arguments: [0, -3])
    func emptyRamp(frames: Int) {
        for (s, t) in [(Float(0), Float(1)), (1, 0), (0.3, 0.7)] {
            let out = Self.ramp(s, t, frames: frames, calls: 3)
            #expect(out.allSatisfy { $0.bitPattern == t.bitPattern },
                    "\(s) -> \(t) over \(frames) frames: \(out)")
        }
    }

    /// The FDN and Diffusion line gains ramp through the shared `Ramp`, not
    /// an accumulator of their own.
    @Test("FDN and Diffusion keep no accumulating gain ramp", arguments: ["ReverbFDN.cpp", "ReverbDiffusion.cpp"])
    func noAccumulatingGainRamps(file: String) throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/GroovyDSP/\(file)")
        let text = try String(contentsOf: source, encoding: .utf8)
        #expect(!text.contains("gainStep"), "\(file) still steps its gain ramp itself (gainStep)")
        #expect(!text.contains("rampGains"), "\(file) still keeps its own ramp values (rampGains)")
        #expect(text.contains("Ramp gainRamp["), "\(file) has no Ramp per line (gainRamp)")
    }
}
