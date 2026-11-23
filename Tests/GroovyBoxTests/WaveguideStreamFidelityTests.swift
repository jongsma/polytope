import Testing
import Foundation
import Accelerate
@testable import GroovyBox
import GroovyDSP

@Suite("Waveguide stream fidelity")
struct WaveguideStreamFidelityTests {

    static let keys = ["wg_tune", "wg_excite_time", "wg_brightness", "wg_damping",
                       "wg_scatter", "wg_nonlin", "wg_detune", "wg_position",
                       "wg_body", "wg_drive", "wg_hp", "wg_mix"]

    static func params(_ p: [String: Double]) -> GDSPParams {
        var out = GDSPParams()
        withUnsafeMutableBytes(of: &out.cont) { raw in
            let f = raw.bindMemory(to: Float.self)
            for (i, k) in keys.enumerated() { f[i] = Float(p[k] ?? 0) }
        }
        out.disc.0 = Int32(p["wg_excite"] ?? 0)
        return out
    }

    /// Streamed hit at `hz`, calibrated like the live path.
    static func streamed(_ p: [String: Double], hz: Float, frames: Int = 44100, seed: UInt32 = 7) -> [Float] {
        var gp = params(p)
        let gain = gdsp_calibrate(Int32(GDSP_ENGINE_WAVEGUIDE), &gp, hz, 44100)
        var out = [Float](repeating: 0, count: frames)
        out.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(Int32(GDSP_ENGINE_WAVEGUIDE), &gp, hz, gain, seed, 44100,
                                b.baseAddress!, Int32(frames))
        }
        return out
    }

    static func reference(_ p: [String: Double], hz: Double, frames: Int = 44100,
                          seed: UInt32 = SeededRenderTests.testSeed) -> [Float] {
        var q = p
        q["note_hz"] = hz
        return WaveguideEngine().render(sampleCount: frames, sampleRate: 44100, params: q, seed: seed)
    }

    static func peak(_ x: [Float]) -> Float { x.map { abs($0) }.max() ?? 0 }

    static func relRMSdB(_ a: [Float], _ b: [Float]) -> Float {
        var e: Float = 0, r: Float = 0
        for i in 0..<min(a.count, b.count) { let d = a[i] - b[i]; e += d * d; r += a[i] * a[i] }
        return 10 * log10(max(e, 1e-30) / max(r, 1e-30))
    }

    static func envelopeDiffDB(_ a: [Float], _ b: [Float]) -> Float {
        let w = 441
        var total: Float = 0; var n: Float = 0
        var i = 0
        while i + w <= min(a.count, b.count) {
            var ea: Float = 0, eb: Float = 0
            for j in i..<(i + w) { ea += a[j] * a[j]; eb += b[j] * b[j] }
            if ea > 1e-8 || eb > 1e-8 {
                total += abs(10 * log10(max(ea, 1e-12) / max(eb, 1e-12))); n += 1
            }
            i += w
        }
        return n > 0 ? total / n : 0
    }

    static let base = WaveguideEngine().defaultParams

    @Test("slot table matches the Swift engine (keys, ranges, curves)")
    func slotTable() {
        let e = Int32(GDSP_ENGINE_WAVEGUIDE)
        #expect(gdsp_slot_count(e) == 12)
        for (i, k) in Self.keys.enumerated() {
            #expect(String(cString: gdsp_slot_key(e, Int32(i))) == k)
            let r = WaveguideEngine().paramRanges[k]!
            #expect(Double(gdsp_slot_lower(e, Int32(i))) == Double(Float(r.lowerBound)))
            #expect(Double(gdsp_slot_upper(e, Int32(i))) == Double(Float(r.upperBound)))
            #expect(Double(gdsp_slot_curve(e, Int32(i))) == ParamCurve.knobCurve(for: k))
        }
        #expect(gdsp_engine_is_tonal(e) == 1)
    }

    @Test("sine-burst exciter matches the cached render", arguments: [
        (220.0, 0.0, 1.5), (65.0, 0.6, 4.0), (440.0, 0.2, 8.0),
    ])
    func sineBurstMatches(hz: Double, nonlin: Double, drive: Double) {
        var p = Self.base
        p["wg_excite"] = 3; p["wg_nonlin"] = nonlin; p["wg_drive"] = drive
        let ref = Self.reference(p, hz: hz)
        let got = Self.streamed(p, hz: Float(hz))
        #expect(Self.relRMSdB(ref, got) <= -60, "rms err \(Self.relRMSdB(ref, got)) dB")
        #expect(abs(20 * log10(Self.peak(got) / Self.peak(ref))) <= 0.1)
    }

    /// Mean over `n` renders of the 10 ms windowed energy.
    static func meanEnergyEnvelope(_ n: Int, _ render: (Int) -> [Float]) -> [Float] {
        let w = 441
        var acc = [Float](repeating: 0, count: 44100 / w)
        for r in 0..<n {
            let x = render(r)
            for k in 0..<acc.count {
                var e: Float = 0
                for j in (k * w)..<((k + 1) * w) { e += x[j] * x[j] }
                acc[k] += e / Float(n)
            }
        }
        return acc
    }

    /// C++ hit normalised to its own pre-saturation peak, as Swift normalises
    /// every render: gain = 1 / peak calibrated with the same seed.
    static func streamedNormalised(_ p: [String: Double], hz: Float, seed: UInt32) -> [Float] {
        var gp = params(p)
        let gain = gdsp_calibrate_seeded(Int32(GDSP_ENGINE_WAVEGUIDE), &gp, hz, 44100, seed)
        var out = [Float](repeating: 0, count: 44100)
        out.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(Int32(GDSP_ENGINE_WAVEGUIDE), &gp, hz, gain, seed, 44100,
                                b.baseAddress!, 44100)
        }
        return out
    }

    /// The Swift reference's noise streams do not mirror the C++ voice's, so
    /// two renders differ by up to ~5 dB on a 10 ms envelope. Compare
    /// ensemble-mean energy envelopes: 64 seeded Swift renders against 64 C++
    /// renders, each side over its own distinct seeds, each C++ render
    /// normalised to its own peak.
    @Test("noise exciters match ensemble envelope and peak", arguments: [0, 1, 2])
    func noiseExcitersMatch(excite: Int) {
        var p = Self.base
        p["wg_excite"] = Double(excite)
        let n = 64
        let refEnv = Self.meanEnergyEnvelope(n) { Self.reference(p, hz: 110, seed: SeededRenderTests.testSeed &+ UInt32($0)) }
        let gotEnv = Self.meanEnergyEnvelope(n) { Self.streamedNormalised(p, hz: 110, seed: UInt32($0 * 7919 + 100)) }
        var total: Float = 0, count: Float = 0
        let floor = (refEnv.max() ?? 0) * 1e-6   // -60 dB below the loudest window
        for (a, b) in zip(refEnv, gotEnv) where a > floor || b > floor {
            total += abs(10 * log10(max(a, 1e-12) / max(b, 1e-12))); count += 1
        }
        let envDB = total / max(count, 1)
        let ref = Self.reference(p, hz: 110)
        // Per-seed normalised render: peak pinned for any seed.
        let normPeakDB = abs(20 * log10(Self.peak(Self.streamedNormalised(p, hz: 110, seed: 12345)) / Self.peak(ref)))
        // Shipped path: calibration seed (StreamedEngines.calibrationSeed) through gdsp_calibrate.
        let shippedPeakDB = abs(20 * log10(Self.peak(Self.streamed(p, hz: 110, seed: StreamedEngines.calibrationSeed)) / Self.peak(ref)))
        // Typical 0.05-0.6 dB; the Swift ensemble has a tail past 1 dB
        // in late low-energy windows. A real decay or level bug is several dB.
        #expect(envDB <= 1.5, "ensemble env \(envDB)")
        #expect(normPeakDB <= 0.1, "normalised peak \(normPeakDB)")
        #expect(shippedPeakDB <= 0.1, "shipped-path peak \(shippedPeakDB)")
    }

    @Test("adjacent seeds give uncorrelated noise exciters", arguments: [0, 2])
    func adjacentSeedsUncorrelated(excite: Int) {
        var p = Self.base
        p["wg_excite"] = Double(excite)
        p["wg_mix"] = 0   // output is the dry exciter
        p["wg_hp"] = 10
        p["wg_excite_time"] = 0.1   // longest exciter: most degrees of freedom
        for s in [UInt32(1), StreamedEngines.calibrationSeed, 1000] {
            let a = Self.streamed(p, hz: 110, frames: 4400, seed: s)
            let b = Self.streamed(p, hz: 110, frames: 4400, seed: s + 1)
            var ea: Float = 0, eb: Float = 0
            for i in 0..<4000 { ea += a[i] * a[i]; eb += b[i] * b[i] }
            for lag in -8...8 {
                var c: Float = 0
                for i in 8..<3992 { c += a[i] * b[i + lag] }
                let r = c / sqrt(ea * eb)
                #expect(abs(r) < 0.2, "seed \(s) lag \(lag) r \(r)")
            }
        }
    }

    @Test("out-of-range exciter type clamps to sine burst")
    func exciteClamps() {
        var p = Self.base
        p["wg_excite"] = 3
        let sine = Self.streamed(p, hz: 220)
        p["wg_excite"] = 7
        #expect(Self.streamed(p, hz: 220) == sine)
        p["wg_excite"] = -2
        var noise = Self.base; noise["wg_excite"] = 0
        #expect(Self.streamed(p, hz: 220) == Self.streamed(noise, hz: 220))
    }

    @Test("same seed renders identically; different seeds differ for noise")
    func seeded() {
        let a = Self.streamed(Self.base, hz: 110, seed: 1)
        let b = Self.streamed(Self.base, hz: 110, seed: 1)
        let c = Self.streamed(Self.base, hz: 110, seed: 2)
        #expect(a == b)
        #expect(a != c)
    }
}
