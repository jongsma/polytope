import Testing
import Foundation
@testable import GroovyBox

@Suite("ParamCurve")
struct ParamCurveTests {
    @Test("curve is 2.0 for decay / time / pitch / freq keys, else 1.0")
    func curves() {
        #expect(ParamCurve.knobCurve(for: "body_decay") == 2.0)
        #expect(ParamCurve.knobCurve(for: "dl_time") == 2.0)
        #expect(ParamCurve.knobCurve(for: "pitch_start") == 2.0)
        #expect(ParamCurve.knobCurve(for: "wire_freq") == 2.0)
        #expect(ParamCurve.knobCurve(for: "coupling") == 1.0)
    }

    @Test("normalise and denormalise are inverses inside the range")
    func roundTrip() {
        for curve in [1.0, 2.0] {
            for v in stride(from: 20.0, through: 2000.0, by: 99.0) {
                let n = ParamCurve.normalise(v, range: 20...2000, curve: curve)
                #expect(abs(ParamCurve.denormalise(n, range: 20...2000, curve: curve) - v) < 1e-9)
            }
        }
    }

    @Test("normalise clamps out-of-range values to 0...1")
    func clamps() {
        #expect(ParamCurve.normalise(-5, range: 0...1, curve: 2) == 0)
        #expect(ParamCurve.normalise(9, range: 0...1, curve: 2) == 1)
        #expect(ParamCurve.normalise(3, range: 3...3, curve: 1) == 0)
    }
}

@Suite("SoundRandomiser")
struct SoundRandomiserTests {
    let ranges: [String: ClosedRange<Double>] = [
        "body_decay": 0.01...2.0, "coupling": 0...1, "wire_freq": 200...12000,
        "mode": 0...3, "note_hz": 20...2000,
    ]
    let discrete: [String: [String]] = ["mode": ["A", "B", "C", "D"]]
    var params: [String: Double] {
        ["body_decay": 0.3, "coupling": 0.5, "wire_freq": 4000, "mode": 1, "note_hz": 110, "unranged": 7]
    }

    @Test("randomise keeps every value in range and the key set unchanged")
    func randomiseInRange() {
        var rng = SplitMix64(seed: 1)
        for _ in 0..<200 {
            let out = SoundRandomiser.randomise(params: params, ranges: ranges, discrete: discrete, using: &rng)
            #expect(Set(out.keys) == Set(params.keys))
            for (k, v) in out { if let r = ranges[k] { #expect(r.contains(v), "\(k)=\(v)") } }
            #expect(out["note_hz"] == 110)
            #expect(out["unranged"] == 7)
            let mode = out["mode"]!
            #expect(mode == mode.rounded() && (0...3).contains(mode))
        }
    }

    @Test("different seeds give different results")
    func seedsDiffer() {
        var a = SplitMix64(seed: 1), b = SplitMix64(seed: 2)
        #expect(SoundRandomiser.randomise(params: params, ranges: ranges, discrete: discrete, using: &a)
                != SoundRandomiser.randomise(params: params, ranges: ranges, discrete: discrete, using: &b))
    }

    @Test("mutate moves each continuous key at most 0.10 of knob travel")
    func mutateBounded() {
        var rng = SplitMix64(seed: 3)
        for _ in 0..<500 {
            let out = SoundRandomiser.mutate(params: params, ranges: ranges, discrete: discrete, using: &rng)
            for key in ["body_decay", "coupling", "wire_freq"] {
                let c = ParamCurve.knobCurve(for: key)
                let before = ParamCurve.normalise(params[key]!, range: ranges[key]!, curve: c)
                let after = ParamCurve.normalise(out[key]!, range: ranges[key]!, curve: c)
                #expect(abs(after - before) <= 0.10 + 1e-9, "\(key)")
                #expect(ranges[key]!.contains(out[key]!))
            }
            #expect(out["note_hz"] == 110)
        }
    }

    @Test("mutate brings an out-of-range input back inside its range")
    func mutateClampsOutOfRangeInput() {
        var rng = SplitMix64(seed: 4)
        var p = params
        p["coupling"] = -3
        p["wire_freq"] = 99_999
        let out = SoundRandomiser.mutate(params: p, ranges: ranges, discrete: discrete, using: &rng)
        #expect(ranges["coupling"]!.contains(out["coupling"]!))
        #expect(ranges["wire_freq"]!.contains(out["wire_freq"]!))
        #expect(!out.values.contains { $0.isNaN })
    }

    @Test("mutate changes a discrete key in roughly 15% of rolls")
    func discreteMutateRate() {
        var rng = SplitMix64(seed: 5)
        var changed = 0
        for _ in 0..<1000 {
            let out = SoundRandomiser.mutate(params: params, ranges: ranges, discrete: discrete, using: &rng)
            if out["mode"] != params["mode"] { changed += 1 }
            #expect((0...3).contains(out["mode"]!))
        }
        #expect((100...200).contains(changed), "changed \(changed) of 1000")
    }

    @Test("roll dispatches on kind")
    func rollDispatch() {
        var a = SplitMix64(seed: 6), b = SplitMix64(seed: 6)
        #expect(SoundRandomiser.roll(.mutate, params: params, ranges: ranges, discrete: discrete, using: &a)
                == SoundRandomiser.mutate(params: params, ranges: ranges, discrete: discrete, using: &b))
    }

    @Test("every discrete param's label count matches its range", arguments: SynthEngines.all.map { $0.name })
    func discreteLabelsMatchRanges(name: String) throws {
        let engine = try #require(SynthEngines.all.first { $0.name == name })
        for (key, labels) in engine.discreteParams {
            let range = try #require(engine.paramRanges[key], "\(name).\(key) has no range")
            #expect(labels.count == Int(range.upperBound - range.lowerBound) + 1, "\(name).\(key)")
        }
    }
}
