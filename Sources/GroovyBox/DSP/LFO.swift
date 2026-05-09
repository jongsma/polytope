import Foundation

/// Low-Frequency Oscillator shape options. Used by the modulation
/// system's 4 global LFOs to drive parameter modulation.
enum LFOShape: String, CaseIterable, Codable, Sendable {
    case sine, triangle, saw, square, sampleHold

    var displayName: String {
        switch self {
        case .sine:       return "Sine"
        case .triangle:   return "Triangle"
        case .saw:        return "Saw"
        case .square:     return "Square"
        case .sampleHold: return "S&H"
        }
    }
}

/// LFO rate source. Free-running uses `rateHz` directly. Sync derives
/// effective Hz from the active BPM and `division` per audio block.
enum LFORateMode: String, Codable, Sendable {
    case free, sync
}

/// Musical divisions exposed in sync mode. Straight only -- triplet
/// and dotted variants are deferred to a v0.9+ musical-time pass.
enum LFODivision: String, CaseIterable, Codable, Sendable {
    case bars4, bars2, bars1
    case half, quarter, eighth, sixteenth, thirtySecond

    var displayName: String {
        switch self {
        case .bars4:        return "4 bars"
        case .bars2:        return "2 bars"
        case .bars1:        return "1 bar"
        case .half:         return "1/2"
        case .quarter:      return "1/4"
        case .eighth:       return "1/8"
        case .sixteenth:    return "1/16"
        case .thirtySecond: return "1/32"
        }
    }

    /// Number of LFO cycles per quarter note. Multiply by `bpm / 60`
    /// to get Hz. Assumes 4/4 time signature (current app-wide).
    var cyclesPerBeat: Double {
        switch self {
        case .bars4:        return 1.0 / 16.0
        case .bars2:        return 1.0 / 8.0
        case .bars1:        return 1.0 / 4.0
        case .half:         return 1.0 / 2.0
        case .quarter:      return 1.0
        case .eighth:       return 2.0
        case .sixteenth:    return 4.0
        case .thirtySecond: return 8.0
        }
    }
}

/// Identifies a single modulation target. Slice B universe: 4 FX
/// params x 6 tracks = 24 targets. Future slices extend this enum
/// to cover more parameter classes.
enum LFOParamKind: String, CaseIterable, Codable, Sendable {
    case filterFreq, filterRes, crushRate, crushBits

    var displayName: String {
        switch self {
        case .filterFreq: return "Filter freq"
        case .filterRes:  return "Filter Q"
        case .crushRate:  return "Crush rate"
        case .crushBits:  return "Crush bits"
        }
    }
}

/// Identifier struct combining track and param. Used as the routing
/// key from binding -> audio-path slot.
struct LFOTarget: Codable, Sendable, Equatable, Hashable {
    var trackIndex: Int
    var kind: LFOParamKind
}

/// One slot in an LFO's destination list. Lists are dynamic (not
/// 4 fixed slots); bindings are appended and removed by index.
/// `Equatable` is id-inclusive: two bindings with same target/depth
/// but distinct ids compare unequal. Use `target == other.target` for
/// content-only checks.
struct LFOBinding: Codable, Sendable, Identifiable, Equatable {
    var id: UUID = UUID()
    var target: LFOTarget
    var depth: Double = 0.5    // 0...1 unipolar; bipolar deferred to a later slice
}

/// Low-Frequency Oscillator. Free-running, block-rate evaluated.
/// Carries a `bindings` list mapping it to per-track FX parameters.
/// Future slices add BPM-sync, phase offset, assign-mode UI, and
/// envelope followers atop the same routing model.
///
/// **Reference type with split observation.** `@Observable` on the
/// user-facing fields (`enabled` / `rateHz` / `shape` / `bindings` /
/// `rateMode` / `division` / `phaseOffset`) so SwiftUI's `@Bindable`
/// can round-trip popover changes correctly. `@ObservationIgnored`
/// on `phase` and `sampleHoldValue` so the audio thread can mutate
/// them ~200x/sec without firing SwiftUI invalidation.
///
/// Threading: UI thread writes the user-facing fields. Audio thread
/// reads those + mutates `phase` and `sampleHoldValue`. UI
/// never reads `phase` / `sampleHoldValue`. Single-aligned-property
/// reads/writes are atomic on Apple platforms; no locks needed.
@Observable
final class LFO: @unchecked Sendable {
    var enabled: Bool
    var rateHz: Double
    var shape: LFOShape

    /// Configured destinations. UI-enforced max of 4. Audio path
    /// applies all of them per block.
    var bindings: [LFOBinding] = []

    /// Rate source. `.free` uses `rateHz`; `.sync` derives Hz from
    /// BPM x `division` per audio block.
    var rateMode: LFORateMode = .free

    /// Active division when `rateMode == .sync`.
    var division: LFODivision = .quarter

    /// Cycle-fraction offset (0..1). Shifts the shape's read position
    /// without mutating the running `phase`, so edits don't snap the
    /// underlying counter.
    var phaseOffset: Double = 0

    /// Audio-thread-mutated. Observation deliberately suppressed.
    @ObservationIgnored
    var phase: Double

    /// Audio-thread-mutated. Observation deliberately suppressed.
    @ObservationIgnored
    var sampleHoldValue: Float

    init(enabled: Bool = false,
         rateHz: Double = 1.0,
         shape: LFOShape = .sine,
         phase: Double = 0,
         sampleHoldValue: Float = 0) {
        self.enabled = enabled
        self.rateHz = rateHz
        self.shape = shape
        self.phase = phase
        self.sampleHoldValue = sampleHoldValue
    }

    /// Advance phase by one audio block, return current bipolar
    /// output (-1...+1). Always advances phase even when
    /// `enabled == false` -- the gate is at the apply site so toggling
    /// on doesn't reset to a weird position.
    func tick(frames: Int, sampleRate: Double, bpm: Double) -> Float {
        let effectiveRateHz: Double
        switch rateMode {
        case .free: effectiveRateHz = rateHz
        case .sync: effectiveRateHz = (bpm / 60.0) * division.cyclesPerBeat
        }
        let advance = effectiveRateHz * Double(frames) / sampleRate
        let prevPhase = phase
        phase = (phase + advance).truncatingRemainder(dividingBy: 1.0)

        // phaseOffset shifts the read position only; `phase` keeps
        // advancing continuously regardless of offset edits.
        let outputPhase = (phase + phaseOffset).truncatingRemainder(dividingBy: 1.0)
        let prevOutputPhase = (prevPhase + phaseOffset).truncatingRemainder(dividingBy: 1.0)
        if shape == .sampleHold && outputPhase < prevOutputPhase {
            sampleHoldValue = Float.random(in: -1...1)
        }
        return shapeOutput(phase: outputPhase)
    }

    private func shapeOutput(phase: Double) -> Float {
        switch shape {
        case .sine:       return Float(sin(phase * 2 * .pi))
        case .triangle:   return Float(4 * abs(phase - 0.5) - 1)
        case .saw:        return Float(2 * phase - 1)
        case .square:     return phase < 0.5 ? -1 : 1
        case .sampleHold: return sampleHoldValue
        }
    }
}

extension LFOParamKind {
    /// Stable index for `ModulationMonitorState` slot computation.
    /// Distinct from the `String` rawValue (which orders alphabetically
    /// and would shift if cases are renamed).
    var rawIndex: Int {
        switch self {
        case .filterFreq: return 0
        case .filterRes:  return 1
        case .crushRate:  return 2
        case .crushBits:  return 3
        }
    }
}
