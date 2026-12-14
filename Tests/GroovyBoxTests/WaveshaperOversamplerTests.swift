import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

// MARK: - Waveshaper Oversampler Tests
//
// The 4x halfband oversampler (C++, `gdsp_master_os4x_run`; the 4x halves of
// the Swift tests, post-migration clean-up A) must be transparent for a
// LINEAR (identity) nonlinearity: pure delay, unity passband gain, flat
// magnitude. This is the gate that guarantees wrapping the Valve
// nonlinearity does not shift the in-band harmonic balance or level -- it
// can only remove aliasing. A separate test confirms 4x keeps HF alias
// folding low on a steep curve (the reason the engines cascade to 4x).
// The 2x halves and the 4x-against-2x comparison are gone with the Swift
// oversamplers (the C API has no 2x seam).

@Suite("Waveshaper Oversampler Tests")
struct WaveshaperOversamplerTests {

    private let sr = 44100

    /// A fresh C++ 4x oversampler over `input`: curve 0 identity, 1
    /// `2 * portableTanhScalar(x * drive / 2)`.
    private func run4x(curve: Int32, drive: Float = 1, _ input: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        input.withUnsafeBufferPointer { ip in
            out.withUnsafeMutableBufferPointer { op in
                gdsp_master_os4x_run(curve, drive, ip.baseAddress, op.baseAddress, Int32(input.count))
            }
        }
        return out
    }

    @Test("Identity nonlinearity is unity gain (flat) across the audio band")
    func identityIsUnityGain() {
        // For several frequencies through the audible band, the in-band RMS
        // must be preserved within 0.2 dB (passband ripple of the halfband).
        for freq in [Float(100), 1000, 5000, 10000, 15000] {
            let input = renderSine(freq: freq, amp: 0.5, seconds: 0.5, sr: Float(sr))
            let out = run4x(curve: 0, input)
            let inSteady = Array(input.suffix(11025))   // skip FIR warm-up
            let outSteady = Array(out.suffix(11025))
            let delta = rmsDb(outSteady) - rmsDb(inSteady)
            #expect(abs(delta) < 0.2,
                    "Identity 4x OS at \(freq) Hz changed level by \(delta) dB (must be flat)")
        }
    }

    @Test("Identity nonlinearity adds no harmonic distortion")
    func identityAddsNoDistortion() {
        // 1 s render so the 0.5 s analysis window starts past the FIR warm-up
        // transient (the transient's broadband edge would otherwise smear into
        // the harmonic bins of a 0.5 s render).
        let input = renderSine(freq: 1000, amp: 0.7, seconds: 1.0, sr: Float(sr))
        let out = run4x(curve: 0, input)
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
                    "Identity 4x OS produced H\(h) = \(relDb) dB (linear path must be clean)")
        }
    }

    @Test("4x keeps HF alias folding below -38 dB on a steep curve")
    func fourXFoldsLowOnSteepCurve() {
        // A steep saturating curve (curve 1 at drive 12: 2 * portableTanhScalar(6 * x)) at
        // a near-Nyquist input (12 kHz) generates harmonics above the 2x
        // clean band; 4x pushes them into the cascade's stopband. Measured
        // on the Swift oversamplers: no-OS -10.8 dB, 2x -23.4 dB, 4x -42.3 dB
        // rel fundamental. This is why the engines use 4x.
        let input = renderSine(freq: 12000, amp: 0.8, seconds: 0.5, sr: Float(sr))
        let out4 = run4x(curve: 1, drive: 12, input)
        let fold4 = worstNonHarmonicFoldDb(out4, fundamental: 12000, sr: sr)
        #expect(fold4 < -38,
                "4x worst fold = \(fold4) dB; must be below -38 dB (measured -42.3 dB)")
    }

    /// Valve runs the oversampler in its split form (`Oversampler4x::up4`,
    /// the curve on the four 4x points, `down4`) so it can shape a frame's
    /// points in one vectorised loop. The split form is `process` bit for
    /// bit: same input, same curve, a fresh oversampler each.
    @Test("up4 / down4 give the bits of process", arguments: [
        (Int32(0), Float(1)), (1, 1), (1, 12), (1, 0.25),
    ])
    func splitFormMatchesProcess(curve: Int32, drive: Float) {
        // Noise with steps and silence: full-band, so every tap of both
        // stages' up and down lines carries a value, for more than one
        // wrap of the 64-sample rings.
        var rng = SplitMix64(seed: 0x05_4A)
        var input = (0..<4096).map { _ in Float.random(in: -1.5...1.5, using: &rng) }
        for i in 1000..<1100 { input[i] = 0 }
        for i in 2000..<2050 { input[i] = 4 }
        input[3000] = -8

        let whole = run4x(curve: curve, drive: drive, input)
        var split = [Float](repeating: 0, count: input.count)
        input.withUnsafeBufferPointer { ip in
            split.withUnsafeMutableBufferPointer { op in
                gdsp_master_os4x_run_split(curve, drive, ip.baseAddress, op.baseAddress, Int32(input.count))
            }
        }
        // Audible and shaped, so the comparison is not of silence or of an
        // unshaped signal.
        #expect(whole.contains { abs($0) > 0.1 })
        if curve == 1 { #expect(whole != run4x(curve: 0, input)) }
        let differing = zip(whole, split).filter { $0.bitPattern != $1.bitPattern }.count
        #expect(differing == 0, "\(differing) of \(input.count) samples differ")
    }
}
