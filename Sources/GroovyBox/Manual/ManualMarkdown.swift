import Foundation

/// One block of a manual page. The manual uses a fixed Markdown subset:
/// headings 1-3 with an optional ` {#anchor}`, paragraphs, `- ` bullets,
/// `1. ` numbered lists, pipe tables with a separator row, and fenced code.
/// Inline styling (bold, italic, code, links) stays in the block's text and
/// is drawn by `ManualMarkdown.inline`.
enum ManualBlock: Equatable, Sendable {
    case heading(level: Int, text: String, anchor: String?)
    case paragraph(String)
    case bullets([String])
    case numbered([String])
    case table(header: [String], rows: [[String]])
    case code(String)
}

/// The manual's small Markdown block parser. Line based; anything outside
/// the subset reads as paragraph text.
enum ManualMarkdown {

    static func parse(_ markdown: String) -> [ManualBlock] {
        let lines = markdown.components(separatedBy: "\n")
        var blocks: [ManualBlock] = []
        var paragraph: [String] = []
        var listItems: [String] = []
        var listIsNumbered = false

        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph = []
            }
        }
        func flushList() {
            if !listItems.isEmpty {
                blocks.append(listIsNumbered ? .numbered(listItems) : .bullets(listItems))
                listItems = []
            }
        }
        func flushAll() {
            flushParagraph()
            flushList()
        }

        var i = 0
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.isEmpty {
                flushAll()
                i += 1
                continue
            }

            if line.hasPrefix("```") {
                flushAll()
                var code: [String] = []
                i += 1
                while i < lines.count,
                      !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i])
                    i += 1
                }
                blocks.append(.code(code.joined(separator: "\n")))
                i += 1 // past the closing fence (or the end)
                continue
            }

            if let heading = heading(line) {
                flushAll()
                blocks.append(heading)
                i += 1
                continue
            }

            if line.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flushAll()
                let header = cells(line)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let row = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !row.isEmpty, row.contains("|") else { break }
                    rows.append(cells(row))
                    i += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            }

            if line.hasPrefix("- ") {
                flushParagraph()
                if listIsNumbered { flushList() }
                listIsNumbered = false
                listItems.append(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                i += 1
                continue
            }

            if let item = numberedItem(line) {
                flushParagraph()
                if !listIsNumbered { flushList() }
                listIsNumbered = true
                listItems.append(item)
                i += 1
                continue
            }

            if !listItems.isEmpty, raw.first?.isWhitespace == true {
                listItems[listItems.count - 1] += " " + line
                i += 1
                continue
            }

            flushList()
            paragraph.append(line)
            i += 1
        }
        flushAll()
        return blocks
    }

    /// Inline Markdown (bold, italic, code, links) as an attributed string;
    /// plain text when the Markdown does not parse.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    /// The readable text of the blocks: no Markdown markup, link targets or
    /// anchor markers. What search matches against.
    static func plainText(_ blocks: [ManualBlock]) -> String {
        func plain(_ text: String) -> String { String(inline(text).characters) }
        var parts: [String] = []
        for block in blocks {
            switch block {
            case .heading(_, let text, _): parts.append(plain(text))
            case .paragraph(let text): parts.append(plain(text))
            case .bullets(let items), .numbered(let items): parts.append(contentsOf: items.map(plain))
            case .table(let header, let rows):
                parts.append(header.map(plain).joined(separator: " "))
                parts.append(contentsOf: rows.map { $0.map(plain).joined(separator: " ") })
            case .code(let text): parts.append(text)
            }
        }
        return parts.joined(separator: "\n")
    }

    /// The anchors of every `manual:` link in the Markdown, in order.
    static func linkTargets(_ markdown: String) -> [String] {
        let pattern = /\]\(manual:([^)\s]+)\)/
        return markdown.matches(of: pattern).map { String($0.output.1) }
    }

    /// The heading anchors of a page, in order, found by a line scan that
    /// skips fenced code: no full parse. Gives the same anchors as the
    /// headings of `parse` (`ManualBookTests` checks this on every page).
    static func headingAnchors(_ markdown: String) -> [String] {
        var anchors: [String] = []
        var inFence = false
        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            guard !inFence, line.hasPrefix("#"), line.contains("{#") else { continue }
            if case .heading(_, _, let anchor?) = heading(line) { anchors.append(anchor) }
        }
        return anchors
    }

    /// The level-2 headings outside code fences, in order, with their
    /// `{#anchor}` if they have one. A line scan: no parse.
    static func sectionHeadings(_ markdown: String) -> [(text: String, anchor: String?)] {
        var headings: [(text: String, anchor: String?)] = []
        var inFence = false
        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            guard !inFence, line.hasPrefix("## ") || line.hasPrefix("##\t") else { continue }
            if case .heading(2, let text, let anchor) = heading(line) {
                headings.append((text, anchor))
            }
        }
        return headings
    }

    // MARK: - Line helpers

    private static func heading(_ line: String) -> ManualBlock? {
        guard let match = line.wholeMatch(of: /(#{1,3})\s+(.+)/) else { return nil }
        let level = match.output.1.count
        var text = String(match.output.2)
        var anchor: String?
        if let marker = text.firstMatch(of: /\s*\{#([a-z0-9-]+)\}\s*$/) {
            anchor = String(marker.output.1)
            text.removeSubrange(marker.range)
        }
        return .heading(level: level, text: text.trimmingCharacters(in: .whitespaces), anchor: anchor)
    }

    private static func numberedItem(_ line: String) -> String? {
        guard let match = line.wholeMatch(of: /\d+\.\s+(.*)/) else { return nil }
        return String(match.output.1).trimmingCharacters(in: .whitespaces)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.contains("-")
            && trimmed.wholeMatch(of: /\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?/) != nil
    }

    private static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|") { row.removeLast() }
        // An escaped pipe (`\|`) stays in the cell, without its backslash.
        var result: [String] = []
        var current = ""
        var previous: Character?
        for ch in row {
            if ch == "|" && previous != "\\" {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else if ch == "|" {
                current.removeLast()
                current.append(ch)
            } else {
                current.append(ch)
            }
            previous = ch
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }
}
