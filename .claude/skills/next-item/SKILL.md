---
name: next-item
description: One iteration of the Polytope loop. Picks the next specced item from the Loop queue in TASKS.md, writes and agent-reviews its plan, builds it with subagents, verifies, squashes it onto the loop branch and ticks it off. Use in /loop or standalone ("do the next item").
---

# next-item: one specced item, one iteration, one commit on the loop branch

The loop works in its own worktree on a loop branch, never on `main`:
`../groovy-box-wt/loop`, branch `loop/<batch-name>` (for example `loop/batch-2026-11-01`). The user tests the whole batch in the app, then says when to merge it into `main` and push. The loop never pushes and never changes `main`.

## 1. Refresh the state (always first)
Never work from what you remember of a previous iteration; read again:
- Does the loop worktree exist? If not, create it from `main`: `git worktree add ../groovy-box-wt/loop -b loop/batch-<YYYY-MM-DD> main`, and start `.claude/state/batch-report.md` on it (heading, branch, base commit).
- In the loop worktree: `git status`, `git log --oneline -5`.
- Has `main` moved since the loop branch was last updated (new specs in the queue)? `git merge main` into the loop branch first (a conflict in `TASKS.md` is resolved by keeping both: main's new queue items and the loop's ticks).
- `TASKS.md` "Loop queue", the "Gotchas" section in `CLAUDE.md`, `docs/loops.md`.

Working tree not clean, or an `item/*` branch or a `.superpowers/sdd/` workspace left over? That is an unfinished iteration. Resume it (the SDD ledger tells you where) or block it (step 6) before starting anything new.

## 2. Pick the item
- The first `[ ]` in "Loop queue" (top to bottom). Skip `[x]`, `[!]` and `[?]`.
- It must have a `Spec:` link to an approved design in `docs/plans/` and a `Done when:`. Missing either? Don't pick it up: set it to `[?]` with "spec or Done when missing" and go to the next one. Never write or change the design yourself: specs are made with the user (`spec-item`).

## 3. Plan (no human approval needed)
- `superpowers:writing-plans` from the design: plan in `docs/plans/<YYYY-MM-DD>-<topic>-plan.md` (never under `docs/superpowers/`).
- Plan review: dispatch one fresh reviewer (most capable model) with the design and the plan: does every requirement have a task, are interfaces consistent, do the tests prove the "Done when", anything that breaks the audio-thread rules in CLAUDE.md? Fix the plan from its findings once. Record anything you decided in the SDD ledger as a `Ruling:` line.
- A question only the user can answer (it changes what gets built, and the design does not settle it): don't guess. Set the item to `[?]` with the concrete question in one line, commit `TASKS.md` on the loop branch (`docs: <item> waiting for a decision`) and go to the next item.

## 4. Build
- Branch `item/<topic>` from the loop branch, in its own worktree.
- Build with subagents (`superpowers:subagent-driven-development`), one implementer per task, so each task starts with a clean context. Give a task its own reviewer when its mistakes are hard to see from the final diff: DSP, anything the render callback or GroovyDSP touches, hand-offs, fixtures, refactors that must not change sound. In those areas the per-task review has caught regressions a single pass would have shipped (vacuous tests, a hard-clip artifact). Mechanical tasks (renames, docs, manual text, UI copy) need no per-task reviewer; the final review covers them. Always end with one whole-branch review and one fix wave.
- The design is the binding authority; record every decision as a `Ruling:` in the ledger.
- Docs as CLAUDE.md asks: `README.md` (only when what it says changes) / `docs/engines/*` / `docs/UI_GUIDELINES.md` / `docs/testing.md`, the in-app manual pages (`Sources/GroovyBox/Manual/Pages/`) when users would notice the change, the design's status line, and a release-note line in the current DRAFT entry of `ReleaseNotes.swift` when users would notice the change.

## 5. Verify
Run the `groovy-verify` skill on the item branch. Red? Fix (through the implementer, not yourself) and verify again.

## 6. No progress = stop, don't keep trying
If the same failure comes back **three times** in a row, or the fix loop goes in circles (the same diff back and forth), or the SDD breaker trips on a load-bearing finding:
- Leave the item branch as it is (don't delete it), note its name.
- Set the item to `[!]` in the queue with the failure in one line and the branch name.
- Commit only `TASKS.md` on the loop branch (`docs: <item> blocked`).

## 7. Wrap up
- Squash the item branch onto the loop branch: one commit `<prefix>: <what>` (prefixes from CLAUDE.md, first line under 70 chars). Body: the "Done when" outcome, the test count, and "Rulings:" with every `Ruling:` line from the ledger (each with what it costs if wrong). When the queue entry names an issue, add `Closes #N` on a line of its own (`Refs #N` when the item does only part of the issue). End with the attribution lines the session gives. Never contact GitHub (no `gh`, no issue edits): the issue closes when the batch is pushed to `main`.
- In the same commit: tick the item `[x]` in the queue with the date and the design / plan paths; leave a `Check: hand` marker in place so the batch report lists it.
- **Gotcha check** (mandatory): did something go wrong or get corrected that a next session would also run into? Then add or adjust the entry in the CLAUDE.md "Gotchas" section in the same commit (the loop may do this without asking). Otherwise note "gotchas checked: nothing new".
- Append the item to `.claude/state/batch-report.md`: what it does in one or two plain sentences, the rulings, whether it needs a hand check and what to try. Gaps found for the backlog (bugs, ideas, follow-ups) go under "New for the backlog" in the report; they become issues when the batch is merged, after the user has seen them.
- Anything in the harness itself that got in the way (a tool or hook that failed or misled, a missing permission or file, a usage limit that cut a run, a subagent that ignored an instruction, an instruction in a skill or CLAUDE.md that was wrong) goes under "Harness problems" in the batch report, one line each with what it cost. These are easy to lose because nothing fails a test.
- Remove the item worktree, the `item/*` branch and the SDD workspace.
- **Never push. Never merge into `main`.**

## 8. Report (2-4 lines)
Item · VERIFY result · rulings count · gotchas updated or not · next ready item.

## When the loop should stop
In a self-paced `/loop`, end the loop (no new wakeup) when:
- there is no ready item left in the queue (everything `[x]`, `[!]` or `[?]`), or
- two iterations in a row blocked an item.
The last report is the batch report from `.claude/state/batch-report.md`: what was done, every ruling, the `Check: hand` list as short steps to try in the app, the `[?]` questions and `[!]` blocks, "New for the backlog", the harness problems, and that the batch is on `loop/<batch-name>` waiting for the user's test before it is merged.
