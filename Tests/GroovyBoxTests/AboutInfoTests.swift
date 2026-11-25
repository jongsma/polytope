import Foundation
import Testing
@testable import GroovyBox

@Suite("About")
struct AboutInfoTests {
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

    private static func projectYml() throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent("project.yml"), encoding: .utf8)
    }

    private static func note(_ version: [Int], _ build: Int, _ date: String) -> ReleaseNoteEntry {
        ReleaseNoteEntry(build: BuildID(version: version, build: build), date: date,
                         new: ["x"], changed: [], knownIssues: [])
    }

    private static let notes = [
        note([0, 9, 2], 8, "2026-11-25"),
        note([0, 9, 2], 7, "2026-11-23"),
    ]

    @Test("version, build and Beta come from the bundle; the date from the release notes")
    func versionBuildAndBeta() {
        let info = AboutInfo.make(infoDictionary: ["CFBundleShortVersionString": "0.9.2",
                                                   "CFBundleVersion": "8"],
                                  notes: Self.notes)
        #expect(info.versionLine == "Version 0.9.2 (8)")
        #expect(info.isBeta)
        #expect(info.releaseDate == "2026-11-25")

        let older = AboutInfo.make(infoDictionary: ["CFBundleShortVersionString": "0.9.2",
                                                    "CFBundleVersion": "7"],
                                   notes: Self.notes)
        #expect(older.releaseDate == "2026-11-23")

        let release = AboutInfo.make(infoDictionary: ["CFBundleShortVersionString": "1.0.0",
                                                      "CFBundleVersion": "1"],
                                     notes: Self.notes)
        #expect(!release.isBeta)
        #expect(release.versionLine == "Version 1.0.0 (1)")
    }

    @Test("no release date without a release-notes entry for the build")
    func releaseDateOmittedWithoutEntry() {
        let info = AboutInfo.make(infoDictionary: ["CFBundleShortVersionString": "0.9.2",
                                                   "CFBundleVersion": "9"],
                                  notes: Self.notes)
        #expect(info.releaseDate == nil)
        #expect(info.versionLine == "Version 0.9.2 (9)")
    }

    @Test("an unbundled run falls back to the newest release-notes build")
    func missingInfoFallsBackToNewestNote() {
        let info = AboutInfo.make(infoDictionary: nil, notes: ReleaseNotes.all)
        #expect(info.build == ReleaseNotes.all.first?.build)
        #expect(info.releaseDate == ReleaseNotes.all.first?.date)
        #expect(info.copyright == AboutInfo.copyrightFallback)

        let empty = AboutInfo.make(infoDictionary: nil, notes: [])
        #expect(empty.versionLine == nil)
        #expect(empty.releaseDate == nil)
        #expect(!empty.isBeta)
    }

    @Test("the copyright equals the bundle's NSHumanReadableCopyright")
    func copyrightMatchesBundleString() throws {
        let yml = try Self.projectYml()
        let bundle = try #require(Self.capture(#"INFOPLIST_KEY_NSHumanReadableCopyright: "([^"]+)""#,
                                               in: yml).first)
        #expect(AboutInfo.copyrightFallback == bundle)
        let info = AboutInfo.make(infoDictionary: ["NSHumanReadableCopyright": "X"], notes: [])
        #expect(info.copyright == "X")
    }

    @Test("the origin and feedback lines")
    func fixedLines() {
        #expect(AboutInfo.copyrightFallback
                == "Copyright (c) 2026 Klaas-Jan Jongsma and Tonie van der Loon. All rights reserved.")
        #expect(AboutInfo.originLine == "Polytope began as a port of Groovy Box by ToneFreak Digital.")
        #expect(AboutInfo.feedbackLine == "Send feedback through TestFlight.")
    }

    @Test("the NOTICE text loads from the bundle and equals the repository's NOTICE")
    func noticeLoadsFromBundle() throws {
        let text = try #require(Acknowledgements.noticeText())
        let root = try String(contentsOf: Self.repoRoot.appendingPathComponent("NOTICE"), encoding: .utf8)
        #expect(text == root)
        let copy = try String(contentsOf: Self.repoRoot.appendingPathComponent("Sources/GroovyBox/Resources/NOTICE"),
                              encoding: .utf8)
        #expect(copy == root)
    }

    @Test("swift run bundles a copy of the app icon, equal to the asset catalog's")
    func bundledAppIconMatchesCatalog() throws {
        let image = try #require(AppIcon.bundledImage())
        #expect(image.size.width > 0)
        let copy = try Data(contentsOf: Self.repoRoot.appendingPathComponent("Sources/GroovyBox/Resources/AppIcon.png"))
        let catalog = try Data(contentsOf: Self.repoRoot.appendingPathComponent("Assets.xcassets/AppIcon.appiconset/icon_512x512.png"))
        #expect(copy == catalog)
    }

    @Test("the Xcode project bundles NOTICE as a resource")
    func xcodeProjectBundlesNotice() throws {
        let pbx = try String(contentsOf: Self.repoRoot.appendingPathComponent("GroovyBox.xcodeproj/project.pbxproj"),
                             encoding: .utf8)
        #expect(pbx.contains("NOTICE in Resources"))
        let yml = try Self.projectYml()
        #expect(yml.range(of: #"- path: NOTICE\s+buildPhase: resources"#, options: .regularExpression) != nil)
    }
}
