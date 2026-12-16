import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Portable libm follow-up (plan
/// docs/plans/2026-12-15-portable-libm-followup-plan.md, Task 2, rulings 6
/// and 7, R-2, R-3, R-5 and R-6): the double-precision portable functions of
/// `PortableMathD.h` (exp, exp2, natural log, log1p, pow), pinned through
/// their C pins (`gdsp_portable_exp_d`, `gdsp_portable_exp2_d`,
/// `gdsp_portable_log_d`, `gdsp_portable_log1p_d`, `gdsp_portable_pow_d`):
/// golden 64-bit patterns (the cross-platform pin), accuracy against double
/// libm (R-2: within 2 double ulps; `pow` within `2 + 3 |y ln x|` on
/// `|y ln x| <= 64`, R-3 / R-6; the float projection within 0.51 float
/// ulp), the
/// hard points against references computed offline in arbitrary precision,
/// and the special values. Task 3 (R-4) adds sin, cos, tan, tanh and atan2
/// (`gdsp_portable_sin_d`, `_cos_d`, `_tan_d`, `_tanh_d`, `_atan2_d`): the
/// same four kinds of check, tan measured against `DDRef` (Darwin's tan is
/// up to 2.5 ulps off), the trig accuracy domain |x| <= 2^10.
@Suite("Portable double exp, log, pow, trig, tanh and atan2")
struct PortableMathDoubleTests {

    // MARK: helpers

    /// R-2 (b): the double bar, in double ulps.
    static let doubleUlpBar = 2.0
    /// R-3: `portablePowD`'s claimed range of `|y ln x|`.
    static let powRange = 64.0

    /// `portablePowD`'s bar in double ulps at `t = |y ln x|`, ruling R-6
    /// (Task 2, accepted by the coordinator). R-3 set `2 + t`, but a
    /// plain-double `exp(y log x)` cannot meet it: an error e in the log
    /// (about an ulp of the log, relative) and the product's rounding (half
    /// an ulp) become a relative error of about t (e + 2^-53) in the
    /// result, and a relative 2^-52 is up to 2 ulps of the result, so the
    /// error grows as about 3 t on top of exp's own (R-2's 2 ulps). Measured:
    /// 8.6 ulps at pow(10, -2...2) (t up to 4.6), where `2 + t` allows 6.6.
    /// Only a double-double log (which R-3 rules out) would meet `2 + t`.
    /// The float projection stays within 0.51 float ulp everywhere (bar
    /// (a)), and at t = 64 the bar is 4.3e-14 relative, far under a float
    /// ulp.
    static func powBar(_ t: Double) -> Double { 2 + 3 * t }

    /// The error of `p` against the reference `r` in double ulps (the
    /// smaller of the two ulps). R-5: a non-finite result or reference is a
    /// failure (infinite error) unless both are non-finite of the same
    /// class.
    static func ulpErrorD(_ p: Double, _ r: Double) -> Double {
        if p.isFinite && r.isFinite {
            if p == r { return 0 }
            return abs(p - r) / min(p.ulp, r.ulp)
        }
        if p.isNaN && r.isNaN { return 0 }
        if p.isInfinite && r.isInfinite && (p < 0) == (r < 0) { return 0 }
        return .infinity
    }

    /// The largest double error and float-projection error over a sweep.
    struct Worst: CustomStringConvertible {
        var d = 0.0
        var dAt = 0.0
        var f = 0.0
        var fAt = 0.0
        var points = 0
        /// pow only: the largest error over R-3's original `2 + t`, printed
        /// as information (R-6 replaced that bar).
        var r3 = 0.0

        /// Adds one point; `scale` divides the double error (pow: the R-6
        /// bar over the R-2 one), so `d` is always compared with 2.
        mutating func add(_ x: Double, _ p: Double, _ r: Double, scale: Double = 1, t: Double? = nil) {
            // R-5: only normal-range results are swept.
            guard r.isFinite, r == 0 || abs(r) >= Double.leastNormalMagnitude else { return }
            points += 1
            if let t { r3 = max(r3, ulpErrorD(p, r) / (2 + t)) }
            let u = ulpErrorD(p, r) / scale
            if u > d { d = u; dAt = x }
            let uf = PortableMathTests.ulpError(Float(p), r)
            if uf > f { f = uf; fAt = x }
        }

        var description: String {
            "\(d) ulp at \(dAt), float \(f) ulp at \(fAt) (\(points) points)"
                + (r3 > 0 ? "; error over R-3's 2 + |y ln x|: \(r3)" : "")
        }
        var passes: Bool { d <= PortableMathDoubleTests.doubleUlpBar && f <= PortableMathTests.ulpBar }
    }

    static func linear(_ a: Double, _ b: Double, _ n: Int) -> [Double] {
        (0..<n).map { a + (b - a) * Double($0) / Double(n - 1) }
    }

    static func logSpaced(_ a: Double, _ b: Double, _ n: Int) -> [Double] {
        let la = Foundation.log(a)
        let lb = Foundation.log(b)
        return (0..<n).map { Foundation.exp(la + (lb - la) * Double($0) / Double(n - 1)) }
    }

    static func sweep(_ xs: [Double], _ f: (Double) -> Double, _ ref: (Double) -> Double) -> Worst {
        var w = Worst()
        for x in xs { w.add(x, f(x), ref(x)) }
        return w
    }

    /// pow over a grid, each point against `powBar(|y ln x|)` (reported
    /// scaled to 2, so `passes` checks it), with every point inside R-3's
    /// range.
    static func powSweep(_ xs: [Double], _ ys: [Double]) -> Worst {
        var w = Worst()
        for x in xs {
            for y in ys {
                let t = abs(y * Foundation.log(x))
                precondition(t <= powRange, "grid point outside R-3's range")
                w.add(x, gdsp_portable_pow_d(x, y), Foundation.pow(x, y), scale: powBar(t) / doubleUlpBar, t: t)
            }
        }
        return w
    }

    static func hex(_ v: UInt64) -> String { "0x" + String(v, radix: 16, uppercase: true).leftPadD(16) }

    // MARK: golden

    static let nanIn = Double(bitPattern: 0x7FF8_0000_0000_0000)

    static let expInputs: [Double] = [
        -745.2, -708.4, -2 * 30, -1e-300, 0, -0.0, 1e-10, 0.5, 1, 88.7, 709.7, 709.8, .infinity, -.infinity, nanIn,
    ]
    static let exp2Inputs: [Double] = [-1074.5, -1022, -1, 0, 0.3, 1, 1023.9, 1024]
    static let logInputs: [Double] = [
        .leastNonzeroMagnitude, 1e-300, 0.001, 0.5, 1, 2, 1e300, 0, -1, .infinity,
    ]
    /// exp(-2 * 0.001) as its correctly rounded double (ADAA's argument at
    /// a = 0.001).
    static let log1pInputs: [Double] = [
        -1, -0.5, -1e-20, 0, 1e-20, 1e-8, Double(bitPattern: 0x3FEF_EFA1_E333_CD77), 0.5, 1, 1e10,
    ]
    /// The float table's pairs in double, and four site values.
    static let powInputs: [(Double, Double)] = PortableMathTests.powInputs.map { (Double($0.0), Double($0.1)) } + [
        (10, -6.02 / 20), (100, 0.37), (1000, 0.5), (2, 24.0 / 12),
    ]

    /// (input bits, output bits), recorded once from the implementation
    /// (macOS arm64, 2026-12-16). The cross-platform pin.
    static let goldenExp: [(UInt64, UInt64)] = [
        (0xC08749999999999A, 0x0000000000000000), (0xC086233333333333, 0x0000000000000000),
        (0xC04E000000000000, 0x3A85AE191A99585A), (0x81A56E1FC2F8F359, 0x3FF0000000000000),
        (0x0000000000000000, 0x3FF0000000000000), (0x8000000000000000, 0x3FF0000000000000),
        (0x3DDB7CDFD9D7BDBB, 0x3FF000000006DF38), (0x3FE0000000000000, 0x3FFA61298E1E069C),
        (0x3FF0000000000000, 0x4005BF0A8B145769), (0x40562CCCCCCCCCCD, 0x47EF4705BBFFAE5C),
        (0x40862D999999999A, 0x7FED75AE7A50EE14), (0x40862E6666666666, 0x7FF0000000000000),
        (0x7FF0000000000000, 0x7FF0000000000000), (0xFFF0000000000000, 0x0000000000000000),
        (0x7FF8000000000000, 0x7FF8000000000000),
    ]
    static let goldenExp2: [(UInt64, UInt64)] = [
        (0xC090CA0000000000, 0x0000000000000000), (0xC08FF00000000000, 0x0010000000000000),
        (0xBFF0000000000000, 0x3FE0000000000000), (0x0000000000000000, 0x3FF0000000000000),
        (0x3FD3333333333333, 0x3FF3B2C47BFF8329), (0x3FF0000000000000, 0x4000000000000000),
        (0x408FFF3333333333, 0x7FEDDB680117AA8E), (0x4090000000000000, 0x7FF0000000000000),
    ]
    static let goldenLog: [(UInt64, UInt64)] = [
        (0x0000000000000001, 0xC0874385446D71C3), (0x01A56E1FC2F8F359, 0xC085963447F87FB5),
        (0x3F50624DD2F1A9FC, 0xC01BA18A998FFFA0), (0x3FE0000000000000, 0xBFE62E42FEFA39EF),
        (0x3FF0000000000000, 0x0000000000000000), (0x4000000000000000, 0x3FE62E42FEFA39EF),
        (0x7E37E43C8800759C, 0x4085963447F87FB5), (0x0000000000000000, 0xFFF0000000000000),
        (0xBFF0000000000000, 0x7FF8000000000000), (0x7FF0000000000000, 0x7FF0000000000000),
    ]
    static let goldenLog1p: [(UInt64, UInt64)] = [
        (0xBFF0000000000000, 0xFFF0000000000000), (0xBFE0000000000000, 0xBFE62E42FEFA39EF),
        (0xBBC79CA10C924223, 0xBBC79CA10C924223), (0x0000000000000000, 0x0000000000000000),
        (0x3BC79CA10C924223, 0x3BC79CA10C924223), (0x3E45798EE2308C3A, 0x3E45798EE0636111),
        (0x3FEFEFA1E333CD77, 0x3FE62612E4803837), (0x3FE0000000000000, 0x3FD9F323ECBF984C),
        (0x3FF0000000000000, 0x3FE62E42FEFA39EF), (0x4202A05F20000000, 0x4037069E2AA3184E),
    ]
    /// (x bits, y bits, output bits), recorded as `goldenExp`.
    static let goldenPow: [(UInt64, UInt64, UInt64)] = [
        (0x0000000000000000, 0x0000000000000000, 0x3FF0000000000000),
        (0x0000000000000000, 0x4008000000000000, 0x0000000000000000),
        (0x0000000000000000, 0xBFF0000000000000, 0x7FF0000000000000),
        (0x3FF0000000000000, 0x7FF8000000000000, 0x3FF0000000000000),
        (0x7FF8000000000000, 0x0000000000000000, 0x3FF0000000000000),
        (0x4000000000000000, 0x3FE0000000000000, 0x3FF6A09E667F3BCC),
        (0x3FEB333340000000, 0x402E000000000000, 0x3FB65CD9380FCE10),
        (0x3FD3333340000000, 0x3FE99999A0000000, 0x3FD86D6921F7BFEF),
        (0x3FF3333340000000, 0x3FD0000000000000, 0x3FF0BF047FB309F1),
        (0x3F847AE140000000, 0x3FD0000000000000, 0x3FD43D1360628F3D),
        (0x3EB0C6F7A0000000, 0x403E000000000000, 0x1A90991A86E2CA77),
        (0x408F400000000000, 0xC03E000000000000, 0x2D404BD984990E90),
        (0xC000000000000000, 0x4008000000000000, 0xC01FFFFFFFFFFFFE),
        (0xC000000000000000, 0x3FE0000000000000, 0x7FF8000000000000),
        (0x7FF0000000000000, 0xBFF0000000000000, 0x0000000000000000),
        (0x3FE0000000000000, 0x7FF0000000000000, 0x0000000000000000),
        (0x4024000000000000, 0xBFD34395810624DD, 0x3FE000486CD31817),
        (0x4059000000000000, 0x3FD7AE147AE147AE, 0x4015FB4C6DA959B1),
        (0x408F400000000000, 0x3FE0000000000000, 0x403F9F6E4990F226),
        (0x4000000000000000, 0x4000000000000000, 0x4010000000000000),
    ]

    @Test func goldenExpLogD() {
        let record = ProcessInfo.processInfo.environment["GROOVY_PORTABLE_GOLDEN"] == "1"
        let sets: [(String, [Double], [(UInt64, UInt64)], (Double) -> Double)] = [
            ("EXPD", Self.expInputs, Self.goldenExp, gdsp_portable_exp_d),
            ("EXP2D", Self.exp2Inputs, Self.goldenExp2, gdsp_portable_exp2_d),
            ("LOGD", Self.logInputs, Self.goldenLog, gdsp_portable_log_d),
            ("LOG1PD", Self.log1pInputs, Self.goldenLog1p, gdsp_portable_log1p_d),
        ]
        for (name, xs, golden, f) in sets {
            if record {
                for x in xs { print("GOLDEN\(name) (\(Self.hex(x.bitPattern)), \(Self.hex(f(x).bitPattern))),") }
            }
            #expect(golden.count == xs.count, "\(name) golden count")
            for (i, g) in golden.enumerated() where i < xs.count {
                #expect(g.0 == xs[i].bitPattern, "golden \(name) input \(i)")
                let x = Double(bitPattern: g.0)
                #expect(f(x).bitPattern == g.1, "\(name)(\(x))")
            }
        }
        if record {
            for (x, y) in Self.powInputs {
                print("GOLDENPOWD (\(Self.hex(x.bitPattern)), \(Self.hex(y.bitPattern)), "
                    + "\(Self.hex(gdsp_portable_pow_d(x, y).bitPattern))),")
            }
        }
        #expect(Self.goldenPow.count == Self.powInputs.count, "POWD golden count")
        for (i, g) in Self.goldenPow.enumerated() where i < Self.powInputs.count {
            #expect(g.0 == Self.powInputs[i].0.bitPattern && g.1 == Self.powInputs[i].1.bitPattern,
                    "golden POWD input \(i)")
            let x = Double(bitPattern: g.0)
            let y = Double(bitPattern: g.1)
            #expect(gdsp_portable_pow_d(x, y).bitPattern == g.2, "POWD(\(x), \(y))")
        }
    }

    // MARK: accuracy (R-2, R-3)

    @Test func accuracyExpLogD() {
        let e = Self.sweep(Self.linear(-708, 709.7, 200_001), gdsp_portable_exp_d, Foundation.exp)
        let eSmall = Self.sweep(Self.linear(-1, 1, 200_001), gdsp_portable_exp_d, Foundation.exp)
        let e2 = Self.sweep(Self.linear(-1022, 1023, 200_001), gdsp_portable_exp2_d, Foundation.exp2)
        let e2Small = Self.sweep(Self.linear(-1, 1, 200_001), gdsp_portable_exp2_d, Foundation.exp2)
        let l = Self.sweep((0..<200_001).map { Foundation.exp2(-1022 + 2045 * Double($0) / 200_000) },
                           gdsp_portable_log_d, Foundation.log)
        let lNear1 = Self.sweep(Self.linear(0.5, 2, 200_001), gdsp_portable_log_d, Foundation.log)
        let l1Neg = Self.sweep(Self.logSpaced(1e-16, 0.999, 100_001).map { -$0 }, gdsp_portable_log1p_d,
                               Foundation.log1p)
        let l1Pos = Self.sweep(Self.logSpaced(1e-16, 1e6, 100_001), gdsp_portable_log1p_d, Foundation.log1p)
        let l1Adaa = Self.sweep(Self.linear(0, 1, 200_001), gdsp_portable_log1p_d, Foundation.log1p)
        let l1Tiny = Self.sweep(Self.logSpaced(1e-300, 1e-8, 100_001), gdsp_portable_log1p_d, Foundation.log1p)
        // pow on the site grids (R-3), every point within |y ln x| <= 64:
        // the knob tables' pow(hi / lo, n), pow(n, curve), the dB laws
        // pow(10, dB / 20), Waveguide's pow(100, position) and pow(2, x).
        let pKnob = Self.powSweep(Self.logSpaced(1, 2000, 401), Self.linear(0, 1, 501))
        let pCurve = Self.powSweep(Self.logSpaced(1e-6, 1, 401), Self.linear(0.25, 4, 501))
        let pDb = Self.powSweep([10], Self.linear(-2, 2, 200_001))
        let pPos = Self.powSweep([100], Self.linear(0, 1, 100_001))
        let pTwo = Self.powSweep([2], Self.linear(-48.0 / 12, 48.0 / 12, 100_001))
        let all: [(String, Worst)] = [
            ("exp", e), ("exp [-1, 1]", eSmall), ("exp2", e2), ("exp2 [-1, 1]", e2Small), ("log", l),
            ("log [0.5, 2]", lNear1), ("log1p (-0.999, 0)", l1Neg), ("log1p (0, 1e6]", l1Pos),
            ("log1p [0, 1]", l1Adaa), ("log1p [1e-300, 1e-8]", l1Tiny), ("pow knob", pKnob), ("pow curve", pCurve),
            ("pow 10^x", pDb), ("pow 100^x", pPos), ("pow 2^x", pTwo),
        ]
        for (name, w) in all {
            print("PORTABLEMATHD \(name): \(w)")
            #expect(w.passes, "\(name): \(w)")
            #expect(w.points > 0, "\(name): no point swept")
        }
    }

    // MARK: hard points (R-2)

    struct HardPoint {
        var fn: String
        var x: UInt64
        var y: UInt64?
        var ref: UInt64
    }

    /// Correctly rounded references, computed offline (2026-12-16) with
    /// Python's `decimal` module at 400 significant digits (exp, ln, and
    /// pow as exp(y ln x); log1p as ln(1 + x), or x - x^2 / 2 + x^3 / 3
    /// below 1e-30) and rounded to double by `float(Decimal)` (a correctly
    /// rounded conversion). The script stayed in the task's scratchpad
    /// (R-2), not committed. Rows: the ADAA ends (exp(-60), exp(-2e-4),
    /// log1p at 1, at exp(-60) and at exp(-2e-4)), log1p at small
    /// arguments, and pow at the largest |y ln x| the sites use (55.3:
    /// pow(1e-6, 4)) and at R-3's limit (pow(e^-16, 4), pow(e^16, 4)).
    static let hardPoints: [HardPoint] = [
        HardPoint(fn: "exp", x: 0xC04E000000000000, y: nil, ref: 0x3A85AE191A99585A), // -60 -> 8.75651076269652e-27
        HardPoint(fn: "exp", x: 0xBF2A36E2EB1C432D, y: nil, ref: 0x3FEFFE5C9C8DE6C4), // -0.0002
        HardPoint(fn: "exp", x: 0xBE45798EE2308C3A, y: nil, ref: 0x3FEFFFFFFAA19C48), // -1e-08
        HardPoint(fn: "exp", x: 0xBF60624DD2F1A9FC, y: nil, ref: 0x3FEFEFA1E333CD77), // -0.002
        HardPoint(fn: "exp", x: 0x3DDB7CDFD9D7BDBB, y: nil, ref: 0x3FF000000006DF38), // 1e-10
        HardPoint(fn: "exp", x: 0x3FE0000000000000, y: nil, ref: 0x3FFA61298E1E069C), // 0.5
        HardPoint(fn: "exp", x: 0x40862D999999999A, y: nil, ref: 0x7FED75AE7A50EE14), // 709.7
        HardPoint(fn: "exp", x: 0xC086226666666666, y: nil, ref: 0x00119E98B83DE7A3), // -708.3
        HardPoint(fn: "exp2", x: 0x3FD3333333333333, y: nil, ref: 0x3FF3B2C47BFF8329), // 0.3
        HardPoint(fn: "exp2", x: 0xBFD3333333333333, y: nil, ref: 0x3FE9FDF8BCCE533E), // -0.3
        HardPoint(fn: "exp2", x: 0x408FFF3333333333, y: nil, ref: 0x7FEDDB680117AA8E), // 1023.9
        HardPoint(fn: "exp2", x: 0xC08FED999999999A, y: nil, ref: 0x0013B2C47BFF827A), // -1021.7
        HardPoint(fn: "log", x: 0x01A56E1FC2F8F359, y: nil, ref: 0xC085963447F87FB5), // 1e-300
        HardPoint(fn: "log", x: 0x3FEFFFFDE7210BE9, y: nil, ref: 0xBEB0C6F82D74D230), // 0.999999
        HardPoint(fn: "log", x: 0x3FF000010C6F7A0B, y: nil, ref: 0x3EB0C6F713F33A1D), // 1.000001
        HardPoint(fn: "log", x: 0x0000000000000001, y: nil, ref: 0xC0874385446D71C3), // 5e-324
        HardPoint(fn: "log1p", x: 0x01A56E1FC2F8F359, y: nil, ref: 0x01A56E1FC2F8F359), // 1e-300
        HardPoint(fn: "log1p", x: 0x3BC79CA10C924223, y: nil, ref: 0x3BC79CA10C924223), // 1e-20
        HardPoint(fn: "log1p", x: 0x3E45798EE2308C3A, y: nil, ref: 0x3E45798EE0636111), // 1e-08
        HardPoint(fn: "log1p", x: 0x3F1A36E2EB1C432D, y: nil, ref: 0x3F1A368D06580001), // 1e-04
        HardPoint(fn: "log1p", x: 0xBE45798EE2308C3A, y: nil, ref: 0xBE45798EE3FDB764), // -1e-08
        HardPoint(fn: "log1p", x: 0xBF1A36E2EB1C432D, y: nil, ref: 0xBF1A3738D2CF1FEF), // -1e-04
        HardPoint(fn: "log1p", x: 0x3FF0000000000000, y: nil, ref: 0x3FE62E42FEFA39EF), // 1 -> ln 2
        HardPoint(fn: "log1p", x: 0x3A85AE191A99585A, y: nil, ref: 0x3A85AE191A99585A), // exp(-60)
        HardPoint(fn: "log1p", x: 0x3FEFFE5C9C8DE6C4, y: nil, ref: 0x3FE62D714A9212E9), // exp(-2e-4)
        HardPoint(fn: "log1p", x: 0x3FE0000000000000, y: nil, ref: 0x3FD9F323ECBF984C), // 0.5
        HardPoint(fn: "pow", x: 0x3EB0C6F7A0B5ED8D, y: 0x4010000000000000, ref: 0x3AF357C299A88EA6), // 1e-6, 4
        HardPoint(fn: "pow", x: 0x3EB0C6F7A0B5ED8D, y: 0x3FD0000000000000, ref: 0x3FA030DC4EA03A72), // 1e-6, 0.25
        HardPoint(fn: "pow", x: 0x409F400000000000, y: 0x3FEFF7CED916872B, ref: 0x409F036C5CC92401), // 2000, 0.999
        HardPoint(fn: "pow", x: 0x409F400000000000, y: 0x3FE0000000000000, ref: 0x40465C55827DF1D2), // 2000, 0.5
        HardPoint(fn: "pow", x: 0x4024000000000000, y: 0x4000000000000000, ref: 0x4059000000000000), // 10, 2
        HardPoint(fn: "pow", x: 0x4024000000000000, y: 0xC000000000000000, ref: 0x3F847AE147AE147B), // 10, -2
        HardPoint(fn: "pow", x: 0x4024000000000000, y: 0xBFD34395810624DD, ref: 0x3FE000486CD31817), // 10, -0.301
        HardPoint(fn: "pow", x: 0x4059000000000000, y: 0x3FD7AE147AE147AE, ref: 0x4015FB4C6DA959B1), // 100, 0.37
        HardPoint(fn: "pow", x: 0x4059000000000000, y: 0x3FEFF7CED916872B, ref: 0x4058E2983C5CA6A7), // 100, 0.999
        HardPoint(fn: "pow", x: 0x3E7E355BBAEE85CB, y: 0x4010000000000000, ref: 0x3A2969D47321E4CC), // e^-16, 4
        HardPoint(fn: "pow", x: 0x4160F2EBD0A80020, y: 0x4010000000000000, ref: 0x45B425982CF597CC), // e^16, 4
        HardPoint(fn: "pow", x: 0x408F400000000000, y: 0x3FE0000000000000, ref: 0x403F9F6E4990F227), // 1000, 0.5
        // Task 3 (same method; sin and cos by their Taylor series after a
        // reduction by pi / 2 in decimal, tan as their quotient, tanh as
        // (e^2x - 1) / (e^2x + 1), 120 digits): tan at the three doubles
        // nearest pi / 2 and 3 pi / 2, tanh at small arguments, either side
        // of its switch point (0.55) and below 22, and sin / cos next to
        // their zeros (pi, 2 pi, and k pi / 2 for the largest k with
        // k pi / 2 <= 2^10, R-4's domain end).
        HardPoint(fn: "tan", x: 0x3FF921FB54442D17, y: nil, ref: 0x4329153D9443ED0B), // pi / 2 - 1 ulp
        HardPoint(fn: "tan", x: 0x3FF921FB54442D18, y: nil, ref: 0x434D02967C31CDB5), // pi / 2
        HardPoint(fn: "tan", x: 0x3FF921FB54442D19, y: nil, ref: 0xC33617A15494767A), // pi / 2 + 1 ulp
        HardPoint(fn: "tan", x: 0x4012D97C7F3321D1, y: nil, ref: 0x430A8410087262E4), // 3 pi / 2 - 1 ulp
        HardPoint(fn: "tan", x: 0x4012D97C7F3321D2, y: nil, ref: 0x4333570EFD768923), // 3 pi / 2
        HardPoint(fn: "tan", x: 0x4012D97C7F3321D3, y: nil, ref: 0xC3142C0D64D5DE51), // 3 pi / 2 + 1 ulp
        HardPoint(fn: "tanh", x: 0x01A56E1FC2F8F359, y: nil, ref: 0x01A56E1FC2F8F359), // 1e-300
        HardPoint(fn: "tanh", x: 0x3BC79CA10C924223, y: nil, ref: 0x3BC79CA10C924223), // 1e-20
        HardPoint(fn: "tanh", x: 0x3E45798EE2308C3A, y: nil, ref: 0x3E45798EE2308C3A), // 1e-8
        HardPoint(fn: "tanh", x: 0x3F1A36E2EB1C432D, y: nil, ref: 0x3F1A36E2E9A4F662), // 1e-4
        HardPoint(fn: "tanh", x: 0x3FE1999999999999, y: nil, ref: 0x3FE00442F6419202), // 0.55 - 1 ulp
        HardPoint(fn: "tanh", x: 0x3FE199999999999A, y: nil, ref: 0x3FE00442F6419203), // 0.55
        HardPoint(fn: "tanh", x: 0x3FE199999999999B, y: nil, ref: 0x3FE00442F6419204), // 0.55 + 1 ulp
        HardPoint(fn: "tanh", x: 0x3FD0000000000000, y: nil, ref: 0x3FCF597EA69A1C86), // 0.25
        HardPoint(fn: "tanh", x: 0x3FF0000000000000, y: nil, ref: 0x3FE85EFAB514F394), // 1
        HardPoint(fn: "tanh", x: 0x4014000000000000, y: nil, ref: 0x3FEFFF419668DF11), // 5
        HardPoint(fn: "tanh", x: 0x4033000000000000, y: nil, ref: 0x3FEFFFFFFFFFFFFF), // 19
        HardPoint(fn: "tanh", x: 0x4035FFFFFFFFFFFF, y: nil, ref: 0x3FF0000000000000), // 22 - 1 ulp
        HardPoint(fn: "tanh", x: 0xBFD3333333333333, y: nil, ref: 0xBFD2A4DDA7D914FA), // -0.3
        HardPoint(fn: "sin", x: 0x400921FB54442D18, y: nil, ref: 0x3CA1A62633145C07), // pi
        HardPoint(fn: "cos", x: 0x400921FB54442D18, y: nil, ref: 0xBFF0000000000000),
        HardPoint(fn: "sin", x: 0x401921FB54442D18, y: nil, ref: 0xBCB1A62633145C07), // 2 pi
        HardPoint(fn: "cos", x: 0x401921FB54442D18, y: nil, ref: 0x3FF0000000000000),
        HardPoint(fn: "sin", x: 0x408FF4B50FA4AF56, y: nil, ref: 0xBFF0000000000000), // 651 pi / 2
        HardPoint(fn: "cos", x: 0x408FF4B50FA4AF56, y: nil, ref: 0xBD2770C191F26303),
        HardPoint(fn: "sin", x: 0x408FE82411FA8D40, y: nil, ref: 0xBD173023024E4E57), // 650 pi / 2
        HardPoint(fn: "cos", x: 0x408FE82411FA8D40, y: nil, ref: 0xBFF0000000000000),
        HardPoint(fn: "cos", x: 0x3FF921FB54442D18, y: nil, ref: 0x3C91A62633145C07), // pi / 2
        HardPoint(fn: "cos", x: 0x4012D97C7F3321D2, y: nil, ref: 0xBCAA79394C9E8A0A), // 3 pi / 2
    ]

    @Test func hardPointsD() {
        var worstD = 0.0
        var worstF = 0.0
        for h in Self.hardPoints {
            let x = Double(bitPattern: h.x)
            let ref = Double(bitPattern: h.ref)
            let p: Double
            var bar = Self.doubleUlpBar
            switch h.fn {
            case "exp": p = gdsp_portable_exp_d(x)
            case "exp2": p = gdsp_portable_exp2_d(x)
            case "log": p = gdsp_portable_log_d(x)
            case "log1p": p = gdsp_portable_log1p_d(x)
            case "sin": p = gdsp_portable_sin_d(x)
            case "cos": p = gdsp_portable_cos_d(x)
            case "tan": p = gdsp_portable_tan_d(x)
            case "tanh": p = gdsp_portable_tanh_d(x)
            case "pow":
                let y = Double(bitPattern: h.y ?? 0)
                p = gdsp_portable_pow_d(x, y)
                let t = abs(y * Foundation.log(x))
                #expect(t <= Self.powRange + 1e-9, "pow hard point outside R-3's range")
                bar = Self.powBar(t)
            default:
                Issue.record("unknown function \(h.fn)")
                continue
            }
            let u = Self.ulpErrorD(p, ref)
            let uf = PortableMathTests.ulpError(Float(p), ref)
            worstD = max(worstD, u / bar * Self.doubleUlpBar)
            worstF = max(worstF, uf)
            #expect(u <= bar, "\(h.fn)(\(x)): \(u) double ulp, bar \(bar)")
            #expect(uf <= PortableMathTests.ulpBar, "\(h.fn)(\(x)): float projection \(uf) ulp")
        }
        print("PORTABLEMATHD hard points: worst \(worstD) ulp (scaled to the bar 2), float \(worstF) ulp")
    }

    // MARK: specials

    /// The last input whose result is in range and the first that is not,
    /// found by bisection over the bit patterns of `lo...hi` (monotonic
    /// in between): `inRange(lo)` is false and `inRange(hi)` true or the
    /// other way round.
    static func edge(_ lo: Double, _ hi: Double, _ inRange: (Double) -> Bool) -> (inside: Double, outside: Double) {
        // Both ends have the same sign here.
        var a = lo
        var b = hi
        let aIn = inRange(a)
        precondition(aIn != inRange(b))
        while true {
            let ab = a.bitPattern
            let bb = b.bitPattern
            let (small, large) = ab < bb ? (ab, bb) : (bb, ab)
            if large - small <= 1 { break }
            let mid = Double(bitPattern: small + (large - small) / 2)
            if inRange(mid) == aIn { a = mid } else { b = mid }
        }
        return aIn ? (a, b) : (b, a)
    }

    @Test func specialsExpLogD() {
        let nan = Double(bitPattern: 0x7FF8_0000_0000_1234)
        let qnan: UInt64 = 0x7FF8_0000_0000_0000
        for f in [gdsp_portable_exp_d, gdsp_portable_exp2_d, gdsp_portable_log_d, gdsp_portable_log1p_d]
            as [(Double) -> Double] {
            #expect(f(nan).bitPattern == nan.bitPattern)
        }
        // exp and exp2: the infinities, and no subnormal out.
        for f in [gdsp_portable_exp_d, gdsp_portable_exp2_d] as [(Double) -> Double] {
            #expect(f(-.infinity).bitPattern == Double(0).bitPattern)
            #expect(f(.infinity) == .infinity)
            #expect(f(0) == 1)
            #expect(f(-0.0) == 1)
            #expect(f(-1e300).bitPattern == Double(0).bitPattern)
            #expect(f(1e300) == .infinity)
        }
        let minNormal = Double.leastNormalMagnitude
        let under = Self.edge(-745.2, -700) { gdsp_portable_exp_d($0) >= minNormal }
        let over = Self.edge(700, 709.8) { gdsp_portable_exp_d($0).isFinite }
        print("PORTABLEMATHD exp edges: last normal \(Self.hex(under.inside.bitPattern)) (\(under.inside)), "
            + "last finite \(Self.hex(over.inside.bitPattern)) (\(over.inside))")
        #expect(under.inside.bitPattern == Self.expUnderflowEdge)
        #expect(over.inside.bitPattern == Self.expOverflowEdge)
        #expect(gdsp_portable_exp_d(under.inside) >= minNormal)
        #expect(gdsp_portable_exp_d(under.outside).bitPattern == Double(0).bitPattern)
        #expect(gdsp_portable_exp_d(over.outside) == .infinity)
        // Double libm puts the edges at the same inputs.
        #expect(Foundation.exp(under.inside) >= minNormal && Foundation.exp(under.outside) < minNormal)
        #expect(Foundation.exp(over.inside).isFinite && Foundation.exp(over.outside) == .infinity)
        // Every result below 2^-1022 is +0.
        var rng = SplitMix64(seed: 0xE0D0)
        for _ in 0..<2_000 {
            let x = Double.random(in: -800 ... under.outside, using: &rng)
            #expect(gdsp_portable_exp_d(x).bitPattern == Double(0).bitPattern, "exp(\(x))")
        }
        #expect(gdsp_portable_exp2_d(-1022) == minNormal)
        #expect(gdsp_portable_exp2_d(Double(-1022).nextDown).bitPattern == Double(0).bitPattern)
        #expect(gdsp_portable_exp2_d(Double(1024).nextDown).isFinite)
        #expect(gdsp_portable_exp2_d(1024) == .infinity)
        for n in -1022...1023 {
            #expect(gdsp_portable_exp2_d(Double(n)) == Double(sign: .plus, exponent: n, significand: 1), "2^\(n)")
        }

        // log.
        #expect(gdsp_portable_log_d(0) == -.infinity)
        #expect(gdsp_portable_log_d(-0.0) == -.infinity)
        #expect(gdsp_portable_log_d(-1).bitPattern == qnan)
        #expect(gdsp_portable_log_d(-.leastNonzeroMagnitude).bitPattern == qnan)
        #expect(gdsp_portable_log_d(-.infinity).bitPattern == qnan)
        #expect(gdsp_portable_log_d(.infinity) == .infinity)
        #expect(gdsp_portable_log_d(1).bitPattern == Double(0).bitPattern)
        for n in -1074...1023 {
            let x = Double(sign: .plus, exponent: n, significand: 1)
            #expect(Self.ulpErrorD(gdsp_portable_log_d(x), Foundation.log(x)) <= Self.doubleUlpBar, "log(2^\(n))")
        }

        // log1p.
        #expect(gdsp_portable_log1p_d(-1) == -.infinity)
        #expect(gdsp_portable_log1p_d(-2).bitPattern == qnan)
        #expect(gdsp_portable_log1p_d(Double(-1).nextDown).bitPattern == qnan)
        #expect(gdsp_portable_log1p_d(-.infinity).bitPattern == qnan)
        #expect(gdsp_portable_log1p_d(.infinity) == .infinity)
        #expect(gdsp_portable_log1p_d(0).bitPattern == Double(0).bitPattern)
        #expect(gdsp_portable_log1p_d(-0.0).bitPattern == Double(-0.0).bitPattern)
        let tinyEdge = Double(sign: .plus, exponent: -54, significand: 1)
        for x in [tinyEdge.nextDown, 1e-20, 1e-300, .leastNormalMagnitude, .leastNonzeroMagnitude] {
            #expect(gdsp_portable_log1p_d(x).bitPattern == x.bitPattern, "log1p(\(x))")
            #expect(gdsp_portable_log1p_d(-x).bitPattern == (-x).bitPattern, "log1p(\(-x))")
        }
        #expect(gdsp_portable_log1p_d(Double(-1).nextUp).isFinite)

        // pow: the float function's special values, in double.
        let pow = gdsp_portable_pow_d
        for x in [0, -0.0, 1, -3, .infinity, -.infinity, nan] as [Double] {
            #expect(pow(x, 0) == 1, "pow(\(x), 0)")
            #expect(pow(x, -0.0) == 1, "pow(\(x), -0)")
        }
        for y in [nan, .infinity, -.infinity, -7] as [Double] { #expect(pow(1, y) == 1, "pow(1, \(y))") }
        #expect(pow(nan, 2).bitPattern == nan.bitPattern)
        #expect(pow(2, nan).bitPattern == nan.bitPattern)
        var rngP = SplitMix64(seed: 0x90D1)
        for _ in 0..<10_000 {
            let x = Self.randomNormal(&rngP)
            #expect(pow(x, 1).bitPattern == x.bitPattern, "pow(\(x), 1)")
        }
        // Zeros.
        #expect(pow(0, 2).bitPattern == Double(0).bitPattern)
        #expect(pow(-0.0, 2).bitPattern == Double(0).bitPattern)
        #expect(pow(-0.0, 3).bitPattern == Double(-0.0).bitPattern)
        #expect(pow(-0.0, 0.5).bitPattern == Double(0).bitPattern)
        #expect(pow(0, -1) == .infinity)
        #expect(pow(0, -2) == .infinity)
        #expect(pow(-0.0, -2) == .infinity)
        #expect(pow(-0.0, -3) == -.infinity)
        // Negative bases: the sign by y's parity, NaN for a non-integer y.
        // (Whole powers are not exact in double: exp(3 ln 2) is 2 ulps
        // under 8; the float pow is exact there.)
        #expect(pow(-2, 3) == -pow(2, 3))
        #expect(pow(-2, 2) == pow(2, 2))
        #expect(pow(-2, -3) == -pow(2, -3))
        #expect(pow(-1, .infinity) == 1)
        #expect(pow(-1, -.infinity) == 1)
        #expect(pow(-1, 1e300) == 1)
        #expect(pow(-2, 0.5).bitPattern == qnan)
        // C99: -inf with a non-integer y is not NaN (as -0 is not).
        #expect(pow(-.infinity, 0.5) == .infinity)
        #expect(pow(-.infinity, -0.5).bitPattern == Double(0).bitPattern)
        for _ in 0..<2_000 {
            let x = Double.random(in: 0.01...100, using: &rngP)
            let y = Double(Int.random(in: -40...40, using: &rngP))
            let sign: Double = Int(y) % 2 == 0 ? 1 : -1
            #expect(pow(-x, y).bitPattern == (sign * pow(x, y)).bitPattern, "pow(-\(x), \(y))")
        }
        // Infinities.
        #expect(pow(.infinity, -1).bitPattern == Double(0).bitPattern)
        #expect(pow(.infinity, 2) == .infinity)
        #expect(pow(-.infinity, 3) == -.infinity)
        #expect(pow(-.infinity, -3).bitPattern == Double(-0.0).bitPattern)
        #expect(pow(0.5, .infinity).bitPattern == Double(0).bitPattern)
        #expect(pow(0.5, -.infinity) == .infinity)
        #expect(pow(2, .infinity) == .infinity)
        #expect(pow(2, -.infinity).bitPattern == Double(0).bitPattern)
        // Out of range: 0 (no subnormal) and +inf.
        #expect(pow(1e-6, 60).bitPattern == Double(0).bitPattern)
        #expect(pow(1e3, 200) == .infinity)
        // The underflow and overflow edges over y for x = 1e-6 and 1e3: the
        // last y with a normal (finite) result and the next double, whose
        // result is +0 (+inf). Every edge lies outside R-3's range
        // (|y ln x| about 708), so only the side is asserted (no accuracy
        // claim); the edges are pinned as goldens.
        var powEdges: [UInt64] = []
        for (x, from, to, underflow) in [(1e-6, 50.0, 52.0, true), (1e-6, -52.0, -50.0, false),
                                         (1e3, -104.0, -101.0, true), (1e3, 101.0, 104.0, false)] {
            let inRange: (Double) -> Bool = { underflow ? $0 >= minNormal : $0.isFinite }
            let e = Self.edge(from, to) { inRange(pow(x, $0)) }
            #expect(abs(e.inside * Foundation.log(x)) > Self.powRange)
            #expect(inRange(pow(x, e.inside)), "pow(\(x), \(e.inside))")
            #expect(pow(x, e.outside).bitPattern == (underflow ? Double(0) : .infinity).bitPattern,
                    "pow(\(x), \(e.outside))")
            // Information only: libm's own edge, and how many doubles of y
            // apart the two lie (outside R-3's range the error is not
            // bounded, so the edges may differ).
            let libm = Self.edge(from, to) { inRange(Foundation.pow(x, $0)) }
            let apart = Int64(bitPattern: e.inside.bitPattern) - Int64(bitPattern: libm.inside.bitPattern)
            print("PORTABLEMATHD pow edge x \(x): last y \(Self.hex(e.inside.bitPattern)) (\(e.inside)), "
                + "libm's \(Self.hex(libm.inside.bitPattern)), \(apart) doubles apart")
            powEdges.append(e.inside.bitPattern)
        }
        #expect(powEdges == Self.powEdgeGoldens)
    }

    /// The edges of `specialsExpLogD`, recorded from the implementation:
    /// the last input whose exp is a normal double, and the last whose exp
    /// is finite.
    static let expUnderflowEdge: UInt64 = 0xC086_232B_DD7A_BCD2   // -708.3964185322641
    /// The last y with a normal result of pow(1e-6, y), the last with a
    /// finite one, and the same for pow(1e3, y), recorded likewise.
    static let powEdgeGoldens: [UInt64] = [
        0x4049_A341_B3F4_3858, 0xC049_B019_C0D4_A2A9, 0xC059_A341_B3F4_3858, 0x4059_B019_C0D4_A2A9,
    ]
    static let expOverflowEdge: UInt64 = 0x4086_2E42_FEFA_39EF    // 709.782712893384 (ln DBL_MAX rounded)

    /// A random normal double of either sign.
    static func randomNormal(_ rng: inout SplitMix64) -> Double {
        while true {
            let x = Double(bitPattern: rng.next())
            if x.isNormal { return x }
        }
    }

    // MARK: sin, cos, tan, tanh and atan2 (Task 3, R-4)

    /// R-4's accuracy domain for sin, cos and tan.
    static let trigDomain = 1024.0

    static let trigInputs: [Double] = [0, -0.0]
        + (-8...8).map { Double($0) * (Double.pi / 4) }
        + [Double.pi / 2, (Double.pi / 2).nextDown, (Double.pi / 2).nextUp, 1e-300, 0.001, Double.pi * 0.49 / 2, 3.0,
           1e5, 1_048_576, .infinity, -.infinity, nanIn]
    static let tanhInputs: [Double] = [0, -0.0, 1e-10, 0.25, 0.55, 1, 5, 19, 22, 40, .infinity, -.infinity, nanIn]
    /// (y, x): the eight axis and diagonal directions, the four signed
    /// zeros, then (1, -1e-300), (-0.3, -1.7), (inf, inf) and NaN in either.
    static let atan2Inputs: [(Double, Double)] = [
        (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (-1, 1),
        (0, 0), (-0.0, 0), (0, -0.0), (-0.0, -0.0),
        (1, -1e-300), (-0.3, -1.7), (.infinity, .infinity), (nanIn, 1), (1, nanIn),
    ]

    /// (x bits, sin bits, cos bits, tan bits), recorded once from the
    /// implementation (macOS arm64, 2026-12-16). The cross-platform pin.
    static let goldenTrig: [(UInt64, UInt64, UInt64, UInt64)] = [
        (0x0000000000000000, 0x0000000000000000, 0x3FF0000000000000, 0x0000000000000000),
        (0x8000000000000000, 0x8000000000000000, 0x3FF0000000000000, 0x8000000000000000),
        (0xC01921FB54442D18, 0x3CB1A62633145C07, 0x3FF0000000000000, 0x3CB1A62633145C07),
        (0xC015FDBBE9BBA775, 0x3FE6A09E667F3BCE, 0x3FE6A09E667F3BCB, 0x3FF0000000000002),
        (0xC012D97C7F3321D2, 0x3FF0000000000000, 0xBCAA79394C9E8A0A, 0xC333570EFD768923),
        (0xC00F6A7A2955385E, 0x3FE6A09E667F3BCC, 0xBFE6A09E667F3BCE, 0xBFEFFFFFFFFFFFFD),
        (0xC00921FB54442D18, 0xBCA1A62633145C07, 0xBFF0000000000000, 0x3CA1A62633145C07),
        (0xC002D97C7F3321D2, 0xBFE6A09E667F3BCD, 0xBFE6A09E667F3BCC, 0x3FF0000000000001),
        (0xBFF921FB54442D18, 0xBFF0000000000000, 0x3C91A62633145C07, 0xC34D02967C31CDB5),
        (0xBFE921FB54442D18, 0xBFE6A09E667F3BCD, 0x3FE6A09E667F3BCD, 0xBFF0000000000000),
        (0x0000000000000000, 0x0000000000000000, 0x3FF0000000000000, 0x0000000000000000),
        (0x3FE921FB54442D18, 0x3FE6A09E667F3BCD, 0x3FE6A09E667F3BCD, 0x3FF0000000000000),
        (0x3FF921FB54442D18, 0x3FF0000000000000, 0x3C91A62633145C07, 0x434D02967C31CDB5),
        (0x4002D97C7F3321D2, 0x3FE6A09E667F3BCD, 0xBFE6A09E667F3BCC, 0xBFF0000000000001),
        (0x400921FB54442D18, 0x3CA1A62633145C07, 0xBFF0000000000000, 0xBCA1A62633145C07),
        (0x400F6A7A2955385E, 0xBFE6A09E667F3BCC, 0xBFE6A09E667F3BCE, 0x3FEFFFFFFFFFFFFD),
        (0x4012D97C7F3321D2, 0xBFF0000000000000, 0xBCAA79394C9E8A0A, 0x4333570EFD768923),
        (0x4015FDBBE9BBA775, 0xBFE6A09E667F3BCE, 0x3FE6A09E667F3BCB, 0xBFF0000000000002),
        (0x401921FB54442D18, 0xBCB1A62633145C07, 0x3FF0000000000000, 0xBCB1A62633145C07),
        (0x3FF921FB54442D18, 0x3FF0000000000000, 0x3C91A62633145C07, 0x434D02967C31CDB5),
        (0x3FF921FB54442D17, 0x3FF0000000000000, 0x3CB469898CC51702, 0x4329153D9443ED0B),
        (0x3FF921FB54442D19, 0x3FF0000000000000, 0xBCA72CECE675D1FD, 0xC33617A15494767A),
        (0x01A56E1FC2F8F359, 0x01A56E1FC2F8F359, 0x3FF0000000000000, 0x01A56E1FC2F8F359),
        (0x3F50624DD2F1A9FC, 0x3F50624DA5218A62, 0x3FEFFFFEF390876C, 0x3F50624E2E91EBE4),
        (0x3FE8A14D57B373DF, 0x3FE644EAE9C76BA5, 0x3FE6FAE400694B67, 0x3FEF0299AC0EEDD0),
        (0x4008000000000000, 0x3FC210386DB6D55B, 0xBFEFAE04BE85E5D2, 0xBFC23EF71254B86F),
        (0x40F86A0000000000, 0x3FA24DAA9C527E96, 0xBFEFFAC3841B3DA7, 0xBFA250A9D503313D),
        (0x4130000000000000, 0x0000000000000000, 0x3FF0000000000000, 0x0000000000000000),
        (0x7FF0000000000000, 0x7FF8000000000000, 0x7FF8000000000000, 0x7FF8000000000000),
        (0xFFF0000000000000, 0x7FF8000000000000, 0x7FF8000000000000, 0x7FF8000000000000),
        (0x7FF8000000000000, 0x7FF8000000000000, 0x7FF8000000000000, 0x7FF8000000000000),
    ]
    /// (x bits, tanh bits), recorded likewise.
    static let goldenTanh: [(UInt64, UInt64)] = [
        (0x0000000000000000, 0x0000000000000000), (0x8000000000000000, 0x8000000000000000),
        (0x3DDB7CDFD9D7BDBB, 0x3DDB7CDFD9D7BDBB), (0x3FD0000000000000, 0x3FCF597EA69A1C86),
        (0x3FE199999999999A, 0x3FE00442F6419203), (0x3FF0000000000000, 0x3FE85EFAB514F394),
        (0x4014000000000000, 0x3FEFFF419668DF11), (0x4033000000000000, 0x3FEFFFFFFFFFFFFF),
        (0x4036000000000000, 0x3FF0000000000000), (0x4044000000000000, 0x3FF0000000000000),
        (0x7FF0000000000000, 0x3FF0000000000000), (0xFFF0000000000000, 0xBFF0000000000000),
        (0x7FF8000000000000, 0x7FF8000000000000),
    ]
    /// (y bits, x bits, atan2 bits), recorded likewise.
    static let goldenAtan2: [(UInt64, UInt64, UInt64)] = [
        (0x0000000000000000, 0x3FF0000000000000, 0x0000000000000000),
        (0x3FF0000000000000, 0x3FF0000000000000, 0x3FE921FB54442D18),
        (0x3FF0000000000000, 0x0000000000000000, 0x3FF921FB54442D18),
        (0x3FF0000000000000, 0xBFF0000000000000, 0x4002D97C7F3321D2),
        (0x0000000000000000, 0xBFF0000000000000, 0x400921FB54442D18),
        (0xBFF0000000000000, 0xBFF0000000000000, 0xC002D97C7F3321D2),
        (0xBFF0000000000000, 0x0000000000000000, 0xBFF921FB54442D18),
        (0xBFF0000000000000, 0x3FF0000000000000, 0xBFE921FB54442D18),
        (0x0000000000000000, 0x0000000000000000, 0x0000000000000000),
        (0x8000000000000000, 0x0000000000000000, 0x8000000000000000),
        (0x0000000000000000, 0x8000000000000000, 0x400921FB54442D18),
        (0x8000000000000000, 0x8000000000000000, 0xC00921FB54442D18),
        (0x3FF0000000000000, 0x81A56E1FC2F8F359, 0x3FF921FB54442D18),
        (0xBFD3333333333333, 0xBFFB333333333333, 0xC007BC40CA9216FE),
        (0x7FF0000000000000, 0x7FF0000000000000, 0x3FE921FB54442D18),
        (0x7FF8000000000000, 0x3FF0000000000000, 0x7FF8000000000000),
        (0x3FF0000000000000, 0x7FF8000000000000, 0x7FF8000000000000),
    ]

    @Test func goldenTrigD() {
        let record = ProcessInfo.processInfo.environment["GROOVY_PORTABLE_GOLDEN"] == "1"
        if record {
            for x in Self.trigInputs {
                print("GOLDENTRIGD (\(Self.hex(x.bitPattern)), \(Self.hex(gdsp_portable_sin_d(x).bitPattern)), "
                    + "\(Self.hex(gdsp_portable_cos_d(x).bitPattern)), \(Self.hex(gdsp_portable_tan_d(x).bitPattern))),")
            }
            for x in Self.tanhInputs {
                print("GOLDENTANHD (\(Self.hex(x.bitPattern)), \(Self.hex(gdsp_portable_tanh_d(x).bitPattern))),")
            }
            for (y, x) in Self.atan2Inputs {
                print("GOLDENATAN2D (\(Self.hex(y.bitPattern)), \(Self.hex(x.bitPattern)), "
                    + "\(Self.hex(gdsp_portable_atan2_d(y, x).bitPattern))),")
            }
        }
        #expect(Self.goldenTrig.count == Self.trigInputs.count, "TRIGD golden count")
        for (i, g) in Self.goldenTrig.enumerated() where i < Self.trigInputs.count {
            #expect(g.0 == Self.trigInputs[i].bitPattern, "golden TRIGD input \(i)")
            let x = Double(bitPattern: g.0)
            #expect(gdsp_portable_sin_d(x).bitPattern == g.1, "SIND(\(x))")
            #expect(gdsp_portable_cos_d(x).bitPattern == g.2, "COSD(\(x))")
            #expect(gdsp_portable_tan_d(x).bitPattern == g.3, "TAND(\(x))")
        }
        #expect(Self.goldenTanh.count == Self.tanhInputs.count, "TANHD golden count")
        for (i, g) in Self.goldenTanh.enumerated() where i < Self.tanhInputs.count {
            #expect(g.0 == Self.tanhInputs[i].bitPattern, "golden TANHD input \(i)")
            let x = Double(bitPattern: g.0)
            #expect(gdsp_portable_tanh_d(x).bitPattern == g.1, "TANHD(\(x))")
        }
        #expect(Self.goldenAtan2.count == Self.atan2Inputs.count, "ATAN2D golden count")
        for (i, g) in Self.goldenAtan2.enumerated() where i < Self.atan2Inputs.count {
            #expect(g.0 == Self.atan2Inputs[i].0.bitPattern && g.1 == Self.atan2Inputs[i].1.bitPattern,
                    "golden ATAN2D input \(i)")
            let y = Double(bitPattern: g.0)
            let x = Double(bitPattern: g.1)
            #expect(gdsp_portable_atan2_d(y, x).bitPattern == g.2, "ATAN2D(\(y), \(x))")
        }
    }

    /// Every double within 64 ulps of the double nearest k pi / 2.
    static func nearMultiples(_ ks: [Int]) -> [Double] {
        var xs: [Double] = []
        for k in ks {
            // k = 0: the subnormal points are skipped by Worst.add (R-5);
            // |x| < 2^-27 is pinned in specialsTrigD.
            var x = Double(k) * (Double.pi / 2)
            for _ in 0..<64 { x = x.nextDown }
            for _ in 0...128 {
                xs.append(x)
                x = x.nextUp
            }
        }
        return xs
    }

    @Test func accuracyTrigD() {
        // R-4: the largest k with k pi / 2 <= 2^10.
        let kMax = Int((Self.trigDomain / (Double.pi / 2)).rounded(.down))
        let near = Self.nearMultiples(Array(-8...8) + [kMax, -kMax])
        let sin2Pi = Self.sweep(Self.linear(-2 * .pi, 2 * .pi, 200_001), gdsp_portable_sin_d, Foundation.sin)
        let sinDomain = Self.sweep(Self.linear(-Self.trigDomain, Self.trigDomain, 200_001), gdsp_portable_sin_d,
                                   Foundation.sin)
        let sinNear = Self.sweep(near, gdsp_portable_sin_d, Foundation.sin)
        let cos2Pi = Self.sweep(Self.linear(-2 * .pi, 2 * .pi, 200_001), gdsp_portable_cos_d, Foundation.cos)
        let cosDomain = Self.sweep(Self.linear(-Self.trigDomain, Self.trigDomain, 200_001), gdsp_portable_cos_d,
                                   Foundation.cos)
        let cosNear = Self.sweep(near, gdsp_portable_cos_d, Foundation.cos)
        // tan against the double-double reference (Darwin's tan is up to
        // 2.5 ulps off; measured below, information only).
        let awayFromPole: (Double) -> Bool = { x in
            let k = (x / (Double.pi / 2)).rounded()
            return Int(k) % 2 == 0 || abs(x - k * (Double.pi / 2)) > 1e-6
        }
        let tanMain = Self.linear(-Double.pi / 2, Double.pi / 2, 200_001).filter(awayFromPole)
        let tanFilter = Self.linear(0, Double.pi * 0.49 / 2, 200_001)
        let tanWaveguide = Self.linear(0, Double.pi, 200_001).dropFirst().dropLast().filter(awayFromPole)
        let tanM = Self.sweep(tanMain, gdsp_portable_tan_d, DDRef.tan)
        let tanF = Self.sweep(tanFilter, gdsp_portable_tan_d, DDRef.tan)
        let tanW = Self.sweep(Array(tanWaveguide), gdsp_portable_tan_d, DDRef.tan)
        let tanDomain = Self.sweep(Self.linear(-Self.trigDomain, Self.trigDomain, 200_001).filter(awayFromPole),
                                   gdsp_portable_tan_d, DDRef.tan)
        let tanNear = Self.sweep(near, gdsp_portable_tan_d, DDRef.tan)
        let libmTan = Self.sweep(tanMain + tanWaveguide, Foundation.tan, DDRef.tan)
        print("PORTABLEMATHD information: Foundation tan against the double-double reference: \(libmTan)")
        let tanhWide = Self.sweep(Self.linear(-30, 30, 200_001), gdsp_portable_tanh_d, Foundation.tanh)
        let tanhSmall = Self.sweep(Self.linear(1e-12, 1e-2, 200_001), gdsp_portable_tanh_d, Foundation.tanh)
        let tanhSwitch = Self.sweep(Self.linear(0.45, 0.75, 600_001), gdsp_portable_tanh_d, Foundation.tanh)
        // atan2 on 721 angles x 41 radii (log-spaced over [1e-6, 1e6]).
        var grid = Worst()
        for i in 0...720 {
            let theta = -Double.pi + 2 * Double.pi * Double(i) / 720
            for r in Self.logSpaced(1e-6, 1e6, 41) {
                let y = r * Foundation.sin(theta)
                let x = r * Foundation.cos(theta)
                grid.add(theta, gdsp_portable_atan2_d(y, x), Foundation.atan2(y, x))
            }
        }
        // The clip handover's range: atan2(-c1 w0, -w0^2), c1 = 2 - (1 -
        // beta) k, w0 = sqrt(1 + beta k), beta = 1 / 4, k = kClip over RES.
        var clip = Worst()
        for res in Self.linear(0.5, 20, 20_001) {
            let kc = Double(gdsp_debug_scream_feedback(Int32(GDSP_FILTER_VOICE_CLIP), Float(res), 0, 0))
            let c1 = 2.0 - (1.0 - 0.25) * kc
            let w0 = (1.0 + 0.25 * kc).squareRoot()
            clip.add(res, gdsp_portable_atan2_d(-c1 * w0, -w0 * w0), Foundation.atan2(-c1 * w0, -w0 * w0))
        }
        let all: [(String, Worst)] = [
            ("sin [-2 pi, 2 pi]", sin2Pi), ("sin [-2^10, 2^10]", sinDomain), ("sin next to k pi / 2", sinNear),
            ("cos [-2 pi, 2 pi]", cos2Pi), ("cos [-2^10, 2^10]", cosDomain), ("cos next to k pi / 2", cosNear),
            ("tan (-pi / 2, pi / 2)", tanM), ("tan [0, 0.49 pi / 2]", tanF), ("tan (0, pi)", tanW),
            ("tan [-2^10, 2^10]", tanDomain),
            ("tan next to k pi / 2", tanNear), ("tanh [-30, 30]", tanhWide), ("tanh [1e-12, 1e-2]", tanhSmall),
            ("tanh [0.45, 0.75]", tanhSwitch), ("atan2 grid", grid), ("atan2 clip handover", clip),
        ]
        for (name, w) in all {
            print("PORTABLEMATHD \(name): \(w)")
            #expect(w.passes, "\(name): \(w)")
            #expect(w.points > 0, "\(name): no point swept")
        }
    }

    /// The doubles nearest pi / 2 and 3 pi / 2: the sign of tan is libm's
    /// and the value within 2 double ulps of the offline reference (the
    /// `hardPoints` rows).
    @Test func tanNextToPole() {
        var xs: [Double] = []
        for c in [Double.pi / 2, 3 * Double.pi / 2] { xs += [c.nextDown, c, c.nextUp] }
        for x in xs {
            let p = gdsp_portable_tan_d(x)
            #expect(p.sign == Foundation.tan(x).sign, "tan(\(x)): \(p), libm \(Foundation.tan(x))")
            guard let row = Self.hardPoints.first(where: { $0.fn == "tan" && $0.x == x.bitPattern }) else {
                Issue.record("no hard point for tan(\(x))")
                continue
            }
            let u = Self.ulpErrorD(p, Double(bitPattern: row.ref))
            #expect(u <= Self.doubleUlpBar, "tan(\(x)): \(u) double ulp")
            print("PORTABLEMATHD tan next to the pole at \(x): \(u) double ulp")
        }
    }

    @Test func specialsTrigD() {
        let nan = Double(bitPattern: 0x7FF8_0000_0000_1234)
        let qnan: UInt64 = 0x7FF8_0000_0000_0000
        let negZero = Double(-0.0).bitPattern
        let odd: [(Double) -> Double] = [gdsp_portable_sin_d, gdsp_portable_tan_d, gdsp_portable_tanh_d]
        // NaN returns the input; odd functions keep -0 (and +0).
        for f in odd + [gdsp_portable_cos_d] { #expect(f(nan).bitPattern == nan.bitPattern) }
        for f in odd {
            #expect(f(-0.0).bitPattern == negZero)
            #expect(f(0).bitPattern == Double(0).bitPattern)
        }
        #expect(gdsp_portable_cos_d(-0.0) == 1)
        // Trig of an infinity is the quiet NaN.
        for f in [gdsp_portable_sin_d, gdsp_portable_cos_d, gdsp_portable_tan_d] as [(Double) -> Double] {
            #expect(f(.infinity).bitPattern == qnan)
            #expect(f(-.infinity).bitPattern == qnan)
        }
        // |x| < 2^-27: sin, tan and tanh return x, cos 1 (subnormals too).
        let tiny = Double(sign: .plus, exponent: -27, significand: 1)
        for x in [tiny.nextDown, 1e-20, 1e-300, .leastNormalMagnitude, .leastNonzeroMagnitude] {
            for f in odd {
                #expect(f(x).bitPattern == x.bitPattern)
                #expect(f(-x).bitPattern == (-x).bitPattern)
            }
            #expect(gdsp_portable_cos_d(x) == 1 && gdsp_portable_cos_d(-x) == 1)
        }
        // |x| >= 2^20: sin and tan a signed 0, cos 1 (as the float
        // functions); just below, a finite value within the bar of libm.
        let limit = 1_048_576.0
        for x in [limit, 1e10, 1e300, .greatestFiniteMagnitude] {
            #expect(gdsp_portable_sin_d(x).bitPattern == Double(0).bitPattern, "sin(\(x))")
            #expect(gdsp_portable_sin_d(-x).bitPattern == negZero, "sin(\(-x))")
            #expect(gdsp_portable_tan_d(x).bitPattern == Double(0).bitPattern, "tan(\(x))")
            #expect(gdsp_portable_tan_d(-x).bitPattern == negZero, "tan(\(-x))")
            #expect(gdsp_portable_cos_d(x) == 1 && gdsp_portable_cos_d(-x) == 1, "cos(\(x))")
        }
        let below = limit.nextDown
        #expect(gdsp_portable_sin_d(below) != 0 && gdsp_portable_sin_d(below).isFinite)
        for f in [(gdsp_portable_sin_d, Foundation.sin), (gdsp_portable_cos_d, Foundation.cos)]
            as [((Double) -> Double, (Double) -> Double)] {
            #expect(Self.ulpErrorD(f.0(below), f.1(below)) <= Self.doubleUlpBar, "just below 2^20")
        }
        // tanh: +-1 at the infinities and from 22 on; 22's predecessor
        // rounds to 1 as well (a hard point).
        #expect(gdsp_portable_tanh_d(.infinity) == 1)
        #expect(gdsp_portable_tanh_d(-.infinity) == -1)
        for x in [22.0, 22.5, 40, 1e300, .greatestFiniteMagnitude] {
            #expect(gdsp_portable_tanh_d(x) == 1, "tanh(\(x))")
            #expect(gdsp_portable_tanh_d(-x) == -1, "tanh(\(-x))")
        }
        var rng = SplitMix64(seed: 0x7A9D)
        for _ in 0..<2_000 {
            let x = Double.random(in: 0...30, using: &rng)
            #expect(gdsp_portable_tanh_d(-x).bitPattern == (-gdsp_portable_tanh_d(x)).bitPattern, "tanh odd at \(x)")
            #expect(gdsp_portable_sin_d(-x).bitPattern == (-gdsp_portable_sin_d(x)).bitPattern, "sin odd at \(x)")
            #expect(gdsp_portable_tan_d(-x).bitPattern == (-gdsp_portable_tan_d(x)).bitPattern, "tan odd at \(x)")
            #expect(gdsp_portable_cos_d(-x).bitPattern == gdsp_portable_cos_d(x).bitPattern, "cos even at \(x)")
        }

        // atan2: NaN returns the NaN argument, y first.
        let nan2 = Double(bitPattern: 0x7FF8_0000_0000_5678)
        #expect(gdsp_portable_atan2_d(nan, 1).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_atan2_d(1, nan).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_atan2_d(nan, nan2).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_atan2_d(.infinity, nan2).bitPattern == nan2.bitPattern)
        // C99's zeros and infinities, value by value (and Darwin agrees).
        let pi = Double.pi
        let table: [(Double, Double, Double)] = [
            (0, 0, 0), (-0.0, 0, -0.0), (0, -0.0, pi), (-0.0, -0.0, -pi),
            (0, 3, 0), (-0.0, 3, -0.0), (0, -3, pi), (-0.0, -3, -pi),
            (0, .infinity, 0), (-0.0, .infinity, -0.0), (0, -.infinity, pi), (-0.0, -.infinity, -pi),
            (2, 0, pi / 2), (2, -0.0, pi / 2), (-2, 0, -pi / 2), (-2, -0.0, -pi / 2),
            (2, .infinity, 0), (-2, .infinity, -0.0), (2, -.infinity, pi), (-2, -.infinity, -pi),
            (.infinity, 2, pi / 2), (.infinity, -2, pi / 2), (-.infinity, 2, -pi / 2), (-.infinity, -2, -pi / 2),
            (.infinity, 0, pi / 2), (-.infinity, -0.0, -pi / 2),
            (.infinity, .infinity, pi / 4), (-.infinity, .infinity, -pi / 4),
            (.infinity, -.infinity, 3 * pi / 4), (-.infinity, -.infinity, -3 * pi / 4),
        ]
        for (y, x, r) in table {
            let p = gdsp_portable_atan2_d(y, x)
            #expect(p.bitPattern == r.bitPattern, "atan2(\(y), \(x)) = \(p), C99 \(r)")
            #expect(Foundation.atan2(y, x).bitPattern == r.bitPattern, "libm atan2(\(y), \(x))")
        }
        // A result below 2^-1022 is a signed 0 (libm gives a subnormal).
        #expect(gdsp_portable_atan2_d(0x1p-1000, 0x1p30).bitPattern == Double(0).bitPattern)
        #expect(gdsp_portable_atan2_d(-0x1p-1000, 0x1p30).bitPattern == negZero)
        #expect(gdsp_portable_atan2_d(1e-300, 1e300).bitPattern == Double(0).bitPattern)
        // Accuracy at the ends of the double range (scaled internally).
        let extremes: [(Double, Double)] = [
            (.greatestFiniteMagnitude, .greatestFiniteMagnitude / 3), (-1e308, 7e307),
            (.leastNonzeroMagnitude, 3 * .leastNonzeroMagnitude), (2.5e-310, -1e-309),
            (1e-300, 3e-300), (1e300, 0x1p-20 * 1e300), (0x1p-1000, 0x1p21), (-1, -0x1p-1020),
        ]
        for (y, x) in extremes {
            let u = Self.ulpErrorD(gdsp_portable_atan2_d(y, x), Foundation.atan2(y, x))
            #expect(u <= Self.doubleUlpBar, "atan2(\(y), \(x)): \(u) double ulp")
        }
        // Every quadrant and octant: the sign of y, the side of x.
        for _ in 0..<2_000 {
            let y = Double.random(in: -10...10, using: &rng)
            let x = Double.random(in: -10...10, using: &rng)
            let p = gdsp_portable_atan2_d(y, x)
            #expect(Self.ulpErrorD(p, Foundation.atan2(y, x)) <= Self.doubleUlpBar, "atan2(\(y), \(x))")
            #expect(gdsp_portable_atan2_d(-y, x).bitPattern == (-p).bitPattern, "atan2 odd in y at (\(y), \(x))")
        }
    }
}

// MARK: Task 10: the filter's per-sample double forms

/// Portable libm follow-up Task 10 (ruling 9): the forms the filter's
/// per-sample double sites take. `portableTanhXdX` (the SVF pivot, on a
/// recursive path: portableTanhD's polynomial and exp tail in Estrin's
/// arrangement, ruling 9 (c)) is pinned by goldens and measured against
/// tanh(x) / x (R-2: 2 double ulps); the branch-free exp and log1p (the
/// ADAA's ln cosh, batched over a chunk, ruling 9 (a)) must equal their
/// branched twins bit for bit.
@Suite("Portable double forms of the filter's per-sample sites")
struct PortableFilterMathDoubleTests {
    static let tanhXdXInputs: [Double] = [
        0, -0.0, 5e-5, 1e-4.nextDown, 1e-4, -1e-4, 0.1, 0.25, -0.3, 0.55.nextDown, 0.55, 1, -2.5, 5, 22.0.nextDown,
        22, 40, .infinity, -.infinity, PortableMathDoubleTests.nanIn,
    ]
    /// (x bits, tanhXdX bits), recorded from the implementation
    /// (`GROOVY_PORTABLE_GOLDEN=1` prints them).
    static let goldenTanhXdX: [(UInt64, UInt64)] = [
        (0x0000000000000000, 0x3FF0000000000000), (0x8000000000000000, 0x3FF0000000000000),
        (0x3F0A36E2EB1C432D, 0x3FEFFFFFFF8D77B1), (0x3F1A36E2EB1C432C, 0x3FEFFFFFFE35DEC2),
        (0x3F1A36E2EB1C432D, 0x3FEFFFFFFE35DEC3), (0xBF1A36E2EB1C432D, 0x3FEFFFFFFE35DEC3),
        (0x3FB999999999999A, 0x3FEFE4CD57B71188), (0x3FD0000000000000, 0x3FEF597EA69A1C86),
        (0xBFD3333333333333, 0x3FEF12C6C269CDA1), (0x3FE1999999999999, 0x3FED1F0562A5C3A8),
        (0x3FE199999999999A, 0x3FED1F0562A5C3A8), (0x3FF0000000000000, 0x3FE85EFAB514F394),
        (0xC004000000000000, 0x3FD941E01E6EC168), (0x4014000000000000, 0x3FC999014520B274),
        (0x4035FFFFFFFFFFFF, 0x3FA745D1745D1747), (0x4036000000000000, 0x3FA745D1745D1746),
        (0x4044000000000000, 0x3F9999999999999A), (0x7FF0000000000000, 0x0000000000000000),
        (0xFFF0000000000000, 0x0000000000000000), (0x7FF8000000000000, 0x7FF8000000000000),
    ]

    /// `p`'s error as tanh(x) / x in fractional double ulps of the result,
    /// against tanh(x) / x in double-double (`DDRef.tanhXdXDD`, about 100
    /// bits), so the 2-ulp bar measures the portable form, not Foundation's
    /// tanh (a Foundation-based reference read exactly 2.0 ulps, its own
    /// 0.55-0.82 ulp error included). Measured 1.85 ulps at 0.5648, just
    /// above the switch; against 60-digit decimal offline (8,000 points on
    /// [1e-4, 22], scratchpad) the worst is 1.79 ulps (at 0.5524, the large
    /// branch's m / |x|), libm's tanh(x) / x 1.36.
    static func tanhXdXError(_ p: Double, _ x: Double) -> Double {
        let r = DDRef.tanhXdXDD(x)
        if r.hi == 0 { return p == 0 ? 0 : .infinity }
        let d = DDRef.add((p, 0), DDRef.neg(r))
        return abs(d.hi + d.lo) / (r.hi + r.lo).ulp
    }

    @Test func tanhXdXGoldenAndAccuracy() {
        let H = PortableMathDoubleTests.self
        if ProcessInfo.processInfo.environment["GROOVY_PORTABLE_GOLDEN"] == "1" {
            for x in Self.tanhXdXInputs {
                print("GOLDENTANHXDX (\(H.hex(x.bitPattern)), \(H.hex(gdsp_portable_tanh_xdx_d(x).bitPattern))),")
            }
        }
        #expect(Self.goldenTanhXdX.count == Self.tanhXdXInputs.count, "TANHXDX golden count")
        for (i, g) in Self.goldenTanhXdX.enumerated() where i < Self.tanhXdXInputs.count {
            #expect(g.0 == Self.tanhXdXInputs[i].bitPattern, "golden TANHXDX input \(i)")
            let x = Double(bitPattern: g.0)
            #expect(gdsp_portable_tanh_xdx_d(x).bitPattern == g.1, "TANHXDX(\(x))")
        }
        // Accuracy (R-2's 2 double ulps) on each branch and across its
        // switch points, and evenness bit for bit.
        let sets: [(String, [Double])] = [
            ("[1e-8, 1e-4]", H.logSpaced(1e-8, 1e-4, 100_001)),
            ("[1e-4, 0.55]", H.linear(1e-4, 0.55, 400_001)),
            ("[0.5, 0.6] (switch)", H.linear(0.5, 0.6, 200_001)),
            ("[0.55, 22]", H.logSpaced(0.55, 22, 400_001)),
            ("[22, 1e6]", H.logSpaced(22, 1e6, 10_001)),
        ]
        for (name, xs) in sets {
            var w = 0.0
            var at = 0.0
            for x in xs {
                let p = gdsp_portable_tanh_xdx_d(x)
                let e = Self.tanhXdXError(p, x)
                if e > w { w = e; at = x }
                #expect(gdsp_portable_tanh_xdx_d(-x).bitPattern == p.bitPattern, "tanhXdX even at \(x)")
            }
            print("TANHXDX \(name): \(w) ulp at \(at) (\(xs.count) points)")
            #expect(w <= PortableMathDoubleTests.doubleUlpBar, "tanhXdX \(name): \(w) ulp at \(at)")
        }
        // Specials: 1 at +-0, 0 at the infinities, NaN returns the input.
        #expect(gdsp_portable_tanh_xdx_d(0) == 1 && gdsp_portable_tanh_xdx_d(-0.0) == 1)
        #expect(gdsp_portable_tanh_xdx_d(.infinity).bitPattern == 0)
        #expect(gdsp_portable_tanh_xdx_d(-.infinity).bitPattern == 0)
        #expect(gdsp_portable_tanh_xdx_d(PortableMathDoubleTests.nanIn).bitPattern == PortableMathDoubleTests.nanIn.bitPattern)
    }

    /// The branch-free forms equal their branched twins bit for bit: over
    /// 4M seeded bit patterns (every exponent, NaN payloads, subnormals),
    /// dense sweeps of the filter's ADAA domains (exp on [-60, 0], log1p
    /// on [0, 1]) and the special values with their neighbours.
    @Test func branchFreeMatches() {
        var mismatches = [String]()
        func check(_ x: Double) {
            if gdsp_portable_exp_d_branch_free(x).bitPattern != gdsp_portable_exp_d(x).bitPattern {
                mismatches.append("exp \(PortableMathDoubleTests.hex(x.bitPattern))")
            }
            if gdsp_portable_log1p_d_branch_free(x).bitPattern != gdsp_portable_log1p_d(x).bitPattern {
                mismatches.append("log1p \(PortableMathDoubleTests.hex(x.bitPattern))")
            }
        }
        var rng = SplitMix64(seed: 0x7A10)
        for _ in 0..<4_000_000 { check(Double(bitPattern: rng.next())) }
        let n = 1_000_000
        for i in 0..<n {
            let u = Double(i) / Double(n - 1)
            check(-60 * u)
            check(u)
        }
        let specials: [Double] = [
            0, 1, 0.5, 1e-300, 5e-324, 2.2e-16, 5.55e-17, 3.7252902984e-9, 709.78, 710, 745.2, 746, 708.39, 1022, 1048576,
            .pi / 2, 3 * .pi / 2, .infinity, .nan, -1, 1.0.nextDown,
        ]
        for v in specials {
            for x in [v, -v, v.nextUp, v.nextDown, -v.nextUp, -v.nextDown] { check(x) }
        }
        #expect(mismatches.isEmpty, "\(mismatches.count) mismatches, first: \(mismatches.prefix(5))")
    }
}

/// A double-double reference for tan (about 100 bits), the sweep reference
/// for `portableTanD`: Darwin's double tan is up to 2.5 ulps off (measured
/// against 50-digit decimal offline and in `accuracyTrigD`), too far for
/// R-2's 2-ulp bar to measure against. The argument is reduced by pi / 2
/// in three doubles (exact products by fma), sin and cos by their Taylor
/// series in double-double, and the quotient rounded once.
enum DDRef {
    typealias DD = (hi: Double, lo: Double)

    static func twoSum(_ a: Double, _ b: Double) -> DD {
        let s = a + b
        let bv = s - a
        return (s, (a - (s - bv)) + (b - bv))
    }

    static func quick(_ a: Double, _ b: Double) -> DD {
        let s = a + b
        return (s, b - (s - a))
    }

    static func twoProd(_ a: Double, _ b: Double) -> DD {
        let p = a * b
        return (p, (-p).addingProduct(a, b))
    }

    static func add(_ a: DD, _ b: DD) -> DD {
        let s = twoSum(a.hi, b.hi)
        let t = twoSum(a.lo, b.lo)
        let c = quick(s.hi, s.lo + t.hi)
        return quick(c.hi, c.lo + t.lo)
    }

    static func neg(_ a: DD) -> DD { (-a.hi, -a.lo) }

    static func mul(_ a: DD, _ b: DD) -> DD {
        let p = twoProd(a.hi, b.hi)
        return quick(p.hi, p.lo + (a.hi * b.lo + a.lo * b.hi))
    }

    static func div(_ a: DD, _ b: DD) -> DD {
        let q1 = a.hi / b.hi
        let r1 = add(a, neg(mul(b, (q1, 0))))
        let q2 = r1.hi / b.hi
        let r2 = add(r1, neg(mul(b, (q2, 0))))
        let q3 = r2.hi / b.hi
        return add(quick(q1, q2), (q3, 0))
    }

    /// pi / 2 = c1 + c2 + c3 (about 160 bits, computed offline).
    static let c1 = Double(bitPattern: 0x3FF9_21FB_5444_2D18)
    static let c2 = Double(bitPattern: 0x3C91_A626_3314_5C07)
    static let c3 = Double(bitPattern: 0xB91F_1976_B7ED_8FBC)

    /// tanh(x) / x in double-double: up to |x| = 20 as
    /// (sinh(x) / x) / cosh(x), both by their Taylor series (every term
    /// positive, so nothing cancels); above, (1 - 2 e / (1 + e)) / x with
    /// e = exp(-2 |x|) <= 4.3e-18, whose double error is far below the
    /// result's last bit. Even; 1 at 0, 0 at the infinities.
    static func tanhXdXDD(_ x0: Double) -> DD {
        let x = abs(x0)
        if x == 0 { return (1, 0) }
        if x.isInfinite { return (0, 0) }
        if x > 20 {
            let e = Foundation.exp(-2 * x)
            let t = add((1, 0), (-(2 * e / (1 + e)), 0))
            return div(t, (x, 0))
        }
        let x2 = twoProd(x, x)
        var sh: DD = (1, 0)   // sinh(x) / x
        var ch: DD = (1, 0)   // cosh(x)
        var ts: DD = (1, 0)
        var tc: DD = (1, 0)
        var k = 1.0
        while true {
            tc = div(mul(tc, x2), ((2 * k - 1) * (2 * k), 0))   // x^2k / (2k)!
            ts = div(mul(ts, x2), ((2 * k) * (2 * k + 1), 0))   // x^2k / (2k+1)!
            ch = add(ch, tc)
            sh = add(sh, ts)
            if tc.hi < 1e-34 * ch.hi { break }
            k += 1
        }
        return div(sh, ch)
    }

    static func tan(_ x: Double) -> Double {
        let k = (x / c1).rounded()
        var r: DD = (x, 0)
        r = add(r, neg(twoProd(k, c1)))
        r = add(r, neg(twoProd(k, c2)))
        r = add(r, neg(twoProd(k, c3)))
        let r2 = mul(r, r)
        var s = r
        var c: DD = (1, 0)
        var ts = r
        var tc: DD = (1, 0)
        var n = 1.0
        while abs(ts.hi) > 1e-40 || abs(tc.hi) > 1e-40 {
            tc = div(neg(mul(tc, r2)), (n * (n + 1), 0))   // r^(n+1) / (n+1)!
            ts = div(neg(mul(ts, r2)), ((n + 1) * (n + 2), 0))
            c = add(c, tc)
            s = add(s, ts)
            n += 2
        }
        let q = Int(k) % 2 == 0 ? div(s, c) : neg(div(c, s))
        return q.hi + q.lo
    }
}

private extension String {
    func leftPadD(_ n: Int) -> String { String(repeating: "0", count: max(0, n - count)) + self }
}
