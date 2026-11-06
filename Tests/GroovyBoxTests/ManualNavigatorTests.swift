import Testing
import Foundation
import SwiftUI
@testable import GroovyBox

@Suite("Manual Navigator")
@MainActor
struct ManualNavigatorTests {

    private func navigator() -> ManualNavigator {
        ManualNavigator(pages: [
            ManualPage(id: "p1", part: .using, title: "One", markdown: "# One\nIntro.\n## S {#s1}\nText.\n## Plain\nMore.\n### Deep\nX."),
            ManualPage(id: "p2", part: .using, title: "Two", markdown: "# Two\nText."),
        ])
    }

    @Test func startsAtFirstPage() {
        let nav = navigator()
        #expect(nav.pageID == "p1")
        #expect(nav.scrollRequest == nil)
    }

    @Test func openSectionSetsPageAndScroll() {
        let nav = navigator()
        nav.pageID = "p2"
        #expect(nav.open("s1"))
        #expect(nav.pageID == "p1")
        #expect(nav.scrollRequest?.anchor == "s1")
    }

    @Test func openPageScrollsToItsTop() {
        let nav = navigator()
        #expect(nav.open("p2"))
        #expect(nav.scrollRequest?.anchor == "p2")
    }

    @Test func openClearsQuery() {
        let nav = navigator()
        nav.query = "x"
        nav.open("p2")
        #expect(nav.query == "")
        #expect(nav.pageID == "p2")
    }

    @Test func unknownAnchorChangesNothing() {
        let nav = navigator()
        nav.open("s1")
        let request = nav.scrollRequest
        nav.query = "x"
        #expect(nav.open("nope") == false)
        #expect(nav.pageID == "p1")
        #expect(nav.scrollRequest == request)
        #expect(nav.query == "x")
    }

    @Test func sameAnchorTwiceScrollsAgain() {
        let nav = navigator()
        nav.open("s1")
        let first = nav.scrollRequest?.token
        nav.open("s1")
        #expect(nav.scrollRequest?.token != first)
    }

    @Test func anchorFromURL() {
        #expect(ManualNavigator.anchor(from: URL(string: "manual:engine-fm2op")!) == "engine-fm2op")
        #expect(ManualNavigator.anchor(from: URL(string: "https://example.org")!) == nil)
    }

    @Test func helpCommandConstants() {
        #expect(HelpCommands.manualTitle == "Polytope Manual")
        #expect(HelpCommands.manualShortcut.modifiers == [.command, .option])
        #expect(HelpCommands.manualShortcut.key == KeyEquivalent("?"))
    }

    // MARK: - Subchapters

    @Test func sectionsAreLevelTwoHeadings() {
        let nav = navigator()
        #expect(nav.pages[0].sections == [
            ManualSection(id: "s1", pageID: "p1", title: "S"),
            ManualSection(id: "p1--2", pageID: "p1", title: "Plain"),
        ])
        #expect(nav.pages[1].sections.isEmpty)
    }

    @Test func selectSectionOpensPageAtSection() {
        let nav = navigator(); nav.pageID = "p2"
        nav.select("p1--2")
        #expect(nav.pageID == "p1")
        #expect(nav.sectionID == "p1--2")
        #expect(nav.selectedRowID == "p1--2")
        #expect(nav.scrollRequest?.anchor == "p1--2")
        #expect(nav.expandedPageIDs.contains("p1"))
        let token = nav.scrollRequest?.token
        nav.select("p1--2")
        // model level only: the List does not re-call the setter for the
        // selected row, so in the app only open() re-scrolls
        #expect(nav.scrollRequest?.token != token)
    }

    @Test func staleSectionIsNotSelected() {
        let nav = navigator(); nav.select("p1--2")
        nav.pageID = "p2"          // page changed without select (e.g. a binding)
        #expect(nav.selectedRowID == "p2")
    }

    @Test func selectPageClearsSection() {
        let nav = navigator(); nav.select("p1--2")
        nav.select("p2")
        #expect(nav.pageID == "p2"); #expect(nav.sectionID == nil); #expect(nav.selectedRowID == "p2")
        nav.select("nope")
        #expect(nav.pageID == "p2")
    }

    @Test func openSectionSelectsSubchapter() {
        let nav = navigator(); nav.pageID = "p2"
        nav.open("s1")
        #expect(nav.selectedRowID == "s1")
        #expect(nav.expandedPageIDs.contains("p1"))
        nav.open("p2")
        #expect(nav.sectionID == nil)
    }

    @Test func startsWithOnlyShownChapterExpanded() {
        #expect(navigator().expandedPageIDs == ["p1"])
    }

    @Test func selectShowingPageScrollsToTop() {
        let nav = navigator()
        nav.select("p1--2")
        let token = nav.scrollRequest?.token
        nav.select("p1")           // the chapter row of the page showing
        #expect(nav.scrollRequest?.anchor == "p1")
        #expect(nav.scrollRequest?.token != token)
        nav.select("p2")           // another page starts at its top, no request
        #expect(nav.scrollRequest?.anchor == "p1")
    }
}
