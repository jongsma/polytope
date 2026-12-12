import Testing
import Foundation
@testable import GroovyBox

@Suite("Preset artist")
@MainActor
struct PresetArtistTests {
    private func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PresetArtistTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    @Test("a file without an artist decodes and opens")
    func oldFileDecodesWithoutArtist() throws {
        var preset = GroovyPreset.blank(
            preferences: Preferences.makeForTesting(suiteName: "PresetArtist.old"))
        preset.artist = "Someone"
        var object = try #require(
            try JSONSerialization.jsonObject(with: preset.encode()) as? [String: Any])
        object.removeValue(forKey: "artist")
        let data = try JSONSerialization.data(withJSONObject: object)
        let p = try GroovyPreset.decode(from: data)
        #expect(p.artist == nil)

        let url = tempURL("Old.groovy")
        try data.write(to: url)
        let engine = SequencerEngine()
        #expect(PresetFileIO.open(url: url, into: engine, limiterCeiling: nil) == nil)
        #expect(engine.patternView.presetArtist == nil)
    }

    @Test("the artist round-trips through a file and Open")
    func artistRoundTrips() throws {
        let engine = SequencerEngine()
        engine.patternView.presetArtist = "KJ"
        let data = try GroovyPreset.from(patternView: engine.patternView, engine: engine).encode()
        let decoded = try GroovyPreset.decode(from: data)
        #expect(decoded.artist == "KJ")

        let other = SequencerEngine()
        other.openLoaded(decoded, fallbackName: "X", limiterCeiling: nil)
        #expect(other.patternView.presetArtist == "KJ")
    }

    @Test("Save keeps the loaded artist")
    func saveKeepsLoadedArtist() throws {
        var preset = GroovyPreset.blank(
            preferences: Preferences.makeForTesting(suiteName: "PresetArtist.save"))
        preset.artist = "KJ"
        let engine = SequencerEngine()
        engine.openLoaded(preset, fallbackName: "Loaded", limiterCeiling: nil)
        let url = tempURL("Saved.groovy")
        #expect(PresetFileIO.save(engine: engine, to: url) == nil)
        let saved = try GroovyPreset.decode(from: Data(contentsOf: url))
        #expect(saved.artist == "KJ")
    }

    @Test("New Session clears the artist")
    func newSessionClearsArtist() {
        let engine = SequencerEngine()
        engine.patternView.presetArtist = "KJ"
        engine.newSession(preferences: Preferences.makeForTesting(suiteName: "PresetArtist.new"))
        #expect(engine.patternView.presetArtist == nil)
    }

    @Test("the window title ignores the artist")
    func windowTitleIgnoresArtist() {
        let pv = PatternView()
        pv.presetName = "Groove"
        pv.presetArtist = "KJ"
        #expect(pv.windowTitle == "Groove")
    }
}
