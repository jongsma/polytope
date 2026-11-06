import Foundation

/// Where a whole-pattern load in the PRESETS menu comes from.
enum PresetSource: Equatable {
    /// File > New Pattern.
    case initPattern
    /// A compiled-in factory preset, by `FactoryPreset.id`.
    case factory(String)
    /// A `.groovy` file in the user Presets folder.
    case user(URL)
}

/// Loads a `PresetSource` through the existing paths: Init is New Pattern,
/// a factory or user preset is File > Open of the same `.groovy` text. No
/// confirmation here; the caller asks first when there are unsaved changes.
@MainActor
enum PresetLoader {
    /// Load `source` into `engine`. nil on success; a failure leaves the
    /// session untouched.
    static func load(_ source: PresetSource, into engine: SequencerEngine,
                     preferences: Preferences) -> ExportFailure? {
        switch source {
        case .initPattern:
            engine.newPattern(preferences: preferences)
            return nil
        case .factory(let id):
            guard let factory = FactoryPresets.preset(id: id) else {
                return ExportFailure(fileName: id, reason: "No factory preset with this id.")
            }
            do {
                let preset = try factory.decoded()
                engine.openLoaded(preset, fallbackName: factory.displayName,
                                  limiterCeiling: preferences.safetyClipCeiling)
                return nil
            } catch {
                return ExportFailure(fileName: factory.displayName,
                                     reason: error.localizedDescription)
            }
        case .user(let url):
            return PresetFileIO.open(url: url, into: engine,
                                     limiterCeiling: preferences.safetyClipCeiling)
        }
    }

    /// Menu title of `source`: "Init", the factory display name, or the
    /// user preset's name (the name in the file, else its file name).
    static func title(of source: PresetSource) -> String {
        switch source {
        case .initPattern:
            return "Init"
        case .factory(let id):
            return FactoryPresets.preset(id: id)?.displayName ?? id
        case .user(let url):
            if let data = try? Data(contentsOf: url),
               let preset = try? GroovyPreset.decode(from: data) {
                let name = preset.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !name.isEmpty { return name }
            }
            return GroovyPreset.displayName(for: url)
        }
    }
}
