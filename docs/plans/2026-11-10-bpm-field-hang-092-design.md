# 0.9.2: BPM Field Hang and Typing -- Design

Status: **approved by the user** (2026-11-10: "yes, build it as 0.9.2").

## Why

A beta tester on 0.9.0/0.9.1 froze the app: after tapping TAP a few times he clicked the BPM number to type a tempo; the screen froze (spinning beachball) while audio kept playing, so the main thread was stuck. A debug pass (2026-11-10) could not reproduce the hang but ruled out a value feedback loop, main-thread work per tempo change and an audio-thread lock, and found:

- `TransportToolbar` reads `engine.meterUiState.masterLeft/Right` in its own body, so the whole toolbar, `BPMControl` included, is rebuilt about 30 times a second while audio plays.
- The BPM `TextField` misbehaves inside that churn (seen on macOS 27.2): each keystroke replaces the text ("125" ends as "5"), Return does not run `onSubmit`, focus flips between the field editor and SwiftUI's key handling, and the field can appear twice. On macOS 26 with the glass toolbar this churn plausibly becomes an endless focus or layout loop (the suspected hang; to be confirmed by a `sample` of the hung app).

## Goals

1. **Isolate the meter.** The master level meter in the toolbar becomes its own view that reads `meterUiState` itself, so meter updates redraw only the meter, never `BPMControl` or the rest of the toolbar.
2. **A working BPM field.** Clicking the number opens a text field that takes focus with the current value selected; typing builds the number; Return or Tab confirms (clamped to 40-300), Escape cancels, and clicking elsewhere confirms. The field closes in every case and never appears twice. Drag-to-adjust keeps working.
3. **No other main-thread churn of the same kind.** Any other high-rate observable read in the toolbar or other always-visible chrome is moved into its own small view the same way.
4. **Release.** Version 0.9.2 (6) with a short What's New entry (Changed: fixed a freeze when typing a tempo; the tempo field now accepts typing, Return and Escape), keeping 0.9.0's Coming next.

## Anti-goals

- No audio-thread change. The meter shows the same values at the same rate.

## Done when

1. A test shows a meter update does not re-evaluate `BPMControl` (body-evaluation counter or an equivalent model-level seam), and that the BPM edit model commits typed text on Return / focus loss, cancels on Escape, and clamps.
2. Full suite green; version 0.9.2 (6) with its What's New.

`Check: hand` -- type a tempo while playing (125 Return, Escape, click away, Tab), TAP then click the number, on macOS 26 if available.
