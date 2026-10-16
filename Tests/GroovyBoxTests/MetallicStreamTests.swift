import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("MetallicPartials stream")
struct MetallicStreamTests {
    static let engine = MetallicPartials()
    static let kind = Int32(GDSP_ENGINE_METALLIC)

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(MetallicPartials()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    /// decay 0.3 s (the brief): with the default 0.038 the 0.3 s hit is
    /// mostly near silence.
    static let longDecay: [String: Double] = ["decay": 0.3]
    /// The tonal part as clean as the engine allows: the noise cannot be
    /// switched off (it is always mixed at 0.9), so it is made pink and
    /// pushed down with the lowest base_freq (noise band 450-5250 Hz); three
    /// harmonic-free partials, no plate.
    static let tonalIsolated: [String: Double] = [
        "decay": 0.3, "noise_color": 1, "base_freq": 1500, "plate_shimmer": 0,
        "tone_partials": 3, "inharmonicity": 0,
    ]

    /// Filled from measurements by the rule in plan ruling 6: mutant / shipped
    /// >= 2 gives k = sqrt(shipped x mutant) and the mutant must fail it;
    /// otherwise k = 2.5 x shipped, a sanity bound only. `params` are
    /// overrides on the defaults. Measured 2026-10-13 (B2 Task 6):
    ///
    /// | slot          | params      | cut |  shipped |   mutant | m / s | provable |
    /// |---------------|-------------|-----|----------|----------|-------|----------|
    /// | decay         | long decay  | 256 |    6.211 |    6.211 |  1.00 | no       |
    /// | base_freq     | tonal iso   | 256 |    5.991 |    8.788 |  1.47 | no       |
    /// | inharmonicity | tonal iso   | 256 |    7.429 |    7.116 |  0.96 | no       |
    /// | plate_shimmer | tonal iso   | 256 |   18.019 |   16.283 |  0.90 | no       |
    /// | noise_color   | long decay  | 256 |    5.617 |    5.758 |  1.03 | no       |
    /// | drive         | long decay  | 256 |    6.745 |    6.745 |  1.00 | no       |
    ///
    /// No slot is provable. The hat is noise-dominated at every setting: the
    /// noise is always mixed in and decays 4x slower than the tonal part, and
    /// the curvature-spike ratio of that noise sits at 5.5-8 whatever the
    /// slot does. Also measured (cuts 64, 256, 1024, 2048, 4096; within a
    /// set the values barely move with the cut):
    /// - decay 0.3 with noise_color 1, and with base_freq 3000: every slot
    ///   m / s 0.92-1.46, shipped 5.3-7.4;
    /// - tonal iso with decay 1.2, white or pink noise: m / s 0.72-1.08;
    ///   drive's shipped ratio rises to 23.2 (the same with smoothing off).
    /// Frequency and decay-rate steps are slope changes, which this metric
    /// does not see (B2 Task 5); the amplitude steps of drive and noise_color
    /// are hidden under the noise's own curvature. plate_shimmer's 18 is the
    /// FM sidebands of a clean partial set, with smoothing on or off.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool, params: [String: Double])] = [
        "decay": (cut: 256, k: 15.53, provable: false, params: longDecay),
        "base_freq": (cut: 256, k: 14.98, provable: false, params: tonalIsolated),
        "inharmonicity": (cut: 256, k: 18.57, provable: false, params: tonalIsolated),
        "plate_shimmer": (cut: 256, k: 45.05, provable: false, params: tonalIsolated),
        "noise_color": (cut: 256, k: 14.04, provable: false, params: longDecay),
        "drive": (cut: 256, k: 16.86, provable: false, params: longDecay),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<6))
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

    @Test("hostile tone_partials clamps to 1...10")
    func hostilePartials() {
        let e = Self.kind
        for bad: Int32 in [-5, 0, 99, .max, .min] {
            var p = StreamedEngines.gdspParams(engine: MetallicPartials(), params: MetallicPartials().defaultParams)
            p.disc.0 = bad
            let g = gdsp_calibrate(e, &p, 0, 44100)
            var out = [Float](repeating: 0, count: 22050)
            _ = gdsp_render_hit(e, &p, 0, g, StreamedEngines.calibrationSeed, 44100, &out, 22050)
            #expect(g.isFinite && out.allSatisfy { $0.isFinite }, "partials \(bad)")
        }
    }

    // MARK: - Ruling F: fade into the structural cut when decay is modulated

    /// The structural cut of `p`: Swift's
    /// `min(hit, Int(sr * max(max(decay, 0.001) * 8, 0.035)))`.
    static func baseN(_ p: [String: Double]) -> Int {
        let decay = Float(max(p["decay"]!, 0.001))
        return min(22050, Int(Float(44100) * max(decay * 8, 0.035)))
    }

    static func rms(_ x: ArraySlice<Float>) -> Float {
        (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot()
    }

    static var decaySlot: Int {
        StreamedEngines.slotKeys(for: engine)!.firstIndex(of: "decay")!
    }

    @Test("a modulated decay fades tonal and noise into the cut (ruling F)")
    func cutFades() {
        // With a full-depth offset the live decay is 1.2 s, so at the base
        // cut (13406 samples at the default 0.038 s) the hit is still near
        // full level; without the fade it stops in one sample. The output
        // is broadband (partials at 7 kHz, bright noise), so a sample step
        // is no measure: the last 8 samples before the cut must instead be
        // well below the level just before the fade window.
        let p = Self.engine.defaultParams
        let n = Self.baseN(p)
        let y = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: Self.decaySlot, offset: 1)
        let level = Self.rms(y[(n - 512)..<(n - 64)])
        let last = Self.rms(y[(n - 8)..<n])
        #expect(level > 0.05, "the hit must be audible before the cut, level \(level)")
        #expect(last < 0.25 * level, "last 8 samples \(last) vs level \(level)")

        // Unmodulated, the latch never sets: the hit equals the reference.
        let base = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: Self.decaySlot, offset: 0)
        let ref = StreamedFidelity.streamed(Self.engine, p)
        #expect(StreamedFidelity.relRMSdB(ref, Array(base[0..<ref.count])) <= -100,
                "unmodulated block render must equal render_hit")
    }

    @Test("a latch inside the fade window fades from 1 over the samples left (ruling F)")
    func fadeLatchesLate() throws {
        // A longer base decay puts a block boundary inside the last 64
        // samples before the cut; the offset starts there. Just after the
        // latch the gain must still be near 1, so the modulated hit stays
        // close to the unmodulated one for the first samples.
        var p = Self.engine.defaultParams
        let n0 = Self.baseN(p)
        // Find a decay whose cut lies 20...40 samples after a block boundary.
        var found: (decay: Double, n: Int)?
        for d in stride(from: 0.038, to: 0.06, by: 0.00001) {
            p["decay"] = d
            let n = Self.baseN(p)
            let into = n % 512
            if n > n0 && into >= 24 && into <= 40 { found = (d, n); break }
        }
        let f = try #require(found, "no decay puts a block boundary inside the fade window")
        p["decay"] = f.decay
        let firstBlock = f.n / 512
        let latchAt = firstBlock * 512
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: Self.decaySlot, offset: 1,
                                                fromBlock: firstBlock)
        let base = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: Self.decaySlot, offset: 0)
        #expect(Array(mod[0..<latchAt]) == Array(base[0..<latchAt]))
        let w = latchAt..<(latchAt + 4)
        let diff = Self.rms(ArraySlice(w.map { mod[$0] - base[$0] }))
        let level = Self.rms(base[w])
        // Unmodulated until the latch, the hit is near the end of its decay
        // (noise envelope about exp(-7)), so the level is low but far above
        // float noise.
        #expect(level > 1e-5, "the hit must be non-silent at the latch, level \(level)")
        #expect(diff < 0.2 * level, "gain step at the latch: diff \(diff) vs level \(level)")
        // And it still reaches the cut faded.
        #expect(Self.rms(mod[(f.n - 4)..<f.n]) < 0.25 * level)
    }

    // MARK: - Hat choke through the callback

    @Test("closed hat chokes a ringing streamed open hat through the callback")
    @MainActor
    func hatChoke() throws {
        // Default kit: hihat and openhat both run MetallicPartials, so both
        // stream. Trigger the open hat on step 0, then the closed hat on
        // step 1 (5512 samples later, straight groove). Through
        // sequencerRender, the open hat's 180-sample choke fade starts at the
        // start of the block the closed hat triggers in (B1 ruling 6: a
        // streamed choke fades from the block start), so it is silent 180
        // samples after that block start, which is before the trigger itself.
        let hihat = Const.tracks.firstIndex(of: "hihat")!
        let openhat = Const.tracks.firstIndex(of: "openhat")!
        var pattern = SequencerPattern()
        pattern.setGroove("Straight")
        pattern.tracks[openhat].steps[0] = true
        pattern.tracks[hihat].steps[1] = true
        #expect(pattern.tracks[openhat].engine.name == "MetallicPartials")
        #expect(pattern.tracks[hihat].engine.name == "MetallicPartials")

        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: pattern.tracks, userParams: [:])
        publisher.waitUntilIdle()
        #expect(streaming.lastSetups[openhat].engine == Self.kind)
        #expect(streaming.lastSetups[hihat].engine == Self.kind)

        func trackOut(_ t: Int) -> [Float] {
            let l = UnsafeBufferPointer(start: streaming.output(track: t, channel: 0), count: PipelineTests.renderMasterBlockFrames)
            let r = UnsafeBufferPointer(start: streaming.output(track: t, channel: 1), count: PipelineTests.renderMasterBlockFrames)
            return zip(l, r).map { abs($0) + abs($1) }
        }
        var open: [Float] = [], closed: [Float] = []
        _ = PipelineTests.renderMaster(pattern: pattern, streaming: streaming,
                                       blocks: 12) { _, _ in
            open += trackOut(openhat)
            closed += trackOut(hihat)
        }
        let trigger = try #require(closed.firstIndex { $0 != 0 }, "the closed hat must sound")
        #expect(trigger >= 5512 && trigger < 5512 + 64, "closed-hat onset \(trigger)")
        #expect(open[(trigger - 256)..<trigger].contains { $0 > 1e-4 },
                "the open hat must still ring before the choke")
        // Pin the ruling-6 edge (renderMaster's block size): the open hat
        // rings without a gap right up to that block start, fades (not
        // cuts) over its first 90 samples, and is silent 180 samples in.
        // A choke landing a block early, or a hard cut, fails here.
        let block = PipelineTests.renderMasterBlockFrames
        let blockStart = trigger / block * block
        #expect(open[(blockStart - 8)..<blockStart].allSatisfy { $0 > 0 },
                "the open hat must ring right up to the choke block")
        #expect(open[blockStart..<(blockStart + 90)].allSatisfy { $0 > 0 },
                "the choke must fade the open hat, not cut it")
        #expect(open[(blockStart + 180)...].allSatisfy { $0 == 0 },
                "open hat silent 180 samples into the choke block")
    }
}
