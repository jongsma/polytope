import Observation

/// The main window's selected track and whether the editor is open,
/// shared by the grid's name pills, the keyboard and the mixer column.
/// Selecting never closes the editor; only its own close paths (X, Esc,
/// menu) set `showEditor` to false.
@Observable
@MainActor
final class TrackSelection {
    var selectedTrack: String = "kick"
    var showEditor = false

    /// Select `track`; the editor stays as it is.
    func select(_ track: String) {
        selectedTrack = track
    }

    /// Select `track` and open the editor on it.
    func selectAndOpen(_ track: String) {
        selectedTrack = track
        showEditor = true
    }

    /// A touch on a mixer strip (fader, pan, meter): selects its track.
    /// Does nothing and returns false while assign mode (LFO or envelope)
    /// or hit picking is up; true otherwise (the caller then gives the
    /// grid the keys).
    func mixerTouched(_ track: String, modAssign: ModulationAssignState) -> Bool {
        guard Self.mixerTakesClicks(modAssign) else { return false }
        select(track)
        return true
    }

    /// A strip's open gesture: selects its track and opens the editor.
    /// Same guard and return value as `mixerTouched`.
    func mixerOpened(_ track: String, modAssign: ModulationAssignState) -> Bool {
        guard Self.mixerTakesClicks(modAssign) else { return false }
        selectAndOpen(track)
        return true
    }

    private static func mixerTakesClicks(_ modAssign: ModulationAssignState) -> Bool {
        !modAssign.isAssigning && !modAssign.isPickingHits
    }
}
