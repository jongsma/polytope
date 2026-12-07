import Foundation

/// One audio export's choices, as the export window hands them over: what
/// to render (`OfflineRender`) and where to write it (`ExportWriter`).
struct ExportRequest: Sendable, Equatable {
    enum Destination: Sendable, Equatable {
        /// The mix file.
        case mix(URL)
        /// The folder the stems go into, one file per track.
        case stems(folder: URL)
    }

    var trackIndices: [Int]
    var length: ExportLengthChoice
    var repetitions: Int
    var tail: ExportTail
    /// BYPASS FX.
    var dry: Bool
    var format: AudioExportFormat
    var destination: Destination
    /// Pattern or song (S13). A song renders from row 00 with RING OUT;
    /// `length`, `repetitions` and `tail` are then not read.
    var source: ExportSource = .pattern

    var output: OfflineRender.Output {
        switch destination {
        case .mix: return .mix
        case .stems: return .stems
        }
    }
}

/// How a background export ended: written (the outcome lists any files
/// that failed) or cancelled before anything was written.
enum ExportResult: Sendable, Equatable {
    case finished(ExportOutcome)
    case cancelled
}

/// Renders and writes one audio export off the main thread.
enum BackgroundExport {
    static let nothingRenderedReason = "Nothing was rendered."

    /// An empty mix or no stems: a failure, so the user is told, not a
    /// silent success with no file.
    static func nothingRendered(_ name: String) -> ExportOutcome {
        ExportOutcome(attempted: 1, failures: [ExportFailure(fileName: name, reason: nothingRenderedReason)],
                      isAudioStems: false)
    }

    /// Render `snapshot` and write the files on a utility-priority detached
    /// task, reporting to and cancelled through `progress`. The snapshot is
    /// handed over: the caller must not touch it again. The render is the
    /// same `OfflineRender.render` as a synchronous export, so the files are
    /// the same. `progress.beginWriting()` is the commit point: a cancel
    /// before it ends the export with nothing written. A song source
    /// renders `OfflineRender.renderSong`.
    static func run(_ snapshot: ExportSnapshot, _ request: ExportRequest,
                    progress: ExportProgress) async -> ExportResult {
        await Task.detached(priority: .utility) { () -> ExportResult in
            guard let buffers = render(snapshot, request, progress: progress) else { return .cancelled }
            guard progress.beginWriting() else { return .cancelled }
            switch request.destination {
            case .mix(let url):
                guard let mix = buffers.first, !mix.left.isEmpty else {
                    return .finished(nothingRendered(url.lastPathComponent))
                }
                return .finished(ExportWriter.writeMix(mix, to: url, format: request.format))
            case .stems(let folder):
                guard !buffers.isEmpty else { return .finished(nothingRendered(folder.lastPathComponent)) }
                return .finished(ExportWriter.writeStems(buffers, into: folder, format: request.format))
            }
        }.value
    }

    /// The render `run` writes: the pattern (LENGTH, REPEAT, TAIL) or the
    /// song. Nil when cancelled.
    static func render(_ snapshot: ExportSnapshot, _ request: ExportRequest,
                       progress: ExportProgress?) -> [StereoBuffer]? {
        switch request.source {
        case .pattern:
            return OfflineRender.render(
                snapshot, trackIndices: request.trackIndices, length: request.length,
                repetitions: request.repetitions, tail: request.tail, output: request.output,
                progress: progress)
        case .song:
            return OfflineRender.renderSong(snapshot, trackIndices: request.trackIndices,
                                            output: request.output, progress: progress)
        }
    }
}
