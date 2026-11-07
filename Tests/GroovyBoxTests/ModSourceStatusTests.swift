import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// 0.9.1 modulation on/off clarity (spec 2026-11-06-modulation-clarity-091):
/// the first binding switches its source on, and the models behind the
/// "doesn't fire" hint, the sidebar text, the halo style and the hit
/// picker cue.
@Suite("Modulation source status")
@MainActor
struct ModSourceStatusTests {
    static let kick = 0
    static let snare = 1
    static let snareFilter = LFOTarget(trackIndex: 1, kind: .filterFreq)
    static let kickFilter = LFOTarget(trackIndex: 0, kind: .filterFreq)

    // MARK: - Doesn't-fire state

    @Test("canFire follows the LFO switch and the envelope trigger")
    func canFire() {
        let engine = SequencerEngine()
        #expect(!ModSourceStatus.canFire(.lfo(0), in: engine))
        engine.lfos[0].enabled = true
        #expect(ModSourceStatus.canFire(.lfo(0), in: engine))
        #expect(!ModSourceStatus.canFire(.env(0), in: engine))
        engine.envelopes[0].source = .track(Self.kick)
        #expect(ModSourceStatus.canFire(.env(0), in: engine))
        engine.envelopes[0].source = .selectedHits
        #expect(!ModSourceStatus.canFire(.env(0), in: engine), "Selected hits with no picks never fires")
        engine.envelopes[0].selectedHits = [EnvelopeHit(track: 0, step: 0)]
        #expect(ModSourceStatus.canFire(.env(0), in: engine))
        #expect(!ModSourceStatus.canFire(.lfo(9), in: engine))
    }

    @Test("the hint and the dimming show exactly when a source with bindings cannot fire")
    func hintAndDim() {
        #expect(ModSourceStatus.hint(for: .lfo(0), canFire: false) == "LFO is off")
        #expect(ModSourceStatus.hint(for: .env(2), canFire: false) == "No trigger: this envelope never fires")
        #expect(ModSourceStatus.hint(for: .lfo(0), canFire: true) == nil)
        #expect(ModSourceStatus.hint(for: .env(0), canFire: true) == nil)
        #expect(ModSourceStatus.dimsBindings(canFire: false, bindingCount: 1))
        #expect(!ModSourceStatus.dimsBindings(canFire: true, bindingCount: 1))
        #expect(!ModSourceStatus.dimsBindings(canFire: false, bindingCount: 0))
    }

    @Test("the sidebar warns exactly when a source with bindings cannot fire")
    func sidebarWarning() {
        let engine = SequencerEngine()
        func warns(_ s: ModSource) -> Bool {
            ModSourceStatus.sidebarWarns(canFire: ModSourceStatus.canFire(s, in: engine),
                                         bindingCount: engine.bindings(of: s).count)
        }
        #expect(!warns(.lfo(0)), "off without bindings: plain")
        #expect(!warns(.env(0)), "no trigger without bindings: plain")
        engine.lfos[0].bindings = [LFOBinding(target: Self.snareFilter)]
        engine.envelopes[0].bindings = [LFOBinding(target: Self.snareFilter)]
        #expect(warns(.lfo(0)))
        #expect(warns(.env(0)))
        engine.lfos[0].enabled = true
        engine.envelopes[0].source = .track(Self.kick)
        #expect(!warns(.lfo(0)))
        #expect(!warns(.env(0)))
        engine.envelopes[0].source = .selectedHits
        #expect(warns(.env(0)), "Selected hits with no picks never fires")
    }

    @Test("the LFO switch reads ON or OFF")
    func switchLabel() {
        #expect(ModSourceStatus.switchLabel(isOn: true) == "ON")
        #expect(ModSourceStatus.switchLabel(isOn: false) == "OFF")
    }

    @Test("the envelope sidebar says no trigger for TRIGGER None")
    func sidebarNoTrigger() {
        let name: (Int) -> String = { _ in "Snare" }
        #expect(EnvelopeTriggerText.status(source: .none, hits: [], displayName: name) == "no trigger")
        #expect(EnvelopeTriggerText.status(source: .track(1), hits: [], displayName: name) == "Snare")
        #expect(EnvelopeTriggerText.menuLabel(source: .none, displayName: name) == "None")
    }
}
