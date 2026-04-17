import Foundation
import Accelerate

func asymmetricSaturation(_ signal: inout [Float], drive: Float, asymmetry: Float) {
    let d = max(drive, Const.minDrive)
    let count = signal.count

    // How much "hard clip" character to blend in. Below drive ~1.5 it's
    // pure tanh (warm). Above ~3 it transitions toward hard clip (growl).
    // This models the breakup region of a real analog mixer channel strip
    // where the op-amp output stage transitions from clean to rail clipping.
    let hardness = min(max((d - 1.5) / 3.0, 0), 0.7)

    for i in 0..<count {
        // Asymmetric drive: positive half driven harder
        let x: Float
        if signal[i] >= 0 {
            x = signal[i] * d * (1 + asymmetry)
        } else {
            x = signal[i] * d * (1 - asymmetry)
        }

        // Soft saturation (tanh) -- smooth, warm, odd harmonics
        let soft = tanh(x)

        // Hard clip -- sharp knee, rich harmonics, breakup character
        let hard = max(-1.0, min(1.0, x))

        // Blend: low drive = smooth tanh, high drive = hard clip grit
        signal[i] = soft * (1 - hardness) + hard * hardness
    }

    // Normalize so that small signals have ~unity gain regardless of drive
    let denom = tanh(d) * (1 - hardness) + min(d, 1.0) * hardness + Const.safetyEpsilon
    var denomVal = denom
    vDSP_vsdiv(signal, 1, &denomVal, &signal, 1, vDSP_Length(count))
}

func waveFold(_ signal: inout [Float], drive: Float) {
    var driveVal = drive
    vDSP_vsmul(signal, 1, &driveVal, &signal, 1, vDSP_Length(signal.count))
    var lo: Float = -2
    var hi: Float = 2
    vDSP_vclip(signal, 1, &lo, &hi, &signal, 1, vDSP_Length(signal.count))
    for i in 0..<signal.count {
        let s = signal[i]
        if abs(s) > 1 {
            signal[i] = s > 0 ? 2 - s : -2 - s
        }
    }
}

func softClip(_ signal: inout [Float], ceiling: Float = 0.98) {
    var n = Int32(signal.count)
    vvtanhf(&signal, signal, &n)
    var ceil = ceiling
    vDSP_vsmul(signal, 1, &ceil, &signal, 1, vDSP_Length(signal.count))
}
