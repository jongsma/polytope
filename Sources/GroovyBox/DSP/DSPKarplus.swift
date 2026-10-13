import Foundation

func karplusStrong(
    frequency: Float, sampleCount: Int, sampleRate: Int,
    feedback: Float = 0.99, brightness: Float = 0.75, loopDrive: Float = 0
) -> [Float] {
    var rng = VoiceRng(seed: UInt64.random(in: 0...UInt64.max))
    return karplusStrong(frequency: frequency, sampleCount: sampleCount, sampleRate: sampleRate,
                         feedback: feedback, brightness: brightness, loopDrive: loopDrive, rng: &rng)
}

func karplusStrong(
    frequency: Float,
    sampleCount: Int,
    sampleRate: Int,
    feedback: Float = 0.99,
    brightness: Float = 0.75,
    loopDrive: Float = 0,
    rng: inout VoiceRng
) -> [Float] {
    let freq = max(frequency, 10)
    let sr = Float(sampleRate)

    if freq < 80 {
        return additiveBass(frequency: freq, sampleCount: sampleCount, sampleRate: sampleRate,
                           feedback: feedback, rng: &rng)
    }

    let delay = max(2, Int(sr / freq))
    let maxRender = min(sampleCount, Int(sr * Const.karplusMaxRenderRatio))

    var delayLine = [Float](repeating: 0, count: delay)
    let burstLen = min(delay, maxRender, Const.karplusBurstMaxLen)
    for i in 0..<burstLen {
        delayLine[i % delay] = rng.bipolar() * exp(-Float(i) / Float(burstLen) * Const.karplusBurstDecayRate)
    }

    var output = [Float](repeating: 0, count: sampleCount)
    var readPos = 0
    var prev: Float = 0

    // Biquad lowpass in the loop -- proper frequency-dependent damping
    let lpCutoff = brightness * sr * Const.karplusBrightnessCutoff  // brightness 1.0 = wide open, 0.3 = dark
    var loopFilter = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr, q: 0.5)

    // Pre-compute saturator constants so the hot loop doesn't recompute them.
    let driveActive = loopDrive > 0
    let satBias: Float = 0.25 * loopDrive
    let satGain: Float = 1 + 4 * loopDrive
    let satBiasTanh: Float = tanh(satBias)

    for i in 0..<maxRender {
        let current = delayLine[readPos]
        // Single-pole averaging + biquad for smoother roll-off
        let averaged = brightness * current + (1 - brightness) * prev
        prev = averaged
        let filtered = loopFilter.processSample(averaged)
        var fed = filtered * feedback
        if driveActive {
            // Asymmetric tanh inside the feedback loop.
            // Matches the house asymmetricSaturation shape, sample-at-a-time.
            // Bounds loop energy so feedback >= 1.0 stays stable.
            fed = tanh((fed + satBias) * satGain) - satBiasTanh
        }
        output[i] = current
        delayLine[readPos] = fed
        readPos = (readPos + 1) % delay
    }

    if maxRender < sampleCount {
        let lastSample = output[maxRender - 1]
        let tailLen = sampleCount - maxRender
        for i in 0..<tailLen {
            output[maxRender + i] = lastSample * exp(-Float(i) / Float(tailLen) * 5)
        }
    }

    return output
}

private func additiveBass(
    frequency: Float,
    sampleCount: Int,
    sampleRate: Int,
    feedback: Float,
    rng: inout VoiceRng
) -> [Float] {
    let sr = Float(sampleRate)
    var output = [Float](repeating: 0, count: sampleCount)

    for i in 0..<sampleCount {
        let t = Float(i) / sr
        let phase = 2 * Float.pi * frequency * t
        output[i] = sin(phase)
            + sin(2 * phase) * 0.35
            + sin(3 * phase) * 0.18
            + sin(4 * phase) * 0.08
    }

    for i in 0..<sampleCount { output[i] *= feedback }

    let noise = pinkNoise(sampleCount: sampleCount, rng: &rng)
    for i in 0..<sampleCount { output[i] += noise[i] * 0.04 }

    return output
}
