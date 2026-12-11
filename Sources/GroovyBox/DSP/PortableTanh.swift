import Foundation

/// The portable tanh of the master soft clip (FX to C++ item 4, ruling 9):
/// cephes-style, written identically here and in C++ (`gdsp::portableTanh`,
/// `Sources/GroovyDSP/PortableTanh.h`), so the two agree bit for bit on any
/// platform (no libm, no Apple routine). It replaced vForce's `vvtanhf` in
/// pass 4 and libm `tanhf` in the stems soft clip (one soft clip for mix and
/// stems); measured about -138 dB against `vvtanhf`, within 1.5 ulp of true
/// tanh.
///
/// - `|x| < 0.625`: the odd polynomial `((((c4 z + c3) z + c2) z + c1) z + c0)
///   * z * a + a`, `z = a * a`;
/// - `0.625 <= |x| < 9`: `1 - 2 / (e + 1)`, `e = exp(2 |x|)`;
/// - `|x| >= 9`: 1;
/// - the sign of `x` restored by its sign bit (so `-0` stays `-0` and the
///   function is odd bit for bit); NaN returns the input.
///
/// Branch-free (every path computed, then selected), so the soft-clip loop
/// can vectorise; the exp argument is clamped to [0, 18] first (NaN to 0).
/// Every constant is a bit pattern, so no literal rounding can differ.
enum PortableTanh {
    /// cephes `expf` for `x` in [0, 18]: `n = floor(x log2e + 0.5)`,
    /// Cody-Waite `r = (x - n C1) - n C2`, the degree-5 polynomial, times
    /// `2^n` built from the exponent bits. Outside [0, 18] undefined.
    @inline(__always)
    static func exp(_ x: Float) -> Float {
        let log2e = Float(bitPattern: 0x3FB8_AA3B)
        let half = Float(bitPattern: 0x3F00_0000)
        let c1 = Float(bitPattern: 0x3F31_8000)   // 0.693359375
        let c2 = Float(bitPattern: 0xB95E_8083)   // -2.12194440e-4
        let p0 = Float(bitPattern: 0x3950_6967)
        let p1 = Float(bitPattern: 0x3AB7_43CE)
        let p2 = Float(bitPattern: 0x3C08_8908)
        let p3 = Float(bitPattern: 0x3D2A_A9C1)
        let p4 = Float(bitPattern: 0x3E2A_AAAA)
        let p5 = Float(bitPattern: 0x3F00_0000)
        let one = Float(bitPattern: 0x3F80_0000)
        // 2^23 + 127: adding it to the integer n (0...26) puts n + 127 in
        // the low mantissa bits, exactly.
        let magic = Float(bitPattern: 0x4B00_007F)

        let n = (x * log2e + half).rounded(.down)
        let r = (x - n * c1) - n * c2
        let z = r * r
        let p = (((((p0 * r + p1) * r + p2) * r + p3) * r + p4) * r + p5) * z + r + one
        let scale = Float(bitPattern: (n + magic).bitPattern &<< 23)
        return p * scale
    }

    /// The portable tanh (see the type).
    @inline(__always)
    static func tanh(_ x: Float) -> Float {
        let c4 = Float(bitPattern: 0xBBBA_F0EA)
        let c3 = Float(bitPattern: 0x3CA9_134E)
        let c2 = Float(bitPattern: 0xBD5C_1E2D)
        let c1 = Float(bitPattern: 0x3E08_8393)
        let c0 = Float(bitPattern: 0xBEAA_AA99)
        let small = Float(bitPattern: 0x3F20_0000)   // 0.625
        let limit = Float(bitPattern: 0x4110_0000)   // 9
        let one = Float(bitPattern: 0x3F80_0000)
        let two = Float(bitPattern: 0x4000_0000)

        let a = Float(bitPattern: x.bitPattern & 0x7FFF_FFFF)
        // Clamp before the exp: [0, 9], NaN to 0.
        var c = a < limit ? a : limit
        c = a == a ? c : 0
        let z = c * c
        let poly = ((((c4 * z + c3) * z + c2) * z + c1) * z + c0) * z * c + c
        let e = exp(two * c)
        let big = one - two / (e + one)
        var m = a < limit ? big : one
        m = a < small ? poly : m
        let signed = Float(bitPattern: m.bitPattern | (x.bitPattern & 0x8000_0000))
        return a == a ? signed : x
    }

    /// The master soft clip in place: `tanh(x) * Const.softClipCeiling`.
    @inline(__always)
    static func softClip(_ p: UnsafeMutablePointer<Float>, count: Int) {
        let ceiling = Const.softClipCeiling
        for i in 0..<count {
            p[i] = tanh(p[i]) * ceiling
        }
    }
}

#if DEBUG
/// Debug-only measuring seam (FX to C++ item 4, ruling 11): a
/// `BusCompressor`, `MasterBusChain` or export pass created while this
/// task-local is true runs the Apple routines the portable code replaced
/// (the NY mix's `vDSP_vsmul` + `vDSP_vsma`, the soft clip's `vvtanhf` +
/// `vDSP_vsmul`, the stems' libm `tanh`), so a test can render the same
/// case both ways (`HandoffIdentityTests.legacyMasterDifference`,
/// `PortableTanhTests.appleSwapMeasured`, `HashPin`). Latched at creation
/// on the creating task, never read per block. Not in release builds.
enum MasterLegacy {
    @TaskLocal static var appleForTesting = false
}
#endif
