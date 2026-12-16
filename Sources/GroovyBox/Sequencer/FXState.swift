import Foundation
import GroovyDSP

/// The UI-side filter / crush / stutter controls of one lane
/// (`TrackFXUIState.toFXState`, `SequencerEngine.setTrackFX(state:)`).
/// The audio state (crush hold, stutter buffer and positions) lives in the
/// C++ chain (`TrackFXChain`, `gdsp_fx_*`).
struct FXState {
    // Filter
    var filterOn: Bool = false
    var filterType: Int = 0       // 0=LP, 1=HP, 2=BP, 3=NOTCH
    var filterFreq: Float = 1000
    var filterRes: Float = 2.0
    var filterDrive: Float = 0
    var filterModel: Int = 0      // GDSP_FILTER_MODEL_*: 0=SVF, 1=LADDER, 2=SCREAM
    var filterSlope: Int = 0      // GDSP_FILTER_SLOPE_*: 0=12 dB, 1=24 dB
    var filterBass: Float = 1     // ladder and scream: 1 holds the passband under resonance
    var filterVoice: Int = 0      // GDSP_FILTER_VOICE_* (scream only): 0=CLIP, 1=DIODE

    // Bit crusher
    var crushOn: Bool = false
    var crushRate: Int = 1
    var crushBits: Int = 16

    // Stutter
    var stutterOn: Bool = false
    var stutterLen: Int = 4

    /// This state with filter, crush and stutter switched off and every
    /// setting kept (filter model, slope, bass and voice included, so a
    /// ladder or scream filter does not engine-fade on un-bypass). The
    /// engine stores this for a bypassed lane.
    func bypassed() -> FXState {
        var s = self
        s.filterOn = false
        s.crushOn = false
        s.stutterOn = false
        return s
    }

    /// Copy the controls from `state`. See `applyControls(_:)`.
    mutating func applyControls(from state: FXState) {
        applyControls(state.controls)
    }
}

/// The UI-owned filter / crush / stutter controls of an `FXState`: what
/// the UI thread hands to the audio thread, as their C struct (`gdsp`,
/// `GDSPFXControls`) through `SequencerEngine`'s per-track and master
/// `TripleBuffer<GDSPFXControls>`, adopted by the C++ chain
/// (`TrackFXChain.adopt`, `gdsp_fx_adopt_controls`) at the top of
/// `renderBlock`. Plain values only (no arrays or classes), so a copy is
/// free and holds nothing the writer could release.
struct FXControls: Equatable, Sendable {
    var filterOn: Bool
    var filterType: Int
    var filterFreq: Float
    var filterRes: Float
    var filterDrive: Float
    var filterModel: Int
    var filterSlope: Int
    var filterBass: Float
    var filterVoice: Int
    var crushOn: Bool
    var crushRate: Int
    var crushBits: Int
    var stutterOn: Bool
    var stutterLen: Int
}

extension FXState {
    /// The UI-owned controls of this state.
    var controls: FXControls {
        FXControls(
            filterOn: filterOn, filterType: filterType, filterFreq: filterFreq,
            filterRes: filterRes, filterDrive: filterDrive, filterModel: filterModel,
            filterSlope: filterSlope, filterBass: filterBass, filterVoice: filterVoice,
            crushOn: crushOn, crushRate: crushRate, crushBits: crushBits,
            stutterOn: stutterOn, stutterLen: stutterLen)
    }

    /// Copy the controls `c`. The live path adopts in C++
    /// (`gdsp_fx_adopt_controls`, which also restarts the stutter capture
    /// on a length change); this runs on no render path.
    mutating func applyControls(_ c: FXControls) {
        filterOn = c.filterOn
        filterType = c.filterType
        filterFreq = c.filterFreq
        filterRes = c.filterRes
        filterDrive = c.filterDrive
        filterModel = c.filterModel
        filterSlope = c.filterSlope
        filterBass = c.filterBass
        filterVoice = c.filterVoice
        crushOn = c.crushOn
        crushRate = c.crushRate
        crushBits = c.crushBits
        stutterOn = c.stutterOn
        stutterLen = c.stutterLen
    }
}

extension FXControls {
    /// The controls of a fresh `FXState()`.
    static let defaults = FXState().controls

    /// These controls with filter, crush and stutter switched off and every
    /// setting kept (see `FXState.bypassed()`).
    func bypassed() -> FXControls {
        var c = self
        c.filterOn = false
        c.crushOn = false
        c.stutterOn = false
        return c
    }

    /// From the C struct the C++ chain adopts (Bools as 0 / 1).
    init(_ c: GDSPFXControls) {
        self.init(
            filterOn: c.filterOn != 0, filterType: Int(c.filterType), filterFreq: c.filterFreq,
            filterRes: c.filterRes, filterDrive: c.filterDrive, filterModel: Int(c.filterModel),
            filterSlope: Int(c.filterSlope), filterBass: c.filterBass, filterVoice: Int(c.filterVoice),
            crushOn: c.crushOn != 0, crushRate: Int(c.crushRate), crushBits: Int(c.crushBits),
            stutterOn: c.stutterOn != 0, stutterLen: Int(c.stutterLen))
    }

    /// The C struct (`GDSPFXControls`): Bools as 0 / 1, every `Int` through
    /// `Int32(clamping:)`, so a corrupt preset's out-of-range value clamps
    /// instead of trapping at publish.
    var gdsp: GDSPFXControls {
        GDSPFXControls(
            filterOn: filterOn ? 1 : 0, filterType: Int32(clamping: filterType),
            filterFreq: filterFreq, filterRes: filterRes, filterDrive: filterDrive,
            filterModel: Int32(clamping: filterModel), filterSlope: Int32(clamping: filterSlope),
            filterBass: filterBass, filterVoice: Int32(clamping: filterVoice),
            crushOn: crushOn ? 1 : 0, crushRate: Int32(clamping: crushRate),
            crushBits: Int32(clamping: crushBits),
            stutterOn: stutterOn ? 1 : 0, stutterLen: Int32(clamping: stutterLen))
    }
}

/// Plain-value snapshot of a C++ lane for tests (`TrackFXChain.cppProbe`):
/// the adopted controls plus the stutter and crush positions. Control
/// fields read through (`snapshot.filterFreq`).
@dynamicMemberLookup
struct FXAudioSnapshot: Equatable, Sendable {
    let controls: FXControls
    let stutterCaptured: Bool
    let stutterCaptureCount: Int
    let stutterPos: Int
    let crushCounter: Int

    /// Positions default to a fresh lane's (nothing captured).
    init(controls: FXControls, stutterCaptured: Bool = false, stutterCaptureCount: Int = 0,
         stutterPos: Int = 0, crushCounter: Int = 0) {
        self.controls = controls
        self.stutterCaptured = stutterCaptured
        self.stutterCaptureCount = stutterCaptureCount
        self.stutterPos = stutterPos
        self.crushCounter = crushCounter
    }

    subscript<T>(dynamicMember keyPath: KeyPath<FXControls, T>) -> T {
        controls[keyPath: keyPath]
    }
}

/// Read-only view of one track's LFO offsets (normalised knob space,
/// bipolar), one per `ModTarget`. Points into a `ModOffsetTable` row;
/// `.zero` reads 0 everywhere. Copying is free and never allocates.
/// Only valid while the owning table is alive -- read it within the
/// block it was handed out for.
struct FXModulation: @unchecked Sendable {
    private let storage: UnsafePointer<Double>?

    init(storage: UnsafePointer<Double>?) {
        self.storage = storage
    }

    static let zero = FXModulation(storage: nil)

    /// The row as the C++ reads it (`GDSPFXBlock.modRow`,
    /// `gdsp_fx_filter_targets`); nil for `.zero`.
    var row: UnsafePointer<Double>? { storage }

    @inline(__always)
    subscript(_ target: ModTarget) -> Double {
        guard let storage else { return 0 }
        return storage[target.index]
    }

    /// True if any offset in the row is non-zero (cheap skip).
    var hasAnyOffset: Bool {
        guard let storage else { return false }
        for i in 0..<ModTarget.count where storage[i] != 0 { return true }
        return false
    }
}

enum FXProcessor {

    /// The filter bank targets for one block: base knobs plus LFO offsets,
    /// from the C seam `gdsp_fx_filter_targets`, the computation the audio
    /// runs every block (portable libm follow-up, R-1), so a primed or
    /// exported filter (`FilterBank.primeTracks`, `ExportSnapshot`) starts
    /// on exactly the audio's targets. For the curved FX targets
    /// `ModTarget.modulated` (Foundation) no longer feeds any audio or prime
    /// path (display only); the linear mix targets (`computeMixRamps`) still
    /// use it on the audio thread, where it calls no libm. Setup only; never
    /// on the audio thread.
    static func filterParams(controls c: FXControls, modulation: FXModulation?) -> GDSPFilterParams {
        var cc = c.gdsp
        var p = GDSPFilterParams()
        gdsp_fx_filter_targets(&cc, modulation?.row, &p, nil)
        return p
    }
}
