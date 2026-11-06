import Foundation

/// Plain text search over the manual: the trimmed query as a case- and
/// diacritic-insensitive substring of a page's title or plain text. Title
/// matches come first, then body-only matches, each in book order.
enum ManualSearch {
    static func results(for query: String, in pages: [ManualPage]) -> [ManualPage] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        func matches(_ text: String) -> Bool {
            text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        let byTitle = pages.filter { matches($0.title) }
        let byBody = pages.filter { !matches($0.title) && matches($0.plainText) }
        return byTitle + byBody
    }
}
