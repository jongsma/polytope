import SwiftUI
import AppKit

/// SOUND pulldown next to ENGINE in the editor: save the selected track's
/// sound to the library, load a saved sound onto it, or reveal the
/// library folder in Finder.
struct SoundPresetMenu: View {
    @Bindable var engine: SequencerEngine
    let track: String

    @State private var sounds: [SoundPreset] = []
    @State private var showSavePrompt = false
    @State private var saveName = ""
    @State private var confirmOverwrite = false
    @State private var errorMessage: String?

    @ScaledMetric private var pulldownHorizontalPadding: CGFloat = 16
    @ScaledMetric private var pulldownVerticalPadding: CGFloat = 8

    var body: some View {
        let groups = Self.grouped(sounds, engines: SynthEngines.all)
        Menu {
            Button("Save Sound...") { beginSave() }
                .disabled(!SynthEngines.all.contains {
                    $0.name == engine.patternView.engineName(for: track)
                })
            Divider()
            if groups.available.isEmpty && groups.unavailable.isEmpty {
                Button("No saved sounds") {}.disabled(true)
            }
            ForEach(groups.available, id: \.engineName) { group in
                Menu(group.engineName.humanisedIdentifier) {
                    ForEach(Array(group.sounds.enumerated()), id: \.offset) { _, sound in
                        Button(sound.name) { engine.applySound(sound, to: track) }
                    }
                }
            }
            if !groups.unavailable.isEmpty {
                Menu("Unavailable") {
                    ForEach(Array(groups.unavailable.enumerated()), id: \.offset) { _, sound in
                        Button("\(sound.name) (\(sound.engineName))") {}.disabled(true)
                    }
                }
            }
            Divider()
            Button("Show in Finder") { showInFinder() }
        } label: {
            label
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Save or load a sound")
        .tooltip("Save or load a sound")
        .onAppear(perform: reload)
        .onChange(of: track) { reload() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .alert("Save Sound", isPresented: $showSavePrompt) {
            TextField("Name", text: $saveName)
            Button("Save") { requestSave() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves this track's engine, parameters and FX.")
        }
        .confirmationDialog("Replace existing sound \"\(saveName)\"?",
                            isPresented: $confirmOverwrite) {
            Button("Replace", role: .destructive) { performSave() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Could not save sound",
               isPresented: Binding(get: { errorMessage != nil },
                                    set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    /// Same look as `EditorPanel.pulldownLabel` so RHYTHM / ENGINE / SOUND match.
    private var label: some View {
        HStack(spacing: 8) {
            Text("SOUND")
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(Color.secondary)
            Text("Presets")
                .font(.mono(.subheadline, weight: .bold))
                .foregroundStyle(Color.primary)
            Image(systemName: "chevron.down")
                .font(.system(size: 10))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
        .padding(.horizontal, pulldownHorizontalPadding)
        .padding(.vertical, pulldownVerticalPadding)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.08))
        )
    }

    // MARK: - Actions

    private func reload() {
        guard let dir = try? SoundLibrary.defaultDirectory() else { sounds = []; return }
        sounds = SoundLibrary.list(in: dir)
    }

    private func beginSave() {
        saveName = engine.patternView.engineName(for: track).humanisedIdentifier
        showSavePrompt = true
    }

    private func requestSave() {
        let name = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        saveName = name
        guard let dir = try? SoundLibrary.defaultDirectory() else {
            errorMessage = "The sound library folder could not be created."
            return
        }
        if SoundLibrary.exists(named: name, in: dir) {
            // Defer so the Save alert finishes dismissing before the dialog presents.
            DispatchQueue.main.async { confirmOverwrite = true }
        } else {
            performSave()
        }
    }

    private func performSave() {
        do {
            let dir = try SoundLibrary.defaultDirectory()
            let preset = SoundPreset.from(patternView: engine.patternView, track: track, name: saveName)
            try SoundLibrary.save(preset, in: dir)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func showInFinder() {
        guard let dir = try? SoundLibrary.defaultDirectory() else { return }
        NSWorkspace.shared.open(dir)
    }

    // MARK: - Grouping

    /// Group sounds by engine, in `engines` order; engines with no sounds
    /// are omitted; sounds whose engine is not in `engines` go to
    /// `unavailable`. Sound order within a group follows the input.
    nonisolated static func grouped(_ sounds: [SoundPreset], engines: [any SynthEngine])
        -> (available: [(engineName: String, sounds: [SoundPreset])], unavailable: [SoundPreset]) {
        let known = Set(engines.map(\.name))
        var available: [(engineName: String, sounds: [SoundPreset])] = []
        for e in engines {
            let matches = sounds.filter { $0.engineName == e.name }
            if !matches.isEmpty { available.append((engineName: e.name, sounds: matches)) }
        }
        let unavailable = sounds.filter { !known.contains($0.engineName) }
        return (available, unavailable)
    }
}
