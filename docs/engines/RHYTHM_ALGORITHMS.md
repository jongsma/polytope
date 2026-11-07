# Rhythm Algorithms -- As-Built Reference

> **As-built sync: 2026-11-07.** Checked against `Sources/GroovyBox/RhythmGenerators/`,
> the `AlgorithmControls` views and `PatternView`.

All 8 generated rhythm algorithms are implemented in `Sources/GroovyBox/RhythmGenerators/`.
Each is a struct conforming to `RhythmGenerator` and wrapped by the `RhythmMode` enum.

## Algorithms

Every generator runs over the track's own length (1-64 steps), not a fixed 16. When a track's length changes, or a mode is set, `RhythmMode.fitted(to:)` fits the generator to it: Euclidean STEPS = LENGTH (and `k` is clamped to it), Polyrhythm's larger N = LENGTH (the other N is cut to it, both when equal, and each K is clamped to its N), Phase's source is cut or padded to LENGTH, and the step-count generators (Aksak, Golomb, Drunk, Fibonacci, Cellular) get `totalSteps = LENGTH`. Manual is unchanged. Fills and SHIFT also cover the track length. Shortening and then lengthening a generated Euclidean or Polyrhythm track does not restore its old beat count (the fit clamped it); undo does.

### Manual

Steps are entered directly: click, drag to paint or erase (across rows),
Return on the keyboard cursor, or VoiceOver activate.

- **Fills** (Manual panel): 4/4, 8ths, 16ths, Offbeat, Backbeat, Clear.
  A fill replaces the row's on/off steps over the track's length;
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

Distributes `k` beats as evenly as possible across `n` steps using the
Bjorklund algorithm, starting with a hit on step 0. Produces patterns
matching many traditional world music rhythms. `k = 0` gives an empty row.

- **Parameters:** `k` BEATS (0 to the track LENGTH), `n` STEPS (1-64),
  ROTATE. Euclidean carries its own step count: STEPS *is* the track
  LENGTH. Turning STEPS sets the track length, and changing LENGTH sets
  `n` (clamping `k` to it).
- **Default:** choosing Euclidean in the picker gives E(3, LENGTH).
- **Presets:** Clave E(3,8), Son E(5,8), Aksak E(4,9), Bossa E(5,16),
  Samba E(7,16). A preset sets the track length to its `n` (Clave makes the
  track 8 steps long).
- **UI:** BEATS (K), STEPS (N) and ROTATE knobs + preset buttons
- **File:** `EuclideanGenerator.swift`, `AlgorithmControls/EuclideanControls.swift`

### Aksak (Additive Grouping)

Builds asymmetric time signatures from blocks of 2 and 3 steps. Each block
starts with a hit followed by rests. Used in Balkan, Turkish, and flamenco
music.

- **Parameters:** `groups` array of 2s and 3s, ROTATE
- **Default:** `[3, 2, 2]` (7a)
- **Length:** the groups are laid out once from step 0 and are not
  repeated. Steps past the group sum stay silent (7a on 16 steps hits 0, 3
  and 5 only), and a group that starts at or past the track length is
  dropped. Removing every block leaves an empty row.
- **Presets:** 5 = [2,3], 7a = [3,2,2], 7b = [2,2,3], 8 = [3,3,2],
  10 = [2,3,2,3]
- **UI:** Formula display (`3 + 2 + 2 = 7`), the blocks (tap one to remove
  it), +2 / +3 to append, preset buttons, ROTATE knob
- **File:** `AksakGenerator.swift`, `AlgorithmControls/AksakControls.swift`

### Polyrhythm (Multi-Stem)

Overlays two independent Euclidean patterns, E(k1, n1) as stem A and
E(k2, n2) as stem B. Each stem gets its own voice with opposite panning;
the row shown and the step count are the OR of both, over `max(n1, n2)`
steps (the shorter stem is padded with rests, it does not loop).

- **Parameters:** K1 / N1 (stem A), K2 / N2 (stem B), PAN SPREAD (0-1,
  default 0.6), TIMBRE DRIFT (0-1, default 0.15), ROTATE. N1 and N2 run
  1-64 and each K runs 0 to its own N. The larger N is the track LENGTH:
  turning it sets the length, and changing LENGTH sets the larger N (both
  when equal) and cuts the other to fit.
- **Default:** choosing Poly gives K1 3, K2 4, both N = LENGTH.
- **UI:** STEM A and STEM B knob pairs, PAN SPREAD, TIMBRE DRIFT and ROTATE
  knobs. The editor shows STEM A, STEM B and RESULT rows.
- **Multi-stem:** Yes -- two voices per step with per-stem panning; stem B
  gets a drifted timbre (see [Timbre Drift](#timbre-drift))
- **File:** `PolyrhythmGenerator.swift`, `AlgorithmControls/PolyrhythmControls.swift`

### Phase (Reich)

Takes a source pattern and overlays it with a copy shifted right by
`offset` steps (wrapping). Inspired by Steve Reich's phase music. Stem A is
the source, stem B the shifted copy; the row is their OR.

- **Parameters:** source pattern, OFFSET (0 to LENGTH - 1), PAN SPREAD,
  TIMBRE DRIFT, ROTATE. The source is fitted to the track LENGTH (cut, or
  padded with rests) and OFFSET is wrapped into it.
- **Source:** choosing Phase takes the track's current row as the source.
  The source is kept across OFFSET changes, and clicking or brushing a Phase
  row edits the source (the track stays Phase; every other generator is
  converted to Manual by a click).
- **UI:** OFFSET, PAN SPREAD, TIMBRE DRIFT and ROTATE knobs. The editor
  shows SOURCE, `+N SHIFT` and RESULT rows.
- **Multi-stem:** Yes -- source panned left, shifted panned right; the shifted
  stem gets a drifted timbre (see [Timbre Drift](#timbre-drift))
- **File:** `PhaseGenerator.swift`, `AlgorithmControls/PhaseControls.swift`

### Golomb

Places beats at a fixed mark set per order. Every order 4-8 is a true Golomb
ruler (all pairwise distances unique):

| Order | Marks | Ruler | Steps to play every mark |
|---|---|---|---|
| 4 | `0 1 3 7` | valid, not optimal | 8 |
| 5 | `0 1 3 7 12` | valid, not optimal | 13 |
| 6 | `0 1 4 10 12 17` | optimal | 18 |
| 7 | `0 1 4 10 18 23 25` | optimal | 26 |
| 8 | `0 1 4 9 15 22 32 34` | optimal | 35 |

Marks at or past the track length are dropped, so a 16-step track plays 4
hits at order 7 (0 1 4 10) and 5 at order 8 (0 1 4 9 15). Order 7 needs a
26-step track and order 8 a 35-step track to play the whole ruler.

- **Parameters:** ORDER (4-8, default 5), ROTATE
- **UI:** ORDER knob with an "Order N Golomb ruler" caption, ROTATE knob
- **File:** `GolombGenerator.swift`, `AlgorithmControls/GolombControls.swift`

### Drunk Drummer

Stochastic generator: each step is on with probability DENSITY, drawn from
the unseeded system random generator. DENSITY 0 gives an empty row and 1 a
full row.

- **Parameters:** DENSITY (0-1, default 0.4), ROTATE
- **When it reshuffles:** only when the row is regenerated, and every
  regenerate draws a new row: REROLL, a DENSITY change, ROTATE, a LENGTH
  change and choosing Drunk again. Undo, Back and loading a preset or
  session restore the exact saved row instead of regenerating it.
- **UI:** DENSITY knob, REROLL button, ROTATE knob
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

Runs a 1D elementary cellular automaton (Wolfram rules 0-255) as wide as
the track and returns its last generation as the row. The seed is the
centre cell (the two centre cells on an even length); the rule then runs
`LENGTH / 2` generations with cells outside the row read as off (no
wraparound). Different rules produce wildly different patterns, and some
(e.g. rule 0) give an empty row.

- **Parameters:** RULE (0-255, default 90), ROTATE
- **Presets:** Rule 30 (chaotic), 90 (fractal), 110 (complex), 150
  (symmetric), 182 (dense)
- **UI:** RULE knob (its label shows the rule number), ROTATE knob, preset
  buttons
- **File:** `CellularGenerator.swift`, `AlgorithmControls/CellularControls.swift`

## Pattern Rotation

Every generated algorithm has a ROTATE knob (0 to LENGTH - 1) that sets the
track's `patternOffset`: the generated row (and each stem) is rotated right
by that many steps within the track length, after generation
(`PatternView.regenerateSteps`). Velocities move with their hits. Manual has
no ROTATE knob: it uses the SHIFT buttons instead and keeps no offset
(`patternOffset` is always 0); converting a rotated generated row to Manual
bakes the rotation in.

## Randomise and Mutate

The Randomise and Mutate rolls (`Models/PatternRandomiser.swift`) keep the
track's mode and length and roll the generator's own settings within
musical bounds (for example DENSITY 0.2-0.7 for Drunk, a rule from a list
of interesting ones for Cellular, a random ROTATE). Mutate makes one
small change (a K or DENSITY step, a swapped Aksak pair, a flipped Phase
source step). Each roll is one undo step.

## Multi-Stem Architecture

Polyrhythm and Phase generators produce a `MultiStemResult` with two sub-track
patterns (`stemA`, `stemB`) plus their OR-combined result. The audio callback
triggers a separate voice for each stem that hits, with opposite panning
(`triggerStreamed`, `Sequencer/SequencerCallback.swift`):

- Stem A: pan = -panSpread
- Stem B: pan = +panSpread

The track's own PAN is not used on a multi-stem track; PAN SPREAD (an LFO
and envelope target) takes its place. When both stems hit the same step,
two voices play.

The editor panel shows sub-rows (SOURCE / +N SHIFT / RESULT or STEM A /
STEM B / RESULT) and the main grid marks which stem each hit comes from.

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
