import Testing
import Foundation
@testable import GroovyBox

@Suite("Mono model")
@MainActor
struct MonoModelTests {

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        return engine
    }

    private func prefs(_ name: String) -> Preferences {
        Preferences.makeForTesting(suiteName: "MonoModelTests.\(name)")
    }

    private func monos(_ pv: PatternView) -> Set<String> {
        Set(pv.pending.tracks.filter(\.mono).map(\.name))
    }

    @Test("MONO starts off on every track, in a fresh engine and a blank preset")
    func defaultOff() {
        let engine = makeEngine()
        #expect(monos(engine.patternView).isEmpty)
        for track in Const.tracks { #expect(!engine.patternView.isMono(track)) }
        #expect(!engine.patternView.isMono("no-such-track"))
        let blank = GroovyPreset.blank(preferences: prefs("blank"))
        #expect(blank.tracks.allSatisfy { !($0.mono ?? false) })
    }

    @Test("setMono stores the flag and publishes once")
    func setMonoPublishesOnce() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        let before = pv.handoff.publishCountForTesting
        pv.setMono(true, for: "bass")
        #expect(pv.isMono("bass"))
        let idx = try #require(pv.pending.trackIndex(for: "bass"))
        #expect(pv.handoff.publishCountForTesting == before + 1)
        #expect(pv.handoff.latestPublished.tracks[idx].mono == true)
    }

    @Test("setting the same value adds no undo step")
    func sameValueNoStep() {
        let engine = makeEngine()
        engine.patternHistory.clear()
        engine.patternView.setMono(false, for: "kick")
        #expect(engine.patternHistory.canUndo == false)
    }

    @Test("MONO undoes and redoes, republishing each time")
    func undoRedoRestoresMono() {
        let engine = makeEngine()
        let pv = engine.patternView
        engine.patternHistory.clear()
        pv.setMono(true, for: "kick")
        #expect(engine.patternHistory.undoName == "Mono")

        var count = pv.handoff.publishCountForTesting
        engine.undo()
        #expect(!pv.isMono("kick"))
        #expect(pv.handoff.publishCountForTesting > count)
        #expect(engine.patternHistory.canUndo == false)

        count = pv.handoff.publishCountForTesting
        engine.redo()
        #expect(pv.isMono("kick"))
        #expect(pv.handoff.publishCountForTesting > count)
    }

    @Test("paste and Clear Pattern leave MONO alone")
    func pasteAndClearKeepMono() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setMono(true, for: "kick")
        engine.copyTrack("snare")
        engine.pasteTrack("kick")
        #expect(pv.isMono("kick"))
        engine.undo()
        #expect(pv.isMono("kick"))
        engine.clearPattern("kick")
        #expect(pv.isMono("kick"))
    }

    @Test("MONO survives save and load")
    func saveLoadRoundTrip() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setMono(true, for: "kick")
        pv.setMono(true, for: "bass")
        let data = try GroovyPreset.from(patternView: pv, engine: engine).encode()
        let preset = try GroovyPreset.decode(from: data)

        let other = makeEngine()
        other.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        #expect(monos(other.patternView) == ["kick", "bass"])
    }

    @Test("a pattern with MONO off writes no mono key")
    func monoOffWritesNoKey() throws {
        let engine = makeEngine()
        let data = try GroovyPreset.from(patternView: engine.patternView, engine: engine).encode()
        #expect(!String(decoding: data, as: UTF8.self).contains("\"mono\""))
        engine.patternView.setMono(true, for: "kick")
        let on = try GroovyPreset.from(patternView: engine.patternView, engine: engine).encode()
        #expect(String(decoding: on, as: UTF8.self).contains("\"mono\""))
    }

    @Test("an old file and a factory preset load with MONO off on every track")
    func oldFileLoadsOff() throws {
        let source = makeEngine()
        let data = try GroovyPreset.from(patternView: source.patternView, engine: source).encode()
        #expect(!String(decoding: data, as: UTF8.self).contains("\"mono\""))
        let preset = try GroovyPreset.decode(from: data)

        let engine = makeEngine()
        for track in Const.tracks { engine.patternView.setMono(true, for: track) }
        engine.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        #expect(monos(engine.patternView).isEmpty)

        let factory = try #require(FactoryPresets.all.first)
        for track in Const.tracks { engine.patternView.setMono(true, for: track) }
        #expect(PresetLoader.load(.factory(factory.id), into: engine, preferences: prefs("factory")) == nil)
        #expect(monos(engine.patternView).isEmpty)
    }

    @Test("File > New Session turns MONO off")
    func newSessionClearsMono() {
        let engine = makeEngine()
        engine.patternView.setMono(true, for: "kick")
        engine.newSession(preferences: prefs("new"))
        #expect(!engine.patternView.isMono("kick"))
    }
}
