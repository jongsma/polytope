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

    // High-frequency damping state per line (one-pole LP)
    // Models air absorption -- HF dies faster than LF in real resonators.
    private var hfState: [Float] = [0, 0, 0, 0]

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

    // Typed params
    private var freqParam: Double = 440.0
    private var preset: Int = 1
    private var lossRaw: Double = 0.93
    private var impedance: Float = 2.0
    private var drive: Float = 1.0
    private var mix: Float = 0.5

    init(sampleRate: Int) {
        sampleRateF = Float(sampleRate)
        maxLength = sampleRate / 20  // supports down to 20 Hz
        lines = (0..<4).map { _ in CircularBuffer(capacity: max(1, sampleRate / 20)) }
    }

    func reset() {
        for i in 0..<4 { lines[i].clear() }
        hfState = [0, 0, 0, 0]
        dcPrevIn = (0, 0)
        dcPrevOut = (0, 0)
        cachedPreset = -1
        cachedFreq = -1
        cachedDecay = -1
    }

    func updateParams(_ params: [String: Double]) {
        freqParam = max(20.0, min(Double(sampleRateF) / 4.0, params["dl_freq"]      ?? 440.0))
        preset    = max(0, min(3, Int(params["dl_preset"]    ?? 1)))
        lossRaw   = max(0.8, min(0.9999, params["dl_loss"]   ?? 0.93))
        impedance = Float(max(1.0, params["dl_impedance"]    ?? 2.0))
        drive     = Float(max(0.1, params["dl_drive"]        ?? 1.0))
        mix       = Float(max(0, min(1, params["dl_mix"]     ?? 0.5)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let freq      = self.freqParam
        let preset    = self.preset
        let lossRaw   = self.lossRaw
        let impedance = self.impedance
        let drive     = self.drive
        let mix       = self.mix
        let sr        = Double(sampleRate)

        // dl_loss is interpreted as decay time. UI range 0.8..0.9999 maps
        // exponentially to 0.1..10 seconds: decay = 0.1 * 100^position.
        // This gives a smooth perceptual spread across the whole knob.
        let position = (lossRaw - 0.8) / 0.1999
        let decay    = 0.1 * pow(100.0, position)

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
        }

        // Reflection coefficient from junction impedance
        let r = (impedance - 1.0) / (impedance + 1.0)

        // DC-block coefficient (high-pass pole near DC)
        let dcCoeff: Float = 0.9995

        // Input injection gain -- boosts excitation into the network so percussive
        // hits actually ring the modes instead of barely nudging them.
        let inputGain: Float = 2.0

        // High-frequency damping coefficient. 12 kHz cutoff is gentle enough
        // that resonances below ~5 kHz are barely affected, but HF content
        // bleeds off naturally over time -- prevents the high-pitched squeal
        // at long decay times.
        let hfCoeff: Float = 1 - exp(-2 * Float.pi * 12000 / sampleRateF)

        for i in 0..<frameCount {
            // Keep originals for the dry side of the mix; boost only the
            // injection into the network.
            let dryL = left[i]
            let dryR = right[i]
            let inputL = dryL * inputGain
            let inputR = dryR * inputGain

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

            // Inject input into all 4 lines so every line carries energy.
            // L hits lines 0+1, R hits lines 2+3 -- this maintains stereo
            // character but ensures lines 1/2 aren't dead at impedance=1.
            let monoIn = (inputL + inputR) * 0.5
            let feed0 = scat0 + inputL
            let feed1 = scat1 + monoIn * 0.7
            let feed2 = scat2 + monoIn * 0.7
            let feed3 = scat3 + inputR

            // Per-line scalar attenuation (RT60-tuned per line) followed by a
            // gentle one-pole HF damping. The lineGains gives consistent decay
            // time across pitches; the HF LP makes high frequencies die faster
            // than low ones (like real strings/tubes).
            hfState[0] += hfCoeff * (feed0 - hfState[0])
            hfState[1] += hfCoeff * (feed1 - hfState[1])
            hfState[2] += hfCoeff * (feed2 - hfState[2])
            hfState[3] += hfCoeff * (feed3 - hfState[3])
            let lp0 = hfState[0] * lineGains[0]
            let lp1 = hfState[1] * lineGains[1]
            let lp2 = hfState[2] * lineGains[2]
            let lp3 = hfState[3] * lineGains[3]

            // Write back. lineGains < 1 and impedance >= 1 keep the loop
            // intrinsically stable, so no tanh saturation needed here -- it
            // would only attenuate the signal unnecessarily during the first
            // few round trips before it dropped into the linear range.
            lines[0].write(lp0)
            lines[1].write(lp1)
            lines[2].write(lp2)
            lines[3].write(lp3)

            // Mix all 4 line outputs. With all 4 lines now active we use a
            // smaller per-line scale (0.5) but the total energy is much higher
            // than before. Drive is purely a character control: the post-tanh
            // makeup gain (1.4) keeps the level consistent across drive values.
            let wetMono = (out[0] + out[1] + out[2] + out[3]) * 0.5
            let driven = tanhApprox(wetMono * drive) * 1.4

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

            left[i]  = dryL * (1 - mix) + clampedL * mix
            right[i] = dryR * (1 - mix) + clampedR * mix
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

    // Legacy API -- removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        updateParams(params)
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate)
    }
}
