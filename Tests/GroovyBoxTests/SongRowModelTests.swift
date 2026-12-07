import Testing
@testable import GroovyBox

@Suite("Song row model")
struct SongRowModelTests {
    /// A quarter second per step, so 4 steps = 1 s.
    static let stepSamples = Const.sampleRate / 4
    static let names = ["KICK", "SNARE", "HIHAT", "OPEN", "CLAP", "BASS"]
    /// Patterns 1 and 2 are 16 steps, pattern 3 is 32.
    static func masterLength(_ p: Int) -> Int { p == 2 ? 32 : 16 }

    /// 00: pattern 1 x4 (16 s), 01: pattern 2 x2, snare muted (8 s),
    /// 02: pattern 3 x1, kick and bass muted (8 s).
    static let song = Song(rows: [
        SongRow(id: 10, pattern: 0, repeats: 4, muteMask: 0),
        SongRow(id: 11, pattern: 1, repeats: 2, muteMask: 1 << 1),
        SongRow(id: 12, pattern: 2, repeats: 1, muteMask: 1 << 0 | 1 << 5),
    ], loop: false)

    static func rows(playing: Int = -1, selected: Int? = nil, song: Song = song) -> [SongRowModel] {
        SongRowModel.rows(song: song, masterLength: masterLength, stepSamples: stepSamples,
                          playingRow: playing, selected: selected, trackNames: names)
    }

    @Test("MUTE letters never trap on names that uppercase to several characters")
    func muteLettersFromAnyName() {
        let names = ["\u{00DF}ass", "\u{FB00}x", "\u{0149}o", "\u{1F941}drum", "e\u{0301}cho", "snare"]
        let r = SongRowModel.rows(song: Self.song, masterLength: Self.masterLength,
                                  stepSamples: Self.stepSamples, playingRow: -1, selected: nil,
                                  trackNames: names)
        #expect(r.first?.mutes.map(\.letter) == ["S", "F", "\u{02BC}", "\u{1F941}", "E\u{0301}", "S"])
    }

    @Test("Numbers in hex, patterns 1-based, repeats and times per row")
    func columns() {
        let r = Self.rows()
        #expect(r.map(\.number) == ["00", "01", "02"])
        #expect(r.map(\.pattern) == ["01", "02", "03"])
        #expect(r.map(\.repeats) == ["x4", "x2", "x1"])
        #expect(r.map(\.time) == ["00:00-00:16", "00:16-00:24", "00:24-00:32"])
        #expect(r.map(\.id) == [10, 11, 12])
        #expect(r.map(\.index) == [0, 1, 2])
    }

    @Test("Total is the whole song in mm:ss")
    func total() {
        #expect(SongRowModel.total(song: Self.song, masterLength: Self.masterLength,
                                   stepSamples: Self.stepSamples) == "00:32")
        #expect(SongRowModel.total(song: .empty, masterLength: Self.masterLength,
                                   stepSamples: Self.stepSamples) == "00:00")
    }

    @Test("Playing flag follows the row index, selected follows the row id")
    func flags() {
        let r = Self.rows(playing: 1, selected: 12)
        #expect(r.map(\.isPlaying) == [false, true, false])
        #expect(r.map(\.isSelected) == [false, false, true])
        let none = Self.rows()
        #expect(none.allSatisfy { !$0.isPlaying && !$0.isSelected })
    }

    @Test("Row 127 is numbered 7F")
    func hexLastRow() {
        let rows = (0..<Const.songMaxRows).map { SongRow(id: $0, pattern: 0, repeats: 1, muteMask: 0) }
        let r = Self.rows(song: Song(rows: rows, loop: false))
        #expect(r.count == 128)
        #expect(r[10].number == "0A")
        #expect(r[127].number == "7F")
    }

    @Test("Mute letters come from the track names, muted ones flagged")
    func muteLetters() {
        let r = Self.rows()
        #expect(r[0].mutes.map(\.letter) == ["K", "S", "H", "O", "C", "B"])
        #expect(r[0].mutes.allSatisfy { !$0.muted })
        #expect(r[1].mutes.map(\.muted) == [false, true, false, false, false, false])
        #expect(r[2].mutes.map(\.muted) == [true, false, false, false, false, true])
    }

    @Test("A renamed track shows its name's first letter; an empty name falls back to the default label")
    func renamedLetters() {
        var names = Self.names
        names[0] = "boom"
        names[1] = ""
        let r = SongRowModel.rows(song: Self.song, masterLength: Self.masterLength,
                                  stepSamples: Self.stepSamples, playingRow: -1,
                                  selected: nil, trackNames: names)
        #expect(r[0].mutes.map(\.letter) == ["B", "S", "H", "O", "C", "B"])
    }

    @Test("Accessibility label reads row, pattern, repeats, mutes, times and playing")
    func labels() {
        let r = Self.rows(playing: 1)
        #expect(r[0].accessibilityLabel == "Row 00, pattern 1, 4 times, 0:00 to 0:16")
        #expect(r[1].accessibilityLabel == "Row 01, pattern 2, 2 times, snare muted, 0:16 to 0:24, playing")
        #expect(r[2].accessibilityLabel == "Row 02, pattern 3, 1 time, kick and bass muted, 0:24 to 0:32")
        let three = Song(rows: [SongRow(id: 0, pattern: 0, repeats: 1, muteMask: 0b111)], loop: false)
        #expect(Self.rows(song: three)[0].accessibilityLabel
                == "Row 00, pattern 1, 1 time, kick, snare and hihat muted, 0:00 to 0:04")
    }

    @Test("Toolbar clock: elapsed while playing, else the selected row's start")
    func clock() {
        let total = 32 * Const.sampleRate
        #expect(SongRowModel.clock(elapsedSamples: 41 * Const.sampleRate, totalSamples: total) == "00:41 / 00:32")
        #expect(SongRowModel.clockElapsed(playingElapsed: 5 * Const.sampleRate, song: Self.song,
                                          selected: 12, masterLength: Self.masterLength,
                                          stepSamples: Self.stepSamples) == 5 * Const.sampleRate)
        #expect(SongRowModel.clockElapsed(playingElapsed: -1, song: Self.song,
                                          selected: 12, masterLength: Self.masterLength,
                                          stepSamples: Self.stepSamples) == 24 * Const.sampleRate)
        #expect(SongRowModel.clockElapsed(playingElapsed: -1, song: Self.song,
                                          selected: nil, masterLength: Self.masterLength,
                                          stepSamples: Self.stepSamples) == 0)
    }
}
