# A shorter README -- design

Date: 2026-12-18. Status: implemented 2026-12-18 (plan: `docs/plans/2026-12-18-readme-compact-plan.md`). Source: user, 2026-12-18: "the README should be a quicker read, just to get you going"; move what is needed elsewhere and link to it.

## Goal

Someone landing on the repository knows within a minute what Polytope is, whether it runs on their Mac, and how to build and start it. Everything else is one link away.

Today it is 361 lines and about 4100 words: 35 feature bullets, the architecture, engine tables, the folder map and a controls table. Most of it has a better home already, and some copies have gone stale: it says Xcode 16+ (the build needs 26+), and it describes a two-slot pattern hand-off that is now a triple buffer.

## Approaches

| Approach | Trade-off |
|---|---|
| **Short README, details in the existing docs** (chosen) | One place per fact; readers follow a link for depth |
| Keep the text, fold it into collapsible sections | Looks shorter but stays long to maintain, and stale copies remain |
| Move everything to a new `docs/overview.md` | Nothing is lost, but it adds another copy of what the engine docs and manual say |

## The new README

At most 120 lines and 700 words, in this order:

1. Name and two sentences on what it is, plus the CI badge once `ci.yml` exists.
2. **What it does:** at most 8 one-line bullets (engines, rhythm algorithms, patterns and song mode, modulation, effects and master bus, recording and export, the in-app manual, no samples and no dependencies).
3. **Get started:** requirements (macOS 14+ to run, Xcode 26+ to build), clone, `swift run`, `swift test`.
4. **First steps:** about 5 lines: click steps, press play, pick an engine, turn a knob, open the manual.
5. **Naming:** two sentences, with a link to the full table.
6. **More:** a link list to the docs, `CONTRIBUTING.md` and the Codeberg mirror.
7. License and credits, as now.

## Where the rest goes

| Section today | New home |
|---|---|
| Feature details | The in-app manual and `docs/engines/`, which already cover them; a detail found in neither is added there |
| Naming table and rules | `CONTRIBUTING.md`, "Naming"; the pointers in `CLAUDE.md` and `CONTRIBUTING.md` follow |
| Architecture, pipeline, protocols | `docs/architecture.md`, which is newer; the stale copies are dropped |
| Rhythm algorithm table | `docs/engines/RHYTHM_ALGORITHMS.md` |
| Engine tables | `docs/engines/SYNTH_ENGINES.md` |
| About the Quindar Tone | `docs/engines/SYNTH_ENGINES.md`, as "Background" in the QuindarTone section. The README then no longer gives away the hidden engine |
| Project structure | `CONTRIBUTING.md`, replacing its shorter and older map |
| Controls table | The in-app manual (Keyboard Shortcuts and the Part 1 pages); a row it lacks is added there |

Before a section is removed, each fact in it is checked against its new home: present, added, or dropped as stale. The list goes in the commit body.

**Keeping it short:** `CLAUDE.md`, `CONTRIBUTING.md` and the `next-item` skill now ask for a README update with every feature, which is how it grew. That becomes: update the README only when what it says changes.

**Done when:** `README.md` is at most 120 lines and 700 words; every relative link and anchor in `README.md` and `CONTRIBUTING.md` resolves, and no file still points to a removed README section; the commit lists where each removed section went; the three instructions above are changed; manual tests and full suite green. Check: hand (read it once).

## Out of scope

Screenshots (they fit the companion website item in `TODO.md`), rewriting the docs that receive text beyond fitting it in, and moving `TODO.md` to GitHub issues.
