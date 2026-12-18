import Testing
import Foundation
import AVFoundation
import Accelerate
import os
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
                      "Waveguide all filters steady", "Waveguide all ladders steady", "Waveguide all screams steady",
                      "Waveguide all filters drive 0", "Waveguide all filters steady drive 0",
                      "Waveguide sends", "Waveguide sends switching", "Waveguide PerBand sends",
                      "Waveguide PITCH sends", "Waveguide BBD sends", "Waveguide WG sends",
                      "Waveguide delays modulated", "Waveguide envelopes", "Waveguide crush stutter",
                      "Waveguide Spring sends", "Waveguide Diffusion sends", "Waveguide Granular sends",
                      "Waveguide Plate sends", "Waveguide Modal sends", "Waveguide reverbs modulated",
                      "Waveguide master analog", "Waveguide master hot", "Waveguide master switching"])
    func wholeCallbackCPU(name: String) throws {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        guard Self.selected(name) else { return }
        let result = try Self.measure(name: name)
        // Ruling 23 (plan review 7): four trigger envelopes on synth and
        // filter targets cost at most 1.5x the "Waveguide all filters" mean
        // of the same process run (measured now when that case did not run).
        if name == "Waveguide envelopes" {
            let reference = try Self.recordedMean("Waveguide all filters")
            print(String(format: "BENCH Waveguide envelopes / Waveguide all filters mean %.3f",
                         result.mean / reference))
            #expect(result.mean <= 1.5 * reference,
                    "Waveguide envelopes mean \(result.mean) ms over 1.5x Waveguide all filters \(reference) ms")
        }
    }

    /// `GROOVY_BENCH_ONLY` names one case or a comma list (for example
    /// `GROOVY_BENCH_ONLY="PhaseDist,VOSIM"`); unset or empty runs them all.
    /// For re-running a suspect case interleaved without the whole suite.
    static func selected(_ name: String) -> Bool {
        guard let only = ProcessInfo.processInfo.environment["GROOVY_BENCH_ONLY"], !only.isEmpty else { return true }
        return only.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == name }
    }

    /// Means (ms) of the cases measured in this process, by name.
    private static let means = OSAllocatedUnfairLock<[String: Double]>(initialState: [:])

    /// The mean of case `name` from this run, measuring it if it has not run.
    static func recordedMean(_ name: String) throws -> Double {
        if let m = means.withLock({ $0[name] }) { return m }
        return try measure(name: name).mean
    }

    /// The whole-callback gate: thread-CPU p99 under this share of the
    /// 512-frame budget (2026-12-12 p99 gate). The max is report-only.
    static let cpuBar = 0.25

    /// The p99 the gate and the `BENCH` lines use: the value at index
    /// `Int(count * 0.99)` of the sorted values (the 200th-worst of 20 000).
    static func p99(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[Int(Double(sorted.count) * 0.99)]
    }

    /// The gate itself, on synthetic values (no rendering, runs in every
    /// `swift test`): 199 blocks over the bar in 20 000 pass, 200 fail, and
    /// one huge block does not move the p99.
    @Test func p99GateOnSyntheticBlocks() {
        let budget = 11.61
        let low = 0.10 * budget
        let high = 0.30 * budget
        func blocks(over: Int) -> [Double] {
            Array(repeating: low, count: 20_000 - over) + Array(repeating: high, count: over)
        }
        #expect(Self.p99(blocks(over: 199)) / budget < Self.cpuBar, "199 blocks over the bar must pass")
        #expect(Self.p99(blocks(over: 200)) / budget >= Self.cpuBar, "200 blocks over the bar must fail")
        var spike = blocks(over: 0)
        spike[1234] = 100 * budget
        #expect(Self.p99(spike) == low, "one huge block must not move the p99")
    }

    /// Runs one case: prints its timings, checks its CPU p99, records its mean.
    @discardableResult
    static func measure(name: String) throws -> (mean: Double, cpuP99: Double) {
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
        // (drive 0.5), and every track's cutoff has an LFO on it, added to
        // the two synth LFOs. The master has no LFO path in the callback, so
        // its filter runs unmodulated.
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
        // "... steady": the same without the cutoff LFOs (synth LFOs kept),
        // so no filter control ramps and the steady-block path runs.
        // "... drive 0": the same at DRIVE 0 on every filter (every other
        // filter case runs DRIVE 0.5), so the plain drive path runs
        // (portable libm follow-up, Task 11).
        // "Waveguide sends": every track runs a delay (type 1) and a reverb
        // (type 1) with the send open. "... sends switching": every 4 blocks
        // every processor's send toggles, so a ramp or a closed send runs on
        // most blocks. "Waveguide PerBand sends": as "Waveguide sends" with
        // every delay on PerBand (type 3), which once doubled the callback
        // CPU (class property reads per sample). "Waveguide PITCH sends": as
        // "Waveguide sends" with every delay on PITCH (type 4, C++ since
        // 2026-11-04) at its defaults (SHIFT +7, GRAIN 60); the six
        // delays start together, so their splice searches share callbacks.
        // "Waveguide envelopes": "Waveguide all filters" plus four trigger
        // envelopes (ruling 23), triggered by kick, snare, hat and bass,
        // each with a Tune route and a filter FREQ route on two other
        // tracks, A 0, D 120 ms, GATE 2. Every step hits, so every envelope
        // stays non-zero and the routed voices and filters always run in
        // sub-blocks.
        // "Waveguide crush stutter": every track crushes (RATE 4, BITS 8),
        // tracks 0-2 stutter (LEN 2), the master crushes (BITS 10) and
        // stutters (LEN 4), and one LFO (2 Hz sine, amount 0.3) moves
        // track 0's crush RATE and track 1's stutter LEN (FX to C++ item 1
        // baseline).
        // "Waveguide BBD sends": as "Waveguide sends" with every delay on
        // BBD (type 2, chip 0, LFO depth 0.2 at rate 3). "Waveguide WG
        // sends": every delay on Waveguide (type 5) at its defaults.
        // "Waveguide delays modulated": Euclidean (type 1) on tracks 0-2 and
        // BBD on 3-5, one LFO (2 Hz sine, amount 0.3) on `dlMix` and
        // `dlTime` of tracks 0 and 3, so the glide and MIX-ramp paths run
        // (FX to C++ item 2 baseline).
        // "Waveguide Spring sends", "... Diffusion sends", "... Granular
        // sends", "... Plate sends", "... Modal sends": as "Waveguide sends"
        // (every track a Euclidean delay and a reverb, send open; that case
        // covers FDN) with every reverb on Spring (type 2), Diffusion (3),
        // Granular (4), Plate (5) or Modal (6, preset 3 Cymbal, 12 modes),
        // each at its `reverbParams` defaults.
        // "Waveguide reverbs modulated": Euclidean delays as "Waveguide
        // sends", reverbs FDN on tracks 0-1, Spring on 2, Plate on 3, Modal
        // on 4 and Granular on 5, one LFO (2 Hz sine, amount 0.3) on `rvMix`
        // and `rvSize` of track 0, `rvTension` of 2, `rvTone` of 4 and
        // `rvDensity` of 5, so the glide, gain-ramp and Modal bank-ramp
        // paths run (FX to C++ item 3 baseline).
        // "Waveguide master analog": the typical FX plus the app's master
        // chain (`SequencerEngine.rebuildMasterChain`: Compressor, Tape,
        // Transformer, Valve, Console Bus, Limiter), the four analog stages
        // un-bypassed at their defaults through `setAnalogParams`, the
        // Compressor and Limiter at defaults. "Waveguide master hot": as
        // master analog plus `comp_mix` 0.5, `comp_threshold` -24,
        // `tape_speed` 2, `xform_core` 2, `valve_drive` 6, `valve_tube` 2,
        // `bus_slew` 0.85, `bus_channels` 64, `lim_drive` 6, so the NY
        // mix, the slew knee, the flux knee and the limiter all engage.
        // "Waveguide master switching": master analog, and every 8 blocks
        // one `setAnalogParams` publish that toggles `valve_bypass` and
        // steps `xform_core`, so adoption and the un-bypass reset run
        // (FX to C++ item 4 baseline). The other cases run an empty chain.
        let masterHot = name == "Waveguide master hot"
        let masterSwitching = name == "Waveguide master switching"
        let masterAnalog = name == "Waveguide master analog" || masterHot || masterSwitching
        let reverbSendTypes: [String: Double] = [
            "Waveguide Spring sends": 2, "Waveguide Diffusion sends": 3, "Waveguide Granular sends": 4,
            "Waveguide Plate sends": 5, "Waveguide Modal sends": 6]
        let reverbSendType = reverbSendTypes[name]
        let reverbsModulated = name == "Waveguide reverbs modulated"
        let bbdSends = name == "Waveguide BBD sends"
        let wgSends = name == "Waveguide WG sends"
        let delaysModulated = name == "Waveguide delays modulated"
        let envelopes = name == "Waveguide envelopes"
        let crushStutter = name == "Waveguide crush stutter"
        let pitchSends = name == "Waveguide PITCH sends"
        let sendsSwitching = name == "Waveguide sends switching"
        let perBandSends = name == "Waveguide PerBand sends"
        let sends = name == "Waveguide sends" || sendsSwitching || perBandSends || pitchSends
            || bbdSends || wgSends || delaysModulated || reverbSendType != nil || reverbsModulated
        let driveZero = name.hasSuffix(" drive 0")
        let variant = driveZero ? String(name.dropLast(8)) : name
        let top = variant.hasSuffix(" top")
        let steady = variant.hasSuffix(" steady")
        let base = top ? String(variant.dropLast(4)) : steady ? String(variant.dropLast(7)) : variant
        let switching = base.hasSuffix(" ladders switching")
        let screamSwitching = base.hasSuffix(" screams switching")
        let allScreams = base.hasSuffix(" all screams")
        let allLadders = base.hasSuffix(" all ladders") || switching || screamSwitching
        let allFilters = base.hasSuffix(" all filters") || allLadders || allScreams || envelopes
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
        pattern.preparePublished(stepSamples: position.stepSamples)
        var needsSwap = false
        var trackFX = (0..<tc).map { _ in FXState() }
        var masterFX = FXState()
        let fxChain = TrackFXChain(sampleRate: Const.sampleRate)
        /// The lanes adopt the controls set below (quiescent: before or
        /// between blocks, as `renderBlock` adopts at its top).
        func adoptFX() {
            for t in 0..<tc { fxChain.adopt(lane: t, trackFX[t].controls) }
            fxChain.adopt(lane: TrackFXChain.masterLane, masterFX.controls)
        }
        let trackBuffers = TrackBuffers(tracks: tc, capacity: frameCount)
        let masterBuffers = TrackBuffers(tracks: 1, capacity: frameCount)
        let trackDelays = fxChain.delays
        let trackReverbs = fxChain.reverbs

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
                trackFX[t].filterDrive = driveZero ? 0 : 0.5
                if top { trackFX[t].filterRes = 20 }
                if allLadders { trackFX[t].filterModel = 1; trackFX[t].filterSlope = 1 }
                if allScreams { trackFX[t].filterModel = 2; trackFX[t].filterVoice = 1; trackFX[t].filterSlope = 1 }
            }
            masterFX.filterOn = true
            masterFX.filterDrive = driveZero ? 0 : 0.5
            if top { masterFX.filterRes = 20 }
            if allLadders { masterFX.filterModel = 1; masterFX.filterSlope = 1 }
            if allScreams { masterFX.filterModel = 2; masterFX.filterVoice = 1; masterFX.filterSlope = 1 }
        }
        if crushStutter {
            for t in 0..<tc {
                trackFX[t].crushOn = true
                trackFX[t].crushRate = 4
                trackFX[t].crushBits = 8
                if t < 3 {
                    trackFX[t].stutterOn = true
                    trackFX[t].stutterLen = 2
                }
            }
            masterFX.crushOn = true
            masterFX.crushBits = 10
            masterFX.stutterOn = true
            masterFX.stutterLen = 4
        }
        adoptFX()
        var fx = TrackFXUIState()
        fx.reverbType = 1
        fx.rvMix = 0.3
        for t in [4, 5] {
            trackReverbs[t].updateType(Int(fx.reverbType), sampleRate: Const.sampleRate)
            trackReverbs[t].updateParams(fx.reverbParams)
        }

        if sends {
            var sfx = TrackFXUIState()
            sfx.delayType = perBandSends ? 3 : pitchSends ? 4 : bbdSends ? 2 : wgSends ? 5 : 1
            sfx.reverbType = 1
            if bbdSends {
                sfx.dlChip = 0
                sfx.dlLfoDepth = 0.2
                sfx.dlLfoRate = 3
            }
            for t in 0..<tc {
                if delaysModulated {
                    sfx.delayType = t < 3 ? 1 : 2
                }
                trackDelays[t].updateType(Int(sfx.delayType), sampleRate: Const.sampleRate)
                trackDelays[t].updateParams(sfx.delayParams(bpm: pattern.bpm))
                if let rt = reverbSendType { sfx.reverbType = rt }
                if reverbsModulated { sfx.reverbType = [1, 1, 2, 5, 6, 4][t] }
                if sfx.reverbType == 6 { sfx.rvModes = 3 }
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
        if allFilters && !steady {
            allLFOs += (0..<tc).map { t in
                let l = LFO()
                l.enabled = true
                l.shape = .sine
                l.rateHz = 3
                l.bindings = [LFOBinding(target: LFOTarget(trackIndex: t, kind: .filterFreq), amount: 0.5)]
                return l
            }
        }
        if crushStutter {
            let l = LFO()
            l.enabled = true
            l.shape = .sine
            l.rateHz = 2
            l.bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .crushRate), amount: 0.3),
                          LFOBinding(target: LFOTarget(trackIndex: 1, kind: .stutterLen), amount: 0.3)]
            allLFOs.append(l)
        }
        if delaysModulated {
            let l = LFO()
            l.enabled = true
            l.shape = .sine
            l.rateHz = 2
            l.bindings = [0, 3].flatMap { t in
                [LFOBinding(target: LFOTarget(trackIndex: t, kind: .dlMix), amount: 0.3),
                 LFOBinding(target: LFOTarget(trackIndex: t, kind: .dlTime), amount: 0.3)]
            }
            allLFOs.append(l)
        }
        if reverbsModulated {
            let l = LFO()
            l.enabled = true
            l.shape = .sine
            l.rateHz = 2
            l.bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .rvMix), amount: 0.3),
                          LFOBinding(target: LFOTarget(trackIndex: 0, kind: .rvSize), amount: 0.3),
                          LFOBinding(target: LFOTarget(trackIndex: 2, kind: .rvTension), amount: 0.3),
                          LFOBinding(target: LFOTarget(trackIndex: 4, kind: .rvTone), amount: 0.3),
                          LFOBinding(target: LFOTarget(trackIndex: 5, kind: .rvDensity), amount: 0.3)]
            allLFOs.append(l)
        }
        if envelopes {
            let tuneKey = try #require(keys.first { $0.hasSuffix("_tune") })
            var configs: [GDSPEnvConfig] = []
            for trigger in [0, 1, 2, 5] {
                let env = TriggerEnvelope()
                env.trigger = trigger
                env.attackMs = 0
                env.decayMs = 120
                env.gateSteps = 2
                var tune = LFOTarget(trackIndex: (trigger + 1) % tc, kind: .synth, param: tuneKey)
                StreamedEngines.resolve(&tune, in: pattern)
                #expect(tune.synthSlot >= 0, "\(name): \(tuneKey) resolves")
                env.bindings = [LFOBinding(target: tune, amount: 0.3),
                                LFOBinding(target: LFOTarget(trackIndex: (trigger + 2) % tc, kind: .filterFreq),
                                           amount: 0.4)]
                configs.append(env.gdspConfig())
            }
            streaming.publishEnvelopes(configs)
            #expect(streaming.envelopeTriggerMask == 0b100111)
        }
        let modTable = ModOffsetTable(trackCount: tc)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: tc)
        // The master cases render the engine's own chain, set through its
        // setters; the others an empty chain.
        let masterEngine = masterAnalog ? SequencerEngine() : nil
        let analogOn: [String: Double] = ["tape_bypass": 0, "xform_bypass": 0, "valve_bypass": 0, "bus_bypass": 0]
        if let masterEngine {
            masterEngine.rebuildMasterChain()
            masterEngine.setAnalogParams(analogOn)
            if masterHot {
                masterEngine.setDynamicsParams(["comp_mix": 0.5, "comp_threshold": -24, "lim_drive": 6])
                masterEngine.setAnalogParams(["tape_speed": 2, "xform_core": 2, "valve_drive": 6, "valve_tube": 2,
                                              "bus_slew": 0.85, "bus_channels": 64])
            }
        }
        let chain = masterEngine?.masterBusChain ?? MasterBusChain()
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
        var compGR: Float = 0
        var limGR: Float = 0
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
            if switching || screamSwitching { adoptFX() }
            if masterSwitching && block % 8 == 0, let masterEngine {
                let step = block / 8
                masterEngine.setAnalogParams(["valve_bypass": step % 2 == 0 ? 1 : 0,
                                              "xform_core": Double(step % 3)])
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
                fxChain: fxChain,
                lfos: allLFOs, modTable: modTable, mixRamps: &mixRamps,
                modMonitor: modMonitor,
                masterBusChain: chain,
                trackBuffers: trackBuffers,
                masterBuffers: masterBuffers,
                meterState: meterState)
            let c1 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let t1 = DispatchTime.now().uptimeNanoseconds
            if masterHot {
                // Outside the timed region: the compressor and limiter engage.
                compGR = max(compGR, chain.gainReductionDb)
                limGR = max(limGR, chain.limiterGainReductionDb)
            }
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
        let cpuP99 = Self.p99(cpuDurations)
        let cpuMax = cpuSorted.last ?? 0
        func pct(_ ms: Double) -> String { String(format: "%.2f%%", ms / budgetMs * 100) }
        print(String(format: "BENCH %@ budget %.3f ms | mean %.4f ms (%@) | p99 %.4f ms (%@) | max %.4f ms (%@) | min active voices %d | min live %d | peak %.3f",
                     name, budgetMs, mean, pct(mean), p99, pct(p99), maxMs, pct(maxMs), minVoices, minLive, peak))
        print(String(format: "BENCH %@ thread CPU | mean %@ | p99 %@ | max %@",
                     name, pct(cpuMean), pct(cpuP99), pct(cpuMax)))
        #expect(peak > 0.001, "benchmark must be producing audio")
        if masterHot {
            print(String(format: "BENCH %@ max gain reduction | compressor %.2f dB | limiter %.2f dB",
                         name, compGR, limGR))
            #expect(compGR > 0, "\(name): the compressor reduces")
            #expect(limGR > 0, "\(name): the limiter reduces")
        }
        // The gate is p99 thread CPU (2026-12-12 p99 gate): the max is one
        // block and spikes on this machine with mean and p99 unchanged, so it
        // is printed above for the record but does not fail a run.
        #expect(cpuP99 / budgetMs < Self.cpuBar, "\(name): whole-callback CPU p99 \(pct(cpuP99)) of the budget")
        means.withLock { $0[name] = mean }
        return (mean, cpuP99)
    }

    /// The soft clip alone (FX to C++ item 4, Task 2; ruling 9): ns per
    /// sample of the vForce `vvtanhf` + `vDSP_vsmul` it replaced, the C++
    /// portable soft clip, and the clamped 7/6 Pade of JUCE's
    /// `FastMathApproximations::tanh` (test only: the Task 16 Step 3
    /// fallback), each over a 4096-sample buffer of seeded input (peak
    /// about 2) refilled before every pass, 20 000 passes. Prints
    /// `BENCH softclip <variant> <ns> ns/sample`.
    @Test func softClipMicro() {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        guard Self.selected("softclip") else { return }
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        defer { pthread_set_qos_class_self_np(QOS_CLASS_DEFAULT, 0) }
        let n = 4096
        let repeats = 20_000
        var rng = SplitMix64(seed: 0x50F7)
        let source = (0..<n).map { _ in Float((Double(rng.next() >> 11) / Double(1 << 53) * 2 - 1) * 2) }
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { buf.deallocate() }
        let ceiling = Const.softClipCeiling

        /// Clamped 7/6 Pade (JUCE FastMathApproximations::tanh, valid on
        /// [-5, 5]): input clamped to [-5, 5], output to [-1, 1].
        @inline(__always) func pade(_ v: Float) -> Float {
            let x = v < -5 ? -5 : (v > 5 ? 5 : v)
            let x2 = x * x
            let num = x * (135_135 + x2 * (17_325 + x2 * (378 + x2)))
            let den = 135_135 + x2 * (62_370 + x2 * (3_150 + 28 * x2))
            let t = num / den
            return t < -1 ? -1 : (t > 1 ? 1 : t)
        }

        let variants: [(String, () -> Void)] = [
            ("vvtanhf+vsmul", {
                var count = Int32(n)
                vvtanhf(buf, buf, &count)
                var c = ceiling
                vDSP_vsmul(buf, 1, &c, buf, 1, vDSP_Length(n))
            }),
            ("portable C++", { gdsp_soft_clip(buf, Int32(n)) }),
            ("pade 7/6", { for i in 0..<n { buf[i] = pade(buf[i]) * ceiling } }),
        ]
        var sink: Float = 0
        for (name, run) in variants {
            var total: UInt64 = 0
            for pass in 0..<(repeats + 200) {
                source.withUnsafeBufferPointer { buf.update(from: $0.baseAddress!, count: n) }
                let t0 = DispatchTime.now().uptimeNanoseconds
                run()
                let t1 = DispatchTime.now().uptimeNanoseconds
                if pass >= 200 { total += t1 - t0 }
                sink += buf[pass % n]
            }
            let ns = Double(total) / Double(repeats * n)
            print(String(format: "BENCH softclip %@ %.3f ns/sample", name, ns))
        }
        #expect(sink.isFinite)
        // The release loop (vectorised) agrees bit for bit with the scalar
        // portable tanh on this buffer.
        source.withUnsafeBufferPointer { buf.update(from: $0.baseAddress!, count: n) }
        gdsp_soft_clip(buf, Int32(n))
        #expect((0..<n).allSatisfy { buf[$0].bitPattern == (gdsp_portable_tanh(source[$0]) * ceiling).bitPattern },
                "the release soft clip differs from the scalar portable tanh")
    }

    /// Calibration latency (A9, plan review 5): a real
    /// `StreamedSetupPublisher` publishing into a `StreamingVoices`; a knob
    /// drag calls `invalidate` with a new value every 16 ms for 1 s, then
    /// once more, and the case times the last `invalidate` to the publish
    /// of that value (seen in `lastSetups`), worst of 9 runs: first the
    /// phase-1 publish (the playing note, E1 on step 0, plus the reference
    /// note and the A8 seed renders), then the full 21-note publish. Also
    /// prints the single `StreamedEngines.setup` time (median of 9), which
    /// includes the A8 seed renders. The A9 bar is a hard 50 ms on the
    /// first; Scanned meets it because its phase 1 reuses the cached seed
    /// scales. The two Noise cases (`sc_shape` Noise, whose phase 1
    /// publishes coarse seed scales, 2026-12-12 Noise latency; 90 / 115 ms
    /// before) are held to 50 ms at 1 note and 70 ms at 4 notes. This
    /// machine has one-off spikes, so a measurement over the bar reruns
    /// once (both printed) and only the rerun is asserted.
    /// `GROOVY_BENCH_ONLY` selects cases by name.
    @Test("Calibration latency during a knob drag",
          arguments: ["Waveguide", "Waveguide drift", "Scanned heavy drift", "Scanned heavy drift 4 notes",
                      "Scanned heavy drift Noise", "Scanned heavy drift Noise 4 notes"])
    func calibrationLatency(name: String) throws {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        guard Self.selected(name) else { return }
        let scanned = name.hasPrefix("Scanned")
        let engineName = scanned ? "Scanned" : "Waveguide"
        let engine = try #require(SynthEngines.all.first { $0.name == engineName })
        let knob = scanned ? "sc_brightness" : "wg_brightness"
        var base: [String: Double] = [:]
        if scanned {
            base["sc_masses"] = 128
            base["sc_sim_speed"] = 4
        }
        let noise = name.contains(" Noise")
        if noise { base["sc_shape"] = Double(StreamedEngines.scannedNoiseShape) }
        var track = SequencerPattern().tracks[5]
        track.engine = engine
        track.steps[0] = true
        track.notes[0] = "E1"
        if name.hasSuffix(" 4 notes") {
            // Four playing notes, spread over the table (none is C2).
            for (s, n) in [(4, "A1"), (8, "G2"), (12, "D3")] {
                track.steps[s] = true
                track.notes[s] = n
            }
        }
        if name.contains(" drift") {
            track.stemA = [Bool](repeating: true, count: track.steps.count)
            track.stemB = [Bool](repeating: true, count: track.steps.count)
            track.timbreDrift = 0.15
        }
        let index = try #require(Const.tracks.firstIndex(of: track.name))
        let drift: Float = track.stemA != nil && track.stemB != nil ? track.timbreDrift : 0

        func params(_ v: Double) -> [String: Double] {
            var p = base
            p[knob] = v
            return p
        }
        func merged(_ v: Double) -> [String: Double] {
            var p = engine.defaultParams
            for (k, x) in params(v) { p[k] = x }
            return p
        }
        func same<T>(_ a: T, _ b: T) -> Bool {
            withUnsafeBytes(of: a) { x in
                withUnsafeBytes(of: b) { y in
                    guard let px = x.baseAddress, let py = y.baseAddress else { return true }
                    return memcmp(px, py, x.count) == 0
                }
            }
        }

        // Single setup time, median of 9.
        var setupMs: [Double] = []
        for run in 0..<9 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            _ = StreamedEngines.setup(engine: engine, params: merged(0.3 + 0.01 * Double(run)),
                                      drift: drift, trackName: track.name)
            setupMs.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        }
        let setupMedian = setupMs.sorted()[setupMs.count / 2]

        func measure() -> (first: Double, full: Double) {
            var worstFirst = 0.0, worst = 0.0
            for run in 0..<9 {
                let streaming = StreamingVoices(sampleRate: Const.sampleRate)
                let publisher = StreamedSetupPublisher()
                publisher.streaming = streaming
                publisher.publishAll(tracks: [track], userParams: [track.name: params(0.5)])
                // The drag: 61 values 16 ms apart (about 1 s), phase-shifted per
                // run so the last one lands at a different point of a calibration.
                let drag = 61
                var last = 0.0
                for i in 0..<drag {
                    last = 0.2 + 0.7 * Double(i) / Double(drag) + 0.0007 * Double(run)
                    publisher.invalidate(track: track, userParams: params(last))
                    usleep(UInt32(16_000 + (i == drag - 1 ? run * 1_700 : 0)))
                }
                last = 0.95
                let full = StreamedEngines.setup(engine: engine, params: merged(last), drift: drift,
                                                 trackName: track.name)
                let t0 = DispatchTime.now().uptimeNanoseconds
                publisher.invalidate(track: track, userParams: params(last))
                while !same(streaming.lastSetups[index].base, full.base) { usleep(50) }
                let t1 = DispatchTime.now().uptimeNanoseconds
                while !same(streaming.lastSetups[index].gain, full.gain)
                        || !same(streaming.lastSetups[index].gainDrifted, full.gainDrifted) { usleep(50) }
                let t2 = DispatchTime.now().uptimeNanoseconds
                worstFirst = max(worstFirst, Double(t1 - t0) / 1e6)
                worst = max(worst, Double(t2 - t0) / 1e6)
                publisher.waitUntilIdle()
            }
            return (worstFirst, worst)
        }
        var m = measure()
        func report(_ note: String) {
            print(String(format: "CALIB %@ drag-to-first-publish %.1f ms | drag-to-publish %.1f ms | setup %.1f ms%@",
                         name, m.first, m.full, setupMedian, note))
        }
        let bar: Double = noise && name.hasSuffix(" 4 notes") ? 70 : 50
        if m.first > bar {
            report(" (spike, rerunning)")
            m = measure()
            report(" (rerun)")
        } else {
            report("")
        }
        #expect(m.first <= bar, "\(name) drag-to-first-publish \(m.first) ms over \(bar) ms")
    }

    /// Direct timing of `gdsp_filter_process` (filter follow-ups C2, plan
    /// review 11): one channel, 20 000 blocks of 512 frames on seeded
    /// noise, drive 0.5, per model: steady params against the same params
    /// with FREQ stepping every block (so every control line runs per frame).
    @Test("gdsp_filter_process, steady against FREQ ramping",
          arguments: ["SVF 12", "LADDER 24", "SCREAM DIODE 24"])
    func filterProcessSteadyVsRamp(name: String) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        defer { pthread_set_qos_class_self_np(QOS_CLASS_DEFAULT, 0) }
        let model: Int32 = name.hasPrefix("LADDER") ? 1 : name.hasPrefix("SCREAM") ? 2 : 0
        let slope: Int32 = name.hasSuffix("24") ? 1 : 0
        func params(_ hz: Float) -> GDSPFilterParams {
            GDSPFilterParams(on: 1, model: model, type: 0, cutoffHz: hz, res: 2, drive: 0.5,
                             slope: slope, bass: 1, voice: 1)
        }
        var rng: UInt64 = 0x5EED
        let noise = (0..<Self.frames).map { _ -> Float in
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(truncatingIfNeeded: rng >> 32)) / Float(Int32.max) * 0.5
        }
        let left = UnsafeMutablePointer<Float>.allocate(capacity: Self.frames)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: Self.frames)
        defer { left.deallocate(); right.deallocate() }
        func run(ramp: Bool) -> Double {
            let bank = gdsp_filter_create(Int32(Const.sampleRate))
            defer { gdsp_filter_destroy(bank) }
            var total: UInt64 = 0
            for block in 0..<(Self.warmupBlocks + Self.timedBlocks) {
                var p = params(ramp && block % 2 == 1 ? 1100 : 1000)
                for i in 0..<Self.frames { left[i] = noise[i]; right[i] = noise[i] }
                let c0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                gdsp_filter_process(bank, 0, left, right, Int32(Self.frames), &p)
                let c1 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                if block >= Self.warmupBlocks { total += c1 - c0 }
            }
            return Double(total) / Double(Self.timedBlocks) / 1000
        }
        let steady = run(ramp: false)
        let ramp = run(ramp: true)
        print(String(format: "FILTERTIME %@ | steady %.2f us/block | FREQ ramp %.2f us/block | steady / ramp %.3f",
                     name, steady, ramp, steady / ramp))
    }

    /// The PITCH delay (`gdsp_delay_*` of type PITCH, driven directly;
    /// post-migration clean-up A, ruling 31): six stereo instances on a
    /// deterministic 512-frame stream (220 Hz sine plus noise, an impulse
    /// every 2 s), thread CPU per block for all six. The six start
    /// together, so they splice in the same blocks: the max is that spike.
    /// GRAIN 20 is the UI minimum (most splices). The mean must stay
    /// within 1.5x the baseline, a generous ceiling against machine noise;
    /// the gate still compares the numbers by hand. Baseline: the mean of
    /// three release runs (post-migration clean-up A, Task 9, ruling 31;
    /// "As built" in `docs/plans/2026-12-12-post-migration-cleanup-a-plan.md`).
    /// The move to `gdsp_delay_*` is neutral (both harnesses end in
    /// `gdsp_pitchshift_process` and measure the same); the new constant
    /// absorbs drift since v0.9 that predates that move.
    @Test("PITCH delay: C++", arguments: [60.0, 20.0])
    func pitchShiftCpp(grain: Double) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        defer { pthread_set_qos_class_self_np(QOS_CLASS_DEFAULT, 0) }
        let sr = Const.sampleRate
        let params: [String: Double] = ["dl_time": 200, "dl_shift": 7, "dl_grain": grain, "dl_feedback": 0.5,
                                        "dl_filter": 12000, "dl_mix": 0.5]
        var rng: UInt64 = 0xC0FFEE
        let loop = (0..<(2 * sr)).map { i -> Float in
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let noise = Float(Int32(truncatingIfNeeded: rng >> 32)) / Float(Int32.max) * 0.05
            return 0.3 * sin(2 * .pi * 220 * Float(i) / Float(sr)) + noise + (i == 0 ? 0.9 : 0)
        }
        let units = (0..<6).map { _ in gdsp_delay_create(Int32(GDSP_DELAY_PITCH), Int32(sr))! }
        defer { for u in units { gdsp_delay_destroy(u) } }
        var cp = GDSPDelayParams(type: Int(GDSP_DELAY_PITCH), params: params, bank: nil)
        for u in units { gdsp_delay_update(u, &cp) }
        var ls = [[Float]](repeating: [Float](repeating: 0, count: Self.frames), count: 6)
        var rs = ls
        var ms: [Double] = []
        for block in 0..<(Self.warmupBlocks + Self.timedBlocks) {
            let start = (block * Self.frames) % (loop.count - Self.frames)
            for t in 0..<6 {
                for i in 0..<Self.frames { ls[t][i] = loop[start + i]; rs[t][i] = loop[start + i] }
            }
            let c0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            for t in 0..<6 {
                ls[t].withUnsafeMutableBufferPointer { l in
                    rs[t].withUnsafeMutableBufferPointer { r in
                        gdsp_delay_process(units[t], l.baseAddress, r.baseAddress, Int32(Self.frames))
                    }
                }
            }
            let c1 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            if block >= Self.warmupBlocks { ms.append(Double(c1 - c0) / 1e6) }
        }
        let sorted = ms.sorted()
        let mean = ms.reduce(0, +) / Double(ms.count)
        print(String(format: "BENCH PITCH grain %.0f mean %.4f / p99 %.4f / max %.4f ms",
                     grain, mean, sorted[Int(Double(sorted.count) * 0.99)], sorted.last ?? 0))
        let baseline = grain == 20 ? 0.0843 : 0.0562
        #expect(mean <= 1.5 * baseline, "PITCH grain \(grain) mean \(mean) ms over 1.5x the \(baseline) ms baseline")
    }
}
