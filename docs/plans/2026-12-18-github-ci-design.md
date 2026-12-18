# GitHub Actions CI -- design

Date: 2026-12-18. Status: approved 2026-12-18; item A implemented 2026-12-18 (plan: `docs/plans/2026-12-18-github-ci-a-plan.md`), item B implemented 2026-12-18 (plan: `docs/plans/2026-12-18-github-ci-b-plan.md`). Source: user, 2026-12-18, after the move to GitHub (`bbc00cc`).

## Goal

Every push to `main` and every pull request is built and tested on a GitHub machine, so a break shows up without anyone running it by hand, and other people's code is built and tested away from the user's Mac first. Two queue items: A (the basics) and B (warnings and sanitizers).

Not a goal: replacing `groovy-verify`. Loop branches are never pushed, so the local gate stays the loop's gate. CI does not sign, upload to TestFlight or measure CPU.

## What the spike measured

Run 50311655740 (2026-12-18, branch `spike/ci`, since deleted; `main` at `bbc00cc`, before the portable libm batch), runner `xcode-27`: macOS 27.0.1, Xcode 27.3 (27C47, the user's build), Apple M1 (virtual), 3 cores, 7 GB.

- Building with tests took 10 min 50 s; the full suite 5 min 46 s and 5 min 17 s in two runs.
- 3102 of 3105 tests passed in both runs. Every stored fixture matched its exact hash and every export pin held, although the runner's macOS differs from the user's (27.3).
- The same three tests failed twice, none about sound:
  - `ControlBarFitTests`, "the bar fits while recording and exporting" and "each fuller mode fits from its threshold with the widest status items": the first failed because the runner's screen is 1024 pt wide, below the app's minimum window (1080 pt, `ControlBarLayout.minimumWindowWidth`), so the bar is measured at a width the app never has. The second failed at 1020 pt in a window that really was that wide (see R-1).
  - `BackgroundExportTests.mainActorRunsDuringRender`: its 120 s wait ran out while other main-actor tests queued ahead of it on 3 cores.
- An unsigned Release build of the Xcode app target works from the command line (tried locally).

## Approaches

| Question | Options | Choice |
|---|---|---|
| Exact hashes on the runner | (1) keep them; (2) tolerance only on CI; (3) skip fixtures | 1: they pass today, and the exact check is the stronger one. If a runner image update moves the last bits, switch CI to option 2 then; never re-record fixtures from or for the runner |
| Build cache | cache `.build`, or build clean | Clean: a checkout resets file times, so a cached SwiftPM build largely rebuilds anyway, and about 17 minutes is fine for a check nobody waits on |
| Sanitizers | every push, weekly, or never | Weekly plus a manual start: they are slow and the runner is small |
| Style linters (SwiftLint, clang-format) | add or leave out | Leave out: noise and a reformatting diff, few real bugs |

## Item A: the CI basics

`.github/workflows/ci.yml`, on push to `main` and on `pull_request`:

1. **Test job:** `swift build --build-tests`, then `swift test`. The log is uploaded when it fails.
2. **App job** (parallel): the Release build of the `GroovyBox` scheme with `CODE_SIGNING_ALLOWED=NO`. `swift test` never builds this target.
3. **Repo checks job:** `xcodegen generate` leaves `GroovyBox.xcodeproj` unchanged (xcodegen pinned to the version that generated it, 2.49.1 today), and the emoji scan from `groovy-verify` step 5 over the pushed or proposed diff.

Settings: runner `xcode-27`, Xcode pinned to 27.3 through `DEVELOPER_DIR` (raised on purpose, together with the user's Xcode); a newer run on the same ref cancels the older one; a timeout per job; actions pinned to a commit hash, on versions that run on Node 24 (`checkout@v4` and `upload-artifact@v4` already warn).

A red run on `main` only notifies. There is no branch protection, since the user merges locally.

**The three tests:**
- The two control bar tests measure only widths the main screen can show, and print a skip otherwise, as the centre-shift check in the same file already does. On the user's Mac they run as before.
- `mainActorRunsDuringRender` waits up to 600 s instead of 120 s. The bound costs time only when the test fails, and the test still fails if the render blocks the main actor.

### Outside contributions

The reason for CI here is partly safety (user, 2026-12-18): an outside PR runs on a throwaway GitHub machine before anything touches the user's Mac.

- The trigger is `pull_request`, never `pull_request_target`; the token is `contents: read`; the workflow uses no secrets.
- No self-hosted runner.
- The repository setting "Require approval for all external contributors" is switched on (Settings > Actions > General) when the item is merged. The loop does not change it.
- `CONTRIBUTING.md` gets a short "Outside contributions" section: what CI runs; that green means the tests pass, not that the code is safe; and that a maintainer reads the diff on GitHub before checking out, building or merging a PR, with extra care for `Package.swift`, `project.yml`, the Xcode project, `.github/`, `.claude/` and `CLAUDE.md`.
- The PR workflow in the same file says "from a fork" for people without push access, and that Codeberg is a mirror that takes no PRs.

**Done when:** every command in `ci.yml` passes when run locally from a clean clone; the workflow passes `actionlint`; a test (or a one-off check recorded in the commit) shows the two control bar tests skip on a 1024 pt screen and still run on the user's; `mainActorRunsDuringRender` still goes red when the render is moved onto the main actor; `CONTRIBUTING.md` has "Outside contributions"; full suite green.

**After the merge** (with the user, since the loop never pushes): the first run on `main` is green, and the approval setting is on.

## Item B: warnings and sanitizers

**Warnings.** Today's count, all to be cleared without changing behaviour or sound:
- App, Swift: `VosimEngine.swift:112`, `DynamicsPanel.swift:112`, `HitPickerBanner.swift:45`, `OverflowRow.swift:107`.
- App, C++ (Release only): `Scream.cpp:267` (`kDiodeHpA` unused), `VoicePool.cpp:155` (`traceCall` unused).
- Tests: about 44 in 15 files, mostly unused values, `var` that should be `let`, and main-actor calls.

After that CI treats compiler warnings as errors in the test job and the app job. The flag is passed by the workflow, not set in `Package.swift`, so a contributor on a newer compiler can still build.

**Sanitizers.** `.github/workflows/sanitizers.yml`, weekly and by hand (`workflow_dispatch`), same runner and the same read-only settings:
- Address and undefined-behaviour sanitizers over the suite, without the tests that count mallocs (the counter is blind under Address Sanitizer).
- Thread sanitizer over the hand-off and stress suites, with `GROOVY_TSAN=1` for `ConcurrentEditStressTests`.

A finding in app code that has a small, clear fix and does not change the sound is fixed in the item. Any other finding goes to the backlog with its report, and is suppressed by name with a comment pointing there, so the weekly run stays meaningful. A suspected memory error in the audio path is reported to the user at once instead.

**Done when:** a clean debug build with tests and a clean Release app build print no compiler warnings, and CI fails on a new one (proved once with a deliberate warning); both sanitizer runs finish locally with no unsuppressed finding; every suppression names a backlog entry; fixtures and export pins unchanged; full suite green.

**After the merge:** the first manual sanitizer run on GitHub finishes green.

## Rulings

Made while writing the item A plan (`docs/plans/2026-12-18-github-ci-a-plan.md`, "Rulings").

- **R-1.** The spike log shows the second control bar failure (`compactStatus at 1020.0`) in a window that was 1020 pt wide, so it is not only the screen: on the runner's macOS 27.0.1 the bar needs slightly more room than on 27.3. 1020 pt is below the app's minimum (1080 pt), a width no user has, so that check runs only where the minimum width fits the screen. Cost if wrong: a bar that overflows at 1080 pt on macOS 27.0 goes unseen by CI, as it does today. The log does not say by how much it overflowed (the 113 pt volume slider moved into the overflow menu), so the 60 pt of headroom up to 1080 is not proven on 27.0.1; `TODO.md` has a line for it.
- **R-2.** Only the two failing tests are guarded. The other minimum-width tests also run in a window shrunk to 1024 pt on the runner and pass there, which is a stricter check, so they stay. Cost if wrong: one of them fails on a later image and needs the same guard.
- **R-3.** Both 120 s bounds in `mainActorRunsDuringRender` go to 600 s: the wait for the main-actor task and the wait for the render to start sit in the same queue.

Made while writing the item B plan (`docs/plans/2026-12-18-github-ci-b-plan.md`, "Rulings"; item B is implemented).

- **B R-1.** The tests that count mallocs keep running under the sanitizers; only the seven positive controls are skipped (the counter is blind there, so they must fail). This refines "without the tests that count mallocs" above.
- **B R-2.** `StreamedIdentityGuardTests/guardCase` is skipped in the address run and is not a finding: instrumentation stops clang fusing `sin` and `cos` into `__sincosf_stret`. A plain build with `-ftrivial-auto-var-init=pattern` keeps every recorded hash.
- **B R-3.** `BackgroundExportTests/mainActorRunsDuringRender` is skipped in the address run (time-bound; `ci.yml` runs it).
- **B R-4.** Address and undefined behaviour share one run, with `-fno-sanitize-recover=undefined`, so a finding stops the run.
- **B R-5.** These skips do not suppress a finding (there was none), so they need no backlog entry.
- **B R-6.** SwiftPM passes `-Wno-unused-function`, `-Wno-unused-variable`, `-Wno-return-type` and a few more to clang, so those warnings fail only the app job. Accepted: every pull request runs both jobs. Cost if wrong: such a warning in C++ that only a debug build compiles goes unseen.

## Docs

`docs/testing.md` gets a "CI" section (what runs where, the runner, what to do when only exact hashes fail there); `CLAUDE.md` one line pointing to it.

## Out of scope

Signing, TestFlight uploads, the CPU benchmark and `ReleaseFidelity` on CI, branch protection, linters and static analysis, and running CI on Codeberg.
