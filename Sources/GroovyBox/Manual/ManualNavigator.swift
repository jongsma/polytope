import Foundation
import Observation

/// A request to scroll the manual page to an anchor. The token changes on
/// every request, so opening the same anchor twice scrolls again.
struct ManualScrollRequest: Equatable {
    let anchor: String
    let token: Int
}

/// The manual window's state: the page shown, the search text and the last
/// scroll request. The Help command, in-page links and the "?" buttons all
/// go through `shared`. In memory only: the window reopens at the last page
/// for the session.
@MainActor
@Observable
final class ManualNavigator {
    static let shared = ManualNavigator()

    @ObservationIgnored let pages: [ManualPage]
    var pageID: String
    var query: String = ""
    private(set) var scrollRequest: ManualScrollRequest?
    /// Chapters open in the sidebar. Starts with only the page shown;
    /// selecting or opening a page adds it, nothing collapses another.
    var expandedPageIDs: Set<String>
    /// The subchapter selected in the sidebar, nil for a chapter row.
    private(set) var sectionID: String?
    @ObservationIgnored private var nextToken = 0
    @ObservationIgnored private let sectionsByID: [String: ManualSection]

    init(pages: [ManualPage] = ManualBook.pages) {
        self.pages = pages
        let first = pages.first?.id ?? ""
        self.pageID = first
        self.expandedPageIDs = [first]
        var lookup: [String: ManualSection] = [:]
        for section in pages.flatMap(\.sections) where lookup[section.id] == nil {
            lookup[section.id] = section
        }
        self.sectionsByID = lookup
    }

    func section(_ id: String) -> ManualSection? {
        sectionsByID[id]
    }

    /// The sidebar row to show selected: the subchapter when it is on the
    /// page shown, else the page.
    var selectedRowID: String {
        if let sectionID, section(sectionID)?.pageID == pageID { return sectionID }
        return pageID
    }

    /// A sidebar pick. A page id shows that page at its top (the page
    /// already showing scrolls back to its top); a section id shows its
    /// page and scrolls to the section. Either expands the chapter.
    /// Anything else changes nothing.
    func select(_ rowID: String) {
        if let section = section(rowID) {
            pageID = section.pageID
            sectionID = section.id
            expandedPageIDs.insert(section.pageID)
            nextToken += 1
            scrollRequest = ManualScrollRequest(anchor: section.id, token: nextToken)
        } else if pages.contains(where: { $0.id == rowID }) {
            let showing = rowID == pageID
            pageID = rowID
            sectionID = nil
            expandedPageIDs.insert(rowID)
            if showing {
                nextToken += 1
                scrollRequest = ManualScrollRequest(anchor: rowID, token: nextToken)
            }
        }
    }

    var page: ManualPage? {
        pages.first { $0.id == pageID }
    }

    /// Shows the page or section the anchor names and asks for a scroll to
    /// it (to the page top for a page id). Clears the search so the page is
    /// the selected row. An unknown anchor changes nothing.
    @discardableResult
    func open(_ anchor: String) -> Bool {
        guard let location = ManualBook.locate(anchor, in: pages) else { return false }
        pageID = location.pageID
        sectionID = location.anchor.flatMap { section($0)?.pageID == location.pageID ? $0 : nil }
        expandedPageIDs.insert(location.pageID)
        query = ""
        nextToken += 1
        scrollRequest = ManualScrollRequest(anchor: location.anchor ?? location.pageID, token: nextToken)
        return true
    }

    /// The anchor of a `manual:<anchor>` link; nil for any other URL.
    nonisolated static func anchor(from url: URL) -> String? {
        guard url.scheme == "manual" else { return nil }
        let anchor = url.absoluteString.dropFirst("manual:".count)
        return anchor.isEmpty ? nil : String(anchor)
    }
}
