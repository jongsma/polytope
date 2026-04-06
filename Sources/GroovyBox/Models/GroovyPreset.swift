import Foundation

struct GroovyPreset: Codable {
    var version: Int = 1
    var bpm: Double
    var groove: String
    var stepCount: Int
    var bassNotes: [String]
    var tracks: [TrackPreset]
}

struct TrackPreset: Codable {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var gain: Float
    var muted: Bool
    var patternOffset: Int
    var panSpread: Float
    var timbreDrift: Float
    var rhythmMode: RhythmModeCodable
    var synthParams: [String: Double]
}

struct RhythmModeCodable: Codable, Equatable {
    var type: String
    var k: Int?
    var n: Int?
    var k1: Int?
    var n1: Int?
    var k2: Int?
    var n2: Int?
    var groups: [Int]?
    var source: [Bool]?
    var offset: Int?
    var order: Int?
    var density: Float?
    var rule: Int?

    init(from mode: RhythmMode) {
        switch mode {
        case .manual:
            type = "manual"
        case .euclidean(let g):
            type = "euclidean"; k = g.k; n = g.n
        case .aksak(let g):
            type = "aksak"; groups = g.groups; n = g.totalSteps
        case .polyrhythm(let g):
            type = "polyrhythm"; k1 = g.k1; n1 = g.n1; k2 = g.k2; n2 = g.n2
        case .phase(let g):
            type = "phase"; source = g.source; offset = g.offset
        case .golomb(let g):
            type = "golomb"; order = g.order; n = g.totalSteps
        case .drunk(let g):
            type = "drunk"; density = g.density; n = g.totalSteps
        case .fibonacci:
            type = "fibonacci"
        case .cellular(let g):
            type = "cellular"; rule = g.rule; n = g.totalSteps
        }
    }

    func toRhythmMode() -> RhythmMode {
        switch type {
        case "euclidean":
            return .euclidean(EuclideanGenerator(k: k ?? 3, n: n ?? 8))
        case "aksak":
            return .aksak(AksakGenerator(groups: groups ?? [3, 2, 2], totalSteps: n ?? 16))
        case "polyrhythm":
            return .polyrhythm(PolyrhythmGenerator(k1: k1 ?? 3, n1: n1 ?? 8, k2: k2 ?? 4, n2: n2 ?? 8))
        case "phase":
            return .phase(PhaseGenerator(source: source ?? [], offset: offset ?? 0))
        case "golomb":
            return .golomb(GolombGenerator(order: order ?? 5, totalSteps: n ?? 16))
        case "drunk":
            return .drunk(DrunkGenerator(density: density ?? 0.4, totalSteps: n ?? 16))
        case "fibonacci":
            return .fibonacci
        case "cellular":
            return .cellular(CellularGenerator(rule: rule ?? 90, totalSteps: n ?? 16))
        default:
            return .manual
        }
    }
}

// MARK: - Conversion helpers

extension GroovyPreset {
    /// Create a preset from the current PatternView state.
    static func from(patternView: PatternView) -> GroovyPreset {
        let pattern = patternView.pending
        return GroovyPreset(
            bpm: pattern.bpm,
            groove: pattern.groove,
            stepCount: pattern.stepCount,
            bassNotes: pattern.bassNotes,
            tracks: pattern.tracks.map { track in
                TrackPreset(
                    name: track.name,
                    steps: track.steps,
                    velocities: track.velocities,
                    gain: track.gain,
                    muted: track.muted,
                    patternOffset: track.patternOffset,
                    panSpread: track.panSpread,
                    timbreDrift: track.timbreDrift,
                    rhythmMode: RhythmModeCodable(from: track.rhythmMode),
                    synthParams: patternView.params[track.name] ?? [:]
                )
            }
        )
    }

    /// Encode to pretty-printed JSON data.
    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Decode from JSON data.
    static func decode(from data: Data) throws -> GroovyPreset {
        try JSONDecoder().decode(GroovyPreset.self, from: data)
    }
}
