import AppKit
import SwiftUI

/// File menu: New Session (Cmd+N), which resets the session to a blank
/// launch after a confirmation, Save as Preset (Option-Cmd-S), and
/// Record / Stop Recording (Cmd+R). Replaces SwiftUI's "New Window": the app
/// has one engine, so a second main window would only mirror the first.
/// (The LFO window reopens a closed main window with
/// `openWindow(id: "main")`, not through this menu.)
struct FileCommands: Commands {
    let engine: SequencerEngine
    let recorder: LiveRecorder
    private let watch = ForwardingWatch.shared
    @Environment(\.openWindow) private var openWindow

    /// New Session is enabled once the engine is ready and while no modal
    /// session runs and no sheet is open (`newSessionBlocks`). A text field
    /// being edited does not disable it: Cmd+N has no text-editing meaning,
    /// and the confirmation follows.
    static func newSessionEnabled(isReady: Bool,
                                  modalSessionRunning: Bool,
                                  sheetIsOpen: Bool) -> Bool {
        isReady && !modalSessionRunning && !sheetIsOpen
    }

    /// True when New Session must wait: a modal session runs (the Save /
    /// Open panels and an app-modal alert all use `runModal`), the key
    /// window is a sheet (the Export sheet, the alert sheet), or the main
    /// window has a sheet attached (the Export sheet while the Mixer is
    /// key). Unlike `PatternCommands.keyWindowKind`'s panel and popover
    /// cases, which make the Edit menu or the shortcuts forward, a key panel
    /// does not block it: the track-rename popover's window is a panel.
    @MainActor
    static func newSessionBlocks(keyWindow: NSWindow?,
                                 mainWindow: NSWindow?,
                                 modalSessionRunning: Bool) -> Bool {
        let keyIsSheet = keyWindow.map { $0.isSheet || $0.sheetParent != nil } ?? false
        let mainHasSheet = mainWindow?.attachedSheet != nil
        return !newSessionEnabled(isReady: true,
                                  modalSessionRunning: modalSessionRunning,
                                  sheetIsOpen: keyIsSheet || mainHasSheet)
    }

    /// `newSessionBlocks` for the app's current state.
    @MainActor
    static func newSessionBlocks() -> Bool {
        newSessionBlocks(keyWindow: NSApp.keyWindow,
                         mainWindow: WeakWindowRef.main.window,
                         modalSessionRunning: NSApp.modalWindow != nil)
    }

    /// `newSessionEnabled` for the engine and the app's current state.
    @MainActor
    func newSessionEnabled() -> Bool {
        engine.isReady && !Self.newSessionBlocks()
    }

    /// Record (Cmd+R) is enabled once the engine is ready and while no
    /// text field is edited and no sheet, modal or panel is key
    /// (`isForwarding`), so Cmd+R never fires from a field.
    /// Record needs a ready engine and no text field in edit; it cannot
    /// start a take while Play is off (an empty song in SONG mode), but
    /// it can always end one.
    static func recordEnabled(isReady: Bool, isForwarding: Bool,
                              canPlay: Bool = true, isRecording: Bool = false) -> Bool {
        isReady && !isForwarding && (canPlay || isRecording)
    }

    static func recordTitle(isRecording: Bool) -> String {
        isRecording ? "Stop Recording" : "Record"
    }

    /// The File menu item's title and shortcut.
    static let newSessionTitle = "New Session"
    static let newSessionShortcut = KeyboardShortcut("n", modifiers: .command)

    var body: some Commands {
        let enabled = engine.isReady && !watch.newSessionBlocked
        // Save as Preset also waits while a text field is edited or a
        // panel is key (`isForwarding`): it opens a sheet with its own field.
        let saveAsEnabled = enabled && !watch.isForwarding

        CommandGroup(replacing: .newItem) {
            Button(Self.newSessionTitle) { confirmAndRun() }
                .keyboardShortcut(Self.newSessionShortcut)
                .disabled(!enabled)
            Button("Save as Preset...") { requestSaveAsPreset() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(!saveAsEnabled)
            Divider()
            Button(Self.recordTitle(isRecording: recorder.isRecording)) { recorder.toggleRecord() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!Self.recordEnabled(isReady: engine.isReady, isForwarding: watch.isForwarding,
                                               canPlay: engine.canPlay, isRecording: recorder.isRecording))
        }
    }

    /// Ask, then reset. The enabled check repeats at click time, so it holds
    /// even if the menu state lags.
    @MainActor
    private func confirmAndRun() {
        guard newSessionEnabled() else { return }
        let alert = NewSessionAlert.make(presetName: engine.patternView.presetName)
        let engine = engine
        DiscardConfirmation.present(alert) {
            engine.newSession(preferences: .shared)
        }
    }

    /// Open the Save as Preset sheet on the main window, reopening it when
    /// the user closed it (its new ContentView takes the pending request).
    /// The enabled check repeats at click time.
    @MainActor
    private func requestSaveAsPreset() {
        guard newSessionEnabled(), !PatternCommands.shortcutsForwardToResponderChain() else { return }
        if let window = WeakWindowRef.main.window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
        } else if !WeakWindowRef.main.isOpen {
            openWindow(id: "main")
        }
        PresetBrowser.shared.requestSave()
    }
}

/// A destructive confirmation (New Session, loading a preset over changes,
/// deleting a preset): a sheet on the main window when it is on screen,
/// brought to the front so the sheet takes the keys, else app-modal.
/// The second button confirms; Escape cancels.
enum DiscardConfirmation {
    @MainActor
    static func present(_ alert: NSAlert, onConfirm: @escaping @MainActor () -> Void) {
        // Cancel takes Return, which drops NSAlert's Escape on "Cancel";
        // this monitor, scoped to the alert window, restores it.
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, event.window === alert.window else { return event }
            alert.buttons[0].performClick(nil)
            return nil
        }
        let finish: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            if let escape { NSEvent.removeMonitor(escape) }
            if response == .alertSecondButtonReturn { onConfirm() }
        }
        if let window = WeakWindowRef.main.window, window.isVisible {
            // Belt and braces: newSessionBlocks already covers this.
            guard window.attachedSheet == nil else { finish(.cancel); return }
            // Bring the main window forward so the sheet takes the keys
            // when the Mixer or LFO Routing window was key.
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { finish(response) }
            }
        } else {
            finish(alert.runModal())
        }
    }
}

/// The New Session confirmation: Cancel (the default, Return) and New
/// Session (destructive). PRESETS > Init asks with it too.
enum NewSessionAlert {
    static let title = "Start a new session?"

    static func message(presetName: String?) -> String {
        let lead = "This clears all 16 patterns and the song, the sounds, FX, LFOs, envelopes, mixer and master bus. "
        let name = presetName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty
            ? lead + "Save first to keep this session."
            : lead + "Save first to keep \"\(name)\"."
    }

    @MainActor
    static func make(presetName: String?) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message(presetName: presetName)
        // NSAlert gives a button titled "Cancel" the Escape key equivalent,
        // even as the first button, so Cancel takes Return explicitly (a
        // reflexive Return keeps the work). That drops Escape; the keyDown
        // monitor in `DiscardConfirmation.present` restores it.
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        let newSession = alert.addButton(withTitle: "New Session")
        newSession.hasDestructiveAction = true
        return alert
    }

    /// Title of the load confirmation for `title` (a preset or file name).
    static func loadTitle(_ title: String) -> String {
        "Load \"\(title)\"?"
    }

    static func loadMessage(presetName: String?) -> String {
        let lead = "This replaces the steps, sounds, FX, LFOs, envelopes, mixer and master bus. "
        let name = presetName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty
            ? lead + "Save first to keep this pattern."
            : lead + "Save first to keep \"\(name)\"."
    }

    /// The confirmation before a preset or an opened file replaces a
    /// changed pattern: Cancel (the default, Return) and Load (destructive).
    @MainActor
    static func makeLoad(presetName: String?, loading title: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = loadTitle(title)
        alert.informativeText = loadMessage(presetName: presetName)
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        let load = alert.addButton(withTitle: "Load")
        load.hasDestructiveAction = true
        return alert
    }
}
