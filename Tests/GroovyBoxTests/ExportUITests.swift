import Testing
import Foundation
import AppKit
@testable import GroovyBox

/// The background export's UI logic: the sheet's Export button and request,
/// the toolbar status item's Cancel and accessibility text, and the quit
/// guard of `AppDelegate`.
@Suite("Export UI")
@MainActor
struct ExportUITests {
    typealias B = BackgroundExportTests
    typealias C = ExportControllerTests

    // MARK: - Export sheet

    @Test func exportButtonDisabledForAudioWhileBusy() {
        let all = Set(0..<Const.tracks.count)
        #expect(!ExportView.exportDisabled(selectedTracks: all, format: "WAV 16-bit", busy: false))
        #expect(ExportView.exportDisabled(selectedTracks: all, format: "WAV 16-bit", busy: true))
        #expect(ExportView.exportDisabled(selectedTracks: all, format: "AIFF 24-bit", busy: true))
        // MIDI stays available while an audio export runs.
        #expect(!ExportView.exportDisabled(selectedTracks: all, format: "MIDI", busy: true))
        #expect(ExportView.exportDisabled(selectedTracks: [], format: "MIDI", busy: false))
        #expect(ExportView.exportDisabled(selectedTracks: [], format: "WAV 16-bit", busy: false))
    }

    @Test func audioFormatPerChoice() {
        #expect(ExportView.audioFormat(for: "WAV 16-bit") == .wav16)
        #expect(ExportView.audioFormat(for: "WAV 24-bit") == .wav24)
        #expect(ExportView.audioFormat(for: "AIFF 16-bit") == .aiff16)
        #expect(ExportView.audioFormat(for: "AIFF 24-bit") == .aiff24)
        #expect(ExportView.audioFormat(for: "unknown") == .wav16)
    }

    @Test func audioRequestCarriesTheSettings() {
        var s = ExportSettings.defaults(.shared)
        s.format = "AIFF 24-bit"
        s.repetitions = 3
        s.bypassFX = true
        s.tail = .ringOut
        let folder = URL(fileURLWithPath: "/tmp/stems")
        let r = ExportView.audioRequest(s, indices: [0, 2], length: .fullCycle,
                                        destination: .stems(folder: folder))
        #expect(r.trackIndices == [0, 2])
        #expect(r.length == .fullCycle)
        #expect(r.repetitions == 3)
        #expect(r.tail == .ringOut)
        #expect(r.dry)
        #expect(r.format == .aiff24)
        #expect(r.destination == .stems(folder: folder))
        #expect(r.output == .stems)
    }

    /// Another window's export started while the save panel was up: the
    /// start is refused, so the sheet stays open with the busy alert.
    @Test func startRefusedWhileAnotherExportRuns() async {
        let rig = C.Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let release = DispatchSemaphore(value: 0)
        let running = rig.controller.start(snapshot: B.snapshot(C.c), request: C.request(dir),
                                           progress: C.blockedProgress(release))
        #expect(running != nil)
        let engine = SequencerEngine()
        var second = C.request(dir)
        second.destination = .mix(dir.appendingPathComponent("second.aiff"))
        // Busy wins over the missing publisher of this bare engine.
        #expect(ExportView.startAudio(rig.controller, engine: engine, request: second) == .busy)
        #expect(rig.controller.phase == .rendering)
        #expect(ExportView.busyMessage == "Another export is running.")
        release.signal()
        _ = await running?.value
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("second.aiff").path))
    }

    /// An engine with no setup publisher is not "another export".
    @Test func startRefusedWithoutPublisherSaysSo() {
        let rig = C.Rig()
        let engine = SequencerEngine()
        #expect(engine.setupPublisher == nil)
        #expect(rig.controller.refusal(engine: engine) == .noPublisher)
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(ExportView.startAudio(rig.controller, engine: engine, request: C.request(dir)) == .noPublisher)
        #expect(ExportController.StartRefusal.noPublisher.message != ExportView.busyMessage)
    }

    // MARK: - Status item

    @Test func cancelOnlyWhileRendering() {
        #expect(ExportStatusItem.canCancel(.rendering))
        #expect(!ExportStatusItem.canCancel(.writing))
        #expect(ExportStatusItem.cancelHelp(.rendering) == "Cancel export")
        #expect(ExportStatusItem.cancelHelp(.writing) == "Writing cannot be cancelled")
    }

    @Test func accessibilityLabelHasPercentage() {
        #expect(ExportStatusItem.accessibilityLabel(label: "Exporting mix...", fraction: 0.425)
                == "Exporting mix..., 42 percent")
        #expect(ExportStatusItem.accessibilityLabel(label: "Writing...", fraction: 1)
                == "Writing..., 100 percent")
        #expect(ExportStatusItem.accessibilityLabel(label: "Exporting stems...", fraction: -1)
                == "Exporting stems..., 0 percent")
    }

    // MARK: - Quit guard

    @Test func quitWithNoExportQuitsWithoutAsking() {
        let rig = C.Rig()
        var asked = false
        let reply = AppDelegate.terminateReply(rig.controller) { asked = true; return true }
        #expect(reply == .terminateNow)
        #expect(!asked)
    }

    @Test func quitDuringRenderAsksAndCancelKeepsRunning() async {
        let rig = C.Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Held at its first report, so it cannot reach the write meanwhile.
        let release = DispatchSemaphore(value: 0)
        let task = rig.controller.start(snapshot: B.snapshot(C.c), request: C.request(dir),
                                        progress: C.blockedProgress(release))
        var asked = false
        let reply = AppDelegate.terminateReply(rig.controller) { asked = true; return false }
        release.signal()
        #expect(asked)
        #expect(reply == .terminateCancel)
        #expect(!rig.controller.replyToTerminateWhenDone)
        _ = await task?.value
        #expect(rig.replies == 0)
    }

    @Test func quitDuringRenderAndQuitCancelsIt() async {
        let rig = C.Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let release = DispatchSemaphore(value: 0)
        let task = rig.controller.start(snapshot: B.snapshot(C.c), request: C.request(dir),
                                        progress: C.blockedProgress(release))
        let reply = AppDelegate.terminateReply(rig.controller) { true }
        release.signal()
        #expect(reply == .terminateNow)
        #expect(await task?.value == .cancelled)
        #expect(rig.replies == 0)
    }

    @Test func quitDuringWriteWaits() async {
        let rig = C.Rig()
        let dir = B.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let progress = ExportProgress()
        let task = rig.controller.start(snapshot: B.snapshot(C.c), request: C.request(dir),
                                        progress: progress)
        #expect(progress.beginWriting())
        var asked = false
        let reply = AppDelegate.terminateReply(rig.controller) { asked = true; return true }
        #expect(!asked)
        #expect(reply == .terminateLater)
        #expect(rig.controller.replyToTerminateWhenDone)
        _ = await task?.value
        #expect(rig.replies == 1)
    }
}
