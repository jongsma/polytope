import Accelerate
import Foundation
import GroovyDSP

struct ModalEngine: SynthEngine {
    let name = "Modal"
    let subtitle = "Struck resonance"
    let isTonal = true
    var streamKind: Int32 { Int32(GDSP_ENGINE_MODAL) }

    let defaultParams: [String: Double] = [
        "strike_freq": 440, "strike_decay": 0.008, "strike_level": 0.7,
        "body_tune": 0, "body_decay": 0.15, "body_modes": 4,
        "body_spread": 1.4, "body_inharm": 0.02,
        "drive": 1.5, "hp_freq": 40
    ]

    let paramHelp: [String: String] = [
        "strike_freq": "Strike noise center frequency (Hz)",
        "strike_decay": "Strike envelope decay",
        "strike_level": "Strike mix level",
        "body_tune": "Tune in semitones around the step's note",
        "body_decay": "Body resonance decay",
        "body_modes": "Number of resonant modes",
        "body_spread": "Frequency spread exponent (1=harmonic, >1=metallic)",
        "body_inharm": "Inharmonicity factor",
        "drive": "Saturation drive",
        "hp_freq": "Highpass filter cutoff (Hz)"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "strike_freq": 100...12000, "strike_decay": 0.001...0.2, "strike_level": 0...1,
        "body_tune": -12...12, "body_decay": 0.03...1.0, "body_modes": 2...8,
        "body_spread": 1.0...3.0, "body_inharm": 0...0.1,
        "drive": 0.5...11, "hp_freq": 20...800
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "strike_freq": .hz, "strike_decay": .seconds, "strike_level": .percent, "body_tune": .tune,
        "body_decay": .seconds, "body_modes": .count, "body_spread": .number,
        "body_inharm": .percent, "drive": .multiplier, "hp_freq": .hz
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let strikeFreq = Float(params["strike_freq"] ?? 440)
        let strikeDecay = Float(max(params["strike_decay"] ?? 0.008, 0.0001))
        let strikeLevel = Float(params["strike_level"] ?? 0.7)
        // note_hz is set by the bass track for per-step pitches
        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["body_tune"] ?? 0)
        let bodyFreq = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
        let bodyDecay = Float(max(params["body_decay"] ?? 0.15, 0.0001))
        let bodyModes = max(2, min(Int(params["body_modes"] ?? 4), 8))
        let bodySpread = Float(params["body_spread"] ?? 1.4)
        let bodyInharm = Float(params["body_inharm"] ?? 0.02)
        let drive = Float(params["drive"] ?? 1.5)
        let hpFreq = Float(params["hp_freq"] ?? 40)

        var sig = [Float](repeating: 0, count: n)

        // Strike -- short noise burst filtered at strike frequency
        let strikeN = min(Int(sr * 0.03), n)
        if strikeLevel > 0.001 {
            var strikeRng = VoiceRng.stream(seed, 0)
            var strike = whiteNoise(sampleCount: strikeN, rng: &strikeRng)
            var bp = BiquadFilter.bandpass(center: strikeFreq, bandwidth: strikeFreq * 0.8, sampleRate: sr)
            bp.processInPlace(&strike, count: strikeN)
            var strikeEnv = [Float](repeating: 0, count: strikeN)
            expDecayEnvelope(into: &strikeEnv, count: strikeN, decay: strikeDecay, sampleRate: sampleRate)

            // Vectorize: modulated = strike * strikeEnv, then scaled by strikeLevel
            var modulated = [Float](repeating: 0, count: strikeN)
            vDSP_vmul(strike, 1, strikeEnv, 1, &modulated, 1, vDSP_Length(strikeN))
            var level = strikeLevel
            vDSP_vsmul(modulated, 1, &level, &modulated, 1, vDSP_Length(strikeN))

            // sig[0..<strikeN] += modulated
            sig.withUnsafeMutableBufferPointer { sigBuf in
                vDSP_vadd(sigBuf.baseAddress!, 1, modulated, 1, sigBuf.baseAddress!, 1, vDSP_Length(strikeN))
            }
        }

        // Body -- sum of decaying sinusoidal modes
        // Frequencies follow: f_n = bodyFreq * n^bodySpread + bodyInharm * n^2
        // This produces tuned (spread=1, inharm=0) to metallic (spread>1, inharm>0) tones
        let bodyEnvLength = min(Int(sr * bodyDecay * 5), n)

        // Pre-allocate temp buffers outside the mode loop
        var sineBuf = [Float](repeating: 0, count: bodyEnvLength)
        var modeBuf = [Float](repeating: 0, count: bodyEnvLength)
        var envBuf = [Float](repeating: 0, count: bodyEnvLength)

        for mode in 1...bodyModes {
            let modeF = Float(mode)
            let freq = bodyFreq * pow(modeF, bodySpread) + bodyInharm * modeF * modeF * bodyFreq
            let clampedFreq = min(freq, sr * 0.45)
            // Higher modes decay faster
            let modeDecay = bodyDecay / (1 + (modeF - 1) * 0.3)
            expDecayEnvelope(into: &envBuf, count: bodyEnvLength, decay: modeDecay, sampleRate: sampleRate)
            // Higher modes are quieter
            let modeLevel = 1.0 / modeF

            // Compute sine values into sineBuf: sin(2*pi*freq*i/sr) for each sample.
            // Phase has no serial dependency (t = i/sr is a direct formula), so this
            // scalar loop fills the buffer which is then processed by vDSP below.
            let twoPiFreqOverSr = 2 * Float.pi * clampedFreq / sr
            for i in 0..<bodyEnvLength {
                sineBuf[i] = sin(Float(i) * twoPiFreqOverSr)
            }

            // modeBuf = sineBuf * env  (element-wise envelope multiplication)
            vDSP_vmul(sineBuf, 1, envBuf, 1, &modeBuf, 1, vDSP_Length(bodyEnvLength))

            // sig[0..<bodyEnvLength] += modeBuf * modeLevel
            var ml = modeLevel
            vDSP_vsmul(modeBuf, 1, &ml, &modeBuf, 1, vDSP_Length(bodyEnvLength))
            sig.withUnsafeMutableBufferPointer { sigBuf in
                vDSP_vadd(sigBuf.baseAddress!, 1, modeBuf, 1, sigBuf.baseAddress!, 1, vDSP_Length(bodyEnvLength))
            }
        }

        // Output chain
        highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

        return sig
    }
}
