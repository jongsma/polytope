import Foundation
import Accelerate

func expDecayEnvelope(sampleCount: Int, decay: Float, sampleRate: Int) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    expDecayEnvelope(into: &output, count: sampleCount, decay: decay, sampleRate: sampleRate)
    return output
}

func expDecayEnvelope(into output: inout [Float], count: Int, decay: Float, sampleRate: Int) {
    let sr = Float(sampleRate)
    let d = max(decay, Const.minDecay)
    let rate = -1.0 / (sr * d)
    // Build linear ramp [0, 1, 2, ...] then scale by rate, then exp
    var zero: Float = 0
    var one: Float = 1
    vDSP_vramp(&zero, &one, &output, 1, vDSP_Length(count))
    var r = rate
    vDSP_vsmul(output, 1, &r, &output, 1, vDSP_Length(count))
    var n = Int32(count)
    vvexpf(&output, output, &n)
}

/// Simple fast-attack / slow-release AM envelope detector.
/// Used by analog emulation effects for transient tracking.
struct EnvelopeFollower {
    var state: Float = 0

    mutating func process(_ x: Float, attackCoeff: Float, releaseCoeff: Float) -> Float {
        let a = abs(x)
        let coeff = a > state ? attackCoeff : releaseCoeff
        state += (a - state) * coeff
        return state
    }

    mutating func reset() { state = 0 }
}

/// Convert a time in milliseconds to a one-pole exponential smoothing coefficient.
func envCoeff(timeMs: Float, sampleRate: Float) -> Float {
    guard timeMs > 0 else { return 1 }
    return 1 - exp(-1 / (sampleRate * timeMs / 1000))
}

/// Scalar `expDecayEnvelope`: `exp(Float(i) * rate)` with libm `expf` per
/// sample instead of `vvexpf`. Streamed-engine references use it where the
/// C++ voice must match bit for bit (C++ `ExactDecay`; B4 ruling 2).
func expDecayEnvelopeScalar(into output: inout [Float], count: Int, decay: Float, sampleRate: Int) {
    let sr = Float(sampleRate)
    let d = max(decay, Const.minDecay)
    let rate = -1.0 / (sr * d)
    for i in 0..<count { output[i] = exp(Float(i) * rate) }
}

/// Scalar attack ramp `min(max(Float(i) * step, 0), 1)`, step
/// `1 / (sr * attack)`, replacing `vDSP_vramp` + `vDSP_vclip` in streamed
/// references (C++ `AttackRamp`; B4 ruling 3).
func attackRampScalar(into output: inout [Float], count: Int, attack: Float, sampleRate sr: Float) {
    let step: Float = 1.0 / (sr * attack)
    for i in 0..<count { output[i] = min(max(Float(i) * step, 0), 1) }
}
