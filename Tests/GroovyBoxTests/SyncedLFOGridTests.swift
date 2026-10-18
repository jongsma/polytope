import Testing
import Foundation
import AVFoundation
@testable import GroovyBox

/// Synced LFOs derive their phase from the sequencer's grid position, so
/// they stay locked to the (rounded) step grid instead of drifting ahead
/// of it (TODO: "Synced LFOs drift against the step grid").
@Suite("Synced LFO grid lock")
struct SyncedLFOGridTests {

    // MARK: - Real-callback harness

    /// All the state `sequencerRender` needs, with an empty pattern, so
    /// the test drives the real callback path block by block.
    final class Harness {
        static let maxFrames = 512

        var position = SequencerPosition()
        var pattern = SequencerPattern()
        var pending = SequencerPattern()
        var needsSwap = false
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        var currentStep = -1
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        let lfos: [LFO]
        let modTable = ModOffsetTable(trackCount: Const.tracks.count)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
        let modMonitor = ModulationMonitorState()
        var trackDelays = (0..<Const.tracks.count).map { _ in DelayProcessor() }
        var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }
        var masterFX = FXState()
        let filterBank = FilterBank(sampleRate: Const.sampleRate)
        let masterBusChain = MasterBusChain()
        var trackBufL: [[Float]]
        var trackBufR: [[Float]]
        var masterL = [Float](repeating: 0, count: maxFrames)
        var masterR = [Float](repeating: 0, count: maxFrames)
        let meterState = MeterState()
        let lfoMonitor = LFOMonitorState()

        let left = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
        let ablRaw: UnsafeMutableRawPointer
        let abl: UnsafeMutablePointer<AudioBufferList>

        init(bpm: Double, lfos: [LFO]) {
            self.lfos = lfos
            for t in pattern.tracks.indices {
                for s in pattern.tracks[t].steps.indices { pattern.tracks[t].steps[s] = false }
            }
            pattern.bpm = bpm
            pending = pattern
            let tc = Const.tracks.count
            trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: Self.maxFrames) }
            trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: Self.maxFrames) }

            left.initialize(repeating: 0, count: Self.maxFrames)
            right.initialize(repeating: 0, count: Self.maxFrames)
            let size = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
            ablRaw = UnsafeMutableRawPointer.allocate(byteCount: size,
                                                      alignment: MemoryLayout<AudioBufferList>.alignment)
            abl = ablRaw.bindMemory(to: AudioBufferList.self, capacity: 1)
            abl.pointee.mNumberBuffers = 2
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let bytes = UInt32(Self.maxFrames * MemoryLayout<Float>.size)
            bufs[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(left))
            bufs[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(right))

            // Same as SequencerEngine.start().
            position.reset(bpm: bpm)
            for lfo in lfos where lfo.rateMode == .sync { lfo.phase = 0 }
            pattern.recomputeGrooveSamples(stepSamples: position.stepSamples)
            position.armForStart()
        }

        deinit {
            left.deallocate(); right.deallocate(); ablRaw.deallocate()
        }

        func render(frames: Int) {
            sequencerRender(
                buffer: abl, frameCount: frames,
                position: &position, pattern: &pattern,
                pendingPattern: pending, needsSwap: &needsSwap,
                streaming: streaming,
                currentStep: &currentStep, trackFX: &trackFX,
                lfos: lfos, modTable: modTable, mixRamps: &mixRamps,
                modMonitor: modMonitor,
                trackDelays: &trackDelays, trackReverbs: &trackReverbs,
                masterFX: &masterFX, filterBank: filterBank, masterBusChain: masterBusChain,
                trackBufL: &trackBufL, trackBufR: &trackBufR,
                masterL: &masterL, masterR: &masterR,
                meterState: meterState,
                lfoMonitor: lfoMonitor)
        }

        /// Frames from the current position to the next bar start (a step
        /// boundary whose absolute step index is a multiple of 16), at the
        /// current step length.
        var framesToNextBar: Int {
            let toBoundary = position.stepSamples - position.sampleInStep
            let next = position.stepsElapsed + 1
            let k = (16 - ((next % 16) + 16) % 16) % 16
            let d = toBoundary + k * position.stepSamples
            return d > 0 ? d : d + 16 * position.stepSamples
        }

        /// Render up to the next bar start in callback blocks of at most
        /// 512 frames; the last block ends exactly on the bar start.
        func renderBar(onBlock: () -> Void = {}) {
            var remaining = framesToNextBar
            while remaining > 0 {
                let n = min(Self.maxFrames, remaining)
                onBlock()
                render(frames: n)
                remaining -= n
            }
        }
    }

    private static func syncedLFO(_ division: LFODivision, shape: LFOShape = .saw) -> LFO {
        let lfo = LFO(enabled: true, rateHz: 1, shape: shape)
        lfo.rateMode = .sync
        lfo.division = division
        return lfo
    }

    /// Distance of `phase` from the cycle start, either side of the wrap.
    private static func wrapDistance(_ phase: Double) -> Double {
        min(phase, 1 - phase)
    }

    // MARK: - Callback path

    @Test("1/32 synced LFO is at phase 0 at every bar start for 100 bars (callback)",
          arguments: [120.0, 133.7, 97.0])
    func lockedOverHundredBars(bpm: Double) {
        let lfo = Self.syncedLFO(.thirtySecond)
        let h = Harness(bpm: bpm, lfos: [lfo])
        var worst = 0.0
        for _ in 0..<100 {
            h.renderBar()
            #expect(h.position.sampleInStep == 0 && h.position.stepsElapsed % 16 == 0)
            worst = max(worst, Self.wrapDistance(lfo.phase))
        }
        #expect(h.position.stepsElapsed == 1_600)
        #expect(worst <= 1e-9, "worst bar-start phase error \(worst) at \(bpm) BPM")
    }

    /// 1000 bars without the callback: the position steps the way pass 1
    /// does (`sampleInStep` up to `stepSamples`, then `stepsElapsed += 1`)
    /// and the LFO reads `gridSteps(afterFrames:)` before each block.
    @Test("1/32 synced LFO is at phase 0 at every bar start for 1000 bars (tick level)",
          arguments: [120.0, 133.7, 97.0])
    func lockedOverThousandBarsTickLevel(bpm: Double) {
        let lfo = Self.syncedLFO(.thirtySecond)
        var p = SequencerPosition()
        p.reset(bpm: bpm)
        p.armForStart()
        lfo.phase = 0
        var worst = 0.0
        for bar in 0..<1000 {
            // Frames to the next bar start; the first bar starts at frame 0.
            var remaining = 16 * p.stepSamples
            while remaining > 0 {
                let n = min(512, remaining)
                _ = lfo.tick(frames: n, sampleRate: 44100, bpm: bpm,
                             gridSteps: p.gridSteps(afterFrames: n))
                var left = n
                repeat {
                    let seg = min(p.stepSamples - p.sampleInStep, left)
                    p.sampleInStep += seg
                    left -= seg
                    if p.sampleInStep >= p.stepSamples {
                        p.sampleInStep = 0
                        p.stepsElapsed += 1
                    }
                } while left > 0
                remaining -= n
            }
            worst = max(worst, Self.wrapDistance(lfo.phase))
        }
        #expect(worst <= 1e-9, "worst bar-start phase error \(worst) at \(bpm) BPM")
    }

    @Test("Bar position on a 12-step pattern equals a synced 1-bar LFO's phase")
    func barPositionFollowsGridOnTwelveSteps() {
        let lfo = Self.syncedLFO(.bars1)
        let h = Harness(bpm: 120, lfos: [lfo])
        h.pattern.setStepCount(12)
        h.pending = h.pattern
        // 10 loops of 12 steps, in 512-frame blocks.
        let total = 10 * 12 * h.position.stepSamples
        var rendered = 0
        var worst = 0.0
        while rendered < total {
            h.render(frames: 512)
            rendered += 512
            let d = abs(h.lfoMonitor.barPosition - lfo.phase)
            worst = max(worst, min(d, 1 - d))
        }
        #expect(h.position.step != h.position.stepsElapsed % 16)   // the loop wrapped off the bar
        #expect(worst <= 1e-9, "bar position vs LFO phase off by \(worst)")
    }

    @Test("Tempo change mid-run (120 -> 137 at bar 10) stays locked")
    func lockedAcrossTempoChange() {
        let lfo = Self.syncedLFO(.thirtySecond)
        let quarter = Self.syncedLFO(.quarter)
        let h = Harness(bpm: 120, lfos: [lfo, quarter])
        for _ in 0..<9 { h.renderBar() }
        // Swap mid-bar so the tempo change lands on a boundary inside a
        // block (not at a block end).
        var blocks = 0
        h.renderBar {
            blocks += 1
            if blocks == 50 {
                h.pending.bpm = 137
                h.needsSwap = true
            }
        }
        #expect(h.pattern.bpm == 137)
        var worst = 0.0
        for _ in 0..<200 {
            h.renderBar()
            worst = max(worst, Self.wrapDistance(lfo.phase), Self.wrapDistance(quarter.phase))
        }
        #expect(worst <= 1e-9, "worst bar-start phase error \(worst) after tempo change")
    }

    @Test("LFO monitor shows synced phase 0 on the first block boundary")
    func firstBlockStartsAtZero() {
        let lfo = Self.syncedLFO(.bars1)
        lfo.phase = 0.6   // stale phase from a previous run
        let h = Harness(bpm: 120, lfos: [lfo])
        h.render(frames: 512)
        let expected = 512.0 / Double(h.position.stepSamples) / 16.0
        #expect(abs(lfo.phase - expected) < 1e-12)
        #expect(abs(h.lfoMonitor.phase(lfo: 0) - expected) < 1e-12)
    }

    // MARK: - Position helper

    @Test("gridSteps is 0 at the first step's first sample")
    func gridStepsStartsAtZero() {
        var p = SequencerPosition()
        p.reset(bpm: 120)
        p.armForStart()
        #expect(p.gridSteps(afterFrames: 0) == 0)
        #expect(p.gridSteps(afterFrames: p.stepSamples) == 1)
    }

    // MARK: - Export path

    @Test("Export LFO pass is locked at bar starts for 1000 bars")
    func exportLocked() {
        // 123.04 BPM: 5376.29 samples/step rounds to 5376 = 10.5 export
        // blocks, so every bar end (16 steps = 168 blocks) is a block end.
        let bpm = 123.04
        let sps = Int(round(Double(Const.sampleRate) * 60.0 / bpm / 4.0))
        #expect((16 * sps) % StreamedExport.blockSize == 0)
        let lfo = Self.syncedLFO(.thirtySecond)
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        let barSamples = 16 * sps
        var blockStart = 0
        var worst = 0.0
        var bars = 0
        while bars < 1000 {
            StreamedExport.tickLFOs([lfo], table: table, blockStart: blockStart,
                                    frames: StreamedExport.blockSize,
                                    samplesPerStep: sps, bpm: bpm)
            blockStart += StreamedExport.blockSize
            if blockStart % barSamples == 0 {
                bars += 1
                worst = max(worst, Self.wrapDistance(lfo.phase))
            }
        }
        #expect(worst <= 1e-9, "worst export bar-start phase error \(worst)")
    }

    // MARK: - Sample & hold

    @Test("S&H draws exactly one new value per cycle")
    func sampleHoldOncePerCycle() {
        let lfo = Self.syncedLFO(.sixteenth, shape: .sampleHold)   // one cycle per step
        let stepSamples = 5513
        var draws = 0
        var last = lfo.sampleHoldValue
        var frames = 0
        for _ in 0..<20_000 {
            frames += 512
            let grid = Double(frames) / Double(stepSamples)
            _ = lfo.tick(frames: 512, sampleRate: 44100, bpm: 120, gridSteps: grid)
            if lfo.sampleHoldValue != last { draws += 1; last = lfo.sampleHoldValue }
        }
        let cycles = frames / stepSamples
        #expect(draws == cycles)
    }

    @Test("S&H with a phase offset still draws once per cycle")
    func sampleHoldOncePerCycleWithOffset() {
        let lfo = Self.syncedLFO(.eighth, shape: .sampleHold)   // half a cycle per step
        lfo.phaseOffset = 0.3
        let stepSamples = 5513
        var draws = 0
        var last = lfo.sampleHoldValue
        var frames = 0
        for _ in 0..<20_000 {
            frames += 512
            _ = lfo.tick(frames: 512, sampleRate: 44100, bpm: 120,
                         gridSteps: Double(frames) / Double(stepSamples))
            if lfo.sampleHoldValue != last { draws += 1; last = lfo.sampleHoldValue }
        }
        // Output phase wraps when grid phase crosses 0.7 (mod 1).
        let cycles = Int(floor(Double(frames) / Double(stepSamples) / 2 + 0.3))
        #expect(draws == cycles)
    }

    @Test("Free S&H draws when a block spans exactly one cycle")
    func sampleHoldWholeCycleBlockFree() {
        // 1 Hz, 44100-frame blocks: the wrapped phase returns to 0 every
        // block, so the wrap test alone never fires.
        let lfo = LFO(enabled: true, rateHz: 1, shape: .sampleHold)
        var draws = 0
        var last = lfo.sampleHoldValue
        for _ in 0..<8 {
            _ = lfo.tick(frames: 44100, sampleRate: 44100, bpm: 120)
            if lfo.sampleHoldValue != last { draws += 1; last = lfo.sampleHoldValue }
        }
        #expect(draws == 8)
    }

    @Test("Synced S&H draws when a block spans more than one cycle")
    func sampleHoldMultiCycleBlockSynced() {
        // 1/32 is two cycles per step; 1.25 steps per block = 2.5 cycles,
        // so the wrapped phase does not always fall below the last one.
        let lfo = Self.syncedLFO(.thirtySecond, shape: .sampleHold)
        lfo.lastGridCycles = 0
        var draws = 0
        var last = lfo.sampleHoldValue
        for b in 1...40 {
            _ = lfo.tick(frames: 512, sampleRate: 44100, bpm: 120,
                         gridSteps: Double(b) * 1.25)
            if lfo.sampleHoldValue != last { draws += 1; last = lfo.sampleHoldValue }
        }
        #expect(draws == 40)
    }

    // MARK: - Export sample rate

    @Test("Free LFOs in export advance at the export sample rate")
    func exportFreeLFOUsesExportRate() {
        for rate in [44100.0, 48000.0, 96000.0] {
            let lfo = LFO(enabled: true, rateHz: 0.25, shape: .saw)
            let table = ModOffsetTable(trackCount: Const.tracks.count)
            // One second of blocks at `rate`: a 0.25 Hz LFO ends at phase 0.25.
            let frames = StreamedExport.blockSize
            var blockStart = 0
            while blockStart + frames <= Int(rate) {
                StreamedExport.tickLFOs([lfo], table: table, blockStart: blockStart,
                                        frames: frames, samplesPerStep: 5000, bpm: 120,
                                        sampleRate: rate)
                blockStart += frames
            }
            let expected = 0.25 * Double(blockStart) / rate
            #expect(abs(lfo.phase - expected) < 1e-9, "rate \(rate): \(lfo.phase) vs \(expected)")
        }
    }

    // MARK: - Free rate untouched

    @Test("Free-rate LFO output is bit-identical to the accumulator, grid ignored")
    func freeRateUnchanged() {
        for shape in [LFOShape.sine, .triangle, .saw, .square] {
            let a = LFO(enabled: true, rateHz: 3.7, shape: shape)
            let b = LFO(enabled: true, rateHz: 3.7, shape: shape)
            a.phaseOffset = 0.15
            b.phaseOffset = 0.15
            var ref = 0.0
            for i in 1...5000 {
                let oa = a.tick(frames: 512, sampleRate: 44100, bpm: 120)
                let ob = b.tick(frames: 512, sampleRate: 44100, bpm: 97,
                                gridSteps: Double(i) * 0.37)
                ref = (ref + 3.7 * 512.0 / 44100.0).truncatingRemainder(dividingBy: 1.0)
                let out = Float(shape.output(phase: (ref + 0.15).truncatingRemainder(dividingBy: 1.0),
                                             held: 0))
                #expect(oa.bitPattern == out.bitPattern)
                #expect(ob.bitPattern == out.bitPattern)
                #expect(a.phase.bitPattern == ref.bitPattern)
                if oa.bitPattern != out.bitPattern { return }
            }
        }
    }
}
