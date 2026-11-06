# Row Transforms: Invert, Reverse, Invert To -- Design

Status: **built** (2026-11-02, loop batch `loop/batch-2026-11-02b`; plan `docs/plans/2026-11-02-row-transforms-plan.md`). Was: approved by the user (2026-11-02; builder check done, its questions settled as Claude's calls).

## Why

The Manual row controls (RHYTHM panel, `ManualControls`) offer FILL (4/4, 8ths, 16ths, Offbeat, Backbeat, Clear) and SHIFT left / right, which already rotates the row. The user wants a few more one-click pattern operations: **Invert** (flip every step), **Reverse**, and an easy way to write one track's inverse onto another track -- the classic case is a closed hi-hat pattern inverted onto the open hi-hat so the open hat fills exactly the gaps.

Replaces the `TODO.md` backlog line "Transform section for Manual rows, starting with Invert (flip every step)".

## Goals

1. **Invert.** Flips every step of the row within the track's length: on becomes off, off becomes on.
2. **Reverse.** Mirrors the row within the track's length: step 1 swaps with the last step, step 2 with the one before it, and so on. Velocities and bass notes move with their steps.
3. **Rotate** stays the existing SHIFT left / right (no change).
4. **Invert to another track.** Writes the inverse of this row onto a chosen other track, leaving this row unchanged. The target keeps its own length; the source wraps to fill it: target step `i` (for `i` in `0..<targetLength`) is on when source step `i % sourceLength` is off. The target becomes a Manual row.

## Non-goals

- Double, halve, randomise-within-row and other transforms (possible later additions to the same group).
- Transforms on generated rows from the generator panels (Euclidean, Drunk and so on): the buttons live in the Manual controls, like FILL and SHIFT.
- Inverting velocities or notes.

## Anti-goals

- Steps past a track's length (hidden by the track-length work) are never changed, on the source or the target.
- No change to sound, FX, choke group, length, reset choice or bass notes of either track, other than the steps themselves.
- Nothing new on the audio thread: these are pattern edits published through the existing `PatternView.edit` path (one publish per edit).

## Decisions by the user

- Spec Invert and Reverse; Rotate is covered by the existing SHIFT.
- Invert can also be written onto another track (the hi-hat case).
- With different lengths, the target keeps its length and the source wraps.

## Claude's calls (for the user to check)

- **Where:** a new **TRANSFORM** group in `ManualControls`, next to FILL and SHIFT, holding INVERT, REVERSE and an **INVERT TO** pulldown that lists the other tracks by name (in the style of the existing pulldowns). Choosing a track performs the write at once; the pulldown does not stay "set".
- **Velocities on newly switched-on steps:** like FILL, Invert leaves the velocity and note arrays where they are, so a step that comes on uses the velocity stored at that position (1.0 unless edited earlier). Invert To does the same on the target.
- **Target row:** if the target is a generated row it becomes Manual (as FILL does); kept Polyrhythm stems on a migrated target are dropped as for every row write (`dropKeptStems` + `onDriftInputsChanged`).
- **Undo:** each operation is one undoable edit ("Invert", "Reverse", "Invert to <track>"); Invert To is one edit covering only the target.
- **Only Manual rows show the buttons**, since `ManualControls` is the panel of a Manual row; Invert and Reverse therefore always act on a Manual source and never convert anything. A generated row gets them after switching it to Manual (as with FILL and SHIFT today).
- **Invert To on a source with kept Polyrhythm stems** (a migrated old track) inverts the row's combined `steps`, giving one merged inverse on the target, with no left/right stems.
- **Reverse mirrors within the track's length only** (a 12-step row mirrors 12 steps, like SHIFT's `rotatedWithin`), for steps, velocities and notes.
- **Invert To uses the target's own stored velocity and note** at each position (FILL behaviour), deliberately: the source's velocities describe the source's hits, not its gaps.
- **The INVERT TO list** holds every track except the current one, muted or not, whatever its length.
- **Undo of Invert To** snapshots only the target and does not change which track is selected.
- **Repeating:** Invert twice restores the row; Reverse twice restores it (tested).
- **Source with no hits / all hits:** Invert To still works (an empty source fills the target; a full source clears it).
- **Accessibility:** VoiceOver labels and tooltips in the style of the SHIFT buttons.

## Left to the builder

- Where the transform functions live (for example next to `shiftManual` in `PatternView`, with the pure step logic in a small testable helper).
- The pulldown's exact control and look, following `docs/UI_GUIDELINES.md`.

## Done when

1. Tests show Invert and Reverse on a 7-step row (with steps set past the length, velocities and notes) change only steps 0-6 exactly as specified, move velocities and notes with Reverse, leave everything past the length untouched, are each a single undo step, and restore the row when applied twice.
2. Tests show Invert To from a 16-step source onto a 12-step and a 20-step target gives target step `i` = not source step `i % 16` for `i` below the target's length, leaves the source unchanged and the target's steps past its length untouched, turns a generated target into Manual, and is one undo step.
