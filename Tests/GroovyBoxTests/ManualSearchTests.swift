import Testing
import Foundation
@testable import GroovyBox

@Suite("Manual Search")
struct ManualSearchTests {

    // B (a body match for "rhythm") comes before A (the title match) in
    // book order, so a search that ignored titles would return B first.
    private let pages = [
        ManualPage(id: "B", part: .using, title: "Sound",
                   markdown: "The Rhythm menu picks [a pattern](manual:a)"),
        ManualPage(id: "A", part: .using, title: "Rhythm", markdown: "Euclidean spreads hits"),
        ManualPage(id: "C", part: .using, title: "Export", markdown: "Café render"),
    ]

    private func ids(_ query: String) -> [String] {
        ManualSearch.results(for: query, in: pages).map(\.id)
    }

    @Test func titleMatchesFirst() {
        #expect(ids("rhythm") == ["A", "B"])
    }

    @Test func bodyWordFindsPage() {
        #expect(ids("spreads") == ["A"])
    }

    @Test func caseWhitespaceDiacritics() {
        #expect(ids("  EUCLIDEAN ") == ["A"])
        #expect(ids("cafe") == ["C"])
    }

    @Test func markupIsNotText() {
        #expect(ids("manual:") == [])
        #expect(ids("{#") == [])
    }

    @Test func emptyQueryIsNoSearch() {
        #expect(ids("") == [])
        #expect(ids("   ") == [])
    }

    @Test func searchListsPart1BeforePart2() {
        let results = ManualSearch.results(for: "Karplus", in: ManualBook.pages)
        // Body matches come in book order, so every Part 1 page precedes Part 2
        // (the brief expected "sound" first, but "pitch" also mentions Karplus
        // and comes earlier in the book).
        #expect(results.contains { $0.id == "sound" })
        #expect(results.contains { $0.id == "depth-physical" })
        let lastPart1 = results.lastIndex { $0.part != .inDepth }
        let firstPart2 = results.firstIndex { $0.part == .inDepth }
        #expect(lastPart1 != nil && firstPart2 != nil && lastPart1! < firstPart2!)
    }

    @Test func depthAnchorPrefixIsNotSearchable() {
        #expect(ManualSearch.results(for: "depth-", in: ManualBook.pages).isEmpty)
    }
}
