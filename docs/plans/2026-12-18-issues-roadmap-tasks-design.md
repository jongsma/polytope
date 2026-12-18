# Backlog in GitHub issues, queue in TASKS.md -- design

Date: 2026-12-18. Status: approved 2026-12-18. Source: user, 2026-12-18, after the move to GitHub: "rebrand the TODO to issues and milestones and then use a task list for the loop queue".

## Goal

The backlog lives where people can follow, report and discuss it, and `TODO.md` (about 138 KB, most of it finished items) goes away. The loop keeps working when GitHub is down, and someone reading the code on Codeberg still sees the roadmap.

## Who holds what

| Where | What | Who changes it |
|---|---|---|
| GitHub issues and milestones | The backlog: ideas, bugs, plans per version | The user, Claude when asked, outside reporters |
| `ROADMAP.md` | Carbon copy of the maintainers' open issues, for Codeberg and for reading offline | Only `scripts/roadmap.sh` |
| `TASKS.md` | The loop queue: specced, approved items in order | `spec-item` adds, the loop ticks |
| `docs/DONE.md` | The finished items of `TODO.md`, frozen | Nobody |

## Approaches

| Question | Options | Choice |
|---|---|---|
| Where the queue lives | a pinned GitHub issue with a task list; a file in the repo | File (user): the loop must not depend on GitHub being up. It also keeps the tick in the same commit as the work, and public text stays out of the loop |
| How `ROADMAP.md` is made | a script run with the normal push; a GitHub Action that commits on every issue change | Script (user): its commits reach Codeberg with the normal push, and no workflow needs write access |
| Old finished items | import as closed issues; archive; delete | Archive: hundreds of closed issues would be noise, but the notes in them are still referred to |

## Issues

- **Milestones:** v0.9, v0.10, v1.0, v1.x, v2.x. No milestone means no version planned.
- **Labels:** GitHub's defaults, plus `listening` (needs the user's ear or eye), `performance`, and `needs spec` (talk it through before building).
- Issue text is written fresh: what and why in plain words, with the old notes and measurements below it, and links to designs as full GitHub URLs. No bare `@name`.
- Testers stay "tester A" and "tester B", as in `TODO.md`.

**Proposed list** (31, from `TODO.md` at `0677149`; drawn up again at the switch, since the batch before it may add or finish items):

| Milestone | Issues |
|---|---|
| v0.9 (1) | Tester A feedback: what is still open |
| v0.10 (14) | Envelope followers. Filter listening, ladder. Filter listening, SCREAM. Filter rows at the minimum window width. Filter handovers still open. DIODE tuning and folds near the top, ladder HP / NOTCH levels. Ladder BASS and warmth choices. Filter CPU worst case on device. Manual checks in the sandboxed build. Hiccup mode. Per-track lane settings. Mixer in the main window (with the armed channel and its lane). Parameter locks. Groove engine rethink |
| v1.0 (6) | Feedback channel. VST3 plugin. App Store release. User manual. Companion website. Haptic feedback |
| v1.x (5) | Settable master length. Ableton Link. MIDI in and out. Audio Unit. Tuning systems |
| v2.x (1) | ANS engine |
| none (4) | Portable libm, last exemptions. PITCH saturated loop CPU. Scanned code alignment. iPad layout |

Two to settle at the switch: "User manual" may be covered by the in-app manual, and "Haptic feedback" was tied to the iPad work that has since moved out.

## ROADMAP.md

It opens with this note:

> This file is a carbon copy of the GitHub issues, kept so the roadmap can also be read on Codeberg. Don't edit it: change the issue, then run `scripts/roadmap.sh`.

`scripts/roadmap.sh` reads the open issues with `gh` and writes them grouped by milestone in version order, each with its number, link, labels and full text.

- Only issues opened by a maintainer are copied (a list of logins at the top of the script). Anyone can open an issue, and its author can edit it at any time, so outside text would otherwise land in the repo, where Claude reads it. An outside report that is accepted gets an issue of its own by a maintainer, linking to the report.
- If GitHub cannot be reached the script fails and leaves the old file as it is.
- The same issues always give the same file, with no date in it, so a commit shows only real changes.
- It runs when an item is specced, when a batch is merged, and whenever the user asks. Between those moments the file can lag behind.

## TASKS.md

The "Loop queue" section of `TODO.md`, moved as it is: same statuses (`[ ]`, `[x]`, `[!]`, `[?]`), same entry form, with an optional issue number:

```
- [ ] <Title> (#12). Spec: `docs/plans/<date>-<topic>-design.md`. Done when: <outcome>. [Check: hand]
```

- The loop never contacts GitHub. Its commit body carries `Closes #12`, so the issue closes when the batch is pushed to `main`, not while it is still being tested.
- An issue that is only partly done gets `Refs #12` instead and stays open.
- Gaps the loop finds go under "New for the backlog" in the batch report. They become issues when the batch is merged, after the user has seen them.
- Small items may enter without an issue.
- Finished entries already in the queue move to `docs/DONE.md`; later ones leave `TASKS.md` when their batch is merged (the commit and the plan keep the history).

## The switch

Done in a session with the user, not by the loop, right after the CI and README batch is merged (it ticks items in `TODO.md`):

1. Draw up the final issue list with full texts. **The user approves it before anything is created.**
2. Create milestones, labels and issues; check the count and milestones against the list.
3. Add `scripts/roadmap.sh`, generate `ROADMAP.md`, create `TASKS.md` and `docs/DONE.md`, delete `TODO.md`.
4. Update what points to `TODO.md`: the skills `next-item` and `spec-item`, `.claude/loop.md`, the edit permissions in `.claude/settings.json`, `docs/loops.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, `docs/TESTFLIGHT.md`, `docs/UI_GUIDELINES.md`, `docs/engines/FILTERS.md`, `docs/engines/MODULATION.md` and a comment in `ScreamFilterTests.swift`. Dated documents in `docs/plans/` stay as they are.
5. One commit, pushed to both after the user's word.

**Done when:** every open `TODO.md` item is in exactly one issue or named as dropped with a reason; running the script twice gives an identical file, and with no network it fails without touching it; an issue by someone outside the maintainer list is not copied (checked with a saved sample); no file outside `docs/plans/` and `docs/DONE.md` mentions `TODO.md`; `next-item`'s steps can be followed from `TASKS.md` with GitHub unreachable; full suite green.

## Out of scope

GitHub Projects boards, issue templates, a bot that labels or answers issues, and issues on Codeberg (they stay off there).
