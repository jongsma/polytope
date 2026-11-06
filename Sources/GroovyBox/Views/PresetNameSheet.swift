import AppKit
import SwiftUI

/// Copy and rules of the Save as Preset / Rename sheet.
enum PresetNameSheetText {
    static let saveTitle = "Save as Preset"
    static let renameTitle = "Rename Preset"
    static let saveNote = "Saves the whole pattern in Polytope. Use Save to export it as a file to share."

    /// A name can be saved when it is not blank once trimmed.
    static func canSave(name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func replaceTitle(_ name: String) -> String {
        "Replace existing preset \"\(name)\"?"
    }
}

/// The name sheet: Save as Preset (Name and optional Artist) or Rename
/// (Name only). Lives in its own sheet window, so Return and Space typed in
/// the fields never reach the grid or the transport.
struct PresetNameSheet: View {
    enum Mode {
        case save
        case rename(UserPreset)
    }

    /// One opening of the sheet, with its mode fixed when it opens, so the
    /// title does not change while the sheet closes.
    struct Request: Identifiable {
        let id = UUID()
        let mode: Mode
    }

    let mode: Mode
    let engine: SequencerEngine
    let onDone: () -> Void

    @State private var name = ""
    @State private var artist = ""
    @State private var confirmReplace = false
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool

    private var isSave: Bool {
        if case .save = mode { return true }
        return false
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isSave ? PresetNameSheetText.saveTitle : PresetNameSheetText.renameTitle)
                .font(.mono(.headline, weight: .bold))

            VStack(alignment: .leading, spacing: 4) {
                Text("Name").font(.mono(.caption)).foregroundStyle(.secondary)
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.mono(.body))
                    .focused($nameFocused)
                    .accessibilityLabel("Preset name")
                    .tooltip("Name shown in the PRESETS menu")
            }

            if isSave {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Artist").font(.mono(.caption)).foregroundStyle(.secondary)
                    TextField("Artist", text: $artist, prompt: Text("Optional"))
                        .textFieldStyle(.roundedBorder)
                        .font(.mono(.body))
                        .accessibilityLabel("Artist, optional")
                        .tooltip("Optional artist name, saved with the preset")
                }
                Text(PresetNameSheetText.saveNote)
                    .font(.mono(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onDone() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel")
                    .tooltip("Close without saving (Escape)")
                Button(isSave ? "Save" : "Rename") { requestCommit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!PresetNameSheetText.canSave(name: name))
                    .accessibilityLabel(isSave ? "Save preset" : "Rename preset")
                    .tooltip(isSave ? "Save the pattern as a preset (Return)"
                                    : "Rename the preset (Return)")
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            switch mode {
            case .save:
                name = engine.patternView.presetName ?? ""
                artist = engine.patternView.presetArtist ?? Preferences.shared.lastPresetArtist
            case .rename(let entry):
                name = entry.name
            }
            nameFocused = true
        }
        .confirmationDialog(PresetNameSheetText.replaceTitle(trimmedName),
                            isPresented: $confirmReplace) {
            Button("Replace", role: .destructive) { commit() }
            // Return keeps the existing preset.
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        }
        .alert(isSave ? "Could not save the preset" : "Could not rename the preset",
               isPresented: Binding(get: { errorMessage != nil },
                                    set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    /// Save or rename, asking first when the name maps to another preset's
    /// file.
    private func requestCommit() {
        guard PresetNameSheetText.canSave(name: name), !confirmReplace else { return }
        guard let dir = PresetBrowser.shared.directory() else {
            errorMessage = "The Presets folder could not be created."
            return
        }
        if let existing = PresetLibrary.existingFile(named: trimmedName, in: dir) {
            let ownFile: Bool
            if case .rename(let entry) = mode {
                ownFile = PresetLibrary.sameFile(existing, entry.url)
            } else {
                ownFile = false
            }
            if !ownFile {
                confirmReplace = true
                return
            }
        }
        commit()
    }

    private func commit() {
        guard let dir = PresetBrowser.shared.directory() else {
            errorMessage = "The Presets folder could not be created."
            return
        }
        switch mode {
        case .save:
            if let failure = PresetFileIO.saveAsPreset(engine: engine, name: name,
                                                       artist: artist, in: dir) {
                errorMessage = "\(failure.fileName): \(failure.reason)"
                return
            }
            Preferences.shared.lastPresetArtist =
                artist.trimmingCharacters(in: .whitespacesAndNewlines)
        case .rename(let entry):
            do {
                try PresetFileIO.renamePreset(entry, to: name, in: dir, engine: engine)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        PresetBrowser.shared.reload()
        onDone()
    }
}
