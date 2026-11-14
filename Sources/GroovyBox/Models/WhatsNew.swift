import Foundation
import Observation

// Pure selection logic for the What's New window: which release-note entries to show,
// given the running build, the last build the window was shown for, and the notes.

struct WhatsNewSection: Equatable, Sendable {
    let heading: String
    let items: [String]
}

struct WhatsNewGroup: Equatable, Sendable {
    /// e.g. "0.8.0 (4) – 2026-10-31"
    let title: String
    /// New, then Changed; empty ones omitted.
    let sections: [WhatsNewSection]
}

struct WhatsNewSelection: Equatable, Sendable {
    /// Newest first.
    let entries: [ReleaseNoteEntry]
    let since: BuildID?
    /// Set when this is a whole minor series (Help, "Show all"), e.g. "0.9".
    var series: String? = nil

    var headline: String {
        guard let first = entries.first else { return "No release notes in this build." }
        if let series, entries.count > 1 {
            return "\(first.build.isBeta ? "Beta" : "Version") \(series) \u{2013} \(entries.count) builds"
        }
        let label = "\(first.build.isBeta ? "Beta" : "Version") \(first.build.versionString) (build \(first.build.build))"
        if entries.count > 1, let since {
            return "\(label) \u{2013} \(entries.count) builds since \(since)"
        }
        return "\(label) \u{2013} \(first.date)"
    }

    var groups: [WhatsNewGroup] {
        entries.map { entry in
            var sections: [WhatsNewSection] = []
            if !entry.new.isEmpty { sections.append(WhatsNewSection(heading: "New", items: entry.new)) }
            if !entry.changed.isEmpty { sections.append(WhatsNewSection(heading: "Changed", items: entry.changed)) }
            return WhatsNewGroup(title: "\(entry.build) \u{2013} \(entry.date)", sections: sections)
        }
    }

    var showsGroupTitles: Bool { entries.count > 1 }

    /// Known issues of the newest entry only.
    var knownIssues: WhatsNewSection? {
        guard let first = entries.first, !first.knownIssues.isEmpty else { return nil }
        return WhatsNewSection(heading: "Known issues", items: first.knownIssues)
    }

    /// Planned work of the newest entry only.
    var comingNext: WhatsNewSection? {
        guard let first = entries.first, !first.comingNext.isEmpty else { return nil }
        return WhatsNewSection(heading: "Coming next", items: first.comingNext)
    }
}

enum WhatsNewLaunchDecision: Equatable {
    case none
    case show(WhatsNewSelection, record: BuildID)
}

enum WhatsNew {
    static func launchDecision(
        current: BuildID?, lastShown: BuildID?, notes: [ReleaseNoteEntry]
    ) -> WhatsNewLaunchDecision {
        guard let current, notes.contains(where: { $0.build == current }) else { return .none }
        guard let lastShown else {
            let entries = notes.filter { $0.build == current }
            return .show(WhatsNewSelection(entries: entries, since: nil), record: current)
        }
        guard lastShown < current else { return .none }
        let entries = notes
            .filter { lastShown < $0.build && $0.build <= current }
            .sorted { $0.build > $1.build }
        return .show(WhatsNewSelection(entries: entries, since: lastShown), record: current)
    }

    /// Help > What's New, and the launch window's "Show all": every entry of
    /// the current build's minor version (0.9.0, 0.9.1, 0.9.2 ...) up to the
    /// current build, newest first. Without an entry for the current build,
    /// the newest entry's series.
    static func helpSelection(current: BuildID?, notes: [ReleaseNoteEntry]) -> WhatsNewSelection {
        let reference: BuildID
        if let current, notes.contains(where: { $0.build == current }) {
            reference = current
        } else if let first = notes.max(by: { $0.build < $1.build }) {
            reference = first.build
        } else {
            return WhatsNewSelection(entries: [], since: nil)
        }
        let entries = notes
            .filter { $0.build.minorSeries == reference.minorSeries && $0.build <= reference }
            .sorted { $0.build > $1.build }
        return WhatsNewSelection(entries: entries, since: nil, series: reference.minorSeriesString)
    }

    /// The launch window offers "Show all of 0.9" only when the builds it
    /// opened on are a strict subset of the current series. A launch that
    /// spans minor versions (0.8.x to 0.9.2) already shows more than it.
    static func expandedSelection(launch: WhatsNewSelection, current: BuildID?,
                                  notes: [ReleaseNoteEntry]) -> WhatsNewSelection? {
        let all = helpSelection(current: current, notes: notes)
        let seriesBuilds = Set(all.entries.map(\.build))
        let launchBuilds = Set(launch.entries.map(\.build))
        guard launchBuilds.isStrictSubset(of: seriesBuilds) else { return nil }
        return all
    }

    /// "Show all of 0.9".
    static func showAllTitle(series: String) -> String { "Show all of \(series)" }
}

// MARK: Store and presenter

/// Where the last build the window was shown for is remembered.
protocol WhatsNewStore: AnyObject {
    var lastShown: BuildID? { get set }
}

final class UserDefaultsWhatsNewStore: WhatsNewStore {
    static let key = "com.tonefreak.groovybox.whatsNew.lastShownBuild"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    var lastShown: BuildID? {
        get {
            guard let string = defaults.string(forKey: Self.key) else { return nil }
            return BuildID(storageString: string)
        }
        set {
            if let newValue {
                defaults.set(newValue.description, forKey: Self.key)
            } else {
                defaults.removeObject(forKey: Self.key)
            }
        }
    }
}

@MainActor @Observable
final class WhatsNewPresenter {
    /// The only place the feature reads `Bundle.main` and `UserDefaults.standard`.
    static let shared = WhatsNewPresenter(
        store: UserDefaultsWhatsNewStore(defaults: .standard),
        current: BuildID.current(infoDictionary: Bundle.main.infoDictionary),
        notes: ReleaseNotes.all)

    @ObservationIgnored private let store: any WhatsNewStore
    @ObservationIgnored private let current: BuildID?
    @ObservationIgnored private let notes: [ReleaseNoteEntry]
    @ObservationIgnored private var didLaunchCheck = false

    private(set) var selection: WhatsNewSelection
    /// The whole series behind the launch window's "Show all" button; nil
    /// hides the button.
    private(set) var expanded: WhatsNewSelection?

    init(store: any WhatsNewStore, current: BuildID?, notes: [ReleaseNoteEntry]) {
        self.store = store
        self.current = current
        self.notes = notes
        self.selection = WhatsNew.helpSelection(current: current, notes: notes)
    }

    /// Runs the launch decision once per instance. Returns true when the window should open.
    func launchCheck() -> Bool {
        guard !didLaunchCheck else { return false }
        didLaunchCheck = true
        let decision = WhatsNew.launchDecision(current: current, lastShown: store.lastShown, notes: notes)
        guard case .show(let shown, let record) = decision else { return false }
        selection = shown
        expanded = WhatsNew.expandedSelection(launch: shown, current: current, notes: notes)
        store.lastShown = record
        return true
    }

    /// Help > What's New: the whole minor series. Never writes the store.
    func showFromHelp() {
        selection = WhatsNew.helpSelection(current: current, notes: notes)
        expanded = nil
    }

    /// The launch window's "Show all of 0.9": the Help view.
    func showAll() {
        guard let expanded else { return }
        selection = expanded
        self.expanded = nil
    }
}
