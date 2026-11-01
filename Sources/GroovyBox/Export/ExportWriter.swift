import Foundation

/// One file that could not be written.
struct ExportFailure: Equatable, Sendable {
    let fileName: String
    let reason: String
}

/// Result of a batch of export writes.
struct ExportOutcome: Equatable, Sendable {
    var attempted: Int
    var failures: [ExportFailure]
    var isAudioStems: Bool

    var succeeded: Bool { failures.isEmpty }

    var alertMessage: String {
        var lines = failures.map { "\($0.fileName): \($0.reason)" }
        if isAudioStems {
            lines.append("\(attempted - failures.count) of \(attempted) stems were written.")
        }
        return lines.joined(separator: "\n")
    }
}

/// Writes export results and reports each failed file with a readable reason.
enum ExportWriter {
    static func writeMix(_ mix: StereoBuffer, to url: URL, format: AudioExportFormat) -> ExportOutcome {
        var outcome = ExportOutcome(attempted: 1, failures: [], isAudioStems: false)
        do {
            try AudioExporter.write(buffer: mix, to: url, format: format)
        } catch {
            outcome.failures.append(ExportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription))
        }
        return outcome
    }

    static func writeStems(_ stems: [StereoBuffer], into folder: URL, format: AudioExportFormat) -> ExportOutcome {
        var outcome = ExportOutcome(attempted: stems.count, failures: [], isAudioStems: true)
        for stem in stems {
            let url = folder.appendingPathComponent("\(stem.name).\(format.fileExtension)")
            do {
                try AudioExporter.write(buffer: stem, to: url, format: format)
            } catch {
                outcome.failures.append(
                    ExportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription))
            }
        }
        return outcome
    }

    static func writeMIDI(_ data: Data, to url: URL) -> ExportOutcome {
        var outcome = ExportOutcome(attempted: 1, failures: [], isAudioStems: false)
        let existed = FileManager.default.fileExists(atPath: url.path)
        do {
            try data.write(to: url)
        } catch {
            if !existed { try? FileManager.default.removeItem(at: url) }
            outcome.failures.append(ExportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription))
        }
        return outcome
    }
}
