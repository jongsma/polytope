import Foundation
import Accelerate

func asymmetricSaturation(_ signal: inout [Float], drive: Float, asymmetry: Float) {
    let d = max(drive, Const.minDrive)
    let denom = tanh(d) + Const.safetyEpsilon
    let count = signal.count
    var scaled = [Float](repeating: 0, count: count)
    for i in 0..<count {
        if signal[i] >= 0 {
            scaled[i] = signal[i] * d * (1 + asymmetry)
        } else {
            scaled[i] = signal[i] * d * (1 - asymmetry)
        }
    }
    var n = Int32(count)
    vvtanhf(&signal, &scaled, &n)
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
