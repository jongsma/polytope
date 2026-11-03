# Preset Browser -- Design

Status: **approved by the user** (2026-11-03; builder check done, its questions settled as Claude's calls below).

## Why

Whole patterns are saved and opened only through file dialogs (`.groovy`), and the app ships no factory patterns. Testers have no quick way to start from something or to keep their own patterns at hand. The user wants a presets menu in the toolbar with factory and user presets stored inside the app; the existing Save / Open stay for exporting and sharing a preset as a file. Sound presets (`.groovysound`, the SOUND pulldown, `docs/plans/2026-10-09-sound-presets-design.md`) already work this way for a single track and are the model to follow.

Replaces the `TODO.md` backlog line "Preset browser -- menu with factory presets and user presets folder, quick-load without file dialog".

## Goals

1. **PRESETS pulldown in the main toolbar** with two sections: **Factory** and **User**. Choosing an entry loads that whole pattern (everything a `.groovy` file holds) at once, with no file dialog.
2. **Init.** The first factory entry is **Init**: it gives the same clean slate as File > New Pattern.
3. **Factory placeholders.** About eight read-only starter patterns made with the app's own generators and default kits, clearly labelled, for example "Four on the floor", "Euclid groove", "Polymeter 7 against 16", "Breakbeat", "Velocity accents", "Phase shift", "Aksak 7/8", "Drunk shuffle". The user curates and replaces them later by exporting a pattern and pasting it over a placeholder (see the rulings).
4. **Save as Preset...** (in the pulldown and the File menu) asks for a **Name** and an optional **Artist**, then stores the current pattern inside the app (Application Support, next to the existing Sounds folder). It then appears under User.
5. **Artist name.** A preset can carry an artist name. The pulldown shows the artist after the name (secondary style). An exported `.groovy` file carries the artist too, so it survives sharing; opening a shared file and then "Save as Preset..." keeps it.
6. **Manage user presets.** In the pulldown: Rename and Delete for user presets (Delete asks for confirmation), and Show in Finder. Factory presets cannot be changed.
7. **Unsaved changes.** Loading a preset over a pattern that has changed since it was loaded or saved asks first (as New Pattern does).
8. **Save / Open stay** for exporting a preset as a `.groovy` file to share, and for opening one received.

## Non-goals

- Tags, search, favourites, ratings or a separate browser window.
- Syncing presets between machines or an online library.
- Changing the sound presets (SOUND pulldown).
- Curating the factory content (the user does that later).

## Anti-goals

- The toolbar must not get cluttered: one pulldown, in the style of the existing toolbar pulldowns.
- Loading a preset must behave exactly like opening the same `.groovy` file today.

## Decisions by the user

- A menu in the toolbar with Factory and User sections; presets stored inside the app; Save / Open stay for sharing files.
- Factory content: placeholders now, curated by the user later.
- An Init entry that equals clearing the whole pattern.
- An optional artist name saved with presets, useful when sharing.

## Claude's calls (for the user to check)

- **Artist field memory:** the last artist typed is filled in next time.
- **Storage:** user presets are `.groovy` files in `Application Support/GroovyBox/Presets/` (the bundle id and folder name stay GroovyBox, per CLAUDE.md); factory presets ship compiled into the app (see below).
- **Format:** `GroovyPreset` gains an optional `artist` field; older files decode without it.
- **Pulldown label:** shows the loaded preset's name (or "PRESETS" when none), like the window title already shows the loaded preset.
- **Name clashes:** saving with an existing user preset name asks to replace it.
- **Sorting:** factory presets in a fixed order (Init first); user presets alphabetically.
- **Placeholders** are named honestly as starters (for example "Starter: Four on the floor") until the user replaces them.

## Builder-check rulings (Claude's calls)

- **"Changed" (goal 7):** no edit tracking. When a preset is loaded, opened or saved, the app keeps that state as a baseline (`GroovyPreset.from(...)`); before loading another preset or Init it compares the current state with the baseline. Everything a `.groovy` file holds counts (steps, knobs, FX, mixer, LFOs, master bus); undoing back to the loaded state counts as unchanged. Open uses the same check.
- **Factory storage:** each factory preset is the JSON of a `.groovy` file kept as a raw string in its own Swift file under `Sources/GroovyBox/Presets/Factory/` (compiled in, like the manual's pages; no bundle resources in either build). Curating one means exporting it with Save and pasting the file's contents over the placeholder's string; a short note in the folder explains this.
- **Names:** the name inside the file wins; the file name is derived from it (sanitised, as `SoundLibrary` does). Rename rewrites both. A user file without a name shows its file name. Saving a name that maps to an existing file asks to replace it.
- **Label:** the pulldown shows the same name as the window title (`presetName`), truncated to a fixed width so the toolbar never grows; "PRESETS" when nothing is loaded. No changed-marker.
- **Playback:** loading a preset keeps playing (as Open does today), so presets can be auditioned in time; Init behaves exactly like New Pattern (it stops playback), but asks only when there are changes.
- **Artist:** a field on `GroovyPreset` only. Ordinary Save keeps the loaded artist and asks nothing new; the artist is not in the window title.
- **Placement and shortcut:** the pulldown sits in the left toolbar group after Open and Save. "Save as Preset..." is in the pulldown and the File menu with Option-Cmd-S, blocked while a sheet or text field is active (like New Pattern).

## Left to the builder

- Where the pulldown sits in the toolbar and its exact look (`docs/UI_GUIDELINES.md`).
- How factory presets are stored in the build and listed.
- The rename and save-name sheet details.

## Done when

1. Tests show: Init loads a state equal to File > New Pattern; every factory preset loads and is audible (a render check); a saved user preset with an artist round-trips name, artist and pattern exactly, appears under User, can be renamed and deleted; loading a preset gives the same state as opening the same `.groovy` file; a `.groovy` file without an artist still opens.
2. The manual's Presets chapter describes the pulldown, Save as Preset, the artist field and sharing (manual completeness tests stay green).

The look of the pulldown and the factory starters are judged by hand in the batch test (`Check: hand`).
