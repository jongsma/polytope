import Foundation
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the filter tests: render a mono signal through one
/// filter channel in 512-frame blocks, and the analytic RBJ biquad response.
enum FilterTest {
    static let sr = 44100

    static func params(on: Bool = true, type: Int32 = Int32(GDSP_FILTER_LP), cutoff: Float = 1000,
                       res: Float = 0.707, drive: Float = 0) -> GDSPFilterParams {
        GDSPFilterParams(on: on ? 1 : 0, model: 0, type: type, cutoffHz: cutoff, res: res, drive: drive)
    }

    /// Mono in, left channel out (right gets the same input). `schedule`
    /// returns the params for block `b`; the default holds `params`.
    static func render(_ input: [Float], params: GDSPFilterParams, block: Int = 512,
                       bank: FilterBank = FilterBank(sampleRate: sr), channel: Int = 0,
                       schedule: ((Int) -> GDSPFilterParams)? = nil) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        var l = [Float](repeating: 0, count: block)
        var r = [Float](repeating: 0, count: block)
        var start = 0, b = 0
        while start < input.count {
            let n = min(block, input.count - start)
            for i in 0..<n { l[i] = input[start + i]; r[i] = input[start + i] }
            bank.process(channel: channel, left: &l, right: &r, count: n, params: schedule?(b) ?? params)
            for i in 0..<n { out[start + i] = l[i] }
            start += n; b += 1
        }
        return out
    }

    /// Peak amplitude of the sine at integer `freq` Hz in the last half
    /// second of `x` (exact DFT bin: window 22050 samples, freq even).
    static func toneAmp(_ x: [Float], freq: Int) -> Float {
        let w = Array(x.suffix(22050))
        return harmonicAmplitude(signal: w, bin: freq * w.count / sr, fundamental: Float(freq), sr: Float(sr))
    }

    /// |H| in dB of the RBJ cookbook biquad (type 0 LP, 1 HP, 2 BP with
    /// constant 0 dB peak) at `f`, designed and evaluated at `rate`.
    static func rbjDb(type: Int, fc: Double, q: Double, f: Double, rate: Double) -> Double {
        let w0 = 2 * Double.pi * fc / rate
        let alpha = sin(w0) / (2 * q), c = cos(w0)
        let b: [Double]
        switch type {
        case 1: b = [(1 + c) / 2, -(1 + c), (1 + c) / 2]
        case 2: b = [alpha, 0, -alpha]
        default: b = [(1 - c) / 2, 1 - c, (1 - c) / 2]
        }
        let a = [1 + alpha, -2 * c, 1 - alpha]
        let w = 2 * Double.pi * f / rate
        func eval(_ k: [Double]) -> (Double, Double) {
            (k[0] + k[1] * cos(-w) + k[2] * cos(-2 * w), k[1] * sin(-w) + k[2] * sin(-2 * w))
        }
        let (nr, ni) = eval(b), (dr, di) = eval(a)
        return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
    }

    static func cents(_ measured: Double, _ expected: Double) -> Double {
        1200 * log2(measured / expected)
    }
}
