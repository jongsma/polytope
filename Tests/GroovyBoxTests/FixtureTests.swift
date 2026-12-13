import Testing
import Foundation

/// The fixture store itself (post-migration clean-up A, Task 1): format,
/// capture layout, the -120 dB bar, the exact hash on the recording
/// platform, non-finite classes, "made differently", record refusals,
/// dump and audit. Every test writes into its own temporary directory,
/// never into `Fixtures/`.
@Suite("Fixture store")
struct FixtureTests {
    static let family = "store"

    /// A fresh temporary directory, removed after `body` (the in-memory
    /// families of it flushed and forgotten first).
    static func inTemp(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovy-fixture-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FixtureIO.flush()
            FixtureIO.forget(directory: dir)
            FixtureIO.forgetWritten(directory: dir)
            try? FileManager.default.removeItem(at: dir)
        }
        try FixtureIO.withDirectory(dir) { try body(dir) }
    }

    /// Deterministic noise plus a sine, peak about 0.1 (so a 1e-5 change
    /// rounds to within 0.01 dB of -100).
    static func signal(_ n: Int, seed: UInt32 = 1, gain: Float = 1) -> [Float] {
        var x = seed
        return (0..<n).map { i in
            x = x &* 1_664_525 &+ 1_013_904_223
            let noise = (Float(x >> 8) / 16_777_216 * 2 - 1) * 0.05
            return (noise + 0.05 * Float(sin(Double(i) * 0.01))) * gain
        }
    }

    static func made(_ n: Int, events: [Int] = [], schedule: String = "s", input: String = "i",
                     sampleRate: Int = 44100) -> FixtureMade {
        FixtureMade(unit: "test", type: nil, sampleRate: sampleRate, frames: n, blocks: 1, settings: [:],
                    notes: "", events: events, scheduleHash: schedule, inputHash: input)
    }

    static func stereo(_ n: Int, seed: UInt32 = 1) -> [(name: String, samples: [Float])] {
        FixtureIO.channels(l: signal(n, seed: seed), r: signal(n, seed: seed + 100))
    }

    static func record(_ key: String, _ series: [(name: String, samples: [Float])], _ made: FixtureMade,
                       capture: FixtureCapture = .standard, allowed: FixtureAllow? = nil,
                       family: String = family) throws {
        try FixtureIO.record(family: family, key: key, series: series, made: made, capture: capture,
                             swiftPeakDiffDB: -.infinity, reason: nil, allowed: allowed)
    }

    static func check(_ key: String, _ series: [(name: String, samples: [Float])], _ made: FixtureMade,
                      capture: FixtureCapture = .standard, perturb: Float = 0, perturbFrame: Int? = nil)
        -> FixtureResult {
        FixtureIO.check(family: family, key: key, series: series, made: made, capture: capture,
                        perturb: perturb, perturbFrame: perturbFrame)
    }

    static func storedCount(_ key: String) -> [Int] {
        FixtureIO.entry(family: family, key: key)?.series.map(\.count) ?? []
    }

    @Test("review of Tasks 1-4: payload, unit and type, one entry per line, the recording platform")
    func storeReviewFixes() throws {
        try Self.inTemp { dir in
            let s = Self.stereo(3000)
            let m = Self.made(3000)
            try Self.record("a", s, m)
            try Self.record("b", Self.stereo(3000, seed: 5), m)
            try FixtureIO.flush()
            // One entry per line, and still the manifest format.
            let text = try String(contentsOf: dir.appendingPathComponent(Self.family + ".json"), encoding: .utf8)
            let lines = text.split(separator: "\n")
            #expect(lines.count == 4 && lines[1].hasPrefix("{") && lines[2].hasPrefix("{"), "\(lines.count) lines")
            FixtureIO.forget(directory: dir)
            #expect(FixtureIO.manifest(family: Self.family)?.entries.map(\.key) == ["a", "b"])
            // Unit and type are part of "made differently".
            var other = m
            other.unit = "other"
            #expect(Self.check("a", s, other).message.contains("unit test -> other"))
            other = m
            other.type = 3
            #expect(Self.check("a", s, other).message.contains("type nil -> 3"))
            // The same render recorded again takes the running tag, so an
            // entry recorded under a foreign tag is repaired; its revision
            // is kept.
            try FixtureIO.withPlatform("macos-other-debug") { try Self.record("a2", s, m) }
            let from = FixtureIO.entry(family: Self.family, key: "a2")?.recordedFrom
            FixtureIO.forgetWritten(directory: dir)
            try Self.record("a2", s, m)
            #expect(FixtureIO.entry(family: Self.family, key: "a2")?.recordedOn == FixtureIO.platformTag)
            #expect(FixtureIO.entry(family: Self.family, key: "a2")?.recordedFrom == from)
            // An unoptimised build never records.
            #expect {
                try FixtureIO.withPlatform("macos-arm64-debug-onone") { try Self.record("c", s, m) }
            } throws: { "\($0)".contains("GROOVY_ONONE") }
            // A short payload fails every check of the family, clearly.
            try FixtureIO.flush()
            let payload = dir.appendingPathComponent(Self.family + ".f32")
            let bytes = try Data(contentsOf: payload)
            try bytes.prefix(bytes.count - 8).write(to: payload)
            FixtureIO.forget(directory: dir)
            #expect(Self.check("a", s, m).message.contains("the manifest needs"))
            try FileManager.default.removeItem(at: payload)
            FixtureIO.forget(directory: dir)
            #expect(Self.check("a", s, m).message.contains("is missing"))
            // An undecodable manifest, or one of another format, fails loudly
            // and is never written over.
            let manifest = dir.appendingPathComponent(Self.family + ".json")
            try Data("{not json".utf8).write(to: manifest)
            FixtureIO.forget(directory: dir)
            #expect(Self.check("a", s, m).message.contains("does not decode"))
            FixtureIO.forgetWritten(directory: dir)
            #expect { try Self.record("z", s, m) } throws: { "\($0)".contains("does not decode") }
            try Data(text.replacingOccurrences(of: "\"format\":1", with: "\"format\":99").utf8).write(to: manifest)
            FixtureIO.forget(directory: dir)
            #expect(Self.check("a", s, m).message.contains("format 99"))
        }
    }

    @Test("a recorded entry reads back and passes exactly")
    func roundTrip() throws {
        try Self.inTemp { dir in
            let s = Self.stereo(3000)
            let m = Self.made(3000, events: [1500])
            try Self.record("a", s, m)
            try FixtureIO.flush()
            FixtureIO.forget(directory: dir)
            let r = Self.check("a", s, m)
            #expect(r.passes, "\(r.message)")
            #expect(r.peakDiffDB == -.infinity)
            #expect(r.exactMatch == true)
            let manifest = try #require(FixtureIO.manifest(family: Self.family))
            #expect(manifest.entries.map(\.key) == ["a"])
            #expect(manifest.entries[0].made == m)
            let points = manifest.entries[0].series.reduce(0) { $0 + $1.count }
            let bytes = try Data(contentsOf: dir.appendingPathComponent(Self.family + ".f32")).count
            #expect(bytes == 4 * points)
            #expect(manifest.entries[0].series.map(\.name) == ["l", "r"])
        }
    }

    @Test("a series of at most 1024 frames, or .whole, is stored whole")
    func wholeUnder1024() throws {
        try Self.inTemp { _ in
            try Self.record("short", Self.stereo(1000), Self.made(1000, events: [10]))
            #expect(Self.storedCount("short") == [1000, 1000])
            try Self.record("whole", Self.stereo(5000), Self.made(5000), capture: .whole)
            #expect(Self.storedCount("whole") == [5000, 5000])
            #expect(Self.check("whole", Self.stereo(5000), Self.made(5000), capture: .whole).passes)
        }
    }

    @Test("a long series stores head, stride, event windows and block peaks")
    func stridedLayout() throws {
        try Self.inTemp { _ in
            let n = 100_000
            try Self.record("long", Self.stereo(n), Self.made(n, events: [50_000]))
            // Ruling 35: head 32, stride 64, 8-frame windows, peaks per 2048.
            let peaks = (n + 2047) / 2048
            for c in Self.storedCount("long") {
                #expect(c <= 32 + 64 + 8 + peaks, "\(c)")
                #expect(c >= 32 + 8 + peaks + 60, "\(c)")
            }
            let idx = FixtureIO.capturedIndices(frames: n, events: [50_000], capture: FixtureIO.policy(.standard))
            #expect(Array(idx.prefix(32)) == Array(0..<32))
            #expect((50_000..<50_008).allSatisfy { idx.contains($0) })
            #expect(Self.check("long", Self.stereo(n), Self.made(n, events: [50_000])).passes)
        }
    }

    @Test("identical channels are stored once")
    func monoWhenIdentical() throws {
        try Self.inTemp { _ in
            let x = Self.signal(4000)
            let s = FixtureIO.channels(l: x, r: x)
            #expect(s.map(\.name) == ["m"])
            try Self.record("mono", s, Self.made(4000))
            #expect(FixtureIO.entry(family: Self.family, key: "mono")?.series.map(\.name) == ["m"])
            // A render that is no longer mono fails as made differently.
            var y = x
            y[3] += 0.5
            let r = Self.check("mono", FixtureIO.channels(l: x, r: y), Self.made(4000))
            #expect(!r.passes)
            #expect(r.message.contains("made differently"))
        }
    }

    @Test("the bar is -120 dB")
    func barIsMinus120() throws {
        try Self.inTemp { _ in
            var x = Self.signal(3000)
            x[0] = 0.1
            let m = Self.made(3000)
            try Self.record("bar", [("m", x)], m)
            FixtureIO.withPlatform("other") {
                var a = x
                a[0] += 9.9e-7
                let ok = Self.check("bar", [("m", a)], m)
                #expect(ok.passes, "\(ok.message)")
                #expect(ok.exactMatch == nil)
                var b = x
                b[0] += 1.1e-6
                let bad = Self.check("bar", [("m", b)], m)
                #expect(!bad.passes)
                #expect(bad.peakDiffDB > -119.2 && bad.peakDiffDB < -119.1, "\(bad.peakDiffDB)")
                #expect(bad.worstFrame == 0)
                #expect(bad.message.contains("-119.1"), "\(bad.message)")
            }
        }
    }

    @Test("a change outside the captured points fails on the recording platform only")
    func changeOutsideCaptureFailsOnSamePlatform() throws {
        try Self.inTemp { _ in
            let n = 100_000
            let s = Self.stereo(n)
            let m = Self.made(n, events: [40_000])
            try Self.record("outside", s, m)
            let f = try #require(FixtureIO.uncapturedFrame(family: Self.family, key: "outside"))
            #expect(f >= 32)
            #expect(!FixtureIO.capturedIndices(frames: n, events: [40_000], capture: FixtureIO.policy(.standard))
                .contains(f))
            let r = Self.check("outside", s, m, perturb: 1e-5, perturbFrame: f)
            #expect(!r.passes)
            #expect(r.exactMatch == false)
            #expect(r.message.contains("changed outside the captured points"), "\(r.message)")
            #expect(r.message.contains("subset peak -inf dB"), "\(r.message)")
            FixtureIO.withPlatform("other") {
                let o = Self.check("outside", s, m, perturb: 1e-5, perturbFrame: f)
                #expect(o.passes, "\(o.message)")
            }
        }
    }

    @Test("a -100 dB perturbation fails and reports -100 dB; -130 dB passes elsewhere")
    func perturbationReportsMinus100() throws {
        try Self.inTemp { _ in
            let n = 20_000
            let s = Self.stereo(n)
            let m = Self.made(n, events: [5000])
            try Self.record("perturb", s, m)
            let r = Self.check("perturb", s, m, perturb: 1e-5)
            #expect(!r.passes)
            #expect(abs(r.peakDiffDB + 100) < 0.01, "\(r.peakDiffDB)")
            FixtureIO.withPlatform("other") {
                let q = Self.check("perturb", s, m, perturb: 3.16e-7)
                #expect(q.passes, "\(q.message)")
            }
        }
    }

    @Test("a non-finite class mismatch fails; equal classes pass")
    func nonFiniteClassMismatchFails() throws {
        try Self.inTemp { _ in
            let m = Self.made(100)
            let clean = Self.signal(100)
            var nan = clean
            nan[5] = .nan
            var posInf = clean
            posInf[7] = .infinity
            var negInf = clean
            negInf[7] = -.infinity
            try Self.record("clean", [("m", clean)], m)
            try Self.record("nan", [("m", nan)], m)
            try Self.record("posinf", [("m", posInf)], m)
            FixtureIO.withPlatform("other") {
                #expect(!Self.check("clean", [("m", nan)], m).passes, "NaN where the fixture is finite")
                #expect(!Self.check("nan", [("m", clean)], m).passes, "finite where the fixture is NaN")
                #expect(Self.check("nan", [("m", nan)], m).passes)
                #expect(!Self.check("posinf", [("m", negInf)], m).passes, "-inf where the fixture is +inf")
                #expect(Self.check("posinf", [("m", posInf)], m).passes)
                // A NaN of another payload is the same class.
                var otherNaN = clean
                otherNaN[5] = Float(nan: 0x1234, signaling: false)
                #expect(Self.check("nan", [("m", otherNaN)], m).passes)
                let worst = Self.check("clean", [("m", nan)], m)
                #expect(worst.peakDiffDB == .infinity)
                #expect(worst.worstFrame == 5)
            }
            // A NaN between the captured points makes its block peak NaN.
            let n = 5000
            let long = Self.signal(n)
            let lm = Self.made(n)
            try Self.record("long", [("m", long)], lm)
            let f = try #require(FixtureIO.uncapturedFrame(family: Self.family, key: "long"))
            var hole = long
            hole[f] = .nan
            let peaks = FixtureIO.blockPeaks(hole, capture: FixtureIO.policy(.standard))
            #expect(peaks[f / 2048].isNaN)
            FixtureIO.withPlatform("other") {
                let r = Self.check("long", [("m", hole)], lm)
                #expect(!r.passes)
                #expect(r.message.contains("block peak"), "\(r.message)")
            }
        }
    }

    @Test("the peak difference is NaN-aware")
    func swiftDifferenceIsNaNAware() {
        #expect(FixtureIO.peakDiffDB([.nan, 0], [1, 0]) == .infinity)
        #expect(FixtureIO.peakDiffDB([0, 1], [0, .nan]) == .infinity)
        #expect(FixtureIO.peakDiffDB([.nan, 0.5], [.nan, 0.5]) == -.infinity)
        #expect(FixtureIO.peakDiffDB([.infinity], [-.infinity]) == .infinity)
        #expect(FixtureIO.peakDiffDB([0, 1], [0]) == .infinity)
        #expect(abs(FixtureIO.peakDiffDB([0.5], [0.51]) - 20 * log10(0.01)) < 1e-3)
    }

    @Test("a missing key fails with the record command")
    func missingKeyFails() throws {
        try Self.inTemp { _ in
            try Self.record("present", Self.stereo(100), Self.made(100))
            let r = Self.check("absent", Self.stereo(100), Self.made(100))
            #expect(!r.passes)
            #expect(r.message.contains("GROOVY_RECORD_FIXTURES=1"), "\(r.message)")
            #expect(r.message.contains("absent"))
        }
    }

    @Test("a missing family fails with the record command")
    func missingFamilyFails() throws {
        try Self.inTemp { _ in
            let r = FixtureIO.check(family: "nowhere", key: "k", series: Self.stereo(100), made: Self.made(100),
                                    capture: .standard)
            #expect(!r.passes)
            #expect(r.message.contains("GROOVY_RECORD_FIXTURES=1"), "\(r.message)")
            #expect(FixtureIO.manifest(family: "nowhere") == nil)
        }
    }

    @Test("a case made differently fails as such")
    func madeMismatchFails() throws {
        try Self.inTemp { _ in
            let s = Self.stereo(3000)
            let m = Self.made(3000, events: [700])
            try Self.record("made", s, m)
            var variants: [(String, FixtureMade)] = []
            var v = m; v.scheduleHash = "other"; variants.append(("scheduleHash", v))
            v = m; v.inputHash = "other"; variants.append(("inputHash", v))
            v = m; v.frames = 2999; variants.append(("frames", v))
            v = m; v.sampleRate = 48000; variants.append(("sampleRate", v))
            v = m; v.events = [701]; variants.append(("events", v))
            for (field, variant) in variants {
                let r = Self.check("made", s, variant)
                #expect(!r.passes, "\(field)")
                #expect(r.message.contains("made differently"), "\(field): \(r.message)")
                #expect(r.message.contains(field), "\(field): \(r.message)")
            }
            #expect(Self.check("made", s, m).passes)
        }
    }

    @Test("every event keeps a window of at least 8 frames; no case is refused for its events")
    func eventsBeyondBudgetShrinkWindows() throws {
        // Ruling 36: the window shrinks toward 8 frames above the budget of
        // 8 windows and never refuses.
        var p = FixtureIO.policy(.standard)
        p.window = 64
        #expect(FixtureIO.shrink(p, events: (0..<20).map { 1000 + $0 * 4000 }, frames: 100_000).window == 25)
        #expect(FixtureIO.shrink(p, events: (0..<100).map { 500 + $0 * 900 }, frames: 100_000).window == 8)
        try Self.inTemp { _ in
            let n = 100_000
            let hundred = (0..<100).map { 500 + $0 * 900 }
            try Self.record("hundred", Self.stereo(n), Self.made(n, events: hundred))
            let e = try #require(FixtureIO.entry(family: Self.family, key: "hundred"))
            #expect(e.capture.window == 8)
            let idx = Set(FixtureIO.capturedIndices(frames: n, events: hundred, capture: e.capture))
            for ev in hundred { #expect((ev..<(ev + 8)).allSatisfy { idx.contains($0) }, "event \(ev)") }
            #expect(Self.check("hundred", Self.stereo(n), Self.made(n, events: hundred)).passes)
        }
    }

    @Test("a hash-only series is checked by its exact hash on the recording platform only")
    func hashOnlySeries() throws {
        try Self.inTemp { _ in
            let s = Self.stereo(5000)
            let lane = Self.signal(5000, seed: 77)
            let m = Self.made(5000)
            try FixtureIO.record(family: Self.family, key: "lanes", series: s, hashOnly: [("lane0", lane)], made: m,
                                 capture: .standard, swiftPeakDiffDB: -.infinity, reason: nil, allowed: nil)
            let e = try #require(FixtureIO.entry(family: Self.family, key: "lanes"))
            #expect(e.series.last?.hashOnly == true && e.series.last?.count == 0)
            func run(_ x: [Float]) -> FixtureResult {
                FixtureIO.check(family: Self.family, key: "lanes", series: s, hashOnly: [("lane0", x)], made: m,
                                capture: .standard)
            }
            #expect(run(lane).passes)
            var moved = lane
            moved[1000] += 1e-3
            let r = run(moved)
            #expect(!r.passes && r.message.contains("changed outside the captured points"), "\(r.message)")
            FixtureIO.withPlatform("other") { #expect(run(moved).passes) }
            // Dropping the hash-only series is made differently.
            #expect(!FixtureIO.check(family: Self.family, key: "lanes", series: s, made: m, capture: .standard).passes)
        }
    }

    @Test("files are byte-identical whatever the record order; identical audio keeps recordedFrom")
    func deterministicFiles() throws {
        try Self.inTemp { root in
            let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
            let c = root.appendingPathComponent("c")
            let keys = ["b": 1, "a": 2, "c": 3] as [String: UInt32]
            try FixtureIO.withRevision("rev1") {
                try FixtureIO.withDirectory(a) {
                    for k in ["b", "a", "c"] { try Self.record(k, Self.stereo(2000, seed: keys[k]!), Self.made(2000)) }
                }
                try FixtureIO.withDirectory(b) {
                    for k in ["c", "a", "b"] { try Self.record(k, Self.stereo(2000, seed: keys[k]!), Self.made(2000)) }
                }
                try FixtureIO.flush()
            }
            for ext in ["json", "f32"] {
                let x = try Data(contentsOf: a.appendingPathComponent("\(Self.family).\(ext)"))
                let y = try Data(contentsOf: b.appendingPathComponent("\(Self.family).\(ext)"))
                #expect(x == y, "\(ext) differs")
            }
            try FileManager.default.copyItem(at: a, to: c)
            try FixtureIO.withRevision("rev2") {
                try FixtureIO.withDirectory(c) {
                    try Self.record("a", Self.stereo(2000, seed: 2), Self.made(2000))
                    try Self.record("b", Self.stereo(2000, seed: 99), Self.made(2000))
                    #expect(FixtureIO.entry(family: Self.family, key: "a")?.recordedFrom == "rev1")
                    #expect(FixtureIO.entry(family: Self.family, key: "b")?.recordedFrom == "rev2")
                }
            }
            for d in [a, b, c] { FixtureIO.forget(directory: d) }
        }
    }

    @Test("a key written twice in one record run is refused")
    func duplicateKeyInOneRecordRunThrows() throws {
        try Self.inTemp { _ in
            try Self.record("twice", Self.stereo(100), Self.made(100))
            #expect {
                try Self.record("twice", Self.stereo(100), Self.made(100))
            } throws: { "\($0)".contains("written twice") }
        }
    }

    /// The guard for the flaky duplicate-key test: the store tests run in
    /// parallel, so forgetting the written keys of one directory must leave
    /// every other directory's keys (and its duplicate refusal) alone.
    @Test("forgetting one directory's written keys keeps another's")
    func forgetWrittenIsPerDirectory() throws {
        try Self.inTemp { root in
            let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
            try FixtureIO.withDirectory(a) { try Self.record("k", Self.stereo(100), Self.made(100)) }
            try FixtureIO.withDirectory(b) { try Self.record("k", Self.stereo(100), Self.made(100)) }
            FixtureIO.forgetWritten(directory: b)
            FixtureIO.forgetWritten(directory: root)
            FixtureIO.withDirectory(a) {
                #expect(FixtureIO.wasWritten(family: Self.family, key: "k"))
                #expect {
                    try Self.record("k", Self.stereo(100), Self.made(100))
                } throws: { "\($0)".contains("written twice") }
            }
            try FixtureIO.withDirectory(b) {
                #expect(!FixtureIO.wasWritten(family: Self.family, key: "k"))
                try Self.record("k", Self.stereo(100), Self.made(100))
            }
            for d in [a, b] {
                FixtureIO.forget(directory: d)
                FixtureIO.forgetWritten(directory: d)
            }
        }
    }

    @Test("record refuses an unexplained entry")
    func recordRefusesUnproven() throws {
        try Self.inTemp { _ in
            let s = Self.stereo(3000)
            let m = Self.made(3000)
            #expect {
                try FixtureIO.record(family: Self.family, key: "noproof", series: s, made: m, capture: .standard,
                                     swiftPeakDiffDB: nil, reason: nil, allowed: nil)
            } throws: { "\($0)".contains("unproven") }
            try FixtureIO.record(family: Self.family, key: "reasoned", series: s, made: m, capture: .standard,
                                 swiftPeakDiffDB: nil, reason: "a new case", allowed: nil)
            let e = try #require(FixtureIO.entry(family: Self.family, key: "reasoned"))
            #expect(e.reason == "a new case")
            #expect(e.movedDB == nil)
            #expect(e.swiftPeakDiffDB == nil)
            // Through Fixture.evaluate: no reference to measure, so a record
            // needs a reason.
            let l = Self.signal(3000), r = Self.signal(3000, seed: 7)
            let problems = Fixture.$recordingOverride.withValue(true) {
                Fixture.evaluate(Self.family, "measured", l: l, r: r, made: m)
            }
            #expect(problems.count == 1 && problems[0].contains("unproven"), "\(problems)")
            let ok = Fixture.$recordingOverride.withValue(true) {
                Fixture.$reasonOverride.withValue("a new case") {
                    Fixture.evaluate(Self.family, "measured-ok", l: l, r: r, made: m)
                }
            }
            #expect(ok.isEmpty, "\(ok)")
            #expect(FixtureIO.entry(family: Self.family, key: "measured-ok")?.reason == "a new case")
            #expect(FixtureIO.entry(family: Self.family, key: "measured") == nil)
        }
    }

    @Test("reason mode writes only the entries that fail")
    func reasonModeWritesOnlyFailing() throws {
        try Self.inTemp { root in
            let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
            let s1 = Self.stereo(3000, seed: 1), s2 = Self.stereo(3000, seed: 2)
            let m = Self.made(3000)
            try FixtureIO.withDirectory(a) {
                try Self.record("same", s1, m)
                try Self.record("moved", s2, m)
                try FixtureIO.flush()
            }
            try FileManager.default.copyItem(at: a, to: b)
            try FixtureIO.withDirectory(b) {
                try FixtureIO.record(family: Self.family, key: "same", series: s1, made: m, capture: .standard,
                                     swiftPeakDiffDB: nil, reason: "test", allowed: nil)
                let moved = s2.map { (name: $0.name, samples: $0.samples.map { $0 + 1e-5 }) }
                try FixtureIO.record(family: Self.family, key: "moved", series: moved, made: m, capture: .standard,
                                     swiftPeakDiffDB: nil, reason: "test", allowed: nil)
                let same = try #require(FixtureIO.entry(family: Self.family, key: "same"))
                #expect(same.reason == nil && same.swiftPeakDiffDB == -.infinity, "untouched")
                let e = try #require(FixtureIO.entry(family: Self.family, key: "moved"))
                #expect(e.reason == "test")
                #expect(abs((e.movedDB ?? 0) + 100) < 0.01, "\(String(describing: e.movedDB))")
            }
            for d in [a, b] { FixtureIO.forget(directory: d) }
        }
    }

    @Test("record refuses a silent or pass-through render without its allow")
    func recordRefusesSilentOrInput() throws {
        try Self.inTemp { _ in
            let zero = [Float](repeating: 0, count: 2000)
            let m = Self.made(2000)
            #expect {
                try Self.record("silent", [("m", zero)], m)
            } throws: { "\($0)".contains("silent") }
            try Self.record("silent-ok", [("m", zero)], m, allowed: .silent("bypassed"))
            #expect(FixtureIO.entry(family: Self.family, key: "silent-ok")?.allowed == .silent("bypassed"))
            let s = Self.stereo(2000)
            #expect {
                try FixtureIO.record(family: Self.family, key: "input", series: s, made: m, capture: .standard,
                                     swiftPeakDiffDB: -.infinity, reason: nil, allowed: nil, input: s)
            } throws: { "\($0)".contains("equals its input") }
            try FixtureIO.record(family: Self.family, key: "input-ok", series: s, made: m, capture: .standard,
                                 swiftPeakDiffDB: -.infinity, reason: nil, allowed: .equalsInput("mix 0"), input: s)
            #expect(FixtureIO.entry(family: Self.family, key: "input-ok")?.allowed == .equalsInput("mix 0"))
            // A render that differs from its input is recorded without an allow.
            try FixtureIO.record(family: Self.family, key: "wet", series: Self.stereo(2000, seed: 9), made: m,
                                 capture: .standard, swiftPeakDiffDB: -.infinity, reason: nil, allowed: nil, input: s)
            // Review of Tasks 1-4: a non-zero extra (a meter) does not hide a
            // silent or pass-through render, and one dead channel is refused.
            let meter: [(name: String, samples: [Float])] = [("gr", [Float](repeating: 3, count: 40))]
            #expect {
                try FixtureIO.record(family: Self.family, key: "silent-meter", series: [("m", zero)] + meter, made: m,
                                     capture: .standard, swiftPeakDiffDB: -.infinity, reason: nil, allowed: nil,
                                     audioCount: 1)
            } throws: { "\($0)".contains("silent") }
            #expect {
                try FixtureIO.record(family: Self.family, key: "input-meter", series: s + meter, made: m,
                                     capture: .standard, swiftPeakDiffDB: -.infinity, reason: nil, allowed: nil,
                                     input: s, audioCount: 2)
            } throws: { "\($0)".contains("equals its input") }
            // One pass-through channel beside a processed one, and a mono
            // render equal to a mono input.
            #expect {
                try FixtureIO.record(family: Self.family, key: "half-through",
                                     series: [s[0], ("r", Self.signal(2000, seed: 77))], made: m,
                                     capture: .standard, swiftPeakDiffDB: -.infinity, reason: nil, allowed: nil,
                                     input: s, audioCount: 2)
            } throws: { "\($0)".contains("one channel of the render equals its input") }
            let mono = FixtureIO.channels(l: s[0].samples, r: s[0].samples)
            #expect {
                try FixtureIO.record(family: Self.family, key: "mono-through", series: mono, made: m,
                                     capture: .standard, swiftPeakDiffDB: -.infinity, reason: nil, allowed: nil,
                                     input: s, audioCount: 1)
            } throws: { "\($0)".contains("one channel of the render equals its input") }
            #expect {
                try FixtureIO.record(family: Self.family, key: "dead-right", series: [s[0], ("r", zero)], made: m,
                                     capture: .standard, swiftPeakDiffDB: -.infinity, reason: nil, allowed: nil,
                                     audioCount: 2)
            } throws: { "\($0)".contains("one channel") }
            // Through `Fixture.evaluate`, which passes the channel count.
            let problems = Fixture.$recordingOverride.withValue(true) {
                Fixture.$reasonOverride.withValue("test") {
                    Fixture.evaluate(Self.family, "silent-meter-evaluate", l: zero, r: zero, made: m, extra: meter)
                }
            }
            #expect(problems.contains { $0.contains("silent") }, "\(problems)")
            // A refused key is free for a corrected retry in the same run.
            try FixtureIO.record(family: Self.family, key: "silent-meter", series: [("m", zero)] + meter, made: m,
                                 capture: .standard, swiftPeakDiffDB: -.infinity, reason: nil,
                                 allowed: .silent("meter only"), audioCount: 1)
        }
    }

    @Test("the dump writes the whole series and the made block")
    func dumpWritesWholeSeries() throws {
        try Self.inTemp { dir in
            let dump = dir.appendingPathComponent("dump")
            let l = Self.signal(5000), r = Self.signal(5000, seed: 3)
            let m = Self.made(5000)
            _ = Fixture.$dumpOverride.withValue(dump) {
                Fixture.evaluate(Self.family, "group/case one", l: l, r: r, made: m)
            }
            let base = dump.appendingPathComponent(Self.family).appendingPathComponent("group/case_one")
            let bytes = try Data(contentsOf: base.appendingPathExtension("f32"))
            #expect(bytes.count == 4 * 10_000)
            let floats: [Float] = bytes.withUnsafeBytes { buf in
                (0..<10_000).map { Float(bitPattern: UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: $0 * 4,
                                                                                            as: UInt32.self))) }
            }
            #expect(floats.map(\.bitPattern) == (l + r).map(\.bitPattern))
            let json = try String(contentsOf: base.appendingPathExtension("json"), encoding: .utf8)
            #expect(json.contains("\"frames\" : 5000"))
        }
    }

    @Test("the audit lists every touched key")
    func auditListsTouchedKeys() throws {
        try Self.inTemp { dir in
            let file = dir.appendingPathComponent("audit.txt")
            Fixture.$auditOverride.withValue(file) {
                _ = Fixture.evaluate(Self.family, "one", l: Self.signal(100), r: Self.signal(100), made: Self.made(100))
                _ = Fixture.evaluate(Self.family, "two/x y", l: Self.signal(100), r: Self.signal(100),
                                     made: Self.made(100))
            }
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
            #expect(lines == ["\(Self.family)/one", "\(Self.family)/two/x_y"])
        }
    }

    @Test("keys are sanitised")
    func keysAreSanitised() {
        #expect(FixtureIO.sanitise("crushDefaultsAndExtremes(rate:bits:)/crush 1 / 16 lane 0")
                == "crushDefaultsAndExtremes_rate_bits_/crush_1_/_16_lane_0")
        #expect(FixtureIO.sanitise("a.b-c/D_9") == "a.b-c/D_9")
    }

    @Test("the Bench copies are byte-identical")
    func benchCopiesAreIdentical() throws {
        let support = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Support")
        let bench = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("GroovyBoxBench")
        for name in ["FixtureIO.swift", "CrossCheckRenders.swift", "FixtureProof.swift", "Fixture.swift"] {
            let a = try Data(contentsOf: support.appendingPathComponent(name))
            let b = try Data(contentsOf: bench.appendingPathComponent(name))
            #expect(a == b, "\(name): Tests/GroovyBoxBench copy differs")
        }
    }
}
