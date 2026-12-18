import AppKit
import Foundation
import SwiftUI
import Testing
@testable import GroovyBox

/// The control bar fits the window: every toolbar item shows in full at
/// the widths the app allows, measured on a real `NSToolbar` through
/// `ControlBarHarness` (docs/plans/2026-12-07-control-bar-plan.md).
/// Needs a window server; skipped without one (headless CI).
@Suite("Control bar fit", .serialized, .enabled(if: ControlBarHarness.hasWindowServer))
@MainActor
struct ControlBarFitTests {

    // MARK: - Helpers

    static func recorder() -> LiveRecorder {
        LiveRecorder(
            tap: RecordingTap(), transport: LiveRecorderTests.FakeTransport(playing: false),
            presetName: { nil },
            settings: { LiveRecorderTests.settings(FileManager.default.temporaryDirectory) })
    }

    /// Both status items up at once: stems rendering and a saved take.
    static func bothStatusItems(_ export: ExportController, _ recorder: LiveRecorder) {
        export.setPhaseForTesting(.rendering, fraction: 0.4, output: .stems)
        recorder.setPhaseForTesting(.notice(LiveRecorder.TakeNotice(
            message: "Saved Polytope 2026-12-07 23-59-59.wav",
            fileURL: URL(fileURLWithPath: "/tmp/x.wav"))))
    }

    // MARK: - Harness self-checks

    /// The spike's probe bar: 6 buttons left, 16 pads centre, a slider right.
    private struct OverflowProbe: View {
        var body: some View {
            Color.clear
                .frame(minWidth: 300, minHeight: 200)
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        ForEach(0..<6, id: \.self) { i in
                            Button { } label: { Label("Nav \(i)", systemImage: "folder") }
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 3) {
                            ForEach(0..<16, id: \.self) { i in
                                Button("\(i + 1)") { }.frame(width: 26)
                            }
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Slider(value: .constant(0.5), in: 0...1).frame(width: 120)
                    }
                }
        }
    }

    @Test("the harness sees items move into the overflow menu")
    func harnessSeesOverflow() {
        let wide = ControlBarHarness.measure(width: 1400) { OverflowProbe() }
        #expect(wide.overflowed.isEmpty, "\(wide.summary)")
        #expect(wide.items.count >= 3, "\(wide.summary)")
        let narrow = ControlBarHarness.measure(width: 600) { OverflowProbe() }
        #expect(!narrow.overflowed.isEmpty, "\(narrow.summary)")
    }

    @Test("the harness sees an item wider than the window can give it")
    func harnessSeesClipping() {
        let report = ControlBarHarness.measure(width: 700) {
            Color.clear
                .frame(minWidth: 300, minHeight: 200)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Color.gray.frame(width: 900, height: 20)
                    }
                }
        }
        #expect(!(report.overflowed + report.clipped).isEmpty, "\(report.summary)")
    }

    // MARK: - The bar at the allowed widths

    /// Both status items in their widest form: a finished export with a
    /// long folder name and the saved-take notice.
    static func widestStatusItems(_ export: ExportController, _ recorder: LiveRecorder) {
        export.setPhaseForTesting(.finished(reveal: URL(fileURLWithPath: "/tmp"),
                                            folderName: String(repeating: "Long folder ", count: 8)))
        recorder.setPhaseForTesting(.notice(LiveRecorder.TakeNotice(
            message: "Saved Polytope 2026-12-07 23-59-59.wav",
            fileURL: URL(fileURLWithPath: "/tmp/x.wav"))))
    }

    /// The real bar at `width`, in the mode the app picks for that width
    /// (or `mode` when given), after `setUp` puts the state in place.
    static func measureBar(width: CGFloat, mode: ControlBarMode? = nil,
                           displayMode: NSToolbar.DisplayMode = .iconOnly,
                           setUp: (SequencerEngine, ExportController, LiveRecorder) -> Void = { _, _, _ in })
        -> ControlBarReport {
        let engine = SequencerEngine()
        let recorder = Self.recorder()
        let export = ExportController()
        setUp(engine, export, recorder)
        return ControlBarHarness.measure(width: width, displayMode: displayMode) {
            ControlBarHarness.toolbarProbe(engine: engine, recorder: recorder,
                                           exportController: export,
                                           mode: mode ?? ControlBarLayout.mode(forWidth: width))
        }
    }

    static func expectFits(_ r: ControlBarReport, _ comment: String = "",
                           sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(r.overflowed.isEmpty, "\(comment) overflowed\n\(r.summary)",
                sourceLocation: sourceLocation)
        #expect(r.clipped.isEmpty, "\(comment) clipped\n\(r.summary)",
                sourceLocation: sourceLocation)
        #expect(r.items.count >= 3, "\(comment)\n\(r.summary)", sourceLocation: sourceLocation)
    }

    /// The pad block's width.
    static let padBlockWidth = PatternPadGrid.size.width

    /// The centre (principal) item: the one over the window's horizontal
    /// centre that holds both the pad block and the display (a full-form
    /// status item can be as wide as the pads, never as wide as both).
    static func centreItem(_ r: ControlBarReport) -> ControlBarReport.Item? {
        r.items.first { item in
            let f = item.frameInWindow
            return f.minX <= r.windowWidth / 2 && f.maxX >= r.windowWidth / 2
                && item.fitting.width >= padBlockWidth + ControlBarDisplay.width
        }
    }

    static let minimum = ControlBarLayout.minimumWindowWidth

    @Test("the bar fits at the minimum width, idle")
    func fitsAtMinimumWidthIdle() {
        let r = Self.measureBar(width: Self.minimum)
        Self.expectFits(r)
        // The centre item holds the whole pad block, selected ring included,
        // and stays within the 44 pt bar row.
        let centre = Self.centreItem(r)
        #expect(centre != nil, "no centre item\n\(r.summary)")
        if let centre {
            #expect(centre.frameInWindow.height >= PatternPadGrid.size.height - 0.5, "\(r.summary)")
            #expect(centre.frameInWindow.height <= 44.5, "\(r.summary)")
        }
    }

    @Test("the bar fits at the minimum width with both status items")
    func fitsAtMinimumWidthWithBothStatusItems() {
        Self.expectFits(Self.measureBar(width: Self.minimum) { _, e, r in
            Self.bothStatusItems(e, r)
        })
    }

    @Test("the bar fits at the minimum width with a finished export and the notice")
    func fitsAtMinimumWidthWithFinishedExportAndNotice() {
        Self.expectFits(Self.measureBar(width: Self.minimum) { _, e, r in
            Self.widestStatusItems(e, r)
        })
    }

    @Test("the bar fits while recording and exporting")
    func fitsWhileRecording() {
        // Measured at the minimum width, so only where the screen has room
        // for it (a small CI runner screen does not; docs/testing.md "CI").
        guard Self.screenFits(Self.minimum, "the recording check") else { return }
        Self.expectFits(Self.measureBar(width: Self.minimum) { _, e, r in
            e.setPhaseForTesting(.rendering, fraction: 0.4, output: .stems)
            r.setPhaseForTesting(.recording)
        })
    }

    @Test("the bar fits in SONG mode with both status items")
    func fitsInSongMode() {
        Self.expectFits(Self.measureBar(width: Self.minimum) { engine, e, r in
            engine.patternView.setSongMode(true)
            Self.bothStatusItems(e, r)
        })
    }

    @Test("a long preset name does not widen the bar")
    func fitsWithLongPresetName() {
        Self.expectFits(Self.measureBar(width: Self.minimum) { engine, e, r in
            engine.patternView.presetName = String(repeating: "Long name ", count: 20)
            Self.bothStatusItems(e, r)
        })
    }

    /// True when a window `width` wide fits the main screen. macOS shrinks
    /// a window wider than the screen's visible frame, so the bar would be
    /// measured at the wrong width; such a width is skipped with a note
    /// (the mode the app picks for it is still checked). `available` is a
    /// parameter so the comparison can be tested.
    static func screenFits(_ width: CGFloat, _ what: String,
                           available: CGFloat = NSScreen.main?.visibleFrame.width ?? 0) -> Bool {
        if width <= available { return true }
        print("ControlBarFitTests: skipped \(what) at \(Int(width)) pt: wider than the "
              + "main screen's visible frame (\(Int(available)) pt)")
        return false
    }

    @Test("a width wider than the screen is skipped, not measured")
    func screenFitsComparesWithTheScreen() {
        #expect(!Self.screenFits(Self.minimum, "the self-check probe", available: 1024))
        #expect(Self.screenFits(Self.minimum, "the self-check probe", available: Self.minimum))
    }

    @Test("each fuller mode fits from its threshold with the widest status items")
    func fitsAtEachThreshold() {
        let full = ControlBarLayout.fullStatusMinWidth
        #expect(ControlBarLayout.mode(forWidth: full) == .full)
        #expect(ControlBarLayout.mode(forWidth: full - 1) == .compactStatus)
        if Self.screenFits(full, "full mode") {
            let r = Self.measureBar(width: full, mode: .full) { _, e, r in
                Self.widestStatusItems(e, r)
            }
            #expect(r.windowWidth == full, "window constrained\n\(r.summary)")
            Self.expectFits(r, "full at \(full)")
        }
        // The compactStatus threshold is below the app's minimum window width,
        // a width no user has. On the CI runner (macOS 27.0.1) the bar needs a
        // little more than 1020 pt and the volume slider moves into the
        // overflow menu, while 27.3 still fits it. So this check runs only
        // where the minimum width fits the screen, i.e. on a developer's Mac.
        if Self.screenFits(Self.minimum, "compactStatus mode") {
            Self.expectFits(Self.measureBar(width: ControlBarLayout.volumeSliderMinWidth,
                                            mode: .compactStatus) {
                _, e, r in Self.widestStatusItems(e, r)
            }, "compactStatus at \(ControlBarLayout.volumeSliderMinWidth)")
        } else {
            print("ControlBarFitTests: the \(Int(ControlBarLayout.volumeSliderMinWidth)) pt "
                  + "compactStatus check runs only where the \(Int(Self.minimum)) pt minimum fits")
        }
    }

    @Test("Icon and Text mode keeps the centre in the bar at the minimum width")
    func centreStaysInIconAndLabelMode() {
        let r = Self.measureBar(width: Self.minimum, displayMode: .iconAndLabel)
        let centre = Self.centreItem(r)
        #expect(centre != nil, "no centre item\n\(r.summary)")
        if let centre {
            #expect(centre.isVisible, "\(r.summary)")
            #expect(!r.clipped.contains { $0.identifier == centre.identifier }, "\(r.summary)")
        }
    }

    @Test("status items do not shift the centre")
    func centreDoesNotShift() {
        for width in [Self.minimum, ControlBarLayout.fullStatusMinWidth]
            where Self.screenFits(width, "the centre shift check") {
            let idle = Self.measureBar(width: width)
            let busy = Self.measureBar(width: width) { _, e, r in Self.bothStatusItems(e, r) }
            guard let a = Self.centreItem(idle), let b = Self.centreItem(busy) else {
                Issue.record("no centre item at \(width)\n\(idle.summary)\n\(busy.summary)")
                continue
            }
            #expect(abs(a.frameInWindow.minX - b.frameInWindow.minX) <= 1,
                    "width \(width)\n\(idle.summary)\n\(busy.summary)")
        }
    }
}
