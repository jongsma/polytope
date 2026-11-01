import Testing
@testable import GroovyBox

@Suite("PreferenceSeeding")
@MainActor
struct PreferenceSeedingTests {
    @Test("applyPreferences sets engine masterVolume from prefs")
    func appliesMasterVolume() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.master")
        prefs.defaultMasterVolume = 0.42
        let engine = SequencerEngine()
        engine.applyPreferences(prefs)
        #expect(abs(engine.masterVolume - 0.42) < 0.0001)
    }

    @Test("applyDefaults seeds bpm, groove, track lengths")
    func appliesPatternFields() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.fields")
        prefs.defaultBPM = 96
        prefs.defaultGrooveStyle = "Straight"
        prefs.defaultStepCount = 16
        let view = PatternView()
        view.applyDefaults(prefs)
        #expect(view.bpm == 96)
        #expect(view.groove == "Straight")
        #expect(view.masterLength == 16)
        #expect(view.defaultTrackLength == 16)
        for t in view.pending.tracks { #expect(t.length == 16) }
    }

    @Test("applyDefaults sets every track to the default length")
    func appliesDefaultLength() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.length")
        prefs.defaultStepCount = 32
        let view = PatternView()
        view.applyDefaults(prefs)
        #expect(view.defaultTrackLength == 32)
        for t in view.pending.tracks {
            #expect(t.length == 32)
            #expect(t.steps.count == Const.maxSteps)
        }
    }

    @Test("applyDefaults applies global gain / spread / drift to every track")
    func appliesGlobalTrackFields() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.globals")
        prefs.defaultTrackGain = 0.5
        prefs.defaultPanSpread = 0.3
        prefs.defaultTimbreDrift = 0.0
        let view = PatternView()
        view.applyDefaults(prefs)
        for track in view.pending.tracks {
            #expect(abs(track.gain - 0.5) < 0.0001)
            #expect(abs(track.panSpread - 0.3) < 0.0001)
            #expect(abs(track.timbreDrift - 0.0) < 0.0001)
        }
    }

    @Test("applyDefaults uses per-track engine override when present")
    func appliesPerTrackEngine() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.engineoverride")
        // KarplusStrong is a confirmed engine name in SynthEngines.all.
        prefs.defaultEngineByTrack = ["snare": "KarplusStrong"]
        let view = PatternView()
        view.applyDefaults(prefs)
        let snareIdx = view.pending.trackIndex(for: "snare")!
        let snareEngineName = view.pending.tracks[snareIdx].engine.name
        #expect(snareEngineName == "KarplusStrong")
    }

    @Test("applyDefaults falls through to SynthEngines.defaultEngines when override missing")
    func fallsThroughWhenNoOverride() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.fallthrough")
        let view = PatternView()
        view.applyDefaults(prefs)
        let kickIdx = view.pending.trackIndex(for: "kick")!
        let expected = SynthEngines.defaultEngines["kick"]!
        #expect(view.pending.tracks[kickIdx].engine.name == expected.name)
    }
}
