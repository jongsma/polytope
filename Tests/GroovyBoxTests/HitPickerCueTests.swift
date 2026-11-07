import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// 0.9.1 modulation on/off clarity (spec 2026-11-06-modulation-clarity-091):
/// the first binding switches its source on, and the models behind the
/// "doesn't fire" hint, the sidebar text, the halo style and the hit
/// picker cue.
@Suite("Hit picker cue")
@MainActor
struct HitPickerCueTests {
    static let kick = 0
    static let snare = 1
    static let snareFilter = LFOTarget(trackIndex: 1, kind: .filterFreq)
    static let kickFilter = LFOTarget(trackIndex: 0, kind: .filterFreq)

    // MARK: - Hit picker

    @Test("the hit picker prompt names the envelope")
    func hitPickerPrompt() {
        #expect(HitPickerText.prompt(envelope: 0) == "Click a step that is on to make it trigger ENV 1")
        #expect(HitPickerText.prompt(envelope: 3) == "Click a step that is on to make it trigger ENV 4")
    }

    @Test("a click on an empty step bumps the refusal cue, a hit does not")
    func refusalCue() {
        let engine = SequencerEngine()
        engine.envelopes[0].source = .selectedHits
        engine.modAssign.beginHitPicking(0)
        engine.patternView.clearAll()
        engine.patternView.setStep(track: "kick", step: 0, active: true)
        let start = engine.modAssign.refusedHitClicks
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.kick, step: 1) == false)
        #expect(engine.modAssign.refusedHitClicks == start + 1)
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.kick, step: 0))
        #expect(engine.modAssign.refusedHitClicks == start + 1)
    }
}
