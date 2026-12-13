import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// Loud input below the runaway range (review of batch feedback 2, Task 1):
/// the knee saturator only engages above a loop gain of 0.95, so at FDBK
/// 0.8 and 0.95 a full-scale input renders bit for bit as the engine did
/// before the runaway (hashes recorded from the pre-change engine,
/// commit 3394958).
@Suite("PitchShift loud input")
struct PitchShiftLoudInputTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let params: [String: Double]
        let expected: UInt64
        var testDescription: String { name }
    }

    /// `goldenProbeSignal` scaled to peak 1.0.
    static func loudSignal() -> [Float] {
        let x = goldenProbeSignal()
        let peak = x.map(abs).max() ?? 1
        return x.map { $0 / peak }
    }

    static let cases: [Case] = [
        Case(name: "loud-shift0-fb0.8", params: ["dl_time": 200, "dl_shift": 0, "dl_feedback": 0.8, "dl_grain": 60,
                                                  "dl_filter": 20000, "dl_mix": 1], expected: 3568725714476815725),
        Case(name: "loud-shift7-fb0.8", params: ["dl_time": 200, "dl_shift": 7, "dl_feedback": 0.8, "dl_grain": 60,
                                                  "dl_filter": 20000, "dl_mix": 1], expected: 4611308300320869726),
        Case(name: "loud-shift-12-fb0.8", params: ["dl_time": 120, "dl_shift": -12, "dl_feedback": 0.8, "dl_grain": 30,
                                                    "dl_filter": 8000, "dl_mix": 0.6], expected: 13317010829634648101),
        Case(name: "loud-shift0-fb0.95", params: ["dl_time": 50, "dl_shift": 0, "dl_feedback": 0.95, "dl_grain": 60,
                                                   "dl_filter": 20000, "dl_mix": 1], expected: 17319524710820128417),
    ]

    @Test("full-scale input at FDBK <= 0.95 is bit-identical to the pre-runaway engine", arguments: cases)
    func loudInputBitExact(_ c: Case) {
        let e = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100)
        e.updateParams(c.params)
        let out = driveDelayModulated(e, signal: Self.loudSignal(), offsets: { _ in [] })
        let fp = fingerprint(out)
        print("LOUD \(c.name) \(fp) peak \(out.map(abs).max() ?? 0)")
        #expect(fp == c.expected, "\(c.name): actual fingerprint \(fp)")
    }
}
