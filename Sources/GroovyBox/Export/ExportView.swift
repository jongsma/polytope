import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    let patternView: PatternView
    let setupPublisher: StreamedSetupPublisher?
    let engine: SequencerEngine
    @Binding var isPresented: Bool

    @State private var selectedTracks: Set<Int> = Set(0..<Const.tracks.count)
    @State private var format: String
    @State private var lengthChoice: ExportLengthChoice = .longestTrack
    @State private var repetitions: Int = 1
    @State private var exportMode: String
    @State private var bypassFX: Bool
    @State private var tail: ExportTail
    @State private var failedExport: ExportOutcome?

    init(patternView: PatternView,
         setupPublisher: StreamedSetupPublisher?,
         engine: SequencerEngine,
         isPresented: Binding<Bool>,
         defaultFormat: String = "WAV 16-bit",
         defaultMode: String = "Mix",
         defaultBypassFX: Bool = false,
         defaultTail: ExportTail = .loop) {
        self.patternView = patternView
        self.setupPublisher = setupPublisher
        self.engine = engine
        self._isPresented = isPresented
        self._format = State(initialValue: defaultFormat)
        self._exportMode = State(initialValue: defaultMode)
        self._bypassFX = State(initialValue: defaultBypassFX)
        self._tail = State(initialValue: defaultTail)
    }

    @Environment(\.theme) private var theme

    private let formats = ["WAV 16-bit", "WAV 24-bit", "AIFF 16-bit", "AIFF 24-bit", "MIDI"]
    private let modes = ["Mix", "Stems"]

    static let tailHelp = """
        LOOP: the file loops seamlessly; it starts with the echoes of the previous pass
        RING OUT: the file keeps going until the delay and reverb have died away
        """

    /// The LFO fit note (export-matches-playback Behaviour 6), measured
    /// over the whole file: for an audio export that loops, i.e. LOOP with
    /// FX, or any dry export (BYPASS FX ignores TAIL and its Sound / level /
    /// pan LFOs still jump at the seam). Never for MIDI.
    private var lfoFitNotes: [String] {
        guard format != "MIDI", bypassFX || tail == .loop else { return [] }
        return ExportLFOFit.notes(lfos: engine.lfos, exportSteps: exportSteps * repetitions)
    }

    /// The chosen LENGTH, or Longest track when Full cycle is over the cap
    /// (the `onChange` fallback normally switches the picker already).
    private var effectiveLength: ExportLengthChoice {
        ExportLength.resolved(lengthChoice, patternView.pending, repetitions: repetitions)
    }

    /// One pass of the chosen LENGTH, in steps, for the pattern as it is now.
    private var exportSteps: Int {
        ExportLength.steps(effectiveLength, patternView.pending)
    }

    /// Full cycle fits the 10-minute cap at this tempo and REPEAT (R11).
    private var fullCycleAvailable: Bool {
        ExportLength.isAvailable(.fullCycle, patternView.pending, repetitions: repetitions)
    }

    static let fullCycleCapNote = "Full cycle is over 10 minutes at this tempo"

    var body: some View {
        VStack(spacing: 16) {
            Text("EXPORT")
                .font(.mono(.title2, weight: .bold))
                .foregroundStyle(theme.accent)

            // Track selection
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("TRACKS")
                        .font(.mono(.body, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Spacer()
                    Button {
                        if selectedTracks.count == Const.tracks.count {
                            selectedTracks.removeAll()
                        } else {
                            selectedTracks = Set(0..<Const.tracks.count)
                        }
                    } label: {
                        Text(selectedTracks.count == Const.tracks.count ? "NONE" : "ALL")
                            .font(.mono(.callout, weight: .bold))
                            .foregroundStyle(Color.secondary.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    ForEach(Array(Const.tracks.enumerated()), id: \.offset) { idx, track in
                        let isSelected = selectedTracks.contains(idx)
                        let color = theme.trackColor(track, custom: patternView.customColor(for: track))
                        Button {
                            if isSelected { selectedTracks.remove(idx) }
                            else { selectedTracks.insert(idx) }
                        } label: {
                            Text(patternView.displayName(for: track))
                                .font(.mono(.callout, weight: .bold))
                                .foregroundStyle(isSelected ? .black : color)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(isSelected ? color : Color.primary.opacity(0.08))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Settings row
            HStack(spacing: 20) {
                // Format
                VStack(alignment: .leading, spacing: 4) {
                    Text("FORMAT")
                        .font(.mono(.footnote, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Picker("", selection: $format) {
                        ForEach(formats, id: \.self) { Text($0) }
                    }
                    .frame(width: 120)
                }

                // Length: Longest track or Full cycle (R12: Full cycle is
                // disabled past the 10-minute cap, with a note below).
                VStack(alignment: .leading, spacing: 4) {
                    Text("LENGTH")
                        .font(.mono(.footnote, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Picker("", selection: $lengthChoice) {
                        ForEach(ExportLengthChoice.allCases, id: \.self) { choice in
                            Text("\(choice.displayName) (\(ExportLength.steps(choice, patternView.pending)) steps)")
                                .tag(choice)
                                .disabled(choice == .fullCycle && !fullCycleAvailable)
                                .selectionDisabled(choice == .fullCycle && !fullCycleAvailable)
                        }
                    }
                    .frame(width: 170)
                }
                .onChange(of: fullCycleAvailable) {
                    lengthChoice = effectiveLength
                }

                // Repetitions
                VStack(alignment: .leading, spacing: 4) {
                    Text("REPEAT")
                        .font(.mono(.footnote, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Picker("", selection: $repetitions) {
                        ForEach(1...16, id: \.self) { Text("\($0)x").tag($0) }
                    }
                    .frame(width: 70)
                }

                // Export mode
                VStack(alignment: .leading, spacing: 4) {
                    Text("MODE")
                        .font(.mono(.footnote, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Picker("", selection: $exportMode) {
                        ForEach(modes, id: \.self) { Text($0) }
                    }
                    .frame(width: 80)
                }

                // Bypass FX
                if format != "MIDI" {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("BYPASS FX")
                            .font(.mono(.footnote, weight: .bold))
                            .foregroundStyle(Color.secondary.opacity(0.6))
                        Toggle("", isOn: $bypassFX)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    // Tail: greyed out while BYPASS FX is on (no FX tails).
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TAIL")
                            .font(.mono(.footnote, weight: .bold))
                            .foregroundStyle(Color.secondary.opacity(0.6))
                        Picker("", selection: $tail) {
                            ForEach(ExportTail.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        .frame(width: 110)
                        .disabled(bypassFX)
                        // Outside `.disabled`, so it still explains a greyed-out TAIL.
                        .tooltip(Self.tailHelp)
                    }
                    .onChange(of: tail) { _, newValue in
                        Preferences.shared.defaultExportTail = newValue
                    }
                }
            }

            if !fullCycleAvailable {
                Text("\(Self.fullCycleCapNote) (\(ExportLength.fullCycleSteps(patternView.pending)) steps)")
                    .font(.mono(.footnote))
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // LFOs whose cycle does not fit a LOOP export.
            let notes = lfoFitNotes
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(notes, id: \.self) { line in
                        Text(line)
                            .font(.mono(.footnote))
                            .foregroundStyle(Color.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Buttons
            HStack(spacing: 16) {
                Button("Cancel") {
                    isPresented = false
                }
                .buttonStyle(.bordered)

                Button("Export") {
                    performExport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedTracks.isEmpty)
            }
        }
        .padding(24)
        .liquidGlassBackground()
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .frame(width: 700)
        .alert("Export failed",
               isPresented: Binding(get: { failedExport != nil },
                                    set: { if !$0 { failedExport = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failedExport?.alertMessage ?? "")
        }
    }

    private func performExport() {
        let indices = Array(selectedTracks).sorted()

        if format == "MIDI" {
            exportMIDI(indices: indices)
        } else {
            exportAudio(indices: indices)
        }
    }

    private func exportAudio(indices: [Int]) {
        guard let publisher = setupPublisher else { return }

        let audioFormat: AudioExportFormat
        switch format {
        case "WAV 24-bit": audioFormat = .wav24
        case "AIFF 16-bit": audioFormat = .aiff16
        case "AIFF 24-bit": audioFormat = .aiff24
        default: audioFormat = .wav16
        }

        // Every export renders through the live pipeline with a private
        // snapshot of the current settings (`OfflineRender`): the live
        // engine is never paused or reset. Stems carry their track FX
        // unless BYPASS FX is on.
        func render(_ output: OfflineRender.Output) -> [StereoBuffer] {
            // Let queued setup publishes (knob drags, timbre drift) land so
            // the export matches what the user last heard.
            publisher.waitUntilIdle()
            let snapshot = engine.makeExportSnapshot(dry: bypassFX)
            return OfflineRender.render(snapshot, trackIndices: indices, length: effectiveLength,
                                        repetitions: repetitions, tail: tail, output: output)
        }

        if exportMode == "Stems" {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.title = "Choose Export Folder"
            panel.directoryURL = defaultExportFolderURL()
            guard panel.runModal() == .OK, let folder = panel.url else { return }

            finish(ExportWriter.writeStems(render(.stems), into: folder, format: audioFormat))
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: audioFormat.fileExtension)!]
            panel.nameFieldStringValue = "export.\(audioFormat.fileExtension)"
            panel.title = "Export Audio"
            panel.directoryURL = defaultExportFolderURL()
            guard panel.runModal() == .OK, let url = panel.url else { return }

            if let mix = render(.mix).first {
                finish(ExportWriter.writeMix(mix, to: url, format: audioFormat))
            } else {
                isPresented = false
            }
        }
    }

    /// Closes the sheet on success; on failure keeps it open and shows the alert.
    private func finish(_ outcome: ExportOutcome) {
        if outcome.succeeded {
            isPresented = false
        } else {
            failedExport = outcome
        }
    }

    private func exportMIDI(indices: [Int]) {
        let steps = exportSteps
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mid")!]
        panel.nameFieldStringValue = "export.mid"
        panel.title = "Export MIDI"
        panel.directoryURL = defaultExportFolderURL()
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let data: Data
        if exportMode == "Stems" {
            data = MIDIExporter.exportStems(
                pattern: patternView.pending,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions
            )
        } else {
            data = MIDIExporter.exportMix(
                pattern: patternView.pending,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions
            )
        }

        finish(ExportWriter.writeMIDI(data, to: url))
    }

    /// Resolves the user-picked export folder bookmark. Returns nil when
    /// no folder is set or the bookmark cannot be resolved -- callers
    /// pass nil to `panel.directoryURL`, which falls back to AppKit's
    /// default location.
    private func defaultExportFolderURL() -> URL? {
        guard let bookmark = Preferences.shared.defaultExportFolderBookmark
        else { return nil }
        var stale = false
        // stale flag intentionally unread -- export-folder bookmarks are
        // an initial-directory convenience, not load-bearing.
        return try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale)
    }
}
