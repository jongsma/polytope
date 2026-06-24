import Testing
import Foundation
@testable import GroovyBox

// MARK: - Waveshaper Oversampler Tests
//
// The halfband oversampler must be transparent for a LINEAR (identity)
// nonlinearity: pure delay, unity passband gain, flat magnitude. This is the
// gate that guarantees wrapping the Valve nonlinearity does not shift the
// in-band harmonic balance or level -- it can only remove aliasing. A separate
// test confirms 4x rejects HF alias folding far better than 2x on a steep
// curve (the reason the engines cascade to 4x).

@Suite("Waveshaper Oversampler Tests")
struct WaveshaperOversamplerTests {

    private let sr = 44100

    /// Run a signal through the 2x oversampler with identity f.
    private func runIdentity2x(_ input: [Float]) -> [Float] {
        var os = WaveshaperOversampler2x()
        return input.map { os.process($0) { $0 } }
    }

    /// Run a signal through the 4x oversampler with identity f.
    private func runIdentity4x(_ input: [Float]) -> [Float] {
        var os = WaveshaperOversampler4x()
        return input.map { os.process($0) { $0 } }
    }

    @Test("Identity nonlinearity is unity gain (flat) across the audio band")
    func identityIsUnityGain() {
        // For several frequencies through the audible band, the in-band RMS
        // must be preserved within 0.2 dB (passband ripple of the halfband).
        // Verified for both the 2x primitive and the 4x cascade.
        for freq in [Float(100), 1000, 5000, 10000, 15000] {
            let input = renderSine(freq: freq, amp: 0.5, seconds: 0.5, sr: Float(sr))
            for (label, out) in [("2x", runIdentity2x(input)), ("4x", runIdentity4x(input))] {
                let inSteady = Array(input.suffix(11025))   // skip FIR warm-up
                let outSteady = Array(out.suffix(11025))
                let delta = rmsDb(outSteady) - rmsDb(inSteady)
                #expect(abs(delta) < 0.2,
                        "Identity \(label) OS at \(freq) Hz changed level by \(delta) dB (must be flat)")
            }
        }
    }

    @Test("Identity nonlinearity adds no harmonic distortion")
    func identityAddsNoDistortion() {
        // 1 s render so the 0.5 s analysis window starts past the FIR warm-up
        // transient (the transient's broadband edge would otherwise smear into
        // the harmonic bins of a 0.5 s render).
        let input = renderSine(freq: 1000, amp: 0.7, seconds: 1.0, sr: Float(sr))
        for (label, out) in [("2x", runIdentity2x(input)), ("4x", runIdentity4x(input))] {
            let window = Array(out.suffix(22050))
            let n = window.count
            let fundBin = Int((1000 * Float(n) / Float(sr)).rounded())
            let fund = harmonicAmplitude(signal: window, bin: fundBin,
                                         fundamental: 1000, sr: Float(sr))
            for h in 2...3 {
                let bin = Int((Float(h) * 1000 * Float(n) / Float(sr)).rounded())
                let amp = harmonicAmplitude(signal: window, bin: bin,
                                            fundamental: 1000, sr: Float(sr))
                let relDb = 20 * log10(max(amp, 1e-12) / max(fund, 1e-12))
                #expect(relDb < -80,
                        "Identity \(label) OS produced H\(h) = \(relDb) dB (linear path must be clean)")
            }
        }
    }

    @Test("4x rejects HF alias folding far better than 2x on a steep curve")
    func fourXBeatsTwoXOnSteepCurve() {
        // A steep saturating curve at a near-Nyquist input (12 kHz) generates
        // harmonics above the 2x clean band, so 2x barely helps; 4x pushes them
        // into the cascade's stopband. Measured: no-OS -10.8 dB, 2x -23.4 dB,
        // 4x -42.3 dB rel fundamental. This is why the engines use 4x.
        func curve(_ x: Float) -> Float { 2.0 * tanhf(6.0 * x) }
        let input = renderSine(freq: 12000, amp: 0.8, seconds: 0.5, sr: Float(sr))

        var two = WaveshaperOversampler2x()
        let out2 = input.map { two.process($0) { curve($0) } }
        let fold2 = worstNonHarmonicFoldDb(out2, fundamental: 12000, sr: sr)

        var four = WaveshaperOversampler4x()
        let out4 = input.map { four.process($0) { curve($0) } }
        let fold4 = worstNonHarmonicFoldDb(out4, fundamental: 12000, sr: sr)

        #expect(fold4 < fold2 - 10,
                "4x (\(fold4) dB) must beat 2x (\(fold2) dB) by >= 10 dB on a steep curve")
        #expect(fold4 < -38,
                "4x worst fold = \(fold4) dB; must be below -38 dB (measured -42.3 dB)")
    }
}
