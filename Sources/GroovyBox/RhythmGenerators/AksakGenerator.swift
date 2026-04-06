import Foundation

struct AksakGenerator: Equatable, RhythmGenerator {
    var groups: [Int]
    var totalSteps: Int

    var name: String { "Aksak" }
    var stepCount: Int { totalSteps }

    /// Sum of all group durations.
    var groupSum: Int { groups.reduce(0, +) }

    /// Display formula, e.g. "3 + 2 + 2 = 7".
    var formula: String {
        guard !groups.isEmpty else { return "0" }
        return groups.map(String.init).joined(separator: " + ") + " = \(groupSum)"
    }

    func generate() -> [Bool] {
        var pattern = [Bool](repeating: false, count: totalSteps)
        var pos = 0
        for g in groups {
            guard pos < totalSteps else { break }
            pattern[pos] = true
            pos += g
        }
        return pattern
    }

    // Presets
    static let five = AksakGenerator(groups: [2, 3], totalSteps: 16)
    static let seven_a = AksakGenerator(groups: [3, 2, 2], totalSteps: 16)
    static let seven_b = AksakGenerator(groups: [2, 2, 3], totalSteps: 16)
    static let eight = AksakGenerator(groups: [3, 3, 2], totalSteps: 16)
    static let ten = AksakGenerator(groups: [2, 3, 2, 3], totalSteps: 16)

    static let presets: [(String, AksakGenerator)] = [
        ("5 = [2,3]", .five),
        ("7a = [3,2,2]", .seven_a),
        ("7b = [2,2,3]", .seven_b),
        ("8 = [3,3,2]", .eight),
        ("10 = [2,3,2,3]", .ten),
    ]
}
