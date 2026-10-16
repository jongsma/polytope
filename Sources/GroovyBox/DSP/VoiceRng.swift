/// Seedable noise source that mirrors GroovyDSP's `gdsp::Rng` bit for bit:
/// SplitMix64 seeded through its finaliser, and the same [-1, 1] mapping.
/// A Swift engine render and its streamed C++ port therefore draw
/// identical noise for the same seed and stream (spec "Seeded Swift engines").
struct VoiceRng {
    private var state: UInt64
    private static let golden: UInt64 = 0x9E3779B97F4A7C15

    init(seed: UInt64) { state = Self.mix(seed &+ Self.golden) }

    /// Independent stream `k` of a voice seed (`gdsp::streamRng`).
    static func stream(_ seed: UInt32, _ k: Int) -> VoiceRng {
        VoiceRng(seed: UInt64(seed) ^ (UInt64(k) &* golden))
    }

    private static func mix(_ z0: UInt64) -> UInt64 {
        var z = z0
        z = (z ^ (z &>> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z &>> 27)) &* 0x94D049BB133111EB
        return z ^ (z &>> 31)
    }

    mutating func next() -> UInt64 {
        state &+= Self.golden
        return Self.mix(state)
    }

    /// Uniform in [-1, 1], the C++ `Rng::bipolar` mapping.
    mutating func bipolar() -> Float {
        Float(Double(next() &>> 40) * (1.0 / Double(UInt64(1) << 24))) * 2 - 1
    }

    /// Uniform in [0, 1), the C++ `Rng::unit` mapping (B5 ruling 4).
    mutating func unit() -> Float {
        Float(Double(next() &>> 40) * (1.0 / Double(UInt64(1) << 24)))
    }
}
