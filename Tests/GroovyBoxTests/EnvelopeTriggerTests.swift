import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Live renders through `SequencerEngine.renderBlock` with a fixed hit
/// list (never a bare `SequencerPattern()`, which is silent). Levels are
/// read from the engine's own voice pool after each block.
final class EnvelopeRig {
    let rig: AudioThreadSafetyTests.EngineRig
    var engine: SequencerEngine { rig.engine }
    /// Left output of every block rendered, concatenated.
    private(set) var output: [Float] = []

    init(_ configure: (PatternView) -> Void) {
        rig = AudioThreadSafetyTests.EngineRig { pv in
            pv.clearAll()
            configure(pv)
        }
    }

    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    /// Render `n` blocks of `frames`; `before(block)` runs before each.
    /// Returns each envelope's levels, concatenated across the blocks.
    @discardableResult
    func renderBlocks(_ n: Int, frames: Int, before: (Int) -> Void = { _ in },
                      after: (Int) -> Void = { _ in }) -> [[Float]] {
        var levels = [[Float]](repeating: [], count: Int(GDSP_ENVELOPES))
        for b in 0..<n {
            before(b)
            rig.render(frames: frames)
            output += (0..<frames).map { rig.left[$0] }
            for e in 0..<Int(GDSP_ENVELOPES) {
                let lv = gdsp_env_levels(engine.streaming.handle, Int32(e))!
                levels[e] += (0..<frames).map { lv[$0] }
            }
            after(b)
        }
        return levels
    }

    /// The render made sound (the pattern is not silent).
    var audible: Bool { (output.map(abs).max() ?? 0) > 1e-3 }
}

@Suite("Envelope triggers")
@MainActor
struct EnvelopeTriggerTests {
    static let snare = EnvelopeRig.index("snare")
    static let kick = EnvelopeRig.index("kick")
    static let bass = EnvelopeRig.index("bass")

    static func firstNonZero(_ l: [Float]) -> Int? { l.firstIndex { $0 != 0 } }

    @Test("the app publishes its envelopes and their trigger mask")
    func appPublishesEnvelopes() {
        let engine = SequencerEngine()
        engine.envelopes[0].trigger = Self.snare
        engine.envelopes[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq),
                                                   amount: 0.4)]
        let c = engine.streaming.lastEnvelopes[0]
        #expect(c.trigger == Int32(Self.snare))
        #expect(c.routeCount == 1)
        #expect(c.routes.0.dest == Int32(GDSP_ENV_DEST_FX))
        #expect(c.routes.0.track == Int32(Self.bass))
        #expect(Int(c.routes.0.slot) == ModTarget.filterFreq.index)
        #expect(abs(c.routes.0.amount - 0.4) < 1e-6)
        #expect(engine.streaming.envelopeTriggerMask == Int32(1) << Int32(Self.snare))
        for e in 1..<4 { #expect(engine.streaming.lastEnvelopes[e].trigger == -1) }
        engine.envelopes[0].trigger = nil
        #expect(engine.streaming.envelopeTriggerMask == 0)
    }

    /// Snare on `steps` at `bpm` with `groove`; ENV 1 triggered by the snare.
    static func snareRig(bpm: Double, groove: String, steps: [Int],
                         extra: (PatternView) -> Void = { _ in }) -> EnvelopeRig {
        let r = EnvelopeRig { pv in
            pv.bpm = bpm
            pv.setGroove(groove)
            for s in steps { pv.setStep(track: "snare", step: s, active: true) }
            extra(pv)
        }
        r.engine.envelopes[0].trigger = snare
        r.engine.envelopes[0].attackMs = 0
        r.engine.envelopes[0].gateSteps = 16
        return r
    }

    @Test("an envelope fires on the trigger hit's grooved sample")
    func triggerOnExactGroovedSample() throws {
        let r = Self.snareRig(bpm: 120, groove: "Shuffle", steps: [1])
        let S = r.rig.stepSamples
        #expect(S == SequencerPosition.stepSamples(bpm: 120), "5513 (44100 * 60 / 120 / 4 = 5512.5, rounded)")
        let off = r.engine.renderedPatternForTesting.grooveOffsetSamples[1]
        #expect(off > 0, "Shuffle delays step 1")
        let l = r.renderBlocks(2 * S / 256 + 4, frames: 256)
        #expect(r.audible)
        #expect(Self.firstNonZero(l[0]) == S + off)
        let vel = r.engine.patternView.pending.tracks[Self.snare].velocities[1]
        #expect(l[0][S + off] == vel)
    }

    @Test("a hit deferred to a later block fires the envelope on its exact sample")
    func deferredHitTriggersOnExactSample() {
        let r = Self.snareRig(bpm: 180, groove: "Shuffle", steps: [1])
        let S = r.rig.stepSamples
        #expect(S == 3675)
        let off = r.engine.renderedPatternForTesting.grooveOffsetSamples[1]
        #expect(S < 4096 && S + off >= 4096, "boundary in block 0, hit in block 1 (offset \(off))")
        let l = r.renderBlocks(2, frames: 4096)
        #expect(r.audible)
        #expect(Self.firstNonZero(l[0]) == S + off)
    }

    @Test("a muted trigger track still fires its envelope")
    func mutedTrackStillTriggers() throws {
        let live = Self.snareRig(bpm: 120, groove: "Straight", steps: [0, 2])
        let ref = live.renderBlocks(3 * 5513 / 512, frames: 512)
        #expect(live.audible)
        let r = Self.snareRig(bpm: 120, groove: "Straight", steps: [0, 2], extra: { pv in
            pv.setMuted(track: "snare", muted: true)
            pv.setStep(track: "kick", step: 1, active: true)
        })
        var snareEnergy: Float = 0
        let l = r.renderBlocks(3 * 5513 / 512, frames: 512, after: { _ in
            let out = r.engine.streaming.output(track: Self.snare, channel: 0)
            for i in 0..<512 { snareEnergy += abs(out[i]) }
        })
        #expect(r.audible, "the kick sounds")
        #expect(snareEnergy == 0, "the muted snare is silent")
        let first = try #require(Self.firstNonZero(ref[0]))
        #expect(Self.firstNonZero(l[0]) == first)
        #expect(l[0] == ref[0], "same envelope as unmuted")
    }

    @Test("a solo-silenced trigger track still fires its envelope")
    func soloSilencedTrackStillTriggers() throws {
        let live = Self.snareRig(bpm: 120, groove: "Straight", steps: [0, 2])
        let ref = live.renderBlocks(3 * 5513 / 512, frames: 512)
        let r = Self.snareRig(bpm: 120, groove: "Straight", steps: [0, 2], extra: { pv in
            pv.setStep(track: "kick", step: 1, active: true)
            pv.setSoloed(track: "kick", soloed: true)
        })
        var snareEnergy: Float = 0
        let l = r.renderBlocks(3 * 5513 / 512, frames: 512, after: { _ in
            let out = r.engine.streaming.output(track: Self.snare, channel: 0)
            for i in 0..<512 { snareEnergy += abs(out[i]) }
        })
        #expect(r.audible)
        #expect(snareEnergy == 0)
        #expect(Self.firstNonZero(l[0]) == Self.firstNonZero(ref[0]))
        #expect(l[0] == ref[0])
    }

    @Test("a two-stem trigger track fires one envelope event per hit step")
    func stemsTriggerOnce() throws {
        let r = EnvelopeRig { pv in
            pv.setGroove("Straight")
            pv.setRhythmMode(track: "snare", mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)))
        }
        let t = r.engine.patternView.pending.tracks[Self.snare]
        let a = try #require(t.stemA), b = try #require(t.stemB)
        #expect(a[0] && b[0], "both stems hit step 0")
        r.engine.envelopes[0].trigger = Self.snare
        r.engine.envelopes[0].gateSteps = 16
        r.engine.streaming.enableTriggerTap(capacity: 64)
        var counts: [Int] = []
        let l = r.renderBlocks(4, frames: 256, after: { _ in counts.append(r.engine.streaming.debugEnvEventCount) })
        #expect(r.audible)
        #expect(counts == [1, 0, 0, 0])
        let voiceTriggers = r.engine.streaming.drainTriggerTap().filter { $0.track == Int32(Self.snare) }
        #expect(voiceTriggers.count == 2, "both stems play")
        #expect(l[0].max() == t.velocities[0])
        #expect(l[0][0] == t.velocities[0])
        #expect((1..<l[0].count).allSatisfy { l[0][$0] <= l[0][$0 - 1] }, "one attack, then decay")
    }

    @Test("with every TRIGGER None no envelope event is queued")
    func noEnvelopesNoEvents() {
        let r = EnvelopeRig { pv in
            pv.setGroove("Straight")
            for t in Const.tracks { for s in 0..<16 { pv.setStep(track: t, step: s, active: s % 2 == 0) } }
        }
        var counts: [Int] = []
        r.renderBlocks(16 * 5513 / 512 + 1, frames: 512, after: { _ in
            counts.append(r.engine.streaming.debugEnvEventCount)
        })
        #expect(r.audible)
        #expect(counts.allSatisfy { $0 == 0 })
        #expect(r.engine.streaming.envelopeTriggerMask == 0)
    }

    @Test("four envelopes and a whole-kit choke group fit the event queue")
    func envelopeTriggersFitEventQueue() {
        var p = SequencerPattern()
        p.setGroove("Straight")
        p.bpm = 300
        p.chokeLowerWins = false
        for t in p.tracks.indices {
            p.tracks[t].chokeGroup = 1
            for s in p.tracks[t].steps.indices { p.tracks[t].steps[s] = true }
        }
        let rig = AudioThreadSafetyTests.Rig(pattern: p, capacity: 4096)
        let triggers: [Int32] = [0, 1, 2, 5]
        rig.streaming.publishEnvelopes(triggers.map {
            var c = StreamingVoices.offConfig
            c.trigger = $0
            c.decayMs = 20
            c.gateSteps = 1
            return c
        })
        rig.setFrames(4096)
        gdsp_malloc_counter_begin()
        rig.render(frames: 4096)
        let allocs = gdsp_malloc_counter_end()
        #expect(allocs == 0, "the block allocated \(allocs) times")

        let second = SequencerPosition.stepSamples(bpm: 300)
        #expect(second < 4096 && 2 * second >= 4096, "two step boundaries in the block")
        for t in p.tracks.indices {
            var energy = 0.0
            for c in 0..<2 {
                let out = UnsafeBufferPointer(start: rig.streaming.output(track: t, channel: c), count: 4096)
                for i in (second + 180)..<4096 { energy += Double(out[i]) * Double(out[i]) }
            }
            #expect(energy > 1e-6, "\(p.tracks[t].name)'s step-1 hit must sound, energy \(energy)")
        }
        for (e, t) in triggers.enumerated() {
            let lv = gdsp_env_levels(rig.streaming.handle, Int32(e))!
            let vel = p.tracks[Int(t)].velocities[0]
            #expect(lv[0] == vel, "ENV \(e + 1) fires on step 0")
            #expect(lv[second - 1] < vel && lv[second] == p.tracks[Int(t)].velocities[1],
                    "ENV \(e + 1) fires again on step 1")
        }
    }

    @Test("GATE uses the step length at the trigger, across a tempo change")
    func gateUsesStepLengthAtTrigger() {
        let r = Self.snareRig(bpm: 120, groove: "Straight", steps: [0], extra: { pv in
            pv.setStep(track: "kick", step: 4, active: true)
        })
        let env = r.engine.envelopes[0]
        TriggerEnvelope.batch([env]) {
            env.decayMs = 20
            env.sustain = 0.5
            env.releaseMs = 50
            env.gateSteps = 4
        }
        let sOld = r.rig.stepSamples
        let l = r.renderBlocks(30000 / 512, frames: 512, before: { b in
            if b == 1 { r.engine.setBPM(90) }
        })[0]
        #expect(r.audible)
        #expect(SequencerPosition.stepSamples(bpm: 90) != sOld)
        #expect(r.rig.stepSamples != sOld, "the new tempo plays")
        let vel = r.engine.patternView.pending.tracks[Self.snare].velocities[0]
        let g = 4 * sOld
        #expect(l[g - 1] == 0.5 * vel)
        #expect(l[g] < l[g - 1], "release at 4 old steps")
    }
}
