import Foundation

/// Fundamental estimate by normalised autocorrelation with parabolic
/// peak interpolation. Test-only; good to well under 1% on tonal hits.
enum PitchMeasure {
    static func fundamental(_ x: [Float], sampleRate sr: Int, from start: Int, count n: Int,
                            minHz: Double = 20, maxHz: Double = 2000) -> Double {
        let end = min(x.count, start + n)
        let seg = Array(x[start..<end]).map(Double.init)
        let minLag = max(2, Int(Double(sr) / maxHz))
        let maxLag = min(seg.count / 2, Int(Double(sr) / minHz))
        guard maxLag > minLag + 2 else { return 0 }
        func r(_ lag: Int) -> Double {
            var num = 0.0, e0 = 0.0, e1 = 0.0
            for i in 0..<(seg.count - lag) {
                num += seg[i] * seg[i + lag]; e0 += seg[i] * seg[i]; e1 += seg[i + lag] * seg[i + lag]
            }
            return e0 > 0 && e1 > 0 ? num / sqrt(e0 * e1) : 0
        }
        let vals = (minLag...maxLag).map { r($0) }
        // First peak above 0.9 of the global maximum: avoids octave errors.
        let top = vals.max() ?? 0
        var best = vals.firstIndex { $0 >= 0.9 * top } ?? 0
        while best + 1 < vals.count && vals[best + 1] > vals[best] { best += 1 }
        var lag = Double(best + minLag)
        if best > 0 && best + 1 < vals.count {
            let a = vals[best - 1], b = vals[best], c = vals[best + 1]
            let d = a - 2 * b + c
            if d != 0 { lag += 0.5 * (a - c) / d }
        }
        return Double(sr) / lag
    }
}
