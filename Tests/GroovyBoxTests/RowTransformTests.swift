import Testing
import Foundation
@testable import GroovyBox

/// Reference box so the drift hook can record calls.
private final class DriftRecorder {
    var calls: [String] = []
}

/// Invert, Reverse and Invert To on Manual rows, over each track's own
/// length (the polymeter rule: a row is read through `i % sourceLength`).
@Suite("Row transforms")
@MainActor
struct RowTransformTests {

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        return engine
    }

    private func track(_ pv: PatternView, _ name: String) -> TrackState {
        pv.pending.tracks[pv.pending.trackIndex(for: name)!]
    }

    private func hits(_ steps: [Bool]) -> [Int] {
        steps.indices.filter { steps[$0] }
    }

    private func allPatterns(_ pv: PatternView) -> [TrackPatternState?] {
        Const.tracks.map { pv.trackPattern($0) }
    }

    private func manualRow(_ pv: PatternView, _ name: String, length: Int, on: [Int]) {
        pv.setLength(32, for: name)
        for i in 0..<Const.maxSteps { pv.setStep(track: name, step: i, active: false) }
        for i in on { pv.setStep(track: name, step: i, active: true) }
        pv.setLength(length, for: name)
    }

    /// Kick at length 7 over a 32-step row: hits 1, 2, 5, 20 (hidden), 30 (hidden).
    private func sevenStep(_ pv: PatternView) {
        pv.setLength(32, for: "kick")
        for i in 0..<Const.maxSteps { pv.setStep(track: "kick", step: i, active: false) }
        for i in [1, 2, 5, 20, 30] { pv.setStep(track: "kick", step: i, active: true) }
        pv.setVelocity(track: "kick", step: 1, velocity: 0.3)
        pv.setNote(track: "kick", step: 1, note: "E2")
        pv.setVelocity(track: "kick", step: 20, velocity: 0.6)
        pv.setLength(7, for: "kick")
    }

    /// Hihat Manual, length 16: hits 0, 3, 5, 10, 15 plus hidden 16..19.
    private func source16(_ pv: PatternView) -> [Bool] {
        manualRow(pv, "hihat", length: 32, on: [0, 3, 5, 10, 15, 16, 17, 18, 19])
        pv.setLength(16, for: "hihat")
        return pv.steps(for: "hihat")
    }

    private func expectInverse(_ pv: PatternView, _ target: String, of src: [Bool], length: Int,
                               sourceLocation: SourceLocation = #_sourceLocation) {
        let s = pv.steps(for: target)
        for i in 0..<length {
            #expect(s[i] == !src[i % 16], "step \(i)", sourceLocation: sourceLocation)
        }
    }

    // MARK: - Invert, Reverse

    @Test func invertSevenSteps() {
        let pv = makeEngine().patternView
        sevenStep(pv)
        let before = track(pv, "kick")
        pv.invertManual(track: "kick")
        let t = track(pv, "kick")
        #expect(hits(t.steps) == [0, 3, 4, 6, 20, 30])
        #expect(t.velocities == before.velocities)
        #expect(t.notes == before.notes)
        #expect(t.length == 7)
        #expect(t.manualSteps == t.steps)
    }

    @Test func reverseSevenSteps() {
        let pv = makeEngine().patternView
        sevenStep(pv)
        let before = track(pv, "kick")
        pv.reverseManual(track: "kick")
        let t = track(pv, "kick")
        #expect(hits(t.steps) == [1, 4, 5, 20, 30])
        #expect(t.velocities[5] == 0.3)
        #expect(t.notes[5] == "E2")
        #expect(t.velocities[20] == 0.6)
        #expect(Array(t.steps[7..<64]) == Array(before.steps[7..<64]))
        #expect(Array(t.velocities[7..<64]) == Array(before.velocities[7..<64]))
        #expect(Array(t.notes[7..<64]) == Array(before.notes[7..<64]))
        #expect(t.manualSteps == t.steps)
    }

    @Test func invertTwiceRestores() {
        let pv = makeEngine().patternView
        sevenStep(pv)
        let start = track(pv, "kick")
        pv.invertManual(track: "kick")
        pv.invertManual(track: "kick")
        let t = track(pv, "kick")
        #expect(t.steps == start.steps)
        // Step 1 (0.3) went off and back on, so it starts at velocity 100.
        var velocities = start.velocities
        velocities[1] = Velocity.defaultStored
        #expect(t.velocities == velocities)
        #expect(t.notes == start.notes)
        #expect(t.length == start.length)
        #expect(t.rhythmMode == .manual)
    }

    @Test func invertResetsNewStepsOnly() {
        let pv = makeEngine().patternView
        sevenStep(pv)
        pv.setVelocity(track: "kick", step: 3, velocity: 0.4)
        let before = track(pv, "kick")
        #expect(!before.steps[3])
        pv.invertManual(track: "kick")
        let t = track(pv, "kick")
        #expect(t.steps[3])
        #expect(t.velocities[3] == Velocity.defaultStored)
        // Step 1 went off and keeps 0.3; hidden step 20 keeps 0.6.
        #expect(t.velocities[1] == 0.3)
        #expect(t.velocities[20] == 0.6)
        #expect(Array(t.velocities[7..<64]) == Array(before.velocities[7..<64]))
    }

    @Test func reverseTwiceRestores() {
        let pv = makeEngine().patternView
        sevenStep(pv)
        let start = track(pv, "kick")
        pv.reverseManual(track: "kick")
        pv.reverseManual(track: "kick")
        let t = track(pv, "kick")
        #expect(t.steps == start.steps)
        #expect(t.velocities == start.velocities)
        #expect(t.notes == start.notes)
        #expect(t.length == start.length)
        #expect(t.rhythmMode == .manual)
    }

    @Test func invertIsOneUndoStep() {
        let engine = makeEngine()
        let pv = engine.patternView
        sevenStep(pv)
        engine.patternHistory.clear()
        let before = allPatterns(pv)
        pv.invertManual(track: "kick")
        #expect(engine.patternHistory.redoName == nil)
        engine.undo()
        #expect(allPatterns(pv) == before)
        #expect(!engine.patternHistory.canUndo)
        #expect(engine.patternHistory.redoName == "Invert")
    }

    @Test func reverseIsOneUndoStep() {
        let engine = makeEngine()
        let pv = engine.patternView
        sevenStep(pv)
        engine.patternHistory.clear()
        let before = allPatterns(pv)
        pv.reverseManual(track: "kick")
        engine.undo()
        #expect(allPatterns(pv) == before)
        #expect(!engine.patternHistory.canUndo)
        #expect(engine.patternHistory.redoName == "Reverse")
    }

    @Test func invertOneStep() {
        let engine = makeEngine()
        let pv = engine.patternView
        manualRow(pv, "kick", length: 1, on: [])
        engine.patternHistory.clear()
        pv.invertManual(track: "kick")
        #expect(hits(track(pv, "kick").steps) == [0])
        let before = pv.trackPattern("kick")
        engine.patternHistory.clear()
        pv.reverseManual(track: "kick")
        #expect(pv.trackPattern("kick") == before)
        #expect(!engine.patternHistory.canUndo)
    }

    @Test func reverseSixtyFour() {
        let pv = makeEngine().patternView
        manualRow(pv, "kick", length: 64, on: [0, 10])
        pv.reverseManual(track: "kick")
        #expect(hits(track(pv, "kick").steps) == [53, 63])
    }

    // MARK: - Invert To

    @Test func invertToTwelve() {
        let pv = makeEngine().patternView
        let src = source16(pv)
        manualRow(pv, "openhat", length: 32, on: [25])
        pv.setVelocity(track: "openhat", step: 2, velocity: 0.4)
        pv.setLength(12, for: "openhat")
        let before = track(pv, "openhat")
        let hihatBefore = pv.trackPattern("hihat")
        pv.invertManual(track: "hihat", onto: "openhat")
        let t = track(pv, "openhat")
        // A 16-step source cannot catch a wrap bug here (i % 16 == i for
        // i < 12); invertToTwenty is the wrap test.
        expectInverse(pv, "openhat", of: src, length: 12)
        #expect(t.steps[25])
        #expect(Array(t.steps[12..<64]) == Array(before.steps[12..<64]))
        // Newly switched-on steps start at 1.0 (invertToResetsNewStepsOnly);
        // steps already on and steps past the length keep theirs.
        #expect(Array(t.velocities[12..<64]) == Array(before.velocities[12..<64]))
        for i in 0..<12 where before.steps[i] {
            #expect(t.velocities[i] == before.velocities[i], "step \(i)")
        }
        #expect(t.notes == before.notes)
        #expect(t.length == 12)
        #expect(t.chokeGroup == before.chokeGroup)
        #expect(pv.trackPattern("hihat") == hihatBefore)
    }

    @Test func invertToResetsNewStepsOnly() {
        let pv = makeEngine().patternView
        let src = source16(pv)
        // Openhat at 12: step 1 on and stays on (source 1 off); step 2 off
        // and goes on (source 2 off); hidden step 25 on past the length.
        manualRow(pv, "openhat", length: 32, on: [1, 25])
        pv.setVelocity(track: "openhat", step: 1, velocity: 0.5)
        pv.setVelocity(track: "openhat", step: 2, velocity: 0.4)
        pv.setVelocity(track: "openhat", step: 25, velocity: 0.7)
        pv.setLength(12, for: "openhat")
        #expect(!src[1] && !src[2])
        pv.invertManual(track: "hihat", onto: "openhat")
        let t = track(pv, "openhat")
        #expect(t.steps[1] && t.steps[2])
        #expect(t.velocities[1] == 0.5)
        #expect(t.velocities[2] == Velocity.defaultStored)
        #expect(t.velocities[25] == 0.7)
    }

    @Test func invertToTwenty() {
        let pv = makeEngine().patternView
        let src = source16(pv)
        manualRow(pv, "openhat", length: 32, on: [30])
        pv.setLength(20, for: "openhat")
        pv.invertManual(track: "hihat", onto: "openhat")
        expectInverse(pv, "openhat", of: src, length: 20)
        let s = pv.steps(for: "openhat")
        // Source 0 on, 1-2 off, 3 on: hidden source steps 16-19 are all on
        // and would give [] if the source were read at i.
        #expect(hits(s).filter { $0 >= 16 && $0 < 20 } == [17, 18])
        #expect(s[30])
    }

    @Test func invertToGeneratedTarget() {
        let pv = makeEngine().patternView
        let src = source16(pv)
        pv.setLength(12, for: "clap")
        pv.setRhythmMode(track: "clap", mode: .euclidean(EuclideanGenerator(k: 3, n: 12)))
        pv.invertManual(track: "hihat", onto: "clap")
        #expect(pv.rhythmMode(for: "clap") == .manual)
        expectInverse(pv, "clap", of: src, length: 12)
        #expect(pv.length(for: "clap") == 12)
    }

    @Test func invertToEmptyAndFullSource() {
        let pv = makeEngine().patternView
        manualRow(pv, "hihat", length: 16, on: [])
        pv.invertManual(track: "hihat", onto: "openhat")
        let n = pv.length(for: "openhat")
        #expect(pv.steps(for: "openhat").prefix(n).allSatisfy { $0 })
        pv.applyFill(track: "hihat", .sixteenths)
        pv.invertManual(track: "hihat", onto: "openhat")
        #expect(pv.steps(for: "openhat").prefix(n).allSatisfy { !$0 })
    }

    @Test func invertToIsOneUndoStep() {
        let engine = makeEngine()
        let pv = engine.patternView
        _ = source16(pv)
        manualRow(pv, "openhat", length: 12, on: [1])
        engine.patternHistory.clear()
        let before = allPatterns(pv)
        pv.invertManual(track: "hihat", onto: "openhat")
        engine.undo()
        #expect(allPatterns(pv) == before)
        #expect(!engine.patternHistory.canUndo)
        #expect(engine.patternHistory.redoName == "Invert to \(pv.displayName(for: "openhat"))")
    }

    @Test func invertToSelfIsNoOp() {
        let engine = makeEngine()
        let pv = engine.patternView
        _ = source16(pv)
        engine.patternHistory.clear()
        let before = allPatterns(pv)
        pv.invertManual(track: "hihat", onto: "hihat")
        #expect(allPatterns(pv) == before)
        #expect(!engine.patternHistory.canUndo)
    }

    @Test func invertToFromKeptStems() throws {
        let pv = try TrackLengthPersistenceTests.load(TrackLengthIdentityTests.old16())
        let clapBefore = pv.trackPattern("clap")
        let clapSteps = pv.steps(for: "clap")
        let clapLen = pv.length(for: "clap")
        pv.invertManual(track: "clap", onto: "kick")
        #expect(track(pv, "clap").stemA != nil)
        #expect(pv.trackPattern("clap") == clapBefore)
        let kick = pv.steps(for: "kick")
        for i in 0..<pv.length(for: "kick") {
            #expect(kick[i] == !clapSteps[i % clapLen], "step \(i)")
        }
    }

    @Test func invertToTargetKeptStems() throws {
        let pv = try TrackLengthPersistenceTests.load(TrackLengthIdentityTests.old16())
        let recorder = DriftRecorder()
        pv.onDriftInputsChanged = { recorder.calls.append($0) }
        let kickBefore = pv.trackPattern("kick")
        pv.invertManual(track: "kick", onto: "clap")
        let t = track(pv, "clap")
        #expect(t.stemA == nil && t.stemB == nil)
        #expect(recorder.calls.contains("clap"))
        #expect(pv.trackPattern("kick") == kickBefore)
    }

    @Test func invertDropsKeptStems() throws {
        let pv = try TrackLengthPersistenceTests.load(TrackLengthIdentityTests.old16())
        let recorder = DriftRecorder()
        pv.onDriftInputsChanged = { recorder.calls.append($0) }
        pv.invertManual(track: "clap")
        let t = track(pv, "clap")
        #expect(t.stemA == nil && t.stemB == nil)
        #expect(recorder.calls.contains("clap"))
    }
}
