import Testing
import Foundation
@testable import GroovyBox

/// The pattern bank model (multiple patterns, Task 1): 16 rhythm-only
/// patterns on `SequencerPattern`, the selected one's working copy in
/// `tracks`, the kit shared, and the end-of-pass switch helper.
@Suite("Pattern bank")
struct PatternBankTests {
    @Test func newPatternHasSixteenEmptyPatterns() {
        let p = SequencerPattern()
        #expect(Const.patternCount == 16)
        #expect(p.patterns.count == Const.patternCount)
        #expect(p.selectedPattern == 0)
        #expect(p.queuedPattern == -1)
        for i in 0..<Const.patternCount {
            let r = p.rhythm(at: i)
            #expect(!r.hasContent)
            #expect(r.tracks.count == Const.tracks.count)
        }
    }

    @Test func emptyRowMatchesClearedTrack() {
        let track = TrackState(name: "kick", length: 16)
        #expect(TrackRhythm(empty: 16) == TrackRhythm(track))
        #expect(TrackRhythm(empty: 0).length == 1)
        #expect(TrackRhythm(empty: 999).length == Const.maxSteps)
    }

    @Test func newBankHasNoteIndicesWithoutPublish() {
        let p = SequencerPattern()
        for r in p.patterns {
            for row in r.tracks { #expect(row.publishedNoteIndices.count == Const.maxSteps) }
        }
    }

    @Test func equalityIgnoresNoteIndexCache() {
        let p = SequencerPattern()
        #expect(p.rhythm(at: 0).tracks[0].publishedNoteIndices.count
                != p.rhythm(at: 3).tracks[0].publishedNoteIndices.count)
        #expect(p.rhythm(at: 0) == p.rhythm(at: 3))
        var a = TrackRhythm(empty: 16)
        let b = a
        a.steps[1] = true
        #expect(a != b)
    }

    @Test func outOfRangeIndexClamps() {
        var p = SequencerPattern()
        var r = p.rhythm(at: 15)
        for t in r.tracks.indices { r.tracks[t].length = 20 }
        p.setRhythm(r, at: 15)
        #expect(p.masterLength(ofPattern: 99) == 20)
        #expect(p.rhythm(at: 99) == r)
        #expect(p.masterLength(ofPattern: -1) == p.masterLength)
        #expect(p.rhythm(at: -1) == p.rhythm(at: 0))
    }

    @Test func selectRoundTripsWorkingCopy() {
        var p = SequencerPattern()
        p.tracks[0].steps[3] = true
        p.selectPattern(4)
        #expect(p.selectedPattern == 4)
        #expect(p.tracks[0].steps[3] == false)
        #expect(p.rhythm(at: 0).tracks[0].steps[3] == true)
        #expect(p.rhythm(at: 4).tracks[0].steps[3] == false)
        p.selectPattern(0)
        #expect(p.tracks[0].steps[3] == true)
    }

    @Test func selectClampsIndex() {
        var p = SequencerPattern()
        p.selectPattern(99)
        #expect(p.selectedPattern == Const.patternCount - 1)
        p.selectPattern(-3)
        #expect(p.selectedPattern == 0)
    }

    @Test func setRhythmOnSelectedWritesTracks() {
        var p = SequencerPattern()
        var r = p.rhythm(at: 0)
        r.tracks[1].steps[5] = true
        r.tracks[1].length = 12
        p.setRhythm(r, at: 0)
        #expect(p.tracks[1].steps[5] == true)
        #expect(p.tracks[1].length == 12)
        #expect(p.rhythm(at: 0) == r)
    }

    @Test func setRhythmOnOtherLeavesTracks() {
        var p = SequencerPattern()
        var r = p.rhythm(at: 3)
        r.tracks[1].steps[5] = true
        p.setRhythm(r, at: 3)
        #expect(p.tracks[1].steps[5] == false)
        #expect(p.rhythm(at: 3).tracks[1].steps[5] == true)
        #expect(p.rhythm(at: 3).tracks[1].publishedNoteIndices.count == Const.maxSteps)
        p.selectPattern(3)
        #expect(p.tracks[1].steps[5] == true)
    }

    @Test func kitIsShared() {
        var p = SequencerPattern()
        p.tracks[0].gain = 0.42
        p.tracks[0].engine = FM2OpEngine()
        p.selectPattern(5)
        #expect(p.tracks[0].gain == 0.42)
        #expect(p.tracks[0].engine.name == FM2OpEngine().name)
    }

    @Test func preparePublishedSyncsBank() {
        var p = SequencerPattern()
        var r = p.rhythm(at: 2)
        for t in r.tracks.indices { r.tracks[t].length = 24 }
        p.setRhythm(r, at: 2)
        p.tracks[0].steps[2] = true
        #expect(p.bankStale)
        p.preparePublished(stepSamples: 5512)
        #expect(!p.bankStale)
        #expect(p.patterns[0].tracks[0].steps[2] == true)
        for i in 0..<Const.patternCount {
            #expect(p.patterns[i].publishedMasterLength == max(1, p.patterns[i].masterLength))
            for row in p.patterns[i].tracks {
                #expect(row.publishedNoteIndices.count == Const.maxSteps)
            }
        }
        #expect(p.patterns[2].publishedMasterLength == 24)
        #expect(p.masterLength(ofPattern: 2) == 24)
        #expect(p.masterLength(ofPattern: 0) == p.masterLength)
        #expect(p.publishedMasterLength == p.patterns[0].publishedMasterLength)
    }

    @Test func anyPatternMultiStem() {
        var p = SequencerPattern()
        var r = p.rhythm(at: 7)
        r.tracks[1].stemA = [Bool](repeating: false, count: Const.maxSteps)
        r.tracks[1].stemB = [Bool](repeating: false, count: Const.maxSteps)
        p.setRhythm(r, at: 7)
        #expect(p.anyPatternMultiStem(track: 1))
        #expect(!p.anyPatternMultiStem(track: 0))
        p.selectPattern(7)
        #expect(p.anyPatternMultiStem(track: 1))
        p.selectPattern(2)
        #expect(p.anyPatternMultiStem(track: 1))
    }

    /// `advanceAtWrap` in PATTERN mode: the queue rule of R14. Returns the
    /// pattern switched to (nil for none), checking that a switch starts
    /// the new pattern here and that no switch leaves the position alone.
    static func nextPatternAtWrap(slot: UnsafeMutablePointer<SequencerPattern>,
                                  position: SequencerPosition) -> Int? {
        var pos = position
        GroovyBox.advanceAtWrap(slot: slot, position: &pos)
        #expect(!pos.songActive)
        guard pos.pattern != position.pattern else {
            #expect(pos.patternStart == position.patternStart)
            return nil
        }
        #expect(pos.patternStart == pos.stepsElapsed)
        return pos.pattern
    }

    @Test func advanceAtWrapPatternMode() {
        var p = SequencerPattern()   // master length 16
        p.preparePublished(stepSamples: 5512)
        let slot = UnsafeMutablePointer<SequencerPattern>.allocate(capacity: 1)
        slot.initialize(to: p)
        defer { slot.deinitialize(count: 1); slot.deallocate() }

        var pos = SequencerPosition()
        pos.pattern = 0
        pos.patternStart = 0

        // No queue: never switches.
        pos.stepsElapsed = 16
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == nil)

        slot.pointee.queuedPattern = 3
        // Wrap at local 16 and 32.
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == 3)
        pos.stepsElapsed = 32
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == 3)
        // Local 0 (pattern just started) and mid-pass: no switch.
        pos.stepsElapsed = 0
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == nil)
        pos.stepsElapsed = 5
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == nil)
        // Local counts from patternStart.
        pos.patternStart = 5
        pos.stepsElapsed = 21
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == 3)
        pos.stepsElapsed = 16
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == nil)

        // Queued == playing: no switch.
        pos.stepsElapsed = 21
        slot.pointee.queuedPattern = 0
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == nil)
        // Out of range: no switch.
        slot.pointee.queuedPattern = Const.patternCount
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == nil)
        slot.pointee.queuedPattern = -1
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == nil)

        // The playing pattern's own master length decides the wrap.
        var r = slot.pointee.rhythm(at: 2)
        for t in r.tracks.indices { r.tracks[t].length = 12 }
        slot.pointee.setRhythm(r, at: 2)
        slot.pointee.preparePublished(stepSamples: 5512)
        slot.pointee.queuedPattern = 4
        pos.pattern = 2
        pos.patternStart = 0
        pos.stepsElapsed = 12
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == 4)
        pos.stepsElapsed = 16
        #expect(Self.nextPatternAtWrap(slot: slot, position: pos) == nil)
    }
}
