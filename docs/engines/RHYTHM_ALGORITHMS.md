# Rhythm Algorithms

All 8 rhythm algorithms are implemented in `Sources/GroovyBox/RhythmGenerators/`.
Each is a struct conforming to `RhythmGenerator` and wrapped by the `RhythmMode` enum.

## Algorithms

### Euclidean (Bjorklund)

Distributes `k` beats as evenly as possible across `n` steps using the Bjorklund algorithm.
Produces patterns matching many traditional world music rhythms.

- **Parameters:** k (beats), n (steps)
- **Presets:** Clave E(3,8), Son E(5,8), Aksak E(4,9), Bossa E(5,16), Samba E(7,16)
- **UI:** Two knobs + preset buttons
- **File:** `EuclideanGenerator.swift`, `AlgorithmControls/EuclideanControls.swift`

### Aksak (Additive Grouping)

Builds asymmetric time signatures from blocks of 2 and 3 beats. Each block starts
with a hit followed by rests. Used in Balkan, Turkish, and flamenco music.

- **Parameters:** groups array of 2s and 3s
- **Presets:** 5=[2,3], 7a=[3,2,2], 7b=[2,2,3], 8=[3,3,2], 10=[2,3,2,3]
- **UI:** Block builder (tap +2/+3 to append, tap block to remove) + formula display
- **File:** `AksakGenerator.swift`, `AlgorithmControls/AksakControls.swift`

### Polyrhythm (Multi-Stem)

Overlays two independent Euclidean patterns. Each stem gets its own voice with
configurable pan spread. The combined output is the OR of both stems.

- **Parameters:** k1/n1 (Stem A), k2/n2 (Stem B), pan spread, timbre drift
- **UI:** Dual knob pairs + pan/drift knobs
- **Multi-stem:** Yes -- two voices per step with per-stem panning; stem B
  gets a drifted timbre (see [Timbre Drift](#timbre-drift))
- **File:** `PolyrhythmGenerator.swift`, `AlgorithmControls/PolyrhythmControls.swift`

### Phase (Reich)

Takes a source pattern and overlays it with a time-shifted copy. Inspired by
Steve Reich's phase music. The source is preserved across offset changes.

- **Parameters:** source pattern (from manual steps), offset (0 to stepCount-1)
- **UI:** Offset knob + pan/drift knobs. Editor shows SOURCE, SHIFT, RESULT rows
- **Multi-stem:** Yes -- source panned left, shifted panned right; the shifted
  stem gets a drifted timbre (see [Timbre Drift](#timbre-drift))
- **File:** `PhaseGenerator.swift`, `AlgorithmControls/PhaseControls.swift`

### Golomb

Places beats at positions from an optimal Golomb ruler -- a sequence where all
pairwise distances between marks are unique. Maximum interval variety.

- **Parameters:** order (4-8)
- **UI:** Single knob
- **File:** `GolombGenerator.swift`, `AlgorithmControls/GolombControls.swift`

### Drunk Drummer

Stochastic generator. Each step is triggered based on a density probability.
Different result each time -- use the REROLL button to regenerate.

- **Parameters:** density (0-1)
- **UI:** Density knob + REROLL button
- **File:** `DrunkGenerator.swift`, `AlgorithmControls/DrunkControls.swift`

### Fibonacci

Places beats at Fibonacci sequence positions: 0, 1, 2, 3, 5, 8, 13.
No parameters -- the mathematical structure is fixed.

- **UI:** Description text + rotate knob
- **File:** `FibonacciGenerator.swift`, `AlgorithmControls/FibonacciControls.swift`

### Cellular Automaton

Runs a 1D elementary cellular automaton (Wolfram rules 0-255) from a center seed.
Different rules produce wildly different patterns.

- **Parameters:** rule (0-255)
- **Presets:** Rule 30 (chaotic), 90 (fractal), 110 (complex), 150 (symmetric), 182 (dense)
- **UI:** Rule knob + preset buttons
- **File:** `CellularGenerator.swift`, `AlgorithmControls/CellularControls.swift`

## Pattern Rotation

All algorithms support a rotation offset (`patternOffset` on TrackState) that
shifts the generated pattern right by N steps. Applied after generation in
`PatternView.regenerateSteps`. Each algorithm control view has a ROTATE knob.
Manual mode is unaffected.

## Multi-Stem Architecture

Polyrhythm and Phase generators produce a `MultiStemResult` with two sub-track
patterns (`stemA`, `stemB`) plus their OR-combined result. The audio callback
activates separate voices for each stem with opposite panning:

- Stem A: pan = -panSpread
- Stem B: pan = +panSpread

The editor panel shows sub-rows (SOURCE/SHIFT/RESULT or STEM A/STEM B/RESULT)
and the main grid uses visual differentiation (opacity, borders) for the merged view.

### Timbre Drift

The TIMBRE DRIFT knob (0-1, default 0.15) on Phase and Polyrhythm tracks gives
the two stems slightly different sounds. Stem A plays the track's normal sample;
stem B plays a second sample rendered with every continuous synth param offset
by up to +/-(drift x 25%) of that param's range, clamped to the range.

- Offsets are seeded per track and per param: each param's offset comes from
  a SplitMix64 seeded with FNV-1a(track name) XOR FNV-1a(param name). They are
  deterministic across launches, presets and exports, and adding a param to an
  engine never changes the others. Raising the knob pushes the same offsets
  further rather than re-rolling them.
- Discrete (menu) params and pitch (`note_hz`) are never drifted.
- Integer-valued knobs not declared as menus (e.g. Modal `body_modes`) drift
  continuously and are truncated by the engine, so they step at high drift.
- Drift 0 makes both stems identical.
- The drifted sample lives in `SampleCache` beside the plain one and renders
  on its own utility-priority serial queue, so plain re-renders never wait
  behind it; until it lands, stem B falls back to the plain sample. Moving the
  drift knob re-renders only the drifted sample; switching engine drops the
  old drifted sample immediately.
- Helper: `DSP/TimbreDrift.swift`. Offline export (`AudioExporter`) mixes
  stems exactly like the live callback, including the stem-B swap.

## Design Spec

See `docs/2026-04-06-rhythm-generators-design.md` for the full design specification.
