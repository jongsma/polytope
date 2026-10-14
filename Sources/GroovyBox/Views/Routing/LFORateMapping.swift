import Foundation

/// The LFO panel's rate knob. Free: a log mapping of the knob's normalised
/// position to 0.05...20 Hz, so each octave gets the same travel and the
/// middle is 1 Hz (ruling P5). Sync: the eight `LFODivision` values as
/// knob detents, slowest first.
enum LFORateMapping {
    static let minHz = 0.05
    static let maxHz = 20.0
    private static let ratio = maxHz / minHz   // 400

    static func norm(forHz hz: Double) -> Double {
        guard hz.isFinite, hz > minHz else { return 0 }
        return min(1, log(hz / minHz) / log(ratio))
    }

    static func hz(forNorm n: Double) -> Double {
        guard n.isFinite else { return minHz }
        let c = min(1, max(0, n))
        if c == 0 { return minHz }
        if c == 1 { return maxHz }
        return minHz * pow(ratio, c)
    }

    static func index(of d: LFODivision) -> Int {
        LFODivision.allCases.firstIndex(of: d) ?? 0
    }

    static func division(atIndex x: Double) -> LFODivision {
        let all = LFODivision.allCases
        guard x.isFinite else { return all[0] }
        let i = Int(min(Double(all.count - 1), max(0, x.rounded())))
        return all[i]
    }

    static func hzLabel(_ hz: Double) -> String {
        hz < 10 ? String(format: "%.2f Hz", hz) : String(format: "%.1f Hz", hz)
    }
}
