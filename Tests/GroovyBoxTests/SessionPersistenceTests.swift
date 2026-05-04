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
}
