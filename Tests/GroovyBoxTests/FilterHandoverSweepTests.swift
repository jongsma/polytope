import Testing
import Foundation
import GroovyDSP
import os
@testable import GroovyBox

/// Diagnostic sweep of every filter MODEL handover (filter handover
/// research, `docs/plans/2026-10-30-filter-handover-research.md`). Not a
/// bar: it runs only with `GROOVY_HANDOVER_SWEEP=1` and writes CSV files
/// under `GROOVY_HANDOVER_OUT` (default `/tmp/handover-sweep`) for
/// offline analysis.
///
/// Every ordered pair of SVF / LADDER / CLIP / DIODE at every TYPE and
/// SLOPE, FREQ 60 / 110 / 440 / 1760 / 5000 Hz, RES 12 / 15 / 16.6 / 16.8 /
/// 17 / 17.6 / 18.5 / 20 (16.6 / 16.8: just above the oscillation point,
/// where the DIODE seed limit changes regime), switched after 3 s of a 6 s render; the free ring (silence
/// in) and the 130 BPM kick-and-hat loop. Per handover: the oscillating
/// handover bars (`screamModelSwitchWhileOscillating`: peak over the larger
/// steady peak, worst 10 ms RMS under the quieter steady level), plus the
/// diagnostics the research needs: where and how long the dip is, the same
/// dip time-aligned against the two steady renders (so a source that is
/// still ringing up, or a loop's own gaps, do not read as a handover dip),
/// the source's level before the switch against its level at the end, and
/// zero-crossing pitch estimates of the source, the post-switch output and
/// the destination. `dipQuietDb` is the time-aligned dip under the quieter
/// of the two steady renders (a steady level difference between the
/// engines does not read as a dip there; `dipAlignedDb`, re the louder,
/// does). `measure` is shared with `ScreamFilterTests.diodeSeedBandDips`. A 10 ms RMS trace around the switch goes to a second
/// file.
///
/// Narrow the sweep with `GROOVY_HANDOVER_FREQS`, `_RES`, `_COND` (`free`,
/// `loop`), `_TYPES`, `_SLOPES` (comma lists), e.g.
/// `GROOVY_HANDOVER_SWEEP=1 GROOVY_HANDOVER_FREQS=110 GROOVY_HANDOVER_RES=18.5
/// swift test --filter FilterHandoverSweep`.
@Suite("Filter handover sweep", .serialized)
struct FilterHandoverSweepTests {
    typealias T = FilterTest
    enum Engine: Int, CaseIterable {
        case svf, ladder, clip, diode
        var name: String { ["SVF", "LADDER", "CLIP", "DIODE"][rawValue] }
    }
    static let typeNames = ["LP", "HP", "BP", "NOTCH"]

    static func params(_ e: Engine, type: Int32, slope: Int32, freq: Float, res: Float) -> GDSPFilterParams {
        switch e {
        case .svf: return T.params(type: type, cutoff: freq, res: res, slope: slope)
        case .ladder: return T.params(type: type, cutoff: freq, res: res, model: Int32(GDSP_FILTER_MODEL_LADDER), slope: slope)
        case .clip: return ScreamFilterTests.scr(ScreamFilterTests.clip, type: type, slope: slope, cutoff: freq, res: res)
        case .diode: return ScreamFilterTests.scr(ScreamFilterTests.diode, type: type, slope: slope, cutoff: freq, res: res)
        }
    }

    /// One render on a fresh bank. The research's prototype variants were
    /// selected here through a test-only `gdsp_debug_filter_handover_mode`
    /// (`GROOVY_HANDOVER_MODE`), which only exists with the prototype diff
    /// applied (research doc, section 8); the shipped harness measures the
    /// shipped code.
    static func render(_ x: [Float], params: GDSPFilterParams,
                       schedule: ((Int) -> GDSPFilterParams)? = nil) -> [Float] {
        T.render(x, params: params, bank: FilterBank(sampleRate: T.sr), schedule: schedule)
    }

    static let win = 441  // 10 ms
    /// `GROOVY_HANDOVER_WINPERIOD=1`: dip windows of at least one period of
    /// FREQ (10 ms covers 0.6 of a 60 Hz period, and a window that short
    /// reads -6...+2 dB with its position on the cycle).
    static let winPeriod = ProcessInfo.processInfo.environment["GROOVY_HANDOVER_WINPERIOD"] == "1"
    static func window(_ freq: Float) -> Int { winPeriod ? max(win, Int((Float(T.sr) / freq).rounded(.up))) : win }
    static let seconds = 6
    static let switchBlock = 3 * T.sr / 512
    static var switchAt: Int { switchBlock * 512 }

    /// RMS (dB) of every `win`-sample window of `y` from `start`.
    static func trace(_ y: [Float], from start: Int, win: Int = win) -> [Float] {
        var out: [Float] = []
        var t = start
        while t + win <= y.count {
            var s: Float = 0
            for i in t..<(t + win) { s += y[i] * y[i] }
            out.append(20 * log10(max((s / Float(win)).squareRoot(), 1e-12)))
            t += win
        }
        return out
    }

    /// Zero-crossing frequency estimate over `x[a..<b]`.
    static func zcHz(_ x: [Float], _ a: Int, _ b: Int) -> Float {
        var n = 0
        var first = -1, last = -1
        for i in (a + 1)..<b where (x[i - 1] < 0) != (x[i] < 0) {
            if first < 0 { first = i }
            last = i
            n += 1
        }
        guard n >= 2 else { return 0 }
        return Float(n - 1) * Float(T.sr) / (2 * Float(last - first))
    }

    struct Row {
        var cond: String, type: Int32, slope: Int32, freq: Float, res: Float, from: Engine, to: Engine
        var peakDb: Float = 0, peakAtMs: Float = 0
        var dipDb: Float = 0, dipAtMs: Float = 0, dipLenMs: Float = 0
        var dipAlignedDb: Float = 0, dipAlignedAtMs: Float = 0, dipAlignedLenMs: Float = 0
        var dipQuietDb: Float = 0, dipQuietLenMs: Float = 0
        var srcPreDb: Float = 0, srcEndDb: Float = 0, dstEndDb: Float = 0
        var f0Src: Float = 0, f0Post: Float = 0, f0Dst: Float = 0
        var aPeak: Float = 0, bPeak: Float = 0, yPeak: Float = 0
        var csv: String {
            [cond, Self.name(type: type), slope == 1 ? "24" : "12", "\(freq)", "\(res)", from.name, to.name,
             peakDb, peakAtMs, dipDb, dipAtMs, dipLenMs, dipAlignedDb, dipAlignedAtMs, dipAlignedLenMs,
             srcPreDb, srcEndDb, dstEndDb, f0Src, f0Post, f0Dst, aPeak, bPeak, yPeak, dipQuietDb, dipQuietLenMs]
                .map { "\($0)" }.joined(separator: ",")
        }
        static func name(type: Int32) -> String { FilterHandoverSweepTests.typeNames[Int(type)] }
        static let header = "cond,type,slope,freq,res,from,to,peakDb,peakAtMs,dipDb,dipAtMs,dipLenMs,dipAlignedDb," +
            "dipAlignedAtMs,dipAlignedLenMs,srcPreDb,srcEndDb,dstEndDb,f0Src,f0Post,f0Dst,aPeak,bPeak,yPeak," +
            "dipQuietDb,dipQuietLenMs"
    }

    /// Worst value, its window index, and the length of the run of windows
    /// at or under `bar` that contains it.
    static func worst(_ d: [Float], bar: Float) -> (Float, Int, Int) {
        guard let (i, v) = d.enumerated().min(by: { $0.element < $1.element }) else { return (0, 0, 0) }
        var lo = i, hi = i
        while lo > 0 && d[lo - 1] <= bar { lo -= 1 }
        while hi + 1 < d.count && d[hi + 1] <= bar { hi += 1 }
        return (v, i, v <= bar ? hi - lo + 1 : 0)
    }

    static func measure(_ x: [Float], cond: String, type: Int32, slope: Int32, freq: Float, res: Float,
                        steady: [[Float]], from: Engine, to: Engine) -> (Row, String) {
        let a = steady[from.rawValue], b = steady[to.rawValue]
        let pa = params(from, type: type, slope: slope, freq: freq, res: res)
        let pb = params(to, type: type, slope: slope, freq: freq, res: res)
        let y = render(x, params: pa, schedule: { k in k < switchBlock ? pa : pb })
        let at = switchAt
        var r = Row(cond: cond, type: type, slope: slope, freq: freq, res: res, from: from, to: to)
        let tail = at...
        r.aPeak = ScreamFilterTests.peak(a[tail]); r.bPeak = ScreamFilterTests.peak(b[tail])
        let yAbs = y[tail].map { abs($0) }
        let (yi, yp) = yAbs.enumerated().max(by: { $0.element < $1.element }) ?? (0, 0)
        r.yPeak = yp
        r.peakDb = 20 * log10(max(yp, 1e-12) / max(r.aPeak, r.bPeak, 1e-12))
        r.peakAtMs = Float(yi) * 1000 / Float(T.sr)
        let half = T.sr / 2
        r.srcPreDb = rmsDb(Array(a[(at - half)..<at]))
        r.srcEndDb = rmsDb(Array(a.suffix(half)))
        r.dstEndDb = rmsDb(Array(b.suffix(half)))
        let quiet = min(r.srcEndDb, r.dstEndDb)
        let w = window(freq), wMs = Float(w) * 1000 / Float(T.sr)
        let ty = trace(y, from: at, win: w), ta = trace(a, from: at, win: w), tb = trace(b, from: at, win: w)
        let dClassic = ty.map { $0 - quiet }
        let (dv, di, dl) = worst(dClassic, bar: -3)
        r.dipDb = dv; r.dipAtMs = Float(di) * wMs; r.dipLenMs = Float(dl) * wMs
        let dAligned = (0..<ty.count).map { ty[$0] - max(ta[$0], tb[$0]) }
        let (av, ai, al) = worst(dAligned, bar: -3)
        r.dipAlignedDb = av; r.dipAlignedAtMs = Float(ai) * wMs; r.dipAlignedLenMs = Float(al) * wMs
        // The same, re the quieter of the two steady renders in each window:
        // a steady level difference between the engines does not read as a
        // dip here, only output under both.
        let dQuiet = (0..<ty.count).map { ty[$0] - min(ta[$0], tb[$0]) }
        let (qv, _, ql) = worst(dQuiet, bar: -3)
        r.dipQuietDb = qv; r.dipQuietLenMs = Float(ql) * wMs
        r.f0Src = zcHz(a, at - T.sr / 10, at)
        r.f0Post = zcHz(y, at + T.sr / 20, at + T.sr * 3 / 20)
        r.f0Dst = zcHz(b, b.count - T.sr / 10, b.count)
        // Trace: 300 ms before to 1 s after the switch, y / a / b.
        let pre = 30, post = 100
        let t0 = at - pre * win
        let ty2 = trace(Array(y[t0..<(at + post * win)]), from: 0)
        let ta2 = trace(Array(a[t0..<(at + post * win)]), from: 0)
        let tb2 = trace(Array(b[t0..<(at + post * win)]), from: 0)
        let traceLine = ([cond, Row.name(type: type), slope == 1 ? "24" : "12", "\(freq)", "\(res)", from.name, to.name]
                         + ty2.map { String(format: "%.2f", $0) } + ta2.map { String(format: "%.2f", $0) }
                         + tb2.map { String(format: "%.2f", $0) }).joined(separator: ",")
        return (r, traceLine)
    }

    static func envList(_ key: String, _ def: [Float]) -> [Float] {
        guard let s = ProcessInfo.processInfo.environment[key] else { return def }
        return s.split(separator: ",").compactMap { Float($0.trimmingCharacters(in: .whitespaces)) }
    }

    @Test("sweep every MODEL handover (diagnostic, GROOVY_HANDOVER_SWEEP=1)")
    func sweep() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GROOVY_HANDOVER_SWEEP"] == "1" else { return }
        let outDir = env["GROOVY_HANDOVER_OUT"] ?? "/tmp/handover-sweep"
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let freqs = Self.envList("GROOVY_HANDOVER_FREQS", [60, 110, 220, 440, 880, 1760, 5000])
        let ress = Self.envList("GROOVY_HANDOVER_RES", [12, 15, 16.6, 16.8, 17, 17.6, 18.5, 20])
        let types = Self.envList("GROOVY_HANDOVER_TYPES", [0, 1, 2, 3]).map { Int32($0) }
        let slopes = Self.envList("GROOVY_HANDOVER_SLOPES", [0, 1]).map { Int32($0) }
        let conds = (env["GROOVY_HANDOVER_COND"] ?? "free,loop").split(separator: ",").map(String.init)
        let tag = env["GROOVY_HANDOVER_TAG"] ?? "base"

        let silence = [Float](repeating: 0, count: Self.seconds * T.sr)
        // The 130 BPM kick-and-hat loop, 6 s long (13 beats).
        // The 130 BPM kick-and-hat loop, offset 100 ms so the switch (block
        // 258, 2.995 s) lands 126 ms after a kick and 105 ms before the hat
        // (unshifted, the hat at beat 6.5 falls on the switch sample).
        let shifted = [Float](repeating: 0, count: T.sr / 10) + ScreamFilterTests.loop(hat: true, beats: 13, tail: 0)
        let loop = Array(shifted.prefix(silence.count))
            + [Float](repeating: 0, count: max(0, silence.count - shifted.count))

        struct Combo { let cond: String; let type: Int32; let slope: Int32; let freq: Float; let res: Float }
        let combos: [Combo] = {
            var all: [Combo] = []
            for c in conds { for t in types { for s in slopes { for f in freqs { for r in ress {
                all.append(Combo(cond: c, type: t, slope: s, freq: f, res: r))
            } } } } }
            return all
        }()

        let collected = OSAllocatedUnfairLock(initialState: (rows: [Row](), traces: [String]()))
        DispatchQueue.concurrentPerform(iterations: combos.count) { i in
            let c = combos[i]
            let x = c.cond == "loop" ? loop : silence
            let steady = Engine.allCases.map {
                Self.render(x, params: Self.params($0, type: c.type, slope: c.slope, freq: c.freq, res: c.res))
            }
            var local: [Row] = [], localT: [String] = []
            for from in Engine.allCases {
                for to in Engine.allCases where to != from {
                    let (r, t) = Self.measure(x, cond: c.cond, type: c.type, slope: c.slope, freq: c.freq, res: c.res,
                                              steady: steady, from: from, to: to)
                    local.append(r); localT.append(t)
                }
            }
            let newRows = local, newTraces = localT
            collected.withLock { $0.rows += newRows; $0.traces += newTraces }
        }
        let (rows, traces) = collected.withLock { ($0.rows, $0.traces) }
        let csv = ([Row.header] + rows.map(\.csv)).joined(separator: "\n") + "\n"
        try csv.write(toFile: "\(outDir)/rows-\(tag).csv", atomically: true, encoding: .utf8)
        try (traces.joined(separator: "\n") + "\n").write(toFile: "\(outDir)/traces-\(tag).csv", atomically: true,
                                                          encoding: .utf8)
        let misses = rows.filter { $0.peakDb > 1 || $0.dipDb < -3 }
        print("handover sweep \(tag): \(rows.count) handovers, \(misses.count) miss a bar (peak > +1 or dip < -3)")
        let audible = rows.filter { min($0.srcPreDb, $0.dstEndDb) >= -40 }
        let audibleMisses = audible.filter { $0.peakDb > 1 || $0.dipDb < -3 }
        print("handover sweep \(tag): \(audibleMisses.count) miss a bar of \(audible.count) audible (-40 dBFS floor)")
    }

    /// Diagnostic (DIODE seed limit research, `docs/plans/2026-10-31-diode-seed-limit-research.md`):
    /// the DIODE's free ring-up from dither on silence, LP 24 (y4 units), as
    /// the y4 RMS per second of a 12 s render, per FREQ and RES just above the
    /// oscillation point. Prints `ringup:` lines; runs only with
    /// `GROOVY_DIODE_RINGUP=1`. The growth rate in dB/s scales with FREQ (RES
    /// 16.6: 1.3 dB/s at 60 Hz, 9.6 at 440, 37 at 1760), which is why a seed
    /// that is off by X dB costs a dip or burst lasting X / rate: hundreds of
    /// ms at 110 Hz, a few ms at 880 Hz.
    @Test("DIODE free-ring ring-up time (diagnostic, GROOVY_DIODE_RINGUP=1)")
    func diodeRingUp() throws {
        guard ProcessInfo.processInfo.environment["GROOVY_DIODE_RINGUP"] == "1" else { return }
        let secs = 12
        let silence = [Float](repeating: 0, count: secs * T.sr)
        print("ringup: freq res | y4 RMS dBFS per second (DIODE LP 24 on silence, dither start)")
        for res: Float in [16.6, 16.8, 17, 17.3, 17.6] {
            for freq: Float in [60, 110, 220, 440, 880, 1760] {
                let y = Self.render(silence, params: Self.params(.diode, type: 0, slope: 1, freq: freq, res: res))
                var line = "ringup: \(freq) \(res) |"
                for s in 0..<secs { line += String(format: " %6.1f", rmsDb(Array(y[(s * T.sr)..<((s + 1) * T.sr)]))) }
                print(line)
            }
        }
    }

    /// Raw float32 dumps of named handovers for offline analysis: y (the
    /// handover), a (the source's steady render) and b (the destination's),
    /// 0.2 s before to 1.5 s after the switch, 32-bit little-endian floats.
    /// `GROOVY_HANDOVER_DUMP` is a `;`-separated list of
    /// `cond:type:slope:freq:res:from:to` (type LP / HP / BP / NOTCH, slope
    /// 12 / 24, engines SVF / LADDER / CLIP / DIODE).
    @Test("dump named handovers (diagnostic, GROOVY_HANDOVER_DUMP=...)")
    func dump() throws {
        let env = ProcessInfo.processInfo.environment
        guard let spec = env["GROOVY_HANDOVER_DUMP"] else { return }
        let outDir = env["GROOVY_HANDOVER_OUT"] ?? "/tmp/handover-sweep"
        try FileManager.default.createDirectory(atPath: "\(outDir)/dump", withIntermediateDirectories: true)
        let silence = [Float](repeating: 0, count: Self.seconds * T.sr)
        // The 130 BPM kick-and-hat loop, offset 100 ms so the switch (block
        // 258, 2.995 s) lands 126 ms after a kick and 105 ms before the hat
        // (unshifted, the hat at beat 6.5 falls on the switch sample).
        let shifted = [Float](repeating: 0, count: T.sr / 10) + ScreamFilterTests.loop(hat: true, beats: 13, tail: 0)
        let loop = Array(shifted.prefix(silence.count))
            + [Float](repeating: 0, count: max(0, silence.count - shifted.count))
        func engine(_ s: String) -> Engine { Engine.allCases.first { $0.name == s }! }
        for item in spec.split(separator: ";") {
            let f = item.split(separator: ":").map(String.init)
            // An optional 8th field names the destination's type (a TYPE +
            // MODEL change), else the destination keeps the source's.
            guard f.count == 7 || f.count == 8, let type = Self.typeNames.firstIndex(of: f[1]),
                  let freq = Float(f[3]), let res = Float(f[4]),
                  let toType = Self.typeNames.firstIndex(of: f.count == 8 ? f[7] : f[1]) else {
                Issue.record("bad dump spec \(item)"); continue
            }
            let slope: Int32 = f[2] == "24" ? 1 : 0
            let from = engine(f[5]), to = engine(f[6])
            let x = f[0] == "loop" ? loop : silence
            let pa = Self.params(from, type: Int32(type), slope: slope, freq: freq, res: res)
            let pb = Self.params(to, type: Int32(toType), slope: slope, freq: freq, res: res)
            let a = Self.render(x, params: pa), b = Self.render(x, params: pb)
            let y = Self.render(x, params: pa, schedule: { k in k < Self.switchBlock ? pa : pb })
            let lo = Self.switchAt - T.sr / 5, hi = Self.switchAt + T.sr * 3 / 2
            let name = f.joined(separator: "_")
            for (tag, v) in [("y", y), ("a", a), ("b", b)] {
                let d = Array(v[lo..<hi]).withUnsafeBufferPointer { Data(buffer: $0) }
                try d.write(to: URL(fileURLWithPath: "\(outDir)/dump/\(name)_\(tag).f32"))
            }
        }
    }
}
