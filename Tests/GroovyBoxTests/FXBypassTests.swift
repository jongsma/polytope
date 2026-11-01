import Testing
import Foundation
@testable import GroovyBox

/// Per-lane FX bypass (spec 2026-10-31): the flags on `PatternView` and the
/// one gate in the engine setters, pinned once per push path.
@Suite("FX bypass")
@MainActor
struct FXBypassTests {
    private static let kick = "kick"
    private static let snare = "snare"

    /// The on-flags and every param field, so states compare
    /// (`FXState` is not `Equatable`).
    private func audible(_ s: FXState) -> [String] {
        [
            "filter \(s.filterOn) \(s.filterType) \(s.filterFreq) \(s.filterRes) \(s.filterDrive)",
            "model \(s.filterModel) \(s.filterSlope) \(s.filterBass) \(s.filterVoice)",
            "crush \(s.crushOn) \(s.crushRate) \(s.crushBits)",
            "stutter \(s.stutterOn) \(s.stutterLen)",
        ]
    }

    private func editKick(_ engine: SequencerEngine, _ change: (inout TrackFXUIState) -> Void) {
        var ui = engine.patternView.trackFX(Self.kick)
        change(&ui)
        engine.patternView.setTrackFX(Self.kick, ui)
    }

    @Test("bypass is per lane, and toggle flips it")
    func bypassIsPerLane() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        engine.setFXBypassed(true, scope: .track(Self.kick))
        #expect(pv.isFXBypassed(.track(Self.kick)))
        #expect(!pv.isFXBypassed(.track(Self.snare)))
        #expect(!pv.isFXBypassed(.master))
        engine.setFXBypassed(true, scope: .master)
        #expect(pv.isFXBypassed(.master))
        #expect(pv.masterFXBypassed)
        #expect(pv.isFXBypassed(.track(Self.kick)))
        engine.setFXBypassed(false, scope: .master)
        #expect(pv.isFXBypassed(.track(Self.kick)))
        engine.setFXBypassed(true, scope: .track("nope"))
        #expect(!pv.isFXBypassed(.track("nope")))

        engine.toggleFXBypass(.track(Self.snare))
        #expect(pv.isFXBypassed(.track(Self.snare)))
        engine.toggleFXBypass(.track(Self.snare))
        #expect(!pv.isFXBypassed(.track(Self.snare)))
    }

    @Test("track bypass switches filter, crush and stutter off and keeps their settings")
    func trackBypassSilencesFilterCrushStutter() {
        let engine = SequencerEngine()
        editKick(engine) {
            $0.filterOn = true; $0.filterModel = 1; $0.filterSlope = 1; $0.filterBass = 0.4
            $0.filterFreq = 350
            $0.crushOn = true; $0.crushBits = 6
            $0.stutterOn = true; $0.stutterLen = 2
        }
        engine.applyAllTrackFX()
        let snareBefore = audible(engine.testTrackFXStates[1])
        engine.setFXBypassed(true, scope: .track(Self.kick))
        let s = engine.testTrackFXStates[0]
        #expect(!s.filterOn && !s.crushOn && !s.stutterOn)
        #expect(s.filterModel == 1 && s.filterSlope == 1 && s.filterBass == 0.4)
        #expect(s.filterFreq == 350 && s.crushBits == 6 && s.stutterLen == 2)
        #expect(audible(engine.testTrackFXStates[1]) == snareBefore)
    }

    @Test("track bypass closes the delay and reverb sends and keeps their types")
    func trackBypassClosesDelayAndReverbSends() {
        let engine = SequencerEngine()
        editKick(engine) { $0.delayType = 2; $0.reverbType = 1 }
        engine.applyAllTrackFX()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        #expect(engine.testDelayProcessors[0].sendTarget == 0)
        #expect(engine.testReverbProcessors[0].sendTarget == 0)
        #expect(engine.testDelayProcessors[0].type == 2)
        #expect(engine.testReverbProcessors[0].type == 1)
        #expect(engine.testDelayProcessors[1].sendTarget == 1)
        #expect(engine.testReverbProcessors[1].sendTarget == 1)
    }

    @Test("un-bypass restores the lane exactly")
    func unbypassRestoresExactly() {
        let engine = SequencerEngine()
        editKick(engine) {
            $0.filterOn = true; $0.filterModel = 2; $0.filterVoice = 1; $0.filterFreq = 640
            $0.crushOn = true; $0.crushRate = 3
            $0.stutterOn = true; $0.stutterLen = 8
            $0.delayType = 2; $0.reverbType = 1
        }
        engine.applyAllTrackFX()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.setFXBypassed(false, scope: .track(Self.kick))
        let ui = engine.patternView.trackFX(Self.kick)
        #expect(audible(engine.testTrackFXStates[0]) == audible(ui.toFXState()))
        #expect(engine.testDelayProcessors[0].sendTarget == 1)
        #expect(engine.testReverbProcessors[0].sendTarget == 1)
        #expect(engine.testDelayProcessors[0].type == 2)
        #expect(engine.testReverbProcessors[0].type == 1)
    }

    @Test("a knob edit while bypassed reaches the engine silently")
    func knobEditWhileBypassedStaysSilent() {
        let engine = SequencerEngine()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        editKick(engine) { $0.filterFreq = 300; $0.filterOn = true }
        // FXPanel's pushState path.
        engine.setTrackFX(index: 0, state: engine.patternView.trackFX(Self.kick).toFXState())
        #expect(engine.testTrackFXStates[0].filterOn == false)
        #expect(engine.testTrackFXStates[0].filterFreq == 300)
        engine.setFXBypassed(false, scope: .track(Self.kick))
        #expect(engine.testTrackFXStates[0].filterOn == true)
        #expect(engine.testTrackFXStates[0].filterFreq == 300)
    }

    @Test("Mixer pills while bypassed change the effect but stay silent")
    func mixerPillsWhileBypassedStaySilent() {
        let engine = SequencerEngine()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        var state = engine.patternView.trackFX(Self.kick).toFXState()
        state.crushOn = true
        engine.setTrackFX(index: 0, state: state)
        engine.setTrackDelay(index: 0, type: 3, params: [:])
        engine.setTrackReverb(index: 0, type: 2, params: [:])
        #expect(engine.testTrackFXStates[0].crushOn == false)
        #expect(engine.testDelayProcessors[0].type == 3)
        #expect(engine.testReverbProcessors[0].type == 2)
        #expect(engine.testDelayProcessors[0].sendTarget == 0)
        #expect(engine.testReverbProcessors[0].sendTarget == 0)
    }

    @Test("an LFO assign's section auto-enable stays silent while bypassed")
    func assignAutoEnableWhileBypassedStaysSilent() {
        let engine = SequencerEngine()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        #expect(engine.patternView.trackFX(Self.kick).filterOn == false)
        engine.modAssign.begin(forLFOIndex: 0)
        engine.modAssign.commit(target: LFOTarget(trackIndex: 0, kind: .filterFreq), on: engine)
        #expect(engine.patternView.trackFX(Self.kick).filterOn == true)
        #expect(engine.testTrackFXStates[0].filterOn == false)
        engine.setFXBypassed(false, scope: .track(Self.kick))
        #expect(engine.testTrackFXStates[0].filterOn == true)
    }

    @Test("a BPM resync of a synced delay keeps a bypassed send closed")
    func bpmResyncWhileBypassedStaysSilent() {
        let engine = SequencerEngine()
        editKick(engine) { $0.delayType = 1; $0.dlSyncEuclid = true }
        engine.applyAllTrackFX()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.setBPM(140)
        #expect(engine.testDelayProcessors[0].sendTarget == 0)
        #expect(engine.testDelayProcessors[0].type == 1)
    }

    @Test("load pushes keep a bypassed lane silent")
    func loadPushWhileBypassedStaysSilent() {
        let engine = SequencerEngine()
        editKick(engine) { $0.filterOn = true; $0.delayType = 1; $0.reverbType = 1 }
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.applyTrackFX(index: 0)
        #expect(engine.testTrackFXStates[0].filterOn == false)
        #expect(engine.testDelayProcessors[0].sendTarget == 0)
        #expect(engine.testReverbProcessors[0].sendTarget == 0)
        engine.applyAllTrackFX()
        #expect(engine.testTrackFXStates[0].filterOn == false)
        #expect(engine.testDelayProcessors[0].sendTarget == 0)
        #expect(engine.testReverbProcessors[0].sendTarget == 0)
    }

    @Test("master bypass gates every master push")
    func masterBypassGatesEveryPush() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        var m = TrackFXUIState()
        m.filterOn = true; m.filterModel = 1; m.filterFreq = 450
        pv.setTrackFX(PatternView.masterFXKey, m)
        engine.setFXBypassed(true, scope: .master)
        #expect(engine.testMasterFXState.filterOn == false)
        engine.setMasterFX(state: m.toFXState())
        #expect(engine.testMasterFXState.filterOn == false)
        #expect(engine.testMasterFXState.filterModel == 1)
        #expect(engine.testMasterFXState.filterFreq == 450)
        engine.applyAllTrackFX()
        #expect(engine.testMasterFXState.filterOn == false)
        engine.setFXBypassed(false, scope: .master)
        #expect(engine.testMasterFXState.filterOn == true)
        #expect(engine.testMasterFXState.filterFreq == 450)
    }

    @Test("an LFO on a bypassed filter never switches it on")
    func lfoOnBypassedFilterStaysOff() {
        let rig = AudioThreadSafetyTests.EngineRig { pv in
            for s in stride(from: 0, to: 16, by: 4) { pv.setStep(track: Self.kick, step: s, active: true) }
            var ui = pv.trackFX(Self.kick)
            ui.filterOn = true
            pv.setTrackFX(Self.kick, ui)
        }
        let engine = rig.engine
        engine.applyAllTrackFX()
        engine.lfos[0].enabled = true
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: 1)]
        engine.setFXBypassed(true, scope: .track(Self.kick))
        rig.render(samples: 4 * rig.stepSamples)
        #expect(engine.testTrackFXStates[0].filterOn == false)
    }

    @Test("bypass is not saved")
    func bypassIsNotSaved() throws {
        let engine = SequencerEngine()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let before = try encoder.encode(GroovyPreset.from(patternView: engine.patternView, engine: engine))
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.setFXBypassed(true, scope: .master)
        let after = try encoder.encode(GroovyPreset.from(patternView: engine.patternView, engine: engine))
        #expect(before == after)
    }

    @Test("a rename keeps the bypass, which follows the track id")
    func renameKeepsBypass() {
        let engine = SequencerEngine()
        editKick(engine) { $0.filterOn = true }
        engine.applyAllTrackFX()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.patternView.setDisplayName(track: Self.kick, name: "Boom")
        #expect(engine.patternView.isFXBypassed(.track(Self.kick)))
        #expect(engine.testTrackFXStates[0].filterOn == false)
    }

    @Test("export honours a track bypass: dry kick, no filter, no echo (mix and stem)")
    func exportHonoursTrackBypass() {
        let steps: (PatternView) -> Void = { pv in
            pv.setGroove("Straight")
            for s in stride(from: 0, to: 16, by: 4) { pv.setStep(track: Self.kick, step: s, active: true) }
        }
        let a = AudioThreadSafetyTests.EngineRig { pv in
            steps(pv)
            var ui = pv.trackFX(Self.kick)
            ui.filterOn = true; ui.filterType = 0; ui.filterFreq = 200
            ui.delayType = 1
            pv.setTrackFX(Self.kick, ui)
        }
        a.engine.applyAllTrackFX()
        a.engine.setFXBypassed(true, scope: .track(Self.kick))
        let b = AudioThreadSafetyTests.EngineRig(steps)
        b.engine.applyAllTrackFX()

        func export(_ engine: SequencerEngine, _ output: OfflineRender.Output) -> StereoBuffer {
            OfflineRender.render(engine.makeExportSnapshot(dry: false), trackIndices: [0],
                                 steps: 16, repetitions: 1, tail: .ringOut, output: output)[0]
        }
        for output in [OfflineRender.Output.mix, .stems] {
            let outA = export(a.engine, output)
            let outB = export(b.engine, output)
            #expect(outA.left.count == outB.left.count, "\(output)")
            let peak = outB.left.map(abs).max() ?? 0
            #expect(peak > 0.01, "the dry kick is audible")
            let dl = zip(outA.left, outB.left).map { abs($0 - $1) }.max() ?? 0
            let dr = zip(outA.right, outB.right).map { abs($0 - $1) }.max() ?? 0
            #expect(dl <= 1e-5 && dr <= 1e-5, "bypassed \(output) export differs by \(dl) / \(dr)")
        }
    }

    // MARK: - Load, sound presets, transport

    @Test("Open clears every bypass and the loaded FX reach the engine")
    func openClearsEveryBypass() {
        let source = SequencerEngine()
        editKick(source) { $0.filterOn = true; $0.filterFreq = 500 }
        var m = TrackFXUIState()
        m.filterOn = true
        m.filterFreq = 800
        source.patternView.setTrackFX(PatternView.masterFXKey, m)
        let preset = GroovyPreset.from(patternView: source.patternView, engine: source)

        let engine = SequencerEngine()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.setFXBypassed(true, scope: .master)
        SessionPersistence.applyLoaded(preset, to: engine, limiterCeiling: nil)
        for id in Const.tracks { #expect(!engine.patternView.isFXBypassed(.track(id))) }
        #expect(!engine.patternView.isFXBypassed(.master))
        #expect(engine.testTrackFXStates[0].filterOn)
        #expect(engine.testMasterFXState.filterOn)
        for d in engine.testDelayProcessors { #expect(d.sendTarget == 1) }
        for r in engine.testReverbProcessors { #expect(r.sendTarget == 1) }
    }

    @Test("a sound preset keeps the track's bypass")
    func soundPresetKeepsBypass() {
        let engine = SequencerEngine()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        var fx = TrackFXUIState()
        fx.filterOn = true
        fx.delayType = 2
        let sound = SoundPreset(name: "t", engineName: engine.patternView.pending.tracks[0].engine.name,
                                synthParams: [:], fx: fx)
        #expect(engine.applySound(sound, to: Self.kick))
        #expect(engine.patternView.isFXBypassed(.track(Self.kick)))
        #expect(engine.patternView.trackFX(Self.kick) == fx)
        #expect(engine.testTrackFXStates[0].filterOn == false)
        #expect(engine.testDelayProcessors[0].type == 2)
        #expect(engine.testDelayProcessors[0].sendTarget == 0)
    }

    @Test("undo keeps the bypass")
    func undoKeepsBypass() {
        let engine = SequencerEngine()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.patternView.toggleCell(track: Self.kick, step: 3)
        engine.undo()
        #expect(engine.patternView.isFXBypassed(.track(Self.kick)))
    }

    @Test("transport start settles a send closed while stopped")
    func transportStartSettlesSends() {
        let engine = SequencerEngine()
        editKick(engine) { $0.delayType = 1 }
        engine.applyAllTrackFX()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.prepareTransport(limiterCeiling: nil)
        #expect(engine.testDelayProcessors[0].sendGain == 0)
    }
}
