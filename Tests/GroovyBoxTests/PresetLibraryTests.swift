import Testing
import Foundation
@testable import GroovyBox

@Suite("Preset library")
@MainActor
struct PresetLibraryTests {
    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PresetLibraryTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func named(_ name: String?, artist: String? = nil) -> GroovyPreset {
        var p = GroovyPreset.blank(preferences: Preferences.makeForTesting(suiteName: "PresetLibraryTests"))
        p.name = name
        p.artist = artist
        return p
    }

    private func files(in dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }

    @Test("file names are sanitised as sound file names are")
    func fileNameSanitises() {
        #expect(PresetLibrary.fileName(for: "a/b:c ") == "a-b-c.groovy")
        #expect(PresetLibrary.fileName(for: "   ") == "Untitled.groovy")
        #expect(SoundLibrary.fileName(for: "a/b:c ") == "a-b-c.groovysound")
        #expect(SoundLibrary.fileName(for: "   ") == "Untitled.groovysound")
    }

    @Test("Save as Preset round-trips name, artist and pattern")
    func saveAsPresetRoundTrips() throws {
        let dir = tempDir()
        let engine = SequencerEngine()
        // A bare engine has no knob params; start from a real session.
        engine.newSession(preferences: Preferences.makeForTesting(suiteName: "PresetLibraryTests.rt"))
        engine.patternView.toggleCell(track: "kick", step: 0)
        engine.patternView.toggleCell(track: "kick", step: 4)
        engine.setBPM(133)
        #expect(PresetFileIO.saveAsPreset(engine: engine, name: "Night Drive", artist: " KJ ", in: dir) == nil)

        let list = PresetLibrary.list(in: dir)
        #expect(list.count == 1)
        let entry = try #require(list.first)
        #expect(entry.name == "Night Drive")
        #expect(entry.artist == "KJ")

        let other = SequencerEngine()
        #expect(PresetFileIO.open(url: entry.url, into: other, limiterCeiling: nil) == nil)
        let a = try #require(engine.presetComparisonData())
        let b = try #require(other.presetComparisonData())
        #expect(a == b)
        #expect(other.patternView.presetName == "Night Drive")
        #expect(other.patternView.presetArtist == "KJ")
        #expect(other.patternView.bpm == 133)
        #expect(engine.patternView.presetName == "Night Drive")
        #expect(engine.patternView.presetArtist == "KJ")
        #expect(!engine.hasUnsavedChanges)
    }

    @Test("an empty artist saves as nil")
    func emptyArtistIsNil() throws {
        let dir = tempDir()
        let engine = SequencerEngine()
        #expect(PresetFileIO.saveAsPreset(engine: engine, name: "Plain", artist: "  ", in: dir) == nil)
        let url = dir.appendingPathComponent("Plain.groovy")
        let saved = try GroovyPreset.decode(from: Data(contentsOf: url))
        #expect(saved.artist == nil)
        #expect(engine.patternView.presetArtist == nil)
    }

    @Test("the list sorts by name and skips unreadable files")
    func listSortsAndSkipsUnreadable() throws {
        let dir = tempDir()
        try PresetLibrary.save(named("b"), in: dir)
        try PresetLibrary.save(named("A"), in: dir)
        try Data("{}".utf8).write(to: dir.appendingPathComponent("junk.groovy"))
        try Data("text".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        #expect(PresetLibrary.list(in: dir).map(\.name) == ["A", "b"])
    }

    @Test("the name inside the file wins over the file name")
    func nameInFileWinsOverFileName() throws {
        let dir = tempDir()
        let url = try PresetLibrary.save(named("a/b"), in: dir)
        #expect(url.lastPathComponent == "a-b.groovy")
        try named(nil).encode().write(to: dir.appendingPathComponent("Loose.groovy"))
        let names = PresetLibrary.list(in: dir).map(\.name)
        #expect(names == ["a/b", "Loose"])
    }

    @Test("existingFile finds a clash")
    func existingFileFindsClash() throws {
        let dir = tempDir()
        try PresetLibrary.save(named("Kick"), in: dir)
        #expect(PresetLibrary.existingFile(named: "Kick", in: dir) != nil)
        #expect(PresetLibrary.existingFile(named: "Snare", in: dir) == nil)
    }

    @Test("rename rewrites the name and the file")
    func renameRewritesNameAndFile() throws {
        let dir = tempDir()
        let oldURL = try PresetLibrary.save(named("Night Drive", artist: "KJ"), in: dir)
        let entry = try #require(PresetLibrary.list(in: dir).first)
        let newURL = try PresetLibrary.rename(entry, to: "Day Drive", in: dir)
        #expect(!FileManager.default.fileExists(atPath: oldURL.path))
        let renamed = try GroovyPreset.decode(from: Data(contentsOf: newURL))
        #expect(renamed.name == "Day Drive")
        #expect(renamed.artist == "KJ")
        let list = PresetLibrary.list(in: dir)
        #expect(list.map(\.name) == ["Day Drive"])
    }

    @Test("a case-only rename keeps the file")
    func caseOnlyRename() throws {
        let dir = tempDir()
        try PresetLibrary.save(named("night"), in: dir)
        let entry = try #require(PresetLibrary.list(in: dir).first)
        let newURL = try PresetLibrary.rename(entry, to: "Night", in: dir)
        #expect(files(in: dir) == ["Night.groovy"])
        let renamed = try GroovyPreset.decode(from: Data(contentsOf: newURL))
        #expect(renamed.name == "Night")
        #expect(PresetLibrary.list(in: dir).map(\.name) == ["Night"])
    }

    @Test("delete moves the file to the Trash")
    func deleteMovesToTrash() throws {
        let dir = tempDir()
        let url = try PresetLibrary.save(named("Gone"), in: dir)
        let entry = try #require(PresetLibrary.list(in: dir).first)
        let trashed = try #require(try PresetLibrary.delete(entry))
        // Leave no test file behind in the user's Trash.
        defer { try? FileManager.default.removeItem(at: trashed) }
        #expect(PresetLibrary.list(in: dir).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(FileManager.default.fileExists(atPath: trashed.path))
        #expect(try GroovyPreset.decode(from: Data(contentsOf: trashed)).name == "Gone")
    }

    @Test("a failed save leaves the session untouched")
    func saveFailureLeavesSession() throws {
        let file = tempDir().appendingPathComponent("not-a-folder")
        try Data("x".utf8).write(to: file)
        let engine = SequencerEngine()
        engine.patternView.presetName = "Before"
        engine.patternView.presetArtist = "Old"
        let failure = PresetFileIO.saveAsPreset(engine: engine, name: "After", artist: "New", in: file)
        #expect(failure != nil)
        #expect(engine.patternView.presetName == "Before")
        #expect(engine.patternView.presetArtist == "Old")
        #expect(engine.presetBaseline == nil)
    }

    @Test("renaming to an all-space name throws and changes nothing")
    func renameToSpacesThrows() throws {
        let dir = tempDir()
        let url = try PresetLibrary.save(named("Keep"), in: dir)
        let entry = try #require(PresetLibrary.list(in: dir).first)
        #expect(throws: PresetLibraryError.emptyName) {
            try PresetLibrary.rename(entry, to: "   ", in: dir)
        }
        #expect(files(in: dir) == ["Keep.groovy"])
        #expect(try GroovyPreset.decode(from: Data(contentsOf: url)).name == "Keep")
        #expect(throws: PresetLibraryError.emptyName) {
            try PresetLibrary.save(named("  "), in: dir)
        }
    }

    @Test("saving a clashing name replaces the file, the old one in the Trash")
    func saveReplacesOnClash() throws {
        let dir = tempDir()
        var first = named("Kick")
        first.bpm = 100
        try PresetLibrary.save(first, in: dir)
        var second = named("Kick")
        second.bpm = 140
        let (url, trashed) = try PresetLibrary.saveReplacing(second, in: dir)
        let old = try #require(trashed)
        defer { try? FileManager.default.removeItem(at: old) }
        #expect(files(in: dir) == ["Kick.groovy"])
        #expect(try GroovyPreset.decode(from: Data(contentsOf: url)).bpm == 140)
        #expect(try GroovyPreset.decode(from: Data(contentsOf: old)).bpm == 100)
        #expect(PresetLibrary.list(in: dir).count == 1)
    }

    @Test("renaming over another preset moves that one to the Trash")
    func renameOverAnotherTrashesIt() throws {
        let dir = tempDir()
        var other = named("Snare")
        other.bpm = 90
        try PresetLibrary.save(other, in: dir)
        let src = try PresetLibrary.save(named("Kick"), in: dir)
        let entry = try #require(PresetLibrary.list(in: dir).first { $0.name == "Kick" })
        let (url, trashed) = try PresetLibrary.renameReplacing(entry, to: "Snare", in: dir)
        let old = try #require(trashed)
        defer { try? FileManager.default.removeItem(at: old) }
        #expect(try GroovyPreset.decode(from: Data(contentsOf: old)).bpm == 90)
        #expect(!FileManager.default.fileExists(atPath: src.path))
        #expect(files(in: dir) == ["Snare.groovy"])
        #expect(try GroovyPreset.decode(from: Data(contentsOf: url)).name == "Snare")
    }

    @Test("a rename on its own file trashes nothing")
    func renameOwnFileTrashesNothing() throws {
        let dir = tempDir()
        try PresetLibrary.save(named("night"), in: dir)
        let entry = try #require(PresetLibrary.list(in: dir).first)
        let (_, trashed) = try PresetLibrary.renameReplacing(entry, to: "Night", in: dir)
        #expect(trashed == nil)
    }

    @Test("an upper-case extension is listed")
    func upperCaseExtensionListed() throws {
        let dir = tempDir()
        let url = try PresetLibrary.save(named("Loud"), in: dir)
        try FileManager.default.moveItem(at: url, to: dir.appendingPathComponent("Loud.GROOVY"))
        #expect(PresetLibrary.list(in: dir).map(\.name) == ["Loud"])
    }

    @Test("renaming the loaded preset renames the session, without a change")
    func renameLoadedPresetRenamesSession() throws {
        let dir = tempDir()
        let engine = SequencerEngine()
        engine.newSession(preferences: Preferences.makeForTesting(suiteName: "PresetLibraryTests.rn"))
        #expect(PresetFileIO.saveAsPreset(engine: engine, name: "A", artist: nil, in: dir) == nil)
        #expect(!engine.hasUnsavedChanges)
        let entry = try #require(PresetLibrary.list(in: dir).first)
        try PresetFileIO.renamePreset(entry, to: " B ", in: dir, engine: engine)
        #expect(engine.patternView.presetName == "B")
        #expect(!engine.hasUnsavedChanges)
        // Another preset's rename leaves the session's name alone.
        try PresetLibrary.save(named("C"), in: dir)
        let c = try #require(PresetLibrary.list(in: dir).first { $0.name == "C" })
        try PresetFileIO.renamePreset(c, to: "D", in: dir, engine: engine)
        #expect(engine.patternView.presetName == "B")
    }

    @Test("a missing folder lists nothing")
    func listMissingFolder() {
        let dir = tempDir().appendingPathComponent("absent", isDirectory: true)
        #expect(PresetLibrary.list(in: dir).isEmpty)
        #expect(PresetLibrary.existingFile(named: "Any", in: dir) == nil)
    }

    @Test("a nil artist writes no artist key")
    func nilArtistWritesNoKey() throws {
        let dir = tempDir()
        let engine = SequencerEngine()
        #expect(PresetFileIO.saveAsPreset(engine: engine, name: "Bare", artist: nil, in: dir) == nil)
        let data = try Data(contentsOf: dir.appendingPathComponent("Bare.groovy"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["artist"] == nil)
        #expect(object["name"] as? String == "Bare")
    }
}
