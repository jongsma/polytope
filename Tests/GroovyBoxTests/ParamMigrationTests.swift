import Testing
import Foundation
@testable import GroovyBox

@Suite("Param migration (Tune and KarplusStrong)")
struct ParamMigrationTests {

    @Test("old pitch knobs are dropped and Tune is added at 0, per engine")
    func pitchToTune() {
        let cases: [(String, String, String)] = [
            (WaveguideEngine().name, "wg_pitch", "wg_tune"), (ModalEngine().name, "body_freq", "body_tune"),
            (FM2OpEngine().name, "fm_pitch", "fm_tune"), (FM4OpEngine().name, "fm_pitch", "fm_tune"),
            (PhaseDistEngine().name, "pd_pitch", "pd_tune"), (VosimEngine().name, "vo_pitch", "vo_tune"),
            (PulsarEngine().name, "pu_pitch", "pu_tune"), (ScannedEngine().name, "sc_pitch", "sc_tune"),
            (KarplusStrongEngine().name, "note_hz", "ks_tune"),
        ]
        for (engine, old, new) in cases {
            let out = ParamMigration.migrate(engineName: engine, params: [old: 220, "other": 0.5])
            #expect(out[old] == nil, "\(engine)")
            #expect(out[new] == 0, "\(engine)")
            #expect(out["other"] == 0.5, "\(engine)")
        }
    }

    @Test("every table key is the name of a registered engine")
    func tableKeysAreEngineNames() {
        let names = Set(SynthEngines.all.map(\.name))
        for key in ParamMigration.tuneKey.keys { #expect(names.contains(key), "tuneKey: \(key)") }
        for key in ParamMigration.renamedBindingKeys.keys { #expect(names.contains(key), "renamedBindingKeys: \(key)") }
    }

    @Test("an existing Tune value is kept")
    func keepsTune() {
        let out = ParamMigration.migrate(engineName: ModalEngine().name, params: ["body_tune": -5, "body_freq": 300])
        #expect(out["body_tune"] == -5)
        #expect(out["body_freq"] == nil)
    }

    @Test("Bend: old 1...4 scale converts to the swoop's starting interval in semitones")
    func bend() {
        // Old start = note + note * 2^(b/12) = note * (1 + 2^(b/12)).
        #expect(abs(ParamMigration.bendSemitones(fromOld: 1.8) - 12 * log2(1 + pow(2, 1.8 / 12))) < 1e-12)
        #expect(abs(ParamMigration.bendSemitones(fromOld: 1.8) - 12.92) < 0.01)
        #expect(ParamMigration.bendSemitones(fromOld: 1) > 12.5 && ParamMigration.bendSemitones(fromOld: 4) < 14.2)
        let out = ParamMigration.migrate(engineName: KarplusStrongEngine().name, params: ["pitch_bend": 1.8])
        #expect(out["pitch_bend"] == nil)
        #expect(abs(out["ks_bend"]! - 12.92) < 0.01)
    }

    @Test("Ring: old feedback converts at A2; >= 1 gives the maximum; clamped")
    func ring() {
        // T60 = -3 / (110 * log10(g)).
        #expect(abs(ParamMigration.ringSeconds(fromFeedback: 0.985) - (-3 / (110 * log10(0.985)))) < 1e-9)
        #expect(abs(ParamMigration.ringSeconds(fromFeedback: 0.985) - 4.15) < 0.02)
        #expect(ParamMigration.ringSeconds(fromFeedback: 1.0) == 8)
        #expect(ParamMigration.ringSeconds(fromFeedback: 1.01) == 8)
        #expect(abs(ParamMigration.ringSeconds(fromFeedback: 0.5) - 0.0906) < 0.001)
        #expect(ParamMigration.ringSeconds(fromFeedback: 0.01) == 0.05)   // clamped at the minimum
        #expect(ParamMigration.ringSeconds(fromFeedback: .nan) == 4.0)
        let out = ParamMigration.migrate(engineName: KarplusStrongEngine().name, params: ["ks_feedback": 0.985])
        #expect(out["ks_feedback"] == nil)
        #expect(abs(out["ks_ring"]! - 4.15) < 0.02)
    }

    @Test("KarplusStrong gets sub_octave 0 and defaults for missing new keys")
    func ksDefaults() {
        let out = ParamMigration.migrate(engineName: KarplusStrongEngine().name, params: [:])
        #expect(out["sub_octave"] == 0)
        #expect(out["ks_tune"] == 0)
        #expect(out["ks_bend"] == 13)
        #expect(out["ks_ring"] == 4.0)
    }

    @Test("idempotent, and other engines are untouched")
    func idempotent() {
        let old: [String: Double] = ["note_hz": 65.41, "pitch_bend": 2.5, "ks_feedback": 0.99, "drive": 1.9]
        let once = ParamMigration.migrate(engineName: KarplusStrongEngine().name, params: old)
        #expect(ParamMigration.migrate(engineName: KarplusStrongEngine().name, params: once) == once)
        let kick: [String: Double] = ["ps_decay": 0.4]
        #expect(ParamMigration.migrate(engineName: PitchSweepDrum().name, params: kick) == kick)
    }

    @Test("binding param keys are renamed only on the engine that owned them")
    func bindingKeys() {
        #expect(ParamMigration.bindingKey("body_freq", engineName: PitchSweepDrum().name) == "body_freq")
        #expect(ParamMigration.bindingKey("body_freq", engineName: DualOscNoise().name) == "body_freq")
        #expect(ParamMigration.bindingKey("body_freq", engineName: ModalEngine().name) == "body_tune")
        #expect(ParamMigration.bindingKey("fm_pitch", engineName: FM2OpEngine().name) == "fm_tune")
        #expect(ParamMigration.bindingKey("fm_pitch", engineName: FM4OpEngine().name) == "fm_tune")
        #expect(ParamMigration.bindingKey("wg_pitch", engineName: WaveguideEngine().name) == "wg_tune")
        #expect(ParamMigration.bindingKey("note_hz", engineName: PitchSweepDrum().name) == "note_hz")
        #expect(ParamMigration.bindingKey("note_hz", engineName: KarplusStrongEngine().name) == "ks_tune")
        #expect(ParamMigration.bindingKey("pitch_bend", engineName: KarplusStrongEngine().name) == "ks_bend")
        #expect(ParamMigration.bindingKey("ks_feedback", engineName: KarplusStrongEngine().name) == "ks_ring")
        #expect(ParamMigration.bindingKey("fm_drive", engineName: FM2OpEngine().name) == "fm_drive")
        #expect(ParamMigration.bindingKey("fm_pitch", engineName: ModalEngine().name) == "fm_pitch")
    }

    @Test("a decoded LFO target keeps its stored param key (renamed at restore)")
    func decodeBinding() throws {
        let json = #"{"trackIndex":2,"kind":"synth","param":"fm_pitch"}"#
        let t = try JSONDecoder().decode(LFOTarget.self, from: Data(json.utf8))
        #expect(t.param == "fm_pitch")
    }
}
