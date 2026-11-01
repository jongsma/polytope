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
        #expect(String(cString: gdsp_slot_key(Self.kind, 0)) == "ks_tune")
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

    @Test("KS loop at full ring, no loop drive, highest pitch matches and stays finite")
    func extremeLoop() {
        var p = Self.engine.defaultParams
        p["ks_ring"] = 8
        p["ks_loop_drive"] = 0
        // B3 (246.94 Hz) at Tune +12: 493.88 Hz, the highest pitch a note reaches.
        p["ks_tune"] = 12
        let hz = Const.bassNotes["B3"]!
        StreamedFidelity.check(Self.engine, "ring 8 at B3 + 12", p, hz: hz)
        #expect(StreamedFidelity.streamed(Self.engine, p, hz: Float(hz)).allSatisfy { $0.isFinite })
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
    /// blocks, triggered at note index `note`, with `offset` on ks_tune
    /// (slot 0) from block 1, after `blocks` blocks.
    static func lengths(note: Int32, offset: Double, blocks: Int) -> [Float] {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var s = StreamedEngines.setup(engine: engine, params: engine.defaultParams, drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = gdspRowTags(kind)
        var out: [Float] = []
        for b in 0..<blocks {
            offsets[0] = b >= 1 ? offset : 0
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: note,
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

    @Test("unmodulated KS length settles on the fractional delay once the bend ends")
    func settledLength() {
        // A2, 110 Hz: 40 blocks (0.46 s) is 12 bend times, so p(t) is the note.
        let l = Self.lengths(note: 12, offset: 0, blocks: 40)
        #expect(abs(l.last! - Float(44100) / Float(110)) < 0.01)
        #expect(l.last! != l.last!.rounded())
        for i in 1..<l.count { #expect(abs(l[i] - l[i - 1]) <= 0.5 * 512 + 1e-3) }
    }

    @Test("a Tune LFO slews the length and keeps the KS loop below 80 Hz")
    func fractionalLength() {
        // Trigger at G2 (98 Hz, KS), then pull Tune down 10.8 semitones
        // (offset -0.45 of the 24-semitone range) to 52.6 Hz, below the
        // 80 Hz additive threshold.
        let l = Self.lengths(note: 11, offset: -0.45, blocks: 40)
        let expected = Float(44100) / (Float(98) * pow(Float(2), Float(-10.8) / 12))
        #expect(abs(l.last! - expected) < 0.5, "\(l.last!) vs \(expected)")
        #expect(l.last! <= 44100 / 20)
        for i in 1..<l.count { #expect(abs(l[i] - l[i - 1]) <= 0.5 * 512 + 1e-3) }
    }

    @Test("a hit triggered below 80 Hz stays additive under a Tune LFO")
    func additiveStays() {
        let l = Self.lengths(note: 8, offset: 1, blocks: 20)   // D2, 73.42 Hz, up to +12
        #expect(l.allSatisfy { $0 == 0 })
    }

    /// Note index 10 (F2, 87.3 Hz) runs the KS loop. The fallback note C2
    /// (65.41 Hz) is additive, so the smoothing test triggers note 10.
    static let ksNote: Int32 = 10

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        let s = StreamedSmoothing.setup(Self.engine)
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, note: Self.ksNote, setup: s)
            let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
            #expect(d.before == 0, "\(key)")
            #expect(d.after > 0, "\(key)")
        }
    }

    /// No loop drive, output drive 0.5, no asymmetry, low-pass open: the
    /// saturators no longer round a block step into the curvature metric's
    /// noise floor, so most slots prove.
    static let clean: [String: Double] = ["ks_loop_drive": 0, "drive": 0.5, "asym": 0, "lp_cutoff": 8000]
    /// `clean` without the sub and the harmonics layers.
    static let cleanNoSub = clean.merging(["sub_level": 0, "harmonics": 0]) { $1 }

    /// Re-derived 2026-10-14 (KarplusStrong rework: Bend on the whole sound,
    /// Ring, Sub Octave, per-sample fractional string). Cut 4096 for every
    /// slot. Each slot was measured at notes 7 (C2, additive), 10 (F2) and
    /// 20 (B3) with defaults, loop drive 0, `clean` and `cleanNoSub`; the
    /// row is the set with the best mutant / shipped. If m / s >= 2:
    /// k = sqrt(shipped x mutant), provable; else k = 2.5 x shipped.
    ///
    /// | slot          | params        | note | shipped |  mutant |   m/s | prv |       k |
    /// | ks_tune       | clean, no sub |   20 |    4.87 |   17.45 |  3.58 | yes |    9.22 |
    /// | ks_bend       | defaults      |   10 |   34.11 |   39.81 |  1.17 | no  |   85.28 |
    /// | bend_time     | clean, no sub |   20 |    4.23 |   14.55 |  3.44 | yes |    7.85 |
    /// | ks_ring       | clean         |    7 |    6.02 |   64.52 | 10.72 | yes |   19.71 |
    /// | ks_brightness | clean, no sub |    7 |    6.06 |   12.39 |  2.04 | yes |    8.67 |
    /// | ks_loop_drive | clean, no sub |    7 |   15.67 |   32.40 |  2.07 | yes |   22.53 |
    /// | sub_level     | clean         |   20 |    4.98 |  518.25 | 104.07 | yes |   50.80 |
    /// | sub_decay     | defaults      |   10 |   21.93 |   21.74 |  0.99 | no  |   54.83 |
    /// | body_decay    | defaults      |   10 |   20.59 |   20.64 |  1.00 | no  |   51.48 |
    /// | harmonics     | clean         |   20 |    4.89 |   51.06 | 10.44 | yes |   15.80 |
    /// | drive         | clean, no sub |   20 |    4.92 |   95.63 | 19.44 | yes |   21.69 |
    /// | asym          | clean, no sub |    7 |    7.28 |  161.72 | 22.21 | yes |   34.31 |
    /// | lp_cutoff     | clean         |   20 |    5.10 |   28.40 |  5.57 | yes |   12.03 |
    ///
    /// The ks_bend, sub_decay and body_decay rows were re-measured after the
    /// slope-bounded in-loop drive (Task 4 fix round 1); the others use loop
    /// drive 0 and did not change. ks_bend no longer proves: it read
    /// 93.35 / 205.70 while the old drive self-sustained the string; now
    /// its best is 1.51 (clean, F2), 1.44 (clean + loop drive 0.15, F2).
    /// At defaults (loop drive 0.15, drive 1.9) the shipped sweep reads
    /// 15-68 at F2 and 42-212 at B3 (was 30-1740 and 280-5600 with the old
    /// self-sustaining drive); there only drive, asym and bend_time prove.
    /// sub_decay and body_decay prove nowhere (best m / s 1.10 and 1.08):
    /// the envelopes change rate without a level step, so a block-stepped
    /// decay does not click either. ks_brightness and ks_loop_drive prove
    /// only on the additive voice (C2), where they are plain gains on the
    /// partials and the sum; on the string the loop filter and the tanh
    /// inside the loop hide the step (best m / s 1.33 and 1.66).
    static let sweepCases: [String: (note: Int32, k: Float, provable: Bool, params: [String: Double])] = [
        "ks_tune": (note: 20, k: 9.22, provable: true, params: cleanNoSub),
        "ks_bend": (note: 10, k: 85.28, provable: false, params: [:]),
        "bend_time": (note: 20, k: 7.85, provable: true, params: cleanNoSub),
        "ks_ring": (note: 7, k: 19.71, provable: true, params: clean),
        "ks_brightness": (note: 7, k: 8.67, provable: true, params: cleanNoSub),
        "ks_loop_drive": (note: 7, k: 22.53, provable: true, params: cleanNoSub),
        "sub_level": (note: 20, k: 50.80, provable: true, params: clean),
        "sub_decay": (note: 10, k: 54.83, provable: false, params: [:]),
        "body_decay": (note: 10, k: 51.48, provable: false, params: [:]),
        "harmonics": (note: 20, k: 15.80, provable: true, params: clean),
        "drive": (note: 20, k: 21.69, provable: true, params: cleanNoSub),
        "asym": (note: 7, k: 34.31, provable: true, params: cleanNoSub),
        "lp_cutoff": (note: 20, k: 12.03, provable: true, params: clean),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<13))
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
        guard let c = Self.sweepCases[key] else {
            Issue.record("no sweep case for slot \(slot) '\(key)'"); return
        }
        let p = Self.engine.defaultParams.merging(c.params) { $1 }
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: 4096, smooth: true, note: c.note)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: 4096, smooth: false, note: c.note)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
