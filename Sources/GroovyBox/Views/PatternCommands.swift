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

/// Whether the keyboard shortcuts (Space, T, Cmd+R, Save as Preset) and the
/// Edit menu forward to the responder chain, and whether File > New Session
/// is blocked, kept observable so the menus' enabled state follows focus.
/// The two gates differ only for a popover: `isForwarding` treats a key
/// popover like any panel (today's rule,
/// `PatternCommands.shortcutsForwardToResponderChain`), while
/// `editMenuForwarding` lets Undo / Redo reach the pattern from a popover
/// whose text field is not being edited
/// (`PatternCommands.forwardsToResponderChain`). Refreshed after every
/// window update; it only writes on a change.
@MainActor
@Observable
final class ForwardingWatch {
    static let shared = ForwardingWatch()

    /// Space, T, Cmd+R and Save as Preset stand aside: a text field is
    /// edited, or a modal, sheet, panel or popover is key.
    private(set) var isForwarding = false
    /// The Edit menu forwards: a text field is edited, or a modal, sheet or
    /// panel is key. A key popover alone does not count.
    private(set) var editMenuForwarding = false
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
    /// Session is disabled (see `FileCommands.newSessionBlocks`). Unlike
    /// `isForwarding`, a text field being edited (even in a popover, whose
    /// window is a panel) does not set it.
    private(set) var newSessionBlocked = false

    func refresh() {
        let now = PatternCommands.shortcutsForwardToResponderChain()
        if now != isForwarding { isForwarding = now }
        let edit = PatternCommands.forwardsToResponderChain()
        if edit != editMenuForwarding { editMenuForwarding = edit }
        let blocked = FileCommands.newSessionBlocks()
        if blocked != newSessionBlocked { newSessionBlocked = blocked }
    }
}

/// The Edit menu's titles for the pattern bank and the per-track items,
/// kept here so they are tested (R8). "Clear Pattern" clears the whole
/// selected pattern; the per-track item is "Clear Track".
enum PatternCommandTitles {
    static let copyPattern = "Copy Pattern"
    static let pastePattern = "Paste Pattern"
    static let clearPattern = "Clear Pattern"
    static let clearTrack = "Clear Track"
    static let previousPattern = "Previous Pattern"
    static let nextPattern = "Next Pattern"
    static let queueSelectedPattern = "Queue Selected Pattern"
    static let songMode = "Song Mode"
    static let showMixer = "Show Mixer"
    static let hideMixer = "Hide Mixer"

    /// The View menu item's title: what choosing it does.
    static func mixerCommand(shown: Bool) -> String { shown ? hideMixer : showMixer }
}

/// Edit menu: Undo / Redo for pattern edits, Copy Track / Paste Track /
/// Clear Track for the selected track, and Copy Pattern / Paste Pattern /
/// Clear Pattern, Previous / Next Pattern and Queue Selected Pattern for
/// the pattern bank (R8). While a text field is being edited,
/// or a modal, sheet or panel is key, every item forwards to the responder
/// chain instead, so the field keeps its own undo, copy, paste and select all.
/// A key popover (the track identity popover) forwards only while its text
/// field is being edited.
struct PatternCommands: Commands {
    let engine: SequencerEngine
    /// The View menu's Show / Hide Mixer flips `showsMixerColumn`.
    let preferences: Preferences
    @FocusedValue(\.selectedTrack) private var selectedTrack: String?
    private let watch = ForwardingWatch.shared

    /// The kind of the key window, for the forwarding gates.
    enum KeyWindowKind: Equatable, Sendable {
        case none, regular, popover, panel, sheet
    }

    /// True when the Edit menu should leave the key to the responder chain
    /// instead of the pattern:
    /// - a text field is being edited (its field editor is an `NSTextView`,
    ///   an `NSText`);
    /// - a modal session runs (Save / Open panels via `runModal`); or
    /// - the key window is a sheet or a panel (the Export sheet, a sandboxed
    ///   save panel whose first responder is a remote view, not `NSText`).
    /// Otherwise Cmd+C / V / Z would act on the track behind the modal.
    /// A key popover forwards only while a text field in it is edited (the
    /// first case), so Undo / Redo reach the pattern from the track identity
    /// popover after, say, a colour swatch click.
    @MainActor
    static func forwardsToResponderChain(firstResponder: NSResponder?,
                                         modalSessionRunning: Bool,
                                         keyWindow: KeyWindowKind) -> Bool {
        firstResponder is NSText || modalSessionRunning
            || keyWindow == .panel || keyWindow == .sheet
    }

    /// `forwardsToResponderChain` for the app's current state.
    @MainActor
    static func forwardsToResponderChain() -> Bool {
        forwardsToResponderChain(firstResponder: NSApp.keyWindow?.firstResponder,
                                 modalSessionRunning: modalSessionRunning(),
                                 keyWindow: keyWindowKind(NSApp.keyWindow))
    }

    /// The gate for Space, T, Cmd+R and Save as Preset
    /// (`ForwardingWatch.isForwarding`): as `forwardsToResponderChain`, but
    /// a key popover always counts, like any panel.
    @MainActor
    static func shortcutsForwardToResponderChain(firstResponder: NSResponder?,
                                                 modalSessionRunning: Bool,
                                                 keyWindow: KeyWindowKind) -> Bool {
        forwardsToResponderChain(firstResponder: firstResponder,
                                 modalSessionRunning: modalSessionRunning,
                                 keyWindow: keyWindow)
            || keyWindow == .popover
    }

    /// `shortcutsForwardToResponderChain` for the app's current state.
    @MainActor
    static func shortcutsForwardToResponderChain() -> Bool {
        shortcutsForwardToResponderChain(firstResponder: NSApp.keyWindow?.firstResponder,
                                         modalSessionRunning: modalSessionRunning(),
                                         keyWindow: keyWindowKind(NSApp.keyWindow))
    }

    /// True while a modal session runs (Save / Open panels via `runModal`,
    /// an app-modal alert).
    @MainActor
    static func modalSessionRunning() -> Bool {
        NSApp.modalWindow != nil
    }

    /// Classify a key window: a sheet (`isSheet`, or it has a `sheetParent`:
    /// the Export sheet, an alert sheet), a popover's window (AppKit's
    /// `_NSPopoverWindow`, an `NSPanel` subclass, so it is checked first), a
    /// panel (a sandboxed save panel) or a regular window.
    @MainActor
    static func keyWindowKind(_ window: NSWindow?) -> KeyWindowKind {
        guard let window else { return .none }
        if window.isSheet || window.sheetParent != nil { return .sheet }
        if isPopoverWindowClassName(NSStringFromClass(type(of: window))) { return .popover }
        if window is NSPanel { return .panel }
        return .regular
    }

    /// True for a popover window's class name (`_NSPopoverWindow`).
    nonisolated static func isPopoverWindowClassName(_ name: String) -> Bool {
        name.contains("Popover")
    }

    var body: some Commands {
        let forwarding = watch.editMenuForwarding
        let history = engine.patternHistory
        let track = selectedTrack
        // The hit-picking overlay edits no steps: pattern edits wait.
        let picking = engine.modAssign.isPickingHits
        let songMode = engine.patternView.songMode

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

            Button(forwarding ? "Delete to Start of Line" : PatternCommandTitles.clearTrack) {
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

        // The pattern bank (R8). These are not text-field commands: while
        // the Edit menu forwards they are disabled, so the key reaches the
        // field (or nothing), never the pattern.
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(PatternCommandTitles.copyPattern) {
                unlessForwarding { engine.copyPattern(engine.patternView.selectedPattern) }
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(forwarding)

            Button(PatternCommandTitles.pastePattern) {
                unlessForwarding { if !picking { engine.pastePattern(into: engine.patternView.selectedPattern) } }
            }
            .keyboardShortcut("v", modifiers: [.command, .option])
            .disabled(forwarding || picking || !engine.canPastePattern)

            Button(PatternCommandTitles.clearPattern) {
                unlessForwarding { if !picking { engine.clearWholePattern(engine.patternView.selectedPattern) } }
            }
            .keyboardShortcut(.delete, modifiers: [.command, .option])
            .disabled(forwarding || picking)

            Divider()
            Button(PatternCommandTitles.previousPattern) {
                unlessForwarding { engine.selectAdjacentPattern(-1) }
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(forwarding)

            Button(PatternCommandTitles.nextPattern) {
                unlessForwarding { engine.selectAdjacentPattern(1) }
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(forwarding)

            Button(PatternCommandTitles.queueSelectedPattern) {
                unlessForwarding { engine.queueSelectedPattern() }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(forwarding || !engine.canQueueSelectedPattern)

            // PATTERN / SONG (S11), checkmarked in SONG; the toolbar
            // switch does the same. Not an undo step.
            Divider()
            Toggle(PatternCommandTitles.songMode, isOn: Binding(
                get: { songMode },
                set: { on in unlessForwarding { engine.patternView.setSongMode(on) } }))
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(forwarding)
        }

        // View menu: show or hide the mixer column. A title that says what
        // it does, not a checkmark. It edits no text, so it never forwards.
        CommandGroup(before: .toolbar) {
            Button(PatternCommandTitles.mixerCommand(shown: preferences.showsMixerColumn)) {
                preferences.showsMixerColumn.toggle()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            Divider()
        }
    }

    /// Run `action` unless the Edit menu forwards right now (checked at
    /// click time, so it holds even if the menu state lags).
    @MainActor
    private func unlessForwarding(_ action: () -> Void) {
        guard !Self.forwardsToResponderChain() else { return }
        action()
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
