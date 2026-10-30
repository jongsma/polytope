# File > New -- Design

**Date:** 2026-10-28
**Status:** implemented 2026-10-28; checked in the app by the user 2026-10-30 (New Pattern works, New Window gone) (plan: `docs/plans/2026-10-28-file-new-plan.md`)
**Branch:** `feat/file-new` from `main`. Implementation depends on `fix/master-bus-persist` (`SessionPersistence.applyLoaded`, `SequencerEngine.applyMasterBus`, `GroovyPreset.masterBus`) landing on `main` first.
**Source:** TODO.md, beta feedback batch (tester A), item added 2026-10-12: "'Clear everything' / New: one command (File > New, Cmd+N, with a confirmation) that resets the session to a blank state -- steps, rhythm modes, engines and synth params, track FX, LFOs and bindings, mixer (gain / pan / spread / mute / solo), master bus, BPM, randomise history. `SequencerEngine.clearAll()` exists but only clears steps and has no UI. Open questions for the spec: blank vs the startup default preset; whether to keep sound presets / colours / track names."
**Related:** `Models/SessionPersistence.swift` (`restoreOrSeed`, `applyLoaded` on the fix branch), `Models/PreferenceSeeding.swift` (`applyDefaults`), `Models/StartupMode.swift` (`.blankPattern`), `Views/PatternCommands.swift`, `ContentView.openPreset`, `docs/UI_GUIDELINES.md` "Keyboard shortcut convention".

## Why

Today the only ways back to a clean slate are quitting with Startup set to "Blank
pattern", or clearing each piece by hand: Clear Pattern per track (steps only), every
engine, FX panel, LFO, mixer strip and master-bus knob one at a time.
`SequencerEngine.clearAll()` exists but only empties steps and has no UI. The tester
wants one command, with a confirmation, that starts over.

## What exists (research)

- **Session state** is what a `.groovy` file holds (`GroovyPreset`): BPM, groove, step
  count, per track (steps, velocities, notes, gain, mute, solo, pan, pan spread, timbre
  drift, pattern offset, rhythm mode with its generator settings, engine, synth params,
  display name, custom colour, track FX), the four LFOs with their bindings, the master
  filter / crush / stutter (`masterFX`), the preset name, and on the fix branch the
  master-bus dynamics and analog stages (`masterBus`).
- **Not in a file, but session-scoped:** pattern undo history (`PatternHistory`, 64
  steps), randomise / mutate step-back (`RollHistory`), LFO assign-mode
  (`ModulationAssignState`), the master BYPASS button (`PatternView.masterFXBypassed`),
  the track clipboard, LFO phases, delay and reverb tails.
- **Preferences** (`Preferences`, user defaults) are app settings: theme, accent, startup
  mode and default-preset bookmark, default BPM / groove / step count / master volume /
  engine per track / track gain / pan spread / timbre drift, the safety-clip ceiling,
  export defaults, knob sensitivity, tooltips. `masterVolume` is a monitor level seeded
  from the preference at launch and deliberately not saved in presets.
- **The blank seed already exists.** Launch runs `applyPreferences` and
  `PatternView.applyDefaults(prefs)` on a fresh `SequencerPattern()` (every track Manual,
  no steps, default engine from `SynthEngines.defaultEngines` or the preference,
  engine-default params, no FX, no name or colour), then `restoreOrSeed`, which with
  Startup = "Blank pattern" returns at once. That state is "a first launch" and is the
  definition this design uses.
- **The load path.** Open, last session and default preset all decode a `GroovyPreset`
  and, on the fix branch, run `SessionPersistence.applyLoaded` (`loadPreset`,
  `applyLFOs`, `setBPM`, `applyAllTrackFX`, `applyMasterBus`). Open then clears
  `rollHistory` and `patternHistory` and calls `republishAll`. Two gaps matter for New:
  `applyLFOs` leaves the LFO bank alone when the file has no `lfos`, and `loadPreset`
  touches only the tracks the file lists. A blank preset must therefore list every track
  and carry four default LFOs explicitly.
- **Menus.** `PatternCommands` replaces the Edit menu's undo and pasteboard groups. There
  is no File menu group: the `WindowGroup` still has SwiftUI's default "New Window"
  (Cmd+N), and Open / Save / Export are toolbar buttons with Cmd+O / S / E.
- **Dialogs.** Open / Save use `NSOpenPanel` / `NSSavePanel` `runModal`; the sound menu
  uses SwiftUI `.alert` and `.confirmationDialog` ("Replace existing sound ...?").
- **Undo** (`PatternHistory`) stores per-track pattern and sound only: no BPM, FX, LFOs,
  mixer or master bus. Opening a preset clears it.
- **Dirty state.** None. The window title shows the preset name with no "Edited" marker,
  by design (TODO, 2026-10-12).

## Decisions (user, 2026-10-28)

| Question | Proposal |
|---|---|
| Meaning of "blank" | **Exactly a first launch with Startup = "Blank pattern"**: the preference-seeded defaults, nothing else. One source of truth (`applyDefaults`), so New and a blank launch cannot drift apart. |
| Default preset | New ignores the Startup mode and the default-preset bookmark. |
| Names and colours | Reset. |
| Undo | Not undoable; the confirmation is the safeguard. Pattern undo history is cleared, as Open does. |
| Transport | Stop it. |
| Confirmation | Always shown (there is no dirty state to skip it on); Cancel and New Pattern only, no Save button. |

## Definition of blank

| State | New | Value after New |
|---|---|---|
| Steps, velocities, notes | reset | no steps, velocity 1.0, every note C2 |
| Rhythm mode and generator settings, pattern offset, stems | reset | Manual, offset 0, no stems |
| Step count | reset | `Preferences.defaultStepCount` |
| BPM | reset | `Preferences.defaultBPM` |
| Groove / swing | reset | `Preferences.defaultGrooveStyle` |
| Track engine | reset | `Preferences.defaultEngineByTrack`, else `SynthEngines.defaultEngines` |
| Synth params | reset | the engine's `defaultParams` |
| Track gain, pan spread, timbre drift | reset | the `defaultTrackGain` / `defaultPanSpread` / `defaultTimbreDrift` preferences |
| Pan | reset | 0 (centre) |
| Mute, solo | reset | off |
| Track display names | reset | nil (KICK, SNARE, ...) |
| Track custom colours | reset | nil (theme colour) |
| Track FX (filter, crush, stutter, delay, reverb) | reset | `TrackFXUIState()` (all off) |
| Master filter / crush / stutter | reset | `TrackFXUIState()` (all off) |
| Master BYPASS button | reset | off |
| Master bus: compressor, tape, transformer, valve, console | reset | `applyMasterBus(nil, ...)`: the cold defaults (dynamics active, analog stages bypassed) |
| Master bus: limiter ceiling | reset to the preference | no saved ceiling, so the `safetyClipCeiling` preference holds |
| LFOs 1-4 | reset | `LFO()` defaults: off, 1 Hz, sine, free, quarter, phase 0, bipolar, no bindings |
| LFO assign-mode | cancelled | none |
| Preset name / window title | reset | nil; title "Polytope" |
| Pattern undo / redo | cleared | empty |
| Randomise / mutate step-back (sound and pattern) | cleared | empty; pattern revisions bumped so the algorithm controls reload |
| Delay and reverb tails, stutter buffers | cleared | processors reset while stopped |
| Transport | stopped | position back to step 1 |
| Master volume | **kept** | the current monitor level (not saved in files; a preference only seeds it at launch) |
| Every preference (including the safety-clip ceiling, default-*, theme, startup mode) | **kept** | unchanged |
| Saved sounds (`Sounds/*.groovysound`) and `.groovy` files on disk | **kept** | untouched |
| `last-session.groovy` | **kept** until quit | the normal quit save then writes the blank session |
| Track clipboard (Copy Track) | **kept** | so a track can be carried into the new pattern |
| Selected track, editor open / closed, editor tab, windows (Mixer, LFO Routing) | **kept** | navigation, not content |

"Empty pattern but keep the kit" is rejected as the default: the tester asked for engines,
synth params, FX, LFOs, mixer and master bus to reset too, and Clear Pattern per track
already covers "keep the kit, drop the steps".

## The command

- **Menu:** File > **New Pattern**, Cmd+N, via `CommandGroup(replacing: .newItem)` in a
  new `FileCommands` (or in `PatternCommands`). This removes SwiftUI's "New Window": the
  app has one engine, so a second main window only mirrors the first; the LFO window's
  "+ Add binding" reopens a closed main window through `openWindow(id: "main")`, not the
  menu. "New Pattern" matches the app's wording ("Blank pattern", "Last pattern",
  "Clear Pattern").
- **Enabled** when `engine.isReady` and no modal, sheet or panel is key (the Export sheet,
  a Save / Open panel). It stays enabled while a text field is being edited: Cmd+N has no
  text-editing meaning, and the confirmation follows. Opening the File menu while
  renaming a track would otherwise grey it out for no reason.
- **Confirmation:** an `NSAlert`, as a sheet on the main window (`WeakWindowRef.main`)
  when it exists, else app-modal, so it works whichever window is key (Mixer, LFO
  Routing) and matches the AppKit Open / Save panels.
  - Title: **Start a new pattern?**
  - Text: **This clears the steps, sounds, FX, LFOs, mixer and master bus. Save first to keep this pattern.** (When a preset name is set: "... Save first to keep \"<name>\".")
  - Buttons: **Cancel** (default, Return and Escape) and **New Pattern** (`hasDestructiveAction`). Cancel is the default so a reflexive Return does not wipe work.
- **No "unsaved changes" variant.** The app has no dirty state (by design), so it cannot
  tell saved from unsaved; the dialog is the same every time. No "Save..." button and no
  "Do not ask again" checkbox (Decisions, question 4).

## Undo

New is not undoable. `PatternHistory` stores per-track pattern and sound only; making
New undoable would need a whole-session snapshot (a `GroovyPreset` plus master
BYPASS) and an "Undo New Pattern" entry outside the current history model. Open is not
undoable either. After New the undo and redo stacks are empty and the Edit menu reads
"Undo" (disabled), as after Open.

## Transport

New stops playback (`engine.stop()`) before it changes anything, and does not restart.
Reasons: New means "start over", and an empty grid plays silence anyway; Stop rewinds
to step 1, clears voices, and lets the next Play rebuild the master chain from the
reset caches (`prepareTransport` -> `rebuildMasterChain`); and no hit can trigger on a
half-switched kit while `republishAll` recalibrates every track's setup. Open keeps
playing today; New is the stronger reset, so it differs on purpose.

## Audio-thread safety

- With the transport stopped first, the callback is not running for the whole reset.
  The design still keeps the publish rule, so it stays correct if a later round keeps
  playing: the pattern part of the reset runs inside one
  `patternView.batch { ... }`. `loadPreset` publishes, and `setBPM` publishes again
  through the `bpm` setter; inside the batch both become one publish at its exit, so a
  running callback would see the old pattern or the new one, never a mix.
- Nothing new runs on the audio thread. LFO fields change through their observed
  setters on the UI thread (already warmed; `bindings` is one CoW swap per LFO),
  `applyAllTrackFX`, `applyMasterBus` and `resolveSynthSlots` are the existing
  UI-thread paths, and streamed setups go through `republishAll`.
- Delay / reverb `reset()` and stutter clearing run only while stopped (they are not
  audio-thread safe while the callback runs); this is another reason to stop first.

## Architecture

All Swift, UI thread. No C++ change, no new param keys, no file-format change.

1. **`GroovyPreset.blank(preferences:)`** (new, `@MainActor`, in `GroovyPreset.swift`):
   builds a throwaway `PatternView()`, runs `applyDefaults(preferences)` on it (the launch
   seed itself, not a copy of it), and encodes it like `from(patternView:engine:)`, with
   `lfos` = four `LFOPersistedConfig`s from `LFO()` defaults, `masterFX` =
   `TrackFXUIState()`, `masterBus` = nil, `name` = nil. To share the encoding,
   `from(patternView:engine:)` is split into `from(patternView:lfos:masterBus:)`, which the
   engine overload calls.
2. **`SequencerEngine.newPattern(preferences:)`** (new):
   1. `stop()` if playing; `modAssign.cancel()`.
   2. `patternView.masterFXBypassed = false`.
   3. `patternView.batch { SessionPersistence.applyLoaded(.blank(preferences:), to: self, limiterCeiling: preferences.safetyClipCeiling) }`.
   4. `finishLoad()`.
   5. Reset delay and reverb processors and stutter state (factor the reset half of the
      private `resetFXState` into a stopped-only `clearFXTails()`).
3. **`SequencerEngine.finishLoad()`** (new, shared): `rollHistory.clearAll()`, bump every
   track's pattern revision, `patternHistory.clear()`, `republishAll()`.
   `ContentView.openPreset` calls it in place of its three lines. The revision bump also
   fixes a latent Open issue: the algorithm controls are keyed on the revision, which
   Open does not bump today, so their `@State` can show the previous pattern's settings.
4. **Menu:** `CommandGroup(replacing: .newItem) { Button("New Pattern") { ... } .keyboardShortcut("n") }`,
   disabled per "The command". The action presents the alert and, on New Pattern, calls
   `engine.newPattern(preferences: .shared)`.
5. **Panels:** the master DYNAMICS and analog panels re-hydrate on
   `masterBusLoadGeneration` (fix branch). Track FX, mixer and SoundEditor read
   `PatternView` directly. The plan verifies each open panel (editor on every tab, Mixer,
   LFO Routing) shows the blank values without a reopen.
6. **Unchanged:** `SequencerEngine.clearAll()` / `PatternView.clearAll()` (steps only)
   stay as they are; New does not use them.

## Tests

- **New equals a blank launch** (the core test): engine A gets `applyPreferences` and
  `applyDefaults` (what a launch with "Blank pattern" does). Engine B is the same, then is
  dirtied on every row of the table (steps, generator mode, length, BPM, groove, engine
  and params, gain / pan / spread / drift, mute / solo, name, colour, track FX, master
  FX, master bus with a ceiling, an LFO with bindings, preset name, BYPASS), then runs
  `newPattern`. `GroovyPreset.from` of A and B encode to equal JSON, and both engines'
  `persistedMasterBus()` are equal.
- **Preferences hold:** with non-factory preferences (isolated suite: BPM 97, 32 steps,
  a per-track engine override, gain, ceiling -1.0), New gives those values, and the
  limiter's ceiling is the preference.
- **Kept state:** `masterVolume`, the clipboard and every `Preferences` value are
  unchanged after New.
- **Histories:** after edits, rolls and an undo, New leaves `canUndo` / `canRedo` false,
  roll step-back empty, and each track's pattern revision bumped.
- **Transport and publish:** New while playing leaves `isPlaying` false. With the
  callback simulated (`prepareTransport` + `renderBlock`), the reset is one publish: the
  rendered pattern is the old one or the blank one, never a mix (pattern handoff
  sequence advances by one).
- **No allocations:** `AudioThreadSafetyTests` render a block after New and Play with no
  allocation (LFO key paths stay warm).
- **Engines and LFO slots:** after New, every track's published setup
  (`streaming.lastSetups`) is its default engine's, and no LFO binding is left (assert
  on the real output, per the Gotchas).
- **Menu gating:** a `forwardsToResponderChain`-style pure helper for "New is enabled"
  (modal or sheet or panel key: disabled; text field editing: enabled), tested like
  `PatternCommands.forwardsToResponderChain`.
- The alert itself and the stop are checked by hand in the app.

## Docs to update

- `TODO.md`: tick the item, with the design and plan paths and "as built" notes.
- `README.md` "Controls": a row for New Pattern (Cmd+N), and the Undo row's "cleared when
  a preset opens" becomes "cleared when a preset opens or on New Pattern".
- `docs/UI_GUIDELINES.md` "Keyboard shortcut convention": Cmd+N as a menu command (not a
  toolbar button), and a short convention for destructive confirmations (`NSAlert`, Cancel
  as default, destructive button labelled with the action).
- `docs/testing.md`: the new suite in the coverage map.

## Out of scope

- File menu items for Open / Save / Export (they stay toolbar buttons with their
  shortcuts); a follow-up could move them into the File menu next to New Pattern.
- A dirty-state marker or "Save changes?" prompts; templates; "New from default preset".
- Multiple sessions or windows.

## Decisions on the open questions (user, 2026-10-28)

All four recommendations were approved.

1. **Default preset:** New does not load it, even when Startup is "Default preset". New is
   always the preference-seeded blank; the default preset stays one Open away. A "New from
   Default Preset" item can come later if asked for.
2. **Track names and colours:** reset. A blank launch has none, and keeping them would make
   blank depend on the previous pattern.
3. **Transport:** New stops playback and does not restart it (reasons under Transport).
4. **Save in the confirmation:** no. Without dirty state the app cannot tell when it is
   needed; the text says to save first, and Cmd+S is one key away. Revisit together with
   any future "Edited" marker.

## Results

Implemented 2026-10-28 on `feat/file-new`, stacked on `fix/master-bus-persist` (merge with the stacked-squash recipe in CLAUDE.md). Nobody has run it in the app yet.

Tests: `NewPatternTests` (blank preset, New equals a fresh launch, kept preferences, session flags, transport, single publish, engines and LFOs, Open revisions and histories, `clearFXTails`, enabled-state gating, panel / modal / attached-sheet blocking, alert copy) and `AudioThreadSafetyTests.firstBlockAfterNewNoAlloc`.

Deviations and additions:
- New also resets the LFOs' running state (phase, sample-and-hold, grid cycles), which review found missing.
- Alert: Cancel takes Return and Escape cancels through a scoped key monitor; New Pattern (destructive) has no key.
- The enabled state has its own predicate: blocked by modal sessions and sheets, not by panels, so the track-rename popover keeps Cmd+N enabled.
- `makeKeyAndOrderFront` brings the main window forward for the sheet. A miniaturised main window falls back to the app-modal alert.
- After New the master-bus caches hold the full defaults with no `lim_ceiling` (a launch leaves them empty).
- Open now bumps the pattern revisions (`finishLoad`), fixing stale algorithm controls after a preset load.
- `newPatternBlocksAttachedSheet` needs a window server.

Open: the manual checklist in TODO.md ("Clear everything" / New) for the user to run.
