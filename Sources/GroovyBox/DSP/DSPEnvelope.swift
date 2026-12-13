import Foundation
import Accelerate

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
