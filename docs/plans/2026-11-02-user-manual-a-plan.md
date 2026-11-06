# Polytope Manual (Beta), Item A -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An in-app manual window (Help > Polytope Manual) with chapter list, search, small "?" context-help buttons in the main panels, and Part 1 "Using Polytope" written against the app as it is on this branch.

**Architecture:** Pages are Markdown text compiled into the app as Swift string literals (no bundle resources), registered in one ordered list, parsed once into a small block model and drawn by a block renderer. A `@MainActor @Observable` navigator (shared, like `WhatsNewPresenter.shared`) holds the current page, a scroll request and the search text; the manual window, the Help command, in-page links and the "?" buttons all go through it. Anchors are one global namespace (page ids plus `{#id}` heading anchors) that the context help, links and the completeness test share.

**Tech Stack:** Swift 6, SwiftUI (macOS 14), Foundation `AttributedString(markdown:)` for inline styling, Swift Testing.

**Spec:** `docs/plans/2026-11-02-user-manual-design.md` (item A only; item B, Part 2, comes later and must need no code changes beyond new page files and list entries).

## Global Constraints

- Shipped name in every user-facing string: "Polytope". Code stays "GroovyBox".
- Help menu item title: **Polytope Manual**. "What's New in Polytope" stays in the Help menu, after it.
- Cmd+? stays with the system Help search field.
- Part 1: plain user language, no file names, types or code; describes only what exists on this branch.
- No emojis anywhere (code, pages, docs).
- Fonts only through `Font.mono(_:weight:)`; colours from semantic system colours / `@Environment(\.theme)`, no hex.
- Every interactive control gets `.tooltip(_:)` and an accessibility label.
- Not an Apple Help Book; no screenshots; no web/PDF; no localisation.
- Commit prefixes: `feat:` for code tasks, `docs:` for page-writing tasks; first line under 70 chars; trailers as the session requires.
- New source files: run `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same commit.

## Rulings

- Ruling: pages are compiled-in Swift string literals (`#"""..."""#` raw strings), one Swift file per page under `Sources/GroovyBox/Manual/Pages/` -- works identically in SwiftPM and the Xcode target with no `Package.swift` / `project.yml` resource changes and no `Bundle.module` -- cost if wrong: moving to bundled `.md` resources later is a mechanical move of each literal into a file plus a loader.
- Ruling: Markdown subset parsed by our own small block parser (headings 1-3 with optional ` {#anchor}`, paragraphs, `- ` bullets, `1. ` numbered lists, pipe tables with a separator row, ``` fenced code); inline styling via `AttributedString(markdown:, options: .inlineOnlyPreservingWhitespace)` -- macOS 14 `Text` renders inline Markdown only -- cost if wrong: an unsupported construct shows as plain text; the parser tests pin the subset.
- Ruling: links between pages use the `manual:<anchor>` URL scheme (`[Tracks](manual:track)`); `https` links fall through to the system -- a custom scheme is a valid `URL`, unlike a bare `#fragment` -- cost if wrong: one regex and one `OpenURLAction` to change.
- Ruling: one global anchor namespace: page ids and heading anchors are unique across the whole book (tested) -- context help, links and the completeness test then need only an anchor, never a page-plus-section pair -- cost if wrong: item B must prefix its anchors (`depth-...`), which it would do anyway.
- Ruling: anchor names: pages `about`, `getting-started`, `grid`, `track`, `pitch`, `rhythm`, `sound`, `fx`, `master-bus`, `mixer`, `lfo-routing`, `export`, `presets-sessions`, `preferences`, `keyboard-shortcuts`; engine sections `engine-` + `SynthEngine.name.lowercased()` (`engine-fm2op`, `engine-vosim`); rhythm sections `rhythm-manual`, `rhythm-euclidean`, `rhythm-aksak`, `rhythm-polyrhythm`, `rhythm-phase`, `rhythm-golomb`, `rhythm-drunk`, `rhythm-fibonacci`, `rhythm-cellular` -- derived from the engine's `name` per the CLAUDE.md gotcha (never a typed string), and an exhaustive `switch` over `RhythmMode` makes a new mode a compile error until it has an anchor -- cost if wrong: renaming an anchor touches one page and one function.
- Ruling: shortcut Option-Cmd-? (`.keyboardShortcut("?", modifiers: [.command, .option])`) as the spec asks; it is free in this app -- cost if wrong: the hand test finds it does not fire; fall back to Ctrl-Cmd-? in one line.
- Ruling: the manual is a regular `Window` scene (`id: "manual"`, title "Polytope Manual"), `NavigationSplitView` sidebar + detail, with no Close button (unlike What's New: a Return-bound Close button would fight the search field) -- cost if wrong: one button.
- Ruling: the navigator lives in memory only (`ManualNavigator.shared`): the window reopens at the last page for the session, a fresh launch starts at `about` -- the spec says "for the session" -- cost if wrong: one `@AppStorage` line.
- Ruling: one "?" per surface, not one per panel: the editor gets a single "?" at the end of its tab row (after FX) whose target follows what is showing (TRACK, PITCH, RHYTHM, SOUND, FX, or the master bus when FX shows MASTER); the Mixer, LFO Routing, Export and Preferences get one each -- fewer buttons keep the panels quiet as the user asked -- cost if wrong: moving a button into a panel header is local.
- Ruling: FXPanel's `showMaster` becomes a `@Binding` owned by `EditorPanel` so the editor "?" can tell FX from master bus -- the alternative (a second "?" inside FXPanel) puts two buttons on one screen -- cost if wrong: revert to `@State` and add a button in FXPanel's TRACK / MASTER row.
- Ruling: the "?" is a plain SF Symbol `questionmark.circle`, `.font(.mono(.callout))`, `.foregroundStyle(.secondary)`, 24x24 hit area, no background, not `.notMappable()` (help stays usable during LFO assign, like the SOUND / FX tab buttons) -- quiet but findable -- cost if wrong: style lives in one view.
- Ruling: search matches the trimmed query as a case- and diacritic-insensitive substring of a page's title or its plain text (Markdown markup, link targets and `{#anchor}` markers stripped); results are title matches first, then body-only matches, each in book order; empty query means no search -- spec: "no ranking beyond title matches first" -- cost if wrong: ranking is one function.
- Ruling: Task 3 lays down every Part 1 page with its anchored headings and a placeholder body (`ManualBook.placeholder`), so "?" buttons and links work from Task 3 on and each writing task fills fixed slots; the final completeness test fails while any placeholder remains -- cost if wrong: none beyond a test.
- Ruling: prose is in `Font.mono` like the rest of the app (CLAUDE.md: fonts only through `mono`), reading width capped at 680 pt -- cost if wrong: readability, judged in the hand test; one font call in the renderer.
- Ruling: the Help menu item does not change the page (it reopens at the last one); only "?" buttons and links navigate -- cost if wrong: one line.
- Ruling (plan review 1): `everyRhythmModeHasPart1Section` maps each listed value through an exhaustive `switch` (no `default`) to a case index and requires the indices to cover every case -- a new `RhythmMode` breaks the test's compile until the list grows -- cost if wrong: none.
- Ruling (plan review 2): `ManualBlockView` exposes `static func element(for: ManualBlock) -> ManualBlockView.Element` and its body switches on it; a test asserts six distinct elements for the six block kinds and a non-zero hosted size for each (Done-when 1) -- cost if wrong: one enum.
- Ruling (plan review 3-5): Task 4 covers the transport toolbar in full (Groove style picker, master volume and output meter, MOD button), track cut / copy / paste / clear, Select All, undo / redo, Help > What's New on the About page, and the shortcuts page reads every shortcut source listed in Task 4b; the CAPCOM rename easter egg stays undocumented -- the review found these missing -- cost if wrong: a gap in the manual.
- Ruling (plan review 6): Keyboard shortcuts and About move to their own Task 4b -- Task 4 was too large for one review gate -- cost if wrong: one more commit.
- Ruling (plan review 7): the sidebar selection is a `Binding<String?>` bridged to `navigator.pageID`; the detail is a plain `VStack` keyed with `.id(pageID)`, so a page change starts at the top and every anchor is laid out for `scrollTo` (a `LazyVStack` may not have built it) -- cost if wrong: slower layout on very long pages, not expected in Part 1.
- Ruling (plan review 8): the Mixer "?" goes in the window toolbar, not an overlay; the Preferences overlay keeps its own padding and the smoke step checks it covers no control -- cost if wrong: move it to the affected tab's bottom row.
- Ruling (plan review 9): Ruling 12 (all prose in `Font.mono`) stays and is the first item of the hand check; fallback if it reads badly: system `.body` for paragraphs only, which needs a written exception in `docs/UI_GUIDELINES.md` and CLAUDE.md -- cost if wrong: one font call plus that exception.
- Ruling (plan review 10): the single editor "?" that follows the open tab (instead of one per panel) is a hand-check item, and the batch report asks the user whether that is fine -- cost if wrong: one button per panel header, local changes.

## Hand check (batch test)

1. Prose in `Font.mono` reads well in the manual window (fallback: system `.body` for paragraphs only, with a written exception).
2. One editor "?" that follows the open tab, instead of a "?" in each panel: ask the user if that is fine.
3. The "?" buttons are quiet and cover no control (Mixer toolbar, Preferences corner, Export header).
4. Part 1 reads as plain user language and matches the app.

## Review Focus

1. Search text that is markup or casing: "  EUCLIDEAN " finds the rhythm page; "manual:" or "{#" or "engine-" finds nothing (link targets and anchor markers are not page text). Test in Task 2.
2. A "?" pressed while a search is active: the search clears so the opened page is the selected row and visible. Test in Task 2.
3. A link to an unknown anchor, or pressing the same link twice: unknown does nothing (stays on the page); the same anchor twice scrolls again (new request token). Test in Task 2.
4. Parser edges: a paragraph containing `|` with no separator row stays a paragraph; an unterminated code fence takes the rest of the page as code; `10.` continues a numbered list; a heading's `{#id}` never shows in its text. Tests in Task 1.
5. A section that exists but is empty (a heading directly followed by another heading) counts as missing. Test in Task 1 (`sectionIsEmpty`) and used by Task 9.

---

### Task 1: Page model, Markdown block parser, block renderer

**Files:**
- Create: `Sources/GroovyBox/Manual/ManualMarkdown.swift` (block model, parser, inline helper, link extraction)
- Create: `Sources/GroovyBox/Manual/ManualBook.swift` (`ManualPart`, `ManualPage`, `ManualBook`, `ManualLocation`)
- Create: `Sources/GroovyBox/Manual/Pages/AboutPage.swift` (the `about` page, short placeholder cover for now)
- Create: `Sources/GroovyBox/Views/Manual/ManualBlockView.swift`
- Test: `Tests/GroovyBoxTests/ManualMarkdownTests.swift`, `Tests/GroovyBoxTests/ManualBookTests.swift`

**Interfaces:**
- Produces:
  - `enum ManualBlock: Equatable, Sendable { case heading(level: Int, text: String, anchor: String?); case paragraph(String); case bullets([String]); case numbered([String]); case table(header: [String], rows: [[String]]); case code(String) }`
  - `enum ManualMarkdown { static func parse(_ markdown: String) -> [ManualBlock]; static func inline(_ text: String) -> AttributedString; static func plainText(_ blocks: [ManualBlock]) -> String; static func linkTargets(_ markdown: String) -> [String] }` -- `linkTargets` returns the anchors of `manual:` links only.
  - `enum ManualPart: String, CaseIterable, Sendable { case start = "Polytope Manual (Beta)"; case using = "Using Polytope"; case inDepth = "In depth" }`
  - `struct ManualPage: Identifiable, Sendable { let id: String; let part: ManualPart; let title: String; let markdown: String; let blocks: [ManualBlock]; let plainText: String; init(id:part:title:markdown:) }` -- parses once in `init`.
  - `struct ManualLocation: Equatable, Sendable { let pageID: String; let anchor: String? }` (`anchor` nil when the target is the page itself)
  - `enum ManualBook { static let pages: [ManualPage]; static let placeholder = "This section is being written."; static func page(_ id: String) -> ManualPage?; static func locate(_ anchor: String, in pages: [ManualPage] = pages) -> ManualLocation?; static func allAnchors(in pages: [ManualPage] = pages) -> [String]; static func sectionBlocks(_ anchor: String, in pages: [ManualPage] = pages) -> [ManualBlock]?; static func sectionIsEmpty(_ anchor: String, in pages: [ManualPage] = pages) -> Bool }` -- `sectionBlocks` of a page id is the whole page; of a heading anchor, the blocks after that heading up to the next heading of the same or a higher level. `sectionIsEmpty` is true when the anchor is unknown or the section has no non-heading block with non-whitespace text.
  - `struct ManualBlockView: View { let block: ManualBlock; enum Element: Equatable, Hashable { case heading, paragraph, bulletList, numberedList, table, codeBlock }; static func element(for block: ManualBlock) -> Element }` -- the body switches on `element(for:)`, one view per element.
  - Adding a page later (item B) = a new file in `Manual/Pages/` declaring `extension ManualPage { static let x = ManualPage(...) }` plus one entry in `ManualBook.pages`.

- [ ] **Step 1: Write the failing parser tests** (`ManualMarkdownTests`, `@Suite("Manual Markdown")`)
  - `parsesEachBlockKind`: a fixture containing `# Title`, `## Sub {#sub-a}`, a two-line paragraph, a `- a` / `- b` list, `1. x` / `2. y`, a pipe table `| A | B |` / `|---|---|` / `| 1 | 2 |`, and a fenced code block, parses to exactly `[.heading(level:1,text:"Title",anchor:nil), .heading(level:2,text:"Sub",anchor:"sub-a"), .paragraph("line one line two"), .bullets(["a","b"]), .numbered(["x","y"]), .table(header:["A","B"], rows:[["1","2"]]), .code("let x = 1")]`.
  - `pipeWithoutSeparatorIsParagraph`: `"a | b\nc"` -> `[.paragraph("a | b c")]`.
  - `unterminatedFenceTakesRest`: "```\nx\ny" -> `[.code("x\ny")]`.
  - `numberedPastNine`: lines `9. a` and `10. b` -> one `.numbered(["a","b"])`.
  - `indentedLineContinuesListItem`: `- a\n  more` -> `.bullets(["a more"])`.
  - `plainTextStripsMarkup`: `plainText(parse("## Go {#go}\nSee [Tracks](manual:track) and **bold**."))` contains "Go", "Tracks", "bold"; does not contain "manual:", "{#", "**".
  - `linkTargetsOnlyManual`: `"[a](manual:fx) [b](https://x.org) [c](manual:engine-modal)"` -> `["fx","engine-modal"]`.
  - `inlineKeepsLink`: `inline("[a](manual:fx)")` has a run whose `.link` is `URL(string: "manual:fx")`.
  - `rendererGivesEachKindItsElement` (`@MainActor`): for the six blocks of `parsesEachBlockKind` (one heading level is enough), `Set(blocks.map(ManualBlockView.element(for:))).count == 6`, and `NSHostingView(rootView: ManualBlockView(block: b)).fittingSize` has width and height above 0 for each.
- [ ] **Step 2: Write the failing book tests** (`ManualBookTests`, using fixture `ManualPage`s built in the test plus `ManualBook.pages` where named)
  - `locatesPageAndSection`: fixture pages `p1` (with `## S {#s1}`) -> `locate("p1") == ManualLocation(pageID:"p1", anchor:nil)`, `locate("s1") == ManualLocation(pageID:"p1", anchor:"s1")`, `locate("nope") == nil`.
  - `sectionStopsAtSameLevelHeading` and `emptySectionIsEmpty`: `## A {#a}` directly followed by `## B {#b}` and a paragraph -> `sectionIsEmpty("a") == true`, `sectionIsEmpty("b") == false`; a `### C` inside B belongs to B's section.
  - `anchorsAreUniqueInBook`: `Set(allAnchors()).count == allAnchors().count` over `ManualBook.pages`.
  - `everyLinkResolves`: for every page in `ManualBook.pages`, every `linkTargets(page.markdown)` has `locate(...) != nil` (message names page and target).
  - `firstPageIsAbout`: `ManualBook.pages.first?.id == "about"` and its part is `.start`.
- [ ] **Step 3: Run** `swift test --filter "ManualMarkdownTests|ManualBookTests"` -- expected: build fails (types missing).
- [ ] **Step 4: Implement** `ManualMarkdown`, `ManualPage`, `ManualBook` (with `pages = [.about]`) and `AboutPage.swift` (title "About this manual", one paragraph stating it is a beta; Task 4 writes it properly). Line-based parser; heading anchor regex `\s*\{#([a-z0-9-]+)\}\s*$`; table cells trimmed, outer pipes dropped; `inline` falls back to `AttributedString(text)` when Markdown parsing throws.
- [ ] **Step 5: Implement `ManualBlockView`**: heading 1 `.mono(.title2, weight: .semibold)`, 2 `.mono(.title3, weight: .semibold)`, 3 `.mono(.headline)`; paragraph `.mono(.body)`; bullets drawn like `WhatsNewWindow.sectionView` (secondary bullet, `HStack(alignment: .firstTextBaseline, spacing: 8)`); numbered with `"\(i + 1)."` in the same layout; table as `Grid` with a bold header `GridRow`, `Divider` under it; code as `Text` in `.mono(.callout)` inside a horizontal `ScrollView` on `RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06))`. All text uses `ManualMarkdown.inline`, `.textSelection(.enabled)`, `.fixedSize(horizontal: false, vertical: true)`. Headings with an anchor get `.id(anchor)` for scrolling.
- [ ] **Step 6: Run** the same filter (incl. `rendererGivesEachKindItsElement`) -- expected PASS; `swift build` clean.
- [ ] **Step 7: `xcodegen generate`; commit** `feat: manual page model, Markdown blocks and renderer` (sources, tests, `GroovyBox.xcodeproj`).

### Task 2: Manual window, search, navigator, Help menu command

**Files:**
- Create: `Sources/GroovyBox/Manual/ManualSearch.swift`, `Sources/GroovyBox/Manual/ManualNavigator.swift`
- Create: `Sources/GroovyBox/Views/Manual/ManualWindow.swift`
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift` (new `Window` scene), `Sources/GroovyBox/Views/HelpCommands.swift`
- Test: `Tests/GroovyBoxTests/ManualSearchTests.swift`, `Tests/GroovyBoxTests/ManualNavigatorTests.swift`

**Interfaces:**
- Consumes: `ManualPage`, `ManualBook.pages`, `ManualBook.locate`, `ManualBlockView` (Task 1).
- Produces:
  - `enum ManualSearch { static func results(for query: String, in pages: [ManualPage]) -> [ManualPage] }`
  - `struct ManualScrollRequest: Equatable { let anchor: String; let token: Int }`
  - `@MainActor @Observable final class ManualNavigator { static let shared: ManualNavigator; init(pages: [ManualPage] = ManualBook.pages); var pageID: String; var query: String; private(set) var scrollRequest: ManualScrollRequest?; @discardableResult func open(_ anchor: String) -> Bool; static func anchor(from url: URL) -> String? }` -- `open` resolves via `ManualBook.locate(_, in: pages)`; on success sets `pageID`, clears `query`, and sets a `scrollRequest` with an incremented token (anchor = the heading anchor, or the page id to scroll to the top); on failure changes nothing and returns false. `anchor(from:)` returns the part after `manual:` for `manual:` URLs, nil otherwise. Initial `pageID` is `pages.first?.id`.
  - `struct ManualWindow: View { static let sceneID = "manual"; static let title = "Polytope Manual"; let navigator: ManualNavigator }`
  - `HelpCommands.manualTitle = "Polytope Manual"`, `HelpCommands.manualShortcut: KeyboardShortcut = KeyboardShortcut("?", modifiers: [.command, .option])`

- [ ] **Step 1: Failing search tests** (fixture pages: A "Rhythm" body "Euclidean spreads hits", B "Sound" body "The Rhythm menu picks [a pattern](manual:a)", C "Export" body "Café render")
  - `titleMatchesFirst`: `results(for: "rhythm")` ids `== ["A","B"]` (A by title first, B by body).
  - `bodyWordFindsPage`: `"spreads"` -> `["A"]`.
  - `caseWhitespaceDiacritics`: `"  EUCLIDEAN "` -> `["A"]`; `"cafe"` -> `["C"]`.
  - `markupIsNotText`: `"manual:"` -> `[]`; `"{#"` -> `[]`.
  - `emptyQueryIsNoSearch`: `""` and `"   "` -> `[]`.
- [ ] **Step 2: Failing navigator tests** (`@MainActor`, a navigator over fixture pages `p1` with `## S {#s1}` and `p2`)
  - `startsAtFirstPage`: `pageID == "p1"`, `scrollRequest == nil`.
  - `openSectionSetsPageAndScroll`: `open("s1")` true, `pageID == "p1"`, `scrollRequest?.anchor == "s1"`.
  - `openClearsQuery`: `query = "x"; open("p2")` -> `query == ""`, `pageID == "p2"`.
  - `unknownAnchorChangesNothing`: `open("nope") == false`, `pageID` and `scrollRequest` unchanged.
  - `sameAnchorTwiceScrollsAgain`: two `open("s1")` give different `scrollRequest?.token`.
  - `anchorFromURL`: `anchor(from: URL(string: "manual:engine-fm2op")!) == "engine-fm2op"`; `https://example.org` -> nil.
  - `helpCommandConstants`: `HelpCommands.manualTitle == "Polytope Manual"`, `manualShortcut.modifiers == [.command, .option]`, `manualShortcut.key == KeyEquivalent("?")`.
- [ ] **Step 3: Run** `swift test --filter "ManualSearchTests|ManualNavigatorTests"` -- expected: build fails.
- [ ] **Step 4: Implement `ManualSearch` and `ManualNavigator`** per the interfaces (`String.range(of:options:[.caseInsensitive, .diacriticInsensitive])` on `title` and `plainText`).
- [ ] **Step 5: Implement `ManualWindow`**: `NavigationSplitView`; sidebar `List(selection:)` bound to a `Binding<String?>` bridged to `navigator.pageID` (get wraps it, set ignores nil), with `.searchable(text: $navigator.query, placement: .sidebar, prompt: "Search the manual")`; when `query` is blank, one `Section(part.rawValue)` per `ManualPart` that has pages; otherwise a flat list of `ManualSearch.results` (or "No pages match" in `.secondary`). Detail: `ScrollViewReader` + `ScrollView` keyed `.id(navigator.pageID)` (a page change starts at the top) + a plain `VStack(alignment: .leading, spacing: 12)` (not lazy, so every anchor exists for `scrollTo`) of `ManualBlockView`s for the page, `.frame(maxWidth: 680, alignment: .leading)`, padding 24, page top marked `.id(page.id)`; `.onChange(of: navigator.scrollRequest)` scrolls to `request.anchor` at `.top` (also on appear, so a "?" that opened the window lands). `.environment(\.openURL, OpenURLAction { url in ManualNavigator.anchor(from: url).map { navigator.open($0) ? .handled : .discarded } ?? .systemAction })`. `.navigationTitle(page title)`. Sidebar `minWidth: 200`.
- [ ] **Step 6: Scene and command.** In `GroovyBoxApp.body` add `Window(ManualWindow.title, id: ManualWindow.sceneID) { ManualWindow(navigator: .shared) ... }` with the same theme / preferences / colour-scheme environment as the What's New scene, `.defaultSize(width: 900, height: 640)`, `.windowResizability(.contentMinSize)`, min frame 640x420. In `HelpCommands` add, before What's New, `Button(Self.manualTitle) { openWindow(id: ManualWindow.sceneID) }.keyboardShortcut(Self.manualShortcut)`; update the type's doc comment.
- [ ] **Step 7: Run** the filter, then `swift build` -- PASS. `swift run` smoke check: Help > Polytope Manual and Option-Cmd-? open the window; search filters; Cmd+? still focuses the system Help search.
- [ ] **Step 8: `xcodegen generate`; commit** `feat: manual window with search in the Help menu`.

### Task 3: Context help, "?" buttons, Part 1 page skeleton

**Files:**
- Create: `Sources/GroovyBox/Manual/ManualAnchor.swift`
- Create: `Sources/GroovyBox/Views/Manual/ManualHelpButton.swift`
- Create: one file per Part 1 page in `Sources/GroovyBox/Manual/Pages/`: `GettingStartedPage.swift`, `GridPage.swift`, `TrackPage.swift`, `PitchPage.swift`, `RhythmPage.swift`, `SoundPage.swift`, `FXPage.swift`, `MasterBusPage.swift`, `MixerPage.swift`, `LFORoutingPage.swift`, `ExportPage.swift`, `PresetsSessionsPage.swift`, `PreferencesPage.swift`, `KeyboardShortcutsPage.swift`
- Modify: `Sources/GroovyBox/Manual/ManualBook.swift` (`pages` list), `Sources/GroovyBox/Views/EditorPanel.swift` (tab-row "?", own `fxShowsMaster` state), `Sources/GroovyBox/Views/FX/FXPanel.swift` (`showMaster` -> `@Binding`), `Sources/GroovyBox/Views/Mixer/MixerWindow.swift`, `Sources/GroovyBox/Views/Routing/RoutingWindowView.swift`, `Sources/GroovyBox/Export/ExportView.swift`, `Sources/GroovyBox/Views/PreferencesView.swift`
- Test: `Tests/GroovyBoxTests/ManualContextHelpTests.swift`

**Interfaces:**
- Consumes: `ManualNavigator.shared.open(_:)`, `ManualWindow.sceneID`, `ManualBook` (Tasks 1-2).
- Produces:
  - `enum ManualAnchor: String, CaseIterable, Sendable { case track, rhythm, pitch, sound, fx, masterBus = "master-bus", mixer, lfoRouting = "lfo-routing", export, preferences; var chapterTitle: String { get } }` -- `chapterTitle` is the page's title via `ManualBook`.
  - `extension ManualAnchor { static func forEditor(tab: EditorTab, showingPitch: Bool, showingAlgorithm: Bool, fxShowsMaster: Bool) -> ManualAnchor }` -- pitch wins over algorithm wins over tab (mirrors `EditorPanel`'s content `if` chain); `.fx` with `fxShowsMaster` gives `.masterBus`.
  - `enum ManualAnchors { static func engine(_ engine: any SynthEngine) -> String /* "engine-" + name.lowercased() */; static func rhythm(_ mode: RhythmMode) -> String /* exhaustive switch, names per Rulings */ }`
  - `struct ManualHelpButton: View { let anchor: ManualAnchor }` -- styled per Rulings; `.tooltip("Open the manual: \(anchor.chapterTitle)")`; `.accessibilityLabel("Help: \(anchor.chapterTitle)")`; action `ManualNavigator.shared.open(anchor.rawValue); openWindow(id: ManualWindow.sceneID)`.
  - `ManualBook.pages` order: `about, getting-started, grid, track, pitch, rhythm, sound, fx, master-bus, mixer, lfo-routing, export, presets-sessions, preferences, keyboard-shortcuts` (all `.using` except `about`, `.start`).

- [ ] **Step 1: Failing tests** (`ManualContextHelpTests`, `@MainActor`)
  - `eachAnchorOpensExpectedPage`: a fresh `ManualNavigator()` per anchor; expected table written out in the test: `track->"track"`, `rhythm->"rhythm"`, `pitch->"pitch"`, `sound->"sound"`, `fx->"fx"`, `masterBus->"master-bus"`, `mixer->"mixer"`, `lfoRouting->"lfo-routing"`, `export->"export"`, `preferences->"preferences"`; `open(anchor.rawValue)` is true and `pageID` equals the expected id.
  - `editorAnchorFollowsPanel`: `forEditor(tab:.sound, showingPitch:true, showingAlgorithm:false, fxShowsMaster:false) == .pitch`; `(.track, false, true, false) == .rhythm`; `(.track,false,false,false) == .track`; `(.sound,false,false,false) == .sound`; `(.fx,false,false,false) == .fx`; `(.fx,false,false,true) == .masterBus`; `(.sound,false,false,true) == .sound`.
  - `engineAnchorUsesEngineName`: `ManualAnchors.engine(FM2OpEngine()) == "engine-fm2op"`, `ManualAnchors.engine(VosimEngine()) == "engine-vosim"`.
  - `skeletonHasEverySlot`: every anchor named in the Rulings (pages, 14 engine sections from `SynthEngines.all`, 9 rhythm sections) is found by `ManualBook.locate`, and `ManualBook.locate("engine-quindartone") == nil`.
- [ ] **Step 2: Run** `swift test --filter ManualContextHelpTests` -- expected: build fails.
- [ ] **Step 3: Implement `ManualAnchor`, `ManualAnchors`, `ManualHelpButton`.**
- [ ] **Step 4: Page skeleton.** Each page file: `# <Title>` plus one paragraph `ManualBook.placeholder`. `rhythm` adds one `## <name> {#rhythm-...}` per mode in rhythm-menu order (Manual, Euclidean, Aksak, Phase, Polyrhythm, Drunk, Golomb, Fibonacci, Cellular), and `sound` one `## <picker name> {#engine-...}` per engine in `SynthEngines.all` order, each with the placeholder paragraph. Titles: About this manual, Getting started, The step grid, Track settings, Pitch, Rhythm generators, Sound, Track FX, Master bus, Mixer, LFO routing, Export, Presets and sessions, Preferences, Keyboard shortcuts.
- [ ] **Step 5: Place the buttons.**
  - `EditorPanel`: add `@State private var fxShowsMaster = false`; pass `$fxShowsMaster` to `FXPanel(showMaster:)`; after the `ForEach(EditorTab.trailingTabs ...)` in the tab-row `HStack` add `ManualHelpButton(anchor: .forEditor(tab: activeTab, showingPitch: showPitch && patternView.isTonalEngine(for: selectedTrack), showingAlgorithm: showAlgorithm, fxShowsMaster: fxShowsMaster))`.
  - `FXPanel`: `@State private var showMaster` -> `@Binding var showMaster: Bool`; behaviour otherwise unchanged (it still resets to false where it does today).
  - `MixerWindow`: `.toolbar { ToolbarItem(placement: .primaryAction) { ManualHelpButton(anchor: .mixer) } }` (toolbar, not an overlay, so it covers no strip).
  - `RoutingWindowView`: `.toolbar { ToolbarItem(placement: .primaryAction) { ManualHelpButton(anchor: .lfoRouting) } }` on the split view.
  - `ExportView`: wrap the `Text("EXPORT")` title in an `HStack` with the title centred and `ManualHelpButton(anchor: .export)` trailing (title stays visually centred: put the button in an `.overlay(alignment: .trailing)` of a full-width title row).
  - `PreferencesView`: `.overlay(alignment: .bottomTrailing) { ManualHelpButton(anchor: .preferences).padding(12) }` on the `TabView` (its own padding).
- [ ] **Step 6: Run** the filter, `ManualBookTests` (links/uniqueness still pass), `swift build`. `swift run` smoke check: each "?" opens the window at its page; the Preferences overlay covers no control on any of the six tabs and the Mixer toolbar button sits clear of the strips; the editor "?" changes target as tabs change and when FX switches to MASTER; the Export sheet's "?" opens the manual beside it.
- [ ] **Step 7: Update `docs/UI_GUIDELINES.md`**: under "Other panel layouts", a short paragraph for the manual window (reference `Window`, no Close button, why) and a "Context help" note: one quiet `ManualHelpButton` per surface, editor's follows the open panel, never a second one on the same screen.
- [ ] **Step 8: `xcodegen generate`; commit** `feat: context help buttons and manual page skeleton`.

### Writing tasks (Tasks 4, 4b, 5-8): shared instructions

Each writing task replaces the placeholder bodies of its pages, and only those pages. The implementer:
- Invokes the skills `fullstack-dev-skills:code-documenter` (page structure) and `design:ux-copy` (wording) before writing.
- Checks every fact against the code on this branch: the views listed in the task, their labels, tooltips (`.tooltip(...)`, engine `paramHelp`), ranges and defaults, and the "new" / "changed" lines of the DRAFT entry in `Sources/GroovyBox/Models/ReleaseNotes.swift` (a checklist of what exists, not a source of truth). Uses `docs/engines/*.md` for engine and algorithm character in one or two plain sentences (the science is item B's Part 2). Nothing that is not built; Loop-queue items that are not ticked are not mentioned.
- Writes plain user language: what a control does and when to use it. Control names in the case the UI shows them (VELOCITY, FOLLOW, RING OUT). No file names, types, code, param keys or internal engine ids in the text (the `{#engine-...}` anchors are markup, not text). No emojis. Short sections; tables only where they help (shortcuts, export options).
- Keeps every existing heading and `{#anchor}` from Task 3; may add `###` sub-headings without anchors, and `manual:` links to other pages' anchors (only anchors from the Rulings list).
- Runs `swift test --filter "ManualBookTests|ManualContextHelpTests"` (links resolve, anchors unique) and confirms `grep -c "being written" <its page files>` is 0.
- Commits with `docs:` (pages only; no `xcodegen` needed since no files are added).

### Task 4: Pages -- Getting started, Step grid, Track, Pitch

**Files:** Modify `GettingStartedPage.swift`, `GridPage.swift`, `TrackPage.swift`, `PitchPage.swift` in `Sources/GroovyBox/Manual/Pages/`.
**Read:** `ContentView.swift`, `Views/TransportToolbar.swift`, `Views/BPMControl.swift`, `Views/TapTempoButton.swift`, `Views/SequencerGrid.swift`, `Views/TrackRow.swift`, `Views/ChokeChip.swift`, `Views/TrackIdentityPopover.swift`, `Views/TrackPanel.swift`, `Views/PitchEditor.swift`, `Views/PatternCommands.swift`, `Views/FileCommands.swift`, `KeyboardNavigation.swift`, `Sequencer/GridPaging.swift`, `Sequencer/StepGesture.swift`, `Sequencer/BrushStroke.swift`, `Sequencer/Velocity.swift`, `docs/UI_GUIDELINES.md` (step grid, TRACK tab sections).

- [ ] **Step 1:** Getting started: play / stop, tempo and tap tempo, the whole transport toolbar (Groove style picker, master volume and output meter, the MOD button, open / save / export), the six tracks, opening the editor, a first pattern in a few numbered steps, where to go next (links).
- [ ] **Step 2:** Step grid: clicking and the brush (drag to paint or erase, across tracks; clicking a generated track turns it Manual; Phase edits its source), velocity (press-and-hold then drag, value shown, dimmer steps; Shift-click to hold steps), track length shown in the grid, pages and FOLLOW, mute / solo and track names / colours / choke chip as present in the row. Track cut / copy / paste / clear, Select All and undo / redo from the Edit menu. Link to Track settings for the VELOCITY knob and Rhythm generators > Manual for the transforms. The CAPCOM rename easter egg stays undocumented (here and on every page).
- [ ] **Step 3:** Track settings (TRACK tab): LENGTH 1-64, KEEP RUNNING / RESET AT MASTER, CHOKE groups, VELOCITY knob with held steps and the velocity curve (how softer steps sound, from `Velocity.swift`).
- [ ] **Step 4:** Pitch: when the PITCH tab appears (tonal engines), how notes per step work, how it relates to Tune on the Sound tab.
- [ ] **Step 5:** Verify as in the shared instructions; commit `docs: manual Part 1, getting started, grid and track`.

### Task 4b: Pages -- About, Keyboard shortcuts

**Files:** Modify `AboutPage.swift`, `KeyboardShortcutsPage.swift`.
**Read:** `GroovyBoxApp.swift` (Cmd-Shift-M Mixer, Cmd-Shift-L LFO Routing), `Views/HelpCommands.swift`, `Views/TransportToolbar.swift`, `Views/TapTempoButton.swift`, `Views/PatternCommands.swift`, `Views/FileCommands.swift`, `KeyboardNavigation.swift`, `Views/KnobView.swift` (arrow keys; Shift fine, Option coarse), `Views/Routing/AssignFocus.swift`, `Views/Routing/AssignmentBanner.swift`, `Views/TrackIdentityPopover.swift`.

- [ ] **Step 1:** About: beta status, what Part 1 covers (Part 2 is coming), how to report a gap (TestFlight feedback), one line on Help > What's New in Polytope, link to Getting started.
- [ ] **Step 2:** Keyboard shortcuts: one table per area (menus, transport, grid, knobs, LFO assign / Escape, rename popover) of every shortcut found in the files above, plus Option-Cmd-? for this manual. No CAPCOM.
- [ ] **Step 3:** Verify as in the shared instructions; commit `docs: manual Part 1, about and keyboard shortcuts`.

### Task 5: Page -- Rhythm generators

**Files:** Modify `RhythmPage.swift`.
**Read:** `Views/EditorPanel.swift` (rhythm menu, tooltips), `Views/AlgorithmControls/*.swift`, `Views/PatternToolbar.swift`, `Views/RollButtons.swift`, `RhythmGenerators/*.swift`, `docs/engines/RHYTHM_ALGORITHMS.md`.

- [ ] **Step 1:** Chapter intro: the RHYTHM menu and tab, generated vs Manual tracks, how a generator meets the track length, Mutate / Randomise / Back for patterns, the mini step lane (shown for Manual, Phase and Polyrhythm).
- [ ] **Step 2:** One section per mode, each: what it makes, its controls, when to use it. Manual covers FILL, SHIFT and TRANSFORM (Invert, Reverse, Invert To with the closed-into-open hi-hat example). Phase and Polyrhythm explain the two stems and their L/R panning.
- [ ] **Step 3:** Verify; commit `docs: manual Part 1, rhythm generators`.

### Task 6: Page -- Sound

**Files:** Modify `SoundPage.swift`.
**Read:** `Views/SoundEditor.swift`, `Views/SoundPresetMenu.swift`, `Views/RollButtons.swift`, `Views/KnobView.swift` (drag, double-click reset, keyboard), `Views/OverflowRow.swift`, `Views/EditorPanel.swift` (ENGINE menu), each engine in `SynthEngines/` (`defaultParams`, `paramRanges`, `discreteParams`, `paramHelp`, default track assignments in `SynthEngines.defaultEngines`), `docs/engines/SYNTH_ENGINES.md`.

- [ ] **Step 1:** Chapter intro: the ENGINE menu, knobs (drag, double-click to reset, keyboard), Tune on tonal engines, Mutate / Randomise / Back for sound, the SOUND preset menu, which engines are tonal (PITCH tab), which engine each track starts with.
- [ ] **Step 2:** One section per engine (14): one or two sentences on its character and good uses, then its knobs as a short list (name as shown, what it does). Do not mention the hidden easter-egg engine.
- [ ] **Step 3:** Verify; commit `docs: manual Part 1, sound engines`.

### Task 7: Pages -- Track FX, Master bus, Mixer, LFO routing

**Files:** Modify `FXPage.swift`, `MasterBusPage.swift`, `MixerPage.swift`, `LFORoutingPage.swift`.
**Read:** `Views/FX/*.swift`, `Views/DynamicsPanel.swift`, `Views/BypassedLook.swift`, `Views/Mixer/*.swift`, `Views/Routing/*.swift`, `Models/ModTarget.swift`, `docs/engines/FILTERS.md`, `DELAY_EFFECTS.md`, `REVERB_EFFECTS.md`, `MASTER_BUS_EFFECTS.md`, `docs/UI_GUIDELINES.md` (per-track vs master state).

- [ ] **Step 1:** Track FX: TRACK / MASTER views, BYPASS (what it acts on, stripes and balloon, not saved), filter models, crusher, stutter, delay and reverb choices in a sentence each.
- [ ] **Step 2:** Master bus: the master filter / crush / stutter and the chain in its fixed order (compressor, tape, transformer, valve, console bus, limiter), each in plain words.
- [ ] **Step 3:** Mixer: opening it (Cmd+Shift+M), level, pan, pan spread, mute / solo, meters, master strip.
- [ ] **Step 4:** LFO routing: opening it (Cmd+Shift+L), the four LFOs, shapes, rate and sync, BI / UNI, assign mode (green rings, Escape), binding amount and mute, what can be a target.
- [ ] **Step 5:** Verify; commit `docs: manual Part 1, FX, master bus, mixer and LFOs`.

### Task 8: Pages -- Export, Presets and sessions, Preferences

**Files:** Modify `ExportPage.swift`, `PresetsSessionsPage.swift`, `PreferencesPage.swift`.
**Read:** `Export/ExportView.swift`, `Export/ExportLength.swift`, `Export/ExportController.swift`, `Views/ExportStatusItem.swift`, `Views/FileCommands.swift`, `Views/TransportToolbar.swift`, `Models/SessionPersistence.swift`, `Models/StartupMode.swift`, `Models/GroovyPreset.swift`, `Models/SoundLibrary.swift`, `Views/PreferencesView.swift`, `Models/Preferences.swift`.

- [ ] **Step 1:** Export: TRACKS (mix and stems), FORMAT (WAV / AIFF / MIDI as present), LENGTH (Longest track, Full cycle and its 10-minute cap), REPEAT, MODE, BYPASS FX, TAIL (LOOP / RING OUT); background export with the progress bar, Cancel, Reveal in Finder, quitting during an export; failed-export alert. A table of the options.
- [ ] **Step 2:** Presets and sessions: Save / Open (Cmd+S, Cmd+O), New Pattern (Cmd+N), undo / redo, the session restored at launch per the startup preference, what a preset keeps, sound presets vs pattern presets.
- [ ] **Step 3:** Preferences: one short section per tab (General, Session, Tracks, Audio, Export, Accessibility) covering each setting as shown.
- [ ] **Step 4:** Verify; commit `docs: manual Part 1, export, presets and preferences`.

### Task 9: Completeness test and keeping the manual current

**Files:**
- Create: `Tests/GroovyBoxTests/ManualCompletenessTests.swift`
- Modify: `CLAUDE.md` (Conventions), `.claude/skills/next-item/SKILL.md` (docs step), `docs/testing.md` (coverage map), `README.md` (Features / Controls: Help > Polytope Manual), `Sources/GroovyBox/Models/ReleaseNotes.swift` (DRAFT `new` line), `docs/plans/2026-11-02-user-manual-design.md` (status line: item A built)

**Interfaces:**
- Consumes: `ManualBook.sectionIsEmpty`, `ManualBook.placeholder`, `ManualAnchors.engine`, `ManualAnchors.rhythm`, `ManualAnchor.allCases`, `SynthEngines.all`.

- [ ] **Step 1: Write the tests** (`@Suite("Manual completeness")`)
  - `everyEngineHasPart1Section`: for each engine in `SynthEngines.all`, `!sectionIsEmpty(ManualAnchors.engine(engine))`, and the section's page part is `.using`.
  - `everyRhythmModeHasPart1Section`: explicit list, one value per `RhythmMode` case (`.manual`, `.euclidean(EuclideanGenerator(k: 3, n: 16))`, `.aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 16))`, `.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 16, k2: 4, n2: 16))`, `.phase(PhaseGenerator(source: Array(repeating: false, count: 16), offset: 0))`, `.golomb(GolombGenerator(order: 5, totalSteps: 16))`, `.drunk(DrunkGenerator(density: 0.4, totalSteps: 16))`, `.fibonacci(FibonacciGenerator(totalSteps: 16))`, `.cellular(CellularGenerator(rule: 90, totalSteps: 16))`), count 9; each `!sectionIsEmpty(ManualAnchors.rhythm(mode))`. A test-local `func caseIndex(_ m: RhythmMode) -> Int` with an exhaustive `switch` (no `default`) returns 0...8; `Set(list.map(caseIndex)) == Set(0..<9)`, so a new mode fails to compile here until it gets an index and a list value.
  - `everyContextAnchorHasPart1Page`: for each `ManualAnchor.allCases`, `!sectionIsEmpty(anchor.rawValue)`.
  - `noPlaceholderLeft`: no page's `markdown` contains `ManualBook.placeholder` (message lists the pages).
  - `part1HasNoDeveloperText`: no `.using` page's `plainText` contains `.swift`, `SynthEngine`, `PatternView`, `Sources/`, or a param-key-like token matching `\b[a-z0-9]+_[a-z0-9_]+\b` (message lists the hits).
- [ ] **Step 2: Run** `swift test --filter ManualCompletenessTests` -- expected PASS after Tasks 4, 4b and 5-8 (FAIL names the missing page if one was skipped; fix the page, not the test).
- [ ] **Step 3: Docs.**
  - `CLAUDE.md` Conventions, one line: "Every user-visible feature updates the in-app manual (`Sources/GroovyBox/Manual/Pages/`, Part 1 in plain user language) in the same item; `ManualCompletenessTests` checks engines, rhythm modes and context-help anchors."
  - `next-item` SKILL.md docs-step line (line 32): add "the in-app manual pages (`Sources/GroovyBox/Manual/Pages/`) when users would notice the change" to the list.
  - `docs/testing.md`: coverage-map entries for the five Manual test suites.
  - `README.md`: one Features bullet for the manual and its Help menu shortcut.
  - `ReleaseNotes.swift` DRAFT `new`: "Polytope Manual (beta): Help > Polytope Manual (Option-Cmd-?) opens a searchable manual. The ? buttons in the editor, Mixer, LFO Routing, Export and Preferences open it at their chapter."
  - Design doc status line: "Item A built (plan `docs/plans/2026-11-02-user-manual-a-plan.md`)."
- [ ] **Step 4: Full gate:** `swift test` all green; run the `groovy-verify` skill (build, tests, Xcode project sync, emoji scan).
- [ ] **Step 5: Commit** `feat: manual completeness test, docs say keep it current`.
