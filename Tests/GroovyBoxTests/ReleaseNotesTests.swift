import Foundation
import Testing
@testable import GroovyBox

@Suite("Release notes")
struct ReleaseNotesTests {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func capture(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }

    private static func allItems(_ entry: ReleaseNoteEntry) -> [String] {
        entry.new + entry.changed + entry.knownIssues + entry.comingNext
    }

    @Test func entriesAreNewestFirstAndUnique() {
        let all = ReleaseNotes.all
        #expect(!all.isEmpty)
        for (newer, older) in zip(all, all.dropFirst()) {
            #expect(newer.build > older.build)
        }
    }

    @Test func everyEntryHasContent() {
        for entry in ReleaseNotes.all {
            #expect(!(entry.new + entry.changed).isEmpty)
            for item in Self.allItems(entry) {
                #expect(!item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            #expect(entry.date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil)
        }
        for (newer, older) in zip(ReleaseNotes.all, ReleaseNotes.all.dropFirst()) {
            #expect(newer.date >= older.date)
        }
    }

    private static func projectYml() throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent("project.yml"), encoding: .utf8)
    }

    @Test func projectBuildHasEntry() throws {
        let yml = try Self.projectYml()
        let version = Self.capture(#"MARKETING_VERSION: "([^"]+)""#, in: yml).first
        let build = Self.capture(#"CURRENT_PROJECT_VERSION: "([^"]+)""#, in: yml).first
        let id = try #require(BuildID.parse(version: version, build: build))
        #expect(ReleaseNotes.all.first?.build == id)
    }

    @Test func xcodeprojMatchesProjectYml() throws {
        let yml = try Self.projectYml()
        let version = try #require(Self.capture(#"MARKETING_VERSION: "([^"]+)""#, in: yml).first)
        let build = try #require(Self.capture(#"CURRENT_PROJECT_VERSION: "([^"]+)""#, in: yml).first)
        let pbx = try String(contentsOf: Self.repoRoot.appendingPathComponent("GroovyBox.xcodeproj/project.pbxproj"),
                             encoding: .utf8)
        let builds = Self.capture(#"CURRENT_PROJECT_VERSION = ([^;]+);"#, in: pbx)
        let versions = Self.capture(#"MARKETING_VERSION = ([^;]+);"#, in: pbx)
        #expect(!builds.isEmpty && !versions.isEmpty)
        #expect(builds.allSatisfy { $0 == build })
        #expect(versions.allSatisfy { $0 == version })
    }

    @Test func notesAreUserFacing() {
        // "C++" is allowed: the user wants testers told the engines run in C++ (2026-11-06).
        let banned = ["GroovyBox", "GroovyDSP", "seedTap", "feat/", "fix/", "TODO", "Claude", "callback"]
        for entry in ReleaseNotes.all {
            for item in Self.allItems(entry) {
                #expect(!item.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F })
                for word in banned { #expect(!item.contains(word)) }
            }
        }
    }
}
