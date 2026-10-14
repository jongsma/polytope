import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("KarplusStrong stream")
struct KarplusStreamTests {
    static let engine = KarplusStrongEngine()
    static let kind = Int32(GDSP_ENGINE_KARPLUS)

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(String(cString: gdsp_slot_key(Self.kind, 0)) == "note_hz")
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(KarplusStrongEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    /// Spec: tonal engines at notes 0, 10 and 20. Note 0 (C1) is additive,
    /// notes 10 (F2) and 20 (B3) run the KS loop.
    @Test("bass notes match the seeded Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        let hz = Const.bassNotes[name]!
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams, hz: hz)
    }

    @Test("KS loop at full feedback, no loop drive, highest pitch matches and stays finite")
    func extremeLoop() {
        var p = Self.engine.defaultParams
        p["ks_feedback"] = 1.01
        p["ks_loop_drive"] = 0
        p["note_hz"] = 500
        StreamedFidelity.check(Self.engine, "feedback 1.01 at 500 Hz", p)
        #expect(StreamedFidelity.streamed(Self.engine, p).allSatisfy { $0.isFinite })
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
        let a = withUnsafeBytes(of: s.aux) { Array($0.bindMemory(to: Float.self)) }
        #expect(a[0] != 1)
    }

    /// Length of the first live voice through `gdsp_render` in 512-frame
    /// blocks with `offset` on note_hz from block 1, after `blocks` blocks.
    static func lengths(noteHz: Double, offset: Double, blocks: Int) -> [Float] {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var p = engine.defaultParams
        p["note_hz"] = noteHz
        var s = StreamedEngines.setup(engine: engine, params: p, drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = gdspRowTags(kind)
        var out: [Float] = []
        for b in 0..<blocks {
            offsets[0] = b >= 1 ? offset : 0
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: -1,
                                         velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)] : []
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer {
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), $0.baseAddress,
                                Int32(GDSP_SYNTH_SLOTS), tags, nil, 512)
                }
            }
            out.append(gdsp_debug_voice_length(h, 0))
        }
        return out
    }

    @Test("unmodulated KS length is the integer Swift delay")
    func integerLength() {
        let l = Self.lengths(noteHz: 110, offset: 0, blocks: 4)
        #expect(l.allSatisfy { $0 == Float(Int(Float(44100) / Float(110))) })
    }

    @Test("a note_hz LFO slews to a fractional length and keeps the KS loop below 80 Hz")
    func fractionalLength() {
        // Trigger at 100 Hz (KS), then pull the pitch down to 52 Hz, below
        // the 80 Hz additive threshold. Not the 20 Hz floor: its target
        // 44100 / 20 = 2205 is an integer, and the 0.5-sample slew moves the
        // length by 256 per 512-frame block, so every probed length would be
        // an integer. 44100 / 52 = 848.08 is not.
        let l = Self.lengths(noteHz: 100, offset: -0.1, blocks: 40)
        #expect(l[0] == 441)
        #expect(l.last! > 441 && l.last! <= 44100 / 20)
        #expect(l.contains { $0 != $0.rounded() })
        for i in 1..<l.count { #expect(abs(l[i] - l[i - 1]) <= 0.5 * 512 + 1e-3) }
    }

    @Test("a hit triggered below 80 Hz stays additive under a note_hz LFO")
    func additiveStays() {
        let l = Self.lengths(noteHz: 75, offset: 1, blocks: 20)
        #expect(l.allSatisfy { $0 == 0 })
    }

    /// Note index 10 (F2, 87.3 Hz) runs the KS loop. The default note_hz
    /// (65.41 Hz) is additive, where ks_brightness and ks_loop_drive do
    /// nothing, so the smoothing and sweep tests trigger note 10.
    static let ksNote: Int32 = 10

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, note: Self.ksNote)
            let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
            #expect(d.before == 0, "\(key)")
            #expect(d.after > 0, "\(key)")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (Step 7). Note 10 (F2,
    /// KS mode), cut 4096 for every slot (the burst and bend settle well
    /// before). If mutant / shipped >= 2: k = sqrt(shipped x mutant),
    /// provable; else k = 2.5 x shipped, not provable.
    ///
    /// slot           cut   shipped    mutant    m/s   provable  k
    /// note_hz        4096    188.94    164.79   0.87  no       472.4
    /// pitch_bend     4096     69.38     89.23   1.29  no       173.4
    /// bend_time      4096     86.88    114.20   1.31  no       217.2
    /// ks_feedback    4096     66.82     65.75   0.98  no       167.1
    /// ks_brightness  4096    468.87    154.08   0.33  no       1172.2
    /// ks_loop_drive  4096    209.64    238.22   1.14  no       524.1
    /// sub_level      4096    104.84    107.23   1.02  no       262.1
    /// sub_decay      4096     79.11     79.15   1.00  no       197.8
    /// body_decay     4096     57.42     56.91   0.99  no       143.6
    /// harmonics      4096     66.90     66.90   1.00  no       167.2
    /// drive          4096    518.39   5560.96  10.73  yes      1697.9
    /// asym           4096    132.74   1431.10  10.78  yes      435.9
    /// lp_cutoff      4096   1023.83   1023.86   1.00  no       2559.6
    ///
    /// note_hz and ks_brightness measure worse shipped than mutant (m/s < 1),
    /// so neither is provable by this metric. ks_brightness: the smoothed
    /// value recomputes the in-loop low-pass every 16 samples instead of
    /// once per block, and on the noise-excited string the curvature metric
    /// reads those small steps as spikes; updating the loop biquad every
    /// sample measured 267 shipped, still above the mutant. note_hz: the
    /// delay target moves once per block either way (slewed per sample);
    /// only the bend curve of the harmonics and sub follows the ramp.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "note_hz": (4096, 472.4, false),
        "pitch_bend": (4096, 173.4, false),
        "bend_time": (4096, 217.2, false),
        "ks_feedback": (4096, 167.1, false),
        "ks_brightness": (4096, 1172.2, false),
        "ks_loop_drive": (4096, 524.1, false),
        "sub_level": (4096, 262.1, false),
        "sub_decay": (4096, 197.8, false),
        "body_decay": (4096, 143.6, false),
        "harmonics": (4096, 167.2, false),
        "drive": (4096, 1697.9, true),
        "asym": (4096, 435.9, true),
        "lp_cutoff": (4096, 2559.6, false),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<13))
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
        let c = Self.sweepCases[key]!
        let shipped = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: true, note: Self.ksNote)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, slot: slot, cut: c.cut, smooth: false, note: Self.ksNote)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
