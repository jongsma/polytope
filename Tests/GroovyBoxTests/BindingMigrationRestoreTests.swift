import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// LFO binding param keys survive a preset save -> load -> restore, and
/// the Tune rename touches only the engine that owned the old key
/// (final-review fix 1: body_freq is live on PitchSweepDrum / DualOscNoise).
@Suite("LFO binding migration through preset restore")
@MainActor
struct BindingMigrationRestoreTests {

    /// Bind LFO 0 to `param` on `track` (running `engineName`), save the
    /// preset, decode it and restore into a fresh engine the way the app does.
    func roundTrip(track: String, engineName: String, param: String) throws -> LFOTarget {
        let src = SequencerEngine()
        let synth = try #require(SynthEngines.all.first { $0.name == engineName })
        src.setEngine(track: track, engine: synth)
        let ti = try #require(Const.tracks.firstIndex(of: track))
        src.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: ti, kind: .synth, param: param))]
        let preset = GroovyPreset.from(patternView: src.patternView, engine: src)
        let back = try GroovyPreset.decode(from: preset.encode())

        let dst = SequencerEngine()
        dst.patternView.loadPreset(back)
        SessionPersistence.applyLFOs(from: back, to: dst)
        return try #require(dst.lfos[0].bindings.first?.target)
    }

    @Test("a PitchSweepDrum body_freq binding keeps its key and resolves")
    func pitchSweepBodyFreq() throws {
        let t = try roundTrip(track: "kick", engineName: PitchSweepDrum().name, param: "body_freq")
        #expect(t.param == "body_freq")
        #expect(t.synthSlot >= 0)
        #expect(t.synthEngine == Int32(GDSP_ENGINE_PITCHSWEEP))
    }

    @Test("a DualOscNoise body_freq binding keeps its key and resolves")
    func dualOscBodyFreq() throws {
        let t = try roundTrip(track: "snare", engineName: DualOscNoise().name, param: "body_freq")
        #expect(t.param == "body_freq")
        #expect(t.synthSlot >= 0)
        #expect(t.synthEngine == Int32(GDSP_ENGINE_DUALOSC))
    }

    @Test("an old Modal body_freq binding restores as body_tune on the Tune slot")
    func modalBodyFreq() throws {
        let t = try roundTrip(track: "clap", engineName: ModalEngine().name, param: "body_freq")
        #expect(t.param == "body_tune")
        let modal = try #require(SynthEngines.all.first { $0.name == ModalEngine().name })
        let keys = try #require(StreamedEngines.slotKeys(for: modal))
        #expect(t.synthSlot == keys.firstIndex(of: "body_tune"))
        #expect(t.synthSlot >= 0)
        #expect(t.synthEngine == Int32(GDSP_ENGINE_MODAL))
    }

    @Test("an old FM2Op fm_pitch binding restores as fm_tune")
    func fm2Pitch() throws {
        let t = try roundTrip(track: "bass", engineName: FM2OpEngine().name, param: "fm_pitch")
        #expect(t.param == "fm_tune")
        #expect(t.synthSlot >= 0)
        #expect(t.synthEngine == Int32(GDSP_ENGINE_FM2))
    }
}
