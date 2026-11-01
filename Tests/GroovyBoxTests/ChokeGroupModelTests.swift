import Testing
import Foundation
@testable import GroovyBox

@Suite("Choke group model")
@MainActor
struct ChokeGroupModelTests {

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        return engine
    }

    private func prefs(_ name: String) -> Preferences {
        Preferences.makeForTesting(suiteName: "ChokeGroupModelTests.\(name)")
    }

    private func groups(_ pv: PatternView) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: pv.pending.tracks.map { ($0.name, $0.chokeGroup) })
    }

    private static let defaultGroups: [String: Int] = [
        "kick": 0, "snare": 0, "hihat": 1, "openhat": 1, "clap": 0, "bass": 0,
    ]

    @Test("hihat and openhat start in group 1, every other track in none")
    func defaults() {
        for track in Const.tracks {
            #expect(ChokeGroups.defaultGroup(forTrack: track) == Self.defaultGroups[track])
        }
        #expect(ChokeGroups.count == 3)

        let engine = makeEngine()
        #expect(groups(engine.patternView) == Self.defaultGroups)

        let blank = GroovyPreset.blank(preferences: prefs("blank"))
        #expect(Dictionary(uniqueKeysWithValues: blank.tracks.map { ($0.name, $0.chokeGroup ?? -1) })
                == Self.defaultGroups)

        let p = prefs("new")
        engine.patternView.setChokeGroup(3, for: "hihat")
        engine.patternView.setChokeGroup(2, for: "kick")
        engine.newPattern(preferences: p)
        #expect(groups(engine.patternView) == Self.defaultGroups)
    }

    @Test("setChokeGroup stores the group and publishes once")
    func setAndPublish() {
        let engine = makeEngine()
        let pv = engine.patternView
        let before = pv.handoff.publishCountForTesting
        pv.setChokeGroup(2, for: "kick")
        #expect(pv.chokeGroup(for: "kick") == 2)
        let idx = pv.pending.trackIndex(for: "kick")!
        #expect(pv.pending.tracks[idx].chokeGroup == 2)
        #expect(pv.handoff.publishCountForTesting == before + 1)
        // The published slot carries the group.
        #expect(pv.handoff.slot(pv.handoff.published).pointee.tracks[idx].chokeGroup == 2)
    }

    @Test("setChokeGroup clamps to 0...3")
    func clamps() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setChokeGroup(7, for: "kick")
        #expect(pv.chokeGroup(for: "kick") == 3)
        pv.setChokeGroup(-1, for: "kick")
        #expect(pv.chokeGroup(for: "kick") == 0)
    }

    @Test("a group change undoes and redoes, republishing each time")
    func groupUndoRepublishes() {
        let engine = makeEngine()
        let pv = engine.patternView
        engine.patternHistory.clear()
        pv.setChokeGroup(2, for: "kick")
        #expect(engine.patternHistory.canUndo)

        var count = pv.handoff.publishCountForTesting
        engine.undo()
        #expect(pv.chokeGroup(for: "kick") == 0)
        #expect(pv.handoff.publishCountForTesting > count)
        #expect(engine.patternHistory.canUndo == false)

        count = pv.handoff.publishCountForTesting
        engine.redo()
        #expect(pv.chokeGroup(for: "kick") == 2)
        #expect(pv.handoff.publishCountForTesting > count)
    }

    @Test("setting the same group adds no undo step")
    func sameGroupNoStep() {
        let engine = makeEngine()
        engine.patternHistory.clear()
        engine.patternView.setChokeGroup(0, for: "kick")
        #expect(engine.patternHistory.canUndo == false)
    }

    @Test("paste and Clear Pattern leave the group alone")
    func pasteAndClearLeaveGroup() {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setChokeGroup(2, for: "kick")
        engine.copyTrack("snare")
        engine.pasteTrack("kick")
        #expect(pv.chokeGroup(for: "kick") == 2)
        engine.undo()
        #expect(pv.chokeGroup(for: "kick") == 2)
        engine.clearPattern("kick")
        #expect(pv.chokeGroup(for: "kick") == 2)
    }

    @Test("groups survive save and load")
    func saveLoadRoundTrip() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setChokeGroup(2, for: "kick")
        pv.setChokeGroup(3, for: "snare")
        pv.setChokeGroup(0, for: "hihat")
        let data = try GroovyPreset.from(patternView: pv, engine: engine).encode()
        let preset = try GroovyPreset.decode(from: data)

        let other = makeEngine()
        other.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        #expect(groups(other.patternView) == [
            "kick": 2, "snare": 3, "hihat": 0, "openhat": 1, "clap": 0, "bass": 0,
        ])
    }

    @Test("a file without choke groups loads the defaults, by track id")
    func oldFileDefaults() throws {
        let source = makeEngine()
        source.patternView.setDisplayName(track: "hihat", name: "SHAKER")
        let data = try GroovyPreset.from(patternView: source.patternView, engine: source).encode()
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var tracks = try #require(json["tracks"] as? [[String: Any]])
        for i in tracks.indices { tracks[i].removeValue(forKey: "chokeGroup") }
        json["tracks"] = tracks
        let stripped = try JSONSerialization.data(withJSONObject: json)
        #expect(!String(decoding: stripped, as: UTF8.self).contains("chokeGroup"))

        let preset = try GroovyPreset.decode(from: stripped)
        let engine = makeEngine()
        for track in Const.tracks { engine.patternView.setChokeGroup(3, for: track) }
        engine.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        #expect(engine.patternView.displayName(for: "hihat") == "SHAKER")
        #expect(groups(engine.patternView) == Self.defaultGroups)
    }

    @Test("the same-step preference defaults to Both play and is not saved in presets")
    func preferenceDefault() throws {
        let p = prefs("pref")
        #expect(p.chokeSameStep == .bothPlay)
        #expect(ChokeSameStep.bothPlay.displayName == "Both play")
        #expect(ChokeSameStep.lowerWins.displayName == "Lower track wins")
        #expect(ChokeSameStep.allCases == [.bothPlay, .lowerWins])

        p.chokeSameStep = .lowerWins
        let store = UserDefaults(suiteName: "ChokeGroupModelTests.pref")!
        #expect(Preferences.chokeSameStepKey == "com.tonefreak.groovybox.preferences.chokeSameStep")
        #expect(store.string(forKey: Preferences.chokeSameStepKey) == "lowerWins")

        let engine = makeEngine()
        let pv = engine.patternView
        #expect(pv.pending.chokeLowerWins == false)
        engine.patternHistory.clear()
        let before = pv.handoff.publishCountForTesting
        pv.setChokeLowerWins(true)
        #expect(pv.pending.chokeLowerWins)
        #expect(pv.handoff.publishCountForTesting == before + 1)
        #expect(engine.patternHistory.canUndo == false)

        let data = try GroovyPreset.from(patternView: pv, engine: engine).encode()
        #expect(!String(decoding: data, as: UTF8.self).contains("chokeLowerWins"))
        #expect(!String(decoding: data, as: UTF8.self).contains("chokeSameStep"))
    }

    @Test("applyPreferences pushes the same-step preference into the pattern")
    func applyPreferencesPushes() {
        let p = prefs("apply")
        p.chokeSameStep = .lowerWins
        let engine = makeEngine()
        engine.applyPreferences(p)
        #expect(engine.patternView.pending.chokeLowerWins)
        p.chokeSameStep = .bothPlay
        engine.applyPreferences(p)
        #expect(engine.patternView.pending.chokeLowerWins == false)
    }
}
