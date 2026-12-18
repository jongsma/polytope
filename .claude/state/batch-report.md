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
