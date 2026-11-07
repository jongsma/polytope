# 0.9.1: Modulation On/Off Clarity -- Design

Status: **approved by the user** (2026-11-06: "ok, go with them").

## Why

After uploading 0.9.0 (4), the user reported that modulation "doesn't work". In fact LFO 1 was switched off and ENV 1 had TRIGGER None. Tests on the real engine showed the sound path working in every case (debug report, 2026-11-06). The UI made the off state easy to miss:

- The LFO's on/off switch has no label, and its off state (white knob on the left, grey track) looks like "on" next to the blue binding switches.
- A new LFO starts off, and a new envelope starts with TRIGGER None. Adding a binding changes neither, so a binding can exist that can never make sound.
- The sidebar says "off" with no reason, and the halo looks almost the same whether modulation is live or not.
- The hit picker silently ignores clicks on empty steps.

This ships as 0.9.1 (build 5).

## Goals

1. **Labelled LFO switch.** The LFO panel's on/off switch shows a clear state label ("ON" / "OFF", in the style of the FX sections' ON pills).
2. **Switch on with the first binding.**
   - Adding a binding to an LFO that is off switches the LFO on.
   - Adding a binding to an envelope with TRIGGER None sets the trigger to the track that was bound to.
   - This applies to every way a binding is added: assign mode, "+ Add binding", and Option-drag if it creates one. It is not undoable, like other modulation edits.
3. **Visible "doesn't fire" state.**
   - The bindings of a source that cannot fire are drawn dimmed, with a one-line hint: "LFO is off" for an LFO, or "No trigger: this envelope never fires" for an envelope.
   - The sidebar says "no trigger" instead of "off" for envelopes. LFOs keep "off".
4. **Halo.** A knob bound to a source that is off or has no trigger shows a clearly different, quiet look (for example a dashed or very faint ring). Live modulation keeps today's moving halo.
5. **Hit picker hint.**
   - The banner says "Click a step that is on to make it trigger ENV n" (wording may be shortened to fit).
   - A click on an empty step gives a short visual cue, such as a brief shake or flash of the banner hint, instead of nothing.
6. **Release.**
   - Version 0.9.1 (5), with a short What's New entry. Its Changed section describes the clearer on/off and the auto-on.
   - The 0.9.0 Coming next list stays as it is.
   - The manual's LFO routing page says that the first binding switches the source on.

## Non-goals

- No change to modulation sound or timing.
- No change to how an LFO is switched off: switching it off by hand keeps its bindings.

## Anti-goals

- Nothing on the audio thread changes, and the LFO and envelope identity guards stay unchanged.
- Auto-on must never switch on a source the user switched off after it already had bindings. It acts only when the first binding is added (the source had no bindings before).

## Done when

1. Tests show:
   - adding the first binding to an off LFO switches it on;
   - adding the first binding to an envelope with TRIGGER None sets TRIGGER to that track;
   - adding a second binding to an LFO the user switched off leaves it off;
   - the sidebar text for an envelope is "no trigger" with TRIGGER None;
   - the dimmed / hint state model is true exactly when the source cannot fire;
   - the halo model distinguishes inactive from live.
2. The full suite passes, and the version is 0.9.1 (5) with its What's New entry.

`Check: hand` -- the labels, the dimmed bindings, the halo and the picker cue, judged by eye.

## Addendum: trigger display polish (user, 2026-11-07)

Approved by the user after testing 0.9.1 on 2026-11-07.

The user found the trigger display confusing when custom hits sit on several tracks:

- The "E1" tag of an unselected track floated into the corner of the selected track above it, so HIHAT seemed to carry two tags.
- The tags took the track colour, so they read as part of the selected track.
- The mini-lane dot was too small to see.
- The envelope panel's TRIGGER menu and the bindings' track menu looked like the same choice.

Goals:

7. **Neutral mod tags, placed like track labels.** The trigger tag ("E1", "E1 E3") no longer uses the track colour. It is drawn neutral (a secondary/grey outline and text, readable in light and dark mode) and sits inside its own track's row, next to the track name, in the same way for selected and unselected tracks. It never overlaps another row. A track whose envelope fires on custom hits shows the tag with a small marker (for example "E1•"). The tooltip and the click-to-open behaviour stay.
8. **Visible trigger dots.** In the mini step lane, a step that fires an envelope gets a clearly visible marker (a small bar or a coloured corner, in the envelope accent colour), large enough to read at normal size.
9. **Say what each row does in the envelope panel.**
   - The TRIGGER row reads **FIRES ON**.
   - With selected hits it shows "Custom hits: Hihat (1), Open (1)" (hits per track) and the note "Custom trigger locations: fires only on the picked hits". Clicking it reopens the picker.
   - The bindings section is titled **MODULATES**, so its track menu clearly picks the target.
   - Targets stay independent of the trigger, so the kick can still open the bass filter.
10. **Sidebar.** An envelope on custom hits reads "Custom: Hihat, Open" instead of "N hits".

Done when: model tests cover the tag text and its placement model (one tag per track that has the envelope, the custom marker), the FIRES ON / custom-hits summary text, the sidebar text and the dot model; the full suite is green; the manual and the 0.9.1 What's New line are updated. `Check: hand` for the look.

## Addendum 2: pitch handle shows the octave (user, 2026-11-07)

The pitch window places a step's handle by note letter only (`PitchEditor.noteIndexFromName`), so C1, C2 and C3 sit at the same height; only the handle's label shows the octave. Goal 11: a note outside the octave shown in the pitch window is visibly different. It is drawn at its letter height but faded, with a small up or down mark for a higher or lower octave, and keeps its full-name label. Notes in the shown octave look as today. Done when: a model test maps a note to (position, octave relation: same / above / below) for notes across C1 to B3, and the full suite is green. `Check: hand`.

## Addendum 3: show an envelope's triggers while assigning (user, 2026-11-07)

While assigning a binding for an envelope (assign mode with source ENV n), the grid is dimmed, so the user cannot see what fires that envelope.

Goal 12:
- **Show the triggers.** In assign mode for ENV n, the hits that fire it stay visible: they are drawn at full strength, with a ring in the envelope accent colour, on top of the dimmed grid. That covers every hit of the trigger track (FIRES ON a track), or the picked hits (custom hits). The trigger tracks' names and tags stay readable.
- **Click to go to the sound.** Clicking one of those highlighted trigger hits during assign mode does not toggle the step. It selects that track and opens the editor on its SOUND tab, still in assign mode, so its knobs can be bound at once.
- **Unchanged.** Other cells keep today's assign-mode behaviour, and LFO assign mode is unchanged (LFOs have no triggers).

Done when: model tests show the highlighted set equals the cells that fire ENV n (track trigger and custom hits, within each track's length), and that a click on one selects its track and the SOUND tab while assign mode stays on. Full suite green. `Check: hand`.
