import Foundation

/// Seeded per-track parameter offsets for multi-stem timbre drift.
///
/// Phase / Polyrhythm tracks play stem A with the track's own params and
/// stem B with a drifted copy. Each continuous ranged param is offset by
/// `u * drift * maxRangeFraction * rangeWidth`, with `u` uniform in
/// [-1, 1] drawn from a SplitMix64 seeded by the track seed XOR the
/// param name's hash. The `u` values do not depend on `drift`, so turning
/// the knob up pushes the same timbre further instead of re-rolling it,
/// and each key's `u` is independent of which other params exist.
enum TimbreDrift {
    /// Offset at drift 1.0, as a fraction of each param's range width.
    static let maxRangeFraction = 0.25

    static func driftedParams(
        _ params: [String: Double],
        ranges: [String: ClosedRange<Double>],
        discrete: Set<String>,
        drift: Float,
        seed: UInt64
    ) -> [String: Double] {
        guard drift > 0 else { return params }
        let amount = Double(min(drift, 1)) * maxRangeFraction
        var out = params
        for (key, range) in ranges {
            guard key != "note_hz", !key.hasSuffix("_tune"), !discrete.contains(key),
                  let value = params[key] else { continue }
            // One generator per key: adding a param to an engine never
            // shifts the draws (and so the timbre) of the others.
            var rng = SplitMix64(seed: seed ^ fnv1a(key))
            let u = Double.random(in: -1...1, using: &rng)
            let offset = u * amount * (range.upperBound - range.lowerBound)
            out[key] = min(max(value + offset, range.lowerBound), range.upperBound)
        }
        return out
    }

    /// Stable FNV-1a 64-bit hash of the track name. `hashValue` is
    /// randomized per process, so it cannot be used for a persistent seed.
    static func seed(for trackName: String) -> UInt64 {
        fnv1a(trackName)
    }

    private static func fnv1a(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }
}
