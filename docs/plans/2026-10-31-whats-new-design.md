# What's New Window -- Design

Status: **implemented 2026-10-31 on feat/whats-new (plan: docs/plans/2026-10-31-whats-new-plan.md)**; approved by the user 2026-10-31. Decisions made while building: Help > What's New shows the current build only (newest entry if the current build has none); `UserDefaults` key `com.tonefreak.groovybox.whatsNew.lastShownBuild` holding `"0.8.0 (3)"`; downgrade shows nothing and keeps the record; the menu item replaces the system Help item (`CommandGroup(replacing: .help)`); window is 480 x 560, Close on Return; the launch check hooks `engine.isReady` and runs once per process; the first entry is 0.8.0 (3), with no build bump because 3 was never uploaded. TODO.md v0.9, "What's New splash screen" (high priority).

## Why

Polytope ships to beta testers through TestFlight, and testers skip builds, open a build days later, or do not read the TestFlight "What to Test" text. When a tester opens a build, they should learn two things before they start playing: what changed since the build they last opened, and the known issues and open points that matter right now. That cuts duplicate bug reports for known issues and makes sure changes to sound and behaviour get noticed (and listened to).

## Goals

- When a build is opened for the first time on a Mac, show a small "What's New in Polytope" window once, summarising what changed since the build that Mac last opened.
- Show the known issues and open points of the current build.
- Let anyone reopen it at any time from the Help menu ("What's New in Polytope").
- Notes are drafted by Claude from the merged work at release time and edited by the user; they ship inside the app.

## Non-goals

- No fetching notes from the network; no server, no analytics, no tracking whether a tester read them.
- No per-user accounts or cross-device sync of "last opened build"; it is per Mac.
- No onboarding tour or tutorial content. A first launch shows release notes, not a welcome.
- No in-app editing of the notes.

## Anti-goals (failure even if it works)

- Blocking the app: the window must never stop the tester from playing or editing.
- Nagging: showing the same notes again on every launch of the same build.
- Losing notes when a tester skips builds (the reason it is cumulative).
- Developer-facing text: notes are user-facing, say "Polytope", no internal names (GroovyDSP, seedTap, branch names), no emojis.

## Behaviour (the user's decisions)

1. **A separate window**, not a sheet: its own small window in front of the main window, titled "What's New in Polytope". The app keeps working behind it. It closes with a Close button or the window's close button. (Mockup B in the brainstorm.)
2. **Scrolls** when the notes are longer than the window.
3. **Shown once per new build.** On launch, if the current build is newer than the build this Mac last showed, the window opens once and the current build is recorded as seen. Relaunching the same build does not show it again. There is no "Don't show this again" checkbox (it would be redundant; this replaces the TODO's per-version opt-out).
4. **Cumulative since the last opened build.** If the tester skipped builds, the window shows the notes of every build after the last one this Mac opened, up to and including the current one, with a line such as "Since build 0.8.0 (3) -- 2 builds".
5. **First launch** (no build recorded on this Mac): show only the current build's notes.
6. **Help > What's New in Polytope** opens the window at any time, showing the current build's notes (or the same cumulative view as on launch -- see "Left to the builder").
7. **Notes drafted from merged work:** at release time Claude drafts the current build's entry from the commits merged since the previous build (and TODO.md), the user edits it, and it ships in the app bundle.

## Content of the window

- Title "What's New in Polytope".
- A "Since build X (n) -- k builds" line when more than one build is shown; for a single build, the build's version and number.
- Sections, in order: **New** (features), **Changed** (behaviour, sound or UI changes, fixes), **Known issues** (open bugs and limitations, open points testers should know).
- New and Changed are per build. When several builds are shown, they are grouped by build, newest first. (Claude's guess, accepted by the user.)
- Known issues are the current build's only, not accumulated: older known issues may already be fixed. (Claude's guess, accepted by the user.)
- Empty sections are omitted.

## Decisions Claude made (the user can override)

- **"Build" = `CFBundleShortVersionString` + `CFBundleVersion`** (in `project.yml`: `MARKETING_VERSION` 0.8.0, `CURRENT_PROJECT_VERSION` 3 today), compared numerically (version components, then build number).
- **"Last shown build" lives in `UserDefaults`** under one key; per Mac, per sandbox container.
- **Notes live in a Swift source file** (for example `Sources/GroovyBox/Models/ReleaseNotes.swift`): an array of build entries (version, build, date, new, changed, knownIssues). Reason: it compiles into both the SwiftPM and the Xcode targets with no resource-bundling changes, and it can be unit-tested (every entry has a version, the current build has an entry, entries are ordered). Markdown inline styling (bold, code) in an item is allowed if SwiftUI `Text` renders it directly.
- **A build with no entry** (e.g. a local dev build whose number was not bumped, or `swift run`, which has no bundle version): the launch check does not show the window and does not record anything; Help > What's New still opens it with the newest entry in the notes.
- **The window is a SwiftUI `Window` scene** like Mixer and LFO Routing (`GroovyBoxApp.swift`), opened with `openWindow(id:)`, following `docs/UI_GUIDELINES.md` (theme tokens, `GroovyTheme.mono()` fonts, semantic colours).
- **Release workflow:** `docs/TESTFLIGHT.md` gets a step "draft the What's New entry, user edits, bump the build number" before Archive.
- **Dev builds:** `swift run` and `swift test` have no bundle version, so the launch check does nothing there (no window, nothing recorded); Help > What's New still works. Only the Xcode (TestFlight) build shows it on launch. No dev fallback.
- **No backfill:** builds shipped before this feature (0.8.0 (1)-(3)) recorded nothing, so every tester's first view of the first build with this feature is a "first launch" and shows only that build's notes. The notes file starts with that build's entry; older builds get no entries.
- **The range counts entries, not build numbers:** the cumulative view shows the entries newer than the recorded build up to the current one; a build number with no entry is skipped, and "k builds" counts entries shown.
- **The record stores version and build** (e.g. "0.8.0" and 3), so the "Since build X (n)" line can be written even when that build has no entry, and a marketing-version bump (0.8.0 (3) -> 0.9.0 (1)) compares correctly.
- **Known issues are kept per entry** in the file as history; only the current (newest shown) entry's are displayed.
- **Trigger and focus:** the check runs once per launch, after the main window has appeared and the startup mode / session restore is done. The window opens in front as a normal window and may take key focus; the grid's key handlers live in the main window, so closing it returns the tester to where they were.

## Constraints

- macOS 14+, Swift 6, SwiftUI `@Observable`, no external dependencies (CLAUDE.md).
- Sandboxed app: `UserDefaults` only, no file access needed.
- Must not touch the audio thread or slow launch: the check is a version comparison and one `UserDefaults` read/write.
- Never change the bundle id, session folder or preset extension.
- Tests in `Tests/GroovyBoxTests/` (Swift Testing): the selection logic (first launch, same build, skipped builds, unknown build, downgrade) as pure functions, plus the notes-file sanity checks.

## Left to the builder

- Window size, padding and typography within UI_GUIDELINES.
- Whether Help > What's New shows only the current build or the same cumulative range as on launch (default: current build only, since the tester asked to "watch again").
- Exact `UserDefaults` key name and the version-comparison helper.
- What a downgrade (opening an older build than the last shown) does (default: show nothing, keep the recorded build).
- Where the menu item sits inside the Help menu.

## Docs to update when built

README.md (feature list), TODO.md (mark the item done), `docs/UI_GUIDELINES.md` if a new window convention is set, `docs/TESTFLIGHT.md` (release step).
