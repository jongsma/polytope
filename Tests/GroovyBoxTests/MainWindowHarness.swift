import AppKit
import Foundation
import SwiftUI
import Testing
@testable import GroovyBox

/// A SwiftUI root in a real `NSWindow` shaped like the app's main window
/// (expanded toolbar, title bridged, the root's minimum frame as the
/// content minimum), with frames read through a `LayoutProbe` and mouse
/// events sent through `window.sendEvent`. Synchronous `@MainActor` use
/// only (`RunLoop.run(until:)` is unavailable from async code).
@MainActor
final class HostedWindow {
    let window: NSWindow
    private let host: NSViewController
    private let probe: LayoutProbe
    /// The content width the window was opened at.
    let requestedWidth: CGFloat

    /// `origin` is the window frame's bottom-left corner on screen.
    init<V: View>(width: CGFloat, height: CGFloat, origin: CGPoint = .zero,
                  probe: LayoutProbe, root: V) {
        _ = NSApplication.shared
        self.probe = probe
        self.requestedWidth = width
        let host = NSHostingController(rootView: root.environment(\.layoutProbe, probe))
        host.sceneBridgingOptions = [.toolbars, .title]
        // The root's min frame becomes `window.contentMinSize`, as in a
        // resizable `WindowGroup`.
        host.sizingOptions = [.minSize]
        // Lay the root out before it has a window, as a `WindowGroup` does:
        // its `onChange(initial:)` runs then, before `WindowAccessor`
        // reports the window.
        host.view.layoutSubtreeIfNeeded()
        self.host = host
        let window = NSWindow(contentRect: NSRect(origin: origin, size: CGSize(width: width, height: height)),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        // Without this the test process crashes at teardown (signal 11).
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .expanded
        window.contentViewController = host
        window.setContentSize(NSSize(width: width, height: height))
        window.orderFrontRegardless()
        window.makeKey()
        self.window = window
    }

    /// The hosting view's bounds (the content area under the toolbar).
    var contentBounds: CGRect { host.view.bounds }

    /// Spins the run loop in 0.1 s steps until `until()` holds and two
    /// reads of the probe's frames agree; records an issue past 5 s.
    func settle(until: () -> Bool = { true }) {
        let deadline = Date().addingTimeInterval(5)
        var last: [String: CGRect]?
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let now = probe.frames
            if until(), now == last { return }
            last = now
        }
        Issue.record("not settled")
    }

    /// Lets the window's short animations run out (the editor slide, the
    /// assign banner, the `notMappable` dim: 0.25 s at most), then
    /// settles. `settle` alone watches the probe frames only, and a click
    /// sent while assign mode's capture buttons fade in is lost.
    func settleAnimations() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        settle()
    }

    /// The probe frame of `key` in `host.view` coordinates (flipped, top
    /// left origin). SwiftUI's `.global` space starts at the window's top
    /// edge, title bar included, so it is shifted by the host view's
    /// distance from that edge.
    func frame(_ key: String) -> CGRect? {
        probe.frames[key].map { $0.offsetBy(dx: -globalOrigin.x, dy: -globalOrigin.y) }
    }

    /// The host view's top-left corner in SwiftUI's global space.
    private var globalOrigin: CGPoint {
        let inWindow = host.view.convert(host.view.bounds, to: nil)
        return CGPoint(x: inWindow.minX, y: window.frame.height - inWindow.maxY)
    }

    /// Clicks at `point` (a unit point inside the probe frame) of `key`.
    func click(_ key: String, from point: UnitPoint = .center, clickCount: Int = 1) {
        guard let location = windowPoint(key, point) else { return }
        for count in 1...max(clickCount, 1) {
            send(.leftMouseDown, at: location, clickCount: count)
            send(.leftMouseUp, at: location, clickCount: count)
        }
    }

    /// Presses at `point` of `key`, drags in four steps by (dx, dy) in
    /// SwiftUI's (y down) sense, and releases.
    ///
    /// Not proven to reach SwiftUI gestures (`DragGesture`,
    /// `onTapGesture`): in this window they see none of these events.
    /// Drive a gesture-backed control through the closures it registers
    /// on the probe instead (`LayoutProbe.mixerCallbacks`).
    func drag(_ key: String, from point: UnitPoint = .center, dx: CGFloat = 0, dy: CGFloat = 0) {
        guard let start = viewPoint(key, point) else { return }
        send(.leftMouseDown, at: toWindow(start), clickCount: 1)
        for i in 1...4 {
            let t = CGFloat(i) / 4
            let p = CGPoint(x: start.x + dx * t, y: start.y + dy * t)
            send(.leftMouseDragged, at: toWindow(p), clickCount: 1)
        }
        let end = CGPoint(x: start.x + dx, y: start.y + dy)
        send(.leftMouseUp, at: toWindow(end), clickCount: 1)
    }

    func close() { window.close() }

    // MARK: - Events

    /// The point in `host.view` coordinates (flipped, as `.global` is).
    private func viewPoint(_ key: String, _ point: UnitPoint) -> CGPoint? {
        guard let f = frame(key) else {
            Issue.record("no probe frame for \(key)")
            return nil
        }
        return CGPoint(x: f.minX + f.width * point.x, y: f.minY + f.height * point.y)
    }

    private func windowPoint(_ key: String, _ point: UnitPoint) -> CGPoint? {
        viewPoint(key, point).map(toWindow)
    }

    private func toWindow(_ p: CGPoint) -> CGPoint { host.view.convert(p, to: nil) }

    private func send(_ type: NSEvent.EventType, at location: CGPoint, clickCount: Int) {
        guard let event = NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1)
        else {
            Issue.record("could not make a \(type) event")
            return
        }
        window.sendEvent(event)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
}

/// The real `ContentView` on a fresh engine in a `HostedWindow`, kept out
/// of process-wide state: no bridge start or What's New check
/// (`runsLaunchWork: false`), its own preferences suite, and
/// `WeakWindowRef.main` put back on close. `PresetBrowser.shared` is only
/// read; a sheet found open is recorded, never discarded.
@MainActor
struct MainWindowRig {
    let engine: SequencerEngine
    let selection: TrackSelection
    let preferences: Preferences
    let hosted: HostedWindow
    let probe: LayoutProbe
    /// `WeakWindowRef.main.window` before this rig opened.
    private let previousMainWindow: NSWindow?

    /// `atScreenRightEdge` opens the window flush with the main screen's
    /// visible right edge, so a window widened in place would leave the
    /// screen.
    static func open(width: CGFloat, height: CGFloat = 760, mixerShown: Bool,
                     songMode: Bool = false, widestTagColumn: Bool = false,
                     atScreenRightEdge: Bool = false) -> MainWindowRig {
        let previous = WeakWindowRef.main.window
        let engine = SequencerEngine()
        engine.isReady = true
        let recorder = ControlBarFitTests.recorder()
        let prefs = Preferences.makeForTesting(suiteName: "test.mainwindow.\(UUID())")
        prefs.showsMixerColumn = mixerShown
        engine.patternView.setSongMode(songMode)
        if widestTagColumn {
            if !engine.patternView.isStepActive(track: "kick", step: 0) {
                engine.patternView.toggleCell(track: "kick", step: 0)
            }
            for e in engine.envelopes.indices {
                engine.envelopes[e].source = .selectedHits
                engine.toggleSelectedHit(envelope: e, track: 0, step: 0)
            }
            #expect(engine.envelopeTagColumn().widestLabel == EnvelopeTriggerTag.widestPossibleLabel)
        }
        let selection = TrackSelection()
        let probe = LayoutProbe()
        let root = ContentView(engine: engine, recorder: recorder, selection: selection,
                               runsLaunchWork: false)
            .environment(\.preferences, prefs)
        let visible = NSScreen.main?.visibleFrame ?? .zero
        let origin = atScreenRightEdge ? CGPoint(x: visible.maxX - width, y: visible.minY) : .zero
        let hosted = HostedWindow(width: width, height: height, origin: origin, probe: probe, root: root)
        let lastRow = LayoutProbe.row(Const.tracks.last ?? "kick")
        hosted.settle(until: { hosted.frame(lastRow) != nil })
        if hosted.window.attachedSheet != nil {
            Issue.record("a sheet is open in the hosted main window (a pending PresetBrowser request?)")
        }
        return MainWindowRig(engine: engine, selection: selection, preferences: prefs,
                             hosted: hosted, probe: probe, previousMainWindow: previous)
    }

    /// True when the main screen's visible frame is at least `width` wide.
    static func screenFits(_ width: CGFloat) -> Bool {
        (NSScreen.main?.visibleFrame.width ?? 0) >= width
    }

    func close() {
        if hosted.window.attachedSheet != nil {
            Issue.record("a sheet was open in the hosted main window at close")
        }
        hosted.close()
        WeakWindowRef.main.window = previousMainWindow
    }
}
