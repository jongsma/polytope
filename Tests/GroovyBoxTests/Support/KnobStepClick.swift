import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The knob length glide click harness (plan 2026-12-11, rulings 1-3, 7, 8):
/// one C++ delay or reverb unit (what the app plays) on a steady sine,
/// a knob stepped while it runs, no LFO. The click metric is
/// `maxSecondDifference` over a window from the change, against the same
/// window of two renders without the change (old values throughout, final
/// values throughout).
enum KnobStepClick {
    enum Family { case delay, reverb }

    /// One knob step: at the start of `block`, `key` becomes `value`.
    typealias Step = (block: Int, key: String, value: Double)

    struct Case {
        var family: Family
        var type: Int
        var params: [String: Double]
        /// The knob changes; the first step's block is the change block.
        var steps: [Step]
        var amp: Float = 0.5
        var freq: Float = 1000
        /// Frames measured from the change frame (ruling 3).
        var window: Int = 44100
        var blocks: Int = 172 + 88
    }

    /// Ruling 2: a glide reads under `margin` x the no-change baseline; a
    /// snap at least `2 * margin`.
    static let margin: Float = 8

    static let blockSize = 512
    static let sampleRate = 44100

    /// The params with every step applied (the final values).
    static func finalParams(_ c: Case) -> [String: Double] {
        var p = c.params
        for s in c.steps { p[s.key] = s.value }
        return p
    }

    /// The per-block params schedule: `params` at block 0, then each step's
    /// dict at its block (steps on one block merge).
    static func schedule(_ c: Case) -> [Int: [String: Double]] {
        var out: [Int: [String: Double]] = [0: c.params]
        var current = c.params
        for s in c.steps.sorted(by: { $0.block < $1.block }) {
            current[s.key] = s.value
            out[s.block] = current
        }
        return out
    }

    /// A Double-phase sine (a Float phase jitters at large n and raises the
    /// curvature floor).
    static func sine(_ c: Case) -> [Float] {
        let n = c.blocks * blockSize
        let w = 2 * Double.pi * Double(c.freq) / Double(sampleRate)
        return (0..<n).map { Float(Double(c.amp) * sin(w * Double($0))) }
    }

    /// The C++ unit's output for `schedule` (both channels).
    static func render(_ c: Case, schedule: [Int: [String: Double]], input: [Float])
        -> (l: [Float], r: [Float]) {
        let x = (l: input, r: input)
        switch c.family {
        case .delay:
            let blocks = (0..<c.blocks).map { i -> DelayRender.Block in
                var b = DelayRender.Block(frames: blockSize)
                if let p = schedule[i] { b.params = .some(p) }
                return b
            }
            let out = DelayRender.renderCpp(type: c.type, sampleRate: sampleRate, blocks, input: x)
            return (out.render.l, out.render.r)
        case .reverb:
            let blocks = (0..<c.blocks).map { i -> ReverbRender.Block in
                var b = ReverbRender.Block(frames: blockSize)
                if let p = schedule[i] { b.params = .some(p) }
                return b
            }
            let out = ReverbRender.renderCpp(type: c.type, sampleRate: sampleRate, blocks, input: x)
            return (out.render.l, out.render.r)
        }
    }

    /// The change frame and the measured window of a case.
    static func window(_ c: Case) -> Range<Int> {
        let from = (c.steps.map(\.block).min() ?? 0) * blockSize
        return from..<min(c.blocks * blockSize, from + c.window)
    }

    static func secondDifference(_ out: (l: [Float], r: [Float]), _ w: Range<Int>) -> Float {
        // Two frames before the window, so the change frame itself counts.
        let lo = max(0, w.lowerBound - 2)
        return max(maxSecondDifference(Array(out.l[lo..<w.upperBound])),
                   maxSecondDifference(Array(out.r[lo..<w.upperBound])))
    }

    /// Ruling 1: the stepped render's metric, the larger of the two
    /// no-change renders' metrics, their ratio and the stepped peak.
    static func measure(_ c: Case) -> (stepped: Float, baseline: Float, ratio: Float, peak: Float) {
        let input = sine(c)
        let w = window(c)
        let stepped = render(c, schedule: schedule(c), input: input)
        let old = render(c, schedule: [0: c.params], input: input)
        let fin = render(c, schedule: [0: finalParams(c)], input: input)
        let s = secondDifference(stepped, w)
        let b = max(secondDifference(old, w), secondDifference(fin, w))
        var peak: Float = 0
        for i in w { peak = max(peak, abs(stepped.l[i]), abs(stepped.r[i])) }
        return (s, b, b > 0 ? s / b : .infinity, peak)
    }

    /// One log line per case for the ruling-2 table.
    static func log(_ name: String, _ r: (stepped: Float, baseline: Float, ratio: Float, peak: Float)) {
        print("KNOBCLICK \(name) stepped \(r.stepped) baseline \(r.baseline) ratio \(r.ratio) peak \(r.peak)")
    }
}
