import Foundation

/// One track's sound: synth engine, its params, and the track FX chain.
/// Saved as `.groovysound` JSON in the sound library (`SoundLibrary`).
/// Deliberately excludes mix (gain / pan / spread / drift), pattern,
/// notes, colour and display name -- loading a sound must not change
/// the target track's groove or balance.
struct SoundPreset: Codable, Equatable {
    var version: Int = 1
    /// Display name shown in the Sound menu. The file name is derived
    /// from it but is not the source of truth.
    var name: String
    /// `SynthEngine.name` of the engine that made this sound.
    var engineName: String
    var synthParams: [String: Double]
    var fx: TrackFXUIState

    static let fileExtension = "groovysound"

    init(version: Int = 1, name: String, engineName: String,
         synthParams: [String: Double], fx: TrackFXUIState) {
        self.version = version
        self.name = name
        self.engineName = engineName
        self.synthParams = synthParams
        self.fx = fx
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        name = try c.decode(String.self, forKey: .name)
        engineName = try c.decode(String.self, forKey: .engineName)
        synthParams = try c.decode([String: Double].self, forKey: .synthParams)
        fx = try c.decode(TrackFXUIState.self, forKey: .fx)
    }

    /// Capture the current sound of `track`.
    @MainActor
    static func from(patternView: PatternView, track: String, name: String) -> SoundPreset {
        SoundPreset(
            name: name,
            engineName: patternView.engineName(for: track),
            synthParams: patternView.params[track] ?? [:],
            fx: patternView.trackFX(track)
        )
    }

    /// Pretty-printed JSON, same settings as `GroovyPreset.encode()`.
    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(from data: Data) throws -> SoundPreset {
        try JSONDecoder().decode(SoundPreset.self, from: data)
    }
}
