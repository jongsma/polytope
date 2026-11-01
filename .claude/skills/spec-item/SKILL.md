---
name: spec-item
description: Spec out a new piece of work with Klaas-Jan and add it to the Loop queue in TODO.md. Use whenever something new goes on the TODO list ("add X to the TODO", "let's do X next"), so the loop only ever picks up well-defined items.
---

# spec-item: nothing enters the Loop queue without a spec

The loop builds on its own, so the spec is where Klaas-Jan's intent gets captured. This is the part done together.

1. **Design conversation:** `superpowers:brainstorming` with Klaas-Jan (one question at a time, playback, the visual companion for anything he will look at). The written design goes to `docs/plans/<YYYY-MM-DD>-<topic>-design.md` (never under `docs/superpowers/`), followed by the builder check, and his approval of the document.
2. **Done when:** one or two verifiable outcomes the loop can prove with tests (what the test measures and the threshold), taken from the design. Something only the ear or the eye can judge goes into the hand check, not into "Done when".
3. **Hand check:** mark `Check: hand` only for major work Klaas-Jan wants to hear or see before the batch is merged (a new sound engine, an FX rewrite, a redesign of a screen). Small items carry no marker; they are covered by the batch test.
4. **Add to the queue:** in `TODO.md` "Loop queue", at the position Klaas-Jan wants (default: the end), one entry:
   ```
   - [ ] <Title>. Spec: `docs/plans/<date>-<topic>-design.md`. Done when: <outcome>. [Check: hand]
   ```
   If the item replaces an existing backlog line elsewhere in `TODO.md`, move it (don't duplicate it).
5. **Commit on `main`:** `docs: spec <topic> for the loop` with the design and `TODO.md`. Ask before pushing, as always. The loop picks it up on its next iteration (it merges `main` into the loop branch first).

Split work that is really several projects into several items, each with its own design or a section of one design and its own "Done when", in the order Klaas-Jan wants.
