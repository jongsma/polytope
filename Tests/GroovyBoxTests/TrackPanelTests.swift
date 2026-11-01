import Testing
@testable import GroovyBox

@Suite("TRACK tab")
@MainActor
struct TrackPanelTests {

    @Test("the reset pills read KEEP RUNNING then RESET AT MASTER, with their tooltips")
    func resetChoices() {
        #expect(TrackResetChoice.allCases.map(\.title) == ["KEEP RUNNING", "RESET AT MASTER"])
        #expect(TrackResetChoice.keepRunning.tooltip == "Loop at this track's own length")
        #expect(TrackResetChoice.resetAtMaster.tooltip == "Restart at step 1 each time the longest track wraps")
        #expect(TrackResetChoice(resetsAtMaster: false) == .keepRunning)
        #expect(TrackResetChoice(resetsAtMaster: true) == .resetAtMaster)
        #expect(TrackResetChoice.resetAtMaster.resetsAtMaster)
        #expect(!TrackResetChoice.keepRunning.resetsAtMaster)
    }

    @Test("the reset pills write the track's reset choice")
    func resetPillWrites() {
        let view = PatternView()
        view.setResetsAtMaster(TrackResetChoice.resetAtMaster.resetsAtMaster, for: "hihat")
        #expect(view.resetsAtMaster("hihat"))
        #expect(!view.resetsAtMaster("kick"))
    }

    @Test("the LENGTH knob writes whole steps within 1...64")
    func lengthKnobWholeSteps() {
        #expect(TrackPanel.lengthValue(6.6) == 7)
        #expect(TrackPanel.lengthValue(7.4) == 7)
        #expect(TrackPanel.lengthValue(0) == 1)
        #expect(TrackPanel.lengthValue(80) == Const.maxSteps)
        let view = PatternView()
        view.setLength(TrackPanel.lengthValue(6.8), for: "hihat")
        #expect(view.length(for: "hihat") == 7)
    }

    @Test("a new default length leaves open tracks; only cleared tracks take it")
    func defaultLengthOnlyNewOrCleared() {
        let view = PatternView()
        for t in view.pending.tracks { #expect(t.length == 16) }
        view.setDefaultTrackLength(32)
        #expect(view.defaultTrackLength == 32)
        for t in view.pending.tracks { #expect(t.length == 16) }

        view.clearPattern("hihat")
        #expect(view.length(for: "hihat") == 32)
        #expect(view.length(for: "kick") == 16)

        view.setDefaultTrackLength(64)
        view.clearAll()
        for t in view.pending.tracks { #expect(t.length == 64) }
    }

    @Test("the default length is clamped to 1...64")
    func defaultLengthClamped() {
        let view = PatternView()
        view.setDefaultTrackLength(0)
        #expect(view.defaultTrackLength == 1)
        view.setDefaultTrackLength(200)
        #expect(view.defaultTrackLength == Const.maxSteps)
    }

    /// The TRACK tab and the RHYTHM panel are never on screen together, so
    /// the Euclidean controls are re-created after a LENGTH change and seed
    /// N from the model. A K edit from those fresh controls keeps the new
    /// length; a K edit from controls still holding the old N would write
    /// the old length back.
    @Test("a LENGTH change followed by a Euclidean K edit keeps the new length")
    func lengthThenEuclidKeepsLength() {
        let view = PatternView()
        view.setRhythmMode(track: "hihat", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        view.setLength(7, for: "hihat")
        #expect(view.length(for: "hihat") == 7)

        // EuclideanControls.init seeds k / n from the model.
        guard case .euclidean(let seeded) = view.rhythmMode(for: "hihat") else {
            Issue.record("hihat left Euclidean")
            return
        }
        #expect(seeded.n == 7)
        // K edit: applyGenerator() writes the seeded N with the new K.
        view.setRhythmMode(track: "hihat", mode: .euclidean(EuclideanGenerator(k: 4, n: seeded.n)))
        #expect(view.length(for: "hihat") == 7)
        guard case .euclidean(let after) = view.rhythmMode(for: "hihat") else {
            Issue.record("hihat left Euclidean")
            return
        }
        #expect(after.k == 4)
        #expect(after.n == 7)

        // The hazard the exclusive tabs avoid: a stale N = 16 is a length edit.
        view.setRhythmMode(track: "hihat", mode: .euclidean(EuclideanGenerator(k: 4, n: 16)))
        #expect(view.length(for: "hihat") == 16)
    }
}
