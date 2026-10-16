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
}
