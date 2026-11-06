import Testing
@testable import GroovyBox

@Suite("Sequencer Pattern Tests")
struct SequencerPatternTests {

    @Test("Default pattern has 16 steps and 6 tracks")
    func defaultPattern() {
        let pattern = SequencerPattern()
        #expect(pattern.masterLength == 16)
        #expect(pattern.tracks.count == 6)
        #expect(pattern.bpm == 120.0)
    }

    @Test("All steps start inactive")
    func allStepsInactive() {
        let pattern = SequencerPattern()
        for track in pattern.tracks {
            #expect(track.steps.allSatisfy { !$0 })
        }
    }

    @Test("Default velocities are 100/127")
    func defaultVelocities() {
        let pattern = SequencerPattern()
        for track in pattern.tracks {
            #expect(track.velocities.allSatisfy { $0 == Velocity.defaultStored })
        }
    }

    @Test("Every track's length can be changed to 32; storage stays 64")
    func changeTrackLength() {
        var pattern = SequencerPattern()
        pattern.setTrackLengths(32)
        #expect(pattern.masterLength == 32)
        for track in pattern.tracks {
            #expect(track.length == 32)
            #expect(track.steps.count == Const.maxSteps)
            #expect(track.velocities.count == Const.maxSteps)
            #expect(track.notes.count == Const.maxSteps)
        }
        #expect(pattern.grooveOffsets.count == Const.maxSteps)
    }

    // MARK: - Per-track length (track length plan, Task 2)

    @Test func trackStepKeepRunning() {
        #expect(SequencerPattern.trackStep(length: 7, resetAtMaster: false,
                                           masterStep: 23 % 16, stepsElapsed: 23) == 2)
    }

    @Test func trackStepReset() {
        // Master 35: elapsed 67 is master step 32.
        #expect(SequencerPattern.trackStep(length: 7, resetAtMaster: true,
                                           masterStep: 32, stepsElapsed: 67) == 4)
        #expect(SequencerPattern.trackStep(length: 7, resetAtMaster: true,
                                           masterStep: 0, stepsElapsed: 35) == 0)
    }

    @Test func trackStepStopped() {
        #expect(SequencerPattern.trackStep(length: 7, resetAtMaster: false,
                                           masterStep: -1, stepsElapsed: -1) == -1)
        #expect(SequencerPattern.trackStep(length: 7, resetAtMaster: true,
                                           masterStep: -1, stepsElapsed: 5) == -1)
    }

    @Test func masterLengthIsLongest() {
        var p = SequencerPattern()
        p.tracks[0].length = 7
        p.tracks[1].length = 16
        p.tracks[2].length = 35
        #expect(p.masterLength == 35)
        p.preparePublished(stepSamples: 1000)
        #expect(p.publishedMasterLength == 35)
        #expect(p.clampingLengths(to: 16).masterLength == 16)
        #expect(p.clampingLengths(to: 16).tracks[0].length == 7)
    }

    @Test("preparePublished fills every track's note indices (A7)")
    func preparePublishedFillsNoteIndices() {
        var p = SequencerPattern()
        let t = p.tracks.count - 1
        p.tracks[t].notes[0] = "E1"
        p.tracks[t].notes[1] = "B3"
        p.tracks[t].notes[2] = "X9"
        #expect(p.tracks[t].publishedNoteIndices.isEmpty)
        p.preparePublished(stepSamples: 1000)
        #expect(Array(p.tracks[t].publishedNoteIndices.prefix(3)) == [2, 20, 7])
        for track in p.tracks { #expect(track.publishedNoteIndices.count == Const.maxSteps) }
    }

    @Test func arraysAreMaxSteps() {
        let p = SequencerPattern()
        for t in p.tracks {
            #expect(t.steps.count == 64)
            #expect(t.velocities.count == 64)
            #expect(t.notes.count == 64)
            #expect(t.manualSteps.count == 64)
            #expect(t.length == 16)
            #expect(!t.resetAtMaster)
        }
    }

    @Test func grooveFillsMaxSteps() {
        var p = SequencerPattern()
        p.setGroove("Swing 65%")
        #expect(p.grooveOffsets.count == 64)
        #expect(p.grooveOffsets[17] == 0.12)
        #expect(p.grooveOffsets[16] == 0)
    }
}
