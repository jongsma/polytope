import Testing
import Foundation

/// Manifest keys no test asks for (post-migration clean-up A, ruling 29).
/// Run in two steps: `GROOVY_FIXTURE_AUDIT=<file> swift test` lists every
/// key the suite touched, then `GROOVY_FIXTURE_AUDIT_CHECK=<file> swift test
/// --filter FixtureOrphan` fails on every key of a debug family (not
/// `release-*`) missing from that list. Skipped without the variable.
@Suite("Fixture orphans")
struct FixtureOrphanTests {
    static let auditFile = ProcessInfo.processInfo.environment["GROOVY_FIXTURE_AUDIT_CHECK"]

    @Test("every manifest key is asked for by a test", .enabled(if: auditFile != nil))
    func noOrphans() throws {
        let file = try #require(Self.auditFile)
        let touched = Set(try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map(String.init))
        var orphans: [String] = []
        for family in FixtureIO.families() where !family.hasPrefix("release-") {
            for e in FixtureIO.manifest(family: family)?.entries ?? [] where !touched.contains("\(family)/\(e.key)") {
                orphans.append("\(family)/\(e.key)")
            }
        }
        #expect(orphans.isEmpty, "\(orphans.count) orphan fixtures: \(orphans.prefix(20))")
    }
}
