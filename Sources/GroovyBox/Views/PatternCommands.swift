import AppKit
import SwiftUI

/// The main window's selected track, published with
/// `.focusedSceneValue(\.selectedTrack, ...)` so the Edit menu can act on it.
struct SelectedTrackFocusedValueKey: FocusedValueKey {
    typealias Value = String
}

extension FocusedValues {
    var selectedTrack: String? {
        get { self[SelectedTrackFocusedValueKey.self] }
        set { self[SelectedTrackFocusedValueKey.self] = newValue }
    }
}

/// Whether the Edit menu forwards to the responder chain (a text field is
/// being edited, or a modal, sheet or panel is key; see
/// `PatternCommands.forwardsToResponderChain`), and whether File > New
/// Pattern is blocked, kept observable so the menus' enabled state follows
/// focus. Refreshed after every window update; it only writes on a change.
@MainActor
@Observable
final class ForwardingWatch {
    static let shared = ForwardingWatch()

    private(set) var isForwarding = false
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didUpdateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                ForwardingWatch.shared.refresh()
            }
        }
    }

    /// Whether a modal session runs or a sheet is open, so File > New
    /// Pattern is disabled (see `FileCommands.newPatternBlocks`). Unlike
    /// `isForwarding`, a text field being edited (even in a popover, whose
    /// window is a panel) does not set it.
    private(set) var newPatternBlocked = false

    func refresh() {
        let now = PatternCommands.forwardsToResponderChain()
        if now != isForwarding { isForwarding = now }
        let blocked = FileCommands.newPatternBlocks()
        if blocked != newPatternBlocked { newPatternBlocked = blocked }
    }
}

/// Edit menu: Undo / Redo for pattern edits and Copy Track / Paste Track /
/// Clear Pattern for the selected track. While a text field is being edited,
/// or a modal, sheet or panel is key, every item forwards to the responder
/// chain instead, so the field keeps its own undo, copy, paste and select all.
struct PatternCommands: Commands {
    let engine: SequencerEngine
    @FocusedValue(\.selectedTrack) private var selectedTrack: String?
    private let watch = ForwardingWatch.shared

    /// True when the menu should leave the key to the responder chain
    /// instead of the pattern:
    /// - a text field is being edited (its field editor is an `NSTextView`,
    ///   an `NSText`);
    /// - a modal session runs (Save / Open panels via `runModal`); or
    /// - the key window is a sheet or panel (the Export sheet, a sandboxed
    ///   save panel whose first responder is a remote view, not `NSText`).
    /// Otherwise Cmd+C / V / Z would act on the track behind the modal.
    @MainActor
    static func forwardsToResponderChain(firstResponder: NSResponder?,
                                         modalSessionRunning: Bool,
                                         keyWindowIsSheetOrPanel: Bool) -> Bool {
        firstResponder is NSText || modalSessionRunning || keyWindowIsSheetOrPanel
    }

    /// `forwardsToResponderChain` for the app's current state.
    @MainActor
    static func forwardsToResponderChain() -> Bool {
        forwardsToResponderChain(firstResponder: NSApp.keyWindow?.firstResponder,
                                 modalSessionRunning: modalSessionRunning(),
                                 keyWindowIsSheetOrPanel: keyWindowIsSheetOrPanel())
    }

    /// True while a modal session runs (Save / Open panels via `runModal`,
    /// an app-modal alert).
    @MainActor
    static func modalSessionRunning() -> Bool {
        NSApp.modalWindow != nil
    }

    /// True when the key window is a sheet (`isSheet`, or it has a
    /// `sheetParent`: the Export sheet, an alert sheet) or a panel (a
    /// sandboxed save panel, a popover's window).
    @MainActor
    static func keyWindowIsSheetOrPanel() -> Bool {
        NSApp.keyWindow.map { $0.isSheet || $0 is NSPanel || $0.sheetParent != nil } ?? false
    }

    var body: some Commands {
        let forwarding = watch.isForwarding
        let history = engine.patternHistory
        let track = selectedTrack
        // The hit-picking overlay edits no steps: pattern edits wait.
        let picking = engine.modAssign.isPickingHits

        CommandGroup(replacing: .undoRedo) {
            Button(forwarding ? "Undo" : history.undoName.map { "Undo \($0)" } ?? "Undo") {
                perform("undo:") { if !picking { engine.undo() } }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!forwarding && (picking || !history.canUndo))

            Button(forwarding ? "Redo" : history.redoName.map { "Redo \($0)" } ?? "Redo") {
                perform("redo:") { if !picking { engine.redo() } }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!forwarding && (picking || !history.canRedo))
        }

        CommandGroup(replacing: .pasteboard) {
            Button("Cut") {
                perform("cut:") {}
            }
            .keyboardShortcut("x", modifiers: .command)
            .disabled(!forwarding)

            Button(forwarding ? "Copy" : "Copy Track") {
                perform("copy:") { if let track { engine.copyTrack(track) } }
            }
            .keyboardShortcut("c", modifiers: .command)
            .disabled(!forwarding && track == nil)

            Button(forwarding ? "Paste" : "Paste Track") {
                perform("paste:") { if let track, !picking { engine.pasteTrack(track) } }
            }
            .keyboardShortcut("v", modifiers: .command)
            .disabled(!forwarding && (picking || track == nil || !engine.canPaste))

            Button(forwarding ? "Delete to Start of Line" : "Clear Pattern") {
                perform("deleteToBeginningOfLine:") { if let track, !picking { engine.clearPattern(track) } }
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(!forwarding && (picking || track == nil))

            Button("Select All") {
                perform("selectAll:") {}
            }
            .keyboardShortcut("a", modifiers: .command)
            .disabled(!forwarding)
        }
    }

    /// Forward `selector` to the responder chain, or run `action`. The
    /// check runs at click time, so it holds even if the menu state lags.
    @MainActor
    private func perform(_ selector: String, _ action: () -> Void) {
        if Self.forwardsToResponderChain() {
            NSApp.sendAction(Selector((selector)), to: nil, from: nil)
            return
        }
        action()
    }
}
