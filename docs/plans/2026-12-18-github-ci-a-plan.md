# GitHub Actions CI, item A -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every push to `main` and every pull request is built, tested and checked on a GitHub runner, with rules for outside contributions.

**Architecture:** One workflow, `.github/workflows/ci.yml`, with three parallel jobs on the `xcode-27` runner. Anything longer than a few commands is a script under `scripts/ci/`, so it can be run locally. Three tests get a small change so they mean the same on a small, slow runner.

**Tech Stack:** GitHub Actions, SwiftPM, xcodebuild, xcodegen, bash, Swift Testing.

**Spec:** `docs/plans/2026-12-18-github-ci-design.md` (item A, "Outside contributions", "Docs").

## Global Constraints

- Runner `xcode-27`; `DEVELOPER_DIR=/Applications/Xcode_27.3.app/Contents/Developer`.
- Triggers: `push` to `main` and `pull_request`. Never `pull_request_target`. No secrets. Workflow-level `permissions: contents: read`.
- Actions pinned by commit: `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1`, `actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9 # v7.0.2` (both run on Node 24).
- xcodegen 2.49.1: `https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip`, sha256 `85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b`.
- No event text (branch names, titles) is expanded inside a `run:` script; commit ids reach scripts through `env:`.
- No emojis in code, output or docs. No change to app code or sound. No fixture or pin is re-recorded.
- Commit prefixes as in `CLAUDE.md`; end commit messages with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Never push.

## Rulings

- **R-1.** The spec blames both control bar failures on the 1024 pt screen. The spike log shows the second one (`compactStatus at 1020.0`) overflowed in a window that really was 1020 pt wide, so on the runner's macOS 27.0.1 the bar needs slightly more room than on 27.3. 1020 pt is below the app's minimum (1080 pt), a width no user has, so that check runs only where the minimum width fits the screen. Cost if wrong: a bar that overflows at 1080 pt on macOS 27.0 goes unseen by CI, as it does today; named in the batch report, with a backlog line (Task 3). The log does not say by how much it overflowed, only that the 113 pt volume slider moved into the overflow menu, so the 60 pt of headroom up to 1080 is not proven on 27.0.1.
- **R-2.** Only the two failing tests are guarded. The other minimum-width tests also run in a window shrunk to 1024 pt on the runner and pass there, which is a stricter check, so they stay. Cost if wrong: one of them fails on a later image and needs the same guard.
- **R-3.** Both 120 s bounds in `mainActorRunsDuringRender` go to 600 s: the wait for the main-actor task and the wait for the render to start sit in the same queue.

## Review Focus

- A push whose `before` commit is all zeros or not in the clone (new branch, force push): the emoji scan falls back to the last commit instead of failing on a bad revision. An empty diff passes (a bare `grep` under pipefail would fail it).
- A failing `swift test` piped into `tee`: the step must fail (pipefail), and the log must still upload.
- An xcodegen download that does not match its checksum: the job stops before running it.
- `xcodegen generate` that adds a new, untracked file inside `GroovyBox.xcodeproj`: `git diff` alone misses it; the check must not.
- An emoji in a file name or on a removed line: only added lines count.

---

### Task 1: The three tests on a small, slow runner

**Files:**
- Modify: `Tests/GroovyBoxTests/ControlBarFitTests.swift`
- Modify: `Tests/GroovyBoxTests/BackgroundExportTests.swift` (`mainActorRunsDuringRender`)
- Modify: `docs/testing.md` (the "Main-actor budget" paragraph says 120 s; the `ControlBarFitTests` row of the coverage map)

**Interfaces:**
- Produces: `static func screenFits(_ width: CGFloat, _ what: String, available: CGFloat = NSScreen.main?.visibleFrame.width ?? 0) -> Bool` in `ControlBarFitTests` (the existing function with the screen width as a parameter).

- [ ] **Step 1: Write the failing test** in `ControlBarFitTests`:

```swift
@Test("a width wider than the screen is skipped, not measured")
func screenFitsComparesWithTheScreen() {
    #expect(!Self.screenFits(Self.minimum, "the self-check probe", available: 1024))
    #expect(Self.screenFits(Self.minimum, "the self-check probe", available: Self.minimum))
}
```

- [ ] **Step 2:** `swift test --filter ControlBarFitTests`. Expected: does not compile (`extra argument 'available'`).
- [ ] **Step 3:** Add the `available` parameter. Guard the body of `fitsWhileRecording` with `guard Self.screenFits(Self.minimum, "the recording check") else { return }`. In `fitsAtEachThreshold`, wrap only the `compactStatus` check at `volumeSliderMinWidth` in `if Self.screenFits(Self.minimum, "compactStatus mode")`, with a comment giving R-1's reason (the width is below the app's minimum; macOS 27.0.1 on the CI runner needs a little more than 1020 pt). When it skips, it also prints `ControlBarFitTests: the 1020 pt compactStatus check runs only where the 1080 pt minimum fits`, with the numbers taken from `ControlBarLayout`, so the log does not mislead.
- [ ] **Step 4:** `swift test --filter ControlBarFitTests`. Expected: PASS, and no "skipped" line for "the recording check" or "compactStatus mode" on this Mac.
- [ ] **Step 5: One-off check.** Temporarily make the default of `available` 1024, run the suite, and confirm both checks print their skip line and the suite passes. Revert. Put both outputs in the report.
- [ ] **Step 6:** In `mainActorRunsDuringRender` change both bounds from 120 to 600 s (`semaphore.wait(timeout: .now() + 600)` and `addingTimeInterval(600)`), and extend its comment: on the 3-core CI runner the queue alone took about 320 s.
- [ ] **Step 7: One-off check that it still goes red.** Temporarily make the render run on the main actor (for example start it inside `MainActor.run` or annotate the path the test takes) with the two bounds at 5 s so the check is quick; run `swift test --filter mainActorRunsDuringRender`. Expected: FAIL on `timedOut`. Revert everything except Step 6, run again. Expected: PASS. Put both outputs and the exact temporary change in the report.
- [ ] **Step 8:** Update the two places in `docs/testing.md`. Commit: `test: bar fit and export tests hold on a small, slow runner`.

### Task 2: The workflow and its scripts

**Files:**
- Create: `.github/workflows/ci.yml`
- Create: `scripts/ci/check-emojis.sh`, `scripts/ci/check-xcodeproj.sh` (both executable, `#!/bin/bash`, `set -euo pipefail`)

**Interfaces:**
- `scripts/ci/check-emojis.sh <base-revision>`: one perl pass over the diff that counts only `+` lines inside hunks (so not the `+++` headers); exit 0 when no added line between the merge base of `<base-revision>` and `HEAD` holds an `\p{Extended_Pictographic}` character (the pattern of `groovy-verify` step 5); otherwise prints those lines and exits 1. When `<base-revision>` is empty, all zeros or does not resolve to a commit in the clone, it compares with `HEAD~1` and says so.
- `scripts/ci/check-xcodeproj.sh [path-to-xcodegen]` (default `xcodegen`): runs `generate` and exits 1, with the diff or the new file names, when `GroovyBox.xcodeproj` changed or gained an untracked file.

- [ ] **Step 1:** Write both scripts and commit them (Step 6's message; amend later fixes into it), so the clones below contain them.
- [ ] **Step 2: Prove them** in a scratch clone of that commit (never in the worktree), and put the output in the report:
  - `check-emojis.sh`: passes against this item's base; fails for a commit that adds a line with U+1F600; passes for a commit that only removes that line; passes for an empty diff (base equal to `HEAD`) and for an emoji only in a file name; falls back for forty zeros and for an unknown id.
  - `check-xcodeproj.sh`: passes on the clean tree; fails after a new `Sources/GroovyBox/CIProbe.swift`; fails when the project directory gains an untracked file that `generate` would leave in place.
- [ ] **Step 3:** Write `ci.yml`: name `CI`; the triggers, permissions and `DEVELOPER_DIR` above; `concurrency` group `ci-${{ github.ref }}` with `cancel-in-progress: true`; `defaults.run.shell: bash` (GitHub then adds pipefail); every checkout with `persist-credentials: false`. Jobs, all `runs-on: xcode-27`:
  - `test` (timeout 60 minutes): print `sw_vers`, `xcodebuild -version` and `swift --version`; `swift build --build-tests`; `swift test 2>&1 | tee test.log`; on `failure()` upload `test.log` as `test-log`, kept 14 days.
  - `app` (timeout 30 minutes): `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$RUNNER_TEMP/dd" CODE_SIGNING_ALLOWED=NO build`.
  - `checks` (timeout 15 minutes): checkout with `fetch-depth: 0`; download xcodegen to `$RUNNER_TEMP`, check it with `shasum -a 256 -c`, unzip, and run it in place as `$RUNNER_TEMP/xcodegen/bin/xcodegen` (it finds its presets next to itself, so never copy it); `check-xcodeproj.sh` with that binary; `check-emojis.sh "$BASE"`, where `BASE` is set in `env:` to `${{ github.event_name == 'pull_request' && 'HEAD^1' || github.event.before }}` (a PR checkout is a merge commit, whose first parent is the base it was built on).
- [ ] **Step 4:** Lint with actionlint 1.7.12 (`https://github.com/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_darwin_arm64.tar.gz`, sha256 `aba9ced2dee8d27fecca3dc7feb1a7f9a52caefa1eb46f3271ea66b6e0e6953f`), unpacked in a new scratch directory, not installed. Expected: no findings, except that it may not know the `xcode-27` label; in that case add `.github/actionlint.yaml` listing it under `self-hosted-runner.labels` with a comment that it is a GitHub-hosted label, and run again. Expected: no findings.
- [ ] **Step 5: Run every command of the workflow from a clean clone** in the scratch directory, with `RUNNER_TEMP` set to a scratch directory and `DEVELOPER_DIR` unset (the local Xcode is 27.3). Amend `ci.yml` into the commit first and clone that. Expected: all pass. Report the test count and times. No shared scheme is committed, so `-scheme GroovyBox` relies on the one xcodebuild creates; if the clean clone shows that fails, use `-target GroovyBox` with `SYMROOT` in place of `-derivedDataPath`.
- [ ] **Step 6:** One commit for the task: `chore: GitHub Actions CI for pushes and pull requests`.

### Task 3: Docs

**Files:**
- Modify: `CONTRIBUTING.md`, `docs/testing.md`, `CLAUDE.md`, `README.md` (the folder map gains `.github/` and `scripts/ci/`), `docs/plans/2026-12-18-github-ci-design.md`

- [ ] **Step 1:** `CONTRIBUTING.md`: a section "Outside contributions" after "Commit Messages", saying, in plain words: CI builds and tests every PR on a GitHub machine, and a first run waits for a maintainer's approval; green means the tests pass, not that the code is safe; a maintainer reads the diff on GitHub before checking out, building or merging, with extra care for `Package.swift`, `project.yml`, the Xcode project, `.github/`, `scripts/`, `.claude/` and `CLAUDE.md`, because those can run code or steer tools on the maintainer's machine. In "Workflow": people without push access work from a fork and open a PR on GitHub; Codeberg is a read-only mirror and takes no PRs.
- [ ] **Step 2:** `docs/testing.md`: a section "CI" before "Coverage map": the three jobs and their triggers; the runner, its Xcode pin and that the pin moves together with the maintainer's Xcode; what does not run there (benchmark, `ReleaseFidelity`, signing); how to run the two scripts locally; and what to do when only exact hashes fail there while the captured points hold: the runner image moved the last bits, so switch CI to the tolerance check, never re-record from or for the runner.
- [ ] **Step 3:** `CLAUDE.md`: one line under "Build, Run, Test" pointing to that section.
- [ ] **Step 4:** The design: status line `item A implemented 2026-12-18 (plan: ...)`, and R-1 to R-3 under a "Rulings" heading, correcting the sentence that blames the 1020 pt failure on the screen.
- [ ] **Step 5:** `TODO.md`, v0.10 section: `- [ ] Check the control bar at the 1080 pt minimum on macOS 27.0: on the CI runner (27.0.1) the volume slider overflows at 1020 pt, where 27.3 still fits it, and the margin up to 1080 pt is not measured there.`
- [ ] **Step 6:** Check that every relative link and anchor added resolves. Commit: `docs: CI and outside contributions`.
