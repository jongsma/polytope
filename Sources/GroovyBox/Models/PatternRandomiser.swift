import Foundation

/// Pure randomiser for a track's pattern. Keeps the rhythm mode and the
/// track length (steps past it stay); rolls the generator's own settings
/// within musical bounds (see docs/plans/2026-10-09-randomise-design.md for the table).
enum PatternRandomiser {
    /// Cellular rules that give interesting rhythms (no all-on / all-off
    /// / trivial-shift rules).
    static let cellularRules = [18, 22, 30, 45, 54, 60, 73, 90, 105, 110, 126, 150, 182]
    /// Fibonacci values a roll may pick: 0, 1, 2, 3, 5, ..., 144.
    static let fibonacciPool = Array(FibonacciGenerator.sequence.prefix(12))

    static func roll<R: RandomNumberGenerator>(
        _ kind: RollKind, _ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot {
        switch kind {
        case .mutate: return mutate(s, stepCount: stepCount, using: &rng)
        case .randomise: return randomise(s, stepCount: stepCount, using: &rng)
        }
    }

    // MARK: - Randomise

    static func randomise<R: RandomNumberGenerator>(
        _ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot {
        let n = max(1, stepCount)
        var out = s
        switch s.mode {
        case .manual:
            let density = Double.random(in: 0.20...0.45, using: &rng)
            // Steps past the length stay (hidden) for a later lengthening.
            let row = randomRow(count: n, density: density, using: &rng) + tail(s.steps, from: n)
            out.steps = row
            out.manualSteps = row
            out.offset = 0
            return out
        case .euclidean:
            out.mode = .euclidean(EuclideanGenerator(k: int(1, n - 1, &rng), n: n))
        case .aksak:
            out.mode = .aksak(AksakGenerator(groups: aksakGroups(n, &rng), totalSteps: n))
        case .polyrhythm:
            let n2 = n > 3 ? int(3, n - 1, &rng) : n
            out.mode = .polyrhythm(PolyrhythmGenerator(
                k1: int(1, n - 1, &rng), n1: n, k2: int(1, n2 - 1, &rng), n2: n2))
        case .phase:
            let density = Double.random(in: 0.25...0.50, using: &rng)
            out.mode = .phase(PhaseGenerator(
                source: randomRow(count: n, density: density, using: &rng), offset: int(0, n - 1, &rng)))
        case .golomb:
            out.mode = .golomb(GolombGenerator(order: int(4, 8, &rng), totalSteps: n))
        case .drunk:
            out.mode = .drunk(DrunkGenerator(density: Float.random(in: 0.2...0.7, using: &rng), totalSteps: n))
        case .fibonacci:
            let i = int(0, fibonacciPool.count - 2, &rng)
            let j = int(i + 1, fibonacciPool.count - 1, &rng)
            out.mode = .fibonacci(FibonacciGenerator(
                begin: fibonacciPool[i], end: fibonacciPool[j], wrap: Bool.random(using: &rng), totalSteps: n))
        case .cellular:
            out.mode = .cellular(CellularGenerator(
                rule: cellularRules[int(0, cellularRules.count - 1, &rng)], totalSteps: n))
        }
        out.offset = int(0, n - 1, &rng)
        return out
    }

    // MARK: - Mutate

    static func mutate<R: RandomNumberGenerator>(
        _ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot {
        let n = max(1, stepCount)
        var out = s
        switch s.mode {
        case .manual:
            let row = flip(resized(s.steps, to: n), count: int(1, min(3, n), &rng), using: &rng)
                + tail(s.steps, from: n)
            out.steps = row
            out.manualSteps = row
            out.offset = 0
        case .euclidean(let g):
            if Bool.random(using: &rng) {
                out.mode = .euclidean(EuclideanGenerator(k: clamp(g.k + sign(&rng), 1, max(1, g.n - 1)), n: g.n))
            } else {
                out.mode = .euclidean(EuclideanGenerator(k: clamp(g.k, 1, max(1, g.n - 1)), n: g.n))
                out.offset = wrap(s.offset + sign(&rng), n)
            }
        case .aksak(let g):
            let pairs = g.groups.indices.dropLast().filter { g.groups[$0] != g.groups[$0 + 1] }
            if let i = pairs.randomElement(using: &rng) {
                var groups = g.groups
                groups.swapAt(i, i + 1)
                out.mode = .aksak(AksakGenerator(groups: groups, totalSteps: g.totalSteps))
            } else {
                out.offset = wrap(s.offset + sign(&rng), n)
            }
        case .polyrhythm(let g):
            var p = g
            if Bool.random(using: &rng) {
                p.k1 = clamp(g.k1 + sign(&rng), 1, max(1, g.n1 - 1))
            } else {
                p.k2 = clamp(g.k2 + sign(&rng), 1, max(1, g.n2 - 1))
            }
            out.mode = .polyrhythm(p)
        case .phase(let g):
            let source = flip(g.source.isEmpty ? [true] : g.source, count: 1, using: &rng)
            out.mode = .phase(PhaseGenerator(source: source, offset: wrap(g.offset + sign(&rng), source.count)))
        case .golomb(let g):
            out.mode = .golomb(GolombGenerator(order: clamp(g.order + sign(&rng), 4, 8), totalSteps: g.totalSteps))
        case .drunk(let g):
            let d = min(0.95, max(0.05, g.density + Float(sign(&rng)) * 0.1))
            out.mode = .drunk(DrunkGenerator(density: d, totalSteps: g.totalSteps))
        case .fibonacci(let g):
            // Clamp so begin always has a successor in the pool (end > begin).
            let bi = min(nearestIndex(of: g.begin, in: fibonacciPool), fibonacciPool.count - 2)
            let ei = max(bi + 1, nearestIndex(of: g.end, in: fibonacciPool))
            var step = sign(&rng)
            if bi + step < 0 || ei + step > fibonacciPool.count - 1 { step = -step }
            if bi + step >= 0, ei + step <= fibonacciPool.count - 1 {
                out.mode = .fibonacci(FibonacciGenerator(
                    begin: fibonacciPool[bi + step], end: fibonacciPool[ei + step], wrap: g.wrap, totalSteps: g.totalSteps))
            }
        case .cellular(let g):
            let i = nearestIndex(of: g.rule, in: cellularRules)
            let next = wrap(i + sign(&rng), cellularRules.count)
            out.mode = .cellular(CellularGenerator(rule: cellularRules[next], totalSteps: g.totalSteps))
        }
        return out
    }

    // MARK: - Helpers

    /// Uniform Int in lo...hi; returns lo when the range is empty, so tiny
    /// patterns never trap.
    private static func int<R: RandomNumberGenerator>(_ lo: Int, _ hi: Int, _ rng: inout R) -> Int {
        hi < lo ? lo : Int.random(in: lo...hi, using: &rng)
    }

    private static func sign<R: RandomNumberGenerator>(_ rng: inout R) -> Int {
        Bool.random(using: &rng) ? 1 : -1
    }

    private static func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(hi, max(lo, v)) }

    private static func wrap(_ v: Int, _ n: Int) -> Int { n <= 0 ? 0 : ((v % n) + n) % n }

    private static func nearestIndex(of value: Int, in list: [Int]) -> Int {
        list.indices.min { abs(list[$0] - value) < abs(list[$1] - value) } ?? 0
    }

    /// The entries of `row` past the first `n` (hidden steps of a Manual
    /// row shorter than its storage); empty when there are none.
    private static func tail(_ row: [Bool], from n: Int) -> [Bool] {
        row.count > n ? Array(row[n...]) : []
    }

    private static func resized(_ row: [Bool], to n: Int) -> [Bool] {
        row.count >= n ? Array(row.prefix(n)) : row + [Bool](repeating: false, count: n - row.count)
    }

    /// Each step on with probability `density`; at least one hit.
    private static func randomRow<R: RandomNumberGenerator>(count n: Int, density: Double, using rng: inout R) -> [Bool] {
        var row = (0..<n).map { _ in Double.random(in: 0..<1, using: &rng) < density }
        if !row.contains(true) { row[Int.random(in: 0..<n, using: &rng)] = true }
        return row
    }

    /// Flip `count` distinct random steps; if that leaves no hit, turn the
    /// first flipped step back on.
    private static func flip<R: RandomNumberGenerator>(_ row: [Bool], count: Int, using rng: inout R) -> [Bool] {
        var out = row
        let picks = Array(out.indices.shuffled(using: &rng).prefix(max(0, min(count, out.count))))
        for i in picks { out[i].toggle() }
        if !out.contains(true), let first = picks.first { out[first] = true }
        return out
    }

    /// Random run of 2s and 3s summing to n (n >= 2); `[n]` for n < 2.
    private static func aksakGroups<R: RandomNumberGenerator>(_ n: Int, _ rng: inout R) -> [Int] {
        guard n >= 2 else { return [n] }
        var groups: [Int] = []
        var remaining = n
        while remaining > 0 {
            switch remaining {
            case 2, 3: groups.append(remaining); remaining = 0
            case 4: groups += [2, 2]; remaining = 0
            default:
                let g = Bool.random(using: &rng) ? 2 : 3
                groups.append(g)
                remaining -= g
            }
        }
        return groups.shuffled(using: &rng)
    }
}
