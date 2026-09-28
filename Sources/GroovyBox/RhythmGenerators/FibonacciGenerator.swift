import Foundation

/// Places hits at the Fibonacci numbers between `begin` and `end`
/// (inclusive, by value). Numbers at or past the step length are dropped,
/// or with `wrap` on they fold back via modulo so any range of the
/// sequence lands inside the grid -- e.g. 89 on a 16-step grid hits step 9.
struct FibonacciGenerator: Equatable, RhythmGenerator {
    var begin: Int = 0
    var end: Int = 55
    var wrap: Bool = false
    var totalSteps: Int

    var name: String { "Fibonacci" }
    var stepCount: Int { totalSteps }

    /// Largest selectable value, F48. On 8/12/16/24/32-step grids the
    /// modulo-wrapped pattern cycles with a period of at most 48 (Pisano
    /// period), so higher values only repeat reachable patterns.
    static let maxValue = 4_807_526_976

    /// Distinct Fibonacci numbers up to `maxValue`, ascending:
    /// 0, 1, 2, 3, 5, 8, ... (the duplicate leading 1 is dropped).
    static let sequence: [Int] = {
        var values = [0, 1]
        var a = 1, b = 2
        while b <= maxValue {
            values.append(b)
            (a, b) = (b, a + b)
        }
        return values
    }()

    /// Sequence value closest to `value` (ties round down). The BEGIN/END
    /// fields snap to this so the range always holds at least one number.
    static func nearest(to value: Int) -> Int {
        guard let above = sequence.first(where: { $0 >= value }) else {
            return sequence[sequence.count - 1]
        }
        let below = previous(before: above)
        return value - below <= above - value ? below : above
    }

    /// Smallest sequence value greater than `value`, or the largest
    /// value if none. Drives the BEGIN/END steppers.
    static func next(after value: Int) -> Int {
        sequence.first { $0 > value } ?? sequence[sequence.count - 1]
    }

    /// Largest sequence value less than `value`, or 0 if none.
    static func previous(before value: Int) -> Int {
        sequence.last { $0 < value } ?? 0
    }

    /// Fibonacci numbers inside the range. A reversed range is treated
    /// as its mirror so a mid-edit begin > end never empties the lane.
    var values: [Int] {
        let lo = min(begin, end), hi = max(begin, end)
        return Self.sequence.filter { $0 >= lo && $0 <= hi }
    }

    /// Values at or past the step length: folded back when `wrap` is on,
    /// dropped otherwise.
    var overflow: [Int] {
        values.filter { $0 >= totalSteps }
    }

    /// Distinct step indices hit, ascending.
    var positions: [Int] {
        guard totalSteps > 0 else { return [] }
        let hits = wrap ? values.map { $0 % totalSteps } : values.filter { $0 < totalSteps }
        return Array(Set(hits)).sorted()
    }

    func generate() -> [Bool] {
        guard totalSteps > 0 else { return [] }
        var pattern = [Bool](repeating: false, count: totalSteps)
        for pos in positions {
            pattern[pos] = true
        }
        return pattern
    }
}
