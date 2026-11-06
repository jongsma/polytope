import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Trigger envelopes on the Swift FX and mix targets (one value per block,
/// the block peak; plan ruling 11) and the held-peak halo monitor (ruling
/// 12, plan review 6).
@Suite("Envelope FX targets and halo")
@MainActor
struct EnvelopeFXTargetTests {
    static let kick = EnvelopeRig.index("kick")
    static let snare = EnvelopeRig.index("snare")
    static let hat = EnvelopeRig.index("hihat")
    static let bass = EnvelopeRig.index("bass")
    static let block = 256

    /// Kick (Waveguide, velocity 1) on step 1, bass on step 0; ENV 1
    /// triggered by the kick, A 0, D `decayMs`.
    static func rig(decayMs: Double = 30, extra: (PatternView) -> Void = { _ in }) -> EnvelopeRig {
        let r = EnvelopeRig { pv in
            pv.bpm = 120
            pv.setGroove("Straight")
            pv.setEngine(track: "kick", engine: WaveguideEngine())
            pv.setStep(track: "kick", step: 1, active: true)
            pv.setVelocity(track: "kick", step: 1, velocity: 1)
            pv.setStep(track: "bass", step: 0, active: true)
            extra(pv)
        }
        let env = r.engine.envelopes[0]
        TriggerEnvelope.batch([env]) {
            env.trigger = kick
            env.attackMs = 0
            env.decayMs = decayMs
            env.gateSteps = 1
        }
        return r
    }

    /// Render blocks until the one containing the kick hit on step 1 (the
    /// first block with a non-zero ENV 1 peak). Returns that block's peak.
    static func renderToHit(_ r: EnvelopeRig) throws -> Float {
        let h = r.engine.streaming.handle
        for _ in 0..<(2 * r.rig.stepSamples / block) {
            r.renderBlocks(1, frames: block)
            let p = gdsp_env_block_peak(h, 0)
            if p > 0 { return p }
        }
        Issue.record("ENV 1 never fired")
        throw CancellationError()
    }

    /// A bipolar square LFO held at output -1 for the whole render.
    static func holdLFO(_ lfo: LFO, binding: LFOBinding) {
        LFO.batch([lfo]) {
            lfo.enabled = true
            lfo.shape = .square
            lfo.rateHz = 0.01
            lfo.bindings = [binding]
        }
    }

    static func tuneSlot(_ r: EnvelopeRig) throws -> Int {
        let engine = r.engine.patternView.pending.tracks[bass].engine
        let keys = try #require(StreamedEngines.slotKeys(for: engine))
        return try #require(keys.firstIndex(of: "ks_tune"))
    }

    @Test("LEVEL takes amount x block peak in the track's mix ramp")
    func gainTakesBlockPeak() throws {
        let r = Self.rig()
        r.engine.envelopes[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.hat, kind: .gain),
                                                     amount: -0.5)]
        let peak = try Self.renderToHit(r)
        #expect(r.audible)
        #expect(peak == 1, "A 0, velocity 1")
        let hatGain = r.engine.renderedPatternForTesting.tracks[Self.hat].gain
        let want = Float(ModTarget.gain.modulated(Double(hatGain), by: Double(Float(-0.5)) * Double(peak)))
        let ramp = r.engine.mixRampsForTesting[Self.hat]
        #expect(ramp.active)
        #expect(ramp.gain1 == want)
        #expect(ramp.gain1 < hatGain, "a negative amount lowers LEVEL")
        // An untouched track keeps the inactive ramp.
        #expect(!r.engine.mixRampsForTesting[Self.snare].active)
    }

    @Test("a delay MIX route takes amount x block peak, summed with an LFO")
    func delayMixTakesBlockPeak() throws {
        let r = Self.rig()
        var ui = r.engine.patternView.trackFX("snare")
        ui.delayType = 1
        ui.dlMix = 0.3
        r.engine.patternView.setTrackFX("snare", ui)
        r.engine.applyTrackFX(index: Self.snare)
        let target = LFOTarget(trackIndex: Self.snare, kind: .dlMix)
        r.engine.envelopes[0].bindings = [LFOBinding(target: target, amount: 0.4)]
        Self.holdLFO(r.engine.lfos[0], binding: LFOBinding(target: target, amount: 0.2))
        let peak = try Self.renderToHit(r)
        #expect(r.audible)
        let lfoPart = LFOPolarity.bipolar.contribution(output: -1, amount: 0.2)
        let want = lfoPart + Double(Float(0.4)) * Double(peak)
        let got = r.engine.modTableForTesting.offset(track: Self.snare, target: .dlMix)
        #expect(abs(got - want) < 1e-12, "got \(got), want \(want)")
        // A block after the decay ended: LFO only.
        r.renderBlocks(44100 * 30 / 1000 / Self.block + 4, frames: Self.block)
        #expect(gdsp_env_block_peak(r.engine.streaming.handle, 0) == 0)
        #expect(r.engine.modTableForTesting.offset(track: Self.snare, target: .dlMix) == lfoPart)
    }

    @Test("a filter route stays out of the offset table (C++ follows it per sub-block)")
    func filterRoutesNotInTable() throws {
        let r = Self.rig()
        let target = LFOTarget(trackIndex: Self.bass, kind: .filterFreq)
        r.engine.envelopes[0].bindings = [LFOBinding(target: target, amount: 0.5)]
        Self.holdLFO(r.engine.lfos[0], binding: LFOBinding(target: target, amount: 0.2))
        _ = try Self.renderToHit(r)
        #expect(r.audible)
        let lfoPart = LFOPolarity.bipolar.contribution(output: -1, amount: 0.2)
        #expect(r.engine.modTableForTesting.offset(track: Self.bass, target: .filterFreq) == lfoPart)
    }

    @Test("the halo monitor holds amount x peak for 1/30 s after a short hit (synth, FX, filter)")
    func monitorHoldsPeak() throws {
        let r = Self.rig(decayMs: 1)
        let tune = try Self.tuneSlot(r)
        r.engine.envelopes[0].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .synth, param: "ks_tune"), amount: 0.5),
            LFOBinding(target: LFOTarget(trackIndex: Self.snare, kind: .dlMix), amount: -0.25),
            LFOBinding(target: LFOTarget(trackIndex: Self.hat, kind: .filterFreq), amount: 0.75),
        ]
        r.engine.resolveSynthSlots()
        let peak = Double(try Self.renderToHit(r))
        #expect(r.audible)
        let m = r.engine.modMonitor
        func check(_ label: String) {
            #expect(m.read(trackIndex: Self.bass, synthSlot: tune) == 0.5 * peak, "\(label): Tune")
            #expect(m.read(trackIndex: Self.snare, kind: .dlMix) == -0.25 * peak, "\(label): delay MIX")
            #expect(m.read(trackIndex: Self.hat, kind: .filterFreq) == 0.75 * peak, "\(label): filter FREQ")
        }
        check("hit block")
        let hold = 44100 / 30
        var after = 0
        while after + Self.block < hold {
            r.renderBlocks(1, frames: Self.block)
            after += Self.block
            #expect(gdsp_env_block_peak(r.engine.streaming.handle, 0) == 0, "the 1 ms decay has ended")
            check("\(after) samples after")
        }
        #expect(after >= hold - Self.block)
        // Past the hold the halo falls.
        r.renderBlocks(2, frames: Self.block)
        #expect(m.read(trackIndex: Self.bass, synthSlot: tune) == 0)
        #expect(m.read(trackIndex: Self.snare, kind: .dlMix) == 0)
    }

    @Test("an FX route's halo is LFO plus held envelope, not the envelope twice")
    func monitorExcludesTableDoubleCount() throws {
        let r = Self.rig()
        let target = LFOTarget(trackIndex: Self.snare, kind: .dlMix)
        r.engine.envelopes[0].bindings = [LFOBinding(target: target, amount: 0.4)]
        Self.holdLFO(r.engine.lfos[0], binding: LFOBinding(target: target, amount: 0.2))
        let peak = try Self.renderToHit(r)
        #expect(r.audible)
        let lfoPart = LFOPolarity.bipolar.contribution(output: -1, amount: 0.2)
        let want = lfoPart + Double(Float(0.4)) * Double(peak)
        let got = r.engine.modMonitor.read(trackIndex: Self.snare, kind: .dlMix)
        #expect(abs(got - want) < 1e-12, "got \(got), want \(want)")
    }

    @Test("a Tune route resolved for an engine the track no longer plays adds nothing to the halo")
    func monitorSkipsOtherEngineRoute() throws {
        let r = Self.rig()
        let tune = try Self.tuneSlot(r)
        r.engine.envelopes[0].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .synth, param: "ks_tune"), amount: 0.5),
            LFOBinding(target: LFOTarget(trackIndex: Self.snare, kind: .dlMix), amount: 0.25),
        ]
        r.engine.resolveSynthSlots()
        var configs = r.engine.streaming.lastEnvelopes
        #expect(configs[0].routeCount == 2)
        #expect(configs[0].routes.0.dest == Int32(GDSP_ENV_DEST_SYNTH))
        let bassEngine = r.engine.patternView.pending.tracks[Self.bass].engine.streamKind
        #expect(configs[0].routes.0.engine == bassEngine)
        // The route as it was resolved for another engine (a stale route).
        configs[0].routes.0.engine = FM2OpEngine().streamKind
        #expect(configs[0].routes.0.engine != bassEngine)
        r.engine.streaming.publishEnvelopes(configs)
        let peak = Double(try Self.renderToHit(r))
        #expect(r.audible)
        #expect(r.engine.modMonitor.read(trackIndex: Self.bass, synthSlot: tune) == 0)
        #expect(r.engine.modMonitor.read(trackIndex: Self.snare, kind: .dlMix) == 0.25 * peak,
                "the envelope fired")
    }

    @Test("reach counts switched-on envelope bindings, unipolar, only with a TRIGGER")
    func reachIncludesEnvelopes() {
        let t = LFOTarget(trackIndex: Self.bass, kind: .filterFreq)
        func env(_ amount: Double, trigger: Int? = 0, enabled: Bool = true) -> TriggerEnvelope {
            let e = TriggerEnvelope()
            e.trigger = trigger
            var b = LFOBinding(target: t, amount: amount)
            b.enabled = enabled
            e.bindings = [b]
            return e
        }
        let up = ModulationLookup.reach(lfos: [], envelopes: [env(0.3)]) { $0.target == t }
        #expect(up.up == 0.3 && up.down == 0 && up.bound)
        let down = ModulationLookup.reach(lfos: [], envelopes: [env(-0.2)]) { $0.target == t }
        #expect(down.down == 0.2 && down.up == 0 && down.bound)
        let off = ModulationLookup.reach(lfos: [], envelopes: [env(0.3, trigger: nil)]) { $0.target == t }
        #expect(off.up == 0 && off.down == 0 && off.bound)
        let muted = ModulationLookup.reach(lfos: [], envelopes: [env(0.3, enabled: false)]) { $0.target == t }
        #expect(muted.up == 0 && muted.down == 0 && muted.bound)
        // The engine's halo closure includes them.
        let engine = SequencerEngine()
        engine.envelopes[1].trigger = Self.kick
        engine.envelopes[1].bindings = [LFOBinding(target: t, amount: 0.3)]
        let look = engine.modulationLookup(trackIndex: Self.bass, kind: .filterFreq)()
        #expect(look?.bound == true)
        #expect(look?.reachUp == 0.3)
    }
}
