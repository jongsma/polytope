import Foundation

enum Const {
    static let tracks = ["kick", "snare", "hihat", "openhat", "clap", "bass"]
    static let steps = 16
    static let maxSteps = 64
    /// Pattern slots in the bank (pads 1..16).
    static let patternCount = 16
    static let sampleRate = 44100
    /// Song mode: most rows in a song, and most passes one row repeats.
    static let songMaxRows = 128
    static let songMaxRepeats = 64

    static let trackLabels: [String: String] = [
        "kick": "KICK", "snare": "SNARE", "hihat": "HIHAT",
        "openhat": "OPEN", "clap": "CLAP", "bass": "BASS"
    ]

    static let grooveStyles: [String: [Double]] = [
        "Straight": Array(repeating: 0.0, count: 16),
        "Swing 55%": Array(repeating: [0.0, 0.05, 0.0, 0.05], count: 4).flatMap { $0 },
        "Swing 65%": Array(repeating: [0.0, 0.12, 0.0, 0.12], count: 4).flatMap { $0 },
        "Shuffle": Array(repeating: [0.0, 0.16, 0.0, 0.16], count: 4).flatMap { $0 },
    ]

    static let bassNotes: [String: Double] = [
        "C1": 32.70, "D1": 36.71, "E1": 41.20, "F1": 43.65,
        "G1": 49.00, "A1": 55.00, "B1": 61.74,
        "C2": 65.41, "D2": 73.42, "E2": 82.41, "F2": 87.31,
        "G2": 98.00, "A2": 110.0, "B2": 123.47,
        "C3": 130.81, "D3": 146.83, "E3": 164.81, "F3": 174.61,
        "G3": 196.00, "A3": 220.0, "B3": 246.94,
    ]

    static let bassNoteNames: [String] = [
        "C1", "D1", "E1", "F1", "G1", "A1", "B1",
        "C2", "D2", "E2", "F2", "G2", "A2", "B2",
        "C3", "D3", "E3", "F3", "G3", "A3", "B3",
    ]

    // MARK: - DSP Constants
    /// Pre-allocated stutter buffer capacity, in samples per channel.
    /// Caps the maximum stutter-loop duration: `stutterLen * stepSamples`
    /// is clamped to this. 176400 == 4 s at 44.1 kHz, which covers the
    /// full 16-step divide at 60 BPM and a ~half loop at 30 BPM.
    static let maxStutterSamples: Int = 176400

    static let softClipCeiling: Float = 0.98
    static let butterworthQ: Float = 0.707
    static let nyquistSafety: Float = 0.49
    static let safetyEpsilon: Float = 0.0001
    static let minDrive: Float = 0.01
    static let minDecay: Float = 0.0001

    // MARK: - Karplus-Strong Constants
    static let karplusMaxRenderRatio: Float = 0.80
    static let karplusBurstMaxLen = 384
    static let karplusBrightnessCutoff: Float = 0.45
    static let karplusBurstDecayRate: Float = 3.0
}
