import AppKit
import SwiftUI

enum KeyboardNavigation {
    /// Shifts `current` by `delta` within `[0, count)`, wrapping at both edges.
    /// Returns 0 if `count <= 0`.
    static func wrappedIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let raw = (current + delta) % count
        return raw < 0 ? raw + count : raw
    }

    /// Returns the track id at `current`'s wrapped position after shifting by `delta`.
    /// Returns the first track if `current` is not present in `tracks`. Returns
    /// `current` unchanged if `tracks` is empty.
    static func wrappedTrack(current: String, delta: Int, tracks: [String]) -> String {
        guard !tracks.isEmpty else { return current }
        guard let idx = tracks.firstIndex(of: current) else { return tracks[0] }
        let next = wrappedIndex(current: idx, delta: delta, count: tracks.count)
        return tracks[next]
    }

    /// False while a text field is being edited (its field editor, an
    /// NSTextView, is first responder). Text fields nested under the grid,
    /// such as the track rename popover, pass their key presses up to the
    /// grid's handlers, so those handlers must ignore Return and the arrows
    /// then, or the field never commits and its caret never moves.
    @MainActor
    static func gridHandlesKeys(firstResponder: NSResponder?) -> Bool {
        !(firstResponder is NSTextView)
    }

    /// False for a Command-modified key press: Cmd+Return (Queue Selected
    /// Pattern), Cmd+[ / Cmd+] and the other Command keys belong to the
    /// menus, so the grid's Return never toggles a step with Command held
    /// (also while the menu item is disabled, e.g. Cmd+Return while
    /// stopped).
    static func gridTakesKey(modifiers: EventModifiers) -> Bool {
        !modifiers.contains(.command)
    }
}
