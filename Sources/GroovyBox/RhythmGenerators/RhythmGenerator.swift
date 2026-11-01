import Foundation

protocol RhythmGenerator {
    var name: String { get }
    var stepCount: Int { get }
    func generate() -> [Bool]
}

/// Result from a multi-stem generator: two sub-track patterns plus their OR.
struct MultiStemResult: Equatable {
    var stemA: [Bool]
    var stemB: [Bool]
    var combined: [Bool]

    init(stemA: [Bool], stemB: [Bool]) {
        self.stemA = stemA
        self.stemB = stemB
        self.combined = zip(stemA, stemB).map { $0 || $1 }
    }
}

enum RhythmMode: Equatable {
    case manual
    case euclidean(EuclideanGenerator)
    case aksak(AksakGenerator)
    case polyrhythm(PolyrhythmGenerator)
    case phase(PhaseGenerator)
    case golomb(GolombGenerator)
    case drunk(DrunkGenerator)
    case fibonacci(FibonacciGenerator)
    case cellular(CellularGenerator)

    var name: String {
        switch self {
        case .manual: return "Manual"
        case .euclidean(let g): return g.name
        case .aksak(let g): return g.name
        case .polyrhythm(let g): return g.name
        case .phase(let g): return g.name
        case .golomb(let g): return g.name
        case .drunk(let g): return g.name
        case .fibonacci(let g): return g.name
        case .cellular(let g): return g.name
        }
    }

    /// The step count this generator carries itself (Euclidean `n`,
    /// Polyrhythm `max(n1, n2)`); nil for every other mode.
    var ownLength: Int? {
        switch self {
        case .euclidean(let g): return g.n
        case .polyrhythm(let g): return max(g.n1, g.n2)
        default: return nil
        }
    }

    /// This mode over a track of `length` steps (R8), the one place a
    /// generator meets a length. Euclidean: `n = length`, `k <= n`.
    /// Polyrhythm: the larger of `n1` / `n2` becomes `length` (both when
    /// equal), the other is cut to it, `k1 <= n1`, `k2 <= n2`. Aksak,
    /// Golomb, Drunk, Fibonacci, Cellular: `totalSteps = length`. Phase:
    /// `source` cut or padded (`false`) to `length`, `offset` wrapped into
    /// `0..<length`. Manual is unchanged.
    func fitted(to length: Int) -> RhythmMode {
        let l = max(1, length)
        switch self {
        case .manual:
            return .manual
        case .euclidean(var g):
            g.n = l
            g.k = min(max(g.k, 0), l)
            return .euclidean(g)
        case .polyrhythm(var g):
            if g.n1 >= g.n2 {
                g.n2 = g.n1 == g.n2 ? l : min(g.n2, l)
                g.n1 = l
            } else {
                g.n1 = min(g.n1, l)
                g.n2 = l
            }
            g.k1 = min(max(g.k1, 0), g.n1)
            g.k2 = min(max(g.k2, 0), g.n2)
            return .polyrhythm(g)
        case .phase(var g):
            g.source = g.source.count >= l
                ? Array(g.source.prefix(l))
                : g.source + [Bool](repeating: false, count: l - g.source.count)
            g.offset = ((g.offset % l) + l) % l
            return .phase(g)
        case .aksak(var g): g.totalSteps = l; return .aksak(g)
        case .golomb(var g): g.totalSteps = l; return .golomb(g)
        case .drunk(var g): g.totalSteps = l; return .drunk(g)
        case .fibonacci(var g): g.totalSteps = l; return .fibonacci(g)
        case .cellular(var g): g.totalSteps = l; return .cellular(g)
        }
    }

    var isMultiStem: Bool {
        switch self {
        case .polyrhythm, .phase: return true
        default: return false
        }
    }

    func generate() -> [Bool] {
        switch self {
        case .manual: return []
        case .euclidean(let g): return g.generate()
        case .aksak(let g): return g.generate()
        case .polyrhythm(let g): return g.generate()
        case .phase(let g): return g.generate()
        case .golomb(let g): return g.generate()
        case .drunk(let g): return g.generate()
        case .fibonacci(let g): return g.generate()
        case .cellular(let g): return g.generate()
        }
    }

    func multiStemResult() -> MultiStemResult? {
        switch self {
        case .polyrhythm(let g): return g.generateMultiStem()
        case .phase(let g): return g.generateMultiStem()
        default: return nil
        }
    }

    static func == (lhs: RhythmMode, rhs: RhythmMode) -> Bool {
        switch (lhs, rhs) {
        case (.manual, .manual): return true
        case (.euclidean(let a), .euclidean(let b)): return a == b
        case (.aksak(let a), .aksak(let b)): return a == b
        case (.polyrhythm(let a), .polyrhythm(let b)): return a == b
        case (.phase(let a), .phase(let b)): return a == b
        case (.golomb(let a), .golomb(let b)): return a == b
        case (.drunk(let a), .drunk(let b)): return a == b
        case (.fibonacci(let a), .fibonacci(let b)): return a == b
        case (.cellular(let a), .cellular(let b)): return a == b
        default: return false
        }
    }
}
