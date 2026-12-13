import Foundation

// Stored C++ renders (post-migration clean-up A, plan
// docs/plans/2026-12-12-post-migration-cleanup-a-plan.md, rulings 1-6,
// 17-19, 23-30). Format, store, comparison and record. Testing-free: this
// file is copied byte for byte to Tests/GroovyBoxBench/FixtureIO.swift
// (ruling 9, pinned by FixtureTests.benchCopiesAreIdentical), and the
// Swift Testing glue lives in Fixture.swift.
//
// A family is two files under Tests/GroovyBoxTests/Fixtures/:
// `<family>.json` (the manifest) and `<family>.f32` (raw little-endian
// Float32 bit patterns, NaN payloads kept). Each entry stores, per series,
// a captured subset (head, stride, event windows, per-block peaks) compared
// within -120 dB, and the full series' `exactHash`, which must match on the
// platform the entry was recorded on.

/// How much of a series is stored (ruling 2).
enum FixtureCapture: String, Codable, Sendable {
    case standard, small, long, whole
}

/// A case whose render is legitimately silent or equal to its input
/// (ruling 28), with a label naming why.
enum FixtureAllow: Codable, Equatable, Sendable {
    case silent(String)
    case equalsInput(String)
}

/// How a fixture was made (ruling 6). A compare whose `sampleRate`,
/// `frames`, `events`, `scheduleHash` or `inputHash` differs fails as
/// "made differently".
struct FixtureMade: Codable, Equatable, Sendable {
    var unit: String
    var type: Int?
    var sampleRate: Int
    var frames: Int
    var blocks: Int
    var settings: [String: Double]
    var notes: String
    var events: [Int]
    var scheduleHash: String
    var inputHash: String

    /// Ruling 35 (compact manifests): `settings` and `notes` describe the
    /// case for the dump and the reader of the test, but are not stored in
    /// the manifest; the schedule hash already pins them.
    enum CodingKeys: String, CodingKey {
        case unit, type, sampleRate, frames, blocks, events, scheduleHash, inputHash
    }

    init(unit: String, type: Int?, sampleRate: Int, frames: Int, blocks: Int, settings: [String: Double],
         notes: String, events: [Int], scheduleHash: String, inputHash: String) {
        self.unit = unit; self.type = type; self.sampleRate = sampleRate; self.frames = frames
        self.blocks = blocks; self.settings = settings; self.notes = notes; self.events = events
        self.scheduleHash = scheduleHash; self.inputHash = inputHash
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        unit = try c.decode(String.self, forKey: .unit)
        type = try c.decodeIfPresent(Int.self, forKey: .type)
        sampleRate = try c.decode(Int.self, forKey: .sampleRate)
        frames = try c.decode(Int.self, forKey: .frames)
        blocks = try c.decode(Int.self, forKey: .blocks)
        events = try c.decode([Int].self, forKey: .events)
        scheduleHash = try c.decode(String.self, forKey: .scheduleHash)
        inputHash = try c.decode(String.self, forKey: .inputHash)
        settings = [:]
        notes = ""
    }
}

/// The numbers of a capture policy as applied to one entry (`window`
/// after the event-budget shrink of ruling 26).
struct FixtureCapturePolicy: Codable, Equatable, Sendable {
    var policy: FixtureCapture
    var head: Int
    var stride: Int
    var window: Int
    var peak: Int
}

/// One stored series: its full length, the hash of every frame's bit
/// pattern, and where its captured points sit in the payload (in floats).
struct FixtureSeries: Codable, Equatable, Sendable {
    var name: String
    var frames: Int
    var exactHash: String
    var offset: Int
    var count: Int
    /// Ruling 37: a series kept only as its exact hash (no captured
    /// points), checked on the recording platform only.
    var hashOnly: Bool?
}

struct FixtureEntry: Codable, Equatable, Sendable {
    var key: String
    var made: FixtureMade
    var swiftPeakDiffDB: Double?
    var reason: String?
    var movedDB: Double?
    var allowed: FixtureAllow?
    /// `git rev-parse --short HEAD` at record time: the commit the record
    /// ran on, so a change recorded before it is committed names its parent.
    /// Kept when a re-record writes identical bits.
    var recordedFrom: String
    var recordedOn: String
    var capture: FixtureCapturePolicy
    var series: [FixtureSeries]
}

struct FixtureManifest: Codable, Equatable, Sendable {
    var format: Int
    var family: String
    var entries: [FixtureEntry]
}

struct FixtureResult: Sendable {
    var passes: Bool
    var peakDiffDB: Double
    var worstFrame: Int?
    var exactMatch: Bool?
    var message: String
}

enum FixtureError: Error, CustomStringConvertible {
    case refused(String)

    var description: String {
        switch self {
        case .refused(let m): return m
        }
    }
}

enum FixtureIO {
    static let formatVersion = 1
    /// The bar (ruling 3): -120 dB re 1.0.
    static let bar: Double = 1e-6

    // MARK: environment and overrides

    @TaskLocal static var directoryOverride: URL?
    @TaskLocal static var platformOverride: String?
    @TaskLocal static var revisionOverride: String?

    /// `Tests/GroovyBoxTests/Fixtures`, found from this file's path (ruling
    /// 4): the first ancestor named `Tests`, then `GroovyBoxTests/Fixtures`,
    /// so the Bench copy finds the same directory.
    static var directory: URL {
        if let d = directoryOverride { return d }
        return defaultDirectory
    }

    static let defaultDirectory: URL = {
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while url.lastPathComponent != "Tests" && url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
        }
        return url.appendingPathComponent("GroovyBoxTests").appendingPathComponent("Fixtures")
    }()

    static var recording: Bool { ProcessInfo.processInfo.environment["GROOVY_RECORD_FIXTURES"] == "1" }

    static var reason: String? {
        guard let r = ProcessInfo.processInfo.environment["GROOVY_FIXTURE_REASON"], !r.isEmpty else { return nil }
        return r
    }

    /// `macos-<arm64|x86_64>-<debug|release>`, `-onone` appended when
    /// GROOVY_ONONE=1 (ruling 23).
    static var platformTag: String { platformOverride ?? defaultPlatformTag }

    static let defaultPlatformTag: String = {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        #if DEBUG
        let config = "debug"
        #else
        let config = "release"
        #endif
        let onone = ProcessInfo.processInfo.environment["GROOVY_ONONE"] == "1" ? "-onone" : ""
        return "macos-\(arch)-\(config)\(onone)"
    }()

    static func withDirectory<R>(_ dir: URL, _ body: () throws -> R) rethrows -> R {
        try $directoryOverride.withValue(dir) { try body() }
    }

    static func withPlatform<R>(_ tag: String, _ body: () throws -> R) rethrows -> R {
        try $platformOverride.withValue(tag) { try body() }
    }

    static func withRevision<R>(_ rev: String, _ body: () throws -> R) rethrows -> R {
        try $revisionOverride.withValue(rev) { try body() }
    }

    /// `git rev-parse --short HEAD`, run once per process.
    static var revision: String { revisionOverride ?? defaultRevision }

    static let defaultRevision: String = {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["rev-parse", "--short", "HEAD"]
        p.currentDirectoryURL = defaultDirectory.deletingLastPathComponent()
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return "unknown" }
        p.waitUntilExit()
        let s = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "unknown" : s
    }()

    // MARK: hashes and differences

    /// FNV-1a 64 over the little-endian bit patterns of every sample, hex.
    static func fnv(_ x: [Float]) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for v in x {
            var b = v.bitPattern
            for _ in 0..<4 {
                h ^= UInt64(b & 0xff)
                h = h &* 0x0000_0100_0000_01b3
                b >>= 8
            }
        }
        return hex(h)
    }

    /// FNV-1a 64 over the UTF-8 bytes of a canonical schedule.
    static func scheduleHash(_ canonical: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in canonical.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01b3
        }
        return hex(h)
    }

    static func hex(_ h: UInt64) -> String {
        let s = String(h, radix: 16)
        return String(repeating: "0", count: 16 - s.count) + s
    }

    /// 0: both finite or the same class; 1: NaN; 2: +inf; 3: -inf.
    static func nonFiniteClass(_ x: Float) -> Int {
        if x.isNaN { return 1 }
        if x == .infinity { return 2 }
        if x == -.infinity { return 3 }
        return 0
    }

    /// |a - b| when both are finite; 0 when both are the same non-finite
    /// class; +inf otherwise (NaN against anything else, +inf against -inf).
    static func pointDiff(_ a: Float, _ b: Float) -> Double {
        if a.isFinite && b.isFinite { return abs(Double(a) - Double(b)) }
        return nonFiniteClass(a) == nonFiniteClass(b) ? 0 : .infinity
    }

    static func dB(_ peak: Double) -> Double {
        peak == 0 ? -.infinity : 20 * log10(peak)
    }

    /// Peak difference over the full series in dB re 1.0, NaN-aware
    /// (ruling 27): -inf when equal, +inf on a length or class mismatch.
    static func peakDiffDB(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count else { return .infinity }
        var peak: Double = 0
        for i in a.indices {
            let d = pointDiff(a[i], b[i])
            if d > peak { peak = d }
        }
        return dB(peak)
    }

    /// The stored series of a stereo render: one `m` when L and R are bit
    /// identical over the whole render, else `l` and `r`.
    static func channels(l: [Float], r: [Float]) -> [(name: String, samples: [Float])] {
        if l.count == r.count && zip(l, r).allSatisfy({ $0.bitPattern == $1.bitPattern }) {
            return [("m", l)]
        }
        return [("l", l), ("r", r)]
    }

    // MARK: capture layout

    /// The policy's numbers (ruling 2).
    static func policy(_ capture: FixtureCapture) -> FixtureCapturePolicy {
        switch capture {
        case .standard: return FixtureCapturePolicy(policy: .standard, head: 32, stride: 64, window: 8, peak: 2048)
        case .small: return FixtureCapturePolicy(policy: .small, head: 16, stride: 32, window: 8, peak: 2048)
        case .long: return FixtureCapturePolicy(policy: .long, head: 32, stride: 256, window: 8, peak: 4096)
        case .whole: return FixtureCapturePolicy(policy: .whole, head: 0, stride: 0, window: 0, peak: 0)
        }
    }

    /// True when a series of `frames` is stored whole.
    static func storedWhole(frames: Int, capture: FixtureCapturePolicy) -> Bool {
        capture.policy == .whole || frames <= 1024
    }

    /// The distinct events inside `0..<frames`, sorted.
    static func eventsInRange(_ events: [Int], frames: Int) -> [Int] {
        Array(Set(events.filter { $0 >= 0 && $0 < frames })).sorted()
    }

    /// The policy with its window shrunk for `events` (rulings 26 and 36):
    /// above the budget of 8 windows the window shrinks to
    /// `floor(8 W / count)`, never below 8 frames; every event is kept and
    /// a case is never refused for its event count.
    static func shrink(_ p: FixtureCapturePolicy, events: [Int], frames: Int) -> FixtureCapturePolicy {
        var p = p
        guard !storedWhole(frames: frames, capture: p) else { return p }
        let count = eventsInRange(events, frames: frames).count
        let budget = 8 * p.window
        if count * p.window > budget {
            p.window = max(8, budget / count)
        }
        return p
    }

    /// The captured frame indices of a series that is not stored whole:
    /// the head, the stride subsample, and a window at each event.
    static func capturedIndices(frames n: Int, events: [Int], capture p: FixtureCapturePolicy) -> [Int] {
        if storedWhole(frames: n, capture: p) { return Array(0..<n) }
        var set = Set(0..<min(p.head, n))
        if n > p.head && p.stride > 0 {
            let step = max(1, (n - p.head + p.stride - 1) / p.stride)
            var i = p.head
            while i < n {
                set.insert(i)
                i += step
            }
        }
        for e in eventsInRange(events, frames: n) {
            for i in e..<min(e + p.window, n) { set.insert(i) }
        }
        return set.sorted()
    }

    /// Peak |x| of every `p.peak` frames; NaN when the block holds a NaN.
    static func blockPeaks(_ x: [Float], capture p: FixtureCapturePolicy) -> [Float] {
        if storedWhole(frames: x.count, capture: p) { return [] }
        var out: [Float] = []
        out.reserveCapacity((x.count + p.peak - 1) / p.peak)
        var start = 0
        while start < x.count {
            var m: Float = 0
            for i in start..<min(start + p.peak, x.count) {
                if x[i].isNaN { m = .nan; break }
                let a = abs(x[i])
                if a > m { m = a }
            }
            out.append(m)
            start += p.peak
        }
        return out
    }

    /// The stored points of a series: the captured samples, then the block
    /// peaks.
    static func storedPoints(_ x: [Float], events: [Int], capture p: FixtureCapturePolicy) -> [Float] {
        let idx = capturedIndices(frames: x.count, events: events, capture: p)
        return idx.map { x[$0] } + blockPeaks(x, capture: p)
    }

    /// The first frame after the head that is not a captured point, or nil
    /// when the entry's series are stored whole.
    static func uncapturedFrame(family: String, key: String) -> Int? {
        guard let e = entry(family: family, key: key) else { return nil }
        let n = e.made.frames
        guard !storedWhole(frames: n, capture: e.capture) else { return nil }
        let captured = Set(capturedIndices(frames: n, events: e.made.events, capture: e.capture))
        for i in e.capture.head..<n where !captured.contains(i) { return i }
        return nil
    }

    // MARK: store

    /// One family in memory: its entries and each entry's payload.
    final class FamilyStore {
        var entries: [String: FixtureEntry] = [:]
        var payloads: [String: [Float]] = [:]
        var dirty = false
        /// A manifest whose payload is missing or short (review of Tasks
        /// 1-4), or that does not decode (review of Tasks 5-6): every check
        /// of the family fails with this.
        var problem: String?
        /// The manifest itself is unreadable: never written over.
        var broken = false
    }

    nonisolated(unsafe) static var stores: [String: FamilyStore] = [:]
    nonisolated(unsafe) static var missing: Set<String> = []
    /// The `storeKey|key` ids recorded this run. Read and written only
    /// under `lock`, and cleared only per directory (`forgetWritten`): the
    /// store tests run in parallel, so clearing the whole set let one test
    /// wipe another's key between its two records.
    nonisolated(unsafe) private(set) static var writtenThisRun: Set<String> = []
    nonisolated(unsafe) static var atexitRegistered = false
    static let lock = NSLock()

    static func storeKey(_ dir: URL, _ family: String) -> String { dir.path + "|" + family }

    static func manifestURL(_ dir: URL, _ family: String) -> URL { dir.appendingPathComponent(family + ".json") }
    static func payloadURL(_ dir: URL, _ family: String) -> URL { dir.appendingPathComponent(family + ".f32") }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf",
                                                                  nan: "nan")
        return d
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf",
                                                                nan: "nan")
        return e
    }

    /// Loads a family under the lock; nil when its manifest is absent.
    static func loadLocked(_ dir: URL, _ family: String) -> FamilyStore? {
        let k = storeKey(dir, family)
        if let s = stores[k] { return s }
        guard let data = try? Data(contentsOf: manifestURL(dir, family)) else { return nil }
        // A manifest that does not decode, or of another format, fails every
        // check of its family loudly instead of reading as absent (review of
        // Tasks 5-6); a record run refuses to overwrite it.
        let m: FixtureManifest
        do {
            m = try decoder().decode(FixtureManifest.self, from: data)
        } catch {
            let s = FamilyStore()
            s.problem = "fixture family \(family): \(manifestURL(dir, family).lastPathComponent) does not decode "
                + "(\(error)): restore it from git"
            s.broken = true
            stores[k] = s
            return s
        }
        guard m.format == formatVersion else {
            let s = FamilyStore()
            s.problem = "fixture family \(family): manifest format \(m.format), this reader is format "
                + "\(formatVersion): restore it from git or migrate it"
            s.broken = true
            stores[k] = s
            return s
        }
        let s = FamilyStore()
        let raw: Data
        if let d = try? Data(contentsOf: payloadURL(dir, family)) {
            raw = d
        } else {
            raw = Data()
            s.problem = "fixture family \(family): \(payloadURL(dir, family).lastPathComponent) is missing next to its "
                + "manifest: restore it from git or re-record the family"
        }
        let floats: [Float] = raw.withUnsafeBytes { buf in
            (0..<(raw.count / 4)).map { i in
                Float(bitPattern: UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)))
            }
        }
        let needed = m.entries.flatMap(\.series).map { $0.offset + $0.count }.max() ?? 0
        if s.problem == nil, raw.count % 4 != 0 || floats.count < needed {
            s.problem = "fixture family \(family): \(payloadURL(dir, family).lastPathComponent) holds \(raw.count) "
                + "bytes, the manifest needs \(needed * 4): restore it from git or re-record the family"
        }
        for e in m.entries {
            s.entries[e.key] = e
            var p: [Float] = []
            for ser in e.series where ser.offset >= 0 && ser.offset + ser.count <= floats.count {
                p += floats[ser.offset..<(ser.offset + ser.count)]
            }
            s.payloads[e.key] = p
        }
        stores[k] = s
        return s
    }

    static func manifest(family: String) -> FixtureManifest? {
        lock.lock()
        defer { lock.unlock() }
        guard let s = loadLocked(directory, family) else { return nil }
        return FixtureManifest(format: formatVersion, family: family,
                               entries: s.entries.keys.sorted().map { s.entries[$0]! })
    }

    static func entry(family: String, key: String) -> FixtureEntry? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked(directory, family)?.entries[key]
    }

    /// The families with a manifest in the directory, sorted.
    static func families() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    // MARK: check

    static func recordHint(_ family: String) -> String {
        "record it with GROOVY_RECORD_FIXTURES=1 swift test --filter <the suite> (family \(family))"
    }

    static func fail(_ m: String) -> FixtureResult {
        FixtureResult(passes: false, peakDiffDB: .infinity, worstFrame: nil, exactMatch: nil, message: m)
    }

    static func format(_ db: Double) -> String {
        if db == -.infinity { return "-inf" }
        if db == .infinity { return "+inf" }
        return String(format: "%.2f", db)
    }

    /// Compares a render with its stored entry (rulings 3, 6, 23).
    static func check(family: String, key: String, series captured: [(name: String, samples: [Float])],
                      hashOnly: [(name: String, samples: [Float])] = [],
                      made: FixtureMade, capture: FixtureCapture,
                      perturb: Float = 0, perturbFrame: Int? = nil) -> FixtureResult {
        let series = captured + hashOnly
        lock.lock()
        let store = loadLocked(directory, family)
        let stored = store?.entries[key]
        let payload = store?.payloads[key]
        lock.unlock()
        guard let store else {
            return fail("no fixture family \(family) at \(manifestURL(directory, family).path): \(recordHint(family))")
        }
        if let problem = store.problem { return fail(problem) }
        guard let e = stored, let payload else {
            return fail("no fixture \(family)/\(key): \(recordHint(family))")
        }
        var diffs: [String] = []
        if e.made.unit != made.unit { diffs.append("unit \(e.made.unit) -> \(made.unit)") }
        if e.made.type != made.type {
            diffs.append("type \(e.made.type.map(String.init) ?? "nil") -> \(made.type.map(String.init) ?? "nil")")
        }
        if e.made.sampleRate != made.sampleRate { diffs.append("sampleRate \(e.made.sampleRate) -> \(made.sampleRate)") }
        if e.made.frames != made.frames { diffs.append("frames \(e.made.frames) -> \(made.frames)") }
        if e.made.events != made.events { diffs.append("events \(e.made.events.count) -> \(made.events.count) (or moved)") }
        if e.made.scheduleHash != made.scheduleHash { diffs.append("scheduleHash \(e.made.scheduleHash) -> \(made.scheduleHash)") }
        if e.made.inputHash != made.inputHash { diffs.append("inputHash \(e.made.inputHash) -> \(made.inputHash)") }
        if e.capture.policy != capture { diffs.append("capture \(e.capture.policy) -> \(capture)") }
        let names = series.map(\.name)
        if (e.series.map { $0.hashOnly == true } != captured.map { _ in false } + hashOnly.map { _ in true }) {
            diffs.append("hash-only series changed")
        }
        if names != e.series.map(\.name) { diffs.append("series \(e.series.map(\.name)) -> \(names)") }
        for (s, st) in zip(series, e.series) where s.samples.count != st.frames {
            diffs.append("\(s.name) frames \(st.frames) -> \(s.samples.count)")
        }
        guard diffs.isEmpty else {
            return fail("fixture \(family)/\(key) was made differently (\(diffs.joined(separator: "; "))): "
                        + "re-record on purpose with GROOVY_RECORD_FIXTURES=1 swift test --filter <the suite>")
        }
        var worst: Double = 0
        var worstFrame: Int?
        var worstSeries = ""
        var exact = true
        for (s, st) in zip(series, e.series) {
            var x = s.samples
            if perturb != 0 {
                if let f = perturbFrame {
                    if f >= 0 && f < x.count { x[f] += perturb }
                } else {
                    for i in x.indices { x[i] += perturb }
                }
            }
            if st.hashOnly == true {
                if fnv(x) != st.exactHash { exact = false }
                continue
            }
            let idx = capturedIndices(frames: x.count, events: e.made.events, capture: e.capture)
            let peaks = blockPeaks(x, capture: e.capture)
            let base = st.offset - e.series[0].offset
            guard st.count == idx.count + peaks.count, base >= 0, base + st.count <= payload.count else {
                return fail("fixture \(family)/\(key) series \(st.name): stored \(st.count) points, "
                            + "the layout gives \(idx.count + peaks.count): re-record on purpose")
            }
            for (j, i) in idx.enumerated() {
                let d = pointDiff(x[i], payload[base + j])
                if d > worst {
                    worst = d; worstFrame = i; worstSeries = st.name
                }
            }
            for (j, p) in peaks.enumerated() {
                let d = pointDiff(p, payload[base + idx.count + j])
                if d > worst {
                    worst = d; worstFrame = j * e.capture.peak; worstSeries = st.name + " block peak"
                }
            }
            if fnv(x) != st.exactHash { exact = false }
        }
        let db = dB(worst)
        let samePlatform = platformTag == e.recordedOn
        if worst > bar {
            return FixtureResult(passes: false, peakDiffDB: db, worstFrame: worstFrame,
                                 exactMatch: samePlatform ? exact : nil,
                                 message: "fixture \(family)/\(key): \(worstSeries) differs by \(format(db)) dB "
                                    + "at frame \(worstFrame ?? -1) (bar -120 dB)")
        }
        if samePlatform && !exact {
            return FixtureResult(passes: false, peakDiffDB: db, worstFrame: worstFrame, exactMatch: false,
                                 message: "fixture \(family)/\(key): changed outside the captured points; "
                                    + "subset peak \(format(db)) dB (recorded on \(e.recordedOn))")
        }
        return FixtureResult(passes: true, peakDiffDB: db, worstFrame: worst > 0 ? worstFrame : nil,
                             exactMatch: samePlatform ? true : nil, message: "")
    }

    // MARK: record

    /// Writes one entry into the in-memory family (flushed at exit and by
    /// `flush`). Refuses (throws, writes nothing) a duplicate key in one
    /// run, an unexplained entry (no `swiftPeakDiffDB` and no reason), a
    /// silent or pass-through render without its `allowed` (ruling 28), and
    /// too many events (ruling 26). `swiftPeakDiffDB` is stored as given
    /// (the frozen entries carry the difference measured while the Swift
    /// reference existed; `Fixture.expect` passes nil). In reason mode (no
    /// difference, a reason) a passing entry is left alone and a failing or
    /// new one is written with `reason` and `movedDB` (ruling 30).
    static func record(family: String, key: String, series: [(name: String, samples: [Float])],
                       hashOnly: [(name: String, samples: [Float])] = [],
                       made: FixtureMade, capture: FixtureCapture, swiftPeakDiffDB: Double?,
                       reason: String?, allowed: FixtureAllow?,
                       input: [(name: String, samples: [Float])]? = nil, audioCount: Int? = nil) throws {
        let dir = directory
        let id = storeKey(dir, family) + "|" + key
        guard !platformTag.hasSuffix("-onone") else {
            throw FixtureError.refused("refused \(family)/\(key): fixtures are recorded by the optimised debug build; "
                                       + "unset GROOVY_ONONE (ruling 42)")
        }
        lock.lock()
        let dup = writtenThisRun.contains(id)
        if !dup { writtenThisRun.insert(id) }
        lock.unlock()
        guard !dup else { throw FixtureError.refused("fixture key \(family)/\(key) written twice in one record run") }
        // A refused record does not hold its key: a corrected retry in the
        // same run may write it.
        var written = false
        defer {
            if !written {
                lock.lock()
                writtenThisRun.remove(id)
                lock.unlock()
            }
        }
        guard !series.isEmpty else { throw FixtureError.refused("fixture \(family)/\(key): no series") }

        var movedDB: Double?
        var storedReason: String?
        if swiftPeakDiffDB == nil {
            guard let reason, !reason.isEmpty else {
                throw FixtureError.refused("refused \(family)/\(key): unproven (the fixtures are frozen; set "
                                           + "GROOVY_FIXTURE_REASON)")
            }
            let r = check(family: family, key: key, series: series, hashOnly: hashOnly, made: made, capture: capture)
            if r.passes { written = true; return }
            storedReason = reason
            movedDB = entry(family: family, key: key) == nil ? nil : r.peakDiffDB
        }

        // The audio series only (review of Tasks 1-4): an extra such as a
        // meter must not make a silent or pass-through render look live.
        let audio = Array(series.prefix(min(audioCount ?? series.count, series.count)))
        let deadChannels = audio.filter { $0.samples.allSatisfy { $0 == 0 } }.count
        let silent = deadChannels == audio.count
        if deadChannels > 0 {
            guard case .silent = allowed else {
                let what = silent ? "the render is silent" : "one channel of the render is silent"
                throw FixtureError.refused("refused \(family)/\(key): \(what); pass allow: .silent(\"<why>\") "
                                           + "if that is the point")
            }
        }
        // Per channel (review of Tasks 5-6): one pass-through channel beside
        // a processed one is refused too. A mono series stands for both
        // channels, on either side. A silent channel is the silent rule's.
        if !silent, let input, !input.isEmpty {
            func stereo(_ x: [(name: String, samples: [Float])]) -> [[Float]] {
                x.count == 1 ? [x[0].samples, x[0].samples] : x.prefix(2).map(\.samples)
            }
            let out = stereo(audio), inp = stereo(input)
            func passesThrough(_ o: [Float], _ i: [Float]) -> Bool {
                guard o.count == i.count, o.contains(where: { $0 != 0 }) else { return false }
                for k in o.indices where o[k].bitPattern != i[k].bitPattern { return false }
                return true
            }
            var through = 0
            for c in 0..<min(out.count, inp.count) where passesThrough(out[c], inp[c]) { through += 1 }
            if through > 0 {
                guard case .equalsInput = allowed else {
                    let what = through == out.count ? "the render equals its input"
                        : "one channel of the render equals its input"
                    throw FixtureError.refused("refused \(family)/\(key): \(what); pass "
                                               + "allow: .equalsInput(\"<why>\") if that is the point")
                }
            }
        }

        let cap = shrink(policy(capture), events: made.events, frames: made.frames)
        var payload: [Float] = []
        var stored: [FixtureSeries] = []
        for s in series {
            let pts = storedPoints(s.samples, events: made.events, capture: cap)
            stored.append(FixtureSeries(name: s.name, frames: s.samples.count, exactHash: fnv(s.samples),
                                        offset: payload.count, count: pts.count))
            payload += pts
        }
        for s in hashOnly {
            stored.append(FixtureSeries(name: s.name, frames: s.samples.count, exactHash: fnv(s.samples),
                                        offset: payload.count, count: 0, hashOnly: true))
        }
        var e = FixtureEntry(key: key, made: made, swiftPeakDiffDB: swiftPeakDiffDB, reason: storedReason,
                             movedDB: movedDB, allowed: allowed, recordedFrom: revision, recordedOn: platformTag,
                             capture: cap, series: stored)

        lock.lock()
        defer { lock.unlock() }
        let k = storeKey(dir, family)
        let store = loadLocked(dir, family) ?? {
            let s = FamilyStore()
            stores[k] = s
            return s
        }()
        if store.broken {
            throw FixtureError.refused("refused \(family)/\(key): \(store.problem ?? "unreadable manifest")")
        }
        if let old = store.entries[key], let oldPayload = store.payloads[key],
           old.series.map(\.exactHash) == stored.map(\.exactHash),
           oldPayload.map(\.bitPattern) == payload.map(\.bitPattern) {
            // Only the revision is kept: the tag is the running one, so a
            // re-record repairs an entry recorded under a foreign tag
            // (review of Tasks 5-6; ruling 42's ONONE refusal stays).
            e.recordedFrom = old.recordedFrom
        }
        written = true
        store.entries[key] = e
        store.payloads[key] = payload
        store.dirty = true
        if !atexitRegistered {
            atexitRegistered = true
            atexit {
                do { try FixtureIO.flush() } catch {
                    FileHandle.standardError.write(Data("fixture flush failed: \(error)\n".utf8))
                }
            }
        }
    }

    /// Writes every changed family: entries sorted by key, the payload in
    /// entry order, offsets renumbered (ruling 1).
    static func flush() throws {
        lock.lock()
        defer { lock.unlock() }
        for (k, store) in stores where store.dirty {
            let parts = k.split(separator: "|", maxSplits: 1).map(String.init)
            let dir = URL(fileURLWithPath: parts[0])
            let family = parts[1]
            var entries: [FixtureEntry] = []
            var bytes = Data()
            var offset = 0
            for key in store.entries.keys.sorted() {
                var e = store.entries[key]!
                let p = store.payloads[key] ?? []
                var o = offset
                for i in e.series.indices {
                    e.series[i].offset = o
                    o += e.series[i].count
                }
                offset = o
                entries.append(e)
                store.entries[key] = e
                p.map { $0.bitPattern.littleEndian }.withUnsafeBytes { bytes.append(contentsOf: $0) }
            }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // One entry per line, so a re-record diffs by entry (the same
            // JSON as `FixtureManifest` with sorted keys).
            let enc = encoder()
            var json = Data("{\"entries\":[\n".utf8)
            for (i, e) in entries.enumerated() {
                json.append(try enc.encode(e))
                json.append(Data((i + 1 < entries.count ? ",\n" : "\n").utf8))
            }
            json.append(Data("],\"family\":".utf8))
            json.append(try enc.encode(family))
            json.append(Data(",\"format\":\(formatVersion)}\n".utf8))
            try json.write(to: manifestURL(dir, family), options: .atomic)
            try bytes.write(to: payloadURL(dir, family), options: .atomic)
            store.dirty = false
        }
    }

    /// Forgets the in-memory families of `dir` (store tests that rewrite a
    /// directory behind the cache).
    static func forget(directory dir: URL) {
        lock.lock()
        defer { lock.unlock() }
        for k in stores.keys where k.hasPrefix(dir.path + "|") { stores[k] = nil }
    }

    /// Forgets the keys recorded this run under `dir` only (store tests
    /// that record a key again on purpose). Other directories keep theirs.
    static func forgetWritten(directory dir: URL) {
        lock.lock()
        defer { lock.unlock() }
        writtenThisRun = writtenThisRun.filter { !$0.hasPrefix(dir.path + "|") }
    }

    /// Whether `family/key` under the current directory was recorded this
    /// run (the store tests' guard).
    static func wasWritten(family: String, key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return writtenThisRun.contains(storeKey(directory, family) + "|" + key)
    }

    // MARK: dump and audit (rulings 25, 29)

    /// Writes the whole series and the `made` block under `dir/<family>/`.
    static func dump(to dir: URL, family: String, key: String, series: [(name: String, samples: [Float])],
                     made: FixtureMade) throws {
        let base = dir.appendingPathComponent(family).appendingPathComponent(key)
        try FileManager.default.createDirectory(at: base.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var bytes = Data()
        for s in series {
            s.samples.map { $0.bitPattern.littleEndian }.withUnsafeBytes { bytes.append(contentsOf: $0) }
        }
        try bytes.write(to: base.appendingPathExtension("f32"), options: .atomic)
        struct Dump: Codable {
            var made: FixtureMade
            var notes: String
            var settings: [String: Double]
            var series: [String]
            var frames: [Int]
        }
        let d = Dump(made: made, notes: made.notes, settings: made.settings, series: series.map(\.name),
                     frames: series.map(\.samples.count))
        let e = encoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        try e.encode(d).write(to: base.appendingPathExtension("json"), options: .atomic)
    }

    /// Appends `<family>/<key>` to the audit file.
    static func audit(to file: URL, family: String, key: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = Data("\(family)/\(key)\n".utf8)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        guard let h = try? FileHandle(forWritingTo: file) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: line)
    }

    /// A key sanitised to `[A-Za-z0-9._/-]` (ruling 19): anything else
    /// becomes `_`, runs of `_` collapse.
    static func sanitise(_ key: String) -> String {
        var out = ""
        var lastUnderscore = false
        for ch in key.unicodeScalars {
            let ok = (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || (ch >= "0" && ch <= "9")
                || ch == "." || ch == "/" || ch == "-"
            if ok {
                out.unicodeScalars.append(ch)
                lastUnderscore = false
            } else if !lastUnderscore {
                out.append("_")
                lastUnderscore = true
            }
        }
        return out
    }
}
