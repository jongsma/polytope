import Testing
import AppKit
import SwiftUI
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

    // MARK: - Song list keys (S11)

    static func action(_ key: KeyEquivalent, _ chars: String = "",
                       _ mods: EventModifiers = []) -> SongListAction? {
        KeyboardNavigation.songListAction(key: key, characters: chars, modifiers: mods)
    }

    @Test("Song list: arrows select, Option+arrows move, Left / Right change the pattern")
    func songListArrows() {
        #expect(Self.action(.upArrow) == .select(-1))
        #expect(Self.action(.downArrow) == .select(1))
        #expect(Self.action(.upArrow, "", .option) == .move(-1))
        #expect(Self.action(.downArrow, "", .option) == .move(1))
        #expect(Self.action(.leftArrow) == .pattern(-1))
        #expect(Self.action(.rightArrow) == .pattern(1))
    }

    @Test("Song list: - and = (or +) change repeats, 1-6 toggle mutes, Return / D / Delete edit rows")
    func songListKeys() {
        #expect(Self.action("-", "-") == .repeats(-1))
        #expect(Self.action("=", "=") == .repeats(1))
        #expect(Self.action("+", "+", .shift) == .repeats(1))
        for n in 1...6 {
            #expect(Self.action(KeyEquivalent(Character("\(n)")), "\(n)") == .toggleMute(n - 1))
        }
        #expect(Self.action("7", "7") == nil)
        #expect(Self.action("0", "0") == nil)
        #expect(Self.action(.return) == .insert)
        #expect(Self.action("d", "d") == .duplicate)
        #expect(Self.action("D", "D", .shift) == .duplicate)
        #expect(Self.action(.delete) == .delete)
        #expect(Self.action(.deleteForward) == .delete)
        #expect(Self.action("x", "x") == nil)
        #expect(Self.action("l", "l") == .toggleLoop)
        #expect(Self.action("L", "L", .shift) == .toggleLoop)
        #expect(Self.action("l", "l", .command) == nil)
        #expect(Self.action("1", "12") == nil)
    }

    @Test("Song list leaves Command keys to the menus and Option to the arrows")
    func songListModifiers() {
        #expect(Self.action(.return, "", .command) == nil)
        #expect(Self.action(.upArrow, "", .command) == nil)
        #expect(Self.action("d", "d", .command) == nil)
        #expect(Self.action(.delete, "", .command) == nil)
        #expect(Self.action("1", "1", .option) == nil)
        #expect(Self.action(.leftArrow, "", .option) == nil)
        #expect(Self.action("d", "d", .control) == nil)
    }

    @Test("The grid ignores its keys while the song list has focus")
    @MainActor
    func gridYieldsToSongList() {
        #expect(!KeyboardNavigation.gridHandlesKeys(firstResponder: NSView(), songListFocused: true))
        #expect(KeyboardNavigation.gridHandlesKeys(firstResponder: NSView(), songListFocused: false))
        #expect(!KeyboardNavigation.gridHandlesKeys(firstResponder: NSTextView(), songListFocused: false))
    }

    @Test("Song list actions drive the song edit API")
    @MainActor
    func songListPerform() {
        let pv = SequencerEngine().patternView
        pv.setSongMode(true)
        KeyboardNavigation.perform(.insert, on: pv)
        KeyboardNavigation.perform(.insert, on: pv)
        #expect(pv.pending.song.rows.count == 2)
        let ids = pv.pending.song.rows.map(\.id)
        #expect(pv.selectedSongRow == ids[1])

        // Up / Down select, clamped at the ends.
        KeyboardNavigation.perform(.select(-1), on: pv)
        #expect(pv.selectedSongRow == ids[0])
        KeyboardNavigation.perform(.select(-1), on: pv)
        #expect(pv.selectedSongRow == ids[0])
        KeyboardNavigation.perform(.select(1), on: pv)
        KeyboardNavigation.perform(.select(1), on: pv)
        #expect(pv.selectedSongRow == ids[1])

        // Pattern and repeats, clamped.
        KeyboardNavigation.perform(.pattern(1), on: pv)
        #expect(pv.pending.song.rows[1].pattern == pv.pending.song.rows[0].pattern + 1)
        for _ in 0..<20 { KeyboardNavigation.perform(.pattern(1), on: pv) }
        #expect(pv.pending.song.rows[1].pattern == Const.patternCount - 1)
        KeyboardNavigation.perform(.repeats(-1), on: pv)
        #expect(pv.pending.song.rows[1].repeats == 1)
        KeyboardNavigation.perform(.repeats(1), on: pv)
        KeyboardNavigation.perform(.repeats(1), on: pv)
        #expect(pv.pending.song.rows[1].repeats == 3)

        // Mutes.
        KeyboardNavigation.perform(.toggleMute(1), on: pv)
        #expect(pv.pending.song.rows[1].muteMask == 1 << 1)

        // Move up, duplicate, delete.
        KeyboardNavigation.perform(.move(-1), on: pv)
        #expect(pv.pending.song.rows.map(\.id) == [ids[1], ids[0]])
        #expect(pv.selectedSongRow == ids[1])
        KeyboardNavigation.perform(.duplicate, on: pv)
        #expect(pv.pending.song.rows.count == 3)
        #expect(pv.pending.song.rows[1].muteMask == 1 << 1)
        KeyboardNavigation.perform(.delete, on: pv)
        #expect(pv.pending.song.rows.count == 2)

        // LOOP.
        KeyboardNavigation.perform(.toggleLoop, on: pv)
        #expect(pv.pending.song.loop)
        KeyboardNavigation.perform(.toggleLoop, on: pv)
        #expect(!pv.pending.song.loop)
    }

    @Test("Up / Down with no row selected pick the last / first row")
    @MainActor
    func songListSelectFromNone() {
        let pv = SequencerEngine().patternView
        pv.insertSongRow()
        pv.insertSongRow()
        let ids = pv.pending.song.rows.map(\.id)
        pv.selectSongRow(nil)
        KeyboardNavigation.perform(.select(1), on: pv)
        #expect(pv.selectedSongRow == ids[0])
        pv.selectSongRow(nil)
        KeyboardNavigation.perform(.select(-1), on: pv)
        #expect(pv.selectedSongRow == ids[1])
        // Edits needing a row do nothing without one.
        pv.selectSongRow(nil)
        KeyboardNavigation.perform(.pattern(1), on: pv)
        KeyboardNavigation.perform(.toggleMute(0), on: pv)
        #expect(pv.pending.song.rows.allSatisfy { $0.pattern == 0 && $0.muteMask == 0 })
    }
}
