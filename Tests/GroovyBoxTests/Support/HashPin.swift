import Testing
import Foundation
@testable import GroovyBox

/// Pins a deliberate hash re-record of FX to C++ item 4 (Task 2, review
/// M6): the case rendered with the debug-only `MasterLegacy.appleForTesting`
/// seam (the Apple routines before item 4: `vvtanhf` soft clip, vDSP NY
/// mix, libm stems tanh) against today's render. The seam must have
/// swapped something (the renders differ) and the difference must stay
/// below `bar`.
enum HashPin {
    /// `body` with the seam on: everything it creates (engine, chain,
    /// compressor, export pass) latches the Apple routines; every master
    /// chain it creates starts in `referenceMode` (the routines exist only
    /// in the Swift pass 4), so the export snapshots' chains do too.
    static func legacy<R>(_ body: () throws -> R) rethrows -> R {
        try MasterLegacy.$appleForTesting.withValue(true, operation: body)
    }

    /// `CleanupRenderIdentityTests.hash`: FNV-1a 64 over every buffer's
    /// left then right samples.
    static func hash(_ buffers: [StereoBuffer]) -> UInt64 {
        FMBitIdentityTests.fnv(buffers.flatMap { $0.left + $0.right })
    }

    /// Peak absolute difference over every buffer in dB (`-inf` when equal).
    static func peakDifferenceDB(_ a: [StereoBuffer], _ b: [StereoBuffer]) -> Double {
        var peak: Double = 0
        for (x, y) in zip(a, b) {
            for i in 0..<min(x.left.count, y.left.count) {
                peak = max(peak, abs(Double(x.left[i]) - Double(y.left[i])))
            }
            for i in 0..<min(x.right.count, y.right.count) {
                peak = max(peak, abs(Double(x.right[i]) - Double(y.right[i])))
            }
        }
        return peak == 0 ? -.infinity : 20 * log10(peak)
    }

    /// Prints `LEGACYMASTER <name>: <dB>`, expects the renders to differ
    /// (`> -inf`), to have the same shape, and the difference to be below
    /// `bar`; returns the figure. `oldHash`: the hash recorded before the
    /// swap (`CleanupRenderIdentityTests.hash` of `legacy`, or of the one
    /// buffer `oldHashes` names), so the seam is proven to be the old code,
    /// not merely near the new one. Pass one or the other for every
    /// buffer-hashed case.
    @discardableResult
    static func expectLegacyDifference(_ name: String, new: [StereoBuffer],
                                       oldHash: UInt64? = nil, oldHashes: [String: UInt64] = [:],
                                       legacy: [StereoBuffer],
                                       bar: Double = -130,
                                       sourceLocation: SourceLocation = #_sourceLocation) -> Double {
        if let oldHash {
            let h = hash(legacy)
            #expect(h == oldHash, "\(name): the legacy render hashes 0x\(String(h, radix: 16)), not the old hash",
                    sourceLocation: sourceLocation)
        }
        for (stem, old) in oldHashes {
            let h = legacy.first { $0.name == stem }.map { hash([$0]) }
            #expect(h == old, "\(name) \(stem): the legacy render is not the old one", sourceLocation: sourceLocation)
        }
        #expect(new.count == legacy.count
                && zip(new, legacy).allSatisfy { $0.left.count == $1.left.count && $0.right.count == $1.right.count },
                "\(name): the legacy render has another shape", sourceLocation: sourceLocation)
        let d = peakDifferenceDB(new, legacy)
        print("LEGACYMASTER \(name): \(d)")
        #expect(d > -.infinity, "\(name): the legacy seam changed nothing", sourceLocation: sourceLocation)
        #expect(d < bar, "\(name): legacy difference \(d) dB, bar \(bar) dB", sourceLocation: sourceLocation)
        return d
    }
}
