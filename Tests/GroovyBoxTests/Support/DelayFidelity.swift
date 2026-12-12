import Foundation
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the delay fidelity tests (FX to C++ item 2): the same
/// blocks through one Swift `DelayEffect` (the reference, driven exactly as
/// `DelayProcessor` drives it) and through one C++ unit (`gdsp_delay_*`).
enum DelayFidelity {
    typealias Render = TrackFXFidelity.Render

    /// One block. `params`: `.none` adopts nothing; `.some(nil)` adopts a
    /// nil-params config (nothing applied); `.some(dict)` adopts `dict`.
    /// `mod` is this block's offsets; `reset` resets the effect after the
    /// adoption (as `DelayProcessor.reset`); `silence` feeds zeros; `nan`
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
        /// TripleBuffer flurry): each is `prepare`d against the previous
        /// publish, so the adopted config carries the newest bank.
        var flurry: [[String: Double]] = []
        /// A new snap epoch carried by this block's `params` and every later
        /// one (knob length glide, ruling 14): on both sides a changed epoch
        /// marks the effect fresh at adoption (`markFresh` /
        /// `gdsp_delay_update`).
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
        var input = TrackFXFidelity.input(frames: blocks.reduce(0) { $0 + max(0, $1.frames) }, seed: seed)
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

    /// The Per-Band bank C++ needs for `params` when Swift's `prepare` would
    /// build one (`previous`: the last published params), as
    /// `PerBandDelay.prepare` decides it (the band count through Swift's
    /// `Int` where defined, saturating where Swift traps).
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

    /// The Swift reference: `DelayProcessor.makeEffect`, `prepare` against
    /// the previous params (the previous prepared carried forward), then
    /// `updateParams(_:prepared:)`, `applyModulation` and `process`.
    static func renderSwift(type: Int, sampleRate: Int = 44100, _ blocks: [Block],
                            input: (l: [Float], r: [Float]),
                            afterBlock: ((any DelayEffect) -> Void)? = nil) -> Render {
        guard let effect = DelayProcessor.makeEffect(type: type, sampleRate: sampleRate) else {
            return Render(l: input.l, r: input.r, probes: [])
        }
        var previous: [String: Double]?
        var prepared: AnyObject?
        var epoch: UInt32 = 0, appliedEpoch: UInt32 = 0, epochSeen = false
        var out = Render(l: [], r: [], probes: [])
        var start = 0
        for b in blocks {
            for p in b.flurry {
                if let fresh = Swift.type(of: effect).prepare(p, previous: previous, sampleRate: sampleRate) {
                    prepared = fresh
                }
                previous = p
            }
            if case .some(let p) = b.params, let p {
                if let fresh = Swift.type(of: effect).prepare(p, previous: previous, sampleRate: sampleRate) {
                    prepared = fresh
                }
                if let e = b.snapEpoch { epoch = e }
                // DelayProcessor.applyAdopted: a new epoch marks the effect fresh.
                if !epochSeen { epochSeen = true } else if epoch != appliedEpoch { effect.markFresh() }
                appliedEpoch = epoch
                effect.updateParams(p, prepared: prepared)
                previous = p
            }
            if b.reset { effect.reset() }
            let n = max(0, b.frames)
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            let table = TrackFXFidelity.table(b.mod)
            effect.applyModulation(table.modulation(track: 0))
            effect.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
            withExtendedLifetime(table) {}
            out.l += l
            out.r += r
            afterBlock?(effect)
            start += n
        }
        return out
    }

    /// The same blocks through one C++ unit of `type`.
    static func renderCpp(type: Int, sampleRate: Int = 44100, _ blocks: [Block],
                          input: (l: [Float], r: [Float])) -> CppRender {
        guard let d = gdsp_delay_create(Int32(type), Int32(sampleRate)) else {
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
            let table = TrackFXFidelity.table(b.mod)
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
