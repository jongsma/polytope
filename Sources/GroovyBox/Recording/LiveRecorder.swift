import AppKit
import Foundation
import Observation
import os

/// The transport a recorder starts and stops: `SequencerEngine` in the
/// app, a fake in tests.
@MainActor
protocol RecordingTransport: AnyObject {
    var isPlaying: Bool { get }
    func start()
    func stop()
}

/// Where and how the next take is written, captured on the main actor at
/// the press of Record (Task 4 builds it from `Preferences`).
struct TakeSettings: Equatable, Sendable {
    var folder: URL
    /// The chosen folder was missing, so `folder` is the default one.
    var fellBack: Bool
    /// `folder` is a chosen folder reached through a security scope.
    var isSecurityScoped: Bool
    var prefix: String
    var includePreset: Bool
    var dateFormat: RecordingDateFormat
    var format: RecordingFileFormat

    /// `~/Music/Polytope/Recordings` (in the sandbox, the container's
    /// `Music`, a symlink to `~/Music`).
    static var defaultFolder: URL { RecordingFolder.defaultFolder() }

    /// The default folder, prefix "Polytope", the preset name included,
    /// the dashed date, WAV.
    static var defaults: TakeSettings {
        TakeSettings(folder: defaultFolder, fellBack: false, isSecurityScoped: false,
                     prefix: "Polytope", includePreset: true, dateFormat: .dashed, format: .wav)
    }
}

/// How a take ended, as the writer saw it.
struct TakeOutcome: Equatable, Sendable {
    enum End: Equatable, Sendable {
        case user, writerFellBehind, sizeLimit, writeFailed(String), quit
    }
    /// The file, or nil when nothing was written (the file is removed).
    var url: URL?
    var frames: Int
    var end: End
    var fellBack: Bool
}

/// Live recording: Record / Stop decisions on the main actor, every take
/// start, drain and end on one serial writer queue, in order. The audio
/// thread only copies the master output into `RecordingTap`'s ring; the
/// queue drains it into a `TakeSink` (`TakeFileWriter`) every
/// `drainInterval` and patches the header at least every
/// `headerSyncInterval`.
@MainActor
@Observable
final class LiveRecorder {
    enum Phase: Equatable {
        case idle, recording, notice(TakeNotice)
    }

    struct TakeNotice: Equatable {
        let message: String
        let fileURL: URL?
    }

    private(set) var phase: Phase = .idle
    var isRecording: Bool { phase == .recording }

    /// Seconds drained into the current take (lags the audio by at most
    /// one drain). Not observed: read it in a `TimelineView`.
    var elapsedSeconds: Double {
        Double(session.stats.withLock { $0.drainedFrames }) / Double(Const.sampleRate)
    }

    /// Every finished take, in order (appended on the writer queue; read
    /// after `waitForWriter`). Tests.
    var outcomes: [TakeOutcome] { session.stats.withLock { $0.outcomes } }

    /// How long a plain "Saved ..." notice stays, and any other notice.
    @ObservationIgnored var plainNoticeSeconds: Double = 4
    @ObservationIgnored var otherNoticeSeconds: Double = 8

    @ObservationIgnored private let tap: RecordingTap
    @ObservationIgnored private let transport: RecordingTransport
    @ObservationIgnored private let presetName: @MainActor () -> String?
    @ObservationIgnored private let settings: @MainActor () -> TakeSettings
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let writerQueue = DispatchQueue(label: "com.tonefreak.groovybox.recording",
                                                                qos: .userInitiated)
    @ObservationIgnored private let session: TakeSession
    /// The newest take's id; an outcome of an older take shows no notice.
    @ObservationIgnored private var latestTakeID = 0
    @ObservationIgnored private var noticeGeneration = 0

    init(tap: RecordingTap,
         transport: RecordingTransport,
         presetName: @escaping @MainActor () -> String?,
         settings: @escaping @MainActor () -> TakeSettings,
         makeSink: @escaping @Sendable (URL, RecordingFileFormat) throws -> TakeSink = {
             try TakeFileWriter(url: $0, format: $1)
         },
         now: @escaping () -> Date = Date.init,
         drainInterval: DispatchTimeInterval = .milliseconds(50),
         headerSyncInterval: TimeInterval = 1) {
        self.tap = tap
        self.transport = transport
        self.presetName = presetName
        self.settings = settings
        self.now = now
        session = TakeSession(tap: tap, queue: writerQueue, makeSink: makeSink,
                              drainInterval: drainInterval, headerSyncInterval: headerSyncInterval)
        session.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
    }

    // MARK: - Transport

    /// Record: start a take (starting playback if stopped), or end the
    /// current one and keep playing. Both cut at the press: the write
    /// counter read here bounds the take, whenever the queue gets to it.
    func toggleRecord() {
        if isRecording {
            endCurrentTake(end: .user)
            return
        }
        latestTakeID += 1
        noticeGeneration += 1
        let id = latestTakeID
        session.stats.withLock { $0.newestTakeID = id }
        phase = .recording
        let request = TakeSession.StartRequest(id: id, settings: settings(), presetName: presetName(),
                                               date: now(), startAt: tap.writeCounter)
        // Capture from the press: the writer queue creates the file before
        // `startTake`, and a callback in between would otherwise be lost.
        // Only the request flag is set here (a store); `startTake` skips
        // the ring to `startAt`, or starts fresh after an overflow.
        if !tap.isRequested { tap.request(true) }
        let session = session
        writerQueue.async { session.startTake(request) }
        if !transport.isPlaying { transport.start() }
        if !transport.isPlaying {
            // The transport could not start: the take ends empty.
            endCurrentTake(end: .user)
        }
    }

    /// Play / Stop: Stop ends the take too; Play never starts one.
    func playToggle() {
        guard transport.isPlaying else {
            transport.start()
            return
        }
        stopTransport()
    }

    /// Stop as the Stop button does: the transport, then the take. Play /
    /// Stop and the song end (`SequencerEngine.onSongEnd`) run it.
    func stopTransport() {
        transport.stop()
        // No callback runs after `stop`: the take ends at the frames
        // captured so far; a quick Play's frames are dropped.
        if isRecording { endCurrentTake(end: .user) }
    }

    /// Quitting: finish the take synchronously, so the file is complete
    /// (and wait for any take still finishing).
    func finishForQuit() {
        if isRecording {
            let (id, endAt) = markEnd()
            let session = session
            writerQueue.sync { session.endTake(id: id, limit: endAt, end: .quit) }
        } else {
            writerQueue.sync {}
        }
    }

    // MARK: - Notice

    func revealInFinder() {
        guard case .notice(let notice) = phase, let url = notice.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url.resolvingSymlinksInPath()])
        dismissNotice()
    }

    func dismissNotice() {
        if case .notice = phase { phase = .idle }
    }

    /// Tests only: puts the recorder in `phase` without a take (no tap,
    /// no writer, no notice timer), so a view test can show the toolbar's
    /// Record button or notice in any state.
    func setPhaseForTesting(_ phase: Phase) {
        self.phase = phase
    }

    /// `m:ss`, or `h:mm:ss` from one hour.
    nonisolated static func elapsedText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total / 60) % 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /// Plain words for a write error: the POSIX code of a POSIX error or
    /// of a Cocoa error's underlying error, through `AudioExporter.reason`.
    nonisolated static func reason(for error: Error) -> String {
        let fallback = "The file could not be written"
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError {
            return AudioExporter.diskFullReason
        }
        var code: Int?
        if ns.domain == NSPOSIXErrorDomain {
            code = ns.code
        } else if ns.domain == NSCocoaErrorDomain,
                  let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError,
                  underlying.domain == NSPOSIXErrorDomain {
            code = underlying.code
        }
        if let code { return AudioExporter.reason(for: OSStatus(truncatingIfNeeded: code), fallback: fallback) }
        return "\(fallback) (error \(ns.code))."
    }

    // MARK: - Tests

    /// Wait until every queued take start, drain and end has run.
    func waitForWriter() { writerQueue.sync {} }

    // MARK: - Private

    /// End the newest take at the current write counter: no drain reads
    /// past it from now on (the limit is keyed by take, so a backed-up
    /// queue never applies one take's end to another).
    private func endCurrentTake(end: TakeOutcome.End) {
        let (id, endAt) = markEnd()
        let session = session
        writerQueue.async { session.endTake(id: id, limit: endAt, end: end) }
    }

    private func markEnd() -> (Int, UInt32) {
        let id = latestTakeID
        let endAt = tap.writeCounter
        session.stats.withLock { $0.endLimits[id] = endAt }
        phase = .idle
        return (id, endAt)
    }

    private func handle(_ event: TakeSession.Event) {
        switch event {
        case .couldNotStart(let id, let reason):
            guard id == latestTakeID else { return }
            showNotice("Could not record: \(reason)", url: nil, seconds: otherNoticeSeconds)
        case .finished(let id, let outcome):
            guard id == latestTakeID else { return }
            if outcome.end == .quit {
                phase = .idle
                return
            }
            let (message, plain) = Self.message(for: outcome)
            showNotice(message, url: outcome.url, seconds: plain ? plainNoticeSeconds : otherNoticeSeconds)
        }
    }

    /// The notice for a finished take, and whether it is a plain one.
    static func message(for outcome: TakeOutcome) -> (String, Bool) {
        guard let url = outcome.url, outcome.frames > 0 else {
            if case .writeFailed(let reason) = outcome.end { return ("Could not record: \(reason)", false) }
            return ("Nothing was recorded", true)
        }
        let name = url.lastPathComponent
        switch outcome.end {
        case .user, .quit:
            if outcome.fellBack { return ("Saved \(name) in Recordings (folder not found)", false) }
            return ("Saved \(name)", true)
        case .writerFellBehind:
            return ("Recording stopped: the disk could not keep up. Saved \(name)", false)
        case .sizeLimit:
            return ("Recording stopped at the 4 GB file limit. Saved \(name)", false)
        case .writeFailed(let reason):
            return ("Recording stopped: \(reason) Saved \(name)", false)
        }
    }

    private func showNotice(_ message: String, url: URL?, seconds: Double) {
        noticeGeneration += 1
        let generation = noticeGeneration
        phase = .notice(TakeNotice(message: message, fileURL: url))
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.noticeGeneration == generation else { return }
                self.dismissNotice()
            }
        }
    }
}

/// The writer side of `LiveRecorder`: the current take, its sink, the
/// drain buffers and timer. Confined to the recorder's serial queue
/// (except `stats`, behind its lock, and `onEvent`, set once at init).
///
/// Ring positions are the tap's 32-bit frame counters. They wrap at 2^32
/// (about 27 hours at 44.1 kHz), so every comparison is modular: the
/// distance from `a` to `b` is `Int32(bitPattern: b &- a)`, exact while
/// the two are less than 2^31 frames apart (the ring holds 2^19).
private final class TakeSession: @unchecked Sendable {
    struct Stats: Sendable {
        /// Frames written to the current take (the elapsed time).
        var drainedFrames = 0
        var outcomes: [TakeOutcome] = []
        /// Each ended take's end (the write counter at Record / Stop),
        /// by take id: no drain of that take reads past it. Its end op
        /// removes it.
        var endLimits: [Int: UInt32] = [:]
        /// The newest take the main actor has started; a take ending while
        /// a newer one is queued leaves the capture running for it.
        var newestTakeID = 0
    }

    struct StartRequest: Sendable {
        let id: Int
        let settings: TakeSettings
        let presetName: String?
        let date: Date
        /// The write counter at the press: the take's first frame, when
        /// the capture has run without a break since.
        let startAt: UInt32
    }

    enum Event: Sendable {
        case couldNotStart(id: Int, reason: String)
        case finished(id: Int, TakeOutcome)
    }

    final class Take {
        let id: Int
        let url: URL
        let sink: TakeSink
        let fellBack: Bool
        let scopedFolder: URL?
        let timer: DispatchSourceTimer
        var frames = 0
        var lastSync: UInt64?

        init(id: Int, url: URL, sink: TakeSink, fellBack: Bool, scopedFolder: URL?, timer: DispatchSourceTimer) {
            self.id = id; self.url = url; self.sink = sink; self.fellBack = fellBack
            self.scopedFolder = scopedFolder; self.timer = timer
        }
    }

    static let chunkFrames = 8192

    let stats = OSAllocatedUnfairLock(initialState: Stats())
    var onEvent: @Sendable (Event) -> Void = { _ in }

    private let tap: RecordingTap
    private let queue: DispatchQueue
    private let makeSink: @Sendable (URL, RecordingFileFormat) throws -> TakeSink
    private let drainInterval: DispatchTimeInterval
    private let headerSyncNanos: UInt64
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private var current: Take?

    init(tap: RecordingTap, queue: DispatchQueue,
         makeSink: @escaping @Sendable (URL, RecordingFileFormat) throws -> TakeSink,
         drainInterval: DispatchTimeInterval, headerSyncInterval: TimeInterval) {
        self.tap = tap
        self.queue = queue
        self.makeSink = makeSink
        self.drainInterval = drainInterval
        headerSyncNanos = UInt64(max(0, headerSyncInterval) * 1e9)
        left = .allocate(capacity: Self.chunkFrames)
        right = .allocate(capacity: Self.chunkFrames)
        left.initialize(repeating: 0, count: Self.chunkFrames)
        right.initialize(repeating: 0, count: Self.chunkFrames)
    }

    deinit {
        current?.timer.cancel()
        left.deallocate()
        right.deallocate()
    }

    /// Frames from `a` forward to `b` on the wrapping counters (negative
    /// when `b` is behind `a`).
    static func distance(from a: UInt32, to b: UInt32) -> Int {
        Int(Int32(bitPattern: b &- a))
    }

    // MARK: Ops (writer queue)

    func startTake(_ request: StartRequest) {
        if let id = current?.id {
            endTake(id: id, limit: stats.withLock { $0.endLimits[id] } ?? tap.writeCounter, end: .user)
        }
        let settings = request.settings
        var scoped: URL?
        if settings.isSecurityScoped {
            if settings.folder.startAccessingSecurityScopedResource() { scoped = settings.folder }
        } else {
            try? FileManager.default.createDirectory(at: settings.folder, withIntermediateDirectories: true)
        }
        // Resolved here, after the previous take's file exists, so two
        // quick takes never share a name.
        let base = TakeNaming.baseName(prefix: settings.prefix, presetName: request.presetName,
                                       includePreset: settings.includePreset, date: request.date,
                                       format: settings.dateFormat)
        let url = TakeNaming.uniqueURL(folder: settings.folder, baseName: base,
                                       fileExtension: settings.format.fileExtension)
        let sink: TakeSink
        do {
            sink = try makeSink(url, settings.format)
        } catch {
            scoped?.stopAccessingSecurityScopedResource()
            stopCaptureUnlessNewer(than: request.id)
            let reason = LiveRecorder.reason(for: error)
            let outcome = TakeOutcome(url: nil, frames: 0, end: .writeFailed(reason), fellBack: settings.fellBack)
            stats.withLock {
                $0.outcomes.append(outcome)
                $0.drainedFrames = 0
                $0.endLimits[request.id] = nil
            }
            onEvent(.couldNotStart(id: request.id, reason: reason))
            return
        }
        stats.withLock { $0.drainedFrames = 0 }
        // A take that follows one still capturing (Record off and on at
        // once, or Record right after Stop) starts exactly at its press:
        // skip what lies before it. Otherwise start fresh.
        let read = tap.readCounter, write = tap.writeCounter
        if tap.isRequested && !tap.overflowed
            && Self.distance(from: read, to: request.startAt) >= 0
            && Self.distance(from: request.startAt, to: write) >= 0 {
            skip(Self.distance(from: read, to: request.startAt))
        } else {
            tap.discard()
            tap.clearOverflow()
            tap.request(true)
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + drainInterval, repeating: drainInterval)
        timer.setEventHandler { [weak self] in self?.drainTick() }
        current = Take(id: request.id, url: url, sink: sink, fellBack: settings.fellBack,
                       scopedFolder: scoped, timer: timer)
        timer.resume()
    }

    /// End take `id` at `limit` (the write counter at Record / Stop):
    /// drain up to it, finish the file. The capture stops unless a newer
    /// take is queued, which then starts where this one ended.
    func endTake(id: Int, limit: UInt32, end: TakeOutcome.End) {
        defer { stats.withLock { $0.endLimits[id] = nil } }
        guard let take = current, take.id == id else {
            // Already ended on its own, or never started.
            stopCaptureUnlessNewer(than: id)
            return
        }
        take.timer.cancel()
        do {
            try drain(take, limit: limit)
            finish(take, end: end)
        } catch {
            finish(take, end: Self.end(for: error, take: take))
        }
    }

    // MARK: Private

    /// Withdraw the request and drop the ring, unless a newer take is
    /// queued (it decides at its start).
    private func stopCaptureUnlessNewer(than id: Int) {
        guard stats.withLock({ $0.newestTakeID }) <= id else { return }
        tap.request(false)
        tap.discard()
    }

    /// Read and drop `frames` frames.
    private func skip(_ frames: Int) {
        var remaining = frames
        while remaining > 0 {
            let n = tap.read(intoLeft: left, right: right, maxFrames: min(Self.chunkFrames, remaining))
            if n == 0 { break }
            remaining -= n
        }
    }

    private func drainTick() {
        guard let take = current else { return }
        do {
            let n = try drain(take, limit: nil)
            if n > 0 {
                let t = DispatchTime.now().uptimeNanoseconds
                if take.lastSync.map({ t &- $0 >= headerSyncNanos }) ?? true {
                    try take.sink.syncHeader()
                    take.lastSync = t
                }
            }
            // Published after the first sync, so a take whose elapsed time
            // shows is readable.
            let frames = take.frames
            stats.withLock { $0.drainedFrames = frames }
            if tap.overflowed {
                try drain(take, limit: nil)
                finish(take, end: .writerFellBehind)
            }
        } catch {
            finish(take, end: Self.end(for: error, take: take))
        }
    }

    /// Read the ring into the sink, up to `limit` or the take's end limit
    /// if one is set. Returns the frames written.
    @discardableResult
    private func drain(_ take: Take, limit: UInt32?) throws -> Int {
        var total = 0
        while true {
            var maxFrames = Self.chunkFrames
            let id = take.id
            if let lim = limit ?? stats.withLock({ $0.endLimits[id] }) {
                let remaining = Self.distance(from: tap.readCounter, to: lim)
                if remaining <= 0 { break }
                maxFrames = min(maxFrames, remaining)
            }
            let n = tap.read(intoLeft: left, right: right, maxFrames: maxFrames)
            if n == 0 { break }
            do {
                try take.sink.append(left: left, right: right, frames: n)
            } catch TakeFileWriter.Failure.sizeLimitReached {
                if let writer = take.sink as? TakeFileWriter { take.frames = writer.framesWritten }
                throw TakeFileWriter.Failure.sizeLimitReached
            }
            take.frames += n
            total += n
        }
        return total
    }

    private static func end(for error: Error, take: Take) -> TakeOutcome.End {
        if let failure = error as? TakeFileWriter.Failure, failure == .sizeLimitReached { return .sizeLimit }
        return .writeFailed(LiveRecorder.reason(for: error))
    }

    private func finish(_ take: Take, end: TakeOutcome.End) {
        take.timer.cancel()
        if end == .user || end == .quit {
            stopCaptureUnlessNewer(than: take.id)
        } else {
            // Ended on its own (overflow, size limit, write error): stop
            // now; a queued take starts fresh.
            tap.request(false)
            tap.discard()
        }
        var end = end
        do {
            try take.sink.finish()
        } catch {
            if end == .user || end == .quit { end = .writeFailed(LiveRecorder.reason(for: error)) }
        }
        var url: URL? = take.url
        if take.frames == 0 {
            try? FileManager.default.removeItem(at: take.url)
            url = nil
        }
        take.scopedFolder?.stopAccessingSecurityScopedResource()
        let outcome = TakeOutcome(url: url, frames: take.frames, end: end, fellBack: take.fellBack)
        stats.withLock {
            $0.outcomes.append(outcome)
            $0.drainedFrames = outcome.frames
        }
        current = nil
        onEvent(.finished(id: take.id, outcome))
    }
}
