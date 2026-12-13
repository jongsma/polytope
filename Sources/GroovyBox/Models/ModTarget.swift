import Foundation

/// Knob range and curve of one modulatable control, as the FX panel
/// draws it. Offsets live in this knob's normalised space.
struct ModKnob: Equatable, Sendable {
    let range: ClosedRange<Double>
    let curve: Double

    init(_ range: ClosedRange<Double>, curve: Double = 1) {
        self.range = range
        self.curve = curve
    }
}

/// One LFO-modulatable parameter of a track: a track FX knob or a mix
/// control. Raw values are persisted in presets (`LFOBinding.target.kind`),
/// so never rename one. The first four cases predate this type (they were
/// `LFOParamKind`) and keep their raw values and indices 0...3.
///
/// Audio-thread safe: `index`, `knob(...)` and `modulated(...)` are pure
/// switches and arithmetic, with no allocation.
enum ModTarget: String, CaseIterable, Codable, Sendable {
    // Filter / crush (legacy; order and raw values fixed)
    case filterFreq, filterRes, crushRate, crushBits
    // Stutter
    case stutterLen
    // Delay
    case dlMix, dlFeedback, dlTime, dlDivEuclid, dlDivBBD, dlDivPitch
    case dlDecay, dlFilter, dlDrive, dlTone, dlLfoRate, dlLfoDepth
    case dlBase, dlSpread, dlTilt, dlShift, dlGrain
    case dlFreq, dlLoss, dlImpedance
    // Reverb
    case rvMix, rvDecay, rvSize, rvPredelay, rvDamping, rvDiffusion
    case rvLowCut, rvHighCut, rvMod, rvDensity, rvGrain, rvPitch, rvSpread
    case rvDrive, rvInharm, rvTone, rvTension, rvBounce
    // Mix
    case gain, pan, panSpread
    // Synth parameter of the track's streamed engine. Which one is named
    // by `LFOTarget.param` and resolved to a voice-pool slot on the main
    // thread (`LFOTarget.synthSlot`); offsets go to `ModOffsetTable`'s
    // synth region, not the FX row.
    case synth
    // Filter drive (2026-10-17; appended so existing indices stay)
    case filterDrive
    // Ladder bass (2026-10-18; appended)
    case filterBass

    /// Literal so it is a compile-time constant (no lazy global init on
    /// the audio thread). `ModTargetTests.countMatches` pins it.
    static let count = 49

    enum Group: String, CaseIterable, Sendable {
        case filter, crush, stutter, delay, reverb, mix, sound

        var displayName: String {
            switch self {
            case .filter:  return "Filter"
            case .crush:   return "Crush"
            case .stutter: return "Stutter"
            case .delay:   return "Delay"
            case .reverb:  return "Reverb"
            case .mix:     return "Mix"
            case .sound:   return "Sound"
            }
        }
    }

    /// How the audio path applies an offset. `lineLength` targets move a
    /// delay-line read position and must glide (slew + fractional read).
    enum Behaviour: Sendable {
        case continuous, lineLength, stepped
    }

    /// Display names of `TrackFXUIState.delayType` / `reverbType` values,
    /// index = type (0 = off). Used by the grouped picker.
    static let delayTypeNames = ["Off", "Euclidean", "BBD", "Per-Band", "Pitch-Shift", "Waveguide"]
    static let reverbTypeNames = ["Off", "FDN", "Spring", "Diffusion", "Granular", "Plate", "Modal"]

    /// Pitch-Shift delay FDBK cap (the knob's top). Above 1 the loop runs
    /// away into a bounded wash; the C++ unit clamps to the same literal.
    static let pitchMaxFeedback = 1.2

    /// Targets whose audio path is wired. The picker hides the rest.
    static let implemented: Set<ModTarget> = Set(allCases)

    var isImplemented: Bool { Self.implemented.contains(self) }

    /// Position in `allCases`; slot index into `ModOffsetTable`.
    var index: Int {
        switch self {
        case .filterFreq: return 0
        case .filterRes: return 1
        case .crushRate: return 2
        case .crushBits: return 3
        case .stutterLen: return 4
        case .dlMix: return 5
        case .dlFeedback: return 6
        case .dlTime: return 7
        case .dlDivEuclid: return 8
        case .dlDivBBD: return 9
        case .dlDivPitch: return 10
        case .dlDecay: return 11
        case .dlFilter: return 12
        case .dlDrive: return 13
        case .dlTone: return 14
        case .dlLfoRate: return 15
        case .dlLfoDepth: return 16
        case .dlBase: return 17
        case .dlSpread: return 18
        case .dlTilt: return 19
        case .dlShift: return 20
        case .dlGrain: return 21
        case .dlFreq: return 22
        case .dlLoss: return 23
        case .dlImpedance: return 24
        case .rvMix: return 25
        case .rvDecay: return 26
        case .rvSize: return 27
        case .rvPredelay: return 28
        case .rvDamping: return 29
        case .rvDiffusion: return 30
        case .rvLowCut: return 31
        case .rvHighCut: return 32
        case .rvMod: return 33
        case .rvDensity: return 34
        case .rvGrain: return 35
        case .rvPitch: return 36
        case .rvSpread: return 37
        case .rvDrive: return 38
        case .rvInharm: return 39
        case .rvTone: return 40
        case .rvTension: return 41
        case .rvBounce: return 42
        case .gain: return 43
        case .pan: return 44
        case .panSpread: return 45
        case .synth: return 46
        case .filterDrive: return 47
        case .filterBass: return 48
        }
    }

    var group: Group {
        switch self {
        case .filterFreq, .filterRes, .filterDrive, .filterBass: return .filter
        case .crushRate, .crushBits: return .crush
        case .stutterLen: return .stutter
        case .gain, .pan, .panSpread: return .mix
        case .synth: return .sound
        case .dlMix, .dlFeedback, .dlTime, .dlDivEuclid, .dlDivBBD, .dlDivPitch,
             .dlDecay, .dlFilter, .dlDrive, .dlTone, .dlLfoRate, .dlLfoDepth,
             .dlBase, .dlSpread, .dlTilt, .dlShift, .dlGrain,
             .dlFreq, .dlLoss, .dlImpedance:
            return .delay
        default:
            return .reverb
        }
    }

    var behaviour: Behaviour {
        switch self {
        case .crushRate, .crushBits, .stutterLen,
             .dlDivEuclid, .dlDivBBD, .dlDivPitch, .dlShift, .rvPitch:
            return .stepped
        case .dlTime, .dlBase, .dlSpread, .dlFreq, .rvSize, .rvPredelay, .rvTension:
            // rvSize is line-length for Diffusion / FDN / Plate; Granular
            // treats it as a spawn range (continuous), see `ReverbGranular.cpp`.
            return .lineLength
        default:
            return .continuous
        }
    }

    var displayName: String {
        switch self {
        case .filterFreq: return "Filter freq"
        case .filterRes: return "Filter Q"
        case .filterDrive: return "Filter drive"
        case .filterBass: return "Filter bass"
        case .crushRate: return "Crush rate"
        case .crushBits: return "Crush bits"
        case .stutterLen: return "Stutter length"
        case .dlMix: return "Delay mix"
        case .dlFeedback: return "Delay feedback"
        case .dlTime: return "Delay time"
        case .dlDivEuclid, .dlDivBBD, .dlDivPitch: return "Delay time (sync)"
        case .dlDecay: return "Delay decay"
        case .dlFilter: return "Delay filter"
        case .dlDrive: return "Delay drive"
        case .dlTone: return "Delay tone"
        case .dlLfoRate: return "Delay LFO rate"
        case .dlLfoDepth: return "Delay LFO depth"
        case .dlBase: return "Delay base"
        case .dlSpread: return "Delay spread"
        case .dlTilt: return "Delay tilt"
        case .dlShift: return "Delay shift"
        case .dlGrain: return "Delay grain"
        case .dlFreq: return "Delay freq"
        case .dlLoss: return "Delay decay"
        case .dlImpedance: return "Delay impedance"
        case .rvMix: return "Reverb mix"
        case .rvDecay: return "Reverb decay"
        case .rvSize: return "Reverb size"
        case .rvPredelay: return "Reverb predelay"
        case .rvDamping: return "Reverb damping"
        case .rvDiffusion: return "Reverb diffusion"
        case .rvLowCut: return "Reverb low cut"
        case .rvHighCut: return "Reverb high cut"
        case .rvMod: return "Reverb mod"
        case .rvDensity: return "Reverb density"
        case .rvGrain: return "Reverb grain"
        case .rvPitch: return "Reverb pitch"
        case .rvSpread: return "Reverb spread"
        case .rvDrive: return "Reverb drive"
        case .rvInharm: return "Reverb inharmonicity"
        case .rvTone: return "Reverb tone"
        case .rvTension: return "Reverb tension"
        case .rvBounce: return "Reverb bounce"
        case .gain: return "Level"
        case .pan: return "Pan"
        case .panSpread: return "Pan spread"
        case .synth: return "Sound"
        }
    }

    /// The knob this target offsets for the given delay / reverb type, or
    /// nil when that type has no such control. Filter, crush, stutter and
    /// mix targets ignore the types. Values copied from DelaySection,
    /// ReverbSection, TrackFXSections, SoundEditor (LEVEL) and the mixer.
    func knob(delayType: Int = 0, reverbType: Int = 0) -> ModKnob? {
        switch self {
        case .filterFreq: return ModKnob(20...20000, curve: ParamCurve.exponential)
        case .filterRes: return ModKnob(0.5...20)
        case .filterDrive: return ModKnob(0...1)
        case .filterBass: return ModKnob(0...1)
        case .crushRate: return ModKnob(1...44)
        case .crushBits: return ModKnob(1...16)
        case .stutterLen: return ModKnob(1...16)
        case .gain: return ModKnob(0...1.5)
        case .pan: return ModKnob(-1...1)
        case .panSpread: return ModKnob(0...1)

        case .dlMix: return (1...5).contains(delayType) ? ModKnob(0...1) : nil
        case .dlFeedback:
            switch delayType {
            case 1, 2: return ModKnob(0...0.9)
            case 3: return ModKnob(0...0.85)
            case 4: return ModKnob(0...ModTarget.pitchMaxFeedback)
            default: return nil
            }
        case .dlTime:
            switch delayType {
            case 1: return ModKnob(10...250)
            case 2: return ModKnob(10...1365, curve: 2)
            case 4: return ModKnob(10...2000, curve: 2)
            default: return nil
            }
        case .dlDivEuclid: return delayType == 1 ? ModKnob(0...Double(DelayDivision.all.count - 1)) : nil
        case .dlDivBBD: return delayType == 2 ? ModKnob(0...Double(DelayDivision.all.count - 1)) : nil
        case .dlDivPitch: return delayType == 4 ? ModKnob(0...Double(DelayDivision.all.count - 1)) : nil
        case .dlDecay: return delayType == 1 ? ModKnob(0.3...1) : nil
        case .dlFilter:
            switch delayType {
            case 1, 3: return ModKnob(500...18000, curve: 2)
            case 4: return ModKnob(1000...20000, curve: 2)
            default: return nil
            }
        case .dlDrive: return (delayType == 2 || delayType == 5) ? ModKnob(0.5...3) : nil
        case .dlTone: return delayType == 2 ? ModKnob(0...1) : nil
        case .dlLfoRate: return delayType == 2 ? ModKnob(0...10) : nil
        case .dlLfoDepth: return delayType == 2 ? ModKnob(0...0.5) : nil
        case .dlBase: return delayType == 3 ? ModKnob(10...1000, curve: 2) : nil
        case .dlSpread: return delayType == 3 ? ModKnob(0...500) : nil
        case .dlTilt: return delayType == 3 ? ModKnob(0.5...1.5) : nil
        case .dlShift: return delayType == 4 ? ModKnob(-24...24) : nil
        case .dlGrain: return delayType == 4 ? ModKnob(20...120) : nil
        case .dlFreq: return delayType == 5 ? ModKnob(40...2000, curve: 2) : nil
        case .dlLoss: return delayType == 5 ? ModKnob(0.8...0.9999) : nil
        case .dlImpedance: return delayType == 5 ? ModKnob(1...4) : nil

        case .rvMix: return (1...6).contains(reverbType) ? ModKnob(0...1) : nil
        case .rvDecay:
            switch reverbType {
            case 1: return ModKnob(0.1...20, curve: 2)
            case 2: return ModKnob(0.5...8, curve: 2)
            case 3: return ModKnob(0.3...8, curve: 2)
            case 4: return ModKnob(0.5...10, curve: 2)
            case 5, 6: return ModKnob(0.3...10, curve: 2)
            default: return nil
            }
        case .rvSize:
            switch reverbType {
            case 1: return ModKnob(0.1...3)
            case 3: return ModKnob(0.2...2)
            case 4: return ModKnob(0.1...4)
            case 5: return ModKnob(0.3...2)
            default: return nil
            }
        case .rvPredelay: return reverbType == 1 ? ModKnob(0...100) : nil
        case .rvDamping:
            let has = reverbType == 1 || reverbType == 2 || reverbType == 3
                || reverbType == 5 || reverbType == 6
            return has ? ModKnob(0...1) : nil
        case .rvDiffusion:
            return (reverbType == 1 || reverbType == 3 || reverbType == 5) ? ModKnob(0...1) : nil
        case .rvLowCut:
            return (reverbType == 1 || reverbType == 3 || reverbType == 5)
                ? ModKnob(20...500, curve: 2) : nil
        case .rvHighCut: return (reverbType == 1 || reverbType == 3) ? ModKnob(1000...20000, curve: 2) : nil
        case .rvMod: return (reverbType == 3 || reverbType == 5) ? ModKnob(0...1) : nil
        case .rvDensity: return reverbType == 4 ? ModKnob(0...1) : nil
        case .rvGrain: return reverbType == 4 ? ModKnob(20...500) : nil
        case .rvPitch: return reverbType == 4 ? ModKnob(-12...12) : nil
        case .rvSpread: return reverbType == 4 ? ModKnob(0...1) : nil
        case .rvDrive: return (reverbType == 2 || reverbType == 6) ? ModKnob(0.5...3) : nil
        case .rvInharm: return reverbType == 6 ? ModKnob(0...1) : nil
        case .rvTone:
            switch reverbType {
            case 2: return ModKnob(0...1)
            case 6: return ModKnob(20...4000, curve: 2)
            default: return nil
            }
        case .rvTension: return reverbType == 2 ? ModKnob(0...1) : nil
        case .rvBounce: return reverbType == 2 ? ModKnob(0...1) : nil

        // Range and curve come from the engine's `paramRanges` and are
        // applied inside the voice pool, not through this table.
        case .synth: return nil
        }
    }

    /// `base` moved by `offset` in this knob's normalised space, clamped
    /// to the knob range, rounded for stepped targets. Returns `base`
    /// unchanged (bit for bit) when `offset == 0` or the type has no knob.
    /// Audio-thread safe.
    @inline(__always)
    func modulated(_ base: Double, by offset: Double,
                   delayType: Int = 0, reverbType: Int = 0) -> Double {
        guard offset != 0, let k = knob(delayType: delayType, reverbType: reverbType) else {
            return base
        }
        let n = ParamCurve.normalise(base, range: k.range, curve: k.curve)
        let v = ParamCurve.denormalise(n + offset, range: k.range, curve: k.curve)
        return behaviour == .stepped ? v.rounded() : v
    }

    /// `displayName` qualified with the delay type for targets that share
    /// a name across types ("Delay time (sync, BBD)", "Delay decay
    /// (Waveguide)"). The grouped picker does not need this (its per-type
    /// submenus disambiguate); the LFO binding row does.
    var qualifiedName: String {
        switch self {
        case .dlDivEuclid: return "Delay time (sync, \(Self.delayTypeNames[1]))"
        case .dlDivBBD: return "Delay time (sync, \(Self.delayTypeNames[2]))"
        case .dlDivPitch: return "Delay time (sync, \(Self.delayTypeNames[4]))"
        case .dlDecay: return "Delay decay (\(Self.delayTypeNames[1]))"
        case .dlLoss: return "Delay decay (\(Self.delayTypeNames[5]))"
        default: return displayName
        }
    }

    /// Label for an LFO binding row: `qualifiedName`, with " (inactive)"
    /// appended when the track's current FX setup does not use the target.
    func bindingRowLabel(in fx: TrackFXUIState) -> String {
        isActive(in: fx) ? qualifiedName : qualifiedName + " (inactive)"
    }

    /// True when this target is audible for the track's current FX setup.
    /// Filter / crush / stutter count as active even when bypassed (binding
    /// auto-enables them); delay / reverb targets need the matching type,
    /// and the time knobs follow the type's SYNC toggle.
    func isActive(in fx: TrackFXUIState) -> Bool {
        switch group {
        case .filter, .crush, .stutter, .mix:
            return true
        case .sound:
            // The resolved slot decides (`LFOTarget.synthSlot`).
            return true
        case .reverb:
            return knob(reverbType: Int(fx.reverbType)) != nil
        case .delay:
            let dt = Int(fx.delayType)
            guard knob(delayType: dt) != nil else { return false }
            let synced: Bool
            switch dt {
            case 1: synced = fx.dlSyncEuclid
            case 2: synced = fx.dlSyncBBD
            case 4: synced = fx.dlSyncPitch
            default: synced = false
            }
            switch self {
            case .dlTime: return !synced
            case .dlDivEuclid, .dlDivBBD, .dlDivPitch: return synced
            default: return true
            }
        }
    }
}
