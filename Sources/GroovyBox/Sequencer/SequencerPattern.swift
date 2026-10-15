import Foundation

struct TrackState {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var gain: Float
    var muted: Bool
    var soloed: Bool
    var rhythmMode: RhythmMode
    var engine: any SynthEngine
    var manualSteps: [Bool]
    var panSpread: Float
    /// Static stereo pan for single-stem voices (-1 = full left, 0 = centre,
    /// +1 = full right). Multi-stem tracks use `panSpread` instead and the
    /// audio thread ignores `pan` while stems are active.
    var pan: Float
    var timbreDrift: Float
    var stemA: [Bool]?
    var stemB: [Bool]?
    var patternOffset: Int
    var displayName: String?
    /// Custom track-pill / chrome colour as a hex RGB string ("#FF6B35").
    /// `nil` = use the active theme's `trackColor(name)`.
    var customColor: String?
    /// Per-step note for tonal engines. Populated for every track even
    /// when the engine is percussion (so flipping the engine to tonal
    /// without losing pitch state works), but only the audio thread
    /// reads it when `engine.isTonal` is true.
    var notes: [String]

    var label: String {
        if let dn = displayName, !dn.isEmpty { return dn }
        return Const.trackLabels[name] ?? name.uppercased()
    }

    init(name: String, stepCount: Int) {
        self.name = name
        self.steps = [Bool](repeating: false, count: stepCount)
        self.velocities = [Float](repeating: 1.0, count: stepCount)
        self.gain = 1.0
        self.muted = false
        self.soloed = false
        self.rhythmMode = .manual
        self.engine = SynthEngines.defaultEngines[name] ?? PitchSweepDrum()
        self.manualSteps = [Bool](repeating: false, count: stepCount)
        self.panSpread = 0.6
        self.pan = 0
        self.timbreDrift = 0.15
        self.stemA = nil
        self.stemB = nil
        self.patternOffset = 0
        self.displayName = nil
        self.customColor = nil
        self.notes = [String](repeating: "C2", count: stepCount)
    }
}

struct SequencerPattern {
    var stepCount: Int
    var tracks: [TrackState]
    var bpm: Double
    var grooveOffsets: [Double]
    var grooveOffsetSamples: [Int] = []
    var groove: String

    init(stepCount: Int = 16) {
        self.stepCount = stepCount
        self.tracks = Const.tracks.map { TrackState(name: $0, stepCount: stepCount) }
        self.bpm = 120.0
        self.grooveOffsets = Const.grooveStyles["Swing 65%"]
            ?? [Double](repeating: 0.0, count: stepCount)
        self.groove = "Swing 65%"
    }

    /// Recompute groove offset sample counts for the current BPM.
    /// Call after BPM changes or groove style changes.
    mutating func recomputeGrooveSamples(stepSamples: Int) {
        grooveOffsetSamples = grooveOffsets.map { Int($0 * Double(stepSamples)) }
    }

    mutating func setStepCount(_ count: Int) {
        let clamped = min(max(count, 1), Const.maxSteps)
        stepCount = clamped
        for i in 0..<tracks.count {
            tracks[i].steps = resized(tracks[i].steps, to: clamped, default: false)
            tracks[i].velocities = resized(tracks[i].velocities, to: clamped, default: 1.0)
            tracks[i].notes = resized(tracks[i].notes, to: clamped, default: "C2")
        }
        grooveOffsets = resized(grooveOffsets, to: clamped, default: 0.0)
    }

    mutating func setGroove(_ name: String) {
        groove = name
        if let offsets = Const.grooveStyles[name] {
            grooveOffsets = (0..<stepCount).map { offsets[$0 % offsets.count] }
        } else {
            grooveOffsets = [Double](repeating: 0.0, count: stepCount)
        }
    }

    func trackIndex(for name: String) -> Int? {
        tracks.firstIndex { $0.name == name }
    }

    /// True if at least one track has solo enabled. When any track is
    /// soloed, only soloed (and unmuted) tracks remain audible.
    var anyTrackSoloed: Bool {
        tracks.contains { $0.soloed }
    }

    /// Audibility check for the audio render thread. A track plays when
    /// it isn't muted and either no solo is active or it is itself soloed.
    func isAudible(_ track: TrackState) -> Bool {
        guard !track.muted else { return false }
        return !anyTrackSoloed || track.soloed
    }

    func resized<T>(_ array: [T], to count: Int, default value: T) -> [T] {
        if array.count >= count {
            return Array(array.prefix(count))
        }
        return array + [T](repeating: value, count: count - array.count)
    }
}

struct SequencerPosition {
    var step: Int = 0
    var sampleInStep: Int = 0
    var stepSamples: Int = 0
    /// Absolute sixteenth steps since transport start; does not wrap at
    /// the pattern length. `armForStart()` sets it to -1 together with
    /// `step = -1`, so the first boundary makes it 0 and `gridSteps` is 0
    /// at the first step's first sample. Synced LFOs and the LFO panel's
    /// bar position derive from it.
    var stepsElapsed: Int = 0

    mutating func reset(bpm: Double) {
        step = 0
        stepsElapsed = 0
        sampleInStep = 0
        stepSamples = Int(round(Double(Const.sampleRate) * 60.0 / bpm / 4.0))
    }

    /// Arm for transport start (after `reset(bpm:)`): the first callback
    /// block hits a step boundary at its first sample, which becomes step
    /// 0 and grid position 0. Keeps `step`, `stepsElapsed` and
    /// `sampleInStep` consistent so `gridSteps` starts at 0.
    mutating func armForStart() {
        step = -1
        stepsElapsed = -1
        sampleInStep = stepSamples
    }

    /// Fractional sixteenth steps since transport start after `frames`
    /// more samples at the current step length. Exact while steps are
    /// uniform; a tempo swap inside those frames makes it slightly off for
    /// that one call only, since the next call starts from the real
    /// position again.
    func gridSteps(afterFrames frames: Int) -> Double {
        guard stepSamples > 0 else { return Double(stepsElapsed) }
        return Double(stepsElapsed) + Double(sampleInStep + frames) / Double(stepSamples)
    }
}

struct Voice {
    var trackIndex: Int = 0
    var sample: SampleRef?
    var sampleCount: Int = 0
    var position: Int = 0
    var velocity: Float = 0
    var gain: Float = 0
    var pan: Float = 0
    var isActive: Bool = false
    var isFadingOut: Bool = false
    var fadeRemaining: Int = 0
    var triggerFrame: Int = 0
    /// Pan role for mix modulation: 0 single-stem (takes the pan delta),
    /// -1 stem A / +1 stem B (take +/- the pan-spread delta).
    var panRole: Float = 0
}

struct VoicePool {
    static let maxVoices = 24
    static let fadeSamples = 180

    var voices: [Voice] = (0..<maxVoices).map { _ in Voice() }

    var activeCount: Int {
        voices.count(where: { $0.isActive })
    }

    mutating func activate(trackIndex: Int, sample: SampleRef, velocity: Float, gain: Float, pan: Float = 0, panRole: Float = 0, triggerFrame: Int = 0) -> Int? {
        guard let idx = voices.firstIndex(where: { !$0.isActive }) else { return nil }
        voices[idx].trackIndex = trackIndex
        voices[idx].sample = sample
        voices[idx].sampleCount = sample.count
        voices[idx].position = 0
        voices[idx].velocity = velocity
        voices[idx].gain = gain
        voices[idx].pan = pan
        voices[idx].panRole = panRole
        voices[idx].isActive = true
        voices[idx].isFadingOut = false
        voices[idx].fadeRemaining = 0
        voices[idx].triggerFrame = triggerFrame
        return idx
    }

    /// Convenience overload for tests and callsites that still use raw [Float].
    @discardableResult
    mutating func activate(trackIndex: Int, sample: [Float], velocity: Float, gain: Float, pan: Float = 0, triggerFrame: Int = 0) -> Int? {
        activate(trackIndex: trackIndex, sample: SampleRef(sample), velocity: velocity, gain: gain, pan: pan, triggerFrame: triggerFrame)
    }

    mutating func deactivate(_ index: Int) {
        voices[index].isActive = false
    }

    mutating func fadeOut(trackIndex: Int) {
        for i in 0..<voices.count {
            if voices[i].isActive && voices[i].trackIndex == trackIndex && !voices[i].isFadingOut {
                voices[i].isFadingOut = true
                voices[i].fadeRemaining = VoicePool.fadeSamples
            }
        }
    }
}
