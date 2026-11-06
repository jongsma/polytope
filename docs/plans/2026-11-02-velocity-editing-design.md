# Velocity Editing: Hold a Step, Drag or Turn -- Design

Status: **built** (2026-11-02, loop batch `loop/batch-2026-11-02b`; plan `docs/plans/2026-11-02-velocity-editing-plan.md`). Was: approved by the user (2026-11-02; builder check done, its questions settled with the user).

## Why

Every step already stores a velocity (`TrackState.velocities`, 0..1). It plays (the callback scales the hit), it goes into MIDI export, and the grid shows it as cell brightness (`TrackRow`). But nothing in the app lets the user set it: only `PatternView.setVelocity`, used by tests. In practice every step stays at full velocity. The user wants velocity the Elektron way: hold a step and turn a velocity knob. With one mouse pointer this becomes two gestures: a press-hold-drag on a single step, and holding several steps then turning a knob.

Replaces the `TODO.md` backlog line "Velocity painting with the brush" and the "Velocity" sub-item of tester B's per-track lanes line.

## Goals

1. **Hold one step and drag.** Press on a step that is on and keep the pointer still for about a third of a second: the step shows as held. Dragging up raises its velocity, dragging down lowers it, like a knob. Releasing ends the edit.
2. **Click and brush.** Pressing an **off** step turns it on at once, as today (an off step cannot be held). Pressing an **on** step turns it off when the click is **released** before the hold time; a press held longer becomes a velocity edit and leaves the step on (like holding an Elektron trig). A drag that starts moving before the hold time brushes across the row, as today.
3. **Hold several steps and turn a knob.** Shift-click steps that are on, on the selected track, to hold them (Shift-click again lets one go; Escape or a plain click elsewhere clears the held set). A **VELOCITY** knob on the TRACK tab shows the first held step's velocity; turning it sets every held step to that value (absolute, as an Elektron does with several trigs held). With nothing held the knob is greyed out.
4. **See the value.** While a step is held or being dragged, its velocity shows as a number from 1 to 127 on or next to the step; the VELOCITY knob shows the same scale. Cell brightness keeps showing velocity at all times.
5. **New steps start at full velocity.** A step switched on by a click, a brush, a fill or Invert gets velocity 127, like a new Elektron trig; an old lowered value is not brought back.
6. **Velocity curve.** Velocity maps to gain on a decibel-linear curve over 24 dB: 127 is 0 dB, 64 about -12 dB, 1 about -24 dB (clearly audible). Today the gain is linear in velocity (64 = -6 dB, 1 = -42 dB). Only the gain changes; the stored value and MIDI export keep the 1..127 velocity.

## Non-goals

- The brush cursor (separate backlog item).
- Painting velocity across many steps in one stroke, velocity curves or ramps.
- Holding steps on several tracks at once.
- Velocity per stem of multi-stem rows.
- Keyboard velocity editing (the grid cursor); possible later.

## Anti-goals

- Switching a step on and brushing feel exactly as they do now; switching an on step off moves from press to release (decided by the user).
- Sessions saved before this item hold velocity 127 on every step (nothing in the app could change it), so they sound exactly as before; the identity guards stay green.
- Nothing new on the audio thread: velocity changes are pattern edits published through `PatternView.edit` (one publish per edit, coalesced while dragging).
- A velocity drag never toggles the step or changes its neighbours.

## Decisions by the user

- Elektron style: hold a step and turn a velocity knob.
- Both gestures: hold-and-drag on one step, and hold several steps plus a VELOCITY knob.
- The hold is a short press-and-keep-still, not a modifier key.

## Claude's calls (for the user to check)

- **Hold time:** about 0.3 s, with a small movement tolerance (a few points) so a slightly shaky press still counts as a hold.
- **Drag scale:** about 1 velocity unit (of 127) per point of vertical movement, so the full range is about 127 pt; no fine-drag modifier (the existing knobs have none on drags, and Shift is taken by holding several steps). Minimum velocity is 1 of 127.
- **Getting to the knob:** Shift-clicking a step opens the editor on the TRACK tab, so the VELOCITY knob is always in view.
- **Escape** first lets the held steps go; a second Escape closes the editor (ahead of the existing Escape order in `ContentView`). Clicks inside the editor, including on the VELOCITY knob, do not clear the held set.
- **Generated rows under Rotate / Offset:** an edited velocity moves with its hit.
- **Undo grouping:** one gesture (a drag, or a knob turn until release) is one undo step, keyed per gesture rather than by the existing time-based `velocity-<track>` coalescing.
- **MIDI export rounds** the velocity (`n/127` exports as `n`), instead of truncating.
- **The curve lives where the hit's gain is computed** (allocation-free, per hit, not per sample); export renders through the same path, so exports and playback match.
- **Only steps that are on can be held.** An off step has no velocity to hear; pressing and holding an off step does nothing special (it toggles on release like a click).
- **Generated rows:** velocity can be set on any played step, including generated rows (Euclidean and so on), without converting them to Manual.
- **Steps past the track's length** cannot be held.
- **Held set** belongs to the selected track; switching track, changing page or editing the pattern otherwise (brush, fill, clear) clears it. Held steps are drawn with an outline in the track's colour.
- **Undo:** one velocity drag is one undo step; one knob turn (until the knob is released) is one undo step for all held steps.
- **Mixed values:** with held steps of different velocities, the knob shows the first held step's value (in step order) and the first turn sets them all.
- **Accessibility:** the VELOCITY knob has a VoiceOver label and adjustable action; a held step reads its velocity.

## Left to the builder

- How the grid gesture tells a click, a brush and a hold apart (timer from press, movement threshold), and how it fits the existing `brushChanged` / `BrushStroke` flow and the page hold during drags.
- Where the held set lives (UI state in the grid or `PatternView`), and how the TRACK tab reads it.
- The exact look of the held outline and the value readout, following `docs/UI_GUIDELINES.md`.

## Done when

1. Tests show a velocity change on one step and on a held set of steps writes exactly the requested values (1..127, stored 0..1, never below 1/127) to those steps only, leaves step on/off states and all other steps untouched, is one undo step per gesture, and reaches the published pattern; a rendered hit at velocity 127 / 64 / 1 has peak gain 0 dB / -12 dB / -24 dB (within 0.1 dB) relative to 127; a newly switched-on step has velocity 127; an old session renders bit-identically (the existing identity guards).
2. Tests of the gesture logic (as a testable model, not the view) show: a press on an off step turns it on at the press; a press-release on an on step within the hold time turns it off at release; movement before the hold time starts a brush; a still press past the hold time on an on step enters velocity mode, and vertical movement changes velocity without toggling; a press past the track's length does nothing.

The feel of the hold, the drag scale, the outline and the value readout are judged by hand in the batch test.
