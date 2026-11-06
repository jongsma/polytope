import AppKit
import SwiftUI

/// Copy of the PRESETS pulldown.
enum PresetMenuText {
    static let tooltip = "Load, save and manage pattern presets"
    static let accessibilityLabel = "Pattern presets"

    /// The loaded preset's name (as the window title), or "PRESETS".
    static func label(presetName: String?) -> String {
        let trimmed = presetName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "PRESETS" : trimmed
    }
}

/// PRESETS pulldown in the main toolbar, after Save: Init and the factory
/// starters, the user presets, Save as Preset, Rename, Delete and Show in
/// Finder. Choosing an entry loads it (asking first when the pattern has
/// unsaved changes).
struct PresetMenu: View {
    @Bindable var engine: SequencerEngine
    var browser = PresetBrowser.shared

    var body: some View {
        Menu {
            Section("Factory") {
                Button("Init") { browser.choose(.initPattern, engine: engine) }
                ForEach(FactoryPresets.all) { preset in
                    Button(preset.displayName) {
                        browser.choose(.factory(preset.id), engine: engine)
                    }
                }
            }
            Section("User") {
                if browser.userPresets.isEmpty {
                    Button("No user presets") {}.disabled(true)
                }
                ForEach(browser.userPresets, id: \.url) { entry in
                    Button { browser.choose(.user(entry.url), engine: engine) } label: {
                        Self.entryText(entry)
                    }
                }
            }
            Divider()
            Button("Save as Preset...") { browser.requestSave() }
            if !browser.userPresets.isEmpty {
                Menu("Rename") {
                    ForEach(browser.userPresets, id: \.url) { entry in
                        Button { browser.beginRename(entry) } label: { Self.entryText(entry) }
                    }
                }
                Menu("Delete") {
                    ForEach(browser.userPresets, id: \.url) { entry in
                        Button { browser.delete(entry) } label: { Self.entryText(entry) }
                    }
                }
            }
            Divider()
            Button("Show in Finder") { browser.showInFinder() }
        } label: {
            Label {
                Text(PresetMenuText.label(presetName: engine.patternView.presetName))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 140, alignment: .leading)
            } icon: {
                Image(systemName: "square.stack.3d.up")
            }
            .labelStyle(.titleAndIcon)
        }
        .accessibilityLabel(PresetMenuText.accessibilityLabel)
        .accessibilityValue(PresetMenuText.label(presetName: engine.patternView.presetName))
        .tooltip(PresetMenuText.tooltip)
        .onAppear { browser.reload() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in browser.reload() }
    }

    /// A user entry: the name, then the artist in the secondary style (a
    /// menu may drop the colour).
    static func entryText(_ entry: UserPreset) -> Text {
        guard let artist = entry.artist else { return Text(entry.name) }
        return Text(entry.name) + Text("  " + artist).foregroundColor(.secondary)
    }
}
