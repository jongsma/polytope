import Testing
import Foundation

/// Compares two `GROOVY_FIXTURE_DUMP` directories (post-migration clean-up
/// A review): the full-render difference a re-record's `movedDB` cannot
/// show, since `movedDB` is measured on the captured points only. Dump with
/// the old code, change the code, dump again, then:
///
///     GROOVY_FIXTURE_COMPARE=<dirA>:<dirB> swift test --filter FixtureCompareTests/compareDumps
///
/// It prints one line per key (the peak difference over every series of
/// the whole render, in dB re 1.0) and the keys only one side has, then per
/// family the key count, the largest difference and every key above -60 dB
/// (the hand-check list). A report tool: it passes whatever the
/// differences, and fails only on unreadable input.
enum FixtureCompare {
    /// Keys above this go on the hand-check list.
    static let handCheckDB: Double = -60

    struct KeyDiff: Equatable {
        var family: String
        var key: String
        /// Peak difference over every series in dB: -inf when bit
        /// identical, +inf when the series layout or a length differs.
        var db: Double
        /// Why the comparison is partial ("made differently", layout).
        var note: String?
    }

    struct FamilySummary: Equatable {
        var family: String
        var count: Int
        var maxDB: Double
        var aboveHandCheck: [String]
    }

    struct Report {
        var keys: [KeyDiff]
        /// `family/key` dumped in A only.
        var onlyInA: [String]
        /// `family/key` dumped in B only.
        var onlyInB: [String]

        var families: [FamilySummary] {
            Dictionary(grouping: keys, by: \.family).keys.sorted().map { family in
                let ks = keys.filter { $0.family == family }
                return FamilySummary(family: family, count: ks.count,
                                     maxDB: ks.map(\.db).max() ?? -.infinity,
                                     aboveHandCheck: ks.filter { $0.db > FixtureCompare.handCheckDB }.map(\.key))
            }
        }
    }

    enum CompareError: Error, CustomStringConvertible {
        case unreadable(String)
        var description: String {
            switch self {
            case .unreadable(let m): return m
            }
        }
    }

    /// The dump's `<key>.json`: only what the comparer needs.
    struct DumpHeader: Decodable {
        var made: FixtureMade
        var series: [String]
        var frames: [Int]
    }

    /// One dumped render: its header and every series, split by `frames`.
    struct Dumped {
        var header: DumpHeader
        var series: [[Float]]
    }

    /// Every `family/key` of a dump directory, mapped to its `.json`. The
    /// first path component is the family; the rest, without the
    /// extension, is the key (keys may hold `/`).
    static func index(_ dir: URL) throws -> [String: URL] {
        let root = dir.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw CompareError.unreadable("\(dir.path): not a directory")
        }
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            throw CompareError.unreadable("\(dir.path): cannot list")
        }
        var out: [String: URL] = [:]
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for case let url as URL in walk where url.pathExtension == "json" {
            let full = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard full.hasPrefix(prefix) else { continue }
            let rel = String(full.dropFirst(prefix.count).dropLast(".json".count))
            guard rel.contains("/") else { continue }
            out[rel] = url
        }
        return out
    }

    static func read(_ json: URL) throws -> Dumped {
        let header: DumpHeader
        do {
            header = try FixtureIO.decoder().decode(DumpHeader.self, from: Data(contentsOf: json))
        } catch {
            throw CompareError.unreadable("\(json.path): \(error)")
        }
        guard header.series.count == header.frames.count else {
            throw CompareError.unreadable("\(json.path): \(header.series.count) series, \(header.frames.count) lengths")
        }
        let f32 = json.deletingPathExtension().appendingPathExtension("f32")
        let bytes: Data
        do { bytes = try Data(contentsOf: f32) } catch {
            throw CompareError.unreadable("\(f32.path): \(error)")
        }
        let total = header.frames.reduce(0, +)
        guard bytes.count == 4 * total else {
            throw CompareError.unreadable("\(f32.path): \(bytes.count) bytes, the header gives \(4 * total)")
        }
        let all: [Float] = bytes.withUnsafeBytes { buf in
            (0..<total).map {
                Float(bitPattern: UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)))
            }
        }
        var series: [[Float]] = []
        var at = 0
        for n in header.frames {
            series.append(Array(all[at..<(at + n)]))
            at += n
        }
        return Dumped(header: header, series: series)
    }

    /// The difference of one key: the largest `FixtureIO.peakDiffDB` over
    /// its series (NaN-aware), +inf when the series names or a length
    /// differ.
    static func diff(family: String, key: String, _ a: Dumped, _ b: Dumped) -> KeyDiff {
        var notes: [String] = []
        if a.header.made != b.header.made { notes.append("made differently") }
        guard a.header.series == b.header.series else {
            notes.append("series \(a.header.series) -> \(b.header.series)")
            return KeyDiff(family: family, key: key, db: .infinity, note: notes.joined(separator: "; "))
        }
        var worst = -Double.infinity
        for (x, y) in zip(a.series, b.series) { worst = max(worst, FixtureIO.peakDiffDB(x, y)) }
        if a.header.frames != b.header.frames { notes.append("frames \(a.header.frames) -> \(b.header.frames)") }
        return KeyDiff(family: family, key: key, db: worst, note: notes.isEmpty ? nil : notes.joined(separator: "; "))
    }

    static func compare(_ a: URL, _ b: URL) throws -> Report {
        let ia = try index(a), ib = try index(b)
        var keys: [KeyDiff] = []
        for id in ia.keys.sorted() {
            guard let jb = ib[id], let ja = ia[id] else { continue }
            let slash = id.firstIndex(of: "/")!
            let family = String(id[..<slash]), key = String(id[id.index(after: slash)...])
            keys.append(diff(family: family, key: key, try read(ja), try read(jb)))
        }
        return Report(keys: keys,
                      onlyInA: ia.keys.filter { ib[$0] == nil }.sorted(),
                      onlyInB: ib.keys.filter { ia[$0] == nil }.sorted())
    }

    static func lines(_ r: Report) -> [String] {
        var out: [String] = []
        for k in r.keys {
            out.append("FIXTURE COMPARE \(k.family)/\(k.key): \(FixtureIO.format(k.db)) dB"
                       + (k.note.map { " (\($0))" } ?? ""))
        }
        for id in r.onlyInA { out.append("FIXTURE COMPARE \(id): only in A (missing in B)") }
        for id in r.onlyInB { out.append("FIXTURE COMPARE \(id): only in B (extra)") }
        for f in r.families {
            let above = f.aboveHandCheck.isEmpty ? "none" : f.aboveHandCheck.joined(separator: ", ")
            out.append("FIXTURE COMPARE FAMILY \(f.family): \(f.count) keys, max \(FixtureIO.format(f.maxDB)) dB, "
                       + "\(f.aboveHandCheck.count) above \(Int(handCheckDB)) dB: \(above)")
        }
        let above = r.keys.filter { $0.db > handCheckDB }.count
        out.append("FIXTURE COMPARE TOTAL: \(r.keys.count) keys compared, \(r.onlyInA.count) only in A, "
                   + "\(r.onlyInB.count) only in B, \(above) above \(Int(handCheckDB)) dB")
        return out
    }

    /// The raw `GROOVY_FIXTURE_COMPARE`, nil when unset.
    static var requested: String? {
        guard let v = ProcessInfo.processInfo.environment["GROOVY_FIXTURE_COMPARE"], !v.isEmpty else { return nil }
        return v
    }

    /// `<dirA>:<dirB>` split in two, nil when it is not two non-empty paths.
    static func directories(_ v: String) -> (a: URL, b: URL)? {
        let parts = v.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (URL(fileURLWithPath: parts[0]), URL(fileURLWithPath: parts[1]))
    }
}

@Suite("Fixture dump compare")
struct FixtureCompareTests {
    @Test("compare two GROOVY_FIXTURE_DUMP directories (GROOVY_FIXTURE_COMPARE=<dirA>:<dirB>)",
          .enabled(if: FixtureCompare.requested != nil))
    func compareDumps() throws {
        let raw = try #require(FixtureCompare.requested)
        let dirs = try #require(FixtureCompare.directories(raw),
                                "GROOVY_FIXTURE_COMPARE must be <dirA>:<dirB>, got \(raw)")
        let report = try FixtureCompare.compare(dirs.a, dirs.b)
        print("FIXTURE COMPARE A: \(dirs.a.path)")
        print("FIXTURE COMPARE B: \(dirs.b.path)")
        for line in FixtureCompare.lines(report) { print(line) }
    }

    /// Two tiny dumps written through the real dump path
    /// (`Fixture.evaluate` with a dump directory).
    @Test("the comparer reports per key, per family, missing and extra keys")
    func comparerReports() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovy-fixture-compare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer {
            FixtureIO.forget(directory: tmp)
            try? FileManager.default.removeItem(at: tmp)
        }
        let a = tmp.appendingPathComponent("a"), b = tmp.appendingPathComponent("b")
        let n = 300
        let base = (0..<n).map { Float(sin(Double($0) * 0.05)) * 0.5 }
        let other = (0..<n).map { Float(cos(Double($0) * 0.07)) * 0.5 }
        func made(_ frames: Int) -> FixtureMade {
            FixtureMade(unit: "compare", type: nil, sampleRate: 44100, frames: frames, blocks: 1, settings: [:],
                        notes: "", events: [], scheduleHash: "s", inputHash: "i")
        }
        func dump(_ dir: URL, _ family: String, _ key: String, _ l: [Float], _ r: [Float]) {
            // The store itself points at the empty temp directory, so the
            // check half of `evaluate` only reports a missing family.
            _ = FixtureIO.withDirectory(tmp) {
                Fixture.$recordingOverride.withValue(false) {
                    Fixture.$auditOverride.withValue(tmp.appendingPathComponent("audit.txt")) {
                        Fixture.$dumpOverride.withValue(dir) {
                            Fixture.evaluate(family, key, l: l, r: r, made: made(l.count))
                        }
                    }
                }
            }
        }
        var moved = other
        moved[123] += 0.01  // -40 dB at one frame
        var tiny = other
        tiny[7] += 1e-4     // -80 dB
        // A: f1 same / moved / tiny / gone; f2 longer.
        dump(a, "f1", "t/same", base, other)
        dump(a, "f1", "t/moved", base, other)
        dump(a, "f1", "t/tiny", base, other)
        dump(a, "f1", "t/gone", base, base)
        dump(a, "f2", "x/len", base, base)
        dump(b, "f1", "t/same", base, other)
        dump(b, "f1", "t/moved", base, moved)
        dump(b, "f1", "t/tiny", base, tiny)
        dump(b, "f1", "t/new one", base, base)
        dump(b, "f2", "x/len", Array(base.prefix(200)), Array(base.prefix(200)))

        let r = try FixtureCompare.compare(a, b)
        let db = Dictionary(uniqueKeysWithValues: r.keys.map { ("\($0.family)/\($0.key)", $0.db) })
        #expect(db.count == 4)
        #expect(db["f1/t/same"] == -.infinity)
        #expect(abs((db["f1/t/moved"] ?? 0) + 40) < 0.01)
        #expect(abs((db["f1/t/tiny"] ?? 0) + 80) < 0.1)
        #expect(db["f2/x/len"] == .infinity, "a length change is +inf")
        #expect(r.keys.first { $0.key == "x/len" }?.note?.contains("made differently") == true)
        #expect(r.onlyInA == ["f1/t/gone"])
        #expect(r.onlyInB == ["f1/t/new_one"], "keys are sanitised by the dump")
        let f1 = try #require(r.families.first { $0.family == "f1" })
        #expect(f1.count == 3)
        #expect(abs(f1.maxDB + 40) < 0.01)
        #expect(f1.aboveHandCheck == ["t/moved"])
        let f2 = try #require(r.families.first { $0.family == "f2" })
        #expect(f2.aboveHandCheck == ["x/len"])
        let text = FixtureCompare.lines(r)
        #expect(text.contains("FIXTURE COMPARE f1/t/same: -inf dB"))
        #expect(text.contains("FIXTURE COMPARE f1/t/gone: only in A (missing in B)"))
        #expect(text.contains("FIXTURE COMPARE f1/t/new_one: only in B (extra)"))
        #expect(text.contains("FIXTURE COMPARE FAMILY f1: 3 keys, max -40.00 dB, 1 above -60 dB: t/moved"))
        #expect(text.last == "FIXTURE COMPARE TOTAL: 4 keys compared, 1 only in A, 1 only in B, 2 above -60 dB")

        // Unreadable input fails: a truncated payload, and a missing directory.
        let f32 = b.appendingPathComponent("f1/t/same.f32")
        try Data(try Data(contentsOf: f32).prefix(10)).write(to: f32)
        #expect(throws: FixtureCompare.CompareError.self) { try FixtureCompare.compare(a, b) }
        #expect(throws: FixtureCompare.CompareError.self) {
            try FixtureCompare.compare(a, tmp.appendingPathComponent("nowhere"))
        }
    }
}
