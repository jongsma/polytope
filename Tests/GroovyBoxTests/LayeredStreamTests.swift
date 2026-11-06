import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("LayeredTransient stream")
struct LayeredStreamTests {
    static let engine = LayeredTransient()
    static let kind = Int32(GDSP_ENGINE_LAYERED)

    @Test("slot table matches; layout params are structural")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind,
                                        structural: ["body_layers", "body_spread", "air_start"])
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(LayeredTransient()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("every body_layers and body_spread layout matches the seeded Swift render",
          arguments: [3, 4, 5, 6, 7, 8])
    func layouts(layers: Int) {
        for spread in [1.0, 8, 37.5, 80] {
            var p = Self.engine.defaultParams
            p["body_layers"] = Double(layers); p["body_spread"] = spread
            StreamedFidelity.check(Self.engine, "layers \(layers) spread \(spread)", p)
        }
    }

    /// Isolation sets (overrides on the defaults). A level whose stage is
    /// switched off at the base (0) is turned on and off by the sweep: the
    /// full-depth sine clamps at 0 for half its cycle, so with smoothing off
    /// the stage enters at a block boundary as a step.
    /// Smack off, body loud and long, tone and air off.
    static let foldBody: [String: Double] = [
        "smack_level": 0, "tone_level": 0, "air_level": 0, "body_level": 1, "fold_amt": 0.4,
        "body_layers": 8, "body_spread": 80,
    ]
    /// Smack alone (0.5).
    static let smackOnly: [String: Double] = [
        "body_level": 0, "tone_level": 0, "air_level": 0, "smack_level": 0.5,
    ]
    /// Tone (decay 0.12 s) under the default air.
    static let toneAir: [String: Double] = ["smack_level": 0, "body_level": 0, "tone_decay": 0.12]
    /// Short tone (0.01 s) alone.
    static let toneShort: [String: Double] = [
        "smack_level": 0, "body_level": 0, "air_level": 0, "tone_decay": 0.01,
    ]
    /// Air alone.
    static let airOnly: [String: Double] = ["smack_level": 0, "body_level": 0, "tone_level": 0]

    /// Filled from measurements by the rule in plan ruling 6: mutant / shipped
    /// >= 2 gives k = sqrt(shipped x mutant) and the mutant must fail it;
    /// otherwise k = 2.5 x shipped, a sanity bound only. Measured 2026-10-13
    /// (B2 Task 7):
    ///
    /// | slot        | params     | cut |  shipped |   mutant |  m / s | provable |
    /// |-------------|------------|-----|----------|----------|--------|----------|
    /// | smack_level | fold body  |  64 |   34.121 |  239.380 |   7.02 | yes      |
    /// | body_level  | smack only | 256 |   21.655 | 1946.998 |  89.91 | yes      |
    /// | tone_freq   | tone + air | 256 |    6.906 |    6.361 |   0.92 | no       |
    /// | tone_decay  | tone short | 256 |    9.865 |   15.211 |   1.54 | no       |
    /// | tone_level  | air only   | 256 |    7.950 |  552.086 |  69.45 | yes      |
    /// | air_decay   | air only   | 256 |    5.786 |    5.785 |   1.00 | no       |
    /// | air_color   | air only   | 256 |   13.832 |   11.225 |   0.81 | no       |
    /// | air_level   | air only   | 256 |   16.252 |  255.194 |  15.70 | yes      |
    /// | drive       | smack only |  64 |   14.666 |  134.217 |   9.15 | yes      |
    /// | fold_amt    | tone + air | 256 |    6.455 |    6.363 |   0.99 | no       |
    ///
    /// Also measured (cuts 16-2048; defaults, each stage alone, and the sets
    /// above): with the base level > 0 every level slot sits at the noise
    /// floor of the spike ratio (defaults: m / s 1.0-1.5, shipped 6-8;
    /// air_level 4.9 and drive 3.2 at the defaults are the exceptions).
    /// tone_freq, tone_decay, air_decay and air_color never prove (m / s
    /// 0.8-1.5): a frequency or decay-rate step is a slope change, which this
    /// metric does not see (B2 Task 5), and the air is noise. fold_amt never
    /// proves either (m / s 1.0-1.4). A stage alone that ends in silence
    /// spikes at its own end: tone alone at the default 0.04 s decay gives
    /// 424 for every slot that does not touch the tone (the 60 ms tone cut at
    /// exp(-1.5), Swift's own sound). tone_decay with tone short was 540.5
    /// before the ruling F tone fade (the live decay reaches 0.12 s, so the
    /// tone is at 61% when the 60 ms cut lands); with it, 9.9.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool, params: [String: Double])] = [
        "smack_level": (cut: 64, k: 90.38, provable: true, params: foldBody),
        "body_level": (cut: 256, k: 205.33, provable: true, params: smackOnly),
        "tone_freq": (cut: 256, k: 17.27, provable: false, params: toneAir),
        "tone_decay": (cut: 256, k: 24.66, provable: false, params: toneShort),
        "tone_level": (cut: 256, k: 66.25, provable: true, params: airOnly),
        "air_decay": (cut: 256, k: 14.46, provable: false, params: airOnly),
        "air_color": (cut: 256, k: 34.58, provable: false, params: airOnly),
        "air_level": (cut: 256, k: 64.40, provable: true, params: airOnly),
        "drive": (cut: 64, k: 44.37, provable: true, params: smackOnly),
        "fold_amt": (cut: 256, k: 16.14, provable: false, params: toneAir),
    ]

    @Test("every target sweeps without clicks", arguments: [0, 3, 4, 5, 6, 8, 9, 10, 11, 12])
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
        guard let c = Self.sweepCases[key] else {
            Issue.record("no sweep case for slot \(slot) '\(key)'"); return
        }
        let p = Self.engine.defaultParams.merging(c.params) { $1 }
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }

    @Test("hostile params render finite")
    func hostile() {
        StreamedFidelity.checkHostile(Self.engine, kind: Self.kind)
    }

    @Test("a binding to a structural param resolves inactive and the menu omits it")
    @MainActor
    func structuralBindingInactive() throws {
        var pattern = SequencerPattern()
        let clap = try #require(pattern.trackIndex(for: "clap"))
        pattern.tracks[clap].engine = LayeredTransient()
        let ti = try #require(Const.tracks.firstIndex(of: "clap"))
        for key in ["body_layers", "body_spread", "air_start"] {
            let t = LFOTarget(trackIndex: ti, kind: .synth, param: key)
            #expect(StreamedEngines.synthSlot(for: t, in: pattern) == -1, "\(key)")
            #expect(!(StreamedEngines.targetKeys(for: LayeredTransient()) ?? []).contains(key), "\(key)")
            #expect(!StreamedEngines.isTarget(key, engine: LayeredTransient()), "\(key)")
        }
        #expect(StreamedEngines.isTarget("air_decay", engine: LayeredTransient()))
        let live = LFOTarget(trackIndex: ti, kind: .synth, param: "air_decay")
        #expect(StreamedEngines.synthSlot(for: live, in: pattern) >= 0)
    }

    @Test("renderForTesting stays deterministic per seed")
    func renderForTestingSeeded() {
        let e = LayeredTransient()
        let a = e.renderForTesting(sampleCount: 22050, sampleRate: 44100, params: e.defaultParams, seed: 3)
        let b = e.renderForTesting(sampleCount: 22050, sampleRate: 44100, params: e.defaultParams, seed: 3)
        #expect(a == b)
        // Routed to the VoiceRng-seeded render (plan ruling 8).
        let c = e.render(sampleCount: 22050, sampleRate: 44100, params: e.defaultParams, seed: 3)
        #expect(a == c)
    }

    // MARK: - Ruling F: fade the air into its structural cut when air_decay is modulated

    /// The structural air cut of `p` (airStart + airN), Swift's formulas.
    static func airCut(_ p: [String: Double]) -> Int {
        let sr: Float = 44100, n = 22050
        let airStart = min(Int(sr * Float(p["air_start"]!) / 1000), n)
        let airDecay = Float(max(p["air_decay"]!, 0.0001))
        let airN = min(Int(sr * max(0.3, airDecay * 5)), n - airStart)
        return airStart + airN
    }

    static func rms(_ x: ArraySlice<Float>) -> Float {
        (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot()
    }

    /// Only the tone stage sounds.
    static let toneOnly: [String: Double] = ["smack_level": 0, "body_level": 0, "air_level": 0]

    static var airDecaySlot: Int {
        StreamedEngines.slotKeys(for: engine)!.firstIndex(of: "air_decay")!
    }

    @Test("a modulated air_decay fades the air into its cut (ruling F)")
    func airCutFades() {
        // With a full-depth offset the live air_decay is 0.35 s, so at the
        // base cut (21168 samples at the defaults) the air envelope is near
        // exp(-1.3); without the fade the air stops in one sample. The air
        // is high-passed noise, so the measure is rms: the last 8 samples
        // before the cut against the level just before the fade window.
        let p = Self.engine.defaultParams
        let n = Self.airCut(p)
        let y = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: Self.airDecaySlot, offset: 1)
        let level = Self.rms(y[(n - 512)..<(n - 64)])
        let last = Self.rms(y[(n - 8)..<n])
        #expect(level > 0.02, "the air must be audible before the cut, level \(level)")
        // Measured (B2 Task 7): last 0.0040 vs level 0.0575 (0.07); with
        // the latch removed 0.0524 (0.91).
        #expect(last < 0.25 * level, "last 8 samples \(last) vs level \(level)")

        // Unmodulated, the latch never sets: the hit equals the reference.
        let base = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: Self.airDecaySlot, offset: 0)
        let ref = StreamedFidelity.streamed(Self.engine, p)
        #expect(StreamedFidelity.relRMSdB(ref, Array(base[0..<ref.count])) <= -100,
                "unmodulated block render must equal render_hit")
    }

    @Test("a modulated tone_decay fades the tone into its 60 ms cut (ruling F)")
    func toneCutFades() {
        // Tone alone. With a full-depth offset the live tone_decay is
        // 0.12 s, so at the fixed tone cut (Int(sr * 0.06) = 2646 samples)
        // the tone envelope is near exp(-0.5); without the fade the tone
        // stops in one sample.
        let p = Self.engine.defaultParams.merging(Self.toneOnly) { $1 }
        let n = Int(Float(44100) * 0.06)
        let slot = StreamedEngines.slotKeys(for: Self.engine)!.firstIndex(of: "tone_decay")!
        let y = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 1)
        let level = Self.rms(y[(n - 512)..<(n - 64)])
        let last = Self.rms(y[(n - 8)..<n])
        #expect(level > 0.05, "the tone must be audible before the cut, level \(level)")
        // Measured (B2 Task 7): last 0.0254 vs level 0.469 (0.05); with the
        // latch removed 0.274 (0.58).
        #expect(last < 0.25 * level, "last 8 samples \(last) vs level \(level)")

        let base = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0)
        let ref = StreamedFidelity.streamed(Self.engine, p)
        #expect(StreamedFidelity.relRMSdB(ref, Array(base[0..<ref.count])) <= -100,
                "unmodulated block render must equal render_hit")
    }

    @Test("a latch inside the fade window fades from 1 over the samples left (ruling F)")
    func airFadeLatchesLate() throws {
        // An air_decay whose cut lies 24...40 samples after a block boundary;
        // the offset starts at that boundary. Just after the latch the gain
        // must still be near 1, so the modulated hit stays close to the
        // unmodulated one for the first samples.
        var p = Self.engine.defaultParams
        var found: (decay: Double, n: Int)?
        for d in stride(from: 0.09, to: 0.2, by: 0.00001) {
            p["air_decay"] = d
            let n = Self.airCut(p)
            let into = n % 512
            if n < 22050 - 64 && into >= 24 && into <= 40 { found = (d, n); break }
        }
        let f = try #require(found, "no air_decay puts a block boundary inside the fade window")
        p["air_decay"] = f.decay
        let firstBlock = f.n / 512
        let latchAt = firstBlock * 512
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: Self.airDecaySlot, offset: 1,
                                                fromBlock: firstBlock)
        let base = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: Self.airDecaySlot, offset: 0)
        #expect(Array(mod[0..<latchAt]) == Array(base[0..<latchAt]))
        let w = latchAt..<(latchAt + 4)
        let diff = Self.rms(ArraySlice(w.map { mod[$0] - base[$0] }))
        let level = Self.rms(base[w])
        // Measured (B2 Task 7): air_decay 0.09164, cut 21529, latch 21504:
        // diff 8.6e-5 vs level 1.09e-3 (0.08); with the fade always starting
        // at the cut - 64 (gain jumps 1 -> 25/64) diff 6.8e-4 (0.62). The air
        // is near exp(-4.4) of its level here.
        #expect(level > 1e-5, "the hit must be non-silent at the latch, level \(level)")
        #expect(diff < 0.2 * level, "gain step at the latch: diff \(diff) vs level \(level)")
        // And it still reaches the cut faded.
        #expect(Self.rms(mod[(f.n - 4)..<f.n]) < 0.25 * level)
    }

    // MARK: - Body-layer fade (v0.9 known issues)

    /// Smack, tone, air and fold off; layer 2 of 3 runs alone at its end.
    static let lastLayerAlone: [String: Double] = [
        "smack_level": 0, "tone_level": 0, "air_level": 0, "fold_amt": 0, "drive": 0.5,
        "body_level": 1, "body_layers": 3, "body_spread": 80,
    ]

    /// Whole-hit RMS of StreamedFidelity.streamed before the fade (measured
    /// on f26aba3, the parent of the fade).
    static let levelBefore: [String: Float] = ["defaults": 0.129583329, "fold body": 0.269252717]

    static func levelParams(_ name: String) -> [String: Double] {
        name == "defaults" ? engine.defaultParams : engine.defaultParams.merging(foldBody) { $1 }
    }

    static func wholeRMS(_ name: String) -> Float {
        let y = StreamedFidelity.streamed(engine, levelParams(name))
        return rms(y[...])
    }

    /// Layer 2's span in the lastLayerAlone hit (Swift's formulas, sr
    /// 44100, n 22050): start and end.
    static func lastLayerSpan() -> (start: Int, end: Int) {
        let sr: Float = 44100, n = 22050
        let start = min(Int(sr * 0.004) + Int(sr * 80 * 2 / 2 / 1000), n)
        let len = min(Int(sr * 0.05), n - start)
        return (start, start + len)
    }

    /// The metric runs on the whole output, after the 120 Hz output
    /// high-pass, whose ringing on the layer's low end sets the floor of
    /// the last 1 ms. Measured (v0.9 known issues): the hard cut -18.70 dB
    /// (streamed and reference, red run); a 5 ms fade -35.6 dB (fails: the
    /// high-pass tail; without the high-pass it was -50.4 dB), 8 ms -41.3,
    /// 10 ms -44.8 (streamed and reference, shipped), 15 ms -51.8.
    @Test("an isolated body layer fades out below -40 dB in its last 1 ms")
    func bodyLayerEndsQuiet() {
        let (start, end) = Self.lastLayerSpan()
        let p = Self.engine.defaultParams.merging(Self.lastLayerAlone) { $1 }
        for (which, y) in [("streamed", StreamedFidelity.streamed(Self.engine, p)),
                           ("reference", StreamedFidelity.reference(Self.engine, p))] {
            let last = Self.rms(y[(end - 44)..<end])
            var loud: Float = 0
            var w = start
            while w + 44 <= end {
                loud = max(loud, Self.rms(y[w..<(w + 44)]))
                w += 1
            }
            let db = 20 * log10(last / loud)
            print("BODYFADE \(which) last 1 ms \(db) dB (last \(last), loud \(loud))")
            #expect(loud > 1e-3, "the layer must sound")
            #expect(db < -40, "\(which): last 1 ms \(db) dB")
        }
    }

    /// Measured with the 10 ms fade: defaults -0.019 dB, fold body
    /// +0.013 dB.
    @Test("the body fade keeps the whole-hit level within 0.1 dB")
    func bodyFadeKeepsLevel() {
        for (name, rms0) in Self.levelBefore {
            let r = Self.wholeRMS(name)
            let db = 20 * log10(r / rms0)
            print("BODYLEVEL \(name) \(r) vs \(rms0): \(db) dB")
            #expect(abs(db) < 0.1, "\(name): \(db) dB")
        }
    }
}
