import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Portable libm follow-up, ruling 5 (plan
/// docs/plans/2026-12-15-portable-libm-followup-plan.md, as amended by the
/// coordinator at the Task 1 review): a libm call whose arguments are all
/// constants becomes a `constexpr` bit-pattern literal of today's Darwin
/// result, with a `static_assert` on the argument's bits beside it, and the
/// marker comment `// portable-literal: <name>` on the line before it. The
/// literal is the authority (a macOS libm change does not move it).
///
/// The test reads each literal's bit pattern from the source by its marker
/// (the first hex literal on the next line; never a hand copy), requires
/// exactly one row per marker with the same names, and checks each row:
/// the literal equals this Mac's libm call on the same arguments bit for
/// bit (it is today's value, so no sound moves), and lies within 1 ulp of
/// the portable function's result (both are valid roundings). A gap of more
/// than 1 ulp fails and is reported by the owning task. Rows arrive with
/// the tasks that make the literals (Tasks 4, 6 and 9); with no marker in
/// the tree there must be no row.
@Suite("Fixed-argument libm literals")
struct PortableLiteralTests {

    struct Row: Sendable {
        /// The marker's name.
        var name: String
        var isDouble: Bool
        /// This Mac's libm call on the same arguments, as bits (a float's
        /// in the low 32 bits).
        var libm: @Sendable () -> UInt64
        /// The portable function on the same arguments, as bits.
        var portable: @Sendable () -> UInt64
    }

    static let rows: [Row] = [
        // Task 4: ReverbSpring.cpp, the drive makeup's numerator tanh(0.25f * 1.2f).
        Row(name: "springMakeupNumerator", isDouble: false,
            libm: { UInt64(tanhf(Float(0.25) * Float(1.2)).bitPattern) },
            portable: { UInt64(gdsp_portable_tanh_scalar(Float(0.25) * Float(1.2)).bitPattern) }),
        // Task 6: Envelope.h, the decay / release factors' log(0.001).
        Row(name: "envLog0001", isDouble: true,
            libm: { log(0.001).bitPattern },
            portable: { gdsp_portable_log_d(0.001).bitPattern }),
        // Task 9: Filter.cpp, the DRIVE 0 trim's tanh(1.0f * 0.25f / 4.0f).
        Row(name: "filterDriveTrim0Tanh", isDouble: false,
            libm: { UInt64(tanhf(Float(1) * Float(0.25) / Float(4)).bitPattern) },
            portable: { UInt64(gdsp_portable_tanh_scalar(Float(1) * Float(0.25) / Float(4)).bitPattern) }),
        // Task 9: Filter.cpp, the drive trim's tanh(1.0f / kInputHeadroom), kInputHeadroom 4.
        Row(name: "filterHeadroomTanh", isDouble: false,
            libm: { UInt64(tanhf(Float(1) / Float(4)).bitPattern) },
            portable: { UInt64(gdsp_portable_tanh_scalar(Float(1) / Float(4)).bitPattern) }),
        // Task 9: Filter.h, the DIODE handover tap phases at w_r^2 = 10 / 7.
        Row(name: "diodeHp24Phase", isDouble: true,
            libm: { atan2(-3.0, (10.0 / 7.0).squareRoot()).bitPattern },
            portable: { gdsp_portable_atan2_d(-3.0, (10.0 / 7.0).squareRoot()).bitPattern }),
        Row(name: "diodeLp12Phase", isDouble: true,
            libm: { atan2(1.5 * (10.0 / 7.0).squareRoot(), 1.0 - 0.5 * (10.0 / 7.0)).bitPattern },
            portable: { gdsp_portable_atan2_d(1.5 * (10.0 / 7.0).squareRoot(), 1.0 - 0.5 * (10.0 / 7.0)).bitPattern }),
        Row(name: "diodeHp12Phase", isDouble: true,
            libm: { atan2(5.0 * (10.0 / 7.0).squareRoot(), 1.0 - 10.0 / 7.0).bitPattern },
            portable: { gdsp_portable_atan2_d(5.0 * (10.0 / 7.0).squareRoot(), 1.0 - 10.0 / 7.0).bitPattern }),
        Row(name: "diodeBp12Phase", isDouble: true,
            libm: { atan2(3.0 * (10.0 / 7.0).squareRoot(), 1.0 - 10.0 / 7.0).bitPattern },
            portable: { gdsp_portable_atan2_d(3.0 * (10.0 / 7.0).squareRoot(), 1.0 - 10.0 / 7.0).bitPattern }),
        // Task 9: Scream.cpp, CLIP's pitch trim 2^(kClipTrimCents / 1200), kClipTrimCents 24.
        Row(name: "screamClipTrimExp2", isDouble: true,
            libm: { exp2(24.0 / 1200.0).bitPattern },
            portable: { gdsp_portable_exp2_d(24.0 / 1200.0).bitPattern }),
        // Task 9: Ladder.cpp, the stage headroom law's log(kHeadroom1 / kHeadroom0) = log(0.8 / 1.2).
        Row(name: "ladderHeadroomLog", isDouble: true,
            libm: { log(0.8 / 1.2).bitPattern },
            portable: { gdsp_portable_log_d(0.8 / 1.2).bitPattern }),
    ]

    static let marker = "// portable-literal: "

    /// Every marker in the pinned files: (file, name, the literal's bits
    /// read from the line after the marker, or nil if it holds no hex
    /// literal).
    static func markers() throws -> [(file: String, name: String, bits: UInt64?)] {
        var out: [(String, String, UInt64?)] = []
        for file in PortableMathTests.pinnedFiles {
            let text = try String(contentsOf: PortableMathTests.dspDirectory.appendingPathComponent(file), encoding: .utf8)
            let lines = text.components(separatedBy: "\n")
            for (i, line) in lines.enumerated() {
                guard let r = line.range(of: marker) else { continue }
                let name = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
                let next = i + 1 < lines.count ? lines[i + 1] : ""
                out.append((file, name, firstHex(in: next)))
            }
        }
        return out
    }

    /// The first `0x...` literal in `line` (an integer suffix `u`, `U`,
    /// `l`, `L` allowed after it).
    static func firstHex(in line: String) -> UInt64? {
        guard let r = line.range(of: "0x[0-9A-Fa-f]+", options: .regularExpression) else { return nil }
        return UInt64(line[r].dropFirst(2), radix: 16)
    }

    /// The distance from `a` to `b` in ulps, divided by the smaller of the
    /// two ulps (review M4b).
    static func ulpDistance(_ a: UInt64, _ b: UInt64, isDouble: Bool) -> Double {
        if isDouble {
            let x = Double(bitPattern: a), y = Double(bitPattern: b)
            if x.bitPattern == y.bitPattern { return 0 }
            guard x.isFinite && y.isFinite else { return .infinity }
            return abs(x - y) / min(x.ulp, y.ulp)
        }
        let x = Float(bitPattern: UInt32(truncatingIfNeeded: a)), y = Float(bitPattern: UInt32(truncatingIfNeeded: b))
        if x.bitPattern == y.bitPattern { return 0 }
        guard x.isFinite && y.isFinite else { return .infinity }
        return abs(Double(x) - Double(y)) / Double(min(x.ulp, y.ulp))
    }

    @Test("one row per portable-literal marker, names matching")
    func markersMatchRows() throws {
        let found = try Self.markers()
        #expect(found.count == Self.rows.count, "\(found.count) markers, \(Self.rows.count) rows")
        #expect(found.map(\.name).sorted() == Self.rows.map(\.name).sorted())
        #expect(Set(found.map(\.name)).count == found.count, "duplicate marker name")
        for m in found { #expect(m.bits != nil, "\(m.file): marker \(m.name) has no hex literal on the next line") }
    }

    @Test("each literal equals Darwin libm and is within 1 ulp of the portable function")
    func literals() throws {
        let found = try Self.markers()
        for row in Self.rows {
            guard let m = found.first(where: { $0.name == row.name }), let literal = m.bits else {
                Issue.record("\(row.name): no marker with a literal")
                continue
            }
            let libm = row.libm(), portable = row.portable()
            if !row.isDouble {
                // M5: a float row's patterns fit in 32 bits.
                #expect(literal >> 32 == 0 && libm >> 32 == 0 && portable >> 32 == 0, "\(row.name): high bits set")
            }
            // The literal is the authority (ruling 5): if a macOS update or a
            // non-Darwin libm gives another value, do not change the literal;
            // relax this row to within 1 ulp of libm.
            #expect(literal == libm, """
                \(row.name): literal \(String(literal, radix: 16)) != libm \(String(libm, radix: 16)); \
                do not change the literal (it is the authority); relax this row to within 1 ulp of libm
                """)
            let d = Self.ulpDistance(literal, portable, isDouble: row.isDouble)
            #expect(d <= 1, "\(row.name): literal \(String(literal, radix: 16)) is \(d) ulp from portable \(String(portable, radix: 16))")
            print("PORTABLELITERAL \(m.file) \(row.name): literal \(String(literal, radix: 16)), libm "
                + "\(String(libm, radix: 16)), portable \(String(portable, radix: 16)) (\(d) ulp)")
        }
    }

    @Test func selfTest() {
        let one = Float(1).bitPattern
        #expect(Self.ulpDistance(UInt64(one), UInt64(one), isDouble: false) == 0)
        #expect(Self.ulpDistance(UInt64(Float(1).nextUp.bitPattern), UInt64(one), isDouble: false) == 1)
        #expect(Self.ulpDistance(UInt64(Float(1).nextDown.bitPattern), UInt64(one), isDouble: false) == 1)
        let d = Double(1).bitPattern
        #expect(Self.ulpDistance(Double(1).nextUp.bitPattern, d, isDouble: true) == 1)
        #expect(Self.ulpDistance(Double.nan.bitPattern, d, isDouble: true) == .infinity)
        #expect(Self.firstHex(in: "inline constexpr float kX = std::bit_cast<float>(0x3E7D5A2Bu);") == 0x3E7D_5A2B)
        #expect(Self.firstHex(in: "constexpr double k = std::bit_cast<double>(0xBFC0000000000001ull);")
                == 0xBFC0_0000_0000_0001)
        #expect(Self.firstHex(in: "float y = 1;") == nil)
    }
}
