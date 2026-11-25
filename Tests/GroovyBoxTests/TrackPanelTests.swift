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

    @Test("the MONO pill's title, tooltip and VoiceOver texts")
    func monoTexts() {
        #expect(TrackMonoText.title == "MONO")
        #expect(TrackMonoText.tooltip == "A new hit cuts this track's previous hit")
        #expect(TrackMonoText.accessibilityLabel == "Mono")
        #expect(TrackMonoText.accessibilityValue(isOn: true) == "On")
        #expect(TrackMonoText.accessibilityValue(isOn: false) == "Off")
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

    // MARK: - VELOCITY knob

    @Test("the VELOCITY knob reads -- with nothing held, else the units")
    func velocityDisplay() {
        #expect(TrackPanel.velocityDisplay(nil) == "--")
        #expect(TrackPanel.velocityDisplay(96) == "96")
    }

    @Test("VoiceOver reads the VELOCITY knob's units, or No steps held")
    func velocityAccessibilityValue() {
        #expect(TrackPanel.velocityAccessibilityValue(nil) == "No steps held")
        #expect(TrackPanel.velocityAccessibilityValue(96) == "96")
        #expect(KnobView.accessibilityValueText(override: "No steps held", displayLabel: "--",
                                                normalized: 1) == "No steps held")
        #expect(KnobView.accessibilityValueText(override: nil, displayLabel: "64",
                                                normalized: 0.5) == "64")
        #expect(KnobView.accessibilityValueText(override: nil, displayLabel: nil,
                                                normalized: 0.5) == "50%")
    }

    @Test("the VELOCITY knob writes whole units within 1...127")
    func velocityKnobUnits() {
        #expect(TrackPanel.velocityUnits(63.6) == 64)
        #expect(TrackPanel.velocityUnits(0) == 1)
        #expect(TrackPanel.velocityUnits(300) == 127)
    }

    @Test("one knob drag sets every held step and is one undo step")
    func velocityKnobWritesAllHeld() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let pv = engine.patternView
        pv.setRhythmMode(track: "kick", mode: .manual)
        pv.setLength(16, for: "kick")
        for i in 0..<Const.maxSteps { pv.setStep(track: "kick", step: i, active: false) }
        for i in [2, 5, 9] { pv.setStep(track: "kick", step: i, active: true) }
        pv.setVelocity(track: "kick", steps: [2], units: 100, gestureKey: "stroke-velocity-a")
        pv.setVelocity(track: "kick", steps: [5], units: 60, gestureKey: "stroke-velocity-b")
        pv.toggleHeld(track: "kick", step: 2)
        pv.toggleHeld(track: "kick", step: 5)
        #expect(pv.heldSteps == HeldSteps(track: "kick", steps: [2, 5]))
        #expect(pv.heldVelocityUnits() == 100)
        engine.patternHistory.clear()
        let before = pv.velocities(for: "kick")

        for units in [40, 30] {
            pv.setVelocity(track: "kick", steps: [2, 5], units: units,
                           gestureKey: "stroke-velocity-K")
        }
        let kick = pv.pending.tracks[pv.pending.trackIndex(for: "kick")!]
        #expect(kick.velocities[2] == Velocity.stored(units: 30))
        #expect(kick.velocities[5] == Velocity.stored(units: 30))
        #expect(kick.velocities[9] == Velocity.defaultStored)
        #expect(pv.heldSteps == HeldSteps(track: "kick", steps: [2, 5]))

        engine.undo()
        #expect(pv.velocities(for: "kick") == before)
        #expect(!engine.patternHistory.canUndo)
    }
}
