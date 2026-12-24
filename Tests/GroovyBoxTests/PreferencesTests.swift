import Foundation
import Testing
@testable import GroovyBox

@Suite("Preferences (extended)")
@MainActor
struct PreferencesExtendedTests {

    @Test("Preferences exposes new defaults with documented factory values")
    func preferencesNewFactoryDefaults() {
        let prefs = Preferences.makeForTesting(suiteName: "test.prefs.factory")
        #expect(prefs.startupMode == .lastPattern)
        #expect(prefs.accentOverride == .theme)
        #expect(prefs.defaultBPM == 120)
        #expect(prefs.defaultGrooveStyle == "Swing 65%")
        #expect(prefs.defaultStepCount == 16)
        #expect(prefs.defaultMasterVolume == 0.8)
        #expect(prefs.defaultEngineByTrack.isEmpty)
        #expect(prefs.defaultTrackGain == 1.0)
        #expect(prefs.defaultPanSpread == 0.6)
        #expect(prefs.defaultTimbreDrift == 0.15)
        #expect(prefs.safetyClipCeiling == -0.3)
        #expect(prefs.defaultPresetBookmark == nil)
        #expect(prefs.defaultExportFormat == "WAV 16-bit")
        #expect(prefs.defaultExportMode == "Mix")
        #expect(prefs.defaultBypassFX == false)
        #expect(prefs.defaultExportFolderBookmark == nil)
        #expect(prefs.knobDragSensitivity == .medium)
        #expect(prefs.doubleClickResetEnabled == true)
    }

    @Test("Preferences write-through survives reload via the same suite")
    func preferencesWriteThrough() {
        let suite = "test.prefs.writethrough"
        do {
            let prefs = Preferences.makeForTesting(suiteName: suite)
            prefs.startupMode = .blankPattern
            prefs.defaultBPM = 96
            prefs.defaultGrooveStyle = "Swing 65%"
            prefs.defaultStepCount = 16
            prefs.defaultMasterVolume = 0.5
            prefs.defaultEngineByTrack = ["kick": "PitchSweepDrum",
                                          "snare": "Waveguide"]
            prefs.defaultTrackGain = 0.75
            prefs.defaultPanSpread = 0.3
            prefs.defaultTimbreDrift = 0.0
            prefs.safetyClipCeiling = -1.0
            prefs.accentOverride = .palette(hex: "#FF3B30")
            prefs.defaultExportFormat = "WAV 24-bit"
            prefs.defaultExportMode = "Stems"
            prefs.defaultBypassFX = true
            prefs.knobDragSensitivity = .slow
            prefs.doubleClickResetEnabled = false
        }
        // makeForTesting wipes the suite each call, so write-through must
        // be tested against a fresh-but-not-wiped instance. Construct one
        // directly via the same UserDefaults suite (without the wipe).
        let suite2 = UserDefaults(suiteName: suite)!
        // Read the persisted raw values back as a sanity check.
        #expect(suite2.string(forKey: Preferences.startupModeKey) == StartupMode.blankPattern.rawValue)
        #expect(suite2.double(forKey: Preferences.defaultBPMKey) == 96)
        #expect(suite2.float(forKey: Preferences.defaultMasterVolumeKey) == 0.5)
        #expect(suite2.string(forKey: Preferences.defaultGrooveStyleKey) == "Swing 65%")
        #expect(suite2.integer(forKey: Preferences.defaultStepCountKey) == 16)
        #expect(suite2.float(forKey: Preferences.defaultTrackGainKey) == 0.75)
        #expect(suite2.float(forKey: Preferences.defaultPanSpreadKey) == 0.3)
        #expect(suite2.float(forKey: Preferences.defaultTimbreDriftKey) == 0.0)
        #expect(suite2.float(forKey: Preferences.safetyClipCeilingKey) == -1.0)
        #expect(suite2.string(forKey: Preferences.defaultExportFormatKey) == "WAV 24-bit")
        #expect(suite2.string(forKey: Preferences.defaultExportModeKey) == "Stems")
        #expect(suite2.bool(forKey: Preferences.defaultBypassFXKey) == true)
        #expect(suite2.string(forKey: Preferences.knobDragSensitivityKey) == KnobDragSensitivity.slow.rawValue)
        #expect(suite2.bool(forKey: Preferences.doubleClickResetEnabledKey) == false)

        // JSON-backed fields: verify the persisted Data is decodable + correct.
        let accentData = suite2.data(forKey: Preferences.accentOverrideKey)
        #expect(accentData != nil)
        if let data = accentData {
            let decoded = try? JSONDecoder().decode(AccentOverride.self, from: data)
            #expect(decoded == .palette(hex: "#FF3B30"))
        }
        let engineData = suite2.data(forKey: Preferences.defaultEngineByTrackKey)
        #expect(engineData != nil)
        if let data = engineData {
            let engines = try? JSONDecoder().decode([String: String].self, from: data)
            #expect(engines?["snare"] == "Waveguide")
            #expect(engines?["kick"] == "PitchSweepDrum")
        }
    }

    @Test("The mixer column is shown by default and the choice survives a reload")
    func showsMixerColumnRoundTrips() {
        let suite = "test.prefs.mixerColumn"
        let prefs = Preferences.makeForTesting(suiteName: suite)
        #expect(prefs.showsMixerColumn)
        prefs.showsMixerColumn = false
        let reloaded = Preferences.makeForTesting(seededDefaults: UserDefaults(suiteName: suite)!)
        #expect(!reloaded.showsMixerColumn)
        let raw = UserDefaults(suiteName: suite)!
            .object(forKey: "com.tonefreak.groovybox.preferences.showsMixerColumn")
        #expect(raw as? Bool == false)
    }

    @Test("A stored default length outside 16/32/64 snaps to the nearest")
    func defaultLengthSnaps() {
        let expected: [Int: Int] = [1: 16, 20: 16, 24: 16, 25: 32, 40: 32, 48: 32, 50: 64, 128: 64, 32: 32]
        for (stored, snapped) in expected {
            let suite = "test.prefs.snap.\(stored)"
            let store = UserDefaults(suiteName: suite)!
            store.removePersistentDomain(forName: suite)
            store.set(stored, forKey: Preferences.defaultStepCountKey)
            let prefs = Preferences.makeForTesting(seededDefaults: store)
            #expect(prefs.defaultStepCount == snapped, "stored \(stored)")
        }
    }

    @Test("Default track length keeps the old step-count key and default 16")
    func defaultLengthKeyUnchanged() {
        #expect(Preferences.defaultStepCountKey.hasSuffix("defaultStepCount"))
        let suite = "test.prefs.defaultLength"
        let prefs = Preferences.makeForTesting(suiteName: suite)
        #expect(prefs.defaultStepCount == 16)
        prefs.defaultStepCount = 64
        #expect(UserDefaults(suiteName: suite)!.integer(forKey: Preferences.defaultStepCountKey) == 64)
    }

    @Test("Default track length offers 16, 32 and 64")
    func defaultLengthOptions() {
        #expect(Preferences.defaultTrackLengthOptions == [16, 32, 64])
    }

    @Test("Pattern pad click and Track paste round-trip through UserDefaults")
    func patternPreferencesRoundTrip() {
        let suite = "test.prefs.patterns"
        let prefs = Preferences.makeForTesting(suiteName: suite)
        #expect(prefs.patternPadClick == .selectAndQueue)
        #expect(prefs.trackPaste == .rhythmAndSound)
        prefs.patternPadClick = .selectOnly
        prefs.trackPaste = .rhythmOnly
        let store = UserDefaults(suiteName: suite)!
        #expect(store.string(forKey: Preferences.patternPadClickKey) == PatternPadClick.selectOnly.rawValue)
        #expect(store.string(forKey: Preferences.trackPasteKey) == TrackPasteMode.rhythmOnly.rawValue)
        let reread = Preferences.makeForTesting(seededDefaults: store)
        #expect(reread.patternPadClick == .selectOnly)
        #expect(reread.trackPaste == .rhythmOnly)

        // An unknown stored value falls back to the default.
        store.set("bogus", forKey: Preferences.patternPadClickKey)
        store.set("bogus", forKey: Preferences.trackPasteKey)
        let fallback = Preferences.makeForTesting(seededDefaults: store)
        #expect(fallback.patternPadClick == .selectAndQueue)
        #expect(fallback.trackPaste == .rhythmAndSound)
    }
}
