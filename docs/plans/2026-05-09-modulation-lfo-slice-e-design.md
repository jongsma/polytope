# Modulation System -- LFO Slice E -- Design

**Date:** 2026-05-09
**Target version:** v0.8

## Goal

Add a continuous **modulated-knob halo** to the FX panel: when an LFO
binds to a knob, the knob renders an outer arc in the theme accent
color that tracks the modulated value in real time. When bound but
inactive (LFO disabled or depth = 0), the halo persists at low opacity
as a static "this knob is modulated" affordance.

Fifth slice of the v0.8 modulation roadmap. Slice F (envelope
followers) reuses the same monitor-state pattern.

See `TODO.md` for the slice plan and prior slices' specs in
`docs/plans/2026-05-09-modulation-lfo-slice-{a,b,c,d}-design.md`.

## Non-goals (deferred)

- **P-Lock affordance dot.** Convention agreed (see "Future visual
  conventions" in this doc) but not built. Lands when P-Locks ship.
- **Per-LFO-source halo color.** Multi-LFO accumulation produces a
  single offset; halo is one color. Splitting into per-source rings
  is a future polish slice.
- **Halo on master-bus FX, synth params, or non-FX knobs.** Same
  24-target universe as slice B/C/D (filter freq, filter res, crusher
  rate, crusher bits across 6 tracks).
- **User preference to disable the halo.** YAGNI; if distracting in
  practice, a Preferences toggle is a small follow-up.
- **Animated transitions on halo opacity** when bound state changes.
  The 0.4 -> 0.85 step happens instantly. SwiftUI's default body diff
  handles the redraw.

## Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Visualization style | Outer halo arc (~32pt radius), live | Distinct from base value arc, no risk of "is this dimming a bug?" at depth=0. |
| When halo shows | Always when bound (faint static when inactive, bright + tracking when active) | At-a-glance "this knob is modulated" cue prevents "why is the value jumping" surprise. |
| Halo color | `theme.accent` | Theme-aware (Catppuccin peach / system accent). Same color family as `AssignmentBanner` and selection highlight. |
| Slice-D banner color | Fix to `theme.accent` in this slice | Consistency: banner currently hard-codes `Color.accentColor` and looks OS-blue under Catppuccin themes. |
| Refresh cadence | `TimelineView(.animation)` -> display refresh (~60Hz) | Decoupled from audio block rate. No SwiftUI invalidation churn from the audio thread. |
| Audio -> UI bridge | New `ModulationMonitorState` (lock-free, audio writes / UI reads) | Mirrors the existing `MeterState` pattern. |

## Architecture

### Audio publishes per-block

Slice B added a per-track `lfoModulation: [FXModulation]` accumulator.
The audio thread (in `SequencerCallback.swift`) accumulates offsets
each block, then `FXProcessor.process` consumes them and they're
discarded.

Slice E publishes a copy to a UI-readable lock-free state right
**after** accumulation, **before** consumption (so the published value
matches what the audio actually used this block):

```swift
// after the per-binding accumulation loop, per-track modulation reset etc
for t in 0..<lfoModulation.count {
    let m = lfoModulation[t]
    modMonitor.write(trackIndex: t, kind: .filterFreq, offset: m.filterFreqOffset)
    modMonitor.write(trackIndex: t, kind: .filterRes,  offset: m.filterResOffset)
    modMonitor.write(trackIndex: t, kind: .crushRate,  offset: m.crushRateOffset)
    modMonitor.write(trackIndex: t, kind: .crushBits,  offset: m.crushBitsOffset)
}
```

Each `write` is a single Double store (single-aligned, atomic on Apple
platforms). 24 stores per block. No allocations.

### `ModulationMonitorState` (new file)

`Sources/GroovyBox/Models/ModulationMonitorState.swift`:

```swift
import Foundation

/// Lock-free per-(track, param) modulation snapshot for the UI.
/// Audio thread writes after per-block accumulation; UI thread reads
/// via `TimelineView(.animation)` at display refresh.
///
/// Mirrors the slice-A `MeterState` pattern: pre-allocated flat
/// storage, single-aligned-property atomic loads/stores, no locks.
final class ModulationMonitorState: @unchecked Sendable {
    /// 6 tracks x 4 kinds = 24 slots, indexed `t * 4 + kindIndex`.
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

extension LFOParamKind {
    /// Stable index for `ModulationMonitorState` slot computation.
    /// Distinct from `String` rawValue which orders alphabetically.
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

### `SequencerEngine` exposes the monitor

```swift
let modMonitor = ModulationMonitorState()
```

Stored as `let`. Audio path uses it from inside `sequencerRender`'s
closure; UI reads it from FX panel knob bodies.

### UI reads via `TimelineView(.animation)`

`KnobView` gains an optional `modulationLookup: (() -> ModulationLookup?)?`.
When non-nil, it wraps its knob disc in `TimelineView(.animation)`:

```swift
TimelineView(.animation) { _ in
    if let lookup = modulationLookup?() {
        ZStack {
            knobDisc
            haloArc(modOffset: lookup.offset, bound: lookup.bound)
        }
    } else {
        knobDisc
    }
}
```

`TimelineView(.animation)` ticks at display refresh; the closure
re-evaluates and reads the latest published offset from
`ModulationMonitorState`.

`ModulationLookup` is a tiny value type with two fields:
- `offset: Double` -- the currently-published modulation offset
  (in normalized space; sum of all enabled LFOs' contributions
  per slice B's audio path).
- `bound: Bool` -- whether any LFO binding targets this (track,
  kind) pair, regardless of LFO enabled or depth. Drives the static
  affordance.

## Halo geometry

Outer arc at radius 32pt (knob disc is 28pt radius -- halo sits 4pt
outside). 2pt stroke width. Same trim formula as the base value arc
but using the **modulated** normalized value:

```swift
let baseNorm = normalizedValue  // 0...1, slice-A KnobView state
let modNorm = max(0, min(1, baseNorm + lookup.offset))
let trimEnd = 0.15 + modNorm * 0.7

Circle()
    .trim(from: 0.15, to: trimEnd)
    .stroke(theme.accent.opacity(opacityFor(lookup)), lineWidth: 2)
    .rotationEffect(.degrees(90))
    .frame(width: 64, height: 64)   // 32pt radius
```

The halo arc clips to the same 0...1 normalized space as the value
arc, so an LFO trying to push beyond saturates at the start/end of
the swing rather than wrapping. Slice B's audio-path math already
clamps the offset before applying it; the UI just mirrors this.

## Opacity rules

| State | Halo | Notes |
|---|---|---|
| Unbound | absent | Knob looks identical to today. No halo. |
| Bound, offset == 0 | 0.40 | LFO disabled or depth = 0. Halo at base position, faint. |
| Bound, offset != 0 | 0.85 | LFO active. Halo tracks live position. |

```swift
private func opacityFor(_ lookup: ModulationLookup) -> Double {
    guard lookup.bound else { return 0 }   // unreachable: caller checks bound first
    return lookup.offset == 0 ? 0.40 : 0.85
}
```

The 0.40 vs 0.85 step happens instantly when offset crosses zero. No
custom animation curve. SwiftUI's body diff handles the redraw.

## `KnobView` integration

The view declaration grows one optional property:

```swift
struct KnobView: View {
    // existing: label, value, range, color, curve, unit, help, etc.

    /// Optional modulation lookup closure. When non-nil and the
    /// returned `bound == true`, the view renders a halo overlay.
    var modulationLookup: (() -> ModulationLookup?)? = nil
}
```

`body` wraps `knobDisc` in a `Group` that branches on
`modulationLookup`:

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
        // existing label + value readout
    }
}

@ViewBuilder
private func haloArc(lookup: ModulationLookup) -> some View {
    let modNorm = max(0, min(1, normalizedValue + lookup.offset))
    let trimEnd = 0.15 + modNorm * 0.7
    Circle()
        .trim(from: 0.15, to: trimEnd)
        .stroke(theme.accent.opacity(lookup.offset == 0 ? 0.40 : 0.85),
                lineWidth: 2)
        .rotationEffect(.degrees(90))
        .frame(width: 64, height: 64)
}
```

`KnobView` already imports `@Environment(\.theme)` (existing field
`theme.accent` etc.).

## FX panel callsites

For each of the 4 target knobs in `FXPanel.swift`, pass the
`modulationLookup` closure. Example for filter freq:

```swift
KnobView(
    label: "FREQ", value: trackBinding(\.filterFreq), range: 20...20000,
    color: color, curve: 2.0, unit: "Hz",
    help: "Filter cutoff frequency (Hz)",
    modulationLookup: {
        let target = LFOTarget(trackIndex: trackIndex, kind: .filterFreq)
        return ModulationLookup(
            offset: engine.modMonitor.read(trackIndex: trackIndex, kind: .filterFreq),
            bound: engine.lfos.contains { lfo in
                lfo.bindings.contains { $0.target == target }
            }
        )
    }
)
.assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .filterFreq), engine: engine)
```

The `bound` walk is at most 4 LFOs x 4 bindings each = 16 comparisons
per UI frame per knob. Cheap. If profiling later shows it hot, we
move it to a per-frame cache on `engine` keyed by `LFOTarget`.

The same shape applies to filterRes / crushRate / crushBits.

## Slice-D banner color cleanup

`Sources/GroovyBox/Views/Routing/AssignmentBanner.swift` currently:

```swift
.background(Color.accentColor.opacity(0.9))
```

renders OS-blue under any theme variant other than System. Switch to:

```swift
@Environment(\.theme) private var theme
...
.background(theme.accent.opacity(0.9))
```

So the banner matches the halo, the routing-window sidebar
selection, and the rest of the chrome under Catppuccin Mocha
(peach), Macchiato (purple), Frappé, Latte.

## Future visual conventions

The slice-E halo is the first piece of a longer-term modulation
visualization vocabulary. We agree to the following so future slices
don't collide:

| Affordance | Means | Where | Slice |
|---|---|---|---|
| Outer halo arc, theme accent, continuous | LFO / envelope follower modulating live | ~32pt radius around the knob | E (this slice) |
| Small badge dot, distinct color (TBD when P-Locks land) | At least one sequencer step P-Locks this param | On the knob (corner badge) AND on each P-Locked step cell in the sequencer grid | Future, after P-Locks ship |

The two are orthogonal: a knob can have a moving halo (LFO is driving)
AND a static dot (P-Lock exists on some step) at the same time. The
dot's corner-badge position doesn't conflict with the halo's
outer-ring placement, so we lock nothing in by deferring the dot.

## Threading

- Audio thread: `modMonitor.write(...)` per (track, kind) per block.
  4 stores per track per block = 24 stores. No allocations.
- UI thread: `modMonitor.read(...)` from inside `TimelineView`'s
  closure. Plain Double load.
- Single-aligned-property reads/writes are atomic on Apple
  platforms; no locks. Same convention as the rest of the audio
  path.
- The published value lags audio by at most one block (audio writes,
  next display frame reads). Visually imperceptible.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Models/ModulationMonitorState.swift` | **Create.** Lock-free monitor state. |
| `Sources/GroovyBox/DSP/LFO.swift` | Add `LFOParamKind.rawIndex` for stable monitor slot computation. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Add `let modMonitor = ModulationMonitorState()`. Pass `&self.modMonitor` (or by reference -- it's a class) into the source-node closure for `sequencerRender`. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | New `modMonitor: ModulationMonitorState` parameter. After the per-binding accumulation loop, write all 24 offsets to the monitor. |
| `Sources/GroovyBox/Views/KnobView.swift` | Add `modulationLookup: (() -> ModulationLookup?)?` property. Wrap `knobDisc` in `TimelineView(.animation)` when non-nil; render halo arc when `bound`. |
| `Sources/GroovyBox/Views/FXPanel.swift` | Pass `modulationLookup` closure to all 4 FX target knobs (filterFreq, filterRes, crushRate, crushBits). |
| `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift` | `.background(theme.accent.opacity(0.9))` instead of `Color.accentColor.opacity(0.9)`. Add `@Environment(\.theme)`. |
| `Tests/GroovyBoxTests/ModulationMonitorStateTests.swift` | **Create.** Round-trip per-target write/read + bounds-guard test. |

Plus a small `ModulationLookup` value type (where it lives is
implementer's choice; either alongside the monitor in
`ModulationMonitorState.swift` or in `KnobView.swift`).

## Tests

In `ModulationMonitorStateTests.swift`:

```swift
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
```

No SwiftUI rendering tests. UI verified manually.

## Manual smoke test

After all tasks land:

1. Open routing window, bind LFO 1 -> kick filter freq, depth 0.5.
   Toggle LFO 1 enabled.
2. Activate kick filter (FX panel filter pill on). FREQ knob shows a
   halo at 0.85 opacity that tracks the LFO sweep on play.
3. Disable LFO 1. Halo drops to 0.4 opacity at the base position.
4. Disable kick filter. Halo still visible (binding still exists).
5. Remove the binding via the routing window detail panel. Halo
   disappears entirely.
6. Bind 2 LFOs to the same knob with different shapes. Hit play.
   Halo position reflects the summed offset (slice B's accumulation).
7. Switch theme from System to Catppuccin Mocha. Halo and
   `AssignmentBanner` both render in peach (`#fab387`).

## Out of scope (recap)

- P-Lock badge dot.
- Per-LFO-source halo splitting.
- Master FX / synth params / non-FX knobs as halo targets.
- User-facing toggle to disable the halo.
- Halo opacity transitions on bound-state changes.
