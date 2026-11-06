import Foundation

/// The context-help targets: one per surface with a "?" button. The raw
/// value is the manual anchor the button opens.
enum ManualAnchor: String, CaseIterable, Sendable {
    case track, rhythm, pitch, sound, fx
    case masterBus = "master-bus"
    case mixer
    case lfoRouting = "lfo-routing"
    case export, preferences

    /// The title of the page the anchor opens, from a table built without
    /// parsing the book, so the "?" tooltip never waits on the parse.
    var chapterTitle: String {
        ManualBook.chapterTitles[rawValue] ?? rawValue
    }
}

extension ManualAnchor {
    /// The editor's single "?" follows what the editor shows: the pitch
    /// editor wins over the rhythm controls, which win over the tab (the
    /// same order as `EditorPanel`'s content). FX showing MASTER is the
    /// master bus.
    static func forEditor(tab: EditorTab, showingPitch: Bool, showingAlgorithm: Bool,
                          fxShowsMaster: Bool) -> ManualAnchor {
        if showingPitch { return .pitch }
        if showingAlgorithm { return .rhythm }
        switch tab {
        case .track: return .track
        case .sound: return .sound
        case .fx: return fxShowsMaster ? .masterBus : .fx
        }
    }
}

/// Section anchors on the Rhythm generators and Sound pages.
enum ManualAnchors {
    /// "engine-" plus the engine's name in lower case (from the engine type,
    /// never a typed string).
    static func engine(_ engine: any SynthEngine) -> String {
        "engine-" + engine.name.lowercased()
    }

    /// One anchor per rhythm mode; a new mode does not compile until it has one.
    static func rhythm(_ mode: RhythmMode) -> String {
        switch mode {
        case .manual: "rhythm-manual"
        case .euclidean: "rhythm-euclidean"
        case .aksak: "rhythm-aksak"
        case .polyrhythm: "rhythm-polyrhythm"
        case .phase: "rhythm-phase"
        case .golomb: "rhythm-golomb"
        case .drunk: "rhythm-drunk"
        case .fibonacci: "rhythm-fibonacci"
        case .cellular: "rhythm-cellular"
        }
    }

    /// The Part 2 section for an engine: "depth-engine-" plus its lower-case name.
    static func engineDepth(_ engine: any SynthEngine) -> String {
        "depth-engine-" + engine.name.lowercased()
    }

    /// The Part 2 section for a rhythm mode.
    static func rhythmDepth(_ mode: RhythmMode) -> String {
        "depth-" + rhythm(mode)
    }

    /// Delay, reverb and filter types have no Swift enum, so their Part 2
    /// anchors are listed here, in menu order.
    static let filterDepth = ["depth-filter-svf", "depth-filter-ladder", "depth-filter-scream"]
    static let delayDepth = ["depth-delay-euclid", "depth-delay-bbd", "depth-delay-band",
                             "depth-delay-pitch", "depth-delay-wguide"]
    static let reverbDepth = ["depth-reverb-fdn", "depth-reverb-spring", "depth-reverb-diff",
                              "depth-reverb-grain", "depth-reverb-plate", "depth-reverb-modal"]
    /// Master-bus stages in signal-flow order. The BUS stage is `console`
    /// because `depth-master-bus` is the page id.
    static let masterDepth = ["depth-master-comp", "depth-master-tape", "depth-master-sat",
                              "depth-master-valve", "depth-master-console", "depth-master-limiter"]
    /// The Part 2 effect chapters (page ids).
    static let depthChapters = ["depth-filters", "depth-delays", "depth-reverbs", "depth-master-bus"]
}
