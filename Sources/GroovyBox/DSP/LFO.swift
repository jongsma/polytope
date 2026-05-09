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
/// user-facing fields (`enabled` / `rateHz` / `shape`) so SwiftUI's
/// `@Bindable` can round-trip popover changes correctly.
/// `@ObservationIgnored` on `phase` and `sampleHoldValue` so the
/// audio thread can mutate them ~200x/sec without firing SwiftUI
/// invalidation.
///
/// Threading: UI thread writes `enabled` / `rateHz` / `shape`. Audio
/// thread reads those + mutates `phase` and `sampleHoldValue`. UI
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
    func tick(frames: Int, sampleRate: Double) -> Float {
        let advance = rateHz * Double(frames) / sampleRate
        let prevPhase = phase
        phase = (phase + advance).truncatingRemainder(dividingBy: 1.0)
        // S&H re-rolls only on phase wrap.
        if shape == .sampleHold && phase < prevPhase {
            sampleHoldValue = Float.random(in: -1...1)
        }
        return shapeOutput()
    }

    private func shapeOutput() -> Float {
        switch shape {
        case .sine:       return Float(sin(phase * 2 * .pi))
        case .triangle:   return Float(4 * abs(phase - 0.5) - 1)
        case .saw:        return Float(2 * phase - 1)
        case .square:     return phase < 0.5 ? -1 : 1
        case .sampleHold: return sampleHoldValue
        }
    }
}
