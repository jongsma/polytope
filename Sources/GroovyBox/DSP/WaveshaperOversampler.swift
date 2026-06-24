import Foundation

/// 2x oversampler for a per-sample MEMORYLESS nonlinearity (a waveshaper).
///
/// Wraps a scalar `f: Float -> Float` so that, at every base-rate input
/// sample, the nonlinearity runs twice at 2x the sample rate, with band-limited
/// up/downsampling on either side. This pushes the alias products a hard
/// nonlinearity generates above Nyquist far enough up that the decimation
/// lowpass removes them instead of folding them back into the audible band.
///
/// This 2x primitive is the building block; the master-bus engines use
/// `WaveshaperOversampler4x` (two cascaded 2x stages) because a near-Nyquist
/// test tone (12 kHz) drives harmonics that fall ABOVE the 2x clean band, so
/// 2x alone barely improves the worst fold (measured: a steep tanh curve at
/// 12 kHz went -10.8 dB no-OS -> -23.4 dB at 2x -> -42.3 dB at 4x).
///
/// **Where it is used:** the master-bus Valve triode curve + headroom tanh
/// (`WaveshaperOversampler4x`). ONLY the memoryless span is wrapped -- the
/// stateful linear stages (input/output HP, sag detector, even-trim) stay at
/// base rate, so their IIR coefficients and inter-sample state are unchanged
/// and the in-band harmonic profile is identical. The oversampler only removes
/// folded (inharmonic) alias content. (The Transformer flux model is NOT
/// oversampled -- see TransformerSaturation: its integrate->saturate->
/// differentiate loop cannot tolerate the oversampler's group delay inside the
/// feedback path without shifting the in-band profile.)
///
/// **Filter design:** a 43-tap linear-phase halfband FIR (windowed sinc at
/// cutoff sr/4 of the 2x stream = base Nyquist 22.05 kHz, Blackman window,
/// even-offset taps zero by halfband symmetry, center tap 0.5). Used for BOTH
/// the interpolation (upsample) and decimation (downsample) lowpass. The
/// length-43 transition keeps the passband flat to ~20 kHz (ripple < 0.05 dB,
/// measured) so it does NOT tilt the in-band harmonic balance the pins measure
/// -- a shorter (11-tap) halfband rolled off -0.5 dB by 10 kHz and -3 dB by
/// 15 kHz, which would have moved the level pins. Stopband ~ -74 dB (Blackman),
/// enough to suppress the inserted-zero image so identity is clean (H2/H3 <
/// -80 dB, identityAddsNoDistortion). The implementation runs the full
/// convolution on both 2x phases (the halfband's zero taps could be skipped for
/// ~2x speed, but the master bus runs ONCE per buffer, not per track, so the
/// straightforward form is kept for clarity).
///
/// **State (per instance):** two FIR delay lines (up + down), preallocated at
/// init -- the process path allocates nothing. One oversampler instance per
/// channel per engine.
struct WaveshaperOversampler2x {
    // 43-tap halfband. Symmetric, linear phase; the even offsets from center
    // are zero (halfband rule), the center tap is 0.5. Computed once as a
    // static so both up/down filters share the table.
    static let taps: [Float] = makeHalfband(length: 43)

    private static func makeHalfband(length len: Int) -> [Float] {
        // Windowed-sinc halfband. Ideal lowpass at fc = 0.25 (of the 2x rate):
        // h[n] = 0.5 * sinc(0.5*(n-c)). The halfband property makes sinc(0.5*m)
        // zero for even nonzero m, giving the alternating-zero structure (so
        // half the multiplies vanish). Blackman window for a ~-74 dB stopband,
        // then normalize unity DC gain so the up/down pair is level-neutral.
        let c = Float(len - 1) / 2
        var h = [Float](repeating: 0, count: len)
        for n in 0..<len {
            let m = Float(n) - c
            let sinc: Float = m == 0 ? 1 : sinf(0.5 * Float.pi * m) / (0.5 * Float.pi * m)
            let ideal = 0.5 * sinc
            // Blackman window across the length.
            let a = 2 * Float.pi * Float(n) / Float(len - 1)
            let w = 0.42 - 0.5 * cosf(a) + 0.08 * cosf(2 * a)
            h[n] = ideal * w
        }
        let sum = h.reduce(0, +)
        for n in 0..<len { h[n] /= sum }
        return h
    }

    private static let len = 43
    private static let center = (43 - 1) / 2   // 21 = group delay at 2x rate

    // 2x-stream ring buffers (length >= filter length). `upStream` holds the
    // zero-stuffed-then-interpolated input at 2x; `downStream` holds the
    // post-nonlinearity 2x samples awaiting decimation. Preallocated; the
    // process path allocates nothing.
    private static let cap = 64
    private var upStream = [Float](repeating: 0, count: WaveshaperOversampler2x.cap)
    private var downStream = [Float](repeating: 0, count: WaveshaperOversampler2x.cap)
    private var upPos = 0     // newest index in upStream (2x clock)
    private var downPos = 0   // newest index in downStream (2x clock)

    /// Process one base-rate sample through `f` at 2x and return one base-rate
    /// sample. `f` is the memoryless nonlinearity, called twice (the two 2x
    /// samples). The up/down round trip is linear-phase and unity-gain; for an
    /// identity `f` it is a pure delay, so it cannot color the in-band signal.
    ///
    /// Structure (unambiguous, verified by the identity tests):
    ///   1. Zero-stuff: write x then 0 into the 2x stream.
    ///   2. Interpolate: the ORIGINAL sample passes through unchanged (the
    ///      halfband center tap is the only tap touching it); only the inserted
    ///      zero is replaced by the halfband convolution * 2. This preserves the
    ///      on-grid samples exactly -- the property a correct interpolator must
    ///      have.
    ///   3. Apply f to both 2x samples.
    ///   4. Decimate: run the halfband over the 2x output stream and keep the
    ///      sample aligned to the original grid.
    @inline(__always)
    mutating func process(_ x: Float, _ f: (Float) -> Float) -> Float {
        let taps = Self.taps
        let cap = Self.cap

        // ---- Upsample: zero-stuff (x then 0) and filter BOTH 2x phases. ----
        // At the on-grid phase the halfband's only tap touching a nonzero
        // sample is the center tap (the odd-offset taps land on inserted
        // zeros), so convolve*2 returns the input delayed by the group delay --
        // it does NOT corrupt the on-grid sample, and crucially it delays it by
        // the SAME group delay as the inserted phase, keeping the two phases
        // time-aligned (the bug in an undelayed passthrough was a comb from the
        // misaligned phases).
        upPos = (upPos + 1) % cap
        upStream[upPos] = x
        let up0 = Self.convolve(upStream, taps, upPos) * 2
        upPos = (upPos + 1) % cap
        upStream[upPos] = 0
        let up1 = Self.convolve(upStream, taps, upPos) * 2

        // ---- Nonlinearity at 2x. ----
        let y0 = f(up0)
        let y1 = f(up1)

        // ---- Downsample. Write both phases, decimate keeping the on-grid (y0)
        // phase: the convolution centered so its center tap lands on a y0. ----
        downPos = (downPos + 1) % cap
        downStream[downPos] = y0
        downPos = (downPos + 1) % cap
        downStream[downPos] = y1
        // Decimate with the convolution's newest tap on the just-written y1.
        // `center` (21) is odd, so the center tap lands at downPos-center -- the
        // opposite parity, a y0 -- so the dominant 0.5 weight multiplies an
        // on-grid sample and the round trip is a clean delay (verified flat to
        // 15 kHz by identityIsUnityGain).
        return Self.convolve(downStream, taps, downPos)
    }

    /// Circular-buffer FIR convolution against `taps`, newest sample at `pos`,
    /// walking newest-to-oldest. Split into two contiguous runs so the hot loop
    /// has NO per-tap modulo (the ring wrap happens at most once).
    @inline(__always)
    private static func convolve(_ line: [Float], _ taps: [Float], _ pos: Int) -> Float {
        let cap = line.count
        let n = taps.count   // n <= cap, so the walk wraps at most once
        var acc: Float = 0
        // First run: indices pos, pos-1, ..., down to 0.
        let firstRun = min(n, pos + 1)
        var idx = pos
        var k = 0
        while k < firstRun {
            acc += line[idx] * taps[k]
            idx -= 1
            k += 1
        }
        // Second run (if the walk wrapped past 0): continue from cap-1.
        idx = cap - 1
        while k < n {
            acc += line[idx] * taps[k]
            idx -= 1
            k += 1
        }
        return acc
    }

    mutating func reset() {
        for i in 0..<upStream.count { upStream[i] = 0 }
        for i in 0..<downStream.count { downStream[i] = 0 }
        upPos = 0
        downPos = 0
    }
}

/// 4x oversampler for a per-sample memoryless nonlinearity, built as TWO
/// cascaded `WaveshaperOversampler2x` stages: the outer stage produces two 2x
/// sub-samples per base sample, and for each it invokes the inner stage, which
/// oversamples a further 2x -- so `f` runs at 4x the base rate. The inner
/// stage's state is continuous across the outer phases (it sees the 2x stream
/// in order), so the cascade is exact.
///
/// **Why 4x:** a near-Nyquist test tone (12 kHz at 44.1k) makes the curve
/// generate harmonics (H2 24 kHz, H3 36 kHz, ...) that lie ABOVE the 2x clean
/// band (2x Nyquist = 44.1 kHz, decimation cutoff 22.05 kHz), so 2x can only
/// partially reject them. At 4x (176.4 kHz) H2-H7 all fall below the 4x Nyquist
/// and inside the cascade's combined stopband, so the decimators remove them
/// before they fold. Measured on a steep tanh curve at 12 kHz: -10.8 dB no-OS,
/// -23.4 dB at 2x, -42.3 dB at 4x.
///
/// **Filter / state:** inherits the 43-tap halfband and preallocated state of
/// the two 2x stages; the process path allocates nothing.
struct WaveshaperOversampler4x {
    private var outer = WaveshaperOversampler2x()
    private var inner = WaveshaperOversampler2x()

    /// Base-rate group delay of the up/down round trip, in whole base samples.
    ///
    /// Each 2x halfband stage contributes `center` (21) taps of group delay on
    /// BOTH the interpolation and the decimation convolution = 42 taps at its
    /// own 2x clock. For the OUTER stage that 2x clock is 2x base, so 42 / 2 =
    /// 21 base samples. The INNER stage runs at the outer's 2x stream (= 4x
    /// base), so its 42-tap round trip is 42 / 4 = 10.5 base samples. Total
    /// 21 + 10.5 = 31.5, which an impulse through an identity nonlinearity peaks
    /// at base sample 31 (energy centroid 30.8) -- so the nearest-integer
    /// base-rate delay is 31. The sub-sample 0.5 residual is a fractional delay
    /// far above the audio band and is ignored (a 0.5-sample allpass error is
    /// < 0.01 dB / < 2 deg below 1 kHz). Consumers that blend an undelayed
    /// base-rate signal against this stage's output must delay that signal by
    /// exactly `groupDelaySamples` to stay comb-free.
    static let groupDelaySamples: Int = 31

    /// Process one base-rate sample through `f` at 4x and return one base-rate
    /// sample. `f` is called four times per base sample.
    @inline(__always)
    mutating func process(_ x: Float, _ f: (Float) -> Float) -> Float {
        // Both closures are non-escaping, so the inner stage can be mutated in
        // place inside the outer stage's closure without copying its CoW
        // buffers (no allocation on the render path).
        return outer.process(x) { y in
            self.inner.process(y) { f($0) }
        }
    }

    mutating func reset() {
        outer.reset()
        inner.reset()
    }
}
