import Testing
import Foundation
@testable import GroovyBox

@Suite("Pattern undo")
@MainActor
struct PatternUndoTests {

    private struct State: Equatable {
        var masterLength: Int
        var tracks: [String: TrackPatternState]
    }

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        return engine
    }

    private func state(_ engine: SequencerEngine) -> State {
        let pv = engine.patternView
        var tracks: [String: TrackPatternState] = [:]
        for name in pv.pending.tracks.map(\.name) {
            tracks[name] = pv.trackPattern(name)
        }
        return State(masterLength: pv.masterLength, tracks: tracks)
    }

    /// Runs `action` from a clean history, then checks it changed the
    /// pattern, that one undo restores the state before and one redo the
    /// state after.
    private func roundTrip(_ engine: SequencerEngine, _ action: () -> Void,
                           sourceLocation: SourceLocation = #_sourceLocation) {
        engine.patternHistory.clear()
        let before = state(engine)
        action()
        let after = state(engine)
        #expect(after != before, "action changed nothing", sourceLocation: sourceLocation)
        engine.undo()
        #expect(state(engine) == before, "undo", sourceLocation: sourceLocation)
        #expect(engine.patternHistory.canUndo == false, "one undo step", sourceLocation: sourceLocation)
        engine.redo()
        #expect(state(engine) == after, "redo", sourceLocation: sourceLocation)
    }

    private func euclidean(_ engine: SequencerEngine, _ track: String, k: Int = 3) {
        let pv = engine.patternView
        pv.setRhythmMode(track: track, mode: .euclidean(EuclideanGenerator(k: k, n: pv.masterLength)))
    }

    @Test("toggleCell undoes and redoes")
    func toggleCell() {
        let engine = makeEngine()
        roundTrip(engine) { engine.patternView.toggleCell(track: "snare", step: 3) }
        #expect(engine.patternHistory.undoName == "Toggle Step")
    }

    @Test("a brush stroke over three rows is one undo step")
    func brushStroke() {
        let engine = makeEngine()
        let pv = engine.patternView
        euclidean(engine, "hihat")
        roundTrip(engine) {
            pv.strokeKey = "stroke-\(UUID())"
            for track in ["kick", "snare", "hihat"] {
                for step in [1, 2, 5] {
                    pv.applyBrush(track: track, step: step, active: !pv.brushState(track: track, step: step))
                }
            }
            pv.strokeKey = nil
        }
        #expect(engine.patternHistory.undoName == "Brush")
    }

    @Test("applyFill on a generated track restores the generator")
    func fillRestoresGenerator() {
        let engine = makeEngine()
        let pv = engine.patternView
        euclidean(engine, "kick")
        let mode = pv.rhythmMode(for: "kick")
        roundTrip(engine) { pv.applyFill(track: "kick", .sixteenths) }
        engine.undo()
        #expect(pv.rhythmMode(for: "kick") == mode)
        #expect(engine.patternHistory.redoName == "Fill")
    }

    @Test("shiftManual undoes and redoes")
    func shift() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "clap", mode: .manual)
        pv.setStep(track: "clap", step: 2, active: true)
        pv.setVelocity(track: "clap", step: 2, velocity: 0.4)
        roundTrip(engine) { pv.shiftManual(track: "clap", by: 1) }
    }

    @Test("rollPattern and stepBackPattern are undoable")
    func rollAndBack() {
        let engine = makeEngine()
        euclidean(engine, "kick")
        var rng = SplitMix64(seed: 5)
        roundTrip(engine) { engine.rollPattern(track: "kick", kind: .randomise, using: &rng) }
        #expect(engine.patternHistory.undoName == "Randomise")
        engine.rollPattern(track: "kick", kind: .mutate, using: &rng)
        #expect(engine.patternHistory.undoName == "Mutate")
        roundTrip(engine) { engine.stepBackPattern(track: "kick") }
        #expect(engine.patternHistory.undoName == "Back")
    }

    @Test("a rhythm mode case change undoes")
    func modeChange() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "snare", mode: .manual)
        pv.setStep(track: "snare", step: 4, active: true)
        roundTrip(engine) { euclidean(engine, "snare", k: 5) }
        #expect(engine.patternHistory.undoName == "Change Rhythm")
    }

    @Test("three same-case setRhythmMode calls are one step")
    func sameCaseCoalesces() {
        let engine = makeEngine()
        euclidean(engine, "kick", k: 2)
        roundTrip(engine) {
            for k in 3...5 { euclidean(engine, "kick", k: k) }
        }
        #expect(engine.patternHistory.undoName == "Edit Euclidean (Bjorklund)")
    }

    @Test("setPatternOffset undoes")
    func rotate() {
        let engine = makeEngine()
        euclidean(engine, "kick")
        roundTrip(engine) { engine.patternView.setPatternOffset(track: "kick", offset: 3) }
        #expect(engine.patternHistory.undoName == "Rotate")
    }

    @Test("setNote undoes")
    func note() {
        let engine = makeEngine()
        roundTrip(engine) { engine.patternView.setNote(track: "bass", step: 2, note: "G3") }
        #expect(engine.patternHistory.undoName == "Edit Note")
    }

    @Test("toggling a Phase source step undoes")
    func phaseSource() {
        let engine = makeEngine()
        let pv = engine.patternView
        var source = [Bool](repeating: false, count: 8)
        source[0] = true
        source[3] = true
        pv.setRhythmMode(track: "hihat", mode: .phase(PhaseGenerator(source: source, offset: 1)))
        roundTrip(engine) { pv.toggleCell(track: "hihat", step: 5) }
        #expect(engine.patternHistory.undoName == "Toggle Step")
    }

    @Test("setLength 16 -> 8 undo restores the length; hidden steps, velocities and notes stay")
    func trackLength() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setAllLengths(16)
        pv.setRhythmMode(track: "bass", mode: .manual)
        pv.setStep(track: "bass", step: 12, active: true)
        pv.setVelocity(track: "bass", step: 12, velocity: 0.3)
        pv.setNote(track: "bass", step: 12, note: "E2")
        roundTrip(engine) { pv.setLength(8, for: "bass") }
        #expect(engine.patternHistory.undoName == "Track Length")
        engine.undo()
        #expect(pv.length(for: "bass") == 16)
        #expect(pv.steps(for: "bass")[12])
        #expect(pv.velocities(for: "bass")[12] == 0.3)
        #expect(pv.notes(for: "bass")[12] == "E2")
    }

    @Test("a Drunk track edit restores the exact row")
    func drunkExactRow() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "openhat",
                         mode: .drunk(DrunkGenerator(density: 0.5, totalSteps: pv.masterLength)))
        roundTrip(engine) { pv.setPatternOffset(track: "openhat", offset: 2) }
        roundTrip(engine) { pv.toggleCell(track: "openhat", step: 1) }
    }

    @Test("undo leaves BPM, gain and params alone")
    func undoTouchesOnlyPattern() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.toggleCell(track: "kick", step: 1)
        engine.setBPM(97)
        engine.setGain(track: "kick", gain: 0.42)
        var params = pv.params["kick"] ?? [:]
        params["tweak"] = 0.5
        engine.updateSynthParams(track: "kick", params: params)
        engine.undo()
        #expect(pv.bpm == 97)
        #expect(pv.gain(for: "kick") == 0.42)
        #expect(pv.params["kick"] == params)
    }

    @Test("a new edit after undo clears redo")
    func newEditClearsRedo() {
        let engine = makeEngine()
        engine.patternHistory.clear()
        engine.patternView.toggleCell(track: "kick", step: 1)
        engine.undo()
        #expect(engine.patternHistory.canRedo)
        engine.patternView.toggleCell(track: "kick", step: 2)
        #expect(engine.patternHistory.canRedo == false)
    }

    @Test("undo and redo do not record themselves")
    func applyDoesNotRecord() {
        let engine = makeEngine()
        engine.patternHistory.clear()
        engine.patternView.toggleCell(track: "kick", step: 1)
        engine.undo()
        #expect(engine.patternHistory.canUndo == false)
        engine.redo()
        #expect(engine.patternHistory.canRedo == false)
        #expect(engine.patternHistory.canUndo)
    }

    @Test("undo bumps the rhythm-controls revision")
    func revisionBumps() {
        let engine = makeEngine()
        euclidean(engine, "kick")
        engine.patternView.setPatternOffset(track: "kick", offset: 1)
        let revision = engine.rollHistory.patternRevision(track: "kick")
        engine.undo()
        #expect(engine.rollHistory.patternRevision(track: "kick") > revision)
        let afterUndo = engine.rollHistory.patternRevision(track: "kick")
        engine.redo()
        #expect(engine.rollHistory.patternRevision(track: "kick") > afterUndo)
    }

    @Test("clearing the history (open preset) empties undo and redo")
    func clearHistory() {
        let engine = makeEngine()
        engine.patternView.toggleCell(track: "kick", step: 1)
        engine.patternView.toggleCell(track: "kick", step: 2)
        engine.undo()
        engine.patternHistory.clear()
        #expect(engine.patternHistory.canUndo == false)
        #expect(engine.patternHistory.canRedo == false)
    }

    @Test("an edit with sound restores the engine and params")
    func soundRestore() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        let engineName = pv.engineName(for: "snare")
        let params = pv.params["snare"]
        engine.patternHistory.clear()
        pv.edit(PatternEdit(name: "Paste", tracks: ["snare"], coalesceKey: nil, includesSound: true)) {
            engine.setEngine(track: "snare", engine: FM2OpEngine())
        }
        #expect(pv.engineName(for: "snare") != engineName)
        engine.undo()
        #expect(pv.engineName(for: "snare") == engineName)
        #expect(pv.params["snare"] == params)
        engine.redo()
        #expect(pv.engineName(for: "snare") == FM2OpEngine().name)
    }

    @Test("rotate to the same value records nothing and keeps redo")
    func noOpRotate() {
        let engine = makeEngine()
        let pv = engine.patternView
        euclidean(engine, "kick")
        engine.patternHistory.clear()
        pv.setPatternOffset(track: "kick", offset: 3)
        engine.undo()
        #expect(engine.patternHistory.canRedo)
        pv.setPatternOffset(track: "kick", offset: pv.patternOffset(for: "kick"))
        #expect(engine.patternHistory.canUndo == false)
        #expect(engine.patternHistory.redoName == "Rotate")

        pv.setPatternOffset(track: "kick", offset: 2)
        #expect(engine.patternHistory.undoName == "Rotate")
        #expect(engine.patternHistory.canRedo == false)
    }

    @Test("an unchanged same-case setRhythmMode records nothing")
    func noOpGenerator() {
        let engine = makeEngine()
        euclidean(engine, "kick", k: 3)
        engine.patternHistory.clear()
        euclidean(engine, "kick", k: 3)
        #expect(engine.patternHistory.canUndo == false)
    }

    @Test("clearing an empty track records nothing and keeps redo")
    func noOpClear() {
        let engine = makeEngine()
        engine.clearPattern("snare")
        engine.patternView.toggleCell(track: "kick", step: 1)
        engine.patternHistory.clear()
        engine.patternView.toggleCell(track: "kick", step: 2)
        engine.undo()
        engine.clearPattern("snare")
        #expect(engine.patternHistory.canUndo == false)
        #expect(engine.patternHistory.redoName == "Toggle Step")
    }

    @Test("Back after an undone roll skips the current pattern")
    func backSkipsUndoneRoll() {
        let engine = makeEngine()
        let pv = engine.patternView
        euclidean(engine, "kick")
        var rng = SplitMix64(seed: 9)
        let start = pv.patternSnapshot(track: "kick")
        engine.patternHistory.clear()

        engine.rollPattern(track: "kick", kind: .randomise, using: &rng)
        engine.undo()
        #expect(pv.patternSnapshot(track: "kick") == start)
        engine.stepBackPattern(track: "kick")
        #expect(pv.patternSnapshot(track: "kick") == start)
        #expect(engine.patternHistory.canUndo == false, "nothing to restore, no step")
        #expect(engine.rollHistory.canPopPattern(track: "kick", pattern: 0) == false)

        engine.rollPattern(track: "kick", kind: .randomise, using: &rng)
        let first = pv.patternSnapshot(track: "kick")
        engine.rollPattern(track: "kick", kind: .randomise, using: &rng)
        #expect(pv.patternSnapshot(track: "kick") != first)
        engine.undo()
        #expect(pv.patternSnapshot(track: "kick") == first)
        engine.stepBackPattern(track: "kick")
        #expect(pv.patternSnapshot(track: "kick") == start)
        #expect(engine.patternHistory.undoName == "Back")
    }
}

/// One undo history across the 16 patterns, whole-pattern undo steps and
/// the track paste preference (multiple patterns, Task 5, R12).
@Suite("Pattern undo across patterns")
@MainActor
struct PatternUndoAcrossPatternsTests {
    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        return engine
    }

    /// Pattern `i` with `hits` (track -> steps), through the real API.
    private func store(_ pv: PatternView, _ i: Int, _ hits: [String: [Int]]) {
        var r = PatternRhythm.empty(trackLength: 16)
        for (track, steps) in hits {
            for s in steps { r.tracks[Self.index(track)].steps[s] = true }
        }
        pv.setPatternRhythm(r, at: i)
    }

    @Test func undoInOtherPatternSelectsIt() {
        let e = makeEngine(), pv = e.patternView
        store(pv, 7, ["kick": [0, 5, 9]])
        pv.selectPattern(3)
        e.patternHistory.clear()
        let p3Before = pv.patternRhythm(3)
        pv.toggleCell(track: "kick", step: 2)
        #expect(pv.isStepActive(track: "kick", step: 2))
        pv.selectPattern(7)
        let p7 = pv.patternRhythm(7)
        e.undo()
        #expect(pv.selectedPattern == 3)
        #expect(!pv.isStepActive(track: "kick", step: 2))
        #expect(pv.patternRhythm(3) == p3Before)
        #expect(pv.patternRhythm(7) == p7)
        // Published: the callback's bank has the undone pattern 3 and
        // pattern 7 as it was.
        let published = pv.handoff.latestPublished
        #expect(published.patterns[7] == p7)
        #expect(published.selectedPattern == 3)
    }

    @Test func redoReselects() {
        let e = makeEngine(), pv = e.patternView
        store(pv, 7, ["kick": [0, 5]])
        pv.selectPattern(3)
        e.patternHistory.clear()
        pv.toggleCell(track: "kick", step: 2)
        let p3After = pv.patternRhythm(3)
        pv.selectPattern(7)
        let p7 = pv.patternRhythm(7)
        e.undo()
        pv.selectPattern(7)
        e.redo()
        #expect(pv.selectedPattern == 3)
        #expect(pv.patternRhythm(3) == p3After)
        #expect(pv.patternRhythm(7) == p7)
        // The redo's inverse records pattern 3 too.
        pv.selectPattern(5)
        e.undo()
        #expect(pv.selectedPattern == 3)
        #expect(!pv.isStepActive(track: "kick", step: 2))
        #expect(pv.patternRhythm(7) == p7)
    }

    @Test func wholePatternPasteIsOneUndoStep() throws {
        let e = makeEngine(), pv = e.patternView
        let kick = Self.index("kick")
        store(pv, 1, ["kick": [0, 4], "snare": [8]])
        let env = e.envelopes[0]
        env.source = .selectedHits
        env.selectedHits = [EnvelopeHit(pattern: 1, track: kick, step: 4)]
        e.copyPattern(1)
        pv.selectPattern(1)
        e.patternHistory.clear()
        let p6Before = pv.patternRhythm(6)
        e.pastePattern(into: 6)
        #expect(pv.patternRhythm(6) == pv.patternRhythm(1))
        #expect(e.patternHistory.undoName == "Paste Pattern")
        e.undo()
        #expect(!e.patternHistory.canUndo, "one undo step")
        #expect(pv.patternRhythm(6) == p6Before)
        #expect(env.hits(inPattern: 6).isEmpty)
        #expect(e.streaming.lastEnvelopes[0].stepMask(pattern: 6, track: kick) == 0)
        #expect(pv.selectedPattern == 6, "undo shows the pattern it changed")
        pv.selectPattern(2)
        e.redo()
        #expect(pv.selectedPattern == 6)
        #expect(pv.patternRhythm(6) == pv.patternRhythm(1))
        #expect(env.hits(inPattern: 6) == [EnvelopeHit(pattern: 6, track: kick, step: 4)])
        #expect(e.streaming.lastEnvelopes[0].stepMask(pattern: 6, track: kick) == 1 << 4)
        // Pasting identical contents records nothing.
        e.patternHistory.clear()
        e.pastePattern(into: 6)
        #expect(!e.patternHistory.canUndo)
    }

    @Test func clearWholePatternUndoRestoresHits() {
        let e = makeEngine(), pv = e.patternView
        let kick = Self.index("kick")
        store(pv, 2, ["kick": [0, 8]])
        let env = e.envelopes[1]
        env.source = .selectedHits
        env.selectedHits = [EnvelopeHit(pattern: 2, track: kick, step: 8),
                            EnvelopeHit(pattern: 4, track: kick, step: 3)]
        let p2 = pv.patternRhythm(2)
        e.patternHistory.clear()
        e.clearWholePattern(2)
        #expect(!pv.hasContent(pattern: 2))
        #expect(env.hits(inPattern: 2).isEmpty)
        #expect(e.patternHistory.undoName == "Clear Pattern")
        e.undo()
        #expect(!e.patternHistory.canUndo)
        #expect(pv.patternRhythm(2) == p2)
        #expect(env.hits(inPattern: 2) == [EnvelopeHit(pattern: 2, track: kick, step: 8)])
        #expect(env.hits(inPattern: 4) == [EnvelopeHit(pattern: 4, track: kick, step: 3)])
        #expect(e.streaming.lastEnvelopes[1].stepMask(pattern: 2, track: kick) == 1 << 8)
        #expect(pv.handoff.latestPublished.patterns[2] == p2)
    }

    @Test func kitEditsStayInHistory() {
        let e = makeEngine(), pv = e.patternView
        store(pv, 7, ["kick": [1, 3, 11]])
        pv.selectPattern(3)
        let groupBefore = pv.chokeGroup(for: "kick")
        e.patternHistory.clear()
        pv.setChokeGroup(groupBefore == 2 ? 3 : 2, for: "kick")
        #expect(pv.chokeGroup(for: "kick") != groupBefore)
        pv.selectPattern(7)
        let kick7 = pv.patternRhythm(7).tracks[Self.index("kick")]
        e.undo()
        #expect(pv.chokeGroup(for: "kick") == groupBefore)
        #expect(pv.selectedPattern == 3)
        #expect(pv.patternRhythm(7).tracks[Self.index("kick")] == kick7)
    }

    @Test func coalescingBreaksOnPatternSwitch() {
        let e = makeEngine(), pv = e.patternView
        pv.selectPattern(3)
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.selectPattern(4)
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 9, n: 16)))
        pv.selectPattern(3)
        e.patternHistory.clear()
        pv.setLength(6, for: "kick")
        pv.selectPattern(4)
        pv.setLength(12, for: "kick")
        #expect(pv.rhythmMode(for: "kick") == .euclidean(EuclideanGenerator(k: 9, n: 12)))
        e.undo()
        #expect(pv.selectedPattern == 4)
        #expect(pv.length(for: "kick") == 16)
        #expect(e.patternHistory.canUndo, "two undo steps")
        e.undo()
        #expect(pv.selectedPattern == 3)
        #expect(pv.length(for: "kick") == 16)
        #expect(!e.patternHistory.canUndo)
    }

    @Test func resetPatternBankBreaksCoalescing() {
        let e = makeEngine(), pv = e.patternView
        pv.selectPattern(3)
        e.patternHistory.clear()
        pv.setLength(12, for: "kick")
        pv.resetPatternBank()
        #expect(pv.selectedPattern == 0)
        pv.setLength(10, for: "kick")
        e.undo()
        #expect(e.patternHistory.canUndo, "two undo steps")
    }

    @Test func clearAllClearsTheHistory() {
        let e = makeEngine(), pv = e.patternView
        pv.selectPattern(3)
        pv.toggleCell(track: "kick", step: 2)
        e.clearAll()
        #expect(pv.selectedPattern == 0)
        #expect(!e.patternHistory.canUndo)
        #expect(!e.patternHistory.canRedo)
    }

    /// Init empties patterns 2..16, so their envelope selected hits go
    /// with them; pattern 1's stay, as Init kept them before multiple
    /// patterns (envelopes are kit).
    @Test func clearAllDropsEnvelopeHitsOfClearedPatterns() {
        let e = makeEngine()
        let kick = Self.index("kick")
        let first = EnvelopeHit(pattern: 0, track: kick, step: 1)
        e.envelopes[0].source = .selectedHits
        e.envelopes[0].selectedHits = [first, EnvelopeHit(pattern: 5, track: kick, step: 1)]
        e.envelopes[1].selectedHits = [EnvelopeHit(pattern: 15, track: kick, step: 3)]
        e.clearAll()
        #expect(e.envelopes[0].selectedHits == [first])
        #expect(e.envelopes[1].selectedHits.isEmpty)
    }

    @Test func applyPatternContentsRejectsBadRhythmWhole() {
        let e = makeEngine(), pv = e.patternView
        let kick = Self.index("kick")
        let env = e.envelopes[0]
        env.source = .selectedHits
        env.selectedHits = [EnvelopeHit(pattern: 5, track: kick, step: 1)]
        let p5 = pv.patternRhythm(5)
        var bad = PatternRhythm.empty(trackLength: 16)
        bad.tracks.removeLast()
        e.applyPatternContents(PatternClipboard(rhythm: bad, envelopeHits: [[]]), to: 5)
        #expect(pv.patternRhythm(5) == p5)
        #expect(env.hits(inPattern: 5) == [EnvelopeHit(pattern: 5, track: kick, step: 1)])
    }

    @Test func trackPasteRhythmAndSoundChangesKit() {
        let e = makeEngine(), pv = e.patternView
        store(pv, 0, ["snare": [4, 12]])
        pv.setEngine(track: "snare", engine: FM2OpEngine())
        e.copyTrack("snare")
        let kickIn5 = pv.patternRhythm(5).tracks[Self.index("kick")]
        pv.selectPattern(3)
        e.patternHistory.clear()
        e.pasteTrack("kick")
        #expect(pv.engineName(for: "kick") == FM2OpEngine().name)
        #expect(pv.isStepActive(track: "kick", step: 4))
        #expect(pv.patternRhythm(5).tracks[Self.index("kick")] == kickIn5)
    }

    @Test func trackPasteRhythmOnlyKeepsKit() {
        let e = makeEngine(), pv = e.patternView
        e.trackPasteMode = { .rhythmOnly }
        store(pv, 0, ["snare": [4, 12]])
        pv.setEngine(track: "snare", engine: FM2OpEngine())
        e.copyTrack("snare")
        let kickEngine = pv.engineName(for: "kick")
        let kickParams = pv.params["kick"]
        let others = (0..<Const.patternCount).filter { $0 != 3 }.map { pv.patternRhythm($0) }
        pv.selectPattern(3)
        let p3Before = pv.patternRhythm(3)
        e.patternHistory.clear()
        e.pasteTrack("kick")
        #expect(pv.engineName(for: "kick") == kickEngine)
        #expect(pv.params["kick"] == kickParams)
        #expect(pv.isStepActive(track: "kick", step: 4))
        #expect(pv.isStepActive(track: "kick", step: 12))
        #expect((0..<Const.patternCount).filter { $0 != 3 }.map { pv.patternRhythm($0) } == others)
        #expect(e.patternHistory.lastUndo?.sounds.isEmpty == true)
        e.undo()
        #expect(pv.patternRhythm(3) == p3Before)
        #expect(pv.engineName(for: "kick") == kickEngine)
    }

    @Test func applyPreferencesWiresPadClickAndTrackPaste() {
        let prefs = Preferences.makeForTesting(suiteName: "test.prefs.patternWiring")
        let e = makeEngine()
        e.applyPreferences(prefs)
        #expect(e.padClickMode() == .selectAndQueue)
        #expect(e.trackPasteMode() == .rhythmAndSound)
        prefs.patternPadClick = .selectOnly
        prefs.trackPaste = .rhythmOnly
        #expect(e.padClickMode() == .selectOnly)
        #expect(e.trackPasteMode() == .rhythmOnly)
    }
}
