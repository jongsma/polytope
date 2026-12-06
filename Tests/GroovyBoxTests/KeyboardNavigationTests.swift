import Testing
import AppKit
@testable import GroovyBox

@Suite("Keyboard Navigation Tests")
struct KeyboardNavigationTests {

    @Test("wrappedIndex advances within bounds")
    func advanceInBounds() {
        #expect(KeyboardNavigation.wrappedIndex(current: 5, delta: 1, count: 16) == 6)
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: 1, count: 16) == 1)
    }

    @Test("wrappedIndex wraps forward at the top edge")
    func wrapForward() {
        #expect(KeyboardNavigation.wrappedIndex(current: 15, delta: 1, count: 16) == 0)
    }

    @Test("wrappedIndex wraps backward at the bottom edge")
    func wrapBackward() {
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: -1, count: 16) == 15)
    }

    @Test("wrappedIndex handles large deltas")
    func largeDelta() {
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: 17, count: 16) == 1)
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: -17, count: 16) == 15)
    }

    @Test("wrappedIndex returns 0 for empty count")
    func emptyCount() {
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: 1, count: 0) == 0)
    }

    @Test("wrappedTrack advances within the tracks array")
    func trackAdvance() {
        let tracks = ["kick", "snare", "hihat", "openhat", "clap", "bass"]
        #expect(KeyboardNavigation.wrappedTrack(current: "kick", delta: 1, tracks: tracks) == "snare")
        #expect(KeyboardNavigation.wrappedTrack(current: "snare", delta: -1, tracks: tracks) == "kick")
    }

    @Test("wrappedTrack wraps at both ends")
    func trackWrap() {
        let tracks = ["kick", "snare", "hihat", "openhat", "clap", "bass"]
        #expect(KeyboardNavigation.wrappedTrack(current: "bass", delta: 1, tracks: tracks) == "kick")
        #expect(KeyboardNavigation.wrappedTrack(current: "kick", delta: -1, tracks: tracks) == "bass")
    }

    @Test("wrappedTrack falls back to first track for unknown input")
    func trackUnknown() {
        let tracks = ["kick", "snare", "hihat"]
        #expect(KeyboardNavigation.wrappedTrack(current: "unknown", delta: 1, tracks: tracks) == "kick")
    }

    /// A text field nested under the grid (the track rename popover) must
    /// get Return and the arrows; the grid shortcuts stand aside while text
    /// is being edited.
    @Test("grid shortcuts stand aside while a text field is being edited")
    @MainActor
    func gridKeysYieldToTextEditing() {
        #expect(!KeyboardNavigation.gridHandlesKeys(firstResponder: NSTextView()))
        #expect(KeyboardNavigation.gridHandlesKeys(firstResponder: NSView()))
        #expect(KeyboardNavigation.gridHandlesKeys(firstResponder: nil))
    }

    /// The grid's arrow keys go through `SequencerEngine.moveCursor` (R15).
    @Test("Arrow keys cross page borders while stopped and flip the page")
    @MainActor
    func cursorCrossesPagesWhileStopped() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        engine.patternView.setLength(35, for: "bass")
        var column = engine.moveCursor(column: 15, delta: 1)
        #expect(column == 0 && engine.paging.page == 1)
        column = engine.moveCursor(column: 15, delta: 1)
        #expect(column == 0 && engine.paging.page == 2)
        column = engine.moveCursor(column: 2, delta: 1)
        #expect(column == 0 && engine.paging.page == 0)
    }

    @Test("An arrow key that turns the page lets the held steps go; one within the page keeps them")
    @MainActor
    func cursorPageTurnClearsHeldSteps() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        pv.loadDefaultsFromEngines()
        pv.setRhythmMode(track: "kick", mode: .manual)
        pv.setLength(32, for: "kick")
        pv.setStep(track: "kick", step: 2, active: true)
        pv.toggleHeld(track: "kick", step: 2)
        #expect(pv.heldSteps != nil)
        _ = engine.moveCursor(column: 3, delta: 1)
        #expect(engine.paging.page == 0)
        #expect(pv.heldSteps != nil)
        _ = engine.moveCursor(column: 15, delta: 1)
        #expect(engine.paging.page == 1)
        #expect(pv.heldSteps == nil)
    }

    /// Follow keeps the cursor on the page only while the grid shows the
    /// playing pattern; another pattern's grid pages like a stopped one.
    @Test("With Follow on, arrow keys cross pages in a pattern that is not playing")
    @MainActor
    func cursorCrossesPagesInNonPlayingPattern() {
        let rig = PatternSelectionTests.playingRig { pv in
            pv.setStep(track: "kick", step: 0, active: true)
        }
        let engine = rig.engine
        PatternSelectionTests.store(engine.patternView, 2, length: 32, ["snare": [0]])
        rig.render(samples: 2 * rig.stepSamples)
        engine.pollAudioThread()
        engine.patternView.selectPattern(2)
        #expect(engine.isPlaying && engine.playingPattern == 0)
        #expect(engine.paging.follow)
        #expect(!engine.showsPlayhead)
        let column = engine.moveCursor(column: 15, delta: 1)
        #expect(column == 0 && engine.paging.page == 1)
    }

    @Test("With every track at 16 the arrow keys wrap the 16 columns as before")
    @MainActor
    func cursorSixteenSteps() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        #expect(engine.moveCursor(column: 15, delta: 1) == 0)
        #expect(engine.moveCursor(column: 0, delta: -1) == 15)
        #expect(engine.paging.page == 0)
    }
}
