import Foundation
import Testing

/// The Swift Testing glue over `FixtureIO` (post-migration clean-up A).
/// Copied byte for byte to `Tests/GroovyBoxBench/Fixture.swift`
/// (FixtureTests.benchCopiesAreIdentical).
enum Fixture {
    /// Store tests only: drive `evaluate` in record mode, and point the dump
    /// and the audit at a temporary place, without the environment.
    @TaskLocal static var recordingOverride: Bool?
    @TaskLocal static var dumpOverride: URL?
    @TaskLocal static var auditOverride: URL?
    /// Store tests only: the record reason, without GROOVY_FIXTURE_REASON.
    @TaskLocal static var reasonOverride: String?

    static var recording: Bool { recordingOverride ?? FixtureIO.recording }

    static var dumpDirectory: URL? {
        if let d = dumpOverride { return d }
        guard let p = ProcessInfo.processInfo.environment["GROOVY_FIXTURE_DUMP"], !p.isEmpty else { return nil }
        return URL(fileURLWithPath: p)
    }

    static var auditFile: URL? {
        if let a = auditOverride { return a }
        guard let p = ProcessInfo.processInfo.environment["GROOVY_FIXTURE_AUDIT"], !p.isEmpty else { return nil }
        return URL(fileURLWithPath: p)
    }

    /// Normal mode: check, `Issue.record` on failure (the message names the
    /// re-record command). Record mode (ruling 5): the fixtures are frozen,
    /// so a record needs GROOVY_FIXTURE_REASON (ruling 30); refuses a silent
    /// or pass-through render without `allow` (ruling 28). Also appends to
    /// the audit file (ruling 29) and writes the dump (ruling 25) when set.
    static func expect(_ family: String, _ key: String, l: [Float], r: [Float], made: FixtureMade,
                       capture: FixtureCapture = .standard,
                       extra: [(name: String, samples: [Float])] = [],
                       hashOnly: [(name: String, samples: [Float])] = [],
                       input: (l: [Float], r: [Float])? = nil, allow: FixtureAllow? = nil,
                       sourceLocation: SourceLocation = #_sourceLocation) {
        for problem in evaluate(family, key, l: l, r: r, made: made, capture: capture, extra: extra,
                                hashOnly: hashOnly, input: input, allow: allow) {
            Issue.record(Comment(rawValue: problem), sourceLocation: sourceLocation)
        }
    }

    /// `expect` without the issues: the problems it would record.
    static func evaluate(_ family: String, _ rawKey: String, l: [Float], r: [Float], made: FixtureMade,
                         capture: FixtureCapture = .standard,
                         extra: [(name: String, samples: [Float])] = [],
                         hashOnly: [(name: String, samples: [Float])] = [],
                         input: (l: [Float], r: [Float])? = nil, allow: FixtureAllow? = nil) -> [String] {
        let key = FixtureIO.sanitise(rawKey)
        let series = FixtureIO.channels(l: l, r: r) + extra
        var problems: [String] = []
        if let audit = auditFile { FixtureIO.audit(to: audit, family: family, key: key) }
        if let dir = dumpDirectory {
            do { try FixtureIO.dump(to: dir, family: family, key: key, series: series + hashOnly, made: made) } catch {
                problems.append("dump of \(family)/\(key) failed: \(error)")
            }
        }
        if recording {
            do {
                try FixtureIO.record(family: family, key: key, series: series, hashOnly: hashOnly, made: made,
                                     capture: capture,
                                     swiftPeakDiffDB: nil, reason: reasonOverride ?? FixtureIO.reason, allowed: allow,
                                     input: input.map { FixtureIO.channels(l: $0.l, r: $0.r) },
                                     audioCount: FixtureIO.channels(l: l, r: r).count)
            } catch {
                problems.append("\(error)")
            }
            return problems
        }
        let result = FixtureIO.check(family: family, key: key, series: series, hashOnly: hashOnly, made: made,
                                     capture: capture)
        if !result.passes { problems.append(result.message) }
        return problems
    }
}
