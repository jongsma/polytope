import AppKit
import SwiftUI
import Testing
@testable import GroovyBox

/// The real `ContentView` in a hosted window (`MainWindowRig`): frames
/// read through `LayoutProbe`, clicks sent as window events. Every hosted
/// main-window test lives in this one suite (plan: Global Constraints).
/// Needs a window server; skipped without one.
///
/// Synthetic mouse events reach SwiftUI `Button`s but not gestures
/// (`DragGesture`, `onTapGesture`) in a window of the test process, which
/// cannot become key. Drive a gesture-backed control through the closure
/// it registers on the probe (`LayoutProbe.mixerCallbacks`) instead.
@Suite("Main window", .serialized, .enabled(if: ControlBarHarness.hasWindowServer))
@MainActor
struct MainWindowTests {

    /// Counts button clicks.
    @MainActor final class ClickCount {
        var clicks = 0
    }

    private struct HarnessProbe: View {
        let count: ClickCount
        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                Button { count.clicks += 1 } label: {
                    Color.gray.frame(width: 100, height: 40)
                }
                .buttonStyle(.plain)
                .probeFrame("button")
                Color.blue
                    .frame(width: 200, height: 40)
                    .probeFrame("area")
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @Test("the harness reports frames and delivers clicks")
    func harnessSelfCheck() {
        let count = ClickCount()
        let probe = LayoutProbe()
        let hosted = HostedWindow(width: 400, height: 300, probe: probe, root: HarnessProbe(count: count))
        defer { hosted.close() }
        hosted.settle(until: { hosted.frame("button") != nil && hosted.frame("area") != nil })

        let button = hosted.frame("button") ?? .zero
        #expect(abs(button.minX - 20) <= 0.5 && abs(button.minY - 20) <= 0.5, "\(button)")
        #expect(abs(button.width - 100) <= 0.5 && abs(button.height - 40) <= 0.5, "\(button)")
        let area = hosted.frame("area") ?? .zero
        #expect(abs(area.minY - 80) <= 0.5 && abs(area.width - 200) <= 0.5, "\(area)")
        #expect(hosted.contentBounds.size == CGSize(width: 400, height: 300))

        // A click just outside the button does nothing; one inside counts.
        hosted.click("area")
        #expect(count.clicks == 0)
        hosted.click("button")
        #expect(count.clicks == 1)
    }

    @Test("a click on the name pill selects the track and opens the editor")
    func namePillSelectsAndOpens() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: false)
        defer { rig.close() }
        rig.hosted.click(LayoutProbe.namePill("snare"))
        #expect(rig.selection.selectedTrack == "snare")
        #expect(rig.selection.showEditor)
    }

    // MARK: - The mixer column

    /// The column's `onTouch` / `onOpen` for `track`, as ContentView
    /// passed them (`LayoutProbe.mixerCallbacks`). The fader and the pan
    /// controls are gesture-backed, which synthetic events do not reach,
    /// so their touch is driven through this closure; the meter is a
    /// `Button` and takes real clicks.
    private static func callbacks(_ rig: MainWindowRig, _ track: String,
                                  sourceLocation: SourceLocation = #_sourceLocation)
        -> (touch: () -> Void, open: () -> Void) {
        guard let c = rig.probe.mixerCallbacks[track] else {
            Issue.record("no mixer callbacks for \(track)", sourceLocation: sourceLocation)
            return ({}, {})
        }
        return c
    }

    @Test("a fader or pan touch selects its track and leaves a closed editor closed")
    func touchSelectsOnly() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true)
        defer { rig.close() }
        let gain = rig.engine.patternView.gain(for: "snare")
        Self.callbacks(rig, "snare").touch()
        rig.hosted.settle()
        #expect(rig.selection.selectedTrack == "snare")
        #expect(!rig.selection.showEditor)
        #expect(rig.engine.patternView.gain(for: "snare") == gain)
    }

    @Test("a click on the meter selects and opens")
    func meterClickSelectsAndOpens() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true)
        defer { rig.close() }
        let gain = rig.engine.patternView.gain(for: "snare")
        rig.hosted.click(LayoutProbe.meter("snare"))
        #expect(rig.selection.selectedTrack == "snare")
        #expect(rig.selection.showEditor)
        #expect(rig.engine.patternView.gain(for: "snare") == gain)
    }

    @Test("a fader or pan touch keeps an open editor open")
    func touchKeepsOpenEditorOpen() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true)
        defer { rig.close() }
        rig.selection.selectAndOpen("kick")
        rig.hosted.settle()
        Self.callbacks(rig, "snare").touch()
        rig.hosted.settle()
        #expect(rig.selection.selectedTrack == "snare")
        #expect(rig.selection.showEditor)
    }

    @Test("in LFO assign mode the fader binds and the selection stays")
    func assignModeBindsWithoutSelecting() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true)
        defer { rig.close() }
        rig.engine.modAssign.begin(.lfo(0))
        rig.hosted.settleAnimations()
        // The column's controls stay live; the rest of the row and the meter do not.
        #expect(rig.probe.enabled[LayoutProbe.fader("snare")] == true)
        #expect(rig.probe.enabled[LayoutProbe.pan("snare")] == true)
        #expect(rig.probe.enabled[LayoutProbe.meter("snare")] == false)
        #expect(rig.probe.enabled[LayoutProbe.namePill("snare")] == false)
        #expect(rig.probe.enabled[LayoutProbe.cells("snare")] == false)
        let gain = rig.engine.patternView.gain(for: "snare")
        rig.hosted.click(LayoutProbe.fader("snare"))
        let snare = Const.tracks.firstIndex(of: "snare") ?? -1
        #expect(rig.engine.bindings(of: .lfo(0)).contains { $0.target == LFOTarget(trackIndex: snare, kind: .gain) })
        #expect(rig.selection.selectedTrack == "kick")
        #expect(rig.engine.patternView.gain(for: "snare") == gain)
        // A touch that reached the controls in assign mode selects nothing.
        rig.engine.modAssign.begin(.lfo(0))
        rig.hosted.settleAnimations()
        Self.callbacks(rig, "snare").touch()
        Self.callbacks(rig, "snare").open()
        #expect(rig.selection.selectedTrack == "kick")
    }

    @Test("in envelope assign mode the fader binds and the selection stays")
    func envelopeAssignModeBindsWithoutSelecting() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true)
        defer { rig.close() }
        rig.engine.modAssign.begin(.env(0))
        rig.hosted.settleAnimations()
        #expect(rig.probe.enabled[LayoutProbe.fader("snare")] == true)
        #expect(rig.probe.enabled[LayoutProbe.meter("snare")] == false)
        // The grid dims itself in envelope assign mode; its cells stay live.
        #expect(rig.probe.enabled[LayoutProbe.cells("snare")] == true)
        let gain = rig.engine.patternView.gain(for: "snare")
        rig.hosted.click(LayoutProbe.fader("snare"))
        let snare = Const.tracks.firstIndex(of: "snare") ?? -1
        #expect(rig.engine.bindings(of: .env(0)).contains { $0.target == LFOTarget(trackIndex: snare, kind: .gain) })
        #expect(rig.selection.selectedTrack == "kick")
        #expect(rig.engine.patternView.gain(for: "snare") == gain)
        rig.engine.modAssign.begin(.env(0))
        rig.hosted.settleAnimations()
        rig.hosted.click(LayoutProbe.meter("snare"))
        Self.callbacks(rig, "snare").touch()
        #expect(rig.selection.selectedTrack == "kick")
    }

    @Test("the column is locked while picking hits")
    func columnIsLockedWhileHitPicking() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true)
        defer { rig.close() }
        rig.engine.modAssign.beginHitPicking(0)
        rig.hosted.settleAnimations()
        for key in [LayoutProbe.meter("snare"), LayoutProbe.fader("snare"), LayoutProbe.pan("snare")] {
            #expect(rig.probe.enabled[key] == false, "\(key)")
        }
        let gain = rig.engine.patternView.gain(for: "snare")
        rig.hosted.click(LayoutProbe.meter("snare"))
        rig.hosted.click(LayoutProbe.fader("snare"))
        Self.callbacks(rig, "snare").touch()
        #expect(rig.selection.selectedTrack == "kick")
        #expect(!rig.selection.showEditor)
        #expect(rig.engine.patternView.gain(for: "snare") == gain)
    }

    @Test("the beat markers stay over the step cells with the column shown and hidden")
    func beatMarkersLineUpWithCells() {
        for (mixer, tags) in [(false, false), (true, false), (true, true)] {
            let rig = MainWindowRig.open(width: 1080, mixerShown: mixer, widestTagColumn: tags)
            defer { rig.close() }
            Self.expectMarkersOverCells(rig, "mixer \(mixer), tags \(tags)")
        }
    }

    /// Each beat marker's x range lies over its step cell's, within 1 pt.
    static func expectMarkersOverCells(_ rig: MainWindowRig, _ label: String,
                                       sourceLocation: SourceLocation = #_sourceLocation) {
        guard let cells = rig.hosted.frame(LayoutProbe.cells("kick")) else {
            Issue.record("\(label): no cells frame", sourceLocation: sourceLocation)
            return
        }
        let spacing = MainWindowLayout.cellSpacing
        let cellWidth = (cells.width - 15 * spacing) / 16
        for column in 0..<GridPaging.pageSize {
            guard let marker = rig.hosted.frame(LayoutProbe.beatMarker(column)) else {
                Issue.record("\(label): no frame for marker \(column)", sourceLocation: sourceLocation)
                continue
            }
            let cellMinX = cells.minX + CGFloat(column) * (cellWidth + spacing)
            let cellMaxX = cellMinX + cellWidth
            #expect(abs(marker.minX - cellMinX) <= 1 && abs(marker.maxX - cellMaxX) <= 1,
                    "\(label): marker \(column) \(marker) over cell \(cellMinX)...\(cellMaxX) (cells \(cells))",
                    sourceLocation: sourceLocation)
        }
    }

    @Test("1080 x 760 with the mixer and the widest tag column: every row fits",
          .enabled("needs a screen 1080 pt wide") { await MainWindowRig.screenFits(1080) })
    func fitsAtMinimumWithMixer() {
        let rig = MainWindowRig.open(width: 1080, height: 760, mixerShown: true, widestTagColumn: true)
        defer { rig.close() }
        Self.expectRowsFit(rig, songPanel: false)
    }

    @Test("1080 x 760 with the mixer and the editor open: every row still fits",
          .enabled("needs a screen 1080 pt wide") { await MainWindowRig.screenFits(1080) })
    func fitsAtMinimumWithMixerAndEditor() {
        let rig = MainWindowRig.open(width: 1080, height: 760, mixerShown: true, widestTagColumn: true)
        defer { rig.close() }
        rig.selection.selectAndOpen("kick")
        rig.hosted.settle()
        Self.expectRowsFit(rig, songPanel: false)
    }

    // MARK: - Show, hide and the grown minimum

    /// The minimum with the mixer column and the song panel both open.
    static let grown = MainWindowLayout.minimumWidth(mixerShown: true, songPanelShown: true)

    private static func expectWidth(_ value: CGFloat, _ expected: CGFloat, _ what: String,
                                    sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(value - expected) <= 0.5, "\(what) \(value), expected \(expected)",
                sourceLocation: sourceLocation)
    }

    /// The window lies inside its screen's visible frame. The widening
    /// tests open at the screen's right edge (`atScreenRightEdge`): the
    /// hosting window also grows to a grown content minimum by itself, but
    /// to the right, off screen; only `ContentView.widenToMinimum` keeps
    /// it on screen, so this check is what proves it ran.
    private static func expectOnScreen(_ rig: MainWindowRig,
                                       sourceLocation: SourceLocation = #_sourceLocation) {
        let window = rig.hosted.window
        let visible = window.screen?.visibleFrame ?? .zero
        #expect(visible.contains(window.frame), "frame \(window.frame) in \(visible)",
                sourceLocation: sourceLocation)
    }

    @Test("at the grown minimum with the mixer and the song panel every row fits",
          .enabled("needs a screen as wide as the grown minimum") { await MainWindowRig.screenFits(MainWindowTests.grown) })
    func fitsAtGrownMinimum() {
        let rig = MainWindowRig.open(width: Self.grown, mixerShown: true, songMode: true,
                                     widestTagColumn: true)
        defer { rig.close() }
        Self.expectRowsFit(rig, songPanel: true)
        Self.expectWidth(rig.hosted.window.contentMinSize.width, Self.grown, "content minimum")
    }

    @Test("opening the song panel with the mixer open widens the window",
          .enabled("needs a screen as wide as the grown minimum") { await MainWindowRig.screenFits(MainWindowTests.grown) })
    func songPanelWidens() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true, atScreenRightEdge: true)
        defer { rig.close() }
        let window = rig.hosted.window
        Self.expectWidth(window.contentMinSize.width, 1080, "content minimum")
        rig.engine.patternView.setSongMode(true)
        rig.hosted.settle()
        Self.expectWidth(window.frame.width, Self.grown, "window width")
        Self.expectWidth(window.contentMinSize.width, Self.grown, "content minimum")
        Self.expectOnScreen(rig)
        Self.expectRowsFit(rig, songPanel: true, width: Self.grown)
        // Closing one panel: the minimum is 1080 again, the size stays.
        rig.engine.patternView.setSongMode(false)
        rig.hosted.settle()
        Self.expectWidth(window.contentMinSize.width, 1080, "content minimum")
        Self.expectWidth(window.frame.width, Self.grown, "window width")
    }

    @Test("showing the mixer with the song panel open widens the window",
          .enabled("needs a screen as wide as the grown minimum") { await MainWindowRig.screenFits(MainWindowTests.grown) })
    func mixerWidens() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: false, songMode: true, atScreenRightEdge: true)
        defer { rig.close() }
        let window = rig.hosted.window
        Self.expectWidth(window.contentMinSize.width, 1080, "content minimum")
        rig.preferences.showsMixerColumn = true
        rig.hosted.settle()
        Self.expectWidth(window.frame.width, Self.grown, "window width")
        Self.expectWidth(window.contentMinSize.width, Self.grown, "content minimum")
        Self.expectOnScreen(rig)
        Self.expectRowsFit(rig, songPanel: true, width: Self.grown)
        // Hiding the mixer: the minimum is 1080 again, the size stays.
        rig.preferences.showsMixerColumn = false
        rig.hosted.settle()
        Self.expectWidth(window.contentMinSize.width, 1080, "content minimum")
        Self.expectWidth(window.frame.width, Self.grown, "window width")
    }

    @Test("a session that opens with both panels on is widened at launch",
          .enabled("needs a screen as wide as the grown minimum") { await MainWindowRig.screenFits(MainWindowTests.grown) })
    func widensAtLaunchWithBothOpen() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true, songMode: true,
                                     atScreenRightEdge: true)
        defer { rig.close() }
        rig.hosted.settle()
        let window = rig.hosted.window
        Self.expectWidth(window.frame.width, Self.grown, "window width")
        Self.expectWidth(window.contentMinSize.width, Self.grown, "content minimum")
        Self.expectOnScreen(rig)
    }

    @Test("a window already wider than the grown minimum is left alone",
          .enabled("needs a screen 100 pt wider than the grown minimum") { await MainWindowRig.screenFits(MainWindowTests.grown + 100) })
    func widerWindowUntouched() {
        let rig = MainWindowRig.open(width: Self.grown + 100, mixerShown: true)
        defer { rig.close() }
        rig.engine.patternView.setSongMode(true)
        rig.hosted.settle()
        Self.expectWidth(rig.hosted.window.frame.width, Self.grown + 100, "window width")
        Self.expectWidth(rig.hosted.window.contentMinSize.width, Self.grown, "content minimum")
    }

    @Test("a window already grown past the screen's right edge is pulled back on screen",
          .enabled("needs a screen 100 pt wider than the grown minimum") { await MainWindowRig.screenFits(MainWindowTests.grown + 100) })
    func grownWindowPulledBackOnScreen() {
        let rig = MainWindowRig.open(width: 1080, mixerShown: true)
        defer { rig.close() }
        let window = rig.hosted.window
        let visible = window.screen?.visibleFrame ?? .zero
        // As if the window had already grown to the right, past the edge,
        // before the minimum changed (wider than the grown minimum).
        let width = Self.grown + 50
        window.setFrame(CGRect(x: visible.maxX - 1080, y: visible.minY, width: width,
                               height: window.frame.height), display: true)
        rig.hosted.settle()
        #expect(window.frame.maxX > visible.maxX)
        rig.engine.patternView.setSongMode(true)
        rig.hosted.settle()
        Self.expectOnScreen(rig)
        Self.expectWidth(window.frame.width, width, "window width")
    }

    @Test("a shrinking minimum leaves a window parked past the screen's right edge where it is",
          .enabled("needs a screen as wide as the grown minimum") { await MainWindowRig.screenFits(MainWindowTests.grown) })
    func shrinkingMinimumLeavesParkedWindow() {
        let rig = MainWindowRig.open(width: Self.grown, mixerShown: true, songMode: true)
        defer { rig.close() }
        let window = rig.hosted.window
        let visible = window.screen?.visibleFrame ?? .zero
        // Parked by the user partly past the right edge, both panels open.
        let parked = CGRect(x: visible.maxX - Self.grown + 200, y: visible.minY,
                            width: Self.grown, height: window.frame.height)
        window.setFrame(parked, display: true)
        rig.hosted.settle()
        #expect(window.frame == parked, "\(window.frame)")
        rig.preferences.showsMixerColumn = false
        rig.hosted.settle()
        Self.expectWidth(window.contentMinSize.width, 1080, "content minimum")
        #expect(window.frame == parked, "frame \(window.frame), parked at \(parked)")
    }

    /// Every row (and with `songPanel` the song panel) fits the requested
    /// width (or `width`, for a window the app widened): frames inside
    /// the content, the mixer column at its width inside its row, step
    /// cells at least 16 pt wide. Failure messages print every frame.
    static func expectRowsFit(_ rig: MainWindowRig, songPanel: Bool, width: CGFloat? = nil,
                              sourceLocation: SourceLocation = #_sourceLocation) {
        let bounds = rig.hosted.contentBounds
        let slack: CGFloat = 0.5
        let all = Const.tracks.flatMap { t in
            [LayoutProbe.row(t), LayoutProbe.cells(t), LayoutProbe.mixer(t)]
        } + (songPanel ? [LayoutProbe.songPanel] : [])
        let dump = all.map { "\($0): \(rig.hosted.frame($0).map { "\($0)" } ?? "nil")" }
            .joined(separator: "\n")
        func inside(_ f: CGRect, _ outer: CGRect) -> Bool {
            f.minX >= outer.minX - slack && f.maxX <= outer.maxX + slack
                && f.minY >= outer.minY - slack && f.maxY <= outer.maxY + slack
        }
        let expectedWidth = width ?? rig.hosted.requestedWidth
        #expect(abs(bounds.width - expectedWidth) <= slack,
                "content \(bounds) for an expected width \(expectedWidth)\n\(dump)",
                sourceLocation: sourceLocation)
        var rowMaxX: CGFloat = 0
        for t in Const.tracks {
            guard let row = rig.hosted.frame(LayoutProbe.row(t)),
                  let cells = rig.hosted.frame(LayoutProbe.cells(t)),
                  let mixer = rig.hosted.frame(LayoutProbe.mixer(t)) else {
                Issue.record("\(t): a frame is missing\n\(dump)", sourceLocation: sourceLocation)
                continue
            }
            rowMaxX = max(rowMaxX, row.maxX)
            #expect(inside(row, bounds) && inside(cells, bounds) && inside(mixer, bounds),
                    "\(t) leaves the content \(bounds)\n\(dump)", sourceLocation: sourceLocation)
            #expect(inside(mixer, row), "\(t): mixer outside its row\n\(dump)", sourceLocation: sourceLocation)
            #expect(abs(mixer.width - MainWindowLayout.mixerColumnWidth) <= slack,
                    "\(t): mixer width \(mixer.width)\n\(dump)", sourceLocation: sourceLocation)
            let cellWidth = (cells.width - 15 * MainWindowLayout.cellSpacing) / 16
            #expect(cellWidth >= MainWindowLayout.minimumCellWidth - slack,
                    "\(t): cell width \(cellWidth)\n\(dump)", sourceLocation: sourceLocation)
        }
        if songPanel {
            guard let panel = rig.hosted.frame(LayoutProbe.songPanel) else {
                Issue.record("no song panel frame\n\(dump)", sourceLocation: sourceLocation)
                return
            }
            #expect(inside(panel, bounds), "song panel leaves the content\n\(dump)",
                    sourceLocation: sourceLocation)
            #expect(panel.minX >= rowMaxX - slack, "song panel over the rows\n\(dump)",
                    sourceLocation: sourceLocation)
        }
    }
}
