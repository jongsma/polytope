import Foundation
import Testing
@testable import GroovyBox

@Suite("DSP Tests")
struct DSPTests {

    @Test("Lowpass filter attenuates high frequencies")
    func lowpassFilter() {
        let sr: Float = 44100
        let n = 4410
        let t = (0..<n).map { Float($0) / sr }
        let low = t.map { sin(2 * .pi * 100 * $0) }
        let high = t.map { sin(2 * .pi * 8000 * $0) }

        var lpLow = BiquadFilter.lowpass(cutoff: 1000, sampleRate: sr)
        var lpHigh = BiquadFilter.lowpass(cutoff: 1000, sampleRate: sr)

        let filteredLow = lpLow.process(low)
        let filteredHigh = lpHigh.process(high)

        let rmsLow = sqrt(filteredLow.map { $0 * $0 }.reduce(0, +) / Float(n))
        let rmsHigh = sqrt(filteredHigh.map { $0 * $0 }.reduce(0, +) / Float(n))

        #expect(rmsLow > 0.3)
        #expect(rmsHigh < 0.1)
    }

    @Test("Highpass filter attenuates low frequencies")
    func highpassFilter() {
        let sr: Float = 44100
        let n = 4410
        let t = (0..<n).map { Float($0) / sr }
        let low = t.map { sin(2 * .pi * 50 * $0) }

        var hp = BiquadFilter.highpass(cutoff: 500, sampleRate: sr)
        let filtered = hp.process(low)

        let rms = sqrt(filtered.map { $0 * $0 }.reduce(0, +) / Float(n))
        #expect(rms < 0.15)
    }

    @Test("Exponential envelope decays to near zero")
    func expEnvelope() {
        var env = [Float](repeating: 0, count: 44100)
        expDecayEnvelope(into: &env, count: 44100, decay: 0.1, sampleRate: 44100)
        #expect(env[0] > 0.99)
        #expect(env[44099] < 0.01)
        #expect(env.count == 44100)
    }

    @Test("Pink noise has correct length")
    func pinkNoiseLength() {
        var noise = [Float](repeating: 0, count: 1000)
        var rng = VoiceRng(seed: 1)
        pinkNoise(into: &noise, count: 1000, rng: &rng)
        #expect(noise.count == 1000)
    }

    @Test("White noise has correct length")
    func whiteNoiseLength() {
        var rng = VoiceRng(seed: 1)
        let noise = whiteNoise(sampleCount: 1000, rng: &rng)
        #expect(noise.count == 1000)
    }

    @Test("Asymmetric saturation stays bounded")
    func asymmSaturation() {
        var signal: [Float] = [-5, -2, -1, 0, 1, 2, 5]
        asymmetricSaturation(&signal, drive: 3.0, asymmetry: 0.4)
        #expect(signal.allSatisfy { $0 >= -1.5 && $0 <= 1.5 })
    }

    @Test("Normalize scales to unit range")
    func normalizeTest() {
        var signal: [Float] = [0, 0.5, -2.0, 1.0]
        normalize(&signal)
        let peak = signal.map { abs($0) }.max() ?? 0
        #expect(abs(peak - 1.0) < 0.001)
    }

    @Test("Karplus-Strong produces non-silent output")
    func karplusStrongOutput() {
        var rng = VoiceRng(seed: 1)
        let output = karplusStrong(frequency: 220, sampleCount: 22050, sampleRate: 44100,
                                   feedback: 0.98, brightness: 0.7, rng: &rng)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("Karplus-Strong sub-bass uses additive fallback")
    func karplusStrongSubBass() {
        var rng = VoiceRng(seed: 1)
        let output = karplusStrong(frequency: 40, sampleCount: 22050, sampleRate: 44100,
                                   feedback: 0.98, brightness: 0.7, rng: &rng)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("asymmetricSaturation matches scalar reference")
    func asymmetricSaturationAB() {
        var signal: [Float] = (0..<4096).map { sin(Float($0) * 0.03) * 3.0 }
        var reference = signal
        let drive: Float = 3.0
        let asymmetry: Float = 0.4
        let d = max(drive, Float(Const.minDrive))
        let hardness = min(max((d - 1.5) / 3.0, 0), 0.7)
        let denom = tanh(d) * (1 - hardness) + min(d, 1.0) * hardness + Float(Const.safetyEpsilon)
        for i in 0..<reference.count {
            let x: Float
            if reference[i] >= 0 {
                x = reference[i] * d * (1 + asymmetry)
            } else {
                x = reference[i] * d * (1 - asymmetry)
            }
            let soft = tanh(x)
            let hard = max(-1.0, min(1.0, x))
            reference[i] = (soft * (1 - hardness) + hard * hardness) / denom
        }
        asymmetricSaturation(&signal, drive: drive, asymmetry: asymmetry)
        for i in 0..<signal.count {
            #expect(abs(signal[i] - reference[i]) < 1e-4,
                    "asymmetricSaturation mismatch at \(i): \(signal[i]) vs \(reference[i])")
        }
    }

    @Test("vDSP waveFold matches scalar reference")
    func waveFoldAB() {
        var signal: [Float] = (0..<4096).map { sin(Float($0) * 0.02) * 2.5 }
        var reference = signal
        let drive: Float = 2.0
        for i in 0..<reference.count {
            var s = min(max(reference[i] * drive, -2), 2)
            if abs(s) > 1 {
                s = s > 0 ? 2 - s : -2 - s
            }
            reference[i] = s
        }
        waveFold(&signal, drive: drive)
        for i in 0..<signal.count {
            #expect(abs(signal[i] - reference[i]) < 1e-5,
                    "waveFold mismatch at \(i): \(signal[i]) vs \(reference[i])")
        }
    }

    @Test("vDSP normalize matches scalar reference")
    func normalizeAB() {
        var signal: [Float] = [0, 0.5, -2.0, 1.0, 0.3, -0.8]
        var reference = signal
        let peak = reference.map { abs($0) }.max() ?? 0
        if peak > 0.0001 {
            for i in 0..<reference.count { reference[i] /= peak }
        }
        normalize(&signal)
        for i in 0..<signal.count {
            #expect(abs(signal[i] - reference[i]) < 1e-5)
        }
    }

    @Test("BiquadFilter peak boosts signal at center frequency")
    func biquadPeakBoost() {
        let sr: Float = 44100
        let freq: Float = 1000
        var filter = BiquadFilter.peak(freq: freq, gain_dB: 6.0, q: 1.0, sampleRate: sr)
        let n = 4096
        var input = [Float](repeating: 0, count: n)
        for i in 0..<n {
            input[i] = sin(2 * Float.pi * freq * Float(i) / sr)
        }
        var output = [Float](repeating: 0, count: n)
        for i in 0..<n {
            output[i] = filter.processSample(input[i])
        }
        let tail = output[2048..<n]
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        #expect(rms > 1.0, "Peak should boost 1kHz sine above unity")
    }

    @Test("BiquadFilter peak is near-unity away from center")
    func biquadPeakNeutral() {
        let sr: Float = 44100
        var filter = BiquadFilter.peak(freq: 1000, gain_dB: 6.0, q: 1.0, sampleRate: sr)
        let n = 4096
        var input = [Float](repeating: 0, count: n)
        for i in 0..<n {
            input[i] = sin(2 * Float.pi * 100 * Float(i) / sr)
        }
        var output = [Float](repeating: 0, count: n)
        for i in 0..<n {
            output[i] = filter.processSample(input[i])
        }
        let tail = output[2048..<n]
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        #expect(abs(rms - 0.707) < 0.1, "Peak should leave 100Hz mostly untouched")
    }

    @Test("BiquadFilter highShelf boosts signal above corner")
    func biquadHighShelfBoost() {
        let sr: Float = 44100
        var filter = BiquadFilter.highShelf(freq: 5000, gain_dB: 6.0, q: 0.707, sampleRate: sr)
        let n = 4096
        var input = [Float](repeating: 0, count: n)
        for i in 0..<n {
            input[i] = sin(2 * Float.pi * 10000 * Float(i) / sr)
        }
        var output = [Float](repeating: 0, count: n)
        for i in 0..<n {
            output[i] = filter.processSample(input[i])
        }
        let tail = output[2048..<n]
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        #expect(rms > 1.0, "High shelf should boost 10kHz above unity")
    }

    @Test("EnvelopeFollower tracks amplitude")
    func envelopeFollowerTracks() {
        var env = EnvelopeFollower()
        let attack = envCoeff(timeMs: 1, sampleRate: 44100)
        let release = envCoeff(timeMs: 100, sampleRate: 44100)
        for _ in 0..<1000 {
            _ = env.process(1.0, attackCoeff: attack, releaseCoeff: release)
        }
        #expect(env.state > 0.9, "Envelope should rise toward 1.0")
    }

    @Test("EnvelopeFollower release is slower than attack")
    func envelopeFollowerReleaseSlow() {
        var env = EnvelopeFollower()
        let attack = envCoeff(timeMs: 1, sampleRate: 44100)
        let release = envCoeff(timeMs: 100, sampleRate: 44100)
        for _ in 0..<500 {
            _ = env.process(1.0, attackCoeff: attack, releaseCoeff: release)
        }
        let peak = env.state
        for _ in 0..<500 {
            _ = env.process(0.0, attackCoeff: attack, releaseCoeff: release)
        }
        #expect(env.state > 0.1 * peak, "Release should be slower than attack")
    }
}
