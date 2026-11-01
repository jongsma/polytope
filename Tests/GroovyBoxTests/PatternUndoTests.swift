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
        #expect(engine.rollHistory.canPopPattern(track: "kick") == false)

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
