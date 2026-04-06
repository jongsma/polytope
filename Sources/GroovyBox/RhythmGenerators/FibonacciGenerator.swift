import Foundation

struct FibonacciGenerator: Equatable, RhythmGenerator {
    var totalSteps: Int

    var name: String { "Fibonacci" }
    var stepCount: Int { totalSteps }

    func generate() -> [Bool] {
        var pattern = [Bool](repeating: false, count: totalSteps)
        for pos in fibPositions where pos < totalSteps {
            pattern[pos] = true
        }
        return pattern
    }

    /// Fibonacci numbers: 0, 1, 2, 3, 5, 8, 13, 21, 34, 55
    private var fibPositions: [Int] {
        var positions: [Int] = []
        var a = 0, b = 1
        positions.append(0)
        while b < totalSteps {
            positions.append(b)
            let next = a + b
            a = b
            b = next
        }
        return positions
    }
}
