import AppKit
import SwiftUI

/// Zero-size background view that reports the `NSWindow` hosting it.
/// SwiftUI exposes no window handle for a `WindowGroup` scene, and
/// `openWindow` would spawn a second window, so views that need to
/// raise their own window (e.g. LFO assign-mode bringing the main
/// window forward) capture it through this.
///
/// Usage: `.background(WindowAccessor { window = $0 })`, holding the
/// result weakly so the view never extends the window's lifetime.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowReportingView {
        let view = WindowReportingView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: WindowReportingView, context: Context) {
        nsView.onWindow = onWindow
    }

    /// Reports its window whenever it moves into (or out of) one.
    final class WindowReportingView: NSView {
        var onWindow: (@MainActor (NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}

/// Weak box so a SwiftUI `@State` can hold a window reference without
/// retaining it.
@MainActor
final class WeakWindowRef {
    weak var window: NSWindow?

    /// The most recently attached main (ContentView) window. Lets other
    /// scenes (the LFO Routing window) tell whether a main window is
    /// still open without relying on SwiftUI's undocumented
    /// `NSWindow.identifier` naming for `WindowGroup` windows.
    static let main = WeakWindowRef()

    /// True when `window` is still on screen or in the Dock.
    var isOpen: Bool {
        guard let w = window else { return false }
        return w.isVisible || w.isMiniaturized
    }
}
