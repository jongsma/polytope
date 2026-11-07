# 0.9.1: Modulation On/Off Clarity -- Plan

Spec: `docs/plans/2026-11-06-modulation-clarity-091-design.md` (approved). Branch `item/modulation-clarity-091`. UI and models only: no audio-thread code, no C++ change, the LFO and envelope identity guards untouched.

## Tasks

1. **Auto-on with the first binding** (`feat:`)
   - New `Models/ModSourceStatus.swift`: `canFire(_:in:)` (an LFO is on; an envelope `isActive`) and `switchOnForFirstBinding(_:trackIndex:in:)` (LFO: `enabled = true`; envelope with TRIGGER None: `source = .track(trackIndex)`).
   - `ModulationAssignState.bind` records whether the source had no bindings and, if so, calls `switchOnForFirstBinding` inside the same `modBatch`, so binding and switch-on publish once.
   - Tests (`ModulationClarityTests`): first binding switches an off LFO on (click and drag); first binding sets TRIGGER None to the bound track; a second binding leaves a user-switched-off LFO off and a None envelope None; an envelope on Selected hits keeps its source.
2. **Doesn't-fire state: hint, dim, sidebar** (`feat:`)
   - `ModSourceStatus.hint(for:canFire:)` ("LFO is off" / "No trigger: this envelope never fires") and `dimsBindings(canFire:bindingCount:)`.
   - `ModBindingList` shows the hint over the rows and dims the rows (0.45, still editable) when `dimsBindings`.
   - `EnvelopeTriggerText.status(.none)` reads "no trigger"; `LFOSidebarRow` keeps "off".
   - Sidebar warning (coordinator addition, goal 3): `ModSourceStatus.sidebarWarns(canFire:bindingCount:)` tints the status text `Color.pink` when a source with bindings cannot fire.
   - Tests: hint, dim and sidebar warning are true exactly when the source cannot fire (LFO off; TRIGGER None; Selected hits with no picks), sidebar text.
3. **Labelled LFO switch** (`feat:`)
   - `LFODetailView`: the unlabelled `Toggle` becomes a pill button reading ON / OFF (`ModSourceStatus.switchLabel(isOn:)`), next to an "LFO n" title.
   - Test: the label text.
4. **Quiet halo for inactive sources** (`feat:`)
   - `ModulationLookup.reach` also returns `live` (a matching binding sits on a source that can fire); `ModulationLookup` gains `sourceCanFire` (default true) and `haloStyle` (`.none` / `.inactive` / `.live`).
   - `KnobView`: `.live` keeps today's `TimelineView` halo; `.inactive` draws a static dashed faint ring over the knob's arc span, no live arc. `needsLiveHalo` is true only for `.live`; the focus ring still grows for any bound knob.
   - Tests: style is `.inactive` for bindings only on an off LFO or a TRIGGER None envelope, `.live` once any matching source can fire, `.none` unbound; muted bindings on a live source stay `.live`.
5. **Hit picker hint and refusal cue** (`feat:`)
   - `HitPickerText.prompt(envelope:)` = "Click a step that is on to make it trigger ENV n".
   - `ModulationAssignState.refusedHitClicks` (observed counter) bumped by `SequencerEngine.toggleSelectedHit` when it refuses a step; `HitPickerBanner` shakes the prompt (flash only under Reduce Motion) on each change.
   - Tests: prompt text; a refused click bumps the counter, an accepted one does not.
6. **Docs** (`docs:`): manual LFO routing page (ON / OFF pill, first binding switches the source on, "no trigger", dim hint, quiet halo, banner text) and the grid page's banner text; `docs/UI_GUIDELINES.md` (LFO panel switch, bindings hint, sidebar text, inactive halo, banner prompt and cue, auto-on).
7. **Release 0.9.1 (5)** (`feat:`): `project.yml` 0.9.1 / 5, `xcodegen generate`, commit the project; `ReleaseNotes` entry dated 2026-11-06 above 0.9.0 with a short Changed list, no Coming next.

Gate: full `swift test`, `AudioThreadSafetyTests`, xcodegen sync check, emoji scan.

## Rulings

- Ruling: every binding path goes through `ModulationAssignState.bind`, so the auto-on lives there only — assign-mode click (`commit`) and drag (`setAmount`) both call it, "+ Add binding" only enters assign mode, and Option-drag (`ModAmountEdit`) edits an existing binding and never creates one — cost if wrong: a future binding path that skips `bind` would leave a silent binding; a test pins click and drag.
- Ruling: "first binding" means the source's `bindings` array was empty just before the append — the spec's anti-goal names exactly this; a user who empties the list, switches off and binds again gets auto-on — cost if wrong: one surprise switch-on in a rare sequence, undone with one click.
- Ruling: only TRIGGER None is changed for envelopes; an envelope on Selected hits with no picks keeps its source — the user chose that mode and is picking; the hint still tells them it never fires — cost if wrong: a silent envelope until a hit is picked, which the hint names.
- Ruling: the auto-on writes inside the same `modBatch` as the binding — one LFO publish and one envelope publish, no intermediate state reaches the audio side — cost if wrong: none for sound (publishes are idempotent), only an extra publish.
- Ruling: "cannot fire" is `!lfo.enabled` for an LFO and `!envelope.isActive` for an envelope (the predicates the halo reach already uses) — one rule for hint, dim, sidebar dot and halo — cost if wrong: an envelope whose picks are all on empty steps reads as live though it fires nothing; acceptable, the "0 hits" sidebar text shows it.
- Ruling: hint and dim show only when the source has bindings — the spec dims "the bindings"; with none there is nothing to dim, and the auto-on fixes the state on the first binding — cost if wrong: no hint on an empty off LFO, which the ON / OFF pill already shows.
- Ruling: a muted binding on a live source keeps the live halo style (today's faint 0.40 look) — the spec's quiet look is for sources that are off or have no trigger; muting is a per-binding choice already drawn — cost if wrong: a muted binding looks a little more alive than an inactive one.
- Ruling: the ON pill uses `Color.accentColor` with white text (the SYNC chip recipe in the same panel), OFF uses `theme.crust` with secondary text (the `FXPillButton` off recipe) — LFOs have no track colour and black on system blue fails contrast; the `.black` rule is for bright track-colour fills — cost if wrong: a pill that differs slightly from the FX pills.
- Ruling: the refusal cue is an observed counter on `ModulationAssignState`, bumped by `toggleSelectedHit` — both the mouse release and VoiceOver activate go through it, and the counter is testable without a view — cost if wrong: none for sound; UI-only state.
- Ruling: the 0.9.1 entry carries 0.9.0's two known issues forward (they still hold and only the newest entry's are shown) and has no Coming next, as instructed — cost if wrong: testers on 0.9.1 do not see the Coming next list, because `WhatsNewSelection` shows only the newest entry's; flagged for the user.
- Ruling: the sidebar status text of a source that has bindings but cannot fire ("off", "no trigger", "0 hits") is tinted `Color.pink`, the over-unity FDBK readout's warning colour — yellow, red and orange already mean solo, mute / clip and accent, and pink appears nowhere else in the routing sidebar (choke group 2's pink chip is only on the grid) — cost if wrong: a pink word that reads as an error rather than a state; one colour constant to change.
- Ruling: the bindings hint uses the same `Color.pink` as the sidebar warning — one colour for "bound but cannot fire" everywhere — cost if wrong: the hint reads louder than a hint; one colour to change.

## Addendum: trigger display polish (goals 7-10)

Spec: the design's "Addendum: trigger display polish" (user, 2026-11-07). UI and models only; no audio-thread change.

8. **Tag, marker, FIRES ON, sidebar** (`feat:`)
   - `EnvelopeTriggerTag.Entry.custom` (the envelope reaches the track through custom hits); `label` "E1 E3", "E1• E3"; the accessibility label adds " on custom hits".
   - `EnvelopeTagColumn` (`SequencerEngine.envelopeTagColumn()`): one tag per row, `widestLabel` sets the column width on every row, nil means no column. `EnvelopeTagChip` (neutral look), `EnvelopeTriggerTagView` (button, tooltip, click-to-open unchanged), `EnvelopeTagSlot` (the column cell); `TrackRow` places the slot after the pill; `SequencerGrid` adds the slot width to the beat-marker and page-bar insets.
   - `MiniLaneEnvelopeDots.showsMarker` / `markerHeight` / `markerInset` / `markerOutline` / `markerFrame`: a bar along the cell's bottom edge replaces the 5 pt dot.
   - `EnvelopeTriggerText`: `rowTitle` "FIRES ON", `customHitsItem` "Custom hits...", `menuLabel` "Custom hits", `customHitsSummary` "Custom hits: Hihat (1), Open (1)", `customHitsNote`, `status` "Custom: Hihat, Open"; `TriggerEnvelope.playableHitsPerTrack`. `EnvelopeDetailView` shows the summary and note as a button that reopens the picker. `LFOBindingRowText.heading` "MODULATES n/4".
   - Tests (`TriggerDisplayPolishTests`, updated `EnvelopeTriggerTagTests`, `SelectedHitTriggerTests`, `ModSourceStatusTests`, `LFOBindingRowTextTests`).
9. **Docs** (`docs:`): manual LFO routing, grid and rhythm pages; `docs/UI_GUIDELINES.md`; the 0.9.1 What's New entry; these rulings.

### Rulings (addendum)

- Ruling: the tag lives in a column of its own right after the name pill, not inside the pill or on its corner — the pill is 68 pt wide with a centred name and a wrapping rhythm badge, so no corner or line inside it is free on every row height, and a grey tag on a filled pill would read poorly; a column inside the row is the only place that can never overlap another row, selected or not — cost if wrong: the step cells narrow by the column's width (about 30 pt for "E1•") while any tag shows.
- Ruling: every row reserves the widest tag's width (`EnvelopeTagColumn.widestLabel`, measured by a hidden chip of that label), and the column is absent when no row has a tag — the cells must line up across rows and with the beat markers, and a pattern without envelopes keeps today's grid — cost if wrong: the cells shift a few points when the first tag appears or the widest one changes.
- Ruling: the label separates envelopes with spaces ("E1 E3", the spec's example) instead of "E13" — the custom marker needs a boundary to attach to ("E1• E3"), and "E13" could read as envelope 13 — cost if wrong: four envelopes on one track make a wider tag ("E1 E2 E3 E4").
- Ruling: the custom marker is a bullet after the envelope's number, per envelope ("E1•"), from `Entry.custom` (`source == .selectedHits`) — the spec's example; per envelope, so a track with one track envelope and one custom one shows which is which — cost if wrong: none for sound; one character.
- Ruling: the tag is `.secondary` text with a 1 pt `Color.secondary.opacity(0.6)` outline over a `Color.primary.opacity(0.06)` capsule — semantic colours adapt to light and dark mode, and none of them is a track colour — cost if wrong: a tag a little quieter than the old coloured one; the tooltip and click are unchanged.
- Ruling: the mini-lane marker is a bar along the bottom edge (full width less 2 pt insets, 5 pt high with a 1 pt black outline, `Color.accentColor`) rather than a coloured corner — a bar reads at a glance on 20 pt cells and cannot be mistaken for the cell's own colour; the black outline keeps it visible on an accent-coloured track — cost if wrong: it covers the bottom quarter of the cell's fill.
- Ruling: the summary under FIRES ON is a plain button that reopens the picker through `chooseSelectedHits` (the same path as the menu item) — the spec says clicking it reopens the picker, and one path keeps the window-opening rule in one place — cost if wrong: none; it sets a source that is already custom hits.
- Ruling: with no playable custom hit, the summary reads "Custom hits: none picked" and the sidebar "Custom: none" — the old "0 hits" had to become words in the new form, and the sidebar warning tints it pink while the envelope has bindings, as before — cost if wrong: "none" while picks sit on steps that are off; the panel's note and the picker show them.
- Ruling: the menu item and label say "Custom hits..." / "Custom hits" instead of "Selected hits..." / "N hits" — the addendum names the mode "custom hits" in the tag marker, the summary and the sidebar, and one name throughout is clearer; the code keeps `.selectedHits` and the saved format is unchanged — cost if wrong: testers of 0.9.0 look for "Selected hits..."; the What's New line says "formerly Selected hits".
- Ruling: the heading "MODULATES n/4" is shared by the LFO and envelope panels (`ModBindingList`) — one bindings section, one title; the LFO panel has no FIRES ON row, but the word still says what the rows do — cost if wrong: an LFO heading that changed though the spec named the envelope panel.
- Ruling: the binding track menu stays the full track list; nothing filters it by FIRES ON — the spec's rule that targets stay independent of the trigger; a test sets a kick-fired envelope's binding to the bass — cost if wrong: none.

## Addendum 2: pitch handle shows the octave (goal 11)

Spec: the design's "Addendum 2" (user, 2026-11-07). UI and models only; no audio-thread change.

10. **Octave-aware handle** (`feat:`): `PitchHandle.place(noteName:shownOctave:)` (in `Views/PitchEditor.swift`) returns the letter row, the relation (same / above / below) and the octave distance; `PitchSlider` draws it and replaces `noteIndexFromName`. `PitchHandleTests` maps C1 to B3 for each shown octave. Manual Pitch page, the 0.9.1 What's New line, these rulings.

### Rulings (addendum 2)

- Ruling: a note in another octave keeps its letter row and full-name label, with its fill at 0.4 opacity, a 1.5 pt track-colour outline and a small filled triangle (`arrowtriangle.up.fill` / `.down.fill`, 9 pt) after the name; notes in the shown octave are unchanged — the outline keeps a faded handle visible on the grey column, and a triangle beside the name fits a 16-column page — cost if wrong: none for sound; three constants in the view.
- Ruling: the model parses a natural letter plus octave digit (`Const.bassNoteNames`, the only names the app writes) and skips a sharp or flat sign; a name without an octave counts as the shown octave, and an unknown letter falls back to row C as before — cost if wrong: none; the app never writes such names.
- Ruling: the slider's accessibility label is the note name, plus "one octave above" / "two octaves below" when outside the shown octave, and "Step off" for an off step — cost if wrong: a VoiceOver phrase to change.

## Addendum 3: envelope triggers while assigning (goal 12)

Spec: the design's "Addendum 3" (user, 2026-11-07). UI and models only; no audio-thread change.

11. **Trigger cells in assign mode** (`feat:`): `AssignTriggerCells.cells(of:in:)` (the FIRES ON track's hits within its length, or the playable custom hits); `ModulationAssignState.isAssigningEnvelope`, `highlightedTriggerCells(on:)`, `clickTriggerCell(track:step:on:)` and `soundTabRequest`; `EditorTab.onTriggerCellClick`. `ContentView` exempts the grid from `.notMappable()` in envelope assign mode (`notMappable(exempt:)`) and answers a request by selecting the track and opening the editor; `EditorPanel` turns to SOUND. `SequencerGrid` treats envelope assign mode like hit picking (press and release in one cell, nothing painted) and passes `assignTriggers` to `TrackRow`. Tests: `AssignTriggerCellsTests`. Manual LFO Routing page, the 0.9.1 What's New line, these rulings.

### Rulings (addendum 3)

- Ruling: in envelope assign mode the grid dims itself instead of through `.notMappable()` — a region dimmed and disabled by a parent modifier cannot let one cell through, and the hit-picking mode already dims per cell inside `TrackRow`; the header controls stay disabled (`headerLocked`), the beat markers and non-trigger cells use the same 0.35 as `.notMappable()`, and the page bar keeps its own `.notMappable()` — cost if wrong: the grid in envelope assign mode looks a little different from LFO assign mode (trigger tracks' pills and tags stay bright).
- Ruling: the ring is the hit picker's ring (2 pt over a 3.5 pt black outline) in `Color.accentColor`, the colour the envelope panel draws in — the spec's "envelope accent colour"; the black outline keeps it visible on an accent-coloured track — cost if wrong: one colour to change.
- Ruling: a muted or solo-silenced trigger track's cells are not dimmed in envelope assign mode — the spec asks for full strength, and the envelope fires on muted tracks too — cost if wrong: mute is not visible on the grid while assigning.
- Ruling: the click goes through an observed `soundTabRequest` (track plus serial) that `ContentView` and `EditorPanel` answer, rather than callbacks into view state — the editor's tab is `EditorPanel` state, and a request is testable without a view; the serial makes a repeat click on the same track a change — cost if wrong: none for sound.
- Ruling: the grid's arrow keys and Return do nothing in any assign mode (`gridOwnsKeys`) — LFO assign mode disabled them through `.notMappable()` before, and envelope assign mode no longer disables the grid — cost if wrong: none; Escape still cancels.
