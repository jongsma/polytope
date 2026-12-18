import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// The render callback plays the song (Song mode, Task 2): rows switch on
/// the sample, row mutes stop new hits only, the song ends or loops, and
/// the playing row keeps its identity under edits. Every pattern used is
/// stored with hits (a bare `SequencerPattern()` is silent).
@Suite("Song playback")
struct SongPlaybackTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig
    typealias Recorder = PatternSwitchTests.Recorder

    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }
    static func mask(_ tracks: String...) -> Int {
        tracks.reduce(0) { $0 | 1 << index($1) }
    }

    static func row(_ id: Int, _ pattern: Int, _ repeats: Int, mute: Int = 0) -> SongRow {
        SongRow(id: id, pattern: pattern, repeats: repeats, muteMask: mute)
    }

    /// Straight groove, 180 BPM, no choke groups, trigger tap on; the
    /// patterns are stored by `configure`.
    static func rig(_ configure: @escaping (PatternView) -> Void) -> EngineRig {
        PatternSwitchTests.rig(groove: "Straight", configure)
    }

    static func store(_ pv: PatternView, _ i: Int, length: Int, _ hits: [String: [Int]]) {
        PatternSwitchTests.storePattern(pv, i, length: length,
                                        hits.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0, Float(0.8)) }) })
    }

    /// Publish `song` in SONG mode and start the transport (`prepareTransport`,
    /// as Play does) at row 00, nothing selected.
    static func startSong(_ rig: EngineRig, _ song: Song) {
        rig.engine.patternView.setSongForTesting(song, mode: true, startRowID: -1)
        rig.engine.prepareTransport(limiterCeiling: nil)
    }

    /// Patterns 1 / 2 / 3 (16 / 12 / 16 steps), kick / snare / clap on
    /// step 0 only.
    static func threePatterns(_ pv: PatternView) {
        store(pv, 0, length: 16, ["kick": [0]])
        store(pv, 1, length: 12, ["snare": [0]])
        store(pv, 2, length: 16, ["clap": [0]])
    }

    // MARK: - Rows switch on the sample

    @Test func threeRowSongSwitchesOnTheSample() {
        let rig = Self.rig(Self.threePatterns)
        let S = rig.stepSamples
        Self.startSong(rig, Song(rows: [Self.row(10, 0, 2), Self.row(11, 1, 1), Self.row(12, 2, 3)],
                                 loop: false))
        let rec = Recorder(rig)
        rec.render(to: 92 * S + 2 * S)
        #expect(rec.samples(of: "kick") == [0, 16 * S], "row 00 plays twice")
        #expect(rec.samples(of: "snare") == [32 * S], "row 01's first hit at 32 steps")
        #expect(rec.samples(of: "clap") == [44 * S, 60 * S, 76 * S], "row 02 from 44 steps, three times")
    }

    @Test func songStopsAfterLastRow() {
        let rig = Self.rig(Self.threePatterns)
        let S = rig.stepSamples
        Self.startSong(rig, Song(rows: [Self.row(10, 0, 2), Self.row(11, 1, 1), Self.row(12, 2, 3)],
                                 loop: false))
        let rec = Recorder(rig)
        rec.render(to: 92 * S - 1)
        #expect(!rig.engine.positionForTesting.songEnded)
        rec.render(to: 92 * S + 1)
        #expect(rig.engine.positionForTesting.songEnded, "ended at the boundary at totalSteps")
        rec.render(to: 140 * S)
        #expect(rec.hits.allSatisfy { $0.sample < 92 * S }, "no trigger after the last row")
        #expect(rig.engine.positionForTesting.songEnded)
    }

    @Test func loopContinuesAtRow00() {
        let rig = Self.rig(Self.threePatterns)
        let S = rig.stepSamples
        Self.startSong(rig, Song(rows: [Self.row(10, 0, 2), Self.row(11, 1, 1), Self.row(12, 2, 3)],
                                 loop: true))
        let rec = Recorder(rig)
        rec.render(to: 92 * S + 20 * S)
        #expect(rec.samples(of: "kick") == [0, 16 * S, 92 * S, 108 * S])
        #expect(!rig.engine.positionForTesting.songEnded)
    }

    // MARK: - Row mutes

    @Test func rowMuteStopsHitsOnlyInThatRow() {
        let rig = Self.rig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0, 4, 8, 12], "hihat": [2]])
        }
        let S = rig.stepSamples
        Self.startSong(rig, Song(rows: [Self.row(1, 0, 1), Self.row(2, 0, 1, mute: Self.mask("kick")),
                                        Self.row(3, 0, 1)], loop: false))
        let rec = Recorder(rig)
        rec.render(to: 48 * S)
        #expect(rec.samples(of: "kick") == [0, 4 * S, 8 * S, 12 * S, 32 * S, 36 * S, 40 * S, 44 * S])
        #expect(rec.samples(of: "hihat") == [2 * S, 18 * S, 34 * S], "other tracks play in the muted row")
    }

    /// A kick on row 00's last step rings on into row 01, which mutes the
    /// kick: the kick's voice output from the C++ pool (pre track FX)
    /// equals a render whose row 01 has the kick's steps off instead
    /// (nothing is cut).
    @Test func tailRingsIntoMutedRow() {
        func kickOut(muted: Bool) -> [Float] {
            let rig = Self.rig { pv in
                Self.store(pv, 0, length: 16, ["kick": [15], "hihat": [0]])
                Self.store(pv, 1, length: 16, ["kick": [0, 4], "hihat": [2]])
                Self.store(pv, 2, length: 16, ["hihat": [2]])
            }
            let rows = muted
                ? [Self.row(1, 0, 1), Self.row(2, 1, 1, mute: Self.mask("kick"))]
                : [Self.row(1, 0, 1), Self.row(2, 2, 1)]
            Self.startSong(rig, Song(rows: rows, loop: false))
            let S = rig.stepSamples
            let kick = Self.index("kick")
            for _ in 0..<16 { rig.render(frames: S) }
            rig.render(frames: 1000)
            return Array(UnsafeBufferPointer(start: rig.engine.streaming.output(track: kick, channel: 0),
                                             count: 1000))
        }
        let muted = kickOut(muted: true)
        let reference = kickOut(muted: false)
        #expect(muted.contains { $0 != 0 }, "the tail rings into row 01")
        #expect(muted == reference)
    }

    @MainActor @Test func rowMutedTrackStillFiresEnvelope() {
        let rig = Self.rig { pv in
            Self.store(pv, 0, length: 16, ["snare": [0], "kick": [8]])
        }
        let snare = Self.index("snare")
        let env = rig.engine.envelopes[0]
        env.trigger = snare
        env.attackMs = 0
        env.decayMs = 1
        env.gateSteps = 1
        Self.startSong(rig, Song(rows: [Self.row(1, 0, 1), Self.row(2, 0, 1, mute: Self.mask("snare"))],
                                 loop: false))
        let S = rig.stepSamples
        let rec = Recorder(rig)
        var levels: [Float] = []
        while rec.at < 32 * S {
            rec.render(to: rec.at + 512)
            let lv = gdsp_env_levels(rig.engine.streaming.handle, 0)!
            levels += (0..<512).map { lv[$0] }
        }
        #expect(rec.samples(of: "snare") == [0], "no snare hit in the muted row")
        let rises = levels.indices.filter { levels[$0] > 0 && ($0 == 0 || levels[$0 - 1] == 0) }
        #expect(rises == [0, 16 * S], "the envelope fires on the muted row's hit sample")
    }

    // MARK: - Edits while playing

    @Test func playingRowKeepsIdentityUnderEdits() {
        func make() -> EngineRig {
            Self.rig { pv in
                Self.store(pv, 0, length: 16, ["kick": [0]])
                Self.store(pv, 1, length: 16, ["snare": [0]])
                Self.store(pv, 2, length: 16, ["clap": [0]])
                Self.store(pv, 3, length: 16, ["hihat": [0]])
            }
        }
        let a = Self.row(1, 0, 1), b = Self.row(2, 1, 2), c = Self.row(3, 2, 1), d = Self.row(4, 3, 1)
        // Insert a row above the playing row 01 (B, pass 1).
        do {
            let rig = make()
            let S = rig.stepSamples
            Self.startSong(rig, Song(rows: [a, b, c, d], loop: false))
            let rec = Recorder(rig)
            rec.render(to: 20 * S)
            rig.engine.patternView.setSongForTesting(Song(rows: [Self.row(9, 3, 1), a, b, c, d], loop: false),
                                                     mode: true)
            rec.render(to: 70 * S)
            #expect(rec.samples(of: "snare") == [16 * S, 32 * S], "B's second pass still plays")
            #expect(rec.samples(of: "clap") == [48 * S], "then B's successor")
            #expect(rec.samples(of: "hihat") == [64 * S])
        }
        // Delete the playing row mid-pass: the pass finishes, then the row
        // that took its place.
        do {
            let rig = make()
            let S = rig.stepSamples
            Self.startSong(rig, Song(rows: [a, b, c, d], loop: false))
            let rec = Recorder(rig)
            rec.render(to: 20 * S)
            rig.engine.patternView.selectSongRow(b.id)
            rig.engine.patternView.deleteSongRow()
            #expect(rig.engine.patternView.pending.song.rows == [a, c, d])
            rec.render(to: 70 * S)
            #expect(rec.samples(of: "snare") == [16 * S], "the deleted row's pass finishes")
            #expect(rec.samples(of: "clap") == [32 * S], "then the row that took its place")
            #expect(rec.samples(of: "hihat") == [48 * S])
        }
        // Insert above, then (a later step) delete the playing row: the
        // index found at the insert's adoption names the row that took its
        // place (S2), not the row that was there before the insert.
        do {
            let rig = make()
            let S = rig.stepSamples
            Self.startSong(rig, Song(rows: [a, b, c, d], loop: false))
            let rec = Recorder(rig)
            rec.render(to: 18 * S + 100)
            let x = Self.row(9, 3, 1)
            rig.engine.patternView.setSongForTesting(Song(rows: [x, a, b, c, d], loop: false), mode: true)
            rec.render(to: 21 * S + 100)
            rig.engine.patternView.selectSongRow(b.id)
            rig.engine.patternView.deleteSongRow()
            #expect(rig.engine.patternView.pending.song.rows == [x, a, c, d])
            rec.render(to: 70 * S)
            #expect(rec.samples(of: "snare") == [16 * S])
            #expect(rec.samples(of: "kick") == [0], "not the row before the insert")
            #expect(rec.samples(of: "clap") == [32 * S])
            #expect(rec.samples(of: "hihat") == [48 * S])
        }
    }

    /// Undo and redo of a real song edit while the song plays, through
    /// the engine's history, in 512-frame callbacks: delete the playing
    /// row B (pass 1 of 2), undo before its pass ends (B is back under its
    /// id and plays its second pass), redo during that pass (the pass
    /// finishes, then the row that took its place).
    @MainActor @Test func undoRedoOfPlayingRowDeleteWhilePlaying() {
        let rig = Self.rig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0]])
            Self.store(pv, 1, length: 16, ["snare": [0]])
            Self.store(pv, 2, length: 16, ["clap": [0]])
            Self.store(pv, 3, length: 16, ["hihat": [0]])
        }
        let S = rig.stepSamples
        let e = rig.engine, pv = e.patternView
        let a = Self.row(1, 0, 1), b = Self.row(2, 1, 2), c = Self.row(3, 2, 1), d = Self.row(4, 3, 1)
        Self.startSong(rig, Song(rows: [a, b, c, d], loop: false))
        let rec = Recorder(rig)
        rec.render(to: 20 * S)
        #expect(e.positionForTesting.songRowID == b.id)
        pv.selectSongRow(b.id)
        pv.deleteSongRow()
        #expect(pv.pending.song.rows == [a, c, d])
        #expect(e.patternHistory.undoName == "Delete Row")
        rec.render(to: 26 * S)
        e.undo()
        #expect(pv.pending.song.rows == [a, b, c, d], "undo restores B under its id")
        #expect(pv.handoff.latestPublished.song.rows == [a, b, c, d])
        rec.render(to: 36 * S)
        #expect(e.positionForTesting.songRowID == b.id, "B's second pass plays")
        e.redo()
        #expect(pv.pending.song.rows == [a, c, d], "redo deletes B again")
        #expect(pv.handoff.latestPublished.song.rows == [a, c, d])
        rec.render(to: 90 * S)
        #expect(rec.samples(of: "kick") == [0])
        #expect(rec.samples(of: "snare") == [16 * S, 32 * S], "both passes of B")
        #expect(rec.samples(of: "clap") == [48 * S], "then the row that took B's place")
        #expect(rec.samples(of: "hihat") == [64 * S])
        #expect(e.positionForTesting.songEnded, "the song ends after its last row")
        #expect(rec.hits.allSatisfy { $0.sample < 80 * S })
    }

    @Test func repeatsEditAppliesToRemainingPasses() {
        for (editAt, newRepeats) in [(5, 2), (20, 1)] {
            let rig = Self.rig { pv in
                Self.store(pv, 0, length: 16, ["kick": [0]])
                Self.store(pv, 1, length: 16, ["snare": [0]])
            }
            let S = rig.stepSamples
            Self.startSong(rig, Song(rows: [Self.row(1, 0, 4), Self.row(2, 1, 1)], loop: false))
            let rec = Recorder(rig)
            rec.render(to: editAt * S + 100)
            rig.engine.patternView.setSongRowRepeats(newRepeats, id: 1)
            rec.render(to: 64 * S)
            #expect(rec.samples(of: "kick") == [0, 16 * S], "edit at \(editAt) to \(newRepeats)")
            #expect(rec.samples(of: "snare") == [32 * S])
        }
    }

    /// A 6-step keep-running hat in a 16-step pattern: a new row (same
    /// pattern) restarts it, unlike more passes of one row; a PASS event
    /// at every pass start, row starts included.
    @Test func rowStartRestartsPattern() {
        func run(_ rows: [SongRow]) -> (hats: [Int], passes: [Int], S: Int) {
            let rig = Self.rig { pv in
                Self.store(pv, 0, length: 16, ["kick": [0]])
                var r = pv.patternRhythm(0)
                let hat = Self.index("hihat")
                r.tracks[hat].length = 6
                r.tracks[hat].steps[0] = true
                r.tracks[hat].steps[3] = true
                pv.setPatternRhythm(r, at: 0)
            }
            Self.startSong(rig, Song(rows: rows, loop: false))
            let S = rig.stepSamples
            var passes: [Int] = []
            var hats: [Int] = []
            let hat = Int32(Self.index("hihat"))
            for k in 0..<64 {
                rig.render(frames: S)
                if rig.engine.streaming.debugPassEventCount > 0 { passes.append(k) }
                hats += rig.engine.streaming.drainTriggerTap().filter { $0.track == hat }
                    .map { k * S + Int($0.offset) }
            }
            return (hats, passes, S)
        }
        let two = run([Self.row(1, 0, 2), Self.row(2, 0, 2)])
        let one = run([Self.row(1, 0, 4)])
        let S = two.S
        let first = two.hats.filter { $0 < 32 * S }
        let second = two.hats.filter { $0 >= 32 * S }.map { $0 - 32 * S }
        #expect(!first.isEmpty)
        #expect(second == first, "row 01 restarts the pattern")
        #expect(one.hats.filter { $0 >= 32 * S }.map { $0 - 32 * S } != first,
                "one row of 4 passes keeps running")
        #expect(two.passes == [0, 16, 32, 48])
    }

    // MARK: - Loads and mode switches

    /// S18: a load in PATTERN mode while a song plays leaves the song at
    /// once: the loaded pattern starts at its step 1, row mutes end.
    @Test func loadInPatternModeLeavesSong() {
        let rig = Self.rig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0], "snare": [8]])
            Self.store(pv, 1, length: 12, ["snare": [0, 4]])
        }
        let S = rig.stepSamples
        let pv = rig.engine.patternView
        Self.startSong(rig, Song(rows: [Self.row(1, 0, 4, mute: Self.mask("snare"))], loop: false))
        let rec = Recorder(rig)
        rec.render(to: 5 * S + 100)
        pv.batch {
            pv.setSongForTesting(Song(rows: [Self.row(1, 0, 4, mute: Self.mask("snare"))], loop: false),
                                 mode: false)
            pv.playNow(1)
        }
        rec.render(to: 29 * S)
        #expect(rec.samples(of: "snare") == [6 * S, 10 * S, 18 * S, 22 * S])
        #expect(rec.samples(of: "kick") == [0])
        let pos = rig.engine.positionForTesting
        #expect(!pos.songActive)
        #expect(pos.rowMuteMask == 0)
    }

    @Test func modeSwitchWhilePlayingAtPassEnd() {
        // PATTERN -> SONG: the song's start row starts at the playing
        // pattern's wrap.
        do {
            let rig = Self.rig { pv in
                Self.store(pv, 0, length: 16, ["kick": [0]])
                Self.store(pv, 1, length: 16, ["snare": [0]])
                Self.store(pv, 2, length: 12, ["clap": [0]])
            }
            let S = rig.stepSamples
            let rec = Recorder(rig)
            rec.render(to: 5 * S)
            rig.engine.patternView.setSongForTesting(
                Song(rows: [Self.row(20, 1, 1), Self.row(21, 2, 2)], loop: false), mode: true, startRowID: 21)
            rec.render(to: 50 * S)
            #expect(rec.samples(of: "kick") == [0])
            #expect(rec.samples(of: "snare").isEmpty)
            #expect(rec.samples(of: "clap") == [16 * S, 28 * S])
            #expect(rig.engine.positionForTesting.songEnded)
        }
        // SONG -> PATTERN: the playing pattern keeps looping from its wrap,
        // the row mutes end.
        do {
            let rig = Self.rig { pv in
                Self.store(pv, 0, length: 16, ["kick": [0], "hihat": [2]])
            }
            let S = rig.stepSamples
            let song = Song(rows: [Self.row(1, 0, 8, mute: Self.mask("hihat"))], loop: false)
            Self.startSong(rig, song)
            let rec = Recorder(rig)
            rec.render(to: 5 * S)
            rig.engine.patternView.setSongForTesting(song, mode: false)
            rec.render(to: 40 * S)
            #expect(rec.samples(of: "kick") == [0, 16 * S, 32 * S])
            #expect(rec.samples(of: "hihat") == [18 * S, 34 * S])
            #expect(!rig.engine.positionForTesting.songActive)
        }
    }

    /// A pattern queued in PATTERN mode does not survive the switch to
    /// SONG: after SONG -> PATTERN the playing pattern keeps looping.
    @Test func queueDroppedBySongModeSwitch() {
        let rig = Self.rig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0]])
            Self.store(pv, 1, length: 16, ["snare": [0]])
            Self.store(pv, 2, length: 16, ["clap": [0]])
        }
        let S = rig.stepSamples
        let pv = rig.engine.patternView
        pv.setSongForTesting(Song(rows: [Self.row(1, 2, 8)], loop: false), mode: false, startRowID: -1)
        let rec = Recorder(rig)
        rec.render(to: 5 * S)
        pv.queuePattern(1)
        pv.setSongMode(true)
        #expect(pv.queuedPattern == -1, "the switch drops the queue")
        rec.render(to: 20 * S)
        #expect(rig.engine.positionForTesting.songActive)
        pv.setSongMode(false)
        rec.render(to: 50 * S)
        #expect(rec.samples(of: "kick") == [0])
        #expect(rec.samples(of: "clap") == [16 * S, 32 * S, 48 * S], "the song's pattern keeps looping")
        #expect(rec.samples(of: "snare").isEmpty, "the old queue never fires")
        #expect(pv.queuedPattern == -1)
    }

    /// Renders `steps` blocks of one step each: the triggers (absolute
    /// sample, track) and the blocks whose event list holds a PASS event.
    /// Block k ends exactly on step k + 1's boundary, which it processes
    /// (its hits deferred into block k + 1), so a publish made after block
    /// k is adopted at step k + 2.
    static func renderSteps(_ rig: EngineRig, from k0: Int, _ steps: Int)
        -> (hits: [(sample: Int, track: Int)], passes: [Int]) {
        let S = rig.stepSamples
        var hits: [(sample: Int, track: Int)] = []
        var passes: [Int] = []
        for k in k0..<(k0 + steps) {
            rig.render(frames: S)
            if rig.engine.streaming.debugPassEventCount > 0 { passes.append(k) }
            hits += rig.engine.streaming.drainTriggerTap().map { (k * S + Int($0.offset), Int($0.track)) }
        }
        return (hits, passes)
    }

    /// S8: a load in SONG mode with rows while playing enters the song at
    /// its start row at the next boundary: the row's pattern from its step
    /// 1, a PASS event there, the row's mutes latched. Also after the song
    /// end (the load plays again).
    @Test func loadInSongModeEntersStartRow() {
        let clap = Self.index("clap"), hat = Self.index("hihat"), snare = Self.index("snare")
        let rig = Self.rig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0]])
            Self.store(pv, 1, length: 16, ["snare": [0]])
            Self.store(pv, 2, length: 12, ["clap": [0], "hihat": [2]])
        }
        let S = rig.stepSamples
        let pv = rig.engine.patternView
        let song = Song(rows: [Self.row(20, 1, 1), Self.row(21, 2, 2, mute: Self.mask("hihat"))], loop: false)
        let lead = Self.renderSteps(rig, from: 0, 4)
        #expect(lead.hits.map(\.sample) == [0], "PATTERN plays pattern 1 first")
        pv.batch {
            pv.setSongForTesting(song, mode: true, startRowID: 21)
            pv.playNow(0)
        }
        let a = Self.renderSteps(rig, from: 4, 30)
        #expect(a.hits.filter { $0.track == clap }.map(\.sample) == [5 * S, 17 * S],
                "row 21's pattern from its step 1 at the next boundary")
        #expect(a.hits.allSatisfy { $0.track != hat }, "row 21 mutes the hat")
        #expect(a.passes.first == 5, "a PASS event at the load's boundary")
        #expect(rig.engine.positionForTesting.songRowID == 21)
        #expect(rig.engine.positionForTesting.songEnded, "two passes of 12 end at step 29")
        #expect(a.hits.allSatisfy { $0.sample < 29 * S })
        // After the end: a load in SONG mode plays again.
        pv.batch {
            pv.setSongForTesting(song, mode: true, startRowID: 20)
            pv.playNow(0)
        }
        let b = Self.renderSteps(rig, from: 34, 10)
        #expect(b.hits.filter { $0.track == snare }.map(\.sample) == [35 * S])
        #expect(b.passes.first == 35)
        #expect(!rig.engine.positionForTesting.songEnded)
    }

    /// S18: after the song end no wrap re-enters a row, even when the
    /// song is published again with LOOP on.
    @Test func endedSongStaysEndedAtLaterWraps() {
        let rig = Self.rig { pv in Self.store(pv, 0, length: 16, ["kick": [0]]) }
        let S = rig.stepSamples
        Self.startSong(rig, Song(rows: [Self.row(1, 0, 1)], loop: false))
        let rec = Recorder(rig)
        rec.render(to: 18 * S)
        #expect(rig.engine.positionForTesting.songEnded)
        rig.engine.patternView.setSongForTesting(Song(rows: [Self.row(1, 0, 1), Self.row(2, 0, 1)], loop: true),
                                                 mode: true)
        rec.render(to: 70 * S)
        #expect(rec.hits.map(\.sample) == [0], "no trigger after the end")
        #expect(rig.engine.positionForTesting.songEnded)
    }

    /// Play from a selected row mid-song (`prepareTransport`, s > 0): the
    /// clock is at the row's song position (32 steps) at the first sample,
    /// the first boundary is step 32 and local step 0, and the row's hit
    /// plays at sample 0.
    @Test func startAtStepPlacesClock() {
        let rig = Self.rig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0]])
            Self.store(pv, 1, length: 12, ["snare": [0]])
        }
        rig.engine.patternView.setSongForTesting(Song(rows: [Self.row(1, 0, 2), Self.row(2, 1, 1)], loop: false),
                                                 mode: true, startRowID: 2)
        rig.engine.prepareTransport(limiterCeiling: nil)
        #expect(rig.engine.positionForTesting.gridSteps(afterFrames: 0) == 32)
        #expect(rig.engine.positionForTesting.songRowID == 2)
        _ = rig.engine.streaming.drainTriggerTap()
        rig.render(frames: 100)                  // the first boundary only
        let hits = rig.engine.streaming.drainTriggerTap()
        let pos = rig.engine.positionForTesting
        #expect(pos.stepsElapsed == 32)
        #expect(pos.localElapsed == 0)
        #expect(pos.rowSteps == 0)
        #expect(hits.map(\.offset) == [0])
        #expect(hits.map { Int($0.track) } == [Self.index("snare")])
    }
}
