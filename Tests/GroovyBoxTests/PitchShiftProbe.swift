import Foundation
import Accelerate
@testable import GroovyBox

// Measurement probes for the PITCH delay contract (spec 2026-11-04,
// "Done when" 1): the first echo's pitch by interpolated FFT, and its
// amplitude ripple from per-cycle peaks.

/// Frequency of the strongest spectral peak of `x[range]` within
/// `[expectedHz / 2, expectedHz * 2]`: Hann window, zero-padded x4 to a
/// power of two, real FFT, Gaussian interpolation (a parabola through the
/// log magnitudes of the peak bin and its two neighbours).
func measuredPitchHz(_ x: [Float], range: Range<Int>, expectedHz: Float, sr: Float = 44100) -> Float {
    let n = range.count
    precondition(n > 16 && range.lowerBound >= 0 && range.upperBound <= x.count)
    var size = 1
    var log2n: vDSP_Length = 0
    while size < 4 * n { size <<= 1; log2n += 1 }
    var buf = [Float](repeating: 0, count: size)
    for i in 0..<n {
        let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))
        buf[i] = Float(w) * x[range.lowerBound + i]
    }
    let half = size / 2
    var re = [Float](repeating: 0, count: half)
    var im = [Float](repeating: 0, count: half)
    var mag = [Float](repeating: 0, count: half)
    guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return .nan }
    defer { vDSP_destroy_fftsetup(setup) }
    re.withUnsafeMutableBufferPointer { rp in
        im.withUnsafeMutableBufferPointer { ip in
            var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
            buf.withUnsafeBufferPointer { bp in
                bp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                    vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                }
            }
            vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&split, 1, &mag, 1, vDSP_Length(half))
        }
    }
    let binHz = sr / Float(size)
    let lo = max(1, Int((expectedHz / 2 / binHz).rounded(.down)))
    let hi = min(half - 2, Int((expectedHz * 2 / binHz).rounded(.up)))
    guard lo < hi else { return .nan }
    var k = lo
    for b in lo...hi where mag[b] > mag[k] { k = b }
    // Power magnitudes: log of power is 2x log of amplitude, the parabola's
    // vertex is the same.
    let a = log(Double(max(mag[k - 1], 1e-30)))
    let b = log(Double(max(mag[k], 1e-30)))
    let c = log(Double(max(mag[k + 1], 1e-30)))
    let den = a - 2 * b + c
    let p = den == 0 ? 0 : 0.5 * (a - c) / den
    return Float((Double(k) + p) * Double(binHz))
}

/// `hz` relative to `ref` in cents.
func cents(_ hz: Float, from ref: Float) -> Float {
    1200 * log2(hz / ref)
}

/// Peak-to-trough ripple of the per-cycle peaks of `x[range]` in dB:
/// consecutive windows of `ceil(periodSamples)` samples, the k-th starting
/// at `round(k * periodSamples)` from the range start, `max |x|` per window.
func rippleDb(_ x: [Float], range: Range<Int>, periodSamples: Float) -> Float {
    let width = Int(periodSamples.rounded(.up))
    var maxPeak: Float = 0
    var minPeak = Float.infinity
    var k = 0
    while true {
        let start = range.lowerBound + Int((Double(k) * Double(periodSamples)).rounded())
        let end = start + width
        if end > range.upperBound { break }
        var peak: Float = 0
        for i in start..<end { peak = max(peak, abs(x[i])) }
        maxPeak = max(maxPeak, peak)
        minPeak = min(minPeak, peak)
        k += 1
    }
    guard k > 0 else { return .nan }
    return 20 * log10(maxPeak / max(minPeak, 1e-30))
}

struct EchoProbe {
    let cents: Float
    let rippleDb: Float
}

/// The first echo of a 2 s, 0.5-amplitude sine through a PITCH delay
/// (FDBK 0, FILTER 20 kHz, MIX 1, 512-frame blocks): pitch error against
/// `sineHz * 2^(shift / 12)` and ripple, over `[0.5 s, 1.5 s)`.
func probeFirstEcho(_ make: () -> any DelayEffect, sineHz: Float, shift: Double, grainMs: Double,
                    timeMs: Double = 250, sr: Int = 44100) -> EchoProbe {
    let out = renderFirstEcho(make, sineHz: sineHz, shift: shift, grainMs: grainMs, timeMs: timeMs, sr: sr)
    let target = sineHz * Float(pow(2, shift / 12))
    let range = (sr / 2)..<(3 * sr / 2)
    let hz = measuredPitchHz(out, range: range, expectedHz: target, sr: Float(sr))
    return EchoProbe(cents: cents(hz, from: target),
                     rippleDb: rippleDb(out, range: range, periodSamples: Float(sr) / target))
}

/// The output `probeFirstEcho` analyses (left channel).
func renderFirstEcho(_ make: () -> any DelayEffect, sineHz: Float, shift: Double, grainMs: Double,
                     timeMs: Double = 250, sr: Int = 44100, amp: Float = 0.5) -> [Float] {
    let e = make()
    e.updateParams(["dl_time": timeMs, "dl_shift": shift, "dl_feedback": 0, "dl_grain": grainMs,
                    "dl_filter": 20000, "dl_mix": 1])
    let x = renderSine(freq: sineHz, amp: amp, seconds: 2, sr: Float(sr))
    return driveDelayModulated(e, signal: x, offsets: { _ in [] }, blockSize: 512, sampleRate: sr)
}
