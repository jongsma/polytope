# FM4Op Engine -- Design

**Date:** 2026-05-02
**Target version:** v0.7 (Native UI + Liquid Glass)
**TODO bullet:** "FM 4-operator engine -- extend 2-op with DX7-style algorithms, full TX81Z 8 waveforms, engine grouping sub-menu"

## Goal

Add a 4-operator FM synthesis engine alongside the existing `FM2OpEngine`,
inspired by the Yamaha TX81Z 4-op family but not an authentic clone. Ships
8 algorithms, 8 sine-derived waveforms per operator, per-op self-feedback,
per-op AD envelopes, and a nested "FM" sub-menu in the engine pulldown so
users can pick FM2Op (cheap) or FM4Op (heavier, more flexible).

## Non-goals

- Replacing FM2Op. FM2Op stays so older / smaller iPads (post-v1.0) can run
  the cheaper engine. See `feedback_engine_scope_rhythm_box` and
  `project_engine_cpu_scaling` memories for the rationale.
- Authentic TX81Z reproduction. The algorithm graph is *inspired by* TX81Z
  but designed for timbral variety in a step-sequencer rather than DX-patch
  compatibility.
- Full ADSR. The rhythm-box use case has no note-off; sustain / release add
  no expressive value here. Deferred to the planned Groovy.au port (v1.x).
- Preset migration FM2Op → FM4Op. Routing differences make any auto-mapping
  lossy; users re-dial.
- LFOs / modulation matrix. Tracked separately under v0.8.
- Mobile/iPad performance tuning. Tracked under v1.0.

## Architecture

### Files

| File | Change |
|---|---|
| `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift` | **new** -- the engine |
| `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift` | set `let group: String? = "FM"` so it nests alongside FM4Op in the pulldown |
| `Sources/GroovyBox/SynthEngines/SynthEngine.swift` | append `FM4OpEngine()` to `SynthEngines.all` after `FM2OpEngine()`; add an optional `group: String?` field to the protocol with a default `nil` extension |
| `Sources/GroovyBox/Views/EditorPanel.swift` | extend `engineMenu` to render grouped engines as a nested `Menu("FM")` when `≥ 2` engines share a group; ungrouped engines stay flat |
| `Sources/GroovyBox/Views/SoundEditor.swift` | append `"op3", "op4"` to `stageOrder` so groups render in 1 → 2 → 3 → 4 order |
| `Tests/GroovyBoxTests/FM4OpTests.swift` | **new** -- mirror `FM2OpTests` (8 tests, see Tests section) |
| `docs/engines/SYNTH_ENGINES.md` | new `FM4Op` section after the FM2Op block |
| `docs/engines/NEW_SYNTH_ENGINES.md` | mark item 1's 4-op portion `[DONE]`; remove the stale 2-algo proposal |
| `TODO.md` | move "FM 4-operator engine" bullet from v0.7 to "Done (post-v0.6)" with date + summary |
| `README.md` | bump engine count if enumerated |

### Protocol addition

```swift
protocol SynthEngine: Sendable {
    // ... existing fields ...
    var group: String? { get }   // nil = ungrouped, top-level entry
}

extension SynthEngine {
    var group: String? { nil }
}
```

`FM2OpEngine.group = "FM"`, `FM4OpEngine.group = "FM"`. All other engines
inherit the default `nil`. No persistence change -- presets continue to
store `engine: "FM2Op"` / `"FM4Op"` strings.

### Engine pulldown (nested rendering)

`EditorPanel.engineMenu` partitions `SynthEngines.all` into:

1. Ungrouped engines (`engine.group == nil`), rendered as flat `Button`s in
   declaration order (the current code path).
2. Per-group dicts keyed by `engine.group!`, rendered as nested
   `Menu("<group>")` blocks containing one `Button` per member.

A `Divider()` separates ungrouped from grouped sections in the menu.

The pulldown's *displayed* value when an FM engine is selected stays the
engine's full name ("FM2 Op" / "FM4 Op") -- only the nested *list* shows
them under "FM ▶". The tonal/percussion icon (`pianokeys` / `drum`)
stays on each leaf button. Groups don't get an icon.

Selection check (`Image(systemName: "checkmark")` on the active engine)
lives on the inner button as today.

### Sound-editor stage order

Append `"op3", "op4"` after `"op2"` in `SoundEditor.stageOrder`:

```swift
"smack", "head", "body", "wire", "tone", "air",
"fm", "op1", "op2", "op3", "op4", "wg", "vo", "pu", "st", "pd", "sc",
"click", "sub", "pitch", "ks", "lp",
"drive", "fold", "asym", "hp"
```

The existing `groupedParams()` then renders FM4Op as five rows:

```
[ FM ]   algo / pitch / drive / hp                          (4 knobs)
[ OP1 ]  freq / wave / level / attack / decay / feedback    (6 knobs)
[ OP2 ]  freq / wave / level / attack / decay / feedback    (6 knobs)
[ OP3 ]  freq / wave / level / attack / decay / feedback    (6 knobs)
[ OP4 ]  freq / wave / level / attack / decay / feedback    (6 knobs)
```

The FX-row gradient-fade ("more →" cue) handles overflow on narrow
windows; no other layout changes needed.

## Algorithms

8 algorithms, indexed 1-8. Each defines (a) which ops are *carriers*
(their output sums into the final mix) and (b) which *edges* route phase
modulation (source op's output adds `srcOut * srcLevel * 2π` to target
op's phase). All ops also self-feedback when their `op{N}_feedback > 0`.

| # | Edges (mod → tgt) | Carriers | Sound |
|---|---|---|---|
| 1 | 4 → 3, 3 → 2, 2 → 1 | {1} | Linear chain -- brightest serial FM, brassy / lead |
| 2 | 4 → 2, 3 → 2, 2 → 1 | {1} | Stacked mods -- two mods sum into Op2 then chain to Op1; gnarly / aggressive |
| 3 | 4 → 3, 3 → 1, 2 → 1 | {1} | Dual mod path -- Op4→Op3→Op1 plus Op2→Op1 in parallel; thick / detuned-feeling |
| 4 | 4 → 3, 2 → 1 | {1, 3} | Two pairs -- DX7 EP gesture; two carriers each with one mod |
| 5 | 4 → 1, 3 → 1, 2 → 1 | {1} | Triple mod, one carrier -- dense additive-modulator timbre |
| 6 | 4 → 3 | {1, 2, 3} | One mod, three carriers -- additive base + sparkle on Op3 |
| 7 | 3 → 2 | {1, 2, 4} | Mid mod -- Op2 gets a single mod; Op1 / 2 / 4 sum |
| 8 | (none) | {1, 2, 3, 4} | Full additive -- all four carriers, no FM (bell, organ cluster) |

### Topological-order safety

Every edge in every algorithm above points from a higher-indexed op to a
lower-indexed one (4 → 3, 3 → 2, etc.). Iterating `opIdx` from 4 down to
1 in the render loop therefore always has each source op already computed
when its target op needs it. This invariant is enforced by the
`testAlgoEdgesAreTopological` unit test.

### Static routing tables

```swift
// Each entry: list of (source, target) op-index pairs (1-based to match knob naming).
// Empty list = pure additive (algo 8).
private static let algoEdges: [[(src: Int, tgt: Int)]] = [
    [(4, 3), (3, 2), (2, 1)],   // 1
    [(4, 2), (3, 2), (2, 1)],   // 2
    [(4, 3), (3, 1), (2, 1)],   // 3
    [(4, 3), (2, 1)],           // 4
    [(4, 1), (3, 1), (2, 1)],   // 5
    [(4, 3)],                   // 6
    [(3, 2)],                   // 7
    []                          // 8
]

private static let algoCarriers: [[Int]] = [
    [1],          // 1
    [1],          // 2
    [1],          // 3
    [1, 3],       // 4
    [1],          // 5
    [1, 2, 3],    // 6
    [1, 2, 4],    // 7
    [1, 2, 3, 4]  // 8
]
```

### Algorithm menu labels (`discreteParams["fm_algo"]`)

Concise routing notation, fits the SoundEditor pulldown without truncation:

```
1: 4→3→2→1
2: (4,3)→2→1
3: 4→3→1, 2→1
4: 4→3, 2→1
5: 4→1, 3→1, 2→1
6: 4→3, +1+2+3
7: 3→2, +1+2+4
8: 1+2+3+4
```

## Waveforms

8 sine-derived waveforms per operator, indexed 0-7. The first 4 match
FM2Op's existing 4 indices (Sine / Half / Abs / Squared) so a hypothetical
FM2Op → FM4Op preset migration would preserve character on those slots.
(No automatic migration shipped.)

| # | Name | Character |
|---|---|---|
| 0 | Sine | Pure |
| 1 | Half Sine | Positive half, zero rest -- bright, odd harmonics |
| 2 | Abs Sine | Full-wave rectified -- octave up, even harmonics |
| 3 | Squared | Squared sine -- mellow, smoothed; matches FM2Op slot 3 |
| 4 | Quarter Sine | First quarter then zero -- sharp, very bright |
| 5 | Alt Sine | Sine 2x speed alternating -- PWM character |
| 6 | Half Sine² | (1) squared -- soft odd-harmonic |
| 7 | Abs Sine² | (2) squared -- soft octave up |

The lookup function in code:

```swift
private func fmWaveform(_ phase: Float, _ wave: Int) -> Float {
    let s = sin(phase)
    switch wave {
    case 1: return max(0, s)            // half sine
    case 2: return abs(s)               // abs sine
    case 3: return s * s                // squared (matches FM2Op slot 3)
    case 4: return max(0, sin(phase * 2))  // quarter sine
    case 5:                             // alt sine
        let two = sin(phase * 2)
        let p = phase.truncatingRemainder(dividingBy: 2 * .pi)
        let pp = p < 0 ? p + 2 * .pi : p
        return pp < .pi ? two : 0
    case 6:
        let h = max(Float(0), s)
        return h * h                    // half sine squared
    case 7:
        let a = abs(s)
        return a * a                    // abs sine squared
    default: return s                   // sine
    }
}
```

Implementation note: the modulo on the alt-sine case is per-sample but
cheap (single fmod). If profiling shows it hot, swap to a phase-state
flag flipped each period.

## Parameters (28 total)

### Shared (4)

| Param | Range | Default | Unit | Description |
|---|---|---|---|---|
| `fm_algo` | 1-8 | 1 | -- | Algorithm (discrete; menu labels above) |
| `fm_pitch` | 40-2000 | 110 | Hz | Base pitch (overridden by `note_hz` for tonal use) |
| `fm_drive` | 0.5-11 | 2.0 | -- | Output saturation drive |
| `fm_hp` | 20-400 | 30 | Hz | Highpass cutoff |

`fm_attack` from FM2Op is gone -- attack is per-op now.

### Per operator (6 × 4 = 24)

Suffix below means the actual key is e.g. `op1_freq`, `op4_feedback`.

| Suffix | Range | Op1 | Op2 | Op3 | Op4 | Unit | Description |
|---|---|---|---|---|---|---|---|
| `_freq` | 0.5-16 | 1.0 | 1.0 | 3.0 | 7.0 | -- | Pitch ratio |
| `_wave` | 0-7 | 0 | 0 | 0 | 0 | -- | Waveform index |
| `_level` | 0-1 | 1.0 | 0.85 | 0.6 | 0.4 | -- | Output / mod-depth level |
| `_attack` | 0.001-0.5 | 0.002 | 0.001 | 0.001 | 0.001 | s | Attack ramp |
| `_decay` | 0.01-2 | 0.5 | 0.18 | 0.08 | 0.04 | s | Exp decay |
| `_feedback` | 0-1 | 0 | 0 | 0 | 0.5 | -- | Self-feedback amount |

### Default sound

Algo 1 (linear chain 4 → 3 → 2 → 1), `fm_pitch = 110`, `fm_drive = 2.0`,
`fm_hp = 30`. Cascading decays (Op4 dies fastest at 0.04 s, Op2 holds the
harmonic body at 0.18 s, Op1 sustains the carrier at 0.5 s) plus Op4
self-feedback at 0.5 give the classic "Solid Bass" / "Lately Bass"
metallic-attack-into-clean-fundamental gesture. This is intentionally
the punchy-FM-bass archetype rather than DX EP -- the engine ships
inside a rhythm box, the default should be percussive.

## Render loop

Per-sample logic for one FM4Op render call:

```swift
// Held across iterations:
// var phase: [Float] = [0,0,0,0]              // op1..op4
// var prev:  [Float] = [0,0,0,0]              // op1..op4 last output (for feedback)
// var dPhase: [Float]                          // per-op = twoPi * opFreq * pitch / sr (precomputed)

let edges = Self.algoEdges[algo - 1]
let carriers = Self.algoCarriers[algo - 1]

for i in 0..<n {
    var out = [Float](repeating: 0, count: 4)   // index 0..3 = op1..op4

    // Compute ops in topological order 4 → 3 → 2 → 1
    for opIdx in stride(from: 4, through: 1, by: -1) {
        var phaseIn = phase[opIdx - 1]

        // Self-feedback
        phaseIn += prev[opIdx - 1] * opFb[opIdx - 1] * twoPi

        // Incoming modulation from any edges that target this op
        for e in edges where e.tgt == opIdx {
            phaseIn += out[e.src - 1] * opLevel[e.src - 1] * twoPi
        }

        let s = fmWaveform(phaseIn, opWave[opIdx - 1])
        out[opIdx - 1] = s * env[opIdx - 1][i]
    }

    prev = out

    // Sum carriers
    var sample: Float = 0
    for c in carriers { sample += out[c - 1] * opLevel[c - 1] }
    sig[i] = sample

    // Advance phases
    for k in 0..<4 { phase[k] += dPhase[k] }
}
```

The `for e in edges where e.tgt == opIdx` inner walk runs over a 1-3 element
array per op; total per-sample cost is roughly 4× FM2Op (4 ops vs 2),
which matches the older-iPad rationale for keeping FM2Op around.

### Envelopes

Each op gets its own attack ramp + exp decay computed before the sample
loop, identical pattern to FM2Op's existing `attackRamp * op{N}_decay`
multiplication, just 4 of them. Use `vDSP_vramp` + `vDSP_vclip` for the
attack and the existing `expDecayEnvelope(into:)` helper for the decay,
then `vDSP_vmul` to combine. Result: four `env[k]: [Float]` arrays.

### Output stage

Identical to FM2Op (CLAUDE.md invariant: normalise *before* saturation):

```swift
hp.processInPlace(&sig, count: n)
normalize(&sig)
asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
vDSP_vsmul(&sig, scale: 0.45)   // level-match other engines
```

### Allocation note

Engines run offline inside `SampleCache.renderAll`, *not* on the audio
thread. Allocations inside `render()` are fine and FM2Op already does
them. FM4Op follows the same pattern.

## Tests -- `Tests/GroovyBoxTests/FM4OpTests.swift`

Mirror `FM2OpTests`. Eight tests:

1. **`testRender`** -- engine renders without crashing at default params; output
   buffer length matches `sampleCount`; no NaN / Inf.
2. **`testRenderResponds_to_note_hz`** -- two renders with `note_hz: 110` and
   `note_hz: 220` produce different signals (RMS or zero-crossing-rate
   diff > threshold); confirms tonal-engine wiring.
3. **`testAllAlgorithmsRender`** -- iterate `fm_algo: 1...8`, each renders cleanly
   with non-zero RMS.
4. **`testCarriersOnlyForAlgo8`** -- pure additive routing: render with all four
   ops at distinct ratios `[1, 2, 3, 4]`, verify the FFT magnitude has
   peaks at all four corresponding frequencies.
5. **`testFeedbackIncreasesHarmonics`** -- render with `op4_feedback: 0` and
   `op4_feedback: 0.8` on algo 1, assert the 0.8 case has higher
   spectral centroid.
6. **`testWaveformIndexClamped`** -- out-of-range `op{N}_wave` (e.g. 99) doesn't
   crash; clamps to 0..7.
7. **`testAlgorithmIndexClamped`** -- out-of-range `fm_algo` (0, 9) clamps to 1..8.
8. **`testAlgoEdgesAreTopological`** -- iterate `algoEdges`, assert every
   `(src, tgt)` pair has `src > tgt`. Locks the topological-iteration
   invariant in the render loop.

The render-helper / RMS / FFT utilities live alongside `FM2OpTests`
already -- reuse them.

## Migration / persistence

- **No preset migration needed.** `.groovy` files store `engine: "FM2Op"` /
  `"FM4Op"` strings. FM2Op presets keep working unchanged. New presets
  save with `"FM4Op"`.
- **No `defaultEngines` change.** The bass track stays on
  `KarplusStrongEngine`; FM4Op is opt-in via the engine pulldown.
- **No protocol-default break.** The new `group: String?` field defaults
  to `nil`, so all existing engines compile unchanged.
