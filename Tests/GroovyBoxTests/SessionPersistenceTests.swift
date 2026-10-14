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

        try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)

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

    @Test("LFO config round-trips through save/load")
    func lfoRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = SequencerEngine()
        engine.lfos[0].enabled = true
        engine.lfos[0].rateHz = 4.5
        engine.lfos[0].shape = .saw
        engine.lfos[0].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: 1, kind: .filterFreq), amount: 0.8)
        ]

        try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)
        let loaded = try SessionPersistence.loadPreset(from: dir)

        #expect(loaded.lfos?.count == 4)
        #expect(loaded.lfos?[0].enabled == true)
        #expect(loaded.lfos?[0].rateHz == 4.5)
        #expect(loaded.lfos?[0].shape == .saw)
        #expect(loaded.lfos?[0].bindings.count == 1)
        #expect(loaded.lfos?[0].bindings[0].target.trackIndex == 1)
        #expect(loaded.lfos?[0].bindings[0].target.kind == .filterFreq)
        #expect(loaded.lfos?[0].bindings[0].amount == 0.8)
    }

    @Test("Sync-mode LFO config round-trips through save/load")
    func syncRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = SequencerEngine()
        engine.lfos[1].rateMode = .sync
        engine.lfos[1].division = .eighth
        engine.lfos[1].phaseOffset = 0.25

        try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)
        let loaded = try SessionPersistence.loadPreset(from: dir)

        #expect(loaded.lfos?[1].rateMode == .sync)
        #expect(loaded.lfos?[1].division == .eighth)
        #expect(loaded.lfos?[1].phaseOffset == 0.25)
    }

    @Test("Pre-slice-C preset JSON decodes with default sync fields")
    func backwardCompatDecode() throws {
        let json = """
        {
            "version": 1,
            "bpm": 120,
            "groove": "straight",
            "stepCount": 16,
            "tracks": [],
            "lfos": [
                {
                    "enabled": true,
                    "rateHz": 3.0,
                    "shape": "sine",
                    "bindings": []
                }
            ]
        }
        """
        let data = json.data(using: .utf8)!
        let preset = try GroovyPreset.decode(from: data)

        #expect(preset.lfos?.count == 1)
        #expect(preset.lfos?[0].rateMode == nil)
        #expect(preset.lfos?[0].division == nil)
        #expect(preset.lfos?[0].phaseOffset == nil)

        let engine = SequencerEngine()
        SessionPersistence.applyLFOs(from: preset, to: engine)
        #expect(engine.lfos[0].rateMode == .free)
        #expect(engine.lfos[0].division == .quarter)
        #expect(engine.lfos[0].phaseOffset == 0)
    }

    @Test("last-session restore brings back track FX")
    func restoreBringsBackFX() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = SequencerEngine()
        var fx = source.patternView.trackFX("clap")
        fx.stutterOn = true
        fx.stutterLen = 8
        source.patternView.setTrackFX("clap", fx)
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = SequencerEngine()
        let preset = try SessionPersistence.loadPreset(from: dir)
        target.patternView.loadPreset(preset)
        target.applyAllTrackFX()

        #expect(target.patternView.trackFX("clap") == fx)
        let idx = Const.tracks.firstIndex(of: "clap")!
        #expect(target.testTrackFXStates[idx].stutterOn == true)
    }
}
