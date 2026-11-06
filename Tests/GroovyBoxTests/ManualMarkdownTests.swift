import Testing
import Foundation
import AppKit
import SwiftUI
@testable import GroovyBox

@Suite("Manual Markdown")
struct ManualMarkdownTests {

    static let fixture = """
    # Title
    ## Sub {#sub-a}
    line one
    line two

    - a
    - b

    1. x
    2. y

    | A | B |
    |---|---|
    | 1 | 2 |

    ```
    let x = 1
    ```
    """

    @Test func parsesEachBlockKind() {
        #expect(ManualMarkdown.parse(Self.fixture) == [
            .heading(level: 1, text: "Title", anchor: nil),
            .heading(level: 2, text: "Sub", anchor: "sub-a"),
            .paragraph("line one line two"),
            .bullets(["a", "b"]),
            .numbered(["x", "y"]),
            .table(header: ["A", "B"], rows: [["1", "2"]]),
            .code("let x = 1"),
        ])
    }

    @Test func escapedPipeStaysInCell() {
        let md = "| A | B |\n|---|---|\n| x \\| y | z |"
        #expect(ManualMarkdown.parse(md) == [.table(header: ["A", "B"], rows: [["x | y", "z"]])])
    }

    @Test func pipeWithoutSeparatorIsParagraph() {
        #expect(ManualMarkdown.parse("a | b\nc") == [.paragraph("a | b c")])
    }

    @Test func unterminatedFenceTakesRest() {
        #expect(ManualMarkdown.parse("```\nx\ny") == [.code("x\ny")])
    }

    @Test func numberedPastNine() {
        #expect(ManualMarkdown.parse("9. a\n10. b") == [.numbered(["a", "b"])])
    }

    @Test func indentedLineContinuesListItem() {
        #expect(ManualMarkdown.parse("- a\n  more") == [.bullets(["a more"])])
    }

    @Test func plainTextStripsMarkup() {
        let text = ManualMarkdown.plainText(
            ManualMarkdown.parse("## Go {#go}\nSee [Tracks](manual:track) and **bold**."))
        #expect(text.contains("Go"))
        #expect(text.contains("Tracks"))
        #expect(text.contains("bold"))
        #expect(!text.contains("manual:"))
        #expect(!text.contains("{#"))
        #expect(!text.contains("**"))
    }

    @Test func linkTargetsOnlyManual() {
        #expect(ManualMarkdown.linkTargets(
            "[a](manual:fx) [b](https://x.org) [c](manual:engine-modal)") == ["fx", "engine-modal"])
    }

    @Test func inlineKeepsLink() {
        let attributed = ManualMarkdown.inline("[a](manual:fx)")
        #expect(attributed.runs.contains { $0.link == URL(string: "manual:fx") })
    }

    @Test @MainActor func rendererGivesEachKindItsElement() {
        let blocks = ManualMarkdown.parse(Self.fixture).filter {
            if case .heading(level: 1, _, _) = $0 { return false }
            return true
        }
        #expect(blocks.count == 6)
        #expect(Set(blocks.map(ManualBlockView.element(for:))).count == 6)
        for block in blocks {
            let size = NSHostingView(rootView: ManualBlockView(block: block)).fittingSize
            #expect(size.width > 0 && size.height > 0, "\(block) has no size")
        }
    }
}
