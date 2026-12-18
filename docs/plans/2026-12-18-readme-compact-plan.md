# Shorter README -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A README of at most 120 lines and 700 words that gets a reader started; every fact it loses has a home elsewhere or is dropped as stale on purpose.

**Architecture:** Task 1 checks every fact in the old README against its new home and adds what is missing there. Task 2 replaces the README, moves the pointers and changes the instructions that made it grow.

**Tech Stack:** Markdown, the in-app manual pages (Swift string literals), Swift Testing.

**Spec:** `docs/plans/2026-12-18-readme-compact-design.md`

## Global Constraints

- `README.md`: at most 120 lines and 700 words (`wc -l`, `wc -w`).
- One place per fact. Nothing is added to a doc that already says it; a stale README claim is corrected in no new place, only dropped.
- The code decides what is true, not the old README: check a doubtful claim in `Sources/`.
- The in-app manual is for users: plain language, the Markdown subset its renderer supports (`ManualCompletenessTests`), and no mention of the hidden engine (`noHiddenEngineMentioned`). The new README does not mention it either.
- "Polytope" for users, "GroovyBox" in code. No emojis. Files under `docs/plans/` other than this item's own are history and stay as they are.
- No code changes other than manual page text.
- Never push. End commit messages with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Rulings

- **R-1.** The link check is a one-off script run from the scratch directory, not a new test: the design asks that the links resolve now, and a permanent check would be a new feature. Cost if wrong: a link can break later unseen.
- **R-2.** `CONTRIBUTING.md` gets the full folder map from the README and loses its own shorter one, as the design says, although that makes it longer. Cost: none.

## Review Focus

- A fact that lived only in the README and is now nowhere.
- A README claim copied to a doc although the code says otherwise.
- A link or anchor that looks right but does not resolve (GitHub lowercases headings, drops punctuation, turns spaces into hyphens).
- Text that gives away the hidden engine to users.
- The First steps not matching the app (labels, shortcuts, the editor's tabs).

---

### Task 1: Give every fact a home

**Files:**
- Read: `README.md` (all of it), `docs/architecture.md`, `docs/engines/*.md`, `docs/TESTFLIGHT.md`, `Sources/GroovyBox/Manual/Pages/*.swift`
- Modify: `CONTRIBUTING.md`, `docs/engines/SYNTH_ENGINES.md`, and only where a fact is missing `docs/engines/*.md`, `docs/architecture.md`, `Sources/GroovyBox/Manual/Pages/*.swift`
- Do not modify `README.md` in this task.

**Interfaces:**
- Produces: heading `## Naming` in `CONTRIBUTING.md` (anchor `#naming`), and the fact list in the report, which Task 2 uses for the commit body.

- [ ] **Step 1: Fact list.** Split every section of the README (Features bullets, Naming, Getting Started, Architecture, protocols and tables, Synthesis Engines, Quindar, Project Structure, Controls rows) into single facts. For each: the fact, its new home (file and heading), and one of *present*, *added*, *stale* (with what the code says, file and line) or *dropped* (with the reason, for example marketing wording). A row or bullet with several facts gets several lines.
- [ ] **Step 2: `CONTRIBUTING.md`.** Replace "A note on names" by a section `## Naming` right after the introduction, with the README's table, rule of thumb and the pointer to `docs/TESTFLIGHT.md` ("Why Polytope"). Replace the code block in "Project Structure" by the README's folder map and its introduction line; check the folders it names against the tree and correct what is off.
- [ ] **Step 3: `SYNTH_ENGINES.md`.** In the QuindarTone section add `**Background:**` with the README's text about the tones, after the Technique paragraph.
- [ ] **Step 4:** Add the *added* facts at the place where a reader of that doc or manual page would look, in that text's own style, one or two sentences each.
- [ ] **Step 5:** `swift test --filter "Manual"`. Expected: PASS. Commit: `docs: homes for what leaves the README`.

### Task 2: The short README

**Files:**
- Modify: `README.md` (replaced), `CLAUDE.md` (the line "Full table: README.md "Naming"", the conventions line about updating markdown after a design cycle), `CONTRIBUTING.md` ("4. Finishing", first bullet), `TODO.md` (the pointer to README "Naming" in the App Store Connect line; not the Loop queue), `docs/plans/2026-12-18-readme-compact-design.md` (status line)
- The controller changes `.claude/skills/next-item/SKILL.md` line 33 (protected file), not the implementer: "README" becomes "`README.md` (only when what it says changes)".

- [ ] **Step 1: Replace `README.md`** with the text under "README text" below, exactly. First check each statement against the app and the code: the counts (14 engines in the picker, 8 algorithms, 5 delays, 6 reverbs, 16 patterns, 4 LFOs, 4 envelopes), the export formats, the labels SOUND, ENGINE and RHYTHM, the manual's menu item and shortcut. If one is wrong, correct it in the same style and name it in the report.
- [ ] **Step 2: Instructions.** Two lines: in `CLAUDE.md` "When finishing a design cycle, update relevant markdown (TODO.md and any engine doc under `docs/engines/`; README.md only when what it says changes)."; in `CONTRIBUTING.md` "4. Finishing" the words "`README.md` (features)" become "`README.md` (only when what it says changes)". In `CLAUDE.md` the naming pointer becomes `CONTRIBUTING.md` "Naming".
- [ ] **Step 3: Pointers.** `grep -rn -i "readme"` over the repository outside `docs/plans/` and `.build`: nothing points to a removed README section.
- [ ] **Step 4: Links.** A script in the scratch directory checks every relative link and anchor in `README.md` and `CONTRIBUTING.md`: the file exists, and an anchor equals a heading of the target in GitHub's form. First prove the script: it must report a planted broken file link and a planted broken anchor. Expected on the real files: no broken link.
- [ ] **Step 5:** `wc -l -w README.md`. Expected: at most 120 lines and 700 words.
- [ ] **Step 6:** `swift test`. Expected: PASS. Then set the design's status to implemented with this plan's path. Commit: `docs: a shorter README`. The body holds a table with each removed README section and its new home, and below it every fact the list of Task 1 marks added, stale or dropped (short, grouped; the list is in Task 1's report).

#### README text

````markdown
# Polytope

[![CI](https://github.com/jongsma/polytope/actions/workflows/ci.yml/badge.svg)](https://github.com/jongsma/polytope/actions/workflows/ci.yml)

Polytope is a drum machine and synthesizer for the Mac. Every sound is synthesized while you play: there are no samples and no loops.

## What it does

- **14 synth engines**, from an analog-style kick to plucked strings, FM and Xenakis-style noise. Any engine runs on any of the six tracks.
- **8 rhythm algorithms** that write patterns for you, such as Euclidean, Aksak and Cellular Automaton. Or click the steps yourself.
- **16 patterns per session**, and a song mode to chain them.
- **4 LFOs and 4 trigger envelopes** that move almost any knob.
- **Effects per track:** filter, crusher, stutter, 5 delays and 6 reverbs, plus a master bus with tape, valve and a limiter.
- **Live recording**, and export to WAV or AIFF (the mix, or one file per track) and MIDI.
- **A searchable manual** inside the app.

## Get started

You need macOS 14 or newer to run Polytope, and [Xcode](https://developer.apple.com/xcode/) 26 or newer to build it. Open Xcode once after installing it. There are no other dependencies.

```bash
git clone https://github.com/jongsma/polytope.git
cd polytope
swift run       # builds and starts the app; the first build takes a while
swift test      # optional: runs the test suite
```

## First steps

1. Press Space to start. You hear nothing until you add steps.
2. Click steps 1, 5, 9 and 13 in the KICK row, then drag across the HIHAT row to paint a run of steps.
3. Click the name KICK to open the editor, choose SOUND and turn a knob.
4. In the row under the tabs, pick another engine from the ENGINE menu, or let an algorithm from the RHYTHM menu rewrite the track's steps.
5. Open the manual with Help > Polytope Manual (Option-Cmd-?).

## Naming

The app is called Polytope; the code still carries its old name, GroovyBox. [Which name goes where](CONTRIBUTING.md#naming) is in the contributing guide.

## More

- [Contributing](CONTRIBUTING.md): workflow, code style, folder map
- [Architecture](docs/architecture.md): how the audio engine works
- [Synth engines](docs/engines/SYNTH_ENGINES.md) and [rhythm algorithms](docs/engines/RHYTHM_ALGORITHMS.md)
- [Track effects](docs/engines/TRACK_FX.md), [master bus](docs/engines/MASTER_BUS_EFFECTS.md) and [modulation](docs/engines/MODULATION.md)
- [Testing](docs/testing.md) and [UI guidelines](docs/UI_GUIDELINES.md)
- [To do](TODO.md): what is planned
- [Mirror on Codeberg](https://codeberg.org/jongsma/polytope), read-only

## License

GNU General Public License v3 -- see [LICENSE](LICENSE). Copyright (c) 2026 Klaas-Jan Jongsma and Tonie van der Loon. Third-party notices: [NOTICE](NOTICE).

## Credits

Made by **Klaas-Jan Jongsma** and **Tonie van der Loon**.

Started as a Swift port of [Groovy Box](https://codeberg.org/tonefreak/groovy-box) (ToneFreak Digital, MIT); since rewritten.
````
