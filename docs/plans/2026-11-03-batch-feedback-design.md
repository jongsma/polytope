# Batch Feedback: Manual Subchapters, Shift-Drag Velocity, Default 100, Bigger "?" -- Design

Status: **built** (2026-11-03, plan `docs/plans/2026-11-03-batch-feedback-plan.md`). Was: approved by the user (2026-11-03, during the batch test of `loop/batch-2026-11-02b`).

## Why

The user tested the batch (background export, row transforms, velocity editing, manual A and B) and asked for four changes before it is merged.

## Goals

1. **Manual subchapters.** The manual's chapter list shows each chapter's sections as subchapters (for example Sound: FM2 Op, FM4 Op, ...; Rhythm generators: each mode; the In depth pages likewise). Chapters can be expanded and collapsed; clicking a subchapter opens its page at that section. Search and the "?" buttons keep working.
2. **Shift-drag velocity.** Shift-click a step that is on to hold it (as today); while Shift is still held, dragging up or down on a held step changes the velocity of **all** held steps by the **same amount** (relative: 80 and 110 become 90 and 120), clamped to 1..127 per step. The VELOCITY knob stays and still sets them all to one value. One drag is one undo step.
3. **Default velocity 100.** Every new step starts at velocity 100 (of 127): steps switched on by click, brush, fill, the row transforms, steps a generator creates, and new or cleared tracks. This leaves room for accents up to 127. Sessions and presets saved before this change keep their stored velocities and sound exactly as before.
4. **Bigger "?" buttons.** The "?" context buttons are a bit larger and framed (in the style of the editor's tab buttons) so they are easy to find; still one per surface.

## Anti-goals

- Old sessions render bit-identically (the full-velocity guard stays green; a saved file's velocities are not rewritten).
- Plain click, brush and the single-step hold-and-drag keep working as they do now.
- Nothing new on the audio thread.

## Claude's calls

- Shift-drag starts only on a held step and only while Shift is down; a Shift-drag that starts elsewhere does nothing new. Vertical scale as the single-step drag (about 1 unit per point).
- "Default 100" means the stored value 100/127 for new steps and for tracks created fresh (including `SequencerPattern()` and Clear); decoding an older file keeps whatever it stored, and a file without velocities decodes at full velocity as before.
- Tests that pinned "new steps are 127" are updated to 100; identity guards whose fixtures build steps through the default are re-recorded only where the default reaches them, with the reason in the commit.
- The manual sidebar uses a disclosure list; chapters start collapsed except the one showing.

## Done when

1. Tests show a new step from each path (click, brush, fill, invert, a generator, a new track, Clear) is 100/127; an old session renders bit-identically to its pinned hash; a Shift-drag on held steps of 80 and 110 by +10 gives 90 and 120 (clamped at 127 / 1), as one undo step.
2. Tests show every Part 1 and Part 2 section appears as a subchapter under its chapter in the navigator model, and selecting one opens that page at that section.

The look of the subchapter list and the "?" buttons is judged by hand.
