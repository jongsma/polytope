import Testing
import Foundation
@testable import GroovyBox

@Suite("Manual completeness")
struct ManualCompletenessTests {

    @Test func everyEngineHasPart1Section() {
        for engine in SynthEngines.all {
            let anchor = ManualAnchors.engine(engine)
            #expect(!ManualBook.sectionIsEmpty(anchor), "no text for \(anchor)")
            let part = ManualBook.locate(anchor).flatMap { ManualBook.page($0.pageID)?.part }
            #expect(part == .using, "\(anchor) is not in Part 1")
        }
    }

    private static let allModes: [RhythmMode] = [
        .manual,
        .euclidean(EuclideanGenerator(k: 3, n: 16)),
        .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 16)),
        .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 16, k2: 4, n2: 16)),
        .phase(PhaseGenerator(source: Array(repeating: false, count: 16), offset: 0)),
        .golomb(GolombGenerator(order: 5, totalSteps: 16)),
        .drunk(DrunkGenerator(density: 0.4, totalSteps: 16)),
        .fibonacci(FibonacciGenerator(totalSteps: 16)),
        .cellular(CellularGenerator(rule: 90, totalSteps: 16)),
    ]

    private func caseIndex(_ mode: RhythmMode) -> Int {
        switch mode {
        case .manual: 0
        case .euclidean: 1
        case .aksak: 2
        case .polyrhythm: 3
        case .phase: 4
        case .golomb: 5
        case .drunk: 6
        case .fibonacci: 7
        case .cellular: 8
        }
    }

    @Test func everyRhythmModeHasPart1Section() {
        #expect(Self.allModes.count == 9)
        #expect(Set(Self.allModes.map(caseIndex)) == Set(0..<9))
        for mode in Self.allModes {
            let anchor = ManualAnchors.rhythm(mode)
            #expect(!ManualBook.sectionIsEmpty(anchor), "no text for \(anchor)")
            let part = ManualBook.locate(anchor).flatMap { ManualBook.page($0.pageID)?.part }
            #expect(part == .using, "\(anchor) is not in Part 1")
        }
    }

    @Test func everyContextAnchorHasPart1Page() {
        for anchor in ManualAnchor.allCases {
            #expect(!ManualBook.sectionIsEmpty(anchor.rawValue), "no text for \(anchor.rawValue)")
            let part = ManualBook.locate(anchor.rawValue).flatMap { ManualBook.page($0.pageID)?.part }
            #expect(part == .using, "\(anchor.rawValue) is not in Part 1")
        }
    }

    /// Plan review 3: the Presets chapter covers the PRESETS menu.
    @Test func presetsChapterCoversBrowser() throws {
        let page = try #require(ManualBook.page("presets-sessions"))
        for phrase in ["PRESETS", "Save as Preset", "Artist", "Option+Cmd+S"] {
            #expect(page.plainText.contains(phrase), "missing \(phrase)")
        }
        let shortcuts = try #require(ManualBook.page("keyboard-shortcuts"))
        #expect(shortcuts.markdown.contains("| Option+Cmd+S | Save as Preset |"))
    }

    /// Live recording: the Export chapter and the Preferences page cover it.
    @Test func exportChapterCoversRecording() throws {
        let export = try #require(ManualBook.page("export"))
        for phrase in ["Record", "Cmd+R", "Recordings", "Show in Finder"] {
            #expect(export.plainText.contains(phrase), "export page missing \(phrase)")
        }
        let prefs = try #require(ManualBook.page("preferences"))
        for phrase in ["Recording", "Prefix", "Date format"] {
            #expect(prefs.plainText.contains(phrase), "preferences page missing \(phrase)")
        }
        let shortcuts = try #require(ManualBook.page("keyboard-shortcuts"))
        #expect(shortcuts.markdown.contains("| Cmd+R | Record or stop recording (not while typing) |"))
    }

    /// The mixer is a column on the grid rows, not a window of its own.
    @Test func mixerPageDescribesTheColumn() throws {
        let stale = ManualBook.pages
            .filter { $0.plainText.localizedCaseInsensitiveContains("mixer window") }
            .map(\.id)
        #expect(stale.isEmpty, "pages still naming a mixer window: \(stale)")
        let mixer = try #require(ManualBook.page("mixer"))
        #expect(mixer.plainText.contains("Cmd+Shift+M"))
        #expect(mixer.plainText.contains("Mixer"))
        #expect(mixer.plainText.contains("LEVEL") || mixer.plainText.contains("fader"))
        #expect(!mixer.plainText.contains("FLT"))
        #expect(!mixer.plainText.contains("MASTER strip"))
        let shortcuts = try #require(ManualBook.page("keyboard-shortcuts"))
        #expect(shortcuts.markdown.contains("| Cmd+Shift+M | Show or hide the mixer |"))
    }

    @Test func noPlaceholderLeft() {
        let hits = ManualBook.pages.filter { $0.markdown.contains(ManualBook.placeholder) }.map(\.id)
        #expect(hits.isEmpty, "placeholder left on: \(hits)")
    }

    @Test func part1HasNoDeveloperText() {
        let banned = [".swift", "SynthEngine", "PatternView", "Sources/"]
        let paramKey = /\b[a-z0-9]+_[a-z0-9_]+\b/
        var hits: [String] = []
        for page in ManualBook.pages where page.part == .using {
            for word in banned where page.plainText.contains(word) { hits.append("\(page.id): \(word)") }
            for match in page.plainText.matches(of: paramKey) { hits.append("\(page.id): \(match.output)") }
        }
        #expect(hits.isEmpty, "developer text in Part 1: \(hits)")
    }

    @Test func noHeadingKeepsAnchorMarker() {
        for page in ManualBook.pages {
            for case .heading(_, let text, _) in page.blocks {
                #expect(!text.contains("{#"), "\(page.id): \(text)")
            }
        }
    }

    @Test func engineAnchorPrefixIsNotSearchable() {
        #expect(ManualSearch.results(for: "engine-", in: ManualBook.pages).isEmpty)
    }

    // MARK: Part 2

    private func part(of anchor: String) -> ManualPart? {
        ManualBook.locate(anchor).flatMap { ManualBook.page($0.pageID)?.part }
    }

    private func rawText(_ blocks: [ManualBlock]) -> String {
        var lines: [String] = []
        for block in blocks {
            switch block {
            case .heading(_, let text, _): lines.append(text)
            case .paragraph(let text): lines.append(text)
            case .bullets(let items): lines.append(contentsOf: items)
            case .numbered(let items): lines.append(contentsOf: items)
            case .table(let header, let rows):
                lines.append(contentsOf: header)
                for row in rows { lines.append(contentsOf: row) }
            case .code(let text): lines.append(text)
            }
        }
        return lines.joined(separator: "\n")
    }

    private var effectDepthAnchors: [String] {
        ManualAnchors.depthChapters + ManualAnchors.filterDepth + ManualAnchors.delayDepth
            + ManualAnchors.reverbDepth + ManualAnchors.masterDepth
    }

    @Test func everyEngineHasPart2Section() {
        for engine in SynthEngines.all {
            let anchor = ManualAnchors.engineDepth(engine)
            #expect(!ManualBook.sectionIsEmpty(anchor), "no text for \(anchor)")
            #expect(part(of: anchor) == .inDepth, "\(anchor) is not in Part 2")
        }
    }

    @Test func everyRhythmModeHasPart2Section() {
        for mode in Self.allModes {
            let anchor = ManualAnchors.rhythmDepth(mode)
            #expect(!ManualBook.sectionIsEmpty(anchor), "no text for \(anchor)")
            #expect(part(of: anchor) == .inDepth, "\(anchor) is not in Part 2")
        }
    }

    @Test func everyEffectChapterHasPart2Section() {
        for anchor in effectDepthAnchors {
            #expect(!ManualBook.sectionIsEmpty(anchor), "no text for \(anchor)")
            #expect(part(of: anchor) == .inDepth, "\(anchor) is not in Part 2")
        }
    }

    @Test func part1LinksToPart2() {
        for engine in SynthEngines.all {
            let blocks = ManualBook.sectionBlocks(ManualAnchors.engine(engine)) ?? []
            #expect(ManualMarkdown.linkTargets(rawText(blocks)).contains(ManualAnchors.engineDepth(engine)),
                    "\(ManualAnchors.engine(engine)) has no link to Part 2")
        }
        for mode in Self.allModes {
            let blocks = ManualBook.sectionBlocks(ManualAnchors.rhythm(mode)) ?? []
            #expect(ManualMarkdown.linkTargets(rawText(blocks)).contains(ManualAnchors.rhythmDepth(mode)),
                    "\(ManualAnchors.rhythm(mode)) has no link to Part 2")
        }
        // FX's FILTER, DELAY and REVERB headings and Master bus's Signal flow
        // heading carry no anchors, so these four links are checked page-level.
        let fx = ManualMarkdown.linkTargets(ManualPage.fx.markdown)
        for target in ["depth-filters", "depth-delays", "depth-reverbs"] {
            #expect(fx.contains(target), "FX page has no link to \(target)")
        }
        #expect(ManualMarkdown.linkTargets(ManualPage.masterBus.markdown).contains("depth-master-bus"))
    }

    @Test func part2LinksBackToPart1() {
        for engine in SynthEngines.all {
            let blocks = ManualBook.sectionBlocks(ManualAnchors.engineDepth(engine)) ?? []
            #expect(ManualMarkdown.linkTargets(rawText(blocks)).contains(ManualAnchors.engine(engine)),
                    "\(ManualAnchors.engineDepth(engine)) has no link back")
        }
        for mode in Self.allModes {
            let blocks = ManualBook.sectionBlocks(ManualAnchors.rhythmDepth(mode)) ?? []
            #expect(ManualMarkdown.linkTargets(rawText(blocks)).contains(ManualAnchors.rhythm(mode)),
                    "\(ManualAnchors.rhythmDepth(mode)) has no link back")
        }
    }

    @Test func part2HasNoDeveloperText() {
        let banned = [".swift", ".cpp", "Sources/", "GroovyDSP", "SynthEngine", "PatternView", "gdsp"]
        let paramKey = /\b[a-z0-9]+_[a-z0-9_]+\b/
        var hits: [String] = []
        for page in ManualBook.pages where page.part == .inDepth {
            for word in banned where page.plainText.contains(word) { hits.append("\(page.id): \(word)") }
            for match in page.plainText.matches(of: paramKey) { hits.append("\(page.id): \(match.output)") }
        }
        #expect(hits.isEmpty, "developer text in Part 2: \(hits)")
    }

    @Test func part2StaysInSubset() {
        var hits: [String] = []
        for page in ManualBook.pages where page.part == .inDepth {
            var inFence = false
            for line in page.markdown.split(separator: "\n", omittingEmptySubsequences: false) {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); continue }
                if inFence { continue }
                let trimmed = line.drop(while: { $0 == " " })
                if trimmed.hasPrefix("####") || trimmed.hasPrefix(">") || trimmed.hasPrefix("* ")
                    || line.contains("$") {
                    hits.append("\(page.id): \(line)")
                }
                if line.firstMatch(of: /^\s+(- |\d+\. )/) != nil { hits.append("\(page.id): nested \(line)") }
            }
        }
        #expect(hits.isEmpty, "outside the Markdown subset: \(hits)")
    }

    @Test func noHiddenEngineMentioned() {
        for page in ManualBook.pages {
            let text = page.plainText.lowercased()
            for word in ["quindar", "capcom", "apollo"] {
                #expect(!text.contains(word), "\(page.id) mentions \(word)")
            }
        }
    }

    @Test func depthAnchorListsAreClean() {
        var seen = Set<String>()
        for anchor in effectDepthAnchors {
            #expect(seen.insert(anchor).inserted, "duplicate Part 2 anchor \(anchor)")
        }
        let pageIDs = Set(ManualBook.pages.map(\.id))
        let sections = ManualAnchors.filterDepth + ManualAnchors.delayDepth
            + ManualAnchors.reverbDepth + ManualAnchors.masterDepth
        for anchor in sections {
            #expect(!pageIDs.contains(anchor), "\(anchor) equals a page id")
        }
    }

    /// Done when 3: every Part 2 section is written, with at least one
    /// subheading and a minimum length (150 words for engines, 100 for the
    /// rest). A failure names the short section; do not lower the bound.
    @Test func part2SectionsAreWritten() {
        let engines = SynthEngines.all.map(ManualAnchors.engineDepth)
        let others = Self.allModes.map(ManualAnchors.rhythmDepth) + ManualAnchors.filterDepth
            + ManualAnchors.delayDepth + ManualAnchors.reverbDepth + ManualAnchors.masterDepth
        let checks = engines.map { ($0, 150) } + others.map { ($0, 100) }
        for (anchor, minimum) in checks {
            let blocks = ManualBook.sectionBlocks(anchor) ?? []
            let hasSubheading = blocks.contains {
                if case .heading(3, _, _) = $0 { return true }
                return false
            }
            #expect(hasSubheading, "\(anchor) has no ### subheading")
            let words = ManualMarkdown.plainText(blocks).split(whereSeparator: \.isWhitespace).count
            #expect(words >= minimum, "\(anchor) has \(words) words, needs \(minimum)")
        }
    }

    // MARK: - Rhythm examples

    /// A row as the Rhythm algorithms page prints it: `x` for a hit, `.`
    /// for a rest, separated by spaces.
    private static func row(_ pattern: [Bool]) -> String {
        pattern.map { $0 ? "x" : "." }.joined(separator: " ")
    }

    /// The step rows in the fenced blocks of some blocks, in order. A line
    /// may carry a label ending in a colon (`result:  x . x .`); the label
    /// is dropped. Lines that are not plain `x` / `.` rows (the bracketed
    /// Euclidean working) are skipped.
    private func stepRows(_ blocks: [ManualBlock]) -> [String] {
        var rows: [String] = []
        for case .code(let text) in blocks {
            for line in text.split(separator: "\n") {
                var s = String(line)
                if let colon = s.firstIndex(of: ":") { s = String(s[s.index(after: colon)...]) }
                s = s.trimmingCharacters(in: .whitespaces)
                if s.wholeMatch(of: /[x.]( [x.])*/) != nil { rows.append(s) }
            }
        }
        return rows
    }

    private func exampleRows(_ anchor: String) -> [String] {
        stepRows(ManualBook.sectionBlocks(anchor) ?? [])
    }

    /// The rows under an unanchored `##` heading of the Rhythm algorithms page.
    private func exampleRows(heading: String) -> [String] {
        let blocks = ManualBook.page("depth-rhythm")?.blocks ?? []
        guard let start = blocks.firstIndex(of: .heading(level: 2, text: heading, anchor: nil)) else { return [] }
        var section: [ManualBlock] = []
        for block in blocks[(start + 1)...] {
            if case .heading(let l, _, _) = block, l <= 2 { break }
            section.append(block)
        }
        return stepRows(section)
    }

    /// The settings each example on the Rhythm algorithms page names, and
    /// the rows the app gives at those settings, in the page's order.
    /// Drunk Drummer takes no seed, so it is checked separately.
    @MainActor private static var rhythmExamples: [(where: String, rows: [String], actual: [String])] {
        let page = ManualCompletenessTests()
        let tresillo = EuclideanGenerator(k: 3, n: 8).generate()
        let phase = PhaseGenerator(source: tresillo, offset: 2).generateMultiStem()
        let poly = PolyrhythmGenerator(k1: 3, n1: 12, k2: 4, n2: 12).generateMultiStem()
        let rotated = PatternView().rotatedWithin(tresillo, length: 8, by: 2)
        // Cellular prints every generation; the generator gives the last.
        let cellular = page.exampleRows("depth-rhythm-cellular")
        return [
            ("depth-rhythm-manual", [row(StepFill.offbeat.pattern(count: 16))],
             page.exampleRows("depth-rhythm-manual")),
            ("depth-rhythm-euclidean", [row(tresillo)], page.exampleRows("depth-rhythm-euclidean")),
            ("depth-rhythm-aksak", [row(AksakGenerator(groups: [3, 2, 2], totalSteps: 7).generate())],
             page.exampleRows("depth-rhythm-aksak")),
            ("depth-rhythm-polyrhythm", [row(poly.stemA), row(poly.stemB), row(poly.combined)],
             page.exampleRows("depth-rhythm-polyrhythm")),
            ("depth-rhythm-phase", [row(phase.stemA), row(phase.stemB), row(phase.combined)],
             page.exampleRows("depth-rhythm-phase")),
            ("depth-rhythm-golomb", [row(GolombGenerator(order: 5, totalSteps: 16).generate())],
             page.exampleRows("depth-rhythm-golomb")),
            ("depth-rhythm-fibonacci", [row(FibonacciGenerator(begin: 0, end: 55, wrap: false, totalSteps: 16).generate()),
                                        row(FibonacciGenerator(begin: 0, end: 55, wrap: true, totalSteps: 16).generate())],
             page.exampleRows("depth-rhythm-fibonacci")),
            ("depth-rhythm-cellular (last generation of 9)",
             [row(CellularGenerator(rule: 30, totalSteps: 16).generate())],
             cellular.count == 9 ? Array(cellular.suffix(1)) : cellular),
            ("Rotation", [row(rotated)], page.exampleRows(heading: "Rotation")),
        ]
    }

    @Test @MainActor func rhythmExamplesMatchGenerators() {
        for example in Self.rhythmExamples {
            #expect(example.actual == example.rows, "\(example.where): page rows \(example.actual), app gives \(example.rows)")
        }
        // Drunk Drummer, DENSITY 0.5 over 16 steps: no seed, so the page
        // marks its row as one possible result; check its length and that
        // its hit count is the generator's expected count.
        let drunk = exampleRows("depth-rhythm-drunk").map { $0.split(separator: " ") }
        #expect(drunk.contains { $0.count == 16 && $0.filter { $0 == "x" }.count == 8 },
                "depth-rhythm-drunk has no 16-step row with 8 hits")
        let runs = 2000
        let hits = (0..<runs).reduce(0) { sum, _ in
            sum + DrunkGenerator(density: 0.5, totalSteps: 16).generate().filter { $0 }.count
        }
        #expect(abs(Double(hits) / Double(runs) - 8) < 0.3)
    }

    @Test func masterStagesInSignalOrder() {
        let blocks = ManualBook.page("depth-master-bus")?.blocks ?? []
        var anchors: [String] = []
        for case .heading(_, _, let a?) in blocks where ManualAnchors.masterDepth.contains(a) {
            anchors.append(a)
        }
        #expect(anchors == ManualAnchors.masterDepth)
    }
}
