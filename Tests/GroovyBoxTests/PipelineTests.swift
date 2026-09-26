import Testing
import Foundation
import AVFoundation
@testable import GroovyBox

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
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": PitchSweepDrum().defaultParams])

        let meterState = MeterState()
        var lfos = (0..<4).map { _ in LFO() }
        var lfoModulation = (0..<Const.tracks.count).map { _ in FXModulation() }
        Self.withStereoABL(frameCount: frameCount) { ablPtr, leftPtr, _ in
            sequencerRender(
                buffer: ablPtr, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                voicePool: &voicePool, sampleCache: cache,
                currentStep: &currentStep, trackFX: &trackFX,
                lfos: lfos,
                lfoModulation: &lfoModulation,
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

        var lfoModulation = (0..<Const.tracks.count).map { _ in FXModulation() }
        Self.withStereoABL(frameCount: frameCount) { ablPtr, _, _ in
            sequencerRender(
                buffer: ablPtr, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                voicePool: &voicePool, sampleCache: cache,
                currentStep: &currentStep, trackFX: &trackFX,
                lfos: (0..<4).map { _ in LFO() },
                lfoModulation: &lfoModulation,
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
                     fadeRamp: fadeRamp, frameCount: frameCount)

        #expect(voicePool.voices[0].isActive, "Voice should still be active after first block")
        #expect(voicePool.voices[0].triggerFrame == 1500 - 1024,
                "triggerFrame should carry forward: expected \(1500 - 1024), got \(voicePool.voices[0].triggerFrame)")

        // Second render: triggerFrame is now 476, voice should render starting at frame 476
        trackBufL[0] = [Float](repeating: 0, count: frameCount)
        trackBufR[0] = [Float](repeating: 0, count: frameCount)
        renderVoices(voicePool: &voicePool, trackBufL: &trackBufL, trackBufR: &trackBufR,
                     tempBuf: &tempBuf, panBufL: &panBufL, panBufR: &panBufR,
                     fadeRamp: fadeRamp, frameCount: frameCount)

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
                        userParams: ["kick": PitchSweepDrum().defaultParams])

        let meterState = MeterState()
        let modMonitor = ModulationMonitorState()
        var lfos = (0..<4).map { _ in LFO() }
        var lfoModulation = (0..<Const.tracks.count).map { _ in FXModulation() }
        for block in 0..<100 {
            Self.withStereoABL(frameCount: frameCount) { ablPtr, _, _ in
                sequencerRender(
                    buffer: ablPtr, frameCount: frameCount,
                    position: &position, pattern: &pattern,
                    pendingPattern: pattern, needsSwap: &needsSwap,
                    voicePool: &voicePool, sampleCache: cache,
                    currentStep: &currentStep, trackFX: &trackFX,
                    lfos: lfos,
                    lfoModulation: &lfoModulation,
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
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].gain = 5.0

        let frameCount = 1024
        let tc = Const.tracks.count
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }

        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": PitchSweepDrum().defaultParams])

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
            var lfoModulation = (0..<tc).map { _ in FXModulation() }
            var peak: Float = 0
            for _ in 0..<blocks {
                Self.withStereoABL(frameCount: frameCount) { ablPtr, leftPtr, _ in
                    sequencerRender(
                        buffer: ablPtr, frameCount: frameCount,
                        position: &position, pattern: &pattern,
                        pendingPattern: pattern, needsSwap: &needsSwap,
                        voicePool: &voicePool, sampleCache: cache,
                        currentStep: &currentStep, trackFX: &trackFX,
                        lfos: lfos,
                        lfoModulation: &lfoModulation,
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
}
