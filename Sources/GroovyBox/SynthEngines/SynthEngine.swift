import Foundation

protocol SynthEngine: Sendable {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }
    /// Readout unit per param key, shown under the knob (`paramReadout`).
    /// No default: every engine declares a unit for every `paramRanges`
    /// key (`ParamUnitTests.everyParamHasAUnit`).
    var paramUnits: [String: ParamUnit] { get }
    /// Params with discrete labeled choices, rendered as menus instead of knobs.
    /// Key = param name, Value = ordered labels (index 0 = first value in range).
    var discreteParams: [String: [String]] { get }
    /// Tooltip help text per parameter key. Default empty -- engines
    /// providing per-knob tooltips populate this dict alongside
    /// `defaultParams`. Read by `SoundEditor` and passed into the
    /// underlying `KnobView.help` parameter.
    var paramHelp: [String: String] { get }
    /// True if the engine responds to `params["note_hz"]` for pitch.
    /// False for percussion engines. Drives the UI tonal/percussion marker
    /// and future pitch-editor visibility logic.
    var isTonal: Bool { get }
    /// Optional grouping key for the engine pulldown. Engines that share a
    /// non-nil `group` value are nested under a sub-menu titled with that
    /// value. `nil` engines render as flat top-level entries.
    var group: String? { get }
    /// GroovyDSP engine id (`GDSP_ENGINE_*`): the engine plays live
    /// through the streaming voice pool. 0 (`GDSP_ENGINE_NONE`, the
    /// default) = the engine does not stream and its track is silent.
    var streamKind: Int32 { get }

    /// Seeded render: the fidelity reference for streamed ports, and the
    /// render every test uses (`SeededRenderTests` guards it). Two renders
    /// with the same seed are identical. Noise stream k of `seed` matches
    /// the C++ voice's stream k where the engine is ported stream for
    /// stream; engines without noise ignore the seed.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float]
}

extension SynthEngine {
    var discreteParams: [String: [String]] { [:] }
    var paramHelp: [String: String] { [:] }
    var isTonal: Bool { false }
    var group: String? { nil }
    var streamKind: Int32 { 0 }

    /// Self-seeding render: draws a random voice seed per call, so every
    /// call sounds a little different (wanted in the app). Tests must use
    /// the seeded render instead (`SeededRenderTests.noUnseededRenderInTests`).
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    /// Clamp `params` into this engine's `paramRanges`. Preset and sound
    /// files are shared between users and their synth params are decoded
    /// unclamped, while many engines convert params with `Int(...)` before
    /// clamping (which traps on huge or non-finite values). Non-finite
    /// values become the engine default (or the range's lower bound);
    /// finite values are clamped; keys without a `paramRanges` entry are
    /// dropped (e.g. a crafted `note_hz` on an engine that does not range
    /// it; the step note supplies the pitch at render time).
    func sanitisedParams(_ params: [String: Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (key, value) in params {
            guard let range = paramRanges[key] else { continue }
            if value.isFinite {
                out[key] = min(max(value, range.lowerBound), range.upperBound)
            } else {
                out[key] = defaultParams[key] ?? range.lowerBound
            }
        }
        return out
    }
}

enum SynthEngines {
    static let all: [any SynthEngine] = [
        PitchSweepDrum(),
        DualOscNoise(),
        MetallicPartials(),
        LayeredTransient(),
        KarplusStrongEngine(),
        ModalEngine(),
        FM2OpEngine(),
        FM4OpEngine(),
        WaveguideEngine(),
        VosimEngine(),
        PulsarEngine(),
        StochasticEngine(),
        PhaseDistEngine(),
        ScannedEngine()
    ]

    /// Engines that are not in the picker (`all`) but can still be on a
    /// track: QuindarTone, which only a CAPCOM rename selects.
    static let hidden: [any SynthEngine] = [QuindarTone()]

    /// The engine called `name`, picker or hidden; nil if unknown. Use for
    /// restoring a saved track, so a CAPCOM track reloads as QuindarTone.
    static func named(_ name: String) -> (any SynthEngine)? {
        all.first { $0.name == name } ?? hidden.first { $0.name == name }
    }

    static let defaultEngines: [String: any SynthEngine] = [
        "kick": PitchSweepDrum(),
        "snare": DualOscNoise(),
        "hihat": MetallicPartials(),
        "openhat": MetallicPartials(),
        "clap": LayeredTransient(),
        "bass": KarplusStrongEngine()
    ]
}
