import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

@Suite("Tune knob (streamed tonal engines)")
struct TuneTests {
    static let streamed: [(any SynthEngine, String)] = [
        (WaveguideEngine(), "wg_tune"), (ModalEngine(), "body_tune"), (FM2OpEngine(), "fm_tune"),
        (FM4OpEngine(), "fm_tune"), (PhaseDistEngine(), "pd_tune"), (KarplusStrongEngine(), "ks_tune"),
        (VosimEngine(), "vo_tune"), (PulsarEngine(), "pu_tune"), (ScannedEngine(), "sc_tune"),
    ]

    /// Deterministic params for the fidelity cases: Waveguide's noise
    /// exciters draw from the unseedable system RNG in Swift, so it plays
    /// its sine-burst exciter (as WaveguideStreamFidelityTests does).
    static func seeded(_ e: any SynthEngine) -> [String: Double] {
        var p = e.defaultParams
        if e is WaveguideEngine { p["wg_excite"] = 3 }
        return p
    }

    /// Params whose period is the note's, for pitch measurement: Modal with
    /// harmonic modes (spread 1, no inharmonicity), KarplusStrong without
    /// its sub (an octave below the note, it would set the period), Scanned
    /// with a plain sine chain at low stiffness (the chain evolves; this one
    /// is stable enough for autocorrelation to lock to the scan rate).
    static func harmonic(_ e: any SynthEngine) -> [String: Double] {
        var p = e.defaultParams
        if e is ModalEngine { p["body_spread"] = 1; p["body_inharm"] = 0 }
        if e is KarplusStrongEngine { p["sub_level"] = 0 }
        if e is ScannedEngine {
            p["sc_shape"] = 3; p["sc_stiffness"] = 0.01; p["sc_masses"] = 128; p["sc_sim_speed"] = 0.5
        }
        return p
    }

    /// Frequency of note index `i` in `Const.bassNoteNames` order (the
    /// order of `GDSPTrackSetup.noteHz`).
    static func noteHz(index i: Int) -> Double {
        Const.bassNotes[Const.bassNoteNames[i]] ?? 65.41
    }

    @Test("every tonal engine has its Tune knob: -12...12, default 0, no old pitch key")
    func params() {
        for (e, key) in Self.streamed {
            #expect(e.paramRanges[key] == -12...12, "\(e.name)")
            #expect(e.defaultParams[key] == 0, "\(e.name)")
            #expect(e.paramHelp[key] == "Tune in semitones around the step's note", "\(e.name)")
            for old in ParamMigration.renamedPitchKeys.keys {
                #expect(e.paramRanges[old] == nil, "\(e.name) still has \(old)")
                #expect(e.defaultParams[old] == nil, "\(e.name) still defaults \(old)")
            }
            #expect(ParamCurve.knobCurve(for: key) == 1, "\(key) is linear")
        }
    }

    @Test("the C++ Tune slot sits at the old pitch slot index with the Tune range")
    func slotTables() {
        for (e, key) in Self.streamed {
            let keys = StreamedEngines.slotKeys(for: e) ?? []
            #expect(keys.first == key, "\(e.name): slot 0 is \(keys.first ?? "-")")
            #expect(gdsp_slot_lower(e.streamKind, 0) == -12 && gdsp_slot_upper(e.streamKind, 0) == 12, "\(e.name)")
            #expect(gdsp_slot_curve(e.streamKind, 0) == 1, "\(e.name)")
            #expect(gdsp_slot_is_target(e.streamKind, 0) == 1, "\(e.name)")
        }
    }

    /// One case per engine, so the engines run in parallel.
    @Test("Tune +12 doubles and -12 halves the measured pitch (Swift reference, A2)",
          arguments: Self.streamed.indices)
    func referencePitch(index: Int) {
        let (e, key) = Self.streamed[index]
        func hz(_ t: Double) -> Double {
            var p = Self.harmonic(e); p[key] = t; p["note_hz"] = 110
            let x = e.render(sampleCount: 44100, sampleRate: 44100, params: p, seed: 0x5EED)
            return PitchMeasure.fundamental(x, sampleRate: 44100, from: 4410, count: 8820, minHz: 40, maxHz: 600)
        }
        let h0 = hz(0), hu = hz(12), hd = hz(-12)
        #expect(abs(hu / h0 - 2) < 0.02, "\(e.name) +12: \(h0) -> \(hu)")
        #expect(abs(hd / h0 - 0.5) < 0.01, "\(e.name) -12: \(h0) -> \(hd)")
    }

    /// One case per engine, so the engines run in parallel.
    @Test("streamed matches the Swift reference at Tune -12, 0 and +12",
          arguments: Self.streamed.indices)
    func fidelity(index: Int) {
        let (e, key) = Self.streamed[index]
        for t in [-12.0, 0, 12] {
            var p = Self.seeded(e); p[key] = t
            for note in [0, 10, 20] {
                StreamedFidelity.check(e, "\(key)=\(t) note \(note)", p, hz: Self.noteHz(index: note))
            }
        }
    }

    /// `StreamedFidelity.modulatedHit` with an explicit trigger note index.
    static func modulatedHit(_ engine: any SynthEngine, params p: [String: Double], slot: Int,
                             offset: Double, note: Int32) -> [Float] {
        let sr = StreamedFidelity.sr
        let h = gdsp_create(Int32(sr))!
        defer { gdsp_destroy(h) }
        var s = StreamedEngines.setup(engine: engine, params: p, drift: 0, trackName: engine.name)
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        offsets[slot] = offset
        let tags = gdspRowTags(engine.streamKind)
        var out: [Float] = []
        for b in 0..<((StreamedFidelity.hitLength(engine) + 511) / 512) {
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: note,
                                         velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)] : []
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer {
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), $0.baseAddress, Int32(GDSP_SYNTH_SLOTS),
                                tags, nil, 512)
                }
            }
            out += Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        }
        return out
    }

    /// Engines checked under a Tune LFO. VOSIM and Pulsar latch their pitch
    /// period per period as an integer sample count (B5 ruling 1),
    /// `period = Int(sr / hz)`, so they sound `sr / period` instead of `hz`:
    /// a relative error of at most `1 / period` (above, never below). At
    /// 44.1 kHz that is 1 / 953 = 0.10% for C1 + 6 st (46.25 Hz) and
    /// 1 / 476 = 0.21% for C2 + 6 st (92.50 Hz), well inside the 2% bound,
    /// so the bound is the same for every engine.
    static let lfoPitchEngines: [(any SynthEngine, String)] = [
        (ModalEngine(), "body_tune"), (FM2OpEngine(), "fm_tune"),
        (VosimEngine(), "vo_tune"), (PulsarEngine(), "pu_tune"), (ScannedEngine(), "sc_tune"),
    ]

    /// One case per engine, so the engines run in parallel.
    @Test("C1 under a Tune LFO plays C1 times the LFO ratio, not 40 Hz (Review Focus 3)",
          arguments: Self.lfoPitchEngines.indices)
    func lowNoteUnderLFO(index: Int) {
        let (e, key) = Self.lfoPitchEngines[index]
        let slot = StreamedEngines.slotKeys(for: e)!.firstIndex(of: key)!
        // A normalised offset of +0.25 on a linear -12...12 knob is +6 semitones.
        let p = Self.harmonic(e)
        let x = StreamedFidelity.modulatedHit(e, params: p, slot: slot, offset: 0.25)
        let hz = PitchMeasure.fundamental(x, sampleRate: 44100, from: 4410, count: 17640,
                                         minHz: 20, maxHz: 400)
        let expected = 65.41 * pow(2, 6.0 / 12)   // no note: fallback C2 (ruling R3)
        #expect(abs(hz / expected - 1) < 0.02, "\(e.name): \(hz) vs \(expected)")

        // The note users hit: C1 (note index 0) through the pool.
        let c1 = Self.modulatedHit(e, params: p, slot: slot, offset: 0.25, note: 0)
        let hz1 = PitchMeasure.fundamental(c1, sampleRate: 44100, from: 4410, count: 17640,
                                          minHz: 20, maxHz: 400)
        let expected1 = Self.noteHz(index: 0) * pow(2, 6.0 / 12)
        #expect(abs(hz1 / expected1 - 1) < 0.02, "\(e.name) C1: \(hz1) vs \(expected1)")
    }

    @Test("a trigger with no note plays C2 (Review Focus 4)")
    func noNoteIsC2() {
        for (e, _) in Self.streamed {
            let p = Self.seeded(e)
            let x = StreamedFidelity.streamed(e, p)   // hz 0 = no note
            let ref = StreamedFidelity.reference(e, p, hz: 65.41)
            #expect(StreamedFidelity.relRMSdB(ref, x) <= -60, "\(e.name)")
        }
    }

    @Test("a pool trigger with no note equals a C2 trigger, gain included (ruling R3)")
    func poolNoNoteIsC2() {
        for (e, _) in Self.streamed {
            let none = Self.modulatedHit(e, params: e.defaultParams, slot: 0, offset: 0, note: -1)
            let c2 = Self.modulatedHit(e, params: e.defaultParams, slot: 0, offset: 0,
                                       note: Int32(StreamedEngines.fallbackNoteIndex))
            #expect(none == c2, "\(e.name)")
        }
    }
}

/// Tune helpers shared by every engine: the randomiser's Tune range and the
/// knob label. (The Tune knob and pitch checks of VOSIM, Pulsar and Scanned
/// live in `TuneTests` since they stream, B5.)
@Suite("Tune knob (randomise and label)")
struct SwiftTuneTests {
    @Test("randomise keeps Tune within -7...+7; mutate clamps to it")
    func randomiseAndMutate() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let out = SoundRandomiser.roll(.randomise, params: ["fm_tune": 0], ranges: ["fm_tune": -12...12],
                                           discrete: [:], using: &rng)
            #expect(SoundRandomiser.tuneRollRange.contains(out["fm_tune"]!))
            let m = SoundRandomiser.roll(.mutate, params: ["fm_tune": 11], ranges: ["fm_tune": -12...12],
                                         discrete: [:], using: &rng)
            #expect(SoundRandomiser.tuneRollRange.contains(m["fm_tune"]!))
        }
    }

    @Test("Tune knob reads signed semitones (ruling R10)")
    func tuneLabel() {
        #expect(TuneFormat.label(7) == "+7.0 st")
        #expect(TuneFormat.label(0) == "0.0 st")
        #expect(TuneFormat.label(-12) == "-12.0 st")
        #expect(TuneFormat.label(0.5) == "+0.5 st")
        #expect(TuneFormat.label(-0.04) == "0.0 st")   // no "-0.0"
        #expect(TuneFormat.label(3.46) == "+3.5 st")
        #expect(TuneFormat.isTuneKey("fm_tune") && TuneFormat.isTuneKey("ks_tune"))
        #expect(!TuneFormat.isTuneKey("fm_drive"))
    }
}
