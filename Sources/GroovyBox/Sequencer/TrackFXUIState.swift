import Foundation

/// Per-track UI state for the FX panel. Each field mirrors exactly one
/// `@State` variable previously declared on `FXPanel`. Default values
/// MUST match FXPanel's historical defaults so existing behaviour at
/// startup is unchanged.
struct TrackFXUIState: Equatable {
    // Per-track FX (filter / crusher / stutter)
    var filterOn: Bool = false
    var filterType: Double = 0
    var filterFreq: Double = 1000
    var filterRes: Double = 2.0
    var filterDrive: Double = 0
    var filterModel: Double = 0   // 0 = SVF, 1 = LADDER, 2 = SCREAM
    var filterSlope: Double = 0   // 0 = 12 dB, 1 = 24 dB
    var filterBass: Double = 1    // ladder and scream
    var filterVoice: Double = 0   // scream only: 0 = CLIP, 1 = DIODE
    var crushOn: Bool = false
    var crushRate: Double = 1
    var crushBits: Double = 16
    var stutterOn: Bool = false
    var stutterLen: Double = 4

    // Delay -- core
    var delayType: Double = 0
    var dlTime: Double = 60
    var dlFeedback: Double = 0.4
    var dlMix: Double = 0.5

    // Delay -- Euclidean
    var dlSteps: Double = 16
    var dlTaps: Double = 5
    var dlDecay: Double = 0.75
    var dlFilter: Double = 6000

    // Delay -- BBD
    var dlDrive: Double = 1.2
    var dlTone: Double = 0.5
    var dlLfoRate: Double = 0
    var dlLfoDepth: Double = 0
    var dlChip: Double = 0

    // Delay -- Per-Band
    var dlBands: Double = 3
    var dlBase: Double = 80
    var dlSpread: Double = 120
    var dlTilt: Double = 0.85

    // Delay -- Pitch-Shift
    var dlShift: Double = 7
    var dlGrain: Double = 60

    // Delay -- Waveguide
    var dlFreq: Double = 440
    var dlPreset: Double = 1
    var dlLoss: Double = 0.93
    var dlImpedance: Double = 2.0

    // Delay -- BPM sync
    var dlSyncEuclid: Bool = false
    var dlDivEuclid: Double = 5
    var dlSyncBBD: Bool = false
    var dlDivBBD: Double = 5
    var dlSyncPitch: Bool = false
    var dlDivPitch: Double = 5

    // Reverb -- core
    var reverbType: Double = 0
    var rvSize: Double = 1.0
    var rvPredelay: Double = 12
    var rvDecay: Double = 2.5
    var rvDamping: Double = 0.4
    var rvDiffusion: Double = 0.65
    var rvLowCut: Double = 80
    var rvHighCut: Double = 8000
    var rvMix: Double = 0.3

    // Reverb -- Spring / FDN extras
    var rvTension: Double = 0.5
    var rvBounce: Double = 0.3
    var rvTone: Double = 0.55
    var rvDrive: Double = 1.2
    var rvMod: Double = 0.2

    // Reverb -- Granular extras
    var rvDensity: Double = 0.6
    var rvGrain: Double = 120
    var rvPitch: Double = 0
    var rvSpread: Double = 0.7

    // Reverb -- Modal extras
    var rvModes: Double = 0
    var rvInharm: Double = 0.3
    /// Modal TONE (fundamental, Hz). Separate from Spring's 0...1 `rvTone`:
    /// sharing one field left a fresh Modal track at its 20 Hz floor.
    var rvModalTone: Double = 200
}

// MARK: - Audio-thread state conversion

extension TrackFXUIState {
    /// The filter / crusher / stutter controls of the current UI snapshot:
    /// what every publish path hands the audio thread. Equals
    /// `toFXState().controls` without building an `FXState` (whose stutter
    /// buffers allocate).
    var fxControls: FXControls {
        FXControls(
            filterOn: filterOn, filterType: Int(filterType), filterFreq: Float(filterFreq),
            filterRes: Float(filterRes), filterDrive: Float(filterDrive), filterModel: Int(filterModel),
            filterSlope: Int(filterSlope), filterBass: Float(filterBass), filterVoice: Int(filterVoice),
            crushOn: crushOn, crushRate: Int(crushRate), crushBits: Int(crushBits),
            stutterOn: stutterOn, stutterLen: Int(stutterLen))
    }

    /// Build a whole `FXState` (filter / crusher / stutter, with its
    /// stutter buffers) from the current UI snapshot, for the Swift
    /// reference path and tests. Publishing needs only `fxControls`.
    func toFXState() -> FXState {
        var s = FXState()
        s.filterOn = filterOn
        s.filterType = Int(filterType)
        s.filterFreq = Float(filterFreq)
        s.filterRes = Float(filterRes)
        s.filterDrive = Float(filterDrive)
        s.filterModel = Int(filterModel)
        s.filterSlope = Int(filterSlope)
        s.filterBass = Float(filterBass)
        s.filterVoice = Int(filterVoice)
        s.crushOn = crushOn
        s.crushRate = Int(crushRate)
        s.crushBits = Int(crushBits)
        s.stutterOn = stutterOn
        s.stutterLen = Int(stutterLen)
        return s
    }

    /// Params dict for the active delay type (caller supplies BPM so the
    /// sync-locked types can convert their division to milliseconds).
    /// `dlTime` is shared across delay types, so a value set on one type
    /// can sit outside another type's TIME knob (1500 ms from Pitch-Shift
    /// on Euclidean, whose knob stops at 250). Clamp it to the selected
    /// type's knob range so the audio matches the knob and TIME
    /// modulation, which normalises against that range, does not jump.
    private var unsyncedDelayTime: Double {
        guard let range = ModTarget.dlTime.knob(delayType: Int(delayType))?.range else {
            return dlTime
        }
        return min(max(dlTime, range.lowerBound), range.upperBound)
    }

    func delayParams(bpm: Double) -> [String: Double] {
        var params: [String: Double] = ["dl_mix": dlMix]
        switch Int(delayType) {
        case 1:
            params["dl_steps"] = dlSteps; params["dl_taps"] = dlTaps
            params["dl_time"] = dlSyncEuclid
                ? DelayDivision.msAt(index: Int(dlDivEuclid), bpm: bpm)
                : unsyncedDelayTime
            params["dl_sync"] = dlSyncEuclid ? 1 : 0
            params["dl_div"] = dlDivEuclid
            params["dl_bpm"] = bpm
            params["dl_feedback"] = dlFeedback
            params["dl_decay"] = dlDecay; params["dl_filter"] = dlFilter
        case 2:
            params["dl_time"] = dlSyncBBD
                ? DelayDivision.msAt(index: Int(dlDivBBD), bpm: bpm)
                : unsyncedDelayTime
            params["dl_sync"] = dlSyncBBD ? 1 : 0
            params["dl_div"] = dlDivBBD
            params["dl_bpm"] = bpm
            params["dl_feedback"] = dlFeedback
            params["dl_drive"] = dlDrive; params["dl_tone"] = dlTone
            params["dl_lfo_rate"] = dlLfoRate; params["dl_lfo_depth"] = dlLfoDepth
            params["dl_chip"] = dlChip
        case 3:
            params["dl_bands"] = dlBands; params["dl_base"] = dlBase
            params["dl_spread"] = dlSpread; params["dl_feedback"] = dlFeedback
            params["dl_tilt"] = dlTilt; params["dl_filter"] = dlFilter
        case 4:
            params["dl_time"] = dlSyncPitch
                ? DelayDivision.msAt(index: Int(dlDivPitch), bpm: bpm)
                : unsyncedDelayTime
            params["dl_sync"] = dlSyncPitch ? 1 : 0
            params["dl_div"] = dlDivPitch
            params["dl_bpm"] = bpm
            params["dl_shift"] = dlShift
            params["dl_feedback"] = dlFeedback; params["dl_grain"] = dlGrain
            params["dl_filter"] = dlFilter
        case 5:
            params["dl_freq"] = dlFreq; params["dl_preset"] = dlPreset
            params["dl_loss"] = dlLoss; params["dl_feedback"] = dlFeedback
            params["dl_impedance"] = dlImpedance; params["dl_drive"] = dlDrive
        default: break
        }
        return params
    }

    /// Params dict for the active reverb type.
    var reverbParams: [String: Double] {
        var params: [String: Double] = ["rv_mix": rvMix]
        switch Int(reverbType) {
        case 1:
            params["rv_size"] = rvSize; params["rv_predelay"] = rvPredelay
            params["rv_decay"] = rvDecay; params["rv_damping"] = rvDamping
            params["rv_diffusion"] = rvDiffusion
            params["rv_low_cut"] = rvLowCut; params["rv_high_cut"] = rvHighCut
        case 2:
            params["rv_tension"] = rvTension; params["rv_decay"] = rvDecay
            params["rv_bounce"] = rvBounce; params["rv_tone"] = rvTone
            params["rv_damping"] = rvDamping; params["rv_drive"] = rvDrive
        case 3:
            params["rv_size"] = rvSize; params["rv_decay"] = rvDecay
            params["rv_diffusion"] = rvDiffusion; params["rv_damping"] = rvDamping
            params["rv_mod"] = rvMod
            params["rv_low_cut"] = rvLowCut; params["rv_high_cut"] = rvHighCut
        case 4:
            params["rv_size"] = rvSize; params["rv_density"] = rvDensity
            params["rv_grain"] = rvGrain; params["rv_decay"] = rvDecay
            params["rv_pitch"] = rvPitch; params["rv_spread"] = rvSpread
        case 5:
            params["rv_size"] = rvSize; params["rv_decay"] = rvDecay
            params["rv_damping"] = rvDamping; params["rv_diffusion"] = rvDiffusion
            params["rv_mod"] = rvMod; params["rv_low_cut"] = rvLowCut
        case 6:
            params["rv_decay"] = rvDecay; params["rv_damping"] = rvDamping
            params["rv_tone"] = rvModalTone; params["rv_modes"] = rvModes
            params["rv_inharm"] = rvInharm; params["rv_drive"] = rvDrive
        default: break
        }
        return params
    }
}

// MARK: - Push-group equality

/// FXPanel pushes three independent payloads to the engine
/// (filter/crush/stutter via `fxControls`, delay via `delayParams`,
/// reverb via `reverbParams`). These groups let a single
/// `onChange(of:)` on the whole struct decide which pushes to fire.
/// Every stored field MUST appear in exactly one group --
/// `TrackFXGroupEqualityTests.groupsCoverAllFields` enforces this.
extension TrackFXUIState {
    static let fxGroupBools: [any WritableKeyPath<TrackFXUIState, Bool> & Sendable] = [
        \.filterOn, \.crushOn, \.stutterOn,
    ]
    static let fxGroupDoubles: [any WritableKeyPath<TrackFXUIState, Double> & Sendable] = [
        \.filterType, \.filterFreq, \.filterRes, \.filterDrive,
        \.filterModel, \.filterSlope, \.filterBass, \.filterVoice,
        \.crushRate, \.crushBits, \.stutterLen,
    ]
    static let delayGroupBools: [any WritableKeyPath<TrackFXUIState, Bool> & Sendable] = [
        \.dlSyncEuclid, \.dlSyncBBD, \.dlSyncPitch,
    ]
    static let delayGroupDoubles: [any WritableKeyPath<TrackFXUIState, Double> & Sendable] = [
        \.delayType, \.dlTime, \.dlFeedback, \.dlMix,
        \.dlSteps, \.dlTaps, \.dlDecay, \.dlFilter,
        \.dlDrive, \.dlTone, \.dlLfoRate, \.dlLfoDepth, \.dlChip,
        \.dlBands, \.dlBase, \.dlSpread, \.dlTilt,
        \.dlShift, \.dlGrain,
        \.dlFreq, \.dlPreset, \.dlLoss, \.dlImpedance,
        \.dlDivEuclid, \.dlDivBBD, \.dlDivPitch,
    ]
    static let reverbGroupDoubles: [any WritableKeyPath<TrackFXUIState, Double> & Sendable] = [
        \.reverbType, \.rvSize, \.rvPredelay, \.rvDecay, \.rvDamping,
        \.rvDiffusion, \.rvLowCut, \.rvHighCut, \.rvMix,
        \.rvTension, \.rvBounce, \.rvTone, \.rvDrive, \.rvMod,
        \.rvDensity, \.rvGrain, \.rvPitch, \.rvSpread,
        \.rvModes, \.rvInharm, \.rvModalTone,
    ]

    func fxGroupEquals(_ other: Self) -> Bool {
        Self.fxGroupBools.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
            && Self.fxGroupDoubles.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
    }

    func delayGroupEquals(_ other: Self) -> Bool {
        Self.delayGroupBools.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
            && Self.delayGroupDoubles.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
    }

    func reverbGroupEquals(_ other: Self) -> Bool {
        Self.reverbGroupDoubles.allSatisfy { self[keyPath: $0] == other[keyPath: $0] }
    }
}

// MARK: - Persistence

/// Saved in pattern presets (`TrackPreset.fx`) and sound presets
/// (`SoundPreset.fx`). Decoding is forgiving per field: a missing key
/// keeps the property default, so files written before a field existed
/// still load. Unknown keys are ignored. Encoding is synthesized.
extension TrackFXUIState: Codable {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = self
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<TrackFXUIState, T>) throws {
            if let v = try c.decodeIfPresent(T.self, forKey: key) { s[keyPath: path] = v }
        }
        // Per-track FX (filter / crusher / stutter)
        try read(.filterOn, \.filterOn)
        try read(.filterType, \.filterType)
        try read(.filterFreq, \.filterFreq)
        try read(.filterRes, \.filterRes)
        try read(.filterDrive, \.filterDrive)
        try read(.filterModel, \.filterModel)
        try read(.filterSlope, \.filterSlope)
        try read(.filterBass, \.filterBass)
        try read(.filterVoice, \.filterVoice)
        try read(.crushOn, \.crushOn)
        try read(.crushRate, \.crushRate)
        try read(.crushBits, \.crushBits)
        try read(.stutterOn, \.stutterOn)
        try read(.stutterLen, \.stutterLen)
        // Delay -- core
        try read(.delayType, \.delayType)
        try read(.dlTime, \.dlTime)
        try read(.dlFeedback, \.dlFeedback)
        try read(.dlMix, \.dlMix)
        // Delay -- Euclidean
        try read(.dlSteps, \.dlSteps)
        try read(.dlTaps, \.dlTaps)
        try read(.dlDecay, \.dlDecay)
        try read(.dlFilter, \.dlFilter)
        // Delay -- BBD
        try read(.dlDrive, \.dlDrive)
        try read(.dlTone, \.dlTone)
        try read(.dlLfoRate, \.dlLfoRate)
        try read(.dlLfoDepth, \.dlLfoDepth)
        try read(.dlChip, \.dlChip)
        // Delay -- Per-Band
        try read(.dlBands, \.dlBands)
        try read(.dlBase, \.dlBase)
        try read(.dlSpread, \.dlSpread)
        try read(.dlTilt, \.dlTilt)
        // Delay -- Pitch-Shift
        try read(.dlShift, \.dlShift)
        try read(.dlGrain, \.dlGrain)
        // Delay -- Waveguide
        try read(.dlFreq, \.dlFreq)
        try read(.dlPreset, \.dlPreset)
        try read(.dlLoss, \.dlLoss)
        try read(.dlImpedance, \.dlImpedance)
        // Delay -- BPM sync
        try read(.dlSyncEuclid, \.dlSyncEuclid)
        try read(.dlDivEuclid, \.dlDivEuclid)
        try read(.dlSyncBBD, \.dlSyncBBD)
        try read(.dlDivBBD, \.dlDivBBD)
        try read(.dlSyncPitch, \.dlSyncPitch)
        try read(.dlDivPitch, \.dlDivPitch)
        // Reverb -- core
        try read(.reverbType, \.reverbType)
        try read(.rvSize, \.rvSize)
        try read(.rvPredelay, \.rvPredelay)
        try read(.rvDecay, \.rvDecay)
        try read(.rvDamping, \.rvDamping)
        try read(.rvDiffusion, \.rvDiffusion)
        try read(.rvLowCut, \.rvLowCut)
        try read(.rvHighCut, \.rvHighCut)
        try read(.rvMix, \.rvMix)
        // Reverb -- Spring / FDN extras
        try read(.rvTension, \.rvTension)
        try read(.rvBounce, \.rvBounce)
        try read(.rvTone, \.rvTone)
        try read(.rvDrive, \.rvDrive)
        try read(.rvMod, \.rvMod)
        // Reverb -- Granular extras
        try read(.rvDensity, \.rvDensity)
        try read(.rvGrain, \.rvGrain)
        try read(.rvPitch, \.rvPitch)
        try read(.rvSpread, \.rvSpread)
        // Reverb -- Modal extras
        try read(.rvModes, \.rvModes)
        try read(.rvInharm, \.rvInharm)
        try read(.rvModalTone, \.rvModalTone)
        // Files from before rvModalTone existed kept Modal's tone (Hz) in
        // the shared rvTone. Move it over so saved Modal sounds play as
        // before: a value above Spring's 0...1 range is a Modal tone, and a
        // Modal track with a Spring-range value played at Modal's 20 Hz floor.
        if !c.contains(.rvModalTone) {
            if s.rvTone > 1 {
                s.rvModalTone = s.rvTone
                s.rvTone = TrackFXUIState().rvTone
            } else if s.reverbType == 6 {  // Double compare: runs before the clamp, Int() could trap
                s.rvModalTone = 20
            }
        }
        self = s.clampedToUIRanges()
    }
}

// MARK: - Decode-time range clamping

extension TrackFXUIState {
    /// Returns a copy with every field clamped to the range its control
    /// allows in the FX panel. Applied only when decoding, so a corrupt or
    /// hostile file cannot trap on `Int(...)` conversions or feed absurd
    /// values to the DSP. Whole-number fields (`whole: true`) are rounded.
    /// Fields shared by several delay/reverb types use the union of the
    /// per-type knob ranges. Every default lies inside its range, so
    /// normal files are unchanged.
    func clampedToUIRanges() -> TrackFXUIState {
        var s = self
        func clamp(_ path: WritableKeyPath<TrackFXUIState, Double>,
                   _ range: ClosedRange<Double>, whole: Bool = false) {
            var v = s[keyPath: path]
            if !v.isFinite { v = range.lowerBound }
            if whole { v = v.rounded() }
            s[keyPath: path] = min(max(v, range.lowerBound), range.upperBound)
        }
        let divs = 0...Double(DelayDivision.all.count - 1)  // DelaySection div knobs

        // TrackFXSections.swift
        clamp(\.filterType, 0...3, whole: true)      // LP / HP / BP / NOTCH menu
        clamp(\.filterFreq, 20...20000)              // FREQ knob
        clamp(\.filterRes, 0.5...20)                 // RES knob
        clamp(\.filterDrive, 0...1)                  // DRIVE knob
        clamp(\.filterModel, 0...2, whole: true)     // SVF / LADDER / SCREAM menu
        clamp(\.filterSlope, 0...1, whole: true)     // 12 / 24 menu
        clamp(\.filterBass, 0...1)                   // BASS knob
        clamp(\.filterVoice, 0...1, whole: true)     // CLIP / DIODE menu
        clamp(\.crushRate, 1...44, whole: true)      // RATE knob
        clamp(\.crushBits, 1...16, whole: true)      // BITS knob
        clamp(\.stutterLen, 1...16, whole: true)     // LEN knob

        // DelaySection.swift
        clamp(\.delayType, 0...5, whole: true)       // none + 5 types in the chip picker
        clamp(\.dlTime, 10...2000)                   // TIME knobs (250 / 1365 / 2000): union
        clamp(\.dlFeedback, 0...1.2)                 // FDBK knobs (0.9 / 0.85 / 1.2)
        clamp(\.dlMix, 0...1)
        clamp(\.dlSteps, 4...32, whole: true)
        clamp(\.dlTaps, 1...16, whole: true)
        clamp(\.dlDecay, 0.3...1)
        clamp(\.dlFilter, 500...20000)               // 500...18000 and 1000...20000: union
        clamp(\.dlDrive, 0.5...3)
        clamp(\.dlTone, 0...1)
        clamp(\.dlLfoRate, 0...10)
        clamp(\.dlLfoDepth, 0...0.5)
        clamp(\.dlChip, 0...3, whole: true)          // four chip options
        clamp(\.dlBands, 2...4, whole: true)
        clamp(\.dlBase, 10...1000)
        clamp(\.dlSpread, 0...500)
        clamp(\.dlTilt, 0.5...1.5)
        clamp(\.dlShift, -24...24, whole: true)      // semitone menu
        clamp(\.dlGrain, 20...120)
        clamp(\.dlFreq, 40...2000)
        clamp(\.dlPreset, 0...3, whole: true)        // Unison / Fifth / Metal / Custom
        clamp(\.dlLoss, 0.8...0.9999)
        clamp(\.dlImpedance, 1...4)
        clamp(\.dlDivEuclid, divs, whole: true)      // index into DelayDivision.all
        clamp(\.dlDivBBD, divs, whole: true)
        clamp(\.dlDivPitch, divs, whole: true)

        // ReverbSection.swift
        clamp(\.reverbType, 0...6, whole: true)      // none + 6 types in the picker
        clamp(\.rvSize, 0.1...4.0)                   // 0.1...3 / 0.2...2 / 0.1...4 / 0.3...2: union
        clamp(\.rvPredelay, 0...100)
        clamp(\.rvDecay, 0.1...20)                   // per-type 0.1...20 down to 0.3...8: union
        clamp(\.rvDamping, 0...1)
        clamp(\.rvDiffusion, 0...1)
        clamp(\.rvLowCut, 20...500)
        clamp(\.rvHighCut, 1000...20000)
        clamp(\.rvMix, 0...1)
        clamp(\.rvTension, 0...1)
        clamp(\.rvBounce, 0...1)
        clamp(\.rvTone, 0...1)                       // Spring TONE
        clamp(\.rvModalTone, 20...4000)              // Modal TONE
        clamp(\.rvDrive, 0.5...3)
        clamp(\.rvMod, 0...1)
        clamp(\.rvDensity, 0...1)
        clamp(\.rvGrain, 20...500)
        clamp(\.rvPitch, -12...12)
        clamp(\.rvSpread, 0...1)
        clamp(\.rvModes, 0...4, whole: true)         // Bell / Bar / Plate / Cymbal / Custom
        clamp(\.rvInharm, 0...1)
        return s
    }
}

/// Menu-driven filter selection. The SLOPE jump (spec 2026-10-19-filter-character,
/// Clarification 6) lives here and is called only by the MODEL and VOICE
/// menu bindings, never by preset load, session restore, sound-preset
/// paste, pattern paste or undo, so a saved LADDER at 12 dB reopens at 12.
extension TrackFXUIState {
    /// The slope a model/voice is natively built for: LADDER and DIODE 24 dB
    /// (1), CLIP 12 dB (0); SVF has no native slope (nil, leave SLOPE alone).
    static func nativeSlope(model: Double, voice: Double) -> Double? {
        switch Int(model) {
        case 1: return 1
        case 2: return voice == 1 ? 1 : 0
        default: return nil
        }
    }

    /// The state after the user picks `model` in the MODEL menu.
    func selectingModel(_ model: Double) -> TrackFXUIState {
        guard model != filterModel else { return self }
        var s = self
        s.filterModel = model
        if let slope = Self.nativeSlope(model: model, voice: s.filterVoice) { s.filterSlope = slope }
        return s
    }

    /// The state after the user picks `voice` in the VOICE menu.
    func selectingVoice(_ voice: Double) -> TrackFXUIState {
        guard voice != filterVoice else { return self }
        var s = self
        s.filterVoice = voice
        if let slope = Self.nativeSlope(model: s.filterModel, voice: voice) { s.filterSlope = slope }
        return s
    }
}
