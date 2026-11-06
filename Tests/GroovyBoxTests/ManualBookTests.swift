import Testing
import Foundation
@testable import GroovyBox

@Suite("Manual Book")
struct ManualBookTests {

    private let fixture = [
        ManualPage(id: "p1", part: .using, title: "Page one", markdown: """
            # Page one
            Intro.
            ## S {#s1}
            Section text.
            """),
        ManualPage(id: "p2", part: .using, title: "Page two", markdown: """
            # Page two
            ## A {#a}
            ## B {#b}
            Body of B.
            ### C
            Still B.
            ## D {#d}
            """),
    ]

    @Test func locatesPageAndSection() {
        #expect(ManualBook.locate("p1", in: fixture) == ManualLocation(pageID: "p1", anchor: nil))
        #expect(ManualBook.locate("s1", in: fixture) == ManualLocation(pageID: "p1", anchor: "s1"))
        #expect(ManualBook.locate("nope", in: fixture) == nil)
    }

    @Test func sectionStopsAtSameLevelHeading() {
        #expect(ManualBook.sectionBlocks("b", in: fixture) == [
            .paragraph("Body of B."),
            .heading(level: 3, text: "C", anchor: nil),
            .paragraph("Still B."),
        ])
        #expect(ManualBook.sectionBlocks("p1", in: fixture)?.count == 4)
    }

    @Test func emptySectionIsEmpty() {
        #expect(ManualBook.sectionIsEmpty("a", in: fixture))
        #expect(!ManualBook.sectionIsEmpty("b", in: fixture))
        #expect(ManualBook.sectionIsEmpty("d", in: fixture))
        #expect(ManualBook.sectionIsEmpty("nope", in: fixture))
    }

    @Test func anchorsAreUniqueInBook() {
        let anchors = ManualBook.allAnchors()
        #expect(Set(anchors).count == anchors.count)
    }

    @Test func everyLinkResolves() {
        for page in ManualBook.pages {
            for target in ManualMarkdown.linkTargets(page.markdown) {
                #expect(ManualBook.locate(target) != nil, "page \(page.id) links to unknown \(target)")
            }
        }
    }

    @Test func firstPageIsAbout() {
        #expect(ManualBook.pages.first?.id == "about")
        #expect(ManualBook.pages.first?.part == .start)
    }

    /// The heading scan behind `chapterTitle` finds the same anchors as the
    /// full parse, and the title table agrees with `locate` everywhere.
    @Test func headingScanMatchesParse() {
        for page in ManualBook.pages {
            var parsed: [String] = []
            for case .heading(_, _, let a?) in page.blocks { parsed.append(a) }
            #expect(page.headingAnchors == parsed, "\(page.id): scan and parse differ")
        }
        for anchor in ManualBook.allAnchors() {
            let page = ManualBook.locate(anchor).flatMap { ManualBook.page($0.pageID) }
            #expect(ManualBook.chapterTitles[anchor] == page?.title, "\(anchor)")
        }
    }

    /// Chapter titles come from the heading scan: building them parses no page.
    @Test func chapterTitlesDoNotParse() {
        let fresh = ManualBook.pages.map {
            ManualPage(id: $0.id, part: $0.part, title: $0.title, markdown: $0.markdown)
        }
        let titles = ManualBook.chapterTitles(in: fresh)
        for anchor in ManualAnchor.allCases { #expect(titles[anchor.rawValue] != nil, "\(anchor)") }
        #expect(fresh.allSatisfy { !$0.isParsed })
        _ = fresh[0].blocks
        #expect(fresh[0].isParsed)
    }

    /// Prints how long a full parse of the book takes, best of 5. A
    /// measurement only, with no time bound; the app parses the book in the
    /// background at launch, and `chapterTitle` does not wait on it.
    @Test func wholeBookParseTime() {
        let clock = ContinuousClock()
        var best = Duration.seconds(1000)
        for _ in 0..<5 {
            let elapsed = clock.measure {
                let pages = ManualBook.pages.map {
                    ManualPage(id: $0.id, part: $0.part, title: $0.title, markdown: $0.markdown)
                }
                for page in pages { _ = page.blocks; _ = page.plainText }
            }
            best = min(best, elapsed)
        }
        print("Manual parse, best of 5: \(best)")
    }

    // MARK: - Subchapters

    @Test @MainActor func everySectionIsASubchapterThatScrolls() {
        for page in ManualBook.pages {
            var headings: [(Int, String, String?)] = []
            for (i, block) in page.blocks.enumerated() {
                if case .heading(2, let text, let anchor) = block { headings.append((i, text, anchor)) }
            }
            #expect(page.sections.map(\.title) == headings.map(\.1), "\(page.id)")
            for (section, (i, _, anchor)) in zip(page.sections, headings) {
                #expect(section.pageID == page.id)
                #expect(section.id == (anchor ?? page.sectionIDsByBlock[i]), "\(page.id) \(section.title)")
                #expect(page.sectionIDsByBlock[i] == section.id)
            }
        }
        // selecting each one opens its page at it
        let nav = ManualNavigator(pages: ManualBook.pages)
        for section in ManualBook.pages.flatMap(\.sections) {
            nav.select(section.id)
            #expect(nav.pageID == section.pageID && nav.scrollRequest?.anchor == section.id)
        }
    }

    @Test func sectionIDsAreUniqueInBook() {
        // derived ids (sections without their own anchor) must not collide
        // with any anchor or each other
        let derived = ManualBook.pages.flatMap { page in
            page.sections.map(\.id).filter { !page.headingAnchors.contains($0) }
        }
        let ids = ManualBook.allAnchors() + derived
        #expect(Set(ids).count == ids.count)
    }

    @Test func sectionTitlesHoldNoMarkup() {
        for s in ManualBook.pages.flatMap(\.sections) {
            #expect(!s.title.contains { "`*[_".contains($0) }, "\(s.id)")
        }
    }
}
