import Foundation
import Accelerate

class GranularReverb: ReverbEffect {
    let name = "Granular"

    private let maxVoices = 16
    private struct Grain {
        var active: Bool = false
        var readPosL: Float = 0
        var readPosR: Float = 0
        var phase: Float = 0  // 0..1 through the grain
        var length: Int = 0
        var pitchRatio: Float = 1
        var panL: Float = 0.707
        var panR: Float = 0.707
    }

    private var voices: [Grain]
    private var bufferL: CircularBuffer
    private var bufferR: CircularBuffer
    private var spawnCounter: Int = 0
    private var rng: UInt32 = 1

    // Typed params
    private var sizeS: Double = 1.5
    private var density: Float = 0.6
    private var grainMs: Double = 120
    private var decayS: Double = 3.0
    private var pitchSemis: Double = 0
    private var spread: Float = 0.7
    private var mix: Float = 0.4

    init(sampleRate: Int) {
        voices = [Grain](repeating: Grain(), count: 16)
        let maxSamples = Int(Float(sampleRate) * 10.0) + 1
        bufferL = CircularBuffer(capacity: maxSamples)
        bufferR = CircularBuffer(capacity: maxSamples)
    }

    func reset() {
        voices = [Grain](repeating: Grain(), count: maxVoices)
        bufferL.clear()
        bufferR.clear()
        spawnCounter = 0
        rng = 1
    }

    private func nextRand() -> Float {
        rng = rng &* 1664525 &+ 1013904223
        return Float(rng & 0xFFFFFF) / Float(0xFFFFFF)
    }

    func updateParams(_ params: [String: Double]) {
        sizeS      = max(0.1, min(4.0, params["rv_size"] ?? 1.5))
        density    = max(0.0, min(1.0, Float(params["rv_density"] ?? 0.6)))
        grainMs    = max(20.0, min(500.0, params["rv_grain"] ?? 120))
        decayS     = max(0.5, min(10.0, params["rv_decay"] ?? 3.0))
        pitchSemis = max(-12.0, min(12.0, params["rv_pitch"] ?? 0))
        spread     = max(0.0, min(1.0, Float(params["rv_spread"] ?? 0.7)))
        mix        = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.4)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let sizeS = self.sizeS
        let density = self.density
        let grainMs = self.grainMs
        let decayS = self.decayS
        let pitchSemis = self.pitchSemis
        let spread = self.spread
        let mix = self.mix

        let sr = Float(sampleRate)
        let grainSamples = Int(Float(grainMs) * sr / 1000)
        let spawnInterval = max(32, Int(Float(grainSamples) / (1.0 + density * 7.0)))
        let pitchRatio = pow(2.0, Float(pitchSemis) / 12.0)
        let maxOffset = Float(min(bufferL.capacity - grainSamples - 4, Int(Float(sizeS) * sr)))
        // Decay envelope scaling
        let decayCoeff = exp(-1.0 / Float(decayS))

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            bufferL.write(dryL)
            bufferR.write(dryR)

            // Spawn new grain periodically
            spawnCounter += 1
            if spawnCounter >= spawnInterval {
                spawnCounter = 0
                var slot = 0
                for v in 0..<maxVoices {
                    if !voices[v].active {
                        slot = v
                        break
                    }
                }
                let offsetL = nextRand() * maxOffset
                let offsetR = spread > 0.01 ? nextRand() * maxOffset : offsetL
                let pan = 0.5 + (nextRand() - 0.5) * spread
                voices[slot].active = true
                voices[slot].readPosL = offsetL
                voices[slot].readPosR = offsetR
                voices[slot].phase = 0
                voices[slot].length = grainSamples
                voices[slot].pitchRatio = pitchRatio
                voices[slot].panL = sqrt(max(0, 1 - pan))
                voices[slot].panR = sqrt(max(0, pan))
            }

            // Accumulate grain output
            var wetL: Float = 0
            var wetR: Float = 0
            for v in 0..<maxVoices {
                guard voices[v].active else { continue }
                let phase = voices[v].phase
                let window = 0.5 - 0.5 * cos(2 * Float.pi * phase)
                let sampleL = bufferL.readLinear(offset: max(1, voices[v].readPosL))
                let sampleR = bufferR.readLinear(offset: max(1, voices[v].readPosR))
                wetL += sampleL * window * voices[v].panL
                wetR += sampleR * window * voices[v].panR
                voices[v].readPosL -= voices[v].pitchRatio
                voices[v].readPosR -= voices[v].pitchRatio
                voices[v].phase += 1.0 / Float(voices[v].length)
                if voices[v].phase >= 1 {
                    voices[v].active = false
                }
            }

            // Global decay scaling
            let scale: Float = 0.3 + 0.4 * decayCoeff
            wetL *= scale
            wetR *= scale

            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }

    // Legacy API -- removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        updateParams(params)
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate)
    }
}
