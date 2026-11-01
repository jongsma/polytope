---
name: babysit
description: Keep Polytope healthy while Klaas-Jan or a loop is working. Runs the gate on main and on the loop branch, fixes only deterministic small things on the loop branch, reports the rest. Meant for /loop 30m /babysit.
---

# babysit: keep the branches green

Small and careful. Meant to run alongside manual work or the `next-item` loop.

1. **Refresh:** for `main` (`/Users/grandcru/git/groovy-box`) and the loop worktree (`/Users/grandcru/git/groovy-box-wt/loop`, if it exists): `git status`, `git log --oneline -3`.
   - Uncommitted changes in a checkout? Someone is working there (Klaas-Jan, a loop or a subagent). **Touch nothing** in that checkout; report "working tree busy, skipped".
2. **Gate:** `swift build` and `swift test` in each clean checkout.
3. **`main` is report-only.** Never commit on `main`. Red on `main`: report the first failure and the last commit that touched it.
4. **On the loop branch, only fix what is deterministic and small:**
   - an Xcode project that was not regenerated (`xcodegen generate`),
   - a test failing due to a trivial, identifiable cause in the last commit (a renamed symbol, a stale literal).
   Everything else (design errors, unclear failures, flaky audio-thread tests): don't fix, report.
5. After a fix: `groovy-verify`, then one commit `fix: <what>` on the loop branch. Never push.
6. **Gotcha check:** can the cause happen again? Update the CLAUDE.md Gotchas in the same commit.
7. **Report, one line** if all is well: `babysit: green (main <hash>, loop <hash>)`. Otherwise briefly what is red and what you did or didn't do.
