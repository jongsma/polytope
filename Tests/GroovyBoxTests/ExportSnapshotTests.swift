import Testing
import Foundation
@testable import GroovyBox

/// `ExportSnapshot` (export matches playback, Task 2): fresh private DSP
/// state built from the live UI settings, never the live engine's objects.
@Suite("Export snapshot")
@MainActor
struct ExportSnapshotTests {
    private static let kick = "kick"

    private func editKick(_ engine: SequencerEngine, _ change: (inout TrackFXUIState) -> Void) {
        var ui = engine.patternView.trackFX(Self.kick)
        change(&ui)
        engine.patternView.setTrackFX(Self.kick, ui)
    }

    @Test("the snapshot copies track FX from the UI into fresh processors")
    func snapshotCopiesTrackFX() {
        let engine = SequencerEngine()
        editKick(engine) { $0.filterOn = true; $0.filterFreq = 300; $0.delayType = 1; $0.reverbType = 1 }
        engine.applyAllTrackFX()
        let snap = engine.makeExportSnapshot(dry: false)
        #expect(snap.trackFX[0].filterOn == true)
        #expect(snap.trackFX[0].filterFreq == 300)
        #expect(snap.fxChain.delays[0].type == 1)
        #expect(snap.fxChain.reverbs[0].type == 1)
        #expect(snap.fxChain.delays[0].sendTarget == 1)
        #expect(snap.fxChain.delays[0].sendGain == 1)
        #expect(snap.fxChain.delays.count == Const.tracks.count)
        for i in snap.fxChain.delays.indices {
            #expect(snap.fxChain.delays[i] !== engine.testDelayProcessors[i])
            #expect(snap.fxChain.reverbs[i] !== engine.testReverbProcessors[i])
        }
        #expect(snap.filterBank !== engine.filterBank)
        #expect(snap.masterBusChain !== engine.masterBusChain)
        #expect(snap.setups.count == engine.streaming.lastSetups.count)
        #expect(snap.pattern.tracks.map(\.chokeGroup) == engine.patternView.pending.tracks.map(\.chokeGroup))
        #expect(snap.dry == false)
    }

    @Test("the snapshot pattern is pending with groove samples at the live step length")
    func snapshotPattern() {
        let engine = SequencerEngine()
        engine.setGroove("Swing 65%")
        var expected = engine.patternView.pending
        expected.preparePublished(stepSamples: SequencerPosition.stepSamples(bpm: expected.bpm))
        let snap = engine.makeExportSnapshot(dry: false)
        #expect(!expected.grooveOffsetSamples.isEmpty)
        #expect(snap.pattern.bpm == expected.bpm)
        #expect(snap.pattern.grooveOffsetSamples == expected.grooveOffsetSamples)
    }

    @Test("the snapshot honours lane and master bypass")
    func snapshotHonoursLaneBypass() {
        let engine = SequencerEngine()
        editKick(engine) { $0.filterOn = true; $0.filterModel = 1; $0.delayType = 2; $0.reverbType = 1 }
        var master = engine.patternView.trackFX(PatternView.masterFXKey)
        master.filterOn = true
        engine.patternView.setTrackFX(PatternView.masterFXKey, master)
        engine.applyAllTrackFX()
        engine.setFXBypassed(true, scope: .track(Self.kick))
        engine.setFXBypassed(true, scope: .master)
        let snap = engine.makeExportSnapshot(dry: false)
        #expect(snap.trackFX[0].filterOn == false)
        #expect(snap.trackFX[0].filterModel == 1)
        #expect(snap.fxChain.delays[0].type == 2)
        #expect(snap.fxChain.delays[0].sendTarget == 0)
        #expect(snap.fxChain.delays[0].sendGain == 0)
        #expect(snap.fxChain.reverbs[0].sendTarget == 0)
        #expect(snap.fxChain.reverbs[0].sendGain == 0)
        #expect(snap.fxChain.delays[1].sendTarget == 1)
        #expect(snap.masterFX.filterOn == false)
    }

    @Test("a dry snapshot has every FX off and an empty master bus")
    func drySnapshotIsDry() {
        let engine = SequencerEngine()
        editKick(engine) {
            $0.filterOn = true; $0.crushOn = true; $0.stutterOn = true
            $0.delayType = 2; $0.reverbType = 1
        }
        var master = engine.patternView.trackFX(PatternView.masterFXKey)
        master.filterOn = true
        engine.patternView.setTrackFX(PatternView.masterFXKey, master)
        engine.applyAllTrackFX()
        let snap = engine.makeExportSnapshot(dry: true)
        #expect(snap.dry)
        for s in snap.trackFX {
            #expect(!s.filterOn && !s.crushOn && !s.stutterOn)
        }
        #expect(!snap.masterFX.filterOn && !snap.masterFX.crushOn && !snap.masterFX.stutterOn)
        #expect(snap.masterBusChain.effects.isEmpty)
        for d in snap.fxChain.delays { #expect(d.type == 0) }
        for r in snap.fxChain.reverbs { #expect(r.type == 0) }
    }

    @Test("the snapshot master chain matches the live one after a rebuild")
    func masterChainMatchesLive() {
        let engine = SequencerEngine()
        engine.setDynamicsParams(["comp_threshold": -20])
        engine.setAnalogParams(["tape_bypass": 0])
        engine.rebuildMasterChain(preferenceLimiterCeiling: -0.3)
        let snap = engine.makeExportSnapshot(dry: false)
        engine.masterBusChain.adoptPending()
        let live = engine.masterBusChain.effects
        let copy = snap.masterBusChain.effects
        #expect(copy.map { String(describing: type(of: $0)) } == live.map { String(describing: type(of: $0)) })
        #expect(copy.map(\.bypass) == live.map(\.bypass))
        #expect(!copy.isEmpty)
        for (a, b) in zip(copy, live) { #expect(a !== b) }
    }

    @Test("LFOs are copied: free keep their phase, synced reset as at Play")
    func lfoPhasesSnapshot() {
        let engine = SequencerEngine()
        let free = engine.lfos[0]
        free.enabled = true
        free.rateMode = .free
        free.phase = 0.37
        free.sampleHoldValue = 0.25
        free.bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: 0.5)]
        let synced = engine.lfos[1]
        synced.enabled = true
        synced.rateMode = .sync
        synced.division = .half
        synced.phase = 0.6
        synced.lastGridCycles = 3.6
        let snap = engine.makeExportSnapshot(dry: false)
        #expect(snap.lfos.count == engine.lfos.count)
        #expect(snap.lfos[0].phase == 0.37)
        #expect(snap.lfos[0].sampleHoldValue == 0.25)
        #expect(snap.lfos[1].phase == 0)
        #expect(snap.lfos[1].lastGridCycles == 0)
        #expect(snap.lfos[1].division == .half)
        for (a, b) in zip(snap.lfos, engine.lfos) {
            #expect(a !== b)
            #expect(a.bindings == b.bindings)
            #expect(a.enabled == b.enabled)
            #expect(a.rateMode == b.rateMode)
        }
        // The live LFOs are untouched.
        #expect(synced.phase == 0.6)
    }

    @Test("TAIL defaults to LOOP and round-trips RING OUT")
    func tailPreferenceDefaultsToLoop() {
        let suite = "test.prefs.exportTail"
        let prefs = Preferences.makeForTesting(suiteName: suite)
        #expect(prefs.defaultExportTail == .loop)
        prefs.defaultExportTail = .ringOut
        #expect(UserDefaults(suiteName: suite)!.string(forKey: Preferences.defaultExportTailKey)
                == ExportTail.ringOut.rawValue)
        #expect(ExportTail.loop.displayName == "LOOP")
        #expect(ExportTail.ringOut.displayName == "RING OUT")
    }
}
