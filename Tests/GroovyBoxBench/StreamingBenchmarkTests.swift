import Testing
import Foundation
import AVFoundation
@testable import GroovyBox
import GroovyDSP

/// CPU benchmark of the whole `sequencerRender` callback with streamed
/// Waveguide voices. Disabled unless `GROOVY_BENCH=1`; meant for release:
///
///     GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
@Suite("Streaming benchmark")
struct StreamingBenchmarkTests {

    static let frames = 512
    static let warmupBlocks = 2_000
    static let timedBlocks = 20_000

    @Test("Whole callback, 6 Waveguide tracks, 24 streamed voices")
    func wholeCallbackCPU() {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }

        let tc = Const.tracks.count
        let frameCount = Self.frames
        var pattern = SequencerPattern()
        pattern.bpm = 140
        for t in 0..<tc {
            pattern.tracks[t].engine = WaveguideEngine()
            pattern.tracks[t].gain = 1.0
            // Every step on, so each track re-triggers constantly and the
            // 24-voice pool stays full (oldest voices are stolen).
            for s in 0..<pattern.tracks[t].steps.count {
                pattern.tracks[t].steps[s] = true
                pattern.tracks[t].velocities[s] = 0.9
            }
        }

        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        cache.waitUntilIdle()

        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }
        var position = SequencerPosition()
        position.reset(bpm: pattern.bpm)
        position.step = -1
        position.sampleInStep = position.stepSamples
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

        // Typical FX: a lowpass filter on 2 tracks and an FDN reverb on 2.
        for t in [0, 1] {
            trackFX[t].filterOn = true
            trackFX[t].filterType = 0
            trackFX[t].filterFreq = 3000
            trackFX[t].filterRes = 2
            trackFX[t].recalculateFilter(sampleRate: Float(Const.sampleRate))
        }
        var fx = TrackFXUIState()
        fx.reverbType = 1
        fx.rvMix = 0.3
        for t in [4, 5] {
            trackReverbs[t].updateType(Int(fx.reverbType), sampleRate: Const.sampleRate)
            trackReverbs[t].updateParams(fx.reverbParams)
        }

        // Synth LFOs on 2 tracks (brightness on bass, damping on clap).
        let lfos = (0..<4).map { _ in LFO() }
        for (i, (track, key)) in [(5, "wg_brightness"), (4, "wg_damping")].enumerated() {
            var target = LFOTarget(trackIndex: track, kind: .synth, param: key)
            target.synthSlot = StreamedEngines.synthSlot(for: target, in: pattern)
            lfos[i].enabled = true
            lfos[i].shape = .sine
            lfos[i].rateHz = 3
            lfos[i].bindings = [LFOBinding(target: target, depth: 0.5)]
        }

        let modTable = ModOffsetTable(trackCount: tc)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: tc)
        let chain = MasterBusChain()
        let meterState = MeterState()
        let modMonitor = ModulationMonitorState()

        let left = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        left.initialize(repeating: 0, count: frameCount)
        right.initialize(repeating: 0, count: frameCount)
        let ablSize = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { left.deallocate(); right.deallocate(); raw.deallocate() }
        let abl = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        abl.pointee.mNumberBuffers = 2
        let bufs = UnsafeMutableAudioBufferListPointer(abl)
        let byteSize = UInt32(frameCount * MemoryLayout<Float>.size)
        bufs[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize, mData: UnsafeMutableRawPointer(left))
        bufs[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize, mData: UnsafeMutableRawPointer(right))

        var durations = [Double]()
        durations.reserveCapacity(Self.timedBlocks)
        var peak: Float = 0
        var minVoices = Int32.max

        for block in 0..<(Self.warmupBlocks + Self.timedBlocks) {
            let t0 = DispatchTime.now().uptimeNanoseconds
            sequencerRender(
                buffer: abl, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                voicePool: &voicePool, sampleCache: cache, streaming: streaming,
                currentStep: &currentStep, trackFX: &trackFX,
                lfos: lfos, modTable: modTable, mixRamps: &mixRamps,
                modMonitor: modMonitor,
                trackDelays: &trackDelays, trackReverbs: &trackReverbs,
                masterFX: &masterFX, masterBusChain: chain,
                trackBufL: &trackBufL, trackBufR: &trackBufR, tempBuf: &tempBuf,
                panBufL: &panBufL, panBufR: &panBufR,
                masterL: &masterBufL, masterR: &masterBufR,
                fadeRamp: fadeRamp, meterState: meterState)
            let t1 = DispatchTime.now().uptimeNanoseconds
            if block >= Self.warmupBlocks {
                durations.append(Double(t1 - t0) / 1e6)
                for i in 0..<frameCount { peak = max(peak, abs(left[i])) }
                minVoices = min(minVoices, gdsp_active_voices(streaming.handle))
            }
        }

        let budgetMs = Double(frameCount) / Double(Const.sampleRate) * 1000
        let sorted = durations.sorted()
        let mean = durations.reduce(0, +) / Double(durations.count)
        let p99 = sorted[Int(Double(sorted.count) * 0.99)]
        let maxMs = sorted.last ?? 0
        func pct(_ ms: Double) -> String { String(format: "%.2f%%", ms / budgetMs * 100) }
        print(String(format: "BENCH budget %.3f ms | mean %.4f ms (%@) | p99 %.4f ms (%@) | max %.4f ms (%@) | min active voices %d | peak %.3f",
                     budgetMs, mean, pct(mean), p99, pct(p99), maxMs, pct(maxMs), minVoices, peak))
        #expect(peak > 0.001, "benchmark must be producing audio")
    }
}
