import Testing
import Foundation
@testable import GroovyBox

@Suite("What's New")
@MainActor
struct WhatsNewTests {

    private func id(_ v: [Int], _ b: Int) -> BuildID { BuildID(version: v, build: b) }

    @Test func parsesBundleStrings() {
        #expect(BuildID.parse(version: "0.8.0", build: "4") == id([0, 8, 0], 4))
        #expect(BuildID.parse(version: nil, build: "4") == nil)
        #expect(BuildID.parse(version: "0.8.0", build: nil) == nil)
        #expect(BuildID.parse(version: "", build: "4") == nil)
        #expect(BuildID.parse(version: "0.8.0b", build: "4") == nil)
        #expect(BuildID.parse(version: "0.8.0", build: "4.1") == nil)
    }

    @Test func currentReadsInfoDictionary() {
        let info: [String: Any] = ["CFBundleShortVersionString": "0.8.0", "CFBundleVersion": "4"]
        #expect(BuildID.current(infoDictionary: info) == id([0, 8, 0], 4))
        #expect(BuildID.current(infoDictionary: nil) == nil)
        #expect(BuildID.current(infoDictionary: [:]) == nil)
    }

    @Test func ordersByVersionThenBuild() {
        #expect(id([0, 8, 0], 3) < id([0, 8, 0], 4))
        #expect(id([0, 8, 0], 10) > id([0, 8, 0], 9))
        #expect(id([0, 10, 0], 1) > id([0, 9, 0], 5))
    }

    @Test func marketingBumpIsNewer() {
        #expect(id([0, 9, 0], 1) > id([0, 8, 0], 4))
    }

    @Test func trailingZerosAreEqual() {
        let a = id([0, 8], 4)
        let b = id([0, 8, 0], 4)
        #expect(a == b)
        #expect(a.hashValue == b.hashValue)
    }

    @Test func storageRoundTrip() {
        let parsed = BuildID(storageString: "0.8.0 (4)")
        #expect(parsed == id([0, 8, 0], 4))
        #expect(parsed?.description == "0.8.0 (4)")
        #expect(BuildID(storageString: "") == nil)
        #expect(BuildID(storageString: "0.8.0") == nil)
        #expect(BuildID(storageString: "0.8.0 (x)") == nil)
        #expect(BuildID(storageString: "garbage") == nil)
    }

    // MARK: Selection logic

    private func entry(_ v: [Int], _ b: Int, date: String = "2026-10-31",
                       new: [String]? = nil, issues: [String]? = nil) -> ReleaseNoteEntry {
        ReleaseNoteEntry(
            build: id(v, b), date: date,
            new: new ?? ["new \(b)"], changed: ["changed \(b)"],
            knownIssues: issues ?? ["issue \(b)"])
    }

    private var fixture: [ReleaseNoteEntry] {
        [entry([0, 9, 0], 1), entry([0, 8, 0], 7), entry([0, 8, 0], 5), entry([0, 8, 0], 4)]
    }

    private func shown(_ d: WhatsNewLaunchDecision) -> (WhatsNewSelection, BuildID)? {
        if case .show(let s, let r) = d { return (s, r) }
        return nil
    }

    @Test func firstLaunchShowsCurrentOnly() throws {
        let d = WhatsNew.launchDecision(current: id([0, 8, 0], 7), lastShown: nil, notes: fixture)
        let (sel, rec) = try #require(shown(d))
        #expect(sel.entries.map(\.build) == [id([0, 8, 0], 7)])
        #expect(sel.since == nil)
        #expect(rec == id([0, 8, 0], 7))
    }

    @Test func sameBuildShowsNothing() {
        let d = WhatsNew.launchDecision(current: id([0, 8, 0], 7), lastShown: id([0, 8, 0], 7), notes: fixture)
        #expect(d == .none)
    }

    @Test func skippedBuildsAreCumulative() throws {
        let d = WhatsNew.launchDecision(current: id([0, 8, 0], 7), lastShown: id([0, 8, 0], 4), notes: fixture)
        let (sel, rec) = try #require(shown(d))
        #expect(sel.entries.map(\.build) == [id([0, 8, 0], 7), id([0, 8, 0], 5)])
        #expect(sel.headline == "Beta 0.8.0 (build 7) \u{2013} 2 builds since 0.8.0 (4)")
        #expect(sel.knownIssues?.items == ["issue 7"])
        #expect(rec == id([0, 8, 0], 7))
    }

    @Test func rangeCountsEntriesNotNumbers() throws {
        let d = WhatsNew.launchDecision(current: id([0, 8, 0], 5), lastShown: id([0, 8, 0], 3), notes: fixture)
        let (sel, _) = try #require(shown(d))
        #expect(sel.entries.map(\.build) == [id([0, 8, 0], 5), id([0, 8, 0], 4)])
        #expect(sel.headline == "Beta 0.8.0 (build 5) \u{2013} 2 builds since 0.8.0 (3)")

        let d2 = WhatsNew.launchDecision(current: id([0, 8, 0], 7), lastShown: id([0, 8, 0], 5), notes: fixture)
        let (sel2, _) = try #require(shown(d2))
        #expect(sel2.entries.count == 1)
        #expect(sel2.headline == "Beta 0.8.0 (build 7) \u{2013} 2026-10-31")
    }

    @Test func buildWithoutEntryShowsNothing() {
        let d = WhatsNew.launchDecision(current: id([0, 8, 0], 6), lastShown: id([0, 8, 0], 4), notes: fixture)
        #expect(d == .none)
    }

    @Test func unknownBuildShowsNothing() {
        #expect(WhatsNew.launchDecision(current: nil, lastShown: nil, notes: fixture) == .none)
        #expect(WhatsNew.launchDecision(current: nil, lastShown: id([0, 8, 0], 4), notes: fixture) == .none)
    }

    @Test func downgradeShowsNothing() {
        let d = WhatsNew.launchDecision(current: id([0, 8, 0], 7), lastShown: id([0, 9, 0], 1), notes: fixture)
        #expect(d == .none)
    }

    @Test func marketingBumpShowsAcrossVersions() throws {
        let d = WhatsNew.launchDecision(current: id([0, 9, 0], 1), lastShown: id([0, 8, 0], 5), notes: fixture)
        let (sel, rec) = try #require(shown(d))
        #expect(sel.entries.map(\.build) == [id([0, 9, 0], 1), id([0, 8, 0], 7)])
        #expect(rec == id([0, 9, 0], 1))
    }

    @Test func helpShowsTheMinorSeriesUpToCurrent() {
        #expect(WhatsNew.helpSelection(current: id([0, 8, 0], 5), notes: fixture).entries.map(\.build)
                == [id([0, 8, 0], 5), id([0, 8, 0], 4)])
        #expect(WhatsNew.helpSelection(current: id([0, 8, 0], 6), notes: fixture).entries.map(\.build) == [id([0, 9, 0], 1)])
        #expect(WhatsNew.helpSelection(current: nil, notes: fixture).entries.map(\.build) == [id([0, 9, 0], 1)])
        let empty = WhatsNew.helpSelection(current: nil, notes: [])
        #expect(empty.entries.isEmpty)
        #expect(empty.since == nil)
        #expect(empty.headline == "No release notes in this build.")
    }

    @Test func emptySectionsOmitted() {
        let sel = WhatsNewSelection(entries: [entry([0, 8, 0], 7, new: [], issues: [])], since: nil)
        #expect(sel.groups.count == 1)
        #expect(sel.groups[0].sections.map(\.heading) == ["Changed"])
        #expect(sel.knownIssues == nil)
        let full = WhatsNewSelection(entries: [entry([0, 8, 0], 7)], since: nil)
        #expect(full.groups[0].sections.map(\.heading) == ["New", "Changed"])
        #expect(full.knownIssues?.heading == "Known issues")
        #expect(full.comingNext == nil)
    }

    @Test func headlineSaysBetaBeforeOneZero() {
        let beta = WhatsNewSelection(entries: [entry([0, 9, 0], 4, date: "2026-11-06")], since: nil)
        #expect(beta.headline == "Beta 0.9.0 (build 4) \u{2013} 2026-11-06")
        let release = WhatsNewSelection(entries: [entry([1, 0, 0], 5, date: "2027-01-01")], since: nil)
        #expect(release.headline == "Version 1.0.0 (build 5) \u{2013} 2027-01-01")
    }

    @Test func comingNextShowsNewestEntryOnly() {
        var newest = entry([0, 9, 0], 1)
        newest.comingNext = ["plan 1"]
        var older = entry([0, 8, 0], 7)
        older.comingNext = ["old plan"]
        let sel = WhatsNewSelection(entries: [newest, older], since: nil)
        #expect(sel.comingNext?.heading == "Coming next")
        #expect(sel.comingNext?.items == ["plan 1"])
        older.comingNext = []
        newest.comingNext = []
        let none = WhatsNewSelection(entries: [newest, older], since: nil)
        #expect(none.comingNext == nil)
    }

    @Test func singleBuildHeadline() {
        let one = WhatsNewSelection(entries: [entry([0, 8, 0], 7)], since: nil)
        #expect(one.headline == "Beta 0.8.0 (build 7) \u{2013} 2026-10-31")
        #expect(one.showsGroupTitles == false)
        #expect(one.groups[0].title == "0.8.0 (7) \u{2013} 2026-10-31")
        let two = WhatsNewSelection(entries: [entry([0, 8, 0], 7), entry([0, 8, 0], 5)], since: nil)
        #expect(two.showsGroupTitles == true)
    }

    // MARK: Whole minor series (0.9.2)

    private var series09: [ReleaseNoteEntry] {
        [entry([0, 9, 2], 6, date: "2026-11-10"), entry([0, 9, 1], 5, date: "2026-11-06"),
         entry([0, 9, 0], 4, date: "2026-11-06"), entry([0, 8, 0], 3)]
    }

    @Test func helpShowsEveryBuildOfTheMinorNewestFirst() {
        let sel = WhatsNew.helpSelection(current: id([0, 9, 2], 6), notes: series09)
        #expect(sel.entries.map(\.build) == [id([0, 9, 2], 6), id([0, 9, 1], 5), id([0, 9, 0], 4)])
        #expect(sel.series == "0.9")
        #expect(sel.headline == "Beta 0.9 \u{2013} 3 builds")
        #expect(sel.showsGroupTitles)
        #expect(sel.groups.map(\.title) == ["0.9.2 (6) \u{2013} 2026-11-10", "0.9.1 (5) \u{2013} 2026-11-06",
                                            "0.9.0 (4) \u{2013} 2026-11-06"])
    }

    @Test func helpLeavesOutOtherMinorVersions() {
        let sel = WhatsNew.helpSelection(current: id([0, 9, 2], 6), notes: series09)
        #expect(!sel.entries.contains { $0.build == id([0, 8, 0], 3) })
        let older = WhatsNew.helpSelection(current: id([0, 8, 0], 3), notes: series09)
        #expect(older.entries.map(\.build) == [id([0, 8, 0], 3)])
        #expect(older.headline == "Beta 0.8.0 (build 3) \u{2013} 2026-10-31")
    }

    @Test func seriesKnownIssuesAndComingNextFromNewestOnly() {
        var notes = series09
        notes[0].comingNext = ["next 6"]
        notes[1].comingNext = ["next 5"]
        let sel = WhatsNew.helpSelection(current: id([0, 9, 2], 6), notes: notes)
        #expect(sel.knownIssues?.items == ["issue 6"])
        #expect(sel.comingNext?.items == ["next 6"])
    }

    @Test func launchShowsOnlyUnseenBuilds() throws {
        let d = WhatsNew.launchDecision(current: id([0, 9, 2], 6), lastShown: id([0, 9, 1], 5), notes: series09)
        let (sel, _) = try #require(shown(d))
        #expect(sel.entries.map(\.build) == [id([0, 9, 2], 6)])
    }

    @Test func expandedEqualsHelp() throws {
        let d = WhatsNew.launchDecision(current: id([0, 9, 2], 6), lastShown: id([0, 9, 1], 5), notes: series09)
        let (sel, _) = try #require(shown(d))
        let expanded = try #require(WhatsNew.expandedSelection(launch: sel, current: id([0, 9, 2], 6),
                                                               notes: series09))
        #expect(expanded == WhatsNew.helpSelection(current: id([0, 9, 2], 6), notes: series09))
        #expect(WhatsNew.showAllTitle(series: "0.9") == "Show all of 0.9")
    }

    @Test func noExpandWhenLaunchAlreadyShowsAll() throws {
        let d = WhatsNew.launchDecision(current: id([0, 9, 2], 6), lastShown: id([0, 8, 0], 3), notes: series09)
        let (sel, _) = try #require(shown(d))
        #expect(sel.entries.count == 3)
        #expect(WhatsNew.expandedSelection(launch: sel, current: id([0, 9, 2], 6), notes: series09) == nil)
        let single = [entry([0, 9, 0], 4)]
        let first = WhatsNewSelection(entries: single, since: nil)
        #expect(WhatsNew.expandedSelection(launch: first, current: id([0, 9, 0], 4), notes: single) == nil)
    }

    @Test func noExpandWhenLaunchSpansMinorVersions() throws {
        // Last saw 0.8.0 (3): the launch already lists 0.9.2, 0.9.1 and an 0.8
        // build, more than "Show all of 0.9" would (the old rule offered it).
        let notes = [entry([0, 9, 2], 6), entry([0, 9, 1], 5), entry([0, 8, 0], 4), entry([0, 8, 0], 3)]
        let d = WhatsNew.launchDecision(current: id([0, 9, 2], 6), lastShown: id([0, 8, 0], 3), notes: notes)
        let (sel, _) = try #require(shown(d))
        #expect(sel.entries.map(\.build) == [id([0, 9, 2], 6), id([0, 9, 1], 5), id([0, 8, 0], 4)])
        #expect(WhatsNew.expandedSelection(launch: sel, current: id([0, 9, 2], 6), notes: notes) == nil)
    }

    @Test func minorSeriesPadsShortVersions() {
        #expect(id([1], 1).minorSeriesString == "1.0")
        #expect(id([0, 9, 2], 6).minorSeries == [0, 9])
    }
}

// MARK: Store and presenter

final class MemoryStore: WhatsNewStore {
    var lastShown: BuildID?
    init(_ lastShown: BuildID? = nil) { self.lastShown = lastShown }
}

@Suite("What's New presenter")
@MainActor
struct WhatsNewPresenterTests {

    private func id(_ v: [Int], _ b: Int) -> BuildID { BuildID(version: v, build: b) }

    private func entry(_ v: [Int], _ b: Int) -> ReleaseNoteEntry {
        ReleaseNoteEntry(build: id(v, b), date: "2026-10-31",
                         new: ["new \(b)"], changed: ["changed \(b)"], knownIssues: [])
    }

    private var fixture: [ReleaseNoteEntry] {
        [entry([0, 9, 0], 1), entry([0, 8, 0], 7), entry([0, 8, 0], 5), entry([0, 8, 0], 4)]
    }

    private func freshDefaults() -> UserDefaults {
        let d = UserDefaults(suiteName: "WhatsNewTests.store")!
        d.removePersistentDomain(forName: "WhatsNewTests.store")
        return d
    }

    @Test func storeRoundTrips() {
        let defaults = freshDefaults()
        let store = UserDefaultsWhatsNewStore(defaults: defaults)
        #expect(store.lastShown == nil)
        store.lastShown = id([0, 8, 0], 4)
        #expect(defaults.string(forKey: UserDefaultsWhatsNewStore.key) == "0.8.0 (4)")
        #expect(UserDefaultsWhatsNewStore(defaults: defaults).lastShown == id([0, 8, 0], 4))
        #expect(UserDefaultsWhatsNewStore(defaults: freshDefaults()).lastShown == nil)
    }

    @Test func storeReadsGarbageAsNil() {
        for garbage in ["garbage", 42] as [Any] {
            let defaults = freshDefaults()
            defaults.set(garbage, forKey: UserDefaultsWhatsNewStore.key)
            let store = UserDefaultsWhatsNewStore(defaults: defaults)
            #expect(store.lastShown == nil)
            let presenter = WhatsNewPresenter(store: store, current: id([0, 8, 0], 7), notes: fixture)
            #expect(presenter.launchCheck() == true)
            #expect(presenter.selection.entries.map(\.build) == [id([0, 8, 0], 7)])
            #expect(store.lastShown == id([0, 8, 0], 7))
        }
    }

    @Test func launchCheckRecordsAndShows() {
        let store = MemoryStore(id([0, 8, 0], 4))
        let p = WhatsNewPresenter(store: store, current: id([0, 8, 0], 7), notes: fixture)
        #expect(p.launchCheck() == true)
        #expect(p.selection.entries.map(\.build) == [id([0, 8, 0], 7), id([0, 8, 0], 5)])
        #expect(store.lastShown == id([0, 8, 0], 7))
    }

    @Test func launchCheckRunsOnce() {
        let store = MemoryStore(id([0, 8, 0], 4))
        let p = WhatsNewPresenter(store: store, current: id([0, 8, 0], 7), notes: fixture)
        #expect(p.launchCheck() == true)
        store.lastShown = nil
        #expect(p.launchCheck() == false)
        #expect(store.lastShown == nil)
    }

    @Test func relaunchSameBuildIsQuiet() {
        let store = MemoryStore(id([0, 8, 0], 4))
        let first = WhatsNewPresenter(store: store, current: id([0, 8, 0], 7), notes: fixture)
        #expect(first.launchCheck() == true)
        let second = WhatsNewPresenter(store: store, current: id([0, 8, 0], 7), notes: fixture)
        #expect(second.launchCheck() == false)
        #expect(second.selection == WhatsNew.helpSelection(current: id([0, 8, 0], 7), notes: fixture))
    }

    @Test func presenterWithoutBuildDoesNothing() {
        let nilStore = MemoryStore()
        let a = WhatsNewPresenter(store: nilStore, current: nil, notes: fixture)
        #expect(a.launchCheck() == false)
        #expect(nilStore.lastShown == nil)

        let fourStore = MemoryStore(id([0, 8, 0], 4))
        let b = WhatsNewPresenter(store: fourStore, current: id([0, 8, 0], 6), notes: fixture)
        #expect(b.launchCheck() == false)
        #expect(fourStore.lastShown == id([0, 8, 0], 4))
    }

    @Test func downgradeKeepsRecord() {
        let store = MemoryStore(id([0, 9, 0], 1))
        let p = WhatsNewPresenter(store: store, current: id([0, 8, 0], 7), notes: fixture)
        #expect(p.launchCheck() == false)
        #expect(store.lastShown == id([0, 9, 0], 1))
    }

    @Test func presenterStartsWithHelpSelection() {
        let p = WhatsNewPresenter(store: MemoryStore(), current: id([0, 8, 0], 7), notes: fixture)
        #expect(p.selection == WhatsNew.helpSelection(current: id([0, 8, 0], 7), notes: fixture))
    }

    @Test func helpAfterLaunchShowsTheSeries() {
        let store = MemoryStore(id([0, 8, 0], 4))
        let p = WhatsNewPresenter(store: store, current: id([0, 8, 0], 7), notes: fixture)
        #expect(p.launchCheck() == true)
        #expect(p.selection.entries.count == 2)
        store.lastShown = id([0, 8, 0], 4)
        p.showFromHelp()
        #expect(p.selection.entries.map(\.build) == [id([0, 8, 0], 7), id([0, 8, 0], 5), id([0, 8, 0], 4)])
        #expect(p.expanded == nil)
        #expect(store.lastShown == id([0, 8, 0], 4))
    }

    @Test func launchOffersShowAllWhichMatchesHelp() {
        let store = MemoryStore(id([0, 8, 0], 5))
        let p = WhatsNewPresenter(store: store, current: id([0, 8, 0], 7), notes: fixture)
        #expect(p.launchCheck() == true)
        #expect(p.selection.entries.map(\.build) == [id([0, 8, 0], 7)])
        #expect(p.expanded?.series == "0.8")
        p.showAll()
        #expect(p.selection == WhatsNew.helpSelection(current: id([0, 8, 0], 7), notes: fixture))
        #expect(p.expanded == nil)
        #expect(store.lastShown == id([0, 8, 0], 7))
    }

    @Test func windowAndMenuNames() {
        #expect(WhatsNewWindow.sceneID == "whats-new")
        #expect(WhatsNewWindow.title == "What's New in Polytope")
        #expect(HelpCommands.menuTitle == "What's New in Polytope")
    }
}
