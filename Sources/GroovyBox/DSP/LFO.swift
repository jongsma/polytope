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

/// Low-Frequency Oscillator. Free-running, block-rate evaluated.
/// Slice A of the modulation system; subsequent slices add BPM-sync,
/// phase offset, and routing infrastructure.
///
/// **Reference type with split observation.** `LFO` is a class so the
/// audio thread and UI thread can write different properties on the
/// same instance without racing on a struct-copy-and-write-back.
/// `@Observable` on the user-facing fields (`enabled` / `rateHz` /
/// `shape`) lets the popover's bindings round-trip correctly --
/// without observation, the Toggle's visual state reverts after a
/// click because SwiftUI never confirms the underlying state changed.
/// `phase` and `sampleHoldValue` are `@ObservationIgnored` because
/// the audio thread mutates them ~200x/sec; firing SwiftUI
/// invalidation at that rate would hammer the main thread and
/// glitch audio.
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

    /// Audio-thread-mutated. Observation deliberately suppressed -- see
    /// the type-level doc comment.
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
