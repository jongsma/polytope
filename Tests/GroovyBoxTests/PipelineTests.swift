import Testing
import Foundation
import AVFoundation
@testable import GroovyBox
import GroovyDSP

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
        pattern.tracks[0].engine = PitchSweepDrum()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].gain = 1.0
        pattern.tracks[0].velocities[0] = 1.0

        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.armForStart()
        var needsSwap = false
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        var masterFX = FXState()
        let filterBank = FilterBank(sampleRate: Const.sampleRate)
        let tc = Const.tracks.count
        let frameCount = 1024
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var masterBufL = [Float](repeating: 0, count: frameCount)
        var masterBufR = [Float](repeating: 0, count: frameCount)
        var trackDelays = (0..<Const.tracks.count).map { _ in DelayProcessor() }
        var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }

        let (_, streaming) = Self.kickStream(pattern)

        let meterState = MeterState()
        var lfos = (0..<4).map { _ in LFO() }
        let modTable = ModOffsetTable(trackCount: Const.tracks.count)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
        Self.withStereoABL(frameCount: frameCount) { ablPtr, leftPtr, _ in
            sequencerRender(
                buffer: ablPtr, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                streaming: streaming,
                trackFX: &trackFX,
                lfos: lfos,
                modTable: modTable,
                mixRamps: &mixRamps,
                modMonitor: ModulationMonitorState(),
                trackDelays: trackDelays,
                trackReverbs: trackReverbs,
                masterFX: &masterFX, filterBank: filterBank, masterBusChain: MasterBusChain(),
                trackBufL: &trackBufL,
                trackBufR: &trackBufR,
                masterL: &masterBufL, masterR: &masterBufR,
                meterState: meterState
            )

            var peak: Float = 0
            for i in 0..<frameCount { peak = max(peak, abs(leftPtr[i])) }
            #expect(peak > 0.001, "Pipeline should produce non-silent output, got peak \(String(describing: peak))")
        }
    }

    /// One calibrated streamed hit of a track-0 setup's base (or drifted)
    /// params, as the voice renders it for the track's hit `k` (bank seed
    /// k and its level scale, A8): no note, velocity 1.
    private static func streamedHit(_ setup: GDSPTrackSetup, drifted: Bool, k: Int, frames: Int) -> [Float] {
        var p = drifted ? setup.drifted : setup.base
        let gain = drifted
            ? withUnsafeBytes(of: setup.gainDrifted) { $0.bindMemory(to: Float.self)[0] }
            : withUnsafeBytes(of: setup.gain) { $0.bindMemory(to: Float.self)[0] }
        let scale = drifted
            ? withUnsafeBytes(of: setup.seedScaleDrifted) { $0.bindMemory(to: Float.self)[k] }
            : withUnsafeBytes(of: setup.seedScale) { $0.bindMemory(to: Float.self)[k] }
        var out = [Float](repeating: 0, count: frames)
        out.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(setup.engine, &p, 0, k == 0 ? gain : gain * scale,
                                StreamedEngines.bankSeed(track: 0, k: k),
                                Int32(Const.sampleRate), b.baseAddress!, Int32(frames))
        }
        return out
    }

    @Test("Stem B of a drifted multi-stem track triggers the drifted sample")
    func stemBPlaysDriftedSample() {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = PitchSweepDrum()
        pattern.tracks[0].timbreDrift = 0.8
        pattern.tracks[0].panSpread = 0.6
        pattern.tracks[0].steps[0] = true
        // The expected hits below are at full velocity.
        pattern.tracks[0].velocities[0] = 1.0
        pattern.tracks[0].stemA = [true] + [Bool](repeating: false, count: 15)
        pattern.tracks[0].stemB = [true] + [Bool](repeating: false, count: 15)

        let (_, streaming) = Self.kickStream(pattern)
        let setup = streaming.lastSetups[0]
        // Stem A is the track's hit 0 (bank seed 0), stem B its hit 1 (A8).
        let plain = Self.streamedHit(setup, drifted: false, k: 0, frames: 1024)
        let drifted = Self.streamedHit(setup, drifted: true, k: 1, frames: 1024)
        let plainB = Self.streamedHit(setup, drifted: false, k: 1, frames: 1024)
        #expect(zip(plainB, drifted).map { abs($0 - $1) }.max()! > 1e-3,
                "the drifted hit differs from the plain one")

        // Pan law per voice: stem A at -spread, stem B at +spread. The left
        // channel is A's plain hit at full level plus B's drifted hit at
        // 1 - spread, through the soft clip (no bus effects).
        let spread = pattern.tracks[0].panSpread
        let out = Self.renderMaster(pattern: pattern, streaming: streaming, blocks: 1)
        var worst: Float = 0
        var worstIfBPlain: Float = 0
        for i in 0..<1024 {
            let expected = tanh(plain[i] * min(1, 1 + spread) + drifted[i] * min(1, 1 - spread))
                * Const.softClipCeiling
            let ifBPlain = tanh(plain[i] * min(1, 1 + spread) + plainB[i] * min(1, 1 - spread))
                * Const.softClipCeiling
            worst = max(worst, abs(out[i] - expected))
            worstIfBPlain = max(worstIfBPlain, abs(out[i] - ifBPlain))
        }
        #expect(worst < 1e-4, "stem B must play the drifted hit, diff \(worst)")
        #expect(worstIfBPlain > 1e-3, "and not the plain one, diff \(worstIfBPlain)")
    }

    @Test("Pipeline dynamics chain is active and reduces output")
    func outputBounded() {
        // The BusLimiter is a soft-knee envelope follower, not a hard clipper.
        // This test verifies the dynamics chain is wired in and processing audio
        // by checking that a bypassed chain produces higher peaks than an active one.
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = PitchSweepDrum()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].gain = 5.0

        let frameCount = 1024
        let tc = Const.tracks.count

        let (_, streaming) = Self.kickStream(pattern)

        func runBlocks(chain: MasterBusChain, blocks: Int) -> Float {
            streaming.reset()
            var position = SequencerPosition()
            position.reset(bpm: 120)
            position.armForStart()
            var needsSwap = false
            var trackFX = (0..<tc).map { _ in FXState() }
            var masterFX = FXState()
            let filterBank = FilterBank(sampleRate: Const.sampleRate)
            var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
            var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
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
                        streaming: streaming,
                        trackFX: &trackFX,
                        lfos: lfos,
                        modTable: modTable,
                        mixRamps: &mixRamps,
                        modMonitor: modMonitor,
                        trackDelays: trackDelays,
                        trackReverbs: trackReverbs,
                        masterFX: &masterFX, filterBank: filterBank, masterBusChain: chain,
                        trackBufL: &trackBufL,
                        trackBufR: &trackBufR,
                        masterL: &masterBufL, masterR: &masterBufR,
                        meterState: meterState
                    )
                    for i in 0..<frameCount { peak = max(peak, abs(leftPtr[i])) }
                }
            }
            return peak
        }

        let bypassedChain = MasterBusChain()
        bypassedChain.effects = [BusCompressor(), BusLimiter()]
        bypassedChain.edit { c in
            for i in c.bypass.indices { c.setBypass(true, at: i, resetOnEnable: false) }
        }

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

    /// One streamed kick shared by a test's runs, so a bound and an unbound
    /// run start from the same published setup.
    private static func kickStream(_ pattern: SequencerPattern) -> (StreamedSetupPublisher, StreamingVoices) {
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: pattern.tracks, userParams: [:])
        publisher.waitUntilIdle()
        return (publisher, streaming)
    }

    private static func kickPattern() -> SequencerPattern {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = PitchSweepDrum()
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
                                        streaming: StreamingVoices,
                                        blocks: Int = 24,
                                        amount: Double = 1,
                                        polarity: LFOPolarity = .bipolar,
                                        phaseOffset: Double = 0) -> [Float] {
        var pattern = kickPattern()
        streaming.reset()    // no voice rings over from an earlier run
        let frameCount = 1024
        let tc = Const.tracks.count

        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.armForStart()
        var needsSwap = false
        var trackFX = (0..<tc).map { _ in FXState() }
        var masterFX = FXState()
        let filterBank = FilterBank(sampleRate: Const.sampleRate)
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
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
                    streaming: streaming,
                    trackFX: &trackFX,
                    lfos: lfos,
                    modTable: modTable,
                    mixRamps: &mixRamps,
                    modMonitor: modMonitor,
                    trackDelays: trackDelays,
                    trackReverbs: trackReverbs,
                    masterFX: &masterFX, filterBank: filterBank, masterBusChain: chain,
                    trackBufL: &trackBufL,
                    trackBufR: &trackBufR,
                    masterL: &masterBufL, masterR: &masterBufR,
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
        let (_, streaming) = Self.kickStream(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, streaming: streaming)
        let bound = Self.renderTrackZero(binding: .gain, streaming: streaming)
        #expect(Self.energy(unbound) > 0.01, "kick must be audible")
        #expect(Self.energy(bound) < 0.9 * Self.energy(unbound),
                "gain at -1 must lower the level: bound=\(Self.energy(bound)) unbound=\(Self.energy(unbound))")
    }

    @Test("Unipolar gain binding at LFO -1 leaves the level at the knob")
    func unipolarGainStaysAtKnob() {
        let (_, streaming) = Self.kickStream(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, streaming: streaming)
        let uni = Self.renderTrackZero(binding: .gain, streaming: streaming, amount: 1, polarity: .unipolar)
        let bi = Self.renderTrackZero(binding: .gain, streaming: streaming, amount: 1, polarity: .bipolar)
        #expect(Self.relativeDifference(uni, unbound) < 1e-9, "unipolar at -1 adds nothing")
        #expect(Self.energy(bi) < 0.9 * Self.energy(unbound), "bipolar at -1 lowers the level")
    }

    @Test("Unipolar gain binding at negative amount with LFO at +1 does not exceed the knob level")
    func unipolarNegativeGainBelowKnob() {
        let (_, streaming) = Self.kickStream(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, streaming: streaming)
        // phaseOffset 0.5 holds the square LFO at +1 for the whole render.
        let neg = Self.renderTrackZero(binding: .gain, streaming: streaming, amount: -1,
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
        let (_, streaming) = Self.kickStream(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, fx: fx, streaming: streaming)
        let unbound2 = Self.renderTrackZero(binding: nil, fx: fx, streaming: streaming)
        let bound = Self.renderTrackZero(binding: .dlMix, fx: fx, streaming: streaming)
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
        let (_, streaming) = Self.kickStream(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, fx: fx, streaming: streaming)
        let unbound2 = Self.renderTrackZero(binding: nil, fx: fx, streaming: streaming)
        let bound = Self.renderTrackZero(binding: .rvMix, fx: fx, streaming: streaming)
        #expect(Self.energy(unbound) > 0.01, "kick must be audible")
        let noise = Self.relativeDifference(unbound2, unbound)
        let change = Self.relativeDifference(bound, unbound)
        #expect(change > 0.05 && change > 10 * noise, "change=\(change) run-to-run=\(noise)")
    }

    // MARK: - Streamed (Waveguide) tracks through sequencerRender

    /// Frames per block in `renderMaster`.
    static let renderMasterBlockFrames = 1024

    /// Renders `blocks` blocks of `pattern` and returns the master left
    /// channel. `afterBlock` runs after each block (block index, pattern)
    /// so a test can change the pattern mid-run. Every voice comes from
    /// `streaming`.
    static func renderMaster(
        pattern initial: SequencerPattern, streaming: StreamingVoices?,
        blocks: Int, bpm: Double = 120, lfos: [LFO] = (0..<4).map { _ in LFO() },
        afterBlock: (Int, inout SequencerPattern) -> Void = { _, _ in }
    ) -> [Float] {
        var pattern = initial
        let frameCount = renderMasterBlockFrames
        let tc = Const.tracks.count
        var position = SequencerPosition()
        position.reset(bpm: bpm)
        position.armForStart()
        // As SequencerEngine.start(): bake the groove into sample offsets.
        pattern.preparePublished(stepSamples: position.stepSamples)
        var needsSwap = false
        var trackFX = (0..<tc).map { _ in FXState() }
        var masterFX = FXState()
        let filterBank = FilterBank(sampleRate: Const.sampleRate)
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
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
                    streaming: streaming,
                    trackFX: &trackFX,
                    lfos: lfos,
                    modTable: modTable,
                    mixRamps: &mixRamps,
                    modMonitor: modMonitor,
                    trackDelays: trackDelays,
                    trackReverbs: trackReverbs,
                    masterFX: &masterFX, filterBank: filterBank, masterBusChain: chain,
                    trackBufL: &trackBufL,
                    trackBufR: &trackBufR,
                    masterL: &masterBufL, masterR: &masterBufR,
                    meterState: meterState
                )
                out += Array(UnsafeBufferPointer(start: leftPtr, count: frameCount))
            }
            afterBlock(block, &pattern)
        }
        return out
    }

    /// Every streamed engine, by name (the registry).
    static let streamedNames = StreamedEngines.registry.map(\.name)

    static func engine(named name: String) -> any SynthEngine {
        TestEngines.named(name)!
    }

    /// The kick pattern with `name`'s engine on track 0, and its publisher
    /// publishing a streamed setup.
    private static func streamedKick(_ name: String) -> (SequencerPattern, StreamedSetupPublisher, StreamingVoices) {
        var pattern = kickPattern()
        pattern.tracks[0].engine = engine(named: name)
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: pattern.tracks, userParams: [:])
        publisher.waitUntilIdle()
        return (pattern, publisher, streaming)
    }

    @Test("A streamed track is audible through the stream (gdsp_render wired)",
          arguments: streamedNames)
    func streamedTrackIsAudibleThroughStream(name: String) {
        let (pattern, _, streaming) = Self.streamedKick(name)
        let e = Self.engine(named: name)
        #expect(streaming.lastSetups[0].engine == e.streamKind)

        let streamed = Self.renderMaster(pattern: pattern, streaming: streaming, blocks: 1)
        let peak = streamed.map { abs($0) }.max() ?? 0
        #expect(peak > 0.001, "streamed \(name) must be audible, peak \(peak)")

        let none = Self.renderMaster(pattern: pattern, streaming: nil, blocks: 1)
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
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: pattern.tracks, userParams: [:])
        publisher.waitUntilIdle()
        #expect(streaming.lastSetups[b].engine == Int32(GDSP_ENGINE_KARPLUS))

        // 120 BPM: a step is 5512.5 samples; step 8 starts at 44100.
        let out = Self.renderMaster(pattern: pattern, streaming: streaming, blocks: 64)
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
        let (pattern, _, streaming) = streamedKick("DualOscNoise")
        let lfos = (0..<4).map { _ in LFO() }
        if let key {
            var target = LFOTarget(trackIndex: 0, kind: .synth, param: key)
            StreamedEngines.resolve(&target, in: pattern)    // DualOsc lacks it: inactive
            lfos[0].enabled = true
            lfos[0].shape = .square
            lfos[0].rateHz = 0.01
            lfos[0].bindings = [LFOBinding(target: target, amount: 1)]
        }
        return renderMaster(pattern: pattern, streaming: streaming,
                            blocks: 12, lfos: lfos) { block, pattern in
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
            let (pattern, _, streaming) = Self.streamedKick(name)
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
            return Self.renderMaster(pattern: pattern, streaming: streaming,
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

    @Test("A track whose engine does not stream is silent and leaves the others playing")
    func unstreamedTrackIsSilent() {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = UnstreamedTestEngine()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[1].engine = PitchSweepDrum()
        pattern.tracks[1].steps[0] = true
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: pattern.tracks, userParams: [:])
        publisher.waitUntilIdle()
        #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_NONE))

        var only0 = pattern
        only0.tracks[1].steps[0] = false
        let silent = Self.renderMaster(pattern: only0, streaming: streaming, blocks: 2)
        #expect(silent.allSatisfy { $0 == 0 }, "an unstreamed engine plays nothing")

        streaming.reset()
        let both = Self.renderMaster(pattern: pattern, streaming: streaming, blocks: 2)
        #expect(both.map { abs($0) }.max()! > 0.001, "the streamed track still plays")
    }

    @Test("Switching a streamed track's engine mid-pattern plays new hits from the new engine")
    func engineSwitchMidPatternUsesNewEngine() {
        let blocks = 14

        /// `voicesAtEnd` is the pool's active voice count after the last block.
        func run(switching: Bool, step2: Bool = true)
            -> (out: [Float], engineAfter: Int32, voicesAtEnd: Int32) {
            var pattern = Self.kickPattern()          // PitchSweepDrum
            pattern.tracks[0].steps[2] = step2
            pattern.tracks[0].velocities[2] = 1
            let (publisher, streaming) = Self.kickStream(pattern)
            #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_PITCHSWEEP))
            var engineAfter: Int32 = -1
            var voicesAtEnd: Int32 = -1
            let out = Self.renderMaster(pattern: pattern, streaming: streaming,
                                        blocks: blocks) { block, p in
                if block == blocks - 1 { voicesAtEnd = gdsp_active_voices(streaming.handle) }
                guard block == 0 else { return }
                #expect(gdsp_active_voices(streaming.handle) == 1)
                if switching {
                    p.tracks[0].engine = WaveguideEngine()
                    publisher.invalidate(track: p.tracks[0], userParams: WaveguideEngine().defaultParams)
                    publisher.waitUntilIdle()
                }
                engineAfter = streaming.lastSetups[0].engine
            }
            return (out, engineAfter, voicesAtEnd)
        }
        let kept = run(switching: false)
        let switched = run(switching: true)
        // Same switch, but step 2 never triggers: what "no new hit" sounds like.
        let noNewHit = run(switching: true, step2: false)
        #expect(kept.engineAfter == Int32(GDSP_ENGINE_PITCHSWEEP))
        #expect(switched.engineAfter == Int32(GDSP_ENGINE_WAVEGUIDE),
                "the switch publishes the new engine's setup")

        // Step 2 starts at sample 11025 (block 10). Before it only the
        // first (PitchSweep) hit plays, identically in both runs; from it on
        // the new hit comes from the Waveguide setup.
        let step2 = 11_025
        #expect(Array(switched.out[..<step2]) == Array(kept.out[..<step2]),
                "the ringing first hit is untouched by the switch")
        let after = Array(switched.out[step2...]), keptAfter = Array(kept.out[step2...])
        #expect(Self.energy(after) > 0.01, "the post-switch hit is audible")
        #expect(Self.relativeDifference(after, keptAfter) > 0.05,
                "the post-switch hit is the new engine's, diff \(Self.relativeDifference(after, keptAfter))")
        // Step 2 really triggered after the switch: the output is not just
        // the first hit's tail, and the new voice is in the pool.
        let tailOnly = Array(noNewHit.out[step2...])
        #expect(Self.relativeDifference(after, tailOnly) > 0.05,
                "step 2 must trigger after the switch, diff \(Self.relativeDifference(after, tailOnly))")
        #expect(switched.voicesAtEnd == noNewHit.voicesAtEnd + 1,
                "the new Waveguide voice is playing: \(switched.voicesAtEnd) vs \(noNewHit.voicesAtEnd)")
    }
}
