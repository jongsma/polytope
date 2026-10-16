import Testing
@testable import GroovyBox

@Suite("Sequencer Pattern Tests")
struct SequencerPatternTests {

    @Test("Default pattern has 16 steps and 6 tracks")
    func defaultPattern() {
        let pattern = SequencerPattern()
        #expect(pattern.stepCount == 16)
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

    @Test("Default velocities are 1.0")
    func defaultVelocities() {
        let pattern = SequencerPattern()
        for track in pattern.tracks {
            #expect(track.velocities.allSatisfy { $0 == 1.0 })
        }
    }

    @Test("Step count can be changed to 32")
    func changeStepCount() {
        var pattern = SequencerPattern()
        pattern.setStepCount(32)
        #expect(pattern.stepCount == 32)
        for track in pattern.tracks {
            #expect(track.steps.count == 32)
            #expect(track.velocities.count == 32)
            #expect(track.notes.count == 32)
        }
        #expect(pattern.grooveOffsets.count == 32)
    }
}
