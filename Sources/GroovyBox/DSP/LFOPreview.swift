import Foundation

/// The LFO panel's display curve: the LFO's output over one bar (4 beats)
/// at the current tempo. Pure, so it is tested without UI. Uses the same
/// `LFOShape.output` the audio thread uses.
enum LFOPreview {
    /// Fixed sample count, whatever the rate, so the draw cost is bounded.
    static let pointCount = 512

    /// LFO cycles in one bar. Synced rates do not depend on tempo; a free
    /// rate fills `rateHz * barSeconds`. Invalid tempos give 0.
    static func cyclesPerBar(rateMode: LFORateMode, rateHz: Double,
                             division: LFODivision, bpm: Double) -> Double {
        switch rateMode {
        case .sync:
            return 4 * division.cyclesPerBeat
        case .free:
            guard bpm.isFinite, bpm > 0, rateHz.isFinite else { return 0 }
            return rateHz * 4 * 60 / bpm
        }
    }

    /// `points` values at x = i / (points - 1) across the bar. BI values
    /// are -1...1, UNI values 0...1 (as `LFOPolarity.unipolar` maps the
    /// output). `phaseAtPlayhead` is the LFO's raw phase (before
    /// `phaseOffset`) at bar position `playhead` (0..<1); when stopped,
    /// pass the current phase and playhead 0.
    static func curve(shape: LFOShape, polarity: LFOPolarity, phaseOffset: Double,
                      cyclesPerBar: Double, phaseAtPlayhead: Double, playhead: Double,
                      points: Int = pointCount) -> [Double] {
        let n = max(2, points)
        let c = cyclesPerBar.isFinite ? max(0, cyclesPerBar) : 0
        let p0 = phaseAtPlayhead.isFinite ? phaseAtPlayhead : 0
        let off = phaseOffset.isFinite ? phaseOffset : 0
        let ph = playhead.isFinite ? playhead : 0
        // Unwrapped phase at the bar start, before the offset.
        let barStart = p0 - ph * c
        // Tolerant of float noise when barStart sits on an integer.
        let barStartWhole = (barStart + 1e-9).rounded(.down)
        var out = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let x = Double(i) / Double(n - 1)
            let u = barStart + x * c + off
            var frac = u - u.rounded(.down)
            if frac >= 1 { frac = 0 }   // guards rounding at huge u
            let held: Double
            if shape == .sampleHold {
                // Cycle index counted from the bar start (ruling P7), so
                // the staircase does not jump when the live phase wraps.
                let k = (u - barStartWhole + 1e-9).rounded(.down)
                held = sampleHoldExample(k.isFinite && abs(k) < 1e15 ? Int(k) : 0)
            } else {
                held = 0
            }
            let v = shape.output(phase: frac, held: held)
            out[i] = polarity == .unipolar ? (v + 1) / 2 : v
        }
        return out
    }

    /// Illustrative S&H level for cycle `k`: a fixed SplitMix64 hash, so
    /// the example is deterministic. The real values are random.
    static func sampleHoldExample(_ k: Int) -> Double {
        var z = UInt64(bitPattern: Int64(k)) &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53) * 2 - 1
    }
}
