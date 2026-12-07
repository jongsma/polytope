import Foundation
import Observation
import SwiftUI
import Testing
import AppKit
@testable import GroovyBox

/// True when a write after evaluating `body` would make SwiftUI evaluate
/// it again: the same observation SwiftUI tracks per body.
@MainActor
enum ObservationProbe {
    static func invalidates(write: () -> Void, body: () -> Void) -> Bool {
        let fired = Flag()
        withObservationTracking {
            body()
        } onChange: {
            fired.set()
        }
        write()
        return fired.value
    }

    private final class Flag: @unchecked Sendable {
        private(set) var value = false
        func set() { value = true }
    }

    /// A meter update, as the 30 Hz poll writes it.
    static func meterWrite(_ meter: MeterUiState) {
        meter.masterLeft.currentDb = -12
        meter.masterRight.peakHoldDb = -6
    }
}

/// The control bar's layout modes, compact status items and volume
/// control (docs/plans/2026-12-07-control-bar-plan.md).
@Suite("Control bar layout")
@MainActor
struct ControlBarLayoutTests {

    // MARK: - Layout mode

    @Test("the window width picks the mode: full, compact status, compact")
    func modeThresholds() {
        let full = ControlBarLayout.fullStatusMinWidth
        let slider = ControlBarLayout.volumeSliderMinWidth
        #expect(slider <= full)
        #expect(ControlBarLayout.mode(forWidth: full) == .full)
        if slider < full {
            #expect(ControlBarLayout.mode(forWidth: full - 1) == .compactStatus)
        }
        #expect(ControlBarLayout.mode(forWidth: slider) != .compact)
        #expect(ControlBarLayout.mode(forWidth: slider - 1) == .compact)
        #expect(ControlBarLayout.mode(forWidth: 0) == .compact)
        #expect(!ControlBarMode.full.showsCompactStatus && ControlBarMode.full.showsVolumeSlider)
        #expect(ControlBarMode.compactStatus.showsCompactStatus
                && ControlBarMode.compactStatus.showsVolumeSlider)
        #expect(ControlBarMode.compact.showsCompactStatus && !ControlBarMode.compact.showsVolumeSlider)
    }

    // MARK: - Compact status items

    @Test("compact status symbols: progress ring while busy, checkmark when done")
    func compactSymbols() {
        #expect(ExportStatusItem.compactSymbol(
            .finished(reveal: URL(fileURLWithPath: "/tmp"), folderName: "x")) == "checkmark.circle")
        #expect(ExportStatusItem.compactSymbol(.rendering) == nil)
        #expect(ExportStatusItem.compactSymbol(.writing) == nil)
        #expect(ExportStatusItem.compactSymbol(.idle) == nil)
        let saved = LiveRecorder.TakeNotice(message: "Saved x.wav",
                                            fileURL: URL(fileURLWithPath: "/tmp/x.wav"))
        let failed = LiveRecorder.TakeNotice(message: "Could not save", fileURL: nil)
        #expect(RecordingStatusItem.compactSymbol(saved) == "checkmark.circle")
        #expect(RecordingStatusItem.compactSymbol(failed) == "exclamationmark.triangle")
    }

    // MARK: - Volume

    @Test("volume steps are 5 percent, clamped to 0...1")
    func volumeSteps() {
        #expect(abs(MasterVolumeControl.adjusted(0.5, increment: true) - 0.55) < 1e-6)
        #expect(abs(MasterVolumeControl.adjusted(0.5, increment: false) - 0.45) < 1e-6)
        #expect(MasterVolumeControl.adjusted(0.98, increment: true) == 1)
        #expect(MasterVolumeControl.adjusted(0.02, increment: false) == 0)
    }

    @Test("a meter update does not re-evaluate the volume control, full or collapsed")
    func volumeControlIgnoresMeter() {
        let engine = SequencerEngine()
        for collapsed in [false, true] {
            let control = MasterVolumeControl(volume: .constant(0.8),
                                              meterUiState: engine.meterUiState,
                                              collapsed: collapsed)
            #expect(!ObservationProbe.invalidates(
                write: { ObservationProbe.meterWrite(engine.meterUiState) },
                body: { _ = control.body }), "collapsed: \(collapsed)")
        }
    }

    @Test("a meter update re-evaluates the meter view (positive control)")
    func meterViewFollowsMeter() {
        let engine = SequencerEngine()
        let meter = MasterOutputMeter(meterUiState: engine.meterUiState)
        #expect(ObservationProbe.invalidates(
            write: { ObservationProbe.meterWrite(engine.meterUiState) },
            body: { _ = meter.body }))
    }

    // MARK: - Display

    @Test("the display and its rows ignore the song clock, the playing pattern and the meter")
    func displayIgnoresHighRateState() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        for songMode in [false, true] {
            pv.setSongMode(songMode)
            // The display and each row: the bottom row holds the BPM field
            // and, in SONG, the clock's own view.
            let bodies: [(String, () -> Void)] = [
                ("display", {
                    _ = ControlBarDisplay(patternView: pv, engine: engine, tapShortcut: nil).body
                }),
                ("top row", {
                    _ = ControlBarDisplay.TopRow(patternView: pv, engine: engine,
                                                 tapShortcut: nil).body
                }),
                ("bottom row", {
                    _ = ControlBarDisplay.BottomRow(patternView: pv, engine: engine,
                                                    songMode: songMode).body
                }),
            ]
            for (name, body) in bodies {
                let tag = "\(name), song: \(songMode)"
                #expect(!ObservationProbe.invalidates(write: { engine.songElapsedSamples += 44100 },
                                                      body: body), "\(tag)")
                #expect(!ObservationProbe.invalidates(
                    write: { engine.playingPattern = (engine.playingPattern + 1) % 16 },
                    body: body), "\(tag)")
                #expect(!ObservationProbe.invalidates(
                    write: { ObservationProbe.meterWrite(engine.meterUiState) },
                    body: body), "\(tag)")
            }
        }
    }

    @Test("the song clock follows the poll (positive control)")
    func songClockFollowsPoll() {
        let engine = SequencerEngine()
        engine.patternView.setSongMode(true)
        let clock = SongClock(engine: engine)
        #expect(ObservationProbe.invalidates(write: { engine.songElapsedSamples = 44100 },
                                             body: { _ = clock.body }))
    }

    @Test("the groove menu's tooltip names the groove")
    func grooveTooltip() {
        #expect(GrooveMenu.tooltip(groove: "Swing 55%") == "Groove style: Swing 55%")
    }

    @Test("each display row fits the fixed width and the row height, in both modes")
    func displayRowsFit() throws {
        let engine = SequencerEngine()
        let pv = engine.patternView
        let longest = try #require(Const.grooveStyles.keys.max { $0.count < $1.count })
        pv.setGroove(longest)
        let inner = ControlBarDisplay.width - 2 * ControlBarDisplay.horizontalPadding
        let top = NSHostingView(rootView: ControlBarDisplay.TopRow(
            patternView: pv, engine: engine, tapShortcut: nil).fixedSize()).fittingSize
        #expect(top.width <= inner, "top row \(top)")
        #expect(top.height <= ControlBarDisplay.rowHeight, "top row \(top)")
        for songMode in [false, true] {
            let size = NSHostingView(rootView: ControlBarDisplay.BottomRow(
                patternView: pv, engine: engine, songMode: songMode).fixedSize()).fittingSize
            #expect(size.width <= inner, "bottom row, song: \(songMode), \(size)")
            #expect(size.height <= ControlBarDisplay.rowHeight, "bottom row, song: \(songMode), \(size)")
        }
        // SONG row 2 with the widest clock a song can show: the longest
        // song (every row at the maximum repeats of a 64-step pattern) at
        // the slowest tempo, the last row selected, so both halves of the
        // clock have the most minute digits.
        Self.setLongestSong(pv)
        let longestTotal = pv.pending.songTotalSamples
        #expect(SongTiming.mmss(samples: longestTotal).count >= 7, "\(longestTotal)")
        let widest = NSHostingView(rootView: ControlBarDisplay.BottomRow(
            patternView: pv, engine: engine, songMode: true).fixedSize()).fittingSize
        #expect(widest.width <= inner, "bottom row, longest song clock, \(widest)")
        #expect(widest.height <= ControlBarDisplay.rowHeight, "longest song clock, \(widest)")
        // Ruling: two rows of at most 18 pt and 3 pt padding fit the 44 pt row.
        #expect(ControlBarDisplay.rowHeight <= 18)
        #expect(2 * ControlBarDisplay.rowHeight + 2 * ControlBarDisplay.verticalPadding <= 42)
    }

    @Test("the open BPM field keeps the display's row height and the number's width")
    func bpmFieldFitsRow() {
        var open = BPMEdit()
        open.begin(bpm: 300)
        #expect(open.isEditing)
        let closed = NSHostingView(rootView: BPMControl(bpm: .constant(300), style: .display)
            .fixedSize()).fittingSize
        let host = NSHostingView(rootView: BPMControl(bpm: .constant(300), style: .display,
                                                      edit: open)
            .fixedSize())
        let editing = host.fittingSize
        host.frame = CGRect(origin: .zero, size: editing)
        host.layoutSubtreeIfNeeded()
        // The measured view is the open field, not the number.
        #expect(Self.containsTextField(host), "no text field in the open control")
        #expect(editing.height <= ControlBarDisplay.rowHeight, "\(editing)")
        #expect(abs(editing.width - closed.width) <= 0.5, "closed \(closed), editing \(editing)")
    }

    static func containsTextField(_ view: NSView) -> Bool {
        view is NSTextField || view.subviews.contains { containsTextField($0) }
    }

    /// The longest song at the slowest tempo, in SONG, the last row selected.
    static func setLongestSong(_ pv: PatternView) {
        pv.bpm = BPMEdit.range.lowerBound
        for track in Const.tracks { pv.setLength(Const.maxSteps, for: track) }
        let rows = (0..<Const.songMaxRows).map {
            SongRow(id: $0, pattern: pv.selectedPattern, repeats: Const.songMaxRepeats, muteMask: 0)
        }
        pv.setSongForTesting(Song(rows: rows, loop: false), mode: true,
                             startRowID: Const.songMaxRows - 1)
    }

    // MARK: - Pattern pads

    @Test("the pads are two rows of eight: 1-8 on top, 9-16 below")
    func padRows() {
        #expect(PatternPadGrid.rows() == [Array(0..<8), Array(8..<16)])
        #expect(PatternPadGrid.columns == 8)
    }

    @Test("the pad grid follows the poll's playing pattern (positive control)")
    func padGridFollowsPoll() {
        let engine = SequencerEngine()
        let grid = PatternPadGrid(engine: engine)
        #expect(ObservationProbe.invalidates(write: { engine.playingPattern = 3 },
                                             body: { _ = grid.body }))
    }

    @Test("two rows of pads and the selected ring fit the toolbar row")
    func padSizes() {
        #expect(PatternPad.width == 26 && PatternPad.height == 19 && PatternPad.spacing == 3)
        // The selected ring sits inside the block: the block is padded by
        // its outset, and the whole block fits the 44 pt bar row.
        #expect(PatternPad.ringOutset <= PatternPad.spacing / 2)
        #expect(PatternPadGrid.size.height <= 44)
        #expect(PatternPadGrid.size.height
                == 2 * PatternPad.height + PatternPad.spacing + 2 * PatternPad.ringOutset)
    }

    @Test("the pad block's frame includes the selected ring")
    func padGridFrameIncludesRing() {
        let engine = SequencerEngine()
        // Select the bottom-right pad, whose ring reaches the block's corner.
        engine.patternView.selectPattern(Const.patternCount - 1)
        let fitting = NSHostingView(rootView: PatternPadGrid(engine: engine)).fittingSize
        #expect(abs(fitting.width - PatternPadGrid.size.width) <= 0.5, "\(fitting)")
        #expect(abs(fitting.height - PatternPadGrid.size.height) <= 0.5, "\(fitting)")
    }

    // MARK: - The bar

    @Test("the toolbar ignores the meter, the song clock and the playing pattern")
    func toolbarIgnoresHighRateState() {
        let engine = SequencerEngine()
        let recorder = LiveRecorder(
            tap: RecordingTap(), transport: LiveRecorderTests.FakeTransport(playing: false),
            presetName: { nil },
            settings: { LiveRecorderTests.settings(FileManager.default.temporaryDirectory) })
        for songMode in [false, true] {
            engine.patternView.setSongMode(songMode)
            for mode in ControlBarMode.allCases {
                let toolbar = TransportToolbar(patternView: engine.patternView, engine: engine,
                                               recorder: recorder, isPlaying: true,
                                               onPlayToggle: {}, masterVolume: .constant(0.8),
                                               layoutMode: mode,
                                               exportController: ExportController())
                let tag = "song: \(songMode), mode: \(mode)"
                #expect(!ObservationProbe.invalidates(
                    write: { ObservationProbe.meterWrite(engine.meterUiState) },
                    body: { _ = toolbar.body }), "\(tag)")
                #expect(!ObservationProbe.invalidates(write: { engine.songElapsedSamples += 44100 },
                                                      body: { _ = toolbar.body }), "\(tag)")
                #expect(!ObservationProbe.invalidates(write: { engine.playingPattern = (engine.playingPattern + 1) % 16 },
                                                      body: { _ = toolbar.body }), "\(tag)")
            }
        }
    }
}
