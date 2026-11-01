---
name: gotcha-sweep
description: Go through the commits since the previous sweep looking for lessons not yet in the CLAUDE.md Gotchas, and check whether existing gotchas still hold. Meant for /loop 2h /gotcha-sweep or at the end of a working day.
---

# gotcha-sweep: compounding engineering

Every corrected mistake should become a lasting lesson (in CLAUDE.md or in a skill), so the next session doesn't make it again. This sweep catches what slipped through.

Run it on the loop branch when a loop is active (`/Users/grandcru/git/groovy-box-wt/loop`), otherwise on a short `chore/gotcha-sweep` branch from `main` (never commit on `main` directly).

1. **Determine the range:** read the hash in `.claude/state/last-gotcha-sweep` (missing: take the last 20 commits). Look at `git log --stat <hash>..HEAD`. No new commits: report "nothing to sweep" and stop.
2. **Look for lessons** in those commits:
   - `fix:` commits that repair an earlier commit, and fix rounds named in commit bodies ("Rulings:", "fix round");
   - items set to `[!]` or `[?]` in the Loop queue;
   - repeated fixes of the same kind of error;
   - audio-thread allocations, `@Observable` reads from the callback, engine-blind param keys, Xcode project drift (the known classes in CLAUDE.md).
   Is the lesson not yet in the Gotchas? Add it in the existing format (bold one-line rule, what happened, the fix), with the commit hash as source. Only real mistakes that happened in this repo.
3. **Check existing gotchas:**
   - Do they name files, functions, flags or values that no longer exist? Adjust or remove.
   - Are two rules really the same? Merge them.
4. **Promote:** does a lesson belong to a fixed workflow (verification, specs, the loop)? Move it to the right skill under `.claude/skills/` and leave a one-line reference in CLAUDE.md. Keep CLAUDE.md concise.
5. **Wrap up:** write `git rev-parse HEAD` to `.claude/state/last-gotcha-sweep`. One commit `docs: gotcha sweep <old>..<new>` with CLAUDE.md, any skills and the state file. Never push.
6. **Report:** number added / adjusted / removed, in one line. Working tree not clean at the start? Skip the sweep and report that.
