import Testing
@testable import GroovyBox

@Suite("Sequencer Engine Tests")
struct SequencerEngineTests {

    @Test("Engine starts not playing")
    func startsNotPlaying() {
        let engine = GroovyBox.SequencerEngine()
        #expect(engine.isPlaying == false)
        #expect(engine.currentStep == -1)
    }

    @Test("Pattern view reflects default BPM")
    func defaultBPM() {
        let engine = GroovyBox.SequencerEngine()
        #expect(engine.patternView.bpm == 120.0)
    }

    @Test("Toggle step updates pattern view")
    func toggleStep() {
        let engine = GroovyBox.SequencerEngine()
        engine.setStep(track: "kick", step: 0, active: true)
        #expect(engine.patternView.isStepActive(track: "kick", step: 0) == true)
        engine.setStep(track: "kick", step: 0, active: false)
        #expect(engine.patternView.isStepActive(track: "kick", step: 0) == false)
    }

    @Test("Set BPM updates pattern view")
    func setBPM() {
        let engine = GroovyBox.SequencerEngine()
        engine.setBPM(140.0)
        #expect(engine.patternView.bpm == 140.0)
    }

    @Test("Set groove updates pattern view")
    func setGroove() {
        let engine = GroovyBox.SequencerEngine()
        engine.setGroove("Straight")
        #expect(engine.patternView.groove == "Straight")
    }

    @Test("Clear all resets all steps")
    func clearAll() {
        let engine = GroovyBox.SequencerEngine()
        engine.setStep(track: "kick", step: 0, active: true)
        engine.setStep(track: "snare", step: 4, active: true)
        engine.clearAll()
        for track in Const.tracks {
            for step in 0..<16 {
                #expect(engine.patternView.isStepActive(track: track, step: step) == false)
            }
        }
    }
}

@Suite("SequencerEngine FX apply")
@MainActor
struct SequencerEngineFXApplyTests {
    @Test("applyAllTrackFX pushes every track's UI FX to the audio state")
    func applyAllTrackFXPushes() {
        let engine = SequencerEngine()
        for (i, name) in Const.tracks.enumerated() {
            var fx = engine.patternView.trackFX(name)
            fx.filterOn = i.isMultiple(of: 2)
            fx.crushOn = !i.isMultiple(of: 2)
            fx.crushBits = Double(4 + i)
            engine.patternView.setTrackFX(name, fx)
        }
        engine.applyAllTrackFX()
        let states = engine.testTrackFXStates
        for i in Const.tracks.indices {
            #expect(states[i].filterOn == i.isMultiple(of: 2))
            #expect(states[i].crushOn == !i.isMultiple(of: 2))
            #expect(states[i].crushBits == 4 + i)
        }
    }
}
