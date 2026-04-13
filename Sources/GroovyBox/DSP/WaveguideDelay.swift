import Foundation

// Waveguide network delay — 4 coupled delay lines connected via 2-port scattering junctions.
//
// Resonant pitches are determined by delay line lengths, which are set by a base frequency
// and a preset ratio set. Scattering junctions couple energy between lines, creating
// ringing, metallic, deeply resonant character.
//
// Presets (ratio sets applied to base frequency):
//   0 = Unison:      [1.0, 1.003, 0.997, 1.006]   — dense near-unison beating
//   1 = Fifth+Oct:   [1.0, 1.5, 2.0, 3.0]          — harmonic series
//   2 = Metal:       [1.0, sqrt(2), sqrt(3), sqrt(5)] — inharmonic metallic
//   3 = Custom:      same as Fifth+Oct for now
//
// Params: dl_freq, dl_preset, dl_loss (decay time in seconds), dl_impedance,
//         dl_feedback, dl_drive, dl_mix

class WaveguideDelay: DelayEffect {
    let name = "Waveguide"

    // 4 delay lines
    private var lines: [CircularBuffer]
    private var lineLengths: [Int] = [0, 0, 0, 0]

    // Per-line attenuation per round trip (computed from decay time)
    private var lineGains: [Float] = [1, 1, 1, 1]

    // High-frequency damping LP state per line
    private var hfDampState: [Float] = [0, 0, 0, 0]

    // Adaptive loss: peak envelope of the feedback loop
    private var loopEnv: Float = 0

    // DC-blocking highpass state per output channel
    private var dcPrevIn: (Float, Float) = (0, 0)
    private var dcPrevOut: (Float, Float) = (0, 0)

    // Cache last preset/freq/decay to skip recompute
    private var cachedPreset: Int = -1
    private var cachedFreq: Double = -1
    private var cachedDecay: Double = -1

    private let maxLength: Int
    private let sampleRateF: Float

    private static let presetRatios: [[Double]] = [
        [1.0, 1.003, 0.997, 1.006],                                          // 0: Unison
        [1.0, 1.5, 2.0, 3.0],                                                // 1: Fifth+Oct
        [1.0, 1.4142135623730951, 1.7320508075688772, 2.23606797749979],     // 2: Metal (sqrt 1,2,3,5)
        [1.0, 1.5, 2.0, 3.0],                                                // 3: Custom (same as Fifth)
    ]

    init(sampleRate: Int) {
        sampleRateF = Float(sampleRate)
        maxLength = sampleRate / 20  // supports down to 20 Hz
        lines = (0..<4).map { _ in CircularBuffer(capacity: max(1, sampleRate / 20)) }
    }

    func reset() {
        for i in 0..<4 { lines[i].clear() }
        hfDampState = [0, 0, 0, 0]
        loopEnv = 0
        dcPrevIn = (0, 0)
        dcPrevOut = (0, 0)
        cachedPreset = -1
        cachedFreq = -1
        cachedDecay = -1
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let freq     = max(20.0, min(Double(sampleRate) / 4.0, params["dl_freq"]      ?? 440.0))
        let preset   = max(0, min(3, Int(params["dl_preset"]    ?? 1)))
        // dl_loss is now a decay time in seconds (0.1..10), mapped from the
        // existing UI range 0.8..0.9999 for backward compat with the knob.
        // The math: loss=0.8 -> 0.5s, loss=0.9999 -> 10s, scaled exponentially.
        let lossRaw  = max(0.0, min(0.9999, params["dl_loss"]      ?? 0.997))
        let decay    = 0.1 + 9.9 * pow((lossRaw - 0.8) / 0.1999, 1.5)
        let impedance = Float(max(0.01, params["dl_impedance"] ?? 1.0))
        let feedback = Float(max(0.0, min(1.2, params["dl_feedback"] ?? 1.0)))
        let drive    = Float(max(0.1, params["dl_drive"]     ?? 1.0))
        let mix      = Float(max(0, min(1, params["dl_mix"]       ?? 0.5)))
        let sr       = Double(sampleRate)

        // Recompute line lengths and gains when preset/freq/decay changes
        if preset != cachedPreset || freq != cachedFreq || decay != cachedDecay {
            cachedPreset = preset
            cachedFreq = freq
            cachedDecay = decay
            let ratios = WaveguideDelay.presetRatios[preset]
            for i in 0..<4 {
                let len = max(2, min(maxLength, Int((sr / (freq * ratios[i])).rounded())))
                lineLengths[i] = len
                // RT60 formula: gain such that gain^(round_trips_in_decay) = 0.001
                // round_trips_per_second = sr / len
                // round_trips_in_decay = decay * sr / len
                // gain = 0.001^(len / (decay * sr)) = exp(-6.908 * len / (decay * sr))
                let trip = Float(len) / sampleRateF
                lineGains[i] = exp(-6.908 * trip / Float(decay))
            }
            // Clear lines when tuning changes to avoid pitch artifacts
            for i in 0..<4 { lines[i].clear() }
            hfDampState = [0, 0, 0, 0]
        }

        // High-frequency damping coefficient (one-pole LP at ~6 kHz)
        // Independent of decay so brightness stays consistent across freqs.
        let hfDampCoeff: Float = 1 - exp(-2 * Float.pi * 6000 / sampleRateF)

        // Reflection coefficient from junction impedance
        let r = (impedance - 1.0) / (impedance + 1.0)

        // DC-block coefficient (high-pass pole near DC)
        let dcCoeff: Float = 0.9995

        // Input injection gain -- boosts excitation into the network so percussive
        // hits actually ring the modes instead of barely nudging them.
        let inputGain: Float = 2.0

        for i in 0..<frameCount {
            let inputL = left[i] * inputGain
            let inputR = right[i] * inputGain

            // Read outputs from each line (at their respective lengths)
            var out = [Float](repeating: 0, count: 4)
            for j in 0..<4 {
                out[j] = lines[j].read(offset: lineLengths[j])
            }

            // Scattering junction J1: couples lines 0 and 3
            // J2: couples lines 1 and 2
            let j1Sum = out[0] + out[3]
            let j2Sum = out[1] + out[2]
            let scat0 = out[0] - r * j1Sum
            let scat3 = out[3] - r * j1Sum
            let scat1 = out[1] - r * j2Sum
            let scat2 = out[2] - r * j2Sum

            // Loss filter (one-pole LP) at terminations, plus input injection
            // Lines 0 and 3 receive the input; all lines feed back through scattering
            let feed0 = scat0 + inputL
            let feed1 = scat1
            let feed2 = scat2
            let feed3 = scat3 + inputR

            // Per-line scalar attenuation (RT60-tuned per line) + one-pole HF
            // damping at 6 kHz. The scalar gain gives consistent decay times
            // across the full pitch range; the HF damp adds natural brightness
            // rolloff so the network doesn't sound like a pure metallic ring.
            hfDampState[0] += hfDampCoeff * (feed0 - hfDampState[0])
            hfDampState[1] += hfDampCoeff * (feed1 - hfDampState[1])
            hfDampState[2] += hfDampCoeff * (feed2 - hfDampState[2])
            hfDampState[3] += hfDampCoeff * (feed3 - hfDampState[3])
            let lp0 = hfDampState[0] * lineGains[0]
            let lp1 = hfDampState[1] * lineGains[1]
            let lp2 = hfDampState[2] * lineGains[2]
            let lp3 = hfDampState[3] * lineGains[3]

            // Adaptive loss: track peak envelope of the loop and apply extra
            // attenuation only when the loop is genuinely runaway-bound. Target
            // raised to 0.95 so normal resonance passes through untouched, with
            // gentler max attenuation (30%) so it doesn't kill sustained drones.
            let peakAbs = max(max(abs(lp0), abs(lp1)), max(abs(lp2), abs(lp3)))
            let envCoeff: Float = peakAbs > loopEnv ? 0.05 : 0.0005
            loopEnv += (peakAbs - loopEnv) * envCoeff
            let targetLevel: Float = 0.95
            let excess = max(0, loopEnv - targetLevel) / (1.0 - targetLevel)
            let adaptiveGain: Float = 1.0 - min(excess, 1.0) * 0.3

            // Write back through soft saturation + feedback scale + adaptive loss.
            // tanhApprox keeps any single sample bounded even when feedback > 1.0.
            lines[0].write(tanhApprox(lp0 * feedback * adaptiveGain))
            lines[1].write(tanhApprox(lp1 * feedback * adaptiveGain))
            lines[2].write(tanhApprox(lp2 * feedback * adaptiveGain))
            lines[3].write(tanhApprox(lp3 * feedback * adaptiveGain))

            // Mix all line outputs. Use 0.7 instead of 0.25 so the wet signal
            // is loud enough to hear without cranking MIX. The downstream tanh
            // safely caps any overshoot.
            let wetMono = (out[0] + out[1] + out[2] + out[3]) * 0.7
            let driven = tanhApprox(wetMono * drive)

            // DC blocking highpass on output
            let dcInL = driven
            let dcInR = driven
            let rawOutL = dcInL - dcPrevIn.0 + dcCoeff * dcPrevOut.0
            let rawOutR = dcInR - dcPrevIn.1 + dcCoeff * dcPrevOut.1
            dcPrevIn = (dcInL, dcInR)
            dcPrevOut = (rawOutL, rawOutR)

            // Clamp to prevent runaway at high loss
            let clampedL = max(-2.0, min(2.0, rawOutL))
            let clampedR = max(-2.0, min(2.0, rawOutR))

            left[i]  = inputL * (1 - mix) + clampedL * mix
            right[i] = inputR * (1 - mix) + clampedR * mix
        }
    }

    // Pade approximant for tanh — fast and safe for any float input
    @inline(__always)
    private func tanhApprox(_ x: Float) -> Float {
        if x > 3 { return 1 }
        if x < -3 { return -1 }
        let x2 = x * x
        return x * (27 + x2) / (27 + 9 * x2)
    }
}
