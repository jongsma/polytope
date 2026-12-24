# Tasks

The loop queue: specced, approved items the loop builds, top to bottom (`docs/loops.md`). An item enters only through `spec-item`: an approved design in `docs/plans/` and a measurable "Done when". Status: `[ ]` open, `[x]` done, `[!]` blocked, `[?]` waiting for the user.

The backlog is in the GitHub issues (a copy: `ROADMAP.md`); what was finished before the issues is in `docs/DONE.md`. This file stays in the repo so the loop works when GitHub cannot be reached.

Entry form; the issue number is optional:

```
- [ ] <Title> (#12). Spec: `docs/plans/<date>-<topic>-design.md`. Done when: <outcome>. [Check: hand]
```

The loop never contacts GitHub. An item that finishes its issue carries `Closes #12` in its commit body, so the issue closes when the batch is pushed to `main`; an item that does only part of it carries `Refs #12`. Finished entries leave this file when their batch is merged (the commit and the plan keep the history).

## Loop queue

- [x] Mixer in the main window (#12), done 2026-12-24 (design `docs/plans/2026-12-24-mixer-in-main-window-design.md`, plan `docs/plans/2026-12-24-mixer-in-main-window-plan.md`). Spec: `docs/plans/2026-12-24-mixer-in-main-window-design.md`. Done when: no Mixer window scene or `openWindow(id: "mixer")` remains; a real-NSWindow fit test with the envelope tag column shown passes at 1080 x 760 pt with the mixer column open, and at the grown minimum with the mixer and song panel open (every row inside the window, every step cell at least 16 pt wide); opening the second panel at 1080 pt widens the window to that minimum and closing one restores 1080 pt; a fader drag selects its track without opening a closed editor, and a click on the meter selects it and opens the editor; the shown state round-trips through Preferences. Check: hand
