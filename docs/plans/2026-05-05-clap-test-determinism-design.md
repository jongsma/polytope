# Clap Test Determinism -- Design

**Date:** 2026-05-05
**Target version:** v0.7 (test infrastructure)

## Goal

Eliminate the `ClapEngineTests "Higher body_level lifts body region
energy"` flake. Current measured flake rate is ~30% over 10 runs; the
prior fix (`a28ce84`, 2026-04-30) replaced an even flakier "more layers
-> more energy" test with this newer "body_level >=2x energy" test and
recorded it as "stable across 10 consecutive runs," but that streak
turned out to be lucky. No engine code has changed since that commit
(only limiter work in between), so this is a test-design issue, not a
regression.

The fix seeds the RNG that drives `whiteNoise` / `pinkNoise` in
`LayeredTransient.render`, so the body_level test runs with bit-exact
reproducible noise. Production audio path stays untouched at default --
the seam is test-only.

## Non-goals

- **C-wide RNG infrastructure across every engine.** Only
  `LayeredTransient` gets the test entry. Other engines using
  `whiteNoise` / `pinkNoise` (`PitchSweepDrum`, `LayeredTransient`'s
  cousins, etc.) are untouched. If a future test goes flaky we migrate
  it then; the C-wide pattern stays in our back pocket.
- **Eliminate `Float.random` from the audio path.** Production code
  continues to use `SystemRandomNumberGenerator` via the new thin
  wrapper. Determinism is opt-in via the `renderForTesting` entry
  point.
- **Re-validate other engine tests.** If `PitchSweepDrumTests` or
  similar are currently passing, we don't pre-emptively change them.

## Architecture

### `SplitMix64` PRNG

New file `Sources/GroovyBox/DSP/SplitMix64.swift` (~15 LOC). A small
deterministic generator conforming to Swift's
`RandomNumberGenerator` protocol. SplitMix64 is the standard textbook
seedable PRNG for test fixtures: single `UInt64` of state, fast,
high-quality enough for noise generation in a unit test, and trivial
to reason about.

```swift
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
```

### Seeded overloads in `DSPNoise.swift`

Add generic `<G: RandomNumberGenerator>` variants alongside the existing
array-returning + inout signatures. Existing call sites stay
byte-identical -- they continue to use the implicit
`SystemRandomNumberGenerator` via `Float.random(in:)`.

```swift
func whiteNoise<G: RandomNumberGenerator>(
    into output: inout [Float], count: Int, using rng: inout G
) {
    for i in 0..<count {
        output[i] = Float.random(in: -1...1, using: &rng)
    }
}

func whiteNoise<G: RandomNumberGenerator>(
    sampleCount: Int, using rng: inout G
) -> [Float] {
    var output = [Float](repeating: 0, count: sampleCount)
    whiteNoise(into: &output, count: sampleCount, using: &rng)
    return output
}

func pinkNoise<G: RandomNumberGenerator>(
    into output: inout [Float], count: Int, using rng: inout G
) {
    var b0: Float = 0, b1: Float = 0, b2: Float = 0
    var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
    for i in 0..<count {
        let white = Float.random(in: -1...1, using: &rng)
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        output[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
    }
    normalize(&output)
}
```

The non-seeded variants stay untouched. They're effectively
"`using: SystemRandomNumberGenerator()`" implicitly through bare
`Float.random(in:)`.

### `LayeredTransient` refactor

Move the current `render(sampleCount:sampleRate:params:)` body into a
generic `renderInternal<G: RandomNumberGenerator>(..., using rng: inout G)`.
The existing public `render` becomes a thin wrapper that constructs a
`SystemRandomNumberGenerator` and delegates. Add a new
`renderForTesting(seed:)` test entry that constructs a `SplitMix64(seed:)`
and delegates.

```swift
func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
    var rng = SystemRandomNumberGenerator()
    return renderInternal(sampleCount: sampleCount, sampleRate: sampleRate,
                          params: params, using: &rng)
}

func renderForTesting(sampleCount: Int, sampleRate: Int,
                      params: [String: Double], seed: UInt64) -> [Float] {
    var rng = SplitMix64(seed: seed)
    return renderInternal(sampleCount: sampleCount, sampleRate: sampleRate,
                          params: params, using: &rng)
}

private func renderInternal<G: RandomNumberGenerator>(
    sampleCount: Int, sampleRate: Int, params: [String: Double],
    using rng: inout G
) -> [Float] {
    // ... existing render body, but every whiteNoise(...) /
    //     pinkNoise(...) call passes `using: &rng` ...
}
```

There are roughly six noise call sites in `LayeredTransient.render`:

- `whiteNoise(sampleCount: smackN)` -- the smack burst
- `pinkNoise(into: &pinkBuf, count: layerN)` -- per-body-layer pink
- `whiteNoise(into: &whiteBuf, count: layerN)` -- per-body-layer white
- `pinkNoise(into: &toneNoise, count: toneN)` -- tone region
- `whiteNoise(into: &whiteBuf, count: airN)` -- air white
- `pinkNoise(into: &pinkBuf, count: airN)` -- air pink

All become the seeded variants with `using: &rng`.

### Test migration

`Tests/GroovyBoxTests/ClapEngineTests.swift`'s `bodyLevelScales` test
currently averages 5 RNG-driven `engine.render(...)` calls per
body_level. With seeded RNG, averaging is no longer needed for
variance reduction -- but we keep the same shape (5 runs each, same
threshold) so the test reads the same and only the determinism story
changes. Each `render` call uses a distinct seed so the mean still
samples a representative chunk of the noise space; if all 5 used the
same seed we'd be testing one specific noise sequence, which is
neither more nor less correct but feels less honest about the
property under test.

```swift
func render(bodyLevel: Double, baseSeed: UInt64) -> Float {
    var sum: Float = 0
    for i in 0..<runs {
        var p = engine.defaultParams
        p["body_level"] = bodyLevel
        let out = engine.renderForTesting(
            sampleCount: renderLen,
            sampleRate: 44100,
            params: p,
            seed: baseSeed &+ UInt64(i))
        sum += out[analyzeStart..<analyzeEnd].map { $0 * $0 }.reduce(0, +)
    }
    return sum / Float(runs)
}

let low = render(bodyLevel: 0.2, baseSeed: 0xC1A_0000)
let high = render(bodyLevel: 1.0, baseSeed: 0xC1A_1000)
#expect(high > low * 2,
        "body_level 1.0 should produce >=2x the body region energy of 0.2")
```

The `0xC1A_0000` / `0xC1A_1000` constants are arbitrary fixed values
("CLAp-low / CLAp-high") -- nothing magical, just deterministic. With
seeded RNG the test is bit-exact reproducible; flake rate goes to 0.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/DSP/SplitMix64.swift` | New. Seedable PRNG. ~15 LOC. |
| `Sources/GroovyBox/DSP/DSPNoise.swift` | Add 3 generic seeded overloads alongside existing functions (no change to existing). |
| `Sources/GroovyBox/SynthEngines/LayeredTransient.swift` | Refactor `render` body into `renderInternal<G>(...)`. Add thin public wrapper + `renderForTesting`. |
| `Tests/GroovyBoxTests/ClapEngineTests.swift` | Migrate `bodyLevelScales` to `renderForTesting(seed:)`. |
| `Tests/GroovyBoxTests/SplitMix64Tests.swift` | New. Same seed -> same sequence; different seeds diverge. |

## Tests

- **`SplitMix64Tests`** (new) -- two `@Test`s: same seed produces same
  output sequence (10-element comparison); different seeds produce
  different output sequences (basic divergence sanity check).
- **`ClapEngineTests.bodyLevelScales`** -- now uses `renderForTesting`
  with fixed seeds. After migration we run the test 20 consecutive
  times to confirm 0% flake rate before committing the test change.

No new engine-quality tests; the goal is determinism, not changing
what's asserted.

## Rollback plan

If anything goes wrong:

- The non-seeded `DSPNoise` functions are untouched; production code
  paths continue to work unchanged.
- `LayeredTransient`'s public `render(sampleCount:sampleRate:params:)`
  signature is preserved. Reverting becomes a single git revert.

## Out of scope (recap)

- Other engine tests (don't change what isn't currently flaky).
- C-wide RNG injection across every engine signature.
- Any audio quality or engine-behaviour changes.
