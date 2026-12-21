# Working with loops in Polytope

Adapted from the NALLS loop setup (Boris Cherny's "write loops that prompt Claude"): recurring work is a skill, `/loop` repeats it, and a hard verification gate lets Claude check its own work. In Polytope the spec stays a conversation with the user; everything after the approved spec runs on its own.

## The flow

1. **Spec together** (`/spec-item`). A new piece of work gets a design conversation, an approved design in `docs/plans/`, a measurable "Done when", and only then an entry in the **Loop queue** in `TASKS.md`. Nothing unspecced is ever picked up. The backlog (ideas, bugs, plans per version) is the GitHub issues, copied to `ROADMAP.md` by `scripts/roadmap.sh`.
2. **The loop builds** (`/loop`, which runs `next-item`). One queue item per iteration: plan written and reviewed by an agent (no approval needed), built with a subagent per task (a per-task reviewer for DSP, audio-thread and refactor tasks), a final whole-branch review, `groovy-verify`, one squashed commit on the loop branch, ticked off. Decisions it has to make go into the commit as "Rulings"; questions only the user can answer become `[?]` with the question.
3. **The user tests the batch.** When the loop stops, its batch report lists what was done, every ruling, and a short hand-check list. Only items marked `Check: hand` (a new engine, an FX rewrite, a screen redesign) get their own steps; small items are covered by using the app.
4. **Merge on the user's word.** The loop branch is merged into `main` and pushed to origin only when they say so.

## Where things live

| What | Where |
| --- | --- |
| Loop queue | `TASKS.md` |
| Backlog | GitHub issues and milestones; a copy in `ROADMAP.md` (`scripts/roadmap.sh`) |
| Finished before the issues | `docs/DONE.md` (frozen) |
| Designs and plans | `docs/plans/YYYY-MM-DD-<topic>-design.md` / `-plan.md` |
| Loop branch | `loop/batch-<date>` in the worktree `../groovy-box-wt/loop` |
| Item branches | `item/<topic>` from the loop branch, one worktree each, removed after the squash |
| Batch report | `.claude/state/batch-report.md` on the loop branch |
| Gotcha sweep state | `.claude/state/last-gotcha-sweep` |
| Default `/loop` prompt | `.claude/loop.md` |

## Queue entries

```
- [ ] <Title> (#12). Spec: `docs/plans/<date>-<topic>-design.md`. Done when: <verifiable outcome>. [Check: hand]
```

Status: `[ ]` open, `[x]` done (with the date), `[!]` blocked (failure in one line, the item branch kept), `[?]` waiting for a decision by the user (the question in one line). Only the user adds items (through `spec-item`); the loop may tick, block and ask, never rewrite a spec.

The issue number is optional (small items may enter without one). The loop never contacts GitHub: an item that finishes its issue carries `Closes #12` in its commit body (`Refs #12` when it does only part), so the issue closes when the batch is pushed to `main`, not while it is being tested. Gaps the loop finds go under "New for the backlog" in the batch report and become issues when the batch is merged, after the user has seen them.

## The loops

| Loop | Command | What it does | Stops |
| --- | --- | --- | --- |
| Roadmap | `/loop` (uses `.claude/loop.md`) or `/loop /next-item` | One specced item per iteration onto the loop branch | By itself: no ready item left, or two blocks in a row |
| Babysit | `/loop 30m /babysit` | Gate on `main` (report only) and on the loop branch (small deterministic fixes) | Fixed interval: ask Claude to cancel it |
| Gotcha sweep | `/loop 2h /gotcha-sweep` | Lessons from recent commits into the CLAUDE.md Gotchas; prune outdated ones | Fixed interval: cancel |
| Verification | `/groovy-verify` | The gate, once | n/a |
| Spec | `/spec-item` | Design conversation, then the queue entry | When the item is in the queue |

## Recipes

**Let the queue get built while you do something else:**
```
/goal Every ready item in the TASKS.md Loop queue is [x], [!] or [?]
/loop
```
Check `git -C ../groovy-box-wt/loop log --oneline` and `.claude/state/batch-report.md` in between.

**Add work:** "let's do X next" (or "spec issue #12") runs `spec-item`: the conversation, the design, the queue entry. An idea for later becomes an issue instead.

**After the batch:** test in the app (`swift run` in the loop worktree) with the hand-check list, then "merge the batch": the loop branch is rebased onto `main` (one commit per item), `main` fast-forwards, full `swift test`, push to origin, the loop worktree and branch are removed. Then the finished entries leave `TASKS.md`, "New for the backlog" becomes issues with the user's OK, `scripts/roadmap.sh` rewrites `ROADMAP.md` (the push has closed the finished issues), and that commit is pushed too.

## Guardrails

- **One item per iteration, one commit per item** on the loop branch: every item is reviewable and revertible.
- **No progress = stop.** The same failure three times: the item becomes `[!]`, the next one goes. Two blocks in a row: the loop stops.
- **Always re-read the state** at the start of an iteration (git, the queue, the Gotchas). The loop merges `main` in first, so new specs and fixes arrive.
- **Never push, never touch `main`** from a loop. These are rules in the skills, not settings denies, so a normal session can still push when the user says "merge and push".
- **Specs stay with the user.** The loop never writes or changes a design; what the design does not settle and only the user can answer becomes `[?]`.
- **Gotchas:** the loop adds and prunes CLAUDE.md Gotchas itself, in the commit that hit the mistake.
- **Lifetime.** A `/loop` only lives as long as the session is open; recurring tasks expire after 7 days. Stop a self-paced loop with `Esc` while it waits; a fixed-interval one by asking Claude to cancel it.

## Sources

- The NALLS loop setup (`docs/loops.md` in the NALLS repo) this is adapted from.
- Claude Code documentation, [Run prompts on a schedule](https://code.claude.com/docs/en/scheduled-tasks): `/loop`, `loop.md`, stopping, 7-day expiry.
