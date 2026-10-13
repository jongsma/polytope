import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("VoiceRng mirrors gdsp::Rng")
struct VoiceRngTests {

    @Test("first 10,000 bipolar draws equal the C++ stream", arguments: [UInt32(1), 0x5EED, 0xFFFF_FFFF])
    func matchesCpp(seed: UInt32) {
        for k in [0, 1, 19] {
            var c = [Float](repeating: 0, count: 10_000)
            gdsp_debug_rng(seed, Int32(k), 10_000, &c)
            var r = VoiceRng.stream(seed, k)
            for i in 0..<10_000 { #expect(r.bipolar() == c[i], "seed \(seed) stream \(k) draw \(i)") }
        }
    }

    @Test("seeded pink normalises by the same peak as C++")
    func pinkPeak() {
        for (k, n) in [(0, 970), (1, 22050), (17, 2646)] {
            var r = VoiceRng.stream(0x5EED, k)
            var raw = [Float](repeating: 0, count: n)
            // Unnormalised Kellet filter, as pinkNoise runs it before normalize.
            var b = [Float](repeating: 0, count: 7)
            for i in 0..<n {
                let w = r.bipolar()
                b[0] = 0.99886 * b[0] + w * 0.0555179; b[1] = 0.99332 * b[1] + w * 0.0750759
                b[2] = 0.96900 * b[2] + w * 0.1538520; b[3] = 0.86650 * b[3] + w * 0.3104856
                b[4] = 0.55000 * b[4] + w * 0.5329522; b[5] = -0.7616 * b[5] - w * 0.0168980
                raw[i] = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + w * 0.5362
                b[6] = w * 0.115926
            }
            let peak = raw.map { abs($0) }.max()!
            #expect(gdsp_debug_pink_peak(0x5EED, Int32(k), Int32(n)) == peak)
            var r2 = VoiceRng.stream(0x5EED, k)
            let norm = pinkNoise(sampleCount: n, rng: &r2)
            // vDSP_vsdiv may land 1 ulp under 1.
            #expect(abs(norm.map { abs($0) }.max()! - 1) <= 1e-6)
        }
    }

    @Test("Float.pi is the rounded-toward-zero value C++ mirrors")
    func swiftPi() { #expect(Float.pi.bitPattern == 0x40490FDA) }
}
