import Foundation

/// One track's rhythm in one pattern: everything that says which steps
/// play and how (steps, velocities, manual steps, notes, rhythm mode and
/// its settings, stems, rotation, length, reset-at-master). The kit
/// (engine, params, FX, gain, pan, mute, choke group, ...) stays in
/// `TrackState`, one copy for all patterns.
struct TrackRhythm: Equatable {
    var steps: [Bool]
    var velocities: [Float]
    var manualSteps: [Bool]
    var notes: [String]
    var rhythmMode: RhythmMode
    var stemA: [Bool]?
    var stemB: [Bool]?
    var patternOffset: Int
    var length: Int
    var resetAtMaster: Bool
    /// Note index per step, as `TrackState.publishedNoteIndices`. Filled
    /// when the row is stored (`setRhythm`, `selectPattern`) and at
    /// `preparePublished`; empty on a row that went through neither.
    var publishedNoteIndices: [Int]

    /// An empty row (R9): every step off at the default velocity, notes
    /// C2, Manual, no stems, no rotation, keep running; `length` clamped to
    /// 1...`Const.maxSteps`. Equals the rhythm of a fresh `TrackState`.
    init(empty length: Int) {
        let count = Const.maxSteps
        self.steps = [Bool](repeating: false, count: count)
        self.velocities = [Float](repeating: Velocity.defaultStored, count: count)
        self.manualSteps = [Bool](repeating: false, count: count)
        self.notes = [String](repeating: "C2", count: count)
        self.rhythmMode = .manual
        self.stemA = nil
        self.stemB = nil
        self.patternOffset = 0
        self.length = min(max(length, 1), Const.maxSteps)
        self.resetAtMaster = false
        self.publishedNoteIndices = []
    }

    /// The rhythm fields of `track`.
    init(_ track: TrackState) {
        self.steps = track.steps
        self.velocities = track.velocities
        self.manualSteps = track.manualSteps
        self.notes = track.notes
        self.rhythmMode = track.rhythmMode
        self.stemA = track.stemA
        self.stemB = track.stemB
        self.patternOffset = track.patternOffset
        self.length = track.length
        self.resetAtMaster = track.resetAtMaster
        self.publishedNoteIndices = track.publishedNoteIndices
    }

    /// Write the rhythm fields into `track`; the kit fields stay.
    func apply(to track: inout TrackState) {
        track.steps = steps
        track.velocities = velocities
        track.manualSteps = manualSteps
        track.notes = notes
        track.rhythmMode = rhythmMode
        track.stemA = stemA
        track.stemB = stemB
        track.patternOffset = patternOffset
        track.length = length
        track.resetAtMaster = resetAtMaster
        track.publishedNoteIndices = publishedNoteIndices
    }

    /// True when any step within `length` is on.
    var hasSteps: Bool {
        let n = min(length, steps.count)
        for s in 0..<max(0, n) where steps[s] { return true }
        return false
    }

    /// Equality of the rhythm fields only: `publishedNoteIndices` is a
    /// derived cache, so a row with resolved indices equals the same row
    /// without them.
    static func == (a: TrackRhythm, b: TrackRhythm) -> Bool {
        a.steps == b.steps && a.velocities == b.velocities
            && a.manualSteps == b.manualSteps && a.notes == b.notes
            && a.rhythmMode == b.rhythmMode && a.stemA == b.stemA && a.stemB == b.stemB
            && a.patternOffset == b.patternOffset && a.length == b.length
            && a.resetAtMaster == b.resetAtMaster
    }

    /// True when both stems are present (a multi-stem track).
    var isMultiStem: Bool { stemA != nil && stemB != nil }

    /// Fill `publishedNoteIndices` from `notes`. Allocates; UI thread.
    mutating func resolveNoteIndices() {
        publishedNoteIndices = SequencerPattern.resolvedNoteIndices(notes)
    }
}

/// One pattern of the bank: a `TrackRhythm` per track (`Const.tracks`
/// order) and its master length as of the last publish.
struct PatternRhythm: Equatable {
    var tracks: [TrackRhythm]
    /// `max(1, masterLength)` as of the last `preparePublished` (or when
    /// the row was stored). The callback reads only this.
    var publishedMasterLength: Int

    /// The longest track's length (at least 1). Index loop, no allocation.
    var masterLength: Int {
        var m = 1
        for i in 0..<tracks.count where tracks[i].length > m { m = tracks[i].length }
        return m
    }

    /// Equality of the rows only: `publishedMasterLength` is derived at
    /// publish, like the rows' note indices.
    static func == (a: PatternRhythm, b: PatternRhythm) -> Bool {
        a.tracks == b.tracks
    }

    /// True when any track has a step on.
    var hasContent: Bool { tracks.contains { $0.hasSteps } }

    /// A pattern of empty rows, every track `trackLength` long (R9), with
    /// its note indices resolved, so a publish need not resolve them.
    static func empty(trackLength: Int) -> PatternRhythm {
        let tracks = Const.tracks.map { _ in TrackRhythm(empty: trackLength) }
        var r = PatternRhythm(tracks: tracks, publishedMasterLength: 1)
        r.prepareStored()
        return r
    }

    /// Fill every row's note indices and the published master length.
    mutating func prepareStored() {
        for t in tracks.indices { tracks[t].resolveNoteIndices() }
        publishedMasterLength = max(1, masterLength)
    }
}

/// The pattern bank on `SequencerPattern` (R1). On `PatternView.pending`
/// the rhythm fields of `tracks` are the selected pattern's working copy
/// and `patterns[selectedPattern]` is never authoritative: go through
/// `rhythm(at:)`, `setRhythm(_:at:)`, `selectPattern(_:)` and
/// `syncSelectedRhythm()`. In a published slot (after `preparePublished`)
/// the whole bank is in sync.
extension SequencerPattern {
    /// Pattern `i`'s rhythm: the selected one built from `tracks`, the
    /// others from the bank.
    /// `i` is clamped to the bank.
    func rhythm(at index: Int) -> PatternRhythm {
        let i = clampedPatternIndex(index)
        if i == selectedPattern {
            return PatternRhythm(tracks: tracks.map { TrackRhythm($0) },
                                 publishedMasterLength: max(1, masterLength))
        }
        return patterns[i]
    }

    /// Store `r` as pattern `i`: into `tracks` for the selected one, into
    /// the bank (with its note indices resolved) for the others.
    mutating func setRhythm(_ r: PatternRhythm, at i: Int) {
        guard i >= 0, i < patterns.count else { return }
        if i == selectedPattern {
            for t in tracks.indices where t < r.tracks.count {
                r.tracks[t].apply(to: &tracks[t])
            }
        } else {
            var stored = r
            stored.prepareStored()
            patterns[i] = stored
        }
    }

    /// Store the working copy in the bank and load pattern `i` (clamped to
    /// 0..<`Const.patternCount`) into `tracks`. The kit stays.
    mutating func selectPattern(_ i: Int) {
        let target = clampedPatternIndex(i)
        guard target != selectedPattern else { return }
        syncSelectedRhythm()
        patterns[selectedPattern].prepareStored()
        let r = patterns[target]
        for t in tracks.indices where t < r.tracks.count {
            r.tracks[t].apply(to: &tracks[t])
        }
        selectedPattern = target
    }

    /// Copy the working copy (`tracks`' rhythm fields) into
    /// `patterns[selectedPattern]`.
    mutating func syncSelectedRhythm() {
        patterns[selectedPattern] = rhythm(at: selectedPattern)
    }

    /// True when track `t` has stems in any of the patterns (R6).
    func anyPatternMultiStem(track t: Int) -> Bool {
        for i in patterns.indices {
            if i == selectedPattern {
                if t < tracks.count, tracks[t].stemA != nil, tracks[t].stemB != nil { return true }
            } else if t < patterns[i].tracks.count, patterns[i].tracks[t].isMultiStem {
                return true
            }
        }
        return false
    }

    /// Names of the tracks that have stems in any pattern (R6): the
    /// tracks whose streamed setup carries the drifted stem-B params.
    var multiStemTrackNames: Set<String> {
        var out = Set<String>()
        for t in tracks.indices where anyPatternMultiStem(track: t) { out.insert(tracks[t].name) }
        return out
    }

    /// Track `t`'s rhythm in each of the patterns (bank order; the
    /// selected one from the working copy). Allocates; UI thread.
    func trackRhythms(track t: Int) -> [TrackRhythm] {
        guard t >= 0, t < tracks.count else { return [] }
        return patterns.indices.map { i in
            i == selectedPattern ? TrackRhythm(tracks[t])
                : (t < patterns[i].tracks.count ? patterns[i].tracks[t] : TrackRhythm(empty: Const.steps))
        }
    }

    /// True when pattern `i` (clamped) has any step on; the selected one
    /// reads the working copy. No allocation.
    func hasContent(pattern index: Int) -> Bool {
        let i = clampedPatternIndex(index)
        guard i == selectedPattern else { return patterns[i].hasContent }
        for t in tracks.indices {
            let n = min(tracks[t].length, tracks[t].steps.count)
            for s in 0..<max(0, n) where tracks[t].steps[s] { return true }
        }
        return false
    }

    /// New Session / Init (R9): select pattern 0 (the working copy goes
    /// into the bank first, so pattern 1 keeps its rhythm), make patterns
    /// 2..16 empty at `trackLength` and drop the queue. The kit stays.
    mutating func resetBank(trackLength: Int) {
        selectPattern(0)
        for i in patterns.indices where i != 0 {
            patterns[i] = PatternRhythm.empty(trackLength: trackLength)
        }
        queuedPattern = -1
    }

    /// A load's reset (Review I8): every pattern empty at `trackLength`,
    /// pattern 1 (index 0) selected, the queue dropped. Unlike
    /// `resetBank` the working copy is *not* stored anywhere: the caller
    /// writes pattern 1's rhythm into `tracks` next. The kit stays.
    mutating func clearBankForLoad(trackLength: Int) {
        for i in patterns.indices {
            patterns[i] = PatternRhythm.empty(trackLength: trackLength)
        }
        selectedPattern = 0
        queuedPattern = -1
    }

    /// Pattern `i`'s master length (`i` clamped); the selected one reads
    /// `tracks`.
    func masterLength(ofPattern index: Int) -> Int {
        let i = clampedPatternIndex(index)
        return i == selectedPattern ? masterLength : patterns[i].masterLength
    }

    /// `i` clamped to 0..<`patterns.count`.
    func clampedPatternIndex(_ i: Int) -> Int {
        min(max(i, 0), patterns.count - 1)
    }

    /// Note index per step for `notes`, `Const.maxSteps` long. Allocates.
    static func resolvedNoteIndices(_ notes: [String]) -> [Int] {
        (0..<Const.maxSteps).map { s in
            s < notes.count ? StreamedEngines.resolveNoteIndex(notes[s]) : StreamedEngines.fallbackNoteIndex
        }
    }
}

/// Index of the song row with id `id` in `slot`'s song, -1 when gone. A
/// linear scan of at most `Const.songMaxRows` rows, read in place through
/// the slot pointer (no local copy of `rows`); allocation-free.
func songRowIndex(slot: UnsafeMutablePointer<SequencerPattern>, id: Int) -> Int {
    let count = slot.pointee.song.rows.count
    var i = 0
    while i < count {
        if slot.pointee.song.rows[i].id == id { return i }
        i += 1
    }
    return -1
}

/// The end-of-pass decision (R14 and song mode). Acts only when the
/// playing pattern (`position.pattern`) has just reached its wrap, i.e.
/// the pattern-local step `stepsElapsed - patternStart` is a positive
/// multiple of its `publishedMasterLength`, and never after the song end
/// (S18):
/// 1. a song plays but the slot is in PATTERN mode: leave the song (the
///    pattern keeps looping, row mutes end), then the PATTERN rule;
/// 2. no song plays and the slot is in SONG mode with rows: the song
///    starts at the row of `songStartRowID` (row 0 when gone);
/// 3. a song plays: the next pass of the playing row (re-found by id, S2;
///    repeats compared live, S3; a changed row pattern starts from its
///    step 1, S4), else the next row, row 0 with LOOP, or the song end;
///    an empty song ends;
/// 4. PATTERN mode: a queued pattern that names another valid pattern
///    starts here, from its step 1.
/// Reads the slot in place; allocation-free (audio thread).
func advanceAtWrap(slot: UnsafeMutablePointer<SequencerPattern>,
                   position: inout SequencerPosition) {
    if position.songEnded { return }
    let playing = position.pattern
    guard playing >= 0, playing < slot.pointee.patterns.count else { return }
    let local = position.localElapsed
    guard local > 0,
          local % max(1, slot.pointee.patterns[playing].publishedMasterLength) == 0 else { return }

    let songMode = slot.pointee.songMode
    if position.songActive && !songMode {
        position.songActive = false
        position.rowMuteMask = 0
    } else if !position.songActive && songMode && !slot.pointee.song.rows.isEmpty {
        let start = songRowIndex(slot: slot, id: slot.pointee.songStartRowID)
        position.enterSong(slot: slot, atRow: max(0, start))
        return
    } else if position.songActive {
        advanceSongRow(slot: slot, position: &position)
        return
    }

    let queued = slot.pointee.queuedPattern
    guard queued >= 0, queued < Const.patternCount, queued != playing else { return }
    position.pattern = queued
    position.patternStart = position.stepsElapsed
}

/// Rule 3 of `advanceAtWrap`: a pass of the playing row has just ended.
private func advanceSongRow(slot: UnsafeMutablePointer<SequencerPattern>,
                            position: inout SequencerPosition) {
    let count = slot.pointee.song.rows.count
    guard count > 0 else {
        position.songEnded = true
        return
    }
    let found = songRowIndex(slot: slot, id: position.songRowID)
    position.songPass += 1
    var next = position.songRowIndex
    if found >= 0 {
        position.songRowIndex = found
        if position.songPass < slot.pointee.song.rows[found].repeats {
            let p = min(max(slot.pointee.song.rows[found].pattern, 0),
                        max(0, slot.pointee.patterns.count - 1))
            if p != position.pattern {
                position.pattern = p
                position.patternStart = position.stepsElapsed
            }
            return
        }
        next = found + 1
    }
    // `enterSong` loops to row 0 or ends the song past the last row.
    position.enterSong(slot: slot, atRow: next)
}
