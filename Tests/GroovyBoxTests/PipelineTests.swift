import Testing
import Foundation
import AVFoundation
@testable import GroovyBox
import GroovyDSP

/// Percussion stub whose first sample is non-zero, so the first non-zero
/// output sample marks the trigger exactly.
private struct OnsetHit: SynthEngine {
    let name = "OnsetHit"
    let subtitle = "test"
    let defaultParams: [String: Double] = [:]
    let paramRanges: [String: ClosedRange<Double>] = [:]
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        (0..<sampleCount).map { Float(0.5 * exp(-Double($0) / 2000)) }
    }
}

@Suite("Pipeline Tests")
struct PipelineTests {

    /// Helper to create a stereo AudioBufferList suitable for testing.
    private static func withStereoABL(
        frameCount: Int,
        body: (UnsafeMutablePointer<AudioBufferList>,
               UnsafeMutablePointer<Float>,
               UnsafeMutablePointer<Float>) -> Void
    ) {
        let leftBuf = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        let rightBuf = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        leftBuf.initialize(repeating: 0, count: frameCount)
        rightBuf.initialize(repeating: 0, count: frameCount)
        defer { leftBuf.deallocate(); rightBuf.deallocate() }

        let byteSize = UInt32(frameCount * MemoryLayout<Float>.size)
        // AudioBufferList has 1 AudioBuffer inline; we need space for 2
        let ablSize = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        let ablPtr = rawPtr.bindMemory(to: AudioBufferList.self, capacity: 1)
        ablPtr.pointee.mNumberBuffers = 2

        // Write buffer descriptors via UnsafeMutableAudioBufferListPointer
        let bufs = UnsafeMutableAudioBufferListPointer(ablPtr)
        bufs[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize,
                              mData: UnsafeMutableRawPointer(leftBuf))
        bufs[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize,
                              mData: UnsafeMutableRawPointer(rightBuf))

        body(ablPtr, leftBuf, rightBuf)
    }

    @Test("Pipeline produces non-silent output for active pattern")
    func nonSilentOutput() {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = CachedTestEngine()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].gain = 1.0
        pattern.tracks[0].velocities[0] = 1.0

        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.step = -1
        position.sampleInStep = position.stepSamples
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        var masterFX = FXState()
        let tc = Const.tracks.count
        let frameCount = 1024
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var tempBuf = [Float](repeating: 0, count: frameCount)
        var panBufL = [Float](repeating: 0, count: frameCount)
        var panBufR = [Float](repeating: 0, count: frameCount)
        var masterBufL = [Float](repeating: 0, count: frameCount)
        var masterBufR = [Float](repeating: 0, count: frameCount)
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }
        var trackDelays = (0..<Const.tracks.count).map { _ in DelayProcessor() }
        var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }

        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": CachedTestEngine().defaultParams])

        let meterState = MeterState()
        var lfos = (0..<4).map { _ in LFO() }
        let modTable = ModOffsetTable(trackCount: Const.tracks.count)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
        Self.withStereoABL(frameCount: frameCount) { ablPtr, leftPtr, _ in
            sequencerRender(
                buffer: ablPtr, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                voicePool: &voicePool, sampleCache: cache, streaming: nil,
                currentStep: &currentStep, trackFX: &trackFX,
                lfos: lfos,
                modTable: modTable,
                mixRamps: &mixRamps,
                modMonitor: ModulationMonitorState(),
                trackDelays: &trackDelays,
                trackReverbs: &trackReverbs,
                masterFX: &masterFX, masterBusChain: MasterBusChain(),
                trackBufL: &trackBufL,
                trackBufR: &trackBufR, tempBuf: &tempBuf,
                panBufL: &panBufL, panBufR: &panBufR,
                masterL: &masterBufL, masterR: &masterBufR,
                fadeRamp: fadeRamp,
                meterState: meterState
            )

            var peak: Float = 0
            for i in 0..<frameCount { peak = max(peak, abs(leftPtr[i])) }
            #expect(peak > 0.001, "Pipeline should produce non-silent output, got peak \(String(describing: peak))")
        }
    }

    @Test("Stem B of a drifted multi-stem track triggers the drifted sample")
    func stemBPlaysDriftedSample() throws {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = DriftTestHit()
        pattern.tracks[0].timbreDrift = 0.8
        pattern.tracks[0].panSpread = 0.6
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].stemA = [true] + [Bool](repeating: false, count: 15)
        pattern.tracks[0].stemB = [true] + [Bool](repeating: false, count: 15)

        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.step = -1
        position.sampleInStep = position.stepSamples
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        var masterFX = FXState()
        let tc = Const.tracks.count
        let frameCount = 1024
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var tempBuf = [Float](repeating: 0, count: frameCount)
        var panBufL = [Float](repeating: 0, count: frameCount)
        var panBufR = [Float](repeating: 0, count: frameCount)
        var masterBufL = [Float](repeating: 0, count: frameCount)
        var masterBufR = [Float](repeating: 0, count: frameCount)
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }
        var trackDelays = (0..<Const.tracks.count).map { _ in DelayProcessor() }
        var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }

        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        cache.waitUntilIdle()
        let plain = try #require(cache.hitSample(for: "kick"))
        let drifted = try #require(cache.hitSample(for: "kick", drifted: true))
        #expect(plain !== drifted)

        let modTable = ModOffsetTable(trackCount: Const.tracks.count)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
        Self.withStereoABL(frameCount: frameCount) { ablPtr, _, _ in
            sequencerRender(
                buffer: ablPtr, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                voicePool: &voicePool, sampleCache: cache, streaming: nil,
                currentStep: &currentStep, trackFX: &trackFX,
                lfos: (0..<4).map { _ in LFO() },
                modTable: modTable,
                mixRamps: &mixRamps,
                modMonitor: ModulationMonitorState(),
                trackDelays: &trackDelays,
                trackReverbs: &trackReverbs,
                masterFX: &masterFX, masterBusChain: MasterBusChain(),
                trackBufL: &trackBufL,
                trackBufR: &trackBufR, tempBuf: &tempBuf,
                panBufL: &panBufL, panBufR: &panBufR,
                masterL: &masterBufL, masterR: &masterBufR,
                fadeRamp: fadeRamp,
                meterState: MeterState()
            )
        }

        let kickVoices = voicePool.voices.filter { $0.isActive && $0.trackIndex == 0 }
        let stemA = try #require(kickVoices.first { $0.pan < 0 })
        let stemB = try #require(kickVoices.first { $0.pan > 0 })
        #expect(stemA.sample === plain)
        #expect(stemB.sample === drifted)
    }

    @Test("Voices with groove offset beyond block boundary are not stuck")
    func grooveOffsetCarryForward() {
        // Regression: voices triggered with triggerFrame >= frameCount were
        // permanently stuck (never rendered, never deactivated), exhausting the pool.
        var voicePool = VoicePool()
        let sample: [Float] = [Float](repeating: 0.5, count: 100)

        // Activate a voice that triggers beyond the current block
        _ = voicePool.activate(trackIndex: 0, sample: sample, velocity: 1.0,
                                gain: 1.0, pan: 0, triggerFrame: 1500)

        let frameCount = 1024
        let tc = 1
        var trackBufL = [[Float](repeating: 0, count: frameCount)]
        var trackBufR = [[Float](repeating: 0, count: frameCount)]
        var tempBuf = [Float](repeating: 0, count: frameCount)
        var panBufL = [Float](repeating: 0, count: frameCount)
        var panBufR = [Float](repeating: 0, count: frameCount)
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }

        // First render: voice should NOT render (trigger is beyond block)
        // but triggerFrame should be carried forward (reduced by frameCount)
        renderVoices(voicePool: &voicePool, trackBufL: &trackBufL, trackBufR: &trackBufR,
                     tempBuf: &tempBuf, panBufL: &panBufL, panBufR: &panBufR,
                     fadeRamp: fadeRamp,
                     mixRamps: [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count),
                     frameCount: frameCount)

        #expect(voicePool.voices[0].isActive, "Voice should still be active after first block")
        #expect(voicePool.voices[0].triggerFrame == 1500 - 1024,
                "triggerFrame should carry forward: expected \(1500 - 1024), got \(voicePool.voices[0].triggerFrame)")

        // Second render: triggerFrame is now 476, voice should render starting at frame 476
        trackBufL[0] = [Float](repeating: 0, count: frameCount)
        trackBufR[0] = [Float](repeating: 0, count: frameCount)
        renderVoices(voicePool: &voicePool, trackBufL: &trackBufL, trackBufR: &trackBufR,
                     tempBuf: &tempBuf, panBufL: &panBufL, panBufR: &panBufR,
                     fadeRamp: fadeRamp,
                     mixRamps: [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count),
                     frameCount: frameCount)

        // Frames 0-475 should be silent, 476+ should have signal
        for i in 0..<476 {
            #expect(trackBufL[0][i] == 0, "Should be silent before triggerFrame at \(i)")
        }
        #expect(trackBufL[0][476] != 0, "Should have signal at carried-forward triggerFrame")
    }

    @Test("Voice pool does not exhaust over many blocks with groove")
    func voicePoolNoExhaustion() {
        // Simulate 100 blocks with swing groove -- voices must not accumulate
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = CachedTestEngine()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].steps[2] = true
        pattern.tracks[0].steps[4] = true
        pattern.setGroove("Swing 65%")

        var position = SequencerPosition()
        position.reset(bpm: 200)  // high BPM to trigger more boundaries per block
        position.step = -1
        position.sampleInStep = position.stepSamples
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        var masterFX = FXState()
        let tc = Const.tracks.count
        let frameCount = 1024
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var tempBuf = [Float](repeating: 0, count: frameCount)
        var panBufL = [Float](repeating: 0, count: frameCount)
        var panBufR = [Float](repeating: 0, count: frameCount)
        var masterBufL = [Float](repeating: 0, count: frameCount)
        var masterBufR = [Float](repeating: 0, count: frameCount)
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }
        var trackDelays = (0..<Const.tracks.count).map { _ in DelayProcessor() }
        var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }

        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks,
                        userParams: ["kick": CachedTestEngine().defaultParams])

        let meterState = MeterState()
        let modMonitor = ModulationMonitorState()
        var lfos = (0..<4).map { _ in LFO() }
        let modTable = ModOffsetTable(trackCount: Const.tracks.count)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
        for block in 0..<100 {
            Self.withStereoABL(frameCount: frameCount) { ablPtr, _, _ in
                sequencerRender(
                    buffer: ablPtr, frameCount: frameCount,
                    position: &position, pattern: &pattern,
                    pendingPattern: pattern, needsSwap: &needsSwap,
                    voicePool: &voicePool, sampleCache: cache, streaming: nil,
                    currentStep: &currentStep, trackFX: &trackFX,
                    lfos: lfos,
                    modTable: modTable,
                    mixRamps: &mixRamps,
                    modMonitor: modMonitor,
                    trackDelays: &trackDelays,
                    trackReverbs: &trackReverbs,
                    masterFX: &masterFX, masterBusChain: MasterBusChain(),
                    trackBufL: &trackBufL,
                    trackBufR: &trackBufR, tempBuf: &tempBuf,
                    panBufL: &panBufL, panBufR: &panBufR,
                    masterL: &masterBufL, masterR: &masterBufR,
                    fadeRamp: fadeRamp,
                    meterState: meterState
                )
            }
            #expect(voicePool.activeCount < VoicePool.maxVoices,
                    "Voice pool exhausted at block \(block): \(voicePool.activeCount) active")
        }
    }

    @Test("Pipeline dynamics chain is active and reduces output")
    func outputBounded() {
        // The BusLimiter is a soft-knee envelope follower, not a hard clipper.
        // This test verifies the dynamics chain is wired in and processing audio
        // by checking that a bypassed chain produces higher peaks than an active one.
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = CachedTestEngine()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].gain = 5.0

        let frameCount = 1024
        let tc = Const.tracks.count
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }

        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": CachedTestEngine().defaultParams])

        func runBlocks(chain: MasterBusChain, blocks: Int) -> Float {
            var position = SequencerPosition()
            position.reset(bpm: 120)
            position.step = -1
            position.sampleInStep = position.stepSamples
            var voicePool = VoicePool()
            var needsSwap = false
            var currentStep = -1
            var trackFX = (0..<tc).map { _ in FXState() }
            var masterFX = FXState()
            var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
            var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
            var tempBuf = [Float](repeating: 0, count: frameCount)
            var panBufL = [Float](repeating: 0, count: frameCount)
            var panBufR = [Float](repeating: 0, count: frameCount)
            var masterBufL = [Float](repeating: 0, count: frameCount)
            var masterBufR = [Float](repeating: 0, count: frameCount)
            var trackDelays = (0..<tc).map { _ in DelayProcessor() }
            var trackReverbs: [ReverbProcessor] = (0..<tc).map { _ in ReverbProcessor() }
            let meterState = MeterState()
            let modMonitor = ModulationMonitorState()

            var lfos = (0..<4).map { _ in LFO() }
            let modTable = ModOffsetTable(trackCount: tc)
            var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: tc)
            var peak: Float = 0
            for _ in 0..<blocks {
                Self.withStereoABL(frameCount: frameCount) { ablPtr, leftPtr, _ in
                    sequencerRender(
                        buffer: ablPtr, frameCount: frameCount,
                        position: &position, pattern: &pattern,
                        pendingPattern: pattern, needsSwap: &needsSwap,
                        voicePool: &voicePool, sampleCache: cache, streaming: nil,
                        currentStep: &currentStep, trackFX: &trackFX,
                        lfos: lfos,
                        modTable: modTable,
                        mixRamps: &mixRamps,
                        modMonitor: modMonitor,
                        trackDelays: &trackDelays,
                        trackReverbs: &trackReverbs,
                        masterFX: &masterFX, masterBusChain: chain,
                        trackBufL: &trackBufL,
                        trackBufR: &trackBufR, tempBuf: &tempBuf,
                        panBufL: &panBufL, panBufR: &panBufR,
                        masterL: &masterBufL, masterR: &masterBufR,
                        fadeRamp: fadeRamp,
                        meterState: meterState
                    )
                    for i in 0..<frameCount { peak = max(peak, abs(leftPtr[i])) }
                }
            }
            return peak
        }

        let bypassedChain = MasterBusChain()
        bypassedChain.effects = [BusCompressor(), BusLimiter()]
        for effect in bypassedChain.effects { effect.bypass = true }

        let activeChain = MasterBusChain()
        activeChain.effects = [BusCompressor(), BusLimiter()]

        let bypassedPeak = runBlocks(chain: bypassedChain, blocks: 5)
        let activePeak = runBlocks(chain: activeChain, blocks: 5)

        #expect(activePeak < bypassedPeak,
                "Active dynamics chain should reduce peaks: active=\(activePeak) bypassed=\(bypassedPeak)")
        // The live soft clip (restored in Task 1) correctly caps all output at
        // Const.softClipCeiling (0.98) even when the bus chain is fully bypassed.
        // The gain=5 signal saturates the soft clip, so bypassedPeak sits at
        // the ceiling rather than exceeding 1.0.
        #expect(bypassedPeak > 0.9,
                "Bypassed chain with gain=5 should saturate soft clip near ceiling (got \(bypassedPeak))")
        #expect(bypassedPeak <= Const.softClipCeiling + 0.001,
                "Bypassed peak \(bypassedPeak) should not exceed soft-clip ceiling \(Const.softClipCeiling)")
    }

    // MARK: - LFO wiring through sequencerRender

    /// One kick sample cache shared by the wiring tests, so a bound and an
    /// unbound run play the identical sample (rendering is not
    /// deterministic across caches).
    private static func kickCache(_ pattern: SequencerPattern) -> SampleCache {
        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": CachedTestEngine().defaultParams])
        cache.waitUntilIdle()
        return cache
    }

    private static func kickPattern() -> SequencerPattern {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = CachedTestEngine()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].gain = 1.0
        pattern.tracks[0].velocities[0] = 1.0
        return pattern
    }

    /// Renders `blocks` blocks of a single kick hit on track 0 through
    /// `sequencerRender` and returns track 0's post-FX output (after delay
    /// and reverb), L then R per block. When `binding` is set, LFO 0
    /// (square, slow, phase 0, so its output stays -1 for the whole render)
    /// drives that target at `amount` with `polarity`.
    private static func renderTrackZero(binding: ModTarget?,
                                        fx: TrackFXUIState = TrackFXUIState(),
                                        cache: SampleCache,
                                        blocks: Int = 24,
                                        amount: Double = 1,
                                        polarity: LFOPolarity = .bipolar,
                                        phaseOffset: Double = 0) -> [Float] {
        var pattern = kickPattern()
        let frameCount = 1024
        let tc = Const.tracks.count
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }

        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.step = -1
        position.sampleInStep = position.stepSamples
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<tc).map { _ in FXState() }
        var masterFX = FXState()
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var tempBuf = [Float](repeating: 0, count: frameCount)
        var panBufL = [Float](repeating: 0, count: frameCount)
        var panBufR = [Float](repeating: 0, count: frameCount)
        var masterBufL = [Float](repeating: 0, count: frameCount)
        var masterBufR = [Float](repeating: 0, count: frameCount)
        var trackDelays = (0..<tc).map { _ in DelayProcessor() }
        var trackReverbs: [ReverbProcessor] = (0..<tc).map { _ in ReverbProcessor() }
        trackDelays[0].updateType(Int(fx.delayType), sampleRate: Const.sampleRate)
        trackDelays[0].updateParams(fx.delayParams(bpm: 120))
        trackReverbs[0].updateType(Int(fx.reverbType), sampleRate: Const.sampleRate)
        trackReverbs[0].updateParams(fx.reverbParams)

        let lfos = (0..<4).map { _ in LFO() }
        lfos[0].enabled = true
        lfos[0].shape = .square
        lfos[0].polarity = polarity
        lfos[0].phaseOffset = phaseOffset
        lfos[0].rateHz = 0.05   // half-cycle = 10 s: output stays -1
        if let binding {
            lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: binding), amount: amount)]
        }
        let modTable = ModOffsetTable(trackCount: tc)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: tc)
        let chain = MasterBusChain()
        chain.effects = []
        let meterState = MeterState()
        let modMonitor = ModulationMonitorState()

        var out: [Float] = []
        out.reserveCapacity(blocks * frameCount * 2)
        for _ in 0..<blocks {
            Self.withStereoABL(frameCount: frameCount) { ablPtr, _, _ in
                sequencerRender(
                    buffer: ablPtr, frameCount: frameCount,
                    position: &position, pattern: &pattern,
                    pendingPattern: pattern, needsSwap: &needsSwap,
                    voicePool: &voicePool, sampleCache: cache, streaming: nil,
                    currentStep: &currentStep, trackFX: &trackFX,
                    lfos: lfos,
                    modTable: modTable,
                    mixRamps: &mixRamps,
                    modMonitor: modMonitor,
                    trackDelays: &trackDelays,
                    trackReverbs: &trackReverbs,
                    masterFX: &masterFX, masterBusChain: chain,
                    trackBufL: &trackBufL,
                    trackBufR: &trackBufR, tempBuf: &tempBuf,
                    panBufL: &panBufL, panBufR: &panBufR,
                    masterL: &masterBufL, masterR: &masterBufR,
                    fadeRamp: fadeRamp,
                    meterState: meterState
                )
            }
            out += trackBufL[0]
            out += trackBufR[0]
        }
        return out
    }

    private static func energy(_ x: [Float]) -> Float {
        x.reduce(0) { $0 + $1 * $1 }
    }

    /// Energy of the difference between two renders, relative to the
    /// reference energy. 0 for identical renders.
    private static func relativeDifference(_ a: [Float], _ b: [Float]) -> Float {
        let diff = zip(a, b).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        return diff / max(energy(b), 1e-12)
    }

    @Test("Gain binding at LFO -1 lowers the track level (computeMixRamps wired)")
    func gainBindingChangesLevel() {
        let cache = Self.kickCache(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, cache: cache)
        let bound = Self.renderTrackZero(binding: .gain, cache: cache)
        #expect(Self.energy(unbound) > 0.01, "kick must be audible")
        #expect(Self.energy(bound) < 0.9 * Self.energy(unbound),
                "gain at -1 must lower the level: bound=\(Self.energy(bound)) unbound=\(Self.energy(unbound))")
    }

    @Test("Unipolar gain binding at LFO -1 leaves the level at the knob")
    func unipolarGainStaysAtKnob() {
        let cache = Self.kickCache(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, cache: cache)
        let uni = Self.renderTrackZero(binding: .gain, cache: cache, amount: 1, polarity: .unipolar)
        let bi = Self.renderTrackZero(binding: .gain, cache: cache, amount: 1, polarity: .bipolar)
        #expect(Self.relativeDifference(uni, unbound) < 1e-9, "unipolar at -1 adds nothing")
        #expect(Self.energy(bi) < 0.9 * Self.energy(unbound), "bipolar at -1 lowers the level")
    }

    @Test("Unipolar gain binding at negative amount with LFO at +1 does not exceed the knob level")
    func unipolarNegativeGainBelowKnob() {
        let cache = Self.kickCache(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, cache: cache)
        // phaseOffset 0.5 holds the square LFO at +1 for the whole render.
        let neg = Self.renderTrackZero(binding: .gain, cache: cache, amount: -1,
                                       polarity: .unipolar, phaseOffset: 0.5)
        #expect(Self.energy(unbound) > 0.01, "kick must be audible")
        #expect(Self.energy(neg) <= Self.energy(unbound), "negative unipolar must not exceed the knob level")
        #expect(Self.energy(neg) < 0.9 * Self.energy(unbound), "and should actually lower it")
    }

    @Test("dlMix binding changes the output (delay applyModulation wired)")
    func delayMixBindingChangesOutput() {
        var fx = TrackFXUIState()
        fx.delayType = 2   // BBD
        fx.dlFeedback = 0.5
        fx.dlMix = 0.5
        let cache = Self.kickCache(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, fx: fx, cache: cache)
        let unbound2 = Self.renderTrackZero(binding: nil, fx: fx, cache: cache)
        let bound = Self.renderTrackZero(binding: .dlMix, fx: fx, cache: cache)
        #expect(Self.energy(unbound) > 0.01, "kick must be audible")
        let noise = Self.relativeDifference(unbound2, unbound)
        let change = Self.relativeDifference(bound, unbound)
        #expect(change > 0.05 && change > 10 * noise, "change=\(change) run-to-run=\(noise)")
    }

    @Test("rvMix binding changes the output (reverb applyModulation wired)")
    func reverbMixBindingChangesOutput() {
        var fx = TrackFXUIState()
        fx.reverbType = 1   // FDN
        fx.rvMix = 0.5
        let cache = Self.kickCache(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, fx: fx, cache: cache)
        let unbound2 = Self.renderTrackZero(binding: nil, fx: fx, cache: cache)
        let bound = Self.renderTrackZero(binding: .rvMix, fx: fx, cache: cache)
        #expect(Self.energy(unbound) > 0.01, "kick must be audible")
        let noise = Self.relativeDifference(unbound2, unbound)
        let change = Self.relativeDifference(bound, unbound)
        #expect(change > 0.05 && change > 10 * noise, "change=\(change) run-to-run=\(noise)")
    }

    // MARK: - Streamed (Waveguide) tracks through sequencerRender

    private static func waveguideKickPattern() -> SequencerPattern {
        var pattern = kickPattern()
        pattern.tracks[0].engine = WaveguideEngine()
        return pattern
    }

    /// Renders `blocks` blocks of `pattern` and returns the master left
    /// channel. `afterBlock` runs after each block (block index, pattern,
    /// voice pool) so a test can change the pattern mid-run.
    /// Frames per block in `renderMaster`.
    static let renderMasterBlockFrames = 1024

    static func renderMaster(
        pattern initial: SequencerPattern, cache: SampleCache, streaming: StreamingVoices?,
        blocks: Int, bpm: Double = 120, lfos: [LFO] = (0..<4).map { _ in LFO() },
        afterBlock: (Int, inout SequencerPattern, VoicePool) -> Void = { _, _, _ in }
    ) -> [Float] {
        var pattern = initial
        let frameCount = renderMasterBlockFrames
        let tc = Const.tracks.count
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }
        var position = SequencerPosition()
        position.reset(bpm: bpm)
        position.step = -1
        position.sampleInStep = position.stepSamples
        // As SequencerEngine.start(): bake the groove into sample offsets.
        pattern.recomputeGrooveSamples(stepSamples: position.stepSamples)
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<tc).map { _ in FXState() }
        var masterFX = FXState()
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var tempBuf = [Float](repeating: 0, count: frameCount)
        var panBufL = [Float](repeating: 0, count: frameCount)
        var panBufR = [Float](repeating: 0, count: frameCount)
        var masterBufL = [Float](repeating: 0, count: frameCount)
        var masterBufR = [Float](repeating: 0, count: frameCount)
        var trackDelays = (0..<tc).map { _ in DelayProcessor() }
        var trackReverbs: [ReverbProcessor] = (0..<tc).map { _ in ReverbProcessor() }
        let modTable = ModOffsetTable(trackCount: tc)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: tc)
        let chain = MasterBusChain()
        chain.effects = []
        let meterState = MeterState()
        let modMonitor = ModulationMonitorState()
        var out: [Float] = []
        for block in 0..<blocks {
            Self.withStereoABL(frameCount: frameCount) { ablPtr, leftPtr, _ in
                sequencerRender(
                    buffer: ablPtr, frameCount: frameCount,
                    position: &position, pattern: &pattern,
                    pendingPattern: pattern, needsSwap: &needsSwap,
                    voicePool: &voicePool, sampleCache: cache, streaming: streaming,
                    currentStep: &currentStep, trackFX: &trackFX,
                    lfos: lfos,
                    modTable: modTable,
                    mixRamps: &mixRamps,
                    modMonitor: modMonitor,
                    trackDelays: &trackDelays,
                    trackReverbs: &trackReverbs,
                    masterFX: &masterFX, masterBusChain: chain,
                    trackBufL: &trackBufL,
                    trackBufR: &trackBufR, tempBuf: &tempBuf,
                    panBufL: &panBufL, panBufR: &panBufR,
                    masterL: &masterBufL, masterR: &masterBufR,
                    fadeRamp: fadeRamp,
                    meterState: meterState
                )
                out += Array(UnsafeBufferPointer(start: leftPtr, count: frameCount))
            }
            afterBlock(block, &pattern, voicePool)
        }
        return out
    }

    /// Every streamed engine, by name (the registry).
    static let streamedNames = StreamedEngines.registry.map(\.name)

    static func engine(named name: String) -> any SynthEngine {
        SynthEngines.all.first { $0.name == name }!
    }

    /// The kick pattern with `name`'s engine on track 0, and its cache
    /// publishing a streamed setup.
    private static func streamedKick(_ name: String) -> (SequencerPattern, SampleCache, StreamingVoices) {
        var pattern = kickPattern()
        pattern.tracks[0].engine = engine(named: name)
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        cache.waitUntilIdle()
        return (pattern, cache, streaming)
    }

    @Test("A streamed track is audible through the stream (gdsp_render wired)",
          arguments: streamedNames)
    func streamedTrackIsAudibleThroughStream(name: String) {
        let (pattern, cache, streaming) = Self.streamedKick(name)
        let e = Self.engine(named: name)
        #expect(streaming.lastSetups[0].engine == e.streamKind)
        #expect(cache.tonalHitSample(for: "kick", note: "C2") == nil)
        #expect(cache.hitSample(for: "kick") == nil)

        let streamed = Self.renderMaster(pattern: pattern, cache: cache, streaming: streaming, blocks: 1)
        let peak = streamed.map { abs($0) }.max() ?? 0
        #expect(peak > 0.001, "streamed \(name) must be audible, peak \(peak)")

        let none = Self.renderMaster(pattern: pattern, cache: cache, streaming: nil, blocks: 1)
        #expect(none.allSatisfy { $0 == 0 }, "without the stream the \(name) track is silent")
    }

    @Test("Default bass streams per-step notes on both KarplusStrong paths")
    func defaultBassStreamsNotes() throws {
        var pattern = SequencerPattern()
        let b = try #require(pattern.trackIndex(for: "bass"))
        #expect(pattern.tracks[b].engine.name == "KarplusStrong")
        for t in pattern.tracks.indices where t != b {
            pattern.tracks[t].steps = pattern.tracks[t].steps.map { _ in false }
        }
        pattern.tracks[b].gain = 1.0
        for (step, note) in [(0, "C1"), (8, "A3")] {      // additive, then KS loop
            pattern.tracks[b].steps[step] = true
            pattern.tracks[b].velocities[step] = 1.0
            pattern.tracks[b].notes[step] = note
        }
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        cache.waitUntilIdle()
        #expect(streaming.lastSetups[b].engine == Int32(GDSP_ENGINE_KARPLUS))
        #expect(cache.tonalHitSample(for: "bass", note: "C1") == nil)

        // 120 BPM: a step is 5512.5 samples; step 8 starts at 44100.
        let out = Self.renderMaster(pattern: pattern, cache: cache, streaming: streaming, blocks: 64)
        let first = Array(out[0..<20_000]), second = Array(out[44_100..<64_100])
        #expect(Self.energy(first) > 0.01, "C1 (additive) audible")
        #expect(Self.energy(second) > 0.01, "A3 (KS loop) audible")
    }

    /// Ruling J through `sequencerRender`: a DualOscNoise hit on track 0,
    /// then after block 0 the track switches to PitchSweepDrum (setup
    /// published, binding re-resolved as `setEngine` does). With `bound`,
    /// LFO 0 drives a PitchSweep-only key whose slot index is a live
    /// DualOsc target; the ringing DualOsc hit must not hear it.
    private static func engineSwitchRender(key: String?) -> [Float] {
        let (pattern, cache, streaming) = streamedKick("DualOscNoise")
        let lfos = (0..<4).map { _ in LFO() }
        if let key {
            var target = LFOTarget(trackIndex: 0, kind: .synth, param: key)
            StreamedEngines.resolve(&target, in: pattern)    // DualOsc lacks it: inactive
            lfos[0].enabled = true
            lfos[0].shape = .square
            lfos[0].rateHz = 0.01
            lfos[0].bindings = [LFOBinding(target: target, amount: 1)]
        }
        return renderMaster(pattern: pattern, cache: cache, streaming: streaming,
                            blocks: 12, lfos: lfos) { block, pattern, _ in
            guard block == 0 else { return }
            let ps = PitchSweepDrum()
            pattern.tracks[0].engine = ps
            streaming.publish(track: 0, setup: StreamedEngines.setup(engine: ps, params: ps.defaultParams,
                                                                     drift: 0, trackName: "kick"))
            var bindings = lfos[0].bindings
            for i in bindings.indices { StreamedEngines.resolve(&bindings[i].target, in: pattern) }
            lfos[0].bindings = bindings
        }
    }

    @Test("Engine switch: LFO offsets for the new engine skip the ringing old voice (ruling J)")
    func engineSwitchKeepsOffsetsOffOldVoice() throws {
        let (key, slot) = try #require(StreamedKitTests.crossSlot())
        let plain = Self.engineSwitchRender(key: nil)
        #expect(Self.energy(plain) > 0.01, "the DualOsc hit is audible")
        // The binding does resolve for PitchSweep after the switch.
        var probe = SequencerPattern()
        probe.tracks[0].engine = PitchSweepDrum()
        var t = LFOTarget(trackIndex: 0, kind: .synth, param: key)
        StreamedEngines.resolve(&t, in: probe)
        #expect(t.synthSlot == slot && t.synthEngine == Int32(GDSP_ENGINE_PITCHSWEEP))
        let bound = Self.engineSwitchRender(key: key)
        #expect(bound == plain, "PitchSweep \(key) offsets must not modulate the ringing DualOsc hit")
    }

    @Test("A synth binding changes a streamed track's output", arguments: streamedNames)
    func synthBindingChangesStreamedOutput(name: String) throws {
        // A 3 Hz full-depth sine on the engine's first LFO target.
        let e = Self.engine(named: name)
        let key = try #require(StreamedEngines.targetKeys(for: e)?.first)
        func run(bound: Bool) -> [Float] {
            let (pattern, cache, streaming) = Self.streamedKick(name)
            let lfos = (0..<4).map { _ in LFO() }
            if bound {
                var target = LFOTarget(trackIndex: 0, kind: .synth, param: key)
                StreamedEngines.resolve(&target, in: pattern)
                #expect(target.synthSlot >= 0, "\(name): \(key) resolves to a slot")
                lfos[0].enabled = true
                lfos[0].shape = .sine
                lfos[0].rateHz = 3
                lfos[0].bindings = [LFOBinding(target: target, amount: 1)]
            }
            return Self.renderMaster(pattern: pattern, cache: cache, streaming: streaming,
                                     blocks: 10, lfos: lfos)
        }
        let plain = run(bound: false), plainAgain = run(bound: false), bound = run(bound: true)
        #expect(Self.energy(plain) > 0.01, "\(name) must be audible")
        #expect(plain == plainAgain, "\(name): streamed renders are deterministic")
        // The baseline is bit-exact, so any difference is the binding. A
        // small floor: LayeredTransient's first target, smack_level, only
        // acts in the first ms of the hit, where the sine is near 0
        // (measured 0.0015).
        let change = Self.relativeDifference(bound, plain)
        #expect(change > 1e-4, "\(name): binding \(key) changed the output by \(change)")
    }

    @Test("A grooved streamed trigger lands where the cached one would")
    func groovedStreamedTriggerMatchesCachedTiming() {
        // Swing pushes step 1 late enough that its trigger lands past the
        // block it was scanned in. The cached reference is a hit whose
        // first sample is non-zero, so its onset is the trigger sample; the
        // streamed onset must sit the same distance after the trigger as an
        // unswung streamed hit does.
        func onsets(groove: String) -> (streamed: Int?, cached: Int?) {
            var pattern = Self.waveguideKickPattern()
            for i in 0..<16 { pattern.tracks[0].steps[i] = false }
            pattern.tracks[0].steps[1] = true
            pattern.tracks[0].velocities[1] = 1
            pattern.setGroove(groove)
            var cachedPattern = pattern
            cachedPattern.tracks[0].engine = OnsetHit()

            let streaming = StreamingVoices(sampleRate: Const.sampleRate)
            let streamCache = SampleCache()
            streamCache.streaming = streaming
            streamCache.renderAll(tracks: pattern.tracks, userParams: [:])
            let plainCache = SampleCache()
            plainCache.renderAll(tracks: cachedPattern.tracks, userParams: [:])

            let s = Self.renderMaster(pattern: pattern, cache: streamCache, streaming: streaming, blocks: 10)
            let c = Self.renderMaster(pattern: cachedPattern, cache: plainCache, streaming: nil, blocks: 10)
            return (s.firstIndex { $0 != 0 }, c.firstIndex { $0 != 0 })
        }
        let straight = onsets(groove: "Straight")
        let swung = onsets(groove: "Swing 65%")
        guard let ss = straight.streamed, let sc = straight.cached,
              let ws = swung.streamed, let wc = swung.cached else {
            Issue.record("missing onset: straight \(straight), swung \(swung)")
            return
        }
        // The swung trigger crosses a block boundary relative to its step.
        #expect(wc / 1024 > sc / 1024, "swing must push the trigger into a later block: \(sc) -> \(wc)")
        #expect(ws - wc == ss - sc, "streamed latency straight \(ss - sc), swung \(ws - wc)")
    }

    @Test("Switching a streamed track's engine mid-pattern plays new hits from the cache")
    func engineSwitchMidPatternUsesCache() {
        var pattern = Self.waveguideKickPattern()
        pattern.tracks[0].steps[2] = true
        pattern.tracks[0].velocities[2] = 1
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        cache.waitUntilIdle()

        var cachedVoicesAfterSwitch = 0
        var streamedVoicesAfterSwitch: Int32 = 0
        _ = Self.renderMaster(pattern: pattern, cache: cache, streaming: streaming, blocks: 14) { block, p, pool in
            if block == 0 {
                #expect(gdsp_active_voices(streaming.handle) == 1)
                #expect(pool.activeCount == 0)
                p.tracks[0].engine = CachedTestEngine()
                cache.invalidate(track: p.tracks[0], userParams: CachedTestEngine().defaultParams,
                                 resetDrift: true)
                cache.waitUntilIdle()
            }
            if block == 13 {
                cachedVoicesAfterSwitch = pool.voices.filter { $0.isActive && $0.trackIndex == 0 }.count
                streamedVoicesAfterSwitch = gdsp_active_voices(streaming.handle)
            }
        }
        // Step 2 (sample 11025, block 10) triggered through the cache; the
        // first streamed note is still ringing out and no new one started.
        #expect(cachedVoicesAfterSwitch == 1)
        #expect(streamedVoicesAfterSwitch == 1)
        #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_NONE))
    }
}
