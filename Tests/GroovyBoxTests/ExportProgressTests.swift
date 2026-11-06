import Testing
import Foundation
import os
@testable import GroovyBox

/// `ExportProgress` and the progress / cancel overloads of `OfflineRender`.
@Suite("Export progress")
@MainActor
struct ExportProgressTests {
    /// Reports collected from `onReport`, which runs on the render's thread.
    final class Reports: Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: [Double]())
        func append(_ f: Double) { lock.withLock { $0.append(f) } }
        var values: [Double] { lock.withLock { $0 } }
    }

    /// Lets `onReport` reach the progress it belongs to.
    final class Box: @unchecked Sendable {
        var p: ExportProgress?
    }

    typealias Case = BackgroundExportTests.Case

    static func render(_ c: Case, progress: ExportProgress?) -> [StereoBuffer]? {
        OfflineRender.render(BackgroundExportTests.snapshot(c),
                             trackIndices: BackgroundExportTests.allTracks, length: .longestTrack,
                             repetitions: 1, tail: c.tail, output: c.output, progress: progress)
    }

    /// Render `c` with a progress and return its reports, checked monotone,
    /// starting low and ending at 1.
    static func monotoneReports(_ c: Case) -> [Double] {
        let reports = Reports()
        let progress = ExportProgress { reports.append($0) }
        let buffers = render(c, progress: progress)
        #expect(buffers != nil)
        let r = reports.values
        #expect(!r.isEmpty)
        for (a, b) in zip(r, r.dropFirst()) { #expect(b >= a, "\(c.rawValue): \(b) after \(a)") }
        #expect((r.first ?? 1) < 0.2)
        #expect(r.last == 1)
        #expect(progress.fraction == 1)
        return r
    }

    @Test func fractionNeverDecreases() {
        let reports = Reports()
        let p = ExportProgress { reports.append($0) }
        p.report(rendered: 50, of: 100)
        p.report(rendered: 10, of: 100)
        #expect(p.fraction == 0.5)
        #expect(reports.values == [0.5, 0.5])
    }

    @Test func beginWritingAfterCancelFails() {
        let cancelled = ExportProgress()
        #expect(cancelled.cancel())
        #expect(cancelled.isCancelled)
        #expect(cancelled.beginWriting() == false)
        #expect(cancelled.isWriting == false)

        let fresh = ExportProgress()
        #expect(fresh.beginWriting())
        #expect(fresh.cancel() == false)
        #expect(fresh.isCancelled == false)
        #expect(fresh.isWriting)
    }

    @Test func monotonicDry() {
        let r = Self.monotoneReports(.mixDryAiff16)
        #expect(r.count >= 3)
        // The budget must not saturate early: only the last block's report
        // and the end report reach 1.
        #expect(r.dropLast(2).allSatisfy { $0 < 1 })
    }

    @Test func monotonicLoopConvergesEarly() {
        let r = Self.monotoneReports(.mixLoopWav16)
        #expect(r.count >= 3)
        // Only the recorded pass's last block and the end report reach 1.
        #expect(r.dropLast(2).allSatisfy { $0 < 1 })
        // 2 s pattern against a 15-pass warm-up budget: the steady state
        // comes early and progress jumps to the warm-up budget, 15 / 16
        // (plus at most one block of the recorded pass).
        let jump = zip(r, r.dropFirst()).first { $1 - $0 > 0.5 }
        #expect(jump != nil)
        if let jump { #expect(abs(jump.1 - 15.0 / 16.0) < 0.002, "jump lands at \(jump.1)") }
    }

    @Test func monotonicRingOutEndsEarly() {
        let r = Self.monotoneReports(.stemsRingOutWav24)
        #expect(r.count >= 2)
        // The tails die long before the 30 s cap.
        #expect(r[r.count - 2] < 0.5)
    }

    @Test(arguments: Case.allCases)
    func progressDoesNotChangeOutput(_ c: Case) throws {
        let withProgress = try #require(Self.render(c, progress: ExportProgress()))
        let plain = BackgroundExportTests.syncBuffers(c)
        CleanupRenderIdentityTests.expectAudible(c.rawValue, plain)
        #expect(withProgress.count == plain.count)
        for (a, b) in zip(withProgress, plain) {
            #expect(a.name == b.name)
            #expect(a.left == b.left)
            #expect(a.right == b.right)
        }
    }

    @Test(arguments: Case.allCases)
    func cancelMidRenderReturnsNil(_ c: Case) {
        let reports = Reports()
        let box = Box()
        let progress = ExportProgress { f in
            reports.append(f)
            box.p?.cancel()
        }
        box.p = progress
        #expect(Self.render(c, progress: progress) == nil)
        #expect(progress.isCancelled)
        #expect(!reports.values.isEmpty)
        #expect(reports.values.count < 5, "\(c.rawValue): \(reports.values.count) reports")
    }

    @Test func cancelledBeforeStartReturnsNil() {
        let progress = ExportProgress()
        progress.cancel()
        #expect(Self.render(.mixDryAiff16, progress: progress) == nil)
    }

    @Test func emptySelectionReportsOne() {
        let reports = Reports()
        let progress = ExportProgress { reports.append($0) }
        let b = OfflineRender.render(BackgroundExportTests.snapshot(.mixLoopWav16), trackIndices: [],
                                     length: .longestTrack, repetitions: 1, tail: .loop,
                                     output: .mix, progress: progress)
        #expect(b != nil)
        #expect(reports.values == [1])
    }
}
