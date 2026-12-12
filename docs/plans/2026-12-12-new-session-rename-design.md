# Rename File > New Pattern to New Session

Status: specced 2026-12-12 with the user, one Loop queue item (small).

## Why

Since multiple patterns (16 per session), File > New Pattern (Cmd+N) reads as "add a pattern", but it resets the whole session after a confirmation: all 16 patterns, the song, the kit, FX, mix and tempo. The manual already calls that a session ("Presets and sessions").

## Decided

- The menu item becomes **New Session**, keeping Cmd+N and today's behaviour and confirmation.
- Every user-facing string that names the command follows: the confirmation dialog, the in-app manual (Part 1 and any context help), tooltips, accessibility labels.
- Code names (`newPattern`, `newPatternEnabled`, `newPatternBlocks`, `FileCommands` docs) are renamed to `newSession...` where that is a plain rename; the builder may leave internal names if a rename would touch persisted keys or preferences (none expected; check `Preferences` for a stored "blank pattern" option and keep its stored key).
- The "Blank pattern starts from the Session defaults" launch preference text: reword only if it refers to the menu item; its stored value stays.
- Shipped release notes are history and keep "New Pattern". The next DRAFT entry, if one exists when built, gets a line; otherwise none (release notes are drafted at release time).

## Done when

The File menu shows "New Session" with Cmd+N (a test reads the menu title from `FileCommands` or the manual anchor text); no user-facing string outside shipped release notes still says "New Pattern" for this command (a grep-based test over `Sources/GroovyBox` excluding `ReleaseNotes.swift`); the full suite passes.
