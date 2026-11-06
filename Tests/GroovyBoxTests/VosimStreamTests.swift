import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("VOSIM stream")
struct VosimStreamTests {
    static let engine = VosimEngine()
    static let kind = Int32(GDSP_ENGINE_VOSIM)

    /// Sweep and smoothing params: the defaults with the breath noise off,
    /// so the default noise does not set the curvature floor; vo_noise keeps
    /// its default 0.05 so its own sweep acts.
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key != "vo_noise" { p["vo_noise"] = 0 }
        return p
    }

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "vo_tune")
        #expect(gdsp_slot_count(Self.kind) == 12)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(VosimEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("bass notes match the Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams,
                               hz: Const.bassNotes[name]!)
    }

    @Test("both formants, full noise, gap fill and 16 pulses match")
    func busyCase() {
        var p = Self.engine.defaultParams
        p["vo_f2_level"] = 1; p["vo_noise"] = 0.5; p["vo_density"] = 0.3
        p["vo_pulses"] = 16; p["vo_formant2"] = 300; p["vo_brightness"] = 1
        StreamedFidelity.check(Self.engine, "busy", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("tonal setup: one calibration per note")
    func tonalSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "bass")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g.allSatisfy { $0.isFinite && $0 > 0 })
        #expect(Set(g).count > 1)
    }

    /// Review Focus 1: full-depth Tune LFO at the lowest and highest notes.
    @Test("a full-depth Tune LFO keeps every period sounding", arguments: [Float(32.70), Float(246.94)])
    func tuneExtremes(hz: Float) {
        for offset in [-1.0, 1.0] {
            let x = StreamedFidelity.modulatedHit(Self.engine, params: Self.engine.defaultParams,
                                                  slot: 0, offset: offset, hz: hz)
            #expect(x.allSatisfy { $0.isFinite })
            // Every 0.1 s window in the first 0.5 s has signal.
            let window = Const.sampleRate / 10
            for w in 0..<5 {
                let win = x[(w * window)..<((w + 1) * window)]
                #expect(win.map { abs($0) }.max()! > 1e-4, "offset \(offset) window \(w)")
            }
        }
    }

    /// Review Focus 4: a noise LFO crossing 0.001 mid-hit.
    @Test("a noise LFO from mid-hit keeps the samples before it exact")
    func noiseCrossing() {
        var p = Self.engine.defaultParams
        p["vo_noise"] = 0
        let s = Self.slot("vo_noise")
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0)
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0.5, fromBlock: 8)
        #expect(Array(plain[0..<(8 * 512)]) == Array(mod[0..<(8 * 512)]))
        #expect(plain != mod)
        #expect(mod.allSatisfy { $0.isFinite })
    }

    /// Review Focus 5: a binding saved while VOSIM did not stream resolves now.
    @Test("a vo_formant1 binding resolves to its slot")
    func savedBindingResolves() {
        let engine = SequencerEngine()
        let name = Const.tracks[5]
        engine.patternView.setEngine(track: name, engine: VosimEngine())
        var target = LFOTarget(trackIndex: 5, kind: .synth, param: "vo_formant1")
        target.synthSlot = -1
        engine.lfos[0].bindings = [LFOBinding(target: target, amount: 0.5)]
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthSlot == Self.slot("vo_formant1"))
        #expect(engine.lfos[0].bindings[0].target.synthEngine == Self.kind)
    }

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, params: Self.params(for: Self.key(slot)))
            #expect(d.before == 0, "\(Self.key(slot))")
            #expect(d.after > 0, "\(Self.key(slot))")
        }
    }

    /// Filled from measurements by B2 plan ruling 6: m / s >= 2 makes a
    /// slot provable with k = sqrt(s * m); otherwise k = 2.5 * s, not
    /// provable. Measured 2026-10-15 with `params(for:)`, cut 2048 (s =
    /// shipped, m = mutant, StreamedSweep.ratio). "noise 0" is the defaults
    /// with vo_noise 0; vo_noise sweeps from its default 0.05.
    ///
    /// | slot           | params   | cut  | shipped  | mutant   | m / s | provable | k      |
    /// |----------------|----------|------|----------|----------|-------|----------|--------|
    /// | vo_tune        | noise 0  | 2048 |  119.951 |  137.169 |  1.14 | no       | 299.88 |
    /// | vo_formant1    | noise 0  | 2048 |   84.384 |  132.491 |  1.57 | no       | 210.96 |
    /// | vo_formant2    | noise 0  | 2048 |   82.932 |   78.373 |  0.95 | no       | 207.33 |
    /// | vo_f2_level    | noise 0  | 2048 |   89.303 |   83.272 |  0.93 | no       | 223.26 |
    /// | vo_pulses      | noise 0  | 2048 |  104.342 |  104.345 |  1.00 | no       | 260.85 |
    /// | vo_pulse_decay | noise 0  | 2048 |   96.903 |  449.770 |  4.64 | yes      | 208.77 |
    /// | vo_brightness  | noise 0  | 2048 |   87.267 |  106.172 |  1.22 | no       | 218.17 |
    /// | vo_body_decay  | noise 0  | 2048 |   77.446 |   77.438 |  1.00 | no       | 193.61 |
    /// | vo_noise       | defaults | 2048 |  228.564 |  172.970 |  0.76 | no       | 571.41 |
    /// | vo_drive       | noise 0  | 2048 |  153.345 |  617.821 |  4.03 | yes      | 307.80 |
    /// | vo_hp          | noise 0  | 2048 |   98.992 |   98.993 |  1.00 | no       | 247.48 |
    /// | vo_density     | noise 0  | 2048 |  114.514 |  206.343 |  1.80 | no       | 286.29 |
    ///
    /// The period-latched slots (vo_tune, vo_formant1, vo_formant2,
    /// vo_pulses) move in whole-sample steps at the period rate in both
    /// renders (B5 ruling 1), so smoothing cannot separate them; that is
    /// expected. For the other unprovable slots the floor is the signal
    /// itself: the sin^2 pulse edges at every period start spike above any
    /// step a knob adds. At the plain defaults (vo_noise 0.05) no slot was
    /// provable: the breath noise set the floor (shipped 64 to 552).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "vo_tune": (cut: 2048, k: 299.88, provable: false),
        "vo_formant1": (cut: 2048, k: 210.96, provable: false),
        "vo_formant2": (cut: 2048, k: 207.33, provable: false),
        "vo_f2_level": (cut: 2048, k: 223.26, provable: false),
        "vo_pulses": (cut: 2048, k: 260.85, provable: false),
        "vo_pulse_decay": (cut: 2048, k: 208.77, provable: true),
        "vo_brightness": (cut: 2048, k: 218.17, provable: false),
        "vo_body_decay": (cut: 2048, k: 193.61, provable: false),
        "vo_noise": (cut: 2048, k: 571.41, provable: false),
        "vo_drive": (cut: 2048, k: 307.80, provable: true),
        "vo_hp": (cut: 2048, k: 247.48, provable: false),
        "vo_density": (cut: 2048, k: 286.29, provable: false),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<12))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        let c = Self.sweepCases[k]!
        let p = Self.params(for: k)
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
