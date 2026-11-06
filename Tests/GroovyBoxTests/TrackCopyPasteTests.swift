import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

@Suite("Track copy, paste and clear")
@MainActor
struct TrackCopyPasteTests {

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let publisher = engine.attachSetupPublisher()
        publisher.publishAll(tracks: engine.patternView.pending.tracks,
                             userParams: engine.patternView.params)
        return engine
    }

    private func idx(_ name: String) -> Int { Const.tracks.firstIndex(of: name)! }

    private func publishedEngine(_ engine: SequencerEngine, _ track: String) -> Int32 {
        engine.setupPublisher!.waitUntilIdle()
        return Int32(engine.streaming.lastSetups[idx(track)].engine)
    }

    private func mix(_ pv: PatternView, _ t: String) -> [AnyHashable] {
        let m = pv.pending.tracks[pv.pending.trackIndex(for: t)!]
        return [m.gain, m.pan, m.panSpread, m.timbreDrift, m.displayName ?? "",
                m.customColor ?? "", m.muted, m.soloed, pv.trackFXUIState[t] != nil]
    }

    @Test("paste copies mode, pattern and sound, and keeps mix and FX")
    func pasteCopiesPatternAndSound() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "bass", mode: .euclidean(EuclideanGenerator(k: 5, n: pv.masterLength)))
        pv.setNote(track: "bass", step: 0, note: "E2")
        pv.setGain(track: "clap", gain: 0.4)
        pv.setPan(track: "clap", pan: 0.3)
        pv.setCustomColor(track: "clap", hex: "#112233")
        pv.trackFXUIState["clap"] = TrackFXUIState(filterOn: true)
        let mixBefore = mix(pv, "clap")
        let fxBefore = pv.trackFXUIState["clap"]

        engine.copyTrack("bass")
        engine.pasteTrack("clap")

        #expect(pv.trackPattern("clap") == pv.trackPattern("bass"))
        #expect(pv.engineName(for: "clap") == pv.engineName(for: "bass"))
        #expect(pv.params["clap"] == pv.params["bass"])
        #expect(mix(pv, "clap") == mixBefore)
        #expect(pv.trackFXUIState["clap"] == fxBefore)
    }

    @Test("a polyrhythm paste has stems on the target")
    func polyrhythmStems() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "bass", mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)))
        engine.copyTrack("bass")
        engine.pasteTrack("clap")
        let t = pv.pending.tracks[pv.pending.trackIndex(for: "clap")!]
        #expect(t.stemA != nil && t.stemB != nil)
        #expect(t.rhythmMode == pv.rhythmMode(for: "bass"))
    }

    @Test("paste re-resolves synth LFO bindings, undo resolves them back, and the setup republishes")
    func pasteResolvesAndPublishes() {
        let engine = makeEngine()
        let pv = engine.patternView
        let target = "clap"
        engine.setEngine(track: target, engine: WaveguideEngine())
        engine.lfos[0].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: idx(target), kind: .synth, param: "wg_hp"), amount: 0.5),
            LFOBinding(target: LFOTarget(trackIndex: idx(target), kind: .synth, param: "pitch_drop"), amount: 0.5),
        ]
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthEngine == Int32(GDSP_ENGINE_WAVEGUIDE))
        #expect(publishedEngine(engine, target) == Int32(GDSP_ENGINE_WAVEGUIDE))

        engine.setEngine(track: "bass", engine: PitchSweepDrum())
        engine.copyTrack("bass")
        engine.pasteTrack(target)
        #expect(pv.engineName(for: target) == PitchSweepDrum().name)
        let wgHp = engine.lfos[0].bindings[0].target
        let drop = engine.lfos[0].bindings[1].target
        #expect(wgHp.synthEngine == Int32(GDSP_ENGINE_NONE), "key the pasted engine lacks")
        #expect(wgHp.synthSlot == -1)
        #expect(drop.synthEngine == Int32(GDSP_ENGINE_PITCHSWEEP), "key the pasted engine has")
        #expect(drop.synthSlot != -1)
        #expect(publishedEngine(engine, target) == publishedEngine(engine, "bass"))
        #expect(publishedEngine(engine, target) != Int32(GDSP_ENGINE_WAVEGUIDE))

        engine.undo()
        let restored = engine.lfos[0].bindings[0].target
        #expect(restored.synthEngine == Int32(GDSP_ENGINE_WAVEGUIDE))
        #expect(restored.synthSlot != -1)
        #expect(publishedEngine(engine, target) == Int32(GDSP_ENGINE_WAVEGUIDE))
    }

    @Test("undo of a paste restores engine, params, pattern and setup")
    func undoPaste() {
        let engine = makeEngine()
        let pv = engine.patternView
        engine.setEngine(track: "clap", engine: WaveguideEngine())
        pv.setRhythmMode(track: "bass", mode: .euclidean(EuclideanGenerator(k: 5, n: pv.masterLength)))
        engine.setEngine(track: "bass", engine: PitchSweepDrum())
        let name = pv.engineName(for: "clap")
        let params = pv.params["clap"]
        let pattern = pv.trackPattern("clap")
        let published = publishedEngine(engine, "clap")

        engine.patternHistory.clear()
        engine.copyTrack("bass")
        engine.pasteTrack("clap")
        #expect(pv.engineName(for: "clap") != name)
        #expect(engine.patternHistory.undoName == "Paste Track")
        engine.undo()
        #expect(engine.patternHistory.canUndo == false, "one step")
        #expect(pv.engineName(for: "clap") == name)
        #expect(pv.params["clap"] == params)
        #expect(pv.trackPattern("clap") == pattern)
        #expect(publishedEngine(engine, "clap") == published)
        engine.redo()
        #expect(pv.engineName(for: "clap") == PitchSweepDrum().name)
    }

    @Test("editing the source after copy leaves the clipboard alone")
    func clipboardIsValueCopy() {
        let engine = makeEngine()
        engine.copyTrack("kick")
        let clip = engine.clipboard
        engine.patternView.toggleCell(track: "kick", step: 1)
        engine.patternView.setNote(track: "kick", step: 2, note: "G3")
        #expect(engine.clipboard == clip)
        #expect(engine.canPaste)
    }

    @Test("paste with an empty clipboard changes nothing and records nothing")
    func emptyPaste() {
        let engine = makeEngine()
        engine.patternHistory.clear()
        let before = engine.patternView.trackPattern("clap")
        #expect(!engine.canPaste)
        engine.pasteTrack("clap")
        #expect(engine.patternView.trackPattern("clap") == before)
        #expect(engine.patternHistory.canUndo == false)
    }

    private func checkCleared(_ engine: SequencerEngine, _ track: String) {
        let pv = engine.patternView
        let n = Const.maxSteps
        let t = pv.pending.tracks[pv.pending.trackIndex(for: track)!]
        #expect(t.rhythmMode == .manual)
        #expect(t.steps == Array(repeating: false, count: n))
        #expect(t.manualSteps == Array(repeating: false, count: n))
        #expect(t.velocities == Array(repeating: Velocity.defaultStored, count: n))
        #expect(t.notes == Array(repeating: "C2", count: n))
        #expect(t.patternOffset == 0)
        #expect(t.stemA == nil && t.stemB == nil)
    }

    @Test("clear resets Manual, Euclidean and Polyrhythm tracks, keeps sound, and undoes")
    func clear() {
        let engine = makeEngine()
        let pv = engine.patternView
        let modes: [RhythmMode] = [
            .manual,
            .euclidean(EuclideanGenerator(k: 5, n: pv.masterLength)),
            .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)),
        ]
        var drifted: [String] = []
        let drift = pv.onDriftInputsChanged
        pv.onDriftInputsChanged = { track in
            drifted.append(track)
            drift?(track)
        }
        for mode in modes {
            let track = "snare"
            // Toggling converts a generated track to Manual, so the
            // generator mode is set last.
            pv.setRhythmMode(track: track, mode: .manual)
            pv.toggleCell(track: track, step: 2)
            pv.setNote(track: track, step: 1, note: "A3")
            pv.setRhythmMode(track: track, mode: mode)
            let multiStem = mode.multiStemResult() != nil
            let set = pv.pending.tracks[pv.pending.trackIndex(for: track)!]
            #expect(set.rhythmMode == mode)
            if mode != .manual { #expect(set.rhythmMode != .manual, "still generated") }
            if multiStem { #expect(set.stemA != nil && set.stemB != nil) }
            let name = pv.engineName(for: track)
            let params = pv.params[track]
            let fx = pv.trackFXUIState[track]
            let before = pv.trackPattern(track)
            engine.patternHistory.clear()
            drifted = []

            engine.clearPattern(track)
            checkCleared(engine, track)
            #expect(pv.engineName(for: track) == name)
            #expect(pv.params[track] == params)
            #expect(pv.trackFXUIState[track] == fx)
            #expect(engine.patternHistory.undoName == "Clear Pattern")
            if multiStem { #expect(drifted == [track], "multi-stem clear republishes") }

            engine.undo()
            let undone = pv.pending.tracks[pv.pending.trackIndex(for: track)!]
            #expect(pv.trackPattern(track) == before)
            #expect(undone.rhythmMode == mode)
            if multiStem { #expect(undone.stemA != nil && undone.stemB != nil) }
        }
    }
}
