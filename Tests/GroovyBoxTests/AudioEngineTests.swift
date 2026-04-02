import Testing
@testable import GroovyBox

@Suite("Audio Engine Tests")
struct AudioEngineTests {

    @Test("Engine initialization")
    func engineInitialization() async throws {
        let engine = GroovyBox.AudioEngine()

        #expect(engine.pattern.bpm == 120.0)
        #expect(engine.isPlaying == false)
        #expect(engine.currentStep == -1)
    }

    @Test("Toggle step updates pattern")
    func toggleStepUpdatesPattern() async throws {
        let engine = GroovyBox.AudioEngine()

        engine.toggleStep(track: "kick", step: 0)
        #expect(engine.pattern.steps["kick"]?[0] == true)

        engine.toggleStep(track: "kick", step: 0)
        #expect(engine.pattern.steps["kick"]?[0] == false)
    }

    @Test("Set BPM updates pattern")
    func setBPMUpdatesPattern() async throws {
        let engine = GroovyBox.AudioEngine()

        engine.setBPM(140.0)
        #expect(engine.pattern.bpm == 140.0)
    }

    @Test("Set groove updates pattern")
    func setGrooveUpdatesPattern() async throws {
        let engine = GroovyBox.AudioEngine()

        engine.setGroove("Straight")
        #expect(engine.pattern.groove == "Straight")
        #expect(engine.pattern.grooveOffsets.allSatisfy { $0 == 0.0 })
    }

    @Test("Clear pattern resets all steps")
    func clearPatternResetsAllSteps() async throws {
        let engine = GroovyBox.AudioEngine()

        engine.toggleStep(track: "kick", step: 0)
        engine.toggleStep(track: "snare", step: 4)

        engine.clearPattern()

        for track in Const.tracks {
            let allFalse = engine.pattern.steps[track]?.allSatisfy { !$0 } ?? false
            #expect(allFalse == true, "Track \(track) should be cleared")
        }
    }
}
