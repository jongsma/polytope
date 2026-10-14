# LFO panel redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the form controls at the top of the LFO detail panel with shape icon buttons, rate and phase knobs, and a read-only live display showing the LFO's output over one bar.

**Architecture:**
- A pure function, `LFOPreview.curve`, computes the curve from the same shape evaluator the audio thread uses, so the display cannot drift from the sound.
- A lock-free `LFOMonitorState`, written once per audio block like `ModulationMonitorState`, gives the UI each LFO's live phase and the position in the bar.
- The panel's top half is rebuilt from `KnobView`s, a new shape picker and a new display view. The bindings list is untouched.

**Tech Stack:** Swift 6, SwiftUI (`@Observable`, `TimelineView`, `Canvas`/`Path`), Swift Testing, SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-10-14-lfo-panel-redesign-design.md` (approved 2026-10-14).

## Global Constraints

- Branch `feat/lfo-panel-redesign`, cut from `main` (spec commit d4ba84d). Never push. Never touch the upstream remote.
- macOS 14+, Swift 6, no external dependencies.
- **Audio thread:** nothing in `sequencerRender` may allocate, lock or bridge to Objective-C. New audio-thread code uses only aligned `Double` stores into storage allocated at init.
- **Presets and sessions unchanged:** `LFO.rateHz`, `division`, `rateMode`, `phaseOffset`, `shape`, `polarity` and `bindings` keep their fields, ranges and coding. Existing `.groovy` files load as before.
- **Fonts and colour:**
  - fonts via `.font(.mono(...))`;
  - new views read colours from `@Environment(\.theme)` or semantic system colours;
  - LFO knobs use `Color.accentColor` (LFOs have no colour of their own).
- **Reuse:** all three knobs are `KnobView`.
- **The display is read-only:** no gestures on it.
- **Display window:** exactly one bar (4 beats), no zoom, at any rate.
- **Naming:** "Polytope" in user-facing text, "GroovyBox" in code. No emojis.
- **Commits:** prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `chore:`, with a first line under 70 characters, ending with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
  `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`
- **Test commands:**
  - `swift build`;
  - `swift test --filter <TypeName>`: the filter matches type names such as `LFOPreviewTests`, not `@Suite` display names;
  - the full `swift test` before each commit: look for `Test run with N tests in M suites passed`; the second, 1-test line is the bench target;
  - the Xcode check: `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build`.
- **New Swift files:**
  - SwiftPM picks them up automatically.
  - The Xcode target compiles `Sources/GroovyBox` by folder, so run `xcodegen generate` after adding files, and commit `GroovyBox.xcodeproj` if it changes.

## Rulings made while planning

- **P1. No allocation test for the monitor.** The spec asks for a test that monitor writes don't allocate, but the Swift side has no allocation counter: the existing counter is the C++ `gdsp` one. `LFOMonitorState.publish` mirrors `ModulationMonitorState.publish`, which has no allocation test either. The no-allocation property is checked in review: storage is allocated in `init`, and `publish` makes only element stores and reads of the LFO class instances.
- **P2. A bar is 16 steps counted from the pattern start.** `stepSamples` is a sixteenth note: `60 / bpm / 4` seconds. A pattern whose length is not a multiple of 16 restarts the bar when it loops, matching where its loop restarts.
- **P3. Both monitor values are end-of-block.** `LFO.tick` advances the whole block before returning, so the published phase is the end-of-block phase. The bar position is read after pass 1, also at end of block. The display can therefore lag by one block (about 12 ms) at most.
- **P4. `KnobView` gains `detents: Int?`.** When set, arrow keys move by exactly one detent, and drags and double-click land on detents. Without it, a 0...7 knob would round 0.01-wide arrow nudges back to the same value, so arrow keys would do nothing.
- **P5. Free rate knob mapping.**
  - The knob's normalised position `n` maps to `0.05 * 400^n` Hz, so each octave gets the same travel.
  - The knob binds to `n` with range `0...1`, and shows Hz through `displayLabel`.
  - Double-click reset (`n = 0.5`) lands on exactly 1 Hz, the LFO default.
- **P6. The panel's minimum width grows from 480 to 560 pt** (`RoutingWindowView`), so the control row fits: five 38 pt shape buttons, the BI/UNI control, two knob slots plus their halo padding, and the SYNC chip.
- **P7. The S&H staircase is anchored to the bar start.** Step levels come from a fixed seed indexed by cycle number counted from the bar start, so the example does not jump each time the live phase wraps.

## Review Focus

1. **Patterns not 16 steps long** (12 or 24 steps): the bar position stays in `0..<1`, the playhead wraps at the loop, and nothing crashes (ruling P2). Test in Task 2.
2. **Before the first block, and when stopped:** step -1 and stepSamples 0 give bar position 0, not a division by zero or NaN. Test in Task 2.
3. **Very slow tempos with fast free rates:** at 20 Hz and 40 BPM a bar holds 120 cycles. The curve keeps its fixed point count, every value is finite, and an invalid tempo (0 or NaN) gives 0 cycles instead of NaN. Test in Task 1.
4. **Out-of-range free rates from old presets:** for example a `rateHz` of 0.01 or 50. The knob mapping clamps to the ends instead of producing a position outside `0...1`, and the label still reads a sane value. Test in Task 3.
5. **Sync knob always lands on a real division:** dragging, arrow keys and double-click never write a non-integer index. Switching sync off and on keeps both the Hz value and the division. Tests in Task 3.

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` (modify) | `LFOShape.output(phase:held:)`, the one shape evaluator; `LFO.shapeOutput` calls it. |
| `Sources/GroovyBox/DSP/LFOPreview.swift` (create) | Pure curve for the display: `cyclesPerBar`, `curve`, `sampleHoldExample`. |
| `Sources/GroovyBox/Models/LFOMonitorState.swift` (create) | Lock-free live phases and bar position for the UI; `barPosition(step:sampleInStep:stepSamples:)`. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `SequencerEngine.swift` (modify) | Own and publish the monitor once per block. |
| `Sources/GroovyBox/Views/KnobView.swift` (modify) | `detents`, `static func nudged(norm:amount:detents:)`. |
| `Sources/GroovyBox/Views/Routing/LFORateMapping.swift` (create) | Hz to knob position, and division to index. |
| `Sources/GroovyBox/Views/Routing/LFOShapePicker.swift` (create) | Five icon buttons; icons drawn from `LFOShape.output`. |
| `Sources/GroovyBox/Views/Routing/LFOWaveDisplay.swift` (create) | Read-only one-bar display with playhead. |
| `Sources/GroovyBox/Views/Routing/LFODetailView.swift` (modify) | New top half: header, display, control row. |
| `Sources/GroovyBox/Views/Routing/RoutingWindowView.swift` (modify) | `minWidth` 560 (P6). |
| `Tests/GroovyBoxTests/LFOPreviewTests.swift`, `LFOMonitorStateTests.swift`, `LFORateMappingTests.swift` (create); `KnobKeyboardTests.swift` (modify) | Tests. |
| Docs (Task 4) | `docs/UI_GUIDELINES.md`, `README.md`, `TODO.md`, `docs/testing.md`, the spec's status. |

---

### Task 1: Shared shape evaluator and the preview curve

**Files:**
- Modify: `Sources/GroovyBox/DSP/LFO.swift` (`shapeOutput`, around line 289)
- Create: `Sources/GroovyBox/DSP/LFOPreview.swift`
- Test: `Tests/GroovyBoxTests/LFOPreviewTests.swift`

**Interfaces:**
- Consumes: `LFOShape`, `LFOPolarity`, `LFORateMode`, `LFODivision.cyclesPerBeat`, `LFO.tick` (all in `LFO.swift`).
- Produces:
  - `extension LFOShape { func output(phase: Double, held: Double) -> Double }`: bipolar -1...1; `held` is used only by `.sampleHold`.
  - `enum LFOPreview`, containing:
    - `static let pointCount = 512`
    - `static func cyclesPerBar(rateMode: LFORateMode, rateHz: Double, division: LFODivision, bpm: Double) -> Double`
    - `static func curve(shape: LFOShape, polarity: LFOPolarity, phaseOffset: Double, cyclesPerBar: Double, phaseAtPlayhead: Double, playhead: Double, points: Int = pointCount) -> [Double]`. It returns `points` values at x = i / (points - 1) across the bar: BI values in -1...1, UNI values in 0...1.
    - `static func sampleHoldExample(_ k: Int) -> Double`, deterministic, in -1...1.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/LFOPreviewTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO preview curve")
struct LFOPreviewTests {

    /// Cycles in a curve: count rising zero crossings of a bipolar sine.
    private func risingCrossings(_ v: [Double]) -> Int {
        zip(v, v.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
    }

    @Test("synced cycles per bar do not depend on tempo")
    func syncedCycles() {
        #expect(LFOPreview.cyclesPerBar(rateMode: .sync, rateHz: 1, division: .quarter, bpm: 120) == 4)
        #expect(LFOPreview.cyclesPerBar(rateMode: .sync, rateHz: 1, division: .bars1, bpm: 90) == 1)
        #expect(LFOPreview.cyclesPerBar(rateMode: .sync, rateHz: 1, division: .bars4, bpm: 200) == 0.25)
        #expect(LFOPreview.cyclesPerBar(rateMode: .sync, rateHz: 1, division: .thirtySecond, bpm: 60) == 32)
    }

    @Test("free cycles per bar = rateHz x bar seconds; invalid tempo gives 0")
    func freeCycles() {
        #expect(LFOPreview.cyclesPerBar(rateMode: .free, rateHz: 1, division: .quarter, bpm: 120) == 2)
        #expect(LFOPreview.cyclesPerBar(rateMode: .free, rateHz: 20, division: .quarter, bpm: 40) == 120)
        #expect(LFOPreview.cyclesPerBar(rateMode: .free, rateHz: 1, division: .quarter, bpm: 0) == 0)
        #expect(LFOPreview.cyclesPerBar(rateMode: .free, rateHz: 1, division: .quarter, bpm: .nan) == 0)
    }

    @Test("a 1/4 sine draws four cycles in the bar")
    func fourCycles() {
        let v = LFOPreview.curve(shape: .sine, polarity: .bipolar, phaseOffset: 0.5,
                                 cyclesPerBar: 4, phaseAtPlayhead: 0, playhead: 0, points: 4001)
        // Phase offset 0.5 starts the sine at 0 going down, so each cycle
        // has exactly one rising crossing inside the bar.
        #expect(risingCrossings(v) == 4)
    }

    @Test("BI spans -1...1, UNI spans 0...1 with the same shape")
    func polarityRange() {
        let bi = LFOPreview.curve(shape: .triangle, polarity: .bipolar, phaseOffset: 0,
                                  cyclesPerBar: 1, phaseAtPlayhead: 0, playhead: 0, points: 1001)
        let uni = LFOPreview.curve(shape: .triangle, polarity: .unipolar, phaseOffset: 0,
                                   cyclesPerBar: 1, phaseAtPlayhead: 0, playhead: 0, points: 1001)
        #expect(abs(bi.min()! + 1) < 1e-9 && abs(bi.max()! - 1) < 1e-9)
        #expect(abs(uni.min()!) < 1e-9 && abs(uni.max()! - 1) < 1e-9)
        for (b, u) in zip(bi, uni) { #expect(abs((b + 1) / 2 - u) < 1e-12) }
    }

    @Test("phase offset shifts the curve by that fraction of a cycle")
    func phaseShift() {
        let a = LFOPreview.curve(shape: .saw, polarity: .bipolar, phaseOffset: 0.25,
                                 cyclesPerBar: 1, phaseAtPlayhead: 0, playhead: 0, points: 401)
        let b = LFOPreview.curve(shape: .saw, polarity: .bipolar, phaseOffset: 0,
                                 cyclesPerBar: 1, phaseAtPlayhead: 0.25, playhead: 0, points: 401)
        #expect(a == b)
        #expect(abs(a[0] - LFOShape.saw.output(phase: 0.25, held: 0)) < 1e-12)
    }

    @Test("the value at the playhead is the LFO output at the live phase")
    func playheadAlignment() {
        let points = 1001
        let playhead = 0.6   // x of sample 600
        for shape in [LFOShape.sine, .triangle, .saw, .square] {
            let v = LFOPreview.curve(shape: shape, polarity: .bipolar, phaseOffset: 0.1,
                                     cyclesPerBar: 3, phaseAtPlayhead: 0.37, playhead: playhead,
                                     points: points)
            let expected = shape.output(phase: (0.37 + 0.1).truncatingRemainder(dividingBy: 1), held: 0)
            #expect(abs(v[600] - expected) < 1e-9, "\(shape)")
        }
    }

    @Test("the shared evaluator matches LFO.tick for every shape")
    func shapeParity() {
        for shape in [LFOShape.sine, .triangle, .saw, .square] {
            for p in stride(from: 0.0, to: 1.0, by: 0.0625) {
                let lfo = LFO(enabled: true, rateHz: 1, shape: shape, phase: p, sampleHoldValue: 0)
                let tick = lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)
                #expect(tick == Float(shape.output(phase: p, held: 0)), "\(shape) at \(p)")
            }
        }
        let sh = LFO(enabled: true, rateHz: 1, shape: .sampleHold, phase: 0.3, sampleHoldValue: 0.42)
        #expect(sh.tick(frames: 0, sampleRate: 44100, bpm: 120) == Float(LFOShape.sampleHold.output(phase: 0.3, held: Double(Float(0.42)))))
    }

    @Test("S&H example is deterministic, one level per cycle, stable as the live phase wraps")
    func sampleHold() {
        #expect(LFOPreview.sampleHoldExample(3) == LFOPreview.sampleHoldExample(3))
        #expect((0..<64).allSatisfy { abs(LFOPreview.sampleHoldExample($0)) <= 1 })
        let v = LFOPreview.curve(shape: .sampleHold, polarity: .bipolar, phaseOffset: 0,
                                 cyclesPerBar: 4, phaseAtPlayhead: 0, playhead: 0, points: 401)
        // Four flat steps: at most 4 changes of value across the bar (the
        // last point, x = 1, already starts the next cycle).
        let changes = zip(v, v.dropFirst()).filter { $0 != $1 }.count
        #expect(changes >= 1 && changes <= 4)
        // The same bar seen with the playhead later and the live phase
        // wrapped (0.75 at playhead 3/16 -> 0.0 at playhead 1/4, at 4
        // cycles per bar) draws the same staircase (ruling P7). The values
        // are exact in binary, so the bar start is exactly 0 and then -1.
        let before = LFOPreview.curve(shape: .sampleHold, polarity: .bipolar, phaseOffset: 0,
                                      cyclesPerBar: 4, phaseAtPlayhead: 0.75, playhead: 0.1875, points: 401)
        let after = LFOPreview.curve(shape: .sampleHold, polarity: .bipolar, phaseOffset: 0,
                                     cyclesPerBar: 4, phaseAtPlayhead: 0.0, playhead: 0.25, points: 401)
        #expect(before == after)
    }

    @Test("stopped: with the playhead at 0 the curve starts at the given phase")
    func stopped() {
        let v = LFOPreview.curve(shape: .triangle, polarity: .bipolar, phaseOffset: 0,
                                 cyclesPerBar: 2, phaseAtPlayhead: 0.25, playhead: 0, points: 101)
        #expect(abs(v[0] - LFOShape.triangle.output(phase: 0.25, held: 0)) < 1e-12)
    }

    @Test("dense or degenerate input keeps a fixed, finite point count (Review Focus 3)")
    func boundedAndFinite() {
        for c in [0.0, 0.1, 120.0, 1e6] {
            let v = LFOPreview.curve(shape: .sine, polarity: .unipolar, phaseOffset: 0.9,
                                     cyclesPerBar: c, phaseAtPlayhead: 0.5, playhead: 0.9)
            #expect(v.count == LFOPreview.pointCount)
            #expect(v.allSatisfy { $0.isFinite })
        }
        let nan = LFOPreview.curve(shape: .sine, polarity: .bipolar, phaseOffset: 0,
                                   cyclesPerBar: .nan, phaseAtPlayhead: 0, playhead: 0)
        #expect(nan.allSatisfy { $0.isFinite })
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | grep -E "error" | head -5`
Expected: errors such as `cannot find 'LFOPreview' in scope` and `value of type 'LFOShape' has no member 'output'`.

- [ ] **Step 3: Shared evaluator**

In `Sources/GroovyBox/DSP/LFO.swift`, add after the `LFOShape` enum:

```swift
extension LFOShape {
    /// Bipolar output (-1...1) at `phase` in 0..<1. The one evaluator for
    /// both the audio thread (`LFO.tick`) and the panel preview, so the
    /// display cannot drift from the sound. `held` is the current
    /// sample-and-hold level, used only by `.sampleHold`.
    func output(phase: Double, held: Double) -> Double {
        switch self {
        case .sine:       return sin(phase * 2 * .pi)
        case .triangle:   return 4 * abs(phase - 0.5) - 1
        case .saw:        return 2 * phase - 1
        case .square:     return phase < 0.5 ? -1 : 1
        case .sampleHold: return held
        }
    }
}
```

Replace the body of `LFO.shapeOutput(phase:)`:

```swift
    private func shapeOutput(phase: Double) -> Float {
        Float(shape.output(phase: phase, held: Double(sampleHoldValue)))
    }
```

This is bit-identical: every case used to compute in `Double` and convert once to `Float`, and `Float(Double(x))` equals `x` for the held `Float`.

- [ ] **Step 4: The preview**

Create `Sources/GroovyBox/DSP/LFOPreview.swift`:

```swift
import Foundation

/// The LFO panel's display curve: the LFO's output over one bar (4 beats)
/// at the current tempo. Pure, so it is tested without UI. Uses the same
/// `LFOShape.output` the audio thread uses.
enum LFOPreview {
    /// Fixed sample count, whatever the rate, so the draw cost is bounded.
    static let pointCount = 512

    /// LFO cycles in one bar. Synced rates do not depend on tempo; a free
    /// rate fills `rateHz * barSeconds`. Invalid tempos give 0.
    static func cyclesPerBar(rateMode: LFORateMode, rateHz: Double,
                             division: LFODivision, bpm: Double) -> Double {
        switch rateMode {
        case .sync:
            return 4 * division.cyclesPerBeat
        case .free:
            guard bpm.isFinite, bpm > 0, rateHz.isFinite else { return 0 }
            return rateHz * 4 * 60 / bpm
        }
    }

    /// `points` values at x = i / (points - 1) across the bar. BI values
    /// are -1...1, UNI values 0...1 (as `LFOPolarity.unipolar` maps the
    /// output). `phaseAtPlayhead` is the LFO's raw phase (before
    /// `phaseOffset`) at bar position `playhead` (0..<1); when stopped,
    /// pass the current phase and playhead 0.
    static func curve(shape: LFOShape, polarity: LFOPolarity, phaseOffset: Double,
                      cyclesPerBar: Double, phaseAtPlayhead: Double, playhead: Double,
                      points: Int = pointCount) -> [Double] {
        let n = max(2, points)
        let c = cyclesPerBar.isFinite ? max(0, cyclesPerBar) : 0
        let p0 = phaseAtPlayhead.isFinite ? phaseAtPlayhead : 0
        let off = phaseOffset.isFinite ? phaseOffset : 0
        let ph = playhead.isFinite ? playhead : 0
        // Unwrapped phase at the bar start, before the offset.
        let barStart = p0 - ph * c
        let barStartWhole = barStart.rounded(.down)
        var out = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let x = Double(i) / Double(n - 1)
            let u = barStart + x * c + off
            var frac = u - u.rounded(.down)
            if frac >= 1 { frac = 0 }   // guards rounding at huge u
            let held: Double
            if shape == .sampleHold {
                // Cycle index counted from the bar start (ruling P7), so
                // the staircase does not jump when the live phase wraps.
                let k = (u - barStartWhole).rounded(.down)
                held = sampleHoldExample(k.isFinite && abs(k) < 1e15 ? Int(k) : 0)
            } else {
                held = 0
            }
            let v = shape.output(phase: frac, held: held)
            out[i] = polarity == .unipolar ? (v + 1) / 2 : v
        }
        return out
    }

    /// Illustrative S&H level for cycle `k`: a fixed SplitMix64 hash, so
    /// the example is deterministic. The real values are random.
    static func sampleHoldExample(_ k: Int) -> Double {
        var z = UInt64(bitPattern: Int64(k)) &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53) * 2 - 1
    }
}
```

- [ ] **Step 5: Run the tests**

Run: `swift test --filter LFOPreviewTests`, then `swift test --filter LFOTests`.
Expected: both pass. `LFOTests` proves `LFO.tick` is unchanged.

- [ ] **Step 6: Full suite, Xcode, commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodegen generate
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: LFO preview curve on the shared shape evaluator"
```

---

### Task 2: Live LFO phase and bar position for the UI

**Files:**
- Create: `Sources/GroovyBox/Models/LFOMonitorState.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (`sequencerRender` signature around line 286, and the end of pass 1), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (property near `modMonitor` at line 83, and the call at about line 236)
- Test: `Tests/GroovyBoxTests/LFOMonitorStateTests.swift`

**Interfaces:**
- Consumes: `LFO.phase`, `SequencerPosition` (`step`, `sampleInStep`, `stepSamples`).
- Produces:
  - `final class LFOMonitorState: @unchecked Sendable`, containing:
    - `static let lfoCount = 4`
    - `func publish(lfos: [LFO], barPosition: Double)` (audio thread)
    - `func phase(lfo: Int) -> Double` (0 for an invalid index)
    - `var barPosition: Double { get }`
    - `static func barPosition(step: Int, sampleInStep: Int, stepSamples: Int) -> Double`
  - `SequencerEngine.lfoMonitor: LFOMonitorState`.
  - `sequencerRender(..., lfoMonitor: LFOMonitorState? = nil)`, added as the last parameter, so the test and bench call sites compile unchanged.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/LFOMonitorStateTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("LFOMonitorState")
struct LFOMonitorStateTests {

    @Test("publish copies each LFO's raw phase and the bar position")
    func publishRoundTrip() {
        let mon = LFOMonitorState()
        let lfos = (0..<4).map { LFO(phase: Double($0) * 0.2 + 0.1) }
        lfos[2].phaseOffset = 0.5   // the raw phase is published, not the offset one
        mon.publish(lfos: lfos, barPosition: 0.375)
        for i in 0..<4 { #expect(mon.phase(lfo: i) == Double(i) * 0.2 + 0.1) }
        #expect(mon.barPosition == 0.375)
    }

    @Test("defaults are zero; invalid indices read 0")
    func defaults() {
        let mon = LFOMonitorState()
        #expect(mon.barPosition == 0)
        #expect(mon.phase(lfo: 0) == 0)
        #expect(mon.phase(lfo: -1) == 0)
        #expect(mon.phase(lfo: 4) == 0)
    }

    @Test("more LFOs than slots: extra ones are ignored, no crash")
    func extraLFOs() {
        let mon = LFOMonitorState()
        mon.publish(lfos: (0..<6).map { _ in LFO(phase: 0.5) }, barPosition: 0)
        #expect(mon.phase(lfo: 3) == 0.5)
    }

    @Test("bar position: 16 sixteenth steps per bar")
    func barPositionSteps() {
        #expect(LFOMonitorState.barPosition(step: 0, sampleInStep: 0, stepSamples: 100) == 0)
        #expect(LFOMonitorState.barPosition(step: 4, sampleInStep: 0, stepSamples: 100) == 0.25)
        #expect(LFOMonitorState.barPosition(step: 8, sampleInStep: 50, stepSamples: 100) == 8.5 / 16)
        #expect(LFOMonitorState.barPosition(step: 16, sampleInStep: 0, stepSamples: 100) == 0)   // second bar
        #expect(LFOMonitorState.barPosition(step: 23, sampleInStep: 0, stepSamples: 100) == 7.0 / 16)
    }

    @Test("bar position before the first block or with no step length is 0 (Review Focus 2)")
    func barPositionDegenerate() {
        #expect(LFOMonitorState.barPosition(step: -1, sampleInStep: 0, stepSamples: 100) == 0)
        #expect(LFOMonitorState.barPosition(step: 3, sampleInStep: 5, stepSamples: 0) == 0)
    }

    @Test("bar position stays in 0..<1, including at the end of a step (Review Focus 1)")
    func barPositionRange() {
        for steps in [12, 16, 24] {
            for s in 0..<steps {
                for sample in [0, 99, 100, 150] {
                    let b = LFOMonitorState.barPosition(step: s, sampleInStep: sample, stepSamples: 100)
                    #expect(b >= 0 && b < 1, "step \(s) sample \(sample)")
                }
            }
        }
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | grep -E "error" | head -3`
Expected: `cannot find 'LFOMonitorState' in scope`.

- [ ] **Step 3: The monitor**

Create `Sources/GroovyBox/Models/LFOMonitorState.swift`:

```swift
import Foundation

/// Lock-free live LFO phases and bar position for the LFO panel display.
/// Same pattern as `ModulationMonitorState`: storage allocated at init,
/// aligned `Double` stores from the render callback (atomic on ARM64 and
/// x86_64, no allocation), UI reads at display refresh. The UI may see a
/// value up to one block stale (ruling P3).
final class LFOMonitorState: @unchecked Sendable {
    static let lfoCount = 4
    /// Sixteenth steps per bar: `stepSamples` is a sixteenth note (ruling P2).
    static let stepsPerBar = 16

    /// `lfoCount` raw phases, then the bar position.
    private let storage: UnsafeMutablePointer<Double>

    init() {
        storage = UnsafeMutablePointer<Double>.allocate(capacity: Self.lfoCount + 1)
        storage.initialize(repeating: 0, count: Self.lfoCount + 1)
    }

    deinit {
        storage.deinitialize(count: Self.lfoCount + 1)
        storage.deallocate()
    }

    /// Audio thread, once per block: each LFO's raw phase (before
    /// `phaseOffset`) and the bar position. Extra LFOs are ignored.
    func publish(lfos: [LFO], barPosition: Double) {
        let n = min(Self.lfoCount, lfos.count)
        for i in 0..<n { storage[i] = lfos[i].phase }
        storage[Self.lfoCount] = barPosition
    }

    /// UI read; 0 for an invalid index.
    func phase(lfo i: Int) -> Double {
        guard i >= 0, i < Self.lfoCount else { return 0 }
        return storage[i]
    }

    var barPosition: Double { storage[Self.lfoCount] }

    /// Position in the current bar, 0..<1, counting 16 steps from the
    /// pattern start (ruling P2). 0 before the first block (`step` -1)
    /// or with no step length.
    static func barPosition(step: Int, sampleInStep: Int, stepSamples: Int) -> Double {
        guard step >= 0, stepSamples > 0 else { return 0 }
        let within = min(max(Double(sampleInStep) / Double(stepSamples), 0), 1)
        let b = (Double(step % stepsPerBar) + within) / Double(stepsPerBar)
        return b < 1 ? b : 0
    }
}
```

- [ ] **Step 4: Publish from the callback**

In `SequencerCallback.swift`, add a last parameter to `sequencerRender`, after `meterState: MeterState`:

```swift
    meterState: MeterState,
    lfoMonitor: LFOMonitorState? = nil
```

Find the end of the pass 1 loop (`while samplesProcessed < frameCount { ... }`, which starts after `streaming?.beginBlock()`). Directly after its closing brace, add:

```swift
    // Live LFO phases (end of block: `tick` advanced the whole block in
    // the LFO pass) and the bar position (end of pass 1), for the LFO
    // panel display. Aligned stores only.
    lfoMonitor?.publish(lfos: lfos,
                        barPosition: LFOMonitorState.barPosition(step: position.step,
                                                                 sampleInStep: position.sampleInStep,
                                                                 stepSamples: position.stepSamples))
```

In `SequencerEngine.swift`, next to `let modMonitor = ModulationMonitorState()`:

```swift
    /// Live LFO phases and bar position for the LFO panel display.
    let lfoMonitor = LFOMonitorState()
```

In the `sequencerRender(` call inside the source node closure, add the last argument after `meterState: self.meterState`:

```swift
                meterState: self.meterState,
                lfoMonitor: self.lfoMonitor
```

Check there is no other `sequencerRender(` call in `Sources` (`grep -rn "sequencerRender(" Sources`). The test and bench call sites keep compiling through the default argument.

- [ ] **Step 5: Run the tests**

Run: `swift test --filter LFOMonitorStateTests`, then `swift test --filter PipelineTests`.
Expected: both pass.

- [ ] **Step 6: Full suite, Xcode, commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodegen generate
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: publish live LFO phase and bar position for the UI"
```

---

### Task 3: Shape buttons, rate and phase knobs

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift` (properties near line 20; `nudge` at about line 284; the drag `onChanged` at about line 80; the double-click reset at about line 93)
- Create: `Sources/GroovyBox/Views/Routing/LFORateMapping.swift`, `Sources/GroovyBox/Views/Routing/LFOShapePicker.swift`
- Modify: `Sources/GroovyBox/Views/Routing/LFODetailView.swift` (the first `HStack` and the phase-offset `HStack`, lines 15-86), `Sources/GroovyBox/Views/Routing/RoutingWindowView.swift` (`minWidth: 480`)
- Test: `Tests/GroovyBoxTests/LFORateMappingTests.swift`, `Tests/GroovyBoxTests/KnobKeyboardTests.swift`

**Interfaces:**
- Consumes: Task 1 `LFOShape.output(phase:held:)` and `LFOPreview.sampleHoldExample(_:)`, for the icons.
- Produces:
  - `KnobView.detents: Int?` (default nil)
  - `static func KnobView.nudged(norm: Double, amount: Double, detents: Int?) -> Double`
  - `enum LFORateMapping`, containing:
    - `static let minHz = 0.05`
    - `static let maxHz = 20.0`
    - `static func norm(forHz: Double) -> Double`
    - `static func hz(forNorm: Double) -> Double`
    - `static func index(of: LFODivision) -> Int`
    - `static func division(atIndex: Double) -> LFODivision`
    - `static func hzLabel(_ hz: Double) -> String`
  - `struct LFOShapePicker: View { @Binding var shape: LFOShape }`
  - `struct LFOShapeIcon: View { let shape: LFOShape }`
  - `LFODetailView` with the new control row. Task 4 inserts the display above it.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/LFORateMappingTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO rate knob mapping")
struct LFORateMappingTests {

    @Test("free rate: log mapping hits the ends and 1 Hz at the middle (ruling P5)")
    func freeEnds() {
        #expect(abs(LFORateMapping.hz(forNorm: 0) - 0.05) < 1e-12)
        #expect(abs(LFORateMapping.hz(forNorm: 1) - 20) < 1e-9)
        #expect(abs(LFORateMapping.hz(forNorm: 0.5) - 1) < 1e-12)
    }

    @Test("free rate: round trip and equal travel per octave")
    func freeRoundTrip() {
        for hz in [0.05, 0.1, 0.5, 1, 2.5, 7, 20] {
            #expect(abs(LFORateMapping.hz(forNorm: LFORateMapping.norm(forHz: hz)) - hz) < 1e-9)
        }
        let octave = LFORateMapping.norm(forHz: 2) - LFORateMapping.norm(forHz: 1)
        #expect(abs((LFORateMapping.norm(forHz: 8) - LFORateMapping.norm(forHz: 4)) - octave) < 1e-12)
    }

    @Test("out-of-range or invalid stored rates clamp to the knob ends (Review Focus 4)")
    func freeClamp() {
        #expect(LFORateMapping.norm(forHz: 0.01) == 0)
        #expect(LFORateMapping.norm(forHz: 50) == 1)
        #expect(LFORateMapping.norm(forHz: 0) == 0)
        #expect(LFORateMapping.norm(forHz: -3) == 0)
        #expect(LFORateMapping.norm(forHz: .nan) == 0)
        #expect(LFORateMapping.hz(forNorm: -1) == LFORateMapping.minHz)
        #expect(LFORateMapping.hz(forNorm: 2) == LFORateMapping.maxHz)
    }

    @Test("sync: eight divisions in order, any index lands on a real division (Review Focus 5)")
    func syncIndex() {
        for (i, d) in LFODivision.allCases.enumerated() {
            #expect(LFORateMapping.index(of: d) == i)
            #expect(LFORateMapping.division(atIndex: Double(i)) == d)
        }
        #expect(LFORateMapping.division(atIndex: 3.4) == .half)
        #expect(LFORateMapping.division(atIndex: 3.6) == .quarter)
        #expect(LFORateMapping.division(atIndex: -2) == .bars4)
        #expect(LFORateMapping.division(atIndex: 99) == .thirtySecond)
        #expect(LFORateMapping.division(atIndex: .nan) == .bars4)
    }

    @Test("switching sync keeps both the Hz value and the division (Review Focus 5)")
    func modeSwitchKeepsValues() {
        let lfo = LFO(rateHz: 3.3)
        lfo.division = .eighth
        lfo.rateMode = .sync
        lfo.rateMode = .free
        #expect(lfo.rateHz == 3.3)
        #expect(lfo.division == .eighth)
    }

    @Test("Hz label: two decimals below 10 Hz, one above")
    func label() {
        #expect(LFORateMapping.hzLabel(1) == "1.00 Hz")
        #expect(LFORateMapping.hzLabel(0.05) == "0.05 Hz")
        #expect(LFORateMapping.hzLabel(12.34) == "12.3 Hz")
    }
}
```

Append to `KnobKeyboardTests` (inside the struct):

```swift
    @Test("detents: one arrow press moves exactly one detent; drags snap (ruling P4)")
    func detentNudge() {
        // 8 detents -> positions 0, 1/7, ..., 1.
        let one = 1.0 / 7.0
        #expect(abs(KnobView.nudged(norm: 3 * one, amount: 0.01, detents: 8) - 4 * one) < 1e-12)
        #expect(abs(KnobView.nudged(norm: 3 * one, amount: -0.001, detents: 8) - 2 * one) < 1e-12)
        #expect(abs(KnobView.nudged(norm: 3 * one, amount: 0.10, detents: 8) - 4 * one) < 1e-12)
        #expect(KnobView.nudged(norm: 1, amount: 0.01, detents: 8) == 1)
        #expect(KnobView.nudged(norm: 0, amount: -0.01, detents: 8) == 0)
        // Without detents the nudge is the plain clamped add.
        #expect(KnobView.nudged(norm: 0.5, amount: 0.01, detents: nil) == 0.51)
        #expect(KnobView.nudged(norm: 0.995, amount: 0.01, detents: nil) == 1)
        // Snapping a free position (drag, double-click) to the nearest detent.
        #expect(abs(KnobView.snapped(norm: 0.5, detents: 8) - 4 * one) < 1e-12)
        #expect(KnobView.snapped(norm: 0.5, detents: nil) == 0.5)
    }
```

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | grep -E "error" | head -5`
Expected: `cannot find 'LFORateMapping' in scope` and `type 'KnobView' has no member 'nudged'`.

- [ ] **Step 3: Knob detents**

In `KnobView.swift`, add after `var curve: Double = 1.0`:

```swift
    /// Number of evenly spaced stop positions (for example 8 LFO sync
    /// divisions), or nil for a continuous knob. With detents, an arrow
    /// key moves exactly one stop whatever the modifier, and drags and the
    /// double-click reset snap to the nearest stop.
    var detents: Int? = nil
```

Add the two static helpers next to `bandBounds`:

```swift
    /// Normalised position after an arrow-key nudge of `amount` (signed).
    /// With detents the nudge moves exactly one stop in its direction.
    static func nudged(norm: Double, amount: Double, detents: Int?) -> Double {
        guard let d = detents, d > 1 else { return min(1, max(0, norm + amount)) }
        let stop = 1.0 / Double(d - 1)
        let current = (norm / stop).rounded()
        let next = current + (amount > 0 ? 1 : (amount < 0 ? -1 : 0))
        return min(1, max(0, next * stop))
    }

    /// `norm` snapped to the nearest detent, or unchanged without detents.
    static func snapped(norm: Double, detents: Int?) -> Double {
        guard let d = detents, d > 1 else { return norm }
        let stop = 1.0 / Double(d - 1)
        return min(1, max(0, (norm / stop).rounded() * stop))
    }
```

Then make three call sites go through them:
- `nudge(amount:)` becomes:
  ```swift
      private func nudge(amount: Double) {
          value = denormalize(Self.nudged(norm: normalizedValue, amount: amount, detents: detents))
      }
  ```
- The drag `onChanged` becomes `value = denormalize(Self.snapped(norm: newNorm, detents: detents))`.
- The double-click reset becomes `value = denormalize(Self.snapped(norm: 0.5, detents: detents))`. If the reset currently writes `(range.lowerBound + range.upperBound) / 2` directly, replace that with this line. For a linear knob, `denormalize(0.5)` is the same midpoint, so knobs without detents keep their behaviour.

- [ ] **Step 4: Rate mapping**

Create `Sources/GroovyBox/Views/Routing/LFORateMapping.swift`:

```swift
import Foundation

/// The LFO panel's rate knob. Free: a log mapping of the knob's normalised
/// position to 0.05...20 Hz, so each octave gets the same travel and the
/// middle is 1 Hz (ruling P5). Sync: the eight `LFODivision` values as
/// knob detents, slowest first.
enum LFORateMapping {
    static let minHz = 0.05
    static let maxHz = 20.0
    private static let ratio = maxHz / minHz   // 400

    static func norm(forHz hz: Double) -> Double {
        guard hz.isFinite, hz > minHz else { return 0 }
        return min(1, log(hz / minHz) / log(ratio))
    }

    static func hz(forNorm n: Double) -> Double {
        guard n.isFinite else { return minHz }
        let c = min(1, max(0, n))
        if c == 0 { return minHz }
        if c == 1 { return maxHz }
        return minHz * pow(ratio, c)
    }

    static func index(of d: LFODivision) -> Int {
        LFODivision.allCases.firstIndex(of: d) ?? 0
    }

    static func division(atIndex x: Double) -> LFODivision {
        let all = LFODivision.allCases
        guard x.isFinite else { return all[0] }
        let i = Int(min(Double(all.count - 1), max(0, x.rounded())))
        return all[i]
    }

    static func hzLabel(_ hz: Double) -> String {
        hz < 10 ? String(format: "%.2f Hz", hz) : String(format: "%.1f Hz", hz)
    }
}
```

Note: `hz(forNorm: 0.5)` is `0.05 * 400^0.5 = 0.05 * 20 = 1.0`, exact in `Double`.

- [ ] **Step 5: Run the mapping and knob tests**

Run: `swift test --filter LFORateMappingTests`, then `swift test --filter KnobKeyboardTests`.
Expected: both pass.

- [ ] **Step 6: Shape picker**

Create `Sources/GroovyBox/Views/Routing/LFOShapePicker.swift`:

```swift
import SwiftUI

/// One cycle of an LFO shape, drawn from the same evaluator the audio
/// thread uses (`LFOShape.output`). S&H draws the fixed example levels.
struct LFOShapeIcon: View {
    let shape: LFOShape

    var body: some View {
        Canvas { ctx, size in
            let n = 48
            var path = Path()
            for i in 0...n {
                let x = Double(i) / Double(n)
                let v: Double
                if shape == .sampleHold {
                    v = LFOPreview.sampleHoldExample(Int(x * 4 * 0.999))
                } else {
                    v = shape.output(phase: x, held: 0)
                }
                let pt = CGPoint(x: x * size.width,
                                 y: (1 - (v + 1) / 2) * (size.height - 2) + 1)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.stroke(path, with: .foreground, lineWidth: 1.5)
        }
        .frame(width: 26, height: 14)
        .accessibilityHidden(true)
    }
}

/// Five icon buttons replacing the shape menu. The selected one is
/// filled with the accent colour.
struct LFOShapePicker: View {
    @Binding var shape: LFOShape

    var body: some View {
        HStack(spacing: 4) {
            ForEach(LFOShape.allCases, id: \.self) { s in
                let on = s == shape
                Button {
                    shape = s
                } label: {
                    LFOShapeIcon(shape: s)
                        .foregroundStyle(on ? Color.white : Color.primary.opacity(0.75))
                        .frame(width: 38, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(on ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(on ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .tooltip(s.displayName)
                .accessibilityLabel(s.displayName)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
```

- [ ] **Step 7: The new control row**

In `LFODetailView.swift`, replace the first `HStack(spacing: 12) { ... }` (toggle, shape picker, polarity, sync, rate) and the phase-offset `HStack(spacing: 8) { ... }` with the code below. The header (the toggle) stays first; Task 4 puts the display between the header and the control row.

```swift
                HStack(spacing: 12) {
                    Toggle("", isOn: $lfo.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                    Spacer()
                }

                HStack(alignment: .center, spacing: 14) {
                    LFOShapePicker(shape: $lfo.shape)

                    Picker("Polarity", selection: $lfo.polarity) {
                        ForEach(LFOPolarity.allCases, id: \.self) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 90)
                    .tooltip("Bipolar swings both ways around the knob; unipolar moves from the knob by each amount")

                    HStack(spacing: 6) {
                        rateKnob
                        syncChip
                    }

                    KnobView(
                        label: "PHASE",
                        displayLabel: String(format: "%.2f", lfo.phaseOffset),
                        value: $lfo.phaseOffset,
                        range: 0...1,
                        color: .accentColor,
                        help: "Where in its cycle the LFO starts"
                    )

                    Spacer(minLength: 0)
                }
```

Add these computed views to `LFODetailView`:

```swift
    /// Free: log Hz knob (0.05...20, middle 1 Hz). Sync: eight detents,
    /// 4 bars to 1/32. Each mode keeps its own value.
    @ViewBuilder
    private var rateKnob: some View {
        if lfo.rateMode == .sync {
            KnobView(
                label: "RATE",
                displayLabel: lfo.division.displayName,
                value: Binding(
                    get: { Double(LFORateMapping.index(of: lfo.division)) },
                    set: { lfo.division = LFORateMapping.division(atIndex: $0) }
                ),
                range: 0...Double(LFODivision.allCases.count - 1),
                color: .accentColor,
                detents: LFODivision.allCases.count,
                help: "LFO rate as a note value (synced to the tempo)"
            )
        } else {
            KnobView(
                label: "RATE",
                displayLabel: LFORateMapping.hzLabel(lfo.rateHz),
                value: Binding(
                    get: { LFORateMapping.norm(forHz: lfo.rateHz) },
                    set: { lfo.rateHz = LFORateMapping.hz(forNorm: $0) }
                ),
                range: 0...1,
                color: .accentColor,
                help: "LFO rate in Hz (free running)"
            )
        }
    }

    private var syncChip: some View {
        let on = lfo.rateMode == .sync
        return Button {
            lfo.rateMode = on ? .free : .sync
        } label: {
            Text("SYNC")
                .font(.mono(.caption2, weight: .bold))
                .foregroundStyle(on ? Color.white : Color.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(on ? Color.accentColor : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(on ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .tooltip("Sync the rate to the tempo")
        .accessibilityLabel("Sync to tempo")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
```

Keep the existing argument order of `KnobView`'s memberwise initialiser: `label`, `displayLabel`, `value`, `range`, `color`, `curve`, `detents`, `unit`, `valueScale`, `help`, `modulationLookup`. If the compiler reports an argument-order error, reorder the arguments to match the property declaration order; do not add an explicit `init`.

In `RoutingWindowView.swift`, change `.frame(minWidth: 480)` on `LFODetailView` to `.frame(minWidth: 560)` (ruling P6).

- [ ] **Step 8: Build, check by eye, full suite, commit**

1. Run `swift build`, then `swift run`. Open the LFO window and check:
   - the five icons show sine, triangle, saw, square and S&H, and clicking one selects it;
   - the rate knob reads Hz with sync off, and a note value with sync on;
   - the arrow keys step one division at a time when synced;
   - double-click resets free to 1.00 Hz and sync to 1/4 (the middle of 0...7 is 3.5, which snaps to index 4);
   - the phase knob reads 0.00 to 1.00;
   - the bindings below are unchanged.

   Note what you saw in the report.

2. Then:
```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodegen generate
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj
git commit -m "feat: LFO shape buttons, rate and phase knobs"
```

---

### Task 4: Live display, then docs

**Files:**
- Create: `Sources/GroovyBox/Views/Routing/LFOWaveDisplay.swift`
- Modify: `Sources/GroovyBox/Views/Routing/LFODetailView.swift` (insert the display between the header and the control row)
- Docs: `docs/UI_GUIDELINES.md`, `README.md`, `TODO.md`, `docs/testing.md`, `docs/plans/2026-10-14-lfo-panel-redesign-design.md` (status line)

**Interfaces:**
- Consumes:
  - Task 1: `LFOPreview.cyclesPerBar`, `LFOPreview.curve`.
  - Task 2: `SequencerEngine.lfoMonitor`, `LFOMonitorState.phase(lfo:)`, `.barPosition`.
  - `SequencerEngine.isPlaying`, `SequencerEngine.patternView.bpm`.
- Produces: `struct LFOWaveDisplay: View { let lfoIndex: Int; let lfo: LFO; let engine: SequencerEngine }`.

- [ ] **Step 1: The display view**

Create `Sources/GroovyBox/Views/Routing/LFOWaveDisplay.swift`:

```swift
import SwiftUI

/// Read-only display of an LFO's output over one bar (4 beats) at the
/// current tempo. Redraws at display refresh from the live phase and bar
/// position (`LFOMonitorState`). While playing, an orange playhead sweeps
/// the bar; while stopped, the curve starts at the LFO's current phase.
/// No gestures: all editing is on the controls below (spec decision 3).
struct LFOWaveDisplay: View {
    let lfoIndex: Int
    let lfo: LFO
    let engine: SequencerEngine

    @Environment(\.theme) private var theme

    var body: some View {
        // Observed reads outside the TimelineView so a control change
        // redraws even while stopped.
        let cycles = LFOPreview.cyclesPerBar(rateMode: lfo.rateMode, rateHz: lfo.rateHz,
                                             division: lfo.division, bpm: engine.patternView.bpm)
        let shape = lfo.shape, polarity = lfo.polarity, offset = lfo.phaseOffset
        let enabled = lfo.enabled, playing = engine.isPlaying
        TimelineView(.animation) { _ in
            let playhead = playing ? engine.lfoMonitor.barPosition : 0
            let values = LFOPreview.curve(shape: shape, polarity: polarity, phaseOffset: offset,
                                          cyclesPerBar: cycles,
                                          phaseAtPlayhead: engine.lfoMonitor.phase(lfo: lfoIndex),
                                          playhead: playhead)
            Canvas { ctx, size in
                let w = size.width, h = size.height, pad = 6.0
                func y(_ v: Double) -> Double {
                    // BI -1...1 and UNI 0...1 both fill the height.
                    let unit = polarity == .unipolar ? v : (v + 1) / 2
                    return pad + (1 - unit) * (h - 2 * pad)
                }
                // Beat lines (4/4).
                for b in 1..<4 {
                    let x = w * Double(b) / 4
                    ctx.stroke(Path { $0.move(to: .init(x: x, y: 0)); $0.addLine(to: .init(x: x, y: h)) },
                               with: .color(.secondary.opacity(0.18)), lineWidth: 1)
                }
                // y(0) is the BI centre line or the UNI floor line.
                let ref = y(0)
                ctx.stroke(Path { $0.move(to: .init(x: 0, y: ref)); $0.addLine(to: .init(x: w, y: ref)) },
                           with: .color(.secondary.opacity(0.25)), lineWidth: 1)
                // Curve.
                var path = Path()
                for (i, v) in values.enumerated() {
                    let pt = CGPoint(x: w * Double(i) / Double(values.count - 1), y: y(v))
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                ctx.stroke(path, with: .color(Color.accentColor.opacity(enabled ? 1 : 0.35)), lineWidth: 2)
                // Playhead.
                if playing {
                    let x = w * playhead
                    ctx.stroke(Path { $0.move(to: .init(x: x, y: 0)); $0.addLine(to: .init(x: x, y: h)) },
                               with: .color(.orange), lineWidth: 1.5)
                }
            }
        }
        .frame(height: 90)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("LFO \(lfoIndex + 1) waveform over one bar")
    }
}
```

The `y(0)` reference line is the BI centre for bipolar curves and the UNI floor for unipolar ones: `y` maps a UNI value of 0 to the bottom edge, and a BI value of 0 to the middle.

If `theme` ends up unused, remove the `@Environment(\.theme)` line rather than leaving an unused property.

- [ ] **Step 2: Put it in the panel**

In `LFODetailView.swift`, insert the display between the header `HStack` (the toggle) and the control row:

```swift
                LFOWaveDisplay(lfoIndex: lfoIndex, lfo: lfo, engine: engine)
```

- [ ] **Step 3: Check by eye**

Run `swift run`, open the LFO window and check:
1. **Stopped, triangle at 1 Hz, 120 BPM:** the display shows two cycles. Turning the rate knob squeezes or stretches the curve live.
2. **Sync on at 1/4:** four cycles that sit still against the beat lines while playing. The orange playhead sweeps once per bar.
3. **Polarity, phase and shape:** UNI keeps the shape with the floor line at the bottom; the phase knob slides the curve; every shape button redraws it.
4. **Edge cases:**
   - Switching the LFO off dims the curve, and the playhead keeps moving.
   - Free 20 Hz becomes a dense band, as agreed.
   - A 12-step pattern wraps the playhead at the loop.

Note what you saw in the report.

- [ ] **Step 4: Docs**

- `docs/UI_GUIDELINES.md`, a new short "LFO panel" subsection:
  - icon shape buttons are the pattern for picking among a few waveforms or modes (`LFOShapePicker`);
  - read-only live displays allow no gestures;
  - knobs that belong to no track use `Color.accentColor`;
  - `KnobView.detents` is for stepped choices.
- `README.md`: wherever the LFO window is described, replace the text-field and menu wording with: shape buttons, rate knob with SYNC, phase knob, and a live one-bar display.
- `TODO.md`:
  - remove or mark done any item about the LFO rate text field or shape menu;
  - add a follow-up: "LFO bindings list redesign (deferred from the LFO panel redesign, spec decision 2)".
- `docs/testing.md`: add `LFOPreviewTests`, `LFOMonitorStateTests` and `LFORateMappingTests`, plus the `KnobKeyboardTests.detentNudge` case.
- The spec: set `Status:` to "implemented (branch feat/lfo-panel-redesign)", and add a "Results" section listing rulings P1-P7 and anything decided during implementation.

- [ ] **Step 5: Full suite, Xcode, commit**

```bash
swift test 2>&1 | grep -E "Test run with|failed" | head
xcodegen generate
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build 2>&1 | tail -2
git add -A Sources Tests GroovyBox.xcodeproj docs README.md TODO.md
git commit -m "feat: live one-bar LFO display; docs"
```

---

## Manual checks for the user (after merge-ready)

1. While a pattern plays, change shape, rate, polarity and phase on the knobs and buttons. Nothing is typed, and the display follows each change.
2. With sync at 1/4, four cycles sit still against the beat lines and the playhead sweeps each bar. With free 1 Hz at 120 BPM, two cycles drift slowly.
3. With free 20 Hz the display becomes a band. Confirm that still reads as "very fast" to you.
4. Arrow keys on the synced rate knob step one division per press.
5. Old sessions open with their LFO settings intact.
