import Foundation

struct PhaseGenerator: Equatable, RhythmGenerator {
    var source: [Bool]
    var offset: Int

    var name: String { "Phase (Reich)" }
    var stepCount: Int { source.count }

    func generate() -> [Bool] {
        generateMultiStem().combined
    }

    func generateMultiStem() -> MultiStemResult {
        let shifted = shift(source, by: offset)
        return MultiStemResult(stemA: source, stemB: shifted)
    }

    /// Shift array right by `amount`, wrapping around.
    private func shift(_ arr: [Bool], by amount: Int) -> [Bool] {
        guard !arr.isEmpty else { return arr }
        let n = arr.count
        let s = ((amount % n) + n) % n
        if s == 0 { return arr }
        // Right shift: last `s` elements move to front
        return Array(arr.suffix(s) + arr.prefix(n - s))
    }
}
