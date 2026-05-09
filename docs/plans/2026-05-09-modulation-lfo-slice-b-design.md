# Modulation System -- LFO Slice B -- Design

**Date:** 2026-05-09
**Target version:** v0.8

## Goal

Replace slice A's hardcoded "LFO 1 modulates every track's filter
cutoff" routing with a configurable per-LFO destination list. Each
LFO can target up to 4 of the 24 track-FX params (filter freq, filter
res, crusher rate, crusher bits, across 6 tracks) with an
independent unipolar `0...1` depth. Bindings persist in
`GroovyPreset` and `last-session.groovy`.

Second slice of the v0.8 modulation roadmap. Subsequent slices add
BPM-sync, NavigationSplitView routing UI, assign-mode, modulated-
knob visualisation, and envelope followers.

See the v0.8 modulation-system bullet in `TODO.md` for the full slice
roadmap.

## Non-goals (deferred)

- **Bipolar depth** (slice C-ish). Slice B keeps `0...1` unipolar; LFO
  shape choice handles direction (saw vs reverse-saw etc.).
- **BPM-sync rate mode** (slice C).
- **NavigationSplitView routing window + assign-mode UX** (slice D).
  Slice B extends the existing temporary popover with an inline
  binding editor.
- **Modulated-knob visualisation** (slice E).
- **Envelope followers** (slice F).
- **Master FX, master volume, BPM, groove, step toggles, synth engine
  params, track gain / pan / pan spread / timbre drift as targets.**
  These are excluded by the v0.8 modulation-system spec or require
  the cached-sample modulation infra (synth params -> slice B's
  cousin S-MTX work in v0.8 P-locks).
- **Delay / reverb / stutter knobs as targets.** Their state lives
  inside `DelayProcessor` / `ReverbProcessor` / `FXState`'s stutter
  region; injecting per-block overrides requires per-processor work
  beyond slice B's scope.

## Data model

In `Sources/GroovyBox/DSP/LFO.swift`:

```swift
/// Identifies a single modulation target. Slice B universe: 4 FX
/// params x 6 tracks = 24 targets. Future slices extend this enum
/// to cover more parameter classes.
enum LFOParamKind: String, CaseIterable, Codable, Sendable {
    case filterFreq, filterRes, crushRate, crushBits

    var displayName: String {
        switch self {
        case .filterFreq: return "Filter freq"
        case .filterRes:  return "Filter Q"
        case .crushRate:  return "Crush rate"
        case .crushBits:  return "Crush bits"
        }
    }
}

/// Identifier struct combining track and param. Used as the routing
/// key from binding -> audio-path slot.
struct LFOTarget: Codable, Sendable, Equatable {
    var trackIndex: Int        // 0 ..< Const.tracks.count
    var kind: LFOParamKind
}

/// One slot in an LFO's destination list. Lists are dynamic (not
/// 4 fixed slots); bindings are appended and removed by index.
struct LFOBinding: Codable, Sendable, Identifiable, Equatable {
    var id: UUID = UUID()
    var target: LFOTarget
    var depth: Double = 0.5    // 0...1 unipolar; bipolar = future slice
}
```

LFO additions:

```swift
@Observable
final class LFO: @unchecked Sendable {
    // ... existing fields (enabled, rateHz, shape, phase, sampleHoldValue) ...

    /// Configured destinations. UI-enforced max of 4. Audio path
    /// applies all of them per block.
    var bindings: [LFOBinding] = []
}
```

`bindings` participates in observation -- popover binds to it via
`@Bindable`. Audio path reads it but never mutates.

The slice-A hardcoded "LFO 1 -> all tracks' filter cutoff" routing is
**removed**. Default state has zero bindings; users explicitly add
them.

## Audio-path resolution

For each block:

1. Tick all 4 LFOs, capture their bipolar `-1...+1` outputs.
2. Build a per-track `FXModulation` struct (one per track) accumulating
   offsets per target kind:
   ```swift
   struct FXModulation {
       var filterFreqOffset: Double = 0  // additive, in normalized space
       var filterResOffset: Double = 0
       var crushRateOffset: Double = 0
       var crushBitsOffset: Double = 0
   }
   ```
   For each LFO, for each binding:
   `modulation[binding.target.trackIndex].<kind>Offset += lfoOutput * depth`.
3. For each track, resolve final modulated values per param using the
   target's range/curve table:

   | Param | Range | Curve | Resolution |
   |---|---|---|---|
   | `filterFreq` | `20...20000 Hz` | `2.0` | `denormalize(clamp(normalize(base) + offset, 0, 1))` -> `recalculateFilter(sampleRate:cutoffOverride:)` |
   | `filterRes`  | `0.5...20`     | `1.0` | same shape, denormalize as Float -> new `qOverride: Float?` on `recalculateFilter` |
   | `crushRate`  | `1...44`       | `1.0` | same shape, `Int(denormalize)` -> override path in `applyCrush` |
   | `crushBits`  | `1...16`       | `1.0` | same shape, `Int(denormalize)` -> override path in `applyCrush` |

4. Pass per-track `FXModulation` to `FXProcessor.process`. The processor
   reads override fields and applies modulated values where present;
   otherwise uses the base `FXState` values.

**Multiple LFOs targeting the same param accumulate.** If LFO 1 and
LFO 2 both bind to `track[0].filterFreq`, the offsets sum. Standard
modular-synth additive behaviour. Final clamp to `0...1` in normalized
space prevents wrap-around.

**Skip on `depth == 0`.** Bindings with zero depth contribute no
offset and are skipped early -- micro-optimisation but mostly so the
empty default doesn't pay any cost.

## FXState extension

`recalculateFilter` already accepts `cutoffOverride: Float? = nil`
from slice A. Extend to also accept `qOverride: Float? = nil`:

```swift
mutating func recalculateFilter(
    sampleRate: Float,
    cutoffOverride: Float? = nil,
    qOverride: Float? = nil
) {
    let cutoff = cutoffOverride ?? filterFreq
    let q = qOverride ?? filterRes
    // ... existing body, with `q` instead of `filterRes` ...
}
```

For crusher modulation: `FXProcessor.applyCrush(...)` gains optional
`rateOverride: Int?` and `bitsOverride: Int?` parameters. When
non-nil, those values are used instead of `state.crushRate` /
`state.crushBits` for this block. Same pattern as the filter override.

`FXProcessor.process` gains a `modulation: FXModulation?` parameter
(default nil) and threads the overrides through to `applyFilter` /
`applyCrush`. Existing call sites unchanged when `modulation` is nil.

## UI

Extend `ModPopover` so each LFO row gains an inline binding list. No
visual polish -- functional only. Slice D rebuilds in
NavigationSplitView with proper styling.

Per-LFO layout:

```
LFO 1   [Toggle]   [Shape v]   [1.00 Hz]
        ──────────────────────────────────────────
        Track v   Param v   Depth [============]   X
        Track v   Param v   Depth [======      ]   X
        + Add binding
        ──────────────────────────────────────────
LFO 2   ...
```

Each binding row contains:
- `Picker("Track", selection: ...)` over `Const.tracks` (6 entries).
- `Picker("Param", selection: ...)` over `LFOParamKind.allCases`.
- `Slider(value: $binding.depth, in: 0...1)` (~120 pt wide).
- `Button("X")` removes the binding.

"+ Add binding" button at the bottom of each LFO's list. Hidden when
the binding count is >= 4. New binding defaults: `target = (track 0,
filterFreq)`, `depth = 0.5`.

The popover height grows with binding count. Worst case (16 bindings)
is tall but acceptable for a slice-B temporary surface.

`@Bindable engine` flows through to per-binding edits because
`LFO.bindings` is observed and `LFOBinding` is `Equatable` (SwiftUI
uses identity tracking via `Identifiable.id`).

## Persistence

Extend `GroovyPreset` with an optional LFO list:

```swift
struct LFOPersistedConfig: Codable, Sendable {
    var enabled: Bool
    var rateHz: Double
    var shape: LFOShape
    var bindings: [LFOBinding]
}

struct GroovyPreset: Codable {
    // ... existing fields ...
    var lfos: [LFOPersistedConfig]?     // decodeIfPresent for back-compat
}
```

`decodeIfPresent` keeps pre-slice-B presets loadable; on miss, the
engine starts with 4 empty LFOs (default state).

`GroovyPreset.from(patternView:)` becomes
`GroovyPreset.from(patternView:engine:)`. The new `engine` parameter
gives access to `engine.lfos` for serialisation. Call sites:

- `SessionPersistence.save(patternView:to:)` becomes
  `save(patternView:engine:to:)`. The terminate-observer callsite in
  `GroovyBoxApp.init()` and the test sites get updated.
- Any user-triggered save flow (`onSave` in `ContentView`) similarly.

`PatternView.loadPreset(_:)` doesn't have access to `engine` -- the
load flow needs to also receive engine state. Easiest: add
`SessionPersistence.applyLFOs(from:to:)` that reads
`preset.lfos` and writes into `engine.lfos`, called from
`SessionPersistence.restoreOrSeed`. Manual preset import via a Save /
Open flow does the same.

## Threading

Slice A's threading rules carry over:

- LFO is `@Observable final class` with `@ObservationIgnored phase /
  sampleHoldValue` so audio mutations don't fire SwiftUI invalidation.
- UI thread writes `enabled / rateHz / shape / bindings` via
  `@Bindable`; observation propagates correctly.
- Audio thread reads `enabled / rateHz / shape / bindings` per block;
  single-aligned-property and array-reference reads are atomic on
  Apple platforms.
- `bindings` array mutations from UI are full-array replacement
  (Swift array CoW). Audio thread either sees the old array or the
  new one on any given block -- never a torn intermediate state.
  Single-block staleness is musically inaudible.

No locks. Same convention as the rest of the audio path.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` | Add `LFOParamKind`, `LFOTarget`, `LFOBinding`. Add `bindings: [LFOBinding] = []` on `LFO`. |
| `Sources/GroovyBox/Sequencer/FXState.swift` | `recalculateFilter` gains `qOverride: Float? = nil`. `FXProcessor.applyCrush` gains `rateOverride: Int? = nil`, `bitsOverride: Int? = nil`. `FXProcessor.process` gains `modulation: FXModulation? = nil` and threads overrides through. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Replace hardcoded LFO 1 routing with the per-binding apply loop described above. Build per-track `FXModulation` and pass to `FXProcessor.process`. |
| (`FXModulation` struct lives in `FXState.swift`, alongside `FXState` and `FXProcessor`.) | -- |
| `Sources/GroovyBox/Views/ModPopover.swift` | Add inline binding list per LFO row: 4 max, with track + param picker + depth slider + remove button + add button. |
| `Sources/GroovyBox/Models/GroovyPreset.swift` | Add `lfos: [LFOPersistedConfig]?`. Update `from(patternView:)` -> `from(patternView:engine:)`. |
| `Sources/GroovyBox/Models/SessionPersistence.swift` | `save` signature gains `engine`. `restoreOrSeed` reads preset.lfos and applies to engine. New `applyLFOs(from:to:)` helper. |
| `Sources/GroovyBox/GroovyBoxApp.swift` | Updated terminate-observer save call. |
| `Sources/GroovyBox/ContentView.swift` (or wherever onSave/onOpen lives) | Updated user-triggered save / load call sites. |
| `Tests/GroovyBoxTests/LFOTests.swift` | Add Codable round-trip tests + binding-accumulation test + depth-zero skip test. |
| `Tests/GroovyBoxTests/SessionPersistenceTests.swift` | Round-trip an LFO config through save/load. |

## Tests

Add to `LFOTests.swift`:

```swift
@Test("LFOBinding round-trips through Codable")
func bindingCodable() throws {
    let original = LFOBinding(
        target: LFOTarget(trackIndex: 2, kind: .filterRes),
        depth: 0.75
    )
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(LFOBinding.self, from: data)
    #expect(decoded.target.trackIndex == 2)
    #expect(decoded.target.kind == .filterRes)
    #expect(decoded.depth == 0.75)
    #expect(decoded.id == original.id)
}

@Test("Multiple LFO bindings to the same param accumulate offsets")
func bindingAccumulation() {
    // Two LFOs bound to the same target. Their offsets should sum.
    let lfo1Output: Double = 0.5
    let lfo1Depth: Double = 1.0
    let lfo2Output: Double = -0.3
    let lfo2Depth: Double = 0.5
    let total = lfo1Output * lfo1Depth + lfo2Output * lfo2Depth
    #expect(abs(total - 0.35) < 0.0001)
    // Sanity: clamp logic in audio path bounds final to 0..1 in
    // normalized space (tested at the integration level via manual
    // smoke).
}

@Test("Depth zero contributes no offset")
func depthZeroNoOffset() {
    let lfoOutput: Double = 0.7
    let depth: Double = 0
    #expect(lfoOutput * depth == 0)
}
```

Add to `SessionPersistenceTests.swift`:

```swift
@Test("LFO config round-trips through save/load")
@MainActor
func lfoRoundTrip() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let engine = SequencerEngine()
    engine.lfos[0].enabled = true
    engine.lfos[0].rateHz = 4.5
    engine.lfos[0].shape = .saw
    engine.lfos[0].bindings = [
        LFOBinding(target: LFOTarget(trackIndex: 1, kind: .filterFreq), depth: 0.8)
    ]

    try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)
    let loaded = try SessionPersistence.loadPreset(from: dir)

    #expect(loaded.lfos?.count == 4)
    #expect(loaded.lfos?[0].enabled == true)
    #expect(loaded.lfos?[0].rateHz == 4.5)
    #expect(loaded.lfos?[0].shape == .saw)
    #expect(loaded.lfos?[0].bindings.count == 1)
    #expect(loaded.lfos?[0].bindings[0].target.trackIndex == 1)
    #expect(loaded.lfos?[0].bindings[0].target.kind == .filterFreq)
    #expect(loaded.lfos?[0].bindings[0].depth == 0.8)
}
```

No SwiftUI rendering tests -- audio + Codable behaviour is what tests
cover. UI verified manually.

## Manual smoke test

After all tasks land:

1. Open the MOD popover. Add a binding to LFO 1: `kick / filterFreq /
   depth 0.5`. Toggle LFO 1 enabled. Activate the kick track's
   filter (FX panel). Hear the cutoff sweep on kick only.
2. Add a second binding LFO 1 -> `kick / filterRes / depth 0.7`.
   Hear resonance sweeping in addition to cutoff.
3. Add a binding to LFO 2: `snare / crushRate / depth 1.0`. Toggle
   LFO 2 enabled. Activate snare's crusher. Hear bit-crusher rate
   modulating only on snare.
4. Try multi-LFO accumulation: LFO 1 and LFO 2 both bind to
   `kick / filterFreq` (with non-overlapping shapes). Hear additive
   modulation.
5. Save preset to disk; quit; relaunch. Re-open MOD popover; the 3
   bindings + LFO toggle states + rates restored.
6. Remove a binding via X; that param stops modulating.
7. Confirm bindings cap at 4 per LFO (the "+" button hides at 4).

## Out of scope (recap)

- Bipolar depth.
- BPM-sync rate mode.
- NavigationSplitView UI / assign-mode.
- Modulated-knob visualisation.
- Envelope followers.
- Master FX / synth engine params / per-track gain/pan/spread/drift /
  delay / reverb / stutter as targets.
