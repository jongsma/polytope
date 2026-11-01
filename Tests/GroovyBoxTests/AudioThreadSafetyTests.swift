import Testing
import Foundation
import AVFoundation
@testable import GroovyBox
import GroovyDSP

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
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        let lfos: [LFO] = (0..<4).map { _ in LFO() }
        let modTable = ModOffsetTable(trackCount: Const.tracks.count)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
        let modMonitor = ModulationMonitorState()
        var trackDelays = (0..<Const.tracks.count).map { _ in DelayProcessor() }
        var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }
        var masterFX = FXState()
        let filterBank = FilterBank(sampleRate: Const.sampleRate)
        let masterBusChain: MasterBusChain
        var trackBufL: [[Float]]
        var trackBufR: [[Float]]
        var masterL = [Float](repeating: 0, count: scratchFrames)
        var masterR = [Float](repeating: 0, count: scratchFrames)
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

        init(pattern initial: SequencerPattern, capacity: Int = 8192) {
            SequencerEngine.warmAudioThreadGlobals()
            let engine = SequencerEngine()
            engine.rebuildMasterChain()
            masterBusChain = engine.masterBusChain
            pattern = initial
            let tc = Const.tracks.count
            trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: Self.scratchFrames) }
            trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: Self.scratchFrames) }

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
            pattern.recomputeGrooveSamples(stepSamples: position.stepSamples)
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
                trackFX: &trackFX, lfos: lfos, modTable: modTable,
                mixRamps: &mixRamps, modMonitor: modMonitor,
                trackDelays: &trackDelays, trackReverbs: &trackReverbs,
                masterFX: &masterFX, filterBank: filterBank,
                masterBusChain: masterBusChain,
                trackBufL: &trackBufL, trackBufR: &trackBufR,
                masterL: &masterL, masterR: &masterR,
                meterState: meterState, lfoMonitor: lfoMonitor,
                sumMask: sumMask
            )
        }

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
        let thread = Thread {
            go.wait()
            gdsp_malloc_counter_begin()
            let b = Self.makeArray(1000)
            _ = gdsp_debug_allocate_for_test(32)
            let n = gdsp_malloc_counter_end()
            otherCount.pointee = n + Int64(b.count - 1000)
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
        rig.pattern.tracks[Const.tracks.firstIndex(of: "kick")!].steps[4] = true
        gdsp_malloc_counter_begin()
        for _ in 0..<(2 * 16 * 5513 / 512 + 1) { rig.render(frames: 512) }
        let more = gdsp_malloc_counter_end()
        #expect(more == 0, "steady blocks allocated \(more) times")
        let peak = (0..<512).map { abs(rig.left[$0]) }.max() ?? 0
        #expect(peak.isFinite)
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

        init(_ configure: (PatternView) -> Void = { _ in }) {
            SequencerEngine.warmAudioThreadGlobals()
            engine = SequencerEngine()
            configure(engine.patternView)
            engine.patternView.fillMissingDefaultsFromEngines()
            let publisher = engine.attachSetupPublisher()
            publisher.publishAll(tracks: engine.patternView.pending.tracks,
                                 userParams: engine.patternView.params)
            publisher.waitUntilIdle()
            left = .allocate(capacity: Self.maxFrames)
            right = .allocate(capacity: Self.maxFrames)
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
            // UI side: an edit (published, or flushed by the poll).
            rig.engine.patternView.setStep(track: Self.kick, step: 4 + round, active: true)
            rig.engine.pollAudioThread()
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

    @Test("a burst of edits from another thread: the last one plays")
    func editBurstNotLost() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let done = DispatchSemaphore(value: 0)
        let ui = Thread {
            for k in 1...100 {
                engine.patternView.setGain(track: Self.kick, gain: Float(k) / 200)
                if k % 3 == 0 { engine.pollAudioThread() }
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
        engine.pollAudioThread()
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
                engine.pollAudioThread()
                usleep(200)
                engine.pollAudioThread()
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
        NewPatternTests.dirty(engine)   // LFO with bindings, delay on, ...
        rig.render(samples: rig.stepSamples)
        engine.stop()

        let prefs = Preferences.makeForTesting(suiteName: "AudioThreadSafetyTests.new")
        engine.newPattern(preferences: prefs)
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

    @Test("an edit made while the callback is stalled arrives after it resumes; an export in between leaves the handoff alone")
    @MainActor
    func swapSurvivesStall() {
        let rig = EngineRig { $0.setStep(track: Self.kick, step: 0, active: true) }
        let engine = rig.engine
        let S = rig.stepSamples
        rig.render(samples: S + S / 2)            // mid step 1

        // Edit A, then the callback stalls before the boundary (no render
        // calls, as when the host stops pulling audio for a while).
        engine.patternView.setStep(track: Self.kick, step: 3, active: true)
        // Edit B while stalled, then an export runs (it never pauses or
        // touches the live engine, so the handoff must come through
        // unchanged), with UI polls.
        engine.patternView.setStep(track: "snare", step: 5, active: true)
        #expect(engine.patternView.handoff.dirty, "B waits: the callback has not taken A")
        engine.pollAudioThread()
        #expect(engine.patternView.handoff.dirty, "no flush while the callback is stalled")
        _ = OfflineRender.render(engine.makeExportSnapshot(dry: false),
                                 trackIndices: [Self.kickIndex], steps: 2, repetitions: 1,
                                 tail: .loop, output: .mix)
        engine.pollAudioThread()
        let want = Self.signature(engine.patternView.pending)

        // The callback resumes: two boundaries with a poll between.
        gdsp_malloc_counter_begin()
        rig.render(samples: S)
        let n1 = gdsp_malloc_counter_end()
        engine.pollAudioThread()
        #expect(!engine.patternView.handoff.dirty, "the poll publishes B once A is taken")
        gdsp_malloc_counter_begin()
        rig.render(samples: S)
        let n2 = gdsp_malloc_counter_end()
        #expect(n1 == 0 && n2 == 0, "resumed blocks allocated or freed \(n1) + \(n2) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == want,
                "both edits play after the stall")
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
                engine.pollAudioThread()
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
        rig.render(samples: S)                    // adopts and acknowledges the 8-step pattern
        #expect(engine.renderedPatternForTesting.masterLength == 8)
        engine.undo()
        let afterUndo = Self.signature(pv.pending)
        #expect(pv.masterLength == 16)
        gdsp_malloc_counter_begin()
        rig.render(samples: S)                    // next step boundary, no poll in between
        let n1 = gdsp_malloc_counter_end()
        #expect(n1 == 0, "the undo swap allocated or freed \(n1) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == afterUndo,
                "the undo plays whole at the next boundary, not its length change alone")
        #expect(!pv.handoff.dirty, "nothing of the undo is left waiting")

        // 2. A brush onto a Euclidean row converts it to Manual and sets
        //    the cell; both land in the same publish.
        pv.setRhythmMode(track: "snare", mode: .euclidean(EuclideanGenerator(k: 3, n: pv.masterLength)))
        rig.render(samples: S)                    // adopts and acknowledges the Euclidean row
        let cell = (0..<pv.masterLength).first { !pv.isStepActive(track: "snare", step: $0) }!
        pv.applyBrush(track: "snare", step: cell, active: true)
        let afterBrush = Self.signature(pv.pending)
        gdsp_malloc_counter_begin()
        rig.render(samples: S)
        let n2 = gdsp_malloc_counter_end()
        #expect(n2 == 0, "the brush swap allocated or freed \(n2) times")
        #expect(Self.signature(engine.renderedPatternForTesting) == afterBrush,
                "the brushed cell plays at the next boundary with the conversion")
        #expect(!pv.handoff.dirty, "nothing of the brush is left waiting")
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
        let writer = Thread {
            for n in 1...rounds {
                // Wait for the reader to acknowledge the previous round.
                while gdsp_atomic_load(flag) != -(n - 1) && n > 1 {}
                for i in 0..<1024 { data[i] = n }
                gdsp_atomic_store(flag, n)   // release: publishes data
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
}
