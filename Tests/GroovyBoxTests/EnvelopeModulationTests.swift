import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Voices and the track filter follow the trigger envelopes in sub-blocks
/// of at most 32 samples (trigger envelopes plan, Task 3, rulings 6-9).
/// Live renders through `renderBlock` with fixed hit lists; the debug
/// traces record each sub-block's start and value.
@Suite("Envelope modulation")
@MainActor
struct EnvelopeModulationTests {
    static let kick = EnvelopeRig.index("kick")
    static let snare = EnvelopeRig.index("snare")
    static let bass = EnvelopeRig.index("bass")
    static let block = 512

    struct Trace { var starts: [Int]; var values: [Float]; var end: Int }

    static func voiceSlots(_ h: OpaquePointer, track: Int) -> [Int] {
        (0..<Int(GDSP_VOICE_SLOTS)).filter { gdsp_debug_voice_track(h, Int32($0)) == Int32(track) }
    }

    static func voiceTrace(_ h: OpaquePointer, slot: Int) -> Trace {
        var starts = [Int32](repeating: -1, count: 300), values = [Float](repeating: .nan, count: 300)
        let n = Int(gdsp_debug_voice_trace(h, Int32(slot), &starts, &values, 300))
        return Trace(starts: starts[0..<n].map(Int.init), values: Array(values[0..<n]), end: Int(starts[n]))
    }

    static func filterTrace(_ bank: FilterBank, channel: Int) -> Trace {
        var starts = [Int32](repeating: -1, count: 300), hz = [Float](repeating: .nan, count: 300)
        let n = Int(gdsp_debug_filter_trace(bank.handle, Int32(channel), &starts, &hz, 300))
        return Trace(starts: starts[0..<n].map(Int.init), values: Array(hz[0..<n]), end: Int(starts[n]))
    }

    /// Slot index and knob law of `key` on `engine`.
    static func slot(_ key: String, engine: any SynthEngine) throws -> (index: Int, range: ClosedRange<Double>, curve: Double) {
        let keys = try #require(StreamedEngines.slotKeys(for: engine))
        let i = try #require(keys.firstIndex(of: key))
        let k = engine.streamKind
        return (i, Double(gdsp_slot_lower(k, Int32(i)))...Double(gdsp_slot_upper(k, Int32(i))),
                Double(gdsp_slot_curve(k, Int32(i))))
    }

    /// `base` moved by `offset` in knob space (ParamCurve), as a Float.
    static func moved(_ base: Double, _ offset: Double, range: ClosedRange<Double>, curve: Double) -> Double {
        ParamCurve.denormalise(ParamCurve.normalise(base, range: range, curve: curve) + offset,
                               range: range, curve: curve)
    }

    /// Bass on step 0 (ringing), kick (Waveguide, velocity 1) on step 1;
    /// ENV 1 triggered by the kick.
    static func rig(kickSteps: [Int] = [1], bassSteps: [Int] = [0],
                    extra: (PatternView) -> Void = { _ in }) -> EnvelopeRig {
        let r = EnvelopeRig { pv in
            pv.bpm = 120
            pv.setGroove("Straight")
            pv.setEngine(track: "kick", engine: WaveguideEngine())
            for s in kickSteps {
                pv.setStep(track: "kick", step: s, active: true)
                pv.setVelocity(track: "kick", step: s, velocity: 1)
            }
            for s in bassSteps { pv.setStep(track: "bass", step: s, active: true) }
            extra(pv)
        }
        let env = r.engine.envelopes[0]
        TriggerEnvelope.batch([env]) {
            env.trigger = kick
            env.attackMs = 0
            env.decayMs = 50
            env.gateSteps = 16
        }
        return r
    }

    @Test("the C++ filter knob laws match ModTarget")
    func filterKnobLawsMatchModTarget() throws {
        for (t, target) in [ModTarget.filterFreq, .filterRes, .filterDrive, .filterBass].enumerated() {
            var lo: Float = 0, hi: Float = 0, curve: Float = 0
            gdsp_debug_env_filter_knob(Int32(t), &lo, &hi, &curve)
            let k = try #require(target.knob())
            #expect(Double(lo) == k.range.lowerBound, "\(target)")
            #expect(Double(hi) == k.range.upperBound, "\(target)")
            #expect(Double(curve) == k.curve, "\(target)")
        }
        #expect(ParamCurve.exponential == 0)
    }

    @Test("a voice's Tune follows the envelope within 32 samples")
    func voiceTuneFollowsWithin32Samples() throws {
        let r = Self.rig()
        let bassEngine = r.engine.patternView.pending.tracks[Self.bass].engine
        let tune = try Self.slot("ks_tune", engine: bassEngine)
        r.engine.envelopes[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .synth,
                                                                       param: "ks_tune"), amount: 0.5)]
        r.engine.resolveSynthSlots()
        let base = r.engine.patternView.params["bass"]?["ks_tune"] ?? 0
        let h = r.engine.streaming.handle
        gdsp_debug_trace_slot(h, Int32(tune.index))
        defer { gdsp_debug_trace_slot(h, -1) }
        let S = r.rig.stepSamples
        let hitBlock = S / Self.block, hitOffset = S % Self.block
        var checked = 0
        var sawTriggerCut = false
        var modulatedBlocks = 0
        let levels = r.renderBlocks(hitBlock + 6, frames: Self.block, after: { b in
            let lv = gdsp_env_levels(h, 0)!
            let slots = Self.voiceSlots(h, track: Self.bass)
            guard let v = slots.first else { return }
            let t = Self.voiceTrace(h, slot: v)
            if gdsp_env_block_peak(h, 0) > 0 { modulatedBlocks += 1 }
            for (i, a) in t.starts.enumerated() {
                let end = i + 1 < t.starts.count ? t.starts[i + 1] : t.end
                #expect(end - a <= 32 || gdsp_env_block_peak(h, 0) == 0, "block \(b): [\(a), \(end))")
                if gdsp_env_block_peak(h, 0) > 0 {
                    let want = Self.moved(base, 0.5 * Double(lv[end - 1]), range: tune.range, curve: tune.curve)
                    #expect(abs(Double(t.values[i]) - want) <= 1e-4, "block \(b) sub-block \(a): \(t.values[i]) vs \(want)")
                    checked += 1
                    if b == hitBlock && a == hitOffset { sawTriggerCut = true }
                } else {
                    #expect(t.starts.count == 1 && t.values[0] == Float(base), "block \(b) plain path")
                }
            }
        })
        #expect(r.audible)
        #expect(levels[0][S] == 1, "the kick fires ENV 1")
        #expect(sawTriggerCut, "a sub-block starts on the trigger sample")
        #expect(modulatedBlocks >= 4)
        #expect(checked > 60)
    }

    @Test("a trigger-time slot takes the level at the trigger sample")
    func triggerTimeSlotTakesPeakAtAttackZero() throws {
        for attack in [0.0, 100.0] {
            // The kick hits mid-block (step 1), so the trigger-time value
            // must come from the hit's own sample, not the block start.
            let r = Self.rig(kickSteps: [1], bassSteps: [0])
            let wg = WaveguideEngine()
            let excite = try Self.slot("wg_excite_time", engine: wg)
            #expect(gdsp_slot_is_target(wg.streamKind, Int32(excite.index)) != 0)
            r.engine.envelopes[0].attackMs = attack
            r.engine.envelopes[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.kick, kind: .synth,
                                                                           param: "wg_excite_time"), amount: 0.3)]
            r.engine.resolveSynthSlots()
            let base = try #require(r.engine.patternView.params["kick"]?["wg_excite_time"])
            let S = r.rig.stepSamples
            #expect(S % Self.block != 0, "the hit is not on a block start")
            r.renderBlocks(S / Self.block + 1, frames: Self.block)
            #expect(r.audible)
            let h = r.engine.streaming.handle
            if attack == 0 { #expect(gdsp_env_levels(h, 0)![S % Self.block] == 1) }
            let v = try #require(Self.voiceSlots(h, track: Self.kick).first)
            let got = Double(gdsp_debug_voice_trigger_value(h, Int32(v), Int32(excite.index)))
            if attack == 0 {
                let want = Self.moved(base, 0.3, range: excite.range, curve: excite.curve)
                #expect(abs(got - want) <= 1e-6 * max(1, abs(want)), "A 0: \(got) vs \(want)")
                #expect(abs(got - base) > 1e-4)
            } else {
                #expect(Float(got) == Float(base), "A 100 ms: level 0 at the trigger sample")
            }
        }
    }

    static func filterRig(amount: Double) -> EnvelopeRig {
        let r = Self.rig(bassSteps: [0, 1])
        var fx = r.engine.patternView.trackFX("bass")
        fx.filterOn = true
        fx.filterFreq = 400
        r.engine.patternView.setTrackFX("bass", fx)
        r.engine.applyAllTrackFX()
        r.engine.envelopes[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq),
                                                     amount: amount)]
        return r
    }

    @Test("the track filter's FREQ follows the envelope within 32 samples")
    func filterFreqFollowsWithin32Samples() throws {
        let r = Self.filterRig(amount: 0.5)
        let h = r.engine.streaming.handle
        let k = try #require(ModTarget.filterFreq.knob())
        let S = r.rig.stepSamples
        let hitBlock = S / Self.block, hitOffset = S % Self.block
        var sawTriggerCut = false, checked = 0
        r.renderBlocks(hitBlock + 6, frames: Self.block, after: { b in
            let lv = gdsp_env_levels(h, 0)!
            let t = Self.filterTrace(r.engine.filterBank, channel: Self.bass)
            let on = gdsp_env_block_peak(h, 0) > 0
            #expect(on == r.engine.streaming.routesFilter(track: Self.bass))
            if !on {
                #expect(t.starts == [0] && t.values == [400], "block \(b): plain path")
                return
            }
            for (i, a) in t.starts.enumerated() {
                let end = i + 1 < t.starts.count ? t.starts[i + 1] : t.end
                #expect(end - a <= 32 && end > a, "block \(b): [\(a), \(end))")
                let want = ParamCurve.denormalise(ParamCurve.normalise(400, range: k.range, curve: k.curve)
                                                  + 0.5 * Double(lv[end - 1]), range: k.range, curve: k.curve)
                #expect(abs(Double(t.values[i]) - want) <= 0.001 * want, "block \(b) [\(a)]: \(t.values[i]) vs \(want)")
                if b == hitBlock && a == hitOffset { sawTriggerCut = true }
                checked += 1
            }
            #expect(t.end == Self.block)
        })
        #expect(r.audible)
        #expect(sawTriggerCut)
        #expect(checked > 60)
    }

    /// The envelope levels hold one block (at most GDSP_MAX_FRAMES); a
    /// longer call must not read past them but take the plain path.
    @Test("a call longer than the envelope block takes the plain path")
    func longCallTakesPlainPath() throws {
        let r = Self.filterRig(amount: 0.5)
        let S = r.rig.stepSamples
        var routed = false
        r.renderBlocks(S / Self.block + 2, frames: Self.block, after: { _ in
            routed = r.engine.streaming.routesFilter(track: Self.bass)
        })
        try #require(routed, "the envelope is live on the bass filter")
        let n = 8192
        var l = [Float](repeating: 0, count: n), rr = l
        l[0] = 1; rr[0] = 1
        let ch = Self.snare
        r.engine.filterBank.processEnv(channel: ch, left: &l, right: &rr, count: n,
                                       params: GDSPFilterParams(on: 1, model: 0, type: 0, cutoffHz: 400, res: 0.7,
                                                                drive: 0, slope: 0, bass: 1, voice: 0),
                                       norm: (0.5, 0.1, 0, 1), streaming: r.engine.streaming, track: Self.bass)
        let t = Self.filterTrace(r.engine.filterBank, channel: ch)
        #expect(t.starts == [0] && t.end == n, "sub-blocks \(t.starts.count), end \(t.end)")
        #expect(l.allSatisfy { $0.isFinite })
    }

    @Test("a negative amount moves the cutoff down only")
    func negativeAmountMovesDown() {
        let r = Self.filterRig(amount: -0.5)
        var lowest: Float = 400
        r.renderBlocks(20, frames: Self.block, after: { _ in
            let t = Self.filterTrace(r.engine.filterBank, channel: Self.bass)
            for v in t.values {
                #expect(v <= 400)
                lowest = min(lowest, v)
            }
        })
        #expect(r.audible)
        #expect(lowest < 200, "the envelope pulled the cutoff down (lowest \(lowest))")
    }

    @Test("bindings on an idle envelope take the plain path, bit for bit")
    func idleEnvelopeTakesPlainPath() throws {
        func make(bound: Bool) -> EnvelopeRig {
            // The trigger track (snare) never hits.
            let r = Self.rig(kickSteps: [0, 4], bassSteps: [0, 2])
            var fx = r.engine.patternView.trackFX("bass")
            fx.filterOn = true
            fx.filterFreq = 600
            r.engine.patternView.setTrackFX("bass", fx)
            r.engine.applyAllTrackFX()
            r.engine.envelopes[0].trigger = Self.snare
            if bound {
                r.engine.envelopes[0].bindings = [
                    LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq), amount: 0.5),
                    LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .synth, param: "ks_tune"), amount: 0.5),
                ]
                r.engine.resolveSynthSlots()
            }
            return r
        }
        let plain = make(bound: false)
        plain.renderBlocks(30, frames: Self.block)
        let bound = make(bound: true)
        let tune = try Self.slot("ks_tune", engine: bound.engine.patternView.pending.tracks[Self.bass].engine)
        let h = bound.engine.streaming.handle
        gdsp_debug_trace_slot(h, Int32(tune.index))
        defer { gdsp_debug_trace_slot(h, -1) }
        var voiceBlocks = 0
        bound.renderBlocks(30, frames: Self.block, after: { b in
            #expect(Self.filterTrace(bound.engine.filterBank, channel: Self.bass).starts == [0], "block \(b)")
            for v in Self.voiceSlots(h, track: Self.bass) {
                #expect(Self.voiceTrace(h, slot: v).starts.count == 1, "block \(b)")
                voiceBlocks += 1
            }
        })
        #expect(plain.audible)
        #expect(voiceBlocks > 10)
        #expect(bound.output == plain.output, "bit for bit")
    }

    @Test("a route resolved for another engine leaves a ringing old-engine voice alone")
    func envelopeRouteIgnoresOtherEngine() throws {
        let oldEngine = DualOscNoise(), newEngine = PitchSweepDrum()
        let oldSlot = try Self.slot("body_freq", engine: oldEngine)
        let newSlot = try Self.slot("body_freq", engine: newEngine)
        func run(switching: Bool) throws -> (kickBlock: Trace, newVoice: Trace?, base: Double, newBase: Double) {
            let r = Self.rig(kickSteps: [1, 3], bassSteps: [], extra: { pv in
                pv.setEngine(track: "snare", engine: oldEngine)
                pv.setStep(track: "snare", step: 0, active: true)
                pv.setStep(track: "snare", step: 3, active: true)
            })
            let env = r.engine.envelopes[0]
            env.decayMs = 400
            env.bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.snare, kind: .synth, param: "body_freq"),
                                       amount: 0.5)]
            r.engine.resolveSynthSlots()
            #expect(env.bindings[0].target.synthEngine == oldEngine.streamKind)
            let base = try #require(r.engine.patternView.params["snare"]?["body_freq"])
            let h = r.engine.streaming.handle
            gdsp_debug_trace_slot(h, Int32(oldSlot.index))
            defer { gdsp_debug_trace_slot(h, -1) }
            let S = r.rig.stepSamples
            r.renderBlocks(1, frames: Self.block)
            let old = try #require(Self.voiceSlots(h, track: Self.snare).first)
            if switching {
                r.engine.setEngine(track: "snare", engine: newEngine)
                r.engine.setupPublisher?.waitUntilIdle()
                #expect(env.bindings[0].target.synthEngine == newEngine.streamKind)
            }
            // Up to and including the block of the kick on step 1.
            r.renderBlocks(S / Self.block, frames: Self.block)
            #expect(gdsp_env_block_peak(h, 0) > 0, "the kick fired ENV 1")
            #expect(gdsp_debug_voice_track(h, Int32(old)) == Int32(Self.snare), "the old voice still rings")
            let kickBlock = Self.voiceTrace(h, slot: old)
            // Step 3: a new snare hit with the kick.
            gdsp_debug_trace_slot(h, Int32((switching ? newSlot : oldSlot).index))
            let third = 3 * S
            r.renderBlocks((third - (S / Self.block + 1) * Self.block) / Self.block + 1, frames: Self.block)
            let fresh = Self.voiceSlots(h, track: Self.snare).filter { $0 != old }
            let newVoice = fresh.first.map { Self.voiceTrace(h, slot: $0) }
            #expect(r.audible)
            let newBase = try #require(r.engine.patternView.params["snare"]?["body_freq"])
            return (kickBlock, newVoice, base, newBase)
        }
        let control = try run(switching: false)
        #expect(control.kickBlock.starts.count > 1, "without the switch the voice follows the envelope")
        let switched = try run(switching: true)
        #expect(switched.kickBlock.starts.count == 1, "the old-engine voice renders unmodulated")
        #expect(switched.kickBlock.values.first == Float(switched.base))
        let fresh = try #require(switched.newVoice)
        #expect(fresh.starts.count > 1, "a new-engine voice follows the envelope")
        #expect(fresh.values.contains { abs(Double($0) - switched.newBase) > 1 })
    }

    /// Bass on every step, kick on every other (ENV 1 nearly always
    /// non-zero). `voice`: an LFO on the bass's LP CUTOFF, the envelope on
    /// its ASYM held at the top of its range (a no-op value). Otherwise an
    /// LFO on the bass filter FREQ, the envelope on its DRIVE held at 1.
    /// With `envelope` false the envelope binding is left out.
    static func lfoRampRig(voice: Bool, envelope: Bool) -> EnvelopeRig {
        let r = Self.rig(kickSteps: Array(stride(from: 0, to: 16, by: 2)), bassSteps: Array(0..<16), extra: { pv in
            if !voice {
                var fx = pv.trackFX("bass")
                fx.filterOn = true
                fx.filterFreq = 800
                fx.filterDrive = 1
                pv.setTrackFX("bass", fx)
            }
        })
        r.engine.applyAllTrackFX()
        // ASYM at the top of its range, so the envelope route cannot move it.
        r.engine.patternView.params["bass"]?["asym"] = 0.8
        let publisher = r.engine.setupPublisher!
        publisher.publishAll(tracks: r.engine.patternView.pending.tracks, userParams: r.engine.patternView.params)
        publisher.waitUntilIdle()
        #expect(r.engine.streaming.lastSetups[Self.bass].base.cont.11 == 0.8)
        let env = r.engine.envelopes[0]
        env.decayMs = 300
        if envelope {
            env.bindings = [voice
                ? LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .synth, param: "asym"), amount: 0.5)
                : LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterDrive), amount: 0.5)]
        }
        let lfo = r.engine.lfos[0]
        LFO.batch([lfo]) {
            lfo.enabled = true
            lfo.shape = .sine
            lfo.rateHz = 7
            lfo.bindings = [voice
                ? LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .synth, param: "sub_level"), amount: 0.4)
                : LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq), amount: 0.4)]
        }
        r.engine.resolveSynthSlots()
        return r
    }

    @Test("an LFO ramps over the whole block with an envelope active, on a voice and on the filter",
          arguments: [true, false])
    func lfoRampUnchangedByEnvelope(voice: Bool) throws {
        let plain = Self.lfoRampRig(voice: voice, envelope: false)
        plain.renderBlocks(60, frames: Self.block)
        let enveloped = Self.lfoRampRig(voice: voice, envelope: true)
        let h = enveloped.engine.streaming.handle
        let lp = try Self.slot("sub_level", engine: enveloped.engine.patternView.pending.tracks[Self.bass].engine)
        gdsp_debug_trace_slot(h, Int32(lp.index))
        defer { gdsp_debug_trace_slot(h, -1) }
        var envBlocks = 0
        enveloped.renderBlocks(60, frames: Self.block, after: { _ in
            let on = voice
                ? Self.voiceSlots(h, track: Self.bass).contains { Self.voiceTrace(h, slot: $0).starts.count > 1 }
                : Self.filterTrace(enveloped.engine.filterBank, channel: Self.bass).starts.count > 1
            if on { envBlocks += 1 }
        })
        #expect(plain.audible)
        #expect(envBlocks > 40, "the envelope path ran (\(envBlocks) blocks)")
        let diff = zip(plain.output, enveloped.output).map { abs($0 - $1) }.max() ?? 1
        let peak = plain.output.map(abs).max() ?? 0
        // Float tolerance: measured 3.8e-6 (voice) and 4.8e-5 (filter, its
        // resonant state carries the per-call rounding of the log-Hz ramp);
        // a ramp packed into the first sub-block (the 86 Hz staircase)
        // differs by 0.095 and 0.51.
        #expect(diff <= (voice ? 1e-5 : 1e-4), "max difference \(diff), peak \(peak)")
    }

    @Test("an LFO and an envelope on the same slot add")
    func lfoAndEnvelopeSum() throws {
        let r = Self.rig()
        let bassEngine = r.engine.patternView.pending.tracks[Self.bass].engine
        let tune = try Self.slot("ks_tune", engine: bassEngine)
        let target = LFOTarget(trackIndex: Self.bass, kind: .synth, param: "ks_tune")
        r.engine.envelopes[0].bindings = [LFOBinding(target: target, amount: 0.5)]
        let lfo = r.engine.lfos[0]
        LFO.batch([lfo]) {
            lfo.enabled = true
            lfo.shape = .square      // phase < 0.5: output -1, constant for the whole render
            lfo.rateHz = 0.01
            lfo.bindings = [LFOBinding(target: target, amount: 0.2)]
        }
        r.engine.resolveSynthSlots()
        let base = r.engine.patternView.params["bass"]?["ks_tune"] ?? 0
        let h = r.engine.streaming.handle
        gdsp_debug_trace_slot(h, Int32(tune.index))
        defer { gdsp_debug_trace_slot(h, -1) }
        var checked = 0
        r.renderBlocks(r.rig.stepSamples / Self.block + 4, frames: Self.block, after: { b in
            guard gdsp_env_block_peak(h, 0) > 0, let v = Self.voiceSlots(h, track: Self.bass).first else { return }
            let lv = gdsp_env_levels(h, 0)!
            let t = Self.voiceTrace(h, slot: v)
            for (i, a) in t.starts.enumerated() {
                let end = i + 1 < t.starts.count ? t.starts[i + 1] : t.end
                let want = Self.moved(base, -0.2 + 0.5 * Double(lv[end - 1]), range: tune.range, curve: tune.curve)
                #expect(abs(Double(t.values[i]) - want) <= 1e-4, "block \(b) [\(a)]")
                checked += 1
            }
        })
        #expect(r.audible)
        #expect(checked > 30)
    }
}
