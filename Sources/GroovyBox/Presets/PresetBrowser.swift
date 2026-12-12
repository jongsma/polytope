import AppKit
import Foundation
import Observation

/// State and actions of the PRESETS pulldown: the user preset list, the
/// Save as Preset / Rename sheet requests, loading with the unsaved-changes
/// check, and Delete. One shared instance (like `ExportController.shared`),
/// so the File menu, which cannot hold view state, reaches the sheet.
@MainActor
@Observable
final class PresetBrowser {
    static let shared = PresetBrowser()

    /// User presets in menu order (`PresetLibrary.list`).
    private(set) var userPresets: [UserPreset] = []

    /// Bumped by "Save as Preset..." (menu or Option-Cmd-S, `requestSave`).
    /// A token, not a flag: `ContentView` observes it with `initial: true`
    /// and takes each request once (`consumeSaveRequest`), so a request
    /// made while the main window was closed opens the sheet when it
    /// reopens, and a second request is a change even if the first was
    /// never handled.
    private(set) var saveRequest: UInt = 0
    /// The last request `consumeSaveRequest` took or `discardRequests`
    /// dropped.
    @ObservationIgnored private var handledSave: UInt = 0

    /// The user preset being renamed; `ContentView` shows the name sheet in
    /// Rename mode while it is set.
    var renaming: UserPreset?

    /// A failed load or delete, shown by `ContentView` as an alert.
    var failure: (title: String, failure: ExportFailure)?

    /// Internal so tests can use their own instance; the app uses `shared`.
    init() {}

    /// Ask for the Save as Preset sheet.
    func requestSave() {
        saveRequest &+= 1
    }

    /// True once per outstanding save request; the caller opens the sheet.
    func consumeSaveRequest() -> Bool {
        guard saveRequest != handledSave else { return false }
        handledSave = saveRequest
        return true
    }

    /// The name sheet closed: drop any request made while it was open, and
    /// the rename.
    func discardRequests() {
        handledSave = saveRequest
        renaming = nil
    }

    /// The user Presets folder, or nil when it cannot be created.
    func directory() -> URL? {
        try? PresetLibrary.defaultDirectory()
    }

    /// Re-read the Presets folder.
    func reload() {
        let list = directory().map(PresetLibrary.list(in:)) ?? []
        if list != userPresets { userPresets = list }
    }

    /// Load `source`, asking first when the pattern changed since it was
    /// loaded or saved. Init asks with the New Session alert.
    func choose(_ source: PresetSource, engine: SequencerEngine) {
        let load: @MainActor () -> Void = { [weak self] in
            if let failure = PresetLoader.load(source, into: engine, preferences: .shared) {
                self?.failure = ("Could not load the preset", failure)
            }
        }
        guard engine.hasUnsavedChanges else { load(); return }
        let presetName = engine.patternView.presetName
        let alert = source == .initPattern
            ? NewSessionAlert.make(presetName: presetName)
            : NewSessionAlert.makeLoad(presetName: presetName,
                                       loading: PresetLoader.title(of: source))
        DiscardConfirmation.present(alert, onConfirm: load)
    }

    /// Open the name sheet in Rename mode for `entry`.
    func beginRename(_ entry: UserPreset) {
        renaming = entry
    }

    /// The Delete confirmation: Cancel (the default, Return) and Delete
    /// (destructive).
    func confirmDelete(_ entry: UserPreset) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete \"\(entry.name)\"?"
        alert.informativeText = "This moves the preset to the Trash."
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        return alert
    }

    /// Ask, then move `entry`'s file to the Trash and reload.
    func delete(_ entry: UserPreset) {
        DiscardConfirmation.present(confirmDelete(entry)) { [weak self] in
            do {
                try PresetLibrary.delete(entry)
            } catch {
                self?.failure = ("Could not delete the preset",
                                 ExportFailure(fileName: entry.url.lastPathComponent,
                                               reason: error.localizedDescription))
            }
            self?.reload()
        }
    }

    /// Reveal the Presets folder in Finder.
    func showInFinder() {
        guard let dir = directory() else { return }
        NSWorkspace.shared.open(dir)
    }
}
