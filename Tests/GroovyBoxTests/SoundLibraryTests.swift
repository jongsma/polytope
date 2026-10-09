import Testing
import Foundation
@testable import GroovyBox

@Suite("SoundLibrary")
struct SoundLibraryTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-sounds-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func preset(_ name: String, engine: String = "DualOscNoise") -> SoundPreset {
        SoundPreset(name: name, engineName: engine, synthParams: [:], fx: TrackFXUIState())
    }

    @Test("save then list returns the preset")
    func saveAndList() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("Snappy"), in: dir)
        #expect(SoundLibrary.list(in: dir).map(\.name) == ["Snappy"])
        #expect(SoundLibrary.exists(named: "Snappy", in: dir))
    }

    @Test("list is sorted case-insensitively")
    func sorted() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["beta", "Alpha", "gamma"] { try SoundLibrary.save(preset(n), in: dir) }
        #expect(SoundLibrary.list(in: dir).map(\.name) == ["Alpha", "beta", "gamma"])
    }

    @Test("saving the same name overwrites")
    func overwrite() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("Kick", engine: "PitchSweepDrum"), in: dir)
        try SoundLibrary.save(preset("Kick", engine: "FM2Op"), in: dir)
        let all = SoundLibrary.list(in: dir)
        #expect(all.count == 1)
        #expect(all.first?.engineName == "FM2Op")
    }

    @Test("a corrupt file is skipped, the rest still list")
    func corruptSkipped() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("Good"), in: dir)
        try Data("not json".utf8).write(to: dir.appendingPathComponent("bad.groovysound"))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("other.txt"))
        #expect(SoundLibrary.list(in: dir).map(\.name) == ["Good"])
    }

    @Test("missing directory lists as empty")
    func missingDir() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)")
        #expect(SoundLibrary.list(in: dir).isEmpty)
    }

    @Test("file names are sanitised but the display name is kept")
    func sanitising() throws {
        #expect(SoundLibrary.fileName(for: "a/b:c") == "a-b-c.groovysound")
        #expect(SoundLibrary.fileName(for: "   ") == "Untitled.groovysound")
        #expect(SoundLibrary.fileName(for: "  Pad  ") == "Pad.groovysound")
        let long = String(repeating: "x", count: 300)
        #expect(SoundLibrary.fileName(for: long) == String(repeating: "x", count: 100) + ".groovysound")

        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("Hat / Open: 2"), in: dir)
        #expect(SoundLibrary.list(in: dir).map(\.name) == ["Hat / Open: 2"])
        #expect(SoundLibrary.exists(named: "Something Else", in: dir) == false)
        #expect(SoundLibrary.exists(named: "Hat / Open: 2", in: dir))
    }

    @Test("names that sanitise to the same file count as the same preset")
    func collidingNames() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("a/b"), in: dir)
        #expect(SoundLibrary.exists(named: "a:b", in: dir))
    }
}
