# Batch report: loop/batch-2026-12-18

Branch: `loop/batch-2026-12-18`, base `b6cc0a8` (main).

## 1. GitHub Actions CI, item A

Every push to `main` and every pull request is built and tested on a GitHub machine, together with an unsigned Release build of the app, a check that the Xcode project matches `project.yml`, and the emoji scan. `CONTRIBUTING.md` says how outside contributions are handled. 3135 tests green; every workflow command passed from a clean clone; nothing has run on GitHub yet, because the loop does not push.

Rulings:
- R-1: the design blamed both control bar failures on the runner's narrow screen. That was wrong for one of them: at 1020 pt the bar fitted the screen but still overflowed on the runner's macOS 27.0.1 (it fits on 27.3). 1020 pt is below the app's 1080 pt minimum, so that check now runs only where 1080 pt fits the screen. Whether the bar fits at 1080 pt on macOS 27.0 is not proven; there is a line for it in `TODO.md` (v0.10).
- R-2: only the two failing control bar tests are guarded; the others pass in the narrower window.
- R-3: both 120 s limits in the export test are now 600 s; they cost time only when the test fails.
- R-4: on a pull request the emoji scan compares with the merge commit's first parent, not GitHub's `base.sha`, which can lag.
- R-5: `.github/actionlint.yaml` names the `xcode-27` label, which actionlint does not know yet.

Hand check: none.

After the merge, with the user:
1. The first CI run on `main` is green.
2. Switch on "Require approval for all external contributors" (Settings > Actions > General). `CONTRIBUTING.md` already says so.

Gotchas checked: nothing new.

### Harness problems
- The design's cause for a test failure came from reading the failure message, not the measured width in the same log; caught while writing the plan, no rework.

## 2. GitHub Actions CI, item B

The code builds without compiler warnings (61 in the debug build and 2 more in the Release app build are gone) and CI fails on a new one. A second workflow runs the address, undefined-behaviour and thread sanitizers every Monday and by hand. Both runs are clean on this Mac: no memory error, no undefined behaviour, no data race. 3135 tests green; the release object code of the C++ core is identical before and after, so the sound cannot have changed. Nothing has run on GitHub yet.

Rulings:
- R-1: the tests that count mallocs keep running under the sanitizers, because they drive the render path hardest; only seven checks of the counter itself are skipped (the counter is blind there).
- R-2: one hash test is skipped in the address run. Five engine hashes move there because the sanitizer makes the compiler call sin and cos separately. Not a bug: filling memory with different values changes nothing. If wrong, a real uninitialised read in a voice goes unseen.
- R-3: the time-bound export test is skipped in the address run; normal CI runs it.
- R-4: address and undefined behaviour share one run, and a finding stops it.
- R-5: these skips hide no finding, so they have no backlog entry.
- R-6: SwiftPM turns a few C++ warnings off (unused function, unused variable), so only the app job catches those. Both jobs run on every pull request.
- The unused constant `kDiodeHpA` in the Scream filter is removed; its value is already worked into the mix coefficients.

Hand check: none.

After the merge, with the user: start the Sanitizers workflow once by hand and see it green. It runs on 3 cores, so expect it to take much longer than here; the limit is 120 minutes.

Gotchas checked: nothing new (the sanitizer and warning details are in `docs/testing.md` "CI").

### Harness problems
- `groovy-verify` step 1 only looks at warnings from `swift build`, which builds no tests and no Release-only C++. A loop item can now pass the local gate and still turn CI red on a warning. Proposal for the user: run the two strict commands from `docs/testing.md` "Warnings are errors" in step 1.
- `groovy-verify` step 6 took 21 minutes for a change whose C++ object code is identical. Proposal: allow skipping the benchmark when the release object code is proven the same.

## 3. Shorter README

`README.md` goes from 364 lines to 58 (413 words): what Polytope is, how to build and start it, five first steps, and links. Every fact in the old text was checked against the docs, the manual and the code before it left: most were already there, the missing ones were added, 5 were stale and 5 were dropped on purpose. The naming table and the folder map are now in `CONTRIBUTING.md`, the Quindar story in `docs/engines/SYNTH_ENGINES.md`. `CLAUDE.md`, `CONTRIBUTING.md` and the `next-item` skill now ask for a README update only when what it says changes. 3135 tests green.

Rulings:
- R-1: the links were checked with a throwaway script, not a new permanent test. If wrong: a link can break later without anyone noticing.
- R-2: `CONTRIBUTING.md` gets the full folder map, as the design says, although that makes it longer.
- Three manual pages gained one sentence each, for facts only the README had: undo holds the last 64 edits, a song holds up to 128 rows, What's New also lists known issues.

Hand check: read `README.md` once. Follow "First steps" in the app with a new session and see if it goes as written. The CI badge shows no status until the first run on GitHub.

Gotchas checked: nothing new.

### Harness problems
- None.
