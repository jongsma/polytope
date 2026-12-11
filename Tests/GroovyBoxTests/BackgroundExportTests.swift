import Testing
import Foundation
import os
@testable import GroovyBox

/// Pins the files today's synchronous export writes, before the export moves
/// off the main thread. Each case exports `CleanupRenderIdentityTests`'s
/// fixed pattern (audible on every track) through `OfflineRender.render`
/// and `ExportWriter`, and hashes the bytes of every written file (FNV-1a
/// 64, in track order). The constants were recorded before any `Sources/`
/// change of the background-export work; the background path must write the
/// same bytes. As `CleanupRenderIdentityTests`, the hashes depend on the
/// platform libm, so an OS or toolchain update can move them with no code
/// change: re-check, then re-record from the printed values.
/// Re-recorded for the velocity curve (velocity editing item); full-velocity identity is `VelocityIdentityTests`.
@Suite("Background export")
@MainActor
struct BackgroundExportTests {
    enum Case: String, CaseIterable, Sendable {
        /// Mix, LOOP, WAV 16-bit, with FX.
        case mixLoopWav16
        /// Stems, RING OUT, WAV 24-bit, with FX.
        case stemsRingOutWav24
        /// Mix, BYPASS FX, AIFF 16-bit.
        case mixDryAiff16

        var dry: Bool { self == .mixDryAiff16 }
        var tail: ExportTail { self == .stemsRingOutWav24 ? .ringOut : .loop }
        var output: OfflineRender.Output { self == .stemsRingOutWav24 ? .stems : .mix }
        var format: AudioExportFormat {
            switch self {
            case .mixLoopWav16: return .wav16
            case .stemsRingOutWav24: return .wav24
            case .mixDryAiff16: return .aiff16
            }
        }
    }

    static func snapshot(_ c: Case) -> ExportSnapshot {
        ExportTestSupport.snapshot(pattern: CleanupRenderIdentityTests.guardPattern(), dry: c.dry)
    }

    static var allTracks: [Int] { Array(CleanupRenderIdentityTests.guardPattern().tracks.indices) }

    /// Today's render: every track, LENGTH longest track, REPEAT 1.
    static func syncBuffers(_ c: Case) -> [StereoBuffer] {
        OfflineRender.render(snapshot(c), trackIndices: allTracks, length: .longestTrack,
                             repetitions: 1, tail: c.tail, output: c.output)
    }

    /// The mix file of case `c` in `dir`.
    static func mixURL(_ c: Case, dir: URL) -> URL {
        dir.appendingPathComponent("mix.\(c.format.fileExtension)")
    }

    /// Today's synchronous export path: render, then write.
    static func syncExport(_ c: Case, into dir: URL) -> ExportOutcome {
        let buffers = syncBuffers(c)
        switch c.output {
        case .mix: return ExportWriter.writeMix(buffers[0], to: mixURL(c, dir: dir), format: c.format)
        case .stems: return ExportWriter.writeStems(buffers, into: dir, format: c.format)
        }
    }

    /// The written files of case `c`, in track order.
    static func fileURLs(_ c: Case, dir: URL) -> [URL] {
        switch c.output {
        case .mix: return [mixURL(c, dir: dir)]
        case .stems:
            let p = CleanupRenderIdentityTests.guardPattern()
            return allTracks.map { dir.appendingPathComponent("\(p.tracks[$0].name).\(c.format.fileExtension)") }
        }
    }

    /// FNV-1a 64 over the bytes of every written file, in track order.
    /// A missing file hashes as empty.
    static func fileHash(_ c: Case, dir: URL) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for url in fileURLs(c, dir: dir) {
            let data = (try? Data(contentsOf: url)) ?? Data()
            for byte in data {
                h ^= UInt64(byte)
                h = h &* 0x0000_0100_0000_01b3
            }
        }
        return h
    }

    /// Recorded from the synchronous path before any `Sources/` change.
    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2),
    /// pinned by `HashPin` in `syncPinned`.
    static func expected(_ c: Case) -> UInt64 {
        switch c {
        case .mixLoopWav16: return 0xf835_a80d_b61a_1607
        case .stemsRingOutWav24: return 0x62cc_5cf9_408d_8b27
        case .mixDryAiff16: return 0x7d31_d103_76dd_cbe5
        }
    }

    static func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackgroundExportTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test(arguments: Case.allCases)
    func syncPinned(_ c: Case) {
        let dir = Self.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let outcome = Self.syncExport(c, into: dir)
        #expect(outcome.succeeded, "\(c.rawValue): \(outcome.alertMessage)")
        for url in Self.fileURLs(c, dir: dir) {
            #expect(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) missing")
        }
        let buffers = Self.syncBuffers(c)
        CleanupRenderIdentityTests.expectAudible(c.rawValue, buffers)
        let h = Self.fileHash(c, dir: dir)
        #expect(h == Self.expected(c), "\(c.rawValue): got 0x\(String(h, radix: 16))")
        // The pinned hashes are of the written files (quantised bytes), not
        // of the buffers, so this pin checks only the difference; the
        // buffer-hashed cases (CleanupRenderIdentityTests and others) also
        // prove the legacy render equals the old hash.
        HashPin.expectLegacyDifference("BackgroundExportTests.\(c.rawValue)", new: buffers,
                                       legacy: HashPin.legacy { Self.syncBuffers(c) })
    }
    // MARK: Background path

    /// The background request equal to `syncExport(c, into: dir)`.
    static func request(_ c: Case, _ dir: URL) -> ExportRequest {
        ExportRequest(trackIndices: allTracks, length: .longestTrack, repetitions: 1, tail: c.tail,
                      dry: c.dry, format: c.format,
                      destination: c.output == .mix ? .mix(mixURL(c, dir: dir)) : .stems(folder: dir))
    }

    /// A progress that calls `body` once, on the render's first report,
    /// with the progress itself (on the render's thread).
    static func progress(onFirstReport body: @escaping @Sendable (ExportProgress) -> Void) -> ExportProgress {
        struct State: @unchecked Sendable { var progress: ExportProgress?; var fired = false }
        let state = OSAllocatedUnfairLock(initialState: State())
        let progress = ExportProgress { _ in
            let p = state.withLock { s -> ExportProgress? in
                if s.fired { return nil }
                s.fired = true
                return s.progress
            }
            if let p { body(p) }
        }
        state.withLock { $0.progress = progress }
        return progress
    }

    @Test(arguments: Case.allCases)
    func backgroundBitIdentical(_ c: Case) async {
        let dir = Self.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let result = await BackgroundExport.run(Self.snapshot(c), Self.request(c, dir), progress: ExportProgress())
        guard case .finished(let outcome) = result else {
            Issue.record("\(c.rawValue): \(result)")
            return
        }
        #expect(outcome.succeeded, "\(c.rawValue): \(outcome.alertMessage)")
        let h = Self.fileHash(c, dir: dir)
        #expect(h == Self.expected(c), "\(c.rawValue): got 0x\(String(h, radix: 16))")
    }

    /// The render blocks in its first report until a main-actor task signals
    /// it. If the render ran on the main actor, that task could not run and
    /// the wait would time out. The bounds are long because other suites'
    /// main-actor tests queue ahead of that task in a full `swift test`;
    /// they only cost time when the test fails.
    @Test func mainActorRunsDuringRender() async {
        struct Flags { var renderStarted = false; var timedOut = false }
        let flags = OSAllocatedUnfairLock(initialState: Flags())
        let semaphore = DispatchSemaphore(value: 0)
        let progress = Self.progress { _ in
            flags.withLock { $0.renderStarted = true }
            let timedOut = semaphore.wait(timeout: .now() + 120) == .timedOut
            flags.withLock { $0.timedOut = timedOut }
        }
        let c = Case.mixDryAiff16
        let dir = Self.tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let snapshot = Self.snapshot(c)
        let request = Self.request(c, dir)
        let t = Task { await BackgroundExport.run(snapshot, request, progress: progress) }
        // Yield the main actor until the render reports (bounded).
        let deadline = Date().addingTimeInterval(120)
        while !flags.withLock({ $0.renderStarted }) && Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        let recordedRenderStarted = await Task { @MainActor in
            let started = flags.withLock { $0.renderStarted }
            semaphore.signal()
            return started
        }.value
        let result = await t.value
        guard case .finished(let outcome) = result else {
            Issue.record("\(result)")
            return
        }
        #expect(outcome.succeeded)
        #expect(!flags.withLock { $0.timedOut })
        #expect(recordedRenderStarted)
    }

    @Test func cancelWritesNothing() async throws {
        for c in [Case.mixLoopWav16, .stemsRingOutWav24] {
            let dir = Self.tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let progress = Self.progress { $0.cancel() }
            let result = await BackgroundExport.run(Self.snapshot(c), Self.request(c, dir), progress: progress)
            #expect(result == .cancelled, "\(c.rawValue)")
            switch c.output {
            case .mix:
                #expect(!FileManager.default.fileExists(atPath: Self.mixURL(c, dir: dir).path))
            case .stems:
                let contents = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                #expect(contents.isEmpty, "\(contents)")
            }
        }
    }

    /// An empty mix (zero length) or no stems (no tracks) fails instead of
    /// a silent success. (A mix of no tracks is a silent file of full
    /// length, as today.)
    @Test func emptyRenderFails() async {
        for c in [Case.mixDryAiff16, .stemsRingOutWav24] {
            let dir = Self.tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            var request = Self.request(c, dir)
            if c.output == .mix { request.repetitions = 0 } else { request.trackIndices = [] }
            let result = await BackgroundExport.run(Self.snapshot(c), request, progress: ExportProgress())
            guard case .finished(let outcome) = result else {
                Issue.record("\(c.rawValue): \(result)")
                continue
            }
            #expect(!outcome.succeeded)
            #expect(outcome.failures.map(\.reason) == [BackgroundExport.nothingRenderedReason], "\(c.rawValue)")
            #expect(BackgroundExport.nothingRenderedReason == "Nothing was rendered.")
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            #expect(contents.isEmpty, "\(contents)")
        }
    }
}
