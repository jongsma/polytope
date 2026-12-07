import AppKit
import Observation

/// The export window's choices, kept for the session
/// (`ExportController.settings`), seeded from the Preferences defaults.
struct ExportSettings: Equatable {
    var selectedTracks: Set<Int>
    var format: String
    var lengthChoice: ExportLengthChoice
    var repetitions: Int
    var exportMode: String
    var bypassFX: Bool
    var tail: ExportTail

    /// Every track, Longest track, 1x and the Preferences export defaults:
    /// what the export window started from before it kept its choices.
    @MainActor
    static func defaults(_ p: Preferences) -> ExportSettings {
        ExportSettings(selectedTracks: Set(0..<Const.tracks.count),
                       format: p.defaultExportFormat,
                       lengthChoice: .longestTrack,
                       repetitions: 1,
                       exportMode: p.defaultExportMode,
                       bypassFX: p.defaultBypassFX,
                       tail: p.defaultExportTail)
    }
}

/// App-level state of the one audio export that may run at a time: its
/// phase and progress for the toolbar, Cancel, the finish message, the
/// failure alert and the quit guard. The snapshot is taken on the main
/// actor; the render and write run in `BackgroundExport.run`.
@MainActor
@Observable
final class ExportController {
    static let shared = ExportController()

    enum Phase: Equatable {
        case idle
        case rendering
        case writing
        /// Written: `reveal` is the mix file or the stems folder.
        case finished(reveal: URL, folderName: String)
    }

    /// What `applicationShouldTerminate` does while an export runs.
    enum QuitDecision {
        /// No export is running.
        case now
        /// Rendering: ask whether to cancel it and quit.
        case askToCancel
        /// Writing: wait for the files, then quit.
        case waitForWrite
    }

    private(set) var phase: Phase = .idle
    /// Render progress 0...1, polled from the running export at 10 Hz.
    private(set) var fraction: Double = 0
    /// Mix or stems, of the current or last export.
    private(set) var output: OfflineRender.Output = .mix
    /// The export window's choices for this session.
    var settings: ExportSettings

    var isBusy: Bool { phase == .rendering || phase == .writing }

    var label: String {
        switch phase {
        case .idle: return ""
        case .rendering: return output == .stems ? "Exporting stems..." : "Exporting mix..."
        case .writing: return "Writing..."
        case .finished(_, let folderName): return "Exported to \(folderName)"
        }
    }

    /// Shows a failed write; replaced in tests.
    @ObservationIgnored var presentFailure: @MainActor (ExportOutcome) -> Void = ExportAlerts.presentFailure
    /// How long the finish message stays.
    @ObservationIgnored var finishMessageSeconds: Double = 4
    /// Set when the app is quitting and waits for this export: every
    /// completion (finished, failed, cancelled) then calls
    /// `replyToTerminate`, and a failure shows no alert.
    @ObservationIgnored var replyToTerminateWhenDone = false
    /// Lets a pending quit go ahead; replaced in tests.
    @ObservationIgnored var replyToTerminate: @MainActor () -> Void = {
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    /// The running export's progress; nil when none runs.
    @ObservationIgnored private var progress: ExportProgress?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var clearTask: Task<Void, Never>?

    init(preferences: Preferences = .shared) {
        settings = .defaults(preferences)
    }

    /// Tests only: puts the controller in `phase` without running an
    /// export (no poll, no clear timer), so a view test can show the
    /// toolbar's status item in any state.
    func setPhaseForTesting(_ phase: Phase, fraction: Double = 0,
                            output: OfflineRender.Output = .mix) {
        self.phase = phase
        self.fraction = fraction
        self.output = output
    }

    /// Why `start(engine:request:)` would refuse to start.
    enum StartRefusal: Equatable {
        /// Another export runs.
        case busy
        /// The engine has no setup publisher yet (only test engines; the
        /// app attaches one at launch).
        case noPublisher

        var message: String {
            switch self {
            case .busy: return "Another export is running."
            case .noPublisher: return "The audio engine is not ready yet."
            }
        }
    }

    /// Nil when an export of `engine` can start now.
    func refusal(engine: SequencerEngine) -> StartRefusal? {
        if isBusy { return .busy }
        if engine.setupPublisher == nil { return .noPublisher }
        return nil
    }

    /// Snapshot `engine`'s live settings and export them in the
    /// background. Nil (nothing started) while an export runs or when the
    /// engine has no setup publisher (`refusal`).
    @discardableResult
    func start(engine: SequencerEngine, request: ExportRequest) -> Task<ExportResult, Never>? {
        guard refusal(engine: engine) == nil, let publisher = engine.setupPublisher else { return nil }
        // Let queued setup publishes (knob drags, timbre drift) land so the
        // export matches what the user last heard.
        publisher.waitUntilIdle()
        let snapshot = engine.makeExportSnapshot(dry: request.dry)
        return start(snapshot: snapshot, request: request)
    }

    /// Export `snapshot` (handed over) in the background. Nil while an
    /// export runs. The returned task's value is the result, available
    /// after the phase has been updated.
    @discardableResult
    func start(snapshot: ExportSnapshot, request: ExportRequest,
               progress: ExportProgress = ExportProgress()) -> Task<ExportResult, Never>? {
        guard !isBusy else { return nil }
        clearTask?.cancel()
        clearTask = nil
        self.progress = progress
        output = request.output
        fraction = 0
        phase = .rendering
        startPoll(progress)
        return Task { @MainActor in
            let result = await BackgroundExport.run(snapshot, request, progress: progress)
            complete(result, request: request)
            return result
        }
    }

    /// Cancel the running render. False when nothing is rendering or the
    /// write has already begun (the export then finishes).
    @discardableResult
    func cancel() -> Bool {
        guard isBusy, let progress else { return false }
        return progress.cancel()
    }

    /// The quit guard's answer once the user has picked Quit in the
    /// quit-during-export alert. The export may have finished, or begun
    /// writing, while the alert was up: no export running, or the cancel
    /// took effect -> quit now; otherwise the write is under way, so wait
    /// for it and reply when it completes.
    func confirmQuit() -> NSApplication.TerminateReply {
        guard progress != nil else { return .terminateNow }
        if cancel() { return .terminateNow }
        replyToTerminateWhenDone = true
        return .terminateLater
    }

    /// Clear the finish message.
    func dismissFinished() {
        guard case .finished = phase else { return }
        clearTask?.cancel()
        clearTask = nil
        phase = .idle
    }

    /// Select the written mix file, or the stems folder, in Finder.
    func revealInFinder() {
        guard case .finished(let url, _) = phase else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        dismissFinished()
    }

    /// Read from the running export's progress, not the polled phase: the
    /// render can reach `beginWriting` between two polls.
    var quitDecision: QuitDecision {
        guard let progress else { return .now }
        return progress.isWriting ? .waitForWrite : .askToCancel
    }

    // MARK: - Private

    private func startPoll(_ progress: ExportProgress) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let f = progress.fraction
                if f != self.fraction { self.fraction = f }
                if progress.isWriting, self.phase == .rendering { self.phase = .writing }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    private func complete(_ result: ExportResult, request: ExportRequest) {
        pollTask?.cancel()
        pollTask = nil
        progress = nil
        switch result {
        case .cancelled:
            phase = .idle
        case .finished(let outcome) where !outcome.succeeded:
            phase = .idle
            if !replyToTerminateWhenDone { presentFailure(outcome) }
        case .finished:
            fraction = 1
            let reveal: URL
            let folder: URL
            switch request.destination {
            case .mix(let url):
                reveal = url
                folder = url.deletingLastPathComponent()
            case .stems(let f):
                reveal = f
                folder = f
            }
            let finished = Phase.finished(reveal: reveal, folderName: folder.lastPathComponent)
            phase = finished
            scheduleClear(finished)
        }
        if replyToTerminateWhenDone { replyToTerminate() }
    }

    private func scheduleClear(_ shown: Phase) {
        let seconds = finishMessageSeconds
        clearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.phase == shown else { return }
            self.phase = .idle
        }
    }
}

/// The export's AppKit alerts.
enum ExportAlerts {
    static let failureTitle = "Export failed"
    static let quitTitle = "An export is still running. Quit and cancel it?"

    @MainActor
    static func failure(_ o: ExportOutcome) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failureTitle
        alert.informativeText = o.alertMessage
        alert.addButton(withTitle: "OK")
        return alert
    }

    /// As a sheet on the main window when it is visible with no sheet
    /// attached, else app-modal. Never called while quitting.
    @MainActor
    static func presentFailure(_ o: ExportOutcome) {
        let alert = failure(o)
        if let window = WeakWindowRef.main.window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    /// Cancel (the default, Return) then Quit.
    @MainActor
    static func quitDuringExport() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = quitTitle
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        alert.addButton(withTitle: "Quit")
        return alert
    }
}
