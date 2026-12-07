import Foundation
import os

/// Codable serialization of an LFO's user-facing state. Audio-only
/// fields (`phase`, `sampleHoldValue`) are not persisted -- they're
/// transient runtime state.
struct LFOPersistedConfig: Codable, Sendable {
    var enabled: Bool
    var rateHz: Double
    var shape: LFOShape
    var bindings: [LFOBinding]
    /// Slice-C additions. Optional + decodeIfPresent keeps pre-slice-C
    /// presets loadable; `applyLFOs` falls back to slice-A defaults
    /// (`.free`, `.quarter`, `0`) when these are absent.
    var rateMode: LFORateMode?
    var division: LFODivision?
    var phaseOffset: Double?
    var polarity: LFOPolarity?
}

extension LFOPersistedConfig {
    /// Fresh-launch LFO configs, each built from a new `LFO()`.
    static func defaults(count: Int = 4) -> [LFOPersistedConfig] {
        (0..<count).map { _ in
            let lfo = LFO()
            return LFOPersistedConfig(
                enabled: lfo.enabled, rateHz: lfo.rateHz, shape: lfo.shape,
                bindings: lfo.bindings, rateMode: lfo.rateMode,
                division: lfo.division, phaseOffset: lfo.phaseOffset,
                polarity: lfo.polarity)
        }
    }

    /// Forgiving decode: a binding whose target this build does not know
    /// (a file saved by a newer build) is dropped and logged; the rest of
    /// the LFO and the preset still load. Encoding stays synthesized.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        rateHz = try c.decode(Double.self, forKey: .rateHz)
        shape = try c.decode(LFOShape.self, forKey: .shape)
        let lossy = try c.decodeIfPresent([LossyBinding].self, forKey: .bindings) ?? []
        bindings = lossy.compactMap(\.value)
        let dropped = lossy.count - bindings.count
        if dropped > 0 {
            Self.log.notice("Dropped \(dropped) LFO binding(s) with unknown targets")
        }
        rateMode = try c.decodeIfPresent(LFORateMode.self, forKey: .rateMode)
        division = try c.decodeIfPresent(LFODivision.self, forKey: .division)
        phaseOffset = try c.decodeIfPresent(Double.self, forKey: .phaseOffset)
        polarity = try c.decodeIfPresent(LFOPolarity.self, forKey: .polarity)
    }

    private static let log = Logger(subsystem: "com.tonefreak.groovybox", category: "Presets")
}

/// Decodes one binding array element, swallowing its error so the unkeyed
/// container still advances past a bad element (LFO and envelope bindings).
fileprivate struct LossyBinding: Decodable {
    let value: LFOBinding?
    init(from decoder: Decoder) throws {
        value = try? LFOBinding(from: decoder)
    }
}

/// Decodes one selected-hit element, swallowing its error (as `LossyBinding`).
fileprivate struct LossyHit: Decodable {
    let value: EnvelopeHit?
    init(from decoder: Decoder) throws {
        value = try? EnvelopeHit(from: decoder)
    }
}

/// Codable serialization of a `TriggerEnvelope`. Tolerant decode: a
/// missing field takes the default of a new envelope, and a binding whose
/// target this build does not know is dropped (as for LFOs).
struct EnvelopePersistedConfig: Codable, Sendable, Equatable {
    var trigger: Int?
    var attackMs: Double
    var decayMs: Double
    var sustain: Double
    var releaseMs: Double
    var gateSteps: Int
    var curve: Double
    var bindings: [LFOBinding]
    /// True when the envelope fires on its selected hits (batch feedback 2);
    /// nil otherwise, so older files and envelopes without it encode as
    /// before. An older build reads such an envelope as None.
    var triggerHits: Bool?
    /// The stored hit selection, sorted by track then step; nil when empty.
    var hits: [EnvelopeHit]?

    init(trigger: Int?, attackMs: Double, decayMs: Double, sustain: Double, releaseMs: Double,
         gateSteps: Int, curve: Double, bindings: [LFOBinding],
         triggerHits: Bool? = nil, hits: [EnvelopeHit]? = nil) {
        self.trigger = trigger
        self.attackMs = attackMs
        self.decayMs = decayMs
        self.sustain = sustain
        self.releaseMs = releaseMs
        self.gateSteps = gateSteps
        self.curve = curve
        self.bindings = bindings
        self.triggerHits = triggerHits
        self.hits = hits
    }

    /// Four envelopes as a new `TriggerEnvelope()` holds them (all off).
    static func defaults(count: Int = 4) -> [EnvelopePersistedConfig] {
        (0..<count).map { _ in TriggerEnvelope().persisted }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TriggerEnvelope().persisted
        trigger = try c.decodeIfPresent(Int.self, forKey: .trigger)
        attackMs = try c.decodeIfPresent(Double.self, forKey: .attackMs) ?? d.attackMs
        decayMs = try c.decodeIfPresent(Double.self, forKey: .decayMs) ?? d.decayMs
        sustain = try c.decodeIfPresent(Double.self, forKey: .sustain) ?? d.sustain
        releaseMs = try c.decodeIfPresent(Double.self, forKey: .releaseMs) ?? d.releaseMs
        gateSteps = try c.decodeIfPresent(Int.self, forKey: .gateSteps) ?? d.gateSteps
        curve = try c.decodeIfPresent(Double.self, forKey: .curve) ?? d.curve
        let lossy = try c.decodeIfPresent([LossyBinding].self, forKey: .bindings) ?? []
        bindings = lossy.compactMap(\.value)
        triggerHits = try? c.decodeIfPresent(Bool.self, forKey: .triggerHits)
        // Element by element: one bad entry drops only itself.
        hits = (try? c.decodeIfPresent([LossyHit].self, forKey: .hits))?.compactMap(\.value)
        let dropped = lossy.count - bindings.count
        if dropped > 0 {
            Self.log.notice("Dropped \(dropped) envelope binding(s) with unknown targets")
        }
    }

    private static let log = Logger(subsystem: "com.tonefreak.groovybox", category: "Presets")
}

struct GroovyPreset: Codable {
    var version: Int = 1
    var bpm: Double
    var groove: String
    var stepCount: Int
    /// Legacy top-level bass notes -- still decoded for backward compat
    /// with pre-2026-04-26 presets, but new presets store per-track notes
    /// inside each `TrackPreset.notes`.
    var bassNotes: [String]?
    var tracks: [TrackPreset]
    /// Persisted modulation LFO state. `nil` for pre-slice-B presets;
    /// loading them leaves the engine's default empty LFO bank in place.
    var lfos: [LFOPersistedConfig]?
    /// The four trigger envelopes. nil in files written before 2026-11-04;
    /// such a file loads with every envelope off (unlike `lfos`, nil does
    /// not keep the previous pattern's envelopes).
    var envelopes: [EnvelopePersistedConfig]? = nil
    /// Pattern name shown in the window title. `nil` in files written
    /// before 2026-10-12 and for unsaved patterns.
    var name: String? = nil
    /// Optional artist credit, kept when the file is shared. nil in files
    /// written before 2026-11-04 and when no artist was given.
    var artist: String? = nil
    /// FREQ knob law the file's LFO amounts were written for: nil = the
    /// old quadratic law (files before 2026-10-17), 2 = exponential. Old
    /// files' FREQ bindings are converted once on load (`applyLFOs`).
    var filterCurve: Int? = nil

    /// Master filter / crush / stutter. nil in files before 2026-10-17 (master loads all off).
    var masterFX: TrackFXUIState? = nil

    /// Master-bus dynamics and analog stages. nil in files before
    /// 2026-10-28; such a file loads the default master bus.
    var masterBus: MasterBusPreset? = nil

    /// The pattern bank (R7): all `Const.patternCount` patterns' rhythm,
    /// bank order. nil in files before multiple patterns; such a file opens
    /// as pattern 1 (`tracks`) with 15 empty patterns (R9). `tracks` keeps
    /// pattern 1's rhythm with the kit, so an older build opens pattern 1;
    /// `patterns[0]` repeats it and a load reads pattern 1 from `tracks`.
    var patterns: [PatternPreset]? = nil
    /// The pattern shown when the file opens (0-based); nil = pattern 1.
    var selectedPattern: Int? = nil
    /// The song (S10). nil in files before song mode (and when the song is
    /// empty with LOOP off): such a file opens with an empty song.
    var song: SongPreset? = nil
    /// True when the file was saved in SONG mode; nil = PATTERN mode.
    /// Like `selectedPattern` it is not part of the unsaved-changes check.
    var songMode: Bool? = nil
}

/// The song in a file: rows in order, plus LOOP. Row ids are not saved.
struct SongPreset: Codable, Equatable {
    var rows: [SongRowPreset]
    var loop: Bool

    init(rows: [SongRowPreset], loop: Bool) {
        self.rows = rows
        self.loop = loop
    }

    /// Tolerant: a missing field takes its default, and a row that fails
    /// to decode is dropped, so one bad row never fails the file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rows = (try? c.decodeIfPresent([LossySongRow].self, forKey: .rows))?
            .compactMap(\.value) ?? []
        loop = (try? c.decodeIfPresent(Bool.self, forKey: .loop)) ?? false
    }

    init(_ song: Song) {
        rows = song.rows.map(SongRowPreset.init)
        loop = song.loop
    }
}

/// One song row in a file: `pattern` 0-based like `selectedPattern`,
/// `mutes` the muted tracks' names (so a future track order change cannot
/// move them).
struct SongRowPreset: Codable, Equatable {
    var pattern: Int
    var repeats: Int
    var mutes: [String]

    init(pattern: Int, repeats: Int, mutes: [String]) {
        self.pattern = pattern
        self.repeats = repeats
        self.mutes = mutes
    }

    init(_ row: SongRow) {
        pattern = row.pattern
        repeats = row.repeats
        mutes = Const.tracks.indices.filter { row.muteMask & (1 << $0) != 0 }.map { Const.tracks[$0] }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pattern = (try? c.decodeIfPresent(Int.self, forKey: .pattern)) ?? 0
        repeats = (try? c.decodeIfPresent(Int.self, forKey: .repeats)) ?? 1
        // Element by element: a mistyped name drops only itself.
        mutes = (try? c.decodeIfPresent([LossyString].self, forKey: .mutes))?
            .compactMap(\.value) ?? []
    }

    /// The row as it loads: clamped, unknown mute names ignored.
    func row(id: Int) -> SongRow {
        var mask = 0
        for name in mutes {
            if let t = Const.tracks.firstIndex(of: name) { mask |= 1 << t }
        }
        return SongRow(id: id,
                       pattern: min(max(pattern, 0), Const.patternCount - 1),
                       repeats: min(max(repeats, 1), Const.songMaxRepeats),
                       muteMask: mask)
    }
}

/// Decodes one string, swallowing its error (as `LossyBinding`).
fileprivate struct LossyString: Decodable {
    let value: String?
    init(from decoder: Decoder) throws {
        value = try? String(from: decoder)
    }
}

/// Decodes one song row, swallowing its error (as `LossyBinding`).
fileprivate struct LossySongRow: Decodable {
    let value: SongRowPreset?
    init(from decoder: Decoder) throws {
        value = try? SongRowPreset(from: decoder)
    }
}

/// One pattern of the bank in a file: each track's rhythm.
struct PatternPreset: Codable, Equatable {
    var tracks: [TrackRhythmPreset]

    init(tracks: [TrackRhythmPreset]) {
        self.tracks = tracks
    }

    /// Tolerant: a missing or wrong-typed `tracks` is an empty pattern, and
    /// a track that fails to decode is dropped (it loads empty), so one
    /// bad row never fails the file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = (try? c.decodeIfPresent([LossyTrackRhythm].self, forKey: .tracks))?
            .compactMap(\.value) ?? []
    }
}

/// Decodes one track rhythm, swallowing its error (as `LossyBinding`).
fileprivate struct LossyTrackRhythm: Decodable {
    let value: TrackRhythmPreset?
    init(from decoder: Decoder) throws {
        value = try? TrackRhythmPreset(from: decoder)
    }
}

/// One track's rhythm in one pattern, with the rhythm fields as
/// `TrackPreset` writes them (the kit stays in `TrackPreset`). `name` is
/// the track id. Loaded by `PatternView.loadedRhythm`, the same rules as
/// `tracks`; `manualSteps` are restored from `steps`, as for `tracks`.
struct TrackRhythmPreset: Codable, Equatable {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var notes: [String]
    var patternOffset: Int
    var rhythmMode: RhythmModeCodable
    var length: Int?
    var resetAtMaster: Bool?
    var stemA: [Bool]?
    var stemB: [Bool]?

    init(name: String, steps: [Bool], velocities: [Float], notes: [String], patternOffset: Int,
         rhythmMode: RhythmModeCodable, length: Int?, resetAtMaster: Bool?,
         stemA: [Bool]? = nil, stemB: [Bool]? = nil) {
        self.name = name
        self.steps = steps
        self.velocities = velocities
        self.notes = notes
        self.patternOffset = patternOffset
        self.rhythmMode = rhythmMode
        self.length = length
        self.resetAtMaster = resetAtMaster
        self.stemA = stemA
        self.stemB = stemB
    }

    /// The rhythm fields of a `tracks` entry (pattern 1).
    init(_ t: TrackPreset) {
        self.init(name: t.name, steps: t.steps, velocities: t.velocities, notes: t.notes,
                  patternOffset: t.patternOffset, rhythmMode: t.rhythmMode, length: t.length,
                  resetAtMaster: t.resetAtMaster, stemA: t.stemA, stemB: t.stemB)
    }

    /// Pattern row `r` of track `name` as a file stores it. `trimmed`
    /// (`patterns` only, never `tracks`): trailing default entries are
    /// dropped from steps (off), velocities (`Velocity.defaultStored`) and
    /// notes (C2), so an empty row is a few bytes; a load pads them back
    /// with exactly those values (`PatternView.loadedRhythm`), so the row
    /// round-trips unchanged.
    init(name: String, _ r: TrackRhythm, trimmed: Bool = false) {
        let keepsStems = GroovyPreset.keepsManualStems(r)
        func trim<T: Equatable>(_ a: [T], _ d: T) -> [T] {
            guard trimmed else { return a }
            var n = a.count
            while n > 0, a[n - 1] == d { n -= 1 }
            return Array(a.prefix(n))
        }
        self.init(name: name, steps: trim(r.steps, false),
                  velocities: trim(r.velocities, Velocity.defaultStored),
                  notes: trim(r.notes, "C2"),
                  patternOffset: r.patternOffset, rhythmMode: RhythmModeCodable(from: r.rhythmMode),
                  length: r.length, resetAtMaster: r.resetAtMaster,
                  stemA: keepsStems ? r.stemA : nil, stemB: keepsStems ? r.stemB : nil)
    }

    /// `name` and `steps` are required; every other field falls back as a
    /// `TrackPreset` field would (Manual, no rotation, the file's length).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        steps = try c.decode([Bool].self, forKey: .steps)
        velocities = (try? c.decodeIfPresent([Float].self, forKey: .velocities)) ?? []
        notes = (try? c.decodeIfPresent([String].self, forKey: .notes)) ?? []
        patternOffset = (try? c.decodeIfPresent(Int.self, forKey: .patternOffset)) ?? 0
        rhythmMode = (try? c.decodeIfPresent(RhythmModeCodable.self, forKey: .rhythmMode))
            ?? RhythmModeCodable(from: .manual)
        length = try? c.decodeIfPresent(Int.self, forKey: .length)
        resetAtMaster = try? c.decodeIfPresent(Bool.self, forKey: .resetAtMaster)
        stemA = try? c.decodeIfPresent([Bool].self, forKey: .stemA)
        stemB = try? c.decodeIfPresent([Bool].self, forKey: .stemB)
    }
}

/// Master-bus chain settings: compressor and limiter (`dynamics`, the
/// DYNAMICS panel's keys) and tape / transformer / valve / console bus
/// (`analog`, `MasterAnalogUIState` keys). Stored as the engine-facing
/// param keys, which are a fixed contract. `lim_ceiling` is present only
/// when the user moved the CEILING knob; otherwise the listener's
/// safety-clip ceiling preference holds.
struct MasterBusPreset: Codable, Equatable {
    var dynamics: [String: Double]
    var analog: [String: Double]

    /// Control ranges of the DYNAMICS panel knobs (`DynamicsPanel`).
    static let dynamicsRanges: [String: ClosedRange<Double>] = [
        "comp_threshold": -40...0, "comp_ratio": 1...20, "comp_attack": 0.1...30,
        "comp_release": 0...1200, "comp_makeup": 0...20, "comp_mix": 0...1,
        "lim_ceiling": -3...0, "lim_drive": 0...12, "comp_bypass": 0...1,
    ]

    /// Control ranges of the analog sections (`AnalogSections.swift`);
    /// `valve_tube` is the TUBE menu and spans the engine's tube table.
    static let analogRanges: [String: ClosedRange<Double>] = [
        "tape_drive": 0.5...4, "tape_sat_a": 0.1...2, "tape_sat_k": 0.1...5,
        "tape_head_bump": 0...8, "tape_wow": 0...0.02, "tape_flutter": 0...0.01,
        "tape_noise": 0...0.05, "tape_mix": 0...1, "tape_speed": 0...2, "tape_bypass": 0...1,
        "xform_drive": 0.5...4, "xform_sat": 0...1, "xform_hp": 10...120,
        "xform_resonance": 0...0.3, "xform_harmonic": 0...1, "xform_flux_leak": 0...0.05,
        "xform_mix": 0...1, "xform_core": 0...3, "xform_bypass": 0...1,
        "valve_drive": 0.5...6, "valve_bias": 0.3...0.8, "valve_sag_amt": 0...1,
        "valve_sag_atk": 1...50, "valve_sag_rel": 50...1000, "valve_even": 0...1,
        "valve_out_gain": 0.1...2, "valve_mix": 0...1, "valve_tube": 0...4, "valve_bypass": 0...1,
        "bus_slew": 0.85...1, "bus_channels": 8...64, "bus_drive": 1...1.3,
        "bus_asym": 0...0.3, "bus_density": 0...0.02, "bus_air_freq": 8000...20000,
        "bus_air_gain": -3...6, "bus_mix": 0...1, "bus_bypass": 0...1,
    ]

    /// Menu selectors and on/off flags: whole numbers.
    private static let discreteKeys: Set<String> = [
        "comp_bypass", "tape_bypass", "xform_bypass", "valve_bypass", "bus_bypass",
        "tape_speed", "xform_core", "valve_tube",
    ]

    /// Keeps only known keys with finite values, clamped to their control
    /// range; discrete keys are rounded. A crafted file cannot push the
    /// chain outside what the UI can set.
    static func sanitised(_ params: [String: Double],
                          ranges: [String: ClosedRange<Double>]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (key, value) in params {
            guard let range = ranges[key], value.isFinite else { continue }
            var v = min(max(value, range.lowerBound), range.upperBound)
            if discreteKeys.contains(key) { v = v.rounded() }
            out[key] = v
        }
        return out
    }
}

extension GroovyPreset {
    /// Name to show for a preset file: its file name without extension.
    static func displayName(for url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }
}

struct TrackPreset: Codable {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var gain: Float
    var muted: Bool
    var soloed: Bool
    var notes: [String]
    var patternOffset: Int
    var panSpread: Float
    /// Per-track static pan for single-stem voices (-1...+1, default 0).
    /// `decodeIfPresent` keeps pre-2026-04-30 presets loadable.
    var pan: Float
    var timbreDrift: Float
    var rhythmMode: RhythmModeCodable
    var synthParams: [String: Double]
    var engineName: String
    var displayName: String?
    /// Custom chrome colour as a hex RGB string. `nil` = use the active
    /// theme's `trackColor(name)`. `decodeIfPresent` keeps pre-2026-05-03
    /// presets loadable.
    var customColor: String?
    /// Per-track FX chain (filter / crusher / stutter / delay / reverb).
    /// `nil` in files written before 2026-10-09; loading such a file
    /// resets the track's FX to defaults.
    var fx: TrackFXUIState?
    /// Choke group (0 = none, 1...3). Files written before 2026-11-01 do
    /// not carry it; decoding fills in `ChokeGroups.defaultGroup` of the
    /// track id (not the display name), so old files keep the hats choke.
    var chokeGroup: Int?
    /// MONO (a new hit cuts the track's previous hit). Written only when
    /// on, so files with MONO off are unchanged; nil (files before
    /// 0.9.2 (8)) loads off.
    var mono: Bool?
    /// Own length (1...64) and reset choice. nil in files before
    /// per-track length: the track plays the file's `stepCount`, keeps
    /// running.
    var length: Int?
    var resetAtMaster: Bool?
    /// Stems of a Manual track that still carries them (a migrated old
    /// Polyrhythm) so they survive save and reopen. nil otherwise.
    var stemA: [Bool]?
    var stemB: [Bool]?

    init(name: String, steps: [Bool], velocities: [Float], gain: Float, muted: Bool,
         soloed: Bool = false, notes: [String] = [], patternOffset: Int,
         panSpread: Float, pan: Float = 0, timbreDrift: Float,
         rhythmMode: RhythmModeCodable, synthParams: [String: Double],
         engineName: String, displayName: String? = nil, customColor: String? = nil,
         fx: TrackFXUIState? = nil, chokeGroup: Int? = nil, mono: Bool? = nil,
         length: Int? = nil, resetAtMaster: Bool? = nil,
         stemA: [Bool]? = nil, stemB: [Bool]? = nil) {
        self.name = name
        self.steps = steps
        self.velocities = velocities
        self.gain = gain
        self.muted = muted
        self.soloed = soloed
        self.notes = notes
        self.patternOffset = patternOffset
        self.panSpread = panSpread
        self.pan = pan
        self.timbreDrift = timbreDrift
        self.rhythmMode = rhythmMode
        self.synthParams = synthParams
        self.engineName = engineName
        self.displayName = displayName
        self.customColor = customColor
        self.fx = fx
        self.chokeGroup = chokeGroup
        self.mono = mono
        self.length = length
        self.resetAtMaster = resetAtMaster
        self.stemA = stemA
        self.stemB = stemB
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        steps = try c.decode([Bool].self, forKey: .steps)
        velocities = try c.decode([Float].self, forKey: .velocities)
        gain = try c.decode(Float.self, forKey: .gain)
        muted = try c.decode(Bool.self, forKey: .muted)
        // soloed and notes were added later; older presets don't carry
        // them. Empty notes triggers the legacy bassNotes fallback in
        // PatternView.loadPreset.
        soloed = try c.decodeIfPresent(Bool.self, forKey: .soloed) ?? false
        notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
        patternOffset = try c.decode(Int.self, forKey: .patternOffset)
        panSpread = try c.decode(Float.self, forKey: .panSpread)
        pan = try c.decodeIfPresent(Float.self, forKey: .pan) ?? 0
        timbreDrift = try c.decode(Float.self, forKey: .timbreDrift)
        rhythmMode = try c.decode(RhythmModeCodable.self, forKey: .rhythmMode)
        synthParams = try c.decode([String: Double].self, forKey: .synthParams)
        engineName = try c.decodeIfPresent(String.self, forKey: .engineName) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        customColor = try c.decodeIfPresent(String.self, forKey: .customColor)
        fx = try c.decodeIfPresent(TrackFXUIState.self, forKey: .fx)
        chokeGroup = try c.decodeIfPresent(Int.self, forKey: .chokeGroup)
            ?? ChokeGroups.defaultGroup(forTrack: name)
        mono = try c.decodeIfPresent(Bool.self, forKey: .mono)
        length = try c.decodeIfPresent(Int.self, forKey: .length)
        resetAtMaster = try c.decodeIfPresent(Bool.self, forKey: .resetAtMaster)
        stemA = try c.decodeIfPresent([Bool].self, forKey: .stemA)
        stemB = try c.decodeIfPresent([Bool].self, forKey: .stemB)
    }
}

struct RhythmModeCodable: Codable, Equatable {
    var type: String
    var k: Int?
    var n: Int?
    var k1: Int?
    var n1: Int?
    var k2: Int?
    var n2: Int?
    var groups: [Int]?
    var source: [Bool]?
    var offset: Int?
    var order: Int?
    var density: Float?
    var rule: Int?
    var begin: Int?
    var end: Int?
    var wrap: Bool?

    init(from mode: RhythmMode) {
        switch mode {
        case .manual:
            type = "manual"
        case .euclidean(let g):
            type = "euclidean"; k = g.k; n = g.n
        case .aksak(let g):
            type = "aksak"; groups = g.groups; n = g.totalSteps
        case .polyrhythm(let g):
            type = "polyrhythm"; k1 = g.k1; n1 = g.n1; k2 = g.k2; n2 = g.n2
        case .phase(let g):
            type = "phase"; source = g.source; offset = g.offset
        case .golomb(let g):
            type = "golomb"; order = g.order; n = g.totalSteps
        case .drunk(let g):
            type = "drunk"; density = g.density; n = g.totalSteps
        case .fibonacci(let g):
            type = "fibonacci"; begin = g.begin; end = g.end; wrap = g.wrap; n = g.totalSteps
        case .cellular(let g):
            type = "cellular"; rule = g.rule; n = g.totalSteps
        }
    }

    func toRhythmMode() -> RhythmMode {
        switch type {
        case "euclidean":
            return .euclidean(EuclideanGenerator(k: k ?? 3, n: n ?? 8))
        case "aksak":
            return .aksak(AksakGenerator(groups: groups ?? [3, 2, 2], totalSteps: n ?? 16))
        case "polyrhythm":
            return .polyrhythm(PolyrhythmGenerator(k1: k1 ?? 3, n1: n1 ?? 8, k2: k2 ?? 4, n2: n2 ?? 8))
        case "phase":
            return .phase(PhaseGenerator(source: source ?? [], offset: offset ?? 0))
        case "golomb":
            return .golomb(GolombGenerator(order: order ?? 5, totalSteps: n ?? 16))
        case "drunk":
            return .drunk(DrunkGenerator(density: density ?? 0.4, totalSteps: n ?? 16))
        case "fibonacci":
            return .fibonacci(FibonacciGenerator(begin: begin ?? 0, end: end ?? 55, wrap: wrap ?? false,
                                                  totalSteps: n ?? 16))
        case "cellular":
            return .cellular(CellularGenerator(rule: rule ?? 90, totalSteps: n ?? 16))
        default:
            return .manual
        }
    }
}

// MARK: - Conversion helpers

extension GroovyPreset {
    /// Create a preset from the current PatternView + SequencerEngine
    /// state. The `engine` argument is read for LFO config; pattern /
    /// per-track state still comes from `patternView`.
    static func from(patternView: PatternView, engine: SequencerEngine) -> GroovyPreset {
        from(patternView: patternView,
             lfos: engine.persistedLFOConfigs(),
             envelopes: engine.persistedEnvelopeConfigs(),
             masterBus: engine.persistedMasterBus())
    }

    /// The blank pattern: what a fresh launch seeds from `preferences`
    /// (via `PatternView.applyDefaults`), with four default LFOs, four
    /// default (off) envelopes and no
    /// master bus (nil leaves the bus at its launch values), name or
    /// master FX state.
    @MainActor
    static func blank(preferences: Preferences) -> GroovyPreset {
        let pv = PatternView()
        pv.applyDefaults(preferences)
        var preset = from(patternView: pv, lfos: LFOPersistedConfig.defaults(),
                          envelopes: EnvelopePersistedConfig.defaults(), masterBus: nil)
        preset.name = nil
        return preset
    }

    /// Build a preset from a PatternView and explicit engine-side state.
    static func from(patternView: PatternView, lfos: [LFOPersistedConfig],
                     envelopes: [EnvelopePersistedConfig]?,
                     masterBus: MasterBusPreset?) -> GroovyPreset {
        let pattern = patternView.pending
        // R7: `tracks` and `stepCount` carry pattern 1 (index 0) whatever
        // is selected, so an older build opens pattern 1.
        let first = pattern.rhythm(at: 0)
        return GroovyPreset(
            bpm: pattern.bpm,
            groove: pattern.groove,
            stepCount: first.masterLength,
            bassNotes: nil,
            tracks: pattern.tracks.indices.map { t in
                let track = pattern.tracks[t]
                let rhythm = t < first.tracks.count ? first.tracks[t] : TrackRhythm(track)
                let row = TrackRhythmPreset(name: track.name, rhythm)
                return TrackPreset(
                    name: track.name,
                    steps: row.steps,
                    velocities: row.velocities,
                    gain: track.gain,
                    muted: track.muted,
                    soloed: track.soloed,
                    notes: row.notes,
                    patternOffset: row.patternOffset,
                    panSpread: track.panSpread,
                    pan: track.pan,
                    timbreDrift: track.timbreDrift,
                    rhythmMode: row.rhythmMode,
                    synthParams: patternView.params[track.name] ?? [:],
                    engineName: track.engine.name,
                    displayName: track.displayName,
                    customColor: track.customColor,
                    fx: patternView.trackFX(track.name),
                    chokeGroup: track.chokeGroup,
                    mono: track.mono ? true : nil,
                    length: row.length,
                    resetAtMaster: row.resetAtMaster,
                    stemA: row.stemA,
                    stemB: row.stemB
                )
            },
            lfos: lfos,
            envelopes: envelopes,
            name: patternView.presetName,
            artist: patternView.presetArtist,
            filterCurve: 2,
            masterFX: patternView.trackFX(PatternView.masterFXKey),
            // Master volume is a monitor level seeded from Preferences, deliberately not saved.
            masterBus: masterBus,
            patterns: pattern.patterns.indices.map { i in
                let r = pattern.rhythm(at: i)
                return PatternPreset(tracks: pattern.tracks.indices.compactMap { t in
                    t < r.tracks.count ? TrackRhythmPreset(name: pattern.tracks[t].name, r.tracks[t], trimmed: true) : nil
                })
            },
            selectedPattern: pattern.selectedPattern,
            song: pattern.song.rows.isEmpty && !pattern.song.loop ? nil : SongPreset(pattern.song),
            songMode: pattern.songMode ? true : nil
        )
    }

    /// True for a Manual row still carrying stems (plan review 1).
    static func keepsManualStems(_ row: TrackRhythm) -> Bool {
        if case .manual = row.rhythmMode { return row.stemA != nil && row.stemB != nil }
        return false
    }

    /// Encode to pretty-printed JSON data.
    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Decode from JSON data.
    static func decode(from data: Data) throws -> GroovyPreset {
        try JSONDecoder().decode(GroovyPreset.self, from: data)
    }
}

/// File > Save and File > Open as testable functions. A failure comes back
/// as an `ExportFailure` (file name and reason, as the export alert shows).
@MainActor
enum PresetFileIO {
    /// Encodes the session named after `url`, writes it, then sets the title. nil on success.
    static func save(engine: SequencerEngine, to url: URL) -> ExportFailure? {
        do {
            // The saved file's name becomes the pattern name (window title),
            // but only once the write has succeeded.
            let name = GroovyPreset.displayName(for: url)
            var preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
            preset.name = name
            try preset.encode().write(to: url, options: .atomic)
            engine.patternView.presetName = name
            engine.markPresetBaseline()
            return nil
        } catch {
            return ExportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription)
        }
    }

    /// Save as Preset: store the session in the user Presets folder `dir`
    /// under `name` (trimmed) with `artist` (trimmed, empty -> nil), then
    /// make that the pattern's name, artist and baseline. nil on success; a
    /// failure leaves the session untouched. Callers confirm a clash first.
    static func saveAsPreset(engine: SequencerEngine, name: String, artist: String?,
                             in dir: URL) -> ExportFailure? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fileName = PresetLibrary.fileName(for: trimmedName)
        guard !trimmedName.isEmpty else {
            return ExportFailure(fileName: fileName, reason: "The preset needs a name.")
        }
        var preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
        preset.name = trimmedName
        preset.artist = trimmedArtist.isEmpty ? nil : trimmedArtist
        do {
            try PresetLibrary.save(preset, in: dir)
        } catch {
            return ExportFailure(fileName: fileName, reason: error.localizedDescription)
        }
        engine.patternView.presetName = preset.name
        engine.patternView.presetArtist = preset.artist
        engine.markPresetBaseline()
        return nil
    }

    /// Rename the user preset `entry` (`PresetLibrary.rename`). When the
    /// loaded pattern carries that preset's name, it takes the new one, so
    /// the PRESETS label and the next Save as Preset follow the rename.
    /// The name is not part of the unsaved-changes baseline.
    @MainActor
    @discardableResult
    static func renamePreset(_ entry: UserPreset, to newName: String, in dir: URL,
                             engine: SequencerEngine) throws -> URL {
        let url = try PresetLibrary.rename(entry, to: newName, in: dir)
        if engine.patternView.presetName == entry.name {
            engine.patternView.presetName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return url
    }

    /// Reads and decodes `url`, then loads it. nil on success; a failure leaves the session untouched.
    static func open(url: URL, into engine: SequencerEngine, limiterCeiling: Float?) -> ExportFailure? {
        do {
            let preset = try GroovyPreset.decode(from: try Data(contentsOf: url))
            engine.openLoaded(preset, fallbackName: GroovyPreset.displayName(for: url),
                              limiterCeiling: limiterCeiling)
            return nil
        } catch {
            return ExportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription)
        }
    }
}
