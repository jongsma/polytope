import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the master-stage fidelity tests (FX to C++ item 4):
/// the same blocks through one fresh Swift `MasterBusEffect` (the
/// reference) and through a one-stage C++ unit (`gdsp_master_unit_*`).
enum MasterFidelity {
    typealias Render = TrackFXFidelity.Render

    /// One block: `params` non-nil is applied before the block
    /// (`updateParams` / `gdsp_master_unit_update`); `reset` resets the
    /// stage after the params, before the block.
    struct Block {
        var frames: Int
        var params: [String: Double]? = nil
        var reset = false
    }

    /// A C++ render plus the stage's probe after every block.
    struct CppRender {
        var render: Render
        var probes: [GDSPMasterStageProbe]
    }

    /// A fresh Swift effect of `stage` (a `GDSP_MASTER_*`) at `sampleRate`;
    /// `TestGainEffect` (unity gain) for NONE or an unknown type.
    static func swiftEffect(_ stage: Int32, sampleRate: Int = 44100) -> MasterBusEffect {
        switch Int(stage) {
        case Int(GDSP_MASTER_COMPRESSOR): return BusCompressor()
        case Int(GDSP_MASTER_TAPE): return TapeMachine(sampleRate: sampleRate)
        case Int(GDSP_MASTER_TRANSFORMER): return TransformerSaturation(sampleRate: sampleRate)
        case Int(GDSP_MASTER_VALVE): return ValveAmplifier(sampleRate: sampleRate)
        case Int(GDSP_MASTER_CONSOLE): return ConsoleBusAccumulation(sampleRate: sampleRate)
        case Int(GDSP_MASTER_LIMITER): return BusLimiter()
        default: return TestGainEffect(gain: 1)
        }
    }

    /// The Swift reference: a fresh effect of `stage`, per block
    /// `updateParams`, `reset` and `process` at `sampleRate`; `afterBlock`
    /// sees the effect after each block (its gain-reduction meter).
    static func renderSwift(stage: Int32, sampleRate: Int = 44100, _ blocks: [Block],
                            input: (l: [Float], r: [Float]),
                            afterBlock: ((MasterBusEffect) -> Void)? = nil) -> Render {
        let effect = swiftEffect(stage, sampleRate: sampleRate)
        var out = Render(l: [], r: [], probes: [])
        var start = 0
        for b in blocks {
            if let p = b.params { effect.updateParams(p) }
            if b.reset { effect.reset() }
            let n = max(0, b.frames)
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            effect.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
            out.l += l
            out.r += r
            start += n
            afterBlock?(effect)
        }
        return out
    }

    /// The same blocks through a one-stage C++ unit of `stage`.
    static func renderCpp(stage: Int32, sampleRate: Int = 44100, _ blocks: [Block],
                          input: (l: [Float], r: [Float])) -> CppRender {
        var type = stage
        let u = gdsp_master_unit_create(&type, 1, Int32(sampleRate))!
        defer { gdsp_master_unit_destroy(u) }
        var out = CppRender(render: Render(l: [], r: [], probes: []), probes: [])
        var start = 0
        for b in blocks {
            if let p = b.params {
                var cp = GDSPMasterParams(p)
                gdsp_master_unit_update(u, 0, &cp)
            }
            if b.reset { gdsp_master_unit_reset(u, 0) }
            let n = max(0, b.frames)
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_master_unit_process(u, 0, lp.baseAddress, rp.baseAddress, Int32(n))
                }
            }
            out.render.l += l
            out.render.r += r
            var probe = GDSPMasterStageProbe()
            gdsp_master_unit_probe(u, 0, &probe)
            out.probes.append(probe)
            start += n
        }
        return out
    }

    /// Seeded noise (SplitMix64, own draws per side) plus a 55 Hz sine,
    /// peak about 1.2: drives every stage into its nonlinearity.
    static func hot(frames: Int, seed: UInt64 = 0xA4) -> (l: [Float], r: [Float]) {
        var rng = SplitMix64(seed: seed)
        func noise() -> Float {
            let u = Double(rng.next() >> 11) / Double(1 << 53)
            return Float((u * 2 - 1) * 0.3)
        }
        var l = [Float](repeating: 0, count: frames)
        var r = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            let s = Float(0.9 * sin(2 * Double.pi * 55 * Double(i) / 44100))
            l[i] = noise() + s
            r[i] = noise() - s * 0.8
        }
        return (l, r)
    }

    /// A 40 Hz sine at 0.95 on both sides (sustained full-scale bass).
    static func bass(frames: Int, sampleRate: Int = 44100) -> (l: [Float], r: [Float]) {
        sine(frames: frames, hz: 40, amp: 0.95, sampleRate: sampleRate)
    }

    /// A 12 kHz sine at 0.9 on both sides (near Nyquist for the oversampler).
    static func nearNyquist(frames: Int, sampleRate: Int = 44100) -> (l: [Float], r: [Float]) {
        sine(frames: frames, hz: 12000, amp: 0.9, sampleRate: sampleRate)
    }

    static func silence(frames: Int) -> (l: [Float], r: [Float]) {
        ([Float](repeating: 0, count: frames), [Float](repeating: 0, count: frames))
    }

    private static func sine(frames: Int, hz: Double, amp: Double, sampleRate: Int) -> (l: [Float], r: [Float]) {
        let l = (0..<frames).map { Float(amp * sin(2 * Double.pi * hz * Double($0) / Double(sampleRate))) }
        return (l, l)
    }

    /// The total frames of `blocks`.
    static func frames(_ blocks: [Block]) -> Int {
        blocks.reduce(0) { $0 + max(0, $1.frames) }
    }

    // MARK: The shared per-stage pattern (plan Tasks 4-9)

    /// What a two-sided comparison asserts besides bit identity: the stage
    /// engaged (output differs from the input, delayed by the stage's
    /// `latency`, by more than -40 dB, or for
    /// the Compressor and the Limiter a non-zero gain reduction), ran as a
    /// passthrough by design (`neutral`: the probe counted every frame;
    /// `identity`: that, and the output equals the input sample for
    /// sample), or nothing more (`none`: hostile params).
    enum Check { case engaged, neutral, identity, none }

    /// The Swift meter of a Compressor or Limiter, else nil.
    static func swiftGainReduction(_ e: MasterBusEffect) -> Float? {
        if let c = e as? BusCompressor { return c.gainReductionDb }
        if let l = e as? BusLimiter { return l.gainReductionDb }
        return nil
    }

    /// Exact equality of every sample's bit pattern, NaN payloads included.
    static func strictlyIdentical(_ a: Render, _ b: Render) -> Bool {
        guard a.l.count == b.l.count, a.r.count == b.r.count else { return false }
        for i in a.l.indices where a.l[i].bitPattern != b.l[i].bitPattern { return false }
        for i in a.r.indices where a.r[i].bitPattern != b.r[i].bitPattern { return false }
        return true
    }

    /// Peak |out - in| in dB re 1.0 (-inf when equal), against the input
    /// `delay` samples late (zeros before it).
    static func diffFromInputDB(_ r: Render, _ input: (l: [Float], r: [Float]), delay: Int = 0) -> Double {
        func x(_ a: [Float], _ i: Int) -> Double { i >= delay ? Double(a[i - delay]) : 0 }
        var peak: Double = 0
        for i in r.l.indices { peak = max(peak, abs(Double(r.l[i]) - x(input.l, i))) }
        for i in r.r.indices { peak = max(peak, abs(Double(r.r[i]) - x(input.r, i))) }
        return peak == 0 ? -.infinity : 20 * log10(peak)
    }

    /// A stage's fixed latency: the delay of its aligned dry path, so the
    /// engaged check compares against what a passthrough of the same
    /// latency would give (Tasks 8-9 review: against the undelayed input
    /// Valve's 31 samples alone read as engaged). Valve: the 4x
    /// oversampler's group delay (31); Tape: the dry read at 256 (255
    /// samples, `tapeMixZeroIsDelayedDry`); the others 0.
    static func latency(_ stage: Int32) -> Int {
        switch Int(stage) {
        case Int(GDSP_MASTER_VALVE): return 31
        case Int(GDSP_MASTER_TAPE): return 255
        default: return 0
        }
    }

    /// The same blocks through the Swift effect and a one-stage C++ unit of
    /// `stage`: bit identical (NaN payloads included), every probe of type
    /// `stage`, the Compressor's and the Limiter's per-block meter bit-equal
    /// to Swift's, and `check`. `input` defaults to `hot`.
    @discardableResult
    static func expectIdentical(stage: Int32, sampleRate: Int = 44100, _ blocks: [Block],
                                input: (l: [Float], r: [Float])? = nil, check: Check = .engaged,
                                _ label: String,
                                sourceLocation: SourceLocation = #_sourceLocation)
        -> (swift: Render, cpp: CppRender, swiftGR: [Float]) {
        let total = frames(blocks)
        let input = input ?? hot(frames: total)
        var swiftGR: [Float] = []
        let s = renderSwift(stage: stage, sampleRate: sampleRate, blocks, input: input) { e in
            if let g = swiftGainReduction(e) { swiftGR.append(g) }
        }
        let c = renderCpp(stage: stage, sampleRate: sampleRate, blocks, input: input)
        let cmp = TrackFXFidelity.compare(s, c.render)
        #expect(strictlyIdentical(s, c.render), "\(label): \(cmp.peakDiffDB) dB",
                sourceLocation: sourceLocation)
        #expect(c.probes.allSatisfy { $0.type == stage }, "\(label): probe type",
                sourceLocation: sourceLocation)
        let meters = stage == Int32(GDSP_MASTER_COMPRESSOR) || stage == Int32(GDSP_MASTER_LIMITER)
        if meters {
            let cppGR = c.probes.map(\.gainReductionDb.bitPattern)
            #expect(cppGR == swiftGR.map(\.bitPattern), "\(label): gain reduction",
                    sourceLocation: sourceLocation)
        }
        switch check {
        case .engaged:
            let engaged = meters
                ? c.probes.contains { $0.gainReductionDb > 0 }
                : diffFromInputDB(c.render, input, delay: latency(stage)) > -40
            #expect(engaged, "\(label): stage not engaged", sourceLocation: sourceLocation)
        case .neutral:
            #expect(c.probes.last?.processedFrames == Int64(total), "\(label): frames",
                    sourceLocation: sourceLocation)
        case .identity:
            #expect(c.probes.last?.processedFrames == Int64(total), "\(label): frames",
                    sourceLocation: sourceLocation)
            #expect(c.render.l == input.l && c.render.r == input.r, "\(label): output equals input",
                    sourceLocation: sourceLocation)
        case .none:
            break
        }
        return (s, c, swiftGR)
    }

    /// One case of `<stage>DefaultsAndExtremes`: a name, the params of the
    /// first block (nil: no params at all), the params of block 10 (`later`,
    /// nil: none) and the check.
    struct ExtremeCase: CustomStringConvertible {
        var name: String
        var params: [String: Double]?
        var later: [String: Double]? = nil
        var check: Check
        var description: String { name }
    }

    /// The defaults; each key at its clamp ends (`neutral` names the
    /// `key=value` ends that are a passthrough by design, `identity` those
    /// whose output also equals the input); no params at all; and the
    /// keep-current-on-missing cases against non-default state: block 0
    /// sends `alt` (a full dict, every key off its default), block 10 the
    /// empty dict, or the defaults with one key missing, so a stage that
    /// resets a missing key to its default differs from Swift.
    static func extremeCases(defaults: [String: Double], ends: [(String, Double, Double)],
                             alt: [String: Double],
                             neutral: Set<String> = [], identity: Set<String> = []) -> [ExtremeCase] {
        precondition(Set(alt.keys) == Set(defaults.keys), "alt is a full dict")
        precondition(defaults.allSatisfy { alt[$0.key] != $0.value }, "every alt key off its default")
        var out = [ExtremeCase(name: "defaults", params: defaults, check: .engaged)]
        for (key, lo, hi) in ends {
            for v in [lo, hi] {
                var p = defaults
                p[key] = v
                let name = "\(key)=\(v)"
                let check: Check = identity.contains(name) ? .identity : (neutral.contains(name) ? .neutral : .engaged)
                out.append(ExtremeCase(name: name, params: p, check: check))
            }
        }
        out.append(ExtremeCase(name: "empty dict", params: alt, later: [:], check: .engaged))
        out.append(ExtremeCase(name: "no params", params: nil, check: .engaged))
        for key in defaults.keys.sorted() {
            var p = defaults
            p[key] = nil
            out.append(ExtremeCase(name: "missing \(key)", params: alt, later: p, check: .engaged))
        }
        return out
    }

    /// 40 blocks of 512 of `hot` times `inputGain`, the case's params on
    /// the first block.
    static func runExtremeCase(stage: Int32, _ c: ExtremeCase, inputGain: Float = 1,
                               sourceLocation: SourceLocation = #_sourceLocation) {
        var blocks = [Block(frames: 512, params: c.params)]
        blocks += (1..<40).map { _ in Block(frames: 512) }
        if let later = c.later { blocks[10].params = later }
        let h = hot(frames: frames(blocks))
        let input = (l: h.l.map { $0 * inputGain }, r: h.r.map { $0 * inputGain })
        expectIdentical(stage: stage, blocks, input: input, check: c.check, c.name,
                        sourceLocation: sourceLocation)
    }

    /// A new dict every 5 blocks of 256, walking each key of `ends` alone
    /// across its range in 12 steps (the others at `base`), then all keys
    /// together.
    static func walkBlocks(base: [String: Double], ends: [(String, Double, Double)]) -> [Block] {
        var blocks: [Block] = []
        func add(_ p: [String: Double]) {
            blocks.append(Block(frames: 256, params: p))
            blocks += (1..<5).map { _ in Block(frames: 256) }
        }
        for (key, lo, hi) in ends {
            for j in 0...11 {
                var p = base
                p[key] = lo + (hi - lo) * Double(j) / 11
                add(p)
            }
        }
        for j in 0...11 {
            var p = base
            for (k, (key, lo, hi)) in ends.enumerated() {
                p[key] = lo + (hi - lo) * Double((j + 5 * k) % 12) / 11
            }
            add(p)
        }
        return blocks
    }

    /// Blocks of `size` (one call when `size` is 20 000) with `params` on the
    /// first block and `change` a third of the way in.
    static func sizedBlocks(size: Int, params: [String: Double], change: [String: Double]) -> [Block] {
        if size >= 20_000 { return [Block(frames: size, params: params)] }
        let total = size == 1 ? 3000 : max(20_000, 3 * size)
        let count = total / size
        return (0..<count).map { i in
            Block(frames: size, params: i == 0 ? params : (i == count / 3 ? change : nil))
        }
    }

    /// NaN, inf, -inf, 1e300, -1e300, -5 (plan, `hostileParams`).
    static let hostileValues: [Double] = [.nan, .infinity, -.infinity, 1e300, -1e300, -5]

    /// `key` at every hostile value after 5 blocks of `defaults`, held for
    /// 10 blocks, then `defaults` again for 10 (recovery): bit for bit,
    /// NaN outputs included.
    static func runHostile(stage: Int32, defaults: [String: Double], key: String,
                           sourceLocation: SourceLocation = #_sourceLocation) {
        for v in hostileValues {
            var p = defaults
            p[key] = v
            var blocks = [Block(frames: 512, params: defaults)]
            blocks += (1..<5).map { _ in Block(frames: 512) }
            blocks.append(Block(frames: 512, params: p))
            blocks += (1..<10).map { _ in Block(frames: 512) }
            blocks.append(Block(frames: 512, params: defaults))
            blocks += (1..<10).map { _ in Block(frames: 512) }
            expectIdentical(stage: stage, blocks, check: .none, "\(key) = \(v)",
                            sourceLocation: sourceLocation)
        }
    }

    /// The hostile values at which Swift's `Int(v)` traps (NaN, +-inf,
    /// +-1e300), each with the clamp end C++ saturates it to (`lo` for NaN
    /// and the negatives, `hi` for the positives; ruling 15).
    static func trappingValues(lo: Int32, hi: Int32) -> [(Double, Int32)] {
        [(.nan, lo), (.infinity, hi), (-.infinity, lo), (1e300, hi), (-1e300, lo)]
    }

    /// `runHostile` for a preset key whose Swift `Int(v)` traps (ruling
    /// 15): the values Swift converts (-5) compared bit for bit; the
    /// trapping ones (`trappingValues`) through C++ only, in the same block
    /// layout: every output sample finite, the probe's `preset` at the
    /// saturated clamp end while the value holds, and back at the default's
    /// preset after recovery.
    static func runHostileTrapping(stage: Int32, defaults: [String: Double], key: String,
                                   lo: Int32, hi: Int32,
                                   sourceLocation: SourceLocation = #_sourceLocation) {
        func blocks(_ v: Double) -> [Block] {
            var p = defaults
            p[key] = v
            var b = [Block(frames: 512, params: defaults)]
            b += (1..<5).map { _ in Block(frames: 512) }
            b.append(Block(frames: 512, params: p))
            b += (1..<10).map { _ in Block(frames: 512) }
            b.append(Block(frames: 512, params: defaults))
            b += (1..<10).map { _ in Block(frames: 512) }
            return b
        }
        let trapping = trappingValues(lo: lo, hi: hi)
        for v in hostileValues where !trapping.contains(where: { $0.0.bitPattern == v.bitPattern }) {
            expectIdentical(stage: stage, blocks(v), check: .none, "\(key) = \(v)",
                            sourceLocation: sourceLocation)
        }
        let defaultPreset = Int32(defaults[key] ?? 0)
        for (v, end) in trapping {
            let b = blocks(v)
            let c = renderCpp(stage: stage, b, input: hot(frames: frames(b)))
            #expect(c.render.l.allSatisfy(\.isFinite) && c.render.r.allSatisfy(\.isFinite),
                    "\(key) = \(v): finite", sourceLocation: sourceLocation)
            #expect(c.probes.allSatisfy { $0.type == stage }, "\(key) = \(v): probe type",
                    sourceLocation: sourceLocation)
            #expect(c.probes[5..<15].allSatisfy { $0.preset == end },
                    "\(key) = \(v): preset \(c.probes[5].preset), expected \(end)",
                    sourceLocation: sourceLocation)
            #expect(c.probes.last?.preset == defaultPreset, "\(key) = \(v): recovered",
                    sourceLocation: sourceLocation)
            // Bit for bit what Swift renders with the key at that clamp end.
            let ref = renderSwift(stage: stage, blocks(Double(end)), input: hot(frames: frames(b)))
            #expect(strictlyIdentical(ref, c.render),
                    "\(key) = \(v): equals Swift at \(end), \(TrackFXFidelity.compare(ref, c.render).peakDiffDB) dB",
                    sourceLocation: sourceLocation)
        }
    }

    /// The non-finite input values: NaN, a payload NaN, -NaN, +inf, -inf.
    static let nonFiniteValues: [Float] = [.nan, Float(bitPattern: 0x7FC0_1234), -.nan, .infinity, -.infinity]

    /// 30 blocks of 512 of `hot` with `params` on the first; block 5 holds
    /// non-finite samples on both channels: bit for bit, NaN outputs
    /// included (no engaged check: a NaN in a filter's state may stay
    /// there). The first NaN poisons the IIR state, so each value gets its
    /// own fresh-stage render (each value alone, on both channels, at
    /// several positions, Tasks 8-9 review), and three mixed renders start
    /// with a different value (NaN first, inf first, payload first), so
    /// every value meets clean state at least once (Console's inf path,
    /// where `softKneeDelta(inf)` is finite, included).
    static func runNonFiniteInput(stage: Int32, params: [String: Double],
                                  sourceLocation: SourceLocation = #_sourceLocation) {
        var blocks = [Block(frames: 512, params: params)]
        blocks += (1..<30).map { _ in Block(frames: 512) }
        let clean = hot(frames: frames(blocks))
        func render(_ name: String, _ values: [Float]) {
            var input = clean
            for (k, i) in stride(from: 5 * 512, to: 5 * 512 + 40, by: 3).enumerated() {
                input.l[i] = values[k % values.count]
                input.r[i] = values[(k + 1) % values.count]
            }
            expectIdentical(stage: stage, blocks, input: input, check: .none, "non-finite input, \(name)",
                            sourceLocation: sourceLocation)
        }
        let v = nonFiniteValues
        for x in v { render("\(x) (bits 0x\(String(x.bitPattern, radix: 16))) alone", [x]) }
        render("NaN first", v)
        render("inf first", [v[3], v[4], v[0], v[1], v[2]])
        render("payload first", [v[1], v[3], v[2], v[4], v[0]])
    }

    /// 200 blocks of 512 on one unit of `stage` with a params update every
    /// 3 blocks (alternating `a` and `b`) and a reset every 50: no malloc,
    /// no operator new.
    static func expectNoAllocation(stage: Int32, _ a: [String: Double], _ b: [String: Double],
                                   sourceLocation: SourceLocation = #_sourceLocation) {
        var type = stage
        let u = gdsp_master_unit_create(&type, 1, 44100)!
        defer { gdsp_master_unit_destroy(u) }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let src = hot(frames: n)
        let pa = UnsafeMutablePointer<GDSPMasterParams>.allocate(capacity: 2)
        defer { pa.deallocate() }
        pa.initialize(to: GDSPMasterParams(a))
        (pa + 1).initialize(to: GDSPMasterParams(b))
        var gr: Float = 0
        src.l.withUnsafeBufferPointer { sl in
            src.r.withUnsafeBufferPointer { sr in
                gdsp_malloc_counter_begin()
                gdsp_alloc_counter_begin()
                for i in 0..<200 {
                    if i % 3 == 0 { gdsp_master_unit_update(u, 0, pa + (i / 3) % 2) }
                    if i % 50 == 25 { gdsp_master_unit_reset(u, 0) }
                    l.update(from: sl.baseAddress!, count: n)
                    r.update(from: sr.baseAddress!, count: n)
                    gdsp_master_unit_process(u, 0, l, r, Int32(n))
                    gr += gdsp_master_unit_gain_reduction(u, stage)
                }
                let news = gdsp_alloc_counter_end()
                let mallocs = gdsp_malloc_counter_end()
                #expect(mallocs == 0, "malloc counter \(mallocs)", sourceLocation: sourceLocation)
                #expect(news == 0, "operator new counter \(news)", sourceLocation: sourceLocation)
            }
        }
        // The stage itself ran (not a NONE passthrough), every frame.
        var probe = GDSPMasterStageProbe()
        gdsp_master_unit_probe(u, 0, &probe)
        #expect(probe.type == stage, "probe type \(probe.type)", sourceLocation: sourceLocation)
        #expect(probe.processedFrames == Int64(200 * n), "frames \(probe.processedFrames)",
                sourceLocation: sourceLocation)
        if stage == Int32(GDSP_MASTER_COMPRESSOR) || stage == Int32(GDSP_MASTER_LIMITER) {
            #expect(gr > 0, "the meter moved", sourceLocation: sourceLocation)
        }
    }

    /// Create and destroy of a one-stage unit of `stage`, five times: each
    /// destroy frees exactly what its create allocated (the malloc
    /// counter's events match), and the stage allocates more than a NONE
    /// unit (its state exists).
    static func expectCreateDestroyBalanced(stage: Int32, sampleRate: Int32 = 44100,
                                            sourceLocation: SourceLocation = #_sourceLocation) {
        func cycle(_ t: Int32) -> (create: Int64, destroy: Int64) {
            var type = t
            gdsp_malloc_counter_begin()
            let u = gdsp_master_unit_create(&type, 1, sampleRate)
            let created = gdsp_malloc_counter_end()
            gdsp_malloc_counter_begin()
            gdsp_master_unit_destroy(u)
            let destroyed = gdsp_malloc_counter_end()
            return (created, destroyed)
        }
        // The first create of a process can touch lazy state: warm both.
        _ = cycle(Int32(GDSP_MASTER_NONE))
        _ = cycle(stage)
        let none = cycle(Int32(GDSP_MASTER_NONE))
        for i in 0..<5 {
            let c = cycle(stage)
            #expect(c.create == c.destroy, "cycle \(i): \(c.create) allocations, \(c.destroy) frees",
                    sourceLocation: sourceLocation)
            #expect(c.create > none.create, "cycle \(i): no stage state (\(c.create) vs NONE \(none.create))",
                    sourceLocation: sourceLocation)
        }
    }
}
