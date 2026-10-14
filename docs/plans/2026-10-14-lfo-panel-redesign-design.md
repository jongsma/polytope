# LFO panel redesign -- design

Date: 2026-10-14
Status: implemented (branch feat/lfo-panel-redesign)
Source: user feedback 2026-10-14, while testing the LFO amount and polarity work. Typing the LFO rate into a text field "is not what we want". The shapes should be shown as pictures (a square wave for Square, a triangle for Triangle) rather than names in a menu.
Builds on:
- `docs/plans/2026-10-13-lfo-amount-polarity-design.md`: polarity, amount, the knob halo and range band.
- `docs/plans/2026-10-09-lfo-all-targets-design.md`: the LFO window, bindings and assign mode.

## Problem

The top half of the LFO detail panel (`Views/Routing/LFODetailView.swift`) is built from stock form controls:
- a text menu for the shape;
- a checkbox for sync;
- a text field for the free rate in Hz, or a menu of note values when synced;
- a bare slider for the phase offset.

Nothing shows what the LFO does. To know how a triangle at 1/4 with a phase of 0.25 moves, you have to picture it yourself. The rest of the app is knobs; this panel is a form.

## Goal

Make the LFO panel quick to play with while a pattern runs, and show what the LFO is doing.

Success:
- You pick a shape by its picture.
- You set the rate and phase with knobs that behave like every other knob in the app. Nothing is typed.
- A live display shows the LFO's output over one bar. Changing a control redraws it at once, and a playhead shows where the sequencer is in the bar.
- The number of cycles visible in the bar shows the rate: four bumps at 1/4, one slow slope at 4 bars.

## Decisions (agreed with the user, 2026-10-14)

1. **Both controls and display** (option C of the first question). Hands-on controls with a live display above them.
2. **Top half only.** The bindings list keeps its layout. Its target names become the full knob names (TONE FREQ, AIR COLOR) through the separate display-fix branch, not this work.
3. **The display is read-only.** All editing happens on the controls. Nothing on the display responds to drags or clicks.
4. **Layout A.** The display runs the full width at the top, with all controls in one row beneath it.
5. **The display always shows exactly one bar** at the current tempo (option A of the window question). There is no zoom. At high rates the wave gets dense; at 20 Hz and 120 BPM a bar holds 40 cycles and reads as a solid band. The user chose this because the density itself shows the rate.

## Design

### Layout

From top to bottom:
1. **Header:** the enable toggle and the LFO name, as today.
2. **Display:** full width, about 90 pt tall, rounded, on the panel's control background. Three faint vertical lines mark the beats (4/4: one bar is four beats, matching `LFODivision.bars1`). A faint horizontal line marks the BI centre or the UNI floor.
3. **Control row**, left to right:
   - **Shape buttons:** five icon buttons in a row: Sine, Triangle, Saw, Square, S&H. Each icon is a small drawing of one cycle of its wave. The selected button is filled with the accent colour. Each has a tooltip with the shape's name, for accessibility.
   - **Polarity:** the BI/UNI segmented control, unchanged, with its existing tooltip.
   - **Rate knob and SYNC toggle.** The toggle is a small chip button next to the knob.
     - Sync off: the knob runs 0.05 to 20 Hz on a logarithmic mapping, so each octave gets the same travel. It reads "1.00 Hz".
     - Sync on: the knob steps through the eight `LFODivision` values, 4 bars to 1/32, one detent per value. It reads the division ("1/4").
     - Switching modes keeps each mode's value: `rateHz` and `division` are separate fields today and stay separate.
   - **Phase knob:** 0 to 1, replacing the slider. It reads "0.25".
4. **Bindings:** unchanged.

All three knobs are the app's `KnobView`, so drag, arrow keys, help text and focus behave as they do elsewhere. They use the accent colour (the colour of an enabled LFO's sidebar dot), not a track colour, since LFOs have no colour of their own.

### The display

The display draws the LFO's output, after the shape, polarity and phase offset, over one bar of the current tempo.

- **Vertical scale:**
  - BI: the full height, centred on the middle line.
  - UNI: from the floor line at the bottom to the top. This matches how `LFOPolarity.unipolar` maps the output to 0...1.
- **Horizontal scale:** one bar = 4 beats at the pattern's BPM. The number of cycles drawn is `rateHz * barSeconds`. For synced LFOs this is `4 * division.cyclesPerBeat`, so it does not depend on tempo.
- **While playing:**
  - An orange playhead sweeps the bar in step with the sequencer.
  - The wave is the LFO's real output over the current bar: its phase at the playhead is the live phase, and the rest of the curve follows from the rate.
  - Synced LFOs restart at play (`resetSyncedLFOPhases`), so their waves sit still against the beat lines.
  - Free-running LFOs are not tied to the bar, so their wave slides a little from bar to bar. That is what they really do.
- **While stopped:** there is no playhead. A synced LFO is drawn from phase 0, the phase it restarts at on play (`start()` resets synced LFOs); a free LFO is drawn from its current phase. The display does not redraw at refresh while stopped.
- **S&H:** the real values are random and cannot be predicted. The display draws a fixed, seeded example staircase with one step per cycle, so the step rate is right but the levels are illustrative.
- **Disabled LFO:** the curve is drawn dimmed, and the playhead still moves, so you can set it up before switching it on. `LFO.tick` already advances the phase while disabled.
- **Density:** no zoom and no special case. At very high cycle counts the curve becomes a band, as agreed.

### Data flow

The UI never reads `LFO.phase` today; the audio thread owns it. The display needs the live phase and the position in the bar.

- **New `LFOMonitorState`.** It follows the `ModulationMonitorState` / `MeterState` pattern: pre-allocated storage and aligned `Double` stores, lock-free and allocation-free, safe in the render callback.
- **The audio thread writes it once per block:**
  - each LFO's phase, before the phase offset (four values);
  - the bar position as a fraction 0...1, derived from the sequencer position the callback already advances.
- **The UI reads it** in the display's `TimelineView(.animation)`, at display refresh, and only while the LFO window is open and the display is on screen.

### Drawing as a pure function

The curve comes from a pure function. A suggested name is `LFOPreview.curve(shape:polarity:phaseOffset:cyclesPerBar:phaseAtPlayhead:playhead:points:)`. It returns normalised (x, y) points for one bar. The view only scales these to its frame and strokes them.

- It reuses the LFO's own shape evaluation, so the display and the audio cannot drift apart. `LFO.shapeOutput(phase:)` becomes reachable by the preview, for example as a static function on `LFOShape`.
- Point count is fixed (for example 512) whatever the rate, so the draw cost stays bounded at 40 cycles per bar.
- The S&H example comes from a fixed seed, so it is deterministic and testable.

### Testing

The pure function is tested without UI:
- **Cycle count:** a synced 1/4 triangle gives 4 cycles per bar, 1 bar gives 1, and 4 bars gives a quarter. A free 1 Hz LFO at 120 BPM gives 2.
- **Polarity:** BI spans -1...1 and UNI spans 0...1, with the same shape.
- **Phase:** the phase offset shifts the curve by that fraction of a cycle.
- **Playhead alignment:** the curve's value at the playhead x equals the LFO's output at the live phase.
- **Shape parity:** for each shape, the preview equals `LFO.tick` output at the same phase (one shared evaluator, pinned by a test).
- **S&H:** deterministic for a given seed, with one step per cycle.
- **Stopped:** with no playhead, the curve starts at the given phase.

Other tests:
- **`LFOMonitorState`:** written values are read back; writes do not allocate (the existing allocation test pattern).
- **Rate knob mapping:** the log mapping hits 0.05 and 20 Hz at the ends and round-trips. Sync detents map to the eight divisions in order.
- **Persistence:** presets and sessions are unchanged. `rateHz`, `division`, `rateMode`, `phaseOffset`, `shape` and `polarity` keep their current fields and ranges, and existing `.groovy` files load as before.

The panel layout, icons and playhead motion are checked by eye.

## Out of scope

- **The bindings list:** layout unchanged (decision 2).
- **Editing on the display** (decision 3).
- **New shapes, triplet or dotted divisions, and per-LFO time signatures.** The display assumes 4/4, as `LFODivision` does.
- **The three knob-display fixes** (full names in the Sound target menu, the halo arc anchored at the knob with a start dot, and the focus box enclosing the halo). They ship separately on a small fix branch off `main`.

## Docs to update when implemented

- `docs/UI_GUIDELINES.md`:
  - icon shape buttons as the pattern for picking among a few waveforms or modes;
  - the read-only live display;
  - accent-coloured knobs for controls that belong to no track.
- `README.md` and `TODO.md`: the LFO panel description.
- `docs/testing.md`: the new preview and monitor tests.

## Results

Rulings made while planning:

- **P1. No allocation test for the monitor.** The Swift side has no allocation counter (the existing one is the C++ `gdsp` one), and `ModulationMonitorState.publish` has none either. The property is checked in review: storage is allocated in `init`, and `publish` makes only element stores and reads of the LFO instances.
- **P2. A bar is 16 steps counted from the pattern start.** A pattern whose length is not a multiple of 16 restarts the bar when it loops.
- **P3. Both monitor values are end-of-block.** The display can lag by one block (about 12 ms) at most.
- **P4. `KnobView` gains `detents: Int?`.** Arrow keys move exactly one detent, and drags and double-click land on detents.
- **P5. Free rate mapping.** Knob position `n` maps to `0.05 * 400^n` Hz; the knob binds to `n` over `0...1` and shows Hz through `displayLabel`; double-click reset lands on exactly 1 Hz.
- **P6. Minimum panel width grows from 480 to 560 pt** so the control row fits.
- **P7. The S&H staircase is anchored to the bar start**, so the example does not jump when the live phase wraps.

Decided during implementation:

- **Double-click reset.** Knobs without detents keep the existing value-midpoint reset. Only detented knobs snap it to the nearest stop. Replacing the midpoint with the normalised midpoint would have changed the reset of every curved knob.
- **Accessibility on detented knobs.** The accessibility adjust action moves one detent, so VoiceOver can change the sync division.
- **Final review fixes.** (1) A stopped synced LFO is drawn from phase 0, so the curve does not jump on play. (2) The display's `TimelineView` is paused while stopped. (3) The S&H staircase tolerates float noise when the bar start sits on an integer (synced LFOs at 90/100/105/140/150 BPM): `barStartWhole` and the cycle index add 1e-9. (4) VoiceOver announces the rate knobs' displayed value ("1/4", "1.00 Hz") and labels them "Rate, synced" and "Rate, Hz" through two opt-in `KnobView` parameters; every other knob is unchanged. (5) `LFODetailView` header comment rewritten.
- **Display.** The visual check of the panel (layout, icons, playhead motion) is left to the user, as planned.

Deferred minor items: the preview curve does not clamp the playhead or cap cycles per bar for extreme finite inputs that the UI cannot reach; the playhead and curve can be one block apart for a single frame; in a pattern that is not a multiple of 16 steps, a synced 1-bar LFO jumps at each loop, as the audio does. (The rate knobs' VoiceOver value and labels, deferred at first, were fixed in the final review fixes.)

