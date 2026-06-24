import Foundation
@testable import GroovyBox

// MARK: - Shared DSP probe helpers (reused by BusLimiterSafetyTests,
//         ValveHarmonicsTests, TransformerHarmonicsTests, DelayStabilityTests, etc.)

// ---------------------------------------------------------------------------
// MARK: - Delay / Reverb engine drivers
//
// Five upcoming test suites reuse these helpers.  Keep the signatures generic:
// the caller passes a configured engine and a pre-built signal array; the
// helpers run it block-by-block and return the output channel(s).
// ---------------------------------------------------------------------------

/// Drive a `DelayEffect` with `signal` samples, `blockSize` at a time.
/// Returns the complete output left channel.
func driveDelayEngine(_ engine: DelayEffect,
                      signal: [Float],
                      blockSize: Int = 512,
                      sampleRate: Int = 44100) -> [Float] {
    var out = [Float](repeating: 0, count: signal.count)
    var pos = 0
    while pos < signal.count {
        let end = min(pos + blockSize, signal.count)
        let n = end - pos
        var blockL = Array(signal[pos..<end])
        var blockR = [Float](repeating: 0, count: n)
        engine.process(left: &blockL, right: &blockR, frameCount: n, sampleRate: sampleRate)
        out.replaceSubrange(pos..<end, with: blockL)
        pos = end
    }
    return out
}

/// Drive a `DelayEffect` with separate L/R signals, return `(outL, outR)`.
func driveDelayEngineStereo(_ engine: DelayEffect,
                             signalL: [Float],
                             signalR: [Float],
                             blockSize: Int = 512,
                             sampleRate: Int = 44100) -> ([Float], [Float]) {
    precondition(signalL.count == signalR.count)
    let n = signalL.count
    var outL = [Float](repeating: 0, count: n)
    var outR = [Float](repeating: 0, count: n)
    var pos = 0
    while pos < n {
        let end = min(pos + blockSize, n)
        let count = end - pos
        var blockL = Array(signalL[pos..<end])
        var blockR = Array(signalR[pos..<end])
        engine.process(left: &blockL, right: &blockR, frameCount: count, sampleRate: sampleRate)
        outL.replaceSubrange(pos..<end, with: blockL)
        outR.replaceSubrange(pos..<end, with: blockR)
        pos = end
    }
    return (outL, outR)
}

/// Drive a `ReverbEffect` with `signal` samples, `blockSize` at a time.
/// Returns the complete output left channel.
func driveReverbEngine(_ engine: ReverbEffect,
                       signal: [Float],
                       blockSize: Int = 512,
                       sampleRate: Int = 44100) -> [Float] {
    var out = [Float](repeating: 0, count: signal.count)
    var pos = 0
    while pos < signal.count {
        let end = min(pos + blockSize, signal.count)
        let n = end - pos
        var blockL = Array(signal[pos..<end])
        var blockR = [Float](repeating: 0, count: n)
        engine.process(left: &blockL, right: &blockR, frameCount: n, sampleRate: sampleRate)
        out.replaceSubrange(pos..<end, with: blockL)
        pos = end
    }
    return out
}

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

/// Worst NON-harmonic folded-image level (in dB) relative to the fundamental.
///
/// Used to measure aliasing from a memoryless nonlinearity: a high-frequency
/// sine driven into saturation generates harmonics at k*f; those above Nyquist
/// fold back to |k*f - n*sr|, landing at inharmonic frequencies. This helper
/// scans the spectrum on a coarse FFT, excludes bins that sit on (or within a
/// guard of) a true harmonic k*f that is genuinely below Nyquist, and returns
/// the loudest remaining (aliased) bin relative to the fundamental.
///
/// `harmonicGuardHz` is the half-width of the exclusion notch around each true
/// in-band harmonic and around DC; `lowHz`/`highHz` bound the search band.
func worstNonHarmonicFoldDb(_ signal: [Float], fundamental: Float, sr: Int,
                            windowSamples: Int = 22050,
                            lowHz: Float = 1000, highHz: Float = 21000,
                            harmonicGuardHz: Float = 150) -> Float {
    let window = Array(signal.suffix(windowSamples))
    let n = window.count
    let srF = Float(sr)
    let nyquist = srF / 2

    // True harmonic frequencies that remain below Nyquist (these are legit
    // in-band content, not aliasing -- exclude them and a guard around them).
    var harmonicFreqs: [Float] = []
    var k = 1
    while Float(k) * fundamental < nyquist {
        harmonicFreqs.append(Float(k) * fundamental)
        k += 1
    }

    let fundBin = Int((fundamental * Float(n) / srF).rounded())
    let fundAmp = harmonicAmplitude(signal: window, bin: fundBin,
                                    fundamental: fundamental, sr: srF)

    let binHz = srF / Float(n)
    let loBin = max(1, Int((lowHz / binHz).rounded()))
    let hiBin = min(n / 2 - 1, Int((highHz / binHz).rounded()))

    var worst: Float = 0
    for b in loBin...hiBin {
        let f = Float(b) * binHz
        // Skip bins within the guard of any true in-band harmonic.
        var isHarmonic = false
        for hf in harmonicFreqs where abs(f - hf) <= harmonicGuardHz {
            isHarmonic = true
            break
        }
        if isHarmonic { continue }
        let a = harmonicAmplitude(signal: window, bin: b,
                                  fundamental: fundamental, sr: srF)
        worst = max(worst, a)
    }
    return 20 * log10(max(worst, 1e-12) / max(fundAmp, 1e-12))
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
