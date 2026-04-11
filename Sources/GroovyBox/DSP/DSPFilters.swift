import Foundation
import Accelerate

struct BiquadFilter {
    enum FilterType {
        case lowpass
        case highpass
        case bandpass
    }

    private var b0: Float = 0, b1: Float = 0, b2: Float = 0
    private var a1: Float = 0, a2: Float = 0
    private var x1: Float = 0, x2: Float = 0
    private var y1: Float = 0, y2: Float = 0

    static func lowpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> BiquadFilter {
        var f = BiquadFilter()
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * 0.49) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        f.b0 = ((1 - cosw0) / 2) / a0
        f.b1 = (1 - cosw0) / a0
        f.b2 = ((1 - cosw0) / 2) / a0
        f.a1 = (-2 * cosw0) / a0
        f.a2 = (1 - alpha) / a0
        return f
    }

    static func highpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> BiquadFilter {
        var f = BiquadFilter()
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * 0.49) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        f.b0 = ((1 + cosw0) / 2) / a0
        f.b1 = (-(1 + cosw0)) / a0
        f.b2 = ((1 + cosw0) / 2) / a0
        f.a1 = (-2 * cosw0) / a0
        f.a2 = (1 - alpha) / a0
        return f
    }

    static func bandpass(center: Float, bandwidth: Float, sampleRate: Float) -> BiquadFilter {
        var f = BiquadFilter()
        let w0 = 2 * Float.pi * min(center, sampleRate * 0.49) / sampleRate
        let bw = max(bandwidth, 10)
        let q = center / bw
        let alpha = sin(w0) / (2 * max(q, 0.1))
        let a0 = 1 + alpha
        f.b0 = alpha / a0
        f.b1 = 0
        f.b2 = -alpha / a0
        f.a1 = (-2 * cos(w0)) / a0
        f.a2 = (1 - alpha) / a0
        return f
    }

    mutating func process(_ input: [Float]) -> [Float] {
        var output = [Float](repeating: 0, count: input.count)
        for i in 0..<input.count {
            let x0 = input[i]
            let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
            output[i] = y0
        }
        return output
    }

    mutating func processSample(_ x0: Float) -> Float {
        let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x0
        y2 = y1; y1 = y0
        return y0
    }

    mutating func reset() {
        x1 = 0; x2 = 0; y1 = 0; y2 = 0
    }

    /// Update coefficients from another filter without resetting internal state.
    /// Prevents crackle when sweeping filter parameters in real-time.
    mutating func updateCoefficients(from other: BiquadFilter) {
        b0 = other.b0; b1 = other.b1; b2 = other.b2
        a1 = other.a1; a2 = other.a2
    }
}

// MARK: - VDSPBiquad

/// Block-based biquad filter for audio-thread use, backed by vDSP.Biquad (Accelerate).
/// Coefficients follow the convention [b0, b1, b2, a1, a2] with a0 already divided out.
/// `BiquadFilter` (scalar) is kept unchanged; this class handles block processing.
final class VDSPBiquad: @unchecked Sendable {
    private var setup: vDSP.Biquad<Float>

    private init(b0: Float, b1: Float, b2: Float, a1: Float, a2: Float) {
        // vDSP.Biquad uses the same H(z) convention; a1/a2 have the same sign as BiquadFilter.
        // The Swift overlay requires Double coefficients even for Float processing.
        self.setup = vDSP.Biquad(
            coefficients: [Double(b0), Double(b1), Double(b2), Double(a1), Double(a2)],
            channelCount: 1,
            sectionCount: 1,
            ofType: Float.self
        )!
    }

    static func lowpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> VDSPBiquad {
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * 0.49) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        let b0 = ((1 - cosw0) / 2) / a0
        let b1 = (1 - cosw0) / a0
        let b2 = ((1 - cosw0) / 2) / a0
        let a1 = (-2 * cosw0) / a0
        let a2 = (1 - alpha) / a0
        return VDSPBiquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }

    static func highpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> VDSPBiquad {
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * 0.49) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        let b0 = ((1 + cosw0) / 2) / a0
        let b1 = (-(1 + cosw0)) / a0
        let b2 = ((1 + cosw0) / 2) / a0
        let a1 = (-2 * cosw0) / a0
        let a2 = (1 - alpha) / a0
        return VDSPBiquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }

    static func bandpass(center: Float, bandwidth: Float, sampleRate: Float) -> VDSPBiquad {
        let w0 = 2 * Float.pi * min(center, sampleRate * 0.49) / sampleRate
        let bw = max(bandwidth, 10)
        let q = center / bw
        let alpha = sin(w0) / (2 * max(q, 0.1))
        let a0 = 1 + alpha
        let b0 = alpha / a0
        let b1: Float = 0
        let b2 = -alpha / a0
        let a1 = (-2 * cos(w0)) / a0
        let a2 = (1 - alpha) / a0
        return VDSPBiquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }

    func process(_ input: [Float], _ output: inout [Float], count: Int) {
        let result = setup.apply(input: Array(input.prefix(count)))
        let n = min(count, result.count)
        for i in 0..<n {
            output[i] = result[i]
        }
    }

    func processInPlace(_ buffer: inout [Float], count: Int) {
        let result = setup.apply(input: Array(buffer.prefix(count)))
        let n = min(count, result.count)
        for i in 0..<n {
            buffer[i] = result[i]
        }
    }
}
