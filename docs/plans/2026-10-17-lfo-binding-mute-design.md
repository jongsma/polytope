# LFO Binding Mute and Tidier Binding Rows -- Design

**Date:** 2026-10-17
**Target version:** v0.10 (user request 2026-10-14; TODO "Disable an LFO binding without deleting it" and "LFO bindings list redesign")
**Status:** approved 2026-10-17; implemented on `feat/lfo-binding-mute`

## Goal

1. **Mute a binding without deleting it.** A per-binding on/off switch in
   the LFO window's bindings list. A muted binding keeps its target and
   amount and can be switched back on.
2. **Tidy the binding rows.** Same controls as today, cleaner layout.

## Decisions (user, 2026-10-17)

| Question | Decision |
|---|---|
| How far does the list redesign go? | **On/off plus tidy rows.** Keep today's controls; no merged target menu, no per-row live meter. |
| Design as presented in conversation | **Approved**, including: an assign-mode drag on a muted binding turns it back on; row order switch, track, target, amount, remove. |

## Behaviour

### Muted bindings

A muted binding follows the rules a switched-off LFO already follows:

- **Audio:** it adds nothing to the modulation, live or in export.
- **Halo:** it still counts as bound, so its knob shows the faint
  "bound but inactive" halo (`ModulationLookup.bound`). It has no live
  arc and no range band (`reachDown` / `reachUp` 0 from this binding).
- **Cap:** it still counts toward the 4-binding cap per LFO.
- **Assign mode, click:** clicking a knob this LFO already drives does
  nothing, muted or not (unchanged).
- **Assign mode, drag:** dragging on a knob whose binding to the
  assigning LFO is muted sets the amount and switches the binding on,
  so the drag is audible.
- **Persistence:** saved in `.groovy` presets and the last session.
  Files without the flag load with every binding on.
- **Undo:** not undoable, like every other LFO edit.
- A muted binding is distinct from amount 0: muting keeps the amount.

### Binding row

Left to right:

1. **On/off switch.** A small `.switch` toggle (`.controlSize(.mini)`),
   matching the LFO's own enable switch. Tooltip "Turn this binding off
   without losing it" when on, "Turn this binding back on" when off.
   Accessibility label "Binding on".
2. **Track picker.** Lists the tracks by their display names
   (`PatternView.displayName(for:)`, so renamed tracks show their name),
   not the built-in `Const.tracks` names.
3. **Target menu.** A fixed-width column. A label that does not fit
   truncates with an ellipsis (`.lineLimit(1)`, `.truncationMode(.tail)`)
   instead of spilling over the slider, and the full label shows as its
   tooltip.
4. **Amount slider and value.** Unchanged (tooltip, centre mark,
   double-click reset).
5. **Remove button.** Unchanged, plus the tooltip "Remove binding" and
   the accessibility label "Remove binding".

- **A muted row is dimmed** (`.opacity(0.5)` on the track, target,
  slider and value; the switch stays full strength) but stays editable.
- **Heading** reads "Bindings 2/4" (count / cap).
- **Sidebar chip** (`LFOSidebarRow`) keeps counting every binding,
  muted ones included.

## Architecture

- **`LFOBinding.enabled: Bool = true`** (`DSP/LFO.swift`). Added to
  `CodingKeys`, decoded with `decodeIfPresent ?? true`, always encoded.
  The memberwise `init` gains `enabled: Bool = true`.
- **`accumulateLFOs`** (`Sequencer/SequencerCallback.swift`) skips a
  binding with `!binding.enabled` before the amount check. Export runs
  through the same function (`StreamedExport.tickLFOs`), so both paths
  are covered by one guard. The audio thread reads `enabled` from the
  same CoW `bindings` buffer it reads today; no new shared state.
- **`ModulationLookup.reach`** (`Models/ModulationMonitorState.swift`)
  sets `bound` for every match and skips the reach of a muted binding,
  as it does for a disabled LFO. The live `offset` comes from the
  audio-thread table, so it is 0 for a muted binding with no change.
- **`ModulationAssignState.setAmount`** sets `enabled = true` on the
  existing binding it changes.
- **`LFODetailView.bindingRow`** gains the switch (a bounds-guarded
  `Binding<Bool>`, like the row's other bindings), the dimming, the
  display-name track picker, the truncating target label and the
  tooltips. A small pure helper holds the row text (switch tooltip by
  state, heading "Bindings n/4") so tests can check it without a view.

## Testing

- **Codable:** `enabled = false` round-trips through `LFOConfig` /
  `GroovyPreset`; a binding JSON without `enabled` decodes as on.
- **Audio:** through the real `accumulateLFOs`, a muted FX binding and a
  muted synth binding leave the offset table at 0 while an on binding
  on the same LFO still contributes; switching back on restores the
  offset.
- **Export:** `StreamedExport.tickLFOs` with a muted binding leaves the
  table at 0.
- **Halo:** `ModulationLookup.reach` with a muted binding returns
  `bound == true` and reach 0 / 0; with it on, the usual reach.
- **Assign:** `setAmount` on a muted binding sets the amount and
  `enabled == true`; `commit` on a muted bound target leaves it muted
  and adds no binding; a muted binding counts toward the cap.
- **Row text:** both switch tooltips, the remove tooltip and the
  heading are non-empty and as specified.
- **Session:** the last-session save and restore keeps a muted binding
  muted (through `SessionPersistence`, not a hand-built config).

Manual checks: the switch mutes and unmutes by ear while playing; the
dimmed row stays editable; a long target name truncates with its full
name on hover; a renamed track shows its name in the picker.

## Non-goals

- A merged track-and-target menu, per-row live meters, more than 4
  bindings per LFO.
- Undo for LFO edits.
- Muting from the knob itself (only the bindings list has the switch).

## Results

Final `swift test`: 1173 tests in 134 suites passed, plus the separate benchmark run (1 test, 1 suite). `swift build` and the Xcode Debug build (`CODE_SIGNING_ALLOWED=NO`) succeed. Deviation from the spec: None.
