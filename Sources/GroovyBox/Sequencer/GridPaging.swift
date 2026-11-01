/// Which 16 steps the grid, the PITCH editor and the mini lane show, and
/// whether the page follows the playhead (R14). Session-only UI state on
/// `SequencerEngine`; never saved. Every row shows the same page; a cell
/// whose absolute step is at or past its track's length is past the end.
///
/// Follow flips on a crossing: when the master playhead moves onto a
/// different page than it was on at the previous poll, the visible page
/// becomes that page (and page 1 when the master wraps). Between
/// crossings the user may look at another page with the page buttons.
/// The last playhead page is the caller's (`SequencerEngine` keeps it
/// out of observation), so a crossing with FOLLOW off writes nothing
/// observed.
struct GridPaging: Equatable {
    static let pageSize = 16

    /// Visible page, 0-based.
    var page = 0
    /// FOLLOW: on by default, for the session only (R14).
    var follow = true

    /// Pages the master length needs (1...4).
    static func pageCount(masterLength: Int) -> Int {
        let length = min(max(masterLength, 1), Const.maxSteps)
        return (length + pageSize - 1) / pageSize
    }

    /// Page buttons and FOLLOW show only when some track is longer than 16.
    static func showsPages(masterLength: Int) -> Bool {
        masterLength > pageSize
    }

    /// Button title of page `index`: "1-16", "17-32", ...
    static func title(page index: Int) -> String {
        "\(index * pageSize + 1)-\((index + 1) * pageSize)"
    }

    /// Columns on the visible page that lie inside the master length
    /// (16 except on a short last page, e.g. 3 for page 3 of 35).
    func visibleColumns(masterLength: Int) -> Int {
        min(Self.pageSize, max(1, masterLength - page * Self.pageSize))
    }

    /// Absolute step shown in `column` of the visible page.
    func absoluteStep(column: Int) -> Int {
        page * Self.pageSize + column
    }

    /// Column of absolute `step` on the visible page, nil when the step
    /// is on another page (or negative, i.e. stopped).
    func column(ofStep step: Int) -> Int? {
        guard step >= 0 else { return nil }
        let column = step - page * Self.pageSize
        return (0..<Self.pageSize).contains(column) ? column : nil
    }

    /// True when `column` of the visible page is past a track's end.
    func isPastEnd(column: Int, length: Int) -> Bool {
        absoluteStep(column: column) >= length
    }

    /// Show `page` (clamped to the pages the master length has).
    mutating func select(_ page: Int, masterLength: Int) {
        self.page = min(max(page, 0), Self.pageCount(masterLength: masterLength) - 1)
    }

    /// Keep the page inside the master length after it shrinks.
    mutating func clamp(masterLength: Int) {
        select(page, masterLength: masterLength)
    }

    /// This paging with the page clamped, for views that read it before
    /// the clamp after a length edit has been stored.
    func clamped(masterLength: Int) -> GridPaging {
        var copy = self
        copy.clamp(masterLength: masterLength)
        return copy
    }

    /// Run by the poll with the master step (-1 when stopped).
    /// `playheadPage` is the page the playhead was on at the previous
    /// call (nil while stopped, or to flip at once); with FOLLOW on, a
    /// playhead entering a different page flips to it.
    mutating func followPlayhead(masterStep: Int, masterLength: Int,
                                 playheadPage: inout Int?) {
        guard masterStep >= 0 else {
            playheadPage = nil
            return
        }
        let count = Self.pageCount(masterLength: masterLength)
        let now = min(masterStep / Self.pageSize, count - 1)
        guard now != playheadPage else { return }
        playheadPage = now
        if follow { page = now }
    }

    /// Clamp a cursor column to the visible page's columns.
    func clampedColumn(_ column: Int, masterLength: Int) -> Int {
        min(max(column, 0), visibleColumns(masterLength: masterLength) - 1)
    }

    /// Move the keyboard cursor `delta` columns (R15) and return the new
    /// column. During playback with FOLLOW on, the cursor wraps inside the
    /// visible page, so it never fights Follow; otherwise it crosses page
    /// borders, wrapping over `0..<masterLength`, and flips the page.
    mutating func moveCursor(column: Int, delta: Int, masterLength: Int,
                             playing: Bool) -> Int {
        clamp(masterLength: masterLength)
        let column = clampedColumn(column, masterLength: masterLength)
        if follow && playing {
            return KeyboardNavigation.wrappedIndex(
                current: column, delta: delta,
                count: visibleColumns(masterLength: masterLength))
        }
        let length = min(max(masterLength, 1), Const.maxSteps)
        let step = KeyboardNavigation.wrappedIndex(
            current: absoluteStep(column: column), delta: delta, count: length)
        page = step / Self.pageSize
        return step % Self.pageSize
    }
}
