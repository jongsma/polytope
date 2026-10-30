import AppKit
import SwiftUI

/// File menu: New Pattern (Cmd+N), which resets the session to a blank
/// launch after a confirmation. Replaces SwiftUI's "New Window": the app
/// has one engine, so a second main window would only mirror the first.
/// (The LFO window reopens a closed main window with
/// `openWindow(id: "main")`, not through this menu.)
struct FileCommands: Commands {
    let engine: SequencerEngine
    private let watch = ForwardingWatch.shared

    /// New Pattern is enabled once the engine is ready and while no modal
    /// session runs and no sheet is open (`newPatternBlocks`). A text field
    /// being edited does not disable it: Cmd+N has no text-editing meaning,
    /// and the confirmation follows.
    static func newPatternEnabled(isReady: Bool,
                                  modalSessionRunning: Bool,
                                  sheetIsOpen: Bool) -> Bool {
        isReady && !modalSessionRunning && !sheetIsOpen
    }

    /// True when New Pattern must wait: a modal session runs (the Save /
    /// Open panels and an app-modal alert all use `runModal`), the key
    /// window is a sheet (the Export sheet, the alert sheet), or the main
    /// window has a sheet attached (the Export sheet while the Mixer is
    /// key). Unlike the Edit menu's `keyWindowIsSheetOrPanel`, a key panel
    /// does not block it: the track-rename popover's window is a panel.
    @MainActor
    static func newPatternBlocks(keyWindow: NSWindow?,
                                 mainWindow: NSWindow?,
                                 modalSessionRunning: Bool) -> Bool {
        let keyIsSheet = keyWindow.map { $0.isSheet || $0.sheetParent != nil } ?? false
        let mainHasSheet = mainWindow?.attachedSheet != nil
        return !newPatternEnabled(isReady: true,
                                  modalSessionRunning: modalSessionRunning,
                                  sheetIsOpen: keyIsSheet || mainHasSheet)
    }

    /// `newPatternBlocks` for the app's current state.
    @MainActor
    static func newPatternBlocks() -> Bool {
        newPatternBlocks(keyWindow: NSApp.keyWindow,
                         mainWindow: WeakWindowRef.main.window,
                         modalSessionRunning: NSApp.modalWindow != nil)
    }

    /// `newPatternEnabled` for the engine and the app's current state.
    @MainActor
    func newPatternEnabled() -> Bool {
        engine.isReady && !Self.newPatternBlocks()
    }

    var body: some Commands {
        let enabled = engine.isReady && !watch.newPatternBlocked

        CommandGroup(replacing: .newItem) {
            Button("New Pattern") { confirmAndRun() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!enabled)
        }
    }

    /// Ask, then reset. The enabled check repeats at click time, so it holds
    /// even if the menu state lags. The alert is a sheet on the main window
    /// when it is on screen, else app-modal.
    @MainActor
    private func confirmAndRun() {
        guard newPatternEnabled() else { return }
        let alert = NewPatternAlert.make(presetName: engine.patternView.presetName)
        let engine = engine
        let run: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertSecondButtonReturn {
                engine.newPattern(preferences: .shared)
            }
        }
        // Cancel takes Return, which drops NSAlert's Escape on "Cancel";
        // this monitor, scoped to the alert window, restores it.
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, event.window === alert.window else { return event }
            alert.buttons[0].performClick(nil)
            return nil
        }
        let finish: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            if let escape { NSEvent.removeMonitor(escape) }
            run(response)
        }
        if let window = WeakWindowRef.main.window, window.isVisible {
            // Belt and braces: newPatternBlocks already covers this.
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

/// The New Pattern confirmation: Cancel (the default, Return) and New
/// Pattern (destructive).
enum NewPatternAlert {
    static let title = "Start a new pattern?"

    static func message(presetName: String?) -> String {
        let lead = "This clears the steps, sounds, FX, LFOs, mixer and master bus. "
        let name = presetName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty
            ? lead + "Save first to keep this pattern."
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
        // monitor in `FileCommands.confirmAndRun` restores it.
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        let newPattern = alert.addButton(withTitle: "New Pattern")
        newPattern.hasDestructiveAction = true
        return alert
    }
}
