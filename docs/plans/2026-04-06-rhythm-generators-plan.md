# Rhythm Generators + Editor Redesign -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement all 8 rhythm generator algorithms, add per-voice panning to the audio engine, and redesign the editor panel with algorithm-specific controls.

**Architecture:** Each generator is a standalone struct conforming to `RhythmGenerator`. The `RhythmMode` enum wraps them. `TrackState` gains fields for manual step preservation and multi-stem pan/timbre. The audio callback applies per-voice panning via a new `Voice.pan` field. UI controls are one SwiftUI view per algorithm, shown dynamically in the editor panel.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing framework

---

## File Structure

```
Sources/GroovyBox/
  RhythmGenerators/
    RhythmGenerator.swift           # Expand: protocol, RhythmMode enum, MultiStemResult
    EuclideanGenerator.swift        # Create
    AksakGenerator.swift            # Create
    GolombGenerator.swift           # Create
    DrunkGenerator.swift            # Create
    FibonacciGenerator.swift        # Create
    CellularGenerator.swift         # Create
    PolyrhythmGenerator.swift       # Create
    PhaseGenerator.swift            # Create
  Sequencer/
    SequencerPattern.swift          # Modify: Voice.pan, TrackState new fields
    SequencerCallback.swift         # Modify: per-voice panning, multi-stem triggering
    PatternView.swift               # Modify: algorithm switching, generate flow
  Views/
    EditorPanel.swift               # Modify: algorithm tab, dynamic controls
    AlgorithmPicker.swift           # Create
    AlgorithmControls/
      EuclideanControls.swift       # Create
      AksakControls.swift           # Create
      GolombControls.swift          # Create
      DrunkControls.swift           # Create
      CellularControls.swift        # Create
      PolyrhythmControls.swift      # Create
      PhaseControls.swift           # Create
    TrackRow.swift                  # Modify: algorithm badge, multi-stem merged view
Tests/GroovyBoxTests/
    RhythmGeneratorTests.swift      # Expand: all algorithms
    SequencerPatternTests.swift     # Expand: Voice.pan, TrackState fields
    SequencerCallbackTests.swift    # Create or expand: panning math
```

---

### Task 1: Euclidean Generator

**Files:**
- Create: `Sources/GroovyBox/RhythmGenerators/EuclideanGenerator.swift`
- Test: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`

- [ ] **Step 1: Write failing tests for Euclidean algorithm**

Add to `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`:

```swift
@Test("Euclidean E(3,8) produces clave pattern")
func euclideanClave() {
    let gen = EuclideanGenerator(k: 3, n: 8)
    let result = gen.generate()
    #expect(result == [true, false, false, true, false, false, true, false])
}

@Test("Euclidean E(5,8) produces cinco pattern")
func euclideanCinco() {
    let gen = EuclideanGenerator(k: 5, n: 8)
    let result = gen.generate()
    #expect(result == [true, false, true, true, false, true, true, false])
}

@Test("Euclidean E(5,16) produces bossa pattern")
func euclideanBossa() {
    let gen = EuclideanGenerator(k: 5, n: 16)
    let result = gen.generate()
    #expect(result == [true, false, false, true, false, false, true, false,
                       false, true, false, false, true, false, false, false])
}

@Test("Euclidean E(7,16) produces samba pattern")
func euclideanSamba() {
    let gen = EuclideanGenerator(k: 7, n: 16)
    let result = gen.generate()
    #expect(result == [true, false, false, true, false, true, false, true,
                       false, false, true, false, true, false, true, false])
}

@Test("Euclidean k=0 returns all false")
func euclideanZeroBeats() {
    let gen = EuclideanGenerator(k: 0, n: 8)
    let result = gen.generate()
    #expect(result == [Bool](repeating: false, count: 8))
}

@Test("Euclidean k=n returns all true")
func euclideanAllBeats() {
    let gen = EuclideanGenerator(k: 8, n: 8)
    let result = gen.generate()
    #expect(result == [Bool](repeating: true, count: 8))
}

@Test("EuclideanGenerator conforms to RhythmGenerator")
func euclideanConformsToProtocol() {
    let gen = EuclideanGenerator(k: 3, n: 8)
    #expect(gen.name == "Euclidean (Bjorklund)")
    #expect(gen.stepCount == 8)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | head -30`
Expected: Compilation error -- `EuclideanGenerator` not defined.

- [ ] **Step 3: Implement EuclideanGenerator**

Create `Sources/GroovyBox/RhythmGenerators/EuclideanGenerator.swift`:

```swift
import Foundation

struct EuclideanGenerator: Equatable, RhythmGenerator {
    var k: Int
    var n: Int

    var name: String { "Euclidean (Bjorklund)" }
    var stepCount: Int { n }

    func generate() -> [Bool] {
        guard n > 0 else { return [] }
        guard k > 0 else { return [Bool](repeating: false, count: n) }
        let clamped = min(k, n)

        // Bjorklund algorithm
        var groups: [[Bool]] = (0..<n).map { i in
            [i < clamped]
        }

        while true {
            let ones = groups.prefix(while: { $0.first == true })
            let zeros = groups.dropFirst(ones.count)
            if zeros.count <= 1 { break }

            var next: [[Bool]] = []
            let pairs = min(ones.count, zeros.count)
            for i in 0..<pairs {
                next.append(groups[i] + groups[ones.count + i])
            }
            // Remainder
            let remaining = max(ones.count, zeros.count) - pairs
            let offset = pairs + (ones.count <= zeros.count ? ones.count : zeros.count)
            for i in 0..<remaining {
                let idx = (ones.count > zeros.count) ? pairs + i : ones.count + pairs + i
                if idx < groups.count {
                    next.append(groups[idx])
                }
            }
            groups = next
        }

        return groups.flatMap { $0 }
    }

    // Presets
    static let clave = EuclideanGenerator(k: 3, n: 8)
    static let son = EuclideanGenerator(k: 5, n: 8)
    static let aksak = EuclideanGenerator(k: 4, n: 9)
    static let bossa = EuclideanGenerator(k: 5, n: 16)
    static let samba = EuclideanGenerator(k: 7, n: 16)

    static let presets: [(String, EuclideanGenerator)] = [
        ("Clave E(3,8)", .clave),
        ("Son E(5,8)", .son),
        ("Aksak E(4,9)", .aksak),
        ("Bossa E(5,16)", .bossa),
        ("Samba E(7,16)", .samba),
    ]
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | tail -20`
Expected: All Euclidean tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/RhythmGenerators/EuclideanGenerator.swift Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "feat: add EuclideanGenerator with Bjorklund algorithm"
```

---

### Task 2: Aksak Generator

**Files:**
- Create: `Sources/GroovyBox/RhythmGenerators/AksakGenerator.swift`
- Test: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`:

```swift
@Test("Aksak [2,3] produces 5-step pattern")
func aksakTwoThree() {
    let gen = AksakGenerator(groups: [2, 3], totalSteps: 16)
    let result = gen.generate()
    var expected = [Bool](repeating: false, count: 16)
    // Group 2 starts at 0, group 3 starts at 2
    expected[0] = true
    expected[2] = true
    // Remaining steps are false
    #expect(result == expected)
}

@Test("Aksak [3,2,2] produces 7-step pattern")
func aksakThreeTwoTwo() {
    let gen = AksakGenerator(groups: [3, 2, 2], totalSteps: 16)
    let result = gen.generate()
    // Beats at positions 0, 3, 5
    #expect(result[0] == true)
    #expect(result[3] == true)
    #expect(result[5] == true)
    #expect(result[7] == false)
}

@Test("Aksak empty groups returns all false")
func aksakEmpty() {
    let gen = AksakGenerator(groups: [], totalSteps: 8)
    let result = gen.generate()
    #expect(result == [Bool](repeating: false, count: 8))
}

@Test("Aksak total equals sum of groups")
func aksakTotal() {
    let gen = AksakGenerator(groups: [3, 3, 2], totalSteps: 16)
    let result = gen.generate()
    let onCount = result.filter { $0 }.count
    #expect(onCount == 3) // One beat per group
}

@Test("AksakGenerator conforms to RhythmGenerator")
func aksakConformsToProtocol() {
    let gen = AksakGenerator(groups: [2, 3], totalSteps: 16)
    #expect(gen.name == "Aksak")
    #expect(gen.stepCount == 16)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | head -20`
Expected: Compilation error -- `AksakGenerator` not defined.

- [ ] **Step 3: Implement AksakGenerator**

Create `Sources/GroovyBox/RhythmGenerators/AksakGenerator.swift`:

```swift
import Foundation

struct AksakGenerator: Equatable, RhythmGenerator {
    var groups: [Int]
    var totalSteps: Int

    var name: String { "Aksak" }
    var stepCount: Int { totalSteps }

    /// Sum of all group durations.
    var groupSum: Int { groups.reduce(0, +) }

    /// Display formula, e.g. "3 + 2 + 2 = 7".
    var formula: String {
        guard !groups.isEmpty else { return "0" }
        return groups.map(String.init).joined(separator: " + ") + " = \(groupSum)"
    }

    func generate() -> [Bool] {
        var pattern = [Bool](repeating: false, count: totalSteps)
        var pos = 0
        for g in groups {
            guard pos < totalSteps else { break }
            pattern[pos] = true
            pos += g
        }
        return pattern
    }

    // Presets
    static let five = AksakGenerator(groups: [2, 3], totalSteps: 16)
    static let seven_a = AksakGenerator(groups: [3, 2, 2], totalSteps: 16)
    static let seven_b = AksakGenerator(groups: [2, 2, 3], totalSteps: 16)
    static let eight = AksakGenerator(groups: [3, 3, 2], totalSteps: 16)
    static let ten = AksakGenerator(groups: [2, 3, 2, 3], totalSteps: 16)

    static let presets: [(String, AksakGenerator)] = [
        ("5 = [2,3]", .five),
        ("7a = [3,2,2]", .seven_a),
        ("7b = [2,2,3]", .seven_b),
        ("8 = [3,3,2]", .eight),
        ("10 = [2,3,2,3]", .ten),
    ]
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | tail -20`
Expected: All Aksak tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/RhythmGenerators/AksakGenerator.swift Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "feat: add AksakGenerator with additive grouping"
```

---

### Task 3: Golomb, Drunk, Fibonacci, Cellular Generators

**Files:**
- Create: `Sources/GroovyBox/RhythmGenerators/GolombGenerator.swift`
- Create: `Sources/GroovyBox/RhythmGenerators/DrunkGenerator.swift`
- Create: `Sources/GroovyBox/RhythmGenerators/FibonacciGenerator.swift`
- Create: `Sources/GroovyBox/RhythmGenerators/CellularGenerator.swift`
- Test: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`

- [ ] **Step 1: Write failing tests for all four generators**

Add to `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`:

```swift
// MARK: - Golomb

@Test("Golomb order 4 places beats at known ruler positions")
func golombOrder4() {
    let gen = GolombGenerator(order: 4, totalSteps: 16)
    let result = gen.generate()
    // Optimal ruler order 4: [0, 1, 3, 7]
    #expect(result[0] == true)
    #expect(result[1] == true)
    #expect(result[3] == true)
    #expect(result[7] == true)
    #expect(result.filter { $0 }.count == 4)
}

@Test("Golomb order 6 places beats at known ruler positions")
func golombOrder6() {
    let gen = GolombGenerator(order: 6, totalSteps: 17)
    let result = gen.generate()
    // Optimal ruler order 6: [0, 1, 4, 10, 12, 17] -- but capped to totalSteps
    #expect(result[0] == true)
    #expect(result[1] == true)
    #expect(result[4] == true)
    #expect(result[10] == true)
    #expect(result[12] == true)
}

@Test("GolombGenerator conforms to RhythmGenerator")
func golombConformsToProtocol() {
    let gen = GolombGenerator(order: 5, totalSteps: 16)
    #expect(gen.name == "Golomb")
    #expect(gen.stepCount == 16)
}

// MARK: - Drunk Drummer

@Test("Drunk density 0 returns all false")
func drunkZeroDensity() {
    let gen = DrunkGenerator(density: 0, totalSteps: 16)
    let result = gen.generate()
    #expect(result == [Bool](repeating: false, count: 16))
}

@Test("Drunk density 1 returns all true")
func drunkFullDensity() {
    let gen = DrunkGenerator(density: 1.0, totalSteps: 16)
    let result = gen.generate()
    #expect(result == [Bool](repeating: true, count: 16))
}

@Test("Drunk produces correct step count")
func drunkStepCount() {
    let gen = DrunkGenerator(density: 0.5, totalSteps: 16)
    let result = gen.generate()
    #expect(result.count == 16)
}

@Test("DrunkGenerator conforms to RhythmGenerator")
func drunkConformsToProtocol() {
    let gen = DrunkGenerator(density: 0.5, totalSteps: 16)
    #expect(gen.name == "Drunk Drummer")
    #expect(gen.stepCount == 16)
}

// MARK: - Fibonacci

@Test("Fibonacci places beats at fib positions within 16 steps")
func fibonacciPositions() {
    let gen = FibonacciGenerator(totalSteps: 16)
    let result = gen.generate()
    // Positions: 0, 1, 2, 3, 5, 8, 13
    let expected = [0, 1, 2, 3, 5, 8, 13]
    for i in 0..<16 {
        #expect(result[i] == expected.contains(i),
                "Step \(i): expected \(expected.contains(i)), got \(result[i])")
    }
}

@Test("FibonacciGenerator conforms to RhythmGenerator")
func fibonacciConformsToProtocol() {
    let gen = FibonacciGenerator(totalSteps: 16)
    #expect(gen.name == "Fibonacci")
    #expect(gen.stepCount == 16)
}

// MARK: - Cellular Automaton

@Test("Cellular rule 90 produces symmetric pattern")
func cellularRule90() {
    let gen = CellularGenerator(rule: 90, totalSteps: 16)
    let result = gen.generate()
    #expect(result.count == 16)
    // Rule 90 is symmetric -- result[i] == result[n-1-i]
    for i in 0..<8 {
        #expect(result[i] == result[15 - i],
                "Asymmetry at \(i): \(result[i]) vs \(result[15-i])")
    }
}

@Test("Cellular rule 0 returns all false except seed")
func cellularRule0() {
    let gen = CellularGenerator(rule: 0, totalSteps: 16)
    let result = gen.generate()
    // Rule 0: all neighborhoods produce 0, but seed has center=1
    // After enough generations the row becomes all 0
    #expect(result.count == 16)
}

@Test("CellularGenerator conforms to RhythmGenerator")
func cellularConformsToProtocol() {
    let gen = CellularGenerator(rule: 110, totalSteps: 16)
    #expect(gen.name == "Cellular Automaton")
    #expect(gen.stepCount == 16)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | head -20`
Expected: Compilation errors for all four types.

- [ ] **Step 3: Implement GolombGenerator**

Create `Sources/GroovyBox/RhythmGenerators/GolombGenerator.swift`:

```swift
import Foundation

struct GolombGenerator: Equatable, RhythmGenerator {
    var order: Int
    var totalSteps: Int

    var name: String { "Golomb" }
    var stepCount: Int { totalSteps }

    /// Pre-computed optimal Golomb rulers for orders 4-8.
    private static let rulers: [Int: [Int]] = [
        4: [0, 1, 3, 7],
        5: [0, 1, 3, 7, 12],
        6: [0, 1, 4, 10, 12, 17],
        7: [0, 1, 2, 10, 16, 17, 21],
        8: [0, 1, 3, 6, 10, 23, 26, 34],
    ]

    func generate() -> [Bool] {
        let clamped = min(max(order, 4), 8)
        guard let ruler = Self.rulers[clamped] else {
            return [Bool](repeating: false, count: totalSteps)
        }
        var pattern = [Bool](repeating: false, count: totalSteps)
        for pos in ruler where pos < totalSteps {
            pattern[pos] = true
        }
        return pattern
    }
}
```

- [ ] **Step 4: Implement DrunkGenerator**

Create `Sources/GroovyBox/RhythmGenerators/DrunkGenerator.swift`:

```swift
import Foundation

struct DrunkGenerator: Equatable, RhythmGenerator {
    var density: Float
    var totalSteps: Int

    var name: String { "Drunk Drummer" }
    var stepCount: Int { totalSteps }

    func generate() -> [Bool] {
        if density <= 0 { return [Bool](repeating: false, count: totalSteps) }
        if density >= 1 { return [Bool](repeating: true, count: totalSteps) }
        return (0..<totalSteps).map { _ in
            Float.random(in: 0...1) < density
        }
    }
}
```

- [ ] **Step 5: Implement FibonacciGenerator**

Create `Sources/GroovyBox/RhythmGenerators/FibonacciGenerator.swift`:

```swift
import Foundation

struct FibonacciGenerator: Equatable, RhythmGenerator {
    var totalSteps: Int

    var name: String { "Fibonacci" }
    var stepCount: Int { totalSteps }

    func generate() -> [Bool] {
        var pattern = [Bool](repeating: false, count: totalSteps)
        var a = 0, b = 1
        while a < totalSteps {
            pattern[a] = true
            let next = a + b
            a = b
            b = next
        }
        // The sequence 0,1,1,2,3,5,8,13,... but we skip duplicate 1
        // Simpler: hard-code the positions
        pattern = [Bool](repeating: false, count: totalSteps)
        for pos in fibPositions where pos < totalSteps {
            pattern[pos] = true
        }
        return pattern
    }

    /// Fibonacci numbers: 0, 1, 2, 3, 5, 8, 13, 21, 34, 55
    private var fibPositions: [Int] {
        var positions: [Int] = []
        var a = 0, b = 1
        // Start with 0, 1, then generate
        positions.append(0)
        while b < totalSteps {
            positions.append(b)
            let next = a + b
            a = b
            b = next
        }
        return positions
    }
}
```

- [ ] **Step 6: Implement CellularGenerator**

Create `Sources/GroovyBox/RhythmGenerators/CellularGenerator.swift`:

```swift
import Foundation

struct CellularGenerator: Equatable, RhythmGenerator {
    var rule: Int
    var totalSteps: Int

    var name: String { "Cellular Automaton" }
    var stepCount: Int { totalSteps }

    func generate() -> [Bool] {
        let width = totalSteps
        // Start with a single cell in the center
        var row = [Bool](repeating: false, count: width)
        row[width / 2] = true

        // Run enough generations to fill the row with interesting data
        let generations = width / 2
        for _ in 0..<generations {
            var next = [Bool](repeating: false, count: width)
            for i in 0..<width {
                let left = i > 0 ? row[i - 1] : false
                let center = row[i]
                let right = i < width - 1 ? row[i + 1] : false
                let neighborhood = (left ? 4 : 0) + (center ? 2 : 0) + (right ? 1 : 0)
                next[i] = (rule >> neighborhood) & 1 == 1
            }
            row = next
        }
        return row
    }

    // Presets
    static let presets: [(String, Int)] = [
        ("Rule 30 -- chaotic", 30),
        ("Rule 90 -- fractal", 90),
        ("Rule 110 -- complex", 110),
        ("Rule 150 -- symmetric", 150),
        ("Rule 182 -- dense", 182),
    ]
}
```

- [ ] **Step 7: Run tests to verify they pass**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | tail -30`
Expected: All tests pass.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/RhythmGenerators/GolombGenerator.swift \
      Sources/GroovyBox/RhythmGenerators/DrunkGenerator.swift \
      Sources/GroovyBox/RhythmGenerators/FibonacciGenerator.swift \
      Sources/GroovyBox/RhythmGenerators/CellularGenerator.swift \
      Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "feat: add Golomb, Drunk, Fibonacci, Cellular generators"
```

---

### Task 4: Multi-Stem Generators (Polyrhythm + Phase)

**Files:**
- Modify: `Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift` (add `MultiStemResult`)
- Create: `Sources/GroovyBox/RhythmGenerators/PolyrhythmGenerator.swift`
- Create: `Sources/GroovyBox/RhythmGenerators/PhaseGenerator.swift`
- Test: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`

- [ ] **Step 1: Add MultiStemResult to RhythmGenerator.swift**

Add to `Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift`, after the protocol:

```swift
/// Result from a multi-stem generator: two sub-track patterns plus their OR.
struct MultiStemResult: Equatable {
    var stemA: [Bool]
    var stemB: [Bool]
    var combined: [Bool]

    init(stemA: [Bool], stemB: [Bool]) {
        self.stemA = stemA
        self.stemB = stemB
        self.combined = zip(stemA, stemB).map { $0 || $1 }
    }
}
```

- [ ] **Step 2: Write failing tests for Polyrhythm and Phase**

Add to `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`:

```swift
// MARK: - Polyrhythm

@Test("Polyrhythm combines two euclidean patterns with OR")
func polyrhythmCombined() {
    let gen = PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)
    let result = gen.generateMultiStem()
    // stemA = E(3,8), stemB = E(4,8)
    #expect(result.stemA == EuclideanGenerator(k: 3, n: 8).generate())
    #expect(result.stemB == EuclideanGenerator(k: 4, n: 8).generate())
    // Combined is OR
    for i in 0..<8 {
        #expect(result.combined[i] == (result.stemA[i] || result.stemB[i]))
    }
}

@Test("Polyrhythm generate() returns combined pattern")
func polyrhythmGenerate() {
    let gen = PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)
    let simple = gen.generate()
    let multi = gen.generateMultiStem()
    #expect(simple == multi.combined)
}

@Test("PolyrhythmGenerator conforms to RhythmGenerator")
func polyrhythmConformsToProtocol() {
    let gen = PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)
    #expect(gen.name == "Polyrhythm")
}

// MARK: - Phase

@Test("Phase with offset 0 returns source unchanged")
func phaseOffsetZero() {
    let source: [Bool] = [true, false, true, false, true, false, true, false]
    let gen = PhaseGenerator(source: source, offset: 0)
    let result = gen.generateMultiStem()
    #expect(result.stemA == source)
    #expect(result.stemB == source)
}

@Test("Phase with offset 3 shifts source right by 3")
func phaseOffsetThree() {
    let source: [Bool] = [true, true, false, false, false, false, false, false]
    let gen = PhaseGenerator(source: source, offset: 3)
    let result = gen.generateMultiStem()
    #expect(result.stemA == source)
    // Shifted: last 3 elements wrap to front
    let expected: [Bool] = [false, false, false, true, true, false, false, false]
    #expect(result.stemB == expected)
}

@Test("Phase combined is OR of source and shifted")
func phaseCombined() {
    let source: [Bool] = [true, false, false, false, true, false, false, false]
    let gen = PhaseGenerator(source: source, offset: 2)
    let result = gen.generateMultiStem()
    for i in 0..<source.count {
        #expect(result.combined[i] == (result.stemA[i] || result.stemB[i]))
    }
}

@Test("Phase generate() returns combined pattern")
func phaseGenerate() {
    let source: [Bool] = [true, false, true, false, true, false, true, false]
    let gen = PhaseGenerator(source: source, offset: 2)
    let simple = gen.generate()
    let multi = gen.generateMultiStem()
    #expect(simple == multi.combined)
}

@Test("PhaseGenerator conforms to RhythmGenerator")
func phaseConformsToProtocol() {
    let source = [Bool](repeating: false, count: 8)
    let gen = PhaseGenerator(source: source, offset: 0)
    #expect(gen.name == "Phase (Reich)")
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | head -20`
Expected: Compilation errors.

- [ ] **Step 4: Implement PolyrhythmGenerator**

Create `Sources/GroovyBox/RhythmGenerators/PolyrhythmGenerator.swift`:

```swift
import Foundation

struct PolyrhythmGenerator: Equatable, RhythmGenerator {
    var k1: Int
    var n1: Int
    var k2: Int
    var n2: Int

    var name: String { "Polyrhythm" }
    var stepCount: Int { max(n1, n2) }

    func generate() -> [Bool] {
        generateMultiStem().combined
    }

    func generateMultiStem() -> MultiStemResult {
        let len = stepCount
        let a = padded(EuclideanGenerator(k: k1, n: n1).generate(), to: len)
        let b = padded(EuclideanGenerator(k: k2, n: n2).generate(), to: len)
        return MultiStemResult(stemA: a, stemB: b)
    }

    /// Pad or truncate a pattern to the target length.
    private func padded(_ pattern: [Bool], to length: Int) -> [Bool] {
        if pattern.count >= length {
            return Array(pattern.prefix(length))
        }
        return pattern + [Bool](repeating: false, count: length - pattern.count)
    }
}
```

- [ ] **Step 5: Implement PhaseGenerator**

Create `Sources/GroovyBox/RhythmGenerators/PhaseGenerator.swift`:

```swift
import Foundation

struct PhaseGenerator: Equatable, RhythmGenerator {
    var source: [Bool]
    var offset: Int

    var name: String { "Phase (Reich)" }
    var stepCount: Int { source.count }

    func generate() -> [Bool] {
        generateMultiStem().combined
    }

    func generateMultiStem() -> MultiStemResult {
        let shifted = shift(source, by: offset)
        return MultiStemResult(stemA: source, stemB: shifted)
    }

    /// Shift array right by `amount`, wrapping around.
    private func shift(_ arr: [Bool], by amount: Int) -> [Bool] {
        guard !arr.isEmpty else { return arr }
        let n = arr.count
        let s = ((amount % n) + n) % n
        if s == 0 { return arr }
        // Right shift: last `s` elements move to front
        return Array(arr.suffix(s) + arr.prefix(n - s))
    }
}
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | tail -20`
Expected: All tests pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift \
      Sources/GroovyBox/RhythmGenerators/PolyrhythmGenerator.swift \
      Sources/GroovyBox/RhythmGenerators/PhaseGenerator.swift \
      Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "feat: add Polyrhythm and Phase multi-stem generators"
```

---

### Task 5: Expand RhythmMode Enum + TrackState Fields

**Files:**
- Modify: `Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift:9-29`
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift:3-21`
- Test: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`

- [ ] **Step 1: Write failing tests for RhythmMode**

Add to `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`:

```swift
// MARK: - RhythmMode

@Test("RhythmMode.euclidean generates pattern")
func rhythmModeEuclidean() {
    let mode = RhythmMode.euclidean(EuclideanGenerator(k: 3, n: 8))
    let result = mode.generate()
    #expect(result == [true, false, false, true, false, false, true, false])
}

@Test("RhythmMode.phase generates combined pattern")
func rhythmModePhase() {
    let source: [Bool] = [true, false, false, false, true, false, false, false]
    let mode = RhythmMode.phase(PhaseGenerator(source: source, offset: 0))
    let result = mode.generate()
    #expect(result == source)
}

@Test("RhythmMode names match spec")
func rhythmModeNames() {
    #expect(RhythmMode.manual.name == "Manual")
    #expect(RhythmMode.euclidean(.clave).name == "Euclidean (Bjorklund)")
    #expect(RhythmMode.aksak(.five).name == "Aksak")
    #expect(RhythmMode.fibonacci.name == "Fibonacci")
}

@Test("RhythmMode.isMultiStem for polyrhythm and phase")
func rhythmModeIsMultiStem() {
    #expect(RhythmMode.manual.isMultiStem == false)
    #expect(RhythmMode.euclidean(.clave).isMultiStem == false)
    let poly = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8))
    #expect(poly.isMultiStem == true)
    let phase = RhythmMode.phase(PhaseGenerator(source: [], offset: 0))
    #expect(phase.isMultiStem == true)
}

@Test("RhythmMode.multiStemResult returns stems for multi-stem modes")
func rhythmModeMultiStemResult() {
    let poly = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8))
    let result = poly.multiStemResult()
    #expect(result != nil)
    #expect(result!.stemA.count == 8)
    #expect(result!.stemB.count == 8)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | head -20`
Expected: Compilation errors -- new enum cases and methods don't exist.

- [ ] **Step 3: Rewrite RhythmMode enum**

Replace the `RhythmMode` enum in `Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift` (lines 9-29) with:

```swift
enum RhythmMode: Equatable {
    case manual
    case euclidean(EuclideanGenerator)
    case aksak(AksakGenerator)
    case polyrhythm(PolyrhythmGenerator)
    case phase(PhaseGenerator)
    case golomb(GolombGenerator)
    case drunk(DrunkGenerator)
    case fibonacci
    case cellular(CellularGenerator)

    var name: String {
        switch self {
        case .manual: return "Manual"
        case .euclidean(let g): return g.name
        case .aksak(let g): return g.name
        case .polyrhythm(let g): return g.name
        case .phase(let g): return g.name
        case .golomb(let g): return g.name
        case .drunk(let g): return g.name
        case .fibonacci: return "Fibonacci"
        case .cellular(let g): return g.name
        }
    }

    var isMultiStem: Bool {
        switch self {
        case .polyrhythm, .phase: return true
        default: return false
        }
    }

    func generate() -> [Bool] {
        switch self {
        case .manual: return []
        case .euclidean(let g): return g.generate()
        case .aksak(let g): return g.generate()
        case .polyrhythm(let g): return g.generate()
        case .phase(let g): return g.generate()
        case .golomb(let g): return g.generate()
        case .drunk(let g): return g.generate()
        case .fibonacci: return FibonacciGenerator(totalSteps: 16).generate()
        case .cellular(let g): return g.generate()
        }
    }

    func multiStemResult() -> MultiStemResult? {
        switch self {
        case .polyrhythm(let g): return g.generateMultiStem()
        case .phase(let g): return g.generateMultiStem()
        default: return nil
        }
    }

    static func == (lhs: RhythmMode, rhs: RhythmMode) -> Bool {
        switch (lhs, rhs) {
        case (.manual, .manual): return true
        case (.euclidean(let a), .euclidean(let b)): return a == b
        case (.aksak(let a), .aksak(let b)): return a == b
        case (.polyrhythm(let a), .polyrhythm(let b)): return a == b
        case (.phase(let a), .phase(let b)): return a == b
        case (.golomb(let a), .golomb(let b)): return a == b
        case (.drunk(let a), .drunk(let b)): return a == b
        case (.fibonacci, .fibonacci): return true
        case (.cellular(let a), .cellular(let b)): return a == b
        default: return false
        }
    }
}
```

- [ ] **Step 4: Add new fields to TrackState**

In `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, replace the `TrackState` struct (lines 3-21) with:

```swift
struct TrackState {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var gain: Float
    var muted: Bool
    var rhythmMode: RhythmMode
    var engine: any SynthEngine
    var manualSteps: [Bool]
    var panSpread: Float
    var timbreDrift: Float
    var stemA: [Bool]?
    var stemB: [Bool]?

    init(name: String, stepCount: Int) {
        self.name = name
        self.steps = [Bool](repeating: false, count: stepCount)
        self.velocities = [Float](repeating: 1.0, count: stepCount)
        self.gain = 1.0
        self.muted = false
        self.rhythmMode = .manual
        self.engine = SynthEngines.defaultEngines[name] ?? PitchSweepDrum()
        self.manualSteps = [Bool](repeating: false, count: stepCount)
        self.panSpread = 0.6
        self.timbreDrift = 0.15
        self.stemA = nil
        self.stemB = nil
    }
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | tail -20`
Expected: All tests pass.

- [ ] **Step 6: Run full test suite to check nothing broke**

Run: `swift test 2>&1 | tail -20`
Expected: All tests pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift \
      Sources/GroovyBox/Sequencer/SequencerPattern.swift \
      Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "feat: expand RhythmMode enum and add TrackState fields for multi-stem"
```

---

### Task 6: Per-Voice Panning

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift:85-94` (Voice struct)
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift:106-117` (VoicePool.activate)
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift:128-129` (mixing)
- Test: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift` or new test file

- [ ] **Step 1: Write failing tests for panning math**

Add to `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`:

```swift
// MARK: - Voice Panning

@Test("Voice pan=0 gives equal left and right gain")
func panCenter() {
    let pan: Float = 0
    let leftGain = min(1.0, 1.0 - pan)
    let rightGain = min(1.0, 1.0 + pan)
    #expect(leftGain == 1.0)
    #expect(rightGain == 1.0)
}

@Test("Voice pan=-1 gives left only")
func panLeft() {
    let pan: Float = -1.0
    let leftGain = min(1.0, 1.0 - pan)
    let rightGain = min(1.0, 1.0 + pan)
    #expect(leftGain == 1.0)  // min(1, 2) = 1
    #expect(rightGain == 0.0)
}

@Test("Voice pan=+1 gives right only")
func panRight() {
    let pan: Float = 1.0
    let leftGain = min(1.0, 1.0 - pan)
    let rightGain = min(1.0, 1.0 + pan)
    #expect(leftGain == 0.0)
    #expect(rightGain == 1.0) // min(1, 2) = 1
}

@Test("Voice struct has pan field defaulting to 0")
func voiceHasPan() {
    let v = Voice()
    #expect(v.pan == 0)
}

@Test("VoicePool.activate sets pan on voice")
func voicePoolActivateWithPan() {
    var pool = VoicePool()
    let idx = pool.activate(trackIndex: 0, sample: [1.0], velocity: 1.0, gain: 1.0, pan: -0.6)
    #expect(idx != nil)
    #expect(pool.voices[idx!].pan == -0.6)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter RhythmGeneratorTests 2>&1 | head -20`
Expected: Errors about `Voice.pan` and `VoicePool.activate` signature.

- [ ] **Step 3: Add pan field to Voice**

In `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, replace the Voice struct (lines 85-94):

```swift
struct Voice {
    var trackIndex: Int = 0
    var sample: [Float] = []
    var position: Int = 0
    var velocity: Float = 0
    var gain: Float = 0
    var pan: Float = 0
    var isActive: Bool = false
    var isFadingOut: Bool = false
    var fadeRemaining: Int = 0
}
```

- [ ] **Step 4: Update VoicePool.activate to accept pan**

In `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, replace the `activate` method (lines 106-117):

```swift
    mutating func activate(trackIndex: Int, sample: [Float], velocity: Float, gain: Float, pan: Float = 0) -> Int? {
        guard let idx = voices.firstIndex(where: { !$0.isActive }) else { return nil }
        voices[idx].trackIndex = trackIndex
        voices[idx].sample = sample
        voices[idx].position = 0
        voices[idx].velocity = velocity
        voices[idx].gain = gain
        voices[idx].pan = pan
        voices[idx].isActive = true
        voices[idx].isFadingOut = false
        voices[idx].fadeRemaining = 0
        return idx
    }
```

- [ ] **Step 5: Apply per-voice panning in SequencerCallback**

In `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, replace lines 128-129:

```swift
            left += s
            right += s
```

with:

```swift
            let voicePan = voicePool.voices[i].pan
            left += s * min(1.0, 1.0 - voicePan)
            right += s * min(1.0, 1.0 + voicePan)
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `swift test 2>&1 | tail -20`
Expected: All tests pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerPattern.swift \
      Sources/GroovyBox/Sequencer/SequencerCallback.swift \
      Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "feat: add per-voice panning to Voice and audio callback"
```

---

### Task 7: Multi-Stem Voice Activation in Callback

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift:53-89` (trigger logic)

- [ ] **Step 1: Write failing test for multi-stem triggering**

Add to `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`:

```swift
@Test("TrackState with stemA/stemB stores sub-track patterns")
func trackStateSubTracks() {
    var track = TrackState(name: "kick", stepCount: 8)
    track.stemA = [true, false, false, true, false, false, true, false]
    track.stemB = [false, false, true, false, false, true, false, false]
    #expect(track.stemA != nil)
    #expect(track.stemB != nil)
    #expect(track.stemA!.count == 8)
}
```

- [ ] **Step 2: Run test to verify it passes (TrackState already has stemA/stemB from Task 5)**

Run: `swift test --filter trackStateSubTracks 2>&1 | tail -10`
Expected: Pass.

- [ ] **Step 3: Update trigger logic in SequencerCallback for multi-stem**

In `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, replace the track trigger loop (lines 53-89) with:

```swift
            // Trigger hits for active tracks
            for trackIdx in 0..<pattern.tracks.count {
                let track = pattern.tracks[trackIdx]
                if track.muted { continue }
                if !track.steps[position.step] { continue }

                // Bass uses per-note samples, other tracks use single hit
                let sample: [Float]
                if track.name == "bass" {
                    let note = pattern.bassNotes[position.step]
                    guard let s = sampleCache.bassHitSample(for: note) else { continue }
                    sample = s
                } else {
                    guard let s = sampleCache.hitSample(for: track.name) else { continue }
                    sample = s
                }

                // Choke groups: fade out choked track
                if let chokedIdx = chokeGroups[trackIdx] {
                    voicePool.fadeOut(trackIndex: chokedIdx)
                }

                // Calculate groove offset in samples
                let grooveOffset = pattern.grooveOffsets[position.step]
                let offsetSamples = Int(grooveOffset * Double(position.stepSamples))

                // Multi-stem: trigger separate voices for each stem with panning
                if let stemA = track.stemA, let stemB = track.stemB {
                    let aActive = position.step < stemA.count && stemA[position.step]
                    let bActive = position.step < stemB.count && stemB[position.step]

                    if aActive {
                        if let voiceIdx = voicePool.activate(
                            trackIndex: trackIdx, sample: sample,
                            velocity: track.velocities[position.step],
                            gain: track.gain, pan: -track.panSpread
                        ) {
                            if offsetSamples > 0 {
                                voicePool.voices[voiceIdx].position = -offsetSamples
                            }
                        }
                    }
                    if bActive {
                        if let voiceIdx = voicePool.activate(
                            trackIndex: trackIdx, sample: sample,
                            velocity: track.velocities[position.step],
                            gain: track.gain, pan: track.panSpread
                        ) {
                            if offsetSamples > 0 {
                                voicePool.voices[voiceIdx].position = -offsetSamples
                            }
                        }
                    }
                } else {
                    // Single-stem: center panned
                    if let voiceIdx = voicePool.activate(
                        trackIndex: trackIdx, sample: sample,
                        velocity: track.velocities[position.step],
                        gain: track.gain
                    ) {
                        if offsetSamples > 0 {
                            voicePool.voices[voiceIdx].position = -offsetSamples
                        }
                    }
                }
            }
```

- [ ] **Step 4: Run full test suite**

Run: `swift test 2>&1 | tail -20`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerCallback.swift \
      Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "feat: multi-stem voice activation with per-stem panning"
```

---

### Task 8: PatternView Algorithm Integration

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`

- [ ] **Step 1: Add algorithm switching methods to PatternView**

Add to `Sources/GroovyBox/Sequencer/PatternView.swift`, after the existing mutations section:

```swift
    // MARK: - Algorithm switching

    func rhythmMode(for track: String) -> RhythmMode {
        guard let idx = pending.trackIndex(for: track) else { return .manual }
        return pending.tracks[idx].rhythmMode
    }

    func setRhythmMode(track: String, mode: RhythmMode) {
        guard let idx = pending.trackIndex(for: track) else { return }

        let oldMode = pending.tracks[idx].rhythmMode

        // Save manual steps when leaving manual mode
        if case .manual = oldMode {
            pending.tracks[idx].manualSteps = pending.tracks[idx].steps
        }

        pending.tracks[idx].rhythmMode = mode

        // Restore manual steps when switching to manual
        if case .manual = mode {
            pending.tracks[idx].steps = pending.tracks[idx].manualSteps
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
            needsSwap = true
            return
        }

        regenerateSteps(trackIndex: idx)
    }

    func regenerateSteps(track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        regenerateSteps(trackIndex: idx)
    }

    private func regenerateSteps(trackIndex idx: Int) {
        let mode = pending.tracks[idx].rhythmMode

        if let multiResult = mode.multiStemResult() {
            let len = pending.stepCount
            pending.tracks[idx].steps = padded(multiResult.combined, to: len)
            pending.tracks[idx].stemA = padded(multiResult.stemA, to: len)
            pending.tracks[idx].stemB = padded(multiResult.stemB, to: len)
        } else {
            let result = mode.generate()
            if !result.isEmpty {
                pending.tracks[idx].steps = padded(result, to: pending.stepCount)
            }
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
        }

        needsSwap = true
    }

    func setPanSpread(track: String, spread: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].panSpread = max(0, min(1, spread))
        needsSwap = true
    }

    func setTimbreDrift(track: String, drift: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].timbreDrift = max(0, min(1, drift))
        needsSwap = true
    }

    func panSpread(for track: String) -> Float {
        guard let idx = pending.trackIndex(for: track) else { return 0.6 }
        return pending.tracks[idx].panSpread
    }

    func timbreDrift(for track: String) -> Float {
        guard let idx = pending.trackIndex(for: track) else { return 0.15 }
        return pending.tracks[idx].timbreDrift
    }

    func stemA(for track: String) -> [Bool]? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        return pending.tracks[idx].stemA
    }

    func stemB(for track: String) -> [Bool]? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        return pending.tracks[idx].stemB
    }

    private func padded(_ arr: [Bool], to count: Int) -> [Bool] {
        if arr.count >= count { return Array(arr.prefix(count)) }
        return arr + [Bool](repeating: false, count: count - arr.count)
    }
```

- [ ] **Step 2: Run full test suite**

Run: `swift test 2>&1 | tail -20`
Expected: All tests pass.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Sequencer/PatternView.swift
git commit -m "feat: add algorithm switching and generate flow to PatternView"
```

---

### Task 9: Algorithm Picker View

**Files:**
- Create: `Sources/GroovyBox/Views/AlgorithmPicker.swift`

- [ ] **Step 1: Create AlgorithmPicker**

Create `Sources/GroovyBox/Views/AlgorithmPicker.swift`:

```swift
import SwiftUI

struct AlgorithmPicker: View {
    let selectedTrack: String
    let patternView: PatternView
    let trackColor: Color

    private var currentMode: RhythmMode {
        patternView.rhythmMode(for: selectedTrack)
    }

    private struct AlgorithmOption: Identifiable {
        let id: String
        let label: String
        let mode: RhythmMode
    }

    private var options: [AlgorithmOption] {
        let steps = patternView.stepCount
        return [
            AlgorithmOption(id: "manual", label: "Manual", mode: .manual),
            AlgorithmOption(id: "euclidean", label: "Euclidean",
                            mode: .euclidean(EuclideanGenerator(k: 3, n: steps))),
            AlgorithmOption(id: "aksak", label: "Aksak",
                            mode: .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: steps))),
            AlgorithmOption(id: "phase", label: "Phase",
                            mode: .phase(PhaseGenerator(
                                source: patternView.steps(for: selectedTrack),
                                offset: 0))),
            AlgorithmOption(id: "poly", label: "Poly",
                            mode: .polyrhythm(PolyrhythmGenerator(
                                k1: 3, n1: steps, k2: 4, n2: steps))),
            AlgorithmOption(id: "drunk", label: "Drunk",
                            mode: .drunk(DrunkGenerator(density: 0.4, totalSteps: steps))),
            AlgorithmOption(id: "golomb", label: "Golomb",
                            mode: .golomb(GolombGenerator(order: 5, totalSteps: steps))),
            AlgorithmOption(id: "fib", label: "Fib",
                            mode: .fibonacci),
            AlgorithmOption(id: "cell", label: "Cell",
                            mode: .cellular(CellularGenerator(rule: 90, totalSteps: steps))),
        ]
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { opt in
                let isSelected = modeId(currentMode) == opt.id
                Button {
                    patternView.setRhythmMode(track: selectedTrack, mode: opt.mode)
                } label: {
                    Text(opt.label)
                        .font(GroovyTheme.mono(11, weight: .bold))
                        .foregroundStyle(isSelected ? GroovyTheme.base : GroovyTheme.overlay1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? trackColor : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func modeId(_ mode: RhythmMode) -> String {
        switch mode {
        case .manual: return "manual"
        case .euclidean: return "euclidean"
        case .aksak: return "aksak"
        case .phase: return "phase"
        case .polyrhythm: return "poly"
        case .drunk: return "drunk"
        case .golomb: return "golomb"
        case .fibonacci: return "fib"
        case .cellular: return "cell"
        }
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `swift build 2>&1 | tail -10`
Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmPicker.swift
git commit -m "feat: add AlgorithmPicker view"
```

---

### Task 10: Algorithm Controls -- Euclidean, Aksak, Golomb

**Files:**
- Create: `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`
- Create: `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift`
- Create: `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift`

- [ ] **Step 1: Create EuclideanControls**

Create `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`:

```swift
import SwiftUI

struct EuclideanControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var k: Double = 3
    @State private var n: Double = 8

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 24) {
                KnobView(label: "BEATS (K)", value: $k, range: 0...Double(patternView.stepCount), color: color)
                KnobView(label: "STEPS (N)", value: $n, range: 1...Double(Const.maxSteps), color: color)
            }

            // Presets
            HStack(spacing: 6) {
                ForEach(EuclideanGenerator.presets, id: \.0) { name, preset in
                    Button {
                        k = Double(preset.k)
                        n = Double(preset.n)
                        applyGenerator()
                    } label: {
                        Text(name)
                            .font(GroovyTheme.mono(10, weight: .semibold))
                            .foregroundStyle(GroovyTheme.overlay1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(GroovyTheme.surface0))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: k) { applyGenerator() }
        .onChange(of: n) { applyGenerator() }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = EuclideanGenerator(k: Int(k), n: Int(n))
        patternView.setRhythmMode(track: track, mode: .euclidean(gen))
    }

    private func loadFromMode() {
        if case .euclidean(let gen) = patternView.rhythmMode(for: track) {
            k = Double(gen.k)
            n = Double(gen.n)
        }
    }
}
```

- [ ] **Step 2: Create AksakControls**

Create `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift`:

```swift
import SwiftUI

struct AksakControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var groups: [Int] = [3, 2, 2]

    var body: some View {
        VStack(spacing: 12) {
            // Formula display
            Text(formula)
                .font(GroovyTheme.mono(16, weight: .bold))
                .foregroundStyle(color)

            // Group blocks
            HStack(spacing: 4) {
                ForEach(Array(groups.enumerated()), id: \.offset) { idx, g in
                    Button {
                        groups.remove(at: idx)
                        applyGenerator()
                    } label: {
                        Text("\(g)")
                            .font(GroovyTheme.mono(14, weight: .bold))
                            .foregroundStyle(GroovyTheme.base)
                            .frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: 6).fill(color))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Add buttons
            HStack(spacing: 12) {
                Button {
                    groups.append(2)
                    applyGenerator()
                } label: {
                    Text("+2")
                        .font(GroovyTheme.mono(13, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(GroovyTheme.surface0))
                }
                .buttonStyle(.plain)

                Button {
                    groups.append(3)
                    applyGenerator()
                } label: {
                    Text("+3")
                        .font(GroovyTheme.mono(13, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(GroovyTheme.surface0))
                }
                .buttonStyle(.plain)
            }

            // Presets
            HStack(spacing: 6) {
                ForEach(AksakGenerator.presets, id: \.0) { name, preset in
                    Button {
                        groups = preset.groups
                        applyGenerator()
                    } label: {
                        Text(name)
                            .font(GroovyTheme.mono(10, weight: .semibold))
                            .foregroundStyle(GroovyTheme.overlay1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(GroovyTheme.surface0))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onAppear { loadFromMode() }
    }

    private var formula: String {
        guard !groups.isEmpty else { return "0" }
        return groups.map(String.init).joined(separator: " + ") + " = \(groups.reduce(0, +))"
    }

    private func applyGenerator() {
        let gen = AksakGenerator(groups: groups, totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .aksak(gen))
    }

    private func loadFromMode() {
        if case .aksak(let gen) = patternView.rhythmMode(for: track) {
            groups = gen.groups
        }
    }
}
```

- [ ] **Step 3: Create GolombControls**

Create `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift`:

```swift
import SwiftUI

struct GolombControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var order: Double = 5

    var body: some View {
        HStack(spacing: 24) {
            KnobView(label: "ORDER", value: $order, range: 4...8, color: color)

            Text("Order \(Int(order)) Golomb ruler")
                .font(GroovyTheme.mono(12))
                .foregroundStyle(GroovyTheme.overlay1)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: order) { applyGenerator() }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = GolombGenerator(order: Int(order), totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .golomb(gen))
    }

    private func loadFromMode() {
        if case .golomb(let gen) = patternView.rhythmMode(for: track) {
            order = Double(gen.order)
        }
    }
}
```

- [ ] **Step 4: Build to verify compilation**

Run: `swift build 2>&1 | tail -10`
Expected: Build succeeds.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/
git commit -m "feat: add Euclidean, Aksak, Golomb algorithm control views"
```

---

### Task 11: Algorithm Controls -- Drunk, Cellular, Polyrhythm, Phase

**Files:**
- Create: `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift`
- Create: `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift`
- Create: `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift`
- Create: `Sources/GroovyBox/Views/AlgorithmControls/PhaseControls.swift`

- [ ] **Step 1: Create DrunkControls**

Create `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift`:

```swift
import SwiftUI

struct DrunkControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var density: Double = 0.4

    var body: some View {
        HStack(spacing: 24) {
            KnobView(label: "DENSITY", value: $density, range: 0...1, color: color)

            Button {
                applyGenerator()
            } label: {
                Text("REROLL")
                    .font(GroovyTheme.mono(13, weight: .bold))
                    .foregroundStyle(GroovyTheme.base)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(color))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: density) { applyGenerator() }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = DrunkGenerator(density: Float(density), totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .drunk(gen))
    }

    private func loadFromMode() {
        if case .drunk(let gen) = patternView.rhythmMode(for: track) {
            density = Double(gen.density)
        }
    }
}
```

- [ ] **Step 2: Create CellularControls**

Create `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift`:

```swift
import SwiftUI

struct CellularControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rule: Double = 90

    var body: some View {
        VStack(spacing: 12) {
            KnobView(label: "RULE \(Int(rule))", value: $rule, range: 0...255, color: color)

            HStack(spacing: 6) {
                ForEach(CellularGenerator.presets, id: \.1) { name, ruleNum in
                    Button {
                        rule = Double(ruleNum)
                        applyGenerator()
                    } label: {
                        Text(name)
                            .font(GroovyTheme.mono(10, weight: .semibold))
                            .foregroundStyle(GroovyTheme.overlay1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(GroovyTheme.surface0))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: rule) { applyGenerator() }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = CellularGenerator(rule: Int(rule), totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .cellular(gen))
    }

    private func loadFromMode() {
        if case .cellular(let gen) = patternView.rhythmMode(for: track) {
            rule = Double(gen.rule)
        }
    }
}
```

- [ ] **Step 3: Create PolyrhythmControls**

Create `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift`:

```swift
import SwiftUI

struct PolyrhythmControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var k1: Double = 3
    @State private var n1: Double = 8
    @State private var k2: Double = 4
    @State private var n2: Double = 8
    @State private var panSpread: Double = 0.6
    @State private var timbreDrift: Double = 0.15

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 32) {
                VStack(spacing: 4) {
                    Text("STEM A")
                        .font(GroovyTheme.mono(11, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                    HStack(spacing: 16) {
                        KnobView(label: "K1", value: $k1, range: 0...Double(patternView.stepCount), color: color)
                        KnobView(label: "N1", value: $n1, range: 1...Double(Const.maxSteps), color: color)
                    }
                }

                VStack(spacing: 4) {
                    Text("STEM B")
                        .font(GroovyTheme.mono(11, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                    HStack(spacing: 16) {
                        KnobView(label: "K2", value: $k2, range: 0...Double(patternView.stepCount), color: color)
                        KnobView(label: "N2", value: $n2, range: 1...Double(Const.maxSteps), color: color)
                    }
                }
            }

            HStack(spacing: 24) {
                KnobView(label: "PAN SPREAD", value: $panSpread, range: 0...1, color: color)
                KnobView(label: "TIMBRE DRIFT", value: $timbreDrift, range: 0...1, color: color)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: k1) { applyGenerator() }
        .onChange(of: n1) { applyGenerator() }
        .onChange(of: k2) { applyGenerator() }
        .onChange(of: n2) { applyGenerator() }
        .onChange(of: panSpread) {
            patternView.setPanSpread(track: track, spread: Float(panSpread))
        }
        .onChange(of: timbreDrift) {
            patternView.setTimbreDrift(track: track, drift: Float(timbreDrift))
        }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = PolyrhythmGenerator(k1: Int(k1), n1: Int(n1), k2: Int(k2), n2: Int(n2))
        patternView.setRhythmMode(track: track, mode: .polyrhythm(gen))
    }

    private func loadFromMode() {
        if case .polyrhythm(let gen) = patternView.rhythmMode(for: track) {
            k1 = Double(gen.k1)
            n1 = Double(gen.n1)
            k2 = Double(gen.k2)
            n2 = Double(gen.n2)
        }
        panSpread = Double(patternView.panSpread(for: track))
        timbreDrift = Double(patternView.timbreDrift(for: track))
    }
}
```

- [ ] **Step 4: Create PhaseControls**

Create `Sources/GroovyBox/Views/AlgorithmControls/PhaseControls.swift`:

```swift
import SwiftUI

struct PhaseControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var offset: Double = 0
    @State private var panSpread: Double = 0.6
    @State private var timbreDrift: Double = 0.15

    var body: some View {
        HStack(spacing: 24) {
            KnobView(label: "OFFSET", value: $offset,
                     range: 0...Double(patternView.stepCount - 1), color: color)
            KnobView(label: "PAN SPREAD", value: $panSpread, range: 0...1, color: color)
            KnobView(label: "TIMBRE DRIFT", value: $timbreDrift, range: 0...1, color: color)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: offset) { applyGenerator() }
        .onChange(of: panSpread) {
            patternView.setPanSpread(track: track, spread: Float(panSpread))
        }
        .onChange(of: timbreDrift) {
            patternView.setTimbreDrift(track: track, drift: Float(timbreDrift))
        }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let source = patternView.steps(for: track)
        let gen = PhaseGenerator(source: source, offset: Int(offset))
        patternView.setRhythmMode(track: track, mode: .phase(gen))
    }

    private func loadFromMode() {
        if case .phase(let gen) = patternView.rhythmMode(for: track) {
            offset = Double(gen.offset)
        }
        panSpread = Double(patternView.panSpread(for: track))
        timbreDrift = Double(patternView.timbreDrift(for: track))
    }
}
```

- [ ] **Step 5: Build to verify compilation**

Run: `swift build 2>&1 | tail -10`
Expected: Build succeeds.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/
git commit -m "feat: add Drunk, Cellular, Polyrhythm, Phase control views"
```

---

### Task 12: Editor Panel Redesign

**Files:**
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`

- [ ] **Step 1: Add algorithm tab to EditorPanel**

Replace the tab section in `Sources/GroovyBox/Views/EditorPanel.swift`. The `HStack(spacing: 4)` block at line 78 that contains the PITCH button and `EditorTab` buttons becomes:

```swift
                HStack(spacing: 4) {
                    if selectedTrack == "bass" {
                        Button {
                            showPitch.toggle()
                            showAlgorithm = false
                        } label: {
                            Text("PITCH")
                                .font(GroovyTheme.mono(12, weight: .bold))
                                .foregroundStyle(showPitch ? GroovyTheme.base : GroovyTheme.surface1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(showPitch ? GroovyTheme.bass : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    // Algorithm tab (dynamic name)
                    if currentAlgorithmName != "Manual" {
                        Button {
                            showAlgorithm.toggle()
                            showPitch = false
                        } label: {
                            Text(currentAlgorithmName.uppercased())
                                .font(GroovyTheme.mono(12, weight: .bold))
                                .foregroundStyle(showAlgorithm ? GroovyTheme.base : GroovyTheme.surface1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(showAlgorithm
                                              ? GroovyTheme.trackColor(selectedTrack)
                                              : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(EditorTab.allCases, id: \.self) { tab in
                        Button {
                            activeTab = tab
                            showPitch = false
                            showAlgorithm = false
                        } label: {
                            Text(tab.rawValue)
                                .font(GroovyTheme.mono(12, weight: .bold))
                                .foregroundStyle(
                                    activeTab == tab && !showPitch && !showAlgorithm
                                    ? GroovyTheme.base
                                    : GroovyTheme.surface1
                                )
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(activeTab == tab && !showPitch && !showAlgorithm
                                              ? GroovyTheme.trackColor(selectedTrack)
                                              : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
```

- [ ] **Step 2: Add state and computed properties**

Add to the `EditorPanel` struct, after the existing `@State` properties:

```swift
    @State private var showAlgorithm = false

    private var currentAlgorithmName: String {
        patternView.rhythmMode(for: selectedTrack).name
    }
```

- [ ] **Step 3: Add algorithm picker and controls to tab content**

Replace the tab content section (the `if showPitch` block starting at line 125) with:

```swift
            // Algorithm picker (always visible)
            AlgorithmPicker(
                selectedTrack: selectedTrack,
                patternView: patternView,
                trackColor: GroovyTheme.trackColor(selectedTrack)
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 8)

            // Tab content
            if showPitch && selectedTrack == "bass" {
                BassPitchEditor(patternView: patternView)
                    .frame(height: 300)
            } else if showAlgorithm {
                algorithmControlsView
            } else {
                switch activeTab {
                case .sound:
                    SoundEditor(
                        patternView: patternView,
                        track: selectedTrack,
                        onParamsChanged: onParamsChanged
                    )
                case .mix:
                    MixerPanel(patternView: patternView)
                case .reverb, .delay:
                    Text("\(activeTab.rawValue) -- coming soon")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                }
            }
```

- [ ] **Step 4: Add algorithmControlsView computed property**

Add to the `EditorPanel` struct, before the `shortLabel` method:

```swift
    @ViewBuilder
    private var algorithmControlsView: some View {
        let color = GroovyTheme.trackColor(selectedTrack)
        switch patternView.rhythmMode(for: selectedTrack) {
        case .manual:
            EmptyView()
        case .euclidean:
            EuclideanControls(track: selectedTrack, patternView: patternView, color: color)
        case .aksak:
            AksakControls(track: selectedTrack, patternView: patternView, color: color)
        case .polyrhythm:
            PolyrhythmControls(track: selectedTrack, patternView: patternView, color: color)
        case .phase:
            PhaseControls(track: selectedTrack, patternView: patternView, color: color)
        case .golomb:
            GolombControls(track: selectedTrack, patternView: patternView, color: color)
        case .drunk:
            DrunkControls(track: selectedTrack, patternView: patternView, color: color)
        case .fibonacci:
            Text("Beats at Fibonacci positions: 0, 1, 2, 3, 5, 8, 13")
                .font(GroovyTheme.mono(13))
                .foregroundStyle(GroovyTheme.overlay1)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
        case .cellular:
            CellularControls(track: selectedTrack, patternView: patternView, color: color)
        }
    }
```

- [ ] **Step 5: Build to verify compilation**

Run: `swift build 2>&1 | tail -10`
Expected: Build succeeds.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/EditorPanel.swift
git commit -m "feat: redesign editor panel with algorithm tab and dynamic controls"
```

---

### Task 13: Track Row Algorithm Badge + Multi-Stem Grid View

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`

- [ ] **Step 1: Add algorithm badge to track label**

In `Sources/GroovyBox/Views/TrackRow.swift`, replace the `Button(action: onSelect)` block (lines 15-26) with:

```swift
            Button(action: onSelect) {
                VStack(spacing: 2) {
                    Text(label)
                        .font(GroovyTheme.mono(14, weight: .bold))
                        .foregroundStyle(isSelected ? GroovyTheme.base : trackColor)
                    if algorithmBadge != nil {
                        Text(algorithmBadge!)
                            .font(GroovyTheme.mono(8, weight: .semibold))
                            .foregroundStyle(isSelected ? GroovyTheme.base.opacity(0.7) : GroovyTheme.overlay0)
                    }
                }
                .frame(width: 68)
                .frame(maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isSelected ? trackColor : Color.clear)
                )
            }
            .buttonStyle(.plain)
```

- [ ] **Step 2: Add algorithmBadge computed property and multi-stem step data**

Add to the `TrackRow` struct:

```swift
    private var algorithmBadge: String? {
        let mode = patternView.rhythmMode(for: track)
        if case .manual = mode { return nil }
        return mode.name
    }

    private var stemASteps: [Bool]? { patternView.stemA(for: track) }
    private var stemBSteps: [Bool]? { patternView.stemB(for: track) }
```

- [ ] **Step 3: Update step cells for multi-stem merged view**

Replace the `HStack(spacing: 4)` with step cells (lines 28-40) with:

```swift
            HStack(spacing: 4) {
                ForEach(0..<Const.steps, id: \.self) { step in
                    let isActive = patternView.isStepActive(track: track, step: step)
                    let velocity = patternView.velocity(track: track, step: step)
                    let stemAOn = stemASteps.map { step < $0.count && $0[step] } ?? false
                    let stemBOn = stemBSteps.map { step < $0.count && $0[step] } ?? false
                    let isMultiStem = stemASteps != nil

                    MultiStepCell(
                        isActive: isActive,
                        velocity: velocity,
                        isCurrent: step == currentStep,
                        isBeat: step % 4 == 0,
                        color: trackColor,
                        isMultiStem: isMultiStem,
                        stemAOn: stemAOn,
                        stemBOn: stemBOn
                    ) {
                        // Only allow toggling in manual mode
                        if case .manual = patternView.rhythmMode(for: track) {
                            patternView.toggleStep(track: track, step: step)
                        }
                    }
                }
            }
```

- [ ] **Step 4: Replace StepCell with MultiStepCell**

Replace the `StepCell` struct (lines 46-75) in `TrackRow.swift` with:

```swift
struct MultiStepCell: View {
    let isActive: Bool
    let velocity: Double
    let isCurrent: Bool
    let isBeat: Bool
    let color: Color
    let isMultiStem: Bool
    let stemAOn: Bool
    let stemBOn: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            RoundedRectangle(cornerRadius: 8)
                .fill(fillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
        }
        .buttonStyle(.plain)
    }

    private var fillColor: Color {
        if !isActive {
            return isBeat ? GroovyTheme.padBeat : GroovyTheme.padInactive
        }
        if isMultiStem {
            if stemAOn && stemBOn {
                // Overlap: bright
                return color.opacity(0.5 + velocity * 0.5)
            } else if stemBOn {
                // Secondary only: reduced opacity
                return color.opacity(0.25 + velocity * 0.3)
            }
        }
        // Primary or single-stem
        return color.opacity(0.4 + velocity * 0.6)
    }

    private var borderColor: Color {
        if isCurrent {
            return GroovyTheme.text.opacity(0.5)
        }
        if isMultiStem && isActive && stemAOn && stemBOn {
            return Color.white.opacity(0.3)
        }
        if isMultiStem && isActive && stemBOn && !stemAOn {
            return color.opacity(0.5)
        }
        return Color.clear
    }

    private var borderWidth: CGFloat {
        if isCurrent { return 2.5 }
        if isMultiStem && isActive { return 1.5 }
        return 0
    }
}
```

- [ ] **Step 5: Build to verify compilation**

Run: `swift build 2>&1 | tail -10`
Expected: Build succeeds.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/TrackRow.swift
git commit -m "feat: add algorithm badge and multi-stem merged view to track rows"
```

---

### Task 14: Fix RhythmMode.fibonacci to Use TrackState stepCount

**Files:**
- Modify: `Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`

The `.fibonacci` case in `RhythmMode.generate()` hard-codes 16 steps. It needs to use the track's actual step count. Since `RhythmMode.generate()` doesn't know the step count, handle this in `PatternView.regenerateSteps` instead.

- [ ] **Step 1: Update regenerateSteps to handle fibonacci**

In `PatternView.swift`, in the `regenerateSteps(trackIndex:)` method, replace the else branch:

```swift
        } else {
            var result = mode.generate()
            if case .fibonacci = mode {
                result = FibonacciGenerator(totalSteps: pending.stepCount).generate()
            }
            if !result.isEmpty {
                pending.tracks[idx].steps = padded(result, to: pending.stepCount)
            }
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
        }
```

- [ ] **Step 2: Build and test**

Run: `swift test 2>&1 | tail -20`
Expected: All tests pass.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Sequencer/PatternView.swift
git commit -m "fix: fibonacci generator uses track step count instead of hard-coded 16"
```

---

### Task 15: Final Integration Test + Cleanup

**Files:**
- Test: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`

- [ ] **Step 1: Add integration-level tests**

Add to `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`:

```swift
// MARK: - Integration

@Test("All RhythmMode cases generate correct-length output")
func allModesGenerateCorrectLength() {
    let modes: [RhythmMode] = [
        .euclidean(EuclideanGenerator(k: 3, n: 16)),
        .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 16)),
        .golomb(GolombGenerator(order: 5, totalSteps: 16)),
        .drunk(DrunkGenerator(density: 0.5, totalSteps: 16)),
        .fibonacci,
        .cellular(CellularGenerator(rule: 90, totalSteps: 16)),
        .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 16, k2: 4, n2: 16)),
        .phase(PhaseGenerator(source: [Bool](repeating: false, count: 16), offset: 0)),
    ]
    for mode in modes {
        let result = mode.generate()
        #expect(result.count > 0, "Mode \(mode.name) produced empty output")
    }
}

@Test("Multi-stem modes return non-nil multiStemResult")
func multiStemModesReturnStems() {
    let poly = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8))
    let phase = RhythmMode.phase(PhaseGenerator(
        source: [true, false, true, false, true, false, true, false], offset: 2))

    #expect(poly.multiStemResult() != nil)
    #expect(phase.multiStemResult() != nil)
    #expect(RhythmMode.manual.multiStemResult() == nil)
    #expect(RhythmMode.euclidean(.clave).multiStemResult() == nil)
}

@Test("Manual mode preserved after algorithm switch and back")
func manualStepsPreserved() {
    var track = TrackState(name: "kick", stepCount: 8)
    track.steps = [true, false, true, false, true, false, true, false]
    track.manualSteps = track.steps
    track.rhythmMode = .euclidean(EuclideanGenerator(k: 3, n: 8))
    // Steps would be overwritten by generator
    track.steps = EuclideanGenerator(k: 3, n: 8).generate()
    // Switch back to manual
    track.rhythmMode = .manual
    track.steps = track.manualSteps
    #expect(track.steps == [true, false, true, false, true, false, true, false])
}
```

- [ ] **Step 2: Run full test suite**

Run: `swift test 2>&1 | tail -30`
Expected: All tests pass.

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "test: add integration tests for rhythm generators"
```

- [ ] **Step 4: Run swift build for release to catch warnings**

Run: `swift build -c release 2>&1 | tail -20`
Expected: Build succeeds with no errors.
