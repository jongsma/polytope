# Rhythm Algorithm Integration — Claude Code Context

## Project context

This document describes the rhythm generation algorithms to integrate into an existing
iPad step sequencer app (Swift, landscape orientation). The app already has a working
16-step sequencer. The goal is to add alternative rhythm generation modes alongside it.

The target audience is mixed: experienced music producers and curious experimenters.
Design accordingly — simple surface, depth available.

---

## Architecture

### Core protocol

Every algorithm produces the same output: a flat array of booleans. This keeps
integration with the existing sequencer trivial.

```swift
protocol RhythmGenerator {
    /// Human-readable name shown in the UI
    var name: String { get }

    /// Number of steps this generator produces (typically 16)
    var stepCount: Int { get }

    /// Generate the pattern. May return different results each call (e.g. drunk drummer).
    func generate() -> [Bool]
}
```

Each algorithm below is a `struct` conforming to `RhythmGenerator`. Add them to a
`RhythmMode` enum and let the track model hold a `currentMode: RhythmMode` alongside
its existing `steps: [Bool]`.

---

## Algorithms

### 1. Euclidean (Bjorklund)

**What it does:** Distributes `k` beats as evenly as possible across `n` steps.
Produces the same pattern as many traditional world music rhythms.

**UX:** Two sliders (`k` and `n`). Show `E(k, n)` as a label. Provide named presets.

**Parameters:**
- `k` — number of beats (1…n)
- `n` — total steps (2…16)

**Implementation:**

```swift
struct EuclideanGenerator: RhythmGenerator {
    var name: String { "Euclidisch" }
    var k: Int   // beats
    var n: Int   // steps
    var stepCount: Int { n }

    func generate() -> [Bool] {
        guard k > 0 else { return Array(repeating: false, count: n) }
        guard k < n  else { return Array(repeating: true,  count: n) }

        // Bjorklund algorithm
        var main: [[Bool]] = Array(repeating: [true],  count: k)
        var rem:  [[Bool]] = Array(repeating: [false], count: n - k)

        while rem.count > 1 {
            let mergeCount = min(main.count, rem.count)
            var newMain: [[Bool]] = []
            for i in 0..<mergeCount {
                newMain.append(main[i] + rem[i])
            }
            let leftover = main.count > rem.count
                ? Array(main[rem.count...])
                : Array(rem[main.count...])
            main = newMain
            rem  = leftover
        }

        return (main + rem).flatMap { $0 }
    }
}
```

**Known presets to include in UI:**

| Name    | k | n  |
|---------|---|----|
| Clave   | 3 | 8  |
| Son     | 5 | 8  |
| Aksak   | 4 | 9  |
| Bossa   | 5 | 16 |
| Samba   | 7 | 16 |
| Palmas  | 2 | 3  |
| Wals    | 3 | 4  |

---

### 2. Aksak (additive grouping)

**What it does:** Builds an asymmetric time signature from blocks of 2 and 3 beats.
Each block starts with a hit, followed by rests. Used in Balkan, Turkish, and flamenco
music. Also the basis of "odd meter" grooves like 7/8 and 5/4.

**UX:** A block builder — tap "2" or "3" to append a group, tap an existing block to
remove it. Show the formula (`3 + 2 + 2 = 7`) and total beat count. Offer named presets.

The block builder is the key UX innovation here. Consider `UICollectionView` with drag
reordering so users can shuffle group order too.

**Parameters:**
- `groups: [Int]` — ordered array of 2s and 3s

**Implementation:**

```swift
struct AksakGenerator: RhythmGenerator {
    var name: String { "Aksak" }
    var groups: [Int]   // values must be 2 or 3
    var stepCount: Int { 16 }

    func generate() -> [Bool] {
        var pattern: [Bool] = []
        for g in groups {
            pattern.append(true)
            pattern.append(contentsOf: Array(repeating: false, count: g - 1))
        }
        // Pad to 16 steps
        while pattern.count < 16 { pattern.append(false) }
        return Array(pattern.prefix(16))
    }

    /// Total beat count — show this in the UI
    var totalBeats: Int { groups.reduce(0, +) }

    /// Validation: total must not exceed 16
    var isValid: Bool { totalBeats <= 16 }
}
```

**Presets:**

| Name | Groups      |
|------|-------------|
| 5    | [2, 3]      |
| 7a   | [3, 2, 2]   |
| 7b   | [2, 2, 3]   |
| 8    | [3, 3, 2]   |
| 10   | [2, 3, 2, 3]|
| 10b  | [3, 2, 2, 3]|

---

### 3. Polyrhythm

**What it does:** Overlays two independent euclidean patterns with different step counts.
Because the two loops have different lengths, they drift against each other. The combined
pattern only repeats after `lcm(n1, n2)` steps — often much longer than 16.

**UX:** Two sub-tracks ("Stem A" and "Stem B"), each with their own k/n sliders.
Show `kgv(n1, n2) = X stappen` as a hint — it tells the user how long before the
groove fully repeats.

**Parameters:**
- `k1`, `n1` — first euclidean pattern
- `k2`, `n2` — second euclidean pattern

**Implementation:**

```swift
struct PolyrhythmGenerator: RhythmGenerator {
    var name: String { "Polyritme" }
    var k1: Int; var n1: Int
    var k2: Int; var n2: Int
    var stepCount: Int { 16 }

    func generate() -> [Bool] {
        let p1 = EuclideanGenerator(k: k1, n: n1).generate()
        let p2 = EuclideanGenerator(k: k2, n: n2).generate()
        return (0..<16).map { i in
            p1[i % n1] || p2[i % n2]
        }
    }

    /// How many steps before the full pattern repeats
    var periodLength: Int {
        let l = lcm(n1, n2)
        return min(l, 64)
    }

    private func lcm(_ a: Int, _ b: Int) -> Int { a * b / gcd(a, b) }
    private func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
}
```

---

### 4. Phase shifting (Reich)

**What it does:** Takes a base pattern and ORs it with a time-shifted copy of itself.
Inspired by Steve Reich's phase music. As you increase the offset, new syncopations
emerge from the same source material.

**UX:** Show the original pattern as an editable grid of cells (tap to flip). Show the
shifted version as a read-only preview below it. A slider controls the offset. The output
grid at the bottom shows the combined result.

**Parameters:**
- `pattern: [Bool]` — the base pattern (editable by user, any length up to 16)
- `offset: Int` — how many steps to shift (0…pattern.count-1)

**Implementation:**

```swift
struct PhaseGenerator: RhythmGenerator {
    var name: String { "Fase" }
    var pattern: [Bool]
    var offset: Int
    var stepCount: Int { 16 }

    func generate() -> [Bool] {
        let n = pattern.count
        guard n > 0 else { return Array(repeating: false, count: 16) }
        let shifted = (0..<n).map { pattern[($0 + offset) % n] }
        return (0..<16).map { i in
            pattern[i % n] || shifted[i % n]
        }
    }

    /// The shifted version — use this to render the read-only preview
    var shiftedPattern: [Bool] {
        let n = pattern.count
        return (0..<n).map { pattern[($0 + offset) % n] }
    }
}
```

---

### 5. Eccentric algorithms

These are bundled under one mode with a sub-type selector. Show them after the core
four — they reward experimentation but don't need prominent placement.

#### 5a. Golomb ruler

**What it does:** Places beats at positions taken from a Golomb ruler — a sequence where
all pairwise distances between marks are unique. Produces rhythms with maximum
interval variety.

**UX:** A single "grootte" slider (4–8). No other parameters. Show a one-line
explanation of what a Golomb ruler is.

```swift
struct GolombGenerator: RhythmGenerator {
    var name: String { "Golomb" }
    var order: Int   // 4…8
    var stepCount: Int { 16 }

    private static let rulers: [Int: [Int]] = [
        4: [0, 1, 3, 7],
        5: [0, 2, 7, 8, 11],
        6: [0, 1, 4, 9, 11, 15],
        7: [0, 1, 2, 10, 13, 14, 15],
        8: [0, 1, 3, 7, 12, 14, 15, 16],
    ]

    func generate() -> [Bool] {
        let marks = Self.rulers[max(4, min(8, order))] ?? Self.rulers[6]!
        var pattern = Array(repeating: false, count: 16)
        marks.filter { $0 < 16 }.forEach { pattern[$0] = true }
        return pattern
    }
}
```

#### 5b. Drunk drummer (probabilistic random walk)

**What it does:** A random walk through probability space. Each step decides whether
to hit based on a drifting probability value. The density slider controls how trigger-happy
the walk is. Every generation is different — offer a "Hergooi" (reroll) button.

**UX:** Density slider + reroll button. Make clear that the result changes on each
generate call. This is the only stochastic generator.

```swift
struct DrunkGenerator: RhythmGenerator {
    var name: String { "Dronken drummer" }
    var density: Double   // 0.0…1.0
    var stepCount: Int { 16 }

    func generate() -> [Bool] {
        var pattern: [Bool] = []
        var v = 0.5
        for _ in 0..<16 {
            v += Double.random(in: -0.15...0.15)
            v  = max(0, min(1, v))
            pattern.append(v < density)
        }
        return pattern
    }
}
```

#### 5c. Fibonacci

**What it does:** Places beats at step indices that appear in the Fibonacci sequence
(0, 1, 2, 3, 5, 8, 13). No parameters. The mathematical structure is fixed.

**UX:** No controls needed — just explain the concept. The lack of parameters is itself
interesting and worth communicating to the user.

```swift
struct FibonacciGenerator: RhythmGenerator {
    var name: String { "Fibonacci" }
    var stepCount: Int { 16 }
    private let positions = [0, 1, 2, 3, 5, 8, 13]

    func generate() -> [Bool] {
        (0..<16).map { positions.contains($0) }
    }
}
```

#### 5d. Cellular automaton

**What it does:** Runs a 1D elementary cellular automaton (Wolfram rules 0–255) for
5 generations starting from a centre seed. The final generation is used as the rhythm.
Different rules produce wildly different patterns.

**UX:** A "rule" slider (0–255) plus quick-access buttons for the musically interesting
rules: 30, 90, 110, 150, 182.

```swift
struct CellularGenerator: RhythmGenerator {
    var name: String { "Cellulair automaat" }
    var rule: Int   // 0…255
    var stepCount: Int { 16 }

    func generate() -> [Bool] {
        var cells = Array(repeating: false, count: 16)
        cells[7] = true
        cells[8] = true

        for _ in 0..<5 {
            var next = Array(repeating: false, count: 16)
            for i in 0..<16 {
                let l = cells[(i - 1 + 16) % 16]
                let c = cells[i]
                let r = cells[(i + 1) % 16]
                let idx = (l ? 4 : 0) | (c ? 2 : 0) | (r ? 1 : 0)
                next[i] = (rule >> idx) & 1 == 1
            }
            cells = next
        }
        return cells
    }
}

// Musically interesting rules to show as presets:
// 30 → chaotic, no obvious pattern
// 90 → fractal / Sierpinski triangle
// 110 → complex, Turing-complete
// 150 → symmetric
// 182 → moderate density
```

---

## Integration with existing step sequencer

The recommended integration path is additive — don't change the existing step sequencer
model, just add a `mode` property to the track and derive the pattern from it.

```swift
enum RhythmMode {
    case manual                          // existing behaviour
    case euclidean(EuclideanGenerator)
    case aksak(AksakGenerator)
    case polyrhythm(PolyrhythmGenerator)
    case phase(PhaseGenerator)
    case golomb(GolombGenerator)
    case drunk(DrunkGenerator)
    case fibonacci
    case cellular(CellularGenerator)

    func generate() -> [Bool] {
        switch self {
        case .manual:                    return []  // use stored steps directly
        case .euclidean(let g):          return g.generate()
        case .aksak(let g):              return g.generate()
        case .polyrhythm(let g):         return g.generate()
        case .phase(let g):              return g.generate()
        case .golomb(let g):             return g.generate()
        case .drunk(let g):              return g.generate()
        case .fibonacci:                 return FibonacciGenerator().generate()
        case .cellular(let g):           return g.generate()
        }
    }
}
```

In the track model:

```swift
struct Track {
    var name: String
    var steps: [Bool]         // always 16 — used by playback engine
    var mode: RhythmMode = .manual

    /// Call this whenever the algorithm parameters change
    mutating func applyAlgorithm() {
        let generated = mode.generate()
        if !generated.isEmpty {
            steps = generated
        }
    }
}
```

Call `applyAlgorithm()` on every slider change, preset tap, or reroll. For the drunk
drummer, also call it when the user taps "Hergooi" explicitly.

---

## UX notes per algorithm

These observations come from prototype testing. Encode them in the Swift UI.

**Euclidean** — most approachable. Two sliders + presets is sufficient for all users.
Show `E(k, n)` as a small pill label above the sliders. The named presets ("Clave",
"Bossa") are especially valuable for beginners who recognise the names before they
understand the numbers.

**Aksak** — the block builder is the UX differentiator. Each block should be visually
distinct by width (2 = narrow, 3 = wide) and colour (use two consistent accent colours).
Consider supporting drag-to-reorder with `UICollectionViewDiffableDataSource`. Show the
formula (`3 + 2 + 2 = 7`) prominently — it makes the maths legible.

**Polyrhythm** — show the `lcm(n1, n2)` period hint. Without it, users don't know why
the groove sounds like it's evolving. The hint converts confusion into delight.

**Phase** — maintain a clear visual distinction between the editable original (interactive)
and the shifted preview (read-only). Use different visual weight or opacity. The user
edits one, the other responds.

**Drunk drummer** — the "Hergooi" button is essential. Make it obviously a reroll action
(use a dice or refresh icon). Consider storing the last N generated patterns so the user
can go back to one they liked (a simple ring buffer of 8 patterns).

**Cellular automaton** — the five named rule presets carry a lot of value. Include a
one-line description per rule so curious users understand what they're choosing. The slider
alone is overwhelming without that context.

---

## Audio engine considerations

When switching from manual mode to an algorithm, apply the new pattern immediately
(on the next bar boundary if playing, or instantly if stopped). The existing step
sequencer engine should not need changes — it reads from `track.steps` regardless of
how those steps were populated.

For the drunk drummer, regenerate the pattern at the start of each loop iteration if
a "live randomise" mode is desired. Expose this as a toggle ("Elke herhaling anders").

---

## File placement suggestion

Place the generators in a `RhythmGenerators/` group in Xcode:

```
RhythmGenerators/
  RhythmGenerator.swift       ← protocol definition
  EuclideanGenerator.swift
  AksakGenerator.swift
  PolyrhythmGenerator.swift
  PhaseGenerator.swift
  GolombGenerator.swift
  DrunkGenerator.swift
  FibonacciGenerator.swift
  CellularGenerator.swift
  RhythmMode.swift             ← enum wrapping all of the above
```

Unit tests belong in `RhythmGeneratorsTests/`. The Bjorklund algorithm in particular
is easy to test against known patterns (E(3,8) → `[1,0,0,1,0,0,1,0]`).
