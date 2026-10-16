import Foundation
import GroovyDSP

/// Bridges Swift synth engines to the GroovyDSP streaming voice pool:
/// note indices, the param-dict -> slot mapping, and calibrated track
/// setups. Everything except `noteIndex` / `resolveNoteIndex` runs off
/// the audio thread (setup building calibrates whole hits).
enum StreamedEngines {

    /// Seed of every streamed trigger and every calibration / prepare.
    /// Equal to the C++ `kTriggerSeed` (VoicePool.cpp) and the default
    /// `VoiceInit.seed` (DSPCore.h); the seeded Swift renders the fidelity
    /// tests compare against use the same value.
    static let calibrationSeed: UInt32 = 0x5EED

    /// Note name -> index into `GDSPTrackSetup.noteHz` / `gain`
    /// (`Const.bassNoteNames` order). Read by the render callback for
    /// tonal steps (ruling 4); warmed in `SequencerEngine.initBridge` so
    /// the lazy global init never runs on the audio thread.
    static let noteIndex: [String: Int] = {
        var map: [String: Int] = [:]
        for (i, name) in Const.bassNoteNames.enumerated() { map[name] = i }
        return map
    }()

    /// Index of C2 in `Const.bassNoteNames`, the fallback for a note
    /// missing from the table. A computed constant, not a lazy global, so
    /// the audio thread never runs a `swift_once` initialiser; a test pins
    /// it to `noteIndex["C2"]`.
    static var fallbackNoteIndex: Int { 7 }

    /// The note index for `note`, or C2 when the name is not in the note
    /// table (a corrupt preset). Never out of range. Audio-thread safe once
    /// `noteIndex` is warm.
    static func resolveNoteIndex(_ note: String) -> Int {
        noteIndex[note] ?? fallbackNoteIndex
    }

    /// The engine's continuous params in GroovyDSP slot order, or nil when
    /// the engine is not streamed.
    static func slotKeys(for engine: any SynthEngine) -> [String]? {
        let kind = engine.streamKind
        guard kind != Int32(GDSP_ENGINE_NONE) else { return nil }
        let count = gdsp_slot_count(kind)
        guard count > 0 else { return nil }
        return (0..<count).compactMap { slot in
            gdsp_slot_key(kind, slot).map { String(cString: $0) }
        }
    }

    /// The synth slot a `.synth` LFO target resolves to in `pattern`: the
    /// index of its `param` in the bound track's engine slot order, or -1
    /// when the track is unknown, its engine is not streamed or lacks the
    /// key. Shared by the live engine (`resolveSynthSlots`) and export.
    static func synthSlot(for target: LFOTarget, in pattern: SequencerPattern) -> Int {
        synthResolution(for: target, in: pattern).slot
    }

    /// The slot (as `synthSlot`) and the GroovyDSP engine id it indexes
    /// into; (-1, NONE) when it does not resolve. The engine id tags the
    /// track's offset row for the voice pool (B2 ruling J).
    static func synthResolution(for target: LFOTarget,
                                in pattern: SequencerPattern) -> (slot: Int, engine: Int32) {
        let none = (slot: -1, engine: Int32(GDSP_ENGINE_NONE))
        guard target.kind == .synth, let key = target.param,
              target.trackIndex >= 0, target.trackIndex < Const.tracks.count,
              let idx = pattern.trackIndex(for: Const.tracks[target.trackIndex]),
              let keys = slotKeys(for: pattern.tracks[idx].engine),
              let slot = keys.firstIndex(of: key),
              slot < ModOffsetTable.synthSlotCount,
              gdsp_slot_is_target(pattern.tracks[idx].engine.streamKind, Int32(slot)) != 0 else { return none }
        return (slot, pattern.tracks[idx].engine.streamKind)
    }

    /// Resolve `target`'s `synthSlot` and `synthEngine` against `pattern`
    /// (`synthResolution`). Returns true when either changed.
    @discardableResult
    static func resolve(_ target: inout LFOTarget, in pattern: SequencerPattern) -> Bool {
        let r = synthResolution(for: target, in: pattern)
        guard r.slot != target.synthSlot || r.engine != target.synthEngine else { return false }
        target.synthSlot = r.slot
        target.synthEngine = r.engine
        return true
    }

    /// Knob / menu title for a param key: the part after the stage prefix,
    /// underscores as spaces, upper case ("wg_excite_time" -> "EXCITE TIME").
    static func displayTitle(for key: String) -> String {
        if let idx = key.firstIndex(of: "_") {
            let suffix = key[key.index(after: idx)...]
            return suffix.replacingOccurrences(of: "_", with: " ").uppercased()
        }
        return key.uppercased()
    }

    /// Full title for a param key, prefix kept ("smack_level" -> "SMACK LEVEL").
    /// Used where no group heading disambiguates (LFO target menu and row).
    static func fullTitle(for key: String) -> String {
        key.replacingOccurrences(of: "_", with: " ").uppercased()
    }

    /// A streamed engine: Swift name, C++ id, discrete params in
    /// `GDSPParams.disc` order. `SynthEngine.streamKind` constants must
    /// match (pinned by a test; plan ruling 5).
    struct Entry: Sendable {
        let name: String
        let kind: Int32
        let discreteKeys: [String]
    }

    static let registry: [Entry] = [
        Entry(name: "Waveguide", kind: Int32(GDSP_ENGINE_WAVEGUIDE), discreteKeys: ["wg_excite"]),
        Entry(name: "PitchSweepDrum", kind: Int32(GDSP_ENGINE_PITCHSWEEP), discreteKeys: []),
        Entry(name: "DualOscNoise", kind: Int32(GDSP_ENGINE_DUALOSC), discreteKeys: []),
        Entry(name: "MetallicPartials", kind: Int32(GDSP_ENGINE_METALLIC), discreteKeys: ["tone_partials"]),
        Entry(name: "LayeredTransient", kind: Int32(GDSP_ENGINE_LAYERED), discreteKeys: []),
        Entry(name: "KarplusStrong", kind: Int32(GDSP_ENGINE_KARPLUS), discreteKeys: ["sub_octave"]),
        Entry(name: "Modal", kind: Int32(GDSP_ENGINE_MODAL), discreteKeys: []),
        Entry(name: "FM2Op", kind: Int32(GDSP_ENGINE_FM2), discreteKeys: ["fm_algo", "op1_wave", "op2_wave"]),
        Entry(name: "FM4Op", kind: Int32(GDSP_ENGINE_FM4), discreteKeys: ["fm_algo", "op1_wave", "op2_wave", "op3_wave", "op4_wave"]),
        Entry(name: "PhaseDist", kind: Int32(GDSP_ENGINE_PHASEDIST), discreteKeys: ["pd_wave1", "pd_wave2"]),
        Entry(name: "VOSIM", kind: Int32(GDSP_ENGINE_VOSIM), discreteKeys: []),
        Entry(name: "Pulsar", kind: Int32(GDSP_ENGINE_PULSAR), discreteKeys: ["pu_shape"]),
        Entry(name: "Stochastic", kind: Int32(GDSP_ENGINE_STOCHASTIC), discreteKeys: ["st_dist", "st_interp"]),
        Entry(name: "Scanned", kind: Int32(GDSP_ENGINE_SCANNED), discreteKeys: ["sc_shape"]),
        Entry(name: "QuindarTone", kind: Int32(GDSP_ENGINE_QUINDAR), discreteKeys: []),
    ]

    static func entry(kind: Int32) -> Entry? { registry.first { $0.kind == kind } }

    /// Slot keys that may take an LFO: `slotKeys` minus structural slots.
    static func targetKeys(for engine: any SynthEngine) -> [String]? {
        guard let keys = slotKeys(for: engine) else { return nil }
        let kind = engine.streamKind
        return keys.enumerated().filter { gdsp_slot_is_target(kind, Int32($0.offset)) != 0 }.map(\.element)
    }

    static func isTarget(_ key: String, engine: any SynthEngine) -> Bool {
        targetKeys(for: engine)?.contains(key) ?? false
    }

    /// Discrete params in `GDSPParams.disc` order.
    private static func discreteKeys(for kind: Int32) -> [String] {
        entry(kind: kind)?.discreteKeys ?? []
    }

    /// Clamped, finite value for `key`: the user value, else the engine
    /// default, else the range's lower bound. Hostile preset values must
    /// not reach the C++ core unchecked.
    private static func value(_ key: String, engine: any SynthEngine,
                              params: [String: Double]) -> Double {
        let range = engine.paramRanges[key]
        var v = params[key] ?? engine.defaultParams[key] ?? range?.lowerBound ?? 0
        if !v.isFinite { v = engine.defaultParams[key] ?? range?.lowerBound ?? 0 }
        if let range { v = min(max(v, range.lowerBound), range.upperBound) }
        return v
    }

    /// Pack a param dict into a `GDSPParams` for the engine's slots.
    static func gdspParams(engine: any SynthEngine, params: [String: Double]) -> GDSPParams {
        var out = GDSPParams()
        let keys = slotKeys(for: engine) ?? []
        withUnsafeMutableBytes(of: &out.cont) { raw in
            let cont = raw.bindMemory(to: Float.self)
            for (slot, key) in keys.enumerated() where slot < cont.count {
                cont[slot] = Float(value(key, engine: engine, params: params))
            }
        }
        let disc = discreteKeys(for: engine.streamKind)
        withUnsafeMutableBytes(of: &out.disc) { raw in
            let d = raw.bindMemory(to: Int32.self)
            for (slot, key) in disc.enumerated() where slot < d.count {
                d[slot] = Int32(value(key, engine: engine, params: params).rounded(.down))
            }
        }
        return out
    }

    /// Build a calibrated track setup: base params, per-note frequencies
    /// and calibration gains for all 21 notes, plus the timbre-drifted
    /// stem-B params and gains when `drift` > 0 (else copies of the base).
    /// Off the audio thread only: each calibration renders a whole hit.
    static func setup(engine: any SynthEngine, params: [String: Double],
                      drift: Float, trackName: String) -> GDSPTrackSetup {
        var s = GDSPTrackSetup()
        let kind = engine.streamKind
        s.engine = kind
        guard kind != Int32(GDSP_ENGINE_NONE) else { return s }

        s.base = gdspParams(engine: engine, params: params)
        if drift > 0 {
            let drifted = TimbreDrift.driftedParams(
                params, ranges: engine.paramRanges,
                discrete: Set(engine.discreteParams.keys),
                drift: drift, seed: TimbreDrift.seed(for: trackName))
            s.drifted = gdspParams(engine: engine, params: drifted)
        } else {
            s.drifted = s.base
        }

        var hz = [Float](repeating: 0, count: Int(GDSP_NOTE_COUNT))
        for (i, name) in Const.bassNoteNames.enumerated() where i < hz.count {
            hz[i] = Float(Const.bassNotes[name] ?? 65.41)
        }
        withUnsafeMutableBytes(of: &s.noteHz) { raw in
            let f = raw.bindMemory(to: Float.self)
            for i in 0..<min(f.count, hz.count) { f[i] = hz[i] }
        }

        let tonal = gdsp_engine_is_tonal(kind) != 0
        let sr = Int32(Const.sampleRate)
        /// Tonal: one calibration per note. Percussion: one calibration
        /// for every note slot (spec "Calibration by kind").
        func gains(_ p: GDSPParams) -> [Float] {
            var q = p
            if tonal { return hz.map { gdsp_calibrate(kind, &q, $0, sr) } }
            return [Float](repeating: gdsp_calibrate(kind, &q, 0, sr), count: hz.count)
        }
        func aux(_ p: GDSPParams) -> [Float] {
            var q = p
            var a = [Float](repeating: 1, count: Int(GDSP_AUX_SLOTS))
            _ = gdsp_prepare(kind, &q, calibrationSeed, sr, &a)
            return a
        }
        let g = gains(s.base)
        let a = aux(s.base)
        let gd = drift > 0 ? gains(s.drifted) : g
        let ad = drift > 0 ? aux(s.drifted) : a
        func fill<T>(_ tuple: inout T, _ values: [Float]) {
            withUnsafeMutableBytes(of: &tuple) { raw in
                let f = raw.bindMemory(to: Float.self)
                for i in 0..<min(f.count, values.count) { f[i] = values[i] }
            }
        }
        fill(&s.gain, g)
        fill(&s.gainDrifted, gd)
        fill(&s.aux, a)
        fill(&s.auxDrifted, ad)
        return s
    }
}
