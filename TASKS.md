# Tasks

The loop queue: specced, approved items the loop builds, top to bottom (`docs/loops.md`). An item enters only through `spec-item`: an approved design in `docs/plans/` and a measurable "Done when". Status: `[ ]` open, `[x]` done, `[!]` blocked, `[?]` waiting for the user.

The backlog is in the GitHub issues (a copy: `ROADMAP.md`); what was finished before the issues is in `docs/DONE.md`. This file stays in the repo so the loop works when GitHub cannot be reached.

Entry form; the issue number is optional:

```
- [ ] <Title> (#12). Spec: `docs/plans/<date>-<topic>-design.md`. Done when: <outcome>. [Check: hand]
```

The loop never contacts GitHub. An item that finishes its issue carries `Closes #12` in its commit body, so the issue closes when the batch is pushed to `main`; an item that does only part of it carries `Refs #12`. Finished entries leave this file when their batch is merged (the commit and the plan keep the history).

## Loop queue

- [ ] Groove engine (#14). Spec: `docs/plans/2026-12-24-groove-engine-design.md`. Done when: hits land on the exact expected samples with early steps and different per-track GROOVE amounts, once per pass, with zero audio-thread allocations; sessions with each of the four old styles trigger on the same samples as before; test MIDI, plain `.agr` and gzip `.agr` files import to the expected tables, and binary, truncated and empty files fail with a message and no crash; a session with an imported groove plays the same without its My Grooves file; MIDI export's grooved ticks and velocities match the played hits, and the straight case is byte-identical to before. Check: hand
