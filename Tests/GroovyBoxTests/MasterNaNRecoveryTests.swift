import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Post-migration clean-up B, quirk 3: a non-finite input sample no longer
/// holds a master stage's state. The Compressor, Tape, Transformer, Valve
/// and Console check their recursive states at the end of every block and
/// run their own reset when one is not finite (`Master*.cpp`, "block-end
/// flush"), so the block after the bad sample is clean. The Limiter has its
/// own sidechain guard (`BusLimiterSafetyTests`).
@Suite("Master stages recover from non-finite input")
struct MasterNaNRecoveryTests {
    typealias M = MasterRender
    typealias F = MasterFixtureTests

    struct Stage: Sendable, CustomTestStringConvertible {
        var name: String
        var type: Int32
        var params: [String: Double]
        var testDescription: String { name }
    }

    static let stages: [Stage] = [
        Stage(name: "Compressor", type: F.comp, params: F.compHot),
        Stage(name: "Tape", type: F.tape, params: F.tapeHot),
        Stage(name: "Transformer", type: F.xform, params: F.xformHot),
        Stage(name: "Valve", type: F.valve, params: F.valveHot),
        Stage(name: "Console", type: F.console, params: F.consoleHot),
    ]

    /// The Console with the slew limiter skipped (`bus_slew` 1): nothing
    /// absorbs an infinity, so it reaches `slewPrev` and the density
    /// one-pole and the stage must flush (MASTER_BUS_EFFECTS.md, "Non-finite
    /// input"). Kept out of `stages`, whose params `renderChain` merges.
    static let consoleSlewOff = Stage(name: "Console SLEW 1", type: F.console,
                                      params: F.consoleHot.merging(["bus_slew": 1]) { $1 })

    static let recoveryStages: [Stage] = stages + [consoleSlewOff]

    /// Where the bad sample sits in block 5 (review focus 2: a block's first
    /// and last frame, one channel only).
    struct Placement: Sendable, CustomTestStringConvertible {
        var frame: Int
        var left: Bool
        var right: Bool
        var testDescription: String {
            "frame \(frame) " + (left && right ? "L and R" : (left ? "L" : "R only"))
        }
    }

    static let placements: [Placement] = [
        Placement(frame: 0, left: true, right: false),
        Placement(frame: 255, left: true, right: false),
        Placement(frame: 511, left: true, right: false),
        Placement(frame: 100, left: false, right: true),
        Placement(frame: 511, left: false, right: true),
        Placement(frame: 100, left: true, right: true),
    ]

    static let values: [Float] = [.nan, .infinity, -.infinity, Float(bitPattern: 0x7FC0_1234)]

    static let blockFrames = 512
    static let blockCount = 30
    static let badBlock = 5

    /// The oracle (plan ruling 5, review C1; the old code's table is in the
    /// plan's As built): whether the value at the placement gets into a
    /// state of the stage that holds it, so the stage must flush.
    /// - Compressor: its one detector is `max(|L|, |R|)` written as Swift's
    ///   `max`, which keeps a NaN first argument (L) and drops a NaN second
    ///   one (R); an infinity wins from either side.
    /// - Tape, Transformer, Valve: every channel runs through its own input
    ///   high-pass, which holds any non-finite value.
    /// - Console: a NaN passes the slew limiter into the slew, density and
    ///   filter states; an infinity is absorbed by the slew's tanh knee (the
    ///   hot params have SLEW below 1), so no state holds it. At SLEW 1 the
    ///   limiter is skipped and an infinity latches as a NaN does.
    static func latches(_ stage: Stage, _ p: Placement, _ v: Float) -> Bool {
        switch stage.type {
        case F.comp: return v.isNaN ? p.left : true
        case F.console: return v.isNaN || (stage.params["bus_slew"] ?? 0) >= 1
        default: return true
        }
    }

    static func blocks(_ stage: Stage, resetAt: Int? = nil) -> [M.Block] {
        var blocks = [M.Block(frames: blockFrames, params: stage.params)]
        blocks += (1..<blockCount).map { _ in M.Block(frames: blockFrames) }
        if let resetAt { blocks[resetAt].reset = true }
        return blocks
    }

    static func poisoned(_ p: Placement, _ v: Float) -> (l: [Float], r: [Float]) {
        var input = M.hot(frames: blockFrames * blockCount)
        let i = badBlock * blockFrames + p.frame
        if p.left { input.l[i] = v }
        if p.right { input.r[i] = v }
        return input
    }

    @Test("a non-finite input sample is gone by the next block", arguments: recoveryStages, placements)
    func recoversWithinOneBlock(stage: Stage, placement: Placement) {
        let clean = M.hot(frames: Self.blockFrames * Self.blockCount)
        // The stage's own reset on the block after the bad one, clean input.
        let reset = M.renderCpp(stage: stage.type, Self.blocks(stage, resetAt: Self.badBlock + 1),
                                input: clean).render
        let from = (Self.badBlock + 1) * Self.blockFrames
        let end = Self.blockFrames * Self.blockCount
        var peak: Float = 0
        for i in from..<end { peak = max(peak, abs(reset.l[i]), abs(reset.r[i])) }
        #expect(peak > 0.05, "\(stage.name): the reset render is silent (peak \(peak))")

        for v in Self.values {
            let what = "\(stage.name), \(placement), \(v) (0x\(String(v.bitPattern, radix: 16)))"
            let got = M.renderCpp(stage: stage.type, Self.blocks(stage),
                                  input: Self.poisoned(placement, v)).render
            var nonFinite = 0
            var firstBad = -1
            var differing = 0
            var firstDiff = -1
            for i in from..<end {
                if !(got.l[i].isFinite && got.r[i].isFinite) {
                    nonFinite += 1
                    if firstBad < 0 { firstBad = i }
                }
                if got.l[i].bitPattern != reset.l[i].bitPattern || got.r[i].bitPattern != reset.r[i].bitPattern {
                    differing += 1
                    if firstDiff < 0 { firstDiff = i }
                }
            }
            #expect(nonFinite == 0,
                    "\(what): \(nonFinite) non-finite frames after block \(Self.badBlock), first at \(firstBad)")
            if Self.latches(stage, placement, v) {
                #expect(differing == 0,
                        "\(what): \(differing) frames differ from the reset render, first at \(firstDiff)")
            }
        }
    }

    /// `count` stages of the chain (Compressor ... Limiter, chain order) on
    /// one unit, every stage on its hot params, each block fed through the
    /// stages in turn; `resetAt` resets every stage before that block.
    static func renderChain(count: Int, blocks total: Int, input: (l: [Float], r: [Float]),
                            resetAt: Int? = nil) -> (l: [Float], r: [Float]) {
        var types = Array([F.comp, F.tape, F.xform, F.valve, F.console, F.lim][0..<count])
        let u = gdsp_master_unit_create(&types, Int32(count), 44100)!
        defer { gdsp_master_unit_destroy(u) }
        var merged: [String: Double] = [:]
        for s in stages { merged.merge(s.params) { $1 } }
        merged.merge(F.limHot) { $1 }
        var cp = GDSPMasterParams(merged)
        for s in 0..<count { gdsp_master_unit_update(u, Int32(s), &cp) }
        let n = blockFrames
        var out: (l: [Float], r: [Float]) = ([], [])
        for b in 0..<total {
            if b == resetAt {
                for s in 0..<count { gdsp_master_unit_reset(u, Int32(s)) }
            }
            var l = Array(input.l[(b * n)..<((b + 1) * n)])
            var r = Array(input.r[(b * n)..<((b + 1) * n)])
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    for s in 0..<count {
                        gdsp_master_unit_process(u, Int32(s), lp.baseAddress, rp.baseAddress, Int32(n))
                    }
                }
            }
            out.l += l
            out.r += r
        }
        return out
    }

    /// A NaN at frame 100 of block 5 (left) through the chain. The six
    /// stages: finite from block 6 on (the Limiter's brickwall alone gives
    /// that, so this half was green before the flush). The five stages in
    /// front of the Limiter: the NaN travels down the left channel through
    /// every one of them, each flushes at the end of block 5, and from block
    /// 6 on the output equals a render of the clean input with every stage
    /// reset before block 6 (red before the flush: the Transformer and the
    /// Console held the NaN).
    @Test("the chain recovers in the block after a NaN")
    func chainRecovers() {
        let n = Self.blockFrames
        let total = 60
        let clean = M.hot(frames: n * total)
        var input = clean
        input.l[Self.badBlock * n + 100] = .nan
        let from = (Self.badBlock + 1) * n

        let six = Self.renderChain(count: 6, blocks: total, input: input)
        var nonFinite = 0
        var peak: Float = 0
        for i in from..<(n * total) {
            if !(six.l[i].isFinite && six.r[i].isFinite) { nonFinite += 1 }
            peak = max(peak, abs(six.l[i]), abs(six.r[i]))
        }
        #expect(nonFinite == 0, "six stages: \(nonFinite) non-finite frames after block \(Self.badBlock)")
        #expect(peak > 0.05, "six stages: silent after the NaN (peak \(peak))")

        let five = Self.renderChain(count: 5, blocks: total, input: input)
        let reset = Self.renderChain(count: 5, blocks: total, input: clean, resetAt: Self.badBlock + 1)
        var bad = 0
        var differing = 0
        var firstDiff = -1
        var resetPeak: Float = 0
        for i in from..<(n * total) {
            if !(five.l[i].isFinite && five.r[i].isFinite) { bad += 1 }
            if five.l[i].bitPattern != reset.l[i].bitPattern || five.r[i].bitPattern != reset.r[i].bitPattern {
                differing += 1
                if firstDiff < 0 { firstDiff = i }
            }
            resetPeak = max(resetPeak, abs(reset.l[i]), abs(reset.r[i]))
        }
        #expect(bad == 0, "five stages: \(bad) non-finite frames after block \(Self.badBlock)")
        #expect(differing == 0, "five stages: \(differing) frames differ from the reset render, first at \(firstDiff)")
        #expect(resetPeak > 0.05, "five stages: the reset render is silent (peak \(resetPeak))")
    }

    /// The NaN-param path of the same quirk: the Compressor's ATTACK, RATIO
    /// and RELEASE are not clamped NaN-safe, so a NaN param makes the
    /// envelope NaN with a finite input. Blocks 5...14 run with a NaN
    /// attack, block 15 brings the hot params back: the stage compresses
    /// again in that very block (before the flush the NaN envelope stayed,
    /// with no gain reduction to the end), and the meter of a flushing block
    /// keeps the block's own peak instead of the reset's 0.
    @Test("the Compressor compresses again in the block after a NaN param is gone")
    func compressorRecoversFromNaNParam() {
        var poisoned = F.compHot
        poisoned["comp_attack"] = .nan
        var blocks = [M.Block(frames: Self.blockFrames, params: F.compHot)]
        blocks += (1..<5).map { _ in M.Block(frames: Self.blockFrames) }
        blocks.append(M.Block(frames: Self.blockFrames, params: poisoned))
        blocks += (1..<10).map { _ in M.Block(frames: Self.blockFrames) }
        blocks.append(M.Block(frames: Self.blockFrames, params: F.compHot))
        blocks += (1..<10).map { _ in M.Block(frames: Self.blockFrames) }
        let input = M.hot(frames: M.frames(blocks))
        let got = M.renderCpp(stage: F.comp, blocks, input: input)
        var plain = [M.Block(frames: Self.blockFrames, params: F.compHot)]
        plain += (1..<blocks.count).map { _ in M.Block(frames: Self.blockFrames) }
        let ref = M.renderCpp(stage: F.comp, plain, input: input)

        #expect(got.render.l.allSatisfy(\.isFinite) && got.render.r.allSatisfy(\.isFinite), "finite throughout")
        // The reference compresses about 20 dB on this input.
        #expect(ref.probes[15].gainReductionDb > 10, "reference gain reduction \(ref.probes[15].gainReductionDb)")
        for b in 15..<blocks.count {
            #expect(got.probes[b].gainReductionDb > 10,
                    "block \(b): gain reduction \(got.probes[b].gainReductionDb) dB after the NaN param is gone")
        }
        // Ten blocks later the render has converged on the never-poisoned one.
        var diff: Float = 0
        for i in ((blocks.count - 1) * Self.blockFrames)..<(blocks.count * Self.blockFrames) {
            diff = max(diff, abs(got.render.l[i] - ref.render.l[i]), abs(got.render.r[i] - ref.render.r[i]))
        }
        #expect(diff < 1e-5, "last block differs from the never-poisoned render by \(diff)")
        // Block 5 flushes (the NaN attack reaches the envelope in it) after
        // compressing on the still finite envelope: its meter is its peak.
        #expect(got.probes[5].gainReductionDb > 10,
                "the flushing block's meter reads \(got.probes[5].gainReductionDb) dB")
    }

    /// The flush is the stage's reset, on the audio thread: no malloc and no
    /// operator new in a render that flushes (a NaN on both channels every
    /// tenth block, at the block's last frame).
    @Test("a flushing render allocates nothing", arguments: stages)
    func flushDoesNotAllocate(stage: Stage) {
        var type = stage.type
        let u = gdsp_master_unit_create(&type, 1, 44100)!
        defer { gdsp_master_unit_destroy(u) }
        let n = Self.blockFrames
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let src = M.hot(frames: n)
        let pa = UnsafeMutablePointer<GDSPMasterParams>.allocate(capacity: 1)
        defer { pa.deallocate() }
        pa.initialize(to: GDSPMasterParams(stage.params))
        gdsp_master_unit_update(u, 0, pa)
        var badAfterFlush = 0
        var peak: Float = 0
        src.l.withUnsafeBufferPointer { sl in
            src.r.withUnsafeBufferPointer { sr in
                gdsp_malloc_counter_begin()
                gdsp_alloc_counter_begin()
                for b in 0..<60 {
                    l.update(from: sl.baseAddress!, count: n)
                    r.update(from: sr.baseAddress!, count: n)
                    let bad = b % 10 == 5
                    if bad { l[n - 1] = .nan; r[n - 1] = .nan }
                    gdsp_master_unit_process(u, 0, l, r, Int32(n))
                    if !bad {
                        for i in 0..<n {
                            if !(l[i].isFinite && r[i].isFinite) { badAfterFlush += 1 }
                            peak = max(peak, abs(l[i]), abs(r[i]))
                        }
                    }
                }
                let news = gdsp_alloc_counter_end()
                let mallocs = gdsp_malloc_counter_end()
                #expect(mallocs == 0, "\(stage.name): malloc counter \(mallocs)")
                #expect(news == 0, "\(stage.name): operator new counter \(news)")
            }
        }
        // The flushes ran: every block but the NaN ones is finite and audible.
        #expect(badAfterFlush == 0, "\(stage.name): \(badAfterFlush) non-finite frames outside the NaN blocks")
        #expect(peak > 0.05, "\(stage.name): silent (peak \(peak))")
    }
}
