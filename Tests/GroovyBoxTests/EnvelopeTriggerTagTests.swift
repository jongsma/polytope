import Testing
import Foundation
@testable import GroovyBox

/// The row-header trigger tag model (plan ruling 19), through the app's own
/// `SequencerEngine.envelopeTriggerTag`.
@Suite("Envelope trigger tag")
@MainActor
struct EnvelopeTriggerTagTests {
    static let kick = Const.tracks.firstIndex(of: "kick")!
    static let snare = Const.tracks.firstIndex(of: "snare")!
    static let bass = Const.tracks.firstIndex(of: "bass")!

    @Test("no tag without a trigger")
    func noTagWithoutTrigger() {
        let engine = SequencerEngine()
        engine.envelopes[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .gain))]
        for t in Const.tracks.indices { #expect(engine.envelopeTriggerTag(trackIndex: t) == nil) }
        engine.envelopes[0].trigger = Self.kick
        #expect(engine.envelopeTriggerTag(trackIndex: Self.kick) != nil)
        #expect(engine.envelopeTriggerTag(trackIndex: Self.snare) == nil)
    }

    @Test("the label lists the envelopes in order")
    func labelListsEnvelopesInOrder() throws {
        let engine = SequencerEngine()
        engine.envelopes[2].trigger = Self.kick
        engine.envelopes[0].trigger = Self.kick
        let tag = try #require(engine.envelopeTriggerTag(trackIndex: Self.kick))
        #expect(tag.label == "E1 E3")
        #expect(tag.entries.map(\.envelope) == [0, 2])
        #expect(tag.firstEnvelope == 0)
        #expect(tag.accessibilityLabel == "Triggers envelopes 1 and 3")
        for e in engine.envelopes { e.trigger = Self.kick }
        let all = try #require(engine.envelopeTriggerTag(trackIndex: Self.kick))
        #expect(all.label == "E1 E2 E3 E4")
        #expect(all.accessibilityLabel == "Triggers envelopes 1, 2, 3 and 4")
        engine.envelopes[0].trigger = nil
        engine.envelopes[1].trigger = nil
        engine.envelopes[2].trigger = nil
        let one = try #require(engine.envelopeTriggerTag(trackIndex: Self.kick))
        #expect(one.label == "E4")
        #expect(one.accessibilityLabel == "Triggers envelope 4")
    }

    @Test("the tooltip lists each envelope's targets by track display name")
    func tooltipListsTargets() throws {
        let engine = SequencerEngine()
        engine.patternView.setDisplayName(track: "bass", name: "Bass")
        engine.patternView.setDisplayName(track: "snare", name: "Snare")
        engine.envelopes[0].trigger = Self.kick
        engine.envelopes[0].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq)),
            LFOBinding(target: LFOTarget(trackIndex: Self.snare, kind: .synth, param: "head_freq")),
        ]
        let tag = try #require(engine.envelopeTriggerTag(trackIndex: Self.kick))
        #expect(tag.tooltip == "ENV 1: Bass Filter freq, Snare HEAD FREQ")
        #expect(tag.entries == [.init(envelope: 0, targets: ["Bass Filter freq", "Snare HEAD FREQ"])])
        // An FX target shared by delay types is qualified.
        engine.envelopes[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .dlDecay))]
        #expect(engine.envelopeTriggerTag(trackIndex: Self.kick)?.tooltip
                == "ENV 1: Bass \(ModTarget.dlDecay.qualifiedName)")
    }

    @Test("a muted binding is marked off")
    func mutedBindingMarkedOff() {
        let engine = SequencerEngine()
        engine.envelopes[1].trigger = Self.snare
        engine.envelopes[1].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .gain), enabled: false),
            LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .pan)),
        ]
        #expect(engine.envelopeTriggerTag(trackIndex: Self.snare)?.tooltip
                == "ENV 2: BASS \(ModTarget.gain.qualifiedName) (off), BASS \(ModTarget.pan.qualifiedName)")
    }

    @Test("an envelope without bindings says so")
    func noTargetsLine() {
        let engine = SequencerEngine()
        engine.envelopes[1].trigger = Self.snare
        engine.envelopes[3].trigger = Self.snare
        engine.envelopes[3].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq))]
        #expect(engine.envelopeTriggerTag(trackIndex: Self.snare)?.tooltip
                == "ENV 2: no targets\nENV 4: BASS Filter freq")
    }

    @Test("a muted trigger track keeps its tag")
    func mutedTriggerTrackStillTagged() {
        let engine = SequencerEngine()
        engine.envelopes[0].trigger = Self.snare
        engine.patternView.setMuted(track: "snare", muted: true)
        engine.patternView.setSoloed(track: "kick", soloed: true)
        #expect(engine.envelopeTriggerTag(trackIndex: Self.snare)?.label == "E1")
    }

    @Test("the tag covers tracks with selected hits")
    func tagCoversSelectedHits() throws {
        let engine = SequencerEngine()
        engine.patternView.clearAll()
        engine.patternView.setStep(track: "snare", step: 3, active: true)
        engine.envelopes[1].selectedHits = [EnvelopeHit(track: Self.snare, step: 3)]
        engine.envelopes[1].source = .selectedHits
        let tag = try #require(engine.envelopeTriggerTag(trackIndex: Self.snare))
        #expect(tag.label == "E2\u{2022}")
        #expect(engine.envelopeTriggerTag(trackIndex: Self.kick) == nil)
        // Only playable picks count, as in the TRIGGER menu's "N hits".
        engine.patternView.setStep(track: "snare", step: 3, active: false)
        #expect(engine.envelopeTriggerTag(trackIndex: Self.snare) == nil, "a pick with no hit there")
        engine.patternView.setStep(track: "snare", step: 3, active: true)
        engine.envelopes[1].source = .none
        engine.envelopes[3].selectedHits = [EnvelopeHit(track: Self.snare, step: 5)]
        engine.envelopes[3].source = .track(Self.kick)
        #expect(engine.envelopeTriggerTag(trackIndex: Self.snare) == nil, "a stored selection of a track envelope")
        #expect(engine.envelopeTriggerTag(trackIndex: Self.kick)?.label == "E4")
    }
}

@Suite("Envelope panel knobs")
struct EnvelopeKnobsTests {
    @Test("time readouts")
    func times() {
        #expect(EnvelopeKnobs.msLabel(12) == "12 ms")
        #expect(EnvelopeKnobs.msLabel(0) == "0 ms")
        #expect(EnvelopeKnobs.msLabel(0.4) == "0.4 ms")
        #expect(EnvelopeKnobs.msLabel(999) == "999 ms")
        #expect(EnvelopeKnobs.msLabel(1200) == "1.2 s")
        #expect(EnvelopeKnobs.msLabel(4000) == "4.0 s")
    }

    @Test("sustain, gate and curve readouts")
    func others() {
        #expect(EnvelopeKnobs.sustainLabel(0.4) == "40%")
        #expect(EnvelopeKnobs.gateLabel(1) == "1 step")
        #expect(EnvelopeKnobs.gateLabel(3) == "3 steps")
        #expect(EnvelopeKnobs.curveLabel(-1) == "SLOW")
        #expect(EnvelopeKnobs.curveLabel(0) == "LIN")
        #expect(EnvelopeKnobs.curveLabel(1) == "FAST")
        #expect(EnvelopeKnobs.curveLabel(0.25) == "+0.25")
        #expect(EnvelopeKnobs.curveLabel(-0.5) == "-0.50")
    }

    @Test("knob laws (ruling 21)")
    func laws() {
        #expect(EnvelopeKnobs.attackRange == 0...2000 && EnvelopeKnobs.attackCurve == 3)
        #expect(EnvelopeKnobs.decayRange == 1...4000 && EnvelopeKnobs.releaseRange == 1...4000)
        #expect(EnvelopeKnobs.timeCurve == ParamCurve.exponential)
        #expect(EnvelopeKnobs.gateRange == 1...16 && EnvelopeKnobs.gateDetents == 16)
        #expect(EnvelopeKnobs.curveRange == -1...1)
    }

    @Test("sidebar status")
    func sidebar() {
        #expect(EnvelopeTriggerText.status(source: .none, hits: []) { _ in "X" } == "no trigger")
        #expect(EnvelopeTriggerText.status(source: .track(2), hits: []) { "T\($0)" } == "T2")
    }
}
