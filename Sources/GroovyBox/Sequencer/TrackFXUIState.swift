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
}

// MARK: - Audio-thread state conversion

extension TrackFXUIState {
    /// Build the audio-thread `FXState` for filter / crusher / stutter from
    /// the current UI snapshot. Used by both `FXPanel` and `ChannelStrip` to
    /// push bypass changes without duplicating the conversion.
    func toFXState() -> FXState {
        var s = FXState()
        s.filterOn = filterOn
        s.filterType = Int(filterType)
        s.filterFreq = Float(filterFreq)
        s.filterRes = Float(filterRes)
        s.recalculateFilter(sampleRate: Float(Const.sampleRate))
        s.crushOn = crushOn
        s.crushRate = Int(crushRate)
        s.crushBits = Int(crushBits)
        s.stutterOn = stutterOn
        s.stutterLen = Int(stutterLen)
        return s
    }

    /// Params dict for the active delay type (caller supplies BPM so the
    /// sync-locked types can convert their division to milliseconds).
    func delayParams(bpm: Double) -> [String: Double] {
        var params: [String: Double] = ["dl_mix": dlMix]
        switch Int(delayType) {
        case 1:
            params["dl_steps"] = dlSteps; params["dl_taps"] = dlTaps
            params["dl_time"] = dlSyncEuclid
                ? DelayDivision.msAt(index: Int(dlDivEuclid), bpm: bpm)
                : dlTime
            params["dl_feedback"] = dlFeedback
            params["dl_decay"] = dlDecay; params["dl_filter"] = dlFilter
        case 2:
            params["dl_time"] = dlSyncBBD
                ? DelayDivision.msAt(index: Int(dlDivBBD), bpm: bpm)
                : dlTime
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
                : dlTime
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
            params["rv_tone"] = rvTone; params["rv_modes"] = rvModes
            params["rv_inharm"] = rvInharm; params["rv_drive"] = rvDrive
        default: break
        }
        return params
    }
}

// MARK: - Push-group equality

/// FXPanel pushes three independent payloads to the engine
/// (filter/crush/stutter via `toFXState()`, delay via `delayParams`,
/// reverb via `reverbParams`). These groups let a single
/// `onChange(of:)` on the whole struct decide which pushes to fire.
/// Every stored field MUST appear in exactly one group --
/// `TrackFXGroupEqualityTests.groupsCoverAllFields` enforces this.
extension TrackFXUIState {
    static let fxGroupBools: [any WritableKeyPath<TrackFXUIState, Bool> & Sendable] = [
        \.filterOn, \.crushOn, \.stutterOn,
    ]
    static let fxGroupDoubles: [any WritableKeyPath<TrackFXUIState, Double> & Sendable] = [
        \.filterType, \.filterFreq, \.filterRes,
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
        \.rvModes, \.rvInharm,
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
