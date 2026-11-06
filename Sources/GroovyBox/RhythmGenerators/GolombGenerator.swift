import Foundation

struct GolombGenerator: Equatable, RhythmGenerator {
    var order: Int
    var totalSteps: Int

    var name: String { "Golomb" }
    var stepCount: Int { totalSteps }

    static let rulers: [Int: [Int]] = [
        4: [0, 1, 3, 7],
        5: [0, 1, 3, 7, 12],
        6: [0, 1, 4, 10, 12, 17],
        7: [0, 1, 4, 10, 18, 23, 25],
        8: [0, 1, 4, 9, 15, 22, 32, 34],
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
