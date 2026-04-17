import Foundation
import Accelerate

class SpringReverb: ReverbEffect {
    let name = "Spring"

    // 3 springs, 4 allpass stages each
    private var springBuffers: [[CircularBuffer]]
    // Feedback state per spring
    private var springState: [Float] = [0, 0, 0]
    // Input HP state
    private var hpStateL: Float = 0
    private var hpStateR: Float = 0
    // Damping LP state per spring
    private var lpState: [Float] = [0, 0, 0]
    // Output tone tilt
    private var toneState: Float = 0

    // Typed params
    private var tension: Float = 0.5
    private var decayS: Double = 2.0
    private var bounce: Float = 0.3
    private var tone: Float = 0.55
    private var damping: Float = 0.3
    private var drive: Float = 1.2
    private var mix: Float = 0.35

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        springBuffers = ReverbPrimes.springAllpassLengths.map { lengths in
            lengths.map { len in
                CircularBuffer(capacity: Int(Float(len) * sr / 44100) * 3 + 4)
            }
        }
    }

    func reset() {
        for s in 0..<3 {
            for j in 0..<4 { springBuffers[s][j].clear() }
        }
        springState = [0, 0, 0]
        lpState = [0, 0, 0]
        hpStateL = 0; hpStateR = 0
        toneState = 0
    }

    func updateParams(_ params: [String: Double]) {
        tension = max(0.0, min(1.0, Float(params["rv_tension"] ?? 0.5)))
        decayS  = max(0.5, min(8.0, params["rv_decay"] ?? 2.0))
        bounce  = max(0.0, min(1.0, Float(params["rv_bounce"] ?? 0.3)))
        tone    = max(0.0, min(1.0, Float(params["rv_tone"] ?? 0.55)))
        damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.3)))
        drive   = max(0.5, min(3.0, Float(params["rv_drive"] ?? 1.2)))
        mix     = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.35)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let tension = self.tension
        let decayS = self.decayS
        let bounce = self.bounce
        let tone = self.tone
        let damping = self.damping
        let drive = self.drive
        let mix = self.mix

        let sr = Float(sampleRate)

        // Tension scales allpass offsets (longer = lower pitch)
        let tensionScale = 0.5 + tension * 1.5

        // Average round-trip delay through allpass chain (in samples) for feedback RT60
        let avgChainLength: Float = ReverbPrimes.springAllpassLengths.map { lengths in
            lengths.map { Float($0) }.reduce(0, +)
        }.reduce(0, +) / 3.0 * tensionScale * sr / 44100

        // Feedback coefficient: one application per full delay-chain round-trip.
        // True RT60 (-60 dB) uses ln(1000) = 6.908; the previous -3.0 gave ~RT26
        // and made the decay knob's perceptual range very narrow.
        let feedback = exp(-6.908 * avgChainLength / (Float(decayS) * sr))

        // Input highpass (spring drivers roll off bass)
        let hpCoeff: Float = 0.98

        // Damping LP. Coefficient of a one-pole filter: higher = more highs pass.
        // The previous 0.25 scale put default damping=0.3 at ~877 Hz cutoff,
        // muffling the tail below snare fundamentals. 0.5 lifts default to ~1.5 kHz.
        let dampCoeff = 0.05 + damping * 0.5

        // Tone: blend between dark and bright
        let toneCoeff: Float = 1 - exp(-2 * Float.pi * (500 + tone * 6000) / sr)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Soft saturation (driver nonlinearity). Drive is character, not
            // volume -- do NOT divide by drive afterwards (see d8615e5).
            let saturated = tanh(monoIn * drive)

            // Input highpass
            hpStateL = hpCoeff * (hpStateL + saturated - hpStateR)
            hpStateR = saturated
            let hpOut = hpStateL

            var springOuts: [Float] = [0, 0, 0]
            for s in 0..<3 {
                // 4-stage allpass chain per spring
                var sig = hpOut + springState[s] * feedback
                for j in 0..<4 {
                    let len = max(4, Int(Float(ReverbPrimes.springAllpassLengths[s][j]) * tensionScale * sr / 44100))
                    let cappedLen = min(len, springBuffers[s][j].capacity - 1)
                    let delayed = springBuffers[s][j].read(offset: cappedLen)
                    let apOut = delayed - sig * 0.7
                    springBuffers[s][j].write(sig + apOut * 0.7)
                    sig = apOut
                }
                // Damping LP
                lpState[s] += dampCoeff * (sig - lpState[s])
                springOuts[s] = lpState[s]
            }
            // Cross-feedback from next spring (second pass, using finalized outputs)
            for s in 0..<3 {
                springState[s] = springOuts[(s + 1) % 3] * bounce + springOuts[s] * (1 - bounce)
            }

            let wetMono = (springOuts[0] + springOuts[1] + springOuts[2]) * 0.33

            // Tone tilt state update. The previous code blended toneState with
            // a `bright` term and fed that into the stereo mix; the new stereo
            // taps (below) use per-spring outputs directly, so the blended
            // `wet` value is no longer routed. Keep the state update running
            // so reintroducing tone-weighted blending later stays cheap.
            toneState += toneCoeff * (wetMono - toneState)
            _ = tone  // kept in params for preset compat; no longer routed

            // Stereo: use all three springs. L = avg(spring0, spring1),
            // R = avg(spring1, spring2). Spring 1 intentionally shared --
            // real three-spring tanks have mechanical cross-coupling.
            let wetL = (springOuts[0] + springOuts[1]) * 0.5
            let wetR = (springOuts[1] + springOuts[2]) * 0.5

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
