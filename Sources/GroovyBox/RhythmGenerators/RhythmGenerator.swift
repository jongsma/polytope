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
