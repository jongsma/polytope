import Foundation
import GroovyDSP
@testable import GroovyBox

// Test-only biquad factories.
//
// `PortableBiquad` is the C++ `SwiftBiquad` (Sources/GroovyDSP/SwiftBiquad.h)
// written out in Swift: the expressions, order and Float arithmetic of the
// `BiquadFilter` factories (DSP/DSPFilters.swift), with the sin and cos of
// w0 taken from the portable functions (`gdsp_portable_sin` /
// `gdsp_portable_cos`, PortableMath.h) and the `pow(10, x)` of the peak and
// the shelf from `gdsp_portable_exp10`, as the C++ does since post-migration
// clean-up B. `MasterFixtureTests.biquadCoefficientsPinned` and
// `ReverbFixtureTests.modalBandpassPinned` pin the C++ factories against it
// bit for bit, so the arithmetic around the two calls cannot drift. The
// source `BiquadFilter` keeps Foundation's `sin` / `cos` (the synth engines
// use it and must not move), so it no longer equals the C++ in every bit.
enum PortableBiquad {
    private static func make(_ b0: Float, _ b1: Float, _ b2: Float, _ a1: Float, _ a2: Float) -> BiquadFilter {
        var f = BiquadFilter()
        f.coefficientsForTesting = (b0, b1, b2, a1, a2)
        return f
    }

    static func lowpass(cutoff: Float, sampleRate: Float, q: Float = Const.butterworthQ) -> BiquadFilter {
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * Const.nyquistSafety) / sampleRate
        let alpha = gdsp_portable_sin(w0) / (2 * q)
        let cosw0 = gdsp_portable_cos(w0)
        let a0 = 1 + alpha
        return make(((1 - cosw0) / 2) / a0, (1 - cosw0) / a0, ((1 - cosw0) / 2) / a0,
                    (-2 * cosw0) / a0, (1 - alpha) / a0)
    }

    static func highpass(cutoff: Float, sampleRate: Float, q: Float = Const.butterworthQ) -> BiquadFilter {
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * Const.nyquistSafety) / sampleRate
        let alpha = gdsp_portable_sin(w0) / (2 * q)
        let cosw0 = gdsp_portable_cos(w0)
        let a0 = 1 + alpha
        return make(((1 + cosw0) / 2) / a0, (-(1 + cosw0)) / a0, ((1 + cosw0) / 2) / a0,
                    (-2 * cosw0) / a0, (1 - alpha) / a0)
    }

    static func bandpass(center: Float, bandwidth: Float, sampleRate: Float) -> BiquadFilter {
        let w0 = 2 * Float.pi * min(center, sampleRate * Const.nyquistSafety) / sampleRate
        let bw = max(bandwidth, 0.1)
        let q = center / bw
        let alpha = gdsp_portable_sin(w0) / (2 * max(q, 0.1))
        let a0 = 1 + alpha
        return make(alpha / a0, 0, -alpha / a0, (-2 * gdsp_portable_cos(w0)) / a0, (1 - alpha) / a0)
    }

    static func peak(freq: Float, gain_dB: Float, q: Float, sampleRate: Float) -> BiquadFilter {
        let A = gdsp_portable_exp10(gain_dB / 40)
        let w0 = 2 * Float.pi * min(freq, sampleRate * Const.nyquistSafety) / sampleRate
        let alpha = gdsp_portable_sin(w0) / (2 * q)
        let cosw0 = gdsp_portable_cos(w0)
        let a0 = 1 + alpha / A
        return make((1 + alpha * A) / a0, (-2 * cosw0) / a0, (1 - alpha * A) / a0,
                    (-2 * cosw0) / a0, (1 - alpha / A) / a0)
    }

    static func highShelf(freq: Float, gain_dB: Float, q: Float = 0.707, sampleRate: Float) -> BiquadFilter {
        let A     = gdsp_portable_exp10(gain_dB / 40)
        let w0    = 2 * Float.pi * min(freq, sampleRate * Const.nyquistSafety) / sampleRate
        let alpha = gdsp_portable_sin(w0) / (2 * q)
        let cosw0 = gdsp_portable_cos(w0)
        let sqA   = sqrt(A)
        let a0    = (A + 1) - (A - 1) * cosw0 + 2 * sqA * alpha
        let b0 =  A * ((A + 1) + (A - 1) * cosw0 + 2 * sqA * alpha) / a0
        let b1 = -2 * A * ((A - 1) + (A + 1) * cosw0)                / a0
        let b2 =  A * ((A + 1) + (A - 1) * cosw0 - 2 * sqA * alpha)  / a0
        let a1 =  2 * ((A - 1) - (A + 1) * cosw0)                    / a0
        let a2 =  ((A + 1) - (A - 1) * cosw0 - 2 * sqA * alpha)      / a0
        return make(b0, b1, b2, a1, a2)
    }
}

// The Console stage's former Swift shelf (no Swift source path uses it any
// more), kept for the response test in `DSPTests`: the portable factory
// above.
extension BiquadFilter {
    static func highShelf(freq: Float, gain_dB: Float, q: Float = 0.707, sampleRate: Float) -> BiquadFilter {
        PortableBiquad.highShelf(freq: freq, gain_dB: gain_dB, q: q, sampleRate: sampleRate)
    }
}
