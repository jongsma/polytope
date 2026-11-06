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
