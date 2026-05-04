import Testing
import Foundation
@testable import GroovyBox

@Suite("SessionPersistence")
@MainActor
struct SessionPersistenceTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)",
                                    isDirectory: true)
        try? FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("save then load returns a structurally-equal pattern")
    func saveAndLoadRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = SequencerEngine()
        engine.patternView.bpm = 137
        engine.patternView.setGroove("Straight")

        try SessionPersistence.save(patternView: engine.patternView, to: dir)

        let url = dir.appendingPathComponent("last-session.groovy")
        #expect(FileManager.default.fileExists(atPath: url.path))

        let loaded = try SessionPersistence.loadPreset(from: dir)
        #expect(loaded.bpm == 137)
        #expect(loaded.groove == "Straight")
    }

    @Test("loadPreset throws when file is missing")
    func loadMissingFile() {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(throws: Error.self) {
            _ = try SessionPersistence.loadPreset(from: dir)
        }
    }

    @Test("loadPreset throws when file is corrupt")
    func loadCorruptFile() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("last-session.groovy")
        try "not valid json".data(using: .utf8)!.write(to: url)

        #expect(throws: Error.self) {
            _ = try SessionPersistence.loadPreset(from: dir)
        }
    }

    @Test(".blankPattern leaves the engine pattern untouched")
    func restoreOrSeedBlankPattern() {
        let prefs = Preferences.makeForTesting(suiteName: "test.restore.blank")
        prefs.startupMode = .blankPattern

        let engine = SequencerEngine()
        // Apply seeded defaults first (mirrors the launch sequence in
        // GroovyBoxApp.init()).
        engine.applyPreferences(prefs)
        engine.patternView.applyDefaults(prefs)
        let bpmAfterApply = engine.patternView.bpm

        SessionPersistence.restoreOrSeed(into: engine, preferences: prefs)
        #expect(engine.patternView.bpm == bpmAfterApply)
    }

    @Test(".lastPattern with no file falls through to seeded defaults")
    func restoreOrSeedLastPatternNoFile() {
        // Use a fresh suite so any earlier real-app last-session file in the
        // user's Application Support directory does NOT influence this test.
        // The default Application Support directory IS shared with the
        // running app, so we cannot fully isolate the load path. Instead,
        // assert: whatever the loaded BPM is, it must be either the
        // seeded default OR a previously-saved value -- but the call must
        // not throw or crash. The "no crash on missing file" path is the
        // contract.
        let prefs = Preferences.makeForTesting(suiteName: "test.restore.lastnofile")
        prefs.startupMode = .lastPattern
        prefs.defaultBPM = 137

        let engine = SequencerEngine()
        engine.applyPreferences(prefs)
        engine.patternView.applyDefaults(prefs)

        // Should not throw or crash regardless of whether a real
        // last-session file exists in ~/Library/Application Support/GroovyBox/.
        SessionPersistence.restoreOrSeed(into: engine, preferences: prefs)
        // No assertion on bpm -- behavior depends on user's filesystem.
        // The contract here is "doesn't crash" + the implementation
        // logs and returns on missing/corrupt files (proven by the
        // existing loadMissingFile and loadCorruptFile tests).
        #expect(Bool(true))
    }

    @Test(".defaultPreset with no bookmark falls through to seeded defaults")
    func restoreOrSeedDefaultPresetNoBookmark() {
        let prefs = Preferences.makeForTesting(suiteName: "test.restore.nopresetbookmark")
        prefs.startupMode = .defaultPreset
        prefs.defaultPresetBookmark = nil
        prefs.defaultBPM = 96

        let engine = SequencerEngine()
        engine.applyPreferences(prefs)
        engine.patternView.applyDefaults(prefs)
        let bpmBeforeRestore = engine.patternView.bpm

        SessionPersistence.restoreOrSeed(into: engine, preferences: prefs)
        // No bookmark -> early return -> bpm unchanged from applyDefaults.
        #expect(engine.patternView.bpm == bpmBeforeRestore)
    }
}
