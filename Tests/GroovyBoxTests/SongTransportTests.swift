import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Play in SONG mode (Song mode, Task 3): Play starts at the selected row
/// with the clock at the row's song position and synced LFOs (S&H
/// included) and the modulation they leave (mix ramps, track filters)
/// as a play from row 00 has them there (S6); the poll reports the song
/// position and stops the transport at the song end (S7, S9); an empty
/// song cannot play.
@Suite("Song transport")
@MainActor
struct SongTransportTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    static func row(_ id: Int, _ pattern: Int, _ repeats: Int, mute: Int = 0) -> SongRow {
        SongRow(id: id, pattern: pattern, repeats: repeats, muteMask: mute)
    }

    static func store(_ pv: PatternView, _ i: Int, length: Int, _ hits: [String: [Int]]) {
        PatternSwitchTests.storePattern(pv, i, length: length,
                                        hits.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0, Float(0.8)) }) })
    }

    /// Straight groove, 180 BPM (S19), no chokes; transport on a
    /// `NullAudioOutput` so the real `start` / `stop` run.
    static func playableRig(_ configure: @escaping (PatternView) -> Void) -> EngineRig {
        let rig = PatternSwitchTests.rig(groove: "Straight", configure)
        rig.engine.audioOutputForTesting = NullAudioOutput()
        rig.engine.isReady = true
        return rig
    }

    /// One block of `frames` samples: the mix and two tracks' post-FX
    /// buffers.
    struct Block: Equatable {
        var left: [Float], right: [Float]
        var trackA: [Float], trackB: [Float]
    }

    static func renderBlock(_ rig: EngineRig, frames: Int, a: Int, b: Int) -> Block {
        rig.render(frames: frames)
        let l = Array(UnsafeBufferPointer(start: rig.left, count: frames))
        let r = Array(UnsafeBufferPointer(start: rig.right, count: frames))
        let ta = rig.engine.testTrackBuffer(a, frames: frames)
        let tb = rig.engine.testTrackBuffer(b, frames: frames)
        return Block(left: l, right: r, trackA: ta.l + ta.r, trackB: tb.l + tb.r)
    }

    static func maxDiff(_ x: [Float], _ y: [Float]) -> Float {
        zip(x, y).reduce(0) { max($0, abs($1.0 - $1.1)) }
    }

    static func peak(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }

    // MARK: - Play from a row: bit-identical to reaching it from row 00

    /// Rows 00 / 01 / 02: kick and snare, a silent row 01 (32 steps, long
    /// enough for row 00's voices to end), then kick and snare again. A
    /// synced square LFO (1/2, phase 0.3) on the kick's GAIN, a synced S&H
    /// (1/4, phase 0.3) on the snare's filter FREQ; no delay or reverb
    /// (no FX tails). The same engine first plays from row 00 well past
    /// row 02's start (so its mix ramps and filters are left on other
    /// values), then plays from row 02.
    ///
    /// Equal: the kick (no filter) sample for sample; the snare and the
    /// mix within 1e-5 (measured about 3e-6), because the track filter
    /// adds a -120 dBFS dither whose stream position differs (a prime
    /// resets it; the filter of a play from row 00 has been running since
    /// its start). Without the filter prime the snare is off by far more.
    /// The master chain is left at its defaults: it adds no difference.
    @Test func playFromRow02BitIdenticalToReachedFromRow00() {
        let kick = Self.index("kick"), snare = Self.index("snare")
        let rig = Self.playableRig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0, 8], "snare": [4, 12]])
            Self.store(pv, 1, length: 16, [:])
            Self.store(pv, 2, length: 16, ["kick": [0, 6, 10], "snare": [0, 4, 12]])
            var ui = pv.trackFX("snare")
            ui.filterOn = true
            ui.filterFreq = 1200
            pv.setTrackFX("snare", ui)
        }
        let e = rig.engine, pv = e.patternView
        e.applyAllTrackFX()
        let square = e.lfos[0], sh = e.lfos[1]
        square.batch {
            square.enabled = true
            square.shape = .square
            square.rateMode = .sync
            square.division = .half
            square.phaseOffset = 0.3
            square.bindings = [LFOBinding(target: LFOTarget(trackIndex: kick, kind: .gain), amount: 0.4)]
        }
        sh.batch {
            sh.enabled = true
            sh.shape = .sampleHold
            sh.rateMode = .sync
            sh.division = .quarter
            sh.phaseOffset = 0.3
            sh.bindings = [LFOBinding(target: LFOTarget(trackIndex: snare, kind: .filterFreq), amount: 0.6)]
        }
        e.sampleHoldSeedSource = { 0x5EED_0F_50_46 }
        let song = Song(rows: [Self.row(1, 0, 1), Self.row(2, 1, 2), Self.row(3, 2, 2)], loop: false)
        pv.setSongForTesting(song, mode: true)
        let S = rig.stepSamples
        let rowStart = 48

        // From row 00 through step 68, where the square is high (it is low
        // at step 48) and the S&H has drawn 5 more levels.
        e.prepareTransport(limiterCeiling: nil)
        var reference: [Block] = []
        for _ in 0..<68 { reference.append(Self.renderBlock(rig, frames: S, a: kick, b: snare)) }
        let stale = e.mixRampsForTesting[kick]
        #expect(Self.peak(reference[rowStart - 1].trackA) == 0, "row 00's kick has ended before row 02")

        // From row 02.
        pv.selectSongRow(3)
        e.prepareTransport(limiterCeiling: nil)
        #expect(e.positionForTesting.gridSteps(afterFrames: 0) == Double(rowStart))
        #expect(e.mixRampsForTesting[kick].gain1 != stale.gain1, "the prime moved the kick's ramp")
        for i in 0..<20 {
            let got = Self.renderBlock(rig, frames: S, a: kick, b: snare)
            let want = reference[rowStart + i]
            #expect(got.trackA == want.trackA, "block \(i): kick differs by \(Self.maxDiff(got.trackA, want.trackA))")
            #expect(Self.maxDiff(got.trackB, want.trackB) < 1e-5, "block \(i): snare differs")
            #expect(Self.maxDiff(got.left, want.left) < 1e-5, "block \(i): mix L differs")
            #expect(Self.maxDiff(got.right, want.right) < 1e-5, "block \(i): mix R differs")
        }
        let kickRow2 = reference[rowStart..<(rowStart + 16)].flatMap(\.trackA)
        let snareRow2 = reference[rowStart..<(rowStart + 16)].flatMap(\.trackB)
        #expect(Self.peak(kickRow2) > 0.05 && Self.peak(snareRow2) > 0.05, "row 02 is audible")
    }

    /// The square LFO's mix ramp at a row start: the primed play's first
    /// block ramps from the value at the start position, which is what the
    /// play from row 00 had there (not the stale value of the last play).
    @Test func midSongStartPrimesMixRampFromStartPosition() {
        let kick = Self.index("kick")
        let rig = Self.playableRig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0]])
            Self.store(pv, 1, length: 16, ["kick": [0]])
        }
        let e = rig.engine, pv = e.patternView
        let lfo = e.lfos[0]
        lfo.batch {
            lfo.enabled = true
            lfo.shape = .square
            lfo.rateMode = .sync
            lfo.division = .quarter
            lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: kick, kind: .gain), amount: 0.4)]
        }
        pv.setSongForTesting(Song(rows: [Self.row(1, 0, 1), Self.row(2, 1, 1)], loop: false), mode: true)
        let S = rig.stepSamples
        e.prepareTransport(limiterCeiling: nil)
        for _ in 0..<16 { rig.render(frames: S) }
        let atRowStart = e.mixRampsForTesting[kick]
        for _ in 0..<2 { rig.render(frames: S) }       // leave the ramps elsewhere (step 18)
        pv.selectSongRow(2)
        e.prepareTransport(limiterCeiling: nil)
        let primed = e.mixRampsForTesting[kick]
        #expect(primed.active)
        #expect(primed.gain1 == atRowStart.gain1)
        #expect(primed.pan1 == atRowStart.pan1 && primed.spread1 == atRowStart.spread1)
    }

    // MARK: - LFO priming

    /// `primeSyncedStart(gridSteps: s)` leaves a synced LFO as ticking
    /// from grid 0 in 64-frame blocks does at `s` (phase, cycle count,
    /// S&H generator and held value), and both tick on identically.
    @Test func primeSyncedStartMatchesTickingFromZero() {
        let S = 3675                                   // 180 BPM
        let seed: UInt64 = 0xC0FFEE
        func configured(_ shape: LFOShape, _ division: LFODivision, _ offset: Double) -> LFO {
            let lfo = LFO()
            lfo.batch {
                lfo.enabled = true
                lfo.shape = shape
                lfo.rateMode = .sync
                lfo.division = division
                lfo.phaseOffset = offset
            }
            lfo.reseedSampleHold(seed)
            return lfo
        }
        /// Grid position after `frames` samples from the start.
        func grid(_ frames: Int) -> Double {
            Double(frames / S) + Double(frames % S) / Double(S)
        }
        for shape in [LFOShape.sine, .square, .sampleHold] {
            for division in [LFODivision.bars4, .quarter, .sixteenth, .thirtySecond] {
                for offset in [0, 0.3, 0.75] {
                    for s in [0, 7, 48, 133] {
                        let tag = "\(shape) \(division) \(offset) at \(s)"
                        let ref = configured(shape, division, offset)
                        ref.phase = 0
                        ref.lastGridCycles = 0
                        var at = 0
                        while at < s * S {
                            let n = min(64, s * S - at)
                            at += n
                            _ = ref.tick(frames: n, sampleRate: 44100, bpm: 180, gridSteps: grid(at))
                        }
                        let primed = configured(shape, division, offset)
                        primed.primeSyncedStart(gridSteps: Double(s), seed: seed)
                        if s > 0 {
                            #expect(primed.phase == ref.phase, "\(tag): phase")
                            #expect(primed.lastGridCycles == ref.lastGridCycles, "\(tag): cycles")
                            #expect(primed.sampleHoldValue == ref.sampleHoldValue, "\(tag): held")
                            #expect(primed.appliedSampleHoldSeed == seed, "\(tag): seed applied")
                        }
                        var same = true
                        for _ in 0..<400 {
                            at += 64
                            let a = ref.tick(frames: 64, sampleRate: 44100, bpm: 180, gridSteps: grid(at))
                            let b = primed.tick(frames: 64, sampleRate: 44100, bpm: 180, gridSteps: grid(at))
                            if a != b || ref.sampleHoldValue != primed.sampleHoldValue { same = false; break }
                        }
                        #expect(same, "\(tag): ticks on differently")
                    }
                }
            }
        }
    }

    // MARK: - Song position and song end

    /// The poll's elapsed time at each row start equals
    /// `SongTiming.rowStartSamples`, in the block containing that sample;
    /// the song end stops the transport in the poll after the block
    /// containing `totalSamples`.
    @Test func rowTimesEqualRenderedLength() {
        let rig = Self.playableRig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0]])
            Self.store(pv, 1, length: 12, ["snare": [0]])
            Self.store(pv, 2, length: 16, ["clap": [0]])
        }
        let e = rig.engine, pv = e.patternView
        let song = Song(rows: [Self.row(10, 0, 2), Self.row(11, 1, 1), Self.row(12, 2, 3)], loop: false)
        pv.setSongForTesting(song, mode: true)
        let S = rig.stepSamples
        let lengths = { (p: Int) in pv.pending.songMasterLength(ofPattern: p) }
        let starts = (0..<3).map { SongTiming.rowStartSamples(song: song, upTo: $0, stepSamples: S, masterLength: lengths) }
        let total = SongTiming.totalSamples(song: song, stepSamples: S, masterLength: lengths)
        #expect(starts == [0, 32 * S, 44 * S] && total == 92 * S)
        #expect(total % 512 != 0)

        e.start()
        #expect(e.isPlaying)
        #expect(e.playingSongRow == -1 && e.songElapsedSamples == -1)
        var seen: [Int: (block: Int, elapsed: Int)] = [:]
        var stoppedAfter = -1
        var block = 0
        while e.isPlaying && block < 1000 {
            rig.render(frames: 512)
            e.pollAudioThread()
            if e.isPlaying, seen[e.playingSongRow] == nil {
                seen[e.playingSongRow] = (block, e.songElapsedSamples)
            }
            if !e.isPlaying { stoppedAfter = block }
            block += 1
        }
        for r in 0..<3 {
            let hit = seen[r]
            #expect(hit?.elapsed == starts[r], "row \(r) elapsed")
            #expect(hit?.block == starts[r] / 512, "row \(r) reported in the block containing its start")
        }
        #expect(stoppedAfter == total / 512, "song end in the block containing totalSamples")
        #expect(e.playingSongRow == -1 && e.songElapsedSamples == -1)
    }

    @Test func songElapsedFollowsSteps() {
        let rig = Self.playableRig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0]])
            Self.store(pv, 1, length: 12, ["snare": [0]])
        }
        let e = rig.engine, pv = e.patternView
        pv.setSongForTesting(Song(rows: [Self.row(1, 0, 2), Self.row(2, 1, 1)], loop: false), mode: true)
        pv.selectSongRow(2)
        let S = rig.stepSamples
        e.start()
        rig.render(samples: 5 * S + 10, frames: 512)
        e.pollAudioThread()
        #expect(e.playingSongRow == 1)
        #expect(e.songElapsedSamples == 32 * S + 5 * S, "row start plus whole steps since it")
    }

    /// The poll clamps the callback's row index to the rows as edited
    /// now: after the playing last row is deleted, elapsed is the song's
    /// total so far (no crash, no stale row).
    @Test func elapsedClampedAfterDelete() {
        let rig = Self.playableRig { pv in Self.store(pv, 0, length: 16, ["kick": [0]]) }
        let e = rig.engine, pv = e.patternView
        let rows = [Self.row(1, 0, 1), Self.row(2, 0, 1), Self.row(3, 0, 1)]
        pv.setSongForTesting(Song(rows: rows, loop: false), mode: true)
        pv.selectSongRow(3)
        let S = rig.stepSamples
        e.start()
        rig.render(samples: 2 * S + 10, frames: 512)
        pv.setSongForTesting(Song(rows: [rows[0]], loop: false), mode: true)
        e.pollAudioThread()
        #expect(e.playingSongRow == 2, "the callback still reports row 02 until it adopts the edit")
        #expect(e.songElapsedSamples == 16 * S + 2 * S, "row start clamped to the rows left")
        e.stop()
    }

    @Test func songEndStopsTransport() {
        let rig = Self.playableRig { pv in
            Self.store(pv, 0, length: 16, ["kick": [0, 15], "snare": [15]])
        }
        let e = rig.engine, pv = e.patternView
        pv.setSongForTesting(Song(rows: [Self.row(1, 0, 1)], loop: false), mode: true)
        let S = rig.stepSamples
        e.start()
        rig.render(samples: 16 * S + 600, frames: 512)
        #expect(e.positionForTesting.songEnded)
        #expect(e.songStateForTesting >= 0)
        // The meter poll runs the playhead poll first; it stops the
        // transport and the meters stay reset (no update after the stop).
        e.meterUiState.tickForTesting(dt: 1.0 / 30.0)
        #expect(!e.isPlaying)
        #expect(e.songStateForTesting == -1)
        #expect(e.playingSongRow == -1)
        #expect(e.meterUiState.trackMeters == Array(repeating: MeterUiState.MeterValues(), count: 6),
                "no meter update after the poll stopped the transport")
        #expect(e.meterUiState.masterLeft == MeterUiState.MeterValues())

        // LOOP keeps playing past the end, back at row 00.
        pv.setSongForTesting(Song(rows: [Self.row(1, 0, 1)], loop: true), mode: true)
        e.start()
        rig.render(samples: 20 * S, frames: 512)
        e.meterUiState.tickForTesting(dt: 1.0 / 30.0)
        #expect(e.isPlaying)
        #expect(e.playingSongRow == 0)
        #expect(e.songElapsedSamples == 4 * S, "elapsed counts from row 00 again")
    }

    @Test func emptySongCannotPlay() {
        let rig = Self.playableRig { pv in Self.store(pv, 0, length: 16, ["kick": [0]]) }
        let e = rig.engine, pv = e.patternView
        let output = NullAudioOutput()
        e.audioOutputForTesting = output
        #expect(e.canPlay, "PATTERN mode plays")
        pv.setSongMode(true)
        #expect(pv.songMode && pv.handoff.latestPublished.songMode)
        #expect(!e.canPlay, "SONG mode with no rows")
        e.start()
        #expect(!e.isPlaying)
        #expect(output.startCount == 0)
        pv.setSongForTesting(Song(rows: [Self.row(1, 0, 1)], loop: false), mode: true)
        #expect(e.canPlay)
        e.start()
        #expect(e.isPlaying)
        e.stop()
        pv.setSongMode(false)
        #expect(!pv.handoff.latestPublished.songMode)
    }

    /// PATTERN mode and SONG from row 00 keep the old start: synced phases
    /// at 0, the seed adopted by the first tick, the clock at -1.
    @Test func patternModeStartUnchanged() {
        for songMode in [false, true] {
            let rig = Self.playableRig { pv in Self.store(pv, 0, length: 16, ["kick": [0]]) }
            let e = rig.engine, pv = e.patternView
            let lfo = e.lfos[0]
            lfo.batch {
                lfo.shape = .sampleHold
                lfo.rateMode = .sync
                lfo.phaseOffset = 0.75
            }
            lfo.phase = 0.4
            lfo.lastGridCycles = 9
            e.sampleHoldSeedSource = { 77 }
            if songMode {
                pv.setSongForTesting(Song(rows: [Self.row(1, 0, 1), Self.row(2, 0, 1)], loop: false), mode: true)
            }
            e.prepareTransport(limiterCeiling: nil)
            let pos = e.positionForTesting
            #expect(pos.stepsElapsed == -1 && pos.step == -1 && pos.sampleInStep == pos.stepSamples)
            #expect(pos.patternStart == 0 && pos.songActive == songMode)
            #expect(lfo.phase == 0 && lfo.lastGridCycles == 0)
            #expect(lfo.appliedSampleHoldSeed != 77, "the first tick adopts the seed, as before")
            #expect(lfo.sampleHoldSeed == 77)
            #expect(e.songStateForTesting == -1)
            rig.render(frames: 256)
            #expect(lfo.appliedSampleHoldSeed == 77)
            #expect((e.songStateForTesting >= 0) == songMode)
        }
    }

    @Test func selectedRowKeptValidOnDelete() {
        let pv = PatternView()
        let rows = [Self.row(1, 0, 1), Self.row(2, 0, 1), Self.row(3, 0, 1)]
        pv.setSongForTesting(Song(rows: rows, loop: false), mode: true)
        pv.selectSongRow(2)
        #expect(pv.selectedSongRow == 2 && pv.handoff.latestPublished.songStartRowID == 2)
        pv.deleteSongRow()
        #expect(pv.pending.song.rows == [rows[0], rows[2]])
        #expect(pv.selectedSongRow == 3, "the row that took its place")
        pv.deleteSongRow()
        #expect(pv.selectedSongRow == 1, "else the last row")
        #expect(pv.handoff.latestPublished.songStartRowID == 1)
        pv.deleteSongRow()
        #expect(pv.pending.song.rows.isEmpty)
        #expect(pv.selectedSongRow == nil && pv.handoff.latestPublished.songStartRowID == -1)
        pv.selectSongRow(42)
        #expect(pv.selectedSongRow == nil, "an id not in the song selects nothing")
    }
}
