import Testing
import Foundation
import Accelerate
import GroovyDSP
@testable import GroovyBox

/// The portable soft clip of FX to C++ item 4 (Task 2; plan
/// docs/plans/2026-12-10-fx-to-cpp-4-plan.md, ruling 9; design
/// "Apple routines the C++ cannot match", the tanh bullet).
///
/// The master soft clip used vForce's `vvtanhf` and the stems libm `tanhf`,
/// neither reproducible in portable C++. Both now use `PortableTanh` (a
/// cephes-style tanh with its own exp), written identically in Swift and
/// C++ (`Sources/GroovyDSP/PortableTanh.h`). The compressor's NY parallel
/// mix lost its fused `vDSP_vsma` the same way (ruling 10). This suite pins
/// the portable functions (golden bit patterns, Swift against C++ over
/// sweeps, accuracy, special values, the soft-clip loops) and measures
/// what the swaps do to the sound against the old Apple routines (the
/// debug-only `MasterLegacy.appleForTesting` seam; figures `APPLESWAP`,
/// recorded in the plan's audit section).
@Suite("Portable tanh")
struct PortableTanhTests {

    // MARK: sweeps

    /// Every `step`-th float bit pattern from +0 up to `top`, in order.
    static func sweep(step: UInt32, upTo top: Float) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(Int(top.bitPattern / step) + 1)
        var b: UInt32 = 0
        while b <= top.bitPattern {
            out.append(Float(bitPattern: b))
            b &+= step
        }
        return out
    }

    /// The tanh sweep: every 97th bit pattern in [0, 10] (about 11M values).
    static let tanhSweep = sweep(step: 97, upTo: 10)

    /// Special values (`portableTanhSpecials`), also laid into the loops.
    static let specials: [Float] = [
        .nan, -.nan, Float(bitPattern: 0x7FC0_1234), .infinity, -.infinity, 0, -0.0,
        .leastNonzeroMagnitude, -.leastNonzeroMagnitude, Float(bitPattern: 0x0040_0000),
        -Float(bitPattern: 0x0040_0000), .leastNormalMagnitude, 8.9, -8.9, 9, -9, 9.1, -9.1,
        0.625, -0.625, Float(0.625).nextDown, Float(-0.625).nextUp, Float(0.625).nextUp, .greatestFiniteMagnitude,
        -.greatestFiniteMagnitude,
    ]

    // MARK: golden

    /// The golden inputs: specials of the boundaries, their negatives,
    /// inf, NaN and seeded values (64 in all).
    static func goldenInputs() -> [Float] {
        let base: [Float] = [0, 1e-30, 1e-8, 0.1, 0.5, 0.6249999, 0.625, 0.6250001,
                             1, 2, 3, 5, 8.999999, 9, 9.000001, 20, 1e30]
        var xs: [Float] = []
        for v in base { xs.append(v); xs.append(-v) }
        xs += [.infinity, -.infinity, Float(bitPattern: 0x7FC0_0000)]
        var rng = SplitMix64(seed: 0x7A9B)
        while xs.count < 64 {
            let u = Double(rng.next() >> 11) / Double(1 << 53)
            xs.append(Float((u * 2 - 1) * 12))
        }
        return xs
    }

    /// (input bits, output bits), generated once from the Swift
    /// implementation (2026-12-10). A later non-Apple build of GroovyDSP
    /// checks itself against it.
    static let golden: [(UInt32, UInt32)] = [
        (0x00000000, 0x00000000), (0x80000000, 0x80000000), (0x0DA24260, 0x0DA24260),
        (0x8DA24260, 0x8DA24260), (0x322BCC77, 0x322BCC77), (0xB22BCC77, 0xB22BCC77),
        (0x3DCCCCCD, 0x3DCC1EBC), (0xBDCCCCCD, 0xBDCC1EBC), (0x3F000000, 0x3EEC9A9F),
        (0xBF000000, 0xBEEC9A9F), (0x3F1FFFFE, 0x3F0DFA3E), (0xBF1FFFFE, 0xBF0DFA3E),
        (0x3F200000, 0x3F0DFA40), (0xBF200000, 0xBF0DFA40), (0x3F200002, 0x3F0DFA41),
        (0xBF200002, 0xBF0DFA41), (0x3F800000, 0x3F42F7D6), (0xBF800000, 0xBF42F7D6),
        (0x40000000, 0x3F76CA83), (0xC0000000, 0xBF76CA83), (0x40400000, 0x3F7EBBE9),
        (0xC0400000, 0xBF7EBBE9), (0x40A00000, 0x3F7FFA0D), (0xC0A00000, 0xBF7FFA0D),
        (0x410FFFFF, 0x3F7FFFFF), (0xC10FFFFF, 0xBF7FFFFF), (0x41100000, 0x3F800000),
        (0xC1100000, 0xBF800000), (0x41100001, 0x3F800000), (0xC1100001, 0xBF800000),
        (0x41A00000, 0x3F800000), (0xC1A00000, 0xBF800000), (0x7149F2CA, 0x3F800000),
        (0xF149F2CA, 0xBF800000), (0x7F800000, 0x3F800000), (0xFF800000, 0xBF800000),
        (0x7FC00000, 0x7FC00000), (0x41346C9F, 0x3F800000), (0xBFA6721C, 0xBF5C9FEA),
        (0xC10ADDE0, 0xBF7FFFFF), (0x4087FEA0, 0x3F7FE554), (0xC0A5E4F5, 0xBF7FFBE2),
        (0xC0DBBD71, 0xBF7FFFDC), (0xC13D57D2, 0xBF800000), (0x3FD453B1, 0x3F6E1825),
        (0x40BA28B0, 0x3F7FFED7), (0xC06196B6, 0xBF7F8E5E), (0xC0E858B9, 0xBF7FFFEF),
        (0x400062B4, 0x3F76E63E), (0xC0B0721B, 0xBF7FFDDF), (0xBF2D9ABB, 0xBF171E94),
        (0xC0913548, 0xBF7FF101), (0xC11D195C, 0xBF800000), (0xBCC7153F, 0xBCC70B37),
        (0xC0DF88AF, 0xBF7FFFE3), (0xC007CC43, 0xBF78C123), (0x40D95BF8, 0x3F7FFFD6),
        (0xC0C365CD, 0xBF7FFF59), (0xC0A40D17, 0xBF7FFB61), (0x4133DEC4, 0x3F800000),
        (0x3F374AE3, 0x3F1D4A70), (0xBFC177BC, 0xBF683E31), (0x4116866E, 0x3F800000),
        (0x4015D239, 0x3F7B4D3E),
    ]

    @Test func portableTanhGolden() {
        let xs = Self.goldenInputs()
        #expect(xs.count == 64)
        #expect(Self.golden.count == 64)
        for (i, (inBits, outBits)) in Self.golden.enumerated() {
            #expect(inBits == xs[i].bitPattern, "golden input \(i)")
            let x = Float(bitPattern: inBits)
            #expect(PortableTanh.tanh(x).bitPattern == outBits, "Swift tanh(0x\(String(inBits, radix: 16)))")
            #expect(gdsp_portable_tanh(x).bitPattern == outBits, "C++ tanh(0x\(String(inBits, radix: 16)))")
        }
    }

    // MARK: Swift against C++

    @Test func portableTanhMatchesCpp() {
        var mismatches = 0
        var first: Float?
        for v in Self.tanhSweep {
            for x in [v, -v] where PortableTanh.tanh(x).bitPattern != gdsp_portable_tanh(x).bitPattern {
                mismatches += 1
                if first == nil { first = x }
            }
        }
        #expect(mismatches == 0, "tanh: \(mismatches) mismatches, first at \(String(describing: first))")

        var expMismatches = 0
        var b: UInt32 = 0
        let top = Float(18).bitPattern
        while b <= top {
            let x = Float(bitPattern: b)
            if PortableTanh.exp(x).bitPattern != gdsp_portable_exp(x).bitPattern { expMismatches += 1 }
            b &+= 31
        }
        #expect(expMismatches == 0, "exp: \(expMismatches) mismatches")
        // The exp is accurate too (it feeds the tanh): within 2 ulp of exp.
        var maxUlp: Double = 0
        b = 0
        while b <= top {
            let x = Float(bitPattern: b)
            let p = PortableTanh.exp(x)
            maxUlp = max(maxUlp, abs(Double(p) - Foundation.exp(Double(x))) / Double(p.ulp))
            b &+= 997
        }
        print("PORTABLETANH exp max error \(maxUlp) ulp")
        #expect(maxUlp <= 2)
    }

    @Test func portableTanhAccuracy() {
        var maxUlp: Double = 0
        var maxAbs: Double = 0
        var worst: Float = 0
        for v in Self.tanhSweep {
            for x in [v, -v] {
                let t = PortableTanh.tanh(x)
                let err = abs(Double(t) - Foundation.tanh(Double(x)))
                let ulps = t == 0 ? (err == 0 ? 0 : .infinity) : err / Double(t.ulp)
                if ulps > maxUlp { maxUlp = ulps; worst = x }
                maxAbs = max(maxAbs, err)
            }
        }
        let absDB = maxAbs == 0 ? -Double.infinity : 20 * log10(maxAbs)
        print("PORTABLETANH max error \(maxUlp) ulp (at \(worst)), \(absDB) dB absolute")
        #expect(maxUlp <= 1.5)
        #expect(absDB <= -140)
    }

    @Test func portableTanhSpecials() {
        for f in [PortableTanh.tanh, gdsp_portable_tanh] {
            #expect(f(.nan).isNaN)
            let payload = Float(bitPattern: 0x7FC0_1234)
            #expect(f(payload).bitPattern == payload.bitPattern, "NaN in returns the input")
            #expect(f(.infinity) == 1)
            #expect(f(-.infinity) == -1)
            #expect(f(-0.0).bitPattern == (-0.0 as Float).bitPattern, "-0 -> -0")
            #expect(f(0).bitPattern == 0)
            let denormal = Float(bitPattern: 0x0040_0000)
            #expect(f(denormal) == denormal)
            #expect(f(-denormal) == -denormal)
            #expect(f(.leastNonzeroMagnitude) == .leastNonzeroMagnitude)
            #expect(f(9) == 1 && f(9.1) == 1 && f(-9.1) == -1)
            #expect(f(8.9) < 1 && f(8.9) > 0.9999)
            #expect(f(.greatestFiniteMagnitude) == 1)
        }
        // Monotonic non-decreasing and odd bit for bit over the sweep.
        var previous: Float = 0
        var monotonic = true
        var odd = true
        for v in Self.tanhSweep {
            let t = PortableTanh.tanh(v)
            if t < previous { monotonic = false }
            previous = t
            if PortableTanh.tanh(-v).bitPattern != (-t).bitPattern { odd = false }
        }
        #expect(monotonic, "tanh is monotonic over [0, 10]")
        #expect(odd, "tanh(-x) == -tanh(x) bit for bit")
        // Across the 0.625 boundary.
        #expect(PortableTanh.tanh(Float(0.625).nextDown) <= PortableTanh.tanh(0.625))
    }

    @Test func softClipCeilingPinned() {
        #expect(gdsp_soft_clip_ceiling().bitPattern == Const.softClipCeiling.bitPattern)
    }

    /// The (possibly vectorised) loops, not only the scalar function: the
    /// sweep and the specials through buffers of every remainder length at
    /// every start offset 0...3; `gdsp_soft_clip`, `PortableTanh.softClip`
    /// and the scalar `PortableTanh.tanh(x) * Const.softClipCeiling` all
    /// bit-equal (NaN at the same index).
    @Test func softClipLoopMatchesScalar() {
        var values: [Float] = []
        values.reserveCapacity(Self.tanhSweep.count * 2 + Self.specials.count)
        for v in Self.tanhSweep { values.append(v); values.append(-v) }
        values += Self.specials
        let ceiling = Const.softClipCeiling
        let expected = values.map { PortableTanh.tanh($0) * ceiling }
        let capacity = 4096 + 8
        let swiftBuf = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        let cppBuf = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        defer { swiftBuf.deallocate(); cppBuf.deallocate() }
        for length in [1, 3, 7, 513, 4096] {
            for offset in 0...3 {
                var mismatches = 0
                // Every value of the sweep through this length and offset
                // (the long sweep strided for the short lengths, so every
                // length sees about 1M values and the specials).
                let stride = length < 513 ? 11 : 1
                var start = 0
                while start < values.count {
                    let n = min(length, values.count - start)
                    let take = (start / length) % stride == 0 || start + n > values.count - Self.specials.count
                    if take {
                        for i in 0..<n {
                            swiftBuf[offset + i] = values[start + i]
                            cppBuf[offset + i] = values[start + i]
                        }
                        PortableTanh.softClip(swiftBuf + offset, count: n)
                        gdsp_soft_clip(cppBuf + offset, Int32(n))
                        for i in 0..<n {
                            let e = expected[start + i].bitPattern
                            if swiftBuf[offset + i].bitPattern != e || cppBuf[offset + i].bitPattern != e {
                                mismatches += 1
                            }
                        }
                    }
                    start += n
                }
                #expect(mismatches == 0, "length \(length) offset \(offset): \(mismatches) mismatches")
            }
        }
    }

    // MARK: APPLESWAP measurements

    static func peakDB(_ a: [Float], _ b: [Float]) -> Double {
        var p: Double = 0
        for i in a.indices { p = max(p, abs(Double(a[i]) - Double(b[i]))) }
        return p == 0 ? -.infinity : 20 * log10(p)
    }

    /// The seeded test input scaled to the peak `peak`.
    static func scaledInput(frames: Int, peak: Float) -> (l: [Float], r: [Float]) {
        let (l, r) = TrackFXFidelity.input(frames: frames, seed: 0x5AC1)
        let m = max(l.map(abs).max()!, r.map(abs).max()!)
        return (l.map { $0 / m * peak }, r.map { $0 / m * peak })
    }

    /// `effects` (built by `make`, once with the seam on) over `input` in
    /// blocks of 512.
    static func renderChain(_ make: () -> [MasterBusEffect], params: [String: Double],
                            input: (l: [Float], r: [Float])) -> (l: [Float], r: [Float]) {
        let effects = make()
        for e in effects { e.updateParams(params) }
        var outL: [Float] = []
        var outR: [Float] = []
        var offset = 0
        while offset < input.l.count {
            let n = min(512, input.l.count - offset)
            var l = Array(input.l[offset..<offset + n])
            var r = Array(input.r[offset..<offset + n])
            for e in effects { e.process(left: &l, right: &r, frameCount: n, sampleRate: Const.sampleRate) }
            outL += l
            outR += r
            offset += n
        }
        return (outL, outR)
    }

    /// The NY parallel mix's formula, at an asymmetric MIX (0.25, so a
    /// dry / wet swap shows): the output equals `dry * (1 - m) + wet * m`,
    /// built independently from the dry input and the same compressor's
    /// fully wet render (MIX 1). The detector reads the input, so both
    /// renders apply the same gain, and the expectation is bit for bit.
    @Test func compressorNYMixFormula() {
        let input = Self.scaledInput(frames: Const.sampleRate, peak: 1)
        let m = 0.25
        let base = ["comp_threshold": -24.0]
        let wet = Self.renderChain({ [BusCompressor()] }, params: base.merging(["comp_mix": 1]) { $1 }, input: input)
        let comp = BusCompressor()
        comp.updateParams(base.merging(["comp_mix": m]) { $1 })
        var mixed = (l: [Float](), r: [Float]())
        var peakGR: Float = 0
        var offset = 0
        while offset < input.l.count {
            let n = min(512, input.l.count - offset)
            var l = Array(input.l[offset..<offset + n])
            var r = Array(input.r[offset..<offset + n])
            comp.process(left: &l, right: &r, frameCount: n, sampleRate: Const.sampleRate)
            peakGR = max(peakGR, comp.gainReductionDb)
            mixed.l += l
            mixed.r += r
            offset += n
        }
        #expect(peakGR > 3, "the compressor engages: \(peakGR) dB")
        #expect(Self.peakDB(wet.l, input.l) > -40, "the wet render differs from the dry")
        let dryMix = Float(1 - m), wetMix = Float(m)
        var mismatches = 0
        for i in input.l.indices {
            let el = input.l[i] * dryMix + wet.l[i] * wetMix
            let er = input.r[i] * dryMix + wet.r[i] * wetMix
            if el.bitPattern != mixed.l[i].bitPattern || er.bitPattern != mixed.r[i].bitPattern { mismatches += 1 }
        }
        #expect(mismatches == 0, "NY mix at MIX \(m): \(mismatches) samples off dry * (1 - m) + wet * m")
    }

    @Test func appleSwapMeasured() {
        let frames = 2 * Const.sampleRate
        // (a) the soft clip alone.
        for peak: Float in [0.5, 1, 2, 4] {
            let input = Self.scaledInput(frames: frames, peak: peak)
            var newL = input.l, newR = input.r
            newL.withUnsafeMutableBufferPointer { PortableTanh.softClip($0.baseAddress!, count: frames) }
            newR.withUnsafeMutableBufferPointer { PortableTanh.softClip($0.baseAddress!, count: frames) }
            // The pass-4 soft clip before item 4.
            func legacy(_ x: [Float]) -> [Float] {
                var x = x
                x.withUnsafeMutableBufferPointer { buf in
                    var n = Int32(frames)
                    vvtanhf(buf.baseAddress!, buf.baseAddress!, &n)
                    var ceiling = Const.softClipCeiling
                    vDSP_vsmul(buf.baseAddress!, 1, &ceiling, buf.baseAddress!, 1, vDSP_Length(frames))
                }
                return x
            }
            let oldL = legacy(input.l), oldR = legacy(input.r)
            let d = max(Self.peakDB(newL, oldL), Self.peakDB(newR, oldR))
            print("APPLESWAP softclip peak \(peak): \(d) dB")
            #expect(d > -.infinity && d < -130, "soft clip at peak \(peak): \(d) dB")
        }

        // (b) the compressor's NY mix alone, (c) followed by Tape,
        // Transformer and Valve at defaults.
        let input = Self.scaledInput(frames: frames, peak: 1)
        func comp() -> [MasterBusEffect] { [BusCompressor()] }
        func compAnalog() -> [MasterBusEffect] {
            [BusCompressor(), TapeMachine(sampleRate: Const.sampleRate),
             TransformerSaturation(sampleRate: Const.sampleRate), ValveAmplifier(sampleRate: Const.sampleRate)]
        }
        // At MIX 0.5 both gains are powers of two, so both products are
        // exact and the fused and unfused sums round the same: the swap
        // cannot move it (asserted equal). 0.6 and 0.9 must differ.
        for mix in [0.5, 0.6, 0.9] {
            let params = ["comp_mix": mix, "comp_threshold": -24.0]
            for (label, make) in [("compressor", comp), ("compressor+tape+xform+valve", compAnalog)] {
                let new = Self.renderChain(make, params: params, input: input)
                let old = MasterLegacy.$appleForTesting.withValue(true) {
                    Self.renderChain(make, params: params, input: input)
                }
                #expect(new.l.contains { abs($0) > 0.01 }, "\(label) mix \(mix) is audible")
                let d = max(Self.peakDB(new.l, old.l), Self.peakDB(new.r, old.r))
                print("APPLESWAP \(label) mix \(mix): \(d) dB")
                if mix == 0.5 {
                    #expect(d == -.infinity, "\(label) mix 0.5: exact products, \(d) dB")
                } else {
                    // Bars from the measured figures (-144.5 / -150.5 dB
                    // alone, -78.2 / -80.7 dB through the analog stages).
                    let bar: Double = label == "compressor" ? -130 : -70
                    #expect(d > -.infinity && d < bar, "\(label) mix \(mix): \(d) dB, bar \(bar) dB")
                }
            }
        }

        // (d) the stems soft clip (libm tanh before item 4).
        for peak: Float in [0.5, 1, 2, 4] {
            let input = Self.scaledInput(frames: frames, peak: peak)
            let new = input.l.map { PortableTanh.tanh($0) * Const.softClipCeiling }
            let old = input.l.map { tanh($0) * Const.softClipCeiling }
            let d = Self.peakDB(new, old)
            print("APPLESWAP stems peak \(peak): \(d) dB")
            #expect(d > -.infinity && d < -130, "stems at peak \(peak): \(d) dB")
        }
    }
}
