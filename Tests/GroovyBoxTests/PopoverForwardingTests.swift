import Testing
import AppKit
@testable import GroovyBox

/// A stand-in for AppKit's private `_NSPopoverWindow` (an `NSPanel`
/// subclass): its class name contains "Popover".
@objc(GBTestPopoverWindow)
final class TestPopoverWindow: NSPanel {}

@Suite("Popover forwarding")
@MainActor
struct PopoverForwardingTests {
    private typealias Kind = PatternCommands.KeyWindowKind

    /// The Edit menu gate (Undo, Redo, Copy Track, Paste Track, Clear Pattern).
    private func forwards(_ responder: NSResponder?, modal: Bool = false, _ kind: Kind) -> Bool {
        PatternCommands.forwardsToResponderChain(firstResponder: responder,
                                                 modalSessionRunning: modal,
                                                 keyWindow: kind)
    }

    /// The transport and File gate (Space, T, Cmd+R, Save as Preset).
    private func shortcutsForward(_ responder: NSResponder?, modal: Bool = false, _ kind: Kind) -> Bool {
        PatternCommands.shortcutsForwardToResponderChain(firstResponder: responder,
                                                         modalSessionRunning: modal,
                                                         keyWindow: kind)
    }

    private func window<W: NSWindow>(_ type: W.Type) -> W {
        let w = W(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                  styleMask: [.titled], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        return w
    }

    @Test("a popover with no text being edited leaves the Edit menu to the pattern")
    func popoverWithoutTextEditingDoesNotForward() {
        #expect(!forwards(nil, .popover))
        #expect(!forwards(NSView(), .popover))
        #expect(!forwards(NSButton(), .popover))
    }

    @Test("a popover forwards while its text field is edited")
    func popoverWhileTextFieldEditedForwards() {
        #expect(forwards(NSTextView(), .popover))
    }

    @Test("sheets, modal sessions and panels still forward")
    func sheetModalAndPanelForward() {
        #expect(forwards(nil, .sheet))
        #expect(forwards(nil, modal: true, .popover))
        #expect(forwards(nil, modal: true, .regular))
        #expect(forwards(nil, .panel))
        #expect(!forwards(nil, .regular))
        #expect(!forwards(nil, .none))
    }

    @Test("Space, T and Cmd+R keep today's gate: a popover still forwards")
    func shortcutsKeepTodaysRule() {
        #expect(shortcutsForward(nil, .popover))
        #expect(shortcutsForward(NSButton(), .popover))
        #expect(shortcutsForward(nil, .panel))
        #expect(shortcutsForward(nil, .sheet))
        #expect(shortcutsForward(nil, modal: true, .regular))
        #expect(shortcutsForward(NSTextView(), .regular))
        #expect(!shortcutsForward(nil, .regular))
        #expect(!shortcutsForward(NSView(), .none))
    }

    @Test("key windows are classified as regular, panel, popover or sheet")
    func classifiesKeyWindows() {
        #expect(PatternCommands.keyWindowKind(nil) == .none)
        #expect(PatternCommands.keyWindowKind(window(NSWindow.self)) == .regular)
        #expect(PatternCommands.keyWindowKind(window(NSPanel.self)) == .panel)
        #expect(PatternCommands.keyWindowKind(NSSavePanel()) == .panel)
        #expect(PatternCommands.keyWindowKind(window(TestPopoverWindow.self)) == .popover)

        let main = window(NSWindow.self)
        let sheet = window(NSWindow.self)
        // AppKit attaches a sheet only to a window on screen; park it far
        // off-screen so the test does not flash a window.
        main.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        main.orderBack(nil)
        main.beginSheet(sheet)
        defer {
            main.endSheet(sheet)
            main.orderOut(nil)
        }
        #expect(PatternCommands.keyWindowKind(sheet) == .sheet)
    }

    @Test("popover window class names")
    func popoverClassNames() {
        #expect(PatternCommands.isPopoverWindowClassName("_NSPopoverWindow"))
        #expect(!PatternCommands.isPopoverWindowClassName("NSPanel"))
        #expect(!PatternCommands.isPopoverWindowClassName("NSSavePanel"))
        #expect(!PatternCommands.isPopoverWindowClassName("NSWindow"))
    }

    @Test("a real NSPopover's window is classified as a popover")
    func realPopoverWindowIsPopover() throws {
        let host = window(NSWindow.self)
        host.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        host.orderBack(nil)
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.animates = false
        let anchor = try #require(host.contentView)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        defer {
            popover.close()
            host.orderOut(nil)
        }
        let w = try #require(controller.view.window)
        #expect(PatternCommands.keyWindowKind(w) == .popover)
    }
}
