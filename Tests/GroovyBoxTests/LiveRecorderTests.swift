import Testing
import Foundation
import AVFoundation
import os
@testable import GroovyBox
import GroovyDSP

/// The live recorder controller (`docs/plans/2026-11-04-live-recording-plan.md`
/// Task 3). The test thread plays the audio thread: "capture" is
/// `tap.capture` of a synthetic block, or `renderBlock` through an
/// `EngineRig`.
@Suite("Live recorder")
@MainActor
struct LiveRecorderTests {
    typealias Block = RecordingTapTests.Block
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    // MARK: - Fakes and helpers

    @MainActor
    final class FakeTransport: RecordingTransport {
        var isPlaying: Bool
        var startCount = 0
        var stopCount = 0
        var startFails = false

        init(playing: Bool = true) { isPlaying = playing }

        func start() {
            startCount += 1
            if !startFails { isPlaying = true }
        }

        func stop() {
            stopCount += 1
            isPlaying = false
        }
    }

    /// A real writer whose appends take `delay` seconds each.
    final class SlowSink: TakeSink, @unchecked Sendable {
        let inner: TakeFileWriter
        let delay: useconds_t
        init(_ inner: TakeFileWriter, delayMs: Int) { self.inner = inner; delay = useconds_t(delayMs * 1000) }
        func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) throws {
            usleep(delay)
            try inner.append(left: left, right: right, frames: frames)
        }
        func syncHeader() throws { try inner.syncHeader() }
        func finish() throws { try inner.finish() }
    }

    /// Every append waits on a semaphore; counts entries and returns.
    final class BlockingSink: TakeSink, @unchecked Sendable {
        let gate = DispatchSemaphore(value: 0)
        private let counts = OSAllocatedUnfairLock(initialState: (entered: 0, returned: 0, frames: 0))
        var entered: Int { counts.withLock { $0.entered } }
        var returned: Int { counts.withLock { $0.returned } }
        var frames: Int { counts.withLock { $0.frames } }
        func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) throws {
            counts.withLock { $0.entered += 1 }
            gate.wait()
            counts.withLock { $0.returned += 1; $0.frames += frames }
        }
        func syncHeader() throws {}
        func finish() throws {}
    }

    /// Append number `failOn` (1-based) throws `error`.
    final class FailingSink: TakeSink, @unchecked Sendable {
        let failOn: Int
        let error: Error
        private let count = OSAllocatedUnfairLock(initialState: 0)
        var appends: Int { count.withLock { $0 } }
        init(failOn: Int, error: Error) { self.failOn = failOn; self.error = error }
        func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) throws {
            let n = count.withLock { $0 += 1; return $0 }
            if n == failOn { throw error }
        }
        func syncHeader() throws {}
        func finish() throws {}
    }

    static func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LiveRecorderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func settings(_ folder: URL, format: RecordingFileFormat = .wav) -> TakeSettings {
        TakeSettings(folder: folder, fellBack: false, isSecurityScoped: false, prefix: "Polytope",
                     includePreset: true, dateFormat: .dashed, format: format)
    }

    static func takeDate() -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4,
                                                   hour: 21, minute: 30, second: 15))!
    }

    static func recorder(tap: RecordingTap, transport: RecordingTransport, folder: URL,
                         preset: String? = nil,
                         makeSink: (@Sendable (URL, RecordingFileFormat) throws -> TakeSink)? = nil)
        -> LiveRecorder {
        let settings = Self.settings(folder)
        let recorder: LiveRecorder
        if let makeSink {
            recorder = LiveRecorder(tap: tap, transport: transport, presetName: { preset },
                                    settings: { settings }, makeSink: makeSink,
                                    now: { Self.takeDate() }, drainInterval: .milliseconds(5))
        } else {
            recorder = LiveRecorder(tap: tap, transport: transport, presetName: { preset },
                                    settings: { settings }, now: { Self.takeDate() },
                                    drainInterval: .milliseconds(5))
        }
        // Notices stay until the test reads them: under a full parallel
        // run the main actor can be busy for longer than the 4 s lifetime.
        recorder.plainNoticeSeconds = 3600
        recorder.otherNoticeSeconds = 3600
        return recorder
    }

    /// Poll `condition` (1 ms) for up to `seconds`, blocking the caller.
    @discardableResult
    static func waitUntil(_ seconds: Double = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            usleep(1000)
        }
        return true
    }

    /// Let the main actor run (posted notices) until `condition` holds.
    @discardableResult
    static func settle(_ seconds: Double = 30, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        return true
    }

    /// Record pressed while recording, then one callback (`ack`) that
    /// lands after the press: the take ends at the press, so it is never
    /// in the take.
    static func endAndAck(_ recorder: LiveRecorder, _ tap: RecordingTap, ack: () -> Void) {
        recorder.toggleRecord()
        ack()
    }

    /// A real writer whose first append waits for `open()`: holds the
    /// writer queue so later ops back up behind it.
    final class GatedSink: TakeSink, @unchecked Sendable {
        let inner: TakeFileWriter
        let gate: DispatchSemaphore
        private let state = OSAllocatedUnfairLock(initialState: (entered: 0, waited: false))
        var entered: Int { state.withLock { $0.entered } }
        init(_ inner: TakeFileWriter, gate: DispatchSemaphore) { self.inner = inner; self.gate = gate }
        func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) throws {
            let first = state.withLock { s -> Bool in
                s.entered += 1
                defer { s.waited = true }
                return !s.waited
            }
            if first { gate.wait() }
            try inner.append(left: left, right: right, frames: frames)
        }
        func syncHeader() throws { try inner.syncHeader() }
        func finish() throws { try inner.finish() }
    }

    /// Each file's frames, and whether all of them equal `values[i]`.
    static func expectTakes(_ recorder: LiveRecorder, blocks: [Int], values: [Float],
                            sourceLocation: SourceLocation = #_sourceLocation) throws {
        let urls = recorder.outcomes.compactMap(\.url)
        #expect(urls.count == blocks.count, sourceLocation: sourceLocation)
        for (i, url) in urls.enumerated() where i < blocks.count {
            let back = try TakeWriterTests.readBack(url)
            #expect(back.file.length == AVAudioFramePosition(blocks[i] * 512),
                    "\(url.lastPathComponent)", sourceLocation: sourceLocation)
            let want = TakeFileWriter.int24(values[i])
            #expect(back.l.allSatisfy { Self.int24(read: $0) == want } && back.r.allSatisfy { Self.int24(read: $0) == want },
                    "\(url.lastPathComponent) holds other samples", sourceLocation: sourceLocation)
        }
    }

    static func files(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func int24(read v: Float) -> Int32 { Int32((v * 8_388_608).rounded()) }

    // MARK: - Tests

    @Test("a take equals the live render, sample for sample at 24-bit", arguments: [1.0, 0.5])
    func takeEqualsTheLiveRender(volume: Double) throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let rig = EngineRig { pv in
            for s in [0, 4, 8, 12] { pv.setStep(track: "kick", step: s, active: true) }
            for s in 0..<16 { pv.setStep(track: "hihat", step: s, active: true) }
        }
        rig.engine.audioOutputForTesting = NullAudioOutput()
        rig.engine.masterVolume = Float(volume)
        let tap = rig.engine.recordingTap
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder)

        recorder.toggleRecord()
        recorder.waitForWriter()
        #expect(tap.isRequested)
        var outL: [Float] = [], outR: [Float] = []
        for _ in 0..<200 {
            rig.render(frames: 256)
            outL.append(contentsOf: UnsafeBufferPointer(start: rig.left, count: 256))
            outR.append(contentsOf: UnsafeBufferPointer(start: rig.right, count: 256))
        }
        Self.endAndAck(recorder, tap) { rig.render(frames: 256) }
        recorder.waitForWriter()

        let url = try #require(recorder.outcomes.last?.url)
        let back = try TakeWriterTests.readBack(url)
        #expect(back.file.length == 200 * 256)
        #expect(back.l.count == outL.count)
        let g = Float(volume)
        var mismatches = 0
        for i in 0..<min(back.l.count, outL.count) {
            if Self.int24(read: back.l[i]) != TakeFileWriter.int24(outL[i] * g) { mismatches += 1 }
            if Self.int24(read: back.r[i]) != TakeFileWriter.int24(outR[i] * g) { mismatches += 1 }
        }
        #expect(mismatches == 0)
        let peak = outL.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "the render is silent (peak \(peak))")
    }

    @Test("Record while stopped starts playback")
    func recordWhileStoppedStartsPlayback() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let transport = FakeTransport(playing: false)
        let recorder = Self.recorder(tap: tap, transport: transport, folder: folder)
        recorder.toggleRecord()
        #expect(transport.startCount == 1)
        #expect(recorder.isRecording)
        recorder.finishForQuit()
    }

    @Test("Record again ends the take and keeps playing")
    func recordAgainKeepsPlaying() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let transport = FakeTransport()
        let recorder = Self.recorder(tap: tap, transport: transport, folder: folder)
        recorder.toggleRecord()
        recorder.waitForWriter()
        let block = Block(frames: 512, value: 0.25)
        tap.capture(block.abl, frameCount: 512)
        recorder.toggleRecord()
        #expect(transport.stopCount == 0)
        #expect(transport.isPlaying)
        #expect(!recorder.isRecording)
        recorder.waitForWriter()
        #expect(recorder.outcomes.last?.end == .user)
        #expect(recorder.outcomes.last?.frames == 512)
    }

    /// S7: the song end stops the transport as Stop does, through the
    /// app's wiring (`attachRecorder`), so a take ends with it: the tap is
    /// released and the next Play does not splice into the same take.
    @Test("the song end ends a take that records")
    func songEndEndsTake() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let rig = PatternSwitchTests.rig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let engine = rig.engine, pv = engine.patternView
        engine.audioOutputForTesting = NullAudioOutput()
        engine.isReady = true
        pv.setSongForTesting(Song(rows: [SongRow(id: 1, pattern: 0, repeats: 1, muteMask: 0)], loop: false),
                             mode: true)
        let recorder = Self.recorder(tap: engine.recordingTap, transport: engine, folder: folder)
        engine.attachRecorder(recorder)
        recorder.toggleRecord()                 // starts the song too
        recorder.waitForWriter()
        #expect(engine.isPlaying && recorder.isRecording)
        rig.render(samples: 16 * rig.stepSamples + 512, frames: 512)
        engine.pollAudioThread()
        #expect(!engine.isPlaying)
        #expect(!recorder.isRecording, "the song end ended the take")
        recorder.waitForWriter()
        #expect(recorder.outcomes.last?.end == .user)
        #expect(!engine.recordingTap.isRequested)
        let takes = recorder.outcomes.count
        engine.start()                          // Play again: no take
        rig.render(frames: 512)
        recorder.waitForWriter()
        #expect(!recorder.isRecording && recorder.outcomes.count == takes)
        engine.stop()
    }

    @Test("Stop ends playback and the take; a quick Play adds nothing")
    func stopEndsBoth() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let transport = FakeTransport()
        let recorder = Self.recorder(tap: tap, transport: transport, folder: folder)
        recorder.toggleRecord()
        recorder.waitForWriter()
        let block = Block(frames: 512, value: 0.25)
        for _ in 0..<4 { tap.capture(block.abl, frameCount: 512) }
        recorder.playToggle()
        #expect(transport.stopCount == 1)
        #expect(!transport.isPlaying)
        #expect(!recorder.isRecording)
        tap.capture(block.abl, frameCount: 512)   // a quick Play
        recorder.waitForWriter()
        let url = try #require(recorder.outcomes.last?.url)
        #expect(try AVAudioFile(forReading: url).length == 4 * 512)
        #expect(recorder.outcomes.last?.end == .user)
        #expect(!tap.isRequested)
        #expect(tap.available == 0)

        // Not recording: Play / Stop only drives the transport.
        recorder.playToggle()
        #expect(transport.isPlaying && transport.startCount == 1)
        recorder.playToggle()
        #expect(!transport.isPlaying && transport.stopCount == 2)
        #expect(recorder.outcomes.count == 1)
    }

    /// The writer queue creates the file before the take starts; a
    /// callback that lands in between is part of the take.
    @Test("a block rendered while the file is being created is in the take")
    func firstBlockIsCaptured() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let gate = DispatchSemaphore(value: 0)
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder) { url, format in
            gate.wait()
            return try TakeFileWriter(url: url, format: format)
        }
        let first = Block(frames: 512, value: 0.5)
        let rest = Block(frames: 512, value: 0.25)

        recorder.toggleRecord()
        tap.capture(first.abl, frameCount: 512)   // before the file exists
        gate.signal()
        recorder.waitForWriter()
        for _ in 0..<3 { tap.capture(rest.abl, frameCount: 512) }
        Self.endAndAck(recorder, tap) { tap.capture(rest.abl, frameCount: 512) }
        recorder.waitForWriter()

        let url = try #require(recorder.outcomes.last?.url)
        let back = try TakeWriterTests.readBack(url)
        #expect(back.file.length == 4 * 512)
        #expect(back.l.first.map { Self.int24(read: $0) } == TakeFileWriter.int24(0.5))
    }

    @Test("Record off and on again at once keeps the two takes apart")
    func rapidReRecordKeepsTakesApart() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder) { url, format in
            SlowSink(try TakeFileWriter(url: url, format: format), delayMs: 20)
        }
        let quarter = Block(frames: 512, value: 0.25)
        let half = Block(frames: 512, value: 0.5)

        recorder.toggleRecord()
        recorder.waitForWriter()
        for _ in 0..<10 { tap.capture(quarter.abl, frameCount: 512) }
        Self.endAndAck(recorder, tap) { tap.capture(quarter.abl, frameCount: 512) }
        recorder.toggleRecord()          // take 1 still finishing
        #expect(recorder.isRecording)
        recorder.waitForWriter()
        #expect(tap.isRequested)
        for _ in 0..<10 { tap.capture(half.abl, frameCount: 512) }
        Self.endAndAck(recorder, tap) { tap.capture(half.abl, frameCount: 512) }
        recorder.waitForWriter()

        #expect(recorder.outcomes.count == 2)
        let urls = recorder.outcomes.compactMap(\.url)
        #expect(urls.count == 2)
        #expect(Set(urls.map(\.lastPathComponent)).count == 2)
        #expect(urls.map(\.lastPathComponent) == ["Polytope 2026-11-04 21.30.15.wav",
                                                  "Polytope 2026-11-04 21.30.15 2.wav"])
        for (url, value) in zip(urls, [Float(0.25), 0.5]) {
            let back = try TakeWriterTests.readBack(url)
            #expect(back.file.length == 10 * 512, "\(url.lastPathComponent)")
            let want = TakeFileWriter.int24(value)
            #expect(back.l.allSatisfy { Self.int24(read: $0) == want }, "\(url.lastPathComponent) left")
            #expect(back.r.allSatisfy { Self.int24(read: $0) == want }, "\(url.lastPathComponent) right")
        }
    }

    @Test("Record, Stop, Record, Stop, Play on a backed-up queue: each take keeps to its own frames")
    func backedUpStopsKeepTheirOwnEnds() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let transport = FakeTransport()
        let gate = DispatchSemaphore(value: 0)
        let sinks = OSAllocatedUnfairLock(initialState: [GatedSink]())
        let recorder = Self.recorder(tap: tap, transport: transport, folder: folder) { url, format in
            let sink = GatedSink(try TakeFileWriter(url: url, format: format), gate: gate)
            sinks.withLock { $0.append(sink) }
            return sink
        }
        let quarter = Block(frames: 512, value: 0.25)
        let half = Block(frames: 512, value: 0.5)
        let late = Block(frames: 512, value: 0.75)

        recorder.toggleRecord()
        recorder.waitForWriter()
        tap.capture(quarter.abl, frameCount: 512)
        // The writer is now stuck in take 1's first append.
        #expect(Self.waitUntil { sinks.withLock { $0.first?.entered ?? 0 } >= 1 })
        for _ in 0..<3 { tap.capture(quarter.abl, frameCount: 512) }
        recorder.playToggle()                       // Stop: take 1 ends
        recorder.toggleRecord()                     // Record: playback and take 2
        #expect(transport.isPlaying && recorder.isRecording)
        for _ in 0..<4 { tap.capture(half.abl, frameCount: 512) }
        recorder.playToggle()                       // Stop: take 2 ends
        recorder.playToggle()                       // Play
        for _ in 0..<2 { tap.capture(late.abl, frameCount: 512) }
        #expect(recorder.outcomes.isEmpty, "the queue was not backed up")

        for _ in 0..<10 { gate.signal() }
        recorder.waitForWriter()
        #expect(recorder.outcomes.map(\.end) == [.user, .user])
        try Self.expectTakes(recorder, blocks: [4, 4], values: [0.25, 0.5])
        #expect(!tap.isRequested)
        #expect(tap.available == 0)
    }

    @Test("ending a take with Record cuts at the press: no tail in take 1, nothing lost from take 2")
    func recordCutsAtThePress() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let gate = DispatchSemaphore(value: 0)
        let sinks = OSAllocatedUnfairLock(initialState: [GatedSink]())
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder) { url, format in
            let sink = GatedSink(try TakeFileWriter(url: url, format: format), gate: gate)
            sinks.withLock { $0.append(sink) }
            return sink
        }
        let quarter = Block(frames: 512, value: 0.25)
        let between = Block(frames: 512, value: 0.9)
        let half = Block(frames: 512, value: 0.5)

        recorder.toggleRecord()
        recorder.waitForWriter()
        tap.capture(quarter.abl, frameCount: 512)
        #expect(Self.waitUntil { sinks.withLock { $0.first?.entered ?? 0 } >= 1 })
        for _ in 0..<3 { tap.capture(quarter.abl, frameCount: 512) }
        recorder.toggleRecord()                     // end take 1 at the press
        tap.capture(between.abl, frameCount: 512)   // between the takes: in neither
        recorder.toggleRecord()                     // take 2, while take 1 is still finishing
        for _ in 0..<4 { tap.capture(half.abl, frameCount: 512) }
        recorder.toggleRecord()                     // end take 2
        tap.capture(between.abl, frameCount: 512)   // after the press: not in take 2
        #expect(recorder.outcomes.isEmpty, "the queue was not backed up")

        for _ in 0..<10 { gate.signal() }
        recorder.waitForWriter()
        try Self.expectTakes(recorder, blocks: [4, 4], values: [0.25, 0.5])
        #expect(!tap.isRequested)
    }

    @Test("the transport stopping and starting under a take keeps the take")
    func transportRestartKeepsTheTake() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let transport = FakeTransport()
        let recorder = Self.recorder(tap: tap, transport: transport, folder: folder)
        let block = Block(frames: 512, value: 0.25)
        recorder.toggleRecord()
        recorder.waitForWriter()
        for _ in 0..<10 { tap.capture(block.abl, frameCount: 512) }
        transport.stop()
        transport.start()
        #expect(recorder.isRecording)
        for _ in 0..<10 { tap.capture(block.abl, frameCount: 512) }
        Self.endAndAck(recorder, tap) { tap.capture(block.abl, frameCount: 512) }
        recorder.waitForWriter()
        #expect(recorder.outcomes.count == 1)
        #expect(Self.files(folder).count == 1)
        let url = try #require(recorder.outcomes.last?.url)
        #expect(try AVAudioFile(forReading: url).length == 20 * 512)
    }

    @Test("New Pattern while recording resumes playback and keeps the take")
    func newPatternWhileRecordingKeepsTheTake() throws {
        #expect(SequencerEngine.resumesAfterReset(wasPlaying: true, recording: true))
        #expect(!SequencerEngine.resumesAfterReset(wasPlaying: true, recording: false))
        #expect(!SequencerEngine.resumesAfterReset(wasPlaying: false, recording: true))
        #expect(!SequencerEngine.resumesAfterReset(wasPlaying: false, recording: false))

        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "LiveRecorderTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = Preferences.makeForTesting(suiteName: suite)

        let rig = EngineRig { $0.setStep(track: "kick", step: 0, active: true) }
        let engine = rig.engine
        let output = NullAudioOutput()
        engine.audioOutputForTesting = output
        engine.isReady = true
        engine.start()
        #expect(engine.isPlaying && output.isRunning)
        let recorder = Self.recorder(tap: engine.recordingTap, transport: engine, folder: folder)
        engine.attachRecorder(recorder)
        recorder.toggleRecord()
        recorder.waitForWriter()
        for _ in 0..<4 { rig.render(frames: 256) }
        #expect(engine.recordingTap.capturedFrames == 4 * 256)

        engine.newPattern(preferences: prefs)
        #expect(engine.isPlaying)
        #expect(output.isRunning)
        #expect(output.startCount == 2)
        #expect(engine.recordingTap.isRequested)
        #expect(recorder.isRecording)
        let before = engine.recordingTap.capturedFrames
        rig.render(frames: 256)
        #expect(engine.recordingTap.capturedFrames - before == 256)

        Self.endAndAck(recorder, engine.recordingTap) { rig.render(frames: 256) }
        recorder.waitForWriter()
        let url = try #require(recorder.outcomes.last?.url)
        #expect(try AVAudioFile(forReading: url).length == 5 * 256)
        engine.stop()

        // No take: New Pattern leaves the transport stopped, as before.
        let plain = EngineRig { $0.setStep(track: "kick", step: 0, active: true) }
        plain.engine.audioOutputForTesting = NullAudioOutput()
        plain.engine.isReady = true
        plain.engine.start()
        #expect(plain.engine.isPlaying)
        plain.engine.newPattern(preferences: prefs)
        #expect(!plain.engine.isPlaying)
    }

    @Test("a writer that cannot keep up stops the take cleanly, never the callback")
    func slowWriterStopsTheTakeCleanly() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 4096)
        let sink = BlockingSink()
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder) { _, _ in sink }
        recorder.toggleRecord()
        recorder.waitForWriter()

        let block = Block(frames: 512, value: 0.25)
        // A blocked capture would hang here; `overflowed` and
        // `returned == 0` carry the claim.
        tap.capture(block.abl, frameCount: 512)
        #expect(Self.waitUntil { sink.entered >= 1 }, "the writer never drained")
        for _ in 0..<19 { tap.capture(block.abl, frameCount: 512) }
        #expect(sink.entered >= 1)
        #expect(sink.returned == 0, "every capture returned while the writer was blocked")
        #expect(tap.overflowed)

        for _ in 0..<100 { sink.gate.signal() }
        recorder.waitForWriter()
        let outcome = try #require(recorder.outcomes.last)
        #expect(outcome.end == .writerFellBehind)
        #expect(Int64(outcome.frames) == tap.capturedFrames)
        #expect(sink.frames == outcome.frames)
        #expect(!tap.isRequested)
        await Self.settle { if case .notice = recorder.phase { return true }; return false }
        guard case .notice(let notice) = recorder.phase else {
            Issue.record("no notice: \(recorder.phase)")
            return
        }
        #expect(notice.message.hasPrefix("Recording stopped: the disk could not keep up."))
    }

    @Test("a write error stops the take")
    func writeErrorStopsTheTake() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let sink = FailingSink(failOn: 2, error: NSError(domain: NSPOSIXErrorDomain, code: 28))
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder) { _, _ in sink }
        recorder.toggleRecord()
        recorder.waitForWriter()
        let block = Block(frames: 512, value: 0.25)
        tap.capture(block.abl, frameCount: 512)
        #expect(Self.waitUntil { sink.appends >= 1 })
        tap.capture(block.abl, frameCount: 512)
        #expect(Self.waitUntil { !recorder.outcomes.isEmpty })
        recorder.waitForWriter()
        #expect(recorder.outcomes.last?.end == .writeFailed("The disk is full."))
        #expect(recorder.outcomes.last?.frames == 512)
        #expect(!tap.isRequested)
        await Self.settle { !recorder.isRecording }
        #expect(!recorder.isRecording)
        if case .notice(let notice) = recorder.phase {
            #expect(notice.message.hasPrefix("Recording stopped: The disk is full. Saved Polytope"))
        } else {
            Issue.record("no notice: \(recorder.phase)")
        }
    }

    @Test("the size limit ends the take")
    func sizeLimitEndsTheTake() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder) { url, format in
            try TakeFileWriter(url: url, format: format, maxDataBytes: 6 * 1000)
        }
        recorder.toggleRecord()
        recorder.waitForWriter()
        let block = Block(frames: 512, value: 0.25)
        for _ in 0..<4 { tap.capture(block.abl, frameCount: 512) }
        #expect(Self.waitUntil { !recorder.outcomes.isEmpty })
        let outcome = try #require(recorder.outcomes.last)
        #expect(outcome.end == .sizeLimit)
        #expect(outcome.frames == 1000)
        let url = try #require(outcome.url)
        #expect(try AVAudioFile(forReading: url).length == 1000)
        #expect(!tap.isRequested)
        await Self.settle { if case .notice = recorder.phase { return true }; return false }
        #expect(recorder.phase == .notice(.init(
            message: "Recording stopped at the 4 GB file limit. Saved \(url.lastPathComponent)", fileURL: url)))
    }

    @Test("a take that never started leaves no file")
    func emptyTakeLeavesNoFile() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let transport = FakeTransport(playing: false)
        transport.startFails = true
        let recorder = Self.recorder(tap: tap, transport: transport, folder: folder)
        recorder.toggleRecord()
        #expect(transport.startCount == 1)
        #expect(!recorder.isRecording)
        recorder.waitForWriter()
        #expect(Self.files(folder).isEmpty)
        #expect(!tap.isRequested)
        #expect(recorder.outcomes.last?.frames == 0)
        #expect(recorder.outcomes.last?.url == nil)
        await Self.settle { recorder.phase != .idle }
        #expect(recorder.phase == .notice(.init(message: "Nothing was recorded", fileURL: nil)))
    }

    @Test("quitting mid-take writes a valid take")
    func finishForQuitWritesAValidTake() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder)
        recorder.toggleRecord()
        recorder.waitForWriter()
        let block = Block(frames: 512, value: 0.25)
        for _ in 0..<10 { tap.capture(block.abl, frameCount: 512) }
        recorder.finishForQuit()
        #expect(!recorder.isRecording)
        #expect(recorder.outcomes.last?.end == .quit)
        let url = try #require(recorder.outcomes.last?.url)
        #expect(try AVAudioFile(forReading: url).length == 10 * 512)
    }

    @Test("drains sync the header while the take is open")
    func drainsSyncTheHeader() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder)
        recorder.toggleRecord()
        recorder.waitForWriter()
        let block = Block(frames: 512, value: 0.25)
        for _ in 0..<10 { tap.capture(block.abl, frameCount: 512) }
        #expect(Self.waitUntil { recorder.elapsedSeconds > 0 })
        let url = try #require(Self.files(folder).first)
        #expect(recorder.isRecording)
        #expect(try AVAudioFile(forReading: url).length > 0)
        recorder.finishForQuit()
    }

    @Test("the notice names the file")
    func noticeNamesTheFile() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder)
        recorder.toggleRecord()
        recorder.waitForWriter()
        let block = Block(frames: 512, value: 0.25)
        for _ in 0..<2 { tap.capture(block.abl, frameCount: 512) }
        Self.endAndAck(recorder, tap) { tap.capture(block.abl, frameCount: 512) }
        recorder.waitForWriter()
        let url = folder.appendingPathComponent("Polytope 2026-11-04 21.30.15.wav")
        #expect(recorder.outcomes.last?.url == url)
        await Self.settle { recorder.phase != .idle }
        #expect(recorder.phase == .notice(.init(message: "Saved Polytope 2026-11-04 21.30.15.wav", fileURL: url)))
        recorder.dismissNotice()
        #expect(recorder.phase == .idle)
    }

    @Test("notice copy for every ending")
    func noticeCopy() {
        let url = URL(fileURLWithPath: "/tmp/T.wav")
        func msg(_ end: TakeOutcome.End, frames: Int = 10, fellBack: Bool = false, url: URL? = url) -> String {
            LiveRecorder.message(for: TakeOutcome(url: url, frames: frames, end: end, fellBack: fellBack)).0
        }
        #expect(msg(.user) == "Saved T.wav")
        #expect(msg(.user, fellBack: true) == "Saved T.wav in Recordings (folder not found)")
        #expect(msg(.writerFellBehind) == "Recording stopped: the disk could not keep up. Saved T.wav")
        #expect(msg(.sizeLimit) == "Recording stopped at the 4 GB file limit. Saved T.wav")
        #expect(msg(.writeFailed("The disk is full.")) == "Recording stopped: The disk is full. Saved T.wav")
        #expect(msg(.user, frames: 0, url: nil) == "Nothing was recorded")
        #expect(msg(.writeFailed("The disk is full."), frames: 0, url: nil) == "Could not record: The disk is full.")
    }

    @Test("write errors map to plain words")
    func reasonMapping() {
        #expect(LiveRecorder.reason(for: NSError(domain: NSPOSIXErrorDomain, code: 28)) == "The disk is full.")
        #expect(LiveRecorder.reason(for: NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError))
            == "The disk is full.")
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: 13)
        #expect(LiveRecorder.reason(for: NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                                                 userInfo: [NSUnderlyingErrorKey: underlying]))
            == AudioExporter.permissionReason)
    }

    @Test("a sink that cannot be created shows Could not record")
    func couldNotStart() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tap = RecordingTap(capacityFrames: 1 << 16)
        let opens = OSAllocatedUnfairLock(initialState: 0)
        let recorder = Self.recorder(tap: tap, transport: FakeTransport(), folder: folder) { url, format in
            // The first take opens; the second cannot.
            if opens.withLock({ $0 += 1; return $0 }) == 1 { return try TakeFileWriter(url: url, format: format) }
            throw NSError(domain: NSPOSIXErrorDomain, code: 13)
        }
        let block = Block(frames: 512, value: 0.25)
        recorder.toggleRecord()
        recorder.waitForWriter()
        for _ in 0..<4 { tap.capture(block.abl, frameCount: 512) }
        #expect(Self.waitUntil { recorder.elapsedSeconds > 0 })
        Self.endAndAck(recorder, tap) { tap.capture(block.abl, frameCount: 512) }
        recorder.waitForWriter()
        #expect(recorder.elapsedSeconds > 0)

        recorder.toggleRecord()
        recorder.waitForWriter()
        #expect(!tap.isRequested)
        #expect(recorder.elapsedSeconds == 0, "a take that could not start shows no elapsed time")
        await Self.settle { !recorder.isRecording }
        #expect(recorder.phase == .notice(.init(message: "Could not record: \(AudioExporter.permissionReason)",
                                                fileURL: nil)))
    }

    @Test("elapsed time text")
    func elapsedText() {
        #expect(LiveRecorder.elapsedText(0) == "0:00")
        #expect(LiveRecorder.elapsedText(61.9) == "1:01")
        #expect(LiveRecorder.elapsedText(3725) == "1:02:05")
    }
}
