# Rhythm Algorithms

All 8 generated rhythm algorithms are implemented in `Sources/GroovyBox/RhythmGenerators/`.
Each is a struct conforming to `RhythmGenerator` and wrapped by the `RhythmMode` enum.

## Algorithms

Every generator runs over the track's own length (1-64 steps), not a fixed 16. When a track's length changes, or a mode is set, `RhythmMode.fitted(to:)` fits the generator to it: Euclidean STEPS = LENGTH (and `k` is clamped to it), Polyrhythm's larger N = LENGTH (the other N is cut to it, both when equal, and each K is clamped to its N), Phase's source is cut or padded to LENGTH, and the step-count generators (Aksak, Golomb, Drunk, Fibonacci, Cellular) get `totalSteps = LENGTH`. Manual is unchanged. Fills and SHIFT also cover the track length. Shortening and then lengthening a generated Euclidean or Polyrhythm track does not restore its old beat count (the fit clamped it); undo does.

### Manual

Steps are entered directly: click, drag to paint or erase (across rows),
Return on the keyboard cursor, or VoiceOver activate.

- **Fills** (Manual panel): 4/4, 8ths, 16ths, Offbeat, Backbeat, Clear.
  A fill replaces the row's on/off steps over the full pattern length;
  velocities and notes stay put. Rule: step `i` is on when
  `i >= start && (i - start) % interval == 0` (`StepFill`).
- **Shift** (`<` / `>`): rotates the row one step; velocities and notes
  move with their hits. Manual has no ROTATE knob and its
  `patternOffset` is always 0 -- `steps` is the single source of truth.
- **Transforms** (Invert, Reverse, Invert To): Invert flips every on/off
  step in the first `length` steps; Reverse plays those steps backwards
  and velocities and notes move with their hits. Invert To writes the
  inverse of this row onto another track: target step `i` is the
  opposite of source step `i % sourceLength`, so a 16-step hi-hat inverted
  onto a 20-step open hat wraps. The target becomes a Manual row and keeps
  its length; its velocities, notes and steps past its length stay, and
  the source is untouched. Each is one undo step.
- **Touching a generated track converts it to Manual**, keeping exactly
  what it showed (rotation baked in). Phase is the exception: clicking
  or brushing a Phase row edits its source pattern and it stays Phase.
- **Files:** `AlgorithmControls/ManualControls.swift`,
  `Sequencer/StepFill.swift`, `Sequencer/BrushStroke.swift`,
  `Sequencer/GridHitTester.swift`, `PatternView` (`applyBrush`,
  `applyFill`, `shiftManual`, `invertManual`, `reverseManual`, `convertToManual`, `toggleCell`).

### Euclidean (Bjorklund)

Distributes `k` beats as evenly as possible across `n` steps using the Bjorklund algorithm.
Produces patterns matching many traditional world music rhythms.

- **Parameters:** k (beats), n (steps); STEPS follows the track LENGTH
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

- **Parameters:** k1/n1 (Stem A), k2/n2 (Stem B), pan spread, timbre drift. The larger N is the track LENGTH; each K knob runs up to its own N
- **UI:** Dual knob pairs + pan/drift knobs
- **Multi-stem:** Yes -- two voices per step with per-stem panning; stem B
  gets a drifted timbre (see [Timbre Drift](#timbre-drift))
- **File:** `PolyrhythmGenerator.swift`, `AlgorithmControls/PolyrhythmControls.swift`

### Phase (Reich)

Takes a source pattern and overlays it with a time-shifted copy. Inspired by
Steve Reich's phase music. The source is preserved across offset changes.

- **Parameters:** source pattern (from manual steps), offset (0 to track LENGTH - 1); the source is fitted to the track LENGTH
- **UI:** Offset knob + pan/drift knobs. Editor shows SOURCE, SHIFT, RESULT rows
- **Multi-stem:** Yes -- source panned left, shifted panned right; the shifted
  stem gets a drifted timbre (see [Timbre Drift](#timbre-drift))
- **File:** `PhaseGenerator.swift`, `AlgorithmControls/PhaseControls.swift`

### Golomb

Places beats at fixed mark sets per order. Every order 4-8 is a true Golomb ruler (all
pairwise distances unique). Orders 4 and 5 are `0 1 3 7` and `0 1 3 7 12` (valid, not optimal); order 6
is `0 1 4 10 12 17` (optimal); order 7 is `0 1 4 10 18 23 25` and order 8 is `0 1 4 9 15 22 32 34`
(both optimal). Marks beyond the track length are dropped, so a 16-step track plays 4 hits at order 7 and 5 at order 8.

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

Places beats at the Fibonacci numbers whose *value* lies in `begin...end`
(inclusive). The sequence is taken as distinct values (0, 1, 2, 3, 5, 8, ...;
the duplicate 1 is dropped). Values at or past the step length are dropped by
default; with `wrap` on they fold back via modulo, so any range lands on the
grid: 89 on a 16-step grid hits step 9. Folded values that collide with an
existing hit merge into one.

- **Parameters:** `begin` (default 0), `end` (default 55), `wrap` (default
  off). Values are capped at `FibonacciGenerator.maxValue` = F48
  (4,807,526,976): on 8/12/16/24/32-step grids the wrapped pattern cycles with
  a Pisano period of at most 48, so higher values would only repeat reachable
  patterns. The UI snaps typed values to the nearest Fibonacci number (so the
  range is never empty -- an empty range made WRAP a silent no-op) and keeps
  `begin <= end`; the generator treats a reversed range as its mirror.
- **Defaults:** 0...55 on 16 steps gives steps 0, 1, 2, 3, 5, 8, 13 with 21,
  34 and 55 dropped (shown in the readout). Turning WRAP on folds them to 5, 2
  and 7 -- 7 is new, so the toggle is audible out of the box. Note that WRAP
  can legitimately change nothing when every folded value lands on an existing
  hit; the readout shows where each one went.
- **Step count:** the generator is fitted to the track LENGTH on every
  regenerate (`PatternView.regenerateSteps`, `RhythmMode.fitted(to:)`), so
  changing LENGTH re-evaluates what is dropped or folded.
- **UI:** BEGIN / END integer fields that snap to Fibonacci numbers and whose
  steppers jump to the adjacent one (BEGIN capped at END, END floored at BEGIN), WRAP switch,
  ROTATE knob, and a readout of the resolved steps plus the dropped values or
  the folded ones (`value:step`).
- **Presets:** saved as `begin` / `end` / `wrap` / `n`. Presets from before the
  range controls load as 0...55 with wrap off, which matches the old fixed
  pattern at every step length up to the 64-step maximum.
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
`PatternView.regenerateSteps`. Each generated algorithm's control view has a
ROTATE knob. Manual uses SHIFT buttons instead and keeps no offset
(`patternOffset` is always 0).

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
the two stems slightly different sounds. Stem A plays the track's own params;
stem B plays a streamed voice with every continuous synth param offset
by up to +/-(drift x 25%) of that param's range, clamped to the range.

- Offsets are seeded per track and per param: each param's offset comes from
  a SplitMix64 seeded with FNV-1a(track name) XOR FNV-1a(param name). They are
  deterministic across launches, presets and exports, and adding a param to an
  engine never changes the others. Raising the knob pushes the same offsets
  further rather than re-rolling them.
- Discrete (menu) params, pitch (`note_hz`) and Tune (`*_tune`) are never drifted.
- Integer-valued knobs not declared as menus (e.g. Modal `body_modes`) drift
  continuously and are truncated by the engine, so they step at high drift.
- Drift 0 makes both stems identical.
- The drifted params live in the same streamed setup as the plain ones
  (`StreamedSetupPublisher`), so stem B plays the drifted voice from the first
  hit after a publish. Moving the drift knob or switching engine republishes
  the whole setup.
- Helper: `DSP/TimbreDrift.swift`. Offline export (`OfflineRender`) runs the
  live render pipeline, so it mixes stems exactly like the live callback,
  including the stem-B swap.

## Design Spec

See `docs/plans/2026-04-06-rhythm-generators-design.md` for the full design specification.
