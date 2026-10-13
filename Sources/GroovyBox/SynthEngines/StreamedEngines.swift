import Foundation
import GroovyDSP

/// Bridges Swift synth engines to the GroovyDSP streaming voice pool:
/// note indices, the param-dict -> slot mapping, and calibrated track
/// setups. Everything except `noteIndex` / `resolveNoteIndex` runs off
/// the audio thread (setup building calibrates whole hits).
enum StreamedEngines {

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
        guard target.kind == .synth, let key = target.param,
              target.trackIndex >= 0, target.trackIndex < Const.tracks.count,
              let idx = pattern.trackIndex(for: Const.tracks[target.trackIndex]),
              let keys = slotKeys(for: pattern.tracks[idx].engine),
              let slot = keys.firstIndex(of: key),
              slot < ModOffsetTable.synthSlotCount else { return -1 }
        return slot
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

    /// Discrete params in `GDSPParams.disc` order.
    private static func discreteKeys(for kind: Int32) -> [String] {
        kind == Int32(GDSP_ENGINE_WAVEGUIDE) ? ["wg_excite"] : []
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

        var base = s.base
        withUnsafeMutableBytes(of: &s.gain) { raw in
            let g = raw.bindMemory(to: Float.self)
            for i in 0..<min(g.count, hz.count) {
                g[i] = gdsp_calibrate(kind, &base, hz[i], Int32(Const.sampleRate))
            }
        }
        if drift > 0 {
            var drifted = s.drifted
            withUnsafeMutableBytes(of: &s.gainDrifted) { raw in
                let g = raw.bindMemory(to: Float.self)
                for i in 0..<min(g.count, hz.count) {
                    g[i] = gdsp_calibrate(kind, &drifted, hz[i], Int32(Const.sampleRate))
                }
            }
        } else {
            s.gainDrifted = s.gain
        }
        return s
    }
}
