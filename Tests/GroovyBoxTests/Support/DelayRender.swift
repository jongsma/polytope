import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the delay fixture tests: blocks through one C++ delay
/// unit (`gdsp_delay_*`), driven as the track delay lane drives it.
enum DelayRender {
    typealias Render = TrackFXRender.Render

    /// One block. `params`: `.none` adopts nothing; `.some(nil)` adopts a
    /// nil-params config (nothing applied); `.some(dict)` adopts `dict`.
    /// `mod` is this block's offsets; `reset` resets the effect after the
    /// adoption (as the lane's reset); `silence` feeds zeros; `nan`
    /// puts a NaN into both channels at the block's last frame (so the next
/// block starts on a poisoned line and the per-block flush runs).
    struct Block {
        var frames: Int
        var params: [String: Double]?? = .none
        var mod: [ModTarget: Double] = [:]
        var reset = false
        var silence = false
        var nan = false
        /// Publishes before `params` that the reader never adopts (a
        /// TripleBuffer flurry): each is prepared against the previous
        /// publish, so the adopted config carries the newest bank.
        var flurry: [[String: Double]] = []
        /// A new snap epoch carried by this block's `params` and every later
        /// one (knob length glide, ruling 14): a changed epoch marks the
        /// unit fresh at adoption (`gdsp_delay_update`).
        var snapEpoch: UInt32? = nil
    }

    /// A C++ render plus the unit's probe after every block.
    struct CppRender {
        var render: Render
        var probes: [GDSPDelayProbe]
    }

    /// The input for `blocks`: the track-FX test signal, zeroed in the
    /// `silence` blocks.
    static func input(for blocks: [Block], seed: UInt64 = 0xD1) -> (l: [Float], r: [Float]) {
        var input = TrackFXRender.input(frames: blocks.reduce(0) { $0 + max(0, $1.frames) }, seed: seed)
        var start = 0
        for b in blocks {
            let n = max(0, b.frames)
            if b.silence {
                for i in start..<(start + n) { input.l[i] = 0; input.r[i] = 0 }
            }
            if b.nan && n > 0 {
                input.l[start + n - 1] = .nan
                input.r[start + n - 1] = .nan
            }
            start += n
        }
        return input
    }

    /// The Per-Band bank C++ needs for `params` when the lane's prepare
    /// builds one (`previous`: the last published params): a band count
    /// other than the default 3 at the first publish, or a changed count
    /// later (the count's `Int` conversion saturating).
    static func bank(type: Int, _ params: [String: Double], previous: [String: Double]?,
                     sampleRate: Int) -> OpaquePointer? {
        guard type == 3 else { return nil }
        func count(_ p: [String: Double]) -> Int {
            max(2, min(4, GDSPDelayParams.saturatingInt(p["dl_bands"] ?? 3)))
        }
        let n = count(params)
        if let previous {
            guard count(previous) != n else { return nil }
        } else {
            guard n != 3 else { return nil }
        }
        return gdsp_delay_bank_create(Int32(n), Int32(sampleRate))
    }

    /// The same blocks through one C++ unit of `type`.
    static func renderCpp(type: Int, sampleRate: Int = 44100, _ blocks: [Block],
                          input: (l: [Float], r: [Float]),
                          sourceLocation: SourceLocation = #_sourceLocation) -> CppRender {
        guard let d = gdsp_delay_create(Int32(type), Int32(sampleRate)) else {
            Issue.record("gdsp_delay_create(\(type), \(sampleRate)) failed", sourceLocation: sourceLocation)
            return CppRender(render: Render(l: input.l, r: input.r, probes: []), probes: [])
        }
        defer { gdsp_delay_destroy(d) }
        var banks: [OpaquePointer] = []
        defer { for b in banks { gdsp_delay_bank_destroy(b) } }
        var previous: [String: Double]?
        var bank: OpaquePointer?
        var epoch: UInt32 = 0
        var out = CppRender(render: Render(l: [], r: [], probes: []), probes: [])
        var start = 0
        for b in blocks {
            for p in b.flurry {
                if let fresh = Self.bank(type: type, p, previous: previous, sampleRate: sampleRate) {
                    banks.append(fresh)
                    bank = fresh
                }
                previous = p
            }
            if case .some(let p) = b.params {
                if let p, let fresh = Self.bank(type: type, p, previous: previous, sampleRate: sampleRate) {
                    banks.append(fresh)
                    bank = fresh
                }
                if let e = b.snapEpoch { epoch = e }
                var cp = GDSPDelayParams(type: type, params: p, bank: bank)
                cp.snapEpoch = epoch
                gdsp_delay_update(d, &cp)
                if p != nil { previous = p }
            }
            if b.reset { gdsp_delay_reset(d) }
            let n = max(0, b.frames)
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            let table = TrackFXRender.table(b.mod)
            gdsp_delay_modulate(d, table.fxRow(track: 0))
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_delay_process(d, lp.baseAddress, rp.baseAddress, Int32(n))
                }
            }
            withExtendedLifetime(table) {}
            out.render.l += l
            out.render.r += r
            var probe = GDSPDelayProbe()
            gdsp_delay_probe(d, &probe)
            out.probes.append(probe)
            start += n
        }
        return out
    }

    /// 0.5 s of input with `params` adopted on the first block, then 10 s of
    /// silence, in blocks of 512.
    static func longTail(type: Int, params: [String: Double], seconds: Double = 10,
                         sampleRate: Int = 44100) -> [Block] {
        let inputBlocks = Int((0.5 * Double(sampleRate) / 512).rounded(.up))
        let silentBlocks = Int((seconds * Double(sampleRate) / 512).rounded(.up))
        var blocks = [Block(frames: 512, params: .some(params))]
        blocks += (1..<inputBlocks).map { _ in Block(frames: 512) }
        blocks += (0..<silentBlocks).map { _ in Block(frames: 512, silence: true) }
        return blocks
    }

    /// Peak |a - b| in dB re 1.0 over both channels from frame `from`
    /// (-inf when equal).
    static func peakDiffDB(_ out: Render, _ input: (l: [Float], r: [Float]), from: Int = 0) -> Double {
        var peak: Double = 0
        for i in from..<out.l.count {
            peak = max(peak, abs(Double(out.l[i]) - Double(input.l[i])), abs(Double(out.r[i]) - Double(input.r[i])))
        }
        return peak == 0 ? -.infinity : 20 * log10(peak)
    }

    /// The wet output differs from the dry input by more than -40 dB from
    /// frame `from` (the delay really engaged).
    static func engaged(_ out: Render, _ input: (l: [Float], r: [Float]), from: Int = 0) -> Bool {
        peakDiffDB(out, input, from: from) > -40
    }

    /// Peak level in dB of the output from frame `from` (the tail).
    static func peakDB(_ out: Render, from: Int) -> Double {
        var peak: Double = 0
        for i in from..<out.l.count { peak = max(peak, abs(Double(out.l[i])), abs(Double(out.r[i]))) }
        return peak == 0 ? -.infinity : 20 * log10(peak)
    }

    /// Every sample from frame `from` on is finite.
    static func finite(_ out: Render, from: Int = 0) -> Bool {
        for i in from..<out.l.count where !out.l[i].isFinite || !out.r[i].isFinite { return false }
        return true
    }

    /// The first frame of block `index`.
    static func frameOffset(_ blocks: [Block], block index: Int) -> Int {
        blocks.prefix(index).reduce(0) { $0 + max(0, $1.frames) }
    }
}

// MARK: fixtures (post-migration clean-up A)

extension DelayRender.Block: FixtureBlock {
    var fixtureFrames: Int { frames }
    var fixtureAdopts: String? {
        let flurryText = flurry.isEmpty ? "" : "flurry[" + flurry.map(FixtureCanon.params).joined(separator: "|") + "]"
        let epoch = snapEpoch.map { "epoch=\($0)" } ?? ""
        let p = FixtureCanon.params(params)
        if p == nil && flurryText.isEmpty && epoch.isEmpty { return nil }
        return (p ?? "-") + flurryText + epoch
    }
    var fixtureSettings: [String: Double]? { if case .some(.some(let p)) = params { return p } else { return nil } }
    var fixtureFlags: String { [reset ? "reset" : "", nan ? "nan" : ""].filter { !$0.isEmpty }.joined(separator: ",") }
    /// Silence is continuous: an event where it starts or stops.
    var fixtureModKey: String { (silence ? "silence;" : "") + FixtureCanon.mod(mod) }
}

extension DelayRender {
    /// The C++ render against its `delay` fixture.
    static func expectFixture(type: Int, sampleRate: Int = 44100, _ blocks: [Block], input: (l: [Float], r: [Float]),
                              cpp: Render, _ label: String, capture: FixtureCapture = .standard,
                              allow: FixtureAllow? = nil, family: String = "delay", unit: String = "delay",
                              function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        Fixture.expect(family, TrackFXRender.fixtureKey(function, label), l: cpp.l, r: cpp.r,
                       made: TrackFXRender.made(unit: unit, type: type, sampleRate: sampleRate, blocks: blocks,
                                                  input: input, notes: label),
                       capture: capture, input: input, allow: allow,
                       sourceLocation: sourceLocation)
    }
}
