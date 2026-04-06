import Foundation

struct PolyrhythmGenerator: Equatable, RhythmGenerator {
    var k1: Int
    var n1: Int
    var k2: Int
    var n2: Int

    var name: String { "Polyrhythm" }
    var stepCount: Int { max(n1, n2) }

    func generate() -> [Bool] {
        generateMultiStem().combined
    }

    func generateMultiStem() -> MultiStemResult {
        let len = stepCount
        let a = padded(EuclideanGenerator(k: k1, n: n1).generate(), to: len)
        let b = padded(EuclideanGenerator(k: k2, n: n2).generate(), to: len)
        return MultiStemResult(stemA: a, stemB: b)
    }

    private func padded(_ pattern: [Bool], to length: Int) -> [Bool] {
        if pattern.count >= length {
            return Array(pattern.prefix(length))
        }
        return pattern + [Bool](repeating: false, count: length - pattern.count)
    }
}
