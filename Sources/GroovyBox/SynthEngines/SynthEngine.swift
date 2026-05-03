import Foundation

protocol SynthEngine: Sendable {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }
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

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float]
}

extension SynthEngine {
    var discreteParams: [String: [String]] { [:] }
    var paramHelp: [String: String] { [:] }
    var isTonal: Bool { false }
    var group: String? { nil }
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

    static let defaultEngines: [String: any SynthEngine] = [
        "kick": PitchSweepDrum(),
        "snare": DualOscNoise(),
        "hihat": MetallicPartials(),
        "openhat": MetallicPartials(),
        "clap": LayeredTransient(),
        "bass": KarplusStrongEngine()
    ]
}
