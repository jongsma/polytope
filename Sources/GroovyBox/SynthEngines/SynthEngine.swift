import Foundation

protocol SynthEngine: Sendable {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float]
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
        QuindarTone()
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
