import Testing
import Foundation
@testable import GroovyBox

/// Reference box so the drift hook can record calls.
private final class DriftRecorder {
    var calls: [String] = []
}

/// Task 4 of the track-length plan: generators, fills, shift, clear,
/// randomise, undo, paste and Back over each track's own length.
@Suite("Track length edits")
@MainActor
struct TrackLengthEditTests {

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

    /// A Manual kick at length 32 whose step 20 is on, then cut to `length`.
    private func hiddenStep20(_ pv: PatternView, length: Int, track name: String = "kick") {
        pv.setLength(32, for: name)
        pv.setStep(track: name, step: 20, active: true)
        pv.setLength(length, for: name)
    }

    // MARK: - RhythmMode.fitted(to:) (R8)

    @Test func fittedEuclid() {
        let m = RhythmMode.euclidean(EuclideanGenerator(k: 9, n: 16)).fitted(to: 7)
        #expect(m == .euclidean(EuclideanGenerator(k: 7, n: 7)))
    }

    @Test func fittedPoly() {
        let a = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 5)).fitted(to: 12)
        #expect(a == .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 12, k2: 4, n2: 5)))
        let b = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 5, k2: 4, n2: 8)).fitted(to: 4)
        #expect(b == .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 4, k2: 4, n2: 4)))
        let tie = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)).fitted(to: 12)
        #expect(tie == .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 12, k2: 4, n2: 12)))
    }

    @Test func fittedPhase() {
        let source = (0..<16).map { $0 % 4 == 0 }
        guard case .phase(let g) = RhythmMode.phase(PhaseGenerator(source: source, offset: 9)).fitted(to: 7) else {
            Issue.record("not phase"); return
        }
        #expect(g.source == Array(source.prefix(7)))
        #expect(g.offset == 2)
        guard case .phase(let longer) = RhythmMode.phase(PhaseGenerator(source: source, offset: 3)).fitted(to: 20) else {
            Issue.record("not phase"); return
        }
        #expect(longer.source == source + [false, false, false, false])
        #expect(longer.offset == 3)
    }

    @Test func fittedTotalSteps() {
        #expect(RhythmMode.aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 16)).fitted(to: 7)
                == .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 7)))
        #expect(RhythmMode.cellular(CellularGenerator(rule: 90, totalSteps: 16)).fitted(to: 9)
                == .cellular(CellularGenerator(rule: 90, totalSteps: 9)))
        #expect(RhythmMode.manual.fitted(to: 5) == .manual)
    }

    // MARK: - Generator sync

    @Test func setLengthSyncsEuclid() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.setLength(7, for: "kick")
        #expect(pv.rhythmMode(for: "kick") == .euclidean(EuclideanGenerator(k: 3, n: 7)))
        #expect(Array(pv.steps(for: "kick").prefix(7)) == EuclideanGenerator(k: 3, n: 7).generate())
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 11)))
        #expect(pv.length(for: "kick") == 11)
    }

    /// One coalesced LENGTH drag fits from the mode it started with, so
    /// dragging below K and back restores K.
    @Test func lengthDragRestoresGenerator() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 9, n: 16)))
        pv.setRhythmMode(track: "clap", mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 16, k2: 5, n2: 12)))
        engine.patternHistory.clear()
        for n in [12, 5, 9, 16] { pv.setLength(n, for: "kick") }
        #expect(pv.rhythmMode(for: "kick") == .euclidean(EuclideanGenerator(k: 9, n: 16)))
        #expect(Array(pv.steps(for: "kick").prefix(16)) == EuclideanGenerator(k: 9, n: 16).generate())
        for n in [6, 16] { pv.setLength(n, for: "clap") }
        #expect(pv.rhythmMode(for: "clap") == .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 16, k2: 5, n2: 12)))
        engine.undo()
        engine.undo()
        #expect(!engine.patternHistory.canUndo)
        #expect(pv.rhythmMode(for: "kick") == .euclidean(EuclideanGenerator(k: 9, n: 16)))
    }

    @Test func setLengthPolyFollowsLarger() {
        let pv = PatternView()
        pv.setRhythmMode(track: "clap", mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 5)))
        #expect(pv.length(for: "clap") == 8)
        pv.setRhythmMode(track: "clap", mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 12)))
        #expect(pv.length(for: "clap") == 12)
        pv.setLength(10, for: "clap")
        #expect(pv.rhythmMode(for: "clap") == .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 10)))
        #expect(pv.stemA(for: "clap")?.count == Const.maxSteps)
        #expect(hits(pv.stemB(for: "clap") ?? []).allSatisfy { $0 < 10 })
    }

    @Test func setLengthFitsOtherGenerators() {
        let pv = PatternView()
        pv.setRhythmMode(track: "hihat", mode: .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 16)))
        pv.setPatternOffset(track: "hihat", offset: 12)
        pv.setLength(7, for: "hihat")
        #expect(pv.rhythmMode(for: "hihat") == .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 7)))
        #expect(pv.patternOffset(for: "hihat") == 6)
        #expect(hits(pv.steps(for: "hihat")).allSatisfy { $0 < 7 })
    }

    @Test func generatedShortenClearsTail() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 5, n: 32)))
        #expect(pv.length(for: "kick") == 32)
        pv.setLength(16, for: "kick")
        #expect(pv.steps(for: "kick")[16...].allSatisfy { !$0 })
        #expect(pv.steps(for: "kick").count == Const.maxSteps)
        pv.setLength(32, for: "kick")
        #expect(pv.rhythmMode(for: "kick") == .euclidean(EuclideanGenerator(k: 5, n: 32)))
        #expect(Array(pv.steps(for: "kick").prefix(32)) == EuclideanGenerator(k: 5, n: 32).generate())
    }

    @Test func manualShortenKeepsHidden() {
        let pv = PatternView()
        hiddenStep20(pv, length: 16)
        #expect(pv.steps(for: "kick")[20])
        pv.setLength(32, for: "kick")
        #expect(pv.steps(for: "kick")[20])
        #expect(pv.rhythmMode(for: "kick") == .manual)
    }

    // MARK: - Fill, shift

    @Test func fillOverLength() {
        let pv = PatternView()
        hiddenStep20(pv, length: 7)
        pv.applyFill(track: "kick", .sixteenths)
        #expect(hits(pv.steps(for: "kick")) == [0, 1, 2, 3, 4, 5, 6, 20])
        #expect(track(pv, "kick").manualSteps == pv.steps(for: "kick"))
    }

    @Test func shiftWithinLength() {
        let pv = PatternView()
        hiddenStep20(pv, length: 7)
        pv.setStep(track: "kick", step: 6, active: true)
        pv.shiftManual(track: "kick", by: 1)
        #expect(hits(pv.steps(for: "kick")) == [0, 20])
    }

    // MARK: - Clear (R19)

    @Test func clearResetsLength() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.defaultTrackLength = 32
        pv.setLength(7, for: "kick")
        pv.setResetsAtMaster(true, for: "kick")
        pv.setChokeGroup(3, for: "kick")
        pv.setStep(track: "kick", step: 2, active: true)
        engine.clearPattern("kick")
        let t = track(pv, "kick")
        #expect(t.length == 32)
        #expect(t.resetAtMaster == false)
        #expect(t.chokeGroup == 3)
        #expect(!t.steps.contains(true))
    }

    @Test func clearAllResetsLengths() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.defaultTrackLength = 64
        pv.setLength(7, for: "kick")
        pv.setResetsAtMaster(true, for: "kick")
        pv.setRhythmMode(track: "hihat", mode: .euclidean(EuclideanGenerator(k: 3, n: 11)))
        pv.setChokeGroup(2, for: "snare")
        let groups = pv.pending.tracks.map(\.chokeGroup)
        engine.clearAll()
        for t in pv.pending.tracks {
            #expect(t.length == 64, "\(t.name)")
            #expect(t.resetAtMaster == false, "\(t.name)")
            #expect(t.rhythmMode == .manual, "\(t.name)")
            #expect(!t.steps.contains(true), "\(t.name)")
        }
        #expect(pv.pending.tracks.map(\.chokeGroup) == groups)
    }

    // MARK: - Randomise / mutate

    @Test func randomiseUsesTrackLength() {
        let engine = makeEngine()
        let pv = engine.patternView
        var rng = SplitMix64(seed: 41)
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.setLength(7, for: "kick")
        engine.rollPattern(track: "kick", kind: .randomise, using: &rng)
        guard case .euclidean(let g) = pv.rhythmMode(for: "kick") else {
            Issue.record("not euclidean"); return
        }
        #expect(g.n == 7)
        #expect(pv.length(for: "kick") == 7)

        pv.setLength(5, for: "snare")
        for kind in [RollKind.randomise, .mutate, .randomise] {
            engine.rollPattern(track: "snare", kind: kind, using: &rng)
            #expect(hits(pv.steps(for: "snare")).allSatisfy { $0 < 5 }, "\(kind)")
            #expect(pv.steps(for: "snare").count == Const.maxSteps)
        }
    }

    @Test func randomiseKeepsHiddenSteps() {
        let engine = makeEngine()
        let pv = engine.patternView
        var rng = SplitMix64(seed: 42)
        hiddenStep20(pv, length: 8)
        for kind in [RollKind.randomise, .mutate, .mutate, .randomise] {
            engine.rollPattern(track: "kick", kind: kind, using: &rng)
            #expect(pv.steps(for: "kick")[20], "\(kind)")
            #expect(hits(pv.steps(for: "kick")).filter { $0 >= 8 } == [20], "\(kind)")
            #expect(track(pv, "kick").manualSteps == pv.steps(for: "kick"))
        }
        engine.stepBackPattern(track: "kick")
        #expect(pv.steps(for: "kick")[20])
    }

    // MARK: - Past the end (Review Focus 4)

    @Test func pastEndCellsInert() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setLength(7, for: "kick")
        pv.setLength(7, for: "snare")
        pv.setRhythmMode(track: "hihat", mode: .euclidean(EuclideanGenerator(k: 3, n: 7)))
        pv.setRhythmMode(track: "clap", mode: .phase(PhaseGenerator(
            source: (0..<16).map { $0 % 4 == 0 }, offset: 1)))
        pv.setLength(7, for: "clap")
        engine.patternHistory.clear()
        let before = pv.pending.tracks

        for name in ["kick", "snare", "hihat", "clap"] {
            pv.toggleCell(track: name, step: 10)
            pv.applyBrush(track: name, step: 10, active: true)
            pv.setStep(track: name, step: 10, active: true)
            pv.setNote(track: name, step: 10, note: "E2")
            pv.setVelocity(track: name, step: 10, velocity: 0.3)
            pv.strokeKey = "stroke"
            pv.applyBrush(track: name, step: 7, active: true)
            pv.strokeKey = nil
        }

        for (a, b) in zip(before, pv.pending.tracks) {
            #expect(a.steps == b.steps, "\(a.name)")
            #expect(a.notes == b.notes, "\(a.name)")
            #expect(a.velocities == b.velocities, "\(a.name)")
            #expect(a.rhythmMode == b.rhythmMode, "\(a.name)")
        }
        #expect(!engine.patternHistory.canUndo)
    }

    // MARK: - Undo, paste, Back (Review Focus 5)

    @Test func undoLengthRestoresHiddenSteps() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setLength(32, for: "kick")
        pv.setStep(track: "kick", step: 20, active: true)
        pv.setResetsAtMaster(true, for: "kick")
        engine.patternHistory.clear()
        pv.setLength(16, for: "kick")
        #expect(pv.length(for: "kick") == 16)
        engine.undo()
        #expect(pv.length(for: "kick") == 32)
        #expect(pv.resetsAtMaster("kick"))
        #expect(pv.steps(for: "kick")[20])
        engine.redo()
        #expect(pv.length(for: "kick") == 16)
        #expect(pv.steps(for: "kick")[20])
    }

    @Test func undoGeneratedLengthRestoresMode() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "hihat", mode: .euclidean(EuclideanGenerator(k: 5, n: 16)))
        let before = pv.trackPattern("hihat")
        engine.patternHistory.clear()
        pv.setLength(7, for: "hihat")
        engine.undo()
        #expect(pv.trackPattern("hihat") == before)
        #expect(pv.rhythmMode(for: "hihat") == .euclidean(EuclideanGenerator(k: 5, n: 16)))
    }

    @Test func pasteCarriesLength() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setLength(7, for: "kick")
        pv.setResetsAtMaster(true, for: "kick")
        pv.setStep(track: "kick", step: 3, active: true)
        engine.copyTrack("kick")
        pv.setLength(32, for: "snare")
        engine.pasteTrack("snare")
        #expect(pv.length(for: "snare") == 7)
        #expect(pv.resetsAtMaster("snare"))
        #expect(pv.steps(for: "snare")[3])
        engine.undo()
        #expect(pv.length(for: "snare") == 32)
        #expect(!pv.resetsAtMaster("snare"))
    }

    @Test func backResyncsLength() {
        let engine = makeEngine()
        let pv = engine.patternView
        var rng = SplitMix64(seed: 43)
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        engine.rollPattern(track: "kick", kind: .randomise, using: &rng)
        pv.setLength(7, for: "kick")
        engine.stepBackPattern(track: "kick")
        #expect(pv.rhythmMode(for: "kick").ownLength == 16)
        #expect(pv.length(for: "kick") == 16)
        #expect(pv.rhythmMode(for: "kick") == .euclidean(EuclideanGenerator(k: 3, n: 16)))
    }

    // MARK: - Kept stems (plan review 1)

    /// The old-16 fixture's clap opens as Manual with kept stems; returns
    /// it with a recorder on the drift hook.
    private func keptStems() throws -> (PatternView, DriftRecorder) {
        let pv = try TrackLengthPersistenceTests.load(TrackLengthIdentityTests.old16())
        #expect(track(pv, "clap").stemA != nil)
        #expect(track(pv, "clap").rhythmMode == .manual)
        let recorder = DriftRecorder()
        pv.onDriftInputsChanged = { recorder.calls.append($0) }
        return (pv, recorder)
    }

    private func expectStemsDropped(_ pv: PatternView, _ recorder: DriftRecorder,
                                    sourceLocation: SourceLocation = #_sourceLocation) {
        let t = track(pv, "clap")
        #expect(t.stemA == nil && t.stemB == nil, sourceLocation: sourceLocation)
        #expect(recorder.calls.contains("clap"), sourceLocation: sourceLocation)
    }

    @Test func fillDropsKeptStems() throws {
        let (pv, recorder) = try keptStems()
        pv.applyFill(track: "clap", .backbeat)
        expectStemsDropped(pv, recorder)
    }

    @Test func shiftDropsKeptStems() throws {
        let (pv, recorder) = try keptStems()
        pv.shiftManual(track: "clap", by: 1)
        expectStemsDropped(pv, recorder)
    }

    @Test func clearTrackDropsKeptStems() throws {
        let (pv, recorder) = try keptStems()
        pv.clearTrack("clap")
        expectStemsDropped(pv, recorder)
    }

    @Test func clearAllDropsKeptStems() throws {
        let (pv, recorder) = try keptStems()
        pv.clearAll()
        expectStemsDropped(pv, recorder)
    }

    @Test func setLengthDropsKeptStems() throws {
        let (pv, recorder) = try keptStems()
        let steps = pv.steps(for: "clap")
        pv.setLength(8, for: "clap")
        expectStemsDropped(pv, recorder)
        #expect(pv.steps(for: "clap") == steps)
    }
}
