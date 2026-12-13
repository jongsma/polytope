import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// Trigger envelopes in export (design goal 7): mix, stems, LOOP and
/// RING OUT render envelopes as playback does, and RING OUT primes a
/// filter an envelope moves on its first sub-block (plan ruling 18).
@Suite("Envelope export")
@MainActor
struct EnvelopeExportTests {
    typealias O = OfflineRenderTests
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    static let kick = O.index("kick"), snare = O.index("snare"), hat = O.index("hihat"), bass = O.index("bass")

    /// Kick on 0/4/8/12, bass on every other step, hat on the odd steps,
    /// snare (muted) on 4 and 12. ENV 1: trigger kick, A 0, D 80 ms, the
    /// bass filter FREQ (filter on, FREQ 300) and the bass Tune. ENV 2:
    /// trigger the muted snare, LEVEL on the hat. `envelopes: false` is
    /// the same rig with every envelope off.
    static func rig(envelopes: Bool = true) -> EngineRig {
        O.makeRig(hits: [
            "kick": [0, 4, 8, 12],
            "bass": Array(stride(from: 0, to: 16, by: 2)),
            "hihat": Array(stride(from: 1, to: 16, by: 2)),
            "snare": [4, 12],
        ]) { e in
            O.editFX(e, "bass") { $0.filterOn = true; $0.filterFreq = 300 }
            e.patternView.setMuted(track: "snare", muted: true)
            guard envelopes else { return }
            let tune = StreamedEngines.targetKeys(for: e.patternView.pending.tracks[bass].engine)?
                .first { $0.hasSuffix("_tune") } ?? "ks_tune"
            let env1 = e.envelopes[0], env2 = e.envelopes[1]
            TriggerEnvelope.batch(e.envelopes) {
                env1.trigger = kick
                env1.attackMs = 0
                env1.decayMs = 80
                env1.bindings = [
                    LFOBinding(target: LFOTarget(trackIndex: bass, kind: .filterFreq), amount: 0.5),
                    LFOBinding(target: LFOTarget(trackIndex: bass, kind: .synth, param: tune), amount: 0.3),
                ]
                env2.trigger = snare
                env2.decayMs = 150
                env2.bindings = [LFOBinding(target: LFOTarget(trackIndex: hat, kind: .gain), amount: -0.6)]
            }
            e.resolveSynthSlots()
        }
    }

    /// The live bass track buffer (post-FX), soft clipped as a stem, for
    /// `samples` samples in 512-frame callbacks.
    static func liveStem(_ rig: EngineRig, track: Int, samples: Int) -> (l: [Float], r: [Float]) {
        var l: [Float] = [], r: [Float] = []
        var done = 0
        while done < samples {
            let n = min(512, samples - done)
            rig.render(frames: n)
            let b = rig.engine.testTrackBuffer(track, frames: n)
            l += b.l.map { gdsp_portable_tanh($0) * Const.softClipCeiling }
            r += b.r.map { gdsp_portable_tanh($0) * Const.softClipCeiling }
            done += n
        }
        return (l, r)
    }

    static func same(_ a: GDSPEnvConfig, _ b: GDSPEnvConfig) -> Bool {
        withUnsafeBytes(of: a) { pa in withUnsafeBytes(of: b) { pb in pa.elementsEqual(pb) } }
    }

    @Test("the rig is audible and the envelopes change its render")
    func rigIsAudibleAndEnveloped() {
        let with = O.export(Self.rig(), tail: .ringOut)[0]
        let without = O.export(Self.rig(envelopes: false), tail: .ringOut)[0]
        #expect(O.peak(with.left[...]) > 0.01)
        let n = min(with.left.count, without.left.count)
        #expect(O.maxDiff(Array(with.left[0..<n]), Array(without.left[0..<n])) > 1e-3)
    }

    @Test("RING OUT's first 16 steps equal the live render from Play")
    func ringOutEqualsPlayback() {
        let rig = Self.rig()
        O.primeLiveFiltersForRingOut(rig.engine)
        #expect(OfflineRender.envelopeFilterTracks(rig.engine.streaming.lastEnvelopes) == [Self.bass])
        let N = 16 * O.stepSamples(rig)
        let file = O.export(rig, tail: .ringOut)[0]
        let live = O.playback(rig, samples: N)
        #expect(O.peak(live.l[...]) > 0.01)
        #expect(file.left.count > N)
        #expect(O.maxDiff(Array(file.left[0..<N]), live.l) <= 1e-4)
        #expect(O.maxDiff(Array(file.right[0..<N]), live.r) <= 1e-4)
    }

    @Test("LOOP is within the steady-state tolerance of playback's second pass")
    func loopEqualsPlaybackSecondPass() {
        let rig = Self.rig()
        let N = 16 * O.stepSamples(rig)
        let loop = O.export(rig, tail: .loop)[0]
        let live = O.live(rig, samples: 2 * N)
        #expect(loop.left.count == N)
        #expect(O.peak(loop.left[...]) > 0.01)
        #expect(O.maxDiff(loop.left, Array(live.l[N..<(2 * N)])) <= OfflineRender.loopSteadyTolerance)
        #expect(O.maxDiff(loop.right, Array(live.r[N..<(2 * N)])) <= OfflineRender.loopSteadyTolerance)
        let plain = O.export(Self.rig(envelopes: false), tail: .loop)[0]
        #expect(O.maxDiff(loop, plain) > 1e-3)
    }

    @Test("a stem carries its envelopes: the bass stem equals the live bass track")
    func stemsCarryEnvelopes() {
        let rig = Self.rig()
        O.primeLiveFiltersForRingOut(rig.engine)
        let N = 16 * O.stepSamples(rig)
        let stem = O.export(rig, tracks: [Self.bass, Self.hat], tail: .ringOut, output: .stems)[0]
        #expect(stem.name == "bass")
        let live = Self.liveStem(rig, track: Self.bass, samples: N)
        #expect(O.peak(live.l[...]) > 0.01)
        #expect(O.maxDiff(Array(stem.left[0..<N]), live.l) <= 1e-4)
        #expect(O.maxDiff(Array(stem.right[0..<N]), live.r) <= 1e-4)
        let plain = O.export(Self.rig(envelopes: false), tracks: [Self.bass], tail: .ringOut, output: .stems)[0]
        let n = min(N, plain.left.count)
        #expect(O.maxDiff(Array(stem.left[0..<n]), Array(plain.left[0..<n])) > 1e-3)
    }

    @Test("the export snapshot carries the configs the app published")
    func snapshotCarriesPublishedConfigs() {
        let rig = Self.rig()
        let published = rig.engine.streaming.lastEnvelopes
        #expect(published[0].trigger == Int32(Self.kick) && published[0].routeCount == 2)
        for dry in [false, true] {
            let snap = rig.engine.makeExportSnapshot(dry: dry)
            #expect(snap.envelopes.count == published.count)
            for (a, b) in zip(snap.envelopes, published) { #expect(Self.same(a, b)) }
            for (a, env) in zip(snap.envelopes, rig.engine.envelopes) { #expect(Self.same(a, env.gdspConfig())) }
        }
    }

    @Test("RING OUT primes an envelope-moved filter on its first sub-block, no ramp")
    func ringOutPrimeIncludesEnvelope() throws {
        let h = { (r: EngineRig) in r.engine.streaming.handle }
        // Armed (as RING OUT): the kick hits at sample 0 with A 0.
        let armed = Self.rig()
        O.primeLiveFiltersForRingOut(armed.engine)
        armed.render(frames: 32)
        #expect(gdsp_env_block_peak(h(armed), 0) > 0, "ENV 1 fired at sample 0")
        let trace = EnvelopeModulationTests.filterTrace(armed.engine.filterBank, channel: Self.bass)
        #expect(trace.starts.first == 0)
        let target = try #require(trace.values.first)
        let level = Double(gdsp_env_levels(h(armed), 0)![31])
        let knob = try #require(ModTarget.filterFreq.knob())
        let want = ParamCurve.denormalise(
            ParamCurve.normalise(300, range: knob.range, curve: knob.curve) + 0.5 * level,
            range: knob.range, curve: knob.curve)
        #expect(abs(Double(target) - want) / want < 1e-3, "target \(target), want \(want)")
        #expect(target > 600, "the envelope moved the cutoff well above 300 Hz")
        let cutoff = gdsp_debug_filter_cutoff_hz(armed.engine.filterBank.handle, Int32(Self.bass))
        #expect(abs(Double(cutoff) - want) / want < 1e-3)
        let armedOut = armed.engine.testTrackBuffer(Self.bass, frames: 32)
        #expect(armedOut.l.contains { abs($0) > 1e-4 }, "the bass sounds")

        // The same start primed explicitly at that target: identical.
        let explicit = Self.rig()
        var p = FXProcessor.filterParams(state: explicit.engine.testTrackFXStates[Self.bass], modulation: nil)
        p.cutoffHz = target
        explicit.engine.filterBank.prime(channel: Self.bass, params: p)
        explicit.render(frames: 32)
        let explicitOut = explicit.engine.testTrackBuffer(Self.bass, frames: 32)
        #expect(O.maxDiff(armedOut.l, explicitOut.l) <= 1e-6)

        // Today's prime (the unmodulated knob) ramps up from 300 Hz instead.
        let ramped = Self.rig()
        ramped.render(frames: 32)
        let rampedOut = ramped.engine.testTrackBuffer(Self.bass, frames: 32)
        #expect(O.maxDiff(armedOut.l, rampedOut.l) > 1e-4)
    }
}
