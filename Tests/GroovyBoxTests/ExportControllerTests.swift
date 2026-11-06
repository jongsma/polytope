import Testing
import Foundation
import AppKit
import os
@testable import GroovyBox

/// `ExportController`: phases and labels, refusing a second export, cancel,
/// the failure alert, the snapshot taken at start, and the quit guard.
@Suite("Export controller")
@MainActor
struct ExportControllerTests {
    typealias B = BackgroundExportTests
    /// The quickest pinned case: mix, BYPASS FX, AIFF 16-bit.
    static let c = B.Case.mixDryAiff16

    /// A controller whose failure alert is recorded instead of shown.
    @MainActor
    final class Rig {
        let controller = ExportController()
        var failures: [ExportOutcome] = []
        var replies = 0
        init() {
            controller.presentFailure = { [unowned self] in self.failures.append($0) }
            controller.replyToTerminate = { [unowned self] in self.replies += 1 }
        }
    }

    /// A progress whose first report waits until `release` is signalled
    /// (bounded at 120 s: in a full `swift test` other suites' main-actor
    /// tests can delay the test's next step by seconds).
    static func blockedProgress(_ release: DispatchSemaphore) -> ExportProgress {
        B.progress { _ in _ = release.wait(timeout: .now() + 120) }
    }

    static func request(_ dir: URL, stems: Bool = false) -> ExportRequest {
        var r = B.request(c, dir)
        if stems { r.destination = .stems(folder: dir) }
        return r
    }

    /// Poll the main actor (yielding it) until `condition` holds, at most 120 s.
    static func waitUntil(_ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(120)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @Test func successFinishesWithFolderName() async {
        let rig = Rig()
        rig.controller.finishMessageSeconds = 0.05
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.wav")
        var request = Self.request(dir)
        request.format = .wav16
        request.destination = .mix(url)
        let task = rig.controller.start(snapshot: B.snapshot(Self.c), request: request)
        #expect(task != nil)
        let result = await task?.value
        guard case .finished(let outcome)? = result else {
            Issue.record("\(String(describing: result))")
            return
        }
        #expect(outcome.succeeded)
        #expect(rig.controller.phase == .finished(reveal: url, folderName: dir.lastPathComponent))
        #expect(rig.controller.label == "Exported to \(dir.lastPathComponent)")
        #expect(rig.controller.isBusy == false)
        #expect(rig.controller.fraction == 1)
        try? await Task.sleep(nanoseconds: 200_000_000)
        // The clear is a main-actor job; other suites' tests can delay it.
        await Self.waitUntil { rig.controller.phase == .idle }
        #expect(rig.controller.phase == .idle)
    }

    @Test func startWhileRunningIsRefused() async {
        let rig = Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // The phase changes synchronously at start, and the completion
        // needs the main actor, which this test holds until it awaits.
        let first = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir))
        #expect(first != nil)
        #expect(rig.controller.isBusy)
        let second = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir))
        #expect(second == nil)
        let result = await first?.value
        #expect(result.map { if case .finished = $0 { true } else { false } } == true)
        let third = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir))
        #expect(third != nil)
        _ = await third?.value
    }

    @Test func cancelLeavesNoFileAndAllowsRestart() async {
        let rig = Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let release = DispatchSemaphore(value: 0)
        let task = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir),
                                        progress: Self.blockedProgress(release))
        #expect(rig.controller.cancel())
        release.signal()
        #expect(await task?.value == .cancelled)
        #expect(rig.controller.phase == .idle)
        #expect(!FileManager.default.fileExists(atPath: B.mixURL(Self.c, dir: dir).path))
        #expect(rig.failures.isEmpty)
        let again = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir))
        #expect(again != nil)
        let result = await again?.value
        #expect(result.map { if case .finished(let o) = $0 { o.succeeded } else { false } } == true)
        #expect(B.fileHash(Self.c, dir: dir) == B.expected(Self.c))
    }

    @Test func failureShowsAlertAndGoesIdle() async {
        let rig = Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        var request = Self.request(dir)
        request.destination = .mix(dir.appendingPathComponent("missing/a.aiff"))
        _ = await rig.controller.start(snapshot: B.snapshot(Self.c), request: request)?.value
        #expect(rig.failures.count == 1)
        #expect(rig.failures.first?.failures.count == 1)
        #expect(rig.controller.phase == .idle)
        #expect(!rig.controller.isBusy)
        #expect(rig.replies == 0)
    }

    @Test func editsAfterStartDoNotChangeAudio() async throws {
        let rig = Rig()
        let engineRig = OfflineRenderTests.makeRig(hits: ["kick": [0, 4, 8, 12], "snare": [4, 12]])
        let dirA = B.tempDir(), dirB = B.tempDir()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }
        let all = Array(Const.tracks.indices)
        let request = { (dir: URL) in
            ExportRequest(trackIndices: all, length: .longestTrack, repetitions: 1, tail: .loop,
                          dry: false, format: .wav16, destination: .mix(dir.appendingPathComponent("a.wav")))
        }
        // Reference: today's synchronous path, from the unedited engine.
        engineRig.engine.setupPublisher?.waitUntilIdle()
        let reference = OfflineRender.render(engineRig.engine.makeExportSnapshot(dry: false),
                                             trackIndices: all, length: .longestTrack, repetitions: 1,
                                             tail: .loop, output: .mix)
        CleanupRenderIdentityTests.expectAudible("reference", reference)
        _ = ExportWriter.writeMix(reference[0], to: dirA.appendingPathComponent("a.wav"), format: .wav16)

        let task = rig.controller.start(engine: engineRig.engine, request: request(dirB))
        #expect(task != nil)
        engineRig.engine.patternView.clearAll()
        engineRig.engine.setBPM(90)
        _ = await task?.value
        let a = try Data(contentsOf: dirA.appendingPathComponent("a.wav"))
        let b = try Data(contentsOf: dirB.appendingPathComponent("a.wav"))
        #expect(!a.isEmpty)
        #expect(a == b)
    }

    @Test func labels() async {
        for stems in [false, true] {
            let rig = Rig()
            let dir = B.tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let release = DispatchSemaphore(value: 0)
            let progress = Self.blockedProgress(release)
            let task = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir, stems: stems),
                                            progress: progress)
            #expect(rig.controller.label == (stems ? "Exporting stems..." : "Exporting mix..."))
            #expect(progress.beginWriting())
            await Self.waitUntil { rig.controller.phase == .writing }
            #expect(rig.controller.label == "Writing...")
            release.signal()
            _ = await task?.value
        }
        #expect(ExportController().label == "")
    }

    @Test func quitDecisionPerPhase() async {
        let rig = Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(rig.controller.quitDecision == .now)
        // Held at its first report, so the render cannot reach the write
        // on its own; the test commits the write itself.
        let release = DispatchSemaphore(value: 0)
        let progress = Self.blockedProgress(release)
        let task = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir),
                                        progress: progress)
        #expect(rig.controller.quitDecision == .askToCancel)
        #expect(progress.beginWriting())
        // Read from the progress directly, before any poll.
        #expect(rig.controller.quitDecision == .waitForWrite)
        release.signal()
        _ = await task?.value
        guard case .finished = rig.controller.phase else {
            Issue.record("\(rig.controller.phase)")
            return
        }
        #expect(rig.controller.quitDecision == .now)
    }

    @Test func cancelAfterWritingBeganReturnsFalse() async {
        let rig = Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let progress = ExportProgress()
        let task = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir),
                                        progress: progress)
        #expect(progress.beginWriting())
        #expect(rig.controller.cancel() == false)
        let result = await task?.value
        #expect(result.map { if case .finished(let o) = $0 { o.succeeded } else { false } } == true)
        #expect(FileManager.default.fileExists(atPath: B.mixURL(Self.c, dir: dir).path))
        #expect(B.fileHash(Self.c, dir: dir) == B.expected(Self.c))
    }

    @Test func replyOnEveryCompletionWhileQuitting() async {
        let rig = Rig()
        rig.controller.replyToTerminateWhenDone = true
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        _ = await rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir))?.value
        #expect(rig.replies == 1)

        var failing = Self.request(dir)
        failing.destination = .mix(dir.appendingPathComponent("missing/a.aiff"))
        _ = await rig.controller.start(snapshot: B.snapshot(Self.c), request: failing)?.value
        #expect(rig.replies == 2)
        #expect(rig.failures.isEmpty)
        #expect(rig.controller.phase == .idle)

        let cancelling = B.progress { $0.cancel() }
        let result = await rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir),
                                                progress: cancelling)?.value
        #expect(result == .cancelled)
        #expect(rig.replies == 3)
    }

    /// The export finishes while the quit alert is up: Quit must quit now,
    /// not wait for a reply that never comes.
    @Test func confirmQuitAfterExportFinished() async {
        let rig = Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let release = DispatchSemaphore(value: 0)
        let task = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir),
                                        progress: Self.blockedProgress(release))
        #expect(rig.controller.quitDecision == .askToCancel)
        release.signal()
        _ = await task?.value
        #expect(rig.controller.confirmQuit() == .terminateNow)
        #expect(!rig.controller.replyToTerminateWhenDone)
        #expect(rig.replies == 0)
    }

    @Test func confirmQuitWhileRenderingCancels() async {
        let rig = Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let release = DispatchSemaphore(value: 0)
        let task = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir),
                                        progress: Self.blockedProgress(release))
        #expect(rig.controller.confirmQuit() == .terminateNow)
        release.signal()
        #expect(await task?.value == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: B.mixURL(Self.c, dir: dir).path))
        #expect(rig.replies == 0)
    }

    @Test func confirmQuitWhileWritingWaits() async {
        let rig = Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let progress = ExportProgress()
        let task = rig.controller.start(snapshot: B.snapshot(Self.c), request: Self.request(dir),
                                        progress: progress)
        #expect(progress.beginWriting())
        #expect(rig.controller.confirmQuit() == .terminateLater)
        #expect(rig.controller.replyToTerminateWhenDone)
        _ = await task?.value
        #expect(rig.replies == 1)
        #expect(B.fileHash(Self.c, dir: dir) == B.expected(Self.c))
    }

    @Test func alertTexts() {
        let outcome = ExportOutcome(attempted: 1,
                                    failures: [ExportFailure(fileName: "a.wav", reason: "No space")],
                                    isAudioStems: false)
        let failure = ExportAlerts.failure(outcome)
        #expect(failure.messageText == "Export failed")
        #expect(failure.informativeText == outcome.alertMessage)
        #expect(failure.buttons.map(\.title) == ["OK"])
        let quit = ExportAlerts.quitDuringExport()
        #expect(quit.messageText == "An export is still running. Quit and cancel it?")
        #expect(quit.buttons.map(\.title) == ["Cancel", "Quit"])
        #expect(quit.buttons.first?.keyEquivalent == "\r")
    }

    @Test func settingsSeededFromPreferences() {
        let controller = ExportController()
        #expect(controller.settings == ExportSettings.defaults(.shared))
        #expect(controller.settings.selectedTracks == Set(Const.tracks.indices))
        #expect(controller.settings.lengthChoice == .longestTrack)
        #expect(controller.settings.repetitions == 1)
        controller.settings.repetitions = 3
        #expect(controller.settings.repetitions == 3)
    }
}
