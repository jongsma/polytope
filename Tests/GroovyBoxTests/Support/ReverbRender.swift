import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the reverb fixture tests: blocks through one C++
/// reverb unit (`gdsp_reverb_*`), driven as the track reverb lane drives it.
enum ReverbRender {
    typealias Render = TrackFXRender.Render

    /// One block. `params`: `.none` adopts nothing; `.some(nil)` adopts a
    /// nil-params config (nothing applied); `.some(dict)` adopts `dict`.
    /// `mod` is this block's offsets; `reset` resets the effect after the
    /// adoption (as the lane's reset); `silence` feeds zeros; `nan`
    /// puts a NaN into both channels at the block's last frame.
    struct Block {
        var frames: Int
        var params: [String: Double]?? = .none
        var mod: [ModTarget: Double] = [:]
        var reset = false
        var silence = false
        var nan = false
        /// A new snap epoch (see `DelayRender.Block.snapEpoch`).
        var snapEpoch: UInt32? = nil
    }

    /// A C++ render plus the unit's probe after every block.
    struct CppRender {
        var render: Render
        var probes: [GDSPReverbProbe]
    }

    /// The input for `blocks`: the track-FX test signal, zeroed in the
    /// `silence` blocks, a NaN at the last frame of the `nan` blocks.
    static func input(for blocks: [Block], seed: UInt64 = 0xE1) -> (l: [Float], r: [Float]) {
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

    /// The same blocks through one C++ unit of `type`; the input unchanged
    /// when the type has no C++ unit (yet).
    static func renderCpp(type: Int, sampleRate: Int = 44100, _ blocks: [Block],
                          input: (l: [Float], r: [Float])) -> CppRender {
        guard let u = gdsp_reverb_create(Int32(type), Int32(sampleRate)) else {
            return CppRender(render: Render(l: input.l, r: input.r, probes: []), probes: [])
        }
        defer { gdsp_reverb_destroy(u) }
        var out = CppRender(render: Render(l: [], r: [], probes: []), probes: [])
        var start = 0
        var epoch: UInt32 = 0
        for b in blocks {
            if case .some(let p) = b.params {
                if let e = b.snapEpoch { epoch = e }
                var cp = GDSPReverbParams(type: type, params: p)
                cp.snapEpoch = epoch
                gdsp_reverb_update(u, &cp)
            }
            if b.reset { gdsp_reverb_reset(u) }
            let n = max(0, b.frames)
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            let table = TrackFXRender.table(b.mod)
            gdsp_reverb_modulate(u, table.fxRow(track: 0))
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_reverb_process(u, lp.baseAddress, rp.baseAddress, Int32(n))
                }
            }
            withExtendedLifetime(table) {}
            out.render.l += l
            out.render.r += r
            var probe = GDSPReverbProbe()
            gdsp_reverb_probe(u, &probe)
            out.probes.append(probe)
            start += n
        }
        return out
    }

    /// The probe's slews as arrays.
    static func slews(_ p: GDSPReverbProbe) -> (currents: [Float], targets: [Float]) {
        let n = max(0, min(16, Int(p.slewCount)))
        let c = withUnsafeBytes(of: p.slewCurrent) { Array($0.bindMemory(to: Float.self).prefix(n)) }
        let t = withUnsafeBytes(of: p.slewTarget) { Array($0.bindMemory(to: Float.self).prefix(n)) }
        return (c, t)
    }

    /// 0.5 s of input with `params` adopted on the first block, then
    /// `seconds` of silence, in blocks of 512.
    static func longTail(type: Int, params: [String: Double], seconds: Double = 10,
                         sampleRate: Int = 44100) -> [Block] {
        let inputBlocks = Int((0.5 * Double(sampleRate) / 512).rounded(.up))
        let silentBlocks = Int((seconds * Double(sampleRate) / 512).rounded(.up))
        var blocks = [Block(frames: 512, params: .some(params))]
        blocks += (1..<inputBlocks).map { _ in Block(frames: 512) }
        blocks += (0..<silentBlocks).map { _ in Block(frames: 512, silence: true) }
        return blocks
    }

    /// The UI's params dict for `type` at its defaults (`TrackFXUIState`).
    static func defaults(type: Int, _ edit: (inout TrackFXUIState) -> Void = { _ in }) -> [String: Double] {
        var fx = TrackFXUIState()
        fx.reverbType = Double(type)
        edit(&fx)
        return fx.reverbParams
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
    /// frame `from` (the reverb really engaged).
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

extension ReverbRender.CppRender {
    /// The slews' currents after every block (empty for a type without
    /// slews).
    var slewCurrents: [[Float]] { probes.map { ReverbRender.slews($0).currents } }
    /// The slews' targets after every block.
    var slewTargets: [[Float]] { probes.map { ReverbRender.slews($0).targets } }
    /// The ramped-targets flag after every block.
    var ramped: [Bool] { probes.map { $0.rampedTargets != 0 } }
}

// MARK: fixtures (post-migration clean-up A)

extension ReverbRender.Block: FixtureBlock {
    var fixtureFrames: Int { frames }
    var fixtureAdopts: String? {
        let epoch = snapEpoch.map { "epoch=\($0)" } ?? ""
        let p = FixtureCanon.params(params)
        if p == nil && epoch.isEmpty { return nil }
        return (p ?? "-") + epoch
    }
    var fixtureSettings: [String: Double]? { if case .some(.some(let p)) = params { return p } else { return nil } }
    var fixtureFlags: String { [reset ? "reset" : "", nan ? "nan" : ""].filter { !$0.isEmpty }.joined(separator: ",") }
    /// Silence is continuous: an event where it starts or stops.
    var fixtureModKey: String { (silence ? "silence;" : "") + FixtureCanon.mod(mod) }
}

extension ReverbRender {
    /// The C++ render against its `reverb` fixture.
    static func expectFixture(type: Int, sampleRate: Int = 44100, _ blocks: [Block], input: (l: [Float], r: [Float]),
                              cpp: Render, _ label: String, capture: FixtureCapture = .standard,
                              allow: FixtureAllow? = nil, family: String = "reverb", unit: String = "reverb",
                              function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        Fixture.expect(family, TrackFXRender.fixtureKey(function, label), l: cpp.l, r: cpp.r,
                       made: TrackFXRender.made(unit: unit, type: type, sampleRate: sampleRate, blocks: blocks,
                                                  input: input, notes: label),
                       capture: capture, input: input, allow: allow,
                       sourceLocation: sourceLocation)
    }

    /// A table pin as a fixture (mono series).
    static func expectTable(_ key: String, cpp: [Float], description: String, type: Int,
                            capture: FixtureCapture = .whole, sourceLocation: SourceLocation = #_sourceLocation) {
        TrackFXRender.expectTable("reverb", key, cpp: cpp, description: description, type: type,
                                    capture: capture, sourceLocation: sourceLocation)
    }
}
