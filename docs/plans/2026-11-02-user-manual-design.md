# Polytope Manual (Beta) -- Design

Status: **approved by the user** (2026-11-02; builder check done, its questions settled); item A built (plan `docs/plans/2026-11-02-user-manual-a-plan.md`); item B built (plan `docs/plans/2026-11-03-user-manual-b-plan.md`). Built as two Loop queue items, both last in the batch: **A** the manual (window, search, context help, Part 1, completeness test), then **B** Part 2 In depth.

## Why

Polytope has grown large: 14 synthesis engines, many rhythm generators, per-track FX, a master bus, LFO routing, the mixer, and now per-track lengths, pages, velocity and transforms. Beta testers have only tooltips and the What's New window. The Help menu today holds only "What's New in Polytope"; the system "Polytope Help" item was removed because the app has no help book (`HelpCommands`). The user wants a manual inside the app, opened with Help, for beta testers now and for end users later. A lot of the research behind the engines is already written down in `docs/engines/`; the user wants it in the manual too, as a more scientific part.

Pulls forward the v1.0 `TODO.md` line "User manual -- comprehensive guide covering the application, all rhythm generators, and all synth engines", as a beta.

## Goals

1. **In-app manual window.** Help > **Polytope Manual** (Option-Cmd-?, or the nearest free shortcut; Cmd+? stays with the system Help search field) opens a manual window: a chapter list on the left, the page on the right, and a search field that finds pages containing the search text. The manual ships inside the app (works offline, always matches the version). "What's New in Polytope" stays in the Help menu.
2. **Beta cover.** The first page says the manual is a beta, what it covers, and how to report a gap (TestFlight feedback).
3. **Part 1 -- Using Polytope (the whole app, briefly).** A Getting Started page, then one short chapter per area: the step grid and pages (incl. FOLLOW, velocity, brush), tracks (the TRACK tab: length, reset, choke), rhythm generators (one short section each), Sound (the engine picker and the common controls; one short section per engine), FX, the Mixer, LFO routing, the master bus, export (formats, stems, LOOP / RING OUT, Longest track / Full cycle), presets and sessions, Preferences, and a keyboard-shortcuts page. Plain user language: what a control does and when to use it.
4. **Part 2 -- In depth (the science).** How each synthesis engine works, each rhythm algorithm, the filter models, the delays and reverbs, and the master-bus chain, rewritten from `docs/engines/` for curious users rather than developers (no code, no file names; formulas and references where they help).
5. **Context help.** A small "?" button in each main panel -- TRACK, RHYTHM, PITCH, SOUND, FX, the Mixer, the master bus, LFO routing, Export, Preferences -- opens the manual at that panel's chapter. Kept small and quiet so the panels do not get busier (the user asked to keep the interface uncluttered).
6. **The manual stays complete.** A test fails when a user-visible engine in `SynthEngines.all` (not the hidden QuindarTone), a rhythm mode (explicit list, `RhythmMode` is not `CaseIterable`), or a context-help anchor (explicit list of the panels above) has no Part 1 section in the manual. After item B, the same test also requires a Part 2 section for each engine and rhythm mode.

## Non-goals

- An Apple Help Book (the system Help viewer).
- Screenshots and illustrations (later; the beta is text, with simple diagrams only if they can be text).
- A web version or PDF (the companion website stays a separate v1.0 item).
- Localisation.

## Anti-goals

- The manual must describe the app as it is; nothing that does not exist. Where a feature is still in the Loop queue, it is not described until it is built.
- No user-facing developer jargon in Part 1 (no file names, types or code).
- No emojis (CLAUDE.md).

## Decisions by the user

- A Help button inside Polytope, for beta testers now and end users later.
- For the beta: cover the whole app thinly.
- The research on the synthesis models goes in as a separate, more scientific part of the same manual.
- Add "?" buttons in the panels that jump to their chapter.

## Claude's calls (for the user to check)

- **Format:** the manual is written as Markdown pages kept in the repository and bundled with the app (or compiled into the app as text, whichever works in both the SwiftPM and the Xcode build; neither build has resources today, and the Xcode target has no `Bundle.module`). SwiftUI's `Text` renders only inline Markdown on macOS 14, so the manual gets a small block renderer for a fixed subset: headings, paragraphs, bullet and numbered lists, simple tables, code blocks, and inline bold / italic / code / links (links between pages included). Formulas are written as monospaced text or code blocks. Pages stay within this subset.
- **Window:** its own window (like the Mixer), not a sheet, so it can stay open beside the app; it remembers the last page for the session.
- **Search:** plain text search across page titles and bodies, results as a list of pages; no ranking beyond title matches first.
- **Writing:** the loop writes the pages using the `fullstack-dev-skills:code-documenter` skill for structure and `design:ux-copy` for the Part 1 wording; facts are checked against the code and `docs/engines/`, not invented.
- **Keeping it current:** the completeness test (Goal 6) plus a line in the loop's habits: every new user-visible feature updates the manual in the same item (added to `CLAUDE.md` conventions and the `next-item` docs step).
- **Order in the queue:** last in the current batch (decided by the user), so it can describe the background export, the row transforms and velocity editing once they are built. If one of those is not built when the manual item runs, the manual ships without that section and the item that builds it adds the section.
- **Split:** item A (manual + Part 1) and item B (Part 2, every engine, the rhythm algorithms, filters, delays, reverbs and the master bus) are separate queue items, because rewriting about 4,300 lines of research is too much for one item.

## Left to the builder

- How pages are stored and loaded (bundle resources vs compiled-in text), and the `Package.swift` / `project.yml` changes that needs (`xcodegen generate` after `project.yml` changes).
- The window and context-help plumbing (scene id, how a "?" opens a given page).
- Page and section naming (stable anchors the context help and the completeness test use).

## Done when

1. (Item A) Tests show every user-visible engine, every rhythm mode and every context-help anchor has a Part 1 section that loads and is not empty, every link between pages resolves, and the renderer turns each supported block (heading, list, table, code block) into its own element.
2. (Item A) Tests show the search finds a page by a word from its body and lists title matches first, and that each panel's context-help anchor opens the expected page.
3. (Item B) The completeness test also requires a non-empty Part 2 section for every user-visible engine and rhythm mode, and for the filter, delay, reverb and master-bus chapters, with every link resolving.

How the manual reads, and the look of the window and the "?" buttons, are judged by hand in the batch test (both items `Check: hand`, since the user reads the manual before it ships to testers).
