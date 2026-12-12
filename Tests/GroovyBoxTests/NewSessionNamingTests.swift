import Testing
import AppKit
import SwiftUI
@testable import GroovyBox

/// File > New Session (Cmd+N) resets the whole session, so no user-facing
/// text calls it New Pattern any more (spec 2026-12-12 New Session rename).
/// Shipped release notes are history and keep the old name.
@Suite("New Session naming")
@MainActor
struct NewSessionNamingTests {
    private static var sourcesRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/GroovyBox")
    }

    @Test("the File menu shows New Session with Cmd+N")
    func fileMenuTitleAndShortcut() {
        #expect(FileCommands.newSessionTitle == "New Session")
        #expect(FileCommands.newSessionShortcut.key == KeyEquivalent("n"))
        #expect(FileCommands.newSessionShortcut.modifiers == .command)
    }

    @Test("the confirmation names a session")
    func alertNamesSession() {
        let alert = NewSessionAlert.make(presetName: nil)
        #expect(alert.messageText == "Start a new session?")
        #expect(alert.buttons.map(\.title) == ["Cancel", "New Session"])
    }

    /// Every non-comment line of `source` that says "New Pattern": string
    /// literals and `"""` blocks (the manual) are user text; comments are not.
    /// Case-sensitive: "New Pattern", "NEW PATTERN" or sentence-initial
    /// "New pattern". Lowercase "a new pattern" also means other things (a
    /// song row's next pattern, WRAP's new rhythms).
    static let oldNames = ["New Pattern", "NEW PATTERN", "New pattern"]
    static func hits(in source: String) -> [Int] {
        source.components(separatedBy: "\n").enumerated().compactMap { index, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//") else { return nil }
            return Self.oldNames.contains { line.contains($0) } ? index + 1 : nil
        }
    }

    @Test("the scan finds the old name in user text and skips comments")
    func scanSelfCheck() {
        #expect(Self.hits(in: "Button(\"New Pattern\")\n/// New Pattern here\n**File > New Pattern**\na new pattern for the row\nNEW PATTERN\nNew pattern starts here") == [1, 3, 5, 6])
    }

    @Test("no user-facing text outside the release notes says New Pattern")
    func noUserTextSaysNewPattern() throws {
        let root = Self.sourcesRoot
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var found: [String] = []
        var scanned = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            guard url.lastPathComponent != "ReleaseNotes.swift" else { continue }
            scanned += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            for line in Self.hits(in: text) {
                found.append("\(url.path.replacingOccurrences(of: root.path + "/", with: "")):\(line)")
            }
        }
        #expect(scanned > 100, "the scan reads the app sources")
        #expect(found.isEmpty, "says New Pattern: \(found.joined(separator: ", "))")
    }
}
