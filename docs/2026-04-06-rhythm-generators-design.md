# Rhythm Generators + Editor Redesign -- Design Spec (v0.2)

**Goal:** Implement all rhythm generator algorithms with per-track selection, redesign the editor panel to show sub-tracks and algorithm-specific controls, and add per-voice panning for multi-stem generators.

**Scope:** Rhythm algorithms, editor panel UI, per-voice panning. Not in scope: new synth engines (v0.3), effects (v0.4), pattern save/load (deferred to after this milestone to focus on rhythm).

---

## Rhythm Algorithms

### Naming Convention

All algorithms maintain attribution in their display name:

| Struct Name | Display Name | Subtitle |
|---|---|---|
| `EuclideanGenerator` | Euclidean (Bjorklund) | Distributed beats |
| `AksakGenerator` | Aksak | Additive grouping |
| `PolyrhythmGenerator` | Polyrhythm | Dual euclidean overlay |
| `PhaseGenerator` | Phase (Reich) | Shifted copy |
| `GolombGenerator` | Golomb | Maximum interval variety |
| `DrunkGenerator` | Drunk Drummer | Probabilistic walk |
| `FibonacciGenerator` | Fibonacci | Mathematical sequence |
| `CellularGenerator` | Cellular Automaton | Wolfram rules |

Manual mode has no generator -- the user toggles steps directly.

### Single-Track Generators

These produce one `[Bool]` array per track. No sub-tracks needed.

**Euclidean (Bjorklund):**
- Parameters: k (beats), n (steps)
- Presets: Clave E(3,8), Son E(5,8), Aksak E(4,9), Bossa E(5,16), Samba E(7,16)
- UI: two sliders + preset picker

**Aksak:**
- Parameters: groups array of 2s and 3s
- Presets: 5=[2,3], 7a=[3,2,2], 7b=[2,2,3], 8=[3,3,2], 10=[2,3,2,3]
- UI: block builder -- tap 2 or 3 to append, tap block to remove, drag to reorder
- Shows formula: "3 + 2 + 2 = 7"

**Golomb:**
- Parameters: order (4-8)
- UI: single slider
- Uses pre-computed optimal rulers

**Drunk Drummer:**
- Parameters: density (0-1)
- UI: density slider + reroll button
- Stochastic -- different result each generate() call

**Fibonacci:**
- No parameters
- Fixed positions: 0, 1, 2, 3, 5, 8, 13
- UI: just an explanation of the concept

**Cellular Automaton:**
- Parameters: rule (0-255)
- UI: rule slider + preset buttons for rules 30, 90, 110, 150, 182
- One-line description per preset rule

### Multi-Track Generators

These produce output that requires sub-tracks within a single lane. Both sub-tracks use the same synth engine but can differ in panning and timbre.

**Polyrhythm:**
- Parameters: k1, n1 (Stem A euclidean), k2, n2 (Stem B euclidean)
- Sub-tracks: Stem A and Stem B
- Combined output: OR of both stems
- UI: two pairs of k/n sliders, shows lcm(n1,n2) period hint
- Audio: Stem A panned left, Stem B panned right (configurable)

**Phase (Reich):**
- Parameters: source pattern (editable), offset (0 to stepCount-1)
- Sub-tracks: SOURCE (editable) and SHIFTED (read-only, auto-generated)
- Combined output: OR of source and shifted
- UI: editable source row, read-only shifted row, read-only result row, offset slider
- Audio: source panned left, shifted panned right (configurable)

### Multi-Track Audio Features

Both Polyrhythm and Phase get these additional controls:

- **Pan spread** (0-100%): 0% = both centered, 100% = hard left/right
  - Default: 60%
- **Timbre drift** (0-100%): how much the secondary stem's synth params deviate
  - 0% = identical sound, 100% = full random variation within param ranges
  - Default: 15%
  - Mirrors natural performer divergence in acoustic phase pieces

---

## Per-Voice Panning

### Voice Struct Change

```swift
struct Voice {
    var trackIndex: Int = 0
    var sample: [Float] = []
    var position: Int = 0
    var velocity: Float = 0
    var gain: Float = 0
    var pan: Float = 0        // -1.0 (left) to +1.0 (right), 0 = center
    var isActive: Bool = false
    var isFadingOut: Bool = false
    var fadeRemaining: Int = 0
}
```

### Mixing Change in SequencerCallback

Currently:
```
left += s
right += s
```

After:
```
let leftGain = min(1.0, 1.0 - pan)   // pan=0: 1.0, pan=1: 0.0, pan=-1: 1.0
let rightGain = min(1.0, 1.0 + pan)  // pan=0: 1.0, pan=1: 1.0, pan=-1: 0.0
left += s * leftGain
right += s * rightGain
```

Equal-power panning would be more accurate but linear panning is fine for a step sequencer.

### Pan Sources

- **Manual mode, single-stem algorithms:** pan = 0 (center, default)
- **Multi-stem Stem A:** pan = -panSpread
- **Multi-stem Stem B / shifted:** pan = +panSpread
- **Per-track panning** (future): settable in mixer panel, added to the generator's pan

Pan is stored on the voice at activation time. The audio callback reads it per-voice -- no string lookups, no conditionals.

---

## Visualisation: Hybrid Approach

### Main Grid (always compact)

All 6 tracks show as single rows regardless of algorithm complexity.

- **Single-stem algorithms:** normal step row, same as manual
- **Multi-stem algorithms:** merged view showing combined result
  - Source steps: solid, full opacity
  - Secondary steps: dashed border, reduced opacity
  - Overlap steps: bright, subtle white border

Each track label shows the algorithm name as a small badge:

```
KICK     SNARE    HIHAT     OPEN    CLAP     BASS
E(5,16)  Manual   Phase +3  Manual  Drunk    Manual
```

### Editor Panel (expanded sub-rows)

When a multi-stem track is selected in the editor, the panel expands to show individual sub-rows:

**Phase (Reich) example:**
```
SOURCE   [##.##.##.##.##.##.##.##]   <- editable, full size
+3 SHIFT [..###.##.##.##.##.##.##]   <- read-only, dimmed, smaller
RESULT   [##.##.##.##.##.##.##.##]   <- read-only, dimmed, shows OR
```

**Polyrhythm example:**
```
STEM A   [#..#..#..#..#..#..]   <- editable (its own k/n sliders)
STEM B   [#...#...#...#...]     <- editable (its own k/n sliders)
RESULT   [#..##.#..#..#..#.]    <- read-only, shows OR
```

**Single-stem algorithm example (Euclidean on KICK):**
```
KICK     [#..#..#..#..#..#..#..]   <- generated, toggleable
```
No sub-rows needed. Just the step row + algorithm-specific controls below.

### Algorithm Controls in Editor Panel

The editor panel tab bar gains the algorithm as a tab:

```
[KICK] [SNR] [HH] [OPN] [CLP] [BAS]          [EUCLIDEAN] SOUND MIX
```

The algorithm tab is dynamic -- it shows the name of the currently selected algorithm and its specific controls:

- **Manual:** no algorithm tab shown, step row is directly editable
- **Euclidean:** k slider, n slider, preset dropdown
- **Aksak:** block builder (2/3 buttons), formula display
- **Phase:** offset slider, pan spread slider, timbre drift slider
- **Polyrhythm:** k1/n1 sliders, k2/n2 sliders, pan spread, timbre drift
- **Drunk:** density slider, reroll button
- **Golomb:** order slider
- **Fibonacci:** description text only
- **Cellular:** rule slider, preset buttons with descriptions

### Algorithm Selector

A dropdown or picker in the editor panel to switch between algorithms:

```
[Manual] [Euclidean] [Aksak] [Phase] [Poly] [Drunk] [Golomb] [Fib] [Cell]
```

When switching algorithms, the step pattern regenerates immediately. The previous manual steps are preserved separately so switching back to Manual restores them.

---

## RhythmMode Enum Changes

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
}
```

Each generator struct conforms to `RhythmGenerator` and holds its own parameters.

### TrackState Changes

```swift
struct TrackState {
    // ... existing fields
    var rhythmMode: RhythmMode
    var manualSteps: [Bool]       // preserved when switching away from manual
    var panSpread: Float          // for multi-stem modes, 0-1
    var timbreDrift: Float        // for multi-stem modes, 0-1
}
```

### Generate Flow

1. User changes algorithm parameters (slider, preset, etc.)
2. `generator.generate()` called, returns `[Bool]`
3. For multi-stem: two generate calls (or one with two outputs)
4. Steps written to pending pattern
5. `needsSwap = true`
6. Audio callback picks up new steps at next step boundary

For multi-stem generators, the combined (OR'd) result goes into `track.steps`. Sub-track patterns are stored on the generator itself for UI display. The audio callback doesn't know about sub-tracks -- it just plays `track.steps` and applies the per-voice pan.

### Multi-Stem Voice Activation

When a multi-stem track triggers at a step:
- Check if Stem A is active at this step -> activate voice with pan = -panSpread
- Check if Stem B is active at this step -> activate voice with pan = +panSpread
- If both active -> two voices triggered (one per stem)

This requires the callback to know about sub-track patterns, not just the combined steps. Store sub-track step arrays alongside the combined steps.

---

## File Structure

```
Sources/GroovyBox/
  RhythmGenerators/
    RhythmGenerator.swift           # Protocol + RhythmMode enum (expand)
    EuclideanGenerator.swift
    AksakGenerator.swift
    PolyrhythmGenerator.swift
    PhaseGenerator.swift
    GolombGenerator.swift
    DrunkGenerator.swift
    FibonacciGenerator.swift
    CellularGenerator.swift
  Sequencer/
    SequencerPattern.swift          # Modify: add pan, panSpread, timbreDrift, manualSteps
    SequencerCallback.swift         # Modify: per-voice panning, multi-stem triggering
    PatternView.swift               # Modify: algorithm switching, sub-track access
  Views/
    EditorPanel.swift               # Modify: algorithm tab, dynamic controls
    AlgorithmControls/
      EuclideanControls.swift       # k/n sliders + presets
      AksakControls.swift           # Block builder
      PhaseControls.swift           # Offset + pan + drift sliders
      PolyrhythmControls.swift      # Dual k/n + pan + drift
      DrunkControls.swift           # Density + reroll
      GolombControls.swift          # Order slider
      CellularControls.swift        # Rule slider + presets
    AlgorithmPicker.swift           # Algorithm selector dropdown
Tests/
  RhythmGeneratorTests.swift        # Expand: test each algorithm
```

---

## Testing Strategy

**Algorithm correctness:**
- Euclidean E(3,8) = [1,0,0,1,0,0,1,0]
- Euclidean E(5,16) = known Bossa pattern
- Aksak [3,2,2] = [1,0,0,1,0,1,0,...padded]
- Fibonacci positions = [0,1,2,3,5,8,13]
- Golomb order 6 = [0,1,4,9,11,15]
- Phase with offset 0 = source pattern unchanged
- Phase with offset 3 = source shifted right by 3

**Multi-stem:**
- Polyrhythm combined = OR of both stems
- Phase combined = OR of source and shifted

**Audio:**
- Per-voice pan: pan=0 produces equal L/R, pan=-1 produces L only
- Multi-stem voices trigger with correct pan values
