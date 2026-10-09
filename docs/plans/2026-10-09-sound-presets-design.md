# Sound presets -- design

Date: 2026-10-09
Status: implemented 2026-10-09 (plan: docs/plans/2026-10-09-sound-presets-plan.md)
Source: beta feedback 2026-10-09 (tester A): "Presets van sounds opslaan/terugroepen" -- save and recall sounds, separately from whole patterns.

## Goal

Let a user save the sound of one track and recall it onto any track in one click, without a file dialog. Today the only save format is the whole-pattern `.groovy` file, opened and saved through `NSOpenPanel` / `NSSavePanel`.

Success looks like: shape a snare, "Save Sound...", type a name; later, on any track, pick it from a menu and hear the same sound (synth voice and its FX chain), with the pattern and mix of that track untouched.

## Finding that shapes the design: track FX are not persisted

`TrackFXUIState` (filter, crusher, stutter, delay, reverb -- `Sources/GroovyBox/Sequencer/TrackFXUIState.swift`) lives only in memory in `PatternView.trackFXUIState`. It is not `Codable`, and neither `GroovyPreset` nor `last-session.groovy` contains it. Opening a pattern preset or relaunching the app resets every track's FX to defaults, while LFO bindings (which are persisted) survive -- so a restored LFO can target a filter that is now off.

A sound preset must carry FX, so this has to be fixed first. It is fixed for pattern presets in the same piece of work (Part 1), as its own commit.

Additionally, track FX only reach the audio engine through `FXPanel`'s `.onChange(of: patternView.trackFX(track))`, which exists only for the track the panel currently shows. Any code path that changes FX for a track not on screen (preset load, sound load, session restore) needs an explicit push.

## Decisions (made in brainstorming)

| Question | Decision |
|---|---|
| What a sound preset contains | Engine + synth params + the track's FX chain. Not gain, pan, pan spread, timbre drift, pattern, notes, rhythm mode, colour or display name. |
| Where sounds live / how they are found | A built-in library folder plus an in-app menu. "Save Sound..." asks only for a name. "Show in Finder" covers rename / delete / sharing. |
| Cross-track loading | Any sound loads onto any track and switches that track to the sound's engine. The menu groups sounds by engine. |
| Approach | A dedicated `SoundPreset` format (not a stripped-down `TrackPreset`, not UserDefaults). |

## Part 1 -- Persist track FX in pattern presets

### `TrackFXUIState: Codable`

- Conform `TrackFXUIState` to `Codable`.
- Decoding is forgiving per field: start from a default `TrackFXUIState()` and overwrite each field with `decodeIfPresent`. A file missing any field (older file, or a field added later) decodes with that field's default instead of failing. Unknown keys are ignored.
- Encoding writes every field.
- Defaults are unchanged (they must keep matching FXPanel's historical defaults, per the type's doc comment).

### `TrackPreset.fx`

- Add `var fx: TrackFXUIState?` to `TrackPreset`, decoded with `decodeIfPresent` (older `.groovy` files load with `nil` -> default FX, i.e. today's behaviour).
- `GroovyPreset.from(patternView:engine:)` writes `patternView.trackFX(track.name)` for every track.
- `PatternView.loadPreset(_:)` writes `trackFXUIState[name] = trackPreset.fx ?? TrackFXUIState()` for every track. Resetting to defaults when `fx` is nil is deliberate: loading a preset should not leave the previous pattern's FX behind.

### Pushing FX to the audio engine after a load

- New `SequencerEngine.applyAllTrackFX()` that, for every track index, pushes the three groups FXPanel pushes today, from `patternView.trackFX(name)`:
  - filter / crusher / stutter via `setTrackFX(index:state:)` with `toFXState()`;
  - delay via the same call FXPanel's `pushDelayState()` routes to (`delayType` + `delayParams(bpm:)`);
  - reverb via the same call `pushReverbState()` routes to (`reverbType` + `reverbParams`).
- Reuse the existing engine entry points that FXPanel's `onFXChanged` / `onDelayChanged` / `onReverbChanged` closures call; do not duplicate the conversion logic.
- Call it after every preset load: user "Open" in `ContentView.openPreset()`, and both `.lastPattern` and `.defaultPreset` branches of `SessionPersistence.restoreOrSeed`. Ordering: after `setBPM` so BPM-synced delays get the loaded tempo.
- FXPanel keeps its `onChange` observers for live edits; double-pushing an identical state is idempotent.

### Out of scope for Part 1

Master-bus state (master filter/crush/stutter in the MASTER view, dynamics, analog stages) is also not in `GroovyPreset`. It is a separate gap; record it in TODO.md, do not fix here.

## Part 2 -- Sound presets

### `SoundPreset` (new, `Sources/GroovyBox/Models/SoundPreset.swift`)

```swift
struct SoundPreset: Codable, Equatable {
    var version: Int = 1
    var name: String
    var engineName: String
    var synthParams: [String: Double]
    var fx: TrackFXUIState
}
```

- File format: JSON, extension `.groovysound`, same encoder settings as `GroovyPreset.encode()` (`.prettyPrinted, .sortedKeys`).
- `name` is stored in the file and is what the menu shows; the file name is derived from it but is not the source of truth for display.
- `version` is written for future migrations; v1 readers accept any file whose required keys decode.
- Construction helper: `SoundPreset.from(patternView:track:name:)` reads the track's engine name, `patternView.params[track]` and `patternView.trackFX(track)`.

### `SoundLibrary` (new, `Sources/GroovyBox/Models/SoundLibrary.swift`)

- Directory: `~/Library/Application Support/GroovyBox/Sounds/` -- resolved via `SessionPersistence.defaultDirectory()` + `Sounds`, created on demand. (Inside the sandbox container; the `GroovyBox` folder name is intentional -- see CLAUDE.md naming.)
- All functions take the directory as a parameter with a production default, so tests use a temp directory (same pattern as `SessionPersistence.save(..., to:)`).
- API:
  - `list(in:) -> [SoundPreset]` -- reads every `*.groovysound`, skips files that fail to decode (log via `os.Logger`, category `SoundLibrary`), sorted by name, case-insensitive.
  - `exists(named:in:) -> Bool`
  - `save(_:in:) throws` -- atomic write, overwrites if present (the UI asks first).
  - `directoryURL(in:)` for "Show in Finder".
- File name sanitising: replace `/` and `:` with `-`, trim whitespace, cap length at 100 characters, fall back to "Untitled" if empty. Two names that sanitise to the same file name count as the same preset (overwrite prompt).

### Applying a sound to a track

New `SequencerEngine.applySound(_:to track: String)` -- on the engine, because it needs both `PatternView` state and the sample cache / FX push side effects (same split as `SequencerEngine.setEngine(track:engine:)`, which calls `patternView.setEngine` and then invalidates the sample cache):

1. Resolve `engineName` against `SynthEngines.all`. If unknown, do nothing (the menu never offers it; see below).
2. Switch the track's engine via `patternView.setEngine(track:engine:)` (same bookkeeping as the engine picker).
3. Replace the track's params with `engine.defaultParams` merged with `synthParams` (preset wins; keys the current engine no longer has are dropped; keys the preset lacks fall back to defaults).
4. Replace the track's FX with `fx`, then push that track's FX to the audio engine (single-track variant of `applyAllTrackFX`).
5. Re-render that track's samples once, after params are set: `sampleCache?.invalidate(track:userParams:resetDrift: true)` as in `SequencerEngine.setEngine`.
6. Leave untouched: steps, velocities, notes, rhythm mode, gain, pan, pan spread, timbre drift, mute/solo, display name, colour, LFO bindings.

### UI (`SoundEditor` header)

- A "Sound" menu (`Menu`, bordered, `.mono` fonts, theme tokens per `docs/UI_GUIDELINES.md`) next to the engine picker.
- Contents:
  - "Save Sound..." -- a small sheet/alert with one text field, prefilled with the engine's display name. If `exists(named:)`, confirm "Replace existing sound '<name>'?" before saving.
  - A divider, then saved sounds grouped into submenus by engine, using the same engine display names and order as the engine picker. Engines with no saved sounds are omitted. If the library is empty, a disabled "No saved sounds" item.
  - Sounds whose engine is not in `SynthEngines.all` appear disabled (in an "Unavailable" submenu) rather than hidden, so users understand why a file in the folder is not loadable.
  - A divider, then "Show in Finder" (`NSWorkspace.shared.activateFileViewerSelecting` / open the directory).
- The list is read when the menu opens (no file-system watching). Cheap: the folder holds small JSON files.
- Errors (write failure) surface as an alert, not just a log line.

### Out of scope

- Factory sounds bundled with the app.
- The pattern preset browser (TODO.md v0.9 "Preset browser") -- it can reuse `SoundLibrary`'s shape later.
- Rename / delete inside the app (Finder covers it).
- Import / export commands.
- Mix settings, LFO bindings, P-locks in sound presets.

## Testing

Swift Testing, under `Tests/GroovyBoxTests/`.

- `TrackFXUIState`: encode/decode round-trip with non-default values; decoding `{}` yields defaults; decoding with one field present overrides only that field; unknown keys are ignored.
- `TrackPreset`: round-trip including `fx`; a pre-change preset JSON (no `fx`) decodes with `fx == nil`.
- `GroovyPreset.from` + `PatternView.loadPreset`: non-default FX on two tracks survive a save/load cycle; loading a preset without FX resets FX to defaults.
- `SessionPersistence`: restore via `.lastPattern` brings back FX (temp directory).
- `SoundPreset`: round-trip; `from(patternView:track:name:)` captures engine, params and FX.
- `SoundLibrary` (temp directory): save then list; overwrite replaces; a corrupt file is skipped and the rest still list; name sanitising (slashes, colons, empty).
- `applySound`: switches engine, sets params (merge rules above) and FX; leaves steps, notes, gain, pan, mute/solo and LFO bindings unchanged; an unknown engine leaves the track untouched.
- Manual (`swift run`): save a sound, load it on a different track, hear it; open a pattern preset and relaunch, FX are back; BPM-synced delay follows the loaded tempo.

## Commit plan

1. `fix: persist track FX in presets and last session` (Part 1).
2. `feat: save and recall per-track sound presets` (Part 2).
3. Docs: README (feature list), TODO.md (tick the tester-A item, add the master-bus persistence gap), `docs/UI_GUIDELINES.md` if the Sound menu sets a new convention.
