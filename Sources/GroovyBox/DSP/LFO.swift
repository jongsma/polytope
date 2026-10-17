import Foundation

/// Pre-2026-10 name of `ModTarget`. Kept for one release so older call
/// sites and tests compile; new code uses `ModTarget`.
typealias LFOParamKind = ModTarget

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

extension LFOShape {
    /// Bipolar output (-1...1) at `phase` in 0..<1. The one evaluator for
    /// both the audio thread (`LFO.tick`) and the panel preview, so the
    /// display cannot drift from the sound. `held` is the current
    /// sample-and-hold level, used only by `.sampleHold`.
    func output(phase: Double, held: Double) -> Double {
        switch self {
        case .sine:       return sin(phase * 2 * .pi)
        case .triangle:   return 4 * abs(phase - 0.5) - 1
        case .saw:        return 2 * phase - 1
        case .square:     return phase < 0.5 ? -1 : 1
        case .sampleHold: return held
        }
    }
}

/// LFO rate source. Free-running uses `rateHz` directly. Sync derives
/// its phase from the sequencer's step-grid position and `division`
/// (see `LFO.tick`), so it stays locked to the grid.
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

/// Identifier struct combining track and modulation target. Used as the
/// routing key from binding -> audio-path slot.
///
/// `param` names the synth parameter key for `kind == .synth` (nil for
/// every other kind). `synthSlot` is its index in the track engine's
/// GroovyDSP slot order, resolved on the main thread by
/// `SequencerEngine.resolveSynthSlots()`; -1 means unresolved or the
/// engine lacks the key (the binding is kept but inactive). `synthEngine`
/// is the GroovyDSP engine id (`GDSP_ENGINE_*`) the slot was resolved
/// for, 0 (NONE) while unresolved: the LFO pass tags the track's offset
/// row with it, and the voice pool applies the row only to voices of that
/// engine (B2 ruling J), so a slot index never lands on another engine's
/// slot during an engine switch. Both are transient: not persisted and
/// not part of equality, so a binding keeps its identity across engine
/// switches. Set them together (`StreamedEngines.resolve`).
struct LFOTarget: Codable, Sendable, Equatable, Hashable {
    var trackIndex: Int
    var kind: ModTarget
    var param: String?
    var synthSlot: Int = -1
    var synthEngine: Int32 = 0

    init(trackIndex: Int, kind: ModTarget, param: String? = nil) {
        self.trackIndex = trackIndex
        self.kind = kind
        self.param = param
    }

    private enum CodingKeys: String, CodingKey {
        case trackIndex, kind, param
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackIndex = try c.decode(Int.self, forKey: .trackIndex)
        kind = try c.decode(ModTarget.self, forKey: .kind)
        param = try c.decodeIfPresent(String.self, forKey: .param)
    }

    /// `param` is written only when non-nil, so FX bindings encode exactly
    /// as they did before synth targets existed.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(trackIndex, forKey: .trackIndex)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(param, forKey: .param)
    }

    /// Change the target kind. Leaving `.synth` clears `param`; choosing
    /// `.synth` sets the param key. Callers then run
    /// `SequencerEngine.resolveSynthSlots()`.
    mutating func setKind(_ newKind: ModTarget, param newParam: String? = nil) {
        kind = newKind
        param = newKind == .synth ? newParam : nil
        synthSlot = -1
        synthEngine = 0
    }

    /// Label for an LFO binding row. Synth targets read
    /// "<paramTitle> (Sound)", with " (inactive)" while no slot resolves.
    func rowLabel(fx: TrackFXUIState, paramTitle: String?) -> String {
        guard kind == .synth else { return kind.bindingRowLabel(in: fx) }
        let title = paramTitle ?? param.map(StreamedEngines.fullTitle(for:)) ?? "Sound"
        return synthSlot < 0 ? "\(title) (Sound) (inactive)" : "\(title) (Sound)"
    }

    static func == (a: LFOTarget, b: LFOTarget) -> Bool {
        a.trackIndex == b.trackIndex && a.kind == b.kind && a.param == b.param
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(trackIndex)
        hasher.combine(kind)
        hasher.combine(param)
    }
}

/// Whether an LFO swings both ways around the knob (bipolar) or only
/// from the knob towards `amount` (unipolar). Per LFO (spec decision).
enum LFOPolarity: String, CaseIterable, Codable, Sendable {
    case bipolar, unipolar

    var displayName: String { self == .bipolar ? "BI" : "UNI" }

    /// Offset in normalised knob space for LFO output `output` (-1...1)
    /// and a signed binding `amount`. Bipolar: knob -|a| ... knob +|a|.
    /// Unipolar: knob ... knob + a (a < 0 goes down from the knob).
    func contribution(output: Double, amount: Double) -> Double {
        switch self {
        case .bipolar: return output * amount
        case .unipolar: return (output + 1) / 2 * amount
        }
    }
}

/// One slot in an LFO's destination list. Lists are dynamic (not
/// 4 fixed slots); bindings are appended and removed by index.
/// `Equatable` is id-inclusive: two bindings with the same target and
/// amount but distinct ids compare unequal. Use `target == other.target`
/// for content-only checks.
struct LFOBinding: Codable, Sendable, Identifiable, Equatable {
    /// Amount of a new binding: a modest swing, not the whole range.
    static let defaultAmount = 0.15

    var id: UUID = UUID()
    var target: LFOTarget
    /// Signed reach in normalised knob space, -1...+1. See `LFOPolarity`.
    var amount: Double = LFOBinding.defaultAmount {
        didSet { amount = min(1, max(-1, amount)) }
    }

    /// Off mutes the binding without deleting it: it adds no modulation
    /// (live or export) and no halo reach, but still counts as bound and
    /// toward the 4-binding cap. Muting leaves `amount` alone.
    var enabled: Bool = true

    init(id: UUID = UUID(), target: LFOTarget, amount: Double = LFOBinding.defaultAmount,
         enabled: Bool = true) {
        self.id = id
        self.target = target
        self.amount = min(1, max(-1, amount))
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey { case id, target, amount, depth, enabled }

    /// Tolerant decode: `amount`, else the pre-2026-10-13 `depth`, else
    /// the default. A missing `id` gets a fresh one; a missing `enabled`
    /// (files before 2026-10-17) means on.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        target = try c.decode(LFOTarget.self, forKey: .target)
        let a = try c.decodeIfPresent(Double.self, forKey: .amount)
            ?? c.decodeIfPresent(Double.self, forKey: .depth)
            ?? LFOBinding.defaultAmount
        amount = min(1, max(-1, a.isFinite ? a : LFOBinding.defaultAmount))
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(target, forKey: .target)
        try c.encode(amount, forKey: .amount)
        try c.encode(enabled, forKey: .enabled)
    }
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

    /// Maximum bindings per LFO.
    static let maxBindings = 4

    /// Configured destinations. UI-enforced max of `maxBindings`. Audio
    /// path applies all of them per block.
    var bindings: [LFOBinding] = []

    /// Rate source. `.free` uses `rateHz`; `.sync` derives its phase
    /// from the grid position and `division` per audio block.
    var rateMode: LFORateMode = .free

    /// Active division when `rateMode == .sync`.
    var division: LFODivision = .quarter

    /// Cycle-fraction offset (0..1). Shifts the shape's read position
    /// without mutating the running `phase`, so edits don't snap the
    /// underlying counter.
    var phaseOffset: Double = 0

    /// Bipolar (both ways around the knob) or unipolar (knob towards
    /// each binding's amount). Read by the audio thread like `shape`.
    var polarity: LFOPolarity = .bipolar

    /// Audio-thread-mutated. Observation deliberately suppressed.
    @ObservationIgnored
    var phase: Double

    /// Audio-thread-mutated. Observation deliberately suppressed.
    @ObservationIgnored
    var sampleHoldValue: Float

    /// Audio-thread-mutated: the unwrapped cycle count of the last grid
    /// tick (synced LFOs with a grid), nil before the first one. Lets
    /// `tick` see how far a block advanced when it spans whole cycles.
    @ObservationIgnored
    var lastGridCycles: Double?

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
    ///
    /// `gridSteps` is the sequencer's position at the end of this block in
    /// sixteenth steps since transport start (fractional). A synced LFO
    /// with a grid derives its phase from it instead of accumulating, so
    /// it stays locked to the rounded step grid and cannot drift:
    /// `phase = frac(gridSteps * cyclesPerBeat / 4)`. Without a grid (nil)
    /// it falls back to accumulating from the exact BPM. Free-rate LFOs
    /// ignore `gridSteps`.
    func tick(frames: Int, sampleRate: Double, bpm: Double, gridSteps: Double? = nil) -> Float {
        let prevPhase = phase
        // Cycles this block advanced (unwrapped); 0 when unknown.
        var advance = 0.0
        switch rateMode {
        case .free:
            advance = rateHz * Double(frames) / sampleRate
            phase = (phase + advance).truncatingRemainder(dividingBy: 1.0)
        case .sync:
            if let gridSteps {
                let cycles = gridSteps * division.cyclesPerBeat / 4.0
                if let last = lastGridCycles { advance = cycles - last }
                lastGridCycles = cycles
                phase = cycles - cycles.rounded(.down)
            } else {
                lastGridCycles = nil
                advance = (bpm / 60.0) * division.cyclesPerBeat * Double(frames) / sampleRate
                phase = (phase + advance).truncatingRemainder(dividingBy: 1.0)
            }
        }

        // phaseOffset shifts the read position only; `phase` keeps
        // advancing continuously regardless of offset edits.
        let outputPhase = (phase + phaseOffset).truncatingRemainder(dividingBy: 1.0)
        let prevOutputPhase = (prevPhase + phaseOffset).truncatingRemainder(dividingBy: 1.0)
        // A wrap draws; so does a block of a whole cycle or more, whose
        // wrapped phase can land at or past where it started.
        if shape == .sampleHold && (outputPhase < prevOutputPhase || advance >= 1) {
            sampleHoldValue = Float.random(in: -1...1)
        }
        return shapeOutput(phase: outputPhase)
    }

    private func shapeOutput(phase: Double) -> Float {
        Float(shape.output(phase: phase, held: Double(sampleHoldValue)))
    }
}
