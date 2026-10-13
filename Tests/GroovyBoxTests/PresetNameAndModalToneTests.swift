import Testing
import Foundation
@testable import GroovyBox

@Suite("Preset name and Modal tone")
struct PresetNameAndModalToneTests {

    // MARK: - Preset name

    @Test("preset name round-trips through GroovyPreset")
    @MainActor
    func nameRoundTrip() throws {
        let engine = SequencerEngine()
        engine.patternView.presetName = "Night Drive"
        let preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
        let back = try GroovyPreset.decode(from: preset.encode())
        #expect(back.name == "Night Drive")

        let other = SequencerEngine()
        other.patternView.loadPreset(back)
        #expect(other.patternView.presetName == "Night Drive")
    }

    @Test("a preset without a name decodes with nil and clears the old name")
    @MainActor
    func legacyPresetHasNoName() throws {
        let engine = SequencerEngine()
        engine.patternView.presetName = nil
        var data = try GroovyPreset.from(patternView: engine.patternView, engine: engine).encode()
        // Strip any "name" key to mimic a file written before 2026-10-12.
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json.removeValue(forKey: "name")
        data = try JSONSerialization.data(withJSONObject: json)
        let preset = try GroovyPreset.decode(from: data)
        #expect(preset.name == nil)

        let target = SequencerEngine()
        target.patternView.presetName = "Stale"
        target.patternView.loadPreset(preset)
        #expect(target.patternView.presetName == nil)
    }

    @Test("window title falls back to Polytope")
    @MainActor
    func windowTitle() {
        let pv = SequencerEngine().patternView
        pv.presetName = nil
        #expect(pv.windowTitle == "Polytope")
        pv.presetName = "   "
        #expect(pv.windowTitle == "Polytope")
        pv.presetName = "Night Drive"
        #expect(pv.windowTitle == "Night Drive")
    }

    @Test("preset display name comes from the file name")
    func nameFromURL() {
        let url = URL(fileURLWithPath: "/tmp/My Groove.groovy")
        #expect(GroovyPreset.displayName(for: url) == "My Groove")
    }

    // MARK: - Modal tone

    @Test("a fresh Modal reverb gets a musical tone, not the 20 Hz floor")
    func modalDefault() {
        var fx = TrackFXUIState()
        fx.reverbType = 6
        #expect(fx.reverbParams["rv_tone"] == 200)
        fx.reverbType = 2
        #expect(fx.reverbParams["rv_tone"] == 0.55)
    }

    private func decode(_ json: String) throws -> TrackFXUIState {
        try JSONDecoder().decode(TrackFXUIState.self, from: Data(json.utf8))
    }

    @Test("old Modal files keep their saved tone")
    func migrateModalTone() throws {
        let tuned = try decode(#"{"reverbType": 6, "rvTone": 900}"#)
        #expect(tuned.rvModalTone == 900)
        #expect(tuned.rvTone == 0.55)
        // The buggy default played at the 20 Hz floor; keep that sound.
        let floor = try decode(#"{"reverbType": 6, "rvTone": 0.55}"#)
        #expect(floor.rvModalTone == 20)
    }

    @Test("a stale Modal tone on another reverb type moves to the Modal field")
    func migrateStaleTone() throws {
        let s = try decode(#"{"reverbType": 2, "rvTone": 450}"#)
        #expect(s.rvModalTone == 450)
        #expect(s.rvTone == 0.55)
        let spring = try decode(#"{"reverbType": 2, "rvTone": 0.8}"#)
        #expect(spring.rvTone == 0.8)
        #expect(spring.rvModalTone == 200)
    }

    @Test("a hostile reverbType in an old file decodes without trapping")
    func hostileReverbTypeDoesNotTrap() throws {
        let s = try decode(#"{"reverbType": 1e300, "rvTone": 0.5}"#)
        #expect(s.reverbType == 6)
        #expect(s.rvModalTone == 200)
    }

    @Test("new files round-trip both tones")
    func roundTrip() throws {
        var fx = TrackFXUIState()
        fx.rvTone = 0.3
        fx.rvModalTone = 1234
        let back = try JSONDecoder().decode(TrackFXUIState.self, from: JSONEncoder().encode(fx))
        #expect(back.rvTone == 0.3)
        #expect(back.rvModalTone == 1234)
    }
}
