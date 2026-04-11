import Foundation
import Accelerate

class EuclideanDelay: DelayEffect {
    let name = "Euclidean"
    private var bufferL: CircularBuffer
    private var bufferR: CircularBuffer
    private var lpStateL: Float = 0
    private var lpStateR: Float = 0
    private var tapOffsets: [Int] = []
    private var cachedSteps: Int = 0
    private var cachedTaps: Int = 0
    private var cachedTime: Float = 0

    init(sampleRate: Int) {
        let maxSamples = Int(Float(sampleRate) * 8.0) + 1
        bufferL = CircularBuffer(capacity: maxSamples)
        bufferR = CircularBuffer(capacity: maxSamples)
    }

    func reset() {
        bufferL.clear()
        bufferR.clear()
        lpStateL = 0; lpStateR = 0
        tapOffsets = []
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let steps = max(4, min(32, Int(params["dl_steps"] ?? 16)))
        let taps = max(1, min(16, Int(params["dl_taps"] ?? 5)))
        let stepMs = Float(params["dl_time"] ?? 60)
        let feedback = Float(params["dl_feedback"] ?? 0.4)
        let tapDecay = Float(params["dl_decay"] ?? 0.75)
        let lpCutoff = Float(params["dl_filter"] ?? 6000)
        let mix = Float(params["dl_mix"] ?? 0.5)
        let sr = Float(sampleRate)

        if steps != cachedSteps || taps != cachedTaps || stepMs != cachedTime {
            cachedSteps = steps; cachedTaps = taps; cachedTime = stepMs
            let pattern = EuclideanGenerator(k: taps, n: steps).generate()
            let samplesPerStep = Int(stepMs * sr / 1000)
            tapOffsets = []
            for (i, active) in pattern.enumerated() {
                if active && i > 0 { tapOffsets.append(i * samplesPerStep) }
            }
            if tapOffsets.isEmpty { tapOffsets = [Int(stepMs * sr / 1000)] }
        }

        let lpCoeff = 1 - exp(-2 * Float.pi * lpCutoff / sr)

        for i in 0..<frameCount {
            let dryL = left[i]; let dryR = right[i]
            var wetL: Float = 0; var wetR: Float = 0
            for (tapIdx, offset) in tapOffsets.enumerated() {
                let gain = pow(tapDecay, Float(tapIdx))
                wetL += bufferL.read(offset: offset) * gain
                wetR += bufferR.read(offset: offset) * gain
            }
            lpStateL += lpCoeff * (wetL - lpStateL)
            lpStateR += lpCoeff * (wetR - lpStateR)
            bufferL.write(dryL + lpStateL * feedback)
            bufferR.write(dryR + lpStateR * feedback)
            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
