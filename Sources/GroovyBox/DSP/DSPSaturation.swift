import Foundation

func asymmetricSaturation(_ signal: inout [Float], drive: Float, asymmetry: Float) {
    let d = max(drive, 0.01)
    let denom = tanh(d) + 0.0001
    for i in 0..<signal.count {
        if signal[i] >= 0 {
            signal[i] = tanh(signal[i] * d * (1 + asymmetry)) / denom
        } else {
            signal[i] = tanh(signal[i] * d * (1 - asymmetry)) / denom
        }
    }
}

func waveFold(_ signal: inout [Float], drive: Float) {
    for i in 0..<signal.count {
        var s = min(max(signal[i] * drive, -2), 2)
        if abs(s) > 1 {
            s = s > 0 ? 2 - s : -2 - s
        }
        signal[i] = s
    }
}

func softClip(_ signal: inout [Float], ceiling: Float = 0.98) {
    for i in 0..<signal.count {
        signal[i] = tanh(signal[i]) * ceiling
    }
}
