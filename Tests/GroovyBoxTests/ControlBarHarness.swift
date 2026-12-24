import AppKit
import Foundation
import SwiftUI
@testable import GroovyBox

/// What a real toolbar showed at one window width: every item that has a
/// view, where it sits in the window, its fitting size and whether the
/// toolbar shows it or moved it into the ">>" overflow menu.
struct ControlBarReport {
    struct Item {
        let identifier: String
        let frameInWindow: CGRect
        let fitting: CGSize
        let isVisible: Bool
    }

    let windowWidth: CGFloat
    /// The bottom of the toolbar row in window coordinates (y up):
    /// `window.contentLayoutRect.maxY`. An item below it reaches into the
    /// content area.
    let toolbarBottom: CGFloat
    let items: [Item]
    /// False when the 3 s cap ran out before two frame reads agreed: the
    /// frames may still have been moving.
    var settled: Bool = true

    var overflowed: [Item] { items.filter { !$0.isVisible } }

    /// Visible items that leave the window horizontally, reach below the
    /// toolbar into the content, or are squashed below their fitting size.
    var clipped: [Item] {
        items.filter { item in
            guard item.isVisible else { return false }
            let f = item.frameInWindow
            let outside = f.minX < -0.5 || f.maxX > windowWidth + 0.5
            let below = f.minY < toolbarBottom - 0.5
            let squashed = f.width < item.fitting.width - 0.5
                || f.height < item.fitting.height - 0.5
            return outside || below || squashed
        }
    }

    /// One line per item, for failure messages and the baseline.
    var summary: String {
        var lines = ["window \(Int(windowWidth)) pt, toolbar bottom \(Self.fmt(toolbarBottom))"
                     + (settled ? "" : ", NOT SETTLED (3 s cap)")]
        for item in items {
            let f = item.frameInWindow
            lines.append("  \(item.isVisible ? "visible " : "OVERFLOW") "
                + "x \(Self.fmt(f.minX))...\(Self.fmt(f.maxX)) w \(Self.fmt(f.width)) "
                + "y \(Self.fmt(f.minY))...\(Self.fmt(f.maxY)) h \(Self.fmt(f.height)) "
                + "fit \(Self.fmt(item.fitting.width))x\(Self.fmt(item.fitting.height)) "
                + item.identifier)
        }
        return lines.joined(separator: "\n")
    }

    private static func fmt(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }
}

/// Hosts SwiftUI toolbar content in a real `NSWindow` (expanded toolbar
/// style) and reads the `NSToolbar` back, so overflow and clipping are
/// measured rather than estimated. Needs a window server; the test
/// function must be synchronous (`RunLoop.run(until:)` is unavailable
/// from async code).
@MainActor
enum ControlBarHarness {
    /// True when windows can be created (a logged-in session with a
    /// window server); the fit suite is skipped otherwise.
    nonisolated static var hasWindowServer: Bool {
        CGSessionCopyCurrentDictionary() != nil
    }

    static func measure<V: View>(width: CGFloat,
                                 displayMode: NSToolbar.DisplayMode = .iconOnly,
                                 @ViewBuilder root: () -> V) -> ControlBarReport {
        _ = NSApplication.shared
        let host = NSHostingController(rootView: root())
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        // Without this the test process crashes at teardown (signal 11).
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .expanded
        window.contentViewController = host
        window.setContentSize(NSSize(width: width, height: 600))
        window.orderFrontRegardless()
        defer { window.close() }

        // Wait until the toolbar has items, then until two frame reads
        // 0.1 s apart agree (capped at 3 s).
        let deadline = Date().addingTimeInterval(3)
        var displayModeSet = false
        var last: [CGRect] = []
        var settled = false
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            guard let toolbar = window.toolbar, !toolbar.items.isEmpty else { continue }
            if !displayModeSet {
                toolbar.displayMode = displayMode
                displayModeSet = true
                continue
            }
            let frames = toolbar.items.map { $0.view.map { $0.convert($0.bounds, to: nil) } ?? .zero }
            if frames == last { settled = true; break }
            last = frames
        }

        let windowWidth = window.frame.width
        let toolbarBottom = window.contentLayoutRect.maxY
        guard let toolbar = window.toolbar else {
            return ControlBarReport(windowWidth: windowWidth, toolbarBottom: toolbarBottom,
                                    items: [], settled: false)
        }
        let visible = Set((toolbar.visibleItems ?? []).map { ObjectIdentifier($0) })
        let items: [ControlBarReport.Item] = toolbar.items.compactMap { item in
            guard let view = item.view else { return nil }
            let raw = item.itemIdentifier.rawValue
            if raw == NSToolbarItem.Identifier.space.rawValue
                || raw == NSToolbarItem.Identifier.flexibleSpace.rawValue { return nil }
            // SwiftUI items carry UUID identifiers; the label (when set)
            // says which control it is.
            let id = item.label.isEmpty ? raw : "\(item.label) [\(raw)]"
            return ControlBarReport.Item(identifier: id,
                                         frameInWindow: view.convert(view.bounds, to: nil),
                                         fitting: view.fittingSize,
                                         isVisible: visible.contains(ObjectIdentifier(item)))
        }
        return ControlBarReport(windowWidth: windowWidth, toolbarBottom: toolbarBottom,
                                items: items, settled: settled)
    }

    /// The real `TransportToolbar` in a probe window, titled like the app.
    static func toolbarProbe(engine: SequencerEngine, recorder: LiveRecorder,
                             exportController: ExportController,
                             mode: ControlBarMode = .full) -> some View {
        Color.clear
            .frame(minWidth: 300, minHeight: 200)
            .toolbar {
                TransportToolbar(patternView: engine.patternView, engine: engine,
                                 recorder: recorder, isPlaying: false, onPlayToggle: {},
                                 masterVolume: .constant(0.8),
                                 layoutMode: mode,
                                 exportController: exportController,
                                 mixerShown: .constant(true))
            }
            .navigationTitle(engine.patternView.windowTitle)
    }
}
