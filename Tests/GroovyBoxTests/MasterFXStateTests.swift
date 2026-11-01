import Testing
import Foundation
@testable import GroovyBox

/// The master's own filter / crush / stutter state (spec 2026-10-17).
@Suite("Master FX state")
@MainActor
struct MasterFXStateTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("editing the master filter leaves the selected track alone")
    func masterEditLeavesTrack() {
        let pv = SequencerEngine().patternView
        let before = pv.trackFX("kick")
        var m = pv.trackFX(PatternView.masterFXKey)
        m.filterOn = true
        m.filterFreq = 400
        m.filterDrive = 0.3
        pv.setTrackFX(PatternView.masterFXKey, m)
        #expect(pv.trackFX("kick") == before)
        #expect(pv.trackFX(PatternView.masterFXKey).filterFreq == 400)
    }

    @Test("the master's filter, crush and stutter survive save and restore")
    func masterRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = SequencerEngine()
        var m = TrackFXUIState()
        m.filterOn = true; m.filterType = 3; m.filterFreq = 2500; m.filterRes = 6; m.filterDrive = 0.7
        m.crushOn = true; m.crushBits = 8
        m.stutterOn = true; m.stutterLen = 2
        source.patternView.setTrackFX(PatternView.masterFXKey, m)
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = SequencerEngine()
        let preset = try SessionPersistence.loadPreset(from: dir)
        target.patternView.loadPreset(preset)
        let back = target.patternView.trackFX(PatternView.masterFXKey)
        #expect(back.filterOn && back.filterType == 3 && back.filterFreq == 2500)
        #expect(back.filterRes == 6 && back.filterDrive == 0.7)
        #expect(back.crushOn && back.crushBits == 8 && back.stutterOn && back.stutterLen == 2)
    }

    @Test("master ladder survives BYPASS on and off")
    func masterLadderBypass() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        var m = TrackFXUIState()
        m.filterOn = true; m.filterModel = 1; m.filterSlope = 1; m.filterBass = 0.4
        pv.setTrackFX(PatternView.masterFXKey, m)
        engine.applyAllTrackFX()
        #expect(engine.testMasterFXState.filterModel == 1)
        pv.masterFXBypassed = true
        engine.applyAllTrackFX()
        #expect(engine.testMasterFXState.filterOn == false)
        // Bypass keeps the filter tap, so a ladder master does not engine-fade.
        #expect(engine.testMasterFXState.filterModel == 1 && engine.testMasterFXState.filterSlope == 1)
        #expect(pv.trackFX(PatternView.masterFXKey).toFXState().bypassed().filterModel == 1)
        pv.masterFXBypassed = false
        engine.applyAllTrackFX()
        let s = engine.testMasterFXState
        #expect(s.filterModel == 1 && s.filterSlope == 1 && s.filterBass == 0.4)
    }

    @Test("master scream voice survives BYPASS on and off")
    func masterScreamBypass() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        var m = TrackFXUIState()
        m.filterOn = true; m.filterModel = 2; m.filterVoice = 1
        pv.setTrackFX(PatternView.masterFXKey, m)
        engine.applyAllTrackFX()
        #expect(engine.testMasterFXState.filterModel == 2 && engine.testMasterFXState.filterVoice == 1)
        pv.masterFXBypassed = true
        engine.applyAllTrackFX()
        #expect(engine.testMasterFXState.filterOn == false)
        #expect(engine.testMasterFXState.filterModel == 2 && engine.testMasterFXState.filterVoice == 1)
        #expect(pv.trackFX(PatternView.masterFXKey).toFXState().bypassed().filterVoice == 1)
        pv.masterFXBypassed = false
        engine.applyAllTrackFX()
        let s = engine.testMasterFXState
        #expect(s.filterOn && s.filterModel == 2 && s.filterVoice == 1)
    }

    @Test("a file without master FX loads the master as all off")
    func oldFileMasterOff() throws {
        let source = SequencerEngine()
        var m = TrackFXUIState()
        m.filterOn = true
        source.patternView.setTrackFX(PatternView.masterFXKey, m)
        var preset = GroovyPreset.from(patternView: source.patternView, engine: source)
        preset.masterFX = nil
        let target = SequencerEngine()
        var t = TrackFXUIState()
        t.filterOn = true
        target.patternView.setTrackFX(PatternView.masterFXKey, t)
        target.patternView.loadPreset(preset)
        #expect(target.patternView.trackFX(PatternView.masterFXKey) == TrackFXUIState())
    }

    @Test("an old file's JSON without master FX loads the master as all off")
    func oldFileMasterOffFromJSON() throws {
        let oldFile = #"{"version": 1, "bpm": 120, "groove": "Straight", "stepCount": 16, "tracks": []}"#
        let preset = try GroovyPreset.decode(from: Data(oldFile.utf8))
        try #require(preset.masterFX == nil)
        let target = SequencerEngine()
        var t = TrackFXUIState()
        t.filterOn = true
        target.patternView.setTrackFX(PatternView.masterFXKey, t)
        SessionPersistence.applyLoaded(preset, to: target, limiterCeiling: nil)
        #expect(target.patternView.trackFX(PatternView.masterFXKey) == TrackFXUIState())
    }

    @Test("the master key is never a track name")
    func keyIsFree() {
        #expect(!Const.tracks.contains(PatternView.masterFXKey))
    }
}

/// Pins the gate on the load push path (`loadPreset` + `applyAllTrackFX`).
/// `SessionPersistence.applyLoaded` itself clears every bypass first
/// (`FXBypassTests.openClearsEveryBypass`).
@Suite("Master BYPASS on load")
@MainActor
struct MasterBypassLoadTests {
    private func loaded(bypassed: Bool) -> SequencerEngine {
        let source = SequencerEngine()
        var m = TrackFXUIState()
        m.filterOn = true
        m.filterFreq = 800
        source.patternView.setTrackFX(PatternView.masterFXKey, m)
        let preset = GroovyPreset.from(patternView: source.patternView, engine: source)
        let target = SequencerEngine()
        target.patternView.masterFXBypassed = bypassed
        target.patternView.loadPreset(preset)
        target.applyAllTrackFX()
        return target
    }

    @Test("with BYPASS lit, a loaded master filter stays off in the engine")
    func bypassHoldsOnLoad() {
        #expect(loaded(bypassed: true).testMasterFXState.filterOn == false)
    }

    @Test("without BYPASS, a loaded master filter reaches the engine")
    func loadReachesEngine() {
        let state = loaded(bypassed: false).testMasterFXState
        #expect(state.filterOn == true)
        #expect(state.filterFreq == 800)
    }
}
