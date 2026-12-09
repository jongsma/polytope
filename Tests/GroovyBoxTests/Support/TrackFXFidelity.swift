import Foundation
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the track-FX fidelity tests (FX to C++ item 1): run
/// the same blocks through the Swift reference (`FXState` +
/// `FXProcessor.process` with its own `FilterBank`) and through one lane of
/// the C++ chain (`gdsp_fx_*`), then compare the outputs.
enum TrackFXFidelity {
    static let sr = 44100
    static let masterLane = Int(GDSP_FX_MASTER_LANE)

    /// One block: `controls` non-nil is adopted before the block; `mod`
    /// is this block's offsets (normalised knob space); `clearTails` resets
    /// the stutter before the block (as `clearFXTails`).
    struct Block {
        var frames: Int
        var stepSamples: Int
        var controls: FXControls?
        var mod: [ModTarget: Double]
        var clearTails = false

        init(frames: Int, stepSamples: Int, controls: FXControls? = nil,
             mod: [ModTarget: Double] = [:], clearTails: Bool = false) {
            self.frames = frames
            self.stepSamples = stepSamples
            self.controls = controls
            self.mod = mod
            self.clearTails = clearTails
        }
    }

    /// Output of a render plus the lane's state after every block.
    struct Render {
        var l: [Float]
        var r: [Float]
        var probes: [FXAudioSnapshot]
    }

    /// Deterministic stereo test signal, never silent: SplitMix64 noise at
    /// -12 dBFS (own draws per side), a 220 Hz sine and an impulse every
    /// 1000 samples.
    static func input(frames: Int, seed: UInt64) -> (l: [Float], r: [Float]) {
        var rng = SplitMix64(seed: seed)
        func noise() -> Float {
            let u = Double(rng.next() >> 11) / Double(1 << 53)
            return Float((u * 2 - 1) * 0.25)
        }
        var l = [Float](repeating: 0, count: frames)
        var r = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            let s = Float(0.3 * sin(2 * Double.pi * 220 * Double(i) / Double(sr)))
            let imp: Float = i % 1000 == 0 ? 0.8 : 0
            l[i] = noise() + s + imp
            r[i] = noise() + s * 0.7 - imp
        }
        return (l, r)
    }

    /// The input long enough for `blocks`.
    static func input(for blocks: [Block], seed: UInt64 = 0xF1) -> (l: [Float], r: [Float]) {
        input(frames: blocks.reduce(0) { $0 + max(0, $1.frames) }, seed: seed)
    }

    /// `FXControls` -> the C struct (`FXControls.gdsp`).
    static func cControls(_ c: FXControls) -> GDSPFXControls { c.gdsp }

    /// The C++ probe as the Swift snapshot type.
    static func snapshot(_ p: GDSPFXLaneProbe) -> FXAudioSnapshot {
        FXAudioSnapshot(controls: FXControls(p.controls), stutterCaptured: p.stutterCaptured != 0,
                        stutterCaptureCount: Int(p.stutterCaptureCount), stutterPos: Int(p.stutterPos),
                        crushCounter: Int(p.crushCounter))
    }

    /// A one-track `ModOffsetTable` holding `mod` in row 0.
    static func table(_ mod: [ModTarget: Double]) -> ModOffsetTable {
        let t = ModOffsetTable(trackCount: 1)
        for (target, v) in mod { t.set(v, track: 0, target: target) }
        return t
    }

    /// The Swift reference: `FXState` + `FXProcessor.process`.
    static func renderSwift(lane: Int, _ blocks: [Block], input: (l: [Float], r: [Float])) -> Render {
        var state = FXState()
        let bank = FilterBank(sampleRate: sr)
        var out = Render(l: [], r: [], probes: [])
        var start = 0
        for b in blocks {
            if let c = b.controls { state.applyControls(c) }
            if b.clearTails {
                state.stutterCaptured = false
                state.stutterCaptureCount = 0
                state.stutterPos = 0
            }
            let n = max(0, b.frames)
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            let table = table(b.mod)
            let row = table.modulation(track: 0)
            let isMaster = lane == masterLane
            FXProcessor.process(left: &l, right: &r, count: n, state: &state, stepSamples: b.stepSamples,
                                filter: bank, channel: lane,
                                modulation: (!isMaster && row.hasAnyOffset) ? row : nil,
                                envelopes: nil, track: isMaster ? -1 : lane)
            out.l += l
            out.r += r
            out.probes.append(FXAudioSnapshot(state))
            start += n
        }
        return out
    }

    /// The same blocks through one lane of the C++ chain.
    static func renderCpp(lane: Int, _ blocks: [Block], input: (l: [Float], r: [Float]),
                          sampleRate: Int = sr) -> Render {
        let fx = gdsp_fx_create(Int32(sampleRate))!
        defer { gdsp_fx_destroy(fx) }
        var out = Render(l: [], r: [], probes: [])
        var start = 0
        for b in blocks {
            if let c = b.controls {
                var cc = cControls(c)
                gdsp_fx_adopt_controls(fx, Int32(lane), &cc)
            }
            if b.clearTails { gdsp_fx_clear_tails(fx) }
            let n = max(0, b.frames)
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            let table = table(b.mod)
            let isMaster = lane == masterLane
            let row: UnsafePointer<Double>? = (!isMaster && table.modulation(track: 0).hasAnyOffset)
                ? table.fxRow(track: 0) : nil
            var block = GDSPFXBlock(frames: Int32(n), stepSamples: Int32(clamping: b.stepSamples),
                                    modRow: row, voices: nil)
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_fx_process_lane(fx, Int32(lane), lp.baseAddress, rp.baseAddress, &block)
                }
            }
            withExtendedLifetime(table) {}
            out.l += l
            out.r += r
            var p = GDSPFXLaneProbe()
            gdsp_fx_probe(fx, Int32(lane), &p)
            out.probes.append(snapshot(p))
            start += n
        }
        return out
    }

    /// Bit identity and the peak |a - b| over both channels in dB re 1.0
    /// (-inf when identical). NaN at the same index on both sides counts as
    /// equal; NaN on one side only is +inf.
    static func compare(_ a: Render, _ b: Render) -> (bitIdentical: Bool, peakDiffDB: Double) {
        guard a.l.count == b.l.count, a.r.count == b.r.count else { return (false, .infinity) }
        var identical = true
        var peak: Double = 0
        for (x, y) in zip(a.l + a.r, b.l + b.r) {
            if x.bitPattern != y.bitPattern {
                if x.isNaN && y.isNaN { continue }
                identical = false
                if x.isNaN || y.isNaN { peak = .infinity; continue }
                peak = max(peak, abs(Double(x) - Double(y)))
            }
        }
        return (identical, peak == 0 ? -.infinity : 20 * log10(peak))
    }

    /// True when the render differs from its input (the lane really did
    /// something), so a no-op on both sides cannot pass.
    static func differsFromInput(_ r: Render, _ input: (l: [Float], r: [Float])) -> Bool {
        for i in r.l.indices where r.l[i].bitPattern != input.l[i].bitPattern { return true }
        return false
    }

    /// `FXControls` from `FXState()` defaults, edited by `edit`.
    static func controls(_ edit: (inout FXState) -> Void = { _ in }) -> FXControls {
        var s = FXState()
        edit(&s)
        return s.controls
    }
}
