# New Session rename: plan

Spec: `2026-12-12-new-session-rename-design.md`. One small Loop item.

## Steps

1. Tests first (red): a `NewSessionNamingTests` suite that
   - reads the File menu title and shortcut from `FileCommands` statics (`newSessionTitle == "New Session"`, `newSessionShortcut` is Cmd+N), and checks the alert title and confirm button;
   - scans every `.swift` file under `Sources/GroovyBox` except `Models/ReleaseNotes.swift` for "New Pattern" (any case of the two capitalised words) in string literals and `"""` blocks, and fails with file:line for each hit.
   Update the existing alert-copy expectations in `NewPatternTests` / `PresetMenuTests` to the new copy.
2. Rename: menu button, alert title and button, manual pages (Part 1, keyboard shortcuts table, Preferences page), Preferences window text, code identifiers and comments.
3. Gate: `swift build`, full `swift test`, emoji scan. No new files under `Sources/`, so no `xcodegen generate`.

## Rulings

1. **Alert copy.** Title "Start a new pattern?" becomes "Start a new session?", the confirm button "New Session"; the body keeps its list and says "Save first to keep this session." (was "this pattern"). Cost if wrong: one string in `NewSessionAlert.message`.
2. **Init shares the alert.** PRESETS > Init asks with the same alert, so it now reads "Start a new session?" / New Session too. Init is defined as the same clean slate, so this is consistent. Cost if wrong: Init needs its own alert factory (small).
3. **The load alert keeps "this pattern".** `makeLoad`'s "Save first to keep this pattern." is not about the command; left as is. Cost if wrong: one string.
4. **Lowercase "a new pattern" that means the blank state the command creates** (Preferences defaults: gain, ceiling, BPM, groove, pan spread, timbre drift, starting engine) becomes "a new session"; the Preferences window line "Initial limiter ceiling for new patterns" becomes "new sessions". Lowercase uses that mean something else (a pattern change in the song, Algorithmic WRAP giving new rhythms, a delay's tap pattern, the callback's pattern switch) are untouched. Cost if wrong: a few manual sentences.
5. **"Blank pattern" launch option** (On launch: Last pattern / Blank pattern / Default preset) and "Used when starting from a blank pattern" stay: they name the startup option, not the menu item, and the stored value is unchanged. Cost if wrong: a follow-up wording item.
6. **Code renames.** `SequencerEngine.newPattern` -> `newSession`, `FileCommands.newPatternEnabled/Blocks` -> `newSession...`, `ForwardingWatch.newPatternBlocked` -> `newSessionBlocked`, `NewPatternAlert` -> `NewSessionAlert`, test file `NewPatternTests.swift` -> `NewSessionTests.swift`. No preference key, Codable key or preset field is involved. Cost if wrong: mechanical rename back.
7. **Release notes.** Shipped entries keep "New Pattern"; no DRAFT entry exists, so none is added (drafted at release time, per the spec).
