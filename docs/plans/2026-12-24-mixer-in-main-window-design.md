# Mixer in the main window -- Design

Status: design, approved 2026-12-24 (issue #12). Builder check done; the two open points (room at narrow widths, fader touches and the editor) and the window minimum were settled with the user on 2026-12-24.

## Why

Tester B prefers one-window apps and named the Mixer as the window that must move into the main window first (beta feedback, 2026-10-09 and 2026-10-12). Two testers have hit window friction. Tester B also asked that selecting a mixer channel selects that track, so its sound controls can be changed right away. This revisits the v0.7 decision to keep a standalone Mixer window (`docs/plans/2026-04-21-mixer-window-design.md`).

## Goals

- One window: the mix controls live on the grid's track rows, and the standalone Mixer window is removed.
- A channel drives the editor: clicking a track's mixer controls selects that track and opens the editor, as the name pill does.
- The mixer column and the SONG panel can be open together, at every window width down to the minimum.

## Non-goals

- No new mix features (no sends, no EQ, no per-channel FX inserts, no new meter types).
- No change to the audio side: gain, pan, pan spread, mute and solo keep their current state, hand-off and sound.
- The LFO Routing window stays a separate window; it is not part of this item.
- No master row: master volume and its meter are already in the control bar.

## Anti-goals

- The grid must not become unusable at the minimum window width (1080 pt) with both the mixer column and the song panel open.
- No second copy of the mixer anywhere: one view of the mix, so nothing has to be kept in step.

## Approaches

- **A. Docked panel on the right, like the song panel.** Keeps today's strips (vertical faders, FX badges) as they are, but costs about 350 to 450 pt of grid width and duplicates the track identity already on each row.
- **B. A mixer column at the right end of each grid row (chosen).** Horizontal meter, fader and pan aligned with each track row. Costs little width, and the row already is the channel, so selection follows naturally. Matches how the song editor was built (a panel that sits beside the grid and slides in and out). The vertical-fader look and the FX badges go.
- **C. Back to a MIX tab in the editor.** Rejected: this is what v0.7 moved away from (cramped, and the mix is global, not per-track).

The user picked B.

## Decided

### Layout

Each of the six track rows gets a mixer column right of its step cells, in this order:

```
KICK  M S | x . . x . . x . x . . x . . x . |  meter  ----o----  +0.0 dB  pan
```

- **Meter:** horizontal, post-fader, with peak hold, fed by the existing `MeterUiState` track meters (same 30 Hz poll, started and stopped with the transport by `SequencerEngine`; peak-hold duration from the existing preference key).
- **Gain fader:** horizontal, range 0...1.5 with unity at 1.0 (as `ChannelStrip` today), bound to `patternView.gain(for:)` / `setGain(track:gain:)`, and still an LFO assign target (`LFOTarget(kind: .gain)`).
- **dB readout:** same text as today (`-inf dB`, `%+.1f dB`), shown only while the fader is dragged or hovered, to save width. The value is always in the fader's tooltip and its VoiceOver value.
- **Pan:** `PanIndicator` on single-stem tracks, `PanSpreadIndicator` on multi-stem (Phase, Polyrhythm) tracks, each an LFO assign target as today.
- **M and S** stay where they already are on the row (left of the cells); they are not repeated in the column.
- **Silenced dimming:** the column dims with the row when the track is muted or soloed out, as the strip does today.
- **FX bypass badges** (FLT, CRSH, STUT, DLY, RVB) are dropped; the FX tab has these bypasses.
- **FX bypassed look:** the column shows the track's bypassed look (`bypassedLook`) when the whole track's FX are bypassed, as the strip does today.
- The column header (above the rows, in the step-number header line) reads `MIX` or is empty; builder's call. No help button is added there.

### Showing and hiding

- The Mixer button in the control bar (`TransportToolbar`, "slider.vertical.3") stays and now shows or hides the mixer column. It reads as selected while the column is shown. Its tooltip and accessibility label change from "Open mixer window" to show / hide the mixer.
- Cmd+Shift+M does the same, as a menu command (View menu, or wherever the existing pattern commands put view toggles).
- The column slides in from the trailing edge like the song panel, with no animation under Reduce Motion.
- Whether the column is shown is saved in `Preferences` (a new Bool key under the existing prefix), not in the session. Default for a new install: shown.

### Selection

- Any touch on the fader or pan (click or drag start) selects that track and gives the grid the keys, so an open editor follows it. It does not open a closed editor: the editor sliding up mid-drag would shrink the rows under the pointer, and it must be possible to mix with the editor closed.
- A plain click on the column outside the controls (the meter, the column background) selects the track, gives the grid the keys and opens the editor, the same three steps as `onSelectTrack` in `ContentView`.
- In LFO assign mode the controls behave as assign targets (as today), and selection does not change.

### SONG panel together with the mixer

- Both may be open. Order from left to right: name and M/S, step cells, envelope tag column (when shown), mixer column, song panel.
- The step cells shrink with the window, down to a floor of 16 pt wide.
- With only the mixer column open, the window minimum stays 1080 x 760 pt: at that size every row fits inside the window, nothing is clipped, and each step cell is at least 16 pt wide, also with the envelope tag column shown. If it does not fit, the meter gets shorter first; the readout is already hover-only.
- With both the mixer column and the song panel open, the window's minimum width grows to the width at which the same holds (16 pt cells, envelope tag column shown, nothing clipped). The value is computed from the layout constants, not hard-coded twice. If the window is narrower than that when the second panel opens, the window widens itself to the new minimum (no wider than the screen's visible frame). Closing either panel brings the minimum back to 1080 pt and leaves the window's size as it is.
- The control bar's own width thresholds (`ControlBarLayout`) keep working from the actual window width.

### Removed

- The `Window("Mixer", id: "mixer")` scene in `GroovyBoxApp`, `MixerWindow` and `ChannelStrip` (and `MasterStrip` if nothing else uses it), and their Window-menu entry.
- `openWindow(id: "mixer")` callers.
- The `ManualHelpButton(anchor: .mixer)` in the window's toolbar goes with it; the `.mixer` manual page stays reachable the same way the song panel's page is.
- Views that only the window used (`VerticalFader`, `MeterView` vertical style) go if nothing else uses them; builder checks each.

### Docs and manual

- In-app manual: the Mixer page (`MixerPage.swift`) rewritten for the column; the keyboard-shortcuts page updated for Cmd+Shift+M as a toggle; any page that says "Mixer window" updated (`rg -i "mixer window"` across `Manual/Pages`). The `.mixer` context-help anchor stays and points at the column.
- `docs/UI_GUIDELINES.md`: the mixer entry under "Section and panel layouts" now describes the column.
- Release note: `ReleaseNotes.swift` has no draft entry and entries are written at release time, so the item adds none; the batch report carries the line for the next release (the mixer moved into the main window; the Mixer button and Cmd+Shift+M now show and hide it).
- `docs/plans/2026-04-21-mixer-window-design.md` gets a one-line note at the top that this design replaces its window placement.

## Tester B's open sub-point

"A track lane of the selected mix channel" next to the mixer (2026-10-12, never clarified). With the mixer on the track rows, each channel sits on its own lane, so this design treats it as covered. If tester B meant something else, it becomes a new issue.

## Left to the builder

- Exact widths of meter, fader and readout within the fit rules above.
- The fader control: a new horizontal fader view or an adapted `VerticalFader`, as long as it keeps unity detent, the double-click reset preference and the accessibility label.
- Where in the menu bar the Cmd+Shift+M command sits.
- Whether the step-number header line gets a `MIX` label.

## Tests the design needs

- A real-`NSWindow` fit test (as `ControlBarFitTests`), with the envelope tag column shown: at 1080 x 760 pt with only the mixer column open, and at the grown minimum with the mixer column and the song panel open, every row's frame is inside the window and each step cell is at least 16 pt wide.
- The grown minimum: opening the song panel while the mixer is open (and the reverse) at 1080 pt widens the window to the computed minimum; closing one panel puts the minimum back to 1080 pt.
- Selection: a fader drag selects the track and leaves a closed editor closed; a click on the meter selects the track and opens the editor.
- The column's shown state round-trips through `Preferences`.
- No `"mixer"` window scene remains (no `openWindow(id: "mixer")` in `Sources`).
- `ManualCompletenessTests` and `ManualContextHelpTests` stay green with the rewritten page.
