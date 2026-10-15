import Testing
@testable import GroovyBox

@Suite("TimbreDrift")
struct TimbreDriftTests {
    private let params: [String: Double] = [
        "cutoff": 1000, "decay": 0.5, "level": 0.5, "wave": 1, "note_hz": 110
    ]
    private let ranges: [String: ClosedRange<Double>] = [
        "cutoff": 100...5000, "decay": 0.01...2, "level": 0...1, "wave": 0...3,
        "note_hz": 20...2000
    ]
    private let discrete: Set<String> = ["wave"]

    @Test("Drift never touches a Tune key")
    func tuneUntouched() {
        var p = params; p["fm_tune"] = 3; p["ks_tune"] = -5
        var r = ranges; r["fm_tune"] = -12...12; r["ks_tune"] = -12...12
        let out = TimbreDrift.driftedParams(p, ranges: r, discrete: discrete, drift: 1, seed: 7)
        #expect(out["fm_tune"] == 3 && out["ks_tune"] == -5)
        #expect(out["cutoff"] != p["cutoff"])
    }

    @Test("Same seed produces identical drifted params")
    func deterministic() {
        let a = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                          drift: 0.5, seed: 42)
        let b = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                          drift: 0.5, seed: 42)
        #expect(a == b)
    }

    @Test("Seed is stable and differs between track names")
    func seedPerTrack() {
        #expect(TimbreDrift.seed(for: "kick") == TimbreDrift.seed(for: "kick"))
        #expect(TimbreDrift.seed(for: "kick") != TimbreDrift.seed(for: "snare"))
        // FNV-1a 64 of the empty string is the offset basis.
        #expect(TimbreDrift.seed(for: "") == 0xcbf29ce484222325)
    }

    @Test("Different seeds drift to different params")
    func differentSeeds() {
        let a = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                          drift: 0.5, seed: TimbreDrift.seed(for: "kick"))
        let b = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                          drift: 0.5, seed: TimbreDrift.seed(for: "snare"))
        #expect(a != b)
    }

    @Test("Drifted continuous params change, stay within range and within max offset")
    func withinRange() {
        for seed in UInt64(0)..<200 {
            let out = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                                drift: 1.0, seed: seed)
            for key in ["cutoff", "decay", "level"] {
                guard let v = out[key], let r = ranges[key], let orig = params[key] else {
                    Issue.record("missing \(key)")
                    continue
                }
                #expect(r.contains(v), "\(key)=\(v) outside \(r)")
                let maxOffset = (r.upperBound - r.lowerBound) * TimbreDrift.maxRangeFraction
                #expect(abs(v - orig) <= maxOffset + 1e-9)
            }
        }
        let out = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                            drift: 1.0, seed: 7)
        #expect(out["cutoff"] != params["cutoff"])
        #expect(out["decay"] != params["decay"])
    }

    @Test("Clamps to range when offset would overshoot")
    func clamps() {
        let edge: [String: Double] = ["level": 1.0]
        for seed in UInt64(0)..<50 {
            let out = TimbreDrift.driftedParams(edge, ranges: ["level": 0...1], discrete: [],
                                                drift: 1.0, seed: seed)
            #expect((0...1).contains(out["level"] ?? -1))
        }
    }

    @Test("Discrete params, note_hz and unranged params are untouched")
    func untouched() {
        var p = params
        p["unranged"] = 3.3
        let out = TimbreDrift.driftedParams(p, ranges: ranges, discrete: discrete,
                                            drift: 1.0, seed: 99)
        #expect(out["wave"] == p["wave"])
        #expect(out["note_hz"] == p["note_hz"])
        #expect(out["unranged"] == 3.3)
        #expect(out.count == p.count)
    }

    @Test("Adding an unrelated ranged param leaves other drifted values unchanged")
    func stableAgainstNewParams() {
        let before = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                               drift: 0.7, seed: 555)
        var p = params
        var r = ranges
        // "aaa" sorts before every existing key, which would shift a shared
        // sequential RNG stream.
        p["aaa"] = 0.5
        r["aaa"] = 0...1
        p["mid_key"] = 0.5
        r["mid_key"] = 0...1
        let after = TimbreDrift.driftedParams(p, ranges: r, discrete: discrete,
                                              drift: 0.7, seed: 555)
        for (key, value) in before {
            #expect(after[key] == value, "\(key) changed after adding params")
        }
    }

    @Test("Zero drift returns params unchanged")
    func zeroDrift() {
        let out = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                            drift: 0, seed: 42)
        #expect(out == params)
    }

    @Test("Higher drift pushes the same offsets further")
    func offsetsScale() {
        let lo = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                           drift: 0.2, seed: 1234)
        let hi = TimbreDrift.driftedParams(params, ranges: ranges, discrete: discrete,
                                           drift: 0.4, seed: 1234)
        // Base values sit mid-range, so at these drifts nothing clamps and
        // the offset is exactly linear in drift.
        for key in ["cutoff", "decay", "level"] {
            guard let base = params[key], let l = lo[key], let h = hi[key] else {
                Issue.record("missing \(key)")
                continue
            }
            let dl = l - base
            let dh = h - base
            #expect(dl.sign == dh.sign)
            #expect(abs(dh) > abs(dl))
            #expect(abs(dh - 2 * dl) < 1e-9)
        }
    }
}
