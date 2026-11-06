# Preset Browser Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (chosen; do not ask). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A PRESETS pulldown in the main toolbar that loads factory and user pattern presets without a file dialog, with Save as Preset (name + optional artist), rename, delete and an unsaved-changes check.

**Architecture:** User presets are ordinary `.groovy` files in `Application Support/GroovyBox/Presets/`, managed by a `PresetLibrary` enum modelled on `SoundLibrary`. Factory presets are `.groovy` JSON compiled in as raw Swift strings. Every load goes through the existing Open path (`SequencerEngine.openLoaded`) or the New Pattern path (`newPattern(preferences:)`) for Init; "changed" is a byte comparison of the current state against a baseline taken at every load and save.

**Tech Stack:** Swift 6, SwiftUI (`Menu`, `.sheet`), AppKit `NSAlert`, Swift Testing.

**Spec:** `docs/plans/2026-11-03-preset-browser-design.md` (binding, including "Builder-check rulings"). Executors read both.

## Global Constraints

- Work only in `/Users/grandcru/git/groovy-box-wt/item-presets` (branch `item/preset-browser`). Never touch `/Users/grandcru/git/groovy-box`.
- User-facing strings say "Polytope"; folder, bundle id and `.groovy` extension keep the GroovyBox names. Storage: `Application Support/GroovyBox/Presets/`.
- No emojis anywhere. Fonts via `.mono(...)`. Every control has a `.tooltip` and an `accessibilityLabel`.
- Commit prefix `feat:` (docs commit `docs:`), first line < 70 chars, ending with the session's attribution lines.
- New source files: run `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same commit.
- Any new multi-setter path runs inside `PatternView.batch`. Nothing here touches the render callback.
- Grid key handlers already return `.ignored` while a text field is first responder (`KeyboardNavigation.gridHandlesKeys`); the name / artist sheet must not rely on anything else.
- Uncluttered toolbar: exactly one new toolbar item. No tags, search, favourites or browser window (spec non-goals).
- Do not commit this plan file.

## Rulings

- Ruling: the baseline is `GroovyPreset.from(patternView:engine:)` encoded with `name` and `artist` set to nil (`encode()` is `.sortedKeys`, so bytes compare) — exact, no edit tracking, and Save renaming the pattern must not count as a change — cost if wrong: a false "changed" prompt if some lazy state (FX hydration) alters the encoding; Task 2 tests pin the known cases.
- Ruling: `markPresetBaseline()` is called at the end of `SequencerEngine.finishLoad()` (Open, New Pattern, Init, factory and user loads all pass there) and after a successful `PresetFileIO.save` / Save as Preset — one hook covers every load path — cost if wrong: none found; a new load path that skips `finishLoad` would ask needlessly.
- Ruling: at launch, Blank pattern and Default preset (and every fallback to seeded defaults) set the baseline; a restored Last pattern session does not, so the first load after relaunch asks once — the session may hold work that was never saved — cost if wrong: one extra prompt per launch.
- Ruling: Open (Cmd+O) uses the same check: after a file is chosen and the state has changed, it asks before replacing — spec ruling "Open uses the same check" — cost if wrong: one dialog to remove.
- Ruling: `openLoaded` wraps `applyLoaded` in `patternView.batch` — loading now keeps playing, and the callback must never play a half-loaded pattern (CLAUDE.md batch invariant); Open and preset loads stay identical — cost if wrong: none to state; publish count only.
- Ruling: Init is not a JSON string; it calls `engine.newPattern(preferences: .shared)` — it must equal File > New Pattern, which follows the user's Preferences — cost if wrong: none.
- Ruling: factory JSON is generated once by a throwaway env-gated test that is not committed, then pasted — the user curates by exporting from the app, so the generator has no later use — cost if wrong: rewriting a 40-line generator.
- Ruling: the curation note is a comment block at the top of `Presets/Factory/FactoryPresets.swift`, not a `.md` in `Sources/` — a non-Swift file there is an unhandled SwiftPM resource warning and an Xcode resource — cost if wrong: slightly less visible note.
- Ruling: the alert, Escape monitor and sheet-or-modal presentation are extracted from `FileCommands.confirmAndRun` into `DiscardConfirmation.present(_:onConfirm:)`, and `NewPatternAlert` gains a load variant — one destructive-confirmation pattern (UI_GUIDELINES "Destructive confirmations") — cost if wrong: none.
- Ruling: Save as Preset's shortcut lives only on the File menu item (Option-Cmd-S), disabled while `ForwardingWatch.newPatternBlocked || ForwardingWatch.isForwarding` (sheet, modal, panel or text field); the pulldown item shows no key equivalent — avoids two items owning one shortcut — cost if wrong: the pulldown item lacks the shortcut hint.
- Ruling: File menu and pulldown reach the sheet through `PresetBrowser.shared.saveRequested` (an `@Observable @MainActor` singleton, like `ExportController.shared`), presented as a `.sheet` on `ContentView` — commands cannot hold view state — cost if wrong: none.
- Ruling: Rename and Delete are two submenus ("Rename", "Delete") listing user presets, shown only when there are user presets — one click loads, management is one level down, no per-preset submenus — cost if wrong: a slightly longer menu.
- Ruling: Delete removes the file (`removeItem`) after the confirmation — spec asks for confirmation, not Trash — cost if wrong: no undo of a delete.
- Ruling: rename does not change the open pattern's name even if it came from that preset — no tracking of which file was loaded — cost if wrong: the label shows the old name until the next load or save.
- Ruling: the name sheet prefills Name with `presetName ?? ""` and Artist with `presetArtist ?? Preferences.lastPresetArtist` — keeps a shared file's artist (goal 5) and remembers the last typed one (Claude's call) — cost if wrong: one field to clear.
- Ruling: artist and name are trimmed; an empty artist saves as nil; an empty name disables Save — cost if wrong: none.
- Ruling: user-entry text is `Text(name) + Text("  " + artist).foregroundColor(.secondary)`; menus may drop the colour, judged by hand — cost if wrong: artist in primary colour.
- Ruling: the pulldown is a native toolbar `Menu` in the `.navigation` group after Save, before Export, `Label { Text(label) } icon: { Image(systemName: "square.stack.3d.up") }` with `.labelStyle(.titleAndIcon)` and the text `.lineLimit(1).truncationMode(.tail).frame(width: 140, alignment: .leading)` — matches the groove menu, fixed width so the toolbar never grows — cost if wrong: a width tweak.
- Ruling (plan review 1): hand-check the toolbar at the minimum window width (1080 pt) with a long preset name; if it overflows, fall back to the icon plus a 110 pt label, or the icon alone when narrow. Why: the toolbar must not get cluttered. Cost if wrong: a later width tweak.
- Ruling (plan review 2): the Delete alert is built by a testable `PresetBrowser.confirmDelete(_ entry: UserPreset) -> NSAlert`, and the Rename / Delete actions (`beginRename(_:)`, `delete(_:)`) live on `PresetBrowser`, not in the view. Why: the copy and wiring get tested. Cost if wrong: none.
- Ruling (plan review 3): a test pins the manual: the Presets page mentions "PRESETS", "Save as Preset", "Artist" and "Option-Cmd-S", and the shortcuts page has the Option-Cmd-S row. Why: Done-when 2. Cost if wrong: none.
- Ruling (plan review 4): knob and FX edits are not in the undo history (manual, "Undo and redo"), so `editThenUndoIsUnchanged` undoes a step edit only; the knob and FX case is covered by `knobAndLFOChangesCount` instead. Why: undo cannot restore them. Cost if wrong: if they become undoable later, extend the test.
- Ruling (plan review 5): a restored Last pattern session always asks before the first load (the alert says "Save first to keep this pattern" when unnamed). `restoreOrSeed` marks the baseline explicitly on the `.blankPattern` early return. Why: a session can hold work that was never saved. Cost if wrong: one extra prompt per launch.
- Ruling (plan review 6): the hand check also covers Option-Cmd-S, typed in the name field and with the sheet open: it does nothing extra (no second sheet, no save). Why: the command is disabled while a sheet or text field is active. Cost if wrong: a duplicate sheet.
- Ruling (plan review 7): the `FactoryPresets.swift` note says how the placeholders were made: the default kit from a fresh New Pattern plus manual steps and the Euclidean, Phase, Aksak and Drunk generators (track lengths for the polymeter). Why: the user knows what to replace. Cost if wrong: none.
- Ruling: `SoundLibrary`'s sanitising moves to `static func sanitisedBaseName(_:) -> String` (internal) and both libraries use it — DRY — cost if wrong: none.

## Review Focus

- Renaming a preset to the same name in a different case ("night" -> "Night") on the case-insensitive disk must keep the file, not delete it after writing (Task 3 test `caseOnlyRename`).
- A corrupt or foreign `.groovy` file in the Presets folder is skipped; the menu still lists the rest (Task 3 test `listSkipsUnreadable`).
- Merely looking at things (opening the editor so `trackFX` hydrates every track, opening the master FX) does not count as a change (Task 2 test `hydrationIsNotAChange`).
- Names with `/`, `:` or only spaces: the file name is sanitised, the name inside the file keeps the user's text, an all-space name cannot be saved (Task 3 test `nameInFileWinsOverFileName`, Task 5 `PresetNameSheetText.canSave`).
- Return or Space typed in the name / artist field must not toggle a step or playback (CLAUDE.md gotcha); the fields live in a sheet window and Save is the default action (Task 5 hand check, listed in its step).

---

### Task 1: Artist field on GroovyPreset

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (struct fields, `from(patternView:lfos:masterBus:)`)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (`presetArtist` next to `presetName` ~line 93; `loadPreset` ~line 1166)
- Test: `Tests/GroovyBoxTests/PresetArtistTests.swift`

**Interfaces:**
- Produces: `GroovyPreset.artist: String?` (default nil, synthesized Codable, so absent decodes as nil); `PatternView.presetArtist: String?` set by `loadPreset` from `preset.artist`, written by `from(...)`. Not in `windowTitle`.

- [ ] **Step 1: Write the failing tests** (`@Suite("Preset artist") @MainActor`)
  - `oldFileDecodesWithoutArtist`: encode a `GroovyPreset.blank(preferences: Preferences.makeForTesting(suiteName: "PresetArtist.old"))`, strip the `"artist"` key from the JSON object (JSONSerialization), decode: `#expect(p.artist == nil)` and `PresetFileIO.open` of that file into a `SequencerEngine()` returns nil.
  - `artistRoundTrips`: engine, `patternView.presetArtist = "KJ"`, `GroovyPreset.from(patternView:engine:)` -> encode -> decode -> `artist == "KJ"`; `openLoaded` into a second engine gives `patternView.presetArtist == "KJ"`.
  - `saveKeepsLoadedArtist`: load a preset with artist "KJ", `PresetFileIO.save(engine:to:)` to a temp URL, decode the file: `artist == "KJ"`.
  - `newPatternClearsArtist`: set `presetArtist = "KJ"`, `newPattern(preferences:)` -> nil.
  - `windowTitleIgnoresArtist`: `presetName = "Groove"`, `presetArtist = "KJ"` -> `windowTitle == "Groove"`.
- [ ] **Step 2:** `swift test --filter PresetArtistTests` -> FAIL (no member `artist`).
- [ ] **Step 3:** add `var artist: String? = nil` to `GroovyPreset` (doc comment: nil in files before 2026-11-04), `var presetArtist: String?` to `PatternView`, wire `from` and `loadPreset`.
- [ ] **Step 4:** `swift test --filter PresetArtistTests` -> PASS; `swift test` -> all green.
- [ ] **Step 5:** commit `feat: optional artist on pattern presets`.

### Task 2: Baseline "changed" check

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`openLoaded` ~563, `finishLoad` ~575)
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (`PresetFileIO.save`)
- Modify: `Sources/GroovyBox/Models/SessionPersistence.swift` (`restoreOrSeed`)
- Test: `Tests/GroovyBoxTests/PresetBaselineTests.swift`

**Interfaces:**
- Consumes: Task 1 `artist`.
- Produces on `SequencerEngine` (`@MainActor`):
  - `@ObservationIgnored private(set) var presetBaseline: Data?`
  - `func presetComparisonData() -> Data?` (from + name/artist nil + `encode()`, nil on encode failure)
  - `func markPresetBaseline()`
  - `var hasUnsavedChanges: Bool` (true when baseline is nil or differs)

- [ ] **Step 1: Write the failing tests** (`@Suite("Preset baseline") @MainActor`, fresh `SequencerEngine()` and `Preferences.makeForTesting(suiteName:)` per test)
  - `noBaselineIsChanged`: fresh engine -> `hasUnsavedChanges`.
  - `openIsUnchanged`: `openLoaded(.blank(...), fallbackName: "A", limiterCeiling: nil)` -> `!hasUnsavedChanges`.
  - `editThenUndoIsUnchanged`: after open, `patternView.toggleCell(track: "kick", step: 0)` -> changed; `engine.undo()` -> unchanged.
  - `knobAndLFOChangesCount`: after open, `updateSynthParams(track: "kick", params: [... one value moved])` -> changed; reset by reopening; `lfos[0].enabled = true` -> changed; `setDynamicsParams(["comp_ratio": 8])` -> changed.
  - `saveSetsBaseline`: edit, `PresetFileIO.save` to temp URL -> unchanged, and the name changed by save does not count.
  - `newPatternSetsBaseline`: edit, `newPattern(preferences:)` -> unchanged.
  - `hydrationIsNotAChange`: after open, call `patternView.trackFX(t)` for every `Const.tracks` and `PatternView.masterFXKey` -> unchanged.
  - `blankLaunchSetsBaseline`: `restoreOrSeed(into:preferences:)` with `startupMode = .blankPattern` -> `!hasUnsavedChanges`. (`restoreOrSeed` has no directory seam, so the Last pattern branch, which must not mark, is checked in review, not by a test; do not add a seam.)
- [ ] **Step 2:** `swift test --filter PresetBaselineTests` -> FAIL.
- [ ] **Step 3:** implement the four members; call `markPresetBaseline()` last in `finishLoad()` (after `newPattern`'s LFO running-state reset is irrelevant, as it is not persisted) and after the successful write in `PresetFileIO.save`; in `restoreOrSeed` mark explicitly on the `.blankPattern` early return (plan review 5), `.defaultPreset` success and every fallback, not on `.lastPattern` success. Wrap `SessionPersistence.applyLoaded` in `openLoaded` inside `patternView.batch { }`.
- [ ] **Step 4:** filter -> PASS; `swift test` (incl. `AudioThreadSafetyTests`, `NewPatternTests`, `MasterBusPersistenceTests`) -> green.
- [ ] **Step 5:** commit `feat: baseline check for unsaved pattern changes`.

### Task 3: PresetLibrary and Save as Preset

**Files:**
- Create: `Sources/GroovyBox/Presets/PresetLibrary.swift`
- Modify: `Sources/GroovyBox/Models/SoundLibrary.swift` (extract `sanitisedBaseName`)
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (`PresetFileIO.saveAsPreset`)
- Modify: `Sources/GroovyBox/Models/Preferences.swift` (`lastPresetArtist`)
- Modify: `project.yml` only if needed; run `xcodegen generate`
- Test: `Tests/GroovyBoxTests/PresetLibraryTests.swift`

**Interfaces:**
- Consumes: Tasks 1, 2.
- Produces:
  - `struct UserPreset: Equatable, Sendable { let url: URL; let name: String; let artist: String? }` — `name` is the trimmed name in the file, else `GroovyPreset.displayName(for: url)`.
  - `enum PresetLibrary` (all take `dir` for tests): `static func defaultDirectory() throws -> URL` (`SessionPersistence.defaultDirectory()/Presets`, created); `static func fileName(for name: String) -> String` (`SoundLibrary.sanitisedBaseName(name) + ".groovy"`); `static func list(in dir: URL) -> [UserPreset]` (sorted `localizedCaseInsensitiveCompare`, unreadable files logged and skipped); `static func existingFile(named name: String, in dir: URL) -> URL?`; `static func save(_ preset: GroovyPreset, in dir: URL) throws -> URL` (precondition: `preset.name` non-empty; atomic write); `static func rename(_ entry: UserPreset, to newName: String, in dir: URL) throws -> URL` (rewrites `name` inside, writes the new file, removes the old one only when the old and new URLs differ after `standardizedFileURL` and case-insensitive path comparison); `static func delete(_ entry: UserPreset) throws`.
  - `PresetFileIO.saveAsPreset(engine: SequencerEngine, name: String, artist: String?, in dir: URL) -> ExportFailure?` — builds `from`, sets trimmed name and artist (empty -> nil), saves, then sets `presetName`, `presetArtist` and the baseline; on failure changes nothing.
  - `Preferences.lastPresetArtist: String` (UserDefaults key `prefix + "lastPresetArtist"`, default "").

- [ ] **Step 1: Write the failing tests** (temp dir per test; `@MainActor` where an engine is used)
  - `fileNameSanitises`: `"a/b:c "` -> `"a-b-c.groovy"`; `"   "` -> `"Untitled.groovy"`; `SoundLibrary.fileName(for:)` output unchanged for the same inputs (`.groovysound`).
  - `saveAsPresetRoundTrips`: engine with kick steps 0, 4 on, bpm 133; `saveAsPreset(name: "Night Drive", artist: " KJ ", in: dir)` == nil; `list` == one entry, name "Night Drive", artist "KJ"; `PresetFileIO.open(url:)` into a fresh engine -> `presetComparisonData()` equal to the first engine's, `presetName == "Night Drive"`, `presetArtist == "KJ"`; first engine `!hasUnsavedChanges`.
  - `emptyArtistIsNil`: artist `"  "` -> file's `artist == nil`.
  - `listSortsAndSkipsUnreadable` (Review Focus): files "b", "A", plus `junk.groovy` with `{}` and a `.txt` -> names `["A", "b"]`.
  - `nameInFileWinsOverFileName` (Review Focus): save "a/b", list name is "a/b", file is "a-b.groovy"; a file without a name key named "Loose.groovy" lists as "Loose".
  - `existingFileFindsClash`: after saving "Kick", `existingFile(named: "Kick")` non-nil, `"Snare"` nil.
  - `renameRewritesNameAndFile`: rename "Night Drive" -> "Day Drive": old URL gone, new file decodes `name == "Day Drive"`, artist kept, list has one entry.
  - `caseOnlyRename` (Review Focus): rename "night" -> "Night": exactly one file remains and decodes `name == "Night"`.
  - `deleteRemoves`: delete -> list empty, file gone.
  - `saveFailureLeavesSession`: dir is a path to an existing regular file -> failure non-nil, `presetName` unchanged.
- [ ] **Step 2:** `swift test --filter PresetLibraryTests` -> FAIL.
- [ ] **Step 3:** implement; `xcodegen generate`.
- [ ] **Step 4:** filter -> PASS; `swift test --filter SoundLibraryTests` -> PASS; `swift build` -> OK.
- [ ] **Step 5:** commit `feat: user preset library and Save as Preset` (incl. `GroovyBox.xcodeproj`).

### Task 4: Factory presets and the loader

**Files:**
- Create: `Sources/GroovyBox/Presets/Factory/FactoryPresets.swift` (curation note, `FactoryPreset`, `FactoryPresets.all`)
- Create: one file per starter, `Sources/GroovyBox/Presets/Factory/Starter<Name>.swift` (8 files)
- Create: `Sources/GroovyBox/Presets/PresetLoader.swift`
- Temporary, not committed: `Tests/GroovyBoxTests/FactoryPresetDump.swift`
- Test: `Tests/GroovyBoxTests/FactoryPresetTests.swift`

**Interfaces:**
- Consumes: Tasks 1-3.
- Produces:
  - `struct FactoryPreset: Identifiable, Sendable { let id: String; let json: String }` with `func decoded() throws -> GroovyPreset` and `var displayName: String` (trimmed `name` in the JSON, else `id`).
  - `enum FactoryPresets { static let all: [FactoryPreset] }` in this fixed order: four-on-the-floor, euclid-groove, polymeter-7-16, breakbeat, velocity-accents, phase-shift, aksak-7-8, drunk-shuffle.
  - `enum PresetSource: Equatable { case initPattern; case factory(String /* id */); case user(URL) }`
  - `@MainActor enum PresetLoader { static func load(_ source: PresetSource, into engine: SequencerEngine, preferences: Preferences) -> ExportFailure?; static func title(of source: PresetSource) -> String }` — `.initPattern` -> `engine.newPattern(preferences:)`; `.factory` -> `decoded()` then `engine.openLoaded(_, fallbackName: displayName, limiterCeiling: preferences.safetyClipCeiling)`; `.user(url)` -> `PresetFileIO.open(url:into:limiterCeiling:)`. No confirmation here (Task 5 owns it). `title` gives "Init", the factory display name, or the user preset's name.

- [ ] **Step 1: Generate the JSON (throwaway).** In `FactoryPresetDump.swift`, a test that returns early unless `GROOVY_DUMP_FACTORY=1`; for each starter: `SequencerEngine()`, `newPattern(preferences: .makeForTesting(suiteName: "Dump.<id>"))` (fresh defaults, default kit), apply the edits below with the public `PatternView` setters inside `patternView.batch`, set `presetName`, then write `GroovyPreset.from(patternView:engine:).encode()` to `/tmp/polytope-factory/<id>.groovy`. Run `GROOVY_DUMP_FACTORY=1 swift test --filter FactoryPresetDump`.
  | id | name | content (16-step master unless said) |
  |---|---|---|
  | four-on-the-floor | Starter: Four on the floor | 120 BPM Straight; kick 0,4,8,12; clap 4,12; hihat 2,6,10,14; openhat 14 |
  | euclid-groove | Starter: Euclid groove | 112 BPM; kick E(3,8), snare E(2,8) offset 2, hihat E(5,8), bass E(3,16) |
  | polymeter-7-16 | Starter: Polymeter 7 against 16 | 118 BPM; kick E(4,16); hihat length 7 E(3,7); bass length 7 E(2,7); clap 4,12 |
  | breakbeat | Starter: Breakbeat | 96 BPM Swing 55%; kick 0,10; snare 4,12; hihat all eighths; openhat 7 |
  | velocity-accents | Starter: Velocity accents | 124 BPM; hihat all 16 steps, velocity 127 on 0,4,8,12, 90 on even, 55 on odd; kick 0,8 |
  | phase-shift | Starter: Phase shift | 110 BPM; hihat Phase from 3-3-2 source, offset 1; kick 0,8; clap 4,12 |
  | aksak-7-8 | Starter: Aksak 7/8 | 132 BPM, master 7; kick Aksak [2,2,3]; snare 4; hihat all 7 |
  | drunk-shuffle | Starter: Drunk shuffle | 100 BPM Shuffle; hihat Drunk density 0.5; kick 0,6,10; snare 4,12 |
  Velocity scale and step/rhythm setter signatures as in `PatternView` (`setStep`, `setVelocity(track:step:velocity:)`, `setRhythmMode`, `setLength(_:for:)`, `setPatternOffset`, `setGroove`, `engine.setBPM`). Every starter must have at least two sounding tracks.
- [ ] **Step 2: Paste.** Each file holds `extension FactoryPreset { static let <camelId> = FactoryPreset(id: "<id>", json: #""" ... """#) }` with the dumped file verbatim. `FactoryPresets.swift` opens with the curation note: "Each factory preset is the text of a .groovy file. To replace one, save the pattern with Save (Cmd+S), open the file in a text editor and paste its whole contents between the #\"\"\" markers; the name inside the file is the name in the menu. Init is not a file: it is File > New Pattern." plus one line: "The starters were made from the default kit of a fresh New Pattern, with manual steps and the Euclidean, Phase, Aksak and Drunk generators (and track lengths for the polymeter)." (plan review 7) Delete `FactoryPresetDump.swift`.
- [ ] **Step 3: Write the tests** (`@Suite("Factory presets") @MainActor`)
  - `factoryListIsWellFormed`: 8 entries, ids unique, every `decoded()` succeeds, every `displayName` starts with "Starter: " and is unique.
  - `initEqualsNewPattern`: engine A: edit, `PresetLoader.load(.initPattern, ...)`; engine B: edit, `newPattern(preferences:)` with the same `Preferences` -> `presetComparisonData()` equal, `presetName == nil` on both, `!hasUnsavedChanges`.
  - `factoryLoadEqualsOpen`: for each factory preset, write its JSON to a temp `.groovy`, `PresetFileIO.open` into engine A, `PresetLoader.load(.factory(id))` into engine B -> comparison data equal and `presetName` equal.
  - `factoryPresetsAreAudible`: for each, load into a fresh engine, `OfflineRender.render(engine.makeExportSnapshot(dry: false), trackIndices: Array(Const.tracks.indices), length: .longestTrack, repetitions: 1, tail: .loop, output: .mix)` -> mix peak > 0.01 (-40 dBFS) and every sample finite.
  - `userLoadEqualsOpen`: save a user preset with Task 3, `PresetLoader.load(.user(url))` vs `PresetFileIO.open` -> equal.
- [ ] **Step 4:** `swift test --filter FactoryPresetTests` -> PASS; `xcodegen generate`; `swift build` -> OK.
- [ ] **Step 5:** commit `feat: factory starter presets and preset loader` (incl. `GroovyBox.xcodeproj`).

### Task 5: PRESETS pulldown, Save as Preset sheet, rename, delete

**Files:**
- Create: `Sources/GroovyBox/Presets/PresetBrowser.swift` (`@MainActor @Observable final class PresetBrowser`)
- Create: `Sources/GroovyBox/Views/PresetMenu.swift` (toolbar `Menu` + `PresetMenuText`)
- Create: `Sources/GroovyBox/Views/PresetNameSheet.swift` (Save as / Rename sheet + `PresetNameSheetText`)
- Modify: `Sources/GroovyBox/Views/FileCommands.swift` (extract `DiscardConfirmation`, load variant of `NewPatternAlert`, "Save as Preset..." item)
- Modify: `Sources/GroovyBox/Views/TransportToolbar.swift` (insert `PresetMenu` after Save)
- Modify: `Sources/GroovyBox/ContentView.swift` (sheet, Open asks when changed)
- Test: `Tests/GroovyBoxTests/PresetMenuTests.swift`; keep `NewPatternTests` green

**Interfaces:**
- Consumes: Tasks 2-4.
- Produces:
  - `PresetBrowser.shared` also has `func confirmDelete(_ entry: UserPreset) -> NSAlert`, `func beginRename(_ entry: UserPreset)` (sets `renaming`) and `func delete(_ entry: UserPreset)`.
  - `PresetBrowser.shared`: `var userPresets: [UserPreset]`, `func reload()`, `var saveRequested: Bool`, `var renaming: UserPreset?`, `func choose(_ source: PresetSource, engine: SequencerEngine)` (if `engine.hasUnsavedChanges` -> `DiscardConfirmation.present(NewPatternAlert.make...)`, else load; failure shown by an alert "Could not load the preset" with `ExportFailure` text).
  - `enum PresetMenuText { static func label(presetName: String?) -> String }` -> trimmed name, or "PRESETS" when nil/blank. Tooltip "Load, save and manage pattern presets"; accessibility label "Pattern presets".
  - `enum PresetNameSheetText { static func canSave(name: String) -> Bool }` (non-blank after trim).
  - `NewPatternAlert.makeLoad(presetName: String?, loading title: String) -> NSAlert`: title `Load "<title>"?`, message `"This replaces the steps, sounds, FX, LFOs, mixer and master bus. " + ("Save first to keep \"<name>\"." | "Save first to keep this pattern.")`, Cancel default (Return), destructive "Load". Init uses the existing `make(presetName:)` alert (button "New Pattern").
  - `enum DiscardConfirmation { @MainActor static func present(_ alert: NSAlert, onConfirm: @escaping @MainActor () -> Void) }` — the current `confirmAndRun` body (Escape monitor, sheet on visible main window brought to front, else `runModal`), confirm = `.alertSecondButtonReturn`.

- [ ] **Step 1: Write the failing tests**
  - `labelFallsBackToPresets`: nil, "", "  " -> "PRESETS"; " Groove " -> "Groove".
  - `loadAlertCopy`: `NewPatternAlert.makeLoad(presetName: "Old", loading: "Starter: Breakbeat")` -> `messageText == "Load \"Starter: Breakbeat\"?"`, informative text ends `Save first to keep "Old".`, buttons `["Cancel", "Load"]`, `buttons[1].hasDestructiveAction`, `buttons[0].keyEquivalent == "\r"`.
  - `newPatternAlertUnchanged`: existing `NewPatternTests` alert assertions still pass.
  - `deleteAlertCopy` (plan review 2): `PresetBrowser.shared.confirmDelete(UserPreset(url: tmp, name: "Night", artist: nil))` -> `messageText == "Delete \"Night\"?"`, buttons `["Cancel", "Delete"]`, `buttons[1].hasDestructiveAction`, `buttons[0].keyEquivalent == "\r"`.
  - `canSaveRejectsBlank`: "" and "  " false, "A" true.
  - `chooseLoadsWithoutAskingWhenUnchanged`: engine after `markPresetBaseline()`, `PresetBrowser.shared.choose(.factory("breakbeat"), engine:)` -> `presetName == "Starter: Breakbeat"` immediately (no alert path taken).
- [ ] **Step 2:** `swift test --filter PresetMenuTests` -> FAIL.
- [ ] **Step 3: Implement.**
  - Menu content, in order: `Section("Factory")` with "Init" then `FactoryPresets.all` by `displayName`; `Section("User")` with user entries (Ruling text style) or a disabled "No user presets"; `Divider`; "Save as Preset..." (sets `saveRequested`); "Rename" submenu and "Delete" submenu (only when user presets exist), whose items call `PresetBrowser.beginRename(_:)` and `PresetBrowser.delete(_:)`; `delete` presents `confirmDelete(_:)` (message "This removes the preset from Polytope. It cannot be undone.", Cancel default, destructive "Delete") via `DiscardConfirmation.present`, then removes the file and reloads; "Show in Finder" (`NSWorkspace.shared.open(PresetLibrary.defaultDirectory())`). `reload()` on appear, on `didBecomeActiveNotification`, and after every save / rename / delete.
  - Toolbar label per the toolbar Ruling; insert between Save and Export.
  - `PresetNameSheet`: `.sheet` on `ContentView` bound to `saveRequested` / `renaming`. Save mode: "Save as Preset", fields Name and Artist (optional, prompt "Optional"), note "Saves the whole pattern in Polytope. Use Save to export it as a file to share."; Rename mode: Name only. Buttons Cancel (`.cancelAction`) and Save / Rename (`.defaultAction`, disabled unless `canSave`). Name field focused on appear. On a clash (`existingFile` not nil, and for rename not the entry's own file) show a `confirmationDialog` "Replace existing preset \"<name>\"?" (Replace destructive, Cancel). On save success store the artist in `Preferences.shared.lastPresetArtist`; errors show "Could not save the preset".
  - File menu: after New Pattern, `Button("Save as Preset...")` with `.keyboardShortcut("s", modifiers: [.command, .option])`, disabled when `!engine.isReady || watch.newPatternBlocked || watch.isForwarding`; action re-checks at click time, brings the main window forward, sets `saveRequested`.
  - `ContentView.openPreset`: after the panel returns a URL, if `engine.hasUnsavedChanges` present the load alert titled with the file's display name, then open.
  - `xcodegen generate`.
- [ ] **Step 4:** `swift test --filter PresetMenuTests` and `--filter NewPatternTests` -> PASS; `swift build` -> OK. Hand check (`swift run`): at the minimum window width (1080 pt) with a long preset name the toolbar does not overflow (else apply the plan review 1 fallback); the pulldown width stays fixed; Return in the name field saves and does not toggle a step; Space in the field types a space and does not start playback; Escape cancels; Option-Cmd-S is greyed while the sheet is open, and pressing it in the name field or with the sheet open does nothing extra.
- [ ] **Step 5:** commit `feat: PRESETS pulldown with Save as Preset` (incl. `GroovyBox.xcodeproj`).

### Task 6: Manual, UI guidelines, release note

**Files:**
- Modify: `Sources/GroovyBox/Manual/Pages/PresetsSessionsPage.swift`
- Modify: `Sources/GroovyBox/Manual/Pages/KeyboardShortcutsPage.swift`
- Modify: `docs/UI_GUIDELINES.md` ("Native toolbar for transport", "Keyboard shortcut convention", "Destructive confirmations")
- Modify: `Sources/GroovyBox/Models/ReleaseNotes.swift` (DRAFT entry `new`)

- [ ] **Step 1:** Presets chapter: a new first section "The PRESETS menu" (Factory with Init and the starters, User, label shows the loaded name), "Save as Preset" (Option-Cmd-S, Name, optional Artist remembered, replace prompt, where it is stored, Show in Finder), "Renaming and deleting", "Sharing a preset" (Save writes a .groovy file with the artist; Open, then Save as Preset keeps it), and in the existing Open / New Pattern text the "asks only when the pattern changed since it was loaded or saved" rule; note that loading keeps playing and Init stops like New Pattern. No developer words (no `_` keys, type names). Shortcuts page: row `| Option-Cmd-S | Save as Preset |`.
- [ ] **Step 2:** UI_GUIDELINES: the toolbar list gains the PRESETS pulldown (fixed 140 pt label, after Save); Option-Cmd-S in the shortcut list; Destructive confirmations names `DiscardConfirmation` and the load / delete alerts.
- [ ] **Step 3:** release note line: "Presets menu in the toolbar: start from Init or a starter pattern, or save your own with Save as Preset (Option-Cmd-S), with an optional artist name. Rename and delete them from the same menu. Save and Open still export and open .groovy files to share."
- [ ] **Step 4:** add `presetsChapterCoversBrowser` to `Tests/GroovyBoxTests/ManualCompletenessTests.swift` (plan review 3): the `presets-sessions` page's `plainText` contains "PRESETS", "Save as Preset", "Artist" and "Option-Cmd-S"; the keyboard shortcuts page's markdown contains `| Option-Cmd-S | Save as Preset |`. Then `swift test --filter Manual` -> PASS (completeness, search, markdown).
- [ ] **Step 5:** commit `docs: preset browser in the manual and UI guidelines`.

### Task 7: Gate

- [ ] **Step 1:** run the `groovy-verify` skill (build, full tests, audio-thread safety, Xcode project sync, emoji scan; no DSP change, so no release benchmark).
- [ ] **Step 2:** confirm `git status` shows only this plan untracked and `FactoryPresetDump.swift` absent.
- [ ] **Step 3:** fix anything red in the task that owns it, commit with `fix:`, re-run the gate.
