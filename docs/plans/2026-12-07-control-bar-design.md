# Control bar (grouped toolbar with display and pattern pads)

Date: 2026-12-07. Status: built 2026-12-07, plan `docs/plans/2026-12-07-control-bar-plan.md` (design approved with the user in conversation).

## Intent

From the user's test of the multiple-patterns / song-mode batch: the window's top bar is crowded (16 controls in two loose clusters, the preset name shown twice), and the pattern strip above the grid is small and sits oddly in the corner. The user wants a proper control bar like Logic Pro's or GarageBand's: controls grouped by purpose, so the bar is easier to read, with a display ("LCD") in the centre. A taller bar is fine.

Depends on Multiple patterns and Song mode (the pad strip, the PATTERN / SONG switch and the song clock), which are on the current loop batch.

## Goals

- Three zones, as in Logic's control bar (user):
  - **Left, files:** logo, Open, Save, the preset menu, Export, and the transient status items.
  - **Centre, playing:** Record, Play, the display, and the 16 pattern pads.
  - **Right, windows and output:** MOD, Mixer, master volume and meter.
- The pattern pads move into the bar as an **8 x 2 block beside the display** (mockup option D, user), bigger than today.
- The preset name shows once, in the window title row (user).
- The pattern strip above the grid goes; the grid starts right under the bar.

## Non-goals

- Changing what any control does, its shortcut, or its keyboard and VoiceOver access, beyond what moving it needs.
- The Mixer and LFO Routing windows' toolbars.
- New controls in the bar (key, time signature, position counters): only what exists today moves.
- The song panel (its type size was fixed separately on the batch).

## Anti-goals

- Clipped or squashed controls, or the pads or the display ending up in the ">>" overflow menu at any allowed window size.
- Custom window chrome: the bar stays the system's own toolbar (the v0.7 native-toolbar rule in `docs/UI_GUIDELINES.md` holds).
- The bar redrawing at 30 Hz: high-rate state (playing pattern, song clock, meter) stays in its own small views.

## Approaches

- **Native toolbar, regrouped, expanded style (chosen, user).** `.windowToolbarStyle(.expanded)`: the title gets its own thin row with the traffic lights, the controls a full row below. Files in `.navigation`, the centre group in `.principal`, MOD / Mixer / volume in `.primaryAction`. Keeps the system chrome, window dragging and full screen.
- **Native toolbar, unified style (today's).** Rejected after a height spike (2026-12-07): the bar stays 52 pt and does not grow, the two-row display stuck out of the bar, and at 1100 pt the right group went into the overflow menu.
- **Custom control bar in a hidden title bar (Logic-style).** Rejected: dragging, zoom, full screen and the traffic-light inset to rebuild, and it reverses the native-toolbar rule. It was the fallback had the spike failed.

Spike result (throwaway app with this layout): the expanded style fits the display at full height and the pads at 26 x 20 pt in two clean rows, everything in view at 1400 pt. The whole top is 94 pt, about 10 pt more than today's bar plus strip (52 + about 32).

## Layout

```
 o o o            Starter: Four on the floor
[logo] Open Save [preset] Export [status] |  (o) [>]  [ PATTERN|SONG  TAP ]  [1][2]...[8]  |  MOD  Mixer  vol ==o== |
                                           |           [ BPM 120  Straight ]  [9][10]..[16] |                        |
```

- **Title row:** the preset name (today's `windowTitle`, unchanged: the loaded preset's name, "Polytope" when none; "Starter: Four on the floor" is a factory preset's full name, not a new prefix). No modified marker; no model change.
- **Left:** `PolytopeMark`, Open, Save, the preset menu, Export, then the export status item and the recording notice when they show (they move here from the right, so the centre never shifts when one appears). The preset menu becomes a compact icon button (the name is in the title row), which frees width for the centre.
- **Centre:** Record and Play, then the display, then the pads.
- **Right:** MOD, Mixer, master volume and the output meter.

## The display

A rounded, darker panel in the centre group, two rows, mono font:

- **PATTERN mode:** row 1 the PATTERN / SONG switch and TAP; row 2 BPM (the existing `BPMControl`, its edit behaviour unchanged) and the groove (the groove menu, shown as its value).
- **SONG mode:** the song clock (`00:41 / 01:20`) takes the groove's place on row 2; the groove stays reachable in the display (builder's call how, e.g. a small menu), since it still applies in SONG.
- The playing pattern number does not need its own readout: the pads show it.

## Pattern pads

- 8 x 2 grid (1-8 on top, 9-16 below), about 26 x 20 pt each with a larger number than today's caption, sized to fit the toolbar row.
- States, clicks, the context menu, accessibility, the Edit-menu commands and their shortcuts stay as in `docs/UI_GUIDELINES.md` "Pattern pad strip" (playing green, queued blinking orange, selected ring, content dot, empty dimmed). Only the layout and the size change.
- In SONG the pads light the pattern the song plays and only select, as today.
- The pads stay their own view so the 30 Hz `playingPattern` poll redraws only them.
- No PATTERN label: the block's position and the accessibility container label say what it is.

## Narrow windows

The window's minimum width (today 1080 pt) must show every control without the overflow menu. The right zone gives way first: below a width the builder picks, the volume slider collapses to the meter (the volume stays reachable, e.g. from a click on the meter or the Mixer). The centre group never collapses. The builder raises the minimum width only if nothing else fits, and says so in a ruling.

The spike measured only 1400 pt, with no status item showing, so the plan's first task measures the real bar at 1080 pt with both status items up (export progress and the recording notice at once). Status items (my call): they count as part of what must fit, and they give way before anything else; at narrow widths they shrink to an icon (progress ring, or a checkmark for a finished export or saved take) whose click or popover shows the message and its button. They never push the centre group or go into the overflow menu.

## Constraints

- Native toolbar only; no hidden title bar, no custom window chrome.
- High-rate state stays in its own views (`MasterOutputMeter`, `SongClock`, the pads); pin with an observation test as `BPMControlTests` does.
- The BPM field keeps its focus and typing behaviour (the 0.9.2 freeze must not come back).
- Every control keeps its accessibility label, tooltip and shortcut; Space (Play) and T (TAP) keep their text-field gate.
- Docs: rewrite `docs/UI_GUIDELINES.md` "Native toolbar for transport" and "Pattern pad strip" (and the side panel note that mentions the strip's inset), update the manual pages that describe the toolbar or the strip (`GridPage`, the Patterns and Song pages, `KeyboardShortcutsPage` if anything moves), `README.md` if it describes the toolbar, and a release-note line.

## Left to the builder

- Exact sizes, spacing and the display's colours, within `docs/UI_GUIDELINES.md` tokens.
- How the groove is reached in SONG mode.
- The width at which the volume slider collapses, and how volume is reached then.
- The preset menu's icon and its label in the overflow / text-only toolbar modes.

## Measurements (Task 1, 2026-12-07)

Today's bar (before the regroup), hosted by `ControlBarHarness` in a real window with the expanded toolbar style, Icon Only mode, read back from `NSToolbar` (`ControlBarFitTests.baselineToday`). Widths in pt, x from the window's left edge.

| Width | Status items | Overflowed | Clipped |
|---|---|---|---|
| 1080 | none | none | none |
| 1080 | both (stems rendering + saved-take notice) | 4: the notice, PATTERN / SONG, Record, Play | none |
| 1400 | none | none | none |
| 1400 | both | 3: PATTERN / SONG, Record, Play | none |

Item widths (idle): mark 32, Open 36, Save 32, preset menu (name shown) 192, Export 29; MOD 33, Mixer 30, groove (icon only) 37, TAP 30, BPM 109 (39 pt tall, the tallest item), volume + meter 113, PATTERN / SONG 152, Record 31, Play 29. Status items: export progress ("Exporting stems...") 229, saved-take notice with Show in Finder 328-331.

Zones (idle, 1080): left group x 10-357 (347 pt, of which the preset menu is 192); right group x 370-1004 (634 pt); about 76 pt to spare. With both status items the left group grows to 589 and the right group no longer fits: even at 1400 the notice pushes Play, Record and the mode switch into the overflow menu, which is the bug the give-way order fixes.

Harness notes: `visibleItems` drops overflowed items; overflowed items report a zero frame. SwiftUI toolbar items carry UUID identifiers, so the summary prints the item's label when it has one. `clipped` keeps all three checks (in-window bounds, below the toolbar row, squashed below `fittingSize`); `harnessSeesClipping` passes with them.
