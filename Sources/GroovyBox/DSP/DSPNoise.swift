import Foundation

func whiteNoise(sampleCount: Int) -> [Float] {
    (0..<sampleCount).map { _ in Float.random(in: -1...1) }
}

func pinkNoise(sampleCount: Int) -> [Float] {
    var b0: Float = 0, b1: Float = 0, b2: Float = 0
    var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
    var output = [Float](repeating: 0, count: sampleCount)

    for i in 0..<sampleCount {
        let white = Float.random(in: -1...1)
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        output[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
    }

    let peak = output.map { abs($0) }.max() ?? 1
    if peak > 0.0001 {
        for i in 0..<sampleCount { output[i] /= peak }
    }
    return output
}
