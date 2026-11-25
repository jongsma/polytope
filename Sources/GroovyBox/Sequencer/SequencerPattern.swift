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
    /// User choke group: 0 = none, 1...`ChokeGroups.count`. A hit that
    /// plays cuts off the other members of its group. Saved in presets;
    /// undoable, but not part of `TrackPatternState`, so paste does not
    /// carry it and Clear Pattern keeps it.
    var chokeGroup: Int
    /// MONO: a new hit cuts this track's previous hit (self-choke). Saved
    /// in presets; undoable; not part of `TrackPatternState`, so paste does
    /// not carry it and Clear Pattern keeps it.
    var mono: Bool
    /// How many of the `Const.maxSteps` entries play (1...`Const.maxSteps`).
    /// Shortening hides steps, lengthening brings them back (R1).
    var length: Int
    /// True: the track restarts at the master length's step 0 (plays
    /// `masterStep % length`); false (keep running): it plays
    /// `stepsElapsed % length` (R2).
    var resetAtMaster: Bool
    /// Note index per step (`StreamedEngines.resolveNoteIndex(notes[s])`),
    /// filled for every track at publish (`SequencerPattern.preparePublished`,
    /// A7) so the callback does no per-step string lookup. Empty on a
    /// pattern that never went through publish; the callback then falls
    /// back to resolving the note itself.
    var publishedNoteIndices: [Int] = []

    var label: String {
        if let dn = displayName, !dn.isEmpty { return dn }
        return Const.trackLabels[name] ?? name.uppercased()
    }

    /// Every per-step array is `Const.maxSteps` long; `length` (clamped to
    /// 1...`Const.maxSteps`) says how many play.
    init(name: String, length: Int = Const.steps) {
        let count = Const.maxSteps
        self.name = name
        self.steps = [Bool](repeating: false, count: count)
        self.velocities = [Float](repeating: Velocity.defaultStored, count: count)
        self.gain = 1.0
        self.muted = false
        self.soloed = false
        self.rhythmMode = .manual
        self.engine = SynthEngines.defaultEngines[name] ?? PitchSweepDrum()
        self.manualSteps = [Bool](repeating: false, count: count)
        self.panSpread = 0.6
        self.pan = 0
        self.timbreDrift = 0.15
        self.stemA = nil
        self.stemB = nil
        self.patternOffset = 0
        self.displayName = nil
        self.customColor = nil
        self.notes = [String](repeating: "C2", count: count)
        self.chokeGroup = ChokeGroups.defaultGroup(forTrack: name)
        self.mono = false
        self.length = min(max(length, 1), Const.maxSteps)
        self.resetAtMaster = false
    }
}

struct SequencerPattern {
    var tracks: [TrackState]
    var bpm: Double
    /// Groove offsets as fractions of a step, always `Const.maxSteps`
    /// entries (the style repeated, R6). The callback indexes it by
    /// `stepsElapsed % Const.maxSteps` (plan review 2).
    var grooveOffsets: [Double]
    /// Groove offsets in samples for this pattern's tempo. Valid only in a
    /// `PatternHandoff` slot, where it is computed at publish
    /// (`preparePublished`); on `PatternView.pending` it is stale or
    /// empty, so do not read it there.
    var grooveOffsetSamples: [Int] = []
    var groove: String
    /// Same-step rule for choke groups: true = the lower track (higher
    /// index) wins when two members hit on one step; false = both play.
    /// Mirrors the app-wide `Preferences.chokeSameStep`, pushed in by
    /// `PatternView.setChokeLowerWins`; not saved in presets.
    var chokeLowerWins: Bool = false
    /// `max(1, masterLength)` as of the last `preparePublished`, i.e.
    /// at publish. The callback reads only this (plan review 6); on
    /// `PatternView.pending` it may be stale.
    var publishedMasterLength: Int = Const.steps

    /// A pattern whose tracks all have length `trackLength`.
    init(trackLength: Int = Const.steps) {
        self.tracks = Const.tracks.map { TrackState(name: $0, length: trackLength) }
        self.bpm = 120.0
        self.grooveOffsets = []
        self.groove = "Swing 65%"
        setGroove("Swing 65%")
        self.publishedMasterLength = max(1, masterLength)
    }

    /// The longest track's length (at least 1). Index loop, no allocation.
    var masterLength: Int {
        var m = 1
        for i in 0..<tracks.count where tracks[i].length > m { m = tracks[i].length }
        return m
    }

    /// Everything the callback reads that is computed at publish: groove
    /// offset sample counts for the current BPM, the master length, and
    /// every track's `publishedNoteIndices`. `PatternHandoff` (at publish),
    /// `ExportSnapshot` and `OfflineRender` call it. Allocates; never on the
    /// audio thread.
    mutating func preparePublished(stepSamples: Int) {
        grooveOffsetSamples = grooveOffsets.map { Int($0 * Double(stepSamples)) }
        publishedMasterLength = max(1, masterLength)
        for t in tracks.indices {
            let notes = tracks[t].notes
            tracks[t].publishedNoteIndices = (0..<Const.maxSteps).map { s in
                s < notes.count ? StreamedEngines.resolveNoteIndex(notes[s]) : StreamedEngines.fallbackNoteIndex
            }
        }
    }

    /// Fill `grooveOffsets` from the style over `Const.maxSteps` entries.
    mutating func setGroove(_ name: String) {
        groove = name
        if let offsets = Const.grooveStyles[name], !offsets.isEmpty {
            grooveOffsets = (0..<Const.maxSteps).map { offsets[$0 % offsets.count] }
        } else {
            grooveOffsets = [Double](repeating: 0.0, count: Const.maxSteps)
        }
    }

    /// This pattern with every track's length cut to at most `steps` (the
    /// export "cut to steps" rule, R10 / plan review 9).
    func clampingLengths(to steps: Int) -> SequencerPattern {
        var p = self
        let cap = max(1, steps)
        for i in 0..<p.tracks.count where p.tracks[i].length > cap {
            p.tracks[i].length = cap
        }
        return p
    }

    /// The step a track of `length` plays at a master step: `-1` while
    /// stopped (`masterStep < 0`) or for an empty length; a resetting
    /// track plays `masterStep % length`, a keep-running one
    /// `stepsElapsed % length` (R2). Allocation-free (audio thread).
    static func trackStep(length: Int, resetAtMaster: Bool, masterStep: Int,
                          stepsElapsed: Int) -> Int {
        guard masterStep >= 0, length >= 1 else { return -1 }
        let base = resetAtMaster ? masterStep : stepsElapsed
        guard base >= 0 else { return -1 }
        return base % length
    }

    /// `trackStep` for track index `t`.
    func trackStep(_ t: Int, masterStep: Int, stepsElapsed: Int) -> Int {
        Self.trackStep(length: tracks[t].length, resetAtMaster: tracks[t].resetAtMaster,
                       masterStep: masterStep, stepsElapsed: stepsElapsed)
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
        isAudible(muted: track.muted, soloed: track.soloed)
    }

    /// `isAudible` for `tracks[trackIndex]`, read in place (the render
    /// callback's pass 1 copies no `TrackState`).
    func isAudible(trackIndex: Int) -> Bool {
        isAudible(muted: tracks[trackIndex].muted, soloed: tracks[trackIndex].soloed)
    }

    /// The one mute / solo rule both `isAudible` forms delegate to.
    private func isAudible(muted: Bool, soloed: Bool) -> Bool {
        guard !muted else { return false }
        return !anyTrackSoloed || soloed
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
        stepSamples = Self.stepSamples(bpm: bpm)
    }

    /// Samples per sixteenth step at `bpm`, rounded to whole samples.
    static func stepSamples(bpm: Double) -> Int {
        Int(round(Double(Const.sampleRate) * 60.0 / bpm / 4.0))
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
