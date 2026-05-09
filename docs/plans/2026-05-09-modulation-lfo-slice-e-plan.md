# Modulation LFO Slice E Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Render a continuous outer-arc halo around each FX target knob that tracks the live LFO-modulated value. Halo persists at low opacity when bound but inactive; brightens and tracks the offset when active. Halo color is the theme accent (`theme.accent`), matching the routing UI. Slice-D `AssignmentBanner` switches to `theme.accent` in the same slice for color consistency under non-System themes.

**Architecture:** A new lock-free `ModulationMonitorState` class on `SequencerEngine` (mirrors the slice-A `MeterState` pattern). The audio thread writes 24 published offsets each block (4 kinds × 6 tracks) right after slice-B accumulation. `KnobView` gains an optional `modulationLookup` closure; when non-nil, the disc is wrapped in a `TimelineView(.animation)` that re-reads the monitor at display refresh and paints a halo arc. `FXPanel` passes the closure to its 4 FX target knobs.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, Foundation. No new dependencies.

**Spec:** `docs/plans/2026-05-09-modulation-lfo-slice-e-design.md`

---

## File Structure

### New files

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/Models/ModulationMonitorState.swift` | Lock-free per-(track, kind) modulation snapshot. Owns the `ModulationLookup` value type used by KnobView. |
| `Tests/GroovyBoxTests/ModulationMonitorStateTests.swift` | Round-trip + bounds-guard + slot-independence + defaults-zero unit tests. |

### Modified files

| File | Change |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` | Add `LFOParamKind.rawIndex` extension for stable monitor slot computation. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Add `let modMonitor = ModulationMonitorState()`. Pass `self.modMonitor` into `sequencerRender(...)`. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | New `modMonitor: ModulationMonitorState` parameter. After per-binding accumulation, publish all 24 offsets to the monitor. |
| `Sources/GroovyBox/Views/KnobView.swift` | Add `modulationLookup: (() -> ModulationLookup?)?` property. Wrap `knobDisc` in `TimelineView(.animation)` when non-nil; render halo arc when `bound`. |
| `Sources/GroovyBox/Views/FXPanel.swift` | Pass `modulationLookup` closure to filterFreq, filterRes, crushRate, crushBits knobs. |
| `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift` | `.background(theme.accent.opacity(0.9))` instead of `Color.accentColor.opacity(0.9)`. Add `@Environment(\.theme)`. |
| `TODO.md` | Mark slice E shipped. |

---

## Task 1: `ModulationMonitorState` + `LFOParamKind.rawIndex` + engine wiring

**Files:**
- Create: `Sources/GroovyBox/Models/ModulationMonitorState.swift`
- Create: `Tests/GroovyBoxTests/ModulationMonitorStateTests.swift`
- Modify: `Sources/GroovyBox/DSP/LFO.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/ModulationMonitorStateTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("ModulationMonitorState")
struct ModulationMonitorStateTests {

    @Test("Write then read round-trips per (track, kind)")
    @MainActor
    func writeReadRoundTrip() {
        let mon = ModulationMonitorState()
        mon.write(trackIndex: 2, kind: .filterFreq, offset: 0.42)
        #expect(mon.read(trackIndex: 2, kind: .filterFreq) == 0.42)
    }

    @Test("All slots default to zero")
    @MainActor
    func defaultsZero() {
        let mon = ModulationMonitorState()
        for t in 0..<6 {
            for kind in LFOParamKind.allCases {
                #expect(mon.read(trackIndex: t, kind: kind) == 0)
            }
        }
    }

    @Test("Out-of-range trackIndex is a no-op (no crash)")
    @MainActor
    func outOfRangeNoOp() {
        let mon = ModulationMonitorState()
        mon.write(trackIndex: 99, kind: .filterFreq, offset: 1.0)
        #expect(mon.read(trackIndex: 99, kind: .filterFreq) == 0)
    }

    @Test("Different (track, kind) slots are independent")
    @MainActor
    func slotsIndependent() {
        let mon = ModulationMonitorState()
        mon.write(trackIndex: 0, kind: .filterFreq, offset: 0.1)
        mon.write(trackIndex: 1, kind: .filterFreq, offset: 0.2)
        mon.write(trackIndex: 0, kind: .crushBits,  offset: 0.3)
        #expect(mon.read(trackIndex: 0, kind: .filterFreq) == 0.1)
        #expect(mon.read(trackIndex: 1, kind: .filterFreq) == 0.2)
        #expect(mon.read(trackIndex: 0, kind: .crushBits)  == 0.3)
        #expect(mon.read(trackIndex: 0, kind: .filterRes)  == 0)
    }

    @Test("SequencerEngine exposes modMonitor with zero initial state")
    @MainActor
    func engineExposesModMonitor() {
        let engine = SequencerEngine()
        #expect(engine.modMonitor.read(trackIndex: 0, kind: .filterFreq) == 0)
    }
}
```

- [ ] **Step 2: Run, verify failure**

Run: `swift test --filter ModulationMonitorStateTests`
Expected: FAIL — `ModulationMonitorState`, `LFOParamKind.rawIndex`, `engine.modMonitor` don't exist.

- [ ] **Step 3: Add `LFOParamKind.rawIndex` extension**

Open `Sources/GroovyBox/DSP/LFO.swift`. Find the `enum LFOParamKind` declaration (around line 63). At the end of the file (after the existing `LFO` class), append:

```swift
extension LFOParamKind {
    /// Stable index for `ModulationMonitorState` slot computation.
    /// Distinct from the `String` rawValue (which orders alphabetically
    /// and would shift if cases are renamed).
    var rawIndex: Int {
        switch self {
        case .filterFreq: return 0
        case .filterRes:  return 1
        case .crushRate:  return 2
        case .crushBits:  return 3
        }
    }
}
```

- [ ] **Step 4: Create `ModulationMonitorState.swift`**

Create `Sources/GroovyBox/Models/ModulationMonitorState.swift`:

```swift
import Foundation

/// What `KnobView` needs to render the modulation halo. Returned by
/// the per-knob `modulationLookup` closure on each frame.
struct ModulationLookup {
    /// Current modulated offset in normalized space. Sum of all
    /// enabled-LFO contributions for the (track, kind) target.
    let offset: Double

    /// True if any LFO binding currently targets this (track, kind),
    /// regardless of LFO enabled state or binding depth. Drives the
    /// "bound but inactive" static affordance.
    let bound: Bool
}

/// Lock-free per-(track, kind) modulation snapshot for the UI.
/// Audio thread writes after per-block accumulation; UI thread reads
/// via `TimelineView(.animation)` at display refresh.
///
/// Mirrors the slice-A `MeterState` pattern: pre-allocated flat
/// storage, single-aligned-property atomic loads/stores, no locks.
final class ModulationMonitorState: @unchecked Sendable {
    /// 6 tracks x 4 kinds = 24 slots, indexed `t * 4 + kind.rawIndex`.
    private var offsets: [Double] = Array(repeating: 0, count: 24)

    func write(trackIndex t: Int, kind: LFOParamKind, offset: Double) {
        let idx = t * 4 + kind.rawIndex
        guard idx >= 0, idx < offsets.count else { return }
        offsets[idx] = offset
    }

    func read(trackIndex t: Int, kind: LFOParamKind) -> Double {
        let idx = t * 4 + kind.rawIndex
        guard idx >= 0, idx < offsets.count else { return 0 }
        return offsets[idx]
    }
}
```

- [ ] **Step 5: Add `modMonitor` to `SequencerEngine`**

Open `Sources/GroovyBox/Sequencer/SequencerEngine.swift`. Find the `let modAssign = ModulationAssignState()` declaration (added in slice D). Add immediately after:

```swift
    /// Slice-E lock-free modulation snapshot. Audio writes per block;
    /// FX-panel knobs read at display refresh via `TimelineView`.
    let modMonitor = ModulationMonitorState()
```

- [ ] **Step 6: Run, verify passing**

Run: `swift test --filter ModulationMonitorStateTests`
Expected: 5 tests pass.

- [ ] **Step 7: Run full suite**

Run: `swift test`
Expected: 395 tests pass (390 baseline + 5 new).

- [ ] **Step 8: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Models/ModulationMonitorState.swift Sources/GroovyBox/DSP/LFO.swift Sources/GroovyBox/Sequencer/SequencerEngine.swift Tests/GroovyBoxTests/ModulationMonitorStateTests.swift
git commit -m "feat: ModulationMonitorState scaffolding for slice E"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars.)

---

## Task 2: Audio-path publish

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Modify: `Tests/GroovyBoxTests/PipelineTests.swift`

`sequencerRender` gains a new `modMonitor: ModulationMonitorState` parameter. After the per-binding accumulation loop and before the per-track FX consumption loop, the audio thread writes the four offsets per track to the monitor. The `SequencerEngine` source-node closure passes `self.modMonitor` through. Pipeline tests' `sequencerRender` callsites are updated.

- [ ] **Step 1: Add `modMonitor` parameter to `sequencerRender`**

In `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, find the `sequencerRender(...)` signature (around line 129). After `lfoModulation: inout [FXModulation],` add a new parameter:

```swift
    lfoModulation: inout [FXModulation],
    modMonitor: ModulationMonitorState,
    trackDelays: inout [DelayProcessor],
```

- [ ] **Step 2: Publish offsets after accumulation**

In the same file, find the slice-B accumulation loop (around lines 261-284) which ends with the `case .crushBits:` switch arm. The block ends at line 284 (`}` closing the for loop). Insert a new publish loop AFTER the accumulation loop and BEFORE the `for t in 0..<min(pattern.tracks.count, trackFX.count)` loop (around line 286):

```swift
    // -- Publish per-(track, kind) offsets to the UI monitor (slice E) --
    // Audio thread writes 24 single-aligned Doubles. UI reads at
    // display refresh via `TimelineView(.animation)` in `KnobView`.
    for t in 0..<lfoModulation.count {
        let m = lfoModulation[t]
        modMonitor.write(trackIndex: t, kind: .filterFreq, offset: m.filterFreqOffset)
        modMonitor.write(trackIndex: t, kind: .filterRes,  offset: m.filterResOffset)
        modMonitor.write(trackIndex: t, kind: .crushRate,  offset: m.crushRateOffset)
        modMonitor.write(trackIndex: t, kind: .crushBits,  offset: m.crushBitsOffset)
    }
```

- [ ] **Step 3: Pass `self.modMonitor` from the source-node closure**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, find the source-node render closure (around lines 150-186). Find the `sequencerRender(...)` call. After the `lfoModulation: &self.lfoModulation,` line, add:

```swift
                lfoModulation: &self.lfoModulation,
                modMonitor: self.modMonitor,
                trackDelays: &self.trackDelays,
```

- [ ] **Step 4: Update `PipelineTests.swift` callsites**

Open `Tests/GroovyBoxTests/PipelineTests.swift`. Three call sites of `sequencerRender(...)` exist (slice B updated them to pass `lfoModulation: &lfoModulation`). Each one needs `modMonitor: ModulationMonitorState()` added.

For each `sequencerRender(...)` call, find the `lfoModulation: &lfoModulation,` line and add immediately after:

```swift
            lfoModulation: &lfoModulation,
            modMonitor: ModulationMonitorState(),
            trackDelays: &trackDelays,
```

(There are 3 call sites in `PipelineTests.swift`. Use `grep -n "sequencerRender(" Tests/GroovyBoxTests/PipelineTests.swift` to find them.)

- [ ] **Step 5: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 6: Run full suite**

Run: `swift test`
Expected: 395 tests still pass. Audio path now publishes to the monitor on every block, but no UI consumes it yet (Tasks 3-4).

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerCallback.swift Sources/GroovyBox/Sequencer/SequencerEngine.swift Tests/GroovyBoxTests/PipelineTests.swift
git commit -m "feat: publish per-block LFO offsets to ModulationMonitorState"
```

---

## Task 3: `KnobView` modulation halo

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift`

Add an optional `modulationLookup` closure to `KnobView`. When non-nil, wrap `knobDisc` in a `TimelineView(.animation)` and render an outer halo arc whose trim tracks the modulated normalized value. No callsites yet — existing FX panel and other knob users are unaffected by the optional default.

- [ ] **Step 1: Add `modulationLookup` property**

In `Sources/GroovyBox/Views/KnobView.swift`, find the `struct KnobView: View` property block at the top. After the existing properties (label, value, range, color, curve, unit, help, etc.), add:

```swift
    /// Optional modulation lookup. Returns the live `ModulationLookup`
    /// for this knob (offset + bound flag), or nil if no modulation
    /// applies. When non-nil, the knob renders an outer-arc halo at
    /// display refresh via `TimelineView(.animation)`.
    var modulationLookup: (() -> ModulationLookup?)? = nil
```

(The `nil` default keeps every existing `KnobView(...)` callsite source-compatible.)

- [ ] **Step 2: Add the `haloArc` view builder**

In `KnobView`, add a new private `@ViewBuilder` that renders the halo. Place it near `knobDisc`:

```swift
    @ViewBuilder
    private func haloArc(lookup: ModulationLookup) -> some View {
        let modNorm = max(0, min(1, normalizedValue + lookup.offset))
        let trimEnd = 0.15 + modNorm * 0.7
        Circle()
            .trim(from: 0.15, to: trimEnd)
            .stroke(
                theme.accent.opacity(lookup.offset == 0 ? 0.40 : 0.85),
                lineWidth: 2
            )
            .rotationEffect(.degrees(90))
            .frame(width: 64, height: 64)
            .allowsHitTesting(false)
    }
```

(The 64pt frame gives a 32pt radius arc, 4pt outside the 28pt-radius `knobDisc`. `allowsHitTesting(false)` so the halo never absorbs clicks meant for the disc or the slice-D `assignableTarget` modifier.)

- [ ] **Step 3: Wrap `knobDisc` in `TimelineView` when `modulationLookup` is set**

In `KnobView`'s `body`, find:

```swift
    var body: some View {
        VStack(spacing: 6) {
            knobDisc
            VStack(spacing: 1) {
                // value readout, label
                ...
            }
        }
    }
```

Replace the inner `knobDisc` reference with a `Group` that branches on `modulationLookup`:

```swift
    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let lookup = modulationLookup {
                    TimelineView(.animation) { _ in
                        ZStack {
                            knobDisc
                            if let m = lookup(), m.bound {
                                haloArc(lookup: m)
                            }
                        }
                    }
                } else {
                    knobDisc
                }
            }
            VStack(spacing: 1) {
                // existing value readout + label content unchanged
                ...
            }
        }
    }
```

(Preserve the existing inner `VStack(spacing: 1) { ... }` body verbatim. The outer change is wrapping just `knobDisc` in the conditional `Group`.)

- [ ] **Step 4: Build**

Run: `swift build`
Expected: clean. No callsites pass `modulationLookup` yet, so existing knobs are unaffected.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: 395 tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/KnobView.swift
git commit -m "feat: KnobView optional modulation halo overlay"
```

---

## Task 4: `FXPanel` callsites pass `modulationLookup`

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

For each of the 4 FX target knobs (filterFreq, filterRes, crushRate, crushBits), pass a `modulationLookup` closure that reads from `engine.modMonitor` and walks `engine.lfos` to determine `bound`.

- [ ] **Step 1: Add the `modulationLookup` helper on `FXPanel`**

To avoid repeating the same closure body four times, add a private helper inside `FXPanel`:

```swift
    /// Build a `modulationLookup` closure for the given (track, kind)
    /// target. Reads the live offset from `engine.modMonitor` and
    /// walks `engine.lfos` to detect any bindings (regardless of LFO
    /// enabled state or depth -- drives the static affordance).
    private func modulationLookup(for kind: LFOParamKind) -> () -> ModulationLookup? {
        let trackIdx = trackIndex
        return {
            let target = LFOTarget(trackIndex: trackIdx, kind: kind)
            let bound = engine.lfos.contains { lfo in
                lfo.bindings.contains { $0.target == target }
            }
            return ModulationLookup(
                offset: engine.modMonitor.read(trackIndex: trackIdx, kind: kind),
                bound: bound
            )
        }
    }
```

(Capturing `trackIndex` once into `trackIdx` keeps the closure free of `self` references at call time.)

- [ ] **Step 2: Pass `modulationLookup` to the filterFreq + filterRes knobs**

In the `filterSection` body (around lines 339-369 after slice D's `.assignableTarget(...)` additions), find the FREQ and RES `KnobView` calls. Currently:

```swift
                KnobView(label: "FREQ", value: trackBinding(\.filterFreq), range: 20...20000, color: color, curve: 2.0, unit: "Hz",
                         help: "Filter cutoff frequency (Hz)")
                    .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .filterFreq), engine: engine)
                KnobView(label: "RES", value: trackBinding(\.filterRes), range: 0.5...20, color: color,
                         help: "Filter resonance (0.5–20)")
                    .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .filterRes), engine: engine)
```

Replace with:

```swift
                KnobView(label: "FREQ", value: trackBinding(\.filterFreq), range: 20...20000, color: color, curve: 2.0, unit: "Hz",
                         help: "Filter cutoff frequency (Hz)",
                         modulationLookup: modulationLookup(for: .filterFreq))
                    .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .filterFreq), engine: engine)
                KnobView(label: "RES", value: trackBinding(\.filterRes), range: 0.5...20, color: color,
                         help: "Filter resonance (0.5–20)",
                         modulationLookup: modulationLookup(for: .filterRes))
                    .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .filterRes), engine: engine)
```

(The new `modulationLookup:` argument is the last labelled parameter on `KnobView` per Task 3's declaration. Verify positionally if your `KnobView` signature is different.)

- [ ] **Step 3: Pass `modulationLookup` to the crushRate + crushBits knobs**

In the `crushSection` body (around lines 393-403), find the RATE and BITS `KnobView` calls. Currently:

```swift
                    KnobView(label: "RATE", value: trackBinding(\.crushRate), range: 1...44, color: color,
                             help: "Sample-rate reduction (1–44 kHz)")
                        .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .crushRate), engine: engine)
                    KnobView(label: "BITS", value: trackBinding(\.crushBits), range: 1...16, color: color, unit: "bit",
                             help: "Bit-depth reduction (1–16 bit)")
                        .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .crushBits), engine: engine)
```

Replace with:

```swift
                    KnobView(label: "RATE", value: trackBinding(\.crushRate), range: 1...44, color: color,
                             help: "Sample-rate reduction (1–44 kHz)",
                             modulationLookup: modulationLookup(for: .crushRate))
                        .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .crushRate), engine: engine)
                    KnobView(label: "BITS", value: trackBinding(\.crushBits), range: 1...16, color: color, unit: "bit",
                             help: "Bit-depth reduction (1–16 bit)",
                             modulationLookup: modulationLookup(for: .crushBits))
                        .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .crushBits), engine: engine)
```

- [ ] **Step 4: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: 395 tests pass.

- [ ] **Step 6: Manual smoke**

Run: `swift run`. Open routing window via Cmd+Shift+L. Bind LFO 1 to kick filter freq, depth 0.5. Toggle LFO 1 enabled. Activate kick filter (FILTER pill).
- The kick FREQ knob shows a halo at 0.85 opacity that tracks the LFO sweep.
- The kick RES knob shows no halo (no binding).
- Disable LFO 1. Halo drops to 0.4 opacity at the base position.
- Remove the binding via the routing window detail panel. Halo disappears entirely.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "feat: modulation halo on filter + crush FX knobs"
```

---

## Task 5: `AssignmentBanner` color cleanup

**Files:**
- Modify: `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift`

Banner currently uses `Color.accentColor` which renders OS-blue under non-System themes. Switch to `theme.accent` so it matches the halo and the rest of the chrome under Catppuccin variants.

- [ ] **Step 1: Add `@Environment(\.theme)`**

Open `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift`. Find the `struct AssignmentBanner: View` declaration. After the existing `@Bindable var engine: SequencerEngine` line, add:

```swift
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Replace `Color.accentColor` with `theme.accent`**

In the same file, find the `.background(Color.accentColor.opacity(0.9))` line. Replace with:

```swift
            .background(theme.accent.opacity(0.9))
```

- [ ] **Step 3: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 4: Run full suite**

Run: `swift test`
Expected: 395 tests pass.

- [ ] **Step 5: Manual smoke**

Run: `swift run`. Open Preferences (Cmd+,). Switch theme from System to Catppuccin Mocha. Open routing window, click "+ Add binding" on LFO 1. Banner background should be peach (`#fab387`), matching the halo on bound knobs.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/Routing/AssignmentBanner.swift
git commit -m "style: AssignmentBanner uses theme.accent for color consistency"
```

---

## Task 6: TODO close-out

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Update slice roadmap entry**

In `TODO.md`, find the v0.8 modulation-system bullet's slice list. The current slice E entry:

```markdown
    - **Slice E.** Modulated-knob visualisation -- halo / marker showing current vs base value.
```

Replace with:

```markdown
    - [x] **Slice E (shipped).** Modulated-knob halo: outer arc (theme accent) on each FX target knob (filterFreq / filterRes / crushRate / crushBits per track) tracking the live LFO offset at display refresh. Halo at 0.4 opacity when bound but inactive (static affordance), 0.85 when actively modulated. New `ModulationMonitorState` (lock-free, audio writes / UI reads) mirrors the slice-A `MeterState` pattern. Slice-D `AssignmentBanner` updated to `theme.accent` for color consistency under Catppuccin variants. P-Lock dot affordance documented as future convention; not built. See `docs/plans/2026-05-09-modulation-lfo-slice-e-design.md`.
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO modulation slice E shipped"
```

---

## Self-review notes

1. **Test count baseline** = 390 (slice D final). Task 1 adds 5 tests = 395. No further test additions.

2. **`@MainActor` on tests but not on the class itself.** `ModulationMonitorState` is `final class @unchecked Sendable` (no class-level `@MainActor`), matching `MeterState`. Tests are `@MainActor` only because they touch `SequencerEngine.init()`. The monitor class itself is callable from any actor.

3. **Audio-thread safety of `modMonitor.write(...)`.** Each write is a single Double store. On Apple platforms, single-aligned-property loads/stores are atomic. No locks. Read-after-write across threads may see one-block-stale data; that's fine for UI display.

4. **`TimelineView(.animation)` cadence.** Display refresh on macOS is typically 60Hz (or higher on ProMotion). `TimelineView(.animation)` ticks at that rate. The closure inside reads the latest `modMonitor` value — at most one block stale.

5. **Halo `allowsHitTesting(false)`.** The halo overlay must NOT absorb clicks: slice-D's `assignableTarget` modifier (which wraps `KnobView` externally) needs to receive the tap during assign-mode. With `allowsHitTesting(false)`, clicks pass through to the disc and modifier.

6. **`bound` walk perf.** Per knob: 4 LFOs × ≤4 bindings each = ≤16 comparisons per UI frame. 24 knobs × 60Hz × 16 = ~23k comparisons/sec. Trivial. If profiling later shows hot, cache via a Dictionary keyed by `LFOTarget` on `engine`.

7. **`bound` ignores `lfo.enabled`.** Spec calls for the static affordance regardless of LFO enabled state — the halo at 0.4 opacity says "this is modulated by something" even if that something is currently off. Matches the user's expectation.

8. **`offset == 0` opacity test.** Strict equality on a Double feels fragile, but: the audio thread WRITES exact `0.0` when no enabled LFO contributes (slice B's `FXModulation()` zeros all four fields). So `read == 0` is reliable while no LFO is active. Once active, even a noise floor like `1e-12` flips opacity to 0.85; the bright halo is exactly what the user wants on activation.

9. **Stale SourceKit diagnostics expected.** "Cannot find type 'ModulationMonitorState'" / "no member 'modMonitor'" while incremental analysis catches up. `swift build` is the source of truth.

10. **No persistence changes.** Slice E adds no new persisted fields. `LFOPersistedConfig` is unchanged from slice C.
