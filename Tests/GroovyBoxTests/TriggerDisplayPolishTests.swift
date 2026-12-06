import Testing
import Foundation
import SwiftUI
@testable import GroovyBox

/// 0.9.1 addendum, trigger display polish (goals 7-10): the neutral tag
/// and its column, the mini-lane marker, the FIRES ON / MODULATES texts
/// and the sidebar, through the app's own `SequencerEngine`.
@Suite("Trigger display polish")
@MainActor
struct TriggerDisplayPolishTests {
    static let kick = Const.tracks.firstIndex(of: "kick")!
    static let hihat = Const.tracks.firstIndex(of: "hihat")!
    static let openhat = Const.tracks.firstIndex(of: "openhat")!
    static let bass = Const.tracks.firstIndex(of: "bass")!

    /// An engine with hits on hihat step 2 and openhat step 6, named
    /// "Hihat" and "Open".
    static func rig() -> SequencerEngine {
        let engine = SequencerEngine()
        let pv = engine.patternView
        pv.clearAll()
        pv.setStep(track: "hihat", step: 2, active: true)
        pv.setStep(track: "openhat", step: 6, active: true)
        pv.setStep(track: "kick", step: 0, active: true)
        pv.setDisplayName(track: "hihat", name: "Hihat")
        pv.setDisplayName(track: "openhat", name: "Open")
        return engine
    }

    // MARK: Goal 7: tag text and placement

    @Test("a custom-hits envelope is marked in the tag, a track envelope is not")
    func customMarker() throws {
        let engine = Self.rig()
        engine.envelopes[0].selectedHits = [EnvelopeHit(track: Self.hihat, step: 2)]
        engine.envelopes[0].source = .selectedHits
        engine.envelopes[2].trigger = Self.hihat
        let tag = try #require(engine.envelopeTriggerTag(trackIndex: Self.hihat))
        #expect(tag.label == "E1\u{2022} E3")
        #expect(tag.entries.map(\.custom) == [true, false])
        #expect(tag.accessibilityLabel == "Triggers envelopes 1 on custom hits and 3")
        let kick = Self.rig()
        kick.envelopes[1].trigger = Self.kick
        let plain = try #require(kick.envelopeTriggerTag(trackIndex: Self.kick))
        #expect(plain.label == "E2")
        #expect(plain.accessibilityLabel == "Triggers envelope 2")
        // The tooltip is unchanged by the marker.
        #expect(tag.tooltip == "ENV 1: no targets\nENV 3: no targets")
    }

    @Test("the column holds one tag per track that has the envelope, on its own row")
    func columnOneTagPerTrack() {
        let engine = Self.rig()
        engine.envelopes[0].selectedHits = [EnvelopeHit(track: Self.hihat, step: 2),
                                            EnvelopeHit(track: Self.openhat, step: 6)]
        engine.envelopes[0].source = .selectedHits
        let column = engine.envelopeTagColumn()
        #expect(column.tags.count == Const.tracks.count)
        for t in Const.tracks.indices {
            let expected: String? = (t == Self.hihat || t == Self.openhat) ? "E1\u{2022}" : nil
            #expect(column.tag(row: t)?.label == expected, "row \(t)")
        }
        // Rows above and below a tagged row carry no tag of it: the tag
        // sits only in its own row (the old corner tag reached up).
        #expect(column.tag(row: Self.hihat - 1) == nil)
        #expect(column.tag(row: -1) == nil && column.tag(row: Const.tracks.count) == nil)
    }

    @Test("every row reserves the widest tag; no tag, no column")
    func columnWidth() {
        let engine = Self.rig()
        #expect(engine.envelopeTagColumn().isShown == false)
        #expect(engine.envelopeTagColumn().widestLabel == nil)
        engine.envelopes[1].trigger = Self.kick
        engine.envelopes[0].selectedHits = [EnvelopeHit(track: Self.hihat, step: 2)]
        engine.envelopes[0].source = .selectedHits
        engine.envelopes[3].trigger = Self.hihat
        let column = engine.envelopeTagColumn()
        #expect(column.isShown)
        #expect(column.widestLabel == "E1\u{2022} E4")
        // The tag column does not depend on which track is selected: the
        // model has no selection input, and each row's tag is its own.
        #expect(column.tag(row: Self.kick)?.label == "E2")
    }

    // MARK: Goal 8: mini-lane marker

    @Test("the marker shows on fired steps and is a bar, much larger than the old dot")
    func markerModel() {
        #expect(MiniLaneEnvelopeDots.showsMarker([0]))
        #expect(MiniLaneEnvelopeDots.showsMarker([0, 2]))
        #expect(!MiniLaneEnvelopeDots.showsMarker([]))
        let cell = MiniLaneEnvelopeDots.markerFrame(width: 30, height: 20)
        #expect(cell == CGRect(x: 2, y: 13, width: 26, height: 5))
        // The old dot was 5 x 5 pt; the bar covers several times that.
        #expect(cell.width * cell.height >= 4 * 25)
        // It stays inside the cell.
        #expect(CGRect(x: 0, y: 0, width: 30, height: 20).contains(cell))
        let tiny = MiniLaneEnvelopeDots.markerFrame(width: 3, height: 4)
        #expect(tiny.width == 0 && tiny.minY >= 0)
    }

    // MARK: Goal 9: FIRES ON and MODULATES

    @Test("FIRES ON names the custom hits per track and notes what it means")
    func firesOnTexts() {
        let engine = Self.rig()
        let env = engine.envelopes[0]
        let name: (Int) -> String = { engine.patternView.displayName(for: Const.tracks[$0]) }
        #expect(EnvelopeTriggerText.rowTitle == "FIRES ON")
        #expect(EnvelopeTriggerText.customHitsItem == "Custom hits...")
        #expect(EnvelopeTriggerText.customHitsNote == "Custom trigger locations: fires only on the picked hits")
        #expect(EnvelopeTriggerText.customHitsSummary(source: env.source, hits: [], displayName: name) == nil)
        env.selectedHits = [EnvelopeHit(track: Self.openhat, step: 6), EnvelopeHit(track: Self.hihat, step: 2),
                            EnvelopeHit(track: Self.hihat, step: 9)]
        env.source = .selectedHits
        let hits = env.playableHitsPerTrack(in: engine.patternView.pending, pattern: 0)
        // Hihat step 9 is not a hit, so it does not count.
        #expect(EnvelopeTriggerText.customHitsSummary(source: env.source, hits: hits, displayName: name)
                == "Custom hits: Hihat (1), Open (1)")
        #expect(EnvelopeTriggerText.menuLabel(source: env.source, displayName: name) == "Custom hits")
        engine.patternView.setStep(track: "hihat", step: 9, active: true)
        #expect(EnvelopeTriggerText.customHitsSummary(source: env.source,
                                                      hits: env.playableHitsPerTrack(in: engine.patternView.pending, pattern: 0),
                                                      displayName: name)
                == "Custom hits: Hihat (2), Open (1)")
        env.selectedHits = []
        #expect(EnvelopeTriggerText.customHitsSummary(source: env.source, hits: [], displayName: name)
                == "Custom hits: none picked")
        // A track source shows no summary.
        env.source = .track(Self.kick)
        #expect(EnvelopeTriggerText.customHitsSummary(source: env.source, hits: hits, displayName: name) == nil)
    }

    @Test("the bindings section is titled MODULATES")
    func modulatesHeading() {
        #expect(LFOBindingRowText.heading(count: 1) == "MODULATES 1/4")
    }

    @Test("targets stay independent of what the envelope fires on")
    func targetsIndependentOfTrigger() {
        let engine = Self.rig()
        let env = engine.envelopes[0]
        env.trigger = Self.kick
        env.bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.kick, kind: .filterFreq))]
        let bindings = Binding(get: { env.bindings }, set: { env.bindings = $0 })
        ModBindingList.setTrack(Self.bass, at: 0, bindings: bindings, engine: engine)
        #expect(env.bindings[0].target.trackIndex == Self.bass, "the kick can open the bass filter")
        #expect(env.source == .track(Self.kick), "choosing a target leaves FIRES ON alone")
    }

    // MARK: Goal 10: sidebar

    @Test("the sidebar reads Custom: and the tracks holding custom hits")
    func sidebarText() {
        let engine = Self.rig()
        let env = engine.envelopes[2]
        let name: (Int) -> String = { engine.patternView.displayName(for: Const.tracks[$0]) }
        env.selectedHits = [EnvelopeHit(track: Self.openhat, step: 6), EnvelopeHit(track: Self.hihat, step: 2)]
        env.source = .selectedHits
        #expect(EnvelopeTriggerText.status(source: env.source,
                                           hits: env.playableHitsPerTrack(in: engine.patternView.pending, pattern: 0),
                                           displayName: name) == "Custom: Hihat, Open")
        engine.patternView.setStep(track: "hihat", step: 2, active: false)
        engine.patternView.setStep(track: "openhat", step: 6, active: false)
        #expect(EnvelopeTriggerText.status(source: env.source,
                                           hits: env.playableHitsPerTrack(in: engine.patternView.pending, pattern: 0),
                                           displayName: name) == "Custom: none")
    }
}
