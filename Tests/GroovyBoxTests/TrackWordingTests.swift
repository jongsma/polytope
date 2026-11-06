import Testing
import Foundation
@testable import GroovyBox

/// Every user-visible word for a track says "track" (batch feedback 2,
/// ruling 22): no string literal or multi-line string in the app's Swift
/// sources says "lane", except the control name "mini step lane".
@Suite("Track wording")
struct TrackWordingTests {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The only allow-listed phrase.
    static let allowed = "mini step lane"

    /// One string literal: a quoted run where `\"` does not end it (plan review 8).
    static let literal = try! NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*""#)
    static let lane = try! NSRegularExpression(pattern: #"\blanes?\b"#, options: .caseInsensitive)

    /// True when `text`, with the allow-listed phrase removed, says "lane".
    static func saysLane(_ text: String) -> Bool {
        let cleaned = text.replacingOccurrences(of: allowed, with: "", options: .caseInsensitive)
        return lane.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) != nil
    }

    /// The user text of `source` that says "lane": (1-based line, text).
    /// User text is every line inside a `"""` block, and every `"..."`
    /// literal on a line that does not start (after whitespace) with `//`.
    static func scan(_ source: String) -> [(line: Int, text: String)] {
        var hits: [(line: Int, text: String)] = []
        var inBlock = false
        for (i, raw) in source.components(separatedBy: "\n").enumerated() {
            let fences = raw.components(separatedBy: "\"\"\"").count - 1
            if inBlock {
                if fences % 2 == 1 {
                    inBlock = false
                    continue
                }
                if saysLane(raw) { hits.append((i + 1, raw.trimmingCharacters(in: .whitespaces))) }
                continue
            }
            if fences % 2 == 1 {
                inBlock = true
                continue
            }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") { continue }
            let range = NSRange(raw.startIndex..., in: raw)
            for m in literal.matches(in: raw, range: range) {
                guard let r = Range(m.range, in: raw) else { continue }
                let text = String(raw[r])
                if saysLane(text) { hits.append((i + 1, text)) }
            }
        }
        return hits
    }

    @Test("the scanner sees multi-line strings and literals, not comments")
    func scannerSeesMultilineAndLiterals() {
        let sample = [
            "let a = \"\"\"",
            "    a lane of steps",
            "    \"\"\"",
            "let b = \"per-track lane colours\"",
            "    // lane",
            "let c = \"mini step lane\"",
            "let d = \"say \\\"lane\\\" here\"",
        ].joined(separator: "\n")
        #expect(Self.scan(sample).map(\.line) == [2, 4, 7])
    }

    @Test("no user text says lane for a track")
    func noUserTextSaysLaneForTrack() throws {
        let root = Self.repoRoot.appendingPathComponent("Sources/GroovyBox")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var report: [String] = []
        var scanned = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            scanned += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            let rel = url.path.replacingOccurrences(of: Self.repoRoot.path + "/", with: "")
            for h in Self.scan(text) { report.append("\(rel):\(h.line): \(h.text)") }
        }
        #expect(scanned > 100, "scanned \(scanned) files: the source root moved?")
        #expect(report.isEmpty, "\(report.sorted().joined(separator: "\n"))")
    }
}
