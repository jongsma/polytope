import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

/// Post-migration clean-up B, Task 3 review fix: Tape's wow line scales with
/// the sample rate. The wow excursion is `depth * stability * sr / (2 pi
/// rate)` samples, so it grows with the rate, while the nominal read offset
/// was fixed at 256 samples: at 96 kHz above WOW 0.0134 and at 192 kHz above
/// 0.0067 the read offset hit its floor of 1 and the pitch modulation
/// flat-topped. The nominal offset is now `round(256 * sr / 44100)` samples
/// (256 at 44.1 kHz, bit identical there) and the dry line follows it.
///
/// The read offset has no probe (a probe field would change the ABI before
/// the branch's one bump), so the test measures it through the sound: an
/// impulse every `spacing` frames through a fully wet Tape with no flutter and no
/// noise comes out `readOffset - 1` frames later (the `CircBuf` read
/// convention), so the wet delay over one wow period is the read offset.
@Suite("Tape wow line at every sample rate")
struct TapeWowRateTests {
    /// Frames between impulses: longer than the longest wet delay at `rate`
    /// (nominal + wow, under 0.01 s), and at most 1 / 43 of a wow period, so
    /// the sampled extremes miss the true ones by under 2 frames.
    static func spacing(_ rate: Int) -> Int { rate <= 48000 ? 1024 : (rate <= 96000 ? 2048 : 4096) }
    static let wowRates: [Double] = [1.0, 0.6, 0.4]
    static let stability: [Double] = [1.0, 0.7, 0.5]

    /// The nominal read offset in samples at `rate`.
    static func nominal(_ rate: Int) -> Int { (256 * rate + 22050) / 44100 }

    /// The wow excursion in samples (peak) at `rate`.
    static func wowAmp(rate: Int, speed: Int, wow: Double) -> Double {
        wow * stability[speed] * Double(rate) / (2 * Double.pi * wowRates[speed])
    }

    /// One impulse per `spacing(rate)`-frame block for `blocks` blocks; per block
    /// the frame of the output's peak, which is the delay of that impulse.
    static func impulseDelays(rate: Int, params: [String: Double], blocks: Int) -> (delays: [Int], peak: Float) {
        let spacing = spacing(rate)
        var type = Int32(GDSP_MASTER_TAPE)
        let u = gdsp_master_unit_create(&type, 1, Int32(rate))!
        defer { gdsp_master_unit_destroy(u) }
        var p = GDSPMasterParams(params)
        gdsp_master_unit_update(u, 0, &p)
        var l = [Float](repeating: 0, count: spacing)
        var r = [Float](repeating: 0, count: spacing)
        var delays: [Int] = []
        var peak: Float = 0
        for _ in 0..<blocks {
            for i in 0..<spacing { l[i] = 0; r[i] = 0 }
            l[0] = 0.5; r[0] = 0.5
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_master_unit_process(u, 0, lp.baseAddress, rp.baseAddress, Int32(spacing))
                }
            }
            var at = 0
            for i in 0..<spacing where abs(l[i]) > abs(l[at]) { at = i }
            peak = max(peak, abs(l[at]))
            delays.append(at)
        }
        return (delays, peak)
    }

    static func wet(wow: Double, speed: Int) -> [String: Double] {
        ["tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2, "tape_head_bump": 0,
         "tape_wow": wow, "tape_flutter": 0, "tape_noise": 0, "tape_mix": 1, "tape_speed": Double(speed)]
    }

    @Test("max WOW swings the read offset its full excursion, never reaching the clamp",
          arguments: [44100, 48000, 96000, 192000], [0, 1, 2])
    func maxWowNeverClamps(rate: Int, speed: Int) {
        // A little over one wow period.
        let period = Double(rate) / Self.wowRates[speed]
        let blocks = Int((1.15 * period / Double(Self.spacing(rate))).rounded(.up))
        let result = Self.impulseDelays(rate: rate, params: Self.wet(wow: 0.02, speed: speed), blocks: blocks)
        #expect(result.peak > 0.01, "the wet render is audible (peak \(result.peak))")
        let amp = Self.wowAmp(rate: rate, speed: speed, wow: 0.02)
        let centre = Double(Self.nominal(rate) - 1)
        let lo = Double(result.delays.min()!), hi = Double(result.delays.max()!)
        #expect(lo > 1, "the read offset reached its floor (wet delay \(lo) frames)")
        #expect(abs(lo - (centre - amp)) <= 4,
                "shortest wet delay \(lo), expected \(centre - amp) (nominal \(Self.nominal(rate)) - 1 - wow \(amp))")
        #expect(abs(hi - (centre + amp)) <= 4,
                "longest wet delay \(hi), expected \(centre + amp) (nominal \(Self.nominal(rate)) - 1 + wow \(amp))")
    }

    @Test("without wow the wet and the aligned dry sit at the nominal delay",
          arguments: [44100, 48000, 96000, 192000])
    func dryFollowsTheNominalDelay(rate: Int) {
        let want = Self.nominal(rate) - 1
        let wetOnly = Self.impulseDelays(rate: rate, params: Self.wet(wow: 0, speed: 1), blocks: 4)
        #expect(wetOnly.peak > 0.01)
        #expect(wetOnly.delays == [want, want, want, want], "wet delays \(wetOnly.delays), expected \(want)")
        var dry = Self.wet(wow: 0.02, speed: 2)
        dry["tape_mix"] = 0
        let dryOnly = Self.impulseDelays(rate: rate, params: dry, blocks: 4)
        #expect(dryOnly.peak == 0.5, "MIX 0 is the delayed dry")
        #expect(dryOnly.delays == [want, want, want, want], "dry delays \(dryOnly.delays), expected \(want)")
    }

    @Test("the nominal delay is 256 samples at 44.1 kHz")
    func nominalAt441() {
        #expect(Self.nominal(44100) == 256)
        #expect(Self.nominal(48000) == 279)
        #expect(Self.nominal(96000) == 557)
        #expect(Self.nominal(192000) == 1115)
    }
}
