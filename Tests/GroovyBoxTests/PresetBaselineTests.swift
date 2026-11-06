import Testing
import Foundation
@testable import GroovyBox

@Suite("Preset baseline")
@MainActor
struct PresetBaselineTests {
    private func prefs(_ name: String) -> Preferences {
        Preferences.makeForTesting(suiteName: "PresetBaselineTests.\(name)")
    }

    private func opened(_ name: String) -> SequencerEngine {
        let engine = SequencerEngine()
        engine.openLoaded(.blank(preferences: prefs(name)), fallbackName: "A", limiterCeiling: nil)
        return engine
    }

    private func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PresetBaselineTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    @Test("no baseline counts as changed")
    func noBaselineIsChanged() {
        let engine = SequencerEngine()
        #expect(engine.presetBaseline == nil)
        #expect(engine.hasUnsavedChanges)
    }

    @Test("a freshly opened pattern is unchanged")
    func openIsUnchanged() {
        let engine = opened("open")
        #expect(!engine.hasUnsavedChanges)
    }

    @Test("a step edit is a change; undoing it is not")
    func editThenUndoIsUnchanged() {
        let engine = opened("undo")
        engine.patternView.toggleCell(track: "kick", step: 0)
        #expect(engine.hasUnsavedChanges)
        engine.undo()
        #expect(!engine.hasUnsavedChanges)
    }

    @Test("knob, LFO and master-bus changes count")
    func knobAndLFOChangesCount() throws {
        let engine = opened("knobs")
        var params = try #require(engine.patternView.params["kick"])
        let key = try #require(params.keys.sorted().first)
        params[key] = (params[key] ?? 0) + 0.01
        engine.updateSynthParams(track: "kick", params: params)
        #expect(engine.hasUnsavedChanges)

        engine.openLoaded(.blank(preferences: prefs("knobs")), fallbackName: "A", limiterCeiling: nil)
        #expect(!engine.hasUnsavedChanges)
        engine.lfos[0].enabled = true
        #expect(engine.hasUnsavedChanges)

        engine.openLoaded(.blank(preferences: prefs("knobs")), fallbackName: "A", limiterCeiling: nil)
        #expect(!engine.hasUnsavedChanges)
        engine.setDynamicsParams(["comp_ratio": 8])
        #expect(engine.hasUnsavedChanges)
    }

    @Test("Save sets the baseline, and its rename is not a change")
    func saveSetsBaseline() {
        let engine = opened("save")
        engine.patternView.toggleCell(track: "kick", step: 0)
        #expect(engine.hasUnsavedChanges)
        let url = tempURL("Renamed On Save.groovy")
        #expect(PresetFileIO.save(engine: engine, to: url) == nil)
        #expect(engine.patternView.presetName == "Renamed On Save")
        #expect(!engine.hasUnsavedChanges)
    }

    @Test("New Pattern sets the baseline")
    func newPatternSetsBaseline() {
        let engine = opened("new")
        engine.patternView.toggleCell(track: "kick", step: 0)
        #expect(engine.hasUnsavedChanges)
        engine.newPattern(preferences: prefs("new"))
        #expect(!engine.hasUnsavedChanges)
    }

    @Test("looking at track and master FX is not a change")
    func hydrationIsNotAChange() {
        let engine = opened("hydrate")
        for t in Const.tracks { _ = engine.patternView.trackFX(t) }
        _ = engine.patternView.trackFX(PatternView.masterFXKey)
        #expect(!engine.hasUnsavedChanges)
    }

    @Test("a Blank pattern launch sets the baseline")
    func blankLaunchSetsBaseline() {
        let engine = SequencerEngine()
        let p = prefs("launch")
        p.startupMode = .blankPattern
        SessionPersistence.restoreOrSeed(into: engine, preferences: p)
        #expect(!engine.hasUnsavedChanges)
    }
}
