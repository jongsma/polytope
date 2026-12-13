import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Song export (Song mode, Task 6): the song renders from row 00 through
/// `OfflineRender.renderSong`, mix or stems, always RING OUT, and equals
/// playback started by Play in SONG mode from row 00 (the
/// export-matches-playback rule); it is unavailable past 30 minutes
/// (`ExportLength.songCapSeconds`); MIDI writes every repeat and leaves
/// out row-muted notes; the export sheet's SOURCE defaults (S13).
@Suite("Song export")
@MainActor
struct SongExportTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }
    static let all = Array(Const.tracks.indices)

    static func row(_ id: Int, _ pattern: Int, _ repeats: Int, mute: Int = 0) -> SongRow {
        SongRow(id: id, pattern: pattern, repeats: repeats, muteMask: mute)
    }

    /// A 180 BPM straight rig (S19) with `configure` applied, the song set
    /// in SONG mode with row 00 selected, then the real Play path
    /// (`prepareTransport`) and the live filters primed as RING OUT primes
    /// its own (the `OfflineRenderTests` convention: Play keeps the
    /// unmodulated prime).
    static func songRig(_ song: Song, setup: (SequencerEngine) -> Void = { _ in },
                        _ configure: @escaping (PatternView) -> Void) -> EngineRig {
        let rig = PatternSwitchTests.rig(groove: "Straight", configure)
        let e = rig.engine
        setup(e)
        e.applyAllTrackFX()
        e.sampleHoldSeedSource = { 0x5EED_50_46 }
        e.patternView.setSongForTesting(song, mode: true, startRowID: song.rows.first?.id ?? -1)
        e.prepareTransport(limiterCeiling: Preferences.shared.safetyClipCeiling)
        OfflineRenderTests.primeLiveFilters(e)
        OfflineRenderTests.primeLiveFiltersForRingOut(e)
        return rig
    }

    /// Playback in whole 512-frame callbacks through `samples` (the last
    /// callback trimmed): the mix and every track's stem as an export
    /// records it (post-FX, soft clipped).
    static func playback(_ rig: EngineRig, samples: Int)
        -> (mix: StereoBuffer, stems: [StereoBuffer]) {
        let b = OfflineRender.blockSize
        var mix = StereoBuffer(left: [], right: [])
        var stems = Const.tracks.map { StereoBuffer(left: [], right: [], name: $0) }
        var done = 0
        while done < samples {
            rig.render(frames: b)
            let n = min(b, samples - done)
            mix.left += UnsafeBufferPointer(start: rig.left, count: n)
            mix.right += UnsafeBufferPointer(start: rig.right, count: n)
            for t in Const.tracks.indices {
                let buf = rig.engine.testTrackBuffer(t, frames: n)
                stems[t].left += buf.l.map { gdsp_portable_tanh($0) * Const.softClipCeiling }
                stems[t].right += buf.r.map { gdsp_portable_tanh($0) * Const.softClipCeiling }
            }
            done += n
        }
        return (mix, stems)
    }

    static func head(_ x: StereoBuffer, _ n: Int) -> StereoBuffer {
        StereoBuffer(left: Array(x.left.prefix(n)), right: Array(x.right.prefix(n)), name: x.name)
    }

    static func peak(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }

    /// The three-row song: row 00 plays pattern 01 twice (kick, snare
    /// through a filter and a 1 s FDN reverb), row 01 pattern 02 once (12
    /// steps: kick and hihat, the kick row-muted), row 02 pattern 03 once
    /// (16 steps, kick and a late snare). Synced LFOs: the kick's PAN
    /// (1/2) and the snare's filter FREQ (1/4).
    static let threeRowSong = Song(rows: [Self.row(1, 0, 2), Self.row(2, 1, 1, mute: 1 << index("kick")),
                                          Self.row(3, 2, 1)], loop: false)

    static func threeRowRig() -> EngineRig {
        songRig(threeRowSong, setup: { e in
            OfflineRenderTests.editFX(e, "snare") {
                $0.filterOn = true; $0.filterFreq = 1500
                $0.reverbType = 1; $0.rvDecay = 1
            }
            OfflineRenderTests.bind(e.lfos[0], track: "kick", .pan, amount: 0.5, sync: .half)
            OfflineRenderTests.bind(e.lfos[1], track: "snare", .filterFreq, amount: 0.5, sync: .quarter)
        }) { pv in
            SongTransportTests.store(pv, 0, length: 16, ["kick": [0, 8], "snare": [4, 12]])
            SongTransportTests.store(pv, 1, length: 12, ["kick": [0, 6], "hihat": [0, 3, 6, 9]])
            SongTransportTests.store(pv, 2, length: 16, ["kick": [0, 4, 8, 12], "snare": [14]])
        }
    }

    // MARK: - Export equals playback

    @Test func songExportEqualsPlaybackFromRow00() {
        let rig = Self.threeRowRig()
        let e = rig.engine
        let S = rig.stepSamples
        let N = (32 + 12 + 16) * S
        #expect(e.patternView.pending.songTotalSamples == N)
        let mixSnap = e.makeExportSnapshot(dry: false)
        let stemSnap = e.makeExportSnapshot(dry: false)

        let mix = OfflineRender.renderSong(mixSnap, trackIndices: Self.all, output: .mix, progress: nil)
        let stems = OfflineRender.renderSong(stemSnap, trackIndices: Self.all, output: .stems, progress: nil)
        let live = Self.playback(rig, samples: N)

        guard let file = mix?.first, let stems else {
            Issue.record("the song export rendered nothing")
            return
        }
        #expect(file.left.count > N, "RING OUT: the reverb rings past the song end")
        #expect(OfflineRenderTests.maxDiff(Self.head(file, N), live.mix) <= 1e-4)
        #expect(stems.count == Const.tracks.count)
        for (t, stem) in stems.enumerated() {
            #expect(stem.name == Const.tracks[t])
            #expect(stem.left.count == stems[0].left.count, "every stem of one export has one length")
            #expect(stem.left.count > N)
            #expect(OfflineRenderTests.maxDiff(Self.head(stem, N), live.stems[t]) <= 1e-4, "stem \(stem.name)")
        }

        // Guards: the case lands. Every row is audible; the row-muted kick
        // is silent in row 01 (its row-00 tail has died) and plays in row
        // 02; the hihat plays only in row 01.
        let kick = Self.index("kick"), hihat = Self.index("hihat")
        #expect(Self.peak(Array(live.mix.left[0..<(32 * S)])) > 0.05)
        #expect(Self.peak(Array(live.stems[hihat].left[(32 * S)..<(44 * S)])) > 0.05, "row 01 plays")
        #expect(Self.peak(Array(live.stems[kick].left[(40 * S)..<(44 * S)])) < 1e-3, "the row mute holds")
        #expect(Self.peak(Array(live.stems[kick].left[(44 * S)..<N])) > 0.05, "row 02 plays")
        #expect(Self.peak(Array(live.stems[hihat].left[(46 * S)..<N])) < 1e-3, "the hihat ends with row 01")
    }

    // MARK: - Length

    /// Row 00 plays the kick on step 0; row 01 is an empty pattern, so the
    /// song ends in silence.
    static func silentEndRig() -> EngineRig {
        songRig(Song(rows: [Self.row(1, 0, 1), Self.row(2, 1, 2)], loop: false)) { pv in
            SongTransportTests.store(pv, 0, length: 16, ["kick": [0]])
            SongTransportTests.store(pv, 1, length: 16, [:])
        }
    }

    @Test func songExportPreTailLengthIsTotal() {
        // Ends in silence: exactly the song.
        let quiet = Self.silentEndRig()
        let total = quiet.engine.patternView.pending.songTotalSamples
        #expect(total == 48 * quiet.stepSamples)
        let quietFile = OfflineRender.renderSong(quiet.engine.makeExportSnapshot(dry: false),
                                                 trackIndices: Self.all, output: .mix, progress: nil)?.first
        #expect(quietFile?.left.count == total)
        #expect(Self.peak(quietFile?.left ?? []) > 0.05, "the kick sounds")
        // The background export renders the song for a Song request.
        let request = ExportRequest(trackIndices: Self.all, length: .longestTrack, repetitions: 3,
                                    tail: .loop, dry: false, format: .wav16,
                                    destination: .mix(URL(fileURLWithPath: "/tmp/x.wav")), source: .song)
        let background = BackgroundExport.render(quiet.engine.makeExportSnapshot(dry: false), request,
                                                 progress: nil)?.first
        #expect(background?.left.count == total)
        #expect(background?.left == quietFile?.left)
        // BYPASS FX: exactly the song as well.
        let dry = OfflineRender.renderSong(quiet.engine.makeExportSnapshot(dry: true),
                                           trackIndices: Self.all, output: .mix, progress: nil)?.first
        #expect(dry?.left.count == total)

        // A ringing tail (the last row's late snare through a reverb):
        // longer, and the song part equals playback.
        let ringing = Self.songRig(Song(rows: [Self.row(1, 0, 1), Self.row(2, 1, 1)], loop: false), setup: { e in
            OfflineRenderTests.editFX(e, "snare") { $0.reverbType = 1; $0.rvDecay = 1 }
        }) { pv in
            SongTransportTests.store(pv, 0, length: 16, ["kick": [0]])
            SongTransportTests.store(pv, 1, length: 8, ["snare": [7]])
        }
        let N = ringing.engine.patternView.pending.songTotalSamples
        #expect(N == 24 * ringing.stepSamples)
        let file = OfflineRender.renderSong(ringing.engine.makeExportSnapshot(dry: false),
                                            trackIndices: Self.all, output: .mix, progress: nil)?.first
        let live = Self.playback(ringing, samples: N)
        #expect((file?.left.count ?? 0) > N)
        if let file {
            #expect(OfflineRenderTests.maxDiff(Self.head(file, N), live.mix) <= 1e-4)
        }
    }

    /// The export ignores the selected row and LOOP (S13): with row 02
    /// selected, LOOP on and the transport placed there by Play, the
    /// export equals the row-00, LOOP-off export bit for bit, and a song
    /// that ends in silence is still exactly the song long.
    @Test func songExportIgnoresStartRowAndLoop() {
        func placed(_ rig: EngineRig, _ song: Song, startRowID: Int) {
            var looped = song
            looped.loop = true
            let e = rig.engine
            e.patternView.setSongForTesting(looped, mode: true, startRowID: startRowID)
            e.prepareTransport(limiterCeiling: Preferences.shared.safetyClipCeiling)
            #expect(e.patternView.pending.songStartRowID == startRowID)
            #expect(e.patternView.pending.song.loop)
            #expect(e.positionForTesting.songRowID == startRowID, "Play placed the song at the row")
        }
        // The three-row song (reverb ring-out, synced LFOs).
        let reference = OfflineRender.renderSong(Self.threeRowRig().engine.makeExportSnapshot(dry: false),
                                                 trackIndices: Self.all, output: .mix, progress: nil)?.first
        let rig = Self.threeRowRig()
        placed(rig, Self.threeRowSong, startRowID: 3)
        let file = OfflineRender.renderSong(rig.engine.makeExportSnapshot(dry: false),
                                            trackIndices: Self.all, output: .mix, progress: nil)?.first
        let N = rig.engine.patternView.pending.songTotalSamples
        #expect((reference?.left.count ?? 0) > N)
        #expect(Self.peak(reference?.left ?? []) > 0.05)
        #expect(file?.left == reference?.left)
        #expect(file?.right == reference?.right)

        // A song that ends in silence: exactly N long, equal to row 00.
        let quietRef = OfflineRender.renderSong(Self.silentEndRig().engine.makeExportSnapshot(dry: false),
                                                trackIndices: Self.all, output: .mix, progress: nil)?.first
        let quiet = Self.silentEndRig()
        placed(quiet, Song(rows: [Self.row(1, 0, 1), Self.row(2, 1, 2)], loop: false), startRowID: 2)
        let total = quiet.engine.patternView.pending.songTotalSamples
        let quietFile = OfflineRender.renderSong(quiet.engine.makeExportSnapshot(dry: false),
                                                 trackIndices: Self.all, output: .mix, progress: nil)?.first
        #expect(quietFile?.left.count == total)
        #expect(Self.peak(quietFile?.left ?? []) > 0.05, "row 00's kick is in the file")
        #expect(quietFile?.left == quietRef?.left)
    }

    @Test func songExportReportsProgressAndCancels() {
        let rig = Self.silentEndRig()
        let total = rig.engine.patternView.pending.songTotalSamples
        final class Box: @unchecked Sendable { var reports: [Double] = [] }
        let box = Box()
        let progress = ExportProgress { box.reports.append($0) }
        _ = OfflineRender.renderSong(rig.engine.makeExportSnapshot(dry: false), trackIndices: Self.all,
                                     output: .mix, progress: progress)
        // The budget is the song plus the RING OUT cap; the end reports it all.
        let budget = Double(total + OfflineRender.ringOutCapSeconds * Const.sampleRate)
        #expect(abs((box.reports.first ?? 0) - Double(OfflineRender.blockSize) / budget) < 1e-9)
        #expect(box.reports.last == 1)

        let cancelled = ExportProgress()
        _ = cancelled.cancel()
        #expect(OfflineRender.renderSong(rig.engine.makeExportSnapshot(dry: false), trackIndices: Self.all,
                                         output: .mix, progress: cancelled) == nil)
    }

    // MARK: - 30-minute cap

    @Test func songExportUnavailablePast30Minutes() {
        #expect(ExportLength.songCapSeconds == 1800)
        let cap = 1800 * Const.sampleRate
        let step = SequencerPosition.stepSamples(bpm: 120)
        #expect(ExportLength.songAvailable(totalSamples: cap))
        #expect(!ExportLength.songAvailable(totalSamples: cap + step))

        // The sheet model: a song of exactly 30 minutes at 60 BPM (11025
        // samples a step, 7200 steps) is offered; a longer one is
        // disabled, with the note.
        var p = SequencerPattern()
        p.bpm = 60
        let S = SequencerPosition.stepSamples(bpm: 60)
        #expect(S == 11025)
        // Pattern 01 is 16 steps (the default): 450 passes = 7200 steps.
        p.song = Song(rows: (0..<7).map { Self.row($0, 0, 64) } + [Self.row(7, 0, 2)], loop: false)
        #expect(p.songTotalSamples == cap)
        #expect(ExportView.songOffered(p))
        #expect(ExportView.songEnabled(p))
        #expect(ExportView.songCapNote(p) == nil)

        var over = p
        over.tracks[0].length = 17
        over.preparePublished(stepSamples: S)
        #expect(over.songTotalSamples > cap)
        #expect(ExportView.songOffered(over))
        #expect(!ExportView.songEnabled(over))
        let minutes = over.songTotalSamples / Const.sampleRate
        let text = String(format: "%02d:%02d", minutes / 60, minutes % 60)
        #expect(ExportView.songCapNote(over) == "Song export is limited to 30 minutes (this song is \(text))")
        // Preselection never picks a disabled Song.
        over.songMode = true
        #expect(ExportView.initialSource(over) == .pattern)
    }

    /// `renderSong` guards the cap itself: a song past 30 minutes renders
    /// nothing (an empty mix, empty stems) and never starts the render
    /// (one progress report, the finished one; no reservation).
    @Test func songRenderRefusesPast30Minutes() {
        // 180 BPM: 3675 samples a step, the cap is 21600 steps; 22 rows of
        // 64 passes of 16 steps are 22528.
        let song = Song(rows: (0..<22).map { Self.row($0, 0, 64) }, loop: false)
        let rig = Self.songRig(song) { pv in
            SongTransportTests.store(pv, 0, length: 16, ["kick": [0]])
        }
        let total = rig.engine.patternView.pending.songTotalSamples
        #expect(total == 22528 * rig.stepSamples)
        #expect(!ExportLength.songAvailable(totalSamples: total))
        for output in [OfflineRender.Output.mix, .stems] {
            final class Box: @unchecked Sendable {
                var reports: [Double] = []
                var progress: ExportProgress?
            }
            let box = Box()
            let progress = ExportProgress { f in
                box.reports.append(f)
                _ = box.progress?.cancel()      // a started render stops at once
            }
            box.progress = progress
            let result = OfflineRender.renderSong(rig.engine.makeExportSnapshot(dry: false),
                                                  trackIndices: Self.all, output: output, progress: progress)
            #expect(result != nil, "refused, not cancelled (\(output))")
            #expect(result?.allSatisfy { $0.left.isEmpty && $0.right.isEmpty } == true)
            #expect(box.reports == [1])
        }
    }

    // MARK: - MIDI

    @Test func midiSongWritesRepeatsAndOmitsRowMutes() {
        let kick = Self.index("kick"), hihat = Self.index("hihat")
        let pv = PatternView()
        SongTransportTests.store(pv, 0, length: 16, ["kick": [0, 8]])
        SongTransportTests.store(pv, 1, length: 12, ["kick": [0], "hihat": [0]])
        // Pattern 02: the hihat keeps running on a 5-step loop inside its
        // 12-step master (the row-local clock, not reset between passes).
        var r = pv.patternRhythm(1)
        r.tracks[hihat].length = 5
        r.tracks[hihat].resetAtMaster = false
        pv.setPatternRhythm(r, at: 1)
        pv.setSongForTesting(Song(rows: [Self.row(1, 0, 2), Self.row(2, 1, 2, mute: 1 << kick), Self.row(3, 0, 1)],
                                  loop: false), mode: true)
        let p = pv.pending
        let tps = MIDIExporter.ticksPerQuarter / 4

        func onTicks(_ events: [MIDIEvent]) -> [Int] {
            events.filter { $0.status & 0xF0 == 0x90 }.map(\.tick)
        }
        // Kick: row 00 twice (steps 0, 8, 16, 24), row 01 muted, row 02
        // (starting at step 32 + 24 = 56) once.
        #expect(onTicks(MIDIExporter.generateSongEvents(pattern: p, trackIndex: kick))
                == [0, 8, 16, 24, 56, 64].map { $0 * tps })
        // Hihat: only row 01, local steps 0..23 at local % 5 == 0.
        #expect(onTicks(MIDIExporter.generateSongEvents(pattern: p, trackIndex: hihat))
                == [0, 5, 10, 15, 20].map { (32 + $0) * tps })

        // The files carry the song; the pattern export is different.
        let song = MIDIExporter.exportMix(pattern: p, trackIndices: [kick, hihat], steps: 16,
                                          repetitions: 1, source: .song)
        let pattern = MIDIExporter.exportMix(pattern: p, trackIndices: [kick, hihat], steps: 16,
                                             repetitions: 1, source: .pattern)
        #expect(song != pattern)
        #expect(pattern == MIDIExporter.exportMix(pattern: p, trackIndices: [kick, hihat], steps: 16,
                                                  repetitions: 1))
        #expect(MIDIExporter.exportStems(pattern: p, trackIndices: [kick, hihat], steps: 16,
                                         repetitions: 1, source: .song)
                != MIDIExporter.exportStems(pattern: p, trackIndices: [kick, hihat], steps: 16,
                                            repetitions: 1))
    }

    // MARK: - The sheet's SOURCE

    @Test func exportRequestSourceDefaults() {
        var p = SequencerPattern()
        #expect(!ExportView.songOffered(p), "no rows: no Song")
        #expect(ExportView.initialSource(p) == .pattern)
        p.songMode = true
        #expect(ExportView.initialSource(p) == .pattern, "SONG mode, empty song")
        p.song = Song(rows: [Self.row(1, 0, 1)], loop: false)
        #expect(ExportView.songOffered(p))
        #expect(ExportView.initialSource(p) == .song, "SONG mode with rows: Song preselected")
        p.songMode = false
        #expect(ExportView.initialSource(p) == .pattern, "PATTERN mode: Pattern preselected")

        let settings = ExportSettings(selectedTracks: [0], format: "WAV 16-bit", lengthChoice: .fullCycle,
                                      repetitions: 4, exportMode: "Mix", bypassFX: false, tail: .loop)
        let url = URL(fileURLWithPath: "/tmp/x.wav")
        let patternRequest = ExportView.audioRequest(settings, indices: [0], length: .fullCycle,
                                                     source: .pattern, destination: .mix(url))
        #expect(patternRequest.source == .pattern)
        #expect(patternRequest.tail == .loop && patternRequest.repetitions == 4)
        // Song: always RING OUT (LOOP is not offered).
        let songRequest = ExportView.audioRequest(settings, indices: [0], length: .fullCycle,
                                                  source: .song, destination: .mix(url))
        #expect(songRequest.source == .song)
        #expect(songRequest.tail == .ringOut)
        // A request built without a source is a pattern export.
        let plain = ExportRequest(trackIndices: [0], length: .longestTrack, repetitions: 1, tail: .loop,
                                  dry: false, format: .wav16, destination: .mix(url))
        #expect(plain.source == .pattern)
    }
}
