import Foundation

struct CellularGenerator: Equatable, RhythmGenerator {
    var rule: Int
    var totalSteps: Int

    var name: String { "Cellular Automaton" }
    var stepCount: Int { totalSteps }

    func generate() -> [Bool] {
        let width = totalSteps
        var row = [Bool](repeating: false, count: width)
        let mid = width / 2
        row[mid] = true
        if width % 2 == 0 {
            row[mid - 1] = true
        }

        let generations = width / 2
        for _ in 0..<generations {
            var next = [Bool](repeating: false, count: width)
            for i in 0..<width {
                let left = i > 0 ? row[i - 1] : false
                let center = row[i]
                let right = i < width - 1 ? row[i + 1] : false
                let neighborhood = (left ? 4 : 0) + (center ? 2 : 0) + (right ? 1 : 0)
                next[i] = (rule >> neighborhood) & 1 == 1
            }
            row = next
        }
        return row
    }

    static let presets: [(String, Int)] = [
        ("Rule 30 -- chaotic", 30),
        ("Rule 90 -- fractal", 90),
        ("Rule 110 -- complex", 110),
        ("Rule 150 -- symmetric", 150),
        ("Rule 182 -- dense", 182),
    ]
}
