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
    /// The SONG panel's row list is a second keyboard owner: while it has
    /// focus the grid's handlers stand aside too, so Up / Down and Return
    /// never reach the grid from the song list.
    @MainActor
    static func gridHandlesKeys(firstResponder: NSResponder?, songListFocused: Bool = false) -> Bool {
        !songListFocused && !(firstResponder is NSTextView)
    }

    /// False for a Command-modified key press: Cmd+Return (Queue Selected
    /// Pattern), Cmd+[ / Cmd+] and the other Command keys belong to the
    /// menus, so the grid's Return never toggles a step with Command held
    /// (also while the menu item is disabled, e.g. Cmd+Return while
    /// stopped).
    static func gridTakesKey(modifiers: EventModifiers) -> Bool {
        !modifiers.contains(.command)
    }

    // MARK: - Song list (S11)

    /// The song list's key map, a pure function as the grid's keys are.
    /// No Command (those keys belong to the menus) and no Control; Option
    /// only with Up / Down (move the row); Shift only where it types the
    /// character (`+`, `D`). Returns nil for a key the list does not take.
    static func songListAction(key: KeyEquivalent, characters: String,
                               modifiers: EventModifiers) -> SongListAction? {
        if modifiers.contains(.command) || modifiers.contains(.control) { return nil }
        let option = modifiers.contains(.option)
        switch key {
        case .upArrow: return option ? .move(-1) : .select(-1)
        case .downArrow: return option ? .move(1) : .select(1)
        default: break
        }
        if option { return nil }
        switch key {
        case .leftArrow: return .pattern(-1)
        case .rightArrow: return .pattern(1)
        case .return: return .insert
        case .delete, .deleteForward: return .delete
        default: break
        }
        switch characters.lowercased() {
        case "-": return .repeats(-1)
        case "=", "+": return .repeats(1)
        case "d": return .duplicate
        case "l": return .toggleLoop
        default:
            guard let n = Int(characters), (1...Const.tracks.count).contains(n) else { return nil }
            return .toggleMute(n - 1)
        }
    }

    /// Run a song-list action through the song edit API. Up / Down select
    /// the row above / below, clamped (no wrap: a song has ends); with no
    /// row selected Down picks the first row and Up the last. Edits that
    /// need a row do nothing without one; Return with none appends (S12).
    @MainActor
    static func perform(_ action: SongListAction, on pv: PatternView) {
        let rows = pv.pending.song.rows
        let index = pv.selectedSongRow.flatMap { pv.pending.song.index(ofID: $0) }
        switch action {
        case .select(let delta):
            guard !rows.isEmpty else { return }
            let next = index.map { min(max($0 + delta, 0), rows.count - 1) }
                ?? (delta > 0 ? 0 : rows.count - 1)
            pv.selectSongRow(rows[next].id)
        case .move(let delta):
            pv.moveSongRow(by: delta)
        case .pattern(let delta):
            guard let index else { return }
            let row = rows[index]
            let pattern = min(max(row.pattern + delta, 0), Const.patternCount - 1)
            if pattern != row.pattern { pv.setSongRowPattern(pattern, id: row.id) }
        case .repeats(let delta):
            guard let index else { return }
            let row = rows[index]
            let repeats = min(max(row.repeats + delta, 1), Const.songMaxRepeats)
            if repeats != row.repeats { pv.setSongRowRepeats(repeats, id: row.id) }
        case .toggleMute(let track):
            guard let index else { return }
            pv.toggleSongRowMute(track: track, id: rows[index].id)
        case .insert:
            pv.insertSongRow()
        case .duplicate:
            pv.duplicateSongRow()
        case .delete:
            pv.deleteSongRow()
        case .toggleLoop:
            pv.setSongLoop(!pv.pending.song.loop)
        }
    }
}

/// What a key does in the SONG panel's row list (S11).
enum SongListAction: Equatable, Sendable {
    /// Up / Down: select the row `delta` places away.
    case select(Int)
    /// Option+Up / Option+Down: move the selected row.
    case move(Int)
    /// Left / Right: the selected row's pattern -1 / +1 (clamped 01-16).
    case pattern(Int)
    /// `-` / `=` (`+`): the selected row's repeats -1 / +1 (clamped 1-64).
    case repeats(Int)
    /// `1`-`6`: toggle the mute of track 1-6 (a `Const.tracks` index) in
    /// the selected row.
    case toggleMute(Int)
    /// Return: insert a row after the selected one.
    case insert
    /// `D`: duplicate the selected row.
    case duplicate
    /// Delete: delete the selected row.
    case delete
    /// `L`: switch the song's LOOP.
    case toggleLoop
}
