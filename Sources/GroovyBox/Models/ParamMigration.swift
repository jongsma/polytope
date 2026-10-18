import Foundation

/// Converts synth params and LFO binding param keys saved before the Tune
/// knob and the KarplusStrong pitch-section rework (spec
/// docs/plans/2026-10-14-tune-and-karplus-design.md, Part 3). Pure and
/// idempotent; files are not rewritten on load. Also converts FREQ LFO
/// amounts from the old quadratic cutoff law to the exponential one.
enum ParamMigration {
    /// A FREQ LFO amount written for the old quadratic knob law (curve 2),
    /// converted for the exponential law so the binding still reaches the
    /// same Hz at `base + amount`. Clamped to -1...+1.
    /// The literal 20...20000 range is intentional: it is the historical FREQ
    /// range the old files were written against, independent of today's knob.
    static func convertFilterFreqAmount(_ amount: Double, base: Double) -> Double {
        let range = 20.0...20000.0
        let nOld = ParamCurve.normalise(base, range: range, curve: 2)
        let hz = ParamCurve.denormalise(nOld + amount, range: range, curve: 2)
        let nNew = ParamCurve.normalise(base, range: range, curve: ParamCurve.exponential)
        let reach = ParamCurve.normalise(hz, range: range, curve: ParamCurve.exponential)
        return min(1, max(-1, reach - nNew))
    }

    /// Converts every `.filterFreq` binding with its track's saved cutoff.
    static func convertFilterFreqBindings(_ bindings: [LFOBinding], cutoff: (Int) -> Double) -> [LFOBinding] {
        bindings.map { b in
            guard b.target.kind == .filterFreq else { return b }
            var out = b
            out.amount = convertFilterFreqAmount(b.amount, base: cutoff(b.target.trackIndex))
            return out
        }
    }

    /// Old pitch knob -> Tune key. The old Hz value was never heard (the
    /// step's note always overrode it), so it is dropped, not converted.
    static let renamedPitchKeys: [String: String] = [
        "wg_pitch": "wg_tune", "body_freq": "body_tune", "fm_pitch": "fm_tune",
        "pd_pitch": "pd_tune", "vo_pitch": "vo_tune", "pu_pitch": "pu_tune",
        "sc_pitch": "sc_tune", "note_hz": "ks_tune",
    ]

    /// Tune key per engine name.
    static let tuneKey: [String: String] = [
        "Waveguide": "wg_tune", "Modal": "body_tune", "FM2Op": "fm_tune", "FM4Op": "fm_tune",
        "PhaseDist": "pd_tune", "VOSIM": "vo_tune", "Pulsar": "pu_tune", "Scanned": "sc_tune",
        "KarplusStrong": "ks_tune",
    ]

    /// The old swoop started at note * (1 + 2^(b/12)); its interval in
    /// semitones, clamped to the new 0...24 range.
    static func bendSemitones(fromOld b: Double) -> Double {
        guard b.isFinite else { return 13 }
        return min(24, max(0, 12 * log2(1 + pow(2, b / 12))))
    }

    /// Old loop feedback as a 60 dB ring time at A2 (110 Hz), clamped to
    /// 0.05...8 s; feedback >= 1 never decayed, so it maps to the maximum.
    static func ringSeconds(fromFeedback g: Double) -> Double {
        guard g.isFinite, g > 0 else { return 4.0 }
        if g >= 1 { return 8 }
        return min(8, max(0.05, -3 / (110 * log10(g))))
    }

    static func migrate(engineName: String, params: [String: Double]) -> [String: Double] {
        guard let tune = tuneKey[engineName] else { return params }
        var out = params
        for (old, new) in renamedPitchKeys where new == tune { out.removeValue(forKey: old) }
        if out[tune] == nil { out[tune] = 0 }
        if engineName == "KarplusStrong" {
            if let b = out.removeValue(forKey: "pitch_bend"), out["ks_bend"] == nil {
                out["ks_bend"] = bendSemitones(fromOld: b)
            }
            if let g = out.removeValue(forKey: "ks_feedback"), out["ks_ring"] == nil {
                out["ks_ring"] = ringSeconds(fromFeedback: g)
            }
            if out["ks_bend"] == nil { out["ks_bend"] = 13 }
            if out["ks_ring"] == nil { out["ks_ring"] = 4.0 }
            if out["sub_octave"] == nil { out["sub_octave"] = 0 }
        }
        return out
    }

    /// Old LFO binding keys per engine: renamed only on the engine that
    /// owned them. `body_freq` is also a live slot on PitchSweepDrum and
    /// DualOscNoise, so a context-free rename would break those bindings.
    static let renamedBindingKeys: [String: [String: String]] = [
        "Waveguide": ["wg_pitch": "wg_tune"], "Modal": ["body_freq": "body_tune"],
        "FM2Op": ["fm_pitch": "fm_tune"], "FM4Op": ["fm_pitch": "fm_tune"],
        "PhaseDist": ["pd_pitch": "pd_tune"], "VOSIM": ["vo_pitch": "vo_tune"],
        "Pulsar": ["pu_pitch": "pu_tune"], "Scanned": ["sc_pitch": "sc_tune"],
        "KarplusStrong": ["note_hz": "ks_tune", "pitch_bend": "ks_bend", "ks_feedback": "ks_ring"],
    ]

    /// LFO binding param key after the rename for a track running
    /// `engineName` (unchanged when that engine never had the old key).
    static func bindingKey(_ key: String, engineName: String) -> String {
        renamedBindingKeys[engineName]?[key] ?? key
    }

    /// Rename every `.synth` binding's param for the engine its track runs
    /// in `pattern`. Run at preset/session restore, after the track engines
    /// are restored and before `resolveSynthSlots`.
    static func migrateBindings(_ bindings: [LFOBinding], in pattern: SequencerPattern) -> [LFOBinding] {
        bindings.map { b in
            guard b.target.kind == .synth, let key = b.target.param,
                  b.target.trackIndex >= 0, b.target.trackIndex < Const.tracks.count,
                  let idx = pattern.trackIndex(for: Const.tracks[b.target.trackIndex]) else { return b }
            let renamed = bindingKey(key, engineName: pattern.tracks[idx].engine.name)
            guard renamed != key else { return b }
            var out = b
            out.target.param = renamed
            return out
        }
    }
}
