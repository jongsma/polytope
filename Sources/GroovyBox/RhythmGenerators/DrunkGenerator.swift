import Foundation

struct DrunkGenerator: Equatable, RhythmGenerator {
    var density: Float
    var totalSteps: Int

    var name: String { "Drunk Drummer" }
    var stepCount: Int { totalSteps }

    func generate() -> [Bool] {
        if density <= 0 { return [Bool](repeating: false, count: totalSteps) }
        if density >= 1 { return [Bool](repeating: true, count: totalSteps) }
        return (0..<totalSteps).map { _ in
            Float.random(in: 0...1) < density
        }
    }
}
