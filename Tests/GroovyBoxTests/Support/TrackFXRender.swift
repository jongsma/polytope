import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the track-FX fixture tests: run blocks through one
/// lane of the C++ chain (`gdsp_fx_*`) and compare renders.
enum TrackFXRender {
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

    /// The C++ probe as an `FXAudioSnapshot`.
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
    /// something), so a no-op cannot pass.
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

// MARK: fixtures (post-migration clean-up A)

/// One block as a fixture's `made` sees it (rulings 6 and 26): its frames,
/// the params it adopts (canonical, nil for none), its flags (reset, type
/// switch, bypass or send change, NaN; empty for none) and its continuous
/// key (mod offsets, step length / BPM), which makes an event when it
/// differs from the previous block's.
protocol FixtureBlock {
    var fixtureFrames: Int { get }
    var fixtureAdopts: String? { get }
    var fixtureSettings: [String: Double]? { get }
    var fixtureFlags: String { get }
    var fixtureModKey: String { get }
}

/// Records a `FixtureSchedule` while a render loop runs (ruling 26, review
/// of Tasks 1-4): the loop notes each edit where it makes it, with the
/// values it passes, and calls `block` with the frames and modulation it
/// renders, so the schedule is the one the render used, never a copy.
final class ScheduleLog {
    private(set) var schedule = FixtureSchedule()
    private(set) var frames: [Int] = []
    private var adopts: [String] = []
    private var settings: [String: Double]?
    private var flags: [String] = []

    func adopt(_ what: String, settings s: [String: Double]? = nil) {
        adopts.append(what)
        if let s { settings = s }
    }

    func flag(_ what: String) { flags.append(what) }

    /// One rendered block: the edits noted since the last one, `mod` as
    /// its continuous key.
    func block(frames n: Int, mod: String = "") {
        schedule.block(frames: n, adopts: adopts.isEmpty ? nil : adopts.joined(separator: ";"), settings: settings,
                       mod: mod, flags: flags.joined(separator: ","))
        frames.append(n)
        adopts = []
        settings = nil
        flags = []
    }

    /// `"silence;"` when the block's input is all zero (the input the
    /// render was fed, so a silent stretch becomes an event where it
    /// starts and ends).
    static func silence(_ l: ArraySlice<Float>, _ r: ArraySlice<Float>) -> String {
        l.allSatisfy { $0 == 0 } && r.allSatisfy { $0 == 0 } ? "silence;" : ""
    }
}

/// Builds a `FixtureMade` block by block: the canonical schedule (hashed)
/// and the events, derived from the blocks, never passed in (ruling 26).
struct FixtureSchedule {
    private(set) var lines: [String] = []
    private(set) var events: [Int] = []
    private(set) var frames = 0
    private(set) var settings: [String: Double]?
    private var previousMod = ""

    init() {}

    init<B: FixtureBlock>(_ blocks: [B]) {
        for b in blocks { add(b) }
    }

    /// One block: an event at its first frame when it adopts, carries a
    /// flag, or its continuous key differs from the previous block's.
    mutating func block(frames n: Int, adopts: String? = nil, settings s: [String: Double]? = nil,
                        mod: String = "", flags: String = "") {
        lines.append("\(n)|\(adopts ?? "-")|\(mod)|\(flags)")
        if adopts != nil || !flags.isEmpty || mod != previousMod { events.append(frames) }
        previousMod = mod
        if settings == nil, let s { settings = s }
        frames += max(0, n)
    }

    mutating func add<B: FixtureBlock>(_ b: B) {
        block(frames: b.fixtureFrames, adopts: b.fixtureAdopts, settings: b.fixtureSettings,
              mod: b.fixtureModKey, flags: b.fixtureFlags)
    }

    func made(unit: String, type: Int?, sampleRate: Int, input: (l: [Float], r: [Float]),
              notes: String = "") -> FixtureMade {
        FixtureMade(unit: unit, type: type, sampleRate: sampleRate, frames: frames, blocks: lines.count,
                    settings: settings ?? [:], notes: notes, events: Array(Set(events)).sorted(),
                    scheduleHash: FixtureIO.scheduleHash(lines.joined(separator: "\n")),
                    inputHash: FixtureIO.fnv(input.l + input.r))
    }
}

/// Canonical text of params, offsets and controls for the schedule hash.
enum FixtureCanon {
    static func params(_ d: [String: Double]) -> String {
        d.keys.sorted().map { "\($0)=\(d[$0]!)" }.joined(separator: ",")
    }

    static func params(_ d: [String: Double]??) -> String? {
        switch d {
        case .none: return nil
        case .some(.none): return "nil"
        case .some(.some(let p)): return "{" + params(p) + "}"
        }
    }

    static func mod(_ m: [ModTarget: Double]) -> String {
        m.keys.sorted { $0.index < $1.index }.map { "\($0.index)=\(m[$0]!)" }.joined(separator: ",")
    }

    /// The stored properties of a plain struct as numbers (Bool 0 / 1).
    static func fields(_ x: Any) -> [String: Double] {
        var out: [String: Double] = [:]
        for child in Mirror(reflecting: x).children {
            guard let label = child.label else { continue }
            switch child.value {
            case let v as Bool: out[label] = v ? 1 : 0
            case let v as Int: out[label] = Double(v)
            case let v as Int32: out[label] = Double(v)
            case let v as UInt32: out[label] = Double(v)
            case let v as Float: out[label] = Double(v)
            case let v as Double: out[label] = v
            default: break
            }
        }
        return out
    }

    static func controls(_ c: FXControls) -> String { "{" + params(fields(c)) + "}" }
}

extension TrackFXRender.Block: FixtureBlock {
    var fixtureFrames: Int { frames }
    var fixtureAdopts: String? { controls.map(FixtureCanon.controls) }
    var fixtureSettings: [String: Double]? { controls.map(FixtureCanon.fields) }
    var fixtureFlags: String { clearTails ? "clearTails" : "" }
    var fixtureModKey: String { "step=\(stepSamples);" + FixtureCanon.mod(mod) }
}

extension TrackFXRender {
    /// The `made` of a block list (rulings 6 and 26), shared by the delay,
    /// reverb and master helpers.
    static func made<B: FixtureBlock>(unit: String, type: Int?, sampleRate: Int, blocks: [B],
                                      input: (l: [Float], r: [Float]), notes: String = "") -> FixtureMade {
        FixtureSchedule(blocks).made(unit: unit, type: type, sampleRate: sampleRate, input: input, notes: notes)
    }

    /// A table pin as a fixture of `family` (one series, stored as `m`;
    /// `right` non-nil: a second series).
    static func expectTable(_ family: String, _ key: String, cpp: [Float],
                            cppRight: [Float]? = nil, description: String, type: Int,
                            capture: FixtureCapture = .whole, sourceLocation: SourceLocation = #_sourceLocation) {
        var sched = FixtureSchedule()
        sched.block(frames: cpp.count, adopts: description)
        Fixture.expect(family, key, l: cpp, r: cppRight ?? cpp,
                       made: sched.made(unit: "table", type: type, sampleRate: 0, input: ([], [])),
                       capture: capture, sourceLocation: sourceLocation)
    }

    /// `"<testFunction>/<case>"` (ruling 19), the function's argument list
    /// dropped.
    static func fixtureKey(_ function: String, _ label: String) -> String {
        let name = function.split(separator: "(", maxSplits: 1).first.map(String.init) ?? function
        return name + "/" + label
    }

    /// Splits a render accumulated as `l + r` per block back into channels.
    static func deinterleave(_ out: [Float], frames: [Int]) -> (l: [Float], r: [Float]) {
        var l: [Float] = [], r: [Float] = []
        var i = 0
        for n in frames {
            l += out[i..<(i + n)]
            r += out[(i + n)..<(i + 2 * n)]
            i += 2 * n
        }
        return (l, r)
    }
}
