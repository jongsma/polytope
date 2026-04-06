import Foundation

struct GolombGenerator: Equatable, RhythmGenerator {
    var order: Int
    var totalSteps: Int

    var name: String { "Golomb" }
    var stepCount: Int { totalSteps }

    private static let rulers: [Int: [Int]] = [
        4: [0, 1, 3, 7],
        5: [0, 1, 3, 7, 12],
        6: [0, 1, 4, 10, 12, 17],
        7: [0, 1, 2, 10, 16, 17, 21],
        8: [0, 1, 3, 6, 10, 23, 26, 34],
    ]

    func generate() -> [Bool] {
        let clamped = min(max(order, 4), 8)
        guard let ruler = Self.rulers[clamped] else {
            return [Bool](repeating: false, count: totalSteps)
        }
        var pattern = [Bool](repeating: false, count: totalSteps)
        for pos in ruler where pos < totalSteps {
            pattern[pos] = true
        }
        return pattern
    }
}
