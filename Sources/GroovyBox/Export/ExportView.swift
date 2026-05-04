import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    let patternView: PatternView
    let sampleCache: SampleCache?
    let engine: SequencerEngine
    @Binding var isPresented: Bool

    @State private var selectedTracks: Set<Int> = Set(0..<Const.tracks.count)
    @State private var format: String = "WAV 16-bit"
    @State private var steps: Int = 16
    @State private var repetitions: Int = 1
    @State private var exportMode: String = "Mix"
    @State private var bypassFX: Bool = false

    @Environment(\.theme) private var theme

    private let formats = ["WAV 16-bit", "WAV 24-bit", "AIFF 16-bit", "AIFF 24-bit", "MIDI"]
    private let modes = ["Mix", "Stems"]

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

                // Steps
                VStack(alignment: .leading, spacing: 4) {
                    Text("STEPS")
                        .font(.mono(.footnote, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Picker("", selection: $steps) {
                        Text("16").tag(16)
                        Text("32").tag(32)
                        Text("64").tag(64)
                    }
                    .frame(width: 70)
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
                }
            }

            // Buttons
            HStack(spacing: 16) {
                Button("Cancel") {
                    isPresented = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.secondary.opacity(0.6))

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
        guard let cache = sampleCache else { return }

        let audioFormat: AudioExportFormat
        switch format {
        case "WAV 24-bit": audioFormat = .wav24
        case "AIFF 16-bit": audioFormat = .aiff16
        case "AIFF 24-bit": audioFormat = .aiff24
        default: audioFormat = .wav16
        }

        if exportMode == "Stems" {
            // Stems are always dry regardless of bypassFX.
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.title = "Choose Export Folder"
            guard panel.runModal() == .OK, let folder = panel.url else { return }

            let stems = AudioExporter.renderStems(
                pattern: patternView.pending,
                sampleCache: cache,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions
            )
            for stem in stems {
                let url = folder.appendingPathComponent("\(stem.name).\(audioFormat.fileExtension)")
                try? AudioExporter.write(buffer: stem, to: url, format: audioFormat)
            }
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: audioFormat.fileExtension)!]
            panel.nameFieldStringValue = "export.\(audioFormat.fileExtension)"
            panel.title = "Export Audio"
            guard panel.runModal() == .OK, let url = panel.url else { return }

            let buffer: StereoBuffer
            if bypassFX {
                buffer = AudioExporter.render(
                    pattern: patternView.pending,
                    sampleCache: cache,
                    trackIndices: indices,
                    steps: steps,
                    repetitions: repetitions
                )
            } else {
                buffer = engine.offlineRenderWithFX(
                    pattern: patternView.pending,
                    sampleCache: cache,
                    trackIndices: indices,
                    steps: steps,
                    repetitions: repetitions
                )
            }
            try? AudioExporter.write(buffer: buffer, to: url, format: audioFormat)
        }

        isPresented = false
    }

    private func exportMIDI(indices: [Int]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mid")!]
        panel.nameFieldStringValue = "export.mid"
        panel.title = "Export MIDI"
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

        try? data.write(to: url)
        isPresented = false
    }
}
