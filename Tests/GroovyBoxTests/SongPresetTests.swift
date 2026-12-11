import Testing
import Foundation
@testable import GroovyBox

/// The song in a `.groovy` file and the last session (Song mode, Task 5,
/// S10): saved by track name, loaded clamped with fresh ids and row 00
/// selected; an old file opens with an empty song in PATTERN mode; the
/// song is part of the unsaved-changes check, the mode is not.
@Suite("Song presets")
@MainActor
struct SongPresetTests {
    typealias Store = PatternSelectionTests

    static func row(_ id: Int, _ pattern: Int, _ repeats: Int, mute: Int = 0) -> SongRow {
        SongRow(id: id, pattern: pattern, repeats: repeats, muteMask: mute)
    }

    static func k(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    /// Three rows with mutes, LOOP on, SONG mode.
    static func songSource() -> SequencerEngine {
        let e = SequencerEngine()
        Store.store(e.patternView, 2, ["kick": [0, 4]])
        Store.store(e.patternView, 3, ["snare": [2]])
        let rows = [row(40, 2, 3, mute: 1 << k("snare")),
                    row(41, 3, 1),
                    row(42, 15, 64, mute: (1 << k("kick")) | (1 << k("bass")))]
        e.patternView.setSongForTesting(Song(rows: rows, loop: true), mode: true)
        return e
    }

    static func rewrite(_ e: SequencerEngine, _ edit: (inout [String: Any]) -> Void) throws -> GroovyPreset {
        let data = try GroovyPreset.from(patternView: e.patternView, engine: e).encode()
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        edit(&root)
        return try GroovyPreset.decode(from: try JSONSerialization.data(withJSONObject: root))
    }

    static func ignoringIDs(_ song: Song) -> [SongRow] {
        song.rows.map { SongRow(id: 0, pattern: $0.pattern, repeats: $0.repeats, muteMask: $0.muteMask) }
    }

    @Test func songRoundTripsThroughPreset() throws {
        let source = Self.songSource()
        let data = try GroovyPreset.from(patternView: source.patternView, engine: source).encode()
        let preset = try GroovyPreset.decode(from: data)
        #expect(preset.song?.rows.count == 3)
        #expect(preset.song?.rows[0].mutes == ["snare"])
        #expect(preset.songMode == true)

        let target = SequencerEngine()
        target.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        let pv = target.patternView
        #expect(Self.ignoringIDs(pv.pending.song) == Self.ignoringIDs(source.patternView.pending.song))
        #expect(pv.pending.song.loop)
        #expect(pv.songMode)
        // Fresh, unique ids; row 00 selected and published as the start row.
        let ids = pv.pending.song.rows.map(\.id)
        #expect(Set(ids).count == 3)
        #expect(pv.selectedSongRow == ids[0])
        #expect(pv.pending.songStartRowID == ids[0])
        #expect(pv.nextSongRowID > ids.max()!)
    }

    @Test func songRoundTripsThroughSession() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = Self.songSource()
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = SequencerEngine()
        SessionPersistence.applyLoaded(try SessionPersistence.loadPreset(from: dir), to: target,
                                       limiterCeiling: nil)
        let pv = target.patternView
        #expect(Self.ignoringIDs(pv.pending.song) == Self.ignoringIDs(source.patternView.pending.song))
        #expect(pv.pending.song.loop && pv.songMode)
        #expect(pv.selectedSongRow == pv.pending.song.rows.first?.id)
    }

    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func oldFileOpensWithEmptySongInPatternMode() throws {
        let preset = try GroovyPreset.decode(from: TrackLengthIdentityTests.old16())
        #expect(preset.song == nil && preset.songMode == nil)
        let e = Self.songSource()
        e.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        let pv = e.patternView
        #expect(pv.pending.song == .empty)
        #expect(!pv.songMode)
        #expect(pv.selectedSongRow == nil && pv.pending.songStartRowID == -1)
        let pattern = pv.pending
        func render() -> [StereoBuffer] {
            ExportTestSupport.render(pattern: pattern, trackIndices: Array(pattern.tracks.indices),
                                     steps: 16, dry: false, tail: .ringOut, output: .mix)
        }
        let b = render()
        CleanupRenderIdentityTests.expectAudible("old16 over a song session", b)
        CleanupRenderIdentityTests.check("old16 over a song session", b, 0xc487_ace0_0098_a2e7)
        HashPin.expectLegacyDifference("SongPresetTests.oldFileOpensWithEmptySongInPatternMode", new: b,
                                       oldHash: 0x722a_470d_1030_289a,
                                       legacy: HashPin.legacy { render() })

        // A plain session saves no song at all.
        let plain = SequencerEngine()
        let saved = GroovyPreset.from(patternView: plain.patternView, engine: plain)
        #expect(saved.song == nil && saved.songMode == nil)
    }

    @Test func malformedSongClamps() throws {
        let e = Self.songSource()
        let many = (0..<200).map { ["pattern": $0, "repeats": $0, "mutes": ["kick"]] as [String: Any] }
        let preset = try Self.rewrite(e) { root in
            root["song"] = ["rows": many, "loop": true] as [String: Any]
        }
        let target = SequencerEngine()
        target.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        let rows = target.patternView.pending.song.rows
        #expect(rows.count == Const.songMaxRows)
        #expect(rows.allSatisfy { (0..<Const.patternCount).contains($0.pattern) })
        #expect(rows.allSatisfy { (1...Const.songMaxRepeats).contains($0.repeats) })
        #expect(rows[0].repeats == 1 && rows[100].repeats == Const.songMaxRepeats)
        #expect(rows[100].pattern == Const.patternCount - 1)

        let odd = try Self.rewrite(e) { root in
            root["song"] = ["rows": [
                ["pattern": -5, "repeats": -2, "mutes": ["nonsense", "snare", 7]] as [String: Any],
                ["pattern": "x"] as [String: Any],
                "junk",
                ["pattern": 3, "repeats": 2] as [String: Any],
            ]] as [String: Any]
        }
        let t2 = SequencerEngine()
        t2.openLoaded(odd, fallbackName: nil, limiterCeiling: nil)
        let r2 = t2.patternView.pending.song.rows
        #expect(r2.count == 3, "the junk element is dropped, the rest load")
        #expect(r2[0].pattern == 0 && r2[0].repeats == 1)
        #expect(r2[0].muteMask == 1 << Self.k("snare"), "an unknown or mistyped mute is ignored")
        #expect(r2[2].pattern == 3 && r2[2].repeats == 2 && r2[2].muteMask == 0)
        #expect(!t2.patternView.pending.song.loop)

        // An empty song selects no row.
        let empty = try Self.rewrite(e) { $0["song"] = ["rows": [Any](), "loop": false] as [String: Any] }
        let t3 = Self.songSource()
        t3.openLoaded(empty, fallbackName: nil, limiterCeiling: nil)
        #expect(t3.patternView.pending.song.rows.isEmpty)
        #expect(t3.patternView.selectedSongRow == nil && t3.patternView.pending.songStartRowID == -1)
    }

    @Test func songEditMarksUnsavedButModeDoesNot() throws {
        let source = Self.songSource()
        let preset = try GroovyPreset.decode(
            from: try GroovyPreset.from(patternView: source.patternView, engine: source).encode())
        let e = SequencerEngine()
        e.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        #expect(!e.hasUnsavedChanges, "ids differ from the source but are not compared")

        e.patternView.setSongMode(false)
        #expect(!e.hasUnsavedChanges, "the mode is not an edit")
        e.patternView.setSongMode(true)

        e.patternView.setSongLoop(false)
        #expect(e.hasUnsavedChanges)
        e.undo()
        #expect(!e.hasUnsavedChanges)

        e.patternView.insertSongRow()
        #expect(e.hasUnsavedChanges)
        e.undo()
        #expect(!e.hasUnsavedChanges)
        e.patternView.setSongRowRepeats(5, id: e.patternView.pending.song.rows[0].id)
        #expect(e.hasUnsavedChanges)
    }

    /// S8: a load while playing in SONG mode enters the song at row 00,
    /// from the next step boundary.
    @Test func openWhilePlayingInSongMode() throws {
        let rig = Store.playingRig { pv in
            Store.store(pv, 5, ["snare": Array(0..<16)])
            pv.selectPattern(5)
        }
        let e = rig.engine, pv = e.patternView
        let S = rig.stepSamples
        rig.render(samples: 3 * S + 100, frames: 512)
        e.pollAudioThread()
        #expect(e.playingPattern == 5)

        let source = SequencerEngine()
        source.patternView.bpm = 180
        source.patternView.setGroove("Straight")
        for t in Const.tracks { source.patternView.setChokeGroup(0, for: t) }
        Store.store(source.patternView, 2, ["kick": Array(0..<16)])
        Store.store(source.patternView, 3, ["clap": Array(0..<16)])
        source.patternView.setSongForTesting(
            Song(rows: [Self.row(9, 2, 1), Self.row(10, 3, 1)], loop: false), mode: true)
        let preset = try GroovyPreset.decode(
            from: try GroovyPreset.from(patternView: source.patternView, engine: source).encode())

        e.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        #expect(pv.songMode)
        #expect(pv.pending.songStartRowID == pv.pending.song.rows[0].id)
        rig.render(samples: 2 * S, frames: 512)
        e.pollAudioThread()
        #expect(e.playingSongRow == 0)
        #expect(e.playingPattern == 2, "row 00's pattern plays, not the old pattern 6")
        e.stop()
    }
}
