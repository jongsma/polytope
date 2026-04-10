import Foundation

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
