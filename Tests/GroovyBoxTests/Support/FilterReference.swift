import Foundation
import Testing

/// Tolerance references for the filter unit renders (filter follow-ups C3):
/// a summary of each render, compared with a relative tolerance instead of
/// an FNV pin, so a libm or toolchain change at the last bit does not move
/// them while a real DSP change does. Export-level guards stay FNV.
///
/// `summary` cuts a channel into 64 equal windows and takes per window its
/// RMS, one point sample (`i * n / 64 + n / 128`), its peak |x| and its
/// peak |x[n] - x[n-1]| (plan review 6: RMS and points alone can miss a
/// click): 256 values; then the mean of every `meanBlock` (64) samples.
/// The means catch a one-sample click wherever it lands: a click of c moves
/// its block's mean by exactly c / 64 (7.8e-4 for c = 0.05), above the
/// tolerance for any block mean under 0.68, while a window peak misses a
/// click that does not exceed its window's largest value (17 % of positions
/// on `bitIdentity`'s render; drift review). `check` expects equal counts
/// and `|got - ref| <= 1e-4 + 1e-3 * |ref|` per entry; on failure it prints
/// `got` as a Swift array literal ("FILTERREF <name>: [...]") to re-record.
enum FilterReference {
    static let windows = 64
    static let meanBlock = 64

    static func summary(_ x: [Float]) -> [Float] {
        let n = x.count
        guard n >= windows else { return [] }
        var rms = [Float](), points = [Float](), peaks = [Float](), slopes = [Float]()
        for w in 0..<windows {
            let lo = w * n / windows, hi = (w + 1) * n / windows
            var e = 0.0
            var peak: Float = 0, slope: Float = 0
            for i in lo..<hi {
                e += Double(x[i]) * Double(x[i])
                peak = max(peak, abs(x[i]))
                if i > 0 { slope = max(slope, abs(x[i] - x[i - 1])) }
            }
            rms.append(Float((e / Double(hi - lo)).squareRoot()))
            points.append(x[w * n / windows + n / (2 * windows)])
            peaks.append(peak)
            slopes.append(slope)
        }
        var means = [Float]()
        for lo in stride(from: 0, to: n, by: meanBlock) {
            let hi = min(lo + meanBlock, n)
            var sum = 0.0
            for i in lo..<hi { sum += Double(x[i]) }
            means.append(Float(sum / Double(hi - lo)))
        }
        return rms + points + peaks + slopes + means
    }

    /// True when every entry of `got` is within tolerance of `ref`.
    static func matches(_ got: [Float], _ ref: [Float]) -> Bool {
        got.count == ref.count && zip(got, ref).allSatisfy { abs($0 - $1) <= 1e-4 + 1e-3 * abs($1) }
    }

    static func summary(stereo: (left: [Float], right: [Float])) -> [Float] {
        summary(stereo.left) + summary(stereo.right)
    }

    static func check(_ name: String, _ got: [Float], _ ref: [Float],
                      sourceLocation: SourceLocation = #_sourceLocation) {
        var bad: [Int] = []
        if got.count == ref.count {
            for i in got.indices where !(abs(got[i] - ref[i]) <= 1e-4 + 1e-3 * abs(ref[i])) { bad.append(i) }
        }
        let ok = got.count == ref.count && bad.isEmpty
        #expect(ok, "\(name): \(got.count) / \(ref.count) values, \(bad.count) off (first \(bad.prefix(8)))",
                sourceLocation: sourceLocation)
        if !ok { print("FILTERREF \(name): [" + got.map { "\($0)" }.joined(separator: ", ") + "]") }
    }
}
