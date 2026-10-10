import Testing
import Foundation
@testable import GroovyBox

@Suite("PatternRandomiser")
struct PatternRandomiserTests {

    static let S = 16

    /// One snapshot per mode, at length S.
    static func snapshots(_ S: Int) -> [PatternSnapshot] {
        let row = (0..<S).map { $0 % 4 == 0 }
        let modes: [RhythmMode] = [
            .manual,
            .euclidean(EuclideanGenerator(k: min(3, S), n: S)),
            .aksak(AksakGenerator(groups: S >= 2 ? Array(repeating: 2, count: S / 2) + (S % 2 == 1 ? [1] : []) : [1], totalSteps: S)),
            .polyrhythm(PolyrhythmGenerator(k1: 1, n1: S, k2: 1, n2: S)),
            .phase(PhaseGenerator(source: row, offset: 0)),
            .golomb(GolombGenerator(order: 4, totalSteps: S)),
            .drunk(DrunkGenerator(density: 0.5, totalSteps: S)),
            .fibonacci(FibonacciGenerator(begin: 0, end: 55, wrap: false, totalSteps: S)),
            .cellular(CellularGenerator(rule: 30, totalSteps: S)),
        ]
        return modes.map { PatternSnapshot(mode: $0, offset: 0, steps: row, manualSteps: row) }
    }

    /// Length the mode generates at.
    static func length(_ m: RhythmMode) -> Int? {
        switch m {
        case .manual: return nil
        case .euclidean(let g): return g.n
        case .aksak(let g): return g.totalSteps
        case .polyrhythm(let g): return max(g.n1, g.n2)
        case .phase(let g): return g.source.count
        case .golomb(let g): return g.totalSteps
        case .drunk(let g): return g.totalSteps
        case .fibonacci(let g): return g.totalSteps
        case .cellular(let g): return g.totalSteps
        }
    }

    static func sameCase(_ a: RhythmMode, _ b: RhythmMode) -> Bool {
        switch (a, b) {
        case (.manual, .manual), (.euclidean, .euclidean), (.aksak, .aksak), (.polyrhythm, .polyrhythm),
             (.phase, .phase), (.golomb, .golomb), (.drunk, .drunk), (.fibonacci, .fibonacci), (.cellular, .cellular):
            return true
        default: return false
        }
    }

    @Test("every roll keeps the mode and the pattern length", arguments: [RollKind.randomise, .mutate])
    func keepsModeAndLength(kind: RollKind) {
        var rng = SplitMix64(seed: 11)
        for snap in Self.snapshots(Self.S) {
            var current = snap
            for _ in 0..<200 {
                let previousLen = Self.length(current.mode)
                current = PatternRandomiser.roll(kind, current, stepCount: Self.S, using: &rng)
                #expect(Self.sameCase(current.mode, snap.mode))
                if let len = Self.length(current.mode) {
                    // Mutate keeps the generator's own length; randomise sets it to S.
                    #expect(len == (kind == .mutate ? previousLen : Self.S))
                }
                #expect((0..<Self.S).contains(current.offset))
                if case .manual = current.mode {
                    #expect(current.steps.count == Self.S)
                    #expect(current.steps.contains(true))
                    #expect(current.offset == 0)
                }
            }
        }
    }

    @Test("randomise respects each generator's musical bounds")
    func randomiseBounds() {
        var rng = SplitMix64(seed: 12)
        for snap in Self.snapshots(Self.S) {
            for _ in 0..<200 {
                let out = PatternRandomiser.randomise(snap, stepCount: Self.S, using: &rng)
                switch out.mode {
                case .euclidean(let g): #expect((1...(Self.S - 1)).contains(g.k))
                case .aksak(let g):
                    #expect(g.groups.reduce(0, +) == Self.S)
                    #expect(g.groups.allSatisfy { $0 == 2 || $0 == 3 })
                case .polyrhythm(let g):
                    #expect(g.n1 == Self.S)
                    #expect((3...(Self.S - 1)).contains(g.n2))
                    #expect((1...(g.n1 - 1)).contains(g.k1) && (1...(g.n2 - 1)).contains(g.k2))
                case .phase(let g):
                    #expect(g.source.contains(true))
                    #expect((0..<Self.S).contains(g.offset))
                case .golomb(let g): #expect((4...8).contains(g.order))
                case .drunk(let g): #expect((0.2...0.7).contains(g.density))
                case .fibonacci(let g):
                    #expect(g.begin < g.end)
                    #expect(PatternRandomiser.fibonacciPool.contains(g.begin) && PatternRandomiser.fibonacciPool.contains(g.end))
                case .cellular(let g): #expect(PatternRandomiser.cellularRules.contains(g.rule))
                case .manual:
                    let hits = out.steps.filter { $0 }.count
                    #expect(hits >= 1 && hits <= Self.S)
                }
            }
        }
    }

    @Test("mutate makes small moves")
    func mutateSmall() {
        var rng = SplitMix64(seed: 13)
        for snap in Self.snapshots(Self.S) {
            for _ in 0..<200 {
                let out = PatternRandomiser.mutate(snap, stepCount: Self.S, using: &rng)
                switch (snap.mode, out.mode) {
                case (.euclidean(let a), .euclidean(let b)):
                    #expect(abs(a.k - b.k) <= 1)
                case (.golomb(let a), .golomb(let b)):
                    #expect(abs(a.order - b.order) <= 1 && (4...8).contains(b.order))
                case (.drunk(let a), .drunk(let b)):
                    #expect(abs(a.density - b.density) <= 0.1 + 1e-6 && (0.05...0.95).contains(b.density))
                case (.cellular, .cellular(let b)):
                    #expect([22, 45].contains(b.rule))   // neighbours of 30 in the curated list
                case (.aksak(let a), .aksak(let b)):
                    #expect(a.groups.sorted() == b.groups.sorted())
                case (.manual, .manual):
                    let flips = zip(snap.steps, out.steps).filter { $0 != $1 }.count
                    #expect((0...3).contains(flips))   // 0 only if the keep-one-hit rule re-set a flipped step
                    #expect(out.steps.contains(true))
                default: break
                }
            }
        }
    }

    @Test("Euclidean mutate keeps the generator's own N")
    func euclideanMutateKeepsN() {
        var rng = SplitMix64(seed: 15)
        let row = (0..<16).map { $0 % 4 == 0 }
        var current = PatternSnapshot(mode: .euclidean(EuclideanGenerator(k: 3, n: 8)),
                                      offset: 0, steps: row, manualSteps: row)
        for _ in 0..<200 {
            current = PatternRandomiser.roll(.mutate, current, stepCount: 16, using: &rng)
            guard case .euclidean(let g) = current.mode else { Issue.record("mode changed"); return }
            #expect(g.n == 8)
            #expect((1...7).contains(g.k))
        }
    }

    @Test("tiny patterns never trap", arguments: [1, 2, 3])
    func tinyPatternsNeverTrap(S: Int) {
        var rng = SplitMix64(seed: 14)
        for snap in Self.snapshots(S) {
            for kind in [RollKind.randomise, .mutate] {
                var current = snap
                for _ in 0..<50 {
                    current = PatternRandomiser.roll(kind, current, stepCount: S, using: &rng)
                    if let len = Self.length(current.mode) { #expect(len == S) }
                }
            }
        }
    }
}
