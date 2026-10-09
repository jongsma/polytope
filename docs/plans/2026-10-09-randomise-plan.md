# Randomise and Mutate Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per-track Mutate / Randomise / Back buttons for the sound (synth params) and the pattern (rhythm generator settings) in the editor.

**Architecture:** Two pure, seeded-RNG-testable randomisers (`SoundRandomiser`, `PatternRandomiser`) plus a shared knob-curve helper (`ParamCurve`). A `RollHistory` object on `SequencerEngine` keeps up to 16 pre-roll snapshots per track per section. `SequencerEngine` gains roll / step-back methods that write through existing paths (`updateSynthParams`, a new `PatternView.restorePattern`). A small `RollButtons` view sits after the RHYTHM and ENGINE pulldowns.

**Tech Stack:** Swift 6, SwiftUI (`@Observable`), Swift Testing, `SplitMix64` (existing seeded RNG in `Sources/GroovyBox/DSP/SplitMix64.swift`). No new dependencies.

**Spec:** `docs/plans/2026-10-09-randomise-design.md`

## Global Constraints

- macOS 14+, Swift 6 strict concurrency, no external dependencies.
- No emojis anywhere (code, comments, UI strings, docs, commit messages).
- Fonts `.mono(...)`; colours via `@Environment(\.theme)` / semantic system colours (`docs/UI_GUIDELINES.md`).
- Nothing touches the audio render callback (`SequencerCallback.swift`). All new code runs on the main thread.
- Rolls act on the selected track only and never change: engine choice, track FX, level, pan, pattern step count.
- Mutate span: +/-0.10 of knob travel. Discrete mutate probability: 0.15. History capacity: 16. Cellular curated rules: `[18, 22, 30, 45, 54, 60, 73, 90, 105, 110, 126, 150, 182]`.
- Every randomiser function takes `inout some RandomNumberGenerator`; production passes `SystemRandomNumberGenerator()`, tests pass `SplitMix64(seed:)`.
- New source files under `Sources/` require `xcodegen generate` and committing `GroovyBox.xcodeproj/project.pbxproj`. If `xcodegen` is missing, stop and report.
- Commit prefixes `feat:` / `fix:` / `refactor:` / `test:` / `docs:`, first line under 70 characters, ending with exactly:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q
  ```
- `swift test --filter <Suite>` while iterating; full `swift test` before each commit.

## Review Focus

1. A pattern with 1 or 2 steps (`stepCount` 1 or 2) must never trap on an empty `Int.random(in:)` range, for any mode, Randomise or Mutate. (Task 2: `tinyPatternsNeverTrap`.)
2. A param whose stored value sits outside its range (old file, or an engine whose range changed) must come back from Mutate inside its range, not as NaN from `pow` of a negative number. (Task 1: `mutateClampsOutOfRangeInput`.)
3. Back on a Manual track must restore exactly the steps from before the roll, even though `setRhythmMode(.manual)` normally overwrites `manualSteps` with the current steps. (Task 4: `manualStepBackRestoresSteps`.)
4. Rolling the pattern must never change velocities or notes of the track (they are per-step data the user painted). (Task 4: `rollKeepsVelocitiesAndNotes`.)
5. Switching engine, loading a sound, or opening a pattern preset must leave no stale Back entry that would restore params of another engine. (Task 4: `historyClearedOnEngineChangeAndLoads`.)

---

### Task 1: `ParamCurve` and `SoundRandomiser`

**Files:**
- Create: `Sources/GroovyBox/Models/ParamCurve.swift`
- Create: `Sources/GroovyBox/Models/SoundRandomiser.swift`
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift` (`curveForParam` at the end of the file, ~line 199)
- Modify: `Sources/GroovyBox/Views/KnobView.swift` (`normalizedValue` / `denormalize`, ~lines 232-246)
- Test: `Tests/GroovyBoxTests/SoundRandomiserTests.swift` (create)

**Interfaces:**
- Produces:
  ```swift
  enum ParamCurve {
      static func knobCurve(for key: String) -> Double
      static func normalise(_ value: Double, range: ClosedRange<Double>, curve: Double) -> Double
      static func denormalise(_ norm: Double, range: ClosedRange<Double>, curve: Double) -> Double
  }
  enum RollKind { case mutate, randomise }
  enum SoundRandomiser {
      static let mutateSpan: Double            // 0.10
      static let discreteMutateProbability: Double  // 0.15
      static let skippedKeys: Set<String>      // ["note_hz"]
      static func randomise<R: RandomNumberGenerator>(params: [String: Double], ranges: [String: ClosedRange<Double>], discrete: [String: [String]], using rng: inout R) -> [String: Double]
      static func mutate<R: RandomNumberGenerator>(params: [String: Double], ranges: [String: ClosedRange<Double>], discrete: [String: [String]], using rng: inout R) -> [String: Double]
      static func roll<R: RandomNumberGenerator>(_ kind: RollKind, params: [String: Double], ranges: [String: ClosedRange<Double>], discrete: [String: [String]], using rng: inout R) -> [String: Double]
  }
  ```

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/SoundRandomiserTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("ParamCurve")
struct ParamCurveTests {
    @Test("curve is 2.0 for decay / time / pitch / freq keys, else 1.0")
    func curves() {
        #expect(ParamCurve.knobCurve(for: "body_decay") == 2.0)
        #expect(ParamCurve.knobCurve(for: "dl_time") == 2.0)
        #expect(ParamCurve.knobCurve(for: "pitch_start") == 2.0)
        #expect(ParamCurve.knobCurve(for: "wire_freq") == 2.0)
        #expect(ParamCurve.knobCurve(for: "coupling") == 1.0)
    }

    @Test("normalise and denormalise are inverses inside the range")
    func roundTrip() {
        for curve in [1.0, 2.0] {
            for v in stride(from: 20.0, through: 2000.0, by: 99.0) {
                let n = ParamCurve.normalise(v, range: 20...2000, curve: curve)
                #expect(abs(ParamCurve.denormalise(n, range: 20...2000, curve: curve) - v) < 1e-9)
            }
        }
    }

    @Test("normalise clamps out-of-range values to 0...1")
    func clamps() {
        #expect(ParamCurve.normalise(-5, range: 0...1, curve: 2) == 0)
        #expect(ParamCurve.normalise(9, range: 0...1, curve: 2) == 1)
        #expect(ParamCurve.normalise(3, range: 3...3, curve: 1) == 0)
    }
}

@Suite("SoundRandomiser")
struct SoundRandomiserTests {
    let ranges: [String: ClosedRange<Double>] = [
        "body_decay": 0.01...2.0, "coupling": 0...1, "wire_freq": 200...12000,
        "mode": 0...3, "note_hz": 20...2000,
    ]
    let discrete: [String: [String]] = ["mode": ["A", "B", "C", "D"]]
    var params: [String: Double] {
        ["body_decay": 0.3, "coupling": 0.5, "wire_freq": 4000, "mode": 1, "note_hz": 110, "unranged": 7]
    }

    @Test("randomise keeps every value in range and the key set unchanged")
    func randomiseInRange() {
        var rng = SplitMix64(seed: 1)
        for _ in 0..<200 {
            let out = SoundRandomiser.randomise(params: params, ranges: ranges, discrete: discrete, using: &rng)
            #expect(Set(out.keys) == Set(params.keys))
            for (k, v) in out { if let r = ranges[k] { #expect(r.contains(v), "\(k)=\(v)") } }
            #expect(out["note_hz"] == 110)
            #expect(out["unranged"] == 7)
            let mode = out["mode"]!
            #expect(mode == mode.rounded() && (0...3).contains(mode))
        }
    }

    @Test("different seeds give different results")
    func seedsDiffer() {
        var a = SplitMix64(seed: 1), b = SplitMix64(seed: 2)
        #expect(SoundRandomiser.randomise(params: params, ranges: ranges, discrete: discrete, using: &a)
                != SoundRandomiser.randomise(params: params, ranges: ranges, discrete: discrete, using: &b))
    }

    @Test("mutate moves each continuous key at most 0.10 of knob travel")
    func mutateBounded() {
        var rng = SplitMix64(seed: 3)
        for _ in 0..<500 {
            let out = SoundRandomiser.mutate(params: params, ranges: ranges, discrete: discrete, using: &rng)
            for key in ["body_decay", "coupling", "wire_freq"] {
                let c = ParamCurve.knobCurve(for: key)
                let before = ParamCurve.normalise(params[key]!, range: ranges[key]!, curve: c)
                let after = ParamCurve.normalise(out[key]!, range: ranges[key]!, curve: c)
                #expect(abs(after - before) <= 0.10 + 1e-9, "\(key)")
                #expect(ranges[key]!.contains(out[key]!))
            }
            #expect(out["note_hz"] == 110)
        }
    }

    @Test("mutate brings an out-of-range input back inside its range")
    func mutateClampsOutOfRangeInput() {
        var rng = SplitMix64(seed: 4)
        var p = params
        p["coupling"] = -3
        p["wire_freq"] = 99_999
        let out = SoundRandomiser.mutate(params: p, ranges: ranges, discrete: discrete, using: &rng)
        #expect(ranges["coupling"]!.contains(out["coupling"]!))
        #expect(ranges["wire_freq"]!.contains(out["wire_freq"]!))
        #expect(!out.values.contains { $0.isNaN })
    }

    @Test("mutate changes a discrete key in roughly 15% of rolls")
    func discreteMutateRate() {
        var rng = SplitMix64(seed: 5)
        var changed = 0
        for _ in 0..<1000 {
            let out = SoundRandomiser.mutate(params: params, ranges: ranges, discrete: discrete, using: &rng)
            if out["mode"] != params["mode"] { changed += 1 }
            #expect((0...3).contains(out["mode"]!))
        }
        #expect((100...200).contains(changed), "changed \(changed) of 1000")
    }

    @Test("roll dispatches on kind")
    func rollDispatch() {
        var a = SplitMix64(seed: 6), b = SplitMix64(seed: 6)
        #expect(SoundRandomiser.roll(.mutate, params: params, ranges: ranges, discrete: discrete, using: &a)
                == SoundRandomiser.mutate(params: params, ranges: ranges, discrete: discrete, using: &b))
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter "ParamCurveTests|SoundRandomiserTests"`
Expected: compile failure, "cannot find 'ParamCurve' in scope".

- [ ] **Step 3: Implement `ParamCurve`**

Create `Sources/GroovyBox/Models/ParamCurve.swift`:

```swift
import Foundation

/// Knob-position mapping shared by `KnobView`, `SoundEditor` and the
/// randomisers, so a roll moves params the way dragging a knob would.
/// Normalised position `n` maps to `lower + n^curve * span`.
enum ParamCurve {
    /// Curve exponent for an engine param key: 2.0 (fine control at the
    /// low end) for decay / time / pitch / freq keys, else linear.
    static func knobCurve(for key: String) -> Double {
        if key.contains("decay") || key.contains("time") { return 2.0 }
        if key.contains("pitch") || key.contains("freq") { return 2.0 }
        return 1.0
    }

    /// Value -> knob position in 0...1. Values outside `range` clamp to
    /// the nearest end; a zero-width range maps to 0.
    static func normalise(_ value: Double, range: ClosedRange<Double>, curve: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0, value.isFinite else { return 0 }
        let linear = min(1, max(0, (value - range.lowerBound) / span))
        return curve == 1.0 ? linear : pow(linear, 1.0 / curve)
    }

    /// Knob position (clamped to 0...1) -> value.
    static func denormalise(_ norm: Double, range: ClosedRange<Double>, curve: Double) -> Double {
        let n = min(1, max(0, norm))
        let shaped = curve == 1.0 ? n : pow(n, curve)
        return range.lowerBound + shaped * (range.upperBound - range.lowerBound)
    }
}
```

In `SoundEditor.swift`, replace the body of `private func curveForParam(_ key: String) -> Double` with `ParamCurve.knobCurve(for: key)` (keep the function so call sites are unchanged).

In `KnobView.swift`, replace the bodies:

```swift
    /// Normalize value to 0-1, applying curve (inverse power)
    private var normalizedValue: Double {
        ParamCurve.normalise(value, range: range, curve: curve)
    }

    /// Convert normalized 0-1 back to value, applying curve (power)
    private func denormalize(_ norm: Double) -> Double {
        ParamCurve.denormalise(norm, range: range, curve: curve)
    }
```

(Behaviour change: values outside the knob's range now draw at the end stop instead of past it. Run the KnobView-related suites -- `KnobDragSensitivityTests`, `KnobKeyboardTests` -- to confirm nothing relied on the unclamped value.)

- [ ] **Step 4: Implement `SoundRandomiser`**

Create `Sources/GroovyBox/Models/SoundRandomiser.swift`:

```swift
import Foundation

/// Mutate = small nudge around the current sound; Randomise = fresh roll.
enum RollKind { case mutate, randomise }

/// Pure randomiser for a track's synth params. All maths happens in knob
/// position space (`ParamCurve`), so a roll feels like turning knobs.
/// Keys without a range, and `skippedKeys`, are copied through unchanged.
enum SoundRandomiser {
    static let mutateSpan = 0.10
    static let discreteMutateProbability = 0.15
    /// Owned by the pitch lane, never rolled.
    static let skippedKeys: Set<String> = ["note_hz"]

    static func roll<R: RandomNumberGenerator>(
        _ kind: RollKind, params: [String: Double], ranges: [String: ClosedRange<Double>],
        discrete: [String: [String]], using rng: inout R) -> [String: Double] {
        switch kind {
        case .mutate: return mutate(params: params, ranges: ranges, discrete: discrete, using: &rng)
        case .randomise: return randomise(params: params, ranges: ranges, discrete: discrete, using: &rng)
        }
    }

    static func randomise<R: RandomNumberGenerator>(
        params: [String: Double], ranges: [String: ClosedRange<Double>],
        discrete: [String: [String]], using rng: inout R) -> [String: Double] {
        var out = params
        for key in params.keys.sorted() {   // sorted: deterministic under a seeded RNG
            guard !skippedKeys.contains(key), let range = ranges[key] else { continue }
            if let labels = discrete[key], !labels.isEmpty {
                out[key] = range.lowerBound.rounded() + Double(Int.random(in: 0..<labels.count, using: &rng))
            } else {
                let n = Double.random(in: 0...1, using: &rng)
                out[key] = ParamCurve.denormalise(n, range: range, curve: ParamCurve.knobCurve(for: key))
            }
        }
        return out
    }

    static func mutate<R: RandomNumberGenerator>(
        params: [String: Double], ranges: [String: ClosedRange<Double>],
        discrete: [String: [String]], using rng: inout R) -> [String: Double] {
        var out = params
        for key in params.keys.sorted() {
            guard !skippedKeys.contains(key), let range = ranges[key], let value = params[key] else { continue }
            if let labels = discrete[key], !labels.isEmpty {
                let lower = Int(range.lowerBound.rounded())
                let current = min(labels.count - 1, max(0, Int((value.isFinite ? value : range.lowerBound).rounded()) - lower))
                var index = current
                if labels.count > 1, Double.random(in: 0..<1, using: &rng) < discreteMutateProbability {
                    index = Int.random(in: 0..<(labels.count - 1), using: &rng)
                    if index >= current { index += 1 }
                }
                out[key] = Double(lower + index)
            } else {
                let curve = ParamCurve.knobCurve(for: key)
                let n = ParamCurve.normalise(value, range: range, curve: curve)
                let moved = n + Double.random(in: -mutateSpan...mutateSpan, using: &rng)
                out[key] = ParamCurve.denormalise(moved, range: range, curve: curve)
            }
        }
        return out
    }
}
```

Note for `mutateBounded`: when the input sits inside the range, `normalise` does not clamp, so the knob-space move is exactly the random offset (<= 0.10) or less after clamping at an end.

- [ ] **Step 5: Regenerate the Xcode project**

Run: `xcodegen generate`

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test --filter "ParamCurveTests|SoundRandomiserTests|KnobDragSensitivityTests|KnobKeyboardTests"`
Expected: all pass. Then `swift test` -- all pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Models/ParamCurve.swift Sources/GroovyBox/Models/SoundRandomiser.swift \
  Sources/GroovyBox/Views/SoundEditor.swift Sources/GroovyBox/Views/KnobView.swift \
  Tests/GroovyBoxTests/SoundRandomiserTests.swift GroovyBox.xcodeproj/project.pbxproj
git commit -m "feat: add SoundRandomiser and shared knob curve mapping" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 2: `PatternSnapshot` and `PatternRandomiser`

**Files:**
- Create: `Sources/GroovyBox/Models/PatternSnapshot.swift`
- Create: `Sources/GroovyBox/Models/PatternRandomiser.swift`
- Test: `Tests/GroovyBoxTests/PatternRandomiserTests.swift` (create)

**Spec deviation (deliberate):** the spec sketches a separate `PatternRandomiser.Result` type. This plan uses `PatternSnapshot` as both input and output -- it carries exactly the same fields, and the same type is what `RollHistory` stores and `PatternView.restorePattern` applies (Task 4), so rolls and Back share one write path.

**Interfaces:**
- Consumes: `RollKind` (Task 1); generator memberwise initialisers `EuclideanGenerator(k:n:)`, `AksakGenerator(groups:totalSteps:)`, `PolyrhythmGenerator(k1:n1:k2:n2:)`, `PhaseGenerator(source:offset:)`, `GolombGenerator(order:totalSteps:)`, `DrunkGenerator(density:totalSteps:)`, `FibonacciGenerator(begin:end:wrap:totalSteps:)`, `CellularGenerator(rule:totalSteps:)`; `FibonacciGenerator.sequence`.
- Produces:
  ```swift
  struct PatternSnapshot: Equatable {
      var mode: RhythmMode
      var offset: Int          // track ROTATE (patternOffset)
      var steps: [Bool]        // the row as shown (used for Manual)
      var manualSteps: [Bool]  // remembered Manual row
  }
  enum PatternRandomiser {
      static let cellularRules: [Int]
      static let fibonacciPool: [Int]    // FibonacciGenerator.sequence.prefix(12): 0...144
      static func randomise<R: RandomNumberGenerator>(_ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot
      static func mutate<R: RandomNumberGenerator>(_ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot
      static func roll<R: RandomNumberGenerator>(_ kind: RollKind, _ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot
  }
  ```

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/PatternRandomiserTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("PatternRandomiser")
struct PatternRandomiserTests {

    static let S = 16

    /// One snapshot per mode, at length S.
    static func snapshots(_ S: Int) -> [PatternSnapshot] {
        let row = (0..<S).map { $0 % 4 == 0 }
        let modes: [RhythmMode] = [
            .manual,
            .euclidean(EuclideanGenerator(k: min(3, S), n: S)),
            .aksak(AksakGenerator(groups: S >= 2 ? Array(repeating: 2, count: S / 2) + (S % 2 == 1 ? [1] : []) : [1], totalSteps: S)),
            .polyrhythm(PolyrhythmGenerator(k1: 1, n1: S, k2: 1, n2: S)),
            .phase(PhaseGenerator(source: row, offset: 0)),
            .golomb(GolombGenerator(order: 4, totalSteps: S)),
            .drunk(DrunkGenerator(density: 0.5, totalSteps: S)),
            .fibonacci(FibonacciGenerator(begin: 0, end: 55, wrap: false, totalSteps: S)),
            .cellular(CellularGenerator(rule: 30, totalSteps: S)),
        ]
        return modes.map { PatternSnapshot(mode: $0, offset: 0, steps: row, manualSteps: row) }
    }

    /// Length the mode generates at.
    static func length(_ m: RhythmMode) -> Int? {
        switch m {
        case .manual: return nil
        case .euclidean(let g): return g.n
        case .aksak(let g): return g.totalSteps
        case .polyrhythm(let g): return max(g.n1, g.n2)
        case .phase(let g): return g.source.count
        case .golomb(let g): return g.totalSteps
        case .drunk(let g): return g.totalSteps
        case .fibonacci(let g): return g.totalSteps
        case .cellular(let g): return g.totalSteps
        }
    }

    static func sameCase(_ a: RhythmMode, _ b: RhythmMode) -> Bool {
        switch (a, b) {
        case (.manual, .manual), (.euclidean, .euclidean), (.aksak, .aksak), (.polyrhythm, .polyrhythm),
             (.phase, .phase), (.golomb, .golomb), (.drunk, .drunk), (.fibonacci, .fibonacci), (.cellular, .cellular):
            return true
        default: return false
        }
    }

    @Test("every roll keeps the mode and the pattern length", arguments: [RollKind.randomise, .mutate])
    func keepsModeAndLength(kind: RollKind) {
        var rng = SplitMix64(seed: 11)
        for snap in Self.snapshots(Self.S) {
            var current = snap
            for _ in 0..<200 {
                current = PatternRandomiser.roll(kind, current, stepCount: Self.S, using: &rng)
                #expect(Self.sameCase(current.mode, snap.mode))
                if let len = Self.length(current.mode) { #expect(len == Self.S) }
                #expect((0..<Self.S).contains(current.offset))
                if case .manual = current.mode {
                    #expect(current.steps.count == Self.S)
                    #expect(current.steps.contains(true))
                    #expect(current.offset == 0)
                }
            }
        }
    }

    @Test("randomise respects each generator's musical bounds")
    func randomiseBounds() {
        var rng = SplitMix64(seed: 12)
        for snap in Self.snapshots(Self.S) {
            for _ in 0..<200 {
                let out = PatternRandomiser.randomise(snap, stepCount: Self.S, using: &rng)
                switch out.mode {
                case .euclidean(let g): #expect((1...(Self.S - 1)).contains(g.k))
                case .aksak(let g):
                    #expect(g.groups.reduce(0, +) == Self.S)
                    #expect(g.groups.allSatisfy { $0 == 2 || $0 == 3 })
                case .polyrhythm(let g):
                    #expect(g.n1 == Self.S)
                    #expect((3...(Self.S - 1)).contains(g.n2))
                    #expect((1...(g.n1 - 1)).contains(g.k1) && (1...(g.n2 - 1)).contains(g.k2))
                case .phase(let g):
                    #expect(g.source.contains(true))
                    #expect((0..<Self.S).contains(g.offset))
                case .golomb(let g): #expect((4...8).contains(g.order))
                case .drunk(let g): #expect((0.2...0.7).contains(g.density))
                case .fibonacci(let g):
                    #expect(g.begin < g.end)
                    #expect(PatternRandomiser.fibonacciPool.contains(g.begin) && PatternRandomiser.fibonacciPool.contains(g.end))
                case .cellular(let g): #expect(PatternRandomiser.cellularRules.contains(g.rule))
                case .manual:
                    let hits = out.steps.filter { $0 }.count
                    #expect(hits >= 1 && hits <= Self.S)
                }
            }
        }
    }

    @Test("mutate makes small moves")
    func mutateSmall() {
        var rng = SplitMix64(seed: 13)
        for snap in Self.snapshots(Self.S) {
            for _ in 0..<200 {
                let out = PatternRandomiser.mutate(snap, stepCount: Self.S, using: &rng)
                switch (snap.mode, out.mode) {
                case (.euclidean(let a), .euclidean(let b)):
                    #expect(abs(a.k - b.k) <= 1)
                case (.golomb(let a), .golomb(let b)):
                    #expect(abs(a.order - b.order) <= 1 && (4...8).contains(b.order))
                case (.drunk(let a), .drunk(let b)):
                    #expect(abs(a.density - b.density) <= 0.1 + 1e-6 && (0.05...0.95).contains(b.density))
                case (.cellular, .cellular(let b)):
                    #expect([22, 45].contains(b.rule))   // neighbours of 30 in the curated list
                case (.aksak(let a), .aksak(let b)):
                    #expect(a.groups.sorted() == b.groups.sorted())
                case (.manual, .manual):
                    let flips = zip(snap.steps, out.steps).filter { $0 != $1 }.count
                    #expect((0...3).contains(flips))   // 0 only if the keep-one-hit rule re-set a flipped step
                    #expect(out.steps.contains(true))
                default: break
                }
            }
        }
    }

    @Test("tiny patterns never trap", arguments: [1, 2, 3])
    func tinyPatternsNeverTrap(S: Int) {
        var rng = SplitMix64(seed: 14)
        for snap in Self.snapshots(S) {
            for kind in [RollKind.randomise, .mutate] {
                var current = snap
                for _ in 0..<50 {
                    current = PatternRandomiser.roll(kind, current, stepCount: S, using: &rng)
                    if let len = Self.length(current.mode) { #expect(len == S) }
                }
            }
        }
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter PatternRandomiserTests`
Expected: compile failure, "cannot find 'PatternSnapshot' in scope".

- [ ] **Step 3: Implement `PatternSnapshot`**

Create `Sources/GroovyBox/Models/PatternSnapshot.swift`:

```swift
import Foundation

/// One track's pattern state as the user sees it: rhythm mode, ROTATE
/// offset, the row as shown, and the remembered Manual row. Input and
/// output of `PatternRandomiser`, the unit `RollHistory` stores, and
/// what `PatternView.restorePattern` applies.
struct PatternSnapshot: Equatable {
    var mode: RhythmMode
    var offset: Int
    var steps: [Bool]
    var manualSteps: [Bool]
}
```

- [ ] **Step 4: Implement `PatternRandomiser`**

Create `Sources/GroovyBox/Models/PatternRandomiser.swift`:

```swift
import Foundation

/// Pure randomiser for a track's pattern. Keeps the rhythm mode and the
/// pattern length; rolls the generator's own settings within musical
/// bounds (see docs/plans/2026-10-09-randomise-design.md for the table).
enum PatternRandomiser {
    /// Cellular rules that give interesting rhythms (no all-on / all-off
    /// / trivial-shift rules).
    static let cellularRules = [18, 22, 30, 45, 54, 60, 73, 90, 105, 110, 126, 150, 182]
    /// Fibonacci values a roll may pick: 0, 1, 2, 3, 5, ..., 144.
    static let fibonacciPool = Array(FibonacciGenerator.sequence.prefix(12))

    static func roll<R: RandomNumberGenerator>(
        _ kind: RollKind, _ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot {
        switch kind {
        case .mutate: return mutate(s, stepCount: stepCount, using: &rng)
        case .randomise: return randomise(s, stepCount: stepCount, using: &rng)
        }
    }

    // MARK: - Randomise

    static func randomise<R: RandomNumberGenerator>(
        _ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot {
        let n = max(1, stepCount)
        var out = s
        switch s.mode {
        case .manual:
            let density = Double.random(in: 0.20...0.45, using: &rng)
            let row = randomRow(count: n, density: density, using: &rng)
            out.steps = row
            out.manualSteps = row
            out.offset = 0
            return out
        case .euclidean:
            out.mode = .euclidean(EuclideanGenerator(k: int(1, n - 1, &rng), n: n))
        case .aksak:
            out.mode = .aksak(AksakGenerator(groups: aksakGroups(n, &rng), totalSteps: n))
        case .polyrhythm:
            let n2 = n > 3 ? int(3, n - 1, &rng) : n
            out.mode = .polyrhythm(PolyrhythmGenerator(
                k1: int(1, n - 1, &rng), n1: n, k2: int(1, n2 - 1, &rng), n2: n2))
        case .phase:
            let density = Double.random(in: 0.25...0.50, using: &rng)
            out.mode = .phase(PhaseGenerator(
                source: randomRow(count: n, density: density, using: &rng), offset: int(0, n - 1, &rng)))
        case .golomb:
            out.mode = .golomb(GolombGenerator(order: int(4, 8, &rng), totalSteps: n))
        case .drunk:
            out.mode = .drunk(DrunkGenerator(density: Float.random(in: 0.2...0.7, using: &rng), totalSteps: n))
        case .fibonacci:
            let i = int(0, fibonacciPool.count - 2, &rng)
            let j = int(i + 1, fibonacciPool.count - 1, &rng)
            out.mode = .fibonacci(FibonacciGenerator(
                begin: fibonacciPool[i], end: fibonacciPool[j], wrap: Bool.random(using: &rng), totalSteps: n))
        case .cellular:
            out.mode = .cellular(CellularGenerator(
                rule: cellularRules[int(0, cellularRules.count - 1, &rng)], totalSteps: n))
        }
        out.offset = int(0, n - 1, &rng)
        return out
    }

    // MARK: - Mutate

    static func mutate<R: RandomNumberGenerator>(
        _ s: PatternSnapshot, stepCount: Int, using rng: inout R) -> PatternSnapshot {
        let n = max(1, stepCount)
        var out = s
        switch s.mode {
        case .manual:
            let row = flip(resized(s.steps, to: n), count: int(1, min(3, n), &rng), using: &rng)
            out.steps = row
            out.manualSteps = row
            out.offset = 0
        case .euclidean(let g):
            if Bool.random(using: &rng) {
                out.mode = .euclidean(EuclideanGenerator(k: clamp(g.k + sign(&rng), 1, max(1, n - 1)), n: n))
            } else {
                out.mode = .euclidean(EuclideanGenerator(k: clamp(g.k, 1, max(1, n - 1)), n: n))
                out.offset = wrap(s.offset + sign(&rng), n)
            }
        case .aksak(let g):
            let pairs = g.groups.indices.dropLast().filter { g.groups[$0] != g.groups[$0 + 1] }
            if let i = pairs.randomElement(using: &rng) {
                var groups = g.groups
                groups.swapAt(i, i + 1)
                out.mode = .aksak(AksakGenerator(groups: groups, totalSteps: g.totalSteps))
            } else {
                out.offset = wrap(s.offset + sign(&rng), n)
            }
        case .polyrhythm(let g):
            var p = g
            if Bool.random(using: &rng) {
                p.k1 = clamp(g.k1 + sign(&rng), 1, max(1, g.n1 - 1))
            } else {
                p.k2 = clamp(g.k2 + sign(&rng), 1, max(1, g.n2 - 1))
            }
            out.mode = .polyrhythm(p)
        case .phase(let g):
            let source = flip(g.source.isEmpty ? [true] : g.source, count: 1, using: &rng)
            out.mode = .phase(PhaseGenerator(source: source, offset: wrap(g.offset + sign(&rng), source.count)))
        case .golomb(let g):
            out.mode = .golomb(GolombGenerator(order: clamp(g.order + sign(&rng), 4, 8), totalSteps: g.totalSteps))
        case .drunk(let g):
            let d = min(0.95, max(0.05, g.density + Float(sign(&rng)) * 0.1))
            out.mode = .drunk(DrunkGenerator(density: d, totalSteps: g.totalSteps))
        case .fibonacci(let g):
            let bi = nearestIndex(of: g.begin, in: fibonacciPool)
            let ei = max(bi + 1, nearestIndex(of: g.end, in: fibonacciPool))
            var step = sign(&rng)
            if bi + step < 0 || ei + step > fibonacciPool.count - 1 { step = -step }
            if bi + step >= 0, ei + step <= fibonacciPool.count - 1 {
                out.mode = .fibonacci(FibonacciGenerator(
                    begin: fibonacciPool[bi + step], end: fibonacciPool[ei + step], wrap: g.wrap, totalSteps: g.totalSteps))
            }
        case .cellular(let g):
            let i = nearestIndex(of: g.rule, in: cellularRules)
            let next = wrap(i + sign(&rng), cellularRules.count)
            out.mode = .cellular(CellularGenerator(rule: cellularRules[next], totalSteps: g.totalSteps))
        }
        return out
    }

    // MARK: - Helpers

    /// Uniform Int in lo...hi; returns lo when the range is empty, so tiny
    /// patterns never trap.
    private static func int<R: RandomNumberGenerator>(_ lo: Int, _ hi: Int, _ rng: inout R) -> Int {
        hi < lo ? lo : Int.random(in: lo...hi, using: &rng)
    }

    private static func sign<R: RandomNumberGenerator>(_ rng: inout R) -> Int {
        Bool.random(using: &rng) ? 1 : -1
    }

    private static func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(hi, max(lo, v)) }

    private static func wrap(_ v: Int, _ n: Int) -> Int { n <= 0 ? 0 : ((v % n) + n) % n }

    private static func nearestIndex(of value: Int, in list: [Int]) -> Int {
        list.indices.min { abs(list[$0] - value) < abs(list[$1] - value) } ?? 0
    }

    private static func resized(_ row: [Bool], to n: Int) -> [Bool] {
        row.count >= n ? Array(row.prefix(n)) : row + [Bool](repeating: false, count: n - row.count)
    }

    /// Each step on with probability `density`; at least one hit.
    private static func randomRow<R: RandomNumberGenerator>(count n: Int, density: Double, using rng: inout R) -> [Bool] {
        var row = (0..<n).map { _ in Double.random(in: 0..<1, using: &rng) < density }
        if !row.contains(true) { row[Int.random(in: 0..<n, using: &rng)] = true }
        return row
    }

    /// Flip `count` distinct random steps; if that leaves no hit, turn the
    /// first flipped step back on.
    private static func flip<R: RandomNumberGenerator>(_ row: [Bool], count: Int, using rng: inout R) -> [Bool] {
        var out = row
        let picks = Array(out.indices.shuffled(using: &rng).prefix(max(0, min(count, out.count))))
        for i in picks { out[i].toggle() }
        if !out.contains(true), let first = picks.first { out[first] = true }
        return out
    }

    /// Random run of 2s and 3s summing to n (n >= 2); `[n]` for n < 2.
    private static func aksakGroups<R: RandomNumberGenerator>(_ n: Int, _ rng: inout R) -> [Int] {
        guard n >= 2 else { return [n] }
        var groups: [Int] = []
        var remaining = n
        while remaining > 0 {
            switch remaining {
            case 2, 3: groups.append(remaining); remaining = 0
            case 4: groups += [2, 2]; remaining = 0
            default:
                let g = Bool.random(using: &rng) ? 2 : 3
                groups.append(g)
                remaining -= g
            }
        }
        return groups.shuffled(using: &rng)
    }
}
```

If any generator's memberwise initialiser differs from the names above (for example an explicit `init` with different labels or validation), use the real initialiser; the field values must stay as specified.

- [ ] **Step 5: Regenerate the Xcode project**

Run: `xcodegen generate`

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test --filter PatternRandomiserTests`
Expected: all pass. If `randomiseBounds` fails on Aksak for an odd S because the generator itself rejects a group layout, report it -- do not loosen the test. Then `swift test` -- all pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Models/PatternSnapshot.swift Sources/GroovyBox/Models/PatternRandomiser.swift \
  Tests/GroovyBoxTests/PatternRandomiserTests.swift GroovyBox.xcodeproj/project.pbxproj
git commit -m "feat: add PatternRandomiser for every rhythm mode" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 3: `RollHistory`

**Files:**
- Create: `Sources/GroovyBox/Models/RollHistory.swift`
- Test: `Tests/GroovyBoxTests/RollHistoryTests.swift` (create)

**Interfaces:**
- Consumes: `PatternSnapshot` (Task 2).
- Produces:
  ```swift
  @Observable final class RollHistory: @unchecked Sendable {
      static let capacity: Int   // 16
      func pushSound(_ params: [String: Double], track: String)
      func popSound(track: String) -> [String: Double]?
      func canPopSound(track: String) -> Bool
      func pushPattern(_ snapshot: PatternSnapshot, track: String)
      func popPattern(track: String) -> PatternSnapshot?
      func canPopPattern(track: String) -> Bool
      func clearSound(track: String)
      func clearAll()
  }
  ```

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/RollHistoryTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("RollHistory")
struct RollHistoryTests {
    private func snap(_ offset: Int) -> PatternSnapshot {
        PatternSnapshot(mode: .manual, offset: offset, steps: [true], manualSteps: [true])
    }

    @Test("pop returns the most recent push first")
    func lifo() {
        let h = RollHistory()
        h.pushSound(["a": 1], track: "kick")
        h.pushSound(["a": 2], track: "kick")
        #expect(h.popSound(track: "kick") == ["a": 2])
        #expect(h.popSound(track: "kick") == ["a": 1])
        #expect(h.popSound(track: "kick") == nil)
    }

    @Test("tracks and sections are independent")
    func independent() {
        let h = RollHistory()
        h.pushSound(["a": 1], track: "kick")
        h.pushPattern(snap(3), track: "kick")
        #expect(h.canPopSound(track: "snare") == false)
        #expect(h.canPopPattern(track: "snare") == false)
        #expect(h.popPattern(track: "kick") == snap(3))
        #expect(h.canPopSound(track: "kick"))
    }

    @Test("capacity 16 drops the oldest entries")
    func capacity() {
        let h = RollHistory()
        for i in 0..<20 { h.pushPattern(snap(i), track: "kick") }
        var popped: [Int] = []
        while let s = h.popPattern(track: "kick") { popped.append(s.offset) }
        #expect(RollHistory.capacity == 16)
        #expect(popped == Array((4..<20).reversed()))
    }

    @Test("clearSound leaves pattern history; clearAll clears everything")
    func clearing() {
        let h = RollHistory()
        h.pushSound(["a": 1], track: "kick")
        h.pushPattern(snap(1), track: "kick")
        h.pushSound(["a": 1], track: "snare")
        h.clearSound(track: "kick")
        #expect(h.canPopSound(track: "kick") == false)
        #expect(h.canPopPattern(track: "kick"))
        #expect(h.canPopSound(track: "snare"))
        h.clearAll()
        #expect(h.canPopPattern(track: "kick") == false)
        #expect(h.canPopSound(track: "snare") == false)
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter RollHistoryTests`
Expected: compile failure, "cannot find 'RollHistory' in scope".

- [ ] **Step 3: Implement**

Create `Sources/GroovyBox/Models/RollHistory.swift`:

```swift
import Foundation

/// Step-back history for randomise / mutate rolls: per track, one stack
/// for the sound (synth params) and one for the pattern, each holding the
/// state from before the last `capacity` rolls. In memory only.
/// Main-thread only (UI state); `@unchecked Sendable` so it can live on
/// `SequencerEngine`, like `ModulationAssignState`.
@Observable
final class RollHistory: @unchecked Sendable {
    static let capacity = 16

    private var sound: [String: [[String: Double]]] = [:]
    private var pattern: [String: [PatternSnapshot]] = [:]

    func pushSound(_ params: [String: Double], track: String) {
        sound[track, default: []].append(params)
        trim(&sound, track)
    }

    func popSound(track: String) -> [String: Double]? {
        sound[track]?.popLast()
    }

    func canPopSound(track: String) -> Bool {
        !(sound[track]?.isEmpty ?? true)
    }

    func pushPattern(_ snapshot: PatternSnapshot, track: String) {
        pattern[track, default: []].append(snapshot)
        trim(&pattern, track)
    }

    func popPattern(track: String) -> PatternSnapshot? {
        pattern[track]?.popLast()
    }

    func canPopPattern(track: String) -> Bool {
        !(pattern[track]?.isEmpty ?? true)
    }

    /// Old params do not fit a new engine; called on engine change and
    /// sound-preset load.
    func clearSound(track: String) {
        sound[track] = nil
    }

    /// Called when a pattern preset is opened.
    func clearAll() {
        sound = [:]
        pattern = [:]
    }

    private func trim<T>(_ stacks: inout [String: [T]], _ track: String) {
        if let count = stacks[track]?.count, count > Self.capacity {
            stacks[track]?.removeFirst(count - Self.capacity)
        }
    }
}
```

- [ ] **Step 4: Regenerate the Xcode project**

Run: `xcodegen generate`

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter RollHistoryTests`
Expected: 4 tests pass. Then `swift test` -- all pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Models/RollHistory.swift Tests/GroovyBoxTests/RollHistoryTests.swift GroovyBox.xcodeproj/project.pbxproj
git commit -m "feat: add RollHistory for randomise step-back" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 4: Engine and PatternView integration

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (add two methods next to `convertToManual`, ~line 164)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (property next to `modAssign` ~line 75; methods next to `setEngine` / `applySound` ~line 537-566)
- Modify: `Sources/GroovyBox/ContentView.swift` (`openPreset()`)
- Test: `Tests/GroovyBoxTests/RandomiseIntegrationTests.swift` (create)

**History clearing on launch (deliberate narrowing of the spec):** the spec also lists `SessionPersistence.restoreOrSeed`. History is always empty at launch, so no call is added there.

**Interfaces:**
- Consumes: `RollKind`, `SoundRandomiser.roll` (Task 1); `PatternSnapshot`, `PatternRandomiser.roll` (Task 2); `RollHistory` (Task 3); existing `SequencerEngine.updateSynthParams(track:params:)`, `PatternView.discreteParams(for:)`, `PatternView.stepCount`.
- Produces:
  - `PatternView.patternSnapshot(track: String) -> PatternSnapshot?`
  - `PatternView.restorePattern(track: String, _ snapshot: PatternSnapshot)`
  - `SequencerEngine.rollHistory: RollHistory`
  - `SequencerEngine.rollSound(track: String, kind: RollKind)` and `rollSound<R: RandomNumberGenerator>(track:kind:using:)`
  - `SequencerEngine.rollPattern(track: String, kind: RollKind)` and `rollPattern<R: RandomNumberGenerator>(track:kind:using:)`
  - `SequencerEngine.stepBackSound(track: String)`, `SequencerEngine.stepBackPattern(track: String)`

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/RandomiseIntegrationTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Randomise integration")
@MainActor
struct RandomiseIntegrationTests {

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        return engine
    }

    @Test("rollSound then stepBackSound restores the exact params")
    func soundRoundTrip() {
        let engine = makeEngine()
        let before = engine.patternView.params["snare"]
        var rng = SplitMix64(seed: 21)
        engine.rollSound(track: "snare", kind: .randomise, using: &rng)
        #expect(engine.patternView.params["snare"] != before)
        #expect(engine.rollHistory.canPopSound(track: "snare"))
        engine.stepBackSound(track: "snare")
        #expect(engine.patternView.params["snare"] == before)
        #expect(engine.rollHistory.canPopSound(track: "snare") == false)
    }

    @Test("rollPattern then stepBackPattern restores mode, offset and steps")
    func patternRoundTrip() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: pv.stepCount)))
        pv.setPatternOffset(track: "kick", offset: 2)
        let before = try #require(pv.patternSnapshot(track: "kick"))
        var rng = SplitMix64(seed: 22)
        for _ in 0..<3 { engine.rollPattern(track: "kick", kind: .randomise, using: &rng) }
        for _ in 0..<3 { engine.stepBackPattern(track: "kick") }
        #expect(pv.patternSnapshot(track: "kick") == before)
    }

    @Test("Back on a Manual track restores exactly the pre-roll steps")
    func manualStepBackRestoresSteps() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "clap", mode: .manual)
        pv.setStep(track: "clap", step: 1, active: true)
        pv.setStep(track: "clap", step: 6, active: true)
        let before = try #require(pv.patternSnapshot(track: "clap"))
        var rng = SplitMix64(seed: 23)
        engine.rollPattern(track: "clap", kind: .randomise, using: &rng)
        #expect(pv.patternSnapshot(track: "clap")?.steps != before.steps)
        engine.stepBackPattern(track: "clap")
        #expect(pv.patternSnapshot(track: "clap") == before)
    }

    @Test("pattern rolls keep velocities and notes")
    func rollKeepsVelocitiesAndNotes() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        let idx = try #require(pv.pending.trackIndex(for: "bass"))
        pv.setVelocity(track: "bass", step: 0, velocity: 0.3)
        let velocities = pv.pending.tracks[idx].velocities
        let notes = pv.pending.tracks[idx].notes
        var rng = SplitMix64(seed: 24)
        for kind in [RollKind.randomise, .mutate, .randomise] {
            engine.rollPattern(track: "bass", kind: kind, using: &rng)
        }
        #expect(pv.pending.tracks[idx].velocities == velocities)
        #expect(pv.pending.tracks[idx].notes == notes)
    }

    @Test("a roll on one track leaves other tracks alone")
    func otherTracksUntouched() {
        let engine = makeEngine()
        let pv = engine.patternView
        let kickParams = pv.params["kick"]
        let kickSnap = pv.patternSnapshot(track: "kick")
        var rng = SplitMix64(seed: 25)
        engine.rollSound(track: "snare", kind: .randomise, using: &rng)
        engine.rollPattern(track: "snare", kind: .randomise, using: &rng)
        #expect(pv.params["kick"] == kickParams)
        #expect(pv.patternSnapshot(track: "kick") == kickSnap)
    }

    @Test("note_hz, engine and FX are never changed by a sound roll")
    func soundRollScope() {
        let engine = makeEngine()
        let pv = engine.patternView
        let engineName = pv.engineName(for: "bass")
        let fx = pv.trackFX("bass")
        let noteHz = pv.params["bass"]?["note_hz"]
        var rng = SplitMix64(seed: 26)
        engine.rollSound(track: "bass", kind: .randomise, using: &rng)
        #expect(pv.engineName(for: "bass") == engineName)
        #expect(pv.trackFX("bass") == fx)
        #expect(pv.params["bass"]?["note_hz"] == noteHz)
    }

    @Test("history clears on engine change, sound load and preset open")
    func historyClearedOnEngineChangeAndLoads() throws {
        let engine = makeEngine()
        var rng = SplitMix64(seed: 27)
        engine.rollSound(track: "kick", kind: .mutate, using: &rng)
        engine.rollPattern(track: "kick", kind: .mutate, using: &rng)
        let other = try #require(SynthEngines.all.first { $0.name != engine.patternView.engineName(for: "kick") })
        engine.setEngine(track: "kick", engine: other)
        #expect(engine.rollHistory.canPopSound(track: "kick") == false)
        #expect(engine.rollHistory.canPopPattern(track: "kick"))

        engine.rollSound(track: "kick", kind: .mutate, using: &rng)
        let sound = SoundPreset(name: "X", engineName: other.name, synthParams: [:], fx: TrackFXUIState())
        engine.applySound(sound, to: "kick")
        #expect(engine.rollHistory.canPopSound(track: "kick") == false)
    }
}
```

`setVelocity(track:step:velocity:)`, `setStep(track:step:active:)`, `setPatternOffset(track:offset:)`, `setRhythmMode(track:mode:)` and `engineName(for:)` exist on `PatternView` today; if a label differs, match the real one. `pv.pending` is readable (`private(set)`).

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter RandomiseIntegrationTests`
Expected: compile failure ("value of type 'SequencerEngine' has no member 'rollSound'").

- [ ] **Step 3: PatternView snapshot / restore**

In `Sources/GroovyBox/Sequencer/PatternView.swift`, below `convertToManual(track:)`:

```swift
    /// Current pattern state of `track`, for randomise rolls and Back.
    func patternSnapshot(track: String) -> PatternSnapshot? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        let t = pending.tracks[idx]
        return PatternSnapshot(mode: t.rhythmMode, offset: t.patternOffset,
                               steps: t.steps, manualSteps: t.manualSteps)
    }

    /// Apply a pattern snapshot to `track`: generator modes regenerate
    /// their steps; Manual writes the snapshot's row directly. Writes the
    /// fields itself because `setRhythmMode(.manual)` on a Manual track
    /// would overwrite `manualSteps` with the current row. Velocities and
    /// notes are left alone.
    func restorePattern(track: String, _ snapshot: PatternSnapshot) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let wasMultiStem = isMultiStem(trackIndex: idx)
        let n = pending.stepCount
        pending.tracks[idx].manualSteps = resizedRow(snapshot.manualSteps, to: n)
        pending.tracks[idx].rhythmMode = snapshot.mode
        pending.tracks[idx].patternOffset = max(0, min(n - 1, snapshot.offset))
        if case .manual = snapshot.mode {
            pending.tracks[idx].steps = resizedRow(snapshot.steps, to: n)
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
            needsSwap = true
            if wasMultiStem { onDriftInputsChanged?(track) }
        } else {
            regenerateSteps(trackIndex: idx)
        }
    }

    private func resizedRow(_ row: [Bool], to n: Int) -> [Bool] {
        row.count >= n ? Array(row.prefix(n)) : row + [Bool](repeating: false, count: n - row.count)
    }
```

If PatternView already has an equivalent internal resize helper (a recent change made `resized(_:to:default:)` internal on `SequencerPattern`), use it instead of adding `resizedRow`.

- [ ] **Step 4: SequencerEngine roll / step-back and history clearing**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, next to `let modAssign = ModulationAssignState()`:

```swift
    /// Step-back history for randomise / mutate rolls (UI state).
    let rollHistory = RollHistory()
```

Below `applySound(_:to:)`:

```swift
    // MARK: - Randomise / mutate

    /// Roll the synth params of `track`. Engine, FX, level and pan are
    /// untouched; the previous params go onto the sound history.
    func rollSound(track: String, kind: RollKind) {
        var rng = SystemRandomNumberGenerator()
        rollSound(track: track, kind: kind, using: &rng)
    }

    func rollSound<R: RandomNumberGenerator>(track: String, kind: RollKind, using rng: inout R) {
        guard let params = patternView.params[track], !params.isEmpty else { return }
        let rolled = SoundRandomiser.roll(kind, params: params,
                                          ranges: patternView.paramRanges[track] ?? [:],
                                          discrete: patternView.discreteParams(for: track),
                                          using: &rng)
        rollHistory.pushSound(params, track: track)
        updateSynthParams(track: track, params: rolled)
    }

    func stepBackSound(track: String) {
        guard let params = rollHistory.popSound(track: track) else { return }
        updateSynthParams(track: track, params: params)
    }

    /// Roll the pattern of `track` within its current rhythm mode; the
    /// pattern length never changes.
    func rollPattern(track: String, kind: RollKind) {
        var rng = SystemRandomNumberGenerator()
        rollPattern(track: track, kind: kind, using: &rng)
    }

    func rollPattern<R: RandomNumberGenerator>(track: String, kind: RollKind, using rng: inout R) {
        guard let snapshot = patternView.patternSnapshot(track: track) else { return }
        let rolled = PatternRandomiser.roll(kind, snapshot, stepCount: patternView.stepCount, using: &rng)
        rollHistory.pushPattern(snapshot, track: track)
        patternView.restorePattern(track: track, rolled)
    }

    func stepBackPattern(track: String) {
        guard let snapshot = rollHistory.popPattern(track: track) else { return }
        patternView.restorePattern(track: track, snapshot)
    }
```

In `setEngine(track:engine:)`, add as the first line: `rollHistory.clearSound(track: track)`.
In `applySound(_:to:)`, directly before `return true`: `rollHistory.clearSound(track: track)`.

In `ContentView.openPreset()`, after `engine.applyAllTrackFX()`: `engine.rollHistory.clearAll()`.

Add a one-line test for the preset path to `historyClearedOnEngineChangeAndLoads` only if `openPreset` is reachable from tests -- it is a private view method, so it is not; the `clearAll` behaviour itself is covered in `RollHistoryTests`.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter "RandomiseIntegrationTests|RollHistoryTests|PatternRandomiserTests|SoundRandomiserTests"`
Expected: all pass. Then `swift test` -- all pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Sequencer/PatternView.swift Sources/GroovyBox/Sequencer/SequencerEngine.swift \
  Sources/GroovyBox/ContentView.swift Tests/GroovyBoxTests/RandomiseIntegrationTests.swift
git commit -m "feat: roll and step back a track's sound and pattern" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 5: Buttons in the editor

**Files:**
- Create: `Sources/GroovyBox/Views/RollButtons.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift` (pulldown row: `HStack { rhythmMenu; engineMenu; SoundPresetMenu(...); Spacer() }`, ~line 184-189)
- Modify: `docs/UI_GUIDELINES.md` (section that documents the RHYTHM / ENGINE / SOUND pulldowns)

**Interfaces:**
- Consumes: `SequencerEngine.rollSound(track:kind:)`, `rollPattern(track:kind:)`, `stepBackSound(track:)`, `stepBackPattern(track:)`, `rollHistory.canPopSound(track:)`, `rollHistory.canPopPattern(track:)` (Task 4).
- Produces: `RollButtons(subject: String, canStepBack: Bool, rollDisabled: Bool, onMutate: () -> Void, onRandomise: () -> Void, onBack: () -> Void)`.

- [ ] **Step 1: Implement `RollButtons`**

Create `Sources/GroovyBox/Views/RollButtons.swift`:

```swift
import SwiftUI

/// Mutate / Randomise / Back icon cluster placed directly after the
/// pulldown it acts on (RHYTHM -> pattern, ENGINE -> sound).
struct RollButtons: View {
    /// "pattern" or "sound" -- used in tooltips and accessibility labels.
    let subject: String
    let canStepBack: Bool
    let rollDisabled: Bool
    let onMutate: () -> Void
    let onRandomise: () -> Void
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            iconButton("wand.and.stars", label: "Mutate \(subject)", action: onMutate)
                .disabled(rollDisabled)
            iconButton("dice", label: "Randomise \(subject)", action: onRandomise)
                .disabled(rollDisabled)
            iconButton("arrow.uturn.backward",
                       label: "Back to previous \(subject) (undoes later edits too)",
                       action: onBack)
                .disabled(!canStepBack)
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel(label)
        .tooltip(label)
    }
}
```

- [ ] **Step 2: Place the clusters in `EditorPanel`**

Replace the pulldown row with:

```swift
            HStack(spacing: 8) {
                rhythmMenu
                RollButtons(
                    subject: "pattern",
                    canStepBack: engine.rollHistory.canPopPattern(track: selectedTrack),
                    rollDisabled: false,
                    onMutate: { engine.rollPattern(track: selectedTrack, kind: .mutate) },
                    onRandomise: { engine.rollPattern(track: selectedTrack, kind: .randomise) },
                    onBack: { engine.stepBackPattern(track: selectedTrack) })
                engineMenu
                RollButtons(
                    subject: "sound",
                    canStepBack: engine.rollHistory.canPopSound(track: selectedTrack),
                    rollDisabled: (patternView.params[selectedTrack] ?? [:]).isEmpty,
                    onMutate: { engine.rollSound(track: selectedTrack, kind: .mutate) },
                    onRandomise: { engine.rollSound(track: selectedTrack, kind: .randomise) },
                    onBack: { engine.stepBackSound(track: selectedTrack) })
                SoundPresetMenu(engine: engine, track: selectedTrack)
                Spacer()
            }
```

If the row overflows at the minimum window width (1080 pt, see `ContentView` `.frame(minWidth:)`), report it -- do not shrink the pulldowns.

- [ ] **Step 3: UI_GUIDELINES**

In `docs/UI_GUIDELINES.md`, in the paragraph about the RHYTHM / ENGINE / SOUND pulldown row, add:

```markdown
**Action cluster after a pulldown.** Icon-only actions that act on what a pulldown selects sit directly after that pulldown, spacing 4 inside the cluster (the row's spacing 8 separates clusters): `.bordered`, `.controlSize(.small)`, SF Symbol, a `.tooltip` and an `accessibilityLabel` that say what the action does. Example: `RollButtons` -- Mutate (`wand.and.stars`), Randomise (`dice`), Back (`arrow.uturn.backward`) after RHYTHM (pattern) and after ENGINE (sound).
```

- [ ] **Step 4: Regenerate, build and test**

Run: `xcodegen generate`, then `swift build`, then `swift test`.
Expected: build succeeds with no new warnings; all tests pass.

- [ ] **Step 5: Manual check in the app**

Run `swift run`, open the editor on SNARE:
1. Mutate sound x5: each click sounds related to the previous; Back x5 returns to the original sound.
2. Randomise sound x10: note any engine whose results are often near-silent (spec "Risk").
3. RHYTHM Euclidean: Mutate pattern / Randomise pattern change the hits; the pattern length stays the same; Back restores.
4. Switch to Manual, paint a few steps, Randomise pattern, Back: your painted steps are back.
5. Change ENGINE: sound Back becomes disabled.
Report what you saw per step; if you cannot run the app, say so explicitly.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/RollButtons.swift Sources/GroovyBox/Views/EditorPanel.swift \
  docs/UI_GUIDELINES.md GroovyBox.xcodeproj/project.pbxproj
git commit -m "feat: mutate, randomise and back buttons in the editor" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 6: Docs

**Files:**
- Modify: `README.md` (`## Features`)
- Modify: `TODO.md` (v0.9 "Beta feedback batch (2026-10-09, tester A)")
- Modify: `docs/plans/2026-10-09-randomise-design.md` (status line)

- [ ] **Step 1: README**

Under `## Features`, after the Sound presets bullet, in the same style:

```markdown
- **Mutate, randomise, back** -- per track, nudge or re-roll the sound (synth parameters) or the pattern (the rhythm generator's settings) from buttons next to ENGINE and RHYTHM; Back steps through the last 16 rolls.
```

- [ ] **Step 2: TODO.md**

In the tester-A batch, change the randomise line to done, keeping its text and appending:

```markdown
 As built (2026-10-09): Mutate / Randomise / Back after RHYTHM (pattern) and ENGINE (sound), selected track only, 16-step history per section. Spec: `docs/plans/2026-10-09-randomise-design.md`.
```

- [ ] **Step 3: Spec status**

Change `Status: approved in conversation, awaiting spec review` to `Status: implemented 2026-10-09 (plan: docs/plans/2026-10-09-randomise-plan.md)`.

- [ ] **Step 4: Commit**

```bash
git add README.md TODO.md docs/plans/2026-10-09-randomise-design.md
git commit -m "docs: document mutate, randomise and back" \
  -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```
