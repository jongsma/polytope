import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("PitchSweepDrum stream")
struct PitchSweepStreamTests {
    static let engine = PitchSweepDrum()

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Int32(GDSP_ENGINE_PITCHSWEEP))
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(PitchSweepDrum()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("membrane in additive mode (body_freq * 1.7 < 80) matches too")
    func additiveMembrane() {
        var p = Self.engine.defaultParams
        p["body_freq"] = 40
        StreamedFidelity.check(Self.engine, "additive membrane", p)
    }

    /// Filled from measurements by the rule in plan ruling 6: mutant / shipped
    /// >= 2 gives k = sqrt(shipped x mutant) and the mutant must fail it;
    /// otherwise k = 2.5 x shipped, a sanity bound only. Measured 2026-10-13
    /// (B2 Task 4, fix round 1), defaults:
    ///
    /// | slot        | cut  |   shipped |    mutant | m / s  | provable |
    /// |-------------|------|-----------|-----------|--------|----------|
    /// | body_freq   | 4096 |    11.933 |    43.412 |   3.64 | yes      |
    /// | pitch_drop  | 4096 |    11.922 |    23.329 |   1.96 | no       |
    /// | pitch_time  | 4096 |    11.738 |    40.466 |   3.45 | yes      |
    /// | body_decay  | 4096 |    22.529 |    23.042 |   1.02 | no       |
    /// | click_tone  |  256 |    23.202 |    23.163 |   1.00 | no       |
    /// | click_decay |  256 |    23.210 |    23.224 |   1.00 | no       |
    /// | click_level |  256 |    23.189 |    23.186 |   1.00 | no       |
    /// | sub_level   | 4096 |    10.736 |  1649.870 | 153.68 | yes      |
    /// | drive       | 4096 |   153.917 |  5634.773 |  36.61 | yes      |
    /// | asym        | 4096 |    83.791 |  2349.193 |  28.04 | yes      |
    /// | tone_fold   | 4096 |   161.561 |  4884.265 |  30.23 | yes      |
    /// | hp_freq     | 4096 |     0.705 |    13.292 |  18.84 | yes      |
    ///
    /// The click lasts 970 samples, so the click slots use cut 256 to measure
    /// inside it; at cut 4096 they would be inert. Within the click a 4 Hz
    /// sweep moves too little per block for the unsmoothed steps to show, so
    /// they are sanity bounds, not provable.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "body_freq": (cut: 4096, k: 22.76, provable: true),
        "pitch_drop": (cut: 4096, k: 29.80, provable: false),
        "pitch_time": (cut: 4096, k: 21.79, provable: true),
        "body_decay": (cut: 4096, k: 56.32, provable: false),
        "click_tone": (cut: 256, k: 58.01, provable: false),
        "click_decay": (cut: 256, k: 58.02, provable: false),
        "click_level": (cut: 256, k: 57.97, provable: false),
        "sub_level": (cut: 4096, k: 133.09, provable: true),
        "drive": (cut: 4096, k: 931.28, provable: true),
        "asym": (cut: 4096, k: 443.67, provable: true),
        "tone_fold": (cut: 4096, k: 888.32, provable: true),
        "hp_freq": (cut: 4096, k: 3.06, provable: true),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<12))
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Int32(GDSP_ENGINE_PITCHSWEEP), Int32(slot)))
        let c = Self.sweepCases[key]!
        let shipped = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }

    @Test("hostile params render finite")
    func hostile() {
        StreamedFidelity.checkHostile(Self.engine, kind: Int32(GDSP_ENGINE_PITCHSWEEP))
    }

    @Test("percussion setup: one calibration fills every note; drift has its own aux")
    func percussionSetup() {
        var p = Self.engine.defaultParams
        p["body_freq"] = 40   // additive membrane: aux[1] is used
        let s = StreamedEngines.setup(engine: Self.engine, params: p, drift: 0.5, trackName: "kick")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(Set(g).count == 1 && g[0].isFinite && g[0] > 0)
        let a = withUnsafeBytes(of: s.aux) { Array($0.bindMemory(to: Float.self)) }
        #expect(a[0] != 1 && a[1] != 1)
    }

    @Test("two engines on two tracks render independently in one block")
    func twoEngines() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var kick = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                         drift: 0, trackName: "kick")
        var wg = StreamedEngines.setup(engine: WaveguideEngine(), params: WaveguideEngine().defaultParams,
                                       drift: 0, trackName: "bass")
        gdsp_publish_track(h, 0, &kick)
        gdsp_publish_track(h, 1, &wg)
        let ev = [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: -1,
                            velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0),
                  GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 1, offset: 0, noteIndex: 9,
                            velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)]
        ev.withUnsafeBufferPointer { gdsp_render(h, $0.baseAddress, 2, nil, 0, nil, nil, 512) }
        let k = Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        // Solo render of the kick through render_hit (pan centre: L gain 1).
        let solo = StreamedFidelity.streamed(Self.engine, Self.engine.defaultParams)
        #expect(StreamedFidelity.relRMSdB(Array(solo[0..<512]), k) <= -60)
        #expect(gdsp_active_voices(h) == 2)
    }

    @Test("engine switch: the ringing voice finishes with its own engine")
    func engineSwitch() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var kick = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                         drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &kick)
        let trig = [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: -1,
                              velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)]
        trig.withUnsafeBufferPointer { gdsp_render(h, $0.baseAddress, 1, nil, 0, nil, nil, 512) }
        var wg = StreamedEngines.setup(engine: WaveguideEngine(), params: WaveguideEngine().defaultParams,
                                       drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &wg)
        gdsp_render(h, nil, 0, nil, 0, nil, nil, 512)
        let second = Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        let solo = StreamedFidelity.streamed(Self.engine, Self.engine.defaultParams)
        #expect(StreamedFidelity.relRMSdB(Array(solo[512..<1024]), second) <= -60)
    }
}
