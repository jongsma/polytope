import Testing
@testable import GroovyBox

@Suite("SplitMix64")
struct SplitMix64Tests {
    @Test("Same seed produces the same sequence")
    func deterministic() {
        var a = SplitMix64(seed: 42)
        var b = SplitMix64(seed: 42)
        for _ in 0..<10 {
            #expect(a.next() == b.next())
        }
    }

    @Test("Different seeds produce different sequences")
    func divergent() {
        var a = SplitMix64(seed: 42)
        var b = SplitMix64(seed: 43)
        var anyDifferent = false
        for _ in 0..<10 {
            if a.next() != b.next() { anyDifferent = true }
        }
        #expect(anyDifferent)
    }

    @Test("Seeded whiteNoise is deterministic across runs")
    func seededWhiteNoiseDeterministic() {
        var a = SplitMix64(seed: 100)
        var b = SplitMix64(seed: 100)
        let outA = whiteNoise(sampleCount: 64, using: &a)
        let outB = whiteNoise(sampleCount: 64, using: &b)
        #expect(outA == outB)
    }

    @Test("Seeded pinkNoise is deterministic across runs")
    func seededPinkNoiseDeterministic() {
        var a = SplitMix64(seed: 200)
        var b = SplitMix64(seed: 200)
        var bufA = [Float](repeating: 0, count: 64)
        var bufB = [Float](repeating: 0, count: 64)
        pinkNoise(into: &bufA, count: 64, using: &a)
        pinkNoise(into: &bufB, count: 64, using: &b)
        #expect(bufA == bufB)
    }
}
