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
