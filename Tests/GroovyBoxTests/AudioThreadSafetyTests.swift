import Testing
import Foundation
import AVFoundation
@testable import GroovyBox
import GroovyDSP

/// A raw pointer handed to a second thread on purpose. Safe here because each
/// use of it orders the access: the memory outlives the thread (the test
/// waits on a semaphore or reads the acknowledging atomic before it frees
/// it), and the shared words are only touched through `gdsp_atomic_*` or
/// before the semaphore handshake that publishes them.
private struct SharedPointer<Pointee>: @unchecked Sendable {
    let pointer: UnsafeMutablePointer<Pointee>
    init(_ pointer: UnsafeMutablePointer<Pointee>) { self.pointer = pointer }
}

/// The live render callback must not allocate, free, lock or dispatch, and
/// must handle any frame count the system asks for (spec
/// `docs/plans/2026-10-20-audio-thread-safety-design.md`).
@Suite("Audio-thread safety")
struct AudioThreadSafetyTests {

    // MARK: - Render rig

    /// Everything `sequencerRender` needs, set up the way
    /// `SequencerEngine.start()` sets it up: scratch buffers of
    /// `GDSP_MAX_FRAMES`, the engine's master chain, and
    /// streamed setups published for every track of `pattern`.
    final class Rig {
        static let scratchFrames = Int(GDSP_MAX_FRAMES)
        /// Guard samples on each side of the output buffers.
        static let guardFrames = 64
        static let guardValue: Float = 12345.0

        var position = SequencerPosition()
        var pattern: SequencerPattern
        var needsSwap = false
        /// What `render` swaps in at a step boundary while `needsSwap`.
        var pendingPattern: SequencerPattern?
        /// Passed to `sequencerRender`; nil sums every track.
        var sumMask: [Bool]?
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        let fxChain = TrackFXChain(sampleRate: Const.sampleRate)
        var filterBank: FilterBank { fxChain.filterBank }
        let lfos: [LFO] = (0..<4).map { _ in LFO() }
        let modTable = ModOffsetTable(trackCount: Const.tracks.count)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
        let modMonitor = ModulationMonitorState()
        var trackDelays: [TrackDelay] { fxChain.delays }
        let masterBusChain: MasterBusChain
        let trackBuffers: TrackBuffers
        /// The master buffers (one lane, `masterCapacity` frames).
        let masterBuffers: TrackBuffers
        let meterState = MeterState()
        let lfoMonitor = LFOMonitorState()

        /// Output capacity (without guards).
        let capacity: Int
        let leftRaw: UnsafeMutablePointer<Float>
        let rightRaw: UnsafeMutablePointer<Float>
        var left: UnsafeMutablePointer<Float> { leftRaw + Self.guardFrames }
        var right: UnsafeMutablePointer<Float> { rightRaw + Self.guardFrames }
        let ablRaw: UnsafeMutableRawPointer
        let abl: UnsafeMutablePointer<AudioBufferList>

        /// `trackCapacity` / `masterCapacity`: the track and master
        /// buffers' frames (the scratch size unless a test shrinks them).
        init(pattern initial: SequencerPattern, capacity: Int = 8192, trackCapacity: Int = scratchFrames,
             masterCapacity: Int = scratchFrames) {
            SequencerEngine.warmAudioThreadGlobals()
            let engine = SequencerEngine()
            engine.rebuildMasterChain()
            masterBusChain = engine.masterBusChain
            pattern = initial
            let tc = Const.tracks.count
            trackBuffers = TrackBuffers(tracks: tc, capacity: trackCapacity)
            masterBuffers = TrackBuffers(tracks: 1, capacity: masterCapacity)

            self.capacity = capacity
            let total = capacity + 2 * Self.guardFrames
            leftRaw = .allocate(capacity: total)
            rightRaw = .allocate(capacity: total)
            leftRaw.initialize(repeating: Self.guardValue, count: total)
            rightRaw.initialize(repeating: Self.guardValue, count: total)
            let size = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
            ablRaw = .allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
            abl = ablRaw.bindMemory(to: AudioBufferList.self, capacity: 1)
            abl.pointee.mNumberBuffers = 2

            publisher.streaming = streaming
            publisher.publishAll(tracks: pattern.tracks, userParams: [:])
            publisher.waitUntilIdle()

            // Same as SequencerEngine.start().
            position.reset(bpm: pattern.bpm)
            pattern.preparePublished(stepSamples: position.stepSamples)
            position.armForStart()
            streaming.reset()
            setFrames(capacity)
            // `render` copies `pendingPattern ?? pattern`; the first copy in
            // the process instantiates Optional<SequencerPattern> metadata
            // (2 mallocs), which made the first counted block fail when no
            // other test had rendered yet. A zero-frame render runs that
            // call site once and renders nothing.
            render(frames: 0)
        }

        deinit {
            leftRaw.deallocate(); rightRaw.deallocate(); ablRaw.deallocate()
        }

        /// Point the buffer list at the first `frames` output samples (the
        /// guards stay where they are).
        func setFrames(_ frames: Int) {
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let bytes = UInt32(frames * MemoryLayout<Float>.size)
            bufs[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(left))
            bufs[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(right))
        }

        /// One callback of `frames` samples into the output buffers. Does
        /// nothing but call `sequencerRender` (the counted region).
        func render(frames: Int) {
            sequencerRender(
                buffer: abl, frameCount: frames,
                position: &position, pattern: &pattern,
                pendingPattern: pendingPattern ?? pattern, needsSwap: &needsSwap,
                streaming: streaming,
                fxChain: fxChain, lfos: lfos, modTable: modTable,
                mixRamps: &mixRamps, modMonitor: modMonitor,
                masterBusChain: masterBusChain,
                trackBuffers: trackBuffers,
                masterBuffers: masterBuffers,
                meterState: meterState, lfoMonitor: lfoMonitor,
                sumMask: sumMask
            )
        }

        /// Quiescent: lane `lane` (a track, or `TrackFXChain.masterLane`)
        /// adopts `s`'s controls.
        func setFX(_ lane: Int, _ s: FXState) { fxChain.adopt(lane: lane, s.controls) }

        /// Render `samples` samples in 256-frame callbacks.
        func render(samples: Int) {
            var done = 0
            while done < samples {
                let n = min(256, samples - done)
                setFrames(n)
                render(frames: n)
                done += n
            }
        }

        /// Render `span` samples as callbacks of `frames` each (the last
        /// one shorter) and return the stereo output interleaved per
        /// channel (L then R).
        func renderSpan(_ span: Int, frames: Int) -> (l: [Float], r: [Float]) {
            var l: [Float] = [], r: [Float] = []
            var done = 0
            while done < span {
                let n = min(frames, span - done)
                setFrames(n)
                render(frames: n)
                l += Array(UnsafeBufferPointer(start: left, count: n))
                r += Array(UnsafeBufferPointer(start: right, count: n))
                done += n
            }
            return (l, r)
        }

        /// True when every guard sample around both outputs is untouched.
        var guardsIntact: Bool {
            let g = Self.guardFrames
            for p in [leftRaw, rightRaw] {
                for i in 0..<g where p[i] != Self.guardValue { return false }
                for i in 0..<g where p[g + capacity + i] != Self.guardValue { return false }
            }
            return true
        }
    }

    /// The default kit with the closed and open hat both on step 0 (the
    /// closed hat chokes the open hat in the same step).
    static func hatsPattern(bpm: Double = 120) -> SequencerPattern {
        var p = SequencerPattern()
        p.setGroove("Straight")
        p.bpm = bpm
        let hihat = Const.tracks.firstIndex(of: "hihat")!
        let openhat = Const.tracks.firstIndex(of: "openhat")!
        for t in p.tracks.indices {
            for s in p.tracks[t].steps.indices { p.tracks[t].steps[s] = false }
        }
        p.tracks[hihat].steps[0] = true
        p.tracks[openhat].steps[0] = true
        return p
    }

    // MARK: - Malloc counter

    @inline(never)
    static func makeArray(_ n: Int) -> [Int] {
        [Int](repeating: 7, count: n)
    }

    @Test("the malloc counter sees Swift and C++ allocations on its own thread only")
    func mallocCounterSeesSwiftAndC() {
        gdsp_malloc_counter_begin()
        let a = Self.makeArray(100)
        let swiftCount = gdsp_malloc_counter_end()
        #expect(a.count == 100)
        #expect(swiftCount >= 1, "an Array allocation must be counted, got \(swiftCount)")

        gdsp_malloc_counter_begin()
        let r = gdsp_debug_allocate_for_test(64)
        let cxxCount = gdsp_malloc_counter_end()
        #expect(r == 1)
        // operator new -> malloc and operator delete -> free.
        #expect(cxxCount >= 2, "a C++ new/delete pair must be counted, got \(cxxCount)")

        // Another thread allocates while this one counts: not counted here.
        let go = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let otherCount = UnsafeMutablePointer<Int64>.allocate(capacity: 1)
        defer { otherCount.deallocate() }
        otherCount.pointee = -1
        let sharedCount = SharedPointer(otherCount)
        let thread = Thread {
            go.wait()
            gdsp_malloc_counter_begin()
            let b = Self.makeArray(1000)
            _ = gdsp_debug_allocate_for_test(32)
            let n = gdsp_malloc_counter_end()
            sharedCount.pointer.pointee = n + Int64(b.count - 1000)
            done.signal()
        }
        thread.start()
        gdsp_malloc_counter_begin()
        go.signal()
        done.wait()
        let mine = gdsp_malloc_counter_end()
        #expect(otherCount.pointee >= 3, "the other thread counts its own allocations")
        #expect(mine == 0, "another thread's allocations must not count here, got \(mine)")
    }

    // MARK: - LFO warm-up list

    /// `warmAudioThreadGlobals` reads every observed `LFO` property once
    /// (`lfoWarmReads`); a property it missed would allocate its key path
    /// on the first block. The `@Observable` macro stores each observed
    /// property as `_name`, next to `_$observationRegistrar`.
    @Test("the LFO warm-up list names every observed LFO property")
    func lfoWarmListMatchesObservedProperties() {
        let observed = Set(Mirror(reflecting: LFO()).children.compactMap { child -> String? in
            guard let label = child.label, label.hasPrefix("_"),
                  label != "_$observationRegistrar" else { return nil }
            return String(label.dropFirst())
        })
        #expect(!observed.isEmpty)
        #expect(observed == Set(SequencerEngine.lfoWarmReads.map(\.name)))
    }

    // MARK: - First step

    @Test("the first block of playback, with a hat choke, does not allocate")
    func firstStepNoAlloc() {
        let rig = Rig(pattern: Self.hatsPattern())
        rig.setFrames(512)
        gdsp_malloc_counter_begin()
        rig.render(frames: 512)
        let first = gdsp_malloc_counter_end()
        #expect(first == 0, "first block allocated \(first) times")
        #expect(rig.position.step == 0)

        // And two bars of further blocks (each step boundary, the choke on
        // the next bar's step 0).
        // The callback plays the bank: prepare the edit outside the counted
        // region (the by-value render would otherwise re-prepare it there).
        let kick = Const.tracks.firstIndex(of: "kick")!
        rig.pattern.tracks[kick].steps[4] = true
        rig.pattern.preparePublished(stepSamples: rig.position.stepSamples)
        rig.streaming.enableTriggerTap(capacity: 256)
        gdsp_malloc_counter_begin()
        for _ in 0..<(2 * 16 * 5513 / 512 + 1) { rig.render(frames: 512) }
        let more = gdsp_malloc_counter_end()
        #expect(more == 0, "steady blocks allocated \(more) times")
        #expect(rig.streaming.drainTriggerTap().contains { Int($0.track) == kick },
                "the kick added on step 4 plays")
        let peak = (0..<512).map { abs(rig.left[$0]) }.max() ?? 0
        #expect(peak.isFinite)
    }

    @Test("a queued pattern switch neither allocates nor frees on the render thread")
    func noAllocationsAcrossPatternSwitch() {
        let rig = EngineRig { pv in
            pv.setStep(track: Self.kick, step: 0, active: true)
            pv.setStep(track: "hihat", step: 2, active: true)
        }
        let engine = rig.engine
        let S = rig.stepSamples
        do {
            var r = engine.patternView.patternRhythm(1)
            let snare = Const.tracks.firstIndex(of: "snare")!
            for t in r.tracks.indices { r.tracks[t].length = 12 }
            r.tracks[snare].steps[0] = true
            r.tracks[snare].steps[5] = true
            engine.patternView.setPatternRhythm(r, at: 1)
        }
        rig.render(samples: 256)                  // first block outside the count
        engine.patternView.queuePattern(1)
        engine.streaming.enableTriggerTap(capacity: 256)
        gdsp_malloc_counter_begin()
        rig.render(samples: 30 * S)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "the switch allocated or freed \(n) times")
        let snare = Int32(Const.tracks.firstIndex(of: "snare")!)
        #expect(engine.streaming.drainTriggerTap().contains { $0.track == snare })
        engine.pollAudioThread()
        #expect(engine.playingPattern == 1)
    }

    @Test("a play-now adoption (load while playing) neither allocates nor frees")
    func noAllocationsAcrossPlayNow() {
        let rig = EngineRig { pv in
            pv.setStep(track: Self.kick, step: 0, active: true)
        }
        let engine = rig.engine
        let S = rig.stepSamples
        let snare = Const.tracks.firstIndex(of: "snare")!
        do {
            var r = engine.patternView.patternRhythm(2)
            for s in 0..<16 { r.tracks[snare].steps[s] = true }
            engine.patternView.setPatternRhythm(r, at: 2)
        }
        rig.render(samples: S + 256)              // first blocks outside the count
        engine.patternView.playNow(2)
        engine.streaming.enableTriggerTap(capacity: 256)
        gdsp_malloc_counter_begin()
        rig.render(samples: 4 * S)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "the play-now adoption allocated or freed \(n) times")
        #expect(engine.streaming.drainTriggerTap().contains { $0.track == Int32(snare) })
        engine.pollAudioThread()
        #expect(engine.playingPattern == 2)
    }

    @Test("song row changes, a loop to row 00 and the song end neither allocate nor free")
    func noAllocationsAcrossSongRowChangesAndEnd() {
        let rig = EngineRig { pv in
            pv.bpm = 180
            pv.setStep(track: Self.kick, step: 0, active: true)
        }
        let engine = rig.engine
        let pv = engine.patternView
        let snare = Const.tracks.firstIndex(of: "snare")!
        let hat = Const.tracks.firstIndex(of: "hihat")!
        for (i, t) in [(1, snare), (2, hat)] {
            var r = pv.patternRhythm(i)
            for k in r.tracks.indices { r.tracks[k].length = 4 + i }
            r.tracks[t].steps[0] = true
            r.tracks[t].steps[2] = true
            pv.setPatternRhythm(r, at: i)
        }
        let S = rig.stepSamples
        let rows = [SongRow(id: 1, pattern: 1, repeats: 2, muteMask: 0),
                    SongRow(id: 2, pattern: 2, repeats: 1, muteMask: 1 << snare),
                    SongRow(id: 3, pattern: 1, repeats: 1, muteMask: 1 << hat)]
        let total = 2 * 5 + 6 + 5
        for loop in [true, false] {
            pv.setSongForTesting(Song(rows: rows, loop: loop), mode: true)
            engine.prepareTransport(limiterCeiling: nil)
            rig.render(samples: 256)              // first block outside the count
            engine.streaming.enableTriggerTap(capacity: 512)
            gdsp_malloc_counter_begin()
            rig.render(samples: (total + 8) * S)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "loop \(loop): the song allocated or freed \(n) times")
            let tracks = Set(engine.streaming.drainTriggerTap().map { Int($0.track) })
            #expect(tracks.contains(snare) && tracks.contains(hat))
            #expect(engine.positionForTesting.songEnded == !loop)
        }
    }

    @Test("a start mid-song (synced LFOs primed, filters primed) neither allocates nor frees, first block included")
    func noAllocationsStartingMidSong() {
        let rig = EngineRig { pv in
            pv.bpm = 180
            pv.setStep(track: Self.kick, step: 0, active: true)
            for t in Const.tracks {
                var ui = pv.trackFX(t)
                ui.filterOn = true
                ui.filterFreq = 900
                pv.setTrackFX(t, ui)
            }
        }
        let engine = rig.engine
        let pv = engine.patternView
        engine.applyAllTrackFX()
        let snare = Const.tracks.firstIndex(of: "snare")!
        var r = pv.patternRhythm(1)
        r.tracks[snare].steps[0] = true
        r.tracks[snare].steps[3] = true
        pv.setPatternRhythm(r, at: 1)
        let shapes: [LFOShape] = [.sampleHold, .square, .sine, .saw]
        for (i, lfo) in engine.lfos.enumerated() {
            lfo.batch {
                lfo.enabled = true
                lfo.shape = shapes[i]
                lfo.rateMode = .sync
                lfo.division = .quarter
                lfo.phaseOffset = 0.25 * Double(i)
                lfo.bindings = [
                    LFOBinding(target: LFOTarget(trackIndex: i, kind: .filterFreq), amount: 0.5),
                    LFOBinding(target: LFOTarget(trackIndex: (i + 1) % Const.tracks.count, kind: .gain), amount: 0.3),
                    LFOBinding(target: LFOTarget(trackIndex: (i + 2) % Const.tracks.count, kind: .pan), amount: 0.3),
                ]
            }
        }
        let rows = [SongRow(id: 1, pattern: 0, repeats: 2, muteMask: 0),
                    SongRow(id: 2, pattern: 1, repeats: 3, muteMask: 0),
                    SongRow(id: 3, pattern: 0, repeats: 1, muteMask: 0)]
        pv.setSongForTesting(Song(rows: rows, loop: true), mode: true)
        pv.selectSongRow(2)
        engine.prepareTransport(limiterCeiling: nil)
        #expect(engine.positionForTesting.gridSteps(afterFrames: 0) == 32)
        let S = rig.stepSamples
        engine.streaming.enableTriggerTap(capacity: 512)
        gdsp_malloc_counter_begin()
        rig.render(samples: 4 * 16 * S, frames: 512)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "the mid-song start allocated or freed \(n) times")
        let tracks = Set(engine.streaming.drainTriggerTap().map { Int($0.track) })
        #expect(tracks.contains(snare) && tracks.contains(0))
    }

    // MARK: - Choke group

    @Test("a closed-hat trigger fades a ringing open hat in the default group")
    func chokeFromDefaultGroup() throws {
        let hihat = Const.tracks.firstIndex(of: "hihat")!
        let openhat = Const.tracks.firstIndex(of: "openhat")!
        var p = Self.hatsPattern()
        p.tracks[hihat].steps[0] = false
        p.tracks[hihat].steps[1] = true
        #expect(p.tracks[hihat].chokeGroup == 1 && p.tracks[openhat].chokeGroup == 1)

        func openHatLevels(groups: Bool) -> [Float] {
            var q = p
            if !groups { for t in q.tracks.indices { q.tracks[t].chokeGroup = 0 } }
            let rig = Rig(pattern: q)
            rig.setFrames(1024)
            var out: [Float] = []
            for _ in 0..<12 {
                rig.render(frames: 1024)
                let l = UnsafeBufferPointer(start: rig.streaming.output(track: openhat, channel: 0), count: 1024)
                let r = UnsafeBufferPointer(start: rig.streaming.output(track: openhat, channel: 1), count: 1024)
                out += zip(l, r).map { abs($0) + abs($1) }
            }
            return out
        }
        let choked = openHatLevels(groups: true)
        let free = openHatLevels(groups: false)

        // Step 1 lands at the step length (120 BPM, straight); the fade
        // starts on that sample.
        let hit = SequencerPosition.stepSamples(bpm: 120)
        #expect(choked[(hit - 8)..<hit].allSatisfy { $0 > 0 },
                "the open hat rings up to the closed hat's hit")
        #expect(choked[hit..<(hit + 90)].allSatisfy { $0 > 0 },
                "the choke fades the open hat, not cuts it")
        #expect(choked[(hit + 180)...].allSatisfy { $0 == 0 },
                "open hat silent 180 samples after the hit")
        // Without the group the open hat keeps ringing.
        #expect(free[(hit + 180)..<(hit + 1024)].contains { $0 > 1e-4 })
        #expect(Array(free[0..<hit]) == Array(choked[0..<hit]))
    }

    @Test("a whole kit in one choke group, two steps in one 4096-frame block: every hit sounds, no allocation")
    func wholeKitGroupFitsEventQueue() {
        // 300 BPM: 2205-sample steps, so steps 0 and 1 both start in the
        // first 4096 frames. Six tracks in one group, each queueing five
        // chokes and a trigger per step: 72 events in the block.
        var p = SequencerPattern()
        p.setGroove("Straight")
        p.bpm = 300
        p.chokeLowerWins = false
        for t in p.tracks.indices {
            p.tracks[t].chokeGroup = 1
            for s in p.tracks[t].steps.indices { p.tracks[t].steps[s] = true }
        }
        let rig = Rig(pattern: p, capacity: 4096)
        rig.setFrames(4096)
        gdsp_malloc_counter_begin()
        rig.render(frames: 4096)
        let allocs = gdsp_malloc_counter_end()
        #expect(allocs == 0, "the block allocated \(allocs) times")

        let second = SequencerPosition.stepSamples(bpm: 300)
        #expect(second < 4096 && 2 * second >= 4096, "two step boundaries in the block")
        // Measured after the step-0 voices' choke fade (180 samples), so
        // only the step-1 hit can sound there.
        for t in p.tracks.indices {
            var energy = 0.0
            for c in 0..<2 {
                let out = UnsafeBufferPointer(start: rig.streaming.output(track: t, channel: c), count: 4096)
                for i in (second + 180)..<4096 { energy += Double(out[i]) * Double(out[i]) }
            }
            #expect(energy > 1e-6, "\(p.tracks[t].name)'s step-1 hit must sound, energy \(energy)")
        }
    }

    // MARK: - Large blocks

    /// A busy pattern: every track on several steps, so voices, FX, the
    /// choke and the master chain all run across the span.
    static func busyPattern(bpm: Double) -> SequencerPattern {
        var p = SequencerPattern()
        p.setGroove("Straight")
        p.bpm = bpm
        for t in p.tracks.indices {
            for s in p.tracks[t].steps.indices { p.tracks[t].steps[s] = (s + t) % 3 == 0 }
        }
        return p
    }

    @Test("4096- and 5000-frame callbacks are finite, stay in bounds, and match smaller calls",
          arguments: [4096, 5000])
    func largeFirstBlock(frames: Int) {
        // 147 BPM: 4500-sample steps, so a step boundary falls inside the
        // second 4096-frame chunk of a 5000-frame callback.
        let span = 3 * frames
        let big = Rig(pattern: Self.busyPattern(bpm: 147))
        let bigOut = big.renderSpan(span, frames: frames)
        #expect(big.guardsIntact, "a write past the output buffers")
        #expect(bigOut.l.allSatisfy(\.isFinite) && bigOut.r.allSatisfy(\.isFinite))
        #expect((bigOut.l.map(abs).max() ?? 0) > 1e-3, "the span must sound")

        // The callback's own chunking: 4096-frame chunks.
        let chunked = Rig(pattern: Self.busyPattern(bpm: 147))
        var l: [Float] = [], r: [Float] = []
        for _ in 0..<3 {
            let o = chunked.renderSpan(frames, frames: Int(GDSP_MAX_FRAMES))
            l += o.l; r += o.r
        }
        #expect(l == bigOut.l && r == bigOut.r, "bit for bit against 4096-frame chunks")

        // 512-frame calls: equal while no per-block parameter ramp differs.
        let small = Rig(pattern: Self.busyPattern(bpm: 147))
        let smallOut = small.renderSpan(span, frames: 512)
        let maxDiff = zip(smallOut.l, bigOut.l).map { abs($0 - $1) }.max() ?? 0
        #expect(maxDiff == 0, "512-frame calls differ by \(maxDiff)")
    }

    // MARK: - Pattern hand-off and step indicator (engine render path)

    /// A `SequencerEngine` driven the way the audio device drives it: the
    /// real `renderBlock` callback body on the calling (render) thread,
    /// after `prepareTransport`, with streamed setups published for every
    /// track. The UI side (edits, `pollAudioThread`) runs on whichever
    /// thread a test gives that role.
    final class EngineRig {
        let engine: SequencerEngine
        let left: UnsafeMutablePointer<Float>
        let right: UnsafeMutablePointer<Float>
        let ablRaw: UnsafeMutableRawPointer
        let abl: UnsafeMutablePointer<AudioBufferList>
        static let maxFrames = Int(GDSP_MAX_FRAMES)
        /// Output capacity: room for a callback larger than the scratch
        /// buffers (`renderBlock` renders it in chunks).
        static let bufferFrames = 2 * maxFrames

        init(_ configure: (PatternView) -> Void = { _ in }) {
            SequencerEngine.warmAudioThreadGlobals()
            engine = SequencerEngine()
            configure(engine.patternView)
            engine.patternView.fillMissingDefaultsFromEngines()
            let publisher = engine.attachSetupPublisher()
            publisher.publishAll(tracks: engine.patternView.pending.tracks,
                                 userParams: engine.patternView.params)
            publisher.waitUntilIdle()
            left = .allocate(capacity: Self.bufferFrames)
            right = .allocate(capacity: Self.bufferFrames)
            let size = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
            ablRaw = .allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
            abl = ablRaw.bindMemory(to: AudioBufferList.self, capacity: 1)
            abl.pointee.mNumberBuffers = 2
            engine.prepareTransport(limiterCeiling: nil)
        }

        deinit {
            left.deallocate(); right.deallocate(); ablRaw.deallocate()
        }

        /// One callback of `frames` samples (the counted region).
        func render(frames: Int) {
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let bytes = UInt32(frames * MemoryLayout<Float>.size)
            bufs[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(left))
            bufs[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(right))
            engine.renderBlock(abl, frameCount: frames)
        }

        /// Render `samples` samples in callbacks of `frames`.
        func render(samples: Int, frames: Int = 256) {
            var done = 0
            while done < samples {
                let n = min(frames, samples - done)
                render(frames: n)
                done += n
            }
        }

        /// Samples per step at the playing pattern's tempo.
        var stepSamples: Int { SequencerPosition.stepSamples(bpm: engine.renderedPatternForTesting.bpm) }
    }

    /// Everything about a pattern the audio thread plays, as one
    /// comparable value.
    static func signature(_ p: SequencerPattern) -> [String] {
        ["bpm \(p.bpm) lengths \(p.tracks.map(\.length)) \(p.tracks.map(\.resetAtMaster)) groove \(p.groove) \(p.grooveOffsets)"]
            + p.tracks.map {
                "\($0.name) \($0.engine.name) \($0.steps) \($0.velocities) \($0.notes) "
                    + "g\($0.gain) m\($0.muted) s\($0.soloed) p\($0.pan) "
                    + "sp\($0.panSpread) d\($0.timbreDrift) \(String(describing: $0.stemA)) "
                    + "\(String(describing: $0.stemB))"
            }
    }

    static let kick = "kick"
    static let kickIndex = Const.tracks.firstIndex(of: "kick")!

    @Test("a pattern swap neither allocates nor frees on the render thread")
    func swapNoAllocNoFree() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let S = rig.stepSamples
        rig.render(samples: S + 300)   // steps 0 and 1 have started

        for round in 0..<4 {
            // UI side: an edit (published at once, no poll).
            rig.engine.patternView.setStep(track: Self.kick, step: 4 + round, active: true)
            let want = Self.signature(rig.engine.patternView.pending)

            gdsp_malloc_counter_begin()
            rig.render(samples: S)          // crosses one step boundary
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "round \(round): the swap block allocated or freed \(n) times")
            #expect(Self.signature(rig.engine.renderedPatternForTesting) == want,
                    "round \(round): the edit was not swapped in")
        }
    }

    @Test("choking blocks through the live renderBlock do not allocate", arguments: [false, true])
    func chokeBlocksNoAlloc(lowerWins: Bool) {
        // Hats in the default group 1, KICK and SNARE in group 2: ringing
        // and same-step chokes in both groups, through the PatternHandoff
        // path and the live render callback.
        let rig = EngineRig { pv in
            pv.clearAll()
            pv.setGroove("Straight")
            pv.setChokeGroup(2, for: "kick")
            pv.setChokeGroup(2, for: "snare")
            pv.setChokeLowerWins(lowerWins)
            for (track, steps) in ["hihat": [0, 2, 4, 6], "openhat": [0, 1, 4, 5],
                                   "kick": [0, 4], "snare": [2, 4]] {
                for s in steps { pv.setStep(track: track, step: s, active: true) }
            }
        }
        #expect(rig.engine.patternView.pending.tracks[Const.tracks.firstIndex(of: "hihat")!].chokeGroup == 1)
        let S = rig.stepSamples
        gdsp_malloc_counter_begin()
        rig.render(samples: 8 * S, frames: 512)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "choking blocks allocated or freed \(n) times")
        let peak = (0..<512).map { abs(rig.left[$0]) }.max() ?? 0
        #expect(peak.isFinite)
    }

    @Test("MONO self-chokes through the live renderBlock do not allocate")
    func monoBlocksNoAlloc() {
        // The chokeBlocksNoAlloc rig with MONO on for four tracks: every
        // hit on them queues a self-choke before its trigger.
        let rig = EngineRig { pv in
            pv.clearAll()
            pv.setGroove("Straight")
            pv.setChokeGroup(2, for: "kick")
            pv.setChokeGroup(2, for: "snare")
            for (track, steps) in ["hihat": [0, 2, 4, 6], "openhat": [0, 1, 4, 5],
                                   "kick": [0, 4], "snare": [2, 4], "bass": [0, 1, 2, 3]] {
                for s in steps { pv.setStep(track: track, step: s, active: true) }
            }
            for track in ["hihat", "openhat", "kick", "bass"] { pv.setMono(true, for: track) }
        }
        #expect(rig.engine.patternView.isMono("openhat"))
        let S = rig.stepSamples
        gdsp_malloc_counter_begin()
        rig.render(samples: 8 * S, frames: 512)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "MONO blocks allocated or freed \(n) times")
        let peak = (0..<512).map { abs(rig.left[$0]) }.max() ?? 0
        #expect(peak.isFinite)
    }

    @Test("four envelopes bound to Sound, filter, level and delay targets render without allocating")
    @MainActor
    func envelopesBoundAndTriggeringNoAlloc() throws {
        let rig = EngineRig { pv in
            pv.clearAll()
            pv.setGroove("Shuffle")
            for t in Const.tracks {
                for s in 0..<16 { pv.setStep(track: t, step: s, active: true) }
                var ui = pv.trackFX(t)
                ui.filterOn = true
                ui.filterFreq = 800
                ui.delayType = 1
                pv.setTrackFX(t, ui)
            }
        }
        let engine = rig.engine
        engine.applyAllTrackFX()
        let n = Const.tracks.count
        let triggers = ["kick", "snare", "hihat", "bass"].map { Const.tracks.firstIndex(of: $0)! }
        TriggerEnvelope.batch(engine.envelopes) {
            for (e, env) in engine.envelopes.enumerated() {
                let synthTrack = (triggers[e] + 1) % n
                let synth = engine.patternView.pending.tracks[synthTrack].engine
                let keys = StreamedEngines.targetKeys(for: synth) ?? []
                let key = keys.first { $0.hasSuffix("_tune") } ?? keys.first ?? "ks_tune"
                env.trigger = triggers[e]
                env.attackMs = Double(e) * 2
                env.decayMs = 60
                env.gateSteps = 2
                env.bindings = [
                    LFOBinding(target: LFOTarget(trackIndex: synthTrack, kind: .synth, param: key), amount: 0.4),
                    LFOBinding(target: LFOTarget(trackIndex: (triggers[e] + 2) % n, kind: .filterFreq), amount: 0.5),
                    LFOBinding(target: LFOTarget(trackIndex: (triggers[e] + 3) % n, kind: .gain), amount: -0.3),
                    LFOBinding(target: LFOTarget(trackIndex: (triggers[e] + 4) % n, kind: .dlMix), amount: 0.3),
                ]
            }
            engine.resolveSynthSlots()
        }
        #expect(engine.streaming.lastEnvelopes.allSatisfy { $0.routeCount == 4 })
        var peaks: Float = 0
        for block in 0..<64 {
            // UI side, between blocks: an edit republishes the bank.
            if block % 3 == 0 {
                engine.envelopes[block % 4].decayMs = 40 + Double(block)
            }
            if block % 8 == 4 {
                engine.envelopes[1].bindings[1].amount = block % 16 == 4 ? -0.5 : 0.5
            }
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let allocs = gdsp_malloc_counter_end()
            #expect(allocs == 0, "block \(block): \(allocs) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite && rig.right[$0].isFinite }, "block \(block)")
            for e in 0..<4 { peaks = max(peaks, gdsp_env_block_peak(engine.streaming.handle, Int32(e))) }
            if block % 8 == 7 {
                // The per-sample paths actually ran.
                #expect(peaks > 0, "envelopes fired")
            }
        }
        #expect((0..<256).contains { rig.left[$0] != 0 }, "the render is audible")
    }

    @Test("selected-hit envelopes render without allocating")
    @MainActor
    func selectedHitEnvelopesNoAlloc() throws {
        let rig = EngineRig { pv in
            pv.clearAll()
            pv.setGroove("Shuffle")
            for t in Const.tracks {
                for s in 0..<16 { pv.setStep(track: t, step: s, active: true) }
                var ui = pv.trackFX(t)
                ui.filterOn = true
                ui.filterFreq = 800
                ui.delayType = 1
                pv.setTrackFX(t, ui)
            }
            pv.setMuted(track: "hihat", muted: true)
        }
        let engine = rig.engine
        engine.applyAllTrackFX()
        let n = Const.tracks.count
        let triggers = ["kick", "snare", "hihat", "bass"].map { Const.tracks.firstIndex(of: $0)! }
        let snare = Const.tracks.firstIndex(of: "snare")!, hihat = Const.tracks.firstIndex(of: "hihat")!
        TriggerEnvelope.batch(engine.envelopes) {
            for (e, env) in engine.envelopes.enumerated() {
                let synthTrack = (triggers[e] + 1) % n
                let synth = engine.patternView.pending.tracks[synthTrack].engine
                let keys = StreamedEngines.targetKeys(for: synth) ?? []
                let key = keys.first { $0.hasSuffix("_tune") } ?? keys.first ?? "ks_tune"
                env.trigger = triggers[e]
                env.attackMs = Double(e) * 2
                env.decayMs = 60
                env.gateSteps = 2
                env.bindings = [
                    LFOBinding(target: LFOTarget(trackIndex: synthTrack, kind: .synth, param: key), amount: 0.4),
                    LFOBinding(target: LFOTarget(trackIndex: (triggers[e] + 2) % n, kind: .filterFreq), amount: 0.5),
                    LFOBinding(target: LFOTarget(trackIndex: (triggers[e] + 3) % n, kind: .gain), amount: -0.3),
                    LFOBinding(target: LFOTarget(trackIndex: (triggers[e] + 4) % n, kind: .dlMix), amount: 0.3),
                ]
            }
            // ENV 3: selected hits on two tracks (one muted), odd steps grooved.
            engine.envelopes[2].selectedHits = [EnvelopeHit(track: snare, step: 1), EnvelopeHit(track: snare, step: 6),
                                                EnvelopeHit(track: hihat, step: 3), EnvelopeHit(track: hihat, step: 8),
                                                EnvelopeHit(track: hihat, step: 13)]
            engine.envelopes[2].source = .selectedHits
            engine.resolveSynthSlots()
        }
        #expect(engine.streaming.lastEnvelopes[2].trigger == -1)
        #expect(engine.streaming.lastEnvelopes[2].hasTrigger)
        var peaks = [Float](repeating: 0, count: 4)
        for block in 0..<64 {
            if block % 3 == 0 {
                engine.envelopes[block % 4].decayMs = 40 + Double(block)
            }
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let allocs = gdsp_malloc_counter_end()
            #expect(allocs == 0, "block \(block): \(allocs) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite && rig.right[$0].isFinite }, "block \(block)")
            for e in 0..<4 { peaks[e] = max(peaks[e], gdsp_env_block_peak(engine.streaming.handle, Int32(e))) }
        }
        #expect(peaks.allSatisfy { $0 > 0 }, "every envelope fired, the selected-hit one too: \(peaks)")
        #expect((0..<256).contains { rig.left[$0] != 0 }, "the render is audible")
    }

    @Test("bypassing and un-bypassing a track with delay and reverb does not allocate")
    @MainActor
    func bypassToggleNoAlloc() {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 4) { pv.setStep(track: Self.kick, step: s, active: true) }
            var ui = pv.trackFX(Self.kick)
            ui.filterOn = true
            ui.delayType = 1
            ui.reverbType = 1
            pv.setTrackFX(Self.kick, ui)
        }
        let engine = rig.engine
        engine.applyAllTrackFX()
        rig.render(samples: 2 * rig.stepSamples)

        // Bypass, un-bypass, bypass: each count covers a ramp and a settled
        // (closed or open) stretch.
        for (round, bypass) in [true, false, true].enumerated() {
            engine.setFXBypassed(bypass, scope: .track(Self.kick))
            gdsp_malloc_counter_begin()
            rig.render(samples: rig.stepSamples)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "round \(round) (bypass \(bypass)): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "round \(round)")
        }

        // Closed, then toggled between every block so a ramp runs on most.
        for block in 0..<24 {
            if block % 2 == 0 { engine.setFXBypassed(block % 4 == 0, scope: .track(Self.kick)) }
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "toggling block \(block): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "toggling block \(block)")
        }
    }

    // MARK: - FX controls hand-off

    @Test("FX controls changed between every block do not allocate or free")
    func fxControlsChangeEveryBlockNoAlloc() {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 2) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        var fx = engine.patternView.trackFX(Self.kick).toFXState()
        fx.filterOn = true
        fx.crushOn = true
        fx.stutterOn = true
        engine.setTrackFX(index: Self.kickIndex, state: fx)
        var master = engine.patternView.trackFX(PatternView.masterFXKey).toFXState()
        master.filterOn = true
        engine.setMasterFX(state: master)
        rig.render(samples: rig.stepSamples)

        for block in 0..<64 {
            // UI side, outside the counted region.
            fx.filterFreq = block % 2 == 0 ? 400 : 2500
            fx.crushBits = 4 + block % 8
            fx.stutterLen = 1 + block % 4
            engine.setTrackFX(index: Self.kickIndex, state: fx)
            master.filterFreq = block % 2 == 0 ? 8000 : 3000
            engine.setMasterFX(state: master)
            // Published, not yet adopted by the audio side.
            #expect(engine.testTrackFXStates[Self.kickIndex].controls == fx.controls)
            #expect(engine.testTrackFXStatesAudio[Self.kickIndex].controls != fx.controls,
                    "block \(block): the audio side changed before a render")
            #expect(engine.testMasterFXStateAudio.filterFreq != master.filterFreq,
                    "block \(block): the master audio side changed before a render")

            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "block \(block)")
            #expect(engine.testTrackFXStatesAudio[Self.kickIndex].controls == fx.controls,
                    "block \(block): the track controls were not adopted")
            #expect(engine.testMasterFXStateAudio.controls == master.controls,
                    "block \(block): the master controls were not adopted")
        }
    }

    @Test("a stutter length published through the hand-off restarts the capture on the audio thread")
    func stutterLengthChangeRecaptures() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        var fx = engine.patternView.trackFX(Self.kick).toFXState()
        fx.stutterOn = true
        fx.stutterLen = 2
        engine.setTrackFX(index: Self.kickIndex, state: fx)
        let S = rig.stepSamples
        rig.render(samples: 2 * S + 512)
        func audio() -> (captured: Bool, count: Int, len: Int) {
            let s = engine.testTrackFXStatesAudio[Self.kickIndex]
            return (s.stutterCaptured, s.stutterCaptureCount, s.stutterLen)
        }
        #expect(audio().captured, "the 2-step stutter should be captured by now")

        fx.stutterLen = 4
        engine.setTrackFX(index: Self.kickIndex, state: fx)
        #expect(engine.testTrackFXStates[Self.kickIndex].stutterLen == 4)
        let before = audio()
        #expect(before.len == 2 && before.captured,
                "the audio side must not see the new length before a render")
        rig.render(frames: 256)
        let after = audio()
        #expect(after.len == 4)
        #expect(after.captured == false, "the length change must restart the capture")
        #expect(after.count <= 256 && after.count < S * 4)
    }

    @Test("FX controls set while stopped play from the first block")
    func controlsSetWhileStoppedPlayFromFirstBlock() {
        let rig = EngineRig()
        let engine = rig.engine
        var fx = engine.patternView.trackFX(Self.kick).toFXState()
        fx.filterOn = true
        fx.filterType = 0
        fx.filterFreq = 200
        engine.setTrackFX(index: Self.kickIndex, state: fx)
        var master = engine.patternView.trackFX(PatternView.masterFXKey).toFXState()
        master.crushOn = true
        master.crushBits = 6
        engine.setMasterFX(state: master)
        // Published (the UI view) but not yet on the audio side.
        #expect(engine.testTrackFXStates[Self.kickIndex].filterFreq == 200)
        #expect(engine.testMasterFXState.crushOn && engine.testMasterFXState.crushBits == 6)
        let pre = engine.testTrackFXStatesAudio[Self.kickIndex]
        #expect(!pre.filterOn && pre.filterFreq != 200)
        #expect(!engine.testMasterFXStateAudio.crushOn && engine.testMasterFXStateAudio.crushBits != 6)

        rig.render(frames: 256)
        let s = engine.testTrackFXStatesAudio[Self.kickIndex]
        #expect(s.filterOn)
        #expect(s.filterType == 0)
        #expect(s.filterFreq == 200)
        let m = engine.testMasterFXStateAudio
        #expect(m.crushOn && m.crushBits == 6)
    }

    // MARK: - LFO config hand-off

    static func kickBinding(_ kind: ModTarget, amount: Double = 0.5) -> LFOBinding {
        LFOBinding(target: LFOTarget(trackIndex: kickIndex, kind: kind), amount: amount)
    }

    @Test("LFO bindings and config changed between every block do not allocate or free")
    func bindingsSwapDuringRenderNoAllocNoFree() {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 2) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        let lfo = engine.lfos[0]
        lfo.enabled = true
        lfo.bindings = [Self.kickBinding(.gain)]
        rig.render(samples: rig.stepSamples)

        let kinds: [ModTarget] = [.gain, .filterFreq, .pan, .crushBits]
        let shapes = LFOShape.allCases
        var adopted = lfo.runtime.current.pointee
        var changes = 0
        for block in 0..<64 {
            // UI side, outside the counted region.
            switch block % 6 {
            case 0:
                let n = 1 + block % 4
                lfo.bindings = (0..<n).map { Self.kickBinding(kinds[$0], amount: 0.1 * Double($0 + 1)) }
            case 1: lfo.bindings[0].amount = block % 2 == 0 ? 0.3 : -0.4
            case 2: lfo.rateHz = 0.5 + Double(block % 7)
            case 3: lfo.shape = shapes[block % shapes.count]
            // A new S&H seed: its adoption (reseed and first draw) is counted.
            case 4: lfo.reseedSampleHold(UInt64(block) &+ 1)
            default: lfo.enabled.toggle()
            }
            let want = lfo.config
            #expect(lfo.runtime.latest == want, "block \(block): the write was not published")
            if want != adopted {
                changes += 1
                #expect(lfo.runtime.current.pointee == adopted,
                        "block \(block): the audio side changed before a render")
            }

            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "block \(block)")
            #expect(lfo.runtime.current.pointee == want, "block \(block): not adopted")
            adopted = want
        }
        #expect(changes >= 40, "only \(changes) blocks changed the config")
    }

    @Test("a rate set after init reaches tick")
    func lfoConfigReachesTick() {
        let lfo = LFO()
        lfo.rateHz = 2
        _ = lfo.tick(frames: 44100, sampleRate: 44100, bpm: 120)
        let whole = lfo.phase.truncatingRemainder(dividingBy: 1)
        #expect(min(abs(whole), abs(1 - whole)) < 1e-12)

        let other = LFO()
        other.rateHz = 1.5
        _ = other.tick(frames: 44100, sampleRate: 44100, bpm: 120)
        #expect(abs(other.phase - 0.5) < 1e-12, "1.5 Hz for a second is half a cycle, got \(other.phase)")
    }

    @Test("every kind of LFO write publishes, in place ones included")
    func bindingWritersPublish() {
        let lfo = LFO()
        lfo.bindings = [Self.kickBinding(.gain)]
        #expect(lfo.runtime.latest.routes == [LFORoute(Self.kickBinding(.gain))])

        lfo.bindings[0].enabled = false
        #expect(lfo.runtime.latest.routes[0].enabled == false)
        lfo.bindings[0].target.synthSlot = 3
        #expect(lfo.runtime.latest.routes[0].synthSlot == 3)
        lfo.bindings[0].amount = -0.25
        #expect(lfo.runtime.latest.routes[0].amount == -0.25)
        lfo.bindings.append(Self.kickBinding(.pan))
        #expect(lfo.runtime.latest.routes.count == 2)
        #expect(lfo.runtime.latest.routes[1].kind == .pan)
        lfo.rateHz += 1
        #expect(lfo.runtime.latest.rateHz == 2)
        lfo.enabled = true
        lfo.shape = .square
        lfo.rateMode = .sync
        lfo.division = .eighth
        lfo.phaseOffset = 0.25
        lfo.polarity = .unipolar
        #expect(lfo.runtime.latest == lfo.config)
    }

    @Test("batch publishes once, and a preset load publishes once per LFO")
    @MainActor
    func batchPublishesOnce() throws {
        let lfo = LFO()
        let before = lfo.runtime.publishCountForTesting
        lfo.batch {
            lfo.enabled = true
            lfo.rateHz = 3
            lfo.shape = .saw
            lfo.bindings = [Self.kickBinding(.gain)]
            lfo.bindings[0].amount = 0.7
            lfo.rateMode = .sync
            lfo.division = .half
            lfo.phaseOffset = 0.1
            lfo.polarity = .unipolar
        }
        #expect(lfo.runtime.publishCountForTesting == before + 1)
        #expect(lfo.runtime.latest == lfo.config)

        // A preset whose LFOs all differ from the defaults.
        let src = SequencerEngine()
        for (i, l) in src.lfos.enumerated() {
            l.enabled = true
            l.rateHz = 0.5 + Double(i)
            l.shape = .triangle
            l.bindings = [Self.kickBinding(.gain, amount: 0.2), Self.kickBinding(.pan, amount: 0.3)]
            l.rateMode = .sync
            l.division = .eighth
            l.phaseOffset = 0.2
            l.polarity = .unipolar
        }
        let preset = try GroovyPreset.decode(
            from: GroovyPreset.from(patternView: src.patternView, engine: src).encode())
        let dst = SequencerEngine()
        dst.patternView.loadPreset(preset)
        let counts = dst.lfos.map { $0.runtime.publishCountForTesting }
        SessionPersistence.applyLFOs(from: preset, to: dst)
        for (i, l) in dst.lfos.enumerated() {
            #expect(l.runtime.publishCountForTesting == counts[i] + 1, "LFO \(i)")
            #expect(l.runtime.latest == l.config, "LFO \(i)")
            #expect(l.runtime.latest.rateHz == 0.5 + Double(i), "LFO \(i)")
        }
    }

    // MARK: - Delay and reverb config hand-off

    /// Set the kick lane's UI FX through `change` and push it to the engine.
    static func editKickFX(_ engine: SequencerEngine, _ change: (inout TrackFXUIState) -> Void) {
        var ui = engine.patternView.trackFX(kick)
        change(&ui)
        engine.patternView.setTrackFX(kick, ui)
        engine.applyTrackFX(index: kickIndex)
    }

    @Test("delay and reverb type swaps, the first from 0, neither allocate nor free on the render thread")
    @MainActor
    func fxTypeSwapNoAllocNoFree() {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 4) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        rig.render(samples: rig.stepSamples)
        let delay = engine.testDelayProcessors[Self.kickIndex]
        let reverb = engine.testReverbProcessors[Self.kickIndex]
        #expect(delay.adoptedUnitForTesting == nil && reverb.adoptedUnitForTesting == nil)

        // The first change is 0 -> 1; then every delay and reverb type; then off.
        let swaps: [(delay: Int, reverb: Int)] = [(1, 1), (2, 2), (3, 3), (4, 4), (5, 5), (5, 6), (0, 0)]
        for (round, swap) in swaps.enumerated() {
            Self.editKickFX(engine) { ui in
                ui.delayType = Double(swap.delay)
                ui.reverbType = Double(swap.reverb)
            }
            let wantDelay = delay.latestUnitForTesting.map(ObjectIdentifier.init)
            let wantReverb = reverb.latestUnitForTesting.map(ObjectIdentifier.init)
            if round > 0 && swaps[round - 1].delay != swap.delay {
                #expect(delay.adoptedUnitForTesting.map(ObjectIdentifier.init) != wantDelay,
                        "round \(round): the delay swapped before a render")
            }
            if round > 0 && swaps[round - 1].reverb != swap.reverb {
                #expect(reverb.adoptedUnitForTesting.map(ObjectIdentifier.init) != wantReverb,
                        "round \(round): the reverb swapped before a render")
            }
            for block in 0..<8 {
                gdsp_malloc_counter_begin()
                rig.render(frames: 256)
                let n = gdsp_malloc_counter_end()
                #expect(n == 0, "round \(round) (delay \(swap.delay), reverb \(swap.reverb)) block \(block): \(n) allocations or frees")
                #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "round \(round) block \(block)")
            }
            #expect(delay.adoptedUnitForTesting.map(ObjectIdentifier.init) == wantDelay, "round \(round)")
            #expect(reverb.adoptedUnitForTesting.map(ObjectIdentifier.init) == wantReverb, "round \(round)")
            #expect((wantDelay == nil) == (swap.delay == 0) && (wantReverb == nil) == (swap.reverb == 0))
        }
    }

    @Test("a PITCH delay track with SHIFT and GRAIN changing every block does not allocate")
    @MainActor
    func pitchShiftTrackNoAlloc() throws {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 4) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        Self.editKickFX(engine) { $0.delayType = 4; $0.dlShift = 7; $0.dlGrain = 60 }
        rig.render(samples: rig.stepSamples)
        let delay = engine.testDelayProcessors[Self.kickIndex]
        let effect = try #require(delay.adoptedUnitForTesting)
        #expect(effect.type == 4)
        let pitchShift = try #require(effect.pitchShiftHandle)
        for block in 0..<64 {
            Self.editKickFX(engine) { ui in
                ui.dlShift = block % 2 == 0 ? -12 : 7
                ui.dlGrain = block % 4 < 2 ? 30 : 120
            }
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite && rig.right[$0].isFinite }, "block \(block)")
        }
        #expect(delay.adoptedUnitForTesting === effect, "the same unit played throughout")
        var stats = GDSPPitchShiftStats()
        gdsp_debug_pitchshift_stats(pitchShift, &stats)
        #expect(stats.splices > 0 && stats.searches > 0, "splices \(stats.splices), searches \(stats.searches)")
    }

    @Test("several delay type swaps between two blocks: only the last plays, nothing is freed on the render thread")
    @MainActor
    func swapBurstBetweenBlocks() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        rig.render(samples: rig.stepSamples)
        let delay = engine.testDelayProcessors[Self.kickIndex]
        let ui = engine.patternView.trackFX(Self.kick)
        var instances: [ObjectIdentifier] = []
        for type in [1, 2, 1] {
            var u = ui
            u.delayType = Double(type)
            engine.setTrackDelay(index: Self.kickIndex, type: type, params: u.delayParams(bpm: engine.patternView.bpm))
            if let e = delay.latestUnitForTesting { instances.append(ObjectIdentifier(e)) }
        }
        #expect(instances.count == 3 && Set(instances).count == 3, "each swap builds a new unit")
        #expect(delay.adoptedUnitForTesting == nil, "nothing adopted before the render")

        gdsp_malloc_counter_begin()
        rig.render(frames: 256)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "the adopting block allocated or freed \(n) times")
        let adopted = delay.adoptedUnitForTesting.map(ObjectIdentifier.init)
        #expect(adopted == instances[2], "the second Euclidean instance must play")
        #expect(adopted == delay.latestUnitForTesting.map(ObjectIdentifier.init))
        #expect(delay.adoptedUnitForTesting?.type == 1)
    }

    @Test("an export right after a delay type swap sees the new delay's longest echo")
    @MainActor
    func exportSnapshotSeesNewDelayType() {
        let engine = SequencerEngine()
        Self.editKickFX(engine) { ui in
            ui.delayType = 1
            ui.dlTime = 400
        }
        let snap = engine.makeExportSnapshot(dry: false)

        let ui = engine.patternView.trackFX(Self.kick)
        let ref = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: Const.sampleRate)
        ref.updateParams(ui.delayParams(bpm: engine.patternView.bpm))
        #expect(ref.longestDelaySamples > 0)
        #expect(snap.fxChain.delays[Self.kickIndex].longestDelaySamples == ref.longestDelaySamples)
    }

    @Test("delay and reverb params decoded from preset JSON adopt without allocating")
    @MainActor
    func jsonDecodedParamsNoAlloc() throws {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 4) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        // Same types as the decoded state, so the effects exist; the
        // decoded params then arrive as a params-only publish.
        Self.editKickFX(engine) { ui in
            ui.delayType = 2
            ui.reverbType = 3
        }
        rig.render(samples: rig.stepSamples)

        let json = """
        {"delayType": 2, "dlTime": 310, "dlFeedback": 0.55, "dlMix": 0.4, "dlDrive": 1.6,
         "dlTone": 0.3, "reverbType": 3, "rvDecay": 4.2, "rvMix": 0.45, "rvDamping": 0.6}
        """
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: Data(json.utf8))
        #expect(decoded.dlTime == 310 && decoded.rvDecay == 4.2)
        let delay = engine.testDelayProcessors[Self.kickIndex]
        let reverb = engine.testReverbProcessors[Self.kickIndex]
        let delayPublishes = delay.publishCountForTesting
        let reverbPublishes = reverb.publishCountForTesting
        engine.patternView.setTrackFX(Self.kick, decoded)
        engine.applyTrackFX(index: Self.kickIndex)
        // One params-only publish each, not yet adopted.
        #expect(delay.publishCountForTesting == delayPublishes + 1)
        #expect(reverb.publishCountForTesting == reverbPublishes + 1)
        let wantDelay = decoded.delayParams(bpm: engine.patternView.bpm)
        #expect(delay.latestParamsForTesting == wantDelay)
        #expect(reverb.latestParamsForTesting == decoded.reverbParams)
        #expect(delay.adoptedParamsForTesting != wantDelay)
        #expect(reverb.adoptedParamsForTesting != decoded.reverbParams)

        for block in 0..<9 {
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block)\(block == 0 ? " (adopting)" : ""): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "block \(block)")
            if block == 0 {
                #expect(delay.adoptedParamsForTesting == wantDelay, "the delay params were not adopted")
                #expect(reverb.adoptedParamsForTesting == decoded.reverbParams, "the reverb params were not adopted")
            }
        }
    }

    @Test("the first block after clearFXTails allocates nothing, for every delay and reverb type",
          arguments: [(1, 0), (2, 0), (3, 0), (4, 0), (5, 0), (0, 1), (0, 2), (0, 3), (0, 4), (0, 5), (0, 6)])
    @MainActor
    func firstBlockAfterClearFXTailsNoAlloc(delayType: Int, reverbType: Int) {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 4) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        Self.editKickFX(engine) { ui in
            ui.delayType = Double(delayType)
            ui.reverbType = Double(reverbType)
        }
        rig.render(samples: 2 * rig.stepSamples)
        // Quiescent: no render runs between these calls (as at New Session).
        engine.clearFXTails()
        for block in 0..<4 {
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "delay \(delayType) reverb \(reverbType) block \(block): \(n) allocations or frees")
        }
    }

    @Test("Euclidean steps, taps and time changed between every block do not allocate or free")
    @MainActor
    func euclidParamsEveryBlockNoAlloc() {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 2) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        rig.render(samples: rig.stepSamples)
        let delay = engine.testDelayProcessors[Self.kickIndex]
        for block in 0..<64 {
            // The first change is the type 0 -> 1 switch.
            Self.editKickFX(engine) { ui in
                ui.delayType = 1
                ui.dlSteps = Double(4 + (block * 5) % 29)
                ui.dlTaps = Double(1 + (block * 3) % 16)
                ui.dlTime = block % 2 == 0 ? 60 : 125
            }
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "block \(block)")
            #expect(delay.adoptedUnitForTesting?.type == 1)
        }
    }

    @Test("PerBand BANDS changed while rendering, and type swaps through PerBand, do not allocate or free")
    @MainActor
    func bandsChangeNoAllocNoFree() {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 2) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        rig.render(samples: rig.stepSamples)
        let delay = engine.testDelayProcessors[Self.kickIndex]
        #expect(delay.adoptedUnitForTesting == nil)

        // The first change is type 0 -> 3 with 4 bands; then BANDS cycles;
        // then 3 -> 1 -> 3.
        var steps: [(type: Int, bands: Int)] = [(3, 4)]
        for _ in 0..<4 { steps += [(3, 2), (3, 3), (3, 4), (3, 3), (3, 2)] }
        steps += [(1, 2), (3, 2)]
        for (block, step) in steps.enumerated() {
            Self.editKickFX(engine) { ui in
                ui.delayType = Double(step.type)
                ui.dlBands = Double(step.bands)
                ui.dlMix = 0.8
            }
            for sub in 0..<2 {
                gdsp_malloc_counter_begin()
                rig.render(frames: 256)
                let n = gdsp_malloc_counter_end()
                #expect(n == 0, "change \(block) (type \(step.type), bands \(step.bands)) block \(sub): \(n) allocations or frees")
                #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "change \(block) block \(sub)")
            }
            if step.type == 3 {
                let active = Int(delay.probe().bandCount)
                #expect(delay.adoptedUnitForTesting?.type == 3)
                #expect(active == step.bands, "change \(block): \(active) bands play")
            }
        }
        #expect(delay.adoptedUnitForTesting?.type == 3)
    }

    // MARK: - Master-bus chain hand-off

    @Test("master-bus param, bypass and rebuild edits between every block do not allocate or free")
    func masterChainEditsNoAllocNoFree() {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 2) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        rig.render(samples: rig.stepSamples)
        // Every stage is switched on and off in turn (each visit flips it),
        // so each one processes, and resets on un-bypass, on the audio
        // thread under the counter.
        let stages = ["comp", "tape", "xform", "valve", "bus"]
        var visits = 0
        for block in 0..<80 {
            // UI side, outside the counted region.
            if block % 8 == 7 {
                engine.rebuildMasterChain(preferenceLimiterCeiling: -0.3)
            } else if block % 2 == 0 {
                engine.setDynamicsParams(["comp_threshold": block % 4 == 0 ? -18 : -9,
                                          "comp_ratio": 2 + Double(block % 3)])
            } else {
                let stage = stages[visits % stages.count]
                let off: Double = (visits / stages.count) % 2 == 0 ? 0 : 1
                visits += 1
                if stage == "comp" {
                    engine.setDynamicsParams(["comp_bypass": off])
                } else {
                    engine.setAnalogParams(["\(stage)_bypass": off])
                }
            }
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "block \(block)")
        }
    }

    /// The live tape stage's output for a block of silence after the chain
    /// adopts, against a freshly reset tape with the same params, after
    /// (when `toggle`) switching tape off and on again between two blocks.
    static func tapeTailAfterAdoption(toggle: Bool) -> (live: [Float], fresh: [Float]) {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 2) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        engine.setAnalogParams(["tape_bypass": 0, "tape_drive": 3, "tape_mix": 1])
        rig.render(samples: 4 * rig.stepSamples)   // the tape now holds a tail
        if toggle {
            // Two publishes the audio thread never sees apart: it only ever
            // adopts the second, whose bypass equals what it already plays.
            engine.setAnalogParams(["tape_bypass": 1])
            engine.setAnalogParams(["tape_bypass": 0])
        }
        // The chain's own entry point adopts first, as the callback does;
        // silence in, so the compressor in front passes zeros.
        var zl = [Float](repeating: 0, count: 256), zr = [Float](repeating: 0, count: 256)
        engine.masterBusChain.process(left: &zl, right: &zr, frameCount: 256, sampleRate: Const.sampleRate)
        // The live tape is the adopted C++ unit's tape stage (FX to C++
        // item 4, Task 13); the reference below is a fresh C++ tape stage.
        let chain = engine.masterBusChain
        let tapeIdx = Int32(chain.adoptedEffectsForTesting.firstIndex { $0.kind == .tape }!)
        let unit = chain.adoptedUnitForTesting!

        let ref = CppMasterStage.tape(sampleRate: Const.sampleRate)
        ref.updateParams(engine.dynamicsParamsCache.merging(engine.analogParamsCache) { _, new in new })
        ref.reset()
        var rl = [Float](repeating: 0, count: 256), rr = [Float](repeating: 0, count: 256)
        ref.process(left: &rl, right: &rr, frameCount: 256, sampleRate: Const.sampleRate)

        var liveL = [Float](repeating: 0, count: 512), liveR = liveL
        var freshL = [Float](repeating: 0, count: 512), freshR = freshL
        liveL.withUnsafeMutableBufferPointer { l in
            liveR.withUnsafeMutableBufferPointer { r in
                gdsp_master_unit_process(unit.handle, tapeIdx, l.baseAddress, r.baseAddress, 512)
            }
        }
        ref.process(left: &freshL, right: &freshR, frameCount: 512, sampleRate: Const.sampleRate)
        return (liveL + liveR, freshL + freshR)
    }

    @Test("a master stage switched off and on between two blocks still resets on the audio thread")
    func unbypassResetSurvivesSkippedConfig() {
        let toggled = Self.tapeTailAfterAdoption(toggle: true)
        #expect(toggled.live.map(\.bitPattern) == toggled.fresh.map(\.bitPattern),
                "the re-enabled tape must start from a reset state")
        // Control: without the toggle the tape keeps its tail, so the check
        // above can tell the two apart.
        let kept = Self.tapeTailAfterAdoption(toggle: false)
        #expect(kept.live.map(\.bitPattern) != kept.fresh.map(\.bitPattern),
                "the control tape holds no tail; the reset check is vacuous")
    }

    @Test("a rebuild while playing installs new effects that keep the pushed params")
    func rebuildWhilePlayingKeepsParams() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let chain = engine.masterBusChain
        // The C++ path: the adopted config's unit holds the compressor
        // stage, and its C params are what the bus applied (post-migration
        // clean-up A; the Swift stage fields are gone).
        rig.render(samples: rig.stepSamples)
        func adoptedUnit() -> MasterChainUnit? {
            guard let u = chain.adoptedUnitForTesting,
                  u.types.contains(Int32(GDSP_MASTER_COMPRESSOR)) else { return nil }
            return u
        }
        /// The adopted config's compressor threshold, nil when not present.
        func adoptedThreshold() -> Double? {
            let c = chain.adoptedConfigForTesting.c
            let k = Int(GDSP_MP_COMP_THRESHOLD)
            guard c.params.present & (UInt64(1) << UInt64(k)) != 0 else { return nil }
            return withUnsafeBytes(of: c.params.v) { $0.bindMemory(to: Double.self)[k] }
        }
        let old = adoptedUnit()
        let oldThreshold = adoptedThreshold()
        #expect(old != nil)
        #expect(oldThreshold != -24)
        engine.setDynamicsParams(["comp_threshold": -24])
        engine.rebuildMasterChain(preferenceLimiterCeiling: -0.3)
        // Not rendered yet: the audio side still plays the old compressor,
        // untouched by the UI thread.
        #expect(adoptedUnit() === old, "the audio side adopts only when it renders")
        #expect(adoptedThreshold() == oldThreshold,
                "the UI thread must not write the playing compressor")
        rig.render(frames: 256)
        let comp = adoptedUnit()
        #expect(comp != nil && comp! !== old, "the rebuild must install a new compressor")
        #expect(adoptedThreshold() == -24)

        // Behaviour: the installed compressor stage, reset and fed one loud
        // block, meters the same gain reduction as a fresh C++ compressor
        // with the pushed params (threshold -24), and not the old one's.
        guard let comp, let compIdx = comp.types.firstIndex(of: Int32(GDSP_MASTER_COMPRESSOR)) else { return }
        let pushed = engine.dynamicsParamsCache
        #expect(pushed["comp_threshold"] == -24)
        let n = 512
        let input = (0..<n).map { Float(0.9 * sin(2 * Double.pi * 110 * Double($0) / Double(Const.sampleRate))) }
        gdsp_master_unit_reset(comp.handle, Int32(compIdx))
        var liveL = input, liveR = input
        liveL.withUnsafeMutableBufferPointer { l in
            liveR.withUnsafeMutableBufferPointer { r in
                gdsp_master_unit_process(comp.handle, Int32(compIdx), l.baseAddress, r.baseAddress, Int32(n))
            }
        }
        let liveGR = comp.gainReduction(type: Int32(GDSP_MASTER_COMPRESSOR))
        func referenceGR(_ params: [String: Double]) -> Float {
            let ref = CppMasterStage.compressor(sampleRate: Const.sampleRate)
            ref.updateParams(params)
            ref.reset()
            var l = input, r = input
            ref.process(left: &l, right: &r, frameCount: n, sampleRate: Const.sampleRate)
            return ref.gainReductionDb
        }
        let expectedGR = referenceGR(pushed)
        #expect(expectedGR > 0, "the reference compressor engages: \(expectedGR) dB")
        #expect(liveGR.bitPattern == expectedGR.bitPattern,
                "installed compressor GR \(liveGR) dB, reference at threshold -24 \(expectedGR) dB")
        if let oldThreshold {
            let oldGR = referenceGR(pushed.merging(["comp_threshold": oldThreshold]) { $1 })
            #expect(oldGR != expectedGR, "control: the old threshold meters the same GR; the check is vacuous")
        }
    }

    @Test("a rebuild while playing: the C++ bus swaps units only when it renders, with the pushed params")
    func rebuildWhilePlayingSwapsUnit() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let chain = engine.masterBusChain
        rig.render(samples: rig.stepSamples)
        let old = chain.adoptedUnitForTesting
        #expect(old != nil && chain.busProbe().unit == old?.handle)
        engine.setDynamicsParams(["comp_threshold": -24])
        engine.rebuildMasterChain(preferenceLimiterCeiling: -0.3)
        let new = chain.latestUnitForTesting
        #expect(new != nil && new !== old, "the rebuild builds a new unit")
        #expect(chain.busProbe().unit == old?.handle, "the audio side adopts only when it renders")
        rig.render(frames: 256)
        #expect(chain.busProbe().unit == new?.handle, "the rebuild's unit plays")
        let c = chain.adoptedConfigForTesting.c
        let k = Int(GDSP_MP_COMP_THRESHOLD)
        let present = c.params.present & (UInt64(1) << UInt64(k)) != 0
        let value = withUnsafeBytes(of: c.params.v) { $0.bindMemory(to: Double.self)[k] }
        #expect(present && value == -24, "the adopted C config carries the pushed params")
    }

    @Test("a same-type delay publish with empty params moves the borrowed PerBand bank with the adopted config")
    @MainActor
    func emptyParamsPublishKeepsBorrowedBank() {
        let rig = EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 2) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        Self.editKickFX(engine) { ui in
            ui.delayType = 3
            ui.dlBands = 4
        }
        rig.render(samples: rig.stepSamples)
        let delay = engine.testDelayProcessors[Self.kickIndex]

        /// After a render: the effect borrows exactly the adopted config's bank.
        func checkBorrow(_ label: String) {
            guard delay.adoptedUnitForTesting?.type == 3 else {
                Issue.record("\(label): no PerBand delay adopted")
                return
            }
            let bank = delay.adoptedBankForTesting
            #expect(bank != nil, "\(label): the adopted config holds no bank")
            if let bank {
                #expect(UnsafeRawPointer(delay.probe().bank) == UnsafeRawPointer(bank.handle),
                        "\(label): the unit borrows a bank its adopted config does not hold")
            }
        }
        checkBorrow("4 bands")

        // Same type, empty params: the band count drops to the default 3,
        // so the config carries a new bank.
        delay.updateParams([:])
        let publishes: [(String, () -> Void)] = [
            ("2 bands", { Self.editKickFX(engine) { ui in ui.dlBands = 2 } }),
            ("4 bands again", { Self.editKickFX(engine) { ui in ui.dlBands = 4 } }),
        ]
        for round in 0...publishes.count {
            if round > 0 { publishes[round - 1].1() }
            let label = round == 0 ? "empty params" : publishes[round - 1].0
            for block in 0..<2 {
                gdsp_malloc_counter_begin()
                rig.render(frames: 256)
                let n = gdsp_malloc_counter_end()
                #expect(n == 0, "\(label) block \(block): \(n) allocations or frees")
                #expect((0..<256).allSatisfy { rig.left[$0].isFinite }, "\(label) block \(block)")
            }
            checkBorrow(label)
        }
        #expect(delay.adoptedUnitForTesting?.type == 3)
        #expect(delay.probe().bandCount == 4)
    }

    @Test("a burst of edits from another thread: the last one plays")
    func editBurstNotLost() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let done = DispatchSemaphore(value: 0)
        let ui = Thread {
            for k in 1...100 {
                engine.patternView.setGain(track: Self.kick, gain: Float(k) / 200)
                usleep(50)
            }
            done.signal()
        }
        ui.start()
        while done.wait(timeout: .now()) == .timedOut {
            rig.render(frames: 128)
        }
        // This thread is the UI thread from here on.
        let S = rig.stepSamples
        rig.render(samples: S)
        let kickGain = engine.renderedPatternForTesting.tracks[Self.kickIndex].gain
        #expect(kickGain == 0.5, "the last edit (0.5) must play, got \(kickGain)")
        #expect(Self.signature(engine.renderedPatternForTesting)
                == Self.signature(engine.patternView.pending))
    }

    @Test("every rendered block plays one complete published pattern")
    func noTornPattern() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let tc = Const.tracks.count
        // Pattern k: every track has gain k/1000 and the bits of k on its
        // first steps, so a mix of two patterns shows up per track.
        func bits(_ k: Int, _ n: Int) -> [Bool] { (0..<n).map { ($0 < 8) && (k >> $0) & 1 == 1 } }
        let n = engine.patternView.masterLength
        let presets: [GroovyPreset] = (1...60).map { k in
            var p = GroovyPreset.from(patternView: engine.patternView, engine: engine)
            for t in p.tracks.indices {
                p.tracks[t].gain = Float(k) / 1000
                p.tracks[t].steps = bits(k, n)
                p.tracks[t].rhythmMode = RhythmModeCodable(from: .manual)
            }
            return p
        }
        let done = DispatchSemaphore(value: 0)
        let ui = Thread {
            for preset in presets {
                engine.patternView.loadPreset(preset)
                usleep(200)
            }
            done.signal()
        }
        ui.start()
        var torn = 0
        var seen = Set<Int>()
        while done.wait(timeout: .now()) == .timedOut {
            rig.render(frames: 128)
            let p = engine.renderedPatternForTesting
            let k = Int((p.tracks[0].gain * 1000).rounded())
            if p.tracks[0].gain == 1.0 { continue }   // the starting pattern
            seen.insert(k)
            for t in 0..<tc where p.tracks[t].gain != p.tracks[0].gain
                || p.tracks[t].steps != bits(k, Const.maxSteps) {
                torn += 1
            }
        }
        #expect(torn == 0, "\(torn) track rows came from a different pattern")
        #expect(!seen.isEmpty, "no published pattern was ever played")
    }

    @Test("a preset loaded while playing arrives whole at a step boundary")
    func presetLoadArrivesWhole() throws {
        let rig = EngineRig { pv in
            for t in Const.tracks { for s in 0..<16 where s % 4 == 0 { pv.setStep(track: t, step: s, active: true) } }
            pv.setGroove("Straight")
        }
        let engine = rig.engine
        let before = Self.signature(engine.patternView.pending)
        var preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
        preset.bpm = 133
        preset.groove = "Swing 65%"
        for t in preset.tracks.indices {
            preset.tracks[t].steps = (0..<16).map { ($0 + t) % 3 == 0 }
            preset.tracks[t].gain = 0.42
            preset.tracks[t].muted = t == 2
            preset.tracks[t].rhythmMode = RhythmModeCodable(from: .manual)
        }

        let S = rig.stepSamples
        rig.render(samples: S + S / 2)            // mid step 1
        engine.patternView.loadPreset(preset)     // UI thread, while playing
        let after = Self.signature(engine.patternView.pending)
        #expect(after != before)
        rig.render(samples: S / 4)                // still inside step 1
        #expect(Self.signature(engine.renderedPatternForTesting) == before,
                "the old pattern plays whole until the boundary")

        gdsp_malloc_counter_begin()
        rig.render(samples: S)                    // crosses the boundary
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "the preset swap allocated or freed \(n) times")
        let playing = engine.renderedPatternForTesting
        #expect(Self.signature(playing) == after, "the whole preset plays")
        let S2 = SequencerPosition.stepSamples(bpm: 133)
        #expect(playing.grooveOffsetSamples == playing.grooveOffsets.map { Int($0 * Double(S2)) },
                "groove samples for the new tempo")
        #expect(rig.stepSamples == S2)
    }

    @Test("after stop, an edit and a restart, the first step plays the latest pattern without allocating")
    func restartPlaysLatestEdit() {
        let rig = EngineRig()
        let engine = rig.engine
        rig.render(samples: 3 * rig.stepSamples)
        engine.stop()

        // Edits while stopped (the last one after the others).
        engine.patternView.setStep(track: "snare", step: 2, active: true)
        engine.patternView.setGain(track: Self.kick, gain: 0.7)
        engine.patternView.setStep(track: Self.kick, step: 0, active: true)
        let want = Self.signature(engine.patternView.pending)

        engine.prepareTransport(limiterCeiling: nil)
        gdsp_malloc_counter_begin()
        rig.render(frames: 512)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "the first block after a restart allocated or freed \(n) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == want)
        let kickOut = UnsafeBufferPointer(start: engine.streaming.output(track: Self.kickIndex, channel: 0),
                                          count: 512)
        #expect(kickOut.contains { $0 != 0 }, "the new kick on step 0 sounds in the first block")
        engine.pollAudioThread()
        #expect(engine.currentStep == 0)
    }

    @Test("the first blocks after File > New do not allocate")
    @MainActor
    func firstBlockAfterNewNoAlloc() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        rig.render(samples: 2 * rig.stepSamples)
        NewSessionTests.dirty(engine)   // LFO with bindings, delay on, ...
        rig.render(samples: rig.stepSamples)
        engine.stop()

        let prefs = Preferences.makeForTesting(suiteName: "AudioThreadSafetyTests.new")
        engine.newSession(preferences: prefs)
        engine.setupPublisher?.waitUntilIdle()
        engine.patternView.setStep(track: Self.kick, step: 0, active: true)
        engine.patternView.setStep(track: "snare", step: 0, active: true)
        engine.patternView.setStep(track: "bass", step: 0, active: true)
        let want = Self.signature(engine.patternView.pending)

        engine.prepareTransport(limiterCeiling: nil)
        gdsp_malloc_counter_begin()
        rig.render(frames: 512)
        let n1 = gdsp_malloc_counter_end()
        gdsp_malloc_counter_begin()
        rig.render(frames: 512)
        let n2 = gdsp_malloc_counter_end()
        #expect(n1 == 0, "the first block after New allocated or freed \(n1) times")
        #expect(n2 == 0, "the second block after New allocated or freed \(n2) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == want, "the blank plays")
        let kickOut = UnsafeBufferPointer(start: engine.streaming.output(track: Self.kickIndex, channel: 0),
                                          count: 512)
        #expect(kickOut.contains { $0 != 0 }, "the kick on step 0 sounds after New")
    }

    @Test("edits made while the callback is stalled play at the next boundary after it resumes; an export in between leaves the handoff alone")
    @MainActor
    func swapSurvivesStall() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let S = rig.stepSamples
        rig.render(samples: S + S / 2)            // mid step 1
        let before = Self.signature(engine.renderedPatternForTesting)

        // Edit A, then the callback stalls before the boundary (no render
        // calls, as when the host stops pulling audio for a while).
        engine.patternView.setStep(track: Self.kick, step: 3, active: true)
        // An export runs (it never pauses or touches the live engine, so
        // the handoff must come through unchanged), then edit B.
        _ = OfflineRender.render(engine.makeExportSnapshot(dry: false),
                                 trackIndices: [Self.kickIndex], steps: 2, repetitions: 1,
                                 tail: .loop, output: .mix)
        engine.patternView.setStep(track: "snare", step: 5, active: true)
        let want = Self.signature(engine.patternView.pending)

        // The callback resumes inside step 1: the old pattern still plays.
        rig.render(samples: S / 4)
        #expect(Self.signature(engine.renderedPatternForTesting) == before,
                "the old pattern plays until the boundary")
        // Next boundary, no poll anywhere: both edits play.
        gdsp_malloc_counter_begin()
        rig.render(samples: S)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "the resumed block allocated or freed \(n) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == want,
                "both edits play at the next boundary after the stall")
    }

    @Test("two publishes within one step: the newest plays at the next boundary, without a poll")
    func editPlaysAtNextBoundaryWithoutPoll() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let S = rig.stepSamples
        rig.render(samples: S + S / 2)            // mid step 1
        engine.patternView.setStep(track: Self.kick, step: 2, active: true)    // A
        let afterA = Self.signature(engine.patternView.pending)
        engine.patternView.setGain(track: Self.kick, gain: 0.3)                // B
        let afterB = Self.signature(engine.patternView.pending)
        #expect(afterA != afterB)
        rig.render(samples: S)                    // crosses one boundary
        #expect(Self.signature(engine.renderedPatternForTesting) == afterB,
                "the newest publish (B) plays, with A in it")
    }

    @Test("a burst of publishes from a UI thread while rendering neither allocates nor frees on the render thread")
    func publishBurstDuringRenderNoAllocNoFree() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        rig.render(frames: 256)                   // first block outside the count
        let S = rig.stepSamples
        // Step boundaries the render thread has crossed during the burst.
        // Heap memory, so the C atomic has a stable address.
        let boundaries = UnsafeMutablePointer<GDSPAtomic>.allocate(capacity: 1)
        boundaries.initialize(to: GDSPAtomic(v: 0))
        defer { boundaries.deallocate() }
        let done = DispatchSemaphore(value: 0)
        let sharedBoundaries = SharedPointer(boundaries)
        let ui = Thread {
            // Publish (never gain 0.5) until 3 boundaries were crossed
            // under the burst and at least 2 000 edits went out, then end
            // on 0.5.
            var k = 0
            while k < 2000 || gdsp_atomic_load(sharedBoundaries.pointer) < 3 {
                k += 1
                engine.patternView.setGain(track: Self.kick, gain: Float(k % 1000 + 1) / 4000)
            }
            engine.patternView.setGain(track: Self.kick, gain: 0.5)
            done.signal()
        }
        var total = 0
        var blocks = 0
        var rendered = 0
        ui.start()
        while done.wait(timeout: .now()) == .timedOut {
            gdsp_malloc_counter_begin()
            rig.render(frames: 128)
            total += Int(gdsp_malloc_counter_end())
            blocks += 1
            rendered += 128
            gdsp_atomic_store(boundaries, Int32(rendered / S))
        }
        #expect(total == 0, "\(blocks) blocks under a publish burst allocated or freed \(total) times")
        #expect(rendered / S >= 3, "the burst spanned \(rendered / S) step boundaries")
        // This thread is the UI thread from here on.
        rig.render(samples: S)
        let kickGain = engine.renderedPatternForTesting.tracks[Self.kickIndex].gain
        #expect(kickGain == 0.5, "the last edit (0.5) must play, got \(kickGain)")
    }

    @Test("the step indicator follows the rendered step via the poll, without dispatch")
    func stepIndicatorAdvances() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let S = rig.stepSamples
        for expected in 0..<20 {
            gdsp_malloc_counter_begin()
            rig.render(samples: expected == 0 ? 256 : S)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "step \(expected): the block allocated or freed \(n) times")
            engine.pollAudioThread()
            #expect(engine.currentStep == expected % engine.patternView.masterLength,
                    "after step \(expected) the indicator shows \(engine.currentStep)")
        }
    }

    @Test("mixed track lengths, a reset track and a mid-run length change do not allocate")
    func mixedLengthsAllocationFree() {
        let rig = EngineRig { pv in
            pv.setGroove("Swing 65%")
            for (track, length) in [("kick", 7), ("snare", 16), ("bass", 35), ("clap", 7)] {
                pv.setLength(length, for: track)
                for s in 0..<length where s % 3 == 0 { pv.setStep(track: track, step: s, active: true) }
            }
            pv.setResetsAtMaster(true, for: "clap")
        }
        let engine = rig.engine
        let S = rig.stepSamples
        rig.render(samples: 256)                  // first block outside the count
        for round in 0..<3 {
            if round == 1 {
                engine.patternView.setLength(20, for: "bass")   // master 35 -> 20, one publish
            }
            gdsp_malloc_counter_begin()
            rig.render(samples: 40 * S)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "round \(round): the render allocated or freed \(n) times")
            engine.pollAudioThread()
        }
        #expect(engine.renderedPatternForTesting.publishedMasterLength == 20)
        #expect(engine.currentStep == engine.currentStepsElapsed % 20)
    }

    @Test("swapping to a shorter pattern past its end wraps the step, on both render paths")
    func shorterPatternSwapMidPlay() {
        // Live path: 16 steps, play into step 13, publish 8 steps.
        let rig = EngineRig { pv in
            pv.setGroove("Straight")
            for s in 0..<16 where s != 6 { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let engine = rig.engine
        let S = rig.stepSamples
        rig.render(samples: 13 * S + S / 2)   // inside step 13
        engine.pollAudioThread()
        #expect(engine.currentStep == 13)
        engine.patternView.setAllLengths(8)       // one publish
        let want = Self.signature(engine.patternView.pending)

        gdsp_malloc_counter_begin()
        rig.render(samples: S)                // boundary: 14 wraps to 6
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "the shorter swap allocated or freed \(n) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == want)
        engine.pollAudioThread()
        #expect(engine.currentStep == 14 % 8)
        var steps: [Int] = []
        for _ in 0..<10 {
            rig.render(samples: S)
            engine.pollAudioThread()
            steps.append(engine.currentStep)
        }
        #expect(steps == [7, 0, 1, 2, 3, 4, 5, 6, 7, 0])
        #expect(Array(engine.renderedPatternForTesting.tracks[Self.kickIndex].steps.prefix(8))
                == [true, true, true, true, true, true, false, true])

        // By-value path (tests and tools).
        var long = SequencerPattern()
        long.setGroove("Straight")
        var short = long
        short.setTrackLengths(8)
        let r = Rig(pattern: long)
        r.render(samples: 13 * S + S / 2)
        r.needsSwap = true
        r.pendingPattern = short
        r.render(samples: S)
        #expect(r.position.step == 14 % 8)
        #expect(r.pattern.masterLength == 8)
    }

    @Test("a compound edit publishes once: the next step plays its final state, never an intermediate")
    func compoundEditPublishesOnce() {
        // Kick on every 4th step, so shrinking to 8 steps drops 8 and 12.
        let rig = EngineRig { pv in
            pv.setGroove("Straight")
            for s in stride(from: 0, to: 16, by: 4) { pv.setStep(track: Self.kick, step: s, active: true) }
            pv.setStep(track: "snare", step: 12, active: true)
        }
        let engine = rig.engine
        let pv = engine.patternView
        let S = rig.stepSamples
        rig.render(samples: S + S / 2)            // mid step 1

        // 1. Undo across a length change. Shrink, let the callback take it,
        //    then undo: the length and every track row change in one go.
        pv.setAllLengths(8)
        rig.render(samples: S)                    // adopts the 8-step pattern
        #expect(engine.renderedPatternForTesting.masterLength == 8)
        let undoBefore = pv.handoff.publishCountForTesting
        engine.undo()
        let afterUndo = Self.signature(pv.pending)
        #expect(pv.masterLength == 16)
        #expect(pv.handoff.publishCountForTesting == undoBefore + 1, "the undo publishes once")
        gdsp_malloc_counter_begin()
        rig.render(samples: S)                    // next step boundary, no poll in between
        let n1 = gdsp_malloc_counter_end()
        #expect(n1 == 0, "the undo swap allocated or freed \(n1) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == afterUndo,
                "the undo plays whole at the next boundary, not its length change alone")

        // 2. A brush onto a Euclidean row converts it to Manual and sets
        //    the cell; both land in the same publish.
        pv.setRhythmMode(track: "snare", mode: .euclidean(EuclideanGenerator(k: 3, n: pv.masterLength)))
        rig.render(samples: S)                    // adopts the Euclidean row
        let cell = (0..<pv.masterLength).first { !pv.isStepActive(track: "snare", step: $0) }!
        let brushBefore = pv.handoff.publishCountForTesting
        pv.applyBrush(track: "snare", step: cell, active: true)
        #expect(pv.handoff.publishCountForTesting == brushBefore + 1, "the brush publishes once")
        let afterBrush = Self.signature(pv.pending)
        gdsp_malloc_counter_begin()
        rig.render(samples: S)
        let n2 = gdsp_malloc_counter_end()
        #expect(n2 == 0, "the brush swap allocated or freed \(n2) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == afterBrush,
                "the brushed cell plays at the next boundary with the conversion")
    }

    // MARK: - Atomics

    @Test("an atomic store on one thread is seen by a load on another, with its data")
    func atomicsRoundTrip() {
        let flag = UnsafeMutablePointer<GDSPAtomic>.allocate(capacity: 1)
        flag.initialize(to: GDSPAtomic(v: 0))
        let data = UnsafeMutablePointer<Int32>.allocate(capacity: 1024)
        data.initialize(repeating: 0, count: 1024)
        defer { flag.deallocate(); data.deallocate() }

        gdsp_atomic_store(flag, 5)
        #expect(gdsp_atomic_load(flag) == 5)
        gdsp_atomic_store(flag, 0)

        let rounds: Int32 = 2000
        let sharedFlag = SharedPointer(flag), sharedData = SharedPointer(data)
        let writer = Thread {
            for n in 1...rounds {
                // Wait for the reader to acknowledge the previous round.
                while gdsp_atomic_load(sharedFlag.pointer) != -(n - 1) && n > 1 {}
                for i in 0..<1024 { sharedData.pointer[i] = n }
                gdsp_atomic_store(sharedFlag.pointer, n)   // release: publishes data
            }
        }
        writer.start()
        var torn = 0
        for n in 1...rounds {
            while gdsp_atomic_load(flag) != n {}   // acquire
            for i in 0..<1024 where data[i] != n { torn += 1 }
            gdsp_atomic_store(flag, -n)
        }
        #expect(torn == 0, "\(torn) data words not visible after the acquire")
        #expect(gdsp_atomic_load(flag) == -rounds)
    }

    // MARK: - Live recording

    /// Kick on step 0 and hats on every step, as the recording tests use.
    static func recordingRig() -> EngineRig {
        EngineRig { pv in
            pv.setStep(track: Self.kick, step: 0, active: true)
            for s in 0..<16 { pv.setStep(track: "hihat", step: s, active: true) }
        }
    }

    @Test("renderBlock with recording on neither allocates nor frees")
    func recordingOnRenderBlockNoAlloc() {
        let rig = Self.recordingRig()
        rig.engine.recordingTap.request(true)
        rig.render(frames: 256)
        rig.render(frames: 256)
        gdsp_malloc_counter_begin()
        for _ in 0..<20 { rig.render(frames: 256) }
        rig.render(frames: 5000)
        let n = gdsp_malloc_counter_end()
        #expect(n == 0, "recording blocks allocated or freed \(n) times")
        #expect(rig.engine.recordingTap.capturedFrames == Int64(2 * 256 + 20 * 256 + 5000))
    }

    @Test("a recording overflow neither allocates nor frees")
    func recordingOverflowNoAlloc() {
        let rig = Self.recordingRig()
        let tap = RecordingTap(capacityFrames: 1024)
        tap.request(true)
        var total: Int64 = 0
        for _ in 0..<4 {
            rig.render(frames: 512)
            gdsp_malloc_counter_begin()
            tap.capture(rig.abl, frameCount: 512)
            total += gdsp_malloc_counter_end()
        }
        #expect(total == 0, "captures allocated or freed \(total) times")
        #expect(tap.overflowed)
        #expect(tap.capturedFrames == 1024)
    }

    @Test("recording does not change the output")
    func recordingDoesNotChangeTheOutput() {
        let plain = Self.recordingRig()
        let recording = Self.recordingRig()
        recording.engine.recordingTap.setGain(0.5)
        recording.engine.recordingTap.request(true)
        var peak: Float = 0
        var differing = 0
        for _ in 0..<40 {
            plain.render(frames: 256)
            recording.render(frames: 256)
            for i in 0..<256 {
                if plain.left[i].bitPattern != recording.left[i].bitPattern
                    || plain.right[i].bitPattern != recording.right[i].bitPattern { differing += 1 }
                peak = max(peak, abs(plain.left[i]), abs(plain.right[i]))
            }
        }
        #expect(differing == 0, "\(differing) samples differ with recording on")
        #expect(peak > 0.01, "the render is silent (peak \(peak))")
        #expect(recording.engine.recordingTap.capturedFrames == 40 * 256)
    }

    // MARK: - C++ track FX (FX to C++ item 1)

    /// Guard-pattern rig with crush and stutter on every lane, the
    /// envelopes of `TrackFXPipelineIdentityTests.everywhere` and its
    /// LFOs (crushRate, crushBits, stutterLen).
    @MainActor
    static func crushStutterRig() -> EngineRig {
        typealias P = TrackFXPipelineIdentityTests
        let rig = OfflineRenderTests.makeRig(hits: TrackFXWiringTests.guardHits) { e in
            P.everywhere(fx: true)(e)
            for (i, lfo) in P.everywhereLFOs.enumerated() { e.lfos[i].copyState(from: lfo) }
        }
        return rig
    }

    @Test("crush and stutter on every lane with LFOs and envelopes: 300 callbacks without allocating")
    @MainActor
    func crushStutterEverywhereNoAlloc() {
        let rig = Self.crushStutterRig()
        var peak: Float = 0
        for block in 0..<300 {
            gdsp_malloc_counter_begin()
            rig.render(frames: 512)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
            for i in 0..<512 { peak = max(peak, abs(rig.left[i])) }
        }
        #expect(peak > 0.01, "the render is silent")
        let lanes = (0..<TrackFXChain.laneCount).map { rig.engine.fxChain.cppProbe(lane: $0) }
        #expect(lanes.allSatisfy { $0.crushOn && $0.stutterOn })
    }

    @Test("crush, stutter and bypass edits between every block do not allocate or free")
    @MainActor
    func fxEditsBetweenBlocksNoAlloc() {
        let rig = Self.crushStutterRig()
        let engine = rig.engine
        rig.render(samples: rig.stepSamples)
        for block in 0..<96 {
            // UI side, outside the counted region.
            let track = Const.tracks[block % Const.tracks.count]
            OfflineRenderTests.editFX(engine, track) {
                $0.crushRate = Double([1, 4, 44][block % 3])
                $0.crushBits = Double(1 + block % 16)
                $0.stutterOn = block % 5 != 0
                $0.stutterLen = Double(1 + block % 16)
            }
            engine.applyTrackFX(index: block % Const.tracks.count)
            OfflineRenderTests.editFX(engine, PatternView.masterFXKey) {
                $0.crushBits = Double(4 + block % 8)
                $0.stutterLen = Double(1 + block % 4)
            }
            engine.applyAllTrackFX()
            engine.toggleFXBypass(block % 3 == 0 ? .master : .track(Const.tracks[(block + 1) % Const.tracks.count]))

            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
            #expect((0..<256).allSatisfy { rig.left[$0].isFinite && rig.right[$0].isFinite }, "block \(block)")
        }
    }

    @Test("the first blocks after clearFXTails with crush and stutter everywhere allocate nothing")
    @MainActor
    func clearFXTailsFirstBlockNoAlloc() {
        let rig = Self.crushStutterRig()
        rig.render(samples: 3 * rig.stepSamples)
        // Quiescent: no render runs between these calls (as at New Session).
        rig.engine.clearFXTails()
        for block in 0..<4 {
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
        }
    }

    @Test("an export stem block loop with crush and stutter everywhere does not allocate or free")
    @MainActor
    func stemExportNoAlloc() {
        let rig = Self.crushStutterRig()
        let snap = rig.engine.makeExportSnapshot(dry: false)
        let pattern = snap.pattern
        let pass = OfflineRender.Pass(snapshot: snap, pattern: pattern, tracks: Array(Const.tracks.indices),
                                      output: .stems,
                                      stepSamples: SequencerPosition.stepSamples(bpm: pattern.bpm),
                                      progress: nil)
        // Uncounted warm-up: the by-value path prepares a stale bank once.
        pass.block(frames: OfflineRender.blockSize)
        var peak: Float = 0
        for block in 0..<200 {
            gdsp_malloc_counter_begin()
            pass.block(frames: OfflineRender.blockSize)
            let n = gdsp_malloc_counter_end()
            #expect(n == 0, "block \(block): \(n) allocations or frees")
            for i in 0..<OfflineRender.blockSize { peak = max(peak, abs(pass.trackBuffers.left(1)[i])) }
        }
        #expect(peak > 0.01, "the snare stem is silent")
        #expect(snap.fxChain.cppProbe(lane: 1).crushOn)
    }

    // MARK: - C++ delays (FX to C++ item 2, Task 10)

    /// Guard-pattern rig with `TrackFXPipelineIdentityTests.delays()` (a
    /// delay on five tracks, crush and stutter on two, an envelope on
    /// `dlFeedback`) and its LFOs on every type's time / length and `dlMix`.
    @MainActor
    static func delayRig() -> EngineRig {
        typealias P = TrackFXPipelineIdentityTests
        return OfflineRenderTests.makeRig(hits: TrackFXWiringTests.guardHits) { e in
            P.delays()(e)
            for (i, lfo) in P.delayLFOs.enumerated() { e.lfos[i].copyState(from: lfo) }
        }
    }

    /// Every callback counted, the first included.
    @MainActor
    static func countedBlocks(_ rig: EngineRig, _ count: Int, frames: Int = 512, _ label: String,
                              between: (Int) -> Void = { _ in }) -> Float {
        var peak: Float = 0
        for block in 0..<count {
            between(block)   // UI side, outside the counted region
            gdsp_malloc_counter_begin()
            gdsp_alloc_counter_begin()
            rig.render(frames: frames)
            let news = gdsp_alloc_counter_end()
            let n = gdsp_malloc_counter_end()
            #expect(n == 0 && news == 0, "\(label) block \(block): \(n) allocations or frees, \(news) operator new")
            #expect((0..<frames).allSatisfy { rig.left[$0].isFinite && rig.right[$0].isFinite },
                    "\(label) block \(block)")
            for i in 0..<frames { peak = max(peak, abs(rig.left[i])) }
        }
        return peak
    }

    @Test("a delay on five tracks with LFOs and an envelope: 300 callbacks without allocating, the first included")
    @MainActor
    func delaysEverywhereNoAlloc() {
        let rig = Self.delayRig()
        let peak = Self.countedBlocks(rig, 300, "delays everywhere")
        #expect(peak > 0.01, "the render is silent")
        for lane in TrackFXPipelineIdentityTests.delayLanes {
            #expect(rig.engine.fxChain.delayProbe(lane: lane).processedFrames > 0, "lane \(lane)")
        }
    }

    @Test("a delay type publish between every block, through every type and Off, neither allocates nor frees")
    @MainActor
    func typeSwitchFlurryNoAlloc() {
        let rig = Self.delayRig()
        let engine = rig.engine
        let lanes = TrackFXPipelineIdentityTests.delayLanes
        let cycle = [1, 2, 3, 4, 5, 0, 3, 0, 5, 1]
        var published: [Int] = []
        weak var firstUnit: DelayUnit?
        let peak = Self.countedBlocks(rig, 3 * cycle.count, "type flurry") { block in
            for (k, lane) in lanes.enumerated() {
                let type = cycle[(block + k) % cycle.count]
                OfflineRenderTests.editFX(engine, Const.tracks[lane]) {
                    $0.delayType = Double(type)
                    $0.dlBands = Double(2 + block % 3)
                }
                engine.applyTrackFX(index: lane)
                if k == 0 { published.append(type) }
            }
            if block == 0 { firstUnit = engine.fxChain.delays[lanes[0]].latestUnitForTesting }
        }
        #expect(peak > 0.01, "the render is silent")
        for (k, lane) in lanes.enumerated() {
            let want = cycle[(3 * cycle.count - 1 + k) % cycle.count]
            #expect(engine.fxChain.delays[lane].adoptedTypeForTesting == want, "lane \(lane)")
            #expect(Int(engine.fxChain.delayProbe(lane: lane).type) == want, "lane \(lane) probe")
        }
        #expect(published.count == 3 * cycle.count)
        // The first unit was freed, on the writer's side (no render-thread frees above).
        #expect(firstUnit == nil)
    }

    @Test("three Per-Band band publishes between every block neither allocate nor free")
    @MainActor
    func perBandFlurryNoAlloc() {
        let rig = Self.delayRig()
        let engine = rig.engine
        let snare = Const.tracks.firstIndex(of: "snare")!
        let d = engine.fxChain.delays[snare]
        var last = 4
        let peak = Self.countedBlocks(rig, 60, "band flurry") { block in
            for k in 0..<3 {
                last = 2 + (block + k) % 3
                OfflineRenderTests.editFX(engine, "snare") { $0.dlBands = Double(last); $0.dlMix = 0.8 }
                engine.applyTrackFX(index: snare)
            }
        }
        #expect(peak > 0.01, "the render is silent")
        #expect(d.adoptedTypeForTesting == 3)
        #expect(Int(d.probe().bandCount) == last)
        #expect(d.probe().bank == UnsafeRawPointer(d.adoptedBankForTesting?.handle)
                || (d.adoptedBankForTesting == nil && last == 3))
    }

    /// Knob length glide (plan 2026-12-11, Task 6): unmodulated length turns
    /// adopted while a glide runs, and a snap epoch bumped between blocks
    /// (the fresh mark at adoption), from the first block on.
    @Test("knob length turns and snap epochs between blocks neither allocate nor free")
    @MainActor
    func knobGlideAndSnapEpochNoAlloc() {
        let rig = OfflineRenderTests.makeRig(hits: TrackFXWiringTests.guardHits) { e in
            OfflineRenderTests.editFX(e, "kick") {
                $0.delayType = 3; $0.dlMix = 0.8; $0.reverbType = 1; $0.rvMix = 0.5
            }
            OfflineRenderTests.editFX(e, "snare") {
                $0.delayType = 5; $0.dlMix = 0.8; $0.reverbType = 2; $0.rvMix = 0.5
            }
        }
        let engine = rig.engine
        let kick = Const.tracks.firstIndex(of: "kick")!, snare = Const.tracks.firstIndex(of: "snare")!
        let peak = Self.countedBlocks(rig, 80, "knob glide") { block in
            if block % 3 == 1 {
                OfflineRenderTests.editFX(engine, "kick") {
                    $0.dlBase = 80 + Double(block % 7) * 40; $0.rvSize = 0.6 + Double(block % 5) * 0.3
                }
                OfflineRenderTests.editFX(engine, "snare") {
                    $0.dlFreq = 80 + Double(block % 6) * 30; $0.rvTension = 0.2 + Double(block % 4) * 0.2
                }
                engine.applyTrackFX(index: kick)
                engine.applyTrackFX(index: snare)
            }
            if block % 10 == 5 { engine.bumpFXSnapEpoch() }
        }
        #expect(peak > 0.01, "the render is silent")
        #expect(engine.fxChain.delayProbe(lane: kick).processedFrames > 0)
        #expect(engine.fxChain.delayProbe(lane: snare).processedFrames > 0)
        #expect(engine.fxChain.reverbProbe(lane: kick).processedFrames > 0)
        #expect(engine.fxChain.reverbProbe(lane: snare).processedFrames > 0)
    }

    @Test("the first blocks after a delay reset (clearFXTails) with a delay on five tracks allocate nothing")
    @MainActor
    func delayResetFirstBlockNoAlloc() {
        let rig = Self.delayRig()
        let peak0 = Self.countedBlocks(rig, 3 * rig.stepSamples / 512 + 1, "before reset")
        #expect(peak0 > 0.01)
        // Quiescent: no render runs between these calls (as at New Session).
        rig.engine.clearFXTails()
        _ = Self.countedBlocks(rig, 8, "after reset")
    }

    @Test("an export stem block loop with a delay on five tracks does not allocate or free, the first block included")
    @MainActor
    func stemExportWithDelaysNoAlloc() {
        let rig = Self.delayRig()
        let snap = rig.engine.makeExportSnapshot(dry: false)
        let pattern = snap.pattern
        let pass = OfflineRender.Pass(snapshot: snap, pattern: pattern, tracks: Array(Const.tracks.indices),
                                      output: .stems,
                                      stepSamples: SequencerPosition.stepSamples(bpm: pattern.bpm),
                                      progress: nil)
        var peak: Float = 0
        for block in 0..<200 {
            gdsp_malloc_counter_begin()
            gdsp_alloc_counter_begin()
            pass.block(frames: OfflineRender.blockSize)
            let news = gdsp_alloc_counter_end()
            let n = gdsp_malloc_counter_end()
            #expect(n == 0 && news == 0, "block \(block): \(n) allocations or frees, \(news) operator new")
            for i in 0..<OfflineRender.blockSize { peak = max(peak, abs(pass.trackBuffers.left(1)[i])) }
        }
        #expect(peak > 0.01, "the snare stem is silent")
        for lane in TrackFXPipelineIdentityTests.delayLanes {
            #expect(snap.fxChain.delayProbe(lane: lane).processedFrames > 0, "lane \(lane)")
        }
    }

    // MARK: - C++ reverbs and pass 3 (FX to C++ item 3, Task 12)

    /// Guard-pattern rig with `TrackFXPipelineIdentityTests.reverbs()` (a
    /// reverb of each type on the six tracks, the delay kit, crush and
    /// stutter on two lanes, envelopes on `dlFeedback` and `rvDecay`) and
    /// the delay and reverb LFOs. Nothing is rendered before it is returned.
    @MainActor
    static func reverbRig() -> EngineRig {
        typealias P = TrackFXPipelineIdentityTests
        return OfflineRenderTests.makeRig(hits: TrackFXWiringTests.guardHits) { e in
            P.reverbs()(e)
            for (i, lfo) in P.delayAndReverbLFOs.enumerated() { e.lfos[i].copyState(from: lfo) }
        }
    }

    @MainActor
    static func expectReverbsRan(_ chain: TrackFXChain, _ label: String) {
        for lane in TrackFXPipelineIdentityTests.reverbLanes {
            #expect(chain.reverbProbe(lane: lane).processedFrames > 0, "\(label) lane \(lane): the C++ reverb never ran")
        }
    }

    @Test("every reverb type with delays, LFOs and envelopes: 300 callbacks without allocating, the first included")
    @MainActor
    func reverbsEverywhereNoAlloc() {
        let rig = Self.reverbRig()
        let peak = Self.countedBlocks(rig, 300, "reverbs everywhere")
        #expect(peak > 0.01, "the render is silent")
        Self.expectReverbsRan(rig.engine.fxChain, "reverbs everywhere")
    }

    @Test("a reverb type publish between every block through 0...6 and back, and three params publishes between two blocks, neither allocate nor free")
    @MainActor
    func reverbTypeFlurryNoAlloc() {
        let rig = Self.reverbRig()
        let engine = rig.engine
        let lanes = TrackFXPipelineIdentityTests.reverbLanes
        let cycle = [0, 1, 2, 3, 4, 5, 6, 5, 4, 3, 2, 1]
        weak var firstUnit: ReverbUnit?
        var published = 0
        let peak = Self.countedBlocks(rig, 3 * cycle.count, "reverb type flurry") { block in
            for (k, lane) in lanes.enumerated() {
                OfflineRenderTests.editFX(engine, Const.tracks[lane]) {
                    $0.reverbType = Double(cycle[(block + k) % cycle.count])
                }
                engine.applyTrackFX(index: lane)
            }
            published += 1
            if block == 1 { firstUnit = engine.fxChain.reverbs[lanes[0]].latestUnitForTesting }
            // Three params publishes on every lane between these two blocks.
            for p in 0..<3 {
                for lane in lanes {
                    OfflineRenderTests.editFX(engine, Const.tracks[lane]) {
                        $0.rvMix = 0.3 + 0.2 * Double(p)
                        $0.rvSize = 0.2 + 0.3 * Double(p)
                        $0.rvDecay = 0.5 + Double(p)
                        $0.rvModes = Double(p)
                    }
                    engine.applyTrackFX(index: lane)
                }
            }
        }
        #expect(peak > 0.01, "the render is silent")
        #expect(published == 3 * cycle.count)
        for (k, lane) in lanes.enumerated() {
            let want = cycle[(3 * cycle.count - 1 + k) % cycle.count]
            #expect(engine.fxChain.reverbs[lane].adoptedTypeForTesting == want, "lane \(lane)")
            #expect(Int(engine.fxChain.reverbProbe(lane: lane).type) == want, "lane \(lane) probe")
            let rv = engine.fxChain.reverbs[lane].adoptedCParamsForTesting
            if want > 0 { #expect(rv.mix == 0.3 + 0.2 * 2, "lane \(lane): the last params publish plays") }
            if want == 6 { #expect(rv.modes == 2, "lane \(lane): the last Modal preset plays") }
        }
        // Block 1 published FDN on the kick (the cycle's 1); that unit is
        // gone, freed on the writer's side (no render-thread frees above).
        #expect(firstUnit == nil)
    }

    @Test("Modal preset publishes between every block (three between some) neither allocate nor free")
    @MainActor
    func modalPresetFlurryNoAlloc() {
        let rig = Self.reverbRig()
        let engine = rig.engine
        let bass = Const.tracks.firstIndex(of: "bass")!
        var last = 2
        let peak = Self.countedBlocks(rig, 80, "Modal preset flurry") { block in
            for k in 0..<(block % 4 == 0 ? 3 : 1) {
                last = (block + k) % 5
                OfflineRenderTests.editFX(engine, "bass") {
                    $0.rvModes = Double(last)
                    $0.rvModalTone = 150 + Double(10 * k)
                }
                engine.applyTrackFX(index: bass)
            }
        }
        #expect(peak > 0.01, "the render is silent")
        let r = engine.fxChain.reverbs[bass]
        #expect(r.adoptedTypeForTesting == 6)
        #expect(Int(r.adoptedCParamsForTesting.modes) == last)
        #expect(engine.fxChain.reverbProbe(lane: bass).processedFrames > 0)
    }

    @Test("the first blocks after a reverb reset (clearFXTails) with every reverb type allocate nothing")
    @MainActor
    func reverbResetFirstBlockNoAlloc() {
        let rig = Self.reverbRig()
        let peak0 = Self.countedBlocks(rig, 3 * rig.stepSamples / 512 + 1, "before reset")
        #expect(peak0 > 0.01)
        // Quiescent: no render runs between these calls (as at New Session).
        rig.engine.clearFXTails()
        _ = Self.countedBlocks(rig, 8, "after reset")
        Self.expectReverbsRan(rig.engine.fxChain, "after reset")
    }

    @Test("an export stem block loop with every reverb type does not allocate or free, the first block included")
    @MainActor
    func stemExportWithReverbsNoAlloc() {
        let rig = Self.reverbRig()
        let snap = rig.engine.makeExportSnapshot(dry: false)
        let pattern = snap.pattern
        let pass = OfflineRender.Pass(snapshot: snap, pattern: pattern, tracks: Array(Const.tracks.indices),
                                      output: .stems,
                                      stepSamples: SequencerPosition.stepSamples(bpm: pattern.bpm),
                                      progress: nil)
        var peak: Float = 0
        for block in 0..<200 {
            gdsp_malloc_counter_begin()
            gdsp_alloc_counter_begin()
            pass.block(frames: OfflineRender.blockSize)
            let news = gdsp_alloc_counter_end()
            let n = gdsp_malloc_counter_end()
            #expect(n == 0 && news == 0, "block \(block): \(n) allocations or frees, \(news) operator new")
            for i in 0..<OfflineRender.blockSize { peak = max(peak, abs(pass.trackBuffers.left(1)[i])) }
        }
        #expect(peak > 0.01, "the snare stem is silent")
        Self.expectReverbsRan(snap.fxChain, "stem export")
    }

    @Test("pass 3 on a fresh engine with all six reverb types published: the first blocks, of every size, allocate nothing")
    @MainActor
    func pass3FirstBlockNoAlloc() {
        let rig = Self.reverbRig()
        let lanes = TrackFXPipelineIdentityTests.reverbLanes
        for lane in lanes {
            #expect(rig.engine.fxChain.reverbProbe(lane: lane).processedFrames == 0, "lane \(lane) rendered early")
        }
        // The very first callback, then odd sizes, a full scratch and a
        // chunked oversize callback.
        for (i, frames) in [512, 1, 33, Int(GDSP_MAX_FRAMES), 5000, 100].enumerated() {
            _ = Self.countedBlocks(rig, 1, frames: frames, "callback \(i) (\(frames) frames)")
        }
        Self.expectReverbsRan(rig.engine.fxChain, "pass 3 first blocks")
    }

    // MARK: - The C++ master bus and pass 4 (FX to C++ item 4, Task 15)

    /// A fresh guard-pattern rig with every master stage on at non-default
    /// params and the master lane's filter and stutter on (set before the
    /// first block, `MasterWiringCppTests.makeRig`). Nothing rendered.
    @MainActor
    static func masterRig() -> EngineRig {
        let rig = MasterWiringCppTests.makeRig()
        #expect(rig.engine.masterBusChain.busProbe().processedFrames == 0, "the master rig rendered early")
        return rig
    }

    /// The live chain's six stages are built in order in the adopted unit,
    /// the bus ran, and every stage in `active` processed frames (the bus
    /// counts frames even with every stage bypassed, so the stage counters
    /// are what prove the stages ran).
    @MainActor
    static func expectMasterRan(_ chain: MasterBusChain, _ label: String, active: Range<Int> = 0..<6) {
        #expect(chain.busProbe().processedFrames > 0, "\(label): the C++ master bus never ran")
        let types = (0..<6).map { chain.stageProbe($0).type }
        #expect(types == [GDSP_MASTER_COMPRESSOR, GDSP_MASTER_TAPE, GDSP_MASTER_TRANSFORMER, GDSP_MASTER_VALVE,
                          GDSP_MASTER_CONSOLE, GDSP_MASTER_LIMITER].map { Int32($0) },
                "\(label): stage types \(types)")
        for i in active {
            #expect(chain.stageProbe(i).processedFrames > 0, "\(label): stage \(i) never processed a frame")
        }
    }

    @Test("the first callbacks of a fresh engine with all six master stages on allocate nothing")
    @MainActor
    func masterChainFirstBlockNoAlloc() {
        let rig = Self.masterRig()
        #expect(rig.engine.masterBusChain.latestConfigForTesting.bypass.allSatisfy { !$0 },
                "a master stage is bypassed")
        let peak = Self.countedBlocks(rig, 300, "master chain")
        #expect(peak > 0.01, "the render is silent")
        Self.expectMasterRan(rig.engine.masterBusChain, "master chain")
        #expect(rig.engine.masterBusChain.gainReductionDb > 0 || rig.engine.masterBusChain.limiterGainReductionDb > 0,
                "the dynamics never engaged")
    }

    @Test("a master chain rebuild (install) between every block for 50 blocks neither allocates nor frees")
    @MainActor
    func masterRebuildFlurryNoAlloc() {
        let rig = Self.masterRig()
        let chain = rig.engine.masterBusChain
        weak var firstUnit: MasterChainUnit?
        var units = Set<UnsafeRawPointer>()
        let peak = Self.countedBlocks(rig, 50, "rebuild flurry") { block in
            rig.engine.rebuildMasterChain()
            if block == 0 { firstUnit = chain.latestUnitForTesting }
            if let u = chain.latestUnitForTesting { units.insert(UnsafeRawPointer(u.handle)) }
        }
        #expect(peak > 0.01, "the render is silent")
        #expect(units.count >= 2, "the rebuilds built no new units")
        #expect(chain.busProbe().unit == chain.latestUnitForTesting?.handle, "the last rebuild plays")
        Self.expectMasterRan(chain, "rebuild flurry")
        // Freed on the writer's side (no render-thread frees above).
        #expect(firstUnit == nil)
    }

    @Test("every master bypass toggled between every block, resets moving, neither allocates nor frees")
    @MainActor
    func masterBypassResetFlurryNoAlloc() {
        let rig = Self.masterRig()
        let chain = rig.engine.masterBusChain
        var gens: Set<[UInt32]> = []
        let peak = Self.countedBlocks(rig, 80, "bypass flurry") { block in
            let off: Double = block % 2 == 0 ? 1 : 0
            rig.engine.setAnalogParams(["tape_bypass": off, "xform_bypass": off, "valve_bypass": off,
                                        "bus_bypass": off])
            rig.engine.setDynamicsParams(["comp_bypass": off])
            gens.insert(chain.latestConfigForTesting.resetGen)
        }
        #expect(peak > 0.01, "the render is silent")
        #expect(gens.count > 10, "the reset generations did not move (\(gens.count))")
        // The last publish (block 79) switched every stage back on.
        #expect(chain.adoptedConfigForTesting.bypass.allSatisfy { !$0 })
        Self.expectMasterRan(chain, "bypass flurry")
    }

    @Test("three master param publishes between every two blocks neither allocate nor free")
    @MainActor
    func masterParamFlurryNoAlloc() {
        let rig = Self.masterRig()
        let chain = rig.engine.masterBusChain
        var last: [String: Double] = [:]
        let peak = Self.countedBlocks(rig, 80, "param flurry") { block in
            for k in 0..<3 {
                let j = Double((block + k) % 5)
                last = ["tape_speed": Double((block + k) % 3), "xform_core": Double((block + k) % 4),
                        "valve_tube": j, "bus_channels": 8 + 14 * j, "tape_drive": 1 + j / 2,
                        "valve_bias": 0.3 + 0.1 * j, "bus_slew": 0.85 + 0.03 * j]
                rig.engine.setAnalogParams(last)
                rig.engine.setDynamicsParams(["comp_threshold": -10 - 5 * j, "comp_mix": 0.5 + 0.1 * j,
                                              "lim_drive": 2 * j])
            }
        }
        #expect(peak > 0.01, "the render is silent")
        let adopted = chain.adoptedConfigForTesting.params
        for (k, v) in last { #expect(adopted[k] == v, "\(k): the last publish does not play") }
        #expect(chain.stageProbe(3).preset == Int32(last["valve_tube"]!), "the last Valve tube plays")
        Self.expectMasterRan(chain, "param flurry")
    }

    @Test("an export block loop with every master stage on neither allocates nor frees, the first block included",
          arguments: [OfflineRender.Output.stems, .mix])
    @MainActor
    func stemExportWithMasterNoAlloc(output: OfflineRender.Output) {
        let rig = Self.masterRig()
        let snap = rig.engine.makeExportSnapshot(dry: false)
        let pattern = snap.pattern
        let tracks = Array(Const.tracks.indices)
        let pass = OfflineRender.Pass(snapshot: snap, pattern: pattern, tracks: tracks, output: output,
                                      stepSamples: SequencerPosition.stepSamples(bpm: pattern.bpm),
                                      progress: nil)
        let n = OfflineRender.blockSize
        var peak: Float = 0
        for block in 0..<200 {
            gdsp_malloc_counter_begin()
            gdsp_alloc_counter_begin()
            pass.block(frames: n)
            let news = gdsp_alloc_counter_end()
            let mallocs = gdsp_malloc_counter_end()
            #expect(mallocs == 0 && news == 0, "\(output) block \(block): \(mallocs) allocations or frees, \(news) operator new")
            // Outside the counted region: the recording appends (it grows
            // the export's arrays; the stems soft clip runs here).
            pass.record(count: n)
            let start = pass.recordedCount - n
            for i in 0..<n { peak = max(peak, abs(pass.recordedL[0][start + i])) }
        }
        #expect(peak > 0.01, "\(output): the export is silent")
        // The export's pass 4 runs the C++ bus for either output (stems
        // record the lane buffers, so the master does not reach them).
        let frames = snap.masterBusChain.busProbe().processedFrames
        #expect(frames == Int64(200 * n), "\(output): the export's C++ master bus ran \(frames) frames")
    }

    @Test("pass 4 on a fresh engine with every master stage on: the first callbacks, of every size, allocate nothing")
    @MainActor
    func pass4FirstBlockNoAlloc() {
        let rig = Self.masterRig()
        var total: Int64 = 0
        for (i, frames) in [512, 1, 33, Int(GDSP_MAX_FRAMES), 5000, 100].enumerated() {
            _ = Self.countedBlocks(rig, 1, frames: frames, "callback \(i) (\(frames) frames)")
            total += Int64(frames)
        }
        #expect(rig.engine.masterBusChain.busProbe().processedFrames == total, "the C++ bus ran every frame")
        Self.expectMasterRan(rig.engine.masterBusChain, "pass 4 first blocks")
        let lane = rig.engine.fxChain.cppProbe(lane: TrackFXChain.masterLane)
        #expect(lane.stutterCaptured || lane.stutterCaptureCount > 0, "the C++ master lane never ran")
    }
}
