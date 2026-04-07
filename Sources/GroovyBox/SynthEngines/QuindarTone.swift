import Foundation

struct QuindarTone: SynthEngine {
    let name = "QuindarTone"
    let subtitle = "Apollo comm tone"

    let defaultParams: [String: Double] = [
        "tone_freq": 2525, "tone_duration": 0.25, "tone_attack": 0.002
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "tone_freq": 2475...2525, "tone_duration": 0.05...0.5, "tone_attack": 0.001...0.01
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let freq = Float(params["tone_freq"] ?? 2525)
        let duration = Float(params["tone_duration"] ?? 0.25)
        let attack = Float(max(params["tone_attack"] ?? 0.002, 0.0001))

        let toneN = min(Int(sr * duration), n)
        var sig = [Float](repeating: 0, count: n)

        for i in 0..<toneN {
            let t = Float(i) / sr
            // Sharp attack, sharp release
            let attackEnv: Float = min(t / attack, 1.0)
            let releaseStart = duration - attack
            let releaseEnv: Float = t > releaseStart ? max(1.0 - (t - releaseStart) / attack, 0) : 1.0
            sig[i] = sin(2 * Float.pi * freq * t) * attackEnv * releaseEnv * 0.9
        }

        return sig
    }
}
