# GitHub Actions CI, item B -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The code builds without compiler warnings and CI keeps it so; the address, undefined-behaviour and thread sanitizers run weekly on GitHub.

**Architecture:** Task 1 clears every warning without changing behaviour or sound. Task 2 turns warnings into errors in `ci.yml` through command-line flags and adds `scripts/ci/sanitizers.sh`, which holds the sanitizer commands and the skipped tests with their reasons, and `sanitizers.yml`, which calls it.

**Tech Stack:** Swift 6.4, C++20, SwiftPM, xcodebuild, clang sanitizers, GitHub Actions.

**Spec:** `docs/plans/2026-12-18-github-ci-design.md` (item B).

## Measured while planning (2026-12-18, this Mac, the loop branch at `e140994`)

- Clean debug build with tests: 61 distinct warnings, 6 of them in `Sources/GroovyBox`, none in C++. The Release app build adds two in C++.
- Address sanitizer, full suite, 174 s: no memory error. Eight test functions fail. Seven are positive controls of the malloc counter, which is blind under it: `AudioThreadSafetyTests/mallocCounterSeesSwiftAndC()` and `MasterFixtureTests/{compressor,limiter,tape,transformer,valve,console}CreateDestroyBalanced()`. The eighth is `StreamedIdentityGuardTests/guardCase(_:)`, for 5 of its cases.
- Address plus undefined behaviour (`--sanitize=address -Xcxx -fsanitize=undefined`), 298 s: the same eight and no `runtime error`. `--sanitize=undefined` alone does not link (swiftc leaves out the runtime for the C++ target); the address sanitizer's runtime has it.
- Thread sanitizer over `ConcurrentEditStressTests|TripleBufferTests|AudioThreadSafetyTests`, 50 s: no data race; only `mallocCounterSeesSwiftAndC` fails.

## Global Constraints

- No change in behaviour or sound: fixtures and export pins pass untouched; nothing is re-recorded.
- Warnings are fixed, not silenced: no `nonisolated(unsafe)`, `@unchecked Sendable` or `@preconcurrency` in `Sources/`; in tests only where a test shares a raw pointer between threads on purpose, with a comment saying why it is safe.
- No test loses an assertion, a case or its meaning.
- The warnings-as-errors flags are passed by the workflow, never set in `Package.swift` or `project.yml`.
- Workflow rules of item A: runner `xcode-27`, `defaults: run: shell: bash` (it turns on `pipefail`; without it a red run piped through `tee` is green), `DEVELOPER_DIR=/Applications/Xcode_27.3.app/Contents/Developer`, `permissions: contents: read`, no secrets, `persist-credentials: false`, actions pinned by the commits `ci.yml` uses.
- No emojis. Never push. End commit messages with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Rulings

- **R-1.** The tests that count mallocs keep running under the sanitizers; only the seven positive controls listed above are skipped. The counter reads zero there, so the counting proves nothing, but these tests drive the render path hardest, which is what the sanitizers should watch. (The design says "without the tests that count mallocs".) Cost if wrong: none but time.
- **R-2.** The `StreamedIdentityGuardTests` hash case is skipped under the address sanitizer and is not a finding. The five hashes are the same in every run, the same with fresh heap memory filled with 0x00, 0xBE and 0xFF, and the plain build keeps its recorded hashes with malloc scribbling on: not uninitialised heap memory. The cause is visible in the object code: instrumentation stops clang from fusing `sin(x)` and `cos(x)` into `__sincosf_stret` (the Darwin libm gotcha in `CLAUDE.md`; the two differ by an ulp in some arguments). Calls to `__sincosf_stret`, plain against instrumented: `Waveguide.o` 9 to 5, `LayeredTransient.o` 6 to 3, `DualOscNoise.o` 2 to 1, `Stochastic.o` 2 to 1; these are the four engines whose hashes move. Task 2 Step 5 checks uninitialised stack variables as well. The skip drops the whole function (all its cases), under the address sanitizer only. Cost if wrong: a real uninitialised read in a voice goes unseen.
- **R-3.** `BackgroundExportTests.mainActorRunsDuringRender` is skipped in the address run: it is a time-bound test whose main-actor queue already took 320 s on the runner without a sanitizer. Cost: none, `ci.yml` runs it.
- **R-4.** Address and undefined behaviour share one run, with `-fno-sanitize-recover=undefined`, so a finding stops the run instead of only printing.
- **R-5.** The skips of R-1 to R-3 do not suppress a sanitizer finding (there is none), so they get a reason in the script and no backlog entry. The design's rule (a suppression names its backlog entry) applies to findings. Cost: none.

## Review Focus

- A sanitizer finding that only prints a report while the job stays green: both runs must exit non-zero on a planted error.
- A warning in a file that only the Release app build compiles (C++ behind `#if`): the app job must fail on it.
- `swift test` after a build with other flags rebuilds without them: the test step must use the same flags as the build step.
- A skipped test that is renamed later: the skip silently stops matching and the run goes red, which is right; a skip pattern that matches more than it names is wrong.
- A test "fixed" by dropping the value it was meant to check.

---

### Task 1: No compiler warnings

**Files (warning sites, line numbers at `e140994`):**
- `Sources/GroovyBox/SynthEngines/VosimEngine.swift:112`, `Views/DynamicsPanel.swift:112`, `Views/HitPickerBanner.swift:45`, `Views/OverflowRow.swift:107`
- `Sources/GroovyDSP/Scream.cpp:267` (`kDiodeHpA` unused), `Sources/GroovyDSP/VoicePool.cpp:155` (`traceCall` unused without `GDSP_DEBUG_PROBES`)
- Tests: `StreamingBenchmarkTests` (bench target), `AudioThreadSafetyTests`, `CleanupRenderIdentityTests`, `EuclideanDelayTests`, `FilterHandoverSweepTests`, `KnobHaloTests`, `LFOTests`, `ModulationReachTests`, `PatternPresetTests`, `PipelineTests`, `SongPlaybackTests`, `SyncedLFOGridTests`, `TrackFXChainTests`, `TrackLengthIdentityTests`, `VoicePoolHardeningTests`, and the suites whose `#expect` calls main-actor statics (reported as "macro expansion"; find them by the function names `focusRingSide`, `haloOpacity`, `bandBounds`, `haloArcTrim`, `haloPoint`, `nudged`, `snapped`, `tooltipText`, `isNewGesture`, `needsLiveHalo`).

- [ ] **Step 1:** Save the release object code for later: `GROOVY_BENCH=1 swift build -c release --scratch-path <scratch>` and keep `GroovyDSP.o`.
- [ ] **Step 2: App code.** `VosimEngine`: `let`. `DynamicsPanel`: `import Combine`. `HitPickerBanner`: capture the value (`{ [reduceMotion] content, cue in`). `OverflowRow`: read `Self.space` into a local constant in `body` and use that in both places. `traceCall`: put the whole function inside the `#if defined(GDSP_DEBUG_PROBES)` its callers already use. `kDiodeHpA`: check in `Scream.cpp` how the `3 s^3` term is computed; use the constant where the number is written out if that leaves the arithmetic the same, otherwise remove it and keep its comment.
- [ ] **Step 3: Tests.** `var` to `let`; remove or `_ =` a value only when the test really does not need it (if it looks like a forgotten check, add the check and say so in the report); `@MainActor` on the test or suite that calls main-actor statics; pointer captures as the constraints allow.
- [ ] **Step 4:** Prove it from clean scratch paths: `swift build --build-tests -Xswiftc -warnings-as-errors -Xcxx -Werror` and `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Release -destination 'generic/platform=macOS' -derivedDataPath <scratch> CODE_SIGNING_ALLOWED=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES build`. Expected: both succeed, and `grep "warning:"` on the logs of the same builds without the flags finds no compiler warning. (`appintentsmetadataprocessor` prints a note that is not a compiler warning.)
- [ ] **Step 5:** Rebuild the release object as in Step 1 and compare the disassembly (`otool -tv`, addresses stripped) and the constant sections (`otool -s __TEXT __literal4`, `__literal8`, `__const`). Expected: the same. Report any difference with its function.
- [ ] **Step 6:** `swift test`. Expected: PASS with the same number of tests as before (3135). Commit: `chore: clear all compiler warnings`.

### Task 2: Warnings as errors, sanitizers and docs

**Files:**
- Modify: `.github/workflows/ci.yml`
- Create: `scripts/ci/sanitizers.sh` (executable), `.github/workflows/sanitizers.yml`
- Modify: `docs/testing.md` (section "CI"), `CONTRIBUTING.md` (one line: CI fails on compiler warnings), `README.md` (folder map, only if its text no longer fits), `docs/plans/2026-12-18-github-ci-design.md` (status, rulings)

**Interfaces:**
- `scripts/ci/sanitizers.sh address|thread [scratch-path]` (default scratch path `.build-sanitizer-<name>`, added to `.gitignore`): runs the suite and exits non-zero on a test failure or a sanitizer finding.

- [ ] **Step 1: `ci.yml`.** Test job: the flags `-Xswiftc -warnings-as-errors -Xcxx -Werror` in one job-level `env` value used by both `swift build --build-tests` and `swift test`. App job: `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES`.
- [ ] **Step 2: Prove it once** in a scratch clone: an unused `let` in a Swift app file fails the test job's build command; an unused `static` function in a C++ file behind `#if !defined(GDSP_ALLOC_COUNTER)` (so only Release sees it) passes there and fails the app job's command. Output in the report.
- [ ] **Step 3: `sanitizers.sh`.**
  - `address`: `swift test --sanitize=address -Xcxx -fsanitize=undefined -Xcxx -fno-sanitize-recover=undefined`, with one `--skip` per function of R-1 (seven), R-2 (`StreamedIdentityGuardTests/guardCase`) and R-3 (`BackgroundExportTests/mainActorRunsDuringRender`), grouped under a comment with the reason.
  - `thread`: `GROOVY_TSAN=1 TSAN_OPTIONS=halt_on_error=1 swift test --sanitize=thread` with `--filter` over `ConcurrentEditStressTests|TypedParamsStressTests|TripleBufferTests|AudioThreadSafetyTests|HandoffIdentityTests|LiveRecorderTests`, skipping `mallocCounterSeesSwiftAndC`.
  - Each skip names one test function. Check with `swift test list` that each pattern matches exactly that function.
- [ ] **Step 4: Prove that findings fail** in a scratch clone, one at a time, each called from a test that the run covers: a heap read one past the end and a signed integer overflow in C++ (both must fail the `address` run and print the report), and a plain `Int` written by two threads without a lock (must fail the `thread` run). Run one of them through the same `| tee` line as the workflow under `bash -eo pipefail` and show the exit code. Output in the report; nothing of it is committed.
- [ ] **Step 5: Close R-2's gap.** `swift test --filter StreamedIdentityGuard` with `-Xcxx -ftrivial-auto-var-init=pattern` in its own scratch path. Expected: the recorded hashes still match, so no voice reads an uninitialised stack variable. If they do not match, repeat with `=zero`: the same hashes in both runs are a pass (code generation), hashes that differ between the two are a real finding: stop and report BLOCKED.
- [ ] **Step 6:** Run both modes in full on the worktree. Expected: both exit 0. On any finding: stop and report BLOCKED with the full report; do not skip, suppress or fix it yourself.
- [ ] **Step 7: `sanitizers.yml`:** name `Sanitizers`; `schedule` (`cron: "17 3 * * 1"`) and `workflow_dispatch`; the rules of item A, including `defaults: run: shell: bash`; a matrix job over `address` and `thread` with `fail-fast: false`, timeout 120 minutes, running the script through `tee` and uploading the log unless it succeeded. Lint with actionlint 1.7.12 as in item A's plan. Expected: no findings.
- [ ] **Step 8: Docs.** `docs/testing.md` "CI": warnings are errors there and how to get the same locally; the sanitizer workflow, how to run the script locally, what it skips and why, and what to do with a finding (a small clear fix at once; anything else goes to the backlog, with a suppression by name that points there; a suspected memory error in the audio path goes to the user at once); GitHub stops scheduled workflows after 60 days without activity in the repository. The design: item B implemented, with R-1 to R-5.
- [ ] **Step 9:** `git diff --stat e140994 -- Tests/GroovyBoxTests/Fixtures` prints nothing. Commit: `chore: CI fails on warnings, weekly sanitizer runs`.
