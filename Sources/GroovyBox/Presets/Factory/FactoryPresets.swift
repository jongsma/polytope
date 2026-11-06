import Foundation

// Curation note.
//
// Each factory preset is the text of a .groovy file. To replace one, save
// the pattern with Save (Cmd+S), open the file in a text editor and paste
// its whole contents between the #""" markers; the name inside the file is
// the name in the menu. Init is not a file: it is File > New Pattern.
//
// The starters were made from the default kit of a fresh New Pattern, with
// manual steps and the Euclidean, Phase, Aksak and Drunk generators (and
// track lengths for the polymeter).

/// A read-only pattern preset compiled into the app: the JSON of a
/// `.groovy` file, one per `Starter<Name>.swift` file in this folder.
struct FactoryPreset: Identifiable, Sendable {
    /// Stable id (kebab case); not shown.
    let id: String
    /// The whole `.groovy` file.
    let json: String
    /// The trimmed name inside the JSON, else `id`. Worked out once, when
    /// the preset is made (the `static let`s are built on first use).
    let displayName: String

    init(id: String, json: String) {
        self.id = id
        self.json = json
        let name = (try? GroovyPreset.decode(from: Data(json.utf8)))?.name?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        displayName = name.isEmpty ? id : name
    }

    func decoded() throws -> GroovyPreset {
        try GroovyPreset.decode(from: Data(json.utf8))
    }
}

/// The factory presets in menu order (Init, which is not a file, comes
/// first in the menu).
enum FactoryPresets {
    static let all: [FactoryPreset] = [
        .fourOnTheFloor,
        .euclidGroove,
        .polymeter716,
        .breakbeat,
        .velocityAccents,
        .phaseShift,
        .aksak78,
        .drunkShuffle,
    ]

    /// The factory preset with `id`, or nil.
    static func preset(id: String) -> FactoryPreset? {
        all.first { $0.id == id }
    }
}
