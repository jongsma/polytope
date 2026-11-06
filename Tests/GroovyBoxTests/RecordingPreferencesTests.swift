import Testing
import Foundation
@testable import GroovyBox

/// Recording settings and the take folder
/// (`docs/plans/2026-11-04-live-recording-plan.md` Task 4).
@Suite("Recording preferences")
@MainActor
struct RecordingPreferencesTests {

    static func tempFolder(_ name: String = "RecordingPreferencesTests") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func suiteName() -> String { "RecordingPreferencesTests-\(UUID().uuidString)" }

    @Test("recording settings persist")
    func recordingSettingsPersist() throws {
        let suite = Self.suiteName()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = Preferences.makeForTesting(suiteName: suite)
        #expect(prefs.recordingFolderBookmark == nil)
        #expect(prefs.recordingNamePrefix == "Polytope")
        #expect(prefs.recordingDateFormat == .dashed)
        #expect(prefs.recordingIncludesPresetName == true)
        #expect(prefs.recordingFormat == .wav)

        let bookmark = Data([9, 8, 7])
        prefs.recordingNamePrefix = "Jam"
        prefs.recordingDateFormat = .compact
        prefs.recordingIncludesPresetName = false
        prefs.recordingFormat = .aiff
        prefs.recordingFolderBookmark = bookmark

        let again = Preferences.makeForTesting(seededDefaults: UserDefaults(suiteName: suite)!)
        #expect(again.recordingNamePrefix == "Jam")
        #expect(again.recordingDateFormat == .compact)
        #expect(again.recordingIncludesPresetName == false)
        #expect(again.recordingFormat == .aiff)
        #expect(again.recordingFolderBookmark == bookmark)
    }

    @Test("an empty prefix survives")
    func emptyPrefixSurvives() {
        let suite = Self.suiteName()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = Preferences.makeForTesting(suiteName: suite)
        prefs.recordingNamePrefix = ""
        let again = Preferences.makeForTesting(seededDefaults: UserDefaults(suiteName: suite)!)
        #expect(again.recordingNamePrefix == "")
    }

    @Test("no bookmark uses the default folder, created")
    func noBookmarkUsesTheDefault() throws {
        let root = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let def = root.appendingPathComponent("Music/Polytope/Recordings", isDirectory: true)
        let r = RecordingFolder.resolve(bookmark: nil, defaultFolder: def)
        #expect(r.url == def)
        #expect(!r.fellBack)
        #expect(!r.isSecurityScoped)
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: def.path, isDirectory: &isDir) && isDir.boolValue)
    }

    @Test("a chosen folder resolves")
    func chosenFolderResolves() throws {
        let root = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let chosen = root.appendingPathComponent("Chosen", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let bookmark = try RecordingFolder.makeBookmark(for: chosen)
        let r = RecordingFolder.resolve(bookmark: bookmark, defaultFolder: root.appendingPathComponent("Default"))
        #expect(r.url.resolvingSymlinksInPath().path == chosen.resolvingSymlinksInPath().path)
        #expect(!r.fellBack)
        #expect(r.isSecurityScoped)
    }

    @Test("a trashed, deleted or broken folder falls back to the default")
    func trashedOrDeletedFolderFallsBack() throws {
        let root = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let def = root.appendingPathComponent("Default", isDirectory: true)

        let gone = root.appendingPathComponent("Gone", isDirectory: true)
        try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        let goneBookmark = try RecordingFolder.makeBookmark(for: gone)
        try FileManager.default.removeItem(at: gone)
        let r1 = RecordingFolder.resolve(bookmark: goneBookmark, defaultFolder: def)
        #expect(r1.url == def && r1.fellBack && !r1.isSecurityScoped)
        #expect(!FileManager.default.fileExists(atPath: gone.path), "a deleted folder is not recreated")

        let trashed = root.appendingPathComponent(".Trash/Takes", isDirectory: true)
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        let r2 = RecordingFolder.resolve(bookmark: try RecordingFolder.makeBookmark(for: trashed),
                                         defaultFolder: def)
        #expect(r2.url == def && r2.fellBack)

        let r3 = RecordingFolder.resolve(bookmark: Data([1, 2, 3]), defaultFolder: def)
        #expect(r3.url == def && r3.fellBack)
        #expect(FileManager.default.fileExists(atPath: def.path))
    }

    @Test("a stale bookmark is refreshed and stored")
    func staleBookmarkIsRefreshed() throws {
        let root = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let chosen = root.appendingPathComponent("Chosen", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let def = root.appendingPathComponent("Default", isDirectory: true)

        let stale = RecordingFolder.resolve(bookmark: Data([4, 5, 6]), defaultFolder: def,
                                            resolver: { _ in (chosen, true) })
        let refreshed = try #require(stale.refreshedBookmark)
        #expect(!stale.fellBack)
        let back = try RecordingFolder.resolveBookmark(refreshed)
        #expect(back.url.resolvingSymlinksInPath().path == chosen.resolvingSymlinksInPath().path)

        let fresh = RecordingFolder.resolve(bookmark: Data([4, 5, 6]), defaultFolder: def,
                                            resolver: { _ in (chosen, false) })
        #expect(fresh.refreshedBookmark == nil)

        // Through Preferences: a stale bookmark is replaced by the
        // refreshed one; a fresh one is left untouched.
        let suite = Self.suiteName()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = Preferences.makeForTesting(suiteName: suite)
        let original = Data([4, 5, 6])
        prefs.recordingFolderBookmark = original
        let unchanged = prefs.takeSettings(defaultFolder: def, resolver: { _ in (chosen, false) })
        #expect(!unchanged.fellBack && unchanged.isSecurityScoped)
        #expect(prefs.recordingFolderBookmark == original)

        let settings = prefs.takeSettings(defaultFolder: def, resolver: { _ in (chosen, true) })
        #expect(settings.folder == chosen)
        let stored = try #require(prefs.recordingFolderBookmark)
        #expect(stored != original, "the refreshed bookmark is stored")
        #expect(try RecordingFolder.resolveBookmark(stored).url.resolvingSymlinksInPath().path
            == chosen.resolvingSymlinksInPath().path)
    }

    @Test("the folder label resolves once, stores a refreshed bookmark and notes a fallback")
    func folderLabelResolvesOnce() throws {
        let root = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let chosen = root.appendingPathComponent("Chosen", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let def = root.appendingPathComponent("Default", isDirectory: true)
        let suite = Self.suiteName()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = Preferences.makeForTesting(suiteName: suite)
        let original = Data([7, 8, 9])
        prefs.recordingFolderBookmark = original
        var calls = 0
        let label = prefs.recordingFolderLabel(defaultFolder: def, resolver: { _ in calls += 1; return (chosen, true) })
        #expect(calls == 1)
        #expect(label == RecordingFolder.displayPath(chosen))
        #expect(prefs.recordingFolderBookmark != original, "the refreshed bookmark is stored")
        let missing = prefs.recordingFolderLabel(defaultFolder: def,
                                                 resolver: { _ in (root.appendingPathComponent("Gone"), false) })
        #expect(missing == RecordingFolder.displayPath(def) + " (chosen folder not found)")
    }

    @Test("a take whose folder is gone goes to the default folder and says so")
    func fallbackTakeSaysSo() async throws {
        let root = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let def = root.appendingPathComponent("Default", isDirectory: true)
        let gone = root.appendingPathComponent("Gone", isDirectory: true)
        try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        let suite = Self.suiteName()
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = Preferences.makeForTesting(suiteName: suite)
        prefs.recordingFolderBookmark = try RecordingFolder.makeBookmark(for: gone)
        try FileManager.default.removeItem(at: gone)

        let tap = RecordingTap(capacityFrames: 1 << 16)
        let recorder = LiveRecorder(tap: tap, transport: LiveRecorderTests.FakeTransport(),
                                    presetName: { nil },
                                    settings: { prefs.takeSettings(defaultFolder: def) },
                                    now: { LiveRecorderTests.takeDate() }, drainInterval: .milliseconds(5))
        recorder.plainNoticeSeconds = 3600
        recorder.otherNoticeSeconds = 3600
        recorder.toggleRecord()
        recorder.waitForWriter()
        let block = RecordingTapTests.Block(frames: 512, value: 0.25)
        for _ in 0..<2 { tap.capture(block.abl, frameCount: 512) }
        recorder.toggleRecord()
        recorder.waitForWriter()

        let name = "Polytope 2026-11-04 21.30.15.wav"
        let url = def.appendingPathComponent(name)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(recorder.outcomes.last?.fellBack == true)
        await LiveRecorderTests.settle { recorder.phase != .idle }
        #expect(recorder.phase == .notice(.init(message: "Saved \(name) in Recordings (folder not found)",
                                                fileURL: url)))
    }

    @Test("the display path abbreviates the home folder")
    func displayPath() {
        let home = URL(fileURLWithPath: String(cString: getpwuid(getuid())!.pointee.pw_dir!))
        #expect(RecordingFolder.displayPath(home.appendingPathComponent("Music/Polytope/Recordings"))
            == "~/Music/Polytope/Recordings")
        #expect(RecordingFolder.displayPath(URL(fileURLWithPath: "/Volumes/X/Takes")) == "/Volumes/X/Takes")
        #expect(RecordingFolder.defaultFolder().path.hasSuffix("Music/Polytope/Recordings"))
    }
}
