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
        let env = expDecayEnvelope(sampleCount: 44100, decay: 0.1, sampleRate: 44100)
        #expect(env[0] > 0.99)
        #expect(env[44099] < 0.01)
        #expect(env.count == 44100)
    }

    @Test("Pink noise has correct length")
    func pinkNoiseLength() {
        let noise = pinkNoise(sampleCount: 1000)
        #expect(noise.count == 1000)
    }

    @Test("White noise has correct length")
    func whiteNoiseLength() {
        let noise = whiteNoise(sampleCount: 1000)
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
        let output = karplusStrong(frequency: 220, sampleCount: 22050, sampleRate: 44100,
                                   feedback: 0.98, brightness: 0.7)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("Karplus-Strong sub-bass uses additive fallback")
    func karplusStrongSubBass() {
        let output = karplusStrong(frequency: 40, sampleCount: 22050, sampleRate: 44100,
                                   feedback: 0.98, brightness: 0.7)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }
}
