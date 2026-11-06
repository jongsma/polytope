# Polytope Manual (Beta), Item B: Part 2 In depth -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Part 2 of the in-app manual, "In depth": how each of the 14 user-visible synthesis engines works, each rhythm algorithm, the filter models, the delays, the reverbs and the master-bus chain, written for curious users, with the completeness test extended to require it.

**Architecture:** Item A built everything Part 2 needs: a Part 2 page is one Swift file under `Sources/GroovyBox/Manual/Pages/` (`extension ManualPage { static let x = ManualPage(id:part:.inDepth,title:markdown:) }`) plus one entry in `ManualBook.pages`. Task 1 lays down all Part 2 pages with their anchored headings and one true lead sentence per section, two anchor helpers, the extended completeness test and the Part 1 "How it works" links; Tasks 2-8 (7 split into 7a and 7b) rewrite `docs/engines/` into those fixed slots, each checked against the code; Task 9 measures the `chapterTitle` first-parse cost, fixes it if slow, and closes the docs.

**Tech Stack:** Swift 6, Swift Testing, the manual's Markdown subset (`ManualMarkdown`), sources of truth in `Sources/GroovyDSP` (C++ engines, filters) and `Sources/GroovyBox/DSP` (Swift delays, reverbs, master bus).

**Spec:** `docs/plans/2026-11-02-user-manual-design.md`, item B only (Goal 4, Goal 6 second half, Done when 3). Item A's plan, for the conventions already in place: `docs/plans/2026-11-02-user-manual-a-plan.md`.

## Global Constraints

- Shipped name "Polytope" in page text; never "GroovyBox".
- Part 2 is for curious users, not developers: no code, no file names, no type or function names, no param keys (`body_freq`); knobs are named as on screen, group first as on the Sound page (**BODY FREQ**), effect types as in their menus (EUCLID, BBD, BAND, PITCH, WGUIDE; FDN, SPRING, DIFF, GRAIN, PLATE, MODAL; SVF, LADDER, SCREAM, CLIP, DIODE).
- Formulas and references where they help; formulas as inline code or fenced code blocks, written with words and `x[n]` style indices, never underscores (the developer-text test bans `word_word`).
- Renderer subset only: headings `#`, `##`, `###` (optional ` {#anchor}`), paragraphs, `- ` bullets (not nested), `1. ` numbered lists, pipe tables with a separator row, fenced code, inline bold / italic / code / `[text](manual:anchor)` links. No `####`, blockquotes, `* ` bullets, nested lists, images, HTML or LaTeX (`$`).
- Where `docs/engines/` and the code disagree, the code wins. Sources of truth: `Sources/GroovyDSP/*.cpp|.h` for engines and the filter, `Sources/GroovyBox/DSP/*.swift` for delays, reverbs and the master bus, the `Views/FX` and `SynthEngines` files for on-screen names and ranges.
- `docs/engines/NEW_SYNTH_ENGINES.md` is proposals: never a source.
- QuindarTone and the CAPCOM easter egg are never mentioned (no "Quindar", "CAPCOM", "Apollo").
- Describe only what exists; no "coming soon" in Part 2.
- No emojis.
- Part 1 pages change only by the one "How it works" link per engine section, rhythm-mode section, and the FX FILTER / DELAY / REVERB and Master bus Signal flow sections.
- Commit prefixes: `test:` / `feat:` for code, `docs:` for pages; first line under 70 chars; trailers per the session.
- A new source file needs `xcodegen generate` and `GroovyBox.xcodeproj` committed in the same commit.
- Each writing task (2-8) first loads the skills `fullstack-dev-skills:code-documenter` and `design:ux-copy` via the Skill tool.

## Rulings

- Ruling: eight Part 2 pages, in this sidebar order after Part 1: `depth-drums` "Drum engines" (Pitch Sweep Drum, Dual Osc Noise, Metallic Partials, Layered Transient, Stochastic), `depth-physical` "Physical models" (Karplus Strong, Modal, Waveguide, Scanned), `depth-oscillators` "Oscillator engines" (FM2 Op, FM4 Op, Phase Dist, VOSIM, Pulsar), `depth-rhythm` "Rhythm algorithms", `depth-filters` "Filter models", `depth-delays` "Delays", `depth-reverbs` "Reverbs", `depth-master-bus` "The master-bus chain" — engines grouped by synthesis family so related models explain each other, one page per writing task, sidebar stays short — cost if wrong: moving a section between pages is cut and paste; anchors do not change.
- Ruling: no separate Part 2 intro page; each page opens with a short lead paragraph, and the About page's "What is here" describes Part 2 — YAGNI, the spec lists no intro — cost if wrong: one more page file and list entry.
- Ruling: anchors: engine sections `depth-engine-` + `engine.name.lowercased()` (`depth-engine-fm2op`), rhythm sections `"depth-" + ManualAnchors.rhythm(mode)` (`depth-rhythm-euclidean`), filter models `depth-filter-svf|ladder|scream`, delays `depth-delay-euclid|bbd|band|pitch|wguide`, reverbs `depth-reverb-fdn|spring|diff|grain|plate|modal`, master stages `depth-master-comp|tape|sat|valve|console|limiter` (the BUS stage is `console` because `depth-master-bus` is the page id) — derived from the engine type's `name` (CLAUDE.md gotcha) and from the exhaustive rhythm switch, so a new engine or mode gets its Part 2 anchor for free and fails the test until written — cost if wrong: renaming touches one helper and one page.
- Ruling: delay, reverb and filter types have no Swift enum (they are `Double` tags in the FX views), so the test lists their anchors explicitly — cost if wrong: a future delay or reverb type can ship without a Part 2 section; the CLAUDE.md convention line (Task 9) is the guard.
- Ruling: Task 1 writes one true lead sentence per section, paraphrased from the matching Part 1 section (already reviewed), never `ManualBook.placeholder` — keeps `noPlaceholderLeft` and the whole suite green after every task, and the skeleton invents no facts — cost if wrong: none; the writing tasks replace the leads.
- Ruling: section shape for engines, rhythm modes and effect types: the `##` anchored heading, a lead paragraph (what it models and what it sounds like), then `### How it works` (the signal path, as a numbered list or a text diagram in a fenced block), `### What the knobs do` (each knob mapped to the model), and optionally `### Background` (history, the papers or instruments it comes from, as plain citations: author, title, year) — one predictable shape across 40-odd sections helps readers compare — cost if wrong: headings are text.
- Ruling: each Part 2 engine and rhythm section links back to its Part 1 section with a closing paragraph `Knobs at a glance: [<Name>](manual:engine-<name>)` (rhythm: `Controls at a glance: [<Mode>](manual:rhythm-<mode>)`), written in Task 1 — both directions navigable; tested — cost if wrong: one line per section.
- Ruling: the Part 1 link is a paragraph reading exactly `[How it works](manual:<depth anchor>)`, placed as the last paragraph before the section's first `###` (or at its end when it has none) — one short, consistent link the spec allows — cost if wrong: copy change by search and replace.
- Ruling: length targets: engine 250-500 words, rhythm mode 120-350, filter model 300-600, delay or reverb type 180-400, master stage 200-450 — enough for "the science" without reprinting the developer docs (4,300 lines become roughly 1,500 lines of pages) — cost if wrong: the hand read asks for more or less.
- Ruling: CRUSH and STUTTER get no Part 2 sections; the master-bus page covers the chain's fixed order and the final soft clip, and refers to the filters page for the master FILTER — the spec names filters, delays, reverbs and the master-bus chain only — cost if wrong: two short sections later.
- Ruling: a fact the writer finds wrong in `docs/engines/` is fixed in that doc in the same task's commit when it is a one-line correction, and listed in the commit body otherwise — CLAUDE.md keeps `docs/engines/` in sync, but rewriting developer docs is not this item — cost if wrong: the developer docs stay stale where the fix was larger.
- Ruling: the `chapterTitle` measurement is a permanent test with a loose bound (see plan review 2) plus a printed number that decides the fix: if parsing the whole book takes over 16 ms (one frame), warm `ManualBook.pages` from `GroovyBoxApp.init()` with `Task.detached(priority: .utility) { _ = ManualBook.pages }` — a static `let` initialises once and thread-safely, so the first editor render then finds it parsed — cost if wrong: the first render of the editor stalls for the parse time once per launch.
- Ruling: Task 9 updates the About page ("A second part, In depth, is coming" becomes a description of Part 2), the CLAUDE.md manual convention line, `docs/testing.md`, `README.md`'s manual line and the spec's status line; `TODO.md` is ticked by the loop, not this plan — CLAUDE.md "update docs at the end of a design cycle" — cost if wrong: docs drift.

- Ruling (plan review 1): Task 1's tests only prove a section exists and is not empty, so the skeleton's one-sentence leads pass them; Task 9 adds the final-state test `part2SectionsAreWritten` (each anchored Part 2 engine, rhythm-mode and effect section has at least one `###` subheading and at least 100 plain-text words, 150 for engines). Task 1 alone is not Done when 3; Done when 3 is met only after Task 9 — an unwritten Part 2 must not ship green — cost if wrong: a short but complete section (for example a simple rhythm mode) fails at 100 words and has to grow a little.
- Ruling (plan review 2): no hard timing assert that can flake: the parse test takes the best of 5 runs, bounds it at 1 s, and prints the number; the 16 ms background-load decision is taken from `swift test --filter ManualBookTests` run alone, not from the full parallel suite — cost if wrong: a slow regression between 16 ms and 1 s goes unnoticed by the suite.
- Ruling (plan review 3): Task 1 adds `depthAnchorListsAreClean`: `depthChapters`, `filterDepth`, `delayDepth`, `reverbDepth` and `masterDepth` together hold no duplicates, and the section lists hold no page id; failures name the offending anchor — catches a collision like `depth-master-bus` before `anchorsAreUniqueInBook` would hide it behind a resolving page — cost if wrong: none.
- Ruling (plan review 5): each writing task's commit body carries a "Facts checked" table (claim, file:line) for every number or behaviour printed; Task 8 settles the "NY parallel mix" by grepping the master-bus code (`grep -rn -i "parallel\|wet\|mix" Sources/GroovyBox/DSP/BusCompressor.swift Sources/GroovyBox/DSP/MasterBusChain.swift`) and describes it only if the code has it, with the file:line in the table — a reviewer can recheck facts without re-reading the docs — cost if wrong: longer commit bodies.
- Ruling (plan review 6): FX's FILTER, DELAY and REVERB headings and Master bus's Signal flow heading have no anchors (checked: `FXPage.swift`, `MasterBusPage.swift`), and adding anchors would be a Part 1 change beyond the allowed links, so `part1LinksToPart2` checks those four links page-level (the link is somewhere on the page); engine and rhythm-mode links are checked section-level — cost if wrong: an FX link could sit in the wrong section; the hand read catches it.
- Ruling (plan review 8): Task 7 is split into 7a (delays) and 7b (reverbs), one page and one commit each; Task 5's example step rows are pinned by a committed test `rhythmExamplesMatchGenerators` in `ManualCompletenessTests` that runs each generator at the settings the page names and compares the rendered row with the fenced row text on `depth-rhythm` — cost if wrong: changing a generator's default output makes the test fail until the example is updated, which is the point.

## Review Focus

1. A number or behaviour in Part 2 (a range, a slope, a stage order, a voice count) that the code contradicts, because the writer trusted `docs/engines/`. The reader expects the manual to match what they hear. Pinned where testable: the master-bus stage order (Task 8 test); elsewhere each writing task's fact-check step lists the code files read, and the reviewer re-checks three numbers per task against the code.
2. A knob, menu item or type named in Part 2 that does not exist on screen (a developer name like "fold amount" for TONE FOLD). The reader looks for it and cannot find it. Pinned by the developer-text test (param keys) and by each writing task's "names as on screen" step against the Part 1 page.
3. Markdown outside the renderer subset (`####`, `>`, `* `, nested lists, `$...$`) shows as raw text. Pinned by `part2StaysInSubset` (Task 1).
4. The hidden QuindarTone / CAPCOM leaking into a page from `SYNTH_ENGINES.md`. Pinned by `noHiddenEngineMentioned` (Task 1).
5. Searching an engine name now also finds Part 2 pages; the reader expects the Part 1 page (the controls) first. Pinned by `searchListsPart1BeforePart2` (Task 1).

---

### Task 1: Part 2 skeleton, anchors, completeness test, Part 1 links

**Files:**
- Modify: `Sources/GroovyBox/Manual/ManualAnchor.swift` (extend `enum ManualAnchors`)
- Modify: `Sources/GroovyBox/Manual/ManualBook.swift` (`pages` list)
- Create: `Sources/GroovyBox/Manual/Pages/DepthDrumsPage.swift`, `DepthPhysicalPage.swift`, `DepthOscillatorsPage.swift`, `DepthRhythmPage.swift`, `DepthFiltersPage.swift`, `DepthDelaysPage.swift`, `DepthReverbsPage.swift`, `DepthMasterBusPage.swift`
- Modify: `Sources/GroovyBox/Manual/Pages/SoundPage.swift`, `RhythmPage.swift`, `FXPage.swift`, `MasterBusPage.swift` (links only)
- Modify: `GroovyBox.xcodeproj` (via `xcodegen generate`)
- Test: `Tests/GroovyBoxTests/ManualCompletenessTests.swift`, `Tests/GroovyBoxTests/ManualSearchTests.swift`

**Interfaces:**
- Produces, in `enum ManualAnchors`:
  - `static func engineDepth(_ engine: any SynthEngine) -> String` returns `"depth-engine-" + engine.name.lowercased()`
  - `static func rhythmDepth(_ mode: RhythmMode) -> String` returns `"depth-" + rhythm(mode)`
  - `static let filterDepth = ["depth-filter-svf", "depth-filter-ladder", "depth-filter-scream"]`
  - `static let delayDepth = ["depth-delay-euclid", "depth-delay-bbd", "depth-delay-band", "depth-delay-pitch", "depth-delay-wguide"]`
  - `static let reverbDepth = ["depth-reverb-fdn", "depth-reverb-spring", "depth-reverb-diff", "depth-reverb-grain", "depth-reverb-plate", "depth-reverb-modal"]`
  - `static let masterDepth = ["depth-master-comp", "depth-master-tape", "depth-master-sat", "depth-master-valve", "depth-master-console", "depth-master-limiter"]` (signal-flow order)
  - `static let depthChapters = ["depth-filters", "depth-delays", "depth-reverbs", "depth-master-bus"]`
- Produces page statics `ManualPage.depthDrums`, `.depthPhysical`, `.depthOscillators`, `.depthRhythm`, `.depthFilters`, `.depthDelays`, `.depthReverbs`, `.depthMasterBus`, ids and titles as in the Rulings, `part: .inDepth`, appended to `ManualBook.pages` in that order after `.keyboardShortcuts`.

- [ ] **Step 1: Write the failing tests** in `ManualCompletenessTests`:
  - Move the nine-mode list into `private static let allModes: [RhythmMode]` (keep the `caseIndex` exhaustive switch and its `count == 9` / covers `0..<9` checks) and use it in both rhythm tests.
  - `private func part(of anchor: String) -> ManualPart?` (locate, then page part) and `private func rawText(_ blocks: [ManualBlock]) -> String` (heading, paragraph, list items, table cells and code joined with newlines, Markdown kept) as test helpers.
  - `everyEngineHasPart2Section`: for each `SynthEngines.all`, `!ManualBook.sectionIsEmpty(ManualAnchors.engineDepth(e))` and `part(of:) == .inDepth`.
  - `everyRhythmModeHasPart2Section`: same over `allModes` with `rhythmDepth`.
  - `everyEffectChapterHasPart2Section`: same over `depthChapters + filterDepth + delayDepth + reverbDepth + masterDepth`.
  - `part1LinksToPart2`: for each engine, `ManualMarkdown.linkTargets(rawText(sectionBlocks(engine(e))!))` contains `engineDepth(e)`; same for each mode; FX's FILTER, DELAY, REVERB and Master bus's Signal flow headings carry no anchors, so these four are checked page-level (stated in the test's comment, per plan review 6): `linkTargets(ManualPage.fx.markdown)` contains `depth-filters`, `depth-delays`, `depth-reverbs`, and `linkTargets(ManualPage.masterBus.markdown)` contains `depth-master-bus`.
  - `part2LinksBackToPart1`: each `engineDepth(e)` section links to `engine(e)`; each `rhythmDepth(m)` section links to `rhythm(m)`.
  - `part2HasNoDeveloperText`: as `part1HasNoDeveloperText` but over `.inDepth` pages, banned list `[".swift", ".cpp", "Sources/", "GroovyDSP", "SynthEngine", "PatternView", "gdsp"]` plus the same `word_word` regex.
  - `part2StaysInSubset`: no line of an `.inDepth` page's `markdown`, trimmed of leading spaces and outside fenced code, starts with `####`, `>`, `* `, or contains `$`; no line outside fenced code starts with whitespace followed by `- ` or a digit and `. ` (a nested list; the page literals' indentation is stripped by Swift, so list items start at column 0).
  - `noHiddenEngineMentioned`: no page's `plainText`, lowercased, contains `quindar`, `capcom` or `apollo`.
  - `depthAnchorListsAreClean`: `depthChapters + filterDepth + delayDepth + reverbDepth + masterDepth` has no duplicate (report each duplicate by name), and no anchor in `filterDepth + delayDepth + reverbDepth + masterDepth` equals a `ManualBook.pages` id (report by name).
  - `masterStagesInSignalOrder`: the anchored headings on `depth-master-bus`, filtered to `masterDepth`, equal `masterDepth` in order.
  - In `ManualSearchTests`, `searchListsPart1BeforePart2`: `ManualSearch.results(for: "Karplus", in: ManualBook.pages).first?.id == "sound"`, and the results contain `depth-physical`; and `depthAnchorPrefixIsNotSearchable`: `results(for: "depth-")` is empty.

- [ ] **Step 2: Run to verify they fail**
  Run: `swift test --filter "ManualCompletenessTests|ManualSearchTests"`
  Expected: compile failure on `engineDepth` / `rhythmDepth` / the lists.

- [ ] **Step 3: Add the `ManualAnchors` members** listed under Interfaces.

- [ ] **Step 4: Create the eight page files.** Each: `# <Title>`, a one-paragraph lead, then the `##` sections with anchors in the order given in the Rulings (engines in the listed order; rhythm modes in `allModes` order with headings Manual, Euclidean, Aksak, Polyrhythm, Phase, Golomb, Drunk Drummer, Fibonacci, Cellular automaton; filters SVF, LADDER, SCREAM; delays and reverbs in menu order; master stages Compressor, Tape, Transformer (SAT), Valve, Console bus (BUS), Limiter, then an unanchored `## The final clip`). Each anchored section gets one lead sentence paraphrased from its Part 1 section (no new facts) and, for engines and modes, the back link paragraph from the Rulings. Also an unanchored `## Rotation` and `## Two stems and timbre drift` on the rhythm page, each with one sentence from Part 1.

- [ ] **Step 5: Register the pages** in `ManualBook.pages` after `.keyboardShortcuts`.

- [ ] **Step 6: Add the Part 1 links** (`[How it works](manual:...)` per the Ruling) to the 14 engine sections, the 9 mode sections, FX's FILTER (`depth-filters`), DELAY (`depth-delays`), REVERB (`depth-reverbs`) and Master bus's Signal flow (`depth-master-bus`). No other Part 1 change.

- [ ] **Step 7: Regenerate the Xcode project**
  Run: `xcodegen generate && git status --short GroovyBox.xcodeproj`
  Expected: `project.pbxproj` modified with the eight new files.

- [ ] **Step 8: Run the manual tests and the full suite**
  Run: `swift test --filter Manual` then `swift test`
  Expected: all pass, including `anchorsAreUniqueInBook`, `everyLinkResolves`, `noPlaceholderLeft`. This is not Done when 3 yet: `part2SectionsAreWritten` (Task 9) is the final-state gate.

- [ ] **Step 9: Commit**
  `git add Sources/GroovyBox/Manual Tests/GroovyBoxTests/ManualCompletenessTests.swift Tests/GroovyBoxTests/ManualSearchTests.swift GroovyBox.xcodeproj`
  `git commit -m "test: require Part 2 In depth sections in the manual"`

---

### Writing tasks 2-8 (incl. 7a, 7b): shared steps

Each writing task owns one or two page files from Task 1 and rewrites only their sections (lead sentences and section text; anchors, headings order and back links stay). Every writing task runs these steps; the task blocks below give the sources and the specifics.

- [ ] **W1: Load skills**: `fullstack-dev-skills:code-documenter` (structure) and `design:ux-copy` (wording), via the Skill tool.
- [ ] **W2: Read the sources**: the listed `docs/engines/` sections, then the listed code. For each section, note every number and claim you will print (ranges, slopes, counts, orders, curves) and the code line that confirms it. Read the Part 1 section for the on-screen knob names.
- [ ] **W3: Write** each section to the section-shape and length Rulings and the Global Constraints. Explain the model before the knobs. Prefer one formula or one text diagram per section that earns its place over many.
- [ ] **W4: Fix `docs/engines/`** one-line factual errors found in W2 (per the Ruling); list larger ones for the commit body.
- [ ] **W5: Verify**: `swift test --filter Manual` passes; `grep -n "Quindar\|_" <page files>` shows no underscores outside fenced code and no Quindar.
- [ ] **W6: Commit** with `docs: ` prefix, the page files plus any `docs/engines/` fixes; the commit body carries a "Facts checked" table, one row per printed number or behaviour (claim | file:line), and lists any `docs/engines/` disagreements left.

### Task 2: Drum engines

**Files:** Modify `Sources/GroovyBox/Manual/Pages/DepthDrumsPage.swift`; maybe `docs/engines/SYNTH_ENGINES.md`.
**Sources:** `SYNTH_ENGINES.md` sections Kick, Snare, HiHat / Open Hat, Clap, Stochastic, "Streamed engines" and "Shared DSP Primitives" (skip Quindar). Code: `Sources/GroovyDSP/PitchSweepDrum.*`, `DualOscNoise.*`, `MetallicPartials.*`, `LayeredTransient.*`, `Stochastic.*`, `EngineTable.cpp` (ranges), `DSPCore.h`.
**Specifics:** the page lead explains, once for all engines, that every hit is synthesised live, that noise is seeded so a hit is repeatable, and that each voice is level-calibrated before its saturation so DRIVE changes character, not loudness. Stochastic's Background cites Xenakis, *Formalized Music* (1971) and GENDYN.
- [ ] Steps W1-W6. Commit: `docs: manual In depth, drum engines`

### Task 3: Physical models

**Files:** Modify `DepthPhysicalPage.swift`; maybe `SYNTH_ENGINES.md`.
**Sources:** `SYNTH_ENGINES.md` KarplusStrong, Modal, Waveguide, Scanned. Code: `Sources/GroovyDSP/KarplusStrong.*`, `Modal.*`, `Waveguide.*`, `Scanned.*`, `EngineTable.cpp`.
**Specifics:** explain TUNE once in the page lead (semitone offset on the note from the PITCH tab; no-note steps play C2). Karplus Strong explains why its in-loop drive cannot make the string self-sustain (slope at most 1). Waveguide is the quality benchmark of the app: say it is the most detailed model, not that it is "best". Backgrounds: Karplus and Strong (1983), Jaffe and Smith (1983), Smith on digital waveguides (1992), Verplank, Mathews and Shaw on scanned synthesis (2000).
- [ ] Steps W1-W6. Commit: `docs: manual In depth, physical models`

### Task 4: Oscillator engines

**Files:** Modify `DepthOscillatorsPage.swift`; maybe `SYNTH_ENGINES.md`.
**Sources:** `SYNTH_ENGINES.md` FM2Op, FM4Op, PhaseDist, VOSIM, Pulsar. Code: `Sources/GroovyDSP/FM.*`, `PhaseDist.*`, `Vosim.*`, `Pulsar.*`, `EngineTable.cpp`.
**Specifics:** FM2 Op and FM4 Op share one explanation of modulation index and ratio; the FM4 Op section covers its algorithms as a table (from the code's algorithm list) and says FM2 Op is kept as the lighter choice. Backgrounds: Chowning (1973), Casio CZ phase distortion (1984), Kaegi and Tempelaars on VOSIM (1978), Roads, *Microsound* (2001) for pulsars.
- [ ] Steps W1-W6. Commit: `docs: manual In depth, oscillator engines`

### Task 5: Rhythm algorithms

**Files:** Modify `DepthRhythmPage.swift`; maybe `docs/engines/RHYTHM_ALGORITHMS.md`.
**Sources:** `RHYTHM_ALGORITHMS.md` whole. Code: `Sources/GroovyBox/RhythmGenerators/*.swift`, `Sources/GroovyBox/DSP/TimbreDrift.swift`.
**Specifics:** each mode shows one worked example as a text step row in a fenced block (`x . . x . . x .`), at settings the text names (for example "Euclidean, 3 hits over 8 steps"). Each example is pinned by the committed test `rhythmExamplesMatchGenerators` in `ManualCompletenessTests`: for each mode (Manual excluded) it builds the generator at the named settings, renders its row as `x` / `.` separated by spaces, and expects that exact string inside a fenced block in the mode's `depth-rhythm-*` section. Generators with randomness (Drunk) use the seed the test fixes, or, if the generator takes no seed, the example is marked in the text as one possible result and the test checks only its length and hit count. Write the test first, watch it fail, then write the rows. Add `Tests/GroovyBoxTests/ManualCompletenessTests.swift` to the commit. Backgrounds: Toussaint, "The Euclidean Algorithm Generates Traditional Musical Rhythms" (2005), Bjorklund (2003); Reich, *Piano Phase* (1967); Golomb rulers; Wolfram's elementary cellular automata (1983). The rotation and two-stem sections replace their lead sentences with full text.
- [ ] Steps W1-W6. Commit: `docs: manual In depth, rhythm algorithms` (includes the example test)

### Task 6: Filter models

**Files:** Modify `DepthFiltersPage.swift`; maybe `docs/engines/FILTERS.md`.
**Sources:** `FILTERS.md` sections Overview, SVF model, Ladder model (structure, RES, self-oscillation, breathing resonance, thermal sag, BASS, types by pole mix), SCREAM model (CLIP, DIODE, top-of-RES stage, RES law, character), SVF at 24 dB, Switching. Skip its CPU, tests, migration and planned sections. Code: `Sources/GroovyDSP/Filter.*`, `Ladder.*`, `Scream.*`, `Sources/GroovyBox/Sequencer/FilterBank.swift`, `Views/FX/TrackFXSections.swift` (names and ranges).
**Specifics:** the page lead covers what FREQ, RES, DRIVE, SLOPE and TYPE mean in every model, the per-sample coefficient ramp (why sweeps do not crackle) and the crossfade on MODEL / SLOPE / TYPE changes; SCREAM has `###` subsections for CLIP and DIODE inside its `##`. Backgrounds: Chamberlin / Simper SVF, Moog ladder (Moog 1965 patent, Huovilainen 2004), Sallen and Key (1955), the diode ladder of the EMS / Roland TB-303 lineage (only as the code describes it).
- [ ] Steps W1-W6. Commit: `docs: manual In depth, filter models`

### Task 7a: Delays

**Files:** Modify `DepthDelaysPage.swift`; maybe `docs/engines/DELAY_EFFECTS.md`.
**Sources:** `DELAY_EFFECTS.md` effect sections and "Shared Architecture Notes" (send gate). Code: `Sources/GroovyBox/DSP/EuclideanDelay.swift`, `BBDDelay.swift`, `PerBandDelay.swift`, `PitchShiftDelay.swift`, `WaveguideDelay.swift`, `DelayEffect.swift`, `DelayDivisions.swift`, `FXSendGate.swift`; names from `Views/FX/DelaySection.swift`.
**Specifics:** the page lead explains feedback, wet / dry MIX and SYNC note values once. BBD names its CHIP choices as the menu does. Backgrounds: bucket-brigade chips (Sangster, Philips, 1969), Toussaint for the Euclidean tap grid, Smith on waveguide networks.
- [ ] Steps W1-W6. Commit: `docs: manual In depth, delays`

### Task 7b: Reverbs

**Files:** Modify `DepthReverbsPage.swift`; maybe `docs/engines/REVERB_EFFECTS.md`.
**Sources:** `REVERB_EFFECTS.md` effect sections and "Shared Architecture Notes". Code: `Sources/GroovyBox/DSP/FDNReverb.swift`, `SpringReverb.swift`, `DiffusionReverb.swift`, `GranularReverb.swift`, `PlateReverb.swift`, `ModalReverb.swift`, `ReverbEffect.swift`, `ReverbPrimes.swift`, `FXSendGate.swift`; names from `Views/FX/ReverbSection.swift`.
**Specifics:** the page lead explains MIX, DECAY, DAMP, LOCUT and HICUT once. Backgrounds: Schroeder (1962), Jot and Chaigne FDN (1991), Dattorro, "Effect Design Part 1" (1997), Parker / Välimäki spring dispersion (2010s), Roads on granular.
- [ ] Steps W1-W6. Commit: `docs: manual In depth, reverbs`

### Task 8: The master-bus chain

**Files:** Modify `DepthMasterBusPage.swift`; maybe `docs/engines/MASTER_BUS_EFFECTS.md`.
**Sources:** `MASTER_BUS_EFFECTS.md` sections 1-5 and "Chain-wide reset() on un-bypass" (as "switching a stage on starts it clean"); skip "Implementation Priority", "New DSP Primitives", "Implementation Notes". Code: `Sources/GroovyBox/DSP/MasterBusChain.swift`, `BusCompressor.swift`, `TapeMachine.swift`, `TransformerSaturation.swift`, `ValveAmplifier.swift`, `ConsoleBusAccumulation.swift`, `BusLimiter.swift`, `DSPSaturation.swift`, `WaveshaperOversampler.swift`, and the soft clip in `Sequencer/SequencerCallback.swift`.
**Specifics:** the page lead gives the chain as a text diagram (FILTER, CRUSH, STUTTER -> COMP -> TAPE -> SAT -> VALVE -> BUS -> LIM -> final clip) and why the order is fixed; the master FILTER points to [Filter models](manual:depth-filters). Headings keep the Task 1 order (the `masterStagesInSignalOrder` test). Settle the "NY parallel mix" by grep, not by hedging: `grep -rn -i "parallel\|dry\|wet\|mix" Sources/GroovyBox/DSP/BusCompressor.swift Sources/GroovyBox/DSP/MasterBusChain.swift`. If the code blends the compressed and dry signal, describe it under Compressor with its on-screen knob and cite file:line in the Facts checked table; if it does not, leave it out and record "NY parallel mix: not in code" in the table. Backgrounds: SSL bus compressor, Jiles-Atherton hysteresis for tape, triode transfer curves.
- [ ] Steps W1-W6. Commit: `docs: manual In depth, master-bus chain`

### Task 9: Part 2 written gate, measure chapterTitle, close the docs

**Files:**
- Test: `Tests/GroovyBoxTests/ManualBookTests.swift`, `Tests/GroovyBoxTests/ManualCompletenessTests.swift`
- Maybe modify: `Sources/GroovyBox/GroovyBoxApp.swift`
- Modify: `Sources/GroovyBox/Manual/Pages/AboutPage.swift`, `CLAUDE.md` (manual convention line), `docs/testing.md` (Manual rows), `README.md` (manual feature line), `docs/plans/2026-11-02-user-manual-design.md` (status line)

- [ ] **Step 1: Write the final-state test** `part2SectionsAreWritten` in `ManualCompletenessTests`: for every anchor in `SynthEngines.all.map(engineDepth)`, `allModes.map(rhythmDepth)`, `filterDepth`, `delayDepth`, `reverbDepth` and `masterDepth`, the section's blocks (`ManualBook.sectionBlocks`) contain at least one level-3 heading, and `ManualMarkdown.plainText(blocks)` split on whitespace has at least 150 words for engine anchors and 100 for all others; the failure message names the anchor and its count. Keep Task 1's tests as they are. This test is the Done when 3 gate.
- [ ] **Step 2: Run it**
  Run: `swift test --filter ManualCompletenessTests.part2SectionsAreWritten`
  Expected: PASS (Tasks 2-8 are in). A failure names a section the writing tasks left short: send it back to that task's page, do not lower the bound.
- [ ] **Step 3: Write the timing test** `wholeBookParsesQuickly` in `ManualBookTests`: with `ContinuousClock().measure`, 5 times re-create every page of `ManualBook.pages` (`ManualPage(id:part:title:markdown:)`, which parses) and call `chapterTitle` on every `ManualAnchor.allCases`; take the best of the 5; `print` it; `#expect(best < .seconds(1))`.
- [ ] **Step 4: Measure alone**
  Run: `swift test --filter ManualBookTests`
  Expected: PASS; note the printed best time. The decision below uses this run, not the full suite.
- [ ] **Step 5: Fix if slow.** If the best time is over 16 ms, add to the end of `GroovyBoxApp.init()`: `Task.detached(priority: .utility) { _ = ManualBook.pages }` with a one-line comment (load the manual off the main thread so the editor's "?" tooltip does not parse it on first render). If 16 ms or less, change nothing and record the number in the commit body.
- [ ] **Step 6: Update the docs.** About page "What is here": replace the "is coming" paragraph with a description of **In depth** (engines by family, rhythm algorithms, filter models, delays, reverbs, master-bus chain; for the curious; each Part 1 engine and mode links to it with "How it works"). CLAUDE.md line on the manual: add "Part 2 In depth for every engine, rhythm mode, filter model, delay, reverb and master stage (`ManualAnchors.*Depth`)". `docs/testing.md`: extend the `ManualCompletenessTests` row (or add it if missing) and the `ManualSearchTests` / `ManualBookTests` rows with the new tests. README manual line: mention Part 2. Spec status line: "item B built (plan `docs/plans/2026-11-03-user-manual-b-plan.md`)".
- [ ] **Step 7: Run the gate**
  Run: `swift test` (and `xcodegen generate && git diff --exit-code GroovyBox.xcodeproj`)
  Expected: all pass; no project diff.
- [ ] **Step 8: Commit**
  `git commit -m "test: gate Part 2 as written, time the manual parse"` (or `feat:` if Step 3 changed the app), listing the measured times in the body.
