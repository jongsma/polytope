import SwiftUI
import Testing
@testable import GroovyBox

/// Reference box so the drift hook can record calls.
private final class BrushHookRecorder {
    var calls: [String] = []
}

@Suite("PatternView brush, fill, and shift")
struct PatternViewBrushTests {
    private func idx(_ pv: PatternView, _ track: String) -> Int {
        pv.pending.trackIndex(for: track)!
    }

    private func hits(_ steps: [Bool]) -> [Int] {
        steps.indices.filter { steps[$0] }
    }

    @Test("Brushing a Manual row sets the step and keeps manualSteps in sync")
    func brushManual() {
        let pv = PatternView()
        pv.applyBrush(track: "kick", step: 3, active: true)
        #expect(pv.steps(for: "kick")[3])
        #expect(pv.pending.tracks[idx(pv, "kick")].manualSteps == pv.steps(for: "kick"))
        pv.applyBrush(track: "kick", step: 3, active: false)
        #expect(!pv.steps(for: "kick")[3])
    }

    @Test("Brushing a generated row converts it to Manual with exactly the displayed steps")
    func brushConvertsGenerated() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.setPatternOffset(track: "kick", offset: 2)
        let shown = pv.steps(for: "kick")
        let target = shown.firstIndex(of: false)!

        pv.applyBrush(track: "kick", step: target, active: true)

        guard case .manual = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Manual"); return
        }
        var expected = shown
        expected[target] = true
        #expect(pv.steps(for: "kick") == expected)
        #expect(pv.patternOffset(for: "kick") == 0)
        #expect(pv.pending.tracks[idx(pv, "kick")].manualSteps == expected)
    }

    @Test("A brush that changes nothing does not convert a generated row")
    func noOpDoesNotConvert() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        let on = pv.steps(for: "kick").firstIndex(of: true)!
        pv.applyBrush(track: "kick", step: on, active: true)
        guard case .euclidean = pv.rhythmMode(for: "kick") else {
            Issue.record("should still be Euclidean"); return
        }
    }

    @Test("Converting Polyrhythm drops its stems and fires the drift hook")
    func convertPolyrhythm() {
        let pv = PatternView()
        let rec = BrushHookRecorder()
        pv.onDriftInputsChanged = { rec.calls.append($0) }
        pv.setRhythmMode(track: "kick", mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)))
        rec.calls.removeAll()

        let shown = pv.steps(for: "kick")
        pv.toggleCell(track: "kick", step: shown.firstIndex(of: false)!)

        #expect(pv.stemA(for: "kick") == nil)
        #expect(pv.stemB(for: "kick") == nil)
        #expect(rec.calls == ["kick"])
        guard case .manual = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Manual"); return
        }
        #expect(pv.patternOffset(for: "kick") == 0)
    }

    @Test("setPatternOffset on a Manual track keeps offset 0 and steps unchanged")
    func manualOffsetStaysZero() {
        let pv = PatternView()
        pv.applyBrush(track: "kick", step: 2, active: true)
        let before = pv.steps(for: "kick")
        pv.setPatternOffset(track: "kick", offset: 3)
        #expect(pv.patternOffset(for: "kick") == 0)
        #expect(pv.steps(for: "kick") == before)
    }

    /// The source is fitted to the track length (R8), so a short source
    /// means a short track: cells past it are past the end.
    @Test("toggleCell past a short Phase source is a no-op")
    func phaseToggleOutOfRangeIsNoOp() {
        let pv = PatternView()
        let source = [Bool](repeating: false, count: 8)
        pv.setLength(8, for: "kick")
        pv.setRhythmMode(track: "kick", mode: .phase(PhaseGenerator(source: source, offset: 1)))
        let before = pv.steps(for: "kick")
        pv.toggleCell(track: "kick", step: 12)
        #expect(pv.steps(for: "kick") == before)
        guard case .phase(let gen) = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Phase"); return
        }
        #expect(gen.source == source)
    }

    @Test("isNewGesture detects a changed start location")
    @MainActor
    func newGestureDetection() {
        #expect(SequencerGrid.isNewGesture(stored: nil, startLocation: CGPoint(x: 1, y: 1)))
        #expect(!SequencerGrid.isNewGesture(stored: CGPoint(x: 1, y: 1), startLocation: CGPoint(x: 1, y: 1)))
        #expect(SequencerGrid.isNewGesture(stored: CGPoint(x: 1, y: 1), startLocation: CGPoint(x: 2, y: 1)))
    }

    @Test("Brushing a Phase row edits its source and keeps Phase")
    func brushPhase() {
        let pv = PatternView()
        let source = [Bool](repeating: false, count: 16)
        pv.setRhythmMode(track: "kick", mode: .phase(PhaseGenerator(source: source, offset: 2)))
        #expect(pv.brushState(track: "kick", step: 0) == false)

        pv.applyBrush(track: "kick", step: 0, active: true)

        guard case .phase(let gen) = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Phase"); return
        }
        #expect(gen.source[0])
        #expect(pv.brushState(track: "kick", step: 0) == true)
    }

    @Test("Brushing past a short Phase source is a silent no-op")
    func phaseOutOfRangeIsNoOp() {
        let pv = PatternView()
        let source = [Bool](repeating: false, count: 8)
        pv.setLength(8, for: "kick")
        pv.setRhythmMode(track: "kick", mode: .phase(PhaseGenerator(source: source, offset: 1)))
        let before = pv.steps(for: "kick")
        #expect(pv.brushState(track: "kick", step: 12) == false)
        pv.applyBrush(track: "kick", step: 12, active: true)
        #expect(pv.steps(for: "kick") == before)
        guard case .phase(let gen) = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Phase"); return
        }
        #expect(gen.source.count == 8)
    }

    @Test("toggleCell flips a cell and flips it back")
    func toggleCell() {
        let pv = PatternView()
        pv.toggleCell(track: "snare", step: 4)
        #expect(pv.steps(for: "snare")[4])
        pv.toggleCell(track: "snare", step: 4)
        #expect(!pv.steps(for: "snare")[4])
    }

    @Test("A fill gives newly switched-on steps velocity 100; steps that stay on keep theirs")
    func fillResetsNewStepsOnly() {
        let pv = PatternView()
        pv.applyBrush(track: "bass", step: 1, active: true)
        pv.applyBrush(track: "bass", step: 4, active: true)
        pv.setVelocity(track: "bass", step: 0, velocity: 0.3)
        pv.setVelocity(track: "bass", step: 4, velocity: 0.5)
        pv.setNote(track: "bass", step: 1, note: "E2")
        #expect(!pv.steps(for: "bass")[0])

        pv.applyFill(track: "bass", .fourOnFloor)

        #expect(hits(pv.steps(for: "bass")) == [0, 4, 8, 12])
        #expect(pv.velocity(track: "bass", step: 0) == Double(Velocity.defaultStored))
        #expect(pv.velocity(track: "bass", step: 4) == Double(Float(0.5)))
        #expect(pv.notes(for: "bass")[1] == "E2")
        #expect(pv.pending.tracks[idx(pv, "bass")].manualSteps == pv.steps(for: "bass"))
    }

    @Test("A step switched back on by brush, click or setStep starts at velocity 100")
    func brushOnResetsVelocity() {
        let pv = PatternView()
        pv.applyBrush(track: "kick", step: 3, active: true)
        pv.setVelocity(track: "kick", step: 3, velocity: 0.3)
        pv.applyBrush(track: "kick", step: 3, active: false)
        pv.applyBrush(track: "kick", step: 3, active: true)
        #expect(pv.velocity(track: "kick", step: 3) == Double(Velocity.defaultStored))

        pv.setVelocity(track: "kick", step: 3, velocity: 0.3)
        pv.toggleCell(track: "kick", step: 3)
        pv.toggleCell(track: "kick", step: 3)
        #expect(pv.steps(for: "kick")[3])
        #expect(pv.velocity(track: "kick", step: 3) == Double(Velocity.defaultStored))

        pv.setVelocity(track: "kick", step: 3, velocity: 0.3)
        pv.setStep(track: "kick", step: 3, active: false)
        pv.setStep(track: "kick", step: 3, active: true)
        #expect(pv.velocity(track: "kick", step: 3) == Double(Velocity.defaultStored))
    }

    @Test("Brushing a step off keeps its velocity")
    func brushOffKeepsVelocity() {
        let pv = PatternView()
        pv.applyBrush(track: "kick", step: 3, active: true)
        pv.setVelocity(track: "kick", step: 3, velocity: 0.3)
        pv.applyBrush(track: "kick", step: 3, active: false)
        #expect(!pv.steps(for: "kick")[3])
        #expect(pv.velocity(track: "kick", step: 3) == Double(Float(0.3)))
    }

    @Test("Brushing a Phase source step on gives that step velocity 100")
    func phaseBrushOnResetsVelocity() {
        let pv = PatternView()
        let source = [Bool](repeating: false, count: 16)
        pv.setRhythmMode(track: "kick", mode: .phase(PhaseGenerator(source: source, offset: 2)))
        pv.setVelocity(track: "kick", step: 2, velocity: 0.3)
        #expect(pv.velocity(track: "kick", step: 2) == Double(Float(0.3)))
        pv.applyBrush(track: "kick", step: 2, active: true)
        #expect(pv.brushState(track: "kick", step: 2))
        #expect(pv.velocity(track: "kick", step: 2) == Double(Velocity.defaultStored))
    }

    @Test("A fill covers the full pattern length, not just the visible 16")
    func fillCoversFullLength() {
        let pv = PatternView()
        pv.setAllLengths(32)
        pv.applyFill(track: "kick", .fourOnFloor)
        #expect(hits(pv.steps(for: "kick")) == [0, 4, 8, 12, 16, 20, 24, 28])
    }

    @Test("A fill on a generated row converts it to Manual")
    func fillConverts() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.applyFill(track: "kick", .backbeat)
        guard case .manual = pv.rhythmMode(for: "kick") else {
            Issue.record("expected Manual"); return
        }
        #expect(hits(pv.steps(for: "kick")) == [4, 12])
    }

    @Test("Shift moves steps, velocities and notes together and wraps")
    func shiftMovesEverything() {
        let pv = PatternView()
        pv.applyBrush(track: "bass", step: 0, active: true)
        pv.applyBrush(track: "bass", step: 15, active: true)
        pv.setVelocity(track: "bass", step: 0, velocity: 0.3)
        pv.setNote(track: "bass", step: 0, note: "E2")

        pv.shiftManual(track: "bass", by: 1)

        #expect(hits(pv.steps(for: "bass")) == [0, 1])          // 15 wrapped to 0
        #expect(pv.velocity(track: "bass", step: 1) == Double(Float(0.3)))
        #expect(pv.notes(for: "bass")[1] == "E2")
        #expect(pv.pending.tracks[idx(pv, "bass")].manualSteps == pv.steps(for: "bass"))

        pv.shiftManual(track: "bass", by: -1)
        #expect(hits(pv.steps(for: "bass")) == [0, 15])
        #expect(pv.notes(for: "bass")[0] == "E2")
    }

    @Test("Shift wraps over the full length at 32 steps")
    func shiftWrapsAt32() {
        let pv = PatternView()
        pv.setAllLengths(32)
        pv.applyBrush(track: "kick", step: 31, active: true)
        pv.shiftManual(track: "kick", by: 1)
        #expect(hits(pv.steps(for: "kick")) == [0])
    }

    @Test("Switching to Manual via the picker clears the rotate offset")
    func pickerToManualClearsOffset() {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.setPatternOffset(track: "kick", offset: 3)
        pv.setRhythmMode(track: "kick", mode: .manual)
        #expect(pv.patternOffset(for: "kick") == 0)
    }

    @Test("A legacy preset with a Manual offset loads with the same steps and offset 0")
    func legacyManualOffsetBaked() {
        var steps = [Bool](repeating: false, count: 16)
        steps[2] = true
        steps[6] = true
        let preset = GroovyPreset(
            bpm: 120,
            groove: "Straight",
            stepCount: 16,
            bassNotes: [String](repeating: "C2", count: 16),
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: steps,
                    velocities: [Float](repeating: 1.0, count: 16),
                    gain: 1.0,
                    muted: false,
                    patternOffset: 2,
                    panSpread: 0.6,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .manual),
                    synthParams: [:],
                    engineName: "DualOscNoise"
                )
            ]
        )
        let pv = PatternView()
        pv.loadPreset(preset)

        #expect(pv.length(for: "kick") == 16)
        #expect(Array(pv.steps(for: "kick").prefix(16)) == steps)
        #expect(pv.patternOffset(for: "kick") == 0)

        // No compounding: one shift moves every hit exactly one step.
        pv.shiftManual(track: "kick", by: 1)
        #expect(hits(pv.steps(for: "kick")) == [3, 7])
    }
}
