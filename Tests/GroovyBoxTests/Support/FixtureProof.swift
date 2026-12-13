import Foundation
import Testing

/// The two proofs every fixture family carries (post-migration clean-up A,
/// rulings 17 and 24), run on one case of the family re-rendered in C++.
enum FixtureProof {
    /// Ruling 17: +1e-5 on every sample fails and reports -100 +- 0.5 dB;
    /// +3.16e-7 (-130 dB) under a foreign platform tag (tolerance only)
    /// passes.
    static func perturbation(_ family: String, _ key: String, l: [Float], r: [Float], made: FixtureMade,
                             capture: FixtureCapture = .standard,
                             extra: [(name: String, samples: [Float])] = [],
                             hashOnly: [(name: String, samples: [Float])] = [],
                             sourceLocation: SourceLocation = #_sourceLocation) {
        let series = FixtureIO.channels(l: l, r: r) + extra
        let k = FixtureIO.sanitise(key)
        let clean = FixtureIO.check(family: family, key: k, series: series, hashOnly: hashOnly, made: made, capture: capture)
        #expect(clean.passes, "\(family)/\(k) unperturbed: \(clean.message)", sourceLocation: sourceLocation)
        let loud = FixtureIO.check(family: family, key: k, series: series, hashOnly: hashOnly, made: made, capture: capture, perturb: 1e-5)
        #expect(!loud.passes, "\(family)/\(k): a -100 dB perturbation passed", sourceLocation: sourceLocation)
        #expect(abs(loud.peakDiffDB + 100) <= 0.5, "\(family)/\(k): reported \(loud.peakDiffDB) dB",
                sourceLocation: sourceLocation)
        FixtureIO.withPlatform("other") {
            let quiet = FixtureIO.check(family: family, key: k, series: series, hashOnly: hashOnly, made: made, capture: capture,
                                        perturb: 3.16e-7)
            #expect(quiet.passes, "\(family)/\(k): a -130 dB perturbation failed: \(quiet.message)",
                    sourceLocation: sourceLocation)
        }
    }

    /// Ruling 24: +1e-5 at one frame that is not a captured point (and not
    /// its block's peak) fails under the recording tag with "changed
    /// outside the captured points".
    static func singleSample(_ family: String, _ key: String, l: [Float], r: [Float], made: FixtureMade,
                             capture: FixtureCapture = .standard,
                             extra: [(name: String, samples: [Float])] = [],
                             hashOnly: [(name: String, samples: [Float])] = [],
                             sourceLocation: SourceLocation = #_sourceLocation) {
        let series = FixtureIO.channels(l: l, r: r) + extra
        let k = FixtureIO.sanitise(key)
        guard let entry = FixtureIO.entry(family: family, key: k),
              let first = FixtureIO.uncapturedFrame(family: family, key: k) else {
            Issue.record("\(family)/\(k): no entry with an uncaptured frame", sourceLocation: sourceLocation)
            return
        }
        // Ruling 42: the debug suite runs on the platform its fixtures were
        // recorded on, so the exact hash is live (GROOVY_ONONE runs are the
        // one sanctioned exception: tolerance only).
        if ProcessInfo.processInfo.environment["GROOVY_ONONE"] != "1" {
            let tag = FixtureIO.platformTag
            #expect(tag == entry.recordedOn,
                    "\(family)/\(k): recorded on \(entry.recordedOn), running on \(tag): the exact hash is off",
                    sourceLocation: sourceLocation)
        }
        let captured = Set(FixtureIO.capturedIndices(frames: made.frames, events: made.events, capture: entry.capture))
        let peaks = series.map { FixtureIO.blockPeaks($0.samples, capture: entry.capture) }
        let p = entry.capture.peak
        // The first uncaptured frame where 1e-5 moves no block peak.
        var frame: Int?
        for f in first..<made.frames where !captured.contains(f) {
            let safe = zip(series, peaks).allSatisfy { s, pk in
                f >= s.samples.count
                    || (!FixtureIO.storedWhole(frames: s.samples.count, capture: entry.capture)
                        && s.samples[f].isFinite && abs(s.samples[f]) + 1e-4 < pk[f / p])
            }
            if safe { frame = f; break }
        }
        guard let f = frame else {
            Issue.record("\(family)/\(k): no uncaptured frame below its block peak", sourceLocation: sourceLocation)
            return
        }
        let r = FixtureIO.withPlatform(entry.recordedOn) {
            FixtureIO.check(family: family, key: k, series: series, hashOnly: hashOnly, made: made, capture: capture,
                            perturb: 1e-5, perturbFrame: f)
        }
        #expect(!r.passes, "\(family)/\(k): a change at uncaptured frame \(f) passed", sourceLocation: sourceLocation)
        #expect(r.message.contains("changed outside the captured points"), "\(family)/\(k): \(r.message)",
                sourceLocation: sourceLocation)
    }
}
