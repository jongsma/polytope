import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    let patternView: PatternView
    let engine: SequencerEngine
    @Binding var isPresented: Bool

    /// Holds the window's choices for the session and runs audio exports
    /// in the background.
    @Bindable var controller: ExportController

    /// MIDI only: audio export failures are shown by the controller.
    @State private var failedExport: ExportOutcome?
    /// Another window's export started while the save panel was up.
    @State private var refusal: ExportController.StartRefusal?
    /// SOURCE (S13): Song preselected in SONG mode (`initialSource`).
    @State private var source: ExportSource

    init(patternView: PatternView,
         engine: SequencerEngine,
         controller: ExportController,
         isPresented: Binding<Bool>) {
        self.patternView = patternView
        self.engine = engine
        self.controller = controller
        self._isPresented = isPresented
        self._source = State(initialValue: Self.initialSource(patternView.pending))
    }

    private var selectedTracks: Set<Int> {
        get { controller.settings.selectedTracks }
        nonmutating set { controller.settings.selectedTracks = newValue }
    }
    private var format: String { controller.settings.format }
    private var lengthChoice: ExportLengthChoice {
        get { controller.settings.lengthChoice }
        nonmutating set { controller.settings.lengthChoice = newValue }
    }
    private var repetitions: Int { controller.settings.repetitions }
    private var exportMode: String { controller.settings.exportMode }
    private var bypassFX: Bool { controller.settings.bypassFX }
    private var tail: ExportTail { controller.settings.tail }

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
        guard format != "MIDI", effectiveSource == .pattern, bypassFX || tail == .loop else { return [] }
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

    // MARK: SOURCE (S13)

    /// Song is offered when the song has rows.
    static func songOffered(_ p: SequencerPattern) -> Bool { !p.song.rows.isEmpty }

    /// Song can be picked: offered and within `ExportLength.songCapSeconds`.
    static func songEnabled(_ p: SequencerPattern) -> Bool {
        songOffered(p) && ExportLength.songAvailable(totalSamples: p.songTotalSamples)
    }

    /// Why Song is disabled, nil while it is not.
    static func songCapNote(_ p: SequencerPattern) -> String? {
        guard songOffered(p), !songEnabled(p) else { return nil }
        return "Song export is limited to 30 minutes (this song is "
            + "\(SongTiming.mmss(samples: p.songTotalSamples)))"
    }

    /// The sheet's starting SOURCE: Song in SONG mode when it can be
    /// picked, else Pattern.
    static func initialSource(_ p: SequencerPattern) -> ExportSource {
        p.songMode && songEnabled(p) ? .song : .pattern
    }

    /// The SOURCE an export uses: Song only while it can be picked.
    private var effectiveSource: ExportSource {
        source == .song && Self.songEnabled(patternView.pending) ? .song : .pattern
    }

    /// TAIL as shown: RING OUT for a song (LOOP is not offered), the
    /// session's choice for a pattern (a song never overwrites it).
    private var tailBinding: Binding<ExportTail> {
        Binding(get: { effectiveSource == .song ? .ringOut : controller.settings.tail },
                set: { if effectiveSource == .pattern { controller.settings.tail = $0 } })
    }

    var body: some View {
        VStack(spacing: 16) {
            // Title centred; the "?" trails without moving it.
            Text("EXPORT")
                .font(.mono(.title2, weight: .bold))
                .foregroundStyle(theme.accent)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    ManualHelpButton(anchor: .export)
                }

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

            // Source: Pattern or Song (S13), only when the song has rows;
            // Song is disabled past the 30-minute cap, with a note below.
            if Self.songOffered(patternView.pending) {
                let songOK = Self.songEnabled(patternView.pending)
                HStack(spacing: 12) {
                    Text("SOURCE")
                        .font(.mono(.footnote, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Picker("", selection: $source) {
                        ForEach(ExportSource.allCases, id: \.self) { choice in
                            Text(choice.displayName)
                                .tag(choice)
                                .disabled(choice == .song && !songOK)
                                .selectionDisabled(choice == .song && !songOK)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                    .accessibilityLabel("Export source")
                    Spacer()
                }
                // Back to Pattern when Song goes over the cap, or is picked
                // while over it.
                .onChange(of: songOK) {
                    source = effectiveSource
                }
                .onChange(of: source) {
                    if source != effectiveSource { source = effectiveSource }
                }
            }

            // Settings row
            HStack(spacing: 20) {
                // Format
                VStack(alignment: .leading, spacing: 4) {
                    Text("FORMAT")
                        .font(.mono(.footnote, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Picker("", selection: $controller.settings.format) {
                        ForEach(formats, id: \.self) { Text($0) }
                    }
                    .frame(width: 120)
                }

                // Length: Longest track or Full cycle (R12: Full cycle is
                // disabled past the 10-minute cap, with a note below). A
                // song has neither LENGTH nor REPEAT.
                if effectiveSource == .pattern {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("LENGTH")
                            .font(.mono(.footnote, weight: .bold))
                            .foregroundStyle(Color.secondary.opacity(0.6))
                        Picker("", selection: $controller.settings.lengthChoice) {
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
                        Picker("", selection: $controller.settings.repetitions) {
                            ForEach(1...16, id: \.self) { Text("\($0)x").tag($0) }
                        }
                        .frame(width: 70)
                    }
                }

                // Export mode
                VStack(alignment: .leading, spacing: 4) {
                    Text("MODE")
                        .font(.mono(.footnote, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Picker("", selection: $controller.settings.exportMode) {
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
                        Toggle("", isOn: $controller.settings.bypassFX)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    // Tail: greyed out while BYPASS FX is on (no FX tails).
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TAIL")
                            .font(.mono(.footnote, weight: .bold))
                            .foregroundStyle(Color.secondary.opacity(0.6))
                        Picker("", selection: tailBinding) {
                            ForEach(effectiveSource == .song ? [.ringOut] : ExportTail.allCases,
                                    id: \.self) { Text($0.displayName).tag($0) }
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

            if effectiveSource == .pattern && !fullCycleAvailable {
                Text("\(Self.fullCycleCapNote) (\(ExportLength.fullCycleSteps(patternView.pending)) steps)")
                    .font(.mono(.footnote))
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let note = Self.songCapNote(patternView.pending) {
                Text(note)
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
                // One audio export at a time: another window's sheet must
                // not start one that the controller would refuse.
                .disabled(Self.exportDisabled(selectedTracks: selectedTracks, format: format,
                                              busy: controller.isBusy))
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
        .alert(refusal?.message ?? "",
               isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) {}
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

    /// The sheet's Export button: off with no track selected, and for the
    /// audio formats while an audio export runs (MIDI stays available).
    static func exportDisabled(selectedTracks: Set<Int>, format: String, busy: Bool) -> Bool {
        selectedTracks.isEmpty || (format != "MIDI" && busy)
    }

    /// The FORMAT picker's audio format (WAV 16-bit for anything unknown).
    static func audioFormat(for format: String) -> AudioExportFormat {
        switch format {
        case "WAV 24-bit": return .wav24
        case "AIFF 16-bit": return .aiff16
        case "AIFF 24-bit": return .aiff24
        default: return .wav16
        }
    }

    /// The background export for these choices, to `destination`. A song
    /// is always RING OUT.
    static func audioRequest(_ settings: ExportSettings, indices: [Int],
                             length: ExportLengthChoice, source: ExportSource = .pattern,
                             destination: ExportRequest.Destination) -> ExportRequest {
        ExportRequest(trackIndices: indices, length: length, repetitions: settings.repetitions,
                      tail: source == .song ? .ringOut : settings.tail, dry: settings.bypassFX,
                      format: audioFormat(for: settings.format), destination: destination,
                      source: source)
    }

    /// Ask where to write, then hand the export to the controller, which
    /// renders and writes it in the background, and close the sheet once
    /// it has started.
    /// Every export renders through the live pipeline with a private
    /// snapshot of the current settings (`OfflineRender`): the live engine
    /// is never paused or reset. Stems carry their track FX unless BYPASS
    /// FX is on.
    private func exportAudio(indices: [Int]) {
        let audioFormat = Self.audioFormat(for: format)

        let destination: ExportRequest.Destination
        if exportMode == "Stems" {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.title = "Choose Export Folder"
            panel.directoryURL = defaultExportFolderURL()
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            destination = .stems(folder: folder)
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: audioFormat.fileExtension)!]
            panel.nameFieldStringValue = "export.\(audioFormat.fileExtension)"
            panel.title = "Export Audio"
            panel.directoryURL = defaultExportFolderURL()
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destination = .mix(url)
        }

        let request = Self.audioRequest(controller.settings, indices: indices,
                                        length: effectiveLength, source: effectiveSource,
                                        destination: destination)
        if let refused = Self.startAudio(controller, engine: engine, request: request) {
            refusal = refused
        } else {
            isPresented = false
        }
    }

    static let busyMessage = ExportController.StartRefusal.busy.message

    /// Start the background export. Nil when it started; otherwise why the
    /// controller refused it (another export started while the save panel
    /// was up, or the engine has no setup publisher): the sheet then stays
    /// open with that reason's message.
    static func startAudio(_ controller: ExportController, engine: SequencerEngine,
                           request: ExportRequest) -> ExportController.StartRefusal? {
        if let refused = controller.refusal(engine: engine) { return refused }
        return controller.start(engine: engine, request: request) == nil ? .busy : nil
    }

    /// MIDI: closes the sheet on success; on failure keeps it open and
    /// shows the alert.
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
                repetitions: repetitions,
                source: effectiveSource
            )
        } else {
            data = MIDIExporter.exportMix(
                pattern: patternView.pending,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions,
                source: effectiveSource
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
