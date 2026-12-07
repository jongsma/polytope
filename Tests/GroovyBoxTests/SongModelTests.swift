import Testing
@testable import GroovyBox

@Suite("Song model")
struct SongModelTests {
    @Test func insertUsesGivenIDAndAppendsOnNil() {
        var s = Song.empty
        #expect(s.insert(after: nil, pattern: 3, id: 7) == 0)
        #expect(s.insert(after: nil, pattern: 4, id: 9) == 1)
        #expect(s.insert(after: 0, pattern: 5, id: 2) == 1)
        #expect(s.rows.map(\.id) == [7, 2, 9])
        #expect(s.rows[1].repeats == 1 && s.rows[1].muteMask == 0)
        #expect(s.maxRowID == 9)
        #expect(Song.empty.maxRowID == -1)
    }

    @Test func clampsValues() {
        var s = Song.empty
        s.insert(after: nil, pattern: 99, id: 0)
        #expect(s.rows[0].pattern == 15)
        s.setPattern(-4, at: 0); #expect(s.rows[0].pattern == 0)
        s.setRepeats(0, at: 0); #expect(s.rows[0].repeats == 1)
        s.setRepeats(500, at: 0); #expect(s.rows[0].repeats == 64)
        s.toggleMute(track: 2, at: 0); #expect(s.rows[0].muteMask == 4)
        s.toggleMute(track: 2, at: 0); #expect(s.rows[0].muteMask == 0)
        s.toggleMute(track: 99, at: 0); #expect(s.rows[0].muteMask == 0)
        s.setRepeats(3, at: 5)
        #expect(s.rows.count == 1)
    }

    @Test func duplicateDeleteMove() {
        var s = Song.empty
        for i in 0..<3 { s.insert(after: nil, pattern: i, id: i) }
        s.setRepeats(4, at: 1)
        s.toggleMute(track: 0, at: 1)
        #expect(s.duplicate(at: 1, id: 10) == 2)
        #expect(s.rows.map(\.id) == [0, 1, 10, 2])
        #expect(s.rows[2].repeats == 4 && s.rows[2].muteMask == 1 && s.rows[2].pattern == 1)
        #expect(s.index(ofID: 10) == 2)
        #expect(s.index(ofID: 99) == nil)
        s.move(from: 0, to: 3)
        #expect(s.rows.map(\.id) == [1, 10, 2, 0])
        s.move(from: 3, to: 0)
        #expect(s.rows.map(\.id) == [0, 1, 10, 2])
        s.delete(at: 1)
        #expect(s.rows.map(\.id) == [0, 10, 2])
        s.delete(at: 9)
        #expect(s.rows.count == 3)
    }

    @Test func limitIs128Rows() {
        var s = Song.empty
        for i in 0..<Const.songMaxRows { #expect(s.insert(after: nil, pattern: 0, id: i) != nil) }
        #expect(s.insert(after: nil, pattern: 0, id: 500) == nil)
        #expect(s.duplicate(at: 0, id: 501) == nil)
        #expect(s.rows.count == 128)
    }

    @Test func timingOnThreeRowSong() {
        var s = Song.empty
        s.insert(after: nil, pattern: 0, id: 0); s.setRepeats(2, at: 0)
        s.insert(after: nil, pattern: 1, id: 1)
        s.insert(after: nil, pattern: 2, id: 2); s.setRepeats(3, at: 2)
        let lens = [16, 12, 16]
        let ml: (Int) -> Int = { lens[$0] }
        let ss = SequencerPosition.stepSamples(bpm: 120)
        #expect((0..<3).map { SongTiming.rowStartSteps(song: s, upTo: $0, masterLength: ml) } == [0, 32, 44])
        #expect(SongTiming.totalSteps(song: s, masterLength: ml) == 92)
        #expect(SongTiming.rowStartSamples(song: s, upTo: 2, stepSamples: ss, masterLength: ml) == 44 * ss)
        #expect(SongTiming.rowDurationSamples(s.rows[2], stepSamples: ss, masterLength: ml) == 48 * ss)
        #expect(SongTiming.totalSamples(song: s, stepSamples: ss, masterLength: ml) == 92 * ss)
        var p = SequencerPattern()
        p.song = s
        #expect(p.songTotalSamples == 6 * 16 * ss)  // default patterns are 16 steps long
    }

    @Test func mmssRoundsDown() {
        #expect(SongTiming.mmss(samples: Int(59.99 * 44100)) == "00:59")
        #expect(SongTiming.mmss(samples: 3600 * 44100) == "60:00")
        #expect(SongTiming.mmss(samples: 0) == "00:00")
        #expect(SongTiming.mmss(samples: 6000 * 44100) == "100:00")
    }

    @Test func songStateRoundTrip() {
        #expect(SongState.unpack(-1) == nil)
        let a = SongState.unpack(SongState.pack(row: 127, rowSteps: 12, ended: true))
        #expect(a?.row == 127 && a?.rowSteps == 12 && a?.ended == true)
        let b = SongState.unpack(SongState.pack(row: 0, rowSteps: 0, ended: false))
        #expect(b?.row == 0 && b?.rowSteps == 0 && b?.ended == false)
        let c = SongState.unpack(SongState.pack(row: 5, rowSteps: 1_000_000, ended: false))
        #expect(c?.rowSteps == 0xFFFF && c?.row == 5)
        #expect(SongState.pack(row: 0, rowSteps: 0, ended: false) >= 0)
    }

    @Test func defaultPatternHasNoSong() {
        let p = SequencerPattern()
        #expect(p.song == .empty)
        #expect(p.songMode == false)
        #expect(p.songStartRowID == -1)
    }
}
