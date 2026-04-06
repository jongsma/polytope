import Foundation

struct EuclideanGenerator: Equatable, RhythmGenerator {
    var k: Int
    var n: Int

    var name: String { "Euclidean (Bjorklund)" }
    var stepCount: Int { n }

    func generate() -> [Bool] {
        guard n > 0 else { return [] }
        guard k > 0 else { return [Bool](repeating: false, count: n) }
        let clamped = min(k, n)

        // Bjorklund algorithm: maintain two separate lists that get merged each round
        var pattern: [[Bool]] = (0..<clamped).map { _ in [true] }
        var remainder: [[Bool]] = (0..<(n - clamped)).map { _ in [false] }

        while remainder.count > 1 {
            let pairs = min(pattern.count, remainder.count)
            var next: [[Bool]] = []
            for i in 0..<pairs {
                next.append(pattern[i] + remainder[i])
            }
            if pattern.count > remainder.count {
                remainder = Array(pattern[pairs...])
            } else {
                remainder = Array(remainder[pairs...])
            }
            pattern = next
        }

        return (pattern + remainder).flatMap { $0 }
    }

    // Presets
    static let clave = EuclideanGenerator(k: 3, n: 8)
    static let son = EuclideanGenerator(k: 5, n: 8)
    static let aksak = EuclideanGenerator(k: 4, n: 9)
    static let bossa = EuclideanGenerator(k: 5, n: 16)
    static let samba = EuclideanGenerator(k: 7, n: 16)

    static let presets: [(String, EuclideanGenerator)] = [
        ("Clave E(3,8)", .clave),
        ("Son E(5,8)", .son),
        ("Aksak E(4,9)", .aksak),
        ("Bossa E(5,16)", .bossa),
        ("Samba E(7,16)", .samba),
    ]
}
