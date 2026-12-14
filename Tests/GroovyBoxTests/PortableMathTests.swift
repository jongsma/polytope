import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Post-migration clean-up B, quirk 2 (plan
/// docs/plans/2026-12-13-post-migration-cleanup-b-plan.md, rulings 7, 8 and
/// 10): the FX sites that depended on Darwin's libm rewrites (sin and cos
/// of one value fused into `__sincosf_stret`, `pow(2, x)` rewritten to
/// `exp2f`) and the master stages' per-sample `tanhf` call portable
/// functions instead (`PortableMath.h`, `PortableTanh.h`): no libm, every
/// constant a bit pattern, the same bits on every IEEE-754 platform.
///
/// This suite pins the sites (a source pin: none of the covered files
/// spells a libm call any more) and the functions through their eight C
/// pins (`gdsp_portable_sin`, `gdsp_portable_cos`, `gdsp_portable_exp2`,
/// `gdsp_portable_exp_wide`, `gdsp_portable_exp10`, `gdsp_portable_log10`,
/// `gdsp_portable_sin_scalar`, `gdsp_portable_tanh_scalar`): golden bit
/// patterns (the cross-platform pin), accuracy against double libm and the
/// special values.
@Suite("Portable sin, cos, exp2, exp, 10^x and log10")
struct PortableMathTests {

    // MARK: source pin

    struct Site: Sendable, CustomTestStringConvertible {
        var file: String
        var banned: [String]
        /// Exact texts removed from the source before it is searched, each
        /// expected exactly once: the named exemptions.
        var exempt: [String] = []
        var testDescription: String { file }
    }

    static let trigSpellings = ["std::sin(", "sinf(", "std::cos(", "cosf("]
    static let exp2Spellings = ["std::exp2(", "exp2f(", "std::pow(2"]

    /// Every spelling of a libm call of the kinds the master path used to
    /// make: bare (`tanh(`, which also sees `std::tanh(` and `::tanh(`),
    /// f-suffixed (`tanhf(`, also `std::tanhf(`) and the builtins. A
    /// spelling counts only as a call of its own (`occurrences`), so
    /// `portableTanhScalar(` and `portableExpWide(` pass.
    static let libmNames = ["tanh", "sin", "cos", "sincos", "exp", "exp2", "exp10", "log10", "pow"]
    static let everyLibmSpelling: [String] = libmNames.flatMap {
        ["\($0)(", "\($0)f(", "std::\($0)(", "std::\($0)f(", "__builtin_\($0)(", "__builtin_\($0)f("]
    } + ["__sincosf_stret(", "__sincos_stret(", "__exp10f(", "__exp10("]

    /// The one libm call left on the master path: Valve's per-block
    /// `mu ^ 0.25` (a `powf` with a fixed exponent, per block, on the
    /// follow-up line). Its exact text; any other `pow` in the file fails.
    static let valveMuScale = "std::pow(mu / 100.0f, 0.25f)"

    /// The master stage files the pin must at least find.
    static let knownMasterFiles = [
        "Master.cpp", "MasterCompressor.cpp", "MasterConsole.cpp", "MasterLimiter.cpp", "MasterTape.cpp",
        "MasterTransformer.cpp", "MasterValve.cpp",
    ]

    static var dspDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/GroovyDSP")
    }

    /// Every `Master*.cpp` in `Sources/GroovyDSP` (read from the directory,
    /// so a new stage file is covered without a change here).
    static let masterFiles: [String] = {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dspDirectory.path)) ?? []
        return names.filter { $0.hasPrefix("Master") && $0.hasSuffix(".cpp") }.sorted()
    }()

    /// The master path (every `Master*.cpp`, `Master.h` and the two headers
    /// only it and Modal include) spells no libm call of any kind, with the
    /// one exemption above. The reverb and delay sites keep ruling 7's
    /// per-file rules (their other libm calls are standard single calls,
    /// plan "Not covered"). Whole files (ruling 10 names files, not lines).
    static let sites: [Site] = masterFiles.map {
        Site(file: $0, banned: everyLibmSpelling, exempt: $0 == "MasterValve.cpp" ? [valveMuScale] : [])
    } + [
        Site(file: "Master.h", banned: everyLibmSpelling),
        Site(file: "SwiftBiquad.h", banned: everyLibmSpelling),
        Site(file: "Oversampler.h", banned: everyLibmSpelling),
        Site(file: "ReverbSpring.cpp", banned: trigSpellings),
        Site(file: "DelayPerBand.cpp", banned: trigSpellings),
        Site(file: "ReverbModal.cpp", banned: trigSpellings),
        Site(file: "ReverbGranular.cpp", banned: exp2Spellings),
    ]

    /// `text` without its comments: `/* ... */` blocks, then `//` to the end
    /// of the line, so a comment describing the old rule does not trip the
    /// pin. (No covered file holds a comment marker inside a string.)
    static func stripComments(_ text: String) -> String {
        var out = ""
        var rest = text[...]
        while let open = rest.range(of: "/*") {
            out += rest[..<open.lowerBound]
            guard let close = rest.range(of: "*/", range: open.upperBound..<rest.endIndex) else {
                rest = rest[rest.endIndex...]
                break
            }
            out += " "
            rest = rest[close.upperBound...]
        }
        out += rest
        return out.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard let r = line.range(of: "//") else { return String(line) }
            return String(line[..<r.lowerBound])
        }.joined(separator: "\n")
    }

    static func strippedSource(_ file: String) throws -> String {
        stripComments(try String(contentsOf: dspDirectory.appendingPathComponent(file), encoding: .utf8))
    }

    /// A spelling counts only where it is a call of its own: `tanhf(` inside
    /// `portableTanhf(` would not (the character before it is part of a name).
    static func occurrences(of needle: String, in text: String) -> Int {
        var count = 0
        var from = text.startIndex
        while let r = text.range(of: needle, range: from..<text.endIndex) {
            let prefixed = r.lowerBound > text.startIndex && {
                let c = text[text.index(before: r.lowerBound)]
                return c.isLetter || c.isNumber || c == "_"
            }()
            if !prefixed { count += 1 }
            from = r.upperBound
        }
        return count
    }

    /// The spellings of `site` still found in `text` (comments already
    /// stripped), and whether each exemption stood exactly once.
    static func violations(of site: Site, in text: String) -> [String] {
        var found: [String] = []
        var searched = text
        for e in site.exempt {
            let n = searched.components(separatedBy: e).count - 1
            if n != 1 { found.append("exemption \(e) found \(n) time(s), expected 1") }
            searched = searched.replacingOccurrences(of: e, with: " ")
        }
        for spelling in site.banned {
            let n = occurrences(of: spelling, in: searched)
            if n > 0 { found.append("\(spelling) x \(n)") }
        }
        return found
    }

    @Test("the portable sites spell no libm call", arguments: sites)
    func noDarwinLibmAtPortableSites(site: Site) throws {
        let text = try Self.strippedSource(site.file)
        #expect(!text.isEmpty)
        let found = Self.violations(of: site, in: text)
        #expect(found.isEmpty, "\(site.file): \(found.joined(separator: "; "))")
    }

    @Test("the source pin covers every master stage file")
    func sourcePinCoversTheMasterFiles() {
        for file in Self.knownMasterFiles {
            #expect(Self.masterFiles.contains(file), "\(file) is not in the pin's site list")
        }
        #expect(Self.sites.filter { !$0.exempt.isEmpty }.map(\.file) == ["MasterValve.cpp"])
    }

    @Test("the source pin sees a call and skips a comment")
    func sourcePinSelfTest() {
        #expect(Self.occurrences(of: "tanhf(", in: "x = tanhf(y) + portableTanhf(z);") == 1)
        #expect(Self.occurrences(of: "std::sin(", in: "a = std::sin(w0); b = std::sin(w1);") == 2)
        #expect(Self.occurrences(of: "std::pow(2", in: "std::pow(2.0f, x)") == 1)

        // Every form of a call is seen on the master path, and the portable
        // functions and other names ending in a libm name are not.
        let all = Site(file: "probe", banned: Self.everyLibmSpelling)
        for call in ["std::tanh(x)", "tanhf(x)", "tanh(x)", "::tanh(x)", "__builtin_tanhf(x)", "__builtin_tanh(x)",
                     "std::sin(x)", "sinf(x)", "sin(x)", "__builtin_sinf(x)", "std::cos(x)", "cosf(x)", "cos(x)",
                     "std::exp(x)", "expf(x)", "exp(x)", "__builtin_expf(x)", "std::exp2(x)", "exp2f(x)", "exp2(x)",
                     "std::log10(x)", "log10f(x)", "log10(x)", "__builtin_log10f(x)", "std::pow(a, b)", "powf(a, b)",
                     "pow(a, b)", "__builtin_powf(a, b)", "__exp10f(x)", "__sincosf_stret(x)", "std::sinf(x)"] {
            #expect(!Self.violations(of: all, in: "float y = \(call);").isEmpty, "\(call) passed the pin")
        }
        for fine in ["portableTanhScalar(x)", "portableSin(x)", "portableExp10(x)", "portableLog10(x)", "swiftExp(x)",
                     "std::sqrt(x)", "std::fabs(x)", "std::floor(x)", "std::isfinite(x)", "s.airL.process(x)",
                     "kInv2 * x"] {
            #expect(Self.violations(of: all, in: "float y = \(fine);").isEmpty, "\(fine) tripped the pin")
        }
        #expect(Self.stripComments("a /* tanhf(x) */ b // sinf(y)\nc").contains("tanhf") == false)
        #expect(Self.stripComments("a /* tanhf(x) */ b // sinf(y)\nc").contains("sinf") == false)
        #expect(Self.stripComments("a /* x\ny */ tanhf(z)").contains("tanhf(z)"))

        // The exemption is the exact text, once: another pow beside it, a
        // changed exponent or a second copy all fail.
        let valve = Site(file: "probe", banned: Self.everyLibmSpelling, exempt: [Self.valveMuScale])
        #expect(Self.violations(of: valve, in: "const float m = std::pow(mu / 100.0f, 0.25f);").isEmpty)
        #expect(!Self.violations(of: valve, in: "m = std::pow(mu / 100.0f, 0.25f) + std::pow(a, b);").isEmpty)
        #expect(!Self.violations(of: valve, in: "m = std::pow(mu / 100.0f, 0.5f);").isEmpty)
        #expect(!Self.violations(of: valve, in: "m = std::pow(mu / 100.0f, 0.25f) + std::pow(mu / 100.0f, 0.25f);").isEmpty)
        #expect(!Self.violations(of: valve, in: "m = 1;").isEmpty)
    }

    // MARK: scalar tanh

    /// Ruling 8: the branched tanh the master stages call per sample gives
    /// the bits of the branch-free `portableTanh` (the soft clip's, pinned
    /// by `PortableTanhTests`) for every input: about 11M values in
    /// [0, 10], their negatives and the special values.
    @Test func scalarTanhMatches() {
        var differing = 0
        var first = ""
        func check(_ x: Float) {
            if gdsp_portable_tanh_scalar(x).bitPattern != gdsp_portable_tanh(x).bitPattern {
                differing += 1
                if first.isEmpty { first = "\(x) (0x\(String(x.bitPattern, radix: 16)))" }
            }
        }
        for x in PortableTanhTests.tanhSweep { check(x); check(-x) }
        for x in PortableTanhTests.specials { check(x); check(-x) }
        for b in stride(from: UInt32(0), through: 0x7F80_0000, by: 4099) {
            check(Float(bitPattern: b)); check(Float(bitPattern: b | 0x8000_0000))
        }
        #expect(differing == 0, "\(differing) inputs differ; first: \(first)")
    }

    // MARK: fixed site arguments (a report, review M3)

    /// The fixed arguments of the factory sites: w0 of the 20, 30 and 120 Hz
    /// filters and of the Transformer core resonances at each rate, as the
    /// factories compute it. Prints the portable functions against Darwin's
    /// `sinf` / `cosf`; a report for the task, not an assertion.
    @Test func fixedSiteArguments() {
        var lines: [String] = []
        var mismatches = 0
        for rate in [Float(44100), 48000, 96000] {
            for hz in [Float(20), 30, 120, 7000, 9000, 10000, 12000] {
                let w0 = 2 * Float.pi * min(hz, rate * 0.49) / rate
                let ps = gdsp_portable_sin(w0), pc = gdsp_portable_cos(w0)
                let ls = sinf(w0), lc = cosf(w0)
                let same = ps.bitPattern == ls.bitPattern && pc.bitPattern == lc.bitPattern
                if !same { mismatches += 1 }
                lines.append("PORTABLEMATH site \(Int(hz)) Hz at \(Int(rate)): sin "
                    + "\(String(ps.bitPattern, radix: 16)) / libm \(String(ls.bitPattern, radix: 16)), cos "
                    + "\(String(pc.bitPattern, radix: 16)) / libm \(String(lc.bitPattern, radix: 16))"
                    + (same ? "" : "  DIFFERS"))
            }
        }
        for l in lines { print(l) }
        print("PORTABLEMATH fixed site arguments: \(mismatches) of \(lines.count) differ from Darwin sinf / cosf")
    }

    // MARK: golden

    /// The trig inputs: 0, -0, the octant edges k pi / 4 for k = -8...8, pi,
    /// w0 near Nyquist, tiny, large, the reduction's last in-range values
    /// and the specials.
    static func trigInputs() -> [Float] {
        var xs: [Float] = [0, -0.0]
        for k in -8...8 { xs.append(Float(Double(k) * Double.pi / 4)) }
        xs += [Float.pi, 2.83, 2 * Float.pi * 0.49, 1e-6, -1e-6, 100, -100, 8191, 8192.5, 1_048_575,
               1_048_576, 3e7, Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity]
        return xs
    }

    static let exp2Inputs: [Float] = [
        -126.5, -126, -125.5, -2.5, -1, -0.5, 0, -0.0, 0.5, 1, 2.5, 127.9, 128, 1e-6, -1e-6, 10.25,
        Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity,
    ]

    /// (input bits, sin bits, cos bits), recorded once from the
    /// implementation (macOS arm64, 2026-12-13). The cross-platform pin: a
    /// build with another libm or compiler checks itself against it.
    static let goldenTrig: [(UInt32, UInt32, UInt32)] = [
        (0x00000000, 0x00000000, 0x3F800000), (0x80000000, 0x80000000, 0x3F800000),
        (0xC0C90FDB, 0xB43BBD2E, 0x3F800000), (0xC0AFEDDF, 0x3F3504F5, 0x3F3504F1),
        (0xC096CBE4, 0x3F800000, 0x324CDE2E), (0xC07B53D1, 0x3F3504F2, 0xBF3504F4),
        (0xC0490FDB, 0x33BBBD2E, 0xBF800000), (0xC016CBE4, 0xBF3504F3, 0xBF3504F3),
        (0xBFC90FDB, 0xBF800000, 0xB33BBD2E), (0xBF490FDB, 0xBF3504F3, 0x3F3504F3),
        (0x00000000, 0x00000000, 0x3F800000), (0x3F490FDB, 0x3F3504F3, 0x3F3504F3),
        (0x3FC90FDB, 0x3F800000, 0xB33BBD2E), (0x4016CBE4, 0x3F3504F3, 0xBF3504F3),
        (0x40490FDB, 0xB3BBBD2E, 0xBF800000), (0x407B53D1, 0xBF3504F2, 0xBF3504F4),
        (0x4096CBE4, 0xBF800000, 0x324CDE2E), (0x40AFEDDF, 0xBF3504F5, 0x3F3504F1),
        (0x40C90FDB, 0x343BBD2E, 0x3F800000), (0x40490FDA, 0x34222169, 0xBF800000),
        (0x40351EB8, 0x3E9CF768, 0xBF73AC36), (0x40450A6A, 0x3D809869, 0xBF7F7EAE),
        (0x358637BD, 0x358637BD, 0x3F800000), (0xB58637BD, 0xB58637BD, 0x3F800000),
        (0x42C80000, 0xBF01A12E, 0x3F5CC0EE), (0xC2C80000, 0x3F01A12E, 0x3F5CC0EE),
        (0x45FFF800, 0xBF43546A, 0xBF2579D9), (0x46000200, 0xBF32E0E7, 0x3F372298),
        (0x497FFFF0, 0xBF1D9959, 0x3F49BD23), (0x49800000, 0x00000000, 0x3F800000),
        (0x4BE4E1C0, 0x00000000, 0x3F800000), (0x7FC00000, 0x7FC00000, 0x7FC00000),
        (0x7F800000, 0x7FC00000, 0x7FC00000), (0xFF800000, 0x7FC00000, 0x7FC00000),
    ]

    /// (input bits, exp2 bits), recorded as `goldenTrig`.
    static let goldenExp2: [(UInt32, UInt32)] = [
        (0xC2FD0000, 0x00000000), (0xC2FC0000, 0x00800000), (0xC2FB0000, 0x00B504F3),
        (0xC0200000, 0x3E3504F3), (0xBF800000, 0x3F000000), (0xBF000000, 0x3F3504F3),
        (0x00000000, 0x3F800000), (0x80000000, 0x3F800000), (0x3F000000, 0x3FB504F3),
        (0x3F800000, 0x40000000), (0x40200000, 0x40B504F3), (0x42FFCCCD, 0x7F6EDB51),
        (0x43000000, 0x7F800000), (0x358637BD, 0x3F800006), (0xB58637BD, 0x3F7FFFF4),
        (0x41240000, 0x449837F0), (0x7FC00000, 0x7FC00000), (0x7F800000, 0x7F800000),
        (0xFF800000, 0x00000000),
    ]

    static func hex(_ v: UInt32) -> String { "0x" + String(v, radix: 16, uppercase: true).leftPad(8) }

    @Test func goldenSinCosExp2() {
        let xs = Self.trigInputs()
        if ProcessInfo.processInfo.environment["GROOVY_PORTABLE_GOLDEN"] == "1" {
            for x in xs {
                print("GOLDENTRIG (\(Self.hex(x.bitPattern)), \(Self.hex(gdsp_portable_sin(x).bitPattern)), "
                    + "\(Self.hex(gdsp_portable_cos(x).bitPattern))),")
            }
            for x in Self.exp2Inputs {
                print("GOLDENEXP2 (\(Self.hex(x.bitPattern)), \(Self.hex(gdsp_portable_exp2(x).bitPattern))),")
            }
        }
        #expect(Self.goldenTrig.count == xs.count)
        for (i, g) in Self.goldenTrig.enumerated() where i < xs.count {
            #expect(g.0 == xs[i].bitPattern, "golden trig input \(i)")
            let x = Float(bitPattern: g.0)
            #expect(gdsp_portable_sin(x).bitPattern == g.1, "sin(\(x))")
            #expect(gdsp_portable_cos(x).bitPattern == g.2, "cos(\(x))")
        }
        #expect(Self.goldenExp2.count == Self.exp2Inputs.count)
        for (i, g) in Self.goldenExp2.enumerated() where i < Self.exp2Inputs.count {
            #expect(g.0 == Self.exp2Inputs[i].bitPattern, "golden exp2 input \(i)")
            let x = Float(bitPattern: g.0)
            #expect(gdsp_portable_exp2(x).bitPattern == g.1, "exp2(\(x))")
        }
    }

    // MARK: accuracy

    /// The accuracy bar of every sweep below, in ulps of the float result.
    /// A double evaluation rounded once to float cannot do better than
    /// half an ulp; the largest any sweep measures is 0.5005 (0.50036,
    /// log10 near 1.42; 0.50008, exp), so the bar sits just above it.
    static let ulpBar = 0.51

    /// The largest error of `f` against the double reference over `count`
    /// evenly spaced points of `range`, in ulps of the float result.
    static func maxUlp(_ f: (Float) -> Float, _ ref: (Double) -> Double, _ range: ClosedRange<Double>,
                       count: Int) -> (ulp: Double, at: Float) {
        var worst = 0.0
        var at: Float = 0
        for i in 0..<count {
            let x = Float(range.lowerBound + (range.upperBound - range.lowerBound) * Double(i) / Double(count - 1))
            let p = f(x)
            let u = abs(Double(p) - ref(Double(x))) / Double(p.ulp)
            if u > worst { worst = u; at = x }
        }
        return (worst, at)
    }

    /// Review focus 5: dense sweeps of each site's range, the octant edges
    /// and the zeros of sin and cos included (where a float-only reduction
    /// loses bits), against double libm.
    @Test func accuracy() {
        let twoPi = 2 * Double.pi
        let s = Self.maxUlp(gdsp_portable_sin, Foundation.sin, -twoPi...twoPi, count: 200_001)
        let c = Self.maxUlp(gdsp_portable_cos, Foundation.cos, -twoPi...twoPi, count: 200_001)
        let e = Self.maxUlp(gdsp_portable_exp2, Foundation.exp2, -10...10, count: 100_001)
        // Past the sites' ranges: the whole reduction range and the whole
        // exp2 domain.
        let sWide = Self.maxUlp(gdsp_portable_sin, Foundation.sin, -1_048_575...1_048_575, count: 400_001)
        let cWide = Self.maxUlp(gdsp_portable_cos, Foundation.cos, -1_048_575...1_048_575, count: 400_001)
        let eWide = Self.maxUlp(gdsp_portable_exp2, Foundation.exp2, -126...127.99, count: 400_001)
        print("PORTABLEMATH sin max \(s.ulp) ulp at \(s.at), cos \(c.ulp) at \(c.at), exp2 \(e.ulp) at \(e.at); "
            + "wide: sin \(sWide.ulp) at \(sWide.at), cos \(cWide.ulp) at \(cWide.at), exp2 \(eWide.ulp) at \(eWide.at)")
        for v in [s.ulp, c.ulp, e.ulp, sWide.ulp, cWide.ulp, eWide.ulp] { #expect(v <= Self.ulpBar) }
    }

    /// The edges themselves: every float within 64 ulps of each k pi / 4
    /// (k = 1...8) and of the Nyquist-side w0, where an octant reduction
    /// could select the wrong polynomial or sign.
    @Test func accuracyAtOctantEdges() {
        var worst = 0.0
        var at: Float = 0
        var centres: [Float] = (1...8).map { Float(Double($0) * Double.pi / 4) }
        centres.append(2 * Float.pi * 0.49)
        for centre in centres {
            for d in -64...64 {
                let x = Float(bitPattern: UInt32(Int(centre.bitPattern) + d))
                for sign in [Float(1), -1] {
                    let v = sign * x
                    let us = abs(Double(gdsp_portable_sin(v)) - Foundation.sin(Double(v))) / Double(gdsp_portable_sin(v).ulp)
                    let uc = abs(Double(gdsp_portable_cos(v)) - Foundation.cos(Double(v))) / Double(gdsp_portable_cos(v).ulp)
                    if us > worst { worst = us; at = v }
                    if uc > worst { worst = uc; at = v }
                }
            }
        }
        print("PORTABLEMATH octant edges max \(worst) ulp at \(at)")
        #expect(worst <= Self.ulpBar)
    }

    /// `gdsp_portable_sin_scalar` (Tape's wow / flutter) is
    /// `gdsp_portable_sin` bit for bit: every 211th float bit pattern of
    /// both signs (about 20M values, the range above 2^20, the infinities
    /// and the NaNs included) and a dense run over the phases Tape passes.
    @Test func scalarSinMatches() {
        var bad = 0
        var b: UInt32 = 0
        while true {
            let x = Float(bitPattern: b)
            if gdsp_portable_sin_scalar(x).bitPattern != gdsp_portable_sin(x).bitPattern { bad += 1 }
            let (n, over) = b.addingReportingOverflow(211)
            if over { break }
            b = n
        }
        for i in 0...2_000_000 {
            let x = 2 * Float.pi * Float(i) / 2_000_000
            if gdsp_portable_sin_scalar(x).bitPattern != gdsp_portable_sin(x).bitPattern { bad += 1 }
        }
        for x in [Float(0), -0.0, .infinity, -.infinity, Float(bitPattern: 0x7FC0_1234), Float(bitPattern: 0xFFC0_0001)] {
            if gdsp_portable_sin_scalar(x).bitPattern != gdsp_portable_sin(x).bitPattern { bad += 1 }
        }
        #expect(bad == 0)
    }

    // MARK: exp, 10^x, log10 (ruling 7 (d))

    static let expInputs: [Float] = [
        0, -0.0, 1, -1, 0.5, -0.5, 1e-6, -1e-6, -2.2675737e-5, -4.5351473e-3, -0.22675737, 10, -10, 88, 88.72, 88.7228394,
        -87.25, Float(-87.25).nextDown, -100, 100, Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity,
    ]
    static let exp10Inputs: [Float] = [
        0, -0.0, 1, -1, 2, -2, 0.05, -0.05, 0.075, 1.2, -1.2, -6, 6, 0.30103, 38, 38.5, 38.5318413, -37.875,
        Float(-37.875).nextDown, -40, 40, Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity,
    ]
    static let log10Inputs: [Float] = [
        1, 10, 100, 0.1, 1e-6, 2, 0.5, 0.70710677, 0.7071068, 1.4142135, Float(1).nextUp, Float(1).nextDown, 8,
        .leastNormalMagnitude, .leastNonzeroMagnitude, Float(bitPattern: 0x0040_0000), .greatestFiniteMagnitude,
        0, -0.0, -1, Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity,
    ]

    /// (input bits, output bits), recorded as `goldenTrig`.
    static let goldenExp: [(UInt32, UInt32)] = [
        (0x00000000, 0x3F800000), (0x80000000, 0x3F800000), (0x3F800000, 0x402DF854),
        (0xBF800000, 0x3EBC5AB2), (0x3F000000, 0x3FD3094C), (0xBF000000, 0x3F1B4598),
        (0x358637BD, 0x3F800008), (0xB58637BD, 0x3F7FFFEF), (0xB7BE37C6, 0x3F7FFE84),
        (0xBB949B93, 0x3F7ED775), (0xBE683316, 0x3F4C0FAC), (0x41200000, 0x46AC14EE),
        (0xC1200000, 0x383E6BCE), (0x42B00000, 0x7EF882B7), (0x42B170A4, 0x7F7F4648),
        (0x42B17218, 0x7F800000), (0xC2AE8000, 0x008B923C), (0xC2AE8001, 0x00000000),
        (0xC2C80000, 0x00000000), (0x42C80000, 0x7F800000), (0x7FC00000, 0x7FC00000),
        (0x7F800000, 0x7F800000), (0xFF800000, 0x00000000),
    ]
    static let goldenExp10: [(UInt32, UInt32)] = [
        (0x00000000, 0x3F800000), (0x80000000, 0x3F800000), (0x3F800000, 0x41200000),
        (0xBF800000, 0x3DCCCCCD), (0x40000000, 0x42C80000), (0xC0000000, 0x3C23D70A),
        (0x3D4CCCCD, 0x3F8F9E4D), (0xBD4CCCCD, 0x3F642905), (0x3D99999A, 0x3F9820D7),
        (0x3F99999A, 0x417D953B), (0xBF99999A, 0x3D813855), (0xC0C00000, 0x358637BD),
        (0x40C00000, 0x49742400), (0x3E9A209B, 0x40000000), (0x42180000, 0x7E967699),
        (0x421A0000, 0x7F6DE741), (0x421A209B, 0x7F800000), (0xC2178000, 0x00913527),
        (0xC2178001, 0x00000000), (0xC2200000, 0x00000000), (0x42200000, 0x7F800000),
        (0x7FC00000, 0x7FC00000), (0x7F800000, 0x7F800000), (0xFF800000, 0x00000000),
    ]
    static let goldenLog10: [(UInt32, UInt32)] = [
        (0x3F800000, 0x00000000), (0x41200000, 0x3F800000), (0x42C80000, 0x40000000),
        (0x3DCCCCCD, 0xBF800000), (0x358637BD, 0xC0C00000), (0x40000000, 0x3E9A209B),
        (0x3F000000, 0xBE9A209B), (0x3F3504F3, 0xBE1A209B), (0x3F3504F4, 0xBE1A2099),
        (0x3FB504F3, 0x3E1A209A), (0x3F800001, 0x335E5BD8), (0x3F7FFFFF, 0xB2DE5BD9),
        (0x41000000, 0x3F6730E8), (0x00800000, 0xC217B818), (0x00000001, 0xC23369F4),
        (0x00400000, 0xC218EC59), (0x7F7FFFFF, 0x421A209B), (0x00000000, 0xFF800000),
        (0x80000000, 0xFF800000), (0xBF800000, 0x7FC00000), (0x7FC00000, 0x7FC00000),
        (0x7F800000, 0x7F800000), (0xFF800000, 0x7FC00000),
    ]

    @Test func goldenExpExp10Log10() {
        let sets: [(String, [Float], [(UInt32, UInt32)], (Float) -> Float)] = [
            ("EXP", Self.expInputs, Self.goldenExp, gdsp_portable_exp_wide),
            ("EXP10", Self.exp10Inputs, Self.goldenExp10, gdsp_portable_exp10),
            ("LOG10", Self.log10Inputs, Self.goldenLog10, gdsp_portable_log10),
        ]
        for (name, xs, golden, f) in sets {
            if ProcessInfo.processInfo.environment["GROOVY_PORTABLE_GOLDEN"] == "1" {
                for x in xs { print("GOLDEN\(name) (\(Self.hex(x.bitPattern)), \(Self.hex(f(x).bitPattern))),") }
            }
            #expect(golden.count == xs.count, "\(name) golden count")
            for (i, g) in golden.enumerated() where i < xs.count {
                #expect(g.0 == xs[i].bitPattern, "golden \(name) input \(i)")
                let x = Float(bitPattern: g.0)
                #expect(f(x).bitPattern == g.1, "\(name)(\(x))")
            }
        }
    }

    /// Every `step`-th float bit pattern in `range` against the double
    /// reference, in ulps of the float result.
    static func maxUlpBits(_ f: (Float) -> Float, _ ref: (Double) -> Double, _ range: ClosedRange<Float>,
                           step: UInt32) -> (ulp: Double, at: Float) {
        var worst = 0.0
        var at: Float = 0
        var b = range.lowerBound.bitPattern
        while b <= range.upperBound.bitPattern {
            let x = Float(bitPattern: b)
            let p = f(x)
            let u = abs(Double(p) - ref(Double(x))) / Double(p.ulp)
            if u > worst { worst = u; at = x }
            b &+= step
        }
        return (worst, at)
    }

    @Test func accuracyExpExp10Log10() {
        // exp: the coefficient arguments (small and negative) and the whole
        // domain.
        let e = Self.maxUlp(gdsp_portable_exp_wide, Foundation.exp, -1...1, count: 200_001)
        let eWide = Self.maxUlp(gdsp_portable_exp_wide, Foundation.exp, -87.25...88.7, count: 400_001)
        let eTiny = Self.maxUlpBits({ gdsp_portable_exp_wide(-$0) }, { Foundation.exp(-$0) }, 1e-12...1, step: 499)
        // 10^x: the dB range of the dynamics (-120...+24 dB is -6...1.2)
        // and the whole domain.
        let t = Self.maxUlp(gdsp_portable_exp10, { Foundation.pow(10, $0) }, -6...3, count: 200_001)
        let tWide = Self.maxUlp(gdsp_portable_exp10, { Foundation.pow(10, $0) }, -37.875...38.5, count: 400_001)
        // log10: the envelope range (1e-6 up to the Limiter's 8) densely,
        // and every 9973rd float from the smallest subnormal up.
        let l = Self.maxUlpBits(gdsp_portable_log10, Foundation.log10, 1e-6...10, step: 61)
        let lWide = Self.maxUlpBits(gdsp_portable_log10, Foundation.log10,
                                    Float.leastNonzeroMagnitude...Float.greatestFiniteMagnitude, step: 9973)
        print("PORTABLEMATH exp max \(e.ulp) ulp at \(e.at), wide \(eWide.ulp) at \(eWide.at), tiny \(eTiny.ulp) at "
            + "\(eTiny.at); exp10 \(t.ulp) at \(t.at), wide \(tWide.ulp) at \(tWide.at); log10 \(l.ulp) at \(l.at), "
            + "wide \(lWide.ulp) at \(lWide.at)")
        for v in [e.ulp, eWide.ulp, eTiny.ulp, t.ulp, tWide.ulp, l.ulp, lWide.ulp] { #expect(v <= Self.ulpBar) }
    }

    @Test func specialsExpExp10Log10() {
        let nan = Float(bitPattern: 0x7FC0_1234)
        for f in [gdsp_portable_exp_wide, gdsp_portable_exp10, gdsp_portable_log10] as [(Float) -> Float] {
            #expect(f(nan).bitPattern == nan.bitPattern)
        }
        for f in [gdsp_portable_exp_wide, gdsp_portable_exp10] as [(Float) -> Float] {
            #expect(f(0) == 1)
            #expect(f(-0.0) == 1)
            #expect(f(.infinity) == .infinity)
            #expect(f(-.infinity).bitPattern == Float(0).bitPattern)
            #expect(f(1e30) == .infinity)
            #expect(f(-1e30).bitPattern == Float(0).bitPattern)
        }
        // No subnormal comes out: the smallest results are normal, then 0.
        #expect(gdsp_portable_exp_wide(-87.25) >= .leastNormalMagnitude)
        #expect(gdsp_portable_exp_wide(Float(-87.25).nextDown).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp10(-37.875) >= .leastNormalMagnitude)
        #expect(gdsp_portable_exp10(Float(-37.875).nextDown).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp_wide(88.72).isFinite)
        #expect(gdsp_portable_exp10(38.5).isFinite)
        // Whole powers of ten are exact where a float holds them.
        for n in 0...10 {
            #expect(gdsp_portable_exp10(Float(n)) == Float(Foundation.pow(10.0, Double(n))), "10^\(n)")
        }
        #expect(gdsp_portable_log10(1).bitPattern == Float(0).bitPattern)
        for n in 0...10 {
            #expect(gdsp_portable_log10(Float(Foundation.pow(10.0, Double(n)))) == Float(n), "log10(10^\(n))")
        }
        #expect(gdsp_portable_log10(0) == -.infinity)
        #expect(gdsp_portable_log10(-0.0) == -.infinity)
        #expect(gdsp_portable_log10(-1).bitPattern == Float(bitPattern: 0x7FC0_0000).bitPattern)
        #expect(gdsp_portable_log10(-.infinity).bitPattern == Float(bitPattern: 0x7FC0_0000).bitPattern)
        #expect(gdsp_portable_log10(.infinity) == .infinity)
        // The dynamics' round trip: 20 log10(x) then 10^(dB / 20) comes back
        // within 8 ulps over the envelope range.
        var worst: Float = 0
        var rng = SplitMix64(seed: 0xDB10)
        for _ in 0..<50_000 {
            let x = Float.random(in: 1e-6...8, using: &rng)
            let back = gdsp_portable_exp10(20 * gdsp_portable_log10(x) / 20)
            worst = max(worst, abs(back - x) / x.ulp)
        }
        #expect(worst <= 8, "round trip off by \(worst) ulp")
    }

    // MARK: specials

    @Test func specials() {
        let nan = Float(bitPattern: 0x7FC0_1234)
        #expect(gdsp_portable_sin(nan).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_cos(nan).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_exp2(nan).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_sin(.infinity).isNaN)
        #expect(gdsp_portable_sin(-.infinity).isNaN)
        #expect(gdsp_portable_cos(.infinity).isNaN)
        #expect(gdsp_portable_cos(-.infinity).isNaN)

        #expect(gdsp_portable_sin(0).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_sin(-0.0).bitPattern == Float(-0.0).bitPattern)
        #expect(gdsp_portable_cos(0) == 1)
        #expect(gdsp_portable_cos(-0.0) == 1)
        // Tiny arguments come back as they are (sin x = x below 2^-12).
        for x in [Float.leastNonzeroMagnitude, .leastNormalMagnitude, 1e-20, 1e-6] {
            #expect(gdsp_portable_sin(x).bitPattern == x.bitPattern)
            #expect(gdsp_portable_sin(-x).bitPattern == (-x).bitPattern)
            #expect(gdsp_portable_cos(x) == 1)
        }
        // Odd and even, bit for bit.
        var rng = SplitMix64(seed: 0x51C0)
        for _ in 0..<20_000 {
            let x = Float.random(in: 0...2000, using: &rng)
            #expect(gdsp_portable_sin(-x).bitPattern == (-gdsp_portable_sin(x)).bitPattern)
            #expect(gdsp_portable_cos(-x).bitPattern == gdsp_portable_cos(x).bitPattern)
        }
        // Past the reduction's range: finite (ruling 8).
        for x in [Float(1_048_576), 3e7, 1e30, .greatestFiniteMagnitude] {
            #expect(gdsp_portable_sin(x).bitPattern == Float(0).bitPattern)
            #expect(gdsp_portable_sin(-x).bitPattern == Float(-0.0).bitPattern)
            #expect(gdsp_portable_cos(x) == 1)
            #expect(gdsp_portable_cos(-x) == 1)
        }

        #expect(gdsp_portable_exp2(-.infinity).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp2(.infinity) == .infinity)
        #expect(gdsp_portable_exp2(-126) == .leastNormalMagnitude)
        #expect(gdsp_portable_exp2(Float(-126).nextDown).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp2(128) == .infinity)
        #expect(gdsp_portable_exp2(Float(128).nextDown).isFinite)
        #expect(gdsp_portable_exp2(-1e30).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp2(1e30) == .infinity)
        // Whole numbers are exact powers of two.
        for n in -126...127 {
            #expect(gdsp_portable_exp2(Float(n)).bitPattern == Float(sign: .plus, exponent: n, significand: 1).bitPattern)
        }
    }
}

private extension String {
    func leftPad(_ n: Int) -> String { String(repeating: "0", count: max(0, n - count)) + self }
}
