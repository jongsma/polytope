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
}
