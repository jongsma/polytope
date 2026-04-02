import Foundation

@Observable
final class Pattern: @unchecked Sendable {
    var steps: [String: [Bool]]
    var velocities: [String: [Double]]
    var bassNotes: [String]
    var params: [String: [String: Double]]
    var paramRanges: [String: [String: ClosedRange<Double>]]
    var reverb: [String: Double]
    var delay: [String: Double]
    var gains: [String: Double]
    var revSteps: [String: [Double]]
    var dlySteps: [String: [Double]]
    var grooveOffsets: [Double]
    var bpm: Double
    var groove: String

    init() {
        let n = Const.steps
        steps = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, [Bool](repeating: false, count: n)) })
        velocities = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, [Double](repeating: 1.0, count: n)) })
        bassNotes = [String](repeating: "C2", count: n)
        params = [:]          // populated from Python defaults via AudioBridge
        paramRanges = [:]     // populated from Python PARAM_RANGES via AudioBridge
        reverb = [:]
        delay = [:]
        gains = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, 1.0) })
        revSteps = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, [Double](repeating: 0.12, count: n)) })
        dlySteps = Dictionary(uniqueKeysWithValues:
            Const.tracks.map { ($0, [Double](repeating: 0.0, count: n)) })
        grooveOffsets = Const.grooveStyles["Swing 65%"] ?? Array(repeating: 0.0, count: n)
        bpm = 120.0
        groove = "Swing 65%"
    }

    func toggleStep(track: String, step: Int) {
        steps[track]?[step].toggle()
    }

    func setGroove(_ name: String) {
        groove = name
        grooveOffsets = Const.grooveStyles[name] ?? Array(repeating: 0.0, count: Const.steps)
    }
}
