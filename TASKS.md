# Tasks

The loop queue: specced, approved items the loop builds, top to bottom (`docs/loops.md`). An item enters only through `spec-item`: an approved design in `docs/plans/` and a measurable "Done when". Status: `[ ]` open, `[x]` done, `[!]` blocked, `[?]` waiting for the user.

The backlog is in the GitHub issues (a copy: `ROADMAP.md`); what was finished before the issues is in `docs/DONE.md`. This file stays in the repo so the loop works when GitHub cannot be reached.

Entry form; the issue number is optional:

```
- [ ] <Title> (#12). Spec: `docs/plans/<date>-<topic>-design.md`. Done when: <outcome>. [Check: hand]
```

The loop never contacts GitHub. An item that finishes its issue carries `Closes #12` in its commit body, so the issue closes when the batch is pushed to `main`; an item that does only part of it carries `Refs #12`. Finished entries leave this file when their batch is merged (the commit and the plan keep the history).

## Loop queue

