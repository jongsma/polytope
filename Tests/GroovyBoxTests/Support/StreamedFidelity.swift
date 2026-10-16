import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Shared fidelity harness for streamed ports (B2-B5 spec, section 4):
/// streamed C++ hit vs the seeded Swift render, same params and seed.
enum StreamedFidelity {
    static let sr = 44100
    static let seed: UInt32 = StreamedEngines.calibrationSeed

    static func hitLength(_ e: any SynthEngine) -> Int { e.isTonal ? sr : sr / 2 }

    static func streamed(_ e: any SynthEngine, _ p: [String: Double], hz: Float = 0) -> [Float] {
        var gp = StreamedEngines.gdspParams(engine: e, params: p)
        let gain = gdsp_calibrate_seeded(e.streamKind, &gp, hz, Int32(sr), seed)
        let n = hitLength(e)
        var out = [Float](repeating: 0, count: n)
        out.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(e.streamKind, &gp, hz, gain, seed, Int32(sr), b.baseAddress!, Int32(n))
        }
        return out
    }

    static func reference(_ e: any SynthEngine, _ p: [String: Double], hz: Double? = nil) -> [Float] {
        var q = p
        if let hz { q["note_hz"] = hz }
        return e.render(sampleCount: hitLength(e), sampleRate: sr, params: q, seed: seed)
    }

    static func peak(_ x: [Float]) -> Float { x.map { abs($0) }.max() ?? 0 }

    static func relRMSdB(_ ref: [Float], _ got: [Float]) -> Float {
        var e: Double = 0, r: Double = 0
        for i in 0..<min(ref.count, got.count) {
            let d = Double(ref[i] - got[i]); e += d * d; r += Double(ref[i]) * Double(ref[i])
        }
        // Identical signals (including two silent ones, e.g. FM2Op serial
        // with op1_level 0) have no error at all.
        if e == 0 { return -.infinity }
        return Float(10 * log10(max(e, 1e-30) / max(r, 1e-30)))
    }

    /// Continuous keys: the engine's ranges minus its discrete params.
    static func continuousKeys(_ e: any SynthEngine) -> [String] {
        e.paramRanges.keys.filter { e.discreteParams[$0] == nil }.sorted()
    }

    /// Spec cases: defaults; each continuous key at min then max; two fixed
    /// random points; every value of each discrete param.
    static func cases(_ e: any SynthEngine) -> [(name: String, params: [String: Double])] {
        var out: [(String, [String: Double])] = [("defaults", e.defaultParams)]
        for k in continuousKeys(e) {
            let r = e.paramRanges[k]!
            var lo = e.defaultParams; lo[k] = r.lowerBound; out.append(("\(k) min", lo))
            var hi = e.defaultParams; hi[k] = r.upperBound; out.append(("\(k) max", hi))
        }
        for s in [UInt64(1), 2] {
            var rng = SplitMix64(seed: s)
            var p = e.defaultParams
            for k in continuousKeys(e) {
                let r = e.paramRanges[k]!
                p[k] = r.lowerBound + Double.random(in: 0...1, using: &rng) * (r.upperBound - r.lowerBound)
            }
            out.append(("random \(s)", p))
        }
        for (k, _) in e.discreteParams.sorted(by: { $0.key < $1.key }) {
            let r = e.paramRanges[k]!
            for v in Int(r.lowerBound)...Int(r.upperBound) {
                var p = e.defaultParams; p[k] = Double(v); out.append(("\(k)=\(v)", p))
            }
        }
        return out
    }

    /// Asserts that the C++ slot table of `kind` matches the Swift engine:
    /// one slot per continuous key, with its range, knob curve and LFO-target
    /// flag (`structural` keys are not targets, plan ruling 2), and the
    /// engine's tonal flag.
    static func checkSlotTable(_ engine: any SynthEngine, kind: Int32, structural: Set<String> = []) {
        let keys = continuousKeys(engine)
        #expect(Int(gdsp_slot_count(kind)) == keys.count, "\(engine.name): slot count")
        for s in 0..<Int(gdsp_slot_count(kind)) {
            let k = String(cString: gdsp_slot_key(kind, Int32(s)))
            guard let r = engine.paramRanges[k] else {
                Issue.record("\(engine.name): slot \(s) key \(k) has no Swift range"); continue
            }
            #expect(Double(gdsp_slot_lower(kind, Int32(s))) == Double(Float(r.lowerBound)), "\(k)")
            #expect(Double(gdsp_slot_upper(kind, Int32(s))) == Double(Float(r.upperBound)), "\(k)")
            #expect(Double(gdsp_slot_curve(kind, Int32(s))) == ParamCurve.knobCurve(for: k), "\(k)")
            #expect(gdsp_slot_is_target(kind, Int32(s)) == (structural.contains(k) ? 0 : 1), "\(k)")
        }
        #expect(gdsp_engine_is_tonal(kind) == (engine.isTonal ? 1 : 0), "\(engine.name): tonal flag")
    }

    /// Asserts that NaN, infinite and huge values in any continuous slot give
    /// a finite calibration gain and a finite hit (plan ruling 10).
    static func checkHostile(_ engine: any SynthEngine, kind: Int32) {
        let n = hitLength(engine)
        for bad: Float in [.nan, .infinity, -1e30, 1e30] {
            for slot in 0..<Int(gdsp_slot_count(kind)) {
                var p = StreamedEngines.gdspParams(engine: engine, params: engine.defaultParams)
                withUnsafeMutableBytes(of: &p.cont) { $0.bindMemory(to: Float.self)[slot] = bad }
                let g = gdsp_calibrate(kind, &p, 0, Int32(sr))
                var out = [Float](repeating: 0, count: n)
                _ = gdsp_render_hit(kind, &p, 0, g, seed, Int32(sr), &out, Int32(n))
                #expect(g.isFinite && out.allSatisfy { $0.isFinite }, "\(engine.name) slot \(slot) \(bad)")
            }
        }
    }

    /// Out-of-range discrete params render finite, and exactly as the
    /// nearest valid value (B4 ruling 4: the voice clamps at trigger).
    /// StreamedEngines.value clamps before packing, so this defends the C
    /// API against callers passing out-of-range values.
    static func checkHostileDiscrete(_ engine: any SynthEngine, kind: Int32) {
        let keys = StreamedEngines.entry(kind: kind)?.discreteKeys ?? []
        let n = hitLength(engine)
        func render(_ p: inout GDSPParams) -> [Float] {
            let g = gdsp_calibrate(kind, &p, 0, Int32(sr))
            var out = [Float](repeating: 0, count: n)
            _ = gdsp_render_hit(kind, &p, 0, g, seed, Int32(sr), &out, Int32(n))
            return out
        }
        for (k, key) in keys.enumerated() {
            let r = engine.paramRanges[key]!
            let lo = Int32(r.lowerBound), hi = Int32(r.upperBound)
            for (bad, edge) in [(Int32.min, lo), (lo - 1, lo), (hi + 1, hi), (Int32.max, hi)] {
                var p = StreamedEngines.gdspParams(engine: engine, params: engine.defaultParams)
                var q = p
                withUnsafeMutableBytes(of: &p.disc) { $0.bindMemory(to: Int32.self)[k] = bad }
                withUnsafeMutableBytes(of: &q.disc) { $0.bindMemory(to: Int32.self)[k] = edge }
                let a = render(&p), b = render(&q)
                #expect(a.allSatisfy { $0.isFinite }, "\(engine.name) \(key)=\(bad)")
                #expect(a == b, "\(engine.name) \(key)=\(bad) renders as \(edge)")
            }
        }
    }

    /// One hit of `engine` through `gdsp_render` in 512-frame blocks (track
    /// 0, centre pan), with a constant offset on `slot` from block
    /// `fromBlock` on. Returns the left channel of the whole hit.
    /// `trackName` only names the published track (drift is 0). `hz` > 0
    /// triggers the bass note of that pitch (its index in the published
    /// note table); 0 triggers without a note (tonal engines play C2).
    static func modulatedHit(_ engine: any SynthEngine, params p: [String: Double], slot: Int,
                             offset: Double, fromBlock: Int = 0, trackName: String? = nil,
                             hz: Float = 0) -> [Float] {
        let h = gdsp_create(Int32(sr))!
        defer { gdsp_destroy(h) }
        var s = StreamedEngines.setup(engine: engine, params: p, drift: 0, trackName: trackName ?? engine.name)
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = gdspRowTags(engine.streamKind)
        let blocks = (hitLength(engine) + 511) / 512
        var noteIndex: Int32 = -1
        if hz > 0 {
            guard let i = Const.bassNoteNames.firstIndex(where: { Float(Const.bassNotes[$0]!) == hz }) else {
                // Silence of the usual length, so a caller slicing the hit
                // fails its own expectations instead of trapping the process.
                Issue.record("modulatedHit: \(hz) Hz is not a bass note")
                return [Float](repeating: 0, count: blocks * 512)
            }
            noteIndex = Int32(i)
        }
        var out: [Float] = []
        for b in 0..<blocks {
            offsets[slot] = b >= fromBlock ? offset : 0
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: noteIndex,
                                         velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)] : []
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer {
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), $0.baseAddress, Int32(GDSP_SYNTH_SLOTS), tags, nil, 512)
                }
            }
            out += Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        }
        return out
    }

    /// Asserts the spec bound for one case.
    static func check(_ e: any SynthEngine, _ name: String, _ p: [String: Double], hz: Double? = nil) {
        let ref = reference(e, p, hz: hz)
        let got = streamed(e, p, hz: Float(hz ?? 0))
        let err = relRMSdB(ref, got)
        #expect(err <= -60, "\(e.name) \(name): rms err \(err) dB")
        let pr = peak(ref), pg = peak(got)
        if pr > 1e-6 {
            #expect(abs(20 * log10(pg / pr)) <= 0.1, "\(e.name) \(name): peak \(pg) vs \(pr)")
        }
    }
}
