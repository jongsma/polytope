import Testing
import Foundation

/// The size budget of the stored C++ renders (post-migration clean-up A,
/// ruling 18): every file under `Fixtures/` together at most 10 MB (ruling 35).
@Suite("Fixture budget")
struct FixtureBudgetTests {
    /// Ruling 35: raised from 6 MB.
    static let hardCap = 10 * 1024 * 1024

    @Test("the fixtures stay under 10 MB")
    func totalUnderBudget() throws {
        let dir = FixtureIO.defaultDirectory
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        var total = 0
        var perFamily: [String: Int] = [:]
        for f in files where !f.hasPrefix(".") {
            let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(f).path)
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            total += size
            let family = (f as NSString).deletingPathExtension
            perFamily[family, default: 0] += size
        }
        for family in perFamily.keys.sorted() where !family.isEmpty {
            print("FIXTURE BYTES \(family): \(perFamily[family]!)")
        }
        print("FIXTURE BYTES total: \(total)")
        #expect(total <= Self.hardCap, "fixtures \(total) bytes, over the 10 MB cap")
        // Ruling 35's per-family caps, with ruling 18's 25 % margin (ruling 42).
        var perGroup: [String: Int] = [:]
        for (family, size) in perFamily where !family.isEmpty {
            guard let group = Self.group(family) else {
                Issue.record("fixture family \(family) has no cap (FixtureBudgetTests.caps)")
                continue
            }
            perGroup[group, default: 0] += size
        }
        for (group, size) in perGroup.sorted(by: { $0.key < $1.key }) {
            let cap = Self.caps[group] ?? 0
            #expect(Double(size) <= cap * 1.25 * 1_048_576,
                    "\(group): \(size) bytes, over its \(cap) MB cap by more than 25 %")
        }
    }

    /// Ruling 35's per-family caps in MB, by group.
    static let caps: [String: Double] = [
        "trackfx+sendgate": 0.5, "delay": 1.25, "delay-lane": 0.33, "reverb": 2.0, "reverb-lane": 0.42,
        "master-stage": 2.0, "master-chain+pass3+pass4": 0.5, "engine": 0.83, "release": 0.83, "crosscheck": 0.08,
    ]

    static func group(_ family: String) -> String? {
        if family.hasPrefix("release-") { return "release" }
        switch family {
        case "trackfx", "sendgate": return "trackfx+sendgate"
        case "master-chain", "pass3", "pass4": return "master-chain+pass3+pass4"
        default: return caps[family] == nil ? nil : family
        }
    }

    /// Global constraint 4 (record-time proof): an entry is proven when it
    /// carries the Swift-vs-C++ difference measured when it was recorded, at
    /// most -120 dB, and explained when it carries a non-empty reason (a
    /// re-record after the Swift is gone, with its `movedDB`, or a new key,
    /// which has nothing to move from and so no `movedDB`).
    static func isProvenOrExplained(_ e: FixtureEntry) -> Bool {
        let proven = (e.swiftPeakDiffDB ?? .infinity) <= -120
        let explained = !(e.reason ?? "").isEmpty
        return proven || explained
    }

    @Test("every entry is proven against Swift or explained")
    func everyEntryIsProvenOrExplained() {
        var count = 0
        for family in FixtureIO.families() {
            for e in FixtureIO.manifest(family: family)?.entries ?? [] {
                count += 1
                let db = e.swiftPeakDiffDB.map { "\($0)" } ?? "nil"
                #expect(Self.isProvenOrExplained(e),
                        "\(family)/\(e.key): swiftPeakDiffDB \(db), reason \(e.reason ?? "nil")")
            }
        }
        #expect(count > 0)
    }

    /// The rule on hand-made entries: a new key recorded with a reason (no
    /// `swiftPeakDiffDB`, no `movedDB`) passes; one with neither proof nor
    /// reason, an empty reason or an unproven difference does not.
    @Test("a reasoned new entry counts as explained; an unexplained one does not")
    func provenOrExplainedRule() {
        let made = FixtureMade(unit: "test", type: nil, sampleRate: 44100, frames: 1, blocks: 1, settings: [:],
                               notes: "", events: [], scheduleHash: "s", inputHash: "i")
        func entry(swift: Double?, reason: String?, moved: Double?) -> FixtureEntry {
            FixtureEntry(key: "k", made: made, swiftPeakDiffDB: swift, reason: reason, movedDB: moved,
                         allowed: nil, recordedFrom: "r", recordedOn: "p", capture: FixtureIO.policy(.standard), series: [])
        }
        #expect(Self.isProvenOrExplained(entry(swift: nil, reason: "a new effect", moved: nil)))
        #expect(Self.isProvenOrExplained(entry(swift: nil, reason: "a sound change", moved: -80)))
        #expect(Self.isProvenOrExplained(entry(swift: -.infinity, reason: nil, moved: nil)))
        #expect(Self.isProvenOrExplained(entry(swift: -120, reason: nil, moved: nil)))
        #expect(!Self.isProvenOrExplained(entry(swift: nil, reason: nil, moved: nil)))
        #expect(!Self.isProvenOrExplained(entry(swift: nil, reason: "", moved: -80)))
        #expect(!Self.isProvenOrExplained(entry(swift: -119, reason: nil, moved: nil)))
    }

    /// Ruling 42: an entry carries the exact hash of the platform that
    /// recorded it; the debug families must be recorded on the platform the
    /// suite runs on (`macos-arm64-debug`), the release ones in release, or
    /// the exact hash is silently off.
    @Test("every entry was recorded on the platform its family is checked on")
    func entriesRecordedOnTheirPlatform() {
        for family in FixtureIO.families() {
            let want = family.hasPrefix("release-") ? "-release" : "macos-arm64-debug"
            for e in FixtureIO.manifest(family: family)?.entries ?? [] {
                let ok = family.hasPrefix("release-") ? e.recordedOn.hasSuffix(want) : e.recordedOn == want
                #expect(ok, "\(family)/\(e.key): recorded on \(e.recordedOn)")
            }
        }
    }

    /// Every entry recorded with `allow` (ruling 28): a silent or
    /// pass-through render on purpose, with why. Kept by hand.
    static let allowed: [String: FixtureAllow] = {
        var a: [String: FixtureAllow] = [:]
        let crush = FixtureAllow.equalsInput("crush at 30 bits and RATE <= 1 is a no-op")
        for rate in ["-5", "0", "1"] { a["trackfx/hostileControls/bits_30_rate_\(rate)/lane0"] = crush }
        let off = FixtureAllow.equalsInput("a loop of LEN x step <= 0 switches the stutter off")
        for (len, step) in [("-3", "0"), ("-3", "5513"), ("0", "-1"), ("0", "0"), ("0", "5513"),
                            ("1000", "-1"), ("1000", "0")] {
            a["trackfx/hostileStutterControls/LEN_\(len)_step_\(step)/lane0"] = off
        }
        a["trackfx/hostileStutterControls/LEN_1000_step_5513/lane0"] =
            .equalsInput("LEN 1000 is still capturing after 30 blocks")
        let dry = FixtureAllow.equalsInput("MIX at or below 0 is dry")
        for flag in ["false", "true"] {
            for v in ["-5.0", "-inf", "0.0"] {
                a["delay/hostileParamsBBD/dl_mix_\(v)_synced_\(flag)"] = dry
                a["delay/hostileParamsWaveguide/dl_mix_\(v)_modulated_\(flag)"] = dry
            }
            a["delay/hostileParamsEuclid/dl_mix_0.0_synced_\(flag)"] = dry
            a["delay/hostileParamsPerBand/dl_mix_0.0_modulated_\(flag)"] = dry
        }
        for v in ["1e_300", "inf", "nan"] {
            a["delay/hostileParamsBBD/dl_mix_\(v)_synced_true"] = .silent("synced BBD with a NaN or huge MIX renders silence")
        }
        a["reverb/granularGrainStateAlone/silence"] = .silent("Granular on silent input")
        a["master-chain/rebuildStageCounts/empty_chain"] = .equalsInput("an empty chain is a passthrough")
        a["master-stage/compressorNYMix/mix_0.0"] = .equalsInput("NY mix 0 is the dry signal")
        for k in ["compressorDefaultsAndExtremes/comp_mix_0.0", "compressorDefaultsAndExtremes/comp_ratio_1.0",
                  "consoleDefaultsAndExtremes/bus_mix_0.0", "transformerDefaultsAndExtremes/xform_mix_0.0"] {
            a["master-stage/" + k] = .equalsInput("a passthrough by design")
        }
        return a
    }()

    @Test("the allowed silent and pass-through entries are pinned")
    func allowedKeysArePinned() {
        var found: [String: FixtureAllow] = [:]
        for family in FixtureIO.families() {
            for e in FixtureIO.manifest(family: family)?.entries ?? [] {
                if let a = e.allowed { found["\(family)/\(e.key)"] = a }
            }
        }
        for key in Set(found.keys).union(Self.allowed.keys).sorted() where found[key] != Self.allowed[key] {
            Issue.record("\(key): stored \(String(describing: found[key])), pinned \(String(describing: Self.allowed[key]))")
        }
    }
}
