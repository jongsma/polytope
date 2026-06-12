import Foundation
@testable import GroovyBox

// MARK: - Shared DSP probe helpers (reused by BusLimiterSafetyTests,
//         ValveHarmonicsTests, TransformerHarmonicsTests, etc.)

/// Generate a mono sine burst at `freq` Hz with linear amplitude `amp`,
/// `seconds` long at sample rate `sr`.
func renderSine(freq: Float, amp: Float = 1.0, seconds: Float, sr: Float = 44100) -> [Float] {
    let n = Int(sr * seconds)
    var buf = [Float](repeating: 0, count: n)
    let twoPiF = 2 * Float.pi * freq / sr
    for i in 0..<n {
        buf[i] = amp * sin(twoPiF * Float(i))
    }
    return buf
}

/// RMS of a signal in dBFS (relative to full scale 1.0).
func rmsDb(_ signal: [Float]) -> Float {
    guard !signal.isEmpty else { return -Float.infinity }
    var sumSq: Float = 0
    for v in signal { sumSq += v * v }
    let rms = (sumSq / Float(signal.count)).squareRoot()
    return 20 * log10(max(rms, 1e-12))
}

/// Goertzel amplitude of a single frequency bin in a signal.
///
/// Returns the normalised peak amplitude (0...1 for a full-scale sine).
/// `bin` is the *integer* DFT bin nearest the target harmonic; caller
/// computes it as `round(harmonic * Float(signal.count) / sr)`.
func harmonicAmplitude(signal: [Float], bin: Int, fundamental: Float, sr: Float) -> Float {
    let n = signal.count
    guard n > 0 && bin > 0 && bin < n / 2 else { return 0 }

    // Goertzel algorithm for a single bin.
    let omega = 2 * Float.pi * Float(bin) / Float(n)
    let coeff: Float = 2 * cos(omega)
    var s0: Float = 0
    var s1: Float = 0
    var s2: Float = 0
    for x in signal {
        s0 = x + coeff * s1 - s2
        s2 = s1
        s1 = s0
    }
    // Magnitude of the Goertzel output (not normalised to N yet).
    let realPart = s1 - s2 * cos(omega)
    let imagPart = s2 * sin(omega)
    let magnitude = (realPart * realPart + imagPart * imagPart).squareRoot()
    // Normalise to peak amplitude (factor of 2/N for a real-valued DFT bin).
    return magnitude * 2 / Float(n)
}
