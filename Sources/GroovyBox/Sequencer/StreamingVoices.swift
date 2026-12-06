import Foundation
import os
import GroovyDSP

/// Swift owner of the GroovyDSP streaming voice pool.
///
/// Main thread / publisher queue: `publish`, `clearTrack`, `reset`,
/// `lastSetups`, `publishEnvelopes`, `lastEnvelopes`. Audio thread:
/// `beginBlock`, `addTrigger`, `addChoke`, `addEnvTrigger`,
/// `prepareBlock`, `render`, `output`. The audio-thread half only writes into buffers
/// allocated in `init` (no allocation, no locks, no ObjC).
///
/// Triggers and chokes whose offset lands at or past the end of the block
/// (a groove offset can push a step into a later block) are held in a
/// fixed-capacity deferred queue, in order, and fire in the block that
/// contains them, so a streamed hit starts (and a choke lands) on its
/// grooved sample.
final class StreamingVoices: @unchecked Sendable {
    /// The `GDSPHandle *` (opaque in Swift).
    let handle: OpaquePointer
    let sampleRate: Int

    private static let eventCapacity = Int(GDSP_MAX_EVENTS)
    /// Triggers, chokes and envelope events stop one short of the capacity:
    /// the last slot is kept for a pass marker (`addPassStart`), which one
    /// step can otherwise crowd out (12 tracks in one choke group queue
    /// 132 chokes) and with it the pass's per-hit noise restart.
    private static let hitCapacity = eventCapacity - 1
    private static let trackCount = Int(GDSP_MAX_TRACKS)

    /// Events queued by the step scan for the current block.
    private let events: UnsafeMutablePointer<GDSPEvent>
    private var eventCount = 0
    /// Triggers and chokes waiting for a later block; offsets are relative to the
    /// start of the next block rendered.
    private let deferred: UnsafeMutablePointer<GDSPEvent>
    private var deferredCount = 0
    /// What `gdsp_render` receives: due deferred events first (they were
    /// scanned earlier), then this block's events.
    private let blockEvents: UnsafeMutablePointer<GDSPEvent>
    private var blockEventCount = 0
    /// Set by `prepareBlock` (audio thread): `blockEvents` holds this
    /// block's events and the envelopes ran; `render` uses them.
    private var prepared = false
    private let ramps: UnsafeMutablePointer<GDSPMixRamp>
    /// Bit t set when some envelope's TRIGGER is track t (ruling 3). Heap
    /// memory: written by `publishEnvelopes`, read by pass 1.
    private let triggerMask: UnsafeMutablePointer<GDSPAtomic>
    /// Scratch for `gdsp_publish_envelopes` (main thread, under the lock).
    private let envStaging: UnsafeMutablePointer<GDSPEnvConfig>
    private var envelopes: [GDSPEnvConfig]

#if DEBUG
    /// Debug trigger tap (plan review 8): every queued trigger is copied
    /// here while `tapCount < tapCapacity`. Fixed storage allocated by
    /// `enableTriggerTap` on the test thread; no Swift array on the audio
    /// side.
    private var tap: UnsafeMutablePointer<GDSPEvent>?
    private var tapCount = 0
    private var tapCapacity = 0
    /// ENV events in the last prepared block's event list (tests).
    private(set) var debugEnvEventCount = 0
    /// PASS events in the last prepared block's event list (tests).
    private(set) var debugPassEventCount = 0
#endif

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
        triggerMask = .allocate(capacity: 1)
        triggerMask.initialize(to: GDSPAtomic(v: 0))
        let off = Self.offConfig
        envStaging = .allocate(capacity: Int(GDSP_ENVELOPES))
        envStaging.initialize(repeating: off, count: Int(GDSP_ENVELOPES))
        envelopes = [GDSPEnvConfig](repeating: off, count: Int(GDSP_ENVELOPES))
    }

    /// An envelope that never triggers (TRIGGER None, no routes).
    static var offConfig: GDSPEnvConfig {
        var c = GDSPEnvConfig()
        c.trigger = -1
        c.attackMs = 0; c.decayMs = 200; c.sustain = 0; c.releaseMs = 100
        c.gateSteps = 1; c.curve = 0; c.routeCount = 0
        return c
    }

    deinit {
#if DEBUG
        tap?.deallocate()
#endif
        gdsp_destroy(handle)
        events.deallocate()
        deferred.deallocate()
        blockEvents.deallocate()
        ramps.deallocate()
        triggerMask.deallocate()
        envStaging.deallocate()
    }

    // MARK: - Setup (off the audio thread)

    /// The setup last published for each track (engine NONE until one is).
    /// Export and tests read it; never the audio thread.
    var lastSetups: [GDSPTrackSetup] { setupLock.withLock { setups } }

#if DEBUG
    /// While true, every `publish` is appended to `publishLogForTesting`.
    var logPublishesForTesting: Bool {
        get { setupLock.withLock { logPublishes } }
        set { setupLock.withLock { logPublishes = newValue } }
    }
    /// The publishes made while `logPublishesForTesting` was true, in order.
    var publishLogForTesting: [(track: Int, setup: GDSPTrackSetup)] { setupLock.withLock { publishLog } }
    private var logPublishes = false
    private var publishLog: [(track: Int, setup: GDSPTrackSetup)] = []
#endif

    /// Publish a track's setup; the audio thread picks it up next block.
    func publish(track: Int, setup: GDSPTrackSetup) {
        guard track >= 0, track < Self.trackCount else { return }
        setupLock.withLock {
#if DEBUG
            if logPublishes { publishLog.append((track, setup)) }
#endif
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

    /// The envelope configs last published (ENV 1-4). Export and tests
    /// read it; never the audio thread.
    var lastEnvelopes: [GDSPEnvConfig] { setupLock.withLock { envelopes } }

    /// Publish the four envelope configs (missing entries are off) and
    /// their trigger mask: each trigger track, plus every track with a
    /// non-zero selected-hit step mask (ruling 13), so muted tracks and
    /// deferred hits fire selected hits as they fire track triggers. The
    /// audio thread adopts them next block.
    func publishEnvelopes(_ configs: [GDSPEnvConfig]) {
        let n = Int(GDSP_ENVELOPES)
        var list = Array(configs.prefix(n))
        while list.count < n { list.append(Self.offConfig) }
        var bits: Int32 = 0
        for c in list {
            if c.trigger >= 0 && c.trigger < Int32(Self.trackCount) {
                bits |= Int32(1) << c.trigger
            }
            for t in 0..<Self.trackCount where c.hasStepMask(track: t) {
                bits |= Int32(1) << Int32(t)
            }
        }
        let mask = bits
        let configs = list
        setupLock.withLock {
            envelopes = configs
            for i in 0..<n { envStaging[i] = configs[i] }
            gdsp_publish_envelopes(handle, envStaging)
            gdsp_atomic_store(triggerMask, mask)
        }
    }

    /// Stop every voice and envelope and drop deferred triggers (transport
    /// start; also restarts the per-hit seed counters). Only while the
    /// audio callback is not running.
    func reset() {
        gdsp_reset(handle)
        eventCount = 0
        deferredCount = 0
        blockEventCount = 0
        prepared = false
    }

#if DEBUG
    // MARK: - Trigger tap (tests)

    /// Start recording queued triggers, up to `capacity` between drains.
    /// Test thread only, while the callback is not running on another one.
    func enableTriggerTap(capacity: Int) {
        tap?.deallocate()
        let cap = max(1, capacity)
        let p = UnsafeMutablePointer<GDSPEvent>.allocate(capacity: cap)
        p.initialize(repeating: GDSPEvent(), count: cap)
        tap = p
        tapCount = 0
        tapCapacity = cap
    }

    /// The triggers recorded since the last drain, in queue order (offsets
    /// relative to the start of the block that queued them). Test thread.
    func drainTriggerTap() -> [GDSPEvent] {
        guard let tap else { return [] }
        let out = Array(UnsafeBufferPointer(start: tap, count: tapCount))
        tapCount = 0
        return out
    }
#endif

    // MARK: - Audio thread

    func beginBlock() {
        eventCount = 0
    }

    /// Queue a trigger. `offset` is the sample offset from this block's
    /// start and may lie beyond the block (deferred in `render`).
    /// Dropped when the queue is full.
    func addTrigger(track: Int, offset: Int, noteIndex: Int, velocity: Float, gain: Float,
                    pan: Float, panRole: Int32, stemB: Int32) {
        guard eventCount < Self.hitCapacity else { return }
        events[eventCount] = GDSPEvent(
            type: Int32(GDSP_EVENT_TRIGGER), track: Int32(clamping: track),
            offset: Int32(clamping: offset), noteIndex: Int32(clamping: noteIndex),
            velocity: velocity, gain: gain, pan: pan, panRole: panRole, stemB: stemB)
#if DEBUG
        if let tap, tapCount < tapCapacity {
            tap[tapCount] = events[eventCount]
            tapCount += 1
        }
#endif
        eventCount += 1
    }

    /// Queue a choke of every voice on `track`: each fades over
    /// `kChokeFade` samples from sample `offset` of this block (samples
    /// before it are untouched; a voice triggered later in the block fades
    /// from its own start). With `spareSameOffset`, voices triggered in
    /// this block at an offset `>= offset` are spared (same-step hits both
    /// play). `offset` may lie beyond the block (deferred in `render`, in
    /// order with triggers). The flag travels in `GDSPEvent.stemB`, unused
    /// by chokes otherwise. Dropped when the queue is full. MONO queues a
    /// self-choke (`spareSameOffset: false`) right before the track's own
    /// trigger, so it fades the track's previous voices but never the new
    /// one; it uses one `hitCapacity` slot per hit.
    func addChoke(track: Int, offset: Int, spareSameOffset: Bool) {
        guard eventCount < Self.hitCapacity else { return }
        events[eventCount] = GDSPEvent(
            type: Int32(GDSP_EVENT_CHOKE), track: Int32(clamping: track), offset: Int32(clamping: offset),
            noteIndex: -1, velocity: 0, gain: 0, pan: 0, panRole: 0, stemB: spareSameOffset ? 1 : 0)
        eventCount += 1
    }

    /// Queue the start of a master-pattern pass (A8, `GDSP_EVENT_PASS`):
    /// the pool restarts its per-hit seed counters at this point of the
    /// event list, so queue it before the pass's first step's triggers.
    /// Deferred like a trigger when `offset` lies beyond the block, so it
    /// stays in order with the triggers around it. Dropped when the queue
    /// is full.
    func addPassStart(offset: Int) {
        guard eventCount < Self.eventCapacity else { return }
        events[eventCount] = GDSPEvent(
            type: Int32(GDSP_EVENT_PASS), track: 0, offset: Int32(clamping: offset),
            noteIndex: -1, velocity: 0, gain: 0, pan: 0, panRole: 0, stemB: 0)
        eventCount += 1
    }

    /// The envelope trigger mask (bit t: track t triggers an envelope).
    /// Audio thread: an acquire load, no allocation.
    var envelopeTriggerMask: Int32 { gdsp_atomic_load(triggerMask) }

    /// Queue an envelope trigger for `track`'s hit at its step `step`
    /// (ruling 4): offset as `addTrigger`, `velocity` 0...1, `stepSamples`
    /// the step length at the hit (carried in `GDSPEvent.gain`, plan review
    /// 5); the step rides in `GDSPEvent.noteIndex` and the playing
    /// pattern `pattern` in `GDSPEvent.stemB` for selected-hit masks (R5).
    /// Not recorded by the trigger tap. Dropped when the queue is full.
    func addEnvTrigger(track: Int, step: Int, offset: Int, velocity: Float, stepSamples: Int,
                       pattern: Int) {
        guard eventCount < Self.hitCapacity else { return }
        events[eventCount] = GDSPEvent(
            type: Int32(GDSP_EVENT_ENV), track: Int32(clamping: track),
            offset: Int32(clamping: offset), noteIndex: Int32(clamping: step),
            velocity: velocity, gain: Float(stepSamples), pan: 0, panRole: 0,
            stemB: Int32(clamping: pattern))
        eventCount += 1
    }

    /// Add the envelopes' routes selected by `mask` (`GDSP_ENV_ADD_*`) as
    /// `amount x block peak` (held peak with `GDSP_ENV_ADD_HELD`) into
    /// `rows` (track t's row at `t * stride`; FX slots by `ModTarget.index`,
    /// synth slots from `synthBase`). Audio thread, after `prepareBlock`.
    @inline(__always)
    func addEnvelopeOffsets(into rows: UnsafeMutablePointer<Double>, stride: Int, synthBase: Int,
                            trackCount: Int, mask: Int32) {
        gdsp_env_add_offsets(handle, rows, Int32(clamping: stride), Int32(clamping: synthBase),
                             Int32(clamping: trackCount), mask)
    }

    /// 1 when the track filter runs per sub-block this block (an envelope
    /// routed to it is non-zero). Audio thread, after `prepareBlock`.
    func routesFilter(track: Int) -> Bool {
        gdsp_env_routes_filter(handle, Int32(clamping: track)) != 0
    }

    /// First half of a block (ruling 2): merge the due deferred events with
    /// this block's, then run the envelopes on them. `render` then plays
    /// the same list. Audio thread.
    func prepareBlock(frames: Int) {
        var count = 0

        // Deferred events that fall inside this block go first; the rest
        // move one block closer. That is time order too: groove offsets
        // lie in 0..<1 step (`Const.grooveStyles`), so every event of an
        // earlier step lands before every event of a later one. Across a
        // tempo change it holds while 0.16 * the old step length < the new
        // step length: a single publish from 40 to 300 BPM with Shuffle
        // could break it (the UI never makes that jump in one step).
        var kept = 0
        for i in 0..<deferredCount {
            var e = deferred[i]
            if e.offset < frames {
                if count < Self.capacity(for: e) {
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
            if e.offset >= frames {
                if deferredCount < Self.capacity(for: e) {
                    e.offset -= Int32(clamping: frames)
                    deferred[deferredCount] = e
                    deferredCount += 1
                }
            } else if count < Self.capacity(for: e) {
                blockEvents[count] = e
                count += 1
            }
        }
        eventCount = 0
        blockEventCount = count
#if DEBUG
        var envEvents = 0
        for i in 0..<count where blockEvents[i].type == Int32(GDSP_EVENT_ENV) { envEvents += 1 }
        debugEnvEventCount = envEvents
        var passEvents = 0
        for i in 0..<count where blockEvents[i].type == Int32(GDSP_EVENT_PASS) { passEvents += 1 }
        debugPassEventCount = passEvents
#endif
        gdsp_env_process(handle, blockEvents, Int32(count), Int32(clamping: frames))
        prepared = true
    }

    /// How many slots an event may fill: a pass marker may take the last.
    @inline(__always)
    private static func capacity(for e: GDSPEvent) -> Int {
        e.type == Int32(GDSP_EVENT_PASS) ? eventCapacity : hitCapacity
    }

    /// Render one block of every streamed voice. `ramps` is this block's
    /// mix modulation per track (copied into the preallocated C buffer).
    /// `offsetEngines` (GDSP_MAX_TRACKS entries, or nil = no modulation)
    /// tags each offset row with the engine its slots index (ruling J).
    /// Runs `prepareBlock` first unless this block was already prepared.
    func render(frames: Int, synthOffsets: UnsafePointer<Double>?, offsetStride: Int,
                offsetEngines: UnsafePointer<Int32>?, ramps mixRamps: [TrackMixRamp]) {
        if !prepared { prepareBlock(frames: frames) }
        prepared = false
        let count = blockEventCount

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
