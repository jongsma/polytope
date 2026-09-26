import Testing
@testable import GroovyBox

/// Reference box so the hook closure can record calls.
private final class HookRecorder {
    var calls: [String] = []
}

@Suite("PatternView timbre-drift hook")
struct PatternViewDriftHookTests {
    private func makeView() -> (PatternView, HookRecorder) {
        let pv = PatternView()
        let rec = HookRecorder()
        pv.onDriftInputsChanged = { rec.calls.append($0) }
        return (pv, rec)
    }

    private let poly = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8))

    @Test("Entering and leaving a multi-stem mode fires the hook")
    func stemTransitions() {
        let (pv, rec) = makeView()
        pv.setRhythmMode(track: "kick", mode: poly)
        #expect(rec.calls == ["kick"])

        pv.setRhythmMode(track: "kick", mode: .manual)
        #expect(rec.calls == ["kick", "kick"])

        pv.setRhythmMode(track: "kick", mode: poly)
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 8)))
        #expect(rec.calls.count == 4)
    }

    @Test("Regenerating while staying multi-stem does not fire the hook")
    func noFireWithinMultiStem() {
        let (pv, rec) = makeView()
        pv.setRhythmMode(track: "kick", mode: poly)
        rec.calls.removeAll()

        pv.setRhythmMode(track: "kick",
                         mode: .polyrhythm(PolyrhythmGenerator(k1: 5, n1: 8, k2: 3, n2: 8)))
        pv.regenerateSteps(track: "kick")
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 8)))
        rec.calls.removeAll()
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 5, n: 8)))
        #expect(rec.calls.isEmpty)
    }

    @Test("Changing drift on a multi-stem track fires the hook")
    func driftOnMultiStem() {
        let (pv, rec) = makeView()
        pv.setRhythmMode(track: "snare", mode: poly)
        rec.calls.removeAll()

        pv.setTimbreDrift(track: "snare", drift: 0.5)
        #expect(rec.calls == ["snare"])
        #expect(pv.timbreDrift(for: "snare") == 0.5)

        // Same value again: nothing to re-render.
        pv.setTimbreDrift(track: "snare", drift: 0.5)
        #expect(rec.calls == ["snare"])
    }

    @Test("Changing drift on a single-stem track does not fire the hook")
    func driftOnSingleStem() {
        let (pv, rec) = makeView()
        pv.setTimbreDrift(track: "snare", drift: 0.7)
        #expect(rec.calls.isEmpty)
        #expect(pv.timbreDrift(for: "snare") == 0.7)
    }
}
