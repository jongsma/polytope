import Foundation
import GroovyDSP

/// Bridges Swift synth engines to the GroovyDSP streaming voice pool:
/// note indices, the param-dict -> slot mapping, and calibrated track
/// setups. Everything except `noteIndex` / `resolveNoteIndex` runs off
/// the audio thread (setup building calibrates whole hits).
enum StreamedEngines {

    /// Seed 0 of track 0's noise bank (`bankSeed(track: 0, k: 0)`), the
    /// default `VoiceInit.seed` (DSPCore.h): the first hit on track 0 plays
    /// it, and the seeded Swift renders the fidelity tests compare against
    /// use it.
    static let calibrationSeed: UInt32 = 0x5EED

    /// Seed `k` (0..<GDSP_SEED_BANK) of `track`'s per-hit noise bank (A8):
    /// the pool plays it for the track's hits whose counter is k mod 4.
    static func bankSeed(track: Int, k: Int) -> UInt32 {
        gdsp_bank_seed(Int32(clamping: track), Int32(clamping: k))
    }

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
        if let table = slotTables[kind] { return table.keys }
        return tableKeys(kind)
    }

    /// Slot keys of `kind` read from the C++ table; nil for NONE or an
    /// engine without slots.
    private static func tableKeys(_ kind: Int32) -> [String]? {
        guard kind != Int32(GDSP_ENGINE_NONE) else { return nil }
        let count = gdsp_slot_count(kind)
        guard count > 0 else { return nil }
        return (0..<count).compactMap { slot in
            gdsp_slot_key(kind, slot).map { String(cString: $0) }
        }
    }

    /// One engine's slot keys and LFO-target keys, built once.
    private struct SlotTable: Sendable {
        let keys: [String]
        let targets: [String]
        let targetSet: Set<String>
    }

    /// Slot and target keys per registry engine id (A6), so knob views and
    /// menus do not rebuild them per call. Main / publisher threads only;
    /// never read on the audio thread.
    private static let slotTables: [Int32: SlotTable] = {
        var out: [Int32: SlotTable] = [:]
        for e in registry {
            guard let keys = tableKeys(e.kind) else { continue }
            let targets = keys.enumerated().filter { gdsp_slot_is_target(e.kind, Int32($0.offset)) != 0 }
                .map(\.element)
            out[e.kind] = SlotTable(keys: keys, targets: targets, targetSet: Set(targets))
        }
        return out
    }()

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
        let kind = engine.streamKind
        if let table = slotTables[kind] { return table.targets }
        guard let keys = tableKeys(kind) else { return nil }
        return keys.enumerated().filter { gdsp_slot_is_target(kind, Int32($0.offset)) != 0 }.map(\.element)
    }

    static func isTarget(_ key: String, engine: any SynthEngine) -> Bool {
        if let table = slotTables[engine.streamKind] { return table.targetSet.contains(key) }
        return targetKeys(for: engine)?.contains(key) ?? false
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

    /// Structural slots the C++ reads with `int(...)` at trigger, by engine
    /// name (A5). Their Double -> Float conversion must not round up to
    /// the next integer, so the voice counts what Swift's `Int(...)` does.
    static let truncatedSlotKeys: [String: Set<String>] = [
        "LayeredTransient": ["body_layers"],
        "Modal": ["body_modes"],
        "Scanned": ["sc_masses"],
    ]

    /// `Float(v)`, stepped one ulp toward zero when the conversion rounded
    /// up to an integer further from zero than `v` (3.9999999999 -> just
    /// below 4), so `int(f) == Int(v)`.
    static func truncatingFloat(_ v: Double) -> Float {
        let f = Float(v)
        guard f.isFinite, f == f.rounded(.towardZero), abs(Double(f)) > abs(v) else { return f }
        return f > 0 ? f.nextDown : f.nextUp
    }

    /// Pack a param dict into a `GDSPParams` for the engine's slots.
    static func gdspParams(engine: any SynthEngine, params: [String: Double]) -> GDSPParams {
        var out = GDSPParams()
        let keys = slotKeys(for: engine) ?? []
        let truncated = truncatedSlotKeys[engine.name] ?? []
        withUnsafeMutableBytes(of: &out.cont) { raw in
            let cont = raw.bindMemory(to: Float.self)
            for (slot, key) in keys.enumerated() where slot < cont.count {
                let v = value(key, engine: engine, params: params)
                cont[slot] = truncated.contains(key) ? truncatingFloat(v) : Float(v)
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


    /// Per-seed level scales of a setup (A8): `seedScale` and
    /// `seedScaleDrifted`, each `GDSP_SEED_BANK` long, seed 0 is 1.
    struct SeedScales: Equatable, Sendable {
        var base: [Float]
        var drifted: [Float]
    }

    /// Scanned's Noise exciter (`sc_shape`), the one shape that draws from
    /// the seed (`ScannedVoice::initShape`).
    static let scannedNoiseShape = 2

    /// Whether the publisher's phase 1 reuses the seed scales of the
    /// track's last fresh-scale setup (v0.9 known issues): Scanned only,
    /// the one engine whose phase 1 missed the 50 ms bar, and only with an
    /// exciter that does not draw from the seed. There every seed renders
    /// the same hit, so every scale is exactly 1 whatever the continuous
    /// knobs, and reuse is exact. The Noise exciter's scales move with the
    /// knobs by far more than the 0.5 dB bar (measured: sc_brightness up
    /// to 2.9 dB, sc_nonlin 21.6 dB across their ranges), so it always
    /// recalibrates. `CalibrationPriorityTests.staleScalesBounded` sweeps
    /// every shape this allows.
    static func reusesSeedScales(_ engine: any SynthEngine, params: [String: Double]) -> Bool {
        guard engine.streamKind == Int32(GDSP_ENGINE_SCANNED) else { return false }
        return Int(value("sc_shape", engine: engine, params: params).rounded(.down)) != scannedNoiseShape
    }

    /// Whether the publisher's phase 1 publishes coarse seed scales
    /// (2026-12-12 Scanned Noise latency): exactly the Scanned shapes that
    /// do not reuse (the Noise exciter). Phase 1 keeps the pre-saturation
    /// RMS ratio, the first guess of the scale step, and skips its
    /// refinement renders; phase 2 computes the exact scales. Each voice
    /// latches its scale at trigger, so the phase-2 publish changes no
    /// sounding hit, only the hits after it.
    static func coarsensSeedScales(_ engine: any SynthEngine, params: [String: Double]) -> Bool {
        engine.streamKind == Int32(GDSP_ENGINE_SCANNED) && !reusesSeedScales(engine, params: params)
    }

    /// The seed scales a setup carries.
    static func seedScales(of setup: GDSPTrackSetup) -> SeedScales {
        SeedScales(base: Array(floats(setup.seedScale)), drifted: Array(floats(setup.seedScaleDrifted)))
    }

    private static func floats<T>(_ tuple: T) -> [Float] {
        var t = tuple
        return withUnsafeBytes(of: &t) { Array($0.bindMemory(to: Float.self)) }
    }

    /// The seed scales `setup` would compute for these inputs, without the
    /// per-note gains and aux: only the reference-note stats render and the
    /// scale step. Equal to `seedScales(of: setup(...))`. `coarse`: the
    /// phase-1 coarse scales instead (no refinement).
    static func seedScales(engine: any SynthEngine, params: [String: Double], drift: Float,
                           trackName: String, coarse: Bool = false) -> SeedScales {
        let kind = engine.streamKind
        guard kind != Int32(GDSP_ENGINE_NONE) else { return seedScales(of: GDSPTrackSetup()) }
        let (base, drifted) = paramPair(engine: engine, params: params, drift: drift, trackName: trackName)
        let c = Calibration(kind: kind, trackName: trackName)
        func one(_ p: GDSPParams) -> [Float] {
            let r = c.refStats(p)
            return c.scales(p, gain: r.gain, rms0: r.rms0, refine: !coarse, stale: { false }) ?? []
        }
        let sc = one(base)
        let scd = drift > 0 ? one(drifted) : sc
        // Through a setup's tuples, so the lengths match `seedScales(of:)`.
        var s = GDSPTrackSetup()
        fill(&s.seedScale, sc)
        fill(&s.seedScaleDrifted, scd)
        return seedScales(of: s)
    }

    /// Base and (when `drift` > 0) timbre-drifted params of a track setup;
    /// the drifted copy equals the base at drift 0.
    private static func paramPair(engine: any SynthEngine, params: [String: Double], drift: Float,
                                  trackName: String) -> (base: GDSPParams, drifted: GDSPParams) {
        let base = gdspParams(engine: engine, params: params)
        guard drift > 0 else { return (base, base) }
        let drifted = TimbreDrift.driftedParams(
            params, ranges: engine.paramRanges,
            discrete: Set(engine.discreteParams.keys),
            drift: drift, seed: TimbreDrift.seed(for: trackName))
        return (base, gdspParams(engine: engine, params: drifted))
    }

    private static func fill<T>(_ tuple: inout T, _ values: [Float]) {
        withUnsafeMutableBytes(of: &tuple) { raw in
            let f = raw.bindMemory(to: Float.self)
            for i in 0..<min(f.count, values.count) { f[i] = values[i] }
        }
    }

    /// The constants and the calibration renders `setup` and
    /// `seedScales(engine:...)` share (off the audio thread).
    private struct Calibration {
        let kind: Int32
        let tonal: Bool
        let sr: Int32
        let bank: Int
        let seeds: [UInt32]
        /// The 21 note frequencies.
        let hz: [Float]
        let refIndex: Int
        /// Reference-note pitch: C2 on tonal engines, 0 on percussion.
        let ref: Float
        let hitFrames: Int

        init(kind: Int32, trackName: String) {
            self.kind = kind
            tonal = gdsp_engine_is_tonal(kind) != 0
            sr = Int32(Const.sampleRate)
            let track = Const.tracks.firstIndex(of: trackName) ?? 0
            bank = Int(GDSP_SEED_BANK)
            seeds = (0..<bank).map { StreamedEngines.bankSeed(track: track, k: $0) }
            var hz = [Float](repeating: 0, count: Int(GDSP_NOTE_COUNT))
            for (i, name) in Const.bassNoteNames.enumerated() where i < hz.count {
                hz[i] = Float(Const.bassNotes[name] ?? 65.41)
            }
            self.hz = hz
            refIndex = StreamedEngines.fallbackNoteIndex
            ref = tonal ? hz[refIndex] : 0
            hitFrames = tonal ? Const.sampleRate : Const.sampleRate / 2
        }

        /// Seed 0's reference-note calibration: the gain (1 / peak, as
        /// gdsp_calibrate_seeded) and the pre-saturation RMS.
        func refStats(_ p: GDSPParams) -> (gain: Float, rms0: Float) {
            var q = p
            var peak: Float = 0, rms0: Float = 0
            _ = gdsp_calibrate_stats(kind, &q, ref, sr, seeds[0], &peak, &rms0)
            return (peak > 0.0001 ? 1 / peak : 1, rms0)
        }

        /// RMS of the whole hit as the pool plays it (after saturation) at
        /// the reference note with `gain`.
        func outputRMS(_ p: GDSPParams, gain: Float, seed: UInt32) -> Double {
            var q = p
            var buf = [Float](repeating: 0, count: hitFrames)
            _ = gdsp_render_hit(kind, &q, ref, gain, seed, sr, &buf, Int32(hitFrames))
            var sum = 0.0
            for x in buf { sum += Double(x) * Double(x) }
            return (sum / Double(hitFrames)).squareRoot()
        }

        /// Seed k's level scale (A8): the factor on the calibrated gain that
        /// gives seed k the output RMS of seed 0 at the reference note
        /// (C2 on tonal engines). The first guess is the pre-saturation
        /// RMS ratio (`gdsp_calibrate_stats`); the saturation moves the
        /// output a little off it (up to 0.55 dB on Waveguide), so one
        /// multiplicative step and a secant step in log space refine it
        /// when the guess misses by more than 0.05 dB. 1 for seed 0, for a
        /// seed with the same pre-saturation RMS (an engine without noise)
        /// and whenever a level is not positive. Asks `stale` before every
        /// seed k >= 1 in both passes (the stats and the refinement) and
        /// returns nil as soon as it fires. `refine` false (phase-1 coarse
        /// scales) keeps the first guess and skips the refinement pass.
        func scales(_ p: GDSPParams, gain g0: Float, rms0: Float, refine: Bool = true,
                    stale: () -> Bool) -> [Float]? {
            var q = p
            var pre: [Float] = [rms0]
            for k in 1..<bank {
                if stale() { return nil }
                var peak: Float = 0, r: Float = 0
                _ = gdsp_calibrate_stats(kind, &q, ref, sr, seeds[k], &peak, &r)
                pre.append(r)
            }
            guard pre[0] > 0, pre[0].isFinite, g0 > 0, g0.isFinite else { return [Float](repeating: 1, count: bank) }
            if !refine {
                return [1] + (1..<bank).map { k in
                    pre[k] > 0 && pre[k].isFinite && pre[k] != pre[0] ? pre[0] / pre[k] : 1
                }
            }
            var target: Double?
            var out: [Float] = [1]
            for k in 1..<bank {
                if stale() { return nil }
                out.append(refined(k, p, g0: g0, pre: pre, target: &target))
            }
            return out
        }

        /// One seed's scale of `scales`' refinement pass.
        private func refined(_ k: Int, _ p: GDSPParams, g0: Float, pre: [Float], target: inout Double?) -> Float {
            guard pre[k] > 0, pre[k].isFinite, pre[k] != pre[0] else { return 1 }
            let sa = pre[0] / pre[k]
            if target == nil { target = outputRMS(p, gain: g0, seed: seeds[0]) }
            guard let t = target, t > 0 else { return sa }
            let oa = outputRMS(p, gain: g0 * sa, seed: seeds[k])
            guard oa > 0, abs(20 * log10(oa / t)) > 0.05 else { return sa }
            let sb = sa * Float(t / oa)
            let ob = outputRMS(p, gain: g0 * sb, seed: seeds[k])
            guard ob > 0, sb.isFinite, sb > 0 else { return sa }
            let la = log(Double(sa)), lb = log(Double(sb))
            let ya = log(oa / t), yb = log(ob / t)
            guard abs(yb - ya) > 1e-12 else { return sb }
            let sc = Float(exp(lb - yb * (lb - la) / (yb - ya)))
            return sc.isFinite && sc > 0 ? sc : sb
        }
    }

    /// Build a calibrated track setup: base params, per-note frequencies
    /// and calibration gains for all 21 notes, plus the timbre-drifted
    /// stem-B params and gains when `drift` > 0 (else copies of the base).
    /// Per-hit noise (A8): the gains are calibrated with seed 0 of the
    /// track's bank (track = `trackName`'s index in `Const.tracks`, else
    /// 0); each bank seed gets its own aux and a level scale, the RMS of
    /// seed 0 over the RMS of seed k of the unity-gain pre-saturation hit
    /// at the reference note (C2 on tonal engines). Off the audio thread
    /// only: each calibration renders a whole hit.
    ///
    /// `notes` (A9, tonal engines only): calibrate just these note indices
    /// (plus the reference note, which the seed scales need); every other
    /// note copies the gain of the nearest calibrated note, the lower one
    /// on a tie. nil calibrates all 21. The publisher's phase 1 uses it so
    /// the playing notes sound the new knob value before the full pass.
    static func setup(engine: any SynthEngine, params: [String: Double],
                      drift: Float, trackName: String, notes: Set<Int>? = nil) -> GDSPTrackSetup {
        setup(engine: engine, params: params, drift: drift, trackName: trackName,
              notes: notes, isStale: nil) ?? GDSPTrackSetup()
    }

    /// `setup`, abandoned (nil) as soon as `isStale` returns true; it is
    /// asked before each calibration render group and before every seed of
    /// the seed-scale step, so a superseded knob value stops within a few
    /// hit renders. Never nil when `isStale` is nil.
    ///
    /// `reuseScales` (v0.9 known issues, phase 1 only): with `notes`
    /// non-nil, skip the seed-scale step and carry these scales (the
    /// track's last fresh-scale setup's, from the publisher's cache), so
    /// phase 1 renders only the reference note and the playing notes. With
    /// `notes == nil` (`publishAll`, phase 2) it is ignored: the final
    /// setup always has fresh scales. Ignored too when an array is not
    /// `GDSP_SEED_BANK` long.
    ///
    /// `coarseScales` (phase 1 only, `coarsensSeedScales`): with `notes`
    /// non-nil and no usable `reuseScales`, the seed scales are the
    /// pre-saturation RMS ratio without the refinement renders. Ignored
    /// with `notes == nil`: the final setup always has exact scales. With
    /// drift a coarse setup computes its base and drifted halves on two
    /// threads, so `isStale` must then be safe to call concurrently (the
    /// publisher's is a lock-guarded read).
    static func setup(engine: any SynthEngine, params: [String: Double],
                      drift: Float, trackName: String, notes: Set<Int>?,
                      isStale: (() -> Bool)?, reuseScales: SeedScales? = nil,
                      coarseScales: Bool = false) -> GDSPTrackSetup? {
        func stale() -> Bool { isStale?() ?? false }
        var s = GDSPTrackSetup()
        let kind = engine.streamKind
        s.engine = kind
        guard kind != Int32(GDSP_ENGINE_NONE) else { return s }

        (s.base, s.drifted) = paramPair(engine: engine, params: params, drift: drift, trackName: trackName)
        let c = Calibration(kind: kind, trackName: trackName)
        let hz = c.hz, bank = c.bank, seeds = c.seeds, refIndex = c.refIndex, tonal = c.tonal, sr = c.sr
        withUnsafeMutableBytes(of: &s.noteHz) { raw in
            let f = raw.bindMemory(to: Float.self)
            for i in 0..<min(f.count, hz.count) { f[i] = hz[i] }
        }
        let reuse = notes == nil ? nil : reuseScales.flatMap {
            $0.base.count == bank && $0.drifted.count == bank ? $0 : nil
        }
        let refine = !(coarseScales && notes != nil && reuse == nil)

        /// Tonal: one calibration per note. Percussion: one calibration
        /// for every note slot (spec "Calibration by kind"). The reference
        /// note's calibration (C2; percussion: the only one) also yields
        /// seed 0's pre-saturation RMS for the seed scales, so that hit is
        /// rendered once: the gain is gdsp_calibrate_seeded's 1 / peak.
        /// nil when `isStale` fired between note calibrations.
        func gains(_ p: GDSPParams) -> (gains: [Float], rms0: Float)? {
            var q = p
            let (refGain, rms0) = c.refStats(p)
            if !tonal { return ([Float](repeating: refGain, count: hz.count), rms0) }
            var g = [Float](repeating: 0, count: hz.count)
            var done = [Bool](repeating: false, count: hz.count)
            g[refIndex] = refGain
            done[refIndex] = true
            for i in hz.indices where i != refIndex && (notes?.contains(i) ?? true) {
                if stale() { return nil }
                g[i] = gdsp_calibrate_seeded(kind, &q, hz[i], sr, seeds[0])
                done[i] = true
            }
            // Phase 1 (A9): an uncalibrated note takes the nearest
            // calibrated note's gain, the lower one on a tie.
            if notes != nil {
                let calibrated = hz.indices.filter { done[$0] }
                for i in hz.indices where !done[i] {
                    var best = calibrated[0]
                    for c in calibrated where abs(c - i) < abs(best - i) { best = c }
                    g[i] = g[best]
                }
            }
            return (g, rms0)
        }
        func aux(_ p: GDSPParams, _ seed: UInt32) -> [Float] {
            var q = p
            var a = [Float](repeating: 1, count: Int(GDSP_AUX_SLOTS))
            _ = gdsp_prepare(kind, &q, seed, sr, &a)
            return a
        }
        if !refine && drift > 0 {
            // Coarse phase 1 with drift: the base and drifted halves are
            // independent (caller-owned state in every C call), so they
            // run on two threads. Same values as the serial path.
            func half(_ p: GDSPParams) -> (gains: [Float], aux: [[Float]], scales: [Float])? {
                guard !stale(), let r = gains(p) else { return nil }
                let a = (0..<bank).map { aux(p, seeds[$0]) }
                guard !stale(), let sc = c.scales(p, gain: r.gains[refIndex], rms0: r.rms0, refine: false,
                                                  stale: stale) else { return nil }
                return (r.gains, a, sc)
            }
            let halves = UnsafeMutableBufferPointer<(gains: [Float], aux: [[Float]], scales: [Float])?>
                .allocate(capacity: 2)
            halves.initialize(repeating: nil)
            defer {
                _ = halves.deinitialize()
                halves.deallocate()
            }
            let pair = [s.base, s.drifted]
            // Each iteration writes only its own slot; `isStale` is the
            // publisher's lock-guarded check (safe from two threads).
            nonisolated(unsafe) let run = half, out = halves
            DispatchQueue.concurrentPerform(iterations: 2) { out[$0] = run(pair[$0]) }
            guard !stale(), let hb = halves[0], let hd = halves[1] else { return nil }
            fill(&s.gain, hb.gains)
            fill(&s.gainDrifted, hd.gains)
            fill(&s.aux, hb.aux[0])
            fill(&s.auxDrifted, hd.aux[0])
            fill(&s.auxSeeds, hb.aux[1...].flatMap { $0 })
            fill(&s.auxSeedsDrifted, hd.aux[1...].flatMap { $0 })
            fill(&s.seedScale, hb.scales)
            fill(&s.seedScaleDrifted, hd.scales)
            return s
        }
        guard !stale(), let base = gains(s.base) else { return nil }
        let g = base.gains
        let a = (0..<bank).map { aux(s.base, seeds[$0]) }
        guard !stale() else { return nil }
        let sc: [Float]
        if let reuse { sc = reuse.base } else {
            guard let fresh = c.scales(s.base, gain: g[refIndex], rms0: base.rms0, refine: refine,
                                       stale: stale) else { return nil }
            sc = fresh
        }
        guard !stale() else { return nil }
        var driftedGains = base
        if drift > 0 {
            guard let d = gains(s.drifted) else { return nil }
            driftedGains = d
        }
        let gd = driftedGains.gains
        let ad = drift > 0 ? (0..<bank).map { aux(s.drifted, seeds[$0]) } : a
        guard !stale() else { return nil }
        var scd = sc
        if drift > 0 {
            if let reuse { scd = reuse.drifted } else {
                guard let fresh = c.scales(s.drifted, gain: gd[refIndex], rms0: driftedGains.rms0,
                                           refine: refine, stale: stale) else { return nil }
                scd = fresh
            }
        }
        fill(&s.gain, g)
        fill(&s.gainDrifted, gd)
        fill(&s.aux, a[0])
        fill(&s.auxDrifted, ad[0])
        fill(&s.auxSeeds, a[1...].flatMap { $0 })
        fill(&s.auxSeedsDrifted, ad[1...].flatMap { $0 })
        fill(&s.seedScale, sc)
        fill(&s.seedScaleDrifted, scd)
        return s
    }
}
