import AppKit
import Foundation
import SwiftUI
import Testing
@testable import GroovyBox

/// A sidebar section jump brings the section's heading to the top of the
/// manual's page view, on a page shorter than the window too, and the
/// trailing space under a page is only as tall as that needs
/// (docs/plans/2026-12-12-manual-section-jump-plan.md). Measured on the real
/// `ManualWindow` in an `NSWindow`; needs a window server.
@Suite("Manual section jump", .serialized, .enabled(if: ControlBarHarness.hasWindowServer))
@MainActor
struct ManualSectionJumpTests {

    /// What the page view showed at the last read.
    struct Landing {
        /// The heading's top minus the top of the visible area, in points
        /// (0 = at the top).
        var offset: CGFloat?
        /// The clip view's scroll origin.
        var scrollY: CGFloat = 0
        /// The document's height and the clip view's height.
        var documentHeight: CGFloat = 0
        var clipHeight: CGFloat = 0
        /// The bottom of the lowest text in the document.
        var lowestTextBottom: CGFloat = 0
        var settled: Bool
        var note: String

        /// The largest scroll origin the document allows.
        var maxScrollY: CGFloat { documentHeight - clipHeight }
    }

    /// How the section is asked for.
    enum Request {
        /// The page shows, then the sidebar picks the section.
        case select
        /// The section is asked for before the window exists (a "?"
        /// button opening the manual).
        case coldOpen
        /// No section is asked for.
        case none
    }

    /// Opens the manual at `pageID`, asks for `sectionID` as `request`
    /// says and reads where the heading titled `title` sits. Polls until
    /// `done` holds on two reads in a row after at least `minPolls` reads,
    /// or 60 reads pass. Counted in polls, not seconds: in the full suite
    /// other main-actor tests can hold the main thread for a long time, and
    /// the jump runs on it.
    static func jump(pageID: String, sectionID: String, title: String, request: Request = .select,
                     minPolls: Int = 1, done: (CGFloat) -> Bool,
                     sourceLocation: SourceLocation = #_sourceLocation) async -> Landing {
        _ = NSApplication.shared
        let navigator = ManualNavigator()
        navigator.select(pageID)
        // `open` takes `{#anchor}`s only; a generated section id
        // ("about--5") goes through `select`, which leaves the navigator in
        // the same state: page, section and a scroll request.
        if request == .coldOpen { navigator.select(sectionID) }
        let host = NSHostingController(rootView: ManualWindow(navigator: navigator))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        // Without this the test process crashes at teardown (signal 11).
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(NSSize(width: 1000, height: 760))
        window.orderFrontRegardless()
        defer { window.close() }

        if request == .select {
            // The page is laid out once its heading has a view.
            var laidOut = false
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(100))
                if let scroll = pageScrollView(in: host.view), textView(title, in: scroll) != nil {
                    laidOut = true
                    break
                }
            }
            if !laidOut {
                Issue.record("the page never laid out its heading \"\(title)\"",
                             sourceLocation: sourceLocation)
            }
            // Async test: awaiting frees the main queue, where the jump's
            // `DispatchQueue.main.async` runs (`RunLoop.run` would starve it).
            navigator.select(sectionID)
        }

        var landing = Landing(settled: false, note: "heading not found")
        var hits = 0
        for poll in 1...60 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let scroll = pageScrollView(in: host.view),
                  let heading = textView(title, in: scroll) else { continue }
            // Document coordinates (flipped, y down). The visible area
            // starts at the clip view's origin below the top inset.
            let clip = scroll.contentView
            let visibleTop = clip.bounds.minY + scroll.contentInsets.top
            let top = heading.convert(heading.bounds, to: clip).minY
            landing.offset = top - visibleTop
            landing.scrollY = clip.bounds.minY
            landing.documentHeight = scroll.documentView?.frame.height ?? 0
            landing.clipHeight = clip.bounds.height
            landing.lowestTextBottom = textViews(in: scroll)
                .map { $0.convert($0.bounds, to: clip).maxY }.max() ?? 0
            landing.note = "heading top \(top), visible top \(visibleTop), clip \(clip.bounds), "
                + "document \(landing.documentHeight), poll \(poll)"
            hits = done(top - visibleTop) ? hits + 1 : 0
            if poll >= minPolls, hits >= 2 {
                landing.settled = true
                return landing
            }
        }
        return landing
    }

    static func atTop(_ offset: CGFloat) -> Bool { abs(offset) <= 12 }

    /// The page's scroll view: the one whose document holds the page's
    /// selectable text (the sidebar's is an outline).
    static func pageScrollView(in root: NSView) -> NSScrollView? {
        if let scroll = root as? NSScrollView, !(scroll.documentView is NSTableView) { return scroll }
        for sub in root.subviews {
            if let found = pageScrollView(in: sub) { return found }
        }
        return nil
    }

    /// The views drawing selectable text (each manual `Text` is selectable,
    /// so AppKit backs it with a view that reports its string as its
    /// accessibility value).
    static func textViews(in root: NSView) -> [NSView] {
        let own = root.accessibilityRole() == .staticText && root.accessibilityValue() is String
        return (own ? [root] : []) + root.subviews.flatMap { textViews(in: $0) }
    }

    static func textView(_ title: String, in root: NSView) -> NSView? {
        textViews(in: root).first { $0.accessibilityValue() as? String == title }
    }

    static func lastSection(of page: ManualPage) -> ManualSection {
        page.sections[page.sections.count - 1]
    }

    /// The heading's text lands at the top, below the heading's own 8 pt
    /// top padding (`ManualBlockView`); `atTop` allows a few points.
    static func expectAtTop(_ landing: Landing, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let offset = landing.offset else {
            Issue.record("\(landing.note)", sourceLocation: sourceLocation)
            return
        }
        #expect(landing.settled, "\(landing.note)", sourceLocation: sourceLocation)
        #expect(atTop(offset), "heading \(offset) pt below the top; \(landing.note)",
                sourceLocation: sourceLocation)
    }

    @Test("a short page scrolls its last section to the top, and no further")
    func shortPageLastSection() async {
        let page = ManualPage.about
        let section = Self.lastSection(of: page)
        let landing = await Self.jump(pageID: page.id, sectionID: section.id, title: section.title,
                                      done: Self.atTop)
        Self.expectAtTop(landing)
        // The trailing space is tight: the end of the page (End key,
        // scroller) is where the last section's jump lands.
        #expect(abs(landing.maxScrollY - landing.scrollY) <= 1, "\(landing.note)")
    }

    @Test("a short page scrolls a middle section to the top")
    func shortPageMiddleSection() async {
        let page = ManualPage.about
        let section = page.sections[2]
        let landing = await Self.jump(pageID: page.id, sectionID: section.id, title: section.title,
                                      done: Self.atTop)
        Self.expectAtTop(landing)
    }

    @Test("a section asked for before the window opens lands at the top")
    func coldOpen() async {
        let page = ManualPage.about
        let section = Self.lastSection(of: page)
        let landing = await Self.jump(pageID: page.id, sectionID: section.id, title: section.title,
                                      request: .coldOpen, done: Self.atTop)
        Self.expectAtTop(landing)
    }

    @Test("a long page gets no extra space at its end")
    func longPageNoExtraSpace() async {
        let page = ManualPage.depthDrums
        let section = Self.lastSection(of: page)
        let landing = await Self.jump(pageID: page.id, sectionID: section.id, title: section.title,
                                      request: .none, minPolls: 5) { _ in true }
        #expect(landing.settled, "\(landing.note)")
        #expect(landing.documentHeight > landing.clipHeight * 2, "\(landing.note)")
        // The document ends at the page's last text plus its 24 pt padding.
        #expect(landing.documentHeight - landing.lowestTextBottom <= 30,
                "\(landing.documentHeight - landing.lowestTextBottom) pt under the last text; \(landing.note)")
    }

    @Test("a page with no jump still opens at its top")
    func noJumpStaysAtTop() async {
        let page = ManualPage.about
        let section = Self.lastSection(of: page)
        let landing = await Self.jump(pageID: page.id, sectionID: section.id, title: section.title,
                                      request: .none, minPolls: 5) { _ in true }
        #expect(landing.settled, "\(landing.note)")
        #expect(landing.scrollY == 0, "\(landing.note)")
        guard let offset = landing.offset else { Issue.record("\(landing.note)"); return }
        #expect(offset > 100, "heading \(offset) pt below the top; \(landing.note)")
    }
}
