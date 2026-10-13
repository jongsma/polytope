import Foundation
import Accelerate

func whiteNoise(sampleCount: Int) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    whiteNoise(into: &output, count: sampleCount)
    return output
}

func whiteNoise(into output: inout [Float], count: Int) {
    for i in 0..<count { output[i] = Float.random(in: -1...1) }
}

func pinkNoise(sampleCount: Int) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    pinkNoise(into: &output, count: sampleCount)
    return output
}

func pinkNoise(into output: inout [Float], count: Int) {
    var b0: Float = 0, b1: Float = 0, b2: Float = 0
    var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0

    for i in 0..<count {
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

    normalize(&output)
}

func whiteNoise<G: RandomNumberGenerator>(
    into output: inout [Float], count: Int, using rng: inout G
) {
    for i in 0..<count {
        output[i] = Float.random(in: -1...1, using: &rng)
    }
}

func whiteNoise<G: RandomNumberGenerator>(
    sampleCount: Int, using rng: inout G
) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    whiteNoise(into: &output, count: sampleCount, using: &rng)
    return output
}

func pinkNoise<G: RandomNumberGenerator>(
    into output: inout [Float], count: Int, using rng: inout G
) {
    var b0: Float = 0, b1: Float = 0, b2: Float = 0
    var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0

    for i in 0..<count {
        let white = Float.random(in: -1...1, using: &rng)
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        output[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
    }

    normalize(&output)
}

// MARK: - VoiceRng (streamed-engine fidelity)

func whiteNoise(into output: inout [Float], count: Int, rng: inout VoiceRng) {
    for i in 0..<count { output[i] = rng.bipolar() }
}

func whiteNoise(sampleCount: Int, rng: inout VoiceRng) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    whiteNoise(into: &output, count: sampleCount, rng: &rng)
    return output
}

func pinkNoise(into output: inout [Float], count: Int, rng: inout VoiceRng) {
    var b0: Float = 0, b1: Float = 0, b2: Float = 0
    var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
    for i in 0..<count {
        let white = rng.bipolar()
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        output[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
    }
    normalize(&output)
}

func pinkNoise(sampleCount: Int, rng: inout VoiceRng) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    pinkNoise(into: &output, count: sampleCount, rng: &rng)
    return output
}
