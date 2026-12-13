import Foundation
@testable import GroovyBox

// Test-only parts of `BiquadFilter` (post-migration clean-up A review): no
// Swift source path uses them any more. The high shelf is the Console
// stage's former Swift shelf, kept to pin the C++ `SwiftBiquad::highShelf`
// (`MasterFixtureTests`) and its response (`DSPTests`). Same expressions,
// same order and the same Float arithmetic as the deleted source factory,
// so the pinned bit patterns do not move.
extension BiquadFilter {
    static func highShelf(freq: Float, gain_dB: Float, q: Float = 0.707, sampleRate: Float) -> BiquadFilter {
        var f = BiquadFilter()
        let A     = pow(10, gain_dB / 40)
        let w0    = 2 * Float.pi * min(freq, sampleRate * Const.nyquistSafety) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let sqA   = sqrt(A)
        let a0    = (A + 1) - (A - 1) * cosw0 + 2 * sqA * alpha
        let b0 =  A * ((A + 1) + (A - 1) * cosw0 + 2 * sqA * alpha) / a0
        let b1 = -2 * A * ((A - 1) + (A + 1) * cosw0)                / a0
        let b2 =  A * ((A + 1) + (A - 1) * cosw0 - 2 * sqA * alpha)  / a0
        let a1 =  2 * ((A - 1) - (A + 1) * cosw0)                    / a0
        let a2 =  ((A + 1) - (A - 1) * cosw0 - 2 * sqA * alpha)      / a0
        f.coefficientsForTesting = (b0, b1, b2, a1, a2)
        return f
    }
}
