import Foundation
import Accelerate

struct BiquadFilter {
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0
    private var a1: Float = 0, a2: Float = 0
    private var x1: Float = 0, x2: Float = 0
    private var y1: Float = 0, y2: Float = 0

    static func lowpass(cutoff: Float, sampleRate: Float, q: Float = Const.butterworthQ) -> BiquadFilter {
        var f = BiquadFilter()
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * Const.nyquistSafety) / sampleRate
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

    static func highpass(cutoff: Float, sampleRate: Float, q: Float = Const.butterworthQ) -> BiquadFilter {
        var f = BiquadFilter()
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * Const.nyquistSafety) / sampleRate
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
        let w0 = 2 * Float.pi * min(center, sampleRate * Const.nyquistSafety) / sampleRate
        // Clamp bandwidth to a tiny minimum (0.1 Hz) -- the previous 10 Hz
        // clamp was too aggressive and prevented narrow resonant filters.
        let bw = max(bandwidth, 0.1)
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

    static func peak(freq: Float, gain_dB: Float, q: Float, sampleRate: Float) -> BiquadFilter {
        var f = BiquadFilter()
        let A  = pow(10, gain_dB / 40)
        let w0 = 2 * Float.pi * min(freq, sampleRate * Const.nyquistSafety) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = 1 + alpha / A
        f.b0 =  (1 + alpha * A) / a0
        f.b1 =  (-2 * cosw0)    / a0
        f.b2 =  (1 - alpha * A) / a0
        f.a1 =  (-2 * cosw0)    / a0
        f.a2 =  (1 - alpha / A) / a0
        return f
    }

    static func highShelf(freq: Float, gain_dB: Float, q: Float = 0.707, sampleRate: Float) -> BiquadFilter {
        var f = BiquadFilter()
        let A     = pow(10, gain_dB / 40)
        let w0    = 2 * Float.pi * min(freq, sampleRate * Const.nyquistSafety) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let sqA   = sqrt(A)
        let a0    = (A + 1) - (A - 1) * cosw0 + 2 * sqA * alpha
        f.b0 =  A * ((A + 1) + (A - 1) * cosw0 + 2 * sqA * alpha) / a0
        f.b1 = -2 * A * ((A - 1) + (A + 1) * cosw0)                / a0
        f.b2 =  A * ((A + 1) + (A - 1) * cosw0 - 2 * sqA * alpha)  / a0
        f.a1 =  2 * ((A - 1) - (A + 1) * cosw0)                    / a0
        f.a2 =  ((A + 1) - (A - 1) * cosw0 - 2 * sqA * alpha)      / a0
        return f
    }

    mutating func process(_ input: [Float]) -> [Float] {
        var output = [Float](repeating: 0, count: input.count)
        process(input, into: &output, count: input.count)
        return output
    }

    mutating func process(_ input: [Float], into output: inout [Float], count: Int) {
        for i in 0..<count {
            let x0 = input[i]
            let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
            output[i] = y0
        }
    }

    mutating func processInPlace(_ buffer: inout [Float], count: Int) {
        for i in 0..<count {
            let x0 = buffer[i]
            let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
            buffer[i] = y0
        }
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

    #if DEBUG
    /// TEST ONLY: the coefficients, for the C++ Modal bandpass pin.
    var coefficientsForTesting: (b0: Float, b1: Float, b2: Float, a1: Float, a2: Float) {
        (b0, b1, b2, a1, a2)
    }
    #endif
}

/// BiquadFilter.highpass coefficients (Float, verbatim) run with Double
/// state. Near z = 1 (hp_freq 10 Hz) a Float recursion's rounding noise
/// reaches about -60 dB of the signal and depends on the exact input
/// bits, so a Float reference cannot be matched by the C++ stream to
/// -60 dB. Both sides use this form (C++ `HighpassD` in DSPCore.h).
func highpassDouble(_ x: inout [Float], count: Int, cutoff: Float, sampleRate sr: Float) {
    let w0 = 2 * Float.pi * min(cutoff, sr * Const.nyquistSafety) / sr
    let alpha = sin(w0) / (2 * Const.butterworthQ)
    let cosw0 = cos(w0)
    let a0 = 1 + alpha
    let b0 = Double(((1 + cosw0) / 2) / a0)
    let b1 = Double((-(1 + cosw0)) / a0)
    let b2 = Double(((1 + cosw0) / 2) / a0)
    let a1 = Double((-2 * cosw0) / a0)
    let a2 = Double((1 - alpha) / a0)
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    for i in 0..<count {
        let x0 = Double(x[i])
        let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x0
        y2 = y1; y1 = y0
        x[i] = Float(y0)
    }
}
