import Foundation
import os
import GroovyDSP

/// Swift owner of the GroovyDSP streaming voice pool.
///
/// Main thread / cache queues: `publish`, `clearTrack`, `reset`,
/// `lastSetups`. Audio thread: `beginBlock`, `addTrigger`, `addChoke`,
/// `render`, `output`. The audio-thread half only writes into buffers
/// allocated in `init` (no allocation, no locks, no ObjC).
///
/// Triggers whose offset lands at or past the end of the block (a groove
/// offset can push a step's trigger into a later block) are held in a
/// fixed-capacity deferred queue and fire in the block that contains
/// them, so a streamed hit starts on the same sample a cached voice
/// would (`VoicePool` carries `triggerFrame` forward the same way).
final class StreamingVoices: @unchecked Sendable {
    /// The `GDSPHandle *` (opaque in Swift).
    let handle: OpaquePointer
    let sampleRate: Int

    private static let eventCapacity = Int(GDSP_MAX_EVENTS)
    private static let trackCount = Int(GDSP_MAX_TRACKS)

    /// Events queued by the step scan for the current block.
    private let events: UnsafeMutablePointer<GDSPEvent>
    private var eventCount = 0
    /// Triggers waiting for a later block; offsets are relative to the
    /// start of the next block rendered.
    private let deferred: UnsafeMutablePointer<GDSPEvent>
    private var deferredCount = 0
    /// What `gdsp_render` receives: due deferred triggers first (they were
    /// scanned earlier), then this block's events.
    private let blockEvents: UnsafeMutablePointer<GDSPEvent>
    private let ramps: UnsafeMutablePointer<GDSPMixRamp>

    private let setupLock = OSAllocatedUnfairLock()
    private var setups: [GDSPTrackSetup]

    init(sampleRate: Int) {
        self.sampleRate = sampleRate
        handle = gdsp_create(Int32(sampleRate))
        let empty = GDSPEvent()
        events = .allocate(capacity: Self.eventCapacity)
        events.initialize(repeating: empty, count: Self.eventCapacity)
        deferred = .allocate(capacity: Self.eventCapacity)
        deferred.initialize(repeating: empty, count: Self.eventCapacity)
        blockEvents = .allocate(capacity: Self.eventCapacity)
        blockEvents.initialize(repeating: empty, count: Self.eventCapacity)
        ramps = .allocate(capacity: Self.trackCount)
        ramps.initialize(repeating: GDSPMixRamp(), count: Self.trackCount)
        setups = [GDSPTrackSetup](repeating: GDSPTrackSetup(), count: Self.trackCount)
    }

    deinit {
        gdsp_destroy(handle)
        events.deallocate()
        deferred.deallocate()
        blockEvents.deallocate()
        ramps.deallocate()
    }

    // MARK: - Setup (off the audio thread)

    /// The setup last published for each track (engine NONE until one is).
    /// Export and tests read it; never the audio thread.
    var lastSetups: [GDSPTrackSetup] { setupLock.withLock { setups } }

    /// Publish a track's setup; the audio thread picks it up next block.
    func publish(track: Int, setup: GDSPTrackSetup) {
        guard track >= 0, track < Self.trackCount else { return }
        setupLock.withLock {
            setups[track] = setup
            var copy = setup
            gdsp_publish_track(handle, Int32(track), &copy)
        }
    }

    /// Stop new streamed triggers on `track` (its engine is no longer
    /// streamed). Voices already ringing finish on their own.
    func clearTrack(_ track: Int) {
        guard track >= 0, track < Self.trackCount else { return }
        let current = setupLock.withLock { setups[track].engine }
        guard current != Int32(GDSP_ENGINE_NONE) else { return }
        publish(track: track, setup: GDSPTrackSetup())
    }

    /// Stop every voice and drop deferred triggers (transport start). Only
    /// while the audio callback is not running.
    func reset() {
        gdsp_reset(handle)
        eventCount = 0
        deferredCount = 0
    }

    // MARK: - Audio thread

    func beginBlock() {
        eventCount = 0
    }

    /// Queue a trigger. `offset` is the sample offset from this block's
    /// start and may lie beyond the block (deferred in `render`).
    /// Dropped when the queue is full.
    func addTrigger(track: Int, offset: Int, noteIndex: Int, velocity: Float, gain: Float,
                    pan: Float, panRole: Int32, stemB: Int32) {
        guard eventCount < Self.eventCapacity else { return }
        events[eventCount] = GDSPEvent(
            type: Int32(GDSP_EVENT_TRIGGER), track: Int32(clamping: track),
            offset: Int32(clamping: offset), noteIndex: Int32(clamping: noteIndex),
            velocity: velocity, gain: gain, pan: pan, panRole: panRole, stemB: stemB)
        eventCount += 1
    }

    /// Queue a choke of every voice on `track` (fades from the block start,
    /// ruling 6). Dropped when the queue is full.
    func addChoke(track: Int) {
        guard eventCount < Self.eventCapacity else { return }
        events[eventCount] = GDSPEvent(
            type: Int32(GDSP_EVENT_CHOKE), track: Int32(clamping: track), offset: 0,
            noteIndex: -1, velocity: 0, gain: 0, pan: 0, panRole: 0, stemB: 0)
        eventCount += 1
    }

    /// Render one block of every streamed voice. `ramps` is this block's
    /// mix modulation per track (copied into the preallocated C buffer).
    /// `offsetEngines` (GDSP_MAX_TRACKS entries, or nil = no modulation)
    /// tags each offset row with the engine its slots index (ruling J).
    func render(frames: Int, synthOffsets: UnsafePointer<Double>?, offsetStride: Int,
                offsetEngines: UnsafePointer<Int32>?, ramps mixRamps: [TrackMixRamp]) {
        var count = 0

        // Deferred triggers that fall inside this block go first; the rest
        // move one block closer.
        var kept = 0
        for i in 0..<deferredCount {
            var e = deferred[i]
            if e.offset < frames {
                if count < Self.eventCapacity {
                    blockEvents[count] = e
                    count += 1
                }
            } else {
                e.offset -= Int32(clamping: frames)
                deferred[kept] = e
                kept += 1
            }
        }
        deferredCount = kept

        for i in 0..<eventCount {
            var e = events[i]
            if e.type == Int32(GDSP_EVENT_TRIGGER) && e.offset >= frames {
                if deferredCount < Self.eventCapacity {
                    e.offset -= Int32(clamping: frames)
                    deferred[deferredCount] = e
                    deferredCount += 1
                }
            } else if count < Self.eventCapacity {
                blockEvents[count] = e
                count += 1
            }
        }
        eventCount = 0

        for t in 0..<Self.trackCount {
            if t < mixRamps.count {
                let r = mixRamps[t]
                ramps[t] = GDSPMixRamp(active: r.active ? 1 : 0,
                                       gain0: r.gain0, gain1: r.gain1,
                                       pan0: r.pan0, pan1: r.pan1,
                                       spread0: r.spread0, spread1: r.spread1)
            } else {
                ramps[t] = GDSPMixRamp()
            }
        }

        gdsp_render(handle, blockEvents, Int32(count), synthOffsets, Int32(clamping: offsetStride),
                    offsetEngines, ramps, Int32(clamping: frames))
    }

    /// Track output of the last `render` (`channel` 0 = L, 1 = R). Valid
    /// for 0..<GDSP_MAX_TRACKS; the buffer holds GDSP_MAX_FRAMES samples.
    func output(track: Int, channel: Int) -> UnsafePointer<Float> {
        // gdsp_track_output is non-nil for every in-range track and
        // channel; callers only pass those (the callback loops over
        // 0..<GDSP_MAX_TRACKS).
        gdsp_track_output(handle, Int32(clamping: track), Int32(clamping: channel))!
    }
}
