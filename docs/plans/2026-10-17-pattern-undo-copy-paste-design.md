# Pattern Undo, Copy/Paste and Clear -- Design

**Date:** 2026-10-17
**Target version:** v0.10 (user request 2026-10-16)
**Status:** approved 2026-10-17 (proposals accepted; one housekeeping cluster; hover text on every button)

## Goal

1. **Undo / Redo** for pattern edits, so a stray click (which converts a
   generated track to Manual) or a wiped track can be taken back.
2. **Copy / paste a track**: copy one track's pattern and sound and paste
   them onto another track. The use case: copy the bass line to a second
   tonal track and turn its Tune knob to +7 so it plays a fifth higher.
3. **Clear pattern**: empty a track in one click.

Undo ships first, because Clear and Paste each wipe a track in one
action.

## Decisions (user, 2026-10-17)

| Question | Decision |
|---|---|
| A generated track: copy its generator or bake it to Manual steps? | **Copy the generator** (rhythm mode and its settings). |
| Does the sound come along? | **Yes**: engine and synth params. |
| How is it reached? | **Buttons and key commands.** |
| Does Clear work on a generated track? | **Yes**. It becomes an empty Manual track. |
| Undo before Clear? | **Yes**: Undo lands first, in the same branch. |
| Does Clear touch the sound? | **No**: engine and params stay. |
| Where do the buttons go? | **Together** with the other housekeeping buttons (undo, randomise): one cluster. Undo / Redo get buttons too. |

## Proposed decisions (for review)

| Question | Proposal | Why |
|---|---|---|
| Is the track FX part of "the sound" on paste? | **No**: only engine and synth params. | Sound presets bundle FX, but the request was the engine. FX can be copied later if missed. |
| Is the mix (level, pan, spread, timbre drift) copied? | **No**. | Mixer state, not pattern or sound. |
| Are name, colour, mute / solo and LFO bindings copied? | **No**. | Track identity, not content. |
| Clipboard | **In-app**, not the system pasteboard. | Nothing outside Polytope can read it, and Cmd+C in a text field keeps copying text. |
| What does Undo cover? | Each track's pattern: steps, velocities, notes, rhythm mode and generator settings, rotate offset, the remembered Manual row, plus the pattern length. A paste also restores the target's engine and params. | Matches the TODO item ("Undo for pattern edits"). Knobs, FX, mixer, LFOs, BPM and groove are not undoable yet. |
| Undo depth | 64 steps, in memory, cleared when a pattern preset is opened. | Same lifetime as randomise history. |
| Randomise "Back" | **Kept.** Rolls are also undoable. | Back is per track and per section; Undo is global and in time order. |
| Manual panel "Clear" fill | **Kept** as is (clears steps only). | It is one of the fills; the new Clear also resets velocities and notes. |

## Behaviour

### Undo / Redo

- **Edit > Undo** (Cmd+Z) and **Edit > Redo** (Shift+Cmd+Z). The menu
  item names the action, for example "Undo Paste Track" or "Undo Clear
  Pattern".
- One undo step per user action:
  - a click or Return on a cell;
  - a whole brush stroke (press to release, across rows);
  - a fill, a shift, clear, paste, a randomise roll or Back;
  - a pitch-editor note change;
  - a rhythm-mode change;
  - a generator-control edit. A run of edits on the same track's
    generator controls with less than 1 s between them is one step, so
    dragging a knob undoes in one go.
  - a pattern-length change.
- A new edit clears the redo stack.
- Undo and redo leave the playhead and transport alone. A restored
  pattern plays from the next step boundary (the existing swap).
- While a text field has focus (track rename, BPM entry), Cmd+Z, Cmd+C
  and Cmd+V go to the text field, as now.

### Copy / Paste

- **Copy Track** (Cmd+C, or the COPY button) copies the selected track's
  pattern and sound into the in-app clipboard.
- **Paste Track** (Cmd+V, or the PASTE button) replaces the selected
  track's pattern and sound with the clipboard. Disabled while the
  clipboard is empty. Pasting a track onto itself is allowed (it is a
  no-op apart from the undo step).
- Pattern means: rhythm mode with its settings, rotate offset, steps,
  remembered Manual row, velocities and notes. Multi-stem modes
  regenerate their stems on the target.
- Sound means: engine and synth params. The target's LFO synth bindings
  re-resolve for the new engine (a binding to a key the engine lacks goes
  inactive, as on any engine switch), its setup republishes and its sound
  roll history clears.
- The clipboard holds a copy taken at Copy time; later edits to the
  source do not change it.

### Clear Pattern

- **Clear Pattern** (Cmd+Delete, or the CLEAR button) empties the
  selected track: Manual mode, every step off, velocities 1.0, notes C2,
  the remembered Manual row empty, offset 0, no stems. Engine, params,
  FX, mix, name and colour stay.
- On a generated track the generator settings are gone after Clear;
  Undo brings them back.

### Buttons: one housekeeping cluster

The pattern housekeeping buttons sit together in one cluster in the
editor's rhythm row, directly after the RHYTHM menu (where the pattern
`RollButtons` sit today), in three groups separated by a small gap:

```
RHYTHM [Manual v]  [undo redo]  [mutate randomise back]  [copy paste clear]  ENGINE [...] [sound rolls] SOUND
```

- **Undo / Redo**: icon buttons, disabled when there is nothing to undo
  or redo. Tooltips name the action ("Undo Paste Track (Cmd+Z)").
- **Mutate / Randomise / Back**: the existing pattern `RollButtons`,
  unchanged apart from Back's icon (Undo takes
  `arrow.uturn.backward`; Back becomes `clock.arrow.circlepath`).
- **Copy / Paste / Clear**: icon buttons (`doc.on.doc`,
  `doc.on.clipboard`, `eraser`) with tooltips that name the key command.
  Paste is disabled while the clipboard is empty.

**Hover text (required, user 2026-10-17).** Every button in the cluster
has a tooltip (`.tooltip`) and a matching accessibility label that says
what it does and its key command, for example:

| Button | Tooltip |
|---|---|
| Undo | "Undo <action> (Cmd+Z)", or "Nothing to undo" when disabled |
| Redo | "Redo <action> (Shift+Cmd+Z)", or "Nothing to redo" |
| Mutate | "Mutate pattern: small random changes to this track's pattern" |
| Randomise | "Randomise pattern: a new random pattern in this rhythm mode" |
| Back | "Back to the pattern before the last mutate or randomise" |
| Copy | "Copy track: pattern and sound (Cmd+C)" |
| Paste | "Paste track: replace this track's pattern and sound (Cmd+V)", or "Paste track: copy a track first" when disabled |
| Clear | "Clear pattern: empty this track, keep its sound (Cmd+Delete)" |

A disabled button still shows its tooltip, saying why it is disabled.
A test checks that every cluster button has a non-empty tooltip.

All act on the selected track (Undo / Redo on the whole history).
Style matches `RollButtons` (`.bordered`, `.small`,
`docs/UI_GUIDELINES.md`); the cluster becomes one view
(`PatternToolbar`) so the groups cannot drift apart. The sound
`RollButtons` stay after the ENGINE menu, since they act on the sound.
FILL and SHIFT stay in the Manual panel: they exist only for Manual
tracks.

## Architecture

- **`TrackPatternState`** (new, `Models/`): one track's undoable pattern
  fields (mode, offset, steps, manualSteps, velocities, notes). Extracted
  from and applied to `TrackState` by `PatternView`
  (`trackPattern(_:)` / `applyTrackPattern(_:_:)`); applying regenerates
  stems for multi-stem modes. `PatternSnapshot` (randomise) stays.
- **`TrackClipboard`** (new): the copied `TrackPatternState`, engine name
  and params.
- **`PatternHistory`** (new, `Models/`, `@Observable`, main thread): undo
  and redo stacks of entries. An entry stores the pattern length and the
  before / after `TrackPatternState` of the tracks it touched, plus the
  before / after sound for a paste, an action name and a coalescing key.
  Callers wrap an edit in `record(name:tracks:coalesce:) { ... }`; a brush
  stroke opens an entry at press and closes it at release.
- **`SequencerEngine`** owns the history and the clipboard and adds
  `copyTrack`, `pasteTrack`, `clearPattern`, `undo`, `redo`. Restoring a
  sound goes through the existing post-switch path (`engineReplaced`:
  resolve LFO slots, republish, clear sound history). Undo bumps the
  roll-history pattern revision so the algorithm controls reload their
  `@State`.
- **Menu**: `CommandGroup(replacing: .undoRedo)` and
  `CommandGroup(replacing: .pasteboard)` in `GroovyBoxApp`. When a text
  view is first responder, the items forward `undo:` / `redo:` /
  `copy:` / `paste:` / `cut:` / `selectAll:` / `delete:` to the responder
  chain (`NSApp.sendAction`), so text fields keep their own Edit menu.
- Every UI path that edits a pattern (grid, brush, editor step rows,
  pitch editor, algorithm controls, fills, shift, rolls, Back, rhythm
  menu, pattern length) records through the history. A test lists the
  `PatternView` pattern mutators and fails if a new one is added without
  an undo test.

## Testing

- History: push, undo, redo, redo cleared by a new edit, capacity 64,
  coalescing of same-key edits within 1 s and not across tracks or keys,
  cleared on preset open.
- Each action round-trips: state after `undo()` equals the state before
  the action, and `redo()` restores the state after it, for click, brush
  stroke, fill, shift, roll, Back, mode change, generator edit, note edit,
  length change, paste and clear.
- Paste: generator mode and settings arrive intact (multi-stem stems
  regenerated); engine and params arrive; FX, mix, name, colour, mute /
  solo do not change; synth LFO bindings re-resolve; the setup is
  published (observed through `streaming.lastSetups`, not rebuilt in the
  test).
- Paste undo restores the old engine and params and republishes.
- Clear: every listed field reset, sound and FX unchanged, works on
  generated and multi-stem tracks.
- Menu forwarding: with a text view first responder, the menu actions do
  not touch the pattern.

## Non-goals

- Undo for knobs, FX, mixer, LFOs, BPM, groove, names and colours.
- Copying FX or mix with a track (revisit if missed).
- System-pasteboard copy between app instances.
- Persisting history across launches.

## Results

Shipped 2026-10-17 on `feat/pattern-undo-copy-paste`. Full suite: 1152 tests in 132 suites passed (after the final review fixes).

Deviations and rulings:

- The pitch-editor note-on coalesces per track (key `pitch-<track>`) instead of never coalescing.
- `SequencerPattern.setStepCount` also resizes `manualSteps`. This fixed a latent stale row and is needed for an exact undo of a length change.
- History is also cleared after the launch session restore, not only on preset open.
- A click is a one-cell brush stroke, renamed "Toggle Step" in the history (`PatternHistory.renameLast`).
- The planned test that lists the `PatternView` mutators became per-mutator undo / redo round-trip tests, because Swift cannot reflect over methods.
- The Edit menu forwards to the responder chain while a text field is edited, a modal session runs, or a sheet or panel is key (sandboxed save and open panels are out of process). Cmd+Delete in a text field forwards `deleteToBeginningOfLine:`.
- Back's icon changed to `clock.arrow.circlepath` because Undo took `arrow.uturn.backward`; this applies to both pattern and sound.
- Menu forwarding is tested at the predicate level only (`forwardsToResponderChain`), because `NSApp` cannot be driven in tests.
- An edit that changes nothing (rotate to the same value, the current generator settings, clearing an empty track, the same fill) records no step. After the outermost edit body runs, `PatternView.onDidEdit` calls `SequencerEngine.finishEdit`; if the edit pushed a step and the touched tracks' pattern, sounds and length still equal it, `PatternHistory.discardLastPush` drops it and restores the redo stack, any trimmed entry and the coalescing memory. Folded (coalesced) edits are not checked.
- Back skips roll snapshots equal to the current pattern (a roll since undone with Cmd+Z); if only those remain, it does nothing.

Open items are in `TODO.md` under "Undo (Cmd+Z) for pattern edits".
