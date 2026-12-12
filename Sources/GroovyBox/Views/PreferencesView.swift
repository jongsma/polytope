import os
import SwiftUI
import UniformTypeIdentifiers

/// Settings panel rendered inside the standard SwiftUI `Settings { }`
/// scene -- bound to `Cmd+,` automatically. Tabbed layout matches macOS
/// conventions (System Settings, Mac App Store, Numbers, etc.).
struct PreferencesView: View {
    @Bindable var preferences: Preferences
    /// The loaded preset's name, for the Recording tab's name preview.
    var presetName: String? = nil

    var body: some View {
        TabView {
            GeneralPreferences(preferences: preferences)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(0)

            SessionPreferences(preferences: preferences)
                .tabItem { Label("Session", systemImage: "metronome") }
                .tag(1)

            TracksPreferences(preferences: preferences)
                .tabItem { Label("Tracks", systemImage: "slider.horizontal.3") }
                .tag(2)

            AudioPreferences(preferences: preferences)
                .tabItem { Label("Audio", systemImage: "waveform") }
                .tag(3)

            ExportPreferences(preferences: preferences)
                .tabItem { Label("Export", systemImage: "square.and.arrow.up") }
                .tag(4)

            RecordingPreferences(preferences: preferences, presetName: presetName)
                .tabItem { Label("Recording", systemImage: "record.circle") }
                .tag(5)

            AccessibilityPreferences(preferences: preferences)
                .tabItem { Label("Accessibility", systemImage: "accessibility") }
                .tag(6)
        }
        .overlay(alignment: .bottomTrailing) {
            ManualHelpButton(anchor: .preferences)
                .padding(12)
        }
        .frame(width: 560, height: 420)
    }
}

private struct GeneralPreferences: View {
    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "PreferencesView")
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $preferences.themeRawValue) {
                    ForEach(ThemeVariant.allCases) { variant in
                        Text(variant.displayName).tag(variant.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Text(themeBlurb)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Appearance")
            }

            Section {
                Picker("On launch", selection: $preferences.startupMode) {
                    ForEach(StartupMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                if preferences.startupMode == .defaultPreset {
                    HStack {
                        Text(defaultPresetLabel)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose...") { pickDefaultPreset() }
                    }
                }
            } header: {
                Text("Startup")
            } footer: {
                Text("Last pattern resumes where you left off. Blank pattern starts from the Session defaults. Default preset loads the chosen .groovy file.")
            }

            Section {
                AccentOverrideRow(preferences: preferences)
            } header: {
                Text("Accent colour")
            } footer: {
                Text("Overrides the accent of the active theme. Chrome (window backgrounds, materials) stays semantic.")
            }
        }
        .formStyle(.grouped)
    }

    private var themeBlurb: String {
        "System follows the OS appearance. Catppuccin variants override the accent colour and the track colours; chrome (window backgrounds, materials) stays semantic."
    }

    private var defaultPresetLabel: String {
        guard let bookmark = preferences.defaultPresetBookmark else {
            return "No file selected"
        }
        var stale = false
        // stale flag intentionally unread here -- this is a display-only path.
        // Bookmark refresh is the responsibility of SessionPersistence.restoreOrSeed
        // (TODO(v0.8) there).
        if let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale) {
            return url.lastPathComponent
        }
        return "Bookmark unresolved"
    }

    private func pickDefaultPreset() {
        let panel = NSOpenPanel()
        if let groovyType = UTType(filenameExtension: "groovy") {
            panel.allowedContentTypes = [groovyType]
        }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            preferences.defaultPresetBookmark = bookmark
        } catch {
            Self.log.error("Failed to create security-scoped bookmark for preset: \(String(describing: error), privacy: .public)")
        }
    }
}

private struct AccentOverrideRow: View {
    @Bindable var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Override theme accent", isOn: Binding(
                get: { isPaletteOverride },
                set: { newValue in
                    if newValue {
                        preferences.accentOverride = .palette(
                            hex: TrackPalette.entries.first?.hex ?? "#007AFF")
                    } else {
                        preferences.accentOverride = .theme
                    }
                }
            ))

            if isPaletteOverride {
                HStack(spacing: 6) {
                    ForEach(TrackPalette.entries, id: \.hex) { entry in
                        Button {
                            preferences.accentOverride = .palette(hex: entry.hex)
                        } label: {
                            Circle()
                                .fill(entry.color)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary,
                                                lineWidth: isSelected(entry) ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                        .help(entry.label)
                    }
                }
            }
        }
    }

    private var isPaletteOverride: Bool {
        if case .palette = preferences.accentOverride { return true }
        return false
    }

    private func isSelected(_ entry: TrackPalette.Entry) -> Bool {
        if case .palette(let hex) = preferences.accentOverride {
            return hex == entry.hex
        }
        return false
    }
}


private struct SessionPreferences: View {
    @Bindable var preferences: Preferences

    private var grooveStyles: [String] {
        Array(Const.grooveStyles.keys).sorted()
    }

    var body: some View {
        Form {
            Section {
                Stepper(value: $preferences.defaultBPM,
                        in: 40...240,
                        step: 1) {
                    HStack {
                        Text("Default BPM")
                        Spacer()
                        Text("\(Int(preferences.defaultBPM))")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            } header: {
                Text("Tempo")
            }

            Section {
                Picker("Groove", selection: $preferences.defaultGrooveStyle) {
                    ForEach(grooveStyles, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Groove")
            }

            Section {
                Picker("Default track length", selection: $preferences.defaultStepCount) {
                    ForEach(Preferences.defaultTrackLengthOptions, id: \.self) { length in
                        Text("\(length)").tag(length)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Track length")
            } footer: {
                Text("Sets the length of new and cleared tracks.")
            }

            Section {
                Slider(value: Binding(
                    get: { Double(preferences.defaultMasterVolume) },
                    set: { preferences.defaultMasterVolume = Float($0) }
                ), in: 0...1) {
                    Text("Master volume")
                } minimumValueLabel: {
                    Text("0").font(.caption).monospacedDigit()
                } maximumValueLabel: {
                    Text("100").font(.caption).monospacedDigit()
                }
                Text("\(Int(preferences.defaultMasterVolume * 100))%")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } header: {
                Text("Master volume")
            } footer: {
                Text("Used when starting from a blank pattern.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct TracksPreferences: View {
    @Bindable var preferences: Preferences

    private var allEngines: [(id: String, label: String)] {
        SynthEngines.all
            .map { (id: $0.name, label: $0.name) }
            .sorted { $0.label < $1.label }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Hide mini step lane",
                       isOn: $preferences.hideMiniStepLane)
                Text(stepLaneBlurb)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Editor")
            }

            Section {
                Picker("Choke groups, sounds on the same step",
                       selection: $preferences.chokeSameStep) {
                    ForEach(ChokeSameStep.allCases, id: \.self) { rule in
                        Text(rule.displayName).tag(rule)
                    }
                }
                .pickerStyle(.menu)
                .tooltip("When two sounds in one choke group hit on the same step")
            } header: {
                Text("Choke groups")
            }

            Section {
                Picker("Pattern pad click", selection: $preferences.patternPadClick) {
                    ForEach(PatternPadClick.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                Text("What a plain click on a pattern pad does while playing; Option-click does the other.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Track paste", selection: $preferences.trackPaste) {
                    ForEach(TrackPasteMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                Text("Rhythm only pastes the steps into the selected pattern and keeps the track's sound.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Patterns")
            }

            Section {
                ForEach(Const.tracks, id: \.self) { track in
                    HStack {
                        Text(track.uppercased())
                            .font(.callout)
                            .frame(width: 80, alignment: .leading)
                        Picker("", selection: engineBinding(for: track)) {
                            Text("Default").tag(Optional<String>.none)
                            ForEach(allEngines, id: \.id) { entry in
                                Text(entry.label)
                                    .tag(Optional<String>(entry.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                }
            } header: {
                Text("Default engine per track")
            } footer: {
                Text("Override the engine assigned to each track on a fresh pattern. \"Default\" uses the built-in mapping.")
            }

            Section {
                LabelledSlider(label: "Gain", value: Binding(
                    get: { Double(preferences.defaultTrackGain) },
                    set: { preferences.defaultTrackGain = Float($0) }
                ), range: 0...1.5)
                LabelledSlider(label: "Pan spread", value: Binding(
                    get: { Double(preferences.defaultPanSpread) },
                    set: { preferences.defaultPanSpread = Float($0) }
                ), range: 0...1)
                LabelledSlider(label: "Timbre drift", value: Binding(
                    get: { Double(preferences.defaultTimbreDrift) },
                    set: { preferences.defaultTimbreDrift = Float($0) }
                ), range: 0...1)
            } header: {
                Text("Global defaults")
            } footer: {
                Text("Applied to every track on a fresh pattern.")
            }
        }
        .formStyle(.grouped)
    }

    private var stepLaneBlurb: String {
        "Hides the editor's mini step lane for Manual mode (where the main grid above is already the editing surface). Phase and Polyrhythm always show the mini step lane regardless -- their source / shifted / result rows have no other home in the UI."
    }

    private func engineBinding(for track: String) -> Binding<String?> {
        Binding(
            get: { preferences.defaultEngineByTrack[track] },
            set: { newValue in
                var dict = preferences.defaultEngineByTrack
                if let id = newValue {
                    dict[track] = id
                } else {
                    dict.removeValue(forKey: track)
                }
                preferences.defaultEngineByTrack = dict
            })
    }
}

private struct LabelledSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text(String(format: "%.2f", value))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range)
        }
    }
}

private struct AudioPreferences: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("Sample rate")
                    Spacer()
                    Text("\(Const.sampleRate) Hz")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } header: {
                Text("Output")
            } footer: {
                Text("Output device picker arrives in a later release.")
            }

            Section {
                Slider(value: Binding(
                    get: { Double(preferences.safetyClipCeiling) },
                    set: { preferences.safetyClipCeiling = Float($0) }
                ), in: -3...0, step: 0.1) {
                    Text("Safety-clip ceiling")
                } minimumValueLabel: {
                    Text("-3").font(.caption).monospacedDigit()
                } maximumValueLabel: {
                    Text("0").font(.caption).monospacedDigit()
                }
                Text(String(format: "%.1f dBFS", preferences.safetyClipCeiling))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } header: {
                Text("Safety clip")
            } footer: {
                Text("Initial limiter ceiling for new sessions. Each session's limiter remains user-controllable in the master FX panel.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct ExportPreferences: View {
    @Bindable var preferences: Preferences

    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "PreferencesView")

    private let formats = ["WAV 16-bit", "WAV 24-bit", "AIFF 16-bit", "AIFF 24-bit", "MIDI"]
    private let modes = ["Mix", "Stems"]

    var body: some View {
        Form {
            Section {
                Picker("Format", selection: $preferences.defaultExportFormat) {
                    ForEach(formats, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Format")
            }

            Section {
                Picker("Mode", selection: $preferences.defaultExportMode) {
                    ForEach(modes, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Mode")
            }

            Section {
                Toggle("Bypass FX during export",
                       isOn: $preferences.defaultBypassFX)
            } header: {
                Text("FX")
            }

            Section {
                HStack {
                    Text(folderLabel)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose...") { pickDefaultFolder() }
                }
            } header: {
                Text("Default folder")
            } footer: {
                Text("Saved exports start in this folder. You can still navigate elsewhere from the save dialog.")
            }
        }
        .formStyle(.grouped)
    }

    private var folderLabel: String {
        guard let bookmark = preferences.defaultExportFolderBookmark else {
            return "No folder selected"
        }
        var stale = false
        // stale flag intentionally unread here -- this is a display-only
        // path. Bookmark refresh isn't load-bearing for export folders
        // (the user can pick a different folder per-export).
        if let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale) {
            return url.lastPathComponent
        }
        return "Bookmark unresolved"
    }

    private func pickDefaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose Default Export Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            preferences.defaultExportFolderBookmark = bookmark
        } catch {
            Self.log.error("Failed to create bookmark for export folder: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Live recording: where takes go, how they are named, their format.
private struct RecordingPreferences: View {
    @Bindable var preferences: Preferences
    let presetName: String?
    /// Resolved when the bookmark changes (`recordingFolderLabel`), not in
    /// body: resolving creates folders and opens security scopes.
    @State private var folderLabel = ""

    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "PreferencesView")

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(folderLabel)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .tooltip(folderLabel)
                    Spacer()
                    Button("Choose...") { pickFolder() }
                        .tooltip("Choose the folder takes are saved in")
                    Button("Reset to Default") { preferences.recordingFolderBookmark = nil }
                        .disabled(preferences.recordingFolderBookmark == nil)
                        .tooltip("Save takes in ~/Music/Polytope/Recordings again")
                }
            } header: {
                Text("Folder")
            } footer: {
                Text("Takes are saved here automatically. If the folder is missing, they go to ~/Music/Polytope/Recordings.")
            }

            Section {
                TextField("Prefix", text: $preferences.recordingNamePrefix)
                    .tooltip("The first part of every take's name; leave empty for none")
                Picker("Date format", selection: $preferences.recordingDateFormat) {
                    ForEach(RecordingDateFormat.allCases, id: \.self) { format in
                        Text(format.string(from: Date())).tag(format)
                    }
                }
                .pickerStyle(.menu)
                .tooltip("How the take's start time is written in its name")
                Toggle("Include the preset name", isOn: $preferences.recordingIncludesPresetName)
                    .tooltip("Put the loaded preset's name in the take's name")
                LabeledContent("Next take") {
                    Text(preview)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .tooltip("The name the next take will get (a number is added if it exists)")
            } header: {
                Text("Name")
            }

            Section {
                Picker("Format", selection: $preferences.recordingFormat) {
                    ForEach(RecordingFileFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .tooltip("The file type of new takes")
            } header: {
                Text("Format")
            } footer: {
                Text("24-bit, 44.1 kHz stereo.")
            }
        }
        .formStyle(.grouped)
        .task(id: preferences.recordingFolderBookmark) {
            folderLabel = preferences.recordingFolderLabel(defaultFolder: RecordingFolder.defaultFolder())
        }
    }

    private var preview: String {
        TakeNaming.baseName(prefix: preferences.recordingNamePrefix, presetName: presetName,
                            includePreset: preferences.recordingIncludesPresetName, date: Date(),
                            format: preferences.recordingDateFormat)
            + "." + preferences.recordingFormat.fileExtension
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose Recordings Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            preferences.recordingFolderBookmark = try RecordingFolder.makeBookmark(for: url)
        } catch {
            Self.log.error("Failed to create bookmark for recordings folder: \(String(describing: error), privacy: .public)")
        }
    }
}

private struct AccessibilityPreferences: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section {
                Slider(
                    value: $preferences.peakHoldSeconds,
                    in: 0.5...5.0,
                    step: 0.1
                ) {
                    Text("Peak-hold duration")
                } minimumValueLabel: {
                    Text("0.5")
                        .font(.caption)
                        .monospacedDigit()
                } maximumValueLabel: {
                    Text("5.0")
                        .font(.caption)
                        .monospacedDigit()
                }
                Text(String(format: "%.1f s", preferences.peakHoldSeconds))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } header: {
                Text("Mixer meters")
            } footer: {
                Text("How long the peak-hold marker on each meter stays at the captured peak before releasing.")
            }

            Section {
                Toggle("Honour macOS Reduce Motion",
                       isOn: $preferences.respectReduceMotion)
                Text("When enabled (default), animations are suppressed when macOS's Reduce Motion accessibility setting is on. Disable to keep animations regardless of the OS setting.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Motion")
            }

            Section {
                Toggle("Show tooltips", isOn: $preferences.tooltipsEnabled)
                    .help("Show hover tooltips on interactive controls. When off, .tooltip(...) calls are no-ops.")
            } header: {
                Text("Tooltips")
            }

            Section {
                Picker("Knob drag", selection: $preferences.knobDragSensitivity) {
                    ForEach(KnobDragSensitivity.allCases) { sensitivity in
                        Text(sensitivity.displayName).tag(sensitivity)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Knob drag")
            } footer: {
                Text("Slower = more precise; faster = less wrist movement.")
            }

            Section {
                Toggle("Reset on double-click",
                       isOn: $preferences.doubleClickResetEnabled)
            } header: {
                Text("Double-click reset")
            } footer: {
                Text("When on, double-click any knob to reset it to the centre of its range.")
            }
        }
        .formStyle(.grouped)
    }
}

#Preview {
    PreferencesView(preferences: Preferences.shared)
}
