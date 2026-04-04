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
        }
        #expect(pattern.grooveOffsets.count == 32)
        #expect(pattern.bassNotes.count == 32)
    }

    @Test("Voice pool starts with all voices inactive")
    func voicePoolInactive() {
        let pool = VoicePool()
        #expect(pool.activeCount == 0)
    }

    @Test("Voice pool allocates and recycles")
    func voicePoolAllocRecycle() {
        var pool = VoicePool()
        let sample: [Float] = [1.0, 0.5, 0.0]
        let idx = pool.activate(trackIndex: 0, sample: sample, velocity: 0.8, gain: 1.0)
        #expect(idx != nil)
        #expect(pool.activeCount == 1)
        pool.deactivate(idx!)
        #expect(pool.activeCount == 0)
    }
}
