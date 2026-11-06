import Foundation
import GroovyDSP

struct QuindarTone: SynthEngine {
    let name = "QuindarTone"
    let subtitle = "Apollo comm tone"

    let defaultParams: [String: Double] = [
        "tone_freq": 2525, "tone_duration": 0.25, "tone_level": 0.35,
        "noise_level": 0.15, "noise_color": 0.4,
        "bw_lf_cut": 300, "bw_hf_cut": 3400,
        "distort": 0.1, "hum_level": 0.05, "hum_freq": 60
    ]

    let paramHelp: [String: String] = [
        "tone_freq": "Tone frequency (2525=intro, 2475=outro)",
        "tone_duration": "Tone length",
        "tone_level": "Tone output level",
        "noise_level": "Background noise level",
        "noise_color": "Noise character (0=dark pink, 1=bright white)",
        "bw_lf_cut": "Bandwidth LF highpass cutoff (Hz)",
        "bw_hf_cut": "Bandwidth HF lowpass cutoff (Hz)",
        "distort": "Vintage transistor distortion",
        "hum_level": "Mains hum bleed level",
        "hum_freq": "Mains frequency (50=EU, 60=US)"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "tone_freq": 2475...2525, "tone_duration": 0.05...0.5, "tone_level": 0...1,
        "noise_level": 0...0.6, "noise_color": 0...1,
        "bw_lf_cut": 100...1000, "bw_hf_cut": 1500...8000,
        "distort": 0...1, "hum_level": 0...0.3, "hum_freq": 50...60
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "tone_freq": .hz, "tone_duration": .seconds, "tone_level": .percent,
        "noise_level": .percent, "noise_color": .percent, "bw_lf_cut": .hz, "bw_hf_cut": .hz,
        "distort": .percent, "hum_level": .percent, "hum_freq": .hz
    ]

    var streamKind: Int32 { Int32(GDSP_ENGINE_QUINDAR) }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    /// Seeded reference for the streamed port: white noise draws from VoiceRng
    /// stream 0, pink noise from stream 1 (post-B5 cleanup ruling 3).
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let freq = Float(params["tone_freq"] ?? 2525)
        let duration = Float(params["tone_duration"] ?? 0.25)
        let toneLevel = Float(params["tone_level"] ?? 0.35)
        let noiseLevel = Float(params["noise_level"] ?? 0.15)
        let noiseColor = Float(params["noise_color"] ?? 0.4)
        let lfCut = Float(params["bw_lf_cut"] ?? 300)
        let hfCut = Float(params["bw_hf_cut"] ?? 3400)
        let distort = Float(params["distort"] ?? 0.1)
        let humLevel = Float(params["hum_level"] ?? 0.05)
        let humFreq = Float(params["hum_freq"] ?? 60)

        let toneN = min(Int(sr * duration), n)
        let attack: Float = 0.002
        var sig = [Float](repeating: 0, count: n)

        // -- Quindar tone: pure sine with attack/release ramp --
        for i in 0..<toneN {
            let t = Float(i) / sr
            let attackEnv: Float = min(t / attack, 1.0)
            let releaseStart = duration - attack
            let releaseEnv: Float = t > releaseStart ? max(1.0 - (t - releaseStart) / attack, 0) : 1.0
            sig[i] = sin(2 * Float.pi * freq * t) * attackEnv * releaseEnv * toneLevel
        }

        // -- Coloured noise while tone is active --
        if noiseLevel > 0.001 {
            var white = [Float](repeating: 0, count: toneN)
            var whiteRng = VoiceRng.stream(seed, 0)
            whiteNoise(into: &white, count: toneN, rng: &whiteRng)
            var pink = [Float](repeating: 0, count: toneN)
            var pinkRng = VoiceRng.stream(seed, 1)
            pinkNoise(into: &pink, count: toneN, rng: &pinkRng)
            // color: 0 = dark (pink), 1 = bright (white)
            for i in 0..<toneN {
                let t = Float(i) / sr
                let env: Float = min(t / attack, 1.0)
                let noise = white[i] * noiseColor + pink[i] * (1 - noiseColor)
                sig[i] += noise * env * noiseLevel
            }
        }

        // -- Mains hum: low sine that bleeds through --
        if humLevel > 0.001 {
            for i in 0..<toneN {
                let t = Float(i) / sr
                sig[i] += sin(2 * Float.pi * humFreq * t) * humLevel
            }
        }

        // -- Distortion: vintage transistor character --
        if distort > 0.01 {
            let drive = 1.0 + distort * 4.0
            for i in 0..<n {
                sig[i] = tanh(sig[i] * drive) / tanh(drive)
            }
        }

        // -- Bandwidth reduction: LF and HF cut to simulate comms channel --
        var hp = BiquadFilter.highpass(cutoff: lfCut, sampleRate: sr)
        hp.processInPlace(&sig, count: n)
        var lp = BiquadFilter.lowpass(cutoff: hfCut, sampleRate: sr)
        lp.processInPlace(&sig, count: n)

        normalize(&sig)

        return sig
    }
}
