/// Seedable PRNG. Conforms to Swift's
/// `RandomNumberGenerator` protocol so it drops directly into
/// `Float.random(in:using:)`. Single 64-bit state, deterministic from
/// a `UInt64` seed.
///
/// SplitMix64 is the standard textbook seedable PRNG: fast, simple,
/// high-quality enough for noise-driven unit tests. Not cryptographic.
/// Production uses it for the LFO sample-and-hold draws (`LFO.tick`,
/// seeded per play) and for `TimbreDrift`'s deterministic per-track param
/// offsets. Engine noise uses `VoiceRng`, which mirrors the C++ streams.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { self.state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z &>> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z &>> 27)) &* 0x94D049BB133111EB
        return z ^ (z &>> 31)
    }
}
