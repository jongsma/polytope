import Foundation
import os

/// The parts of the manual, in sidebar order.
enum ManualPart: String, CaseIterable, Sendable {
    case start = "Polytope Manual (Beta)"
    case using = "Using Polytope"
    case inDepth = "In depth"
}

/// A level-2 heading of a page, listed under its chapter in the sidebar.
/// `id` is the heading's `{#anchor}`, else `"<pageID>--<n>"` with `n` the
/// 1-based ordinal among the page's level-2 headings.
struct ManualSection: Identifiable, Equatable, Sendable {
    let id: String
    let pageID: String
    let title: String
}

/// One manual page: Markdown text compiled into the app, parsed once, on
/// first use of `blocks` or `plainText`. Creating a page only scans its
/// heading anchors, so `ManualAnchor.chapterTitle` never waits on a parse.
/// A page is declared in its own file under `Manual/Pages/` as
/// `extension ManualPage { static let x = ManualPage(...) }` and listed in
/// `ManualBook.pages`.
struct ManualPage: Identifiable, Sendable {
    let id: String
    let part: ManualPart
    let title: String
    let markdown: String
    /// The page's heading anchors in order, from a line scan.
    let headingAnchors: [String]
    /// The page's level-2 headings as subchapters, from a line scan.
    let sections: [ManualSection]
    private let parsed: ManualParsedPage

    var blocks: [ManualBlock] { parsed.value.blocks }
    var plainText: String { parsed.value.plainText }
    /// True once `blocks` or `plainText` has been read (for tests).
    var isParsed: Bool { parsed.isParsed }

    init(id: String, part: ManualPart, title: String, markdown: String) {
        self.id = id
        self.part = part
        self.title = title
        self.markdown = markdown
        self.headingAnchors = ManualMarkdown.headingAnchors(markdown)
        self.sections = ManualMarkdown.sectionHeadings(markdown).enumerated().map { n, heading in
            ManualSection(id: heading.anchor ?? "\(id)--\(n + 1)", pageID: id, title: heading.text)
        }
        self.parsed = ManualParsedPage(markdown)
    }

    /// Index in `blocks` of each level-2 heading, to its section id (the
    /// detail view ids a heading without an anchor by it). Parses the page.
    var sectionIDsByBlock: [Int: String] {
        var ids: [Int: String] = [:]
        var n = 0
        for (i, block) in blocks.enumerated() {
            guard case .heading(2, _, _) = block else { continue }
            if n < sections.count { ids[i] = sections[n].id }
            n += 1
        }
        return ids
    }
}

/// A page's parse, made once on first use; safe from any thread.
final class ManualParsedPage: Sendable {
    struct Value: Sendable {
        let blocks: [ManualBlock]
        let plainText: String
    }

    private let markdown: String
    private let cache = OSAllocatedUnfairLock<Value?>(initialState: nil)

    init(_ markdown: String) { self.markdown = markdown }

    var isParsed: Bool { cache.withLock { $0 != nil } }

    var value: Value {
        cache.withLock { cached in
            if let cached { return cached }
            let blocks = ManualMarkdown.parse(markdown)
            let parsed = Value(blocks: blocks, plainText: ManualMarkdown.plainText(blocks))
            cached = parsed
            return parsed
        }
    }
}

/// Where an anchor points: a page, and the heading anchor within it (nil
/// when the anchor is the page itself).
struct ManualLocation: Equatable, Sendable {
    let pageID: String
    let anchor: String?
}

/// The manual's pages in book order, and anchor lookup. Page ids and
/// heading anchors share one namespace across the whole book.
enum ManualBook {
    static let pages: [ManualPage] = [
        .about,
        .gettingStarted, .grid, .patterns, .song, .track, .pitch, .rhythm, .sound, .fx, .masterBus, .mixer,
        .lfoRouting, .export, .presetsSessions, .preferences, .keyboardShortcuts,
        .depthDrums, .depthPhysical, .depthOscillators, .depthRhythm,
        .depthFilters, .depthModulation, .depthDelays, .depthReverbs, .depthMasterBus,
    ]

    /// Body of a section that is not written yet.
    static let placeholder = "This section is being written."

    /// The title of the page each page id and heading anchor is on, from
    /// the heading scan: no page is parsed to build it.
    static let chapterTitles = chapterTitles(in: pages)

    /// The first page for each anchor wins, as in `locate`.
    static func chapterTitles(in pages: [ManualPage]) -> [String: String] {
        var titles: [String: String] = [:]
        for page in pages {
            titles[page.id] = titles[page.id] ?? page.title
            for anchor in page.headingAnchors { titles[anchor] = titles[anchor] ?? page.title }
        }
        return titles
    }

    static func page(_ id: String) -> ManualPage? {
        pages.first { $0.id == id }
    }

    static func locate(_ anchor: String, in pages: [ManualPage] = pages) -> ManualLocation? {
        for page in pages {
            if page.id == anchor { return ManualLocation(pageID: page.id, anchor: nil) }
            for case .heading(_, _, let a?) in page.blocks where a == anchor {
                return ManualLocation(pageID: page.id, anchor: a)
            }
        }
        return nil
    }

    /// Every page id and heading anchor, in book order.
    static func allAnchors(in pages: [ManualPage] = pages) -> [String] {
        pages.flatMap { page -> [String] in
            var anchors = [page.id]
            for case .heading(_, _, let a?) in page.blocks { anchors.append(a) }
            return anchors
        }
    }

    /// The blocks of a page (for a page id) or of a section: the blocks after
    /// the heading up to the next heading of the same or a higher level.
    static func sectionBlocks(_ anchor: String, in pages: [ManualPage] = pages) -> [ManualBlock]? {
        guard let location = locate(anchor, in: pages),
              let page = pages.first(where: { $0.id == location.pageID }) else { return nil }
        guard let sectionAnchor = location.anchor else { return page.blocks }
        guard let start = page.blocks.firstIndex(where: {
            if case .heading(_, _, sectionAnchor?) = $0 { return true }
            return false
        }), case .heading(let level, _, _) = page.blocks[start] else { return nil }
        var section: [ManualBlock] = []
        for block in page.blocks[(start + 1)...] {
            if case .heading(let l, _, _) = block, l <= level { break }
            section.append(block)
        }
        return section
    }

    /// True when the anchor is unknown or its section has no text outside
    /// headings.
    static func sectionIsEmpty(_ anchor: String, in pages: [ManualPage] = pages) -> Bool {
        guard let blocks = sectionBlocks(anchor, in: pages) else { return true }
        return !blocks.contains { block in
            if case .heading = block { return false }
            return !ManualMarkdown.plainText([block])
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
