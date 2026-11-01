import Testing
import Foundation
import AVFoundation
@testable import GroovyBox
import GroovyDSP

/// CPU benchmark of the whole `sequencerRender` callback with streamed
/// voices, once per streamed engine (every track runs that engine). Disabled unless `GROOVY_BENCH=1`; meant for release:
///
///     GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
@Suite("Streaming benchmark", .serialized)
struct StreamingBenchmarkTests {

    static let frames = 512
    static let warmupBlocks = 2_000
    static let timedBlocks = 20_000

    @Test("Whole callback, 6 tracks of one engine, 24 streamed voices",
          arguments: ["Waveguide", "PitchSweepDrum", "DualOscNoise", "MetallicPartials", "MetallicPartials heavy",
                      "LayeredTransient", "KarplusStrong", "Modal", "Modal heavy",
                      "FM2Op", "FM4Op", "FM4Op heavy", "PhaseDist",
                      "VOSIM", "VOSIM heavy", "Pulsar", "Stochastic", "Scanned", "Scanned heavy", "QuindarTone",
                      "Waveguide all filters", "Waveguide all ladders", "Waveguide ladders switching",
                      "Waveguide all screams", "Waveguide screams switching",
                      "Waveguide all screams top", "Waveguide screams switching top",
                      "Waveguide all ladders top", "Waveguide ladders switching top",
                      "Waveguide sends", "Waveguide sends switching"])
    func wholeCallbackCPU(name: String) throws {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        // The real callback runs on a real-time audio thread. Time it at
        // user-interactive QoS so a background-priority test thread's
        // preemption does not show up as a callback max.
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        defer { pthread_set_qos_class_self_np(QOS_CLASS_DEFAULT, 0) }

        // "MetallicPartials heavy": long decay (hits ring the full 0.5 s)
        // and 10 partials, at 200 BPM. At 140 BPM a track holds only 4-5
        // hits and the hihat chokes the open hat every step, so the pool
        // bottoms out at 19 live voices; at 200 BPM it stays at 24.
        // "Modal heavy": 8 body modes, body_decay 1.0 and strike_decay 0.2,
        // at 200 BPM, so every hit rings its full 1 s and the pool stays full.
        // "FM4Op heavy": every op rings the full 1 s hit (decay 2) on the
        // costliest wave (alt sine) with feedback 0.5, at 200 BPM.
        // "VOSIM heavy": both formants, 16 pulses, brightness 1, noise and
        // gap fill on, 1 s body, at 200 BPM.
        // "Scanned heavy": 128 masses stepped every 2 samples with the cubic
        // term on and a 2 s body, at 200 BPM.
        // "Waveguide all filters": every track and the master run the bank
        // (drive 0.5), and every track's cutoff has an LFO on it. The master
        // has no LFO path in the callback, so its filter runs unmodulated.
        // "Waveguide all ladders": the same on the LADDER model at 24 dB.
        // "Waveguide ladders switching": all ladders, with MODEL toggled
        // between LADDER and SVF on every filter every 4 blocks, so the
        // crossfade (both models running) covers a quarter of the blocks.
        // "Waveguide all screams": all filters on SCREAM DIODE at 24 dB.
        // "Waveguide screams switching": every 4 blocks every filter steps
        // through LADDER -> SCREAM CLIP -> SCREAM DIODE (24 dB), so each
        // change is an engine crossfade (LADDER <-> SCREAM, CLIP <-> DIODE).
        // "... top": the same at RES 20 on every filter, so the DIODE
        // top-of-RES stage (compressor and clipper) runs; at the default
        // RES it is skipped.
        // "Waveguide sends": every track runs a delay (type 1) and a reverb
        // (type 1) with the send open. "... sends switching": every 4 blocks
        // every processor's send toggles, so a ramp or a closed send runs on
        // most blocks.
        let sendsSwitching = name == "Waveguide sends switching"
        let sends = name == "Waveguide sends" || sendsSwitching
        let top = name.hasSuffix(" top")
        let base = top ? String(name.dropLast(4)) : name
        let switching = base.hasSuffix(" ladders switching")
        let screamSwitching = base.hasSuffix(" screams switching")
        let allScreams = base.hasSuffix(" all screams")
        let allLadders = base.hasSuffix(" all ladders") || switching || screamSwitching
        let allFilters = base.hasSuffix(" all filters") || allLadders || allScreams
        let heavy = name.hasSuffix(" heavy")
        // Every case name is "<engine>" or "<engine> <variant>".
        let engineName = String(name.split(separator: " ").first ?? "")
        // QuindarTone is unregistered (the CAPCOM easter egg), so it is not in
        // `SynthEngines.all`; the bench target cannot see TestEngines.
        let engine = try #require((SynthEngines.all + [QuindarTone()]).first { $0.name == engineName })
        var userParams: [String: [String: Double]] = [:]
        if heavy {
            var p = engine.defaultParams
            switch engineName {
            case "MetallicPartials":
                p["decay"] = 0.3
                p["tone_partials"] = 10
            case "Modal":
                p["body_modes"] = 8
                p["body_decay"] = 1.0
                p["strike_decay"] = 0.2
            case "FM4Op":
                for op in 1...4 {
                    p["op\(op)_decay"] = 2.0
                    p["op\(op)_wave"] = 5
                    p["op\(op)_feedback"] = 0.5
                }
            case "VOSIM":
                // Both formants, 16 pulses each, brightness powf on every
                // pulse sample, full noise and the gap fill, 1 s body.
                p["vo_f2_level"] = 1
                p["vo_pulses"] = 16
                p["vo_brightness"] = 1
                p["vo_noise"] = 0.5
                p["vo_density"] = 0.3
                p["vo_body_decay"] = 1
            case "Scanned":
                // 128 masses stepped every 2 samples with the cubic term on.
                p["sc_masses"] = 128
                p["sc_sim_speed"] = 4
                p["sc_nonlin"] = 0.5
                p["sc_body_decay"] = 2
            default: break
            }
            for t in Const.tracks { userParams[t] = p }
        }
        let keys = try #require(StreamedEngines.targetKeys(for: engine))
        let tc = Const.tracks.count
        let frameCount = Self.frames
        var pattern = SequencerPattern()
        pattern.bpm = heavy ? 200 : 140
        for t in 0..<tc {
            pattern.tracks[t].engine = engine
            pattern.tracks[t].gain = 1.0
            // Every step on, so each track re-triggers constantly and the
            // 24-voice pool stays full (oldest voices are stolen).
            for s in 0..<pattern.tracks[t].steps.count {
                pattern.tracks[t].steps[s] = true
                pattern.tracks[t].velocities[s] = 0.9
            }
        }

        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: pattern.tracks, userParams: userParams)
        publisher.waitUntilIdle()

        var position = SequencerPosition()
        position.reset(bpm: pattern.bpm)
        position.armForStart()
        pattern.recomputeGrooveSamples(stepSamples: position.stepSamples)
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<tc).map { _ in FXState() }
        var masterFX = FXState()
        let filterBank = FilterBank(sampleRate: Const.sampleRate)
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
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
        }
        if allFilters {
            for t in 0..<tc {
                trackFX[t].filterOn = true
                trackFX[t].filterDrive = 0.5
                if top { trackFX[t].filterRes = 20 }
                if allLadders { trackFX[t].filterModel = 1; trackFX[t].filterSlope = 1 }
                if allScreams { trackFX[t].filterModel = 2; trackFX[t].filterVoice = 1; trackFX[t].filterSlope = 1 }
            }
            masterFX.filterOn = true
            masterFX.filterDrive = 0.5
            if top { masterFX.filterRes = 20 }
            if allLadders { masterFX.filterModel = 1; masterFX.filterSlope = 1 }
            if allScreams { masterFX.filterModel = 2; masterFX.filterVoice = 1; masterFX.filterSlope = 1 }
        }
        var fx = TrackFXUIState()
        fx.reverbType = 1
        fx.rvMix = 0.3
        for t in [4, 5] {
            trackReverbs[t].updateType(Int(fx.reverbType), sampleRate: Const.sampleRate)
            trackReverbs[t].updateParams(fx.reverbParams)
        }

        if sends {
            var sfx = TrackFXUIState()
            sfx.delayType = 1
            sfx.reverbType = 1
            for t in 0..<tc {
                trackDelays[t].updateType(Int(sfx.delayType), sampleRate: Const.sampleRate)
                trackDelays[t].updateParams(sfx.delayParams(bpm: pattern.bpm))
                trackReverbs[t].updateType(Int(sfx.reverbType), sampleRate: Const.sampleRate)
                trackReverbs[t].updateParams(sfx.reverbParams)
            }
        }

        // Synth LFOs on 2 tracks: Waveguide keeps B1's brightness on bass
        // and damping on clap; percussion binds its first two LFO targets.
        let lfoKeys = name == "Waveguide" ? ["wg_brightness", "wg_damping"] : Array(keys.prefix(2))
        let lfos = (0..<4).map { _ in LFO() }
        for (i, (track, key)) in zip([5, 4], lfoKeys).enumerated() {
            var target = LFOTarget(trackIndex: track, kind: .synth, param: key)
            StreamedEngines.resolve(&target, in: pattern)
            #expect(target.synthSlot >= 0, "\(name): \(key) resolves")
            lfos[i].enabled = true
            lfos[i].shape = .sine
            lfos[i].rateHz = 3
            lfos[i].bindings = [LFOBinding(target: target, amount: 0.5)]
        }

        var allLFOs = lfos
        if allFilters {
            allLFOs = (0..<tc).map { t in
                let l = LFO()
                l.enabled = true
                l.shape = .sine
                l.rateHz = 3
                l.bindings = [LFOBinding(target: LFOTarget(trackIndex: t, kind: .filterFreq), amount: 0.5)]
                return l
            }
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
        var minLive = Int32.max
        // Thread CPU time per block: wall time minus preemption by other
        // threads, which shows up in the wall-clock max of every engine.
        var cpuDurations = [Double]()
        cpuDurations.reserveCapacity(Self.timedBlocks)

        for block in 0..<(Self.warmupBlocks + Self.timedBlocks) {
            if switching && block % 4 == 0 {
                let model = (block / 4) % 2 == 0 ? 1 : 0
                for t in 0..<tc { trackFX[t].filterModel = model }
                masterFX.filterModel = model
            }
            if screamSwitching && block % 4 == 0 {
                let step = (block / 4) % 3  // LADDER, SCREAM CLIP, SCREAM DIODE
                for t in 0..<tc { trackFX[t].filterModel = step == 0 ? 1 : 2; trackFX[t].filterVoice = step == 2 ? 1 : 0 }
                masterFX.filterModel = step == 0 ? 1 : 2
                masterFX.filterVoice = step == 2 ? 1 : 0
            }
            if sendsSwitching && block % 4 == 0 {
                let open = (block / 4) % 2 == 1
                for t in 0..<tc { trackDelays[t].setSendOpen(open); trackReverbs[t].setSendOpen(open) }
            }
            let t0 = DispatchTime.now().uptimeNanoseconds
            let c0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            sequencerRender(
                buffer: abl, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                streaming: streaming,
                currentStep: &currentStep, trackFX: &trackFX,
                lfos: allLFOs, modTable: modTable, mixRamps: &mixRamps,
                modMonitor: modMonitor,
                trackDelays: &trackDelays, trackReverbs: &trackReverbs,
                masterFX: &masterFX, filterBank: filterBank, masterBusChain: chain,
                trackBufL: &trackBufL, trackBufR: &trackBufR,
                masterL: &masterBufL, masterR: &masterBufR,
                meterState: meterState)
            let c1 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let t1 = DispatchTime.now().uptimeNanoseconds
            if block >= Self.warmupBlocks {
                durations.append(Double(t1 - t0) / 1e6)
                cpuDurations.append(Double(c1 - c0) / 1e6)
                for i in 0..<frameCount { peak = max(peak, abs(left[i])) }
                minVoices = min(minVoices, gdsp_active_voices(streaming.handle))
                minLive = min(minLive, gdsp_debug_live_voices(streaming.handle))
            }
        }

        let budgetMs = Double(frameCount) / Double(Const.sampleRate) * 1000
        let sorted = durations.sorted()
        let mean = durations.reduce(0, +) / Double(durations.count)
        let p99 = sorted[Int(Double(sorted.count) * 0.99)]
        let maxMs = sorted.last ?? 0
        let cpuSorted = cpuDurations.sorted()
        let cpuMean = cpuDurations.reduce(0, +) / Double(cpuDurations.count)
        let cpuP99 = cpuSorted[Int(Double(cpuSorted.count) * 0.99)]
        let cpuMax = cpuSorted.last ?? 0
        func pct(_ ms: Double) -> String { String(format: "%.2f%%", ms / budgetMs * 100) }
        print(String(format: "BENCH %@ budget %.3f ms | mean %.4f ms (%@) | p99 %.4f ms (%@) | max %.4f ms (%@) | min active voices %d | min live %d | peak %.3f",
                     name, budgetMs, mean, pct(mean), p99, pct(p99), maxMs, pct(maxMs), minVoices, minLive, peak))
        print(String(format: "BENCH %@ thread CPU | mean %@ | p99 %@ | max %@",
                     name, pct(cpuMean), pct(cpuP99), pct(cpuMax)))
        #expect(peak > 0.001, "benchmark must be producing audio")
        #expect(cpuMax / budgetMs < 0.25, "\(name): whole-callback CPU max \(pct(cpuMax)) of the budget")
    }
}
