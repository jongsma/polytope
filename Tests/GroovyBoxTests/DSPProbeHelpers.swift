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

// MARK: - Modulation probe helpers

/// FNV-1a over the bit patterns: equal fingerprints mean bit-identical output.
func fingerprint(_ samples: [Float]) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for s in samples {
        var b = s.bitPattern
        for _ in 0..<4 {
            h ^= UInt64(b & 0xff)
            h = h &* 0x100000001b3
            b >>= 8
        }
    }
    return h
}

/// Largest absolute difference between consecutive samples.
func maxSampleJump(_ x: [Float]) -> Float {
    var m: Float = 0
    for i in 1..<x.count { m = max(m, abs(x[i] - x[i - 1])) }
    return m
}

/// Drive a delay block by block, calling `applyModulation` before every
/// `process` with the offsets `offsets(blockIndex)` returns (one track).
func driveDelayModulated(_ engine: DelayEffect, signal: [Float],
                         offsets: (Int) -> [(ModTarget, Double)],
                         blockSize: Int = 512, sampleRate: Int = 44100) -> [Float] {
    let table = ModOffsetTable(trackCount: 1)
    var out = [Float](repeating: 0, count: signal.count)
    var pos = 0, block = 0
    while pos < signal.count {
        let end = min(pos + blockSize, signal.count)
        let n = end - pos
        table.zero()
        for (t, v) in offsets(block) { table.set(v, track: 0, target: t) }
        engine.applyModulation(table.modulation(track: 0))
        var l = Array(signal[pos..<end]); var r = l
        engine.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
        out.replaceSubrange(pos..<end, with: l)
        pos = end; block += 1
    }
    return out
}

/// Reverb twin of `driveDelayModulated`.
func driveReverbModulated(_ engine: ReverbEffect, signal: [Float],
                          offsets: (Int) -> [(ModTarget, Double)],
                          blockSize: Int = 512, sampleRate: Int = 44100,
                          afterBlock: ((Int) -> Void)? = nil) -> [Float] {
    let table = ModOffsetTable(trackCount: 1)
    var out = [Float](repeating: 0, count: signal.count)
    var pos = 0, block = 0
    while pos < signal.count {
        let end = min(pos + blockSize, signal.count)
        let n = end - pos
        table.zero()
        for (t, v) in offsets(block) { table.set(v, track: 0, target: t) }
        engine.applyModulation(table.modulation(track: 0))
        var l = Array(signal[pos..<end]); var r = l
        engine.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
        out.replaceSubrange(pos..<end, with: l)
        afterBlock?(block)
        pos = end; block += 1
    }
    return out
}

/// Deterministic impulse + low-level noise + sine probe, 2 s.
func goldenProbeSignal(sr: Int = 44100) -> [Float] {
    var rng = SplitMix64(seed: 0xC0FFEE)
    var x = renderSine(freq: 220, amp: 0.3, seconds: 2, sr: Float(sr))
    x[0] += 0.9
    for i in 0..<x.count {
        x[i] += Float(Double(rng.next() % 2001) / 1000.0 - 1.0) * 0.05
    }
    return x
}

/// Full-depth 4 Hz sine on one target, one value per 512-sample block.
func sineOffsets(_ target: ModTarget, depth: Double = 1, hz: Double = 4,
                 blockSize: Int = 512, sr: Double = 44100) -> (Int) -> [(ModTarget, Double)] {
    { block in [(target, depth * sin(2 * .pi * hz * Double(block * blockSize) / sr))] }
}

/// Level-independent click detector: the largest second difference
/// |x[n] - 2x[n-1] + x[n-2]| relative to the median second difference in
/// the surrounding +/-`halfWindow` samples (excluding n itself). A
/// discontinuity is an isolated curvature spike far above its neighbours;
/// loud but smooth ringing raises the neighbours with it, so the ratio
/// tracks waveform shape, not input level. `floor` keeps silence from
/// dividing by zero.
///
/// Calibration (Task 6, Waveguide FREQ sweep: type 5, 4 Hz full-depth
/// `dlFreq` sine offsets, 220 Hz input at amp 0.1, 1 s settle dropped):
///   shipped glide (0.5 samples/sample)       ratio   59
///   glide 16x too fast (maxStep 8)            ratio  381
///   no glide (read jumps to target)           ratio 1056
///   unmodulated waveguide                     ratio  1.5
/// so the failure ratio for that case is k = 150 (geometric mean of 59
/// and 381, about 2.5x margin each side). At amp 0.5 the loop's clamps
/// and drive add corners (shipped 805 vs 16x 1966), so run it at 0.1.
/// k is NOT universal: clean, click-free sweeps of other delays read
/// 2 (Pitch-Shift time), 45 (Euclidean time), 65 (BBD time) and
/// 110-144 (Per-Band base / spread) at amp 0.5. Recalibrate k per case
/// with the same mutation check (pass shipped, fail no-glide and 16x).
func maxCurvatureSpikeRatio(_ x: [Float], halfWindow: Int = 32, floor: Float = 1e-4) -> Float {
    guard x.count > 2 * halfWindow + 3 else { return 0 }
    var d2 = [Float](repeating: 0, count: x.count)
    for n in 2..<x.count { d2[n] = abs(x[n] - 2 * x[n - 1] + x[n - 2]) }
    var worst: Float = 0
    var window = [Float]()
    window.reserveCapacity(2 * halfWindow)
    for n in (2 + halfWindow)..<(x.count - halfWindow) {
        // Only candidates that could beat the current worst need a median.
        guard d2[n] > worst * floor else { continue }
        window.removeAll(keepingCapacity: true)
        for m in (n - halfWindow)...(n + halfWindow) where m != n { window.append(d2[m]) }
        window.sort()
        let median = max(window[window.count / 2], floor)
        worst = max(worst, d2[n] / median)
    }
    return worst
}

/// The largest second difference |x[n] - 2 x[n-1] + x[n-2]| of `x` (0 for
/// fewer than 3 samples). An absolute click metric: a snapped read jumps
/// the waveform and spikes it, a glide only bends the slope (knob length
/// glide, ruling 1; compare it against the same render without the change).
func maxSecondDifference(_ x: [Float]) -> Float {
    guard x.count >= 3 else { return 0 }
    var worst: Float = 0
    for n in 2..<x.count { worst = max(worst, abs(x[n] - 2 * x[n - 1] + x[n - 2])) }
    return worst
}
