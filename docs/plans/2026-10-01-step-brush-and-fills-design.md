# Step Brush, Fills, and Shift -- Design

**Date:** 2026-10-01
**Target version:** v0.9 (beta feedback)

## Goal

Make entering patterns by hand fast, in the way a TestFlight tester
demonstrated with the Studio One / Impact XT pattern editor:

1. **Brush** -- press and drag to paint (or erase) steps, across rows.
2. **Fills** -- one-click fill presets in the Manual rhythm panel
   (four-on-the-floor and friends). A fill replaces the row.
3. **Shift** -- `<` / `>` buttons that move the row one step.

Success: the tester's clip can be rebuilt in Polytope in about the same
time -- a four-on-the-floor kick in one click, an offbeat snare via
fill + shift, hats brushed in one stroke.

## Decisions (agreed 2026-10-01)

| Question | Decision |
|---|---|
| Fill: replace or add? | **Replace** the row. |
| Brush scope | **Across rows** -- the stroke paints wherever the pointer goes. |
| Touching a generated track | **Converts it to Manual**, keeping the displayed pattern. |
| Phase tracks | **Exception:** clicking/brushing keeps editing Phase's source pattern (as clicking does today); Phase is not converted. |
| Manual ROTATE knob | **Replaced** by `<` / `>` shift buttons (Manual only). Generated modes keep their ROTATE knob. |
| Fill set | 4/4, 8ths, 16ths, Offbeat, Backbeat, Clear. No Invert, no Random. |
| Brush implementation | **Approach A**: one grid-level `DragGesture` with geometry hit-testing. Fallback **B** (per-cell frames via preferences) if A proves unreliable in testing, especially at large Dynamic Type sizes. |

## Non-goals (deferred -- recorded in TODO.md)

- **Undo (Cmd+Z).** Matters more once a stray click can convert a
  generated track: re-picking the algorithm restarts from its default
  parameters. No undo exists today; this design does not add one.
- **Transform section**, starting with Invert (flip every step).
- **Showing steps beyond 16 in the grid.** The grid renders
  `Const.steps` (16) columns even at 32 / 64 steps. Fills and shift
  operate on the full pattern length, including steps not visible.
- **Velocity painting** with the brush. Painted steps keep whatever
  velocity is stored at that index.
- **A custom brush cursor.**

## Section 1: Brush

### Hit-testing

- Each `TrackRow` reports the frame of its **cell area** (the 16-cell
  `HStack`) to `SequencerGrid` through a preference keyed by track name,
  in a named coordinate space owned by the grid. Six frames, refreshed
  on layout.
- `SequencerGrid` attaches one `DragGesture(minimumDistance: 0)` in that
  coordinate space.
- `GridHitTester` maps a point to a cell:
  - **Row:** the cell-area frame whose vertical span contains the point.
    A point in the vertical gap between rows maps to nothing.
  - **Step:** `floor((x - minX) / pitch)`, with
    `pitch = (width + spacing) / steps` and `spacing = 4`. A point in a
    horizontal gap maps to the cell on its left. A point left of `minX`
    or right of `maxX` maps to nothing.
- Frames are **measured, never hard-coded**, so a wider track pill
  (Dynamic Type) does not break hit-testing.
- A stroke that **starts** outside every cell area (beat-marker strip,
  padding) is ignored for its whole duration.
- Track pills and M/S chips stay `Button`s. SwiftUI gives a child
  button priority over the parent gesture, so they keep working.

### Stroke rules (`BrushStroke`, pure)

- **The first cell decides paint vs erase:** paint if its state is off,
  erase if on. The state is `brushState(track:step:)` -- the Phase
  *source* step for Phase rows, `steps[step]` for every other row.
- **Every cell the stroke touches**, in any row, is set to that value
  **at most once per stroke**. Revisiting a cell does nothing. A cell
  already in the target state is not written.
- **Gaps are filled:** when consecutive pointer events skip cells, the
  cells along the line between the previous and current cell (in
  row/step space) are applied too, so fast strokes leave no holes.
- **A click is a one-cell stroke**, so it toggles exactly as today.

### Per-row behaviour when a stroke touches a cell

- **Manual:** set the step; keep `manualSteps` in sync.
- **Phase:** set the source step and regenerate (today's
  `togglePhaseSource` behaviour, as a set instead of a toggle).
- **Any other generated mode** (Euclidean, Aksak, Polyrhythm, Golomb,
  Drunk, Fibonacci, Cellular): the first time the stroke actually
  changes a cell in that row, the row is **converted to Manual**,
  keeping exactly the displayed steps (rotation baked in, offset reset
  to 0); then the step is set. A stroke that passes over cells already
  in the target state leaves the row generated.
  - Polyrhythm becomes a plain single-stem track: stems, pan spread and
    timbre drift no longer apply; it plays at the track's static pan.

### Selection, keyboard, accessibility

- The stroke's first cell selects that track and moves the keyboard
  cursor there (today's `onCellClick`). Selection does not follow the
  stroke into other rows.
- Return on the cursor cell calls `toggleCell` (a one-cell stroke).
- Each cell keeps a VoiceOver label ("Kick step 5, on"), the button
  trait, and an accessibility action that calls `toggleCell`.

### Performance

- Pointer events cost only arithmetic (hit-test + visited-set lookup).
- The pattern is mutated **only when the stroke enters a new cell whose
  state differs** -- at most one write per cell per stroke -- never per
  mouse event. Each write costs the same redraw as one click today.
- No audio-thread change: writes go to `pending` and swap at the next
  step boundary, as today.

## Section 2: Fills and shift (Manual panel)

### Layout

`ManualControls` drops the ROTATE knob and the "Tap steps to toggle"
caption, and gains two groups:

- **FILL:** `4/4` `8ths` `16ths` `Offbeat` `Backbeat` `Clear`
- **SHIFT:** `<` `>`

Small `.bordered` buttons, matching the Cellular preset row. Every
button has a `.tooltip(...)` per CONTRIBUTING's tooltip rule, e.g.
"Four-on-the-floor: every 4th step from step 1. Replaces the row."

### Fill rule (`StepFill`, pure)

Step `i` (0-based) is on when `i >= start && (i - start) % interval == 0`,
over the full pattern length.

| Fill | start | interval | 16-step result (1-based) |
|---|---|---|---|
| 4/4 | 0 | 4 | 1, 5, 9, 13 |
| 8ths | 0 | 2 | 1, 3, 5, ... 15 |
| 16ths | 0 | 1 | all |
| Offbeat | 2 | 4 | 3, 7, 11, 15 |
| Backbeat | 4 | 8 | 5, 13 |
| Clear | -- | -- | none |

A fill replaces **only the on/off steps**. Per-step velocities and
per-step notes stay where they are.

### Shift

`<` / `>` rotate the row by one step over the full pattern length.
`SequencerPattern.setStepCount` keeps `steps`, `velocities`, and
`notes` the same length, so all three rotate over that length.
**Steps, velocities, and notes move together**, so accents and bass
pitches travel with their hits. (Today's ROTATE moves only the on/off
steps.)

### Data model: Manual has one source of truth

Fixes an existing bug: `rotateManualSteps` rotates a `manualSteps` base,
but `toggleStep` overwrites that base with the already-rotated steps
while keeping `patternOffset`, so rotate -> click -> rotate compounds
the offsets.

- In Manual mode **`steps` is the only source of truth**.
  `manualSteps` remains solely the "remember my manual pattern" slot
  used when switching to a generator and back, and is kept equal to
  `steps` after every manual edit.
- In Manual mode **`patternOffset` is always 0**.
- **Legacy loads:** presets save `steps` as displayed (rotation already
  applied). On preset load and session restore, a Manual track with a
  nonzero `patternOffset` keeps its loaded steps and gets offset 0 --
  identical playback, no compounding on the next edit.

## Section 3: Components

### New pure types (`Sources/GroovyBox/Sequencer/`)

- **`GridCell`** -- `(row: Int, step: Int)`, `Hashable`.
- **`GridHitTester`** -- built from the row cell-area frames (ordered
  by row), visible step count, and spacing; `cell(at: CGPoint) -> GridCell?`.
- **`BrushStroke`** -- `init(start: GridCell, startState: Bool)` marks
  `start` as visited; `value: Bool` (paint = `!startState`). The caller
  applies `start` itself right after creating the stroke.
  `mutating func extend(to: GridCell) -> [GridCell]` returns only newly
  reached cells after the last one (including interpolated ones), in
  stroke order, skipping visited cells.
- **`StepFill`** -- enum `fourOnFloor, eighths, sixteenths, offbeat,
  backbeat, clear`; `pattern(count:) -> [Bool]`; display label and
  tooltip text.

### `PatternView` (the single mutation point)

- `brushState(track:step:) -> Bool`
- `applyBrush(track:step:active:)` -- Phase: set source + regenerate.
  Manual: set step + sync `manualSteps`. Other generated: `convertToManual`
  first. Sets `needsSwap`.
- `convertToManual(track:)` -- keep displayed steps, `rhythmMode = .manual`,
  `stemA/stemB = nil`, `patternOffset = 0`, `manualSteps = steps`; fire
  `onDriftInputsChanged` if the track was multi-stem.
- `applyFill(track:_ fill: StepFill)` -- replace steps, sync `manualSteps`.
- `shiftManual(track:by:)` -- rotate steps, velocities, notes; sync
  `manualSteps`.
- `toggleCell(track:step:)` -- `applyBrush(track, step, !brushState(...))`.
- Removed: `rotateManualSteps`. `toggleStep` / `togglePhaseSource`
  callers move to `toggleCell`.
- Preset load / session restore: bake Manual offsets (see Section 2).

### Views

- **`MultiStepCell`** -- no longer a `Button`; a plain view with
  accessibility label, `.isButton` trait, and an action calling
  `toggleCell`.
- **`TrackRow`** -- publishes its cell-area frame via a preference.
- **`SequencerGrid`** -- owns the gesture, the `@State` current stroke,
  and the hit tester; calls `onCellClick` on stroke start.
- **`ContentView`** -- Return key calls `toggleCell`.
- **`ManualControls`** -- FILL and SHIFT groups; knob removed.

## Section 4: Testing and docs

### Unit tests (Swift Testing)

- **`StepFillTests`** -- each fill at 16, 12, 32, and 1 step; Clear is empty.
- **`GridHitTesterTests`** -- inside a cell; horizontal gap -> left
  cell; vertical gap / outside -> nil; a wider leading pill (shifted
  `minX`) still maps correctly.
- **`BrushStrokeTests`** -- paint vs erase from first cell; each cell
  once even when revisited; fast horizontal jump fills skipped cells;
  diagonal across rows interpolates; zero-movement click is one cell.
- **`PatternView` tests** -- brush on Manual sets the step and syncs
  `manualSteps`; brush on Euclidean with an offset converts to Manual
  with exactly the displayed steps and offset 0; brush on Polyrhythm
  drops stems and fires the drift hook; brush on Phase edits the source,
  mode unchanged; fill replaces steps but keeps velocities and notes;
  shift moves steps + velocities + notes and wraps, including at 32
  steps; a legacy preset with a Manual offset loads with the same steps
  and offset 0; `toggleCell` equals a one-cell stroke.

### Manual verification (in the app)

Rebuild the tester's clip; brush fast across rows; confirm pills and
M/S chips still click; VoiceOver on cells; repeat at a large Dynamic
Type size. Hit-testing failures here trigger the fallback to approach B.

### Docs to update

`docs/UI_GUIDELINES.md` (grid brush convention),
`docs/engines/RHYTHM_ALGORITHMS.md` (Manual: fills, shift,
convert-on-touch, Phase exception), `README.md` (Controls),
`docs/testing.md`, `TODO.md` (ship note + the deferred items above).
