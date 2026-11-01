import Foundation
import SwiftUI
import GroovyDSP

/// Lock-free hand-off of the edited pattern from the UI thread to the
/// render callback: a double buffer of two `SequencerPattern` slots in
/// stable storage plus two sequence numbers in C atomics.
///
/// - `published` (UI stores, release; audio loads, acquire): the newest
///   publish. Publish `n` lives in slot `n & 1`.
/// - `acknowledged` (audio stores, release, at the end of the callback
///   that adopted it; UI loads, acquire): the publish the callback plays.
///
/// The UI writes a slot only when `acknowledged == published`: the
/// callback then plays slot `published & 1` and never reads the other one
/// until the next publish, so the UI owns it. A publish made before that
/// marks the pattern `dirty`; `PatternView.flushPublish` (the 30 Hz meter
/// poll) publishes it once the callback has caught up, so the last edit
/// always arrives. The callback adopts `published` at a step boundary and
/// renders that slot in place; it never writes a slot, so a slot's old
/// arrays are only ever released here, on the UI thread, when the slot is
/// overwritten. Each slot carries its groove samples for its tempo, so the
/// callback does not compute them.
final class PatternHandoff: @unchecked Sendable {
    /// Two slots, allocated once; never moved or freed while in use.
    private let slots: UnsafeMutablePointer<SequencerPattern>
    /// [0] published, [1] acknowledged. Heap-allocated, so the C atomics
    /// always see the same address.
    private let atoms: UnsafeMutablePointer<GDSPAtomic>
    /// The newest publish (UI thread only).
    private var uiSeq: Int32 = 0
    /// True when an edit is waiting for the callback to catch up (UI
    /// thread only).
    private(set) var dirty = false

#if DEBUG
    /// Calls to `publish` (published or left dirty). Tests only.
    private(set) var publishCountForTesting = 0
#endif

    init(_ pattern: SequencerPattern) {
        slots = .allocate(capacity: 2)
        let ready = Self.withGroove(pattern)
        slots.initialize(to: ready)
        (slots + 1).initialize(to: ready)
        atoms = .allocate(capacity: 2)
        atoms.initialize(repeating: GDSPAtomic(v: 0), count: 2)
    }

    deinit {
        slots.deinitialize(count: 2)
        slots.deallocate()
        atoms.deallocate()
    }

    /// `pattern` with its groove samples computed for its own tempo, as
    /// the callback's step length will be after the swap.
    private static func withGroove(_ pattern: SequencerPattern) -> SequencerPattern {
        var p = pattern
        p.recomputeGrooveSamples(stepSamples: SequencerPosition.stepSamples(bpm: p.bpm))
        return p
    }

    // MARK: UI thread

    /// Hand `pattern` to the callback if it has acknowledged the previous
    /// publish, else mark it dirty. Returns true when published.
    @discardableResult
    func publish(_ pattern: SequencerPattern) -> Bool {
#if DEBUG
        publishCountForTesting += 1
#endif
        guard gdsp_atomic_load(atoms + 1) == uiSeq else {
            dirty = true
            return false
        }
        let next = uiSeq &+ 1
        // Replaces (and releases) the slot's old contents here.
        slots[Self.slotIndex(next)] = Self.withGroove(pattern)
        gdsp_atomic_store(atoms, next)
        uiSeq = next
        dirty = false
        return true
    }

    /// Make `pattern` the one the next callback plays, from slot 0. Only
    /// while the callback is not running (transport start); a paused
    /// callback (export) keeps its state and needs no reset.
    func reset(_ pattern: SequencerPattern) {
        slots[0] = Self.withGroove(pattern)
        uiSeq = 0
        dirty = false
        gdsp_atomic_store(atoms, 0)
        gdsp_atomic_store(atoms + 1, 0)
    }

    // MARK: Render thread

    /// The newest publish (acquire: its slot contents are visible).
    var published: Int32 { gdsp_atomic_load(atoms) }

    /// The publish the callback plays.
    var acknowledged: Int32 { gdsp_atomic_load(atoms + 1) }

    /// Release the slots other than `seq`'s to the UI (end of a callback).
    func acknowledge(_ seq: Int32) {
        gdsp_atomic_store(atoms + 1, seq)
    }

    /// The slot holding publish `seq`.
    func slot(_ seq: Int32) -> UnsafeMutablePointer<SequencerPattern> {
        slots + Self.slotIndex(seq)
    }

    private static func slotIndex(_ seq: Int32) -> Int { Int(seq & 1) }
}

/// One FX lane that can be bypassed: the master's filter / crush / stutter,
/// or one track's whole FX chain, keyed by track id (e.g. "kick").
enum FXBypassScope: Hashable {
    case master
    case track(String)
}

@Observable
final class PatternView: @unchecked Sendable {
    private(set) var pending: SequencerPattern

    /// How `pending` reaches the render callback (see `PatternHandoff`).
    let handoff: PatternHandoff

    // Synth params and ranges (for UI knobs, not used by audio thread)
    var params: [String: [String: Double]] = [:]

    /// Name of the loaded or last-saved pattern preset, shown in the
    /// window title. `nil` for an unsaved pattern. Restored with the last
    /// session; sound presets and randomise leave it alone.
    var presetName: String?

    /// Main-window title: the preset name, or the app name when unnamed.
    var windowTitle: String {
        let trimmed = presetName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Polytope" : trimmed
    }
    var paramRanges: [String: [String: ClosedRange<Double>]] = [:]

    /// Per-track FX panel UI state (filter/crusher/stutter, delay +
    /// knobs, reverb + knobs). Keyed by track name to match the
    /// existing `params` / `paramRanges` conventions. Populated lazily
    /// via `trackFX(_:)`.
    var trackFXUIState: [String: TrackFXUIState] = [:]

    /// Key of the master's filter / crush / stutter state in `trackFXUIState`.
    /// Not a track name; only those three groups are used.
    static let masterFXKey = "__master"

    /// The master lane's FX bypass (filter, crush, stutter). Not persisted.
    /// Change it through `SequencerEngine.setFXBypassed(_:scope: .master)`,
    /// which re-pushes; while it is true `SequencerEngine.setMasterFX`
    /// stores the state with those three switched off, so no push path makes
    /// the master audible. Read by UI-thread engine setters only, never by
    /// the render callback.
    var masterFXBypassed = false

    /// Track ids (e.g. "kick", never display labels) whose FX lane is
    /// bypassed. Not persisted. Change it through
    /// `SequencerEngine.setFXBypassed(_:scope:)`, which re-pushes; the engine
    /// setters gate every push for these lanes. Read by UI-thread engine
    /// setters only, never by the render callback.
    var fxBypassedTracks: Set<String> = []

    /// Whether `scope`'s FX lane is bypassed.
    func isFXBypassed(_ scope: FXBypassScope) -> Bool {
        switch scope {
        case .master: return masterFXBypassed
        case .track(let id): return fxBypassedTracks.contains(id)
        }
    }

    /// Called with the track name when an input to its timbre-drifted
    /// stem-B samples changes: the drift amount on a multi-stem track, or
    /// the track entering / leaving a multi-stem mode. SequencerEngine
    /// wires this to `StreamedSetupPublisher.invalidate`.
    @ObservationIgnored var onDriftInputsChanged: ((String) -> Void)?

    /// Called with the track name after PatternView itself replaces a
    /// track's engine (the CAPCOM rename easter egg). SequencerEngine wires
    /// this to the same post-switch work as `setEngine`: resolve synth LFO
    /// slots, republish the track's setup, clear its sound roll history.
    @ObservationIgnored var onEngineReplaced: ((String) -> Void)?

    /// Called before a pattern edit runs, so the undo history can save the
    /// state it changes. SequencerEngine wires this to `recordEdit`.
    @ObservationIgnored var onWillEdit: ((PatternEdit) -> Void)?

    /// Called after the outermost edit body has run, so the history can
    /// drop the step of an edit that changed nothing. SequencerEngine
    /// wires this to `finishEdit`.
    @ObservationIgnored var onDidEdit: (() -> Void)?

    /// `track`'s rhythm mode as the undo step of the edit in progress
    /// saved it: for a coalesced edit (one LENGTH drag), the mode from
    /// before its first change. SequencerEngine wires this to the newest
    /// undo step; nil without a history.
    @ObservationIgnored var coalescedBaseMode: ((String) -> RhythmMode?)?

    /// Coalesce key of the brush stroke in progress, set by the grid at
    /// stroke start and cleared at its end; one stroke is one undo step.
    @ObservationIgnored var strokeKey: String? {
        didSet { strokeCells = 0 }
    }

    /// Cells the stroke in progress has changed. A stroke that changed one
    /// cell (a click) is named "Toggle Step", a longer one "Brush".
    @ObservationIgnored private var strokeCells = 0

    /// Nesting depth of `edit`, so a mutator that calls another (brush ->
    /// convert to Manual) records once.
    @ObservationIgnored private var editDepth = 0

    /// Nesting depth of `batch` (every `edit` is one). While above 0,
    /// `publish()` only sets `publishDeferred`; the outermost exit
    /// publishes once.
    @ObservationIgnored private var batchDepth = 0
    @ObservationIgnored private var publishDeferred = false

    init(_ pattern: SequencerPattern = SequencerPattern()) {
        self.pending = pattern
        self.handoff = PatternHandoff(pattern)
    }

    /// Hand `pending` to the render callback; it plays it from the next
    /// step boundary. Every pattern mutation ends with this. If the
    /// callback has not yet taken the previous publish, the edit waits
    /// as dirty until `flushPublish`. Inside an `edit` or `batch` it only
    /// marks the publish as due: a compound edit publishes once, at its
    /// outermost exit, so the callback never plays an intermediate state
    /// (the hand-off has two slots, so a second publish in a row would
    /// wait as dirty while the first one played). UI thread only.
    func publish() {
        if batchDepth > 0 {
            publishDeferred = true
            return
        }
        handoff.publish(pending)
    }

    /// Run `body`, which may call several mutators, as one publish: the
    /// callback sees the pattern before or after it, never in between.
    /// Nests; `edit` runs its body through this. UI thread only.
    func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        if batchDepth == 0 && publishDeferred {
            publishDeferred = false
            handoff.publish(pending)
        }
    }

    /// Publish a dirty edit once the callback has caught up. Run by the
    /// 30 Hz meter poll (`SequencerEngine.pollAudioThread`). UI thread only.
    func flushPublish() {
        if handoff.dirty { handoff.publish(pending) }
    }

    /// Make `pending` the pattern the first step plays. Transport start
    /// only (the callback is not running). UI thread only.
    func resetHandoff() {
        handoff.reset(pending)
    }

    // MARK: - Read accessors for UI binding

    /// The longest track's length.
    var masterLength: Int { pending.masterLength }

    /// Length new and cleared tracks get (R20); seeded by `applyDefaults`,
    /// kept current by `setDefaultTrackLength`.
    var defaultTrackLength: Int = Const.steps

    /// Follow the "Default track length" preference: only the next new or
    /// cleared track takes it, the open session's lengths stay. Clamped to
    /// 1...`Const.maxSteps`.
    func setDefaultTrackLength(_ n: Int) {
        let clamped = min(max(n, 1), Const.maxSteps)
        if defaultTrackLength != clamped { defaultTrackLength = clamped }
    }

    /// How many of `track`'s steps play.
    func length(for track: String) -> Int {
        guard let idx = pending.trackIndex(for: track) else { return Const.steps }
        return pending.tracks[idx].length
    }

    /// True when `track` restarts with the master length.
    func resetsAtMaster(_ track: String) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        return pending.tracks[idx].resetAtMaster
    }

    /// The step `track` plays at a master step (-1 when stopped).
    func trackStep(_ track: String, masterStep: Int, stepsElapsed: Int) -> Int {
        guard let idx = pending.trackIndex(for: track) else { return -1 }
        return pending.trackStep(idx, masterStep: masterStep, stepsElapsed: stepsElapsed)
    }

    /// Set `track`'s length (clamped to 1...`Const.maxSteps`) as one undo
    /// step; repeated changes coalesce per track. Steps past the new length
    /// stay stored (hidden). A generated track is fitted to the new length
    /// (`RhythmMode.fitted(to:)`, R8) and regenerated; Manual keeps its
    /// arrays but drops stems kept from a migrated Polyrhythm.
    func setLength(_ n: Int, for track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let clamped = min(max(n, 1), Const.maxSteps)
        guard pending.tracks[idx].length != clamped else { return }
        edit(PatternEdit(name: "Track Length", tracks: [track],
                         coalesceKey: "length-\(track)", includesSound: false)) {
            pending.tracks[idx].length = clamped
            if isManual(trackIndex: idx) {
                let hadStems = dropKeptStems(trackIndex: idx)
                publish()
                if hadStems { onDriftInputsChanged?(track) }
            } else {
                // Fit from the mode the drag started with, so dragging
                // below Euclid K (or Polyrhythm's smaller N) and back
                // within one coalesced edit restores it.
                let current = pending.tracks[idx].rhythmMode
                if editDepth == 1, let base = coalescedBaseMode?(track), base.name == current.name {
                    pending.tracks[idx].rhythmMode = base.fitted(to: clamped)
                }
                regenerateSteps(trackIndex: idx)
            }
        }
    }

    /// Choose whether `track` restarts with the master length, as one undo
    /// step. No-op when unchanged.
    func setResetsAtMaster(_ on: Bool, for track: String) {
        guard let idx = pending.trackIndex(for: track),
              pending.tracks[idx].resetAtMaster != on else { return }
        edit(PatternEdit(name: "Track Reset", tracks: [track],
                         coalesceKey: nil, includesSound: false)) {
            pending.tracks[idx].resetAtMaster = on
            publish()
        }
    }

    /// BPM value; changes trigger pattern swap but do NOT resync BPM-locked delays.
    /// App code changing tempo should go through SequencerEngine.setBPM, which also
    /// resyncs delay times. Direct writes to this property skip the resync.
    var bpm: Double {
        get { pending.bpm }
        set { pending.bpm = newValue; publish() }
    }
    var groove: String { pending.groove }

    /// Per-step note string for `track`. Defaults to all "C2" until the
    /// pitch editor writes to it.
    func notes(for track: String) -> [String] {
        guard let idx = pending.trackIndex(for: track) else { return [] }
        return pending.tracks[idx].notes
    }

    func setNote(track: String, step: Int, note: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        guard isPlayedStep(trackIndex: idx, step: step) else { return }
        guard pending.tracks[idx].notes[step] != note else { return }
        edit(PatternEdit(name: "Edit Note", tracks: [track],
                         coalesceKey: "pitch-\(track)", includesSound: false)) {
            pending.tracks[idx].notes[step] = note
            publish()
        }
    }

    // MARK: - Undo support

    /// Run a pattern edit: tell `onWillEdit` first, apply `body`, then
    /// tell `onDidEdit` (both for the outermost call only). The body is a
    /// `batch`: its publishes become one, at the outermost exit.
    func edit(_ e: PatternEdit, _ body: () -> Void) {
        let outermost = editDepth == 0
        if outermost { onWillEdit?(e) }
        editDepth += 1
        batch(body)
        editDepth -= 1
        if outermost { onDidEdit?() }
    }

    private var allTrackNames: [String] { pending.tracks.map(\.name) }

    /// `track`'s pattern as undo and copy/paste store it.
    func trackPattern(_ track: String) -> TrackPatternState? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        let t = pending.tracks[idx]
        return TrackPatternState(mode: t.rhythmMode, offset: t.patternOffset,
                                 steps: t.steps, manualSteps: t.manualSteps,
                                 velocities: t.velocities, notes: t.notes,
                                 length: t.length, resetAtMaster: t.resetAtMaster)
    }

    /// Write `state` to `track` exactly: the row is not regenerated, so
    /// unseeded generators (Drunk) get their old row back. Stems are
    /// rebuilt from the mode over the state's length. Arrays are kept at
    /// `Const.maxSteps`. Does not record; undo applies through this.
    func applyTrackPattern(_ track: String, _ state: TrackPatternState) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let wasMultiStem = isMultiStem(trackIndex: idx)
        let n = min(max(state.length, 1), Const.maxSteps)
        let m = Const.maxSteps
        let offset = max(0, min(n - 1, state.offset))
        pending.tracks[idx].length = n
        pending.tracks[idx].resetAtMaster = state.resetAtMaster
        pending.tracks[idx].rhythmMode = state.mode
        pending.tracks[idx].patternOffset = offset
        pending.tracks[idx].steps = pending.resized(state.steps, to: m, default: false)
        pending.tracks[idx].manualSteps = pending.resized(state.manualSteps, to: m, default: false)
        pending.tracks[idx].velocities = pending.resized(state.velocities, to: m, default: 1.0)
        pending.tracks[idx].notes = pending.resized(state.notes, to: m, default: "C2")
        if let multi = state.mode.multiStemResult() {
            pending.tracks[idx].stemA = generatedRow(multi.stemA, length: n, offset: offset)
            pending.tracks[idx].stemB = generatedRow(multi.stemB, length: n, offset: offset)
        } else {
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
        }
        publish()
        if isMultiStem(trackIndex: idx) != wasMultiStem { onDriftInputsChanged?(track) }
    }

    /// Empty `track`'s pattern: Manual mode, no steps, full velocities,
    /// C2 notes, no offset, the default length and keep running (R19).
    /// Engine, params and choke group stay.
    func clearPattern(_ track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        edit(PatternEdit(name: "Clear Pattern", tracks: [track],
                         coalesceKey: nil, includesSound: false)) {
            let wasMultiStem = clearRow(trackIndex: idx)
            publish()
            if wasMultiStem { onDriftInputsChanged?(track) }
        }
    }

    /// Reset one row the way Clear does; returns true when it had stems
    /// (the caller tells `onDriftInputsChanged` after publishing).
    private func clearRow(trackIndex idx: Int) -> Bool {
        let wasMultiStem = isMultiStem(trackIndex: idx)
        let n = Const.maxSteps
        pending.tracks[idx].rhythmMode = .manual
        pending.tracks[idx].patternOffset = 0
        pending.tracks[idx].length = min(max(defaultTrackLength, 1), Const.maxSteps)
        pending.tracks[idx].resetAtMaster = false
        pending.tracks[idx].steps = Array(repeating: false, count: n)
        pending.tracks[idx].manualSteps = Array(repeating: false, count: n)
        pending.tracks[idx].velocities = Array(repeating: 1.0, count: n)
        pending.tracks[idx].notes = Array(repeating: "C2", count: n)
        pending.tracks[idx].stemA = nil
        pending.tracks[idx].stemB = nil
        return wasMultiStem
    }

    /// Drop the stems a Manual row still carries (a migrated Polyrhythm,
    /// plan review 1), because the edit in progress writes the row.
    /// Returns true when it had some; the caller then calls
    /// `onDriftInputsChanged` after publishing.
    private func dropKeptStems(trackIndex idx: Int) -> Bool {
        guard isManual(trackIndex: idx), pending.tracks[idx].stemA != nil
                || pending.tracks[idx].stemB != nil else { return false }
        pending.tracks[idx].stemA = nil
        pending.tracks[idx].stemB = nil
        return true
    }

    /// True when `step` is one of the steps `track` plays (`0..<length`).
    /// Edits to cells past the end are ignored.
    private func isPlayedStep(trackIndex idx: Int, step: Int) -> Bool {
        step >= 0 && step < pending.tracks[idx].length && step < pending.tracks[idx].steps.count
    }

    // MARK: - Track accessors

    func steps(for track: String) -> [Bool] {
        guard let idx = pending.trackIndex(for: track) else { return [] }
        return pending.tracks[idx].steps
    }

    func velocities(for track: String) -> [Float] {
        guard let idx = pending.trackIndex(for: track) else { return [] }
        return pending.tracks[idx].velocities
    }

    func gain(for track: String) -> Float {
        guard let idx = pending.trackIndex(for: track) else { return 1.0 }
        return pending.tracks[idx].gain
    }

    func isStepActive(track: String, step: Int) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        return pending.tracks[idx].steps[step]
    }

    func velocity(track: String, step: Int) -> Double {
        guard let idx = pending.trackIndex(for: track) else { return 1.0 }
        return Double(pending.tracks[idx].velocities[step])
    }

    // MARK: - Mutations (each ends with publish(); once per outermost edit)

    func setStep(track: String, step: Int, active: Bool) {
        guard let idx = pending.trackIndex(for: track),
              isPlayedStep(trackIndex: idx, step: step) else { return }
        guard pending.tracks[idx].steps[step] != active else { return }
        edit(PatternEdit(name: "Edit Step", tracks: [track],
                         coalesceKey: "step-\(track)", includesSound: false)) {
            pending.tracks[idx].steps[step] = active
            publish()
        }
    }

    // MARK: - Brush, fill, shift

    /// The state a brush stroke decides paint vs erase from: Phase's
    /// source step for Phase rows, the step itself for every other row.
    func brushState(track: String, step: Int) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        if case .phase(let gen) = pending.tracks[idx].rhythmMode {
            return step < gen.source.count && gen.source[step]
        }
        guard step < pending.tracks[idx].steps.count else { return false }
        return pending.tracks[idx].steps[step]
    }

    /// Set one cell to `active` the way the brush does. No-op when the
    /// cell is already in that state (no write, no conversion). Phase
    /// rows edit their source; Manual rows set the step; any other
    /// generated row is converted to Manual first.
    func applyBrush(track: String, step: Int, active: Bool) {
        guard let idx = pending.trackIndex(for: track) else { return }
        guard brushState(track: track, step: step) != active,
              isBrushCell(trackIndex: idx, step: step) else { return }
        let e = strokeKey.map {
            strokeCells += 1
            return PatternEdit(name: strokeCells == 1 ? "Toggle Step" : "Brush",
                               tracks: allTrackNames, coalesceKey: $0, includesSound: false)
        } ?? PatternEdit(name: "Toggle Step", tracks: [track], coalesceKey: nil, includesSound: false)
        edit(e) {
            if case .phase(var gen) = pending.tracks[idx].rhythmMode {
                gen.source[step] = active
                pending.tracks[idx].rhythmMode = .phase(gen)
                regenerateSteps(trackIndex: idx)
                return
            }
            if !isManual(trackIndex: idx) {
                convertToManual(track: track)
            }
            // A migrated Manual row may still carry stems; this edit
            // writes the row, so they go (plan review 1).
            let hadStems = dropKeptStems(trackIndex: idx)
            pending.tracks[idx].steps[step] = active
            pending.tracks[idx].manualSteps = pending.tracks[idx].steps
            publish()
            if hadStems { onDriftInputsChanged?(track) }
        }
    }

    /// Flip one cell -- a one-cell brush stroke. Used by clicks, the
    /// Return key, and VoiceOver.
    func toggleCell(track: String, step: Int) {
        guard let idx = pending.trackIndex(for: track),
              isBrushCell(trackIndex: idx, step: step) else { return }
        edit(PatternEdit(name: "Toggle Step", tracks: [track], coalesceKey: nil, includesSound: false)) {
            applyBrush(track: track, step: step, active: !brushState(track: track, step: step))
        }
    }

    /// Turn a generated track into a Manual one that plays exactly what
    /// it showed: rotation baked into `steps`, offset 0, stems dropped.
    func convertToManual(track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        edit(PatternEdit(name: "Convert to Manual", tracks: [track],
                         coalesceKey: nil, includesSound: false)) {
            let wasMultiStem = isMultiStem(trackIndex: idx)
            pending.tracks[idx].rhythmMode = .manual
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
            pending.tracks[idx].patternOffset = 0
            pending.tracks[idx].manualSteps = pending.tracks[idx].steps
            publish()
            if wasMultiStem { onDriftInputsChanged?(track) }
        }
    }

    /// True when `step` is a cell the brush can set on this row: a played
    /// step (`0..<length`; cells past the end are inert), and for Phase
    /// rows also inside the source.
    private func isBrushCell(trackIndex idx: Int, step: Int) -> Bool {
        guard isPlayedStep(trackIndex: idx, step: step) else { return false }
        if case .phase(let gen) = pending.tracks[idx].rhythmMode {
            return step < gen.source.count
        }
        return true
    }

    /// Current pattern state of `track`, for randomise rolls and Back.
    func patternSnapshot(track: String) -> PatternSnapshot? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        let t = pending.tracks[idx]
        return PatternSnapshot(mode: t.rhythmMode, offset: t.patternOffset,
                               steps: t.steps, manualSteps: t.manualSteps)
    }

    /// Apply a pattern snapshot to `track`: generator modes regenerate
    /// their steps; Manual writes the snapshot's row directly. Writes the
    /// fields itself because `setRhythmMode(.manual)` on a Manual track
    /// would overwrite `manualSteps` with the current row. Velocities and
    /// notes are left alone.
    ///
    /// `exactSteps` (Back): after regenerating a single-stem generator
    /// mode, overwrite the row with the snapshot's, since unseeded
    /// generators (Drunk) would otherwise produce a different row.
    /// `editName` names the undo step.
    func restorePattern(track: String, _ snapshot: PatternSnapshot, exactSteps: Bool = false,
                        editName: String = "Randomise") {
        guard pending.trackIndex(for: track) != nil else { return }
        edit(PatternEdit(name: editName, tracks: [track], coalesceKey: nil, includesSound: false)) {
            applySnapshot(track: track, snapshot, exactSteps: exactSteps)
        }
    }

    private func applySnapshot(track: String, _ snapshot: PatternSnapshot, exactSteps: Bool) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let wasMultiStem = isMultiStem(trackIndex: idx)
        // A generator with its own step count sets the length (R8), so
        // Back after a length change restores both.
        if let own = snapshot.mode.ownLength {
            pending.tracks[idx].length = min(max(own, 1), Const.maxSteps)
        }
        let n = pending.tracks[idx].length
        let m = Const.maxSteps
        pending.tracks[idx].manualSteps = pending.resized(snapshot.manualSteps, to: m, default: false)
        pending.tracks[idx].rhythmMode = snapshot.mode
        pending.tracks[idx].patternOffset = max(0, min(n - 1, snapshot.offset))
        if case .manual = snapshot.mode {
            pending.tracks[idx].steps = pending.resized(snapshot.steps, to: m, default: false)
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
            publish()
            if wasMultiStem { onDriftInputsChanged?(track) }
        } else {
            regenerateSteps(trackIndex: idx)
            // Only when the snapshot was taken at this length; otherwise
            // the regenerated row over the current length stands.
            if exactSteps, !isMultiStem(trackIndex: idx), snapshot.mode.fitted(to: n) == snapshot.mode {
                pending.tracks[idx].steps = pending.resized(snapshot.steps, to: m, default: false)
                publish()
            }
        }
    }

    /// Replace the row's on/off steps with `fill` over the track's length;
    /// steps past it stay as they are. Velocities and notes stay where
    /// they are.
    func applyFill(track: String, _ fill: StepFill) {
        guard let idx = pending.trackIndex(for: track) else { return }
        edit(PatternEdit(name: "Fill", tracks: [track], coalesceKey: nil, includesSound: false)) {
            if !isManual(trackIndex: idx) { convertToManual(track: track) }
            let hadStems = dropKeptStems(trackIndex: idx)
            let n = pending.tracks[idx].length
            var row = pending.resized(pending.tracks[idx].steps, to: Const.maxSteps, default: false)
            row.replaceSubrange(0..<n, with: fill.pattern(count: n).prefix(n))
            pending.tracks[idx].steps = row
            pending.tracks[idx].manualSteps = pending.tracks[idx].steps
            publish()
            if hadStems { onDriftInputsChanged?(track) }
        }
    }

    /// Rotate the row's first `length` steps by `amount` (positive =
    /// later); steps past the length stay put (R4). Velocities and notes
    /// move with their hits.
    func shiftManual(track: String, by amount: Int) {
        guard let idx = pending.trackIndex(for: track) else { return }
        edit(PatternEdit(name: "Shift", tracks: [track], coalesceKey: nil, includesSound: false)) {
            if !isManual(trackIndex: idx) { convertToManual(track: track) }
            let hadStems = dropKeptStems(trackIndex: idx)
            let n = pending.tracks[idx].length
            pending.tracks[idx].steps = rotatedWithin(pending.tracks[idx].steps, length: n, by: amount)
            pending.tracks[idx].velocities = rotatedWithin(pending.tracks[idx].velocities, length: n, by: amount)
            pending.tracks[idx].notes = rotatedWithin(pending.tracks[idx].notes, length: n, by: amount)
            pending.tracks[idx].manualSteps = pending.tracks[idx].steps
            publish()
            if hadStems { onDriftInputsChanged?(track) }
        }
    }

    private func isManual(trackIndex idx: Int) -> Bool {
        if case .manual = pending.tracks[idx].rhythmMode { return true }
        return false
    }

    func setVelocity(track: String, step: Int, velocity: Float) {
        guard let idx = pending.trackIndex(for: track),
              isPlayedStep(trackIndex: idx, step: step) else { return }
        guard pending.tracks[idx].velocities[step] != velocity else { return }
        edit(PatternEdit(name: "Edit Velocity", tracks: [track],
                         coalesceKey: "velocity-\(track)", includesSound: false)) {
            pending.tracks[idx].velocities[step] = velocity
            publish()
        }
    }

    func setGain(track: String, gain: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].gain = gain
        publish()
    }

    func setMuted(track: String, muted: Bool) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].muted = muted
        publish()
    }

    func isMuted(track: String) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        return pending.tracks[idx].muted
    }

    func toggleMuted(track: String) {
        setMuted(track: track, muted: !isMuted(track: track))
    }

    func setSoloed(track: String, soloed: Bool) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].soloed = soloed
        publish()
    }

    func isSoloed(track: String) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        return pending.tracks[idx].soloed
    }

    func toggleSoloed(track: String) {
        setSoloed(track: track, soloed: !isSoloed(track: track))
    }

    var anyTrackSoloed: Bool {
        pending.anyTrackSoloed
    }

    func setGroove(_ name: String) {
        pending.setGroove(name)
        publish()
    }

    /// Turn every step of `track` off (all 64); length, mode and the rest
    /// stay (R19). Drops stems a Manual row kept from a migrated file.
    func clearTrack(_ track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        edit(PatternEdit(name: "Clear", tracks: [track], coalesceKey: nil, includesSound: false)) {
            let hadStems = dropKeptStems(trackIndex: idx)
            pending.tracks[idx].steps = [Bool](repeating: false, count: Const.maxSteps)
            publish()
            if hadStems { onDriftInputsChanged?(track) }
        }
    }

    /// Clear every track the way Clear Pattern clears one: empty Manual
    /// rows at the default length, keep running; choke groups stay (R19).
    func clearAll() {
        edit(PatternEdit(name: "Clear", tracks: allTrackNames, coalesceKey: nil, includesSound: false)) {
            var changed: [String] = []
            for i in 0..<pending.tracks.count where clearRow(trackIndex: i) {
                changed.append(pending.tracks[i].name)
            }
            publish()
            for track in changed { onDriftInputsChanged?(track) }
        }
    }

    // MARK: - Algorithm switching

    func rhythmMode(for track: String) -> RhythmMode {
        guard let idx = pending.trackIndex(for: track) else { return .manual }
        return pending.tracks[idx].rhythmMode
    }

    /// A different mode case is "Change Rhythm"; a knob on the same
    /// generator coalesces per track with Rotate.
    func setRhythmMode(track: String, mode: RhythmMode) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let sameCase = pending.tracks[idx].rhythmMode.name == mode.name
        let e = sameCase
            ? PatternEdit(name: "Edit \(mode.name)", tracks: [track],
                          coalesceKey: "generator-\(track)", includesSound: false)
            : PatternEdit(name: "Change Rhythm", tracks: [track], coalesceKey: nil, includesSound: false)
        edit(e) { applyRhythmMode(trackIndex: idx, mode: mode) }
    }

    private func applyRhythmMode(trackIndex idx: Int, mode: RhythmMode) {
        let track = pending.tracks[idx].name
        let oldMode = pending.tracks[idx].rhythmMode

        // Save manual steps when leaving manual mode
        if case .manual = oldMode {
            pending.tracks[idx].manualSteps = pending.tracks[idx].steps
        }

        pending.tracks[idx].rhythmMode = mode
        // A generator with its own step count (Euclid STEPS, Polyrhythm
        // N1 / N2) sets the track length (R8).
        if let own = mode.ownLength {
            pending.tracks[idx].length = min(max(own, 1), Const.maxSteps)
        }

        // Restore manual steps when switching to manual
        if case .manual = mode {
            let wasMultiStem = isMultiStem(trackIndex: idx)
            pending.tracks[idx].steps = pending.tracks[idx].manualSteps
            pending.tracks[idx].patternOffset = 0
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
            publish()
            if wasMultiStem { onDriftInputsChanged?(track) }
            return
        }

        regenerateSteps(trackIndex: idx)
    }

    /// Test hook: regenerate one row from its stored mode. Writes the
    /// fitted mode and offset, so it runs as one `batch` publish; the
    /// app's own paths go through `edit`.
    func regenerateSteps(track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        batch { regenerateSteps(trackIndex: idx) }
    }

    /// Generate the row from the mode fitted to the track's length (R8);
    /// the fitted mode and an offset inside the length are stored.
    private func regenerateSteps(trackIndex idx: Int) {
        let wasMultiStem = isMultiStem(trackIndex: idx)
        let len = pending.tracks[idx].length
        let mode = pending.tracks[idx].rhythmMode.fitted(to: len)
        pending.tracks[idx].rhythmMode = mode
        let offset = max(0, min(len - 1, pending.tracks[idx].patternOffset))
        pending.tracks[idx].patternOffset = offset

        if let multiResult = mode.multiStemResult() {
            pending.tracks[idx].steps = generatedRow(multiResult.combined, length: len, offset: offset)
            pending.tracks[idx].stemA = generatedRow(multiResult.stemA, length: len, offset: offset)
            pending.tracks[idx].stemB = generatedRow(multiResult.stemB, length: len, offset: offset)
        } else {
            let result = mode.generate()
            if !result.isEmpty {
                pending.tracks[idx].steps = generatedRow(result, length: len, offset: offset)
            }
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
        }

        publish()
        if isMultiStem(trackIndex: idx) != wasMultiStem {
            onDriftInputsChanged?(pending.tracks[idx].name)
        }
    }

    private func isMultiStem(trackIndex idx: Int) -> Bool {
        pending.tracks[idx].stemA != nil && pending.tracks[idx].stemB != nil
    }

    func setPanSpread(track: String, spread: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].panSpread = max(0, min(1, spread))
        publish()
    }

    func setPan(track: String, pan: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].pan = max(-1, min(1, pan))
        publish()
    }

    func pan(for track: String) -> Float {
        guard let idx = pending.trackIndex(for: track) else { return 0 }
        return pending.tracks[idx].pan
    }

    func setTimbreDrift(track: String, drift: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let clamped = max(0, min(1, drift))
        let changed = clamped != pending.tracks[idx].timbreDrift
        pending.tracks[idx].timbreDrift = clamped
        publish()
        // Single-stem tracks have no drifted samples; the transition into a
        // multi-stem mode renders them with whatever drift is set by then.
        if changed && isMultiStem(trackIndex: idx) { onDriftInputsChanged?(track) }
    }

    func panSpread(for track: String) -> Float {
        guard let idx = pending.trackIndex(for: track) else { return 0.6 }
        return pending.tracks[idx].panSpread
    }

    func timbreDrift(for track: String) -> Float {
        guard let idx = pending.trackIndex(for: track) else { return 0.15 }
        return pending.tracks[idx].timbreDrift
    }

    func stemA(for track: String) -> [Bool]? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        return pending.tracks[idx].stemA
    }

    func stemB(for track: String) -> [Bool]? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        return pending.tracks[idx].stemB
    }

    private func padded(_ arr: [Bool], to count: Int) -> [Bool] {
        if arr.count >= count { return Array(arr.prefix(count)) }
        return arr + [Bool](repeating: false, count: count - arr.count)
    }

    private func rotated<T>(_ arr: [T], by amount: Int) -> [T] {
        guard !arr.isEmpty, amount != 0 else { return arr }
        let n = arr.count
        let s = ((amount % n) + n) % n
        if s == 0 { return arr }
        return Array(arr.suffix(s) + arr.prefix(n - s))
    }

    /// `arr` with its first `length` entries rotated by `amount`; entries
    /// past `length` are left as they are (R4).
    func rotatedWithin<T>(_ arr: [T], length: Int, by amount: Int) -> [T] {
        let n = min(max(length, 0), arr.count)
        guard n > 0 else { return arr }
        return rotated(Array(arr.prefix(n)), by: amount) + arr.dropFirst(n)
    }

    /// A generated row (or stem) for a track of `length`: the generator's
    /// result cut or padded to `length`, rotated by `offset` within it,
    /// then padded to `Const.maxSteps` with `false` (R1, R4).
    private func generatedRow(_ result: [Bool], length: Int, offset: Int) -> [Bool] {
        padded(rotated(padded(result, to: length), by: offset), to: Const.maxSteps)
    }

    func setPatternOffset(track: String, offset: Int) {
        guard let idx = pending.trackIndex(for: track) else { return }
        if case .manual = pending.tracks[idx].rhythmMode { return }
        edit(PatternEdit(name: "Rotate", tracks: [track],
                         coalesceKey: "generator-\(track)", includesSound: false)) {
            pending.tracks[idx].patternOffset = max(0, min(pending.tracks[idx].length - 1, offset))
            regenerateSteps(trackIndex: idx)
        }
    }

    func patternOffset(for track: String) -> Int {
        guard let idx = pending.trackIndex(for: track) else { return 0 }
        return pending.tracks[idx].patternOffset
    }

    // MARK: - Preset loading

    /// Load pattern, BPM, and per-track state from a preset. WARNING: callers must
    /// follow up with engine.setBPM(patternView.bpm) and engine.applyAllTrackFX() to
    /// resync BPM-locked delays and push the restored FX to the audio engine.
    func loadPreset(_ preset: GroovyPreset) {
        presetName = preset.name
        // Same range as the transport BPM control; non-finite -> default.
        pending.bpm = preset.bpm.isFinite
            ? min(max(preset.bpm, 40), 300) : 120
        pending.setGroove(preset.groove)
        // A file without per-track lengths: every track plays the file's
        // step count; arrays are stored at `Const.maxSteps` (R1).
        let fileLength = min(max(preset.stepCount, 1), Const.maxSteps)
        let storage = Const.maxSteps
        for i in 0..<pending.tracks.count {
            pending.tracks[i].length = fileLength
            pending.tracks[i].resetAtMaster = false
            pending.tracks[i].steps = pending.resized(pending.tracks[i].steps, to: storage, default: false)
            pending.tracks[i].velocities = pending.resized(
                pending.tracks[i].velocities, to: storage, default: 1.0)
            pending.tracks[i].notes = pending.resized(pending.tracks[i].notes, to: storage, default: "C2")
            pending.tracks[i].manualSteps = pending.resized(
                pending.tracks[i].manualSteps, to: storage, default: false)
        }

        for trackPreset in preset.tracks {
            guard let idx = pending.trackIndex(for: trackPreset.name) else { continue }
            pending.tracks[idx].steps = trackPreset.steps
            pending.tracks[idx].velocities = trackPreset.velocities
            pending.tracks[idx].gain = trackPreset.gain
            // Per-track notes: TrackPreset's `notes` if present, else fall
            // back to the legacy top-level `bassNotes` for the bass track,
            // else default ("C2", ...).
            if !trackPreset.notes.isEmpty {
                pending.tracks[idx].notes = trackPreset.notes
            } else if trackPreset.name == "bass", let legacy = preset.bassNotes {
                pending.tracks[idx].notes = legacy
            }
            pending.tracks[idx].muted = trackPreset.muted
            pending.tracks[idx].soloed = trackPreset.soloed
            pending.tracks[idx].patternOffset = trackPreset.patternOffset
            pending.tracks[idx].panSpread = trackPreset.panSpread
            pending.tracks[idx].pan = trackPreset.pan
            pending.tracks[idx].timbreDrift = trackPreset.timbreDrift
            pending.tracks[idx].manualSteps = trackPreset.steps
            // Files carry arrays of the file's step count (crafted ones
            // shorter or longer); storage is always `Const.maxSteps`.
            pending.tracks[idx].steps = pending.resized(
                pending.tracks[idx].steps, to: storage, default: false)
            pending.tracks[idx].velocities = pending.resized(
                pending.tracks[idx].velocities, to: storage, default: 1.0)
            pending.tracks[idx].notes = pending.resized(
                pending.tracks[idx].notes, to: storage, default: "C2")
            pending.tracks[idx].manualSteps = pending.resized(
                pending.tracks[idx].manualSteps, to: storage, default: false)

            var mode = trackPreset.rhythmMode.toRhythmMode()
            let length = min(max(trackPreset.length ?? fileLength, 1), Const.maxSteps)
            pending.tracks[idx].length = length
            pending.tracks[idx].resetAtMaster = trackPreset.resetAtMaster ?? false
            // R5: an old file's generator with its own step count that
            // differs from the file's opens as Manual with the steps it
            // played (stems, if any, are kept below; plan review 1).
            let mismatched = trackPreset.length == nil
                && mode.ownLength != nil && mode.ownLength != fileLength
            let builtMode = mode
            if mismatched {
                mode = .manual
                pending.tracks[idx].patternOffset = 0
            }
            pending.tracks[idx].rhythmMode = mode
            // Presets save `steps` as displayed (rotation applied). Manual
            // has no offset of its own any more, so drop a legacy one --
            // playback is identical and later edits no longer compound it.
            if case .manual = mode {
                pending.tracks[idx].patternOffset = 0
            }

            // Restore stems for multi-stem modes; a Manual row keeps saved
            // stems (a mismatched old Polyrhythm, plan review 1).
            if let multiResult = builtMode.multiStemResult(), mismatched || mode.isMultiStem {
                let offset = trackPreset.patternOffset
                pending.tracks[idx].stemA = generatedRow(multiResult.stemA, length: length, offset: offset)
                pending.tracks[idx].stemB = generatedRow(multiResult.stemB, length: length, offset: offset)
            } else if case .manual = mode, let a = trackPreset.stemA, let b = trackPreset.stemB {
                pending.tracks[idx].stemA = pending.resized(a, to: storage, default: false)
                pending.tracks[idx].stemB = pending.resized(b, to: storage, default: false)
            } else {
                pending.tracks[idx].stemA = nil
                pending.tracks[idx].stemB = nil
            }

            // Restore engine
            if let engine = SynthEngines.named(trackPreset.engineName) {
                pending.tracks[idx].engine = engine
                params[trackPreset.name] = engine.sanitisedParams(
                    trackPreset.synthParams.isEmpty
                        ? engine.defaultParams
                        : ParamMigration.migrate(engineName: engine.name,
                                                 params: trackPreset.synthParams))
                paramRanges[trackPreset.name] = engine.paramRanges
            } else {
                params[trackPreset.name] = pending.tracks[idx].engine
                    .sanitisedParams(trackPreset.synthParams)
            }

            // Restore display name
            pending.tracks[idx].displayName = trackPreset.displayName
            pending.tracks[idx].customColor = trackPreset.customColor
            pending.tracks[idx].chokeGroup = ChokeGroups.clamped(
                trackPreset.chokeGroup ?? ChokeGroups.defaultGroup(forTrack: trackPreset.name))

            // Track FX: a preset without `fx` (pre-2026-10-09) resets to
            // defaults so the previous pattern's FX do not leak through.
            trackFXUIState[trackPreset.name] = trackPreset.fx ?? TrackFXUIState()
        }

        // Master filter / crush / stutter: a file without `masterFX`
        // (before 2026-10-17) loads the master all off. Stored as is,
        // like the track FX above.
        trackFXUIState[Self.masterFXKey] = preset.masterFX ?? TrackFXUIState()

        publish()
    }

    // MARK: - Engine switching

    func setEngine(track: String, engine: any SynthEngine) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].engine = engine
        params[track] = engine.defaultParams
        paramRanges[track] = engine.paramRanges
        publish()
    }

    func engineName(for track: String) -> String {
        guard let idx = pending.trackIndex(for: track) else { return "" }
        return pending.tracks[idx].engine.name
    }

    /// True when the selected track's current synth engine is tonal (i.e.
    /// reads `params["note_hz"]` and benefits from per-step pitch control).
    /// Used to gate the PITCH tab visibility in the editor.
    func isTonalEngine(for track: String) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        return pending.tracks[idx].engine.isTonal
    }

    func discreteParams(for track: String) -> [String: [String]] {
        guard let idx = pending.trackIndex(for: track) else { return [:] }
        return pending.tracks[idx].engine.discreteParams
    }

    func engineParamHelp(track: String, key: String) -> String? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        return pending.tracks[idx].engine.paramHelp[key]
    }

    // MARK: - Track rename

    func setDisplayName(track: String, name: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        pending.tracks[idx].displayName = trimmed.isEmpty ? nil : trimmed

        // Easter egg: naming a track CAPCOM activates the Quindar tone engine
        if trimmed.uppercased() == "CAPCOM" {
            let quindar = QuindarTone()
            pending.tracks[idx].engine = quindar
            params[track] = quindar.defaultParams
            paramRanges[track] = quindar.paramRanges
            publish()
            onEngineReplaced?(track)
        }
    }

    func displayName(for track: String) -> String {
        guard let idx = pending.trackIndex(for: track) else { return track.uppercased() }
        return pending.tracks[idx].label
    }

    func customColor(for track: String) -> String? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        return pending.tracks[idx].customColor
    }

    func setCustomColor(track: String, hex: String?) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].customColor = hex
    }

    // MARK: - Choke groups

    /// `track`'s choke group: 0 = none, 1...`ChokeGroups.count`.
    func chokeGroup(for track: String) -> Int {
        guard let idx = pending.trackIndex(for: track) else { return 0 }
        return pending.tracks[idx].chokeGroup
    }

    /// Put `track` in `group` (clamped to 0...`ChokeGroups.count`), as one
    /// undo step and one publish. No step when the group is unchanged.
    func setChokeGroup(_ group: Int, for track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let clamped = ChokeGroups.clamped(group)
        guard pending.tracks[idx].chokeGroup != clamped else { return }
        edit(PatternEdit(name: "Choke Group", tracks: [track],
                         coalesceKey: nil, includesSound: false)) {
            pending.tracks[idx].chokeGroup = clamped
            publish()
        }
    }

    /// Write `track`'s group without recording (undo applies through this).
    func applyChokeGroup(_ group: Int, for track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].chokeGroup = ChokeGroups.clamped(group)
        publish()
    }

    /// Same-step rule from the app-wide preference (`Preferences.chokeSameStep
    /// == .lowerWins`). Publishes; not an undo step.
    func setChokeLowerWins(_ on: Bool) {
        guard pending.chokeLowerWins != on else { return }
        pending.chokeLowerWins = on
        publish()
    }

    // MARK: - Engine defaults

    func loadDefaultsFromEngines() {
        for track in pending.tracks {
            params[track.name] = track.engine.defaultParams
            paramRanges[track.name] = track.engine.paramRanges
        }
    }

    /// Like `loadDefaultsFromEngines` but keeps params that are already
    /// present (restored from a session); only fills in what is missing.
    func fillMissingDefaultsFromEngines() {
        for track in pending.tracks {
            if params[track.name]?.isEmpty ?? true {
                params[track.name] = track.engine.defaultParams
            }
            paramRanges[track.name] = track.engine.paramRanges
        }
    }

    var gains: [String: Double] {
        get {
            Dictionary(uniqueKeysWithValues: pending.tracks.map { ($0.name, Double($0.gain)) })
        }
        set {
            for (name, val) in newValue {
                setGain(track: name, gain: Float(val))
            }
        }
    }

    // MARK: - Track FX UI state accessors

    /// Returns the current UI state for the given track. If no entry
    /// exists yet, returns a default-initialised `TrackFXUIState` so
    /// callers always get a valid struct.
    func trackFX(_ track: String) -> TrackFXUIState {
        trackFXUIState[track] ?? TrackFXUIState()
    }

    /// Persists the given UI state for the track. Used by FXPanel
    /// bindings.
    func setTrackFX(_ track: String, _ state: TrackFXUIState) {
        trackFXUIState[track] = state
    }
}
