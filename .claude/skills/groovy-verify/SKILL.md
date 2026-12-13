---
name: groovy-verify
description: Run the Polytope verification gate (build, full tests, audio-thread safety, Xcode project sync, emoji scan, release benchmark for DSP changes) and assess the result. Use after every change and as the last step of every loop item.
---

# groovy-verify

A change is only done when this is green. Run it in the worktree you are verifying; compare against the branch it started from (`BASE`, e.g. the loop branch).

1. `swift build` (clean, no new warnings in the files you changed).
2. `GROOVY_FIXTURE_AUDIT=$S/audit-debug.txt swift test` (full suite; note the test count; `$S` a scratch directory, the file removed first), then `GROOVY_FIXTURE_AUDIT_CHECK=$S/audit-debug.txt swift test --filter FixtureOrphan`: no stored fixture that no test read (an orphan is removed with its test, or its test is restored).
3. `swift test --filter AudioThreadSafetyTests` again on its own when the render callback, `StreamingVoices`, `GroovyDSP` or anything the callback reads changed. `firstStepNoAlloc` has been flaky in parallel runs (a test-rig metadata quirk, fixed in the choke groups work); a failure there that does not repeat on its own is reported, not ignored.
4. Xcode project in sync: if `git diff --name-status BASE...HEAD` adds, removes or renames a file under `Sources/`, run `xcodegen generate` and check `git diff --exit-code GroovyBox.xcodeproj` (a change means the project was not regenerated: commit it).
5. No emojis: `git diff BASE...HEAD | grep '^+' | perl -CSD -ne 'print if /\p{Extended_Pictographic}/'` prints nothing.
6. Only if DSP, the render callback or `Sources/GroovyDSP` changed: `GROOVY_FIXTURE_AUDIT=$S/audit-release.txt GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter "StreamingBenchmark|ReleaseFidelity"` (the file removed first), then the release orphan check `GROOVY_FIXTURE_AUDIT_CHECK=$S/audit-release.txt GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ReleaseFixtureOrphan` (no `release-*` fixture that no release test read). Every `RELEASE FIXTURE` line must be at or below -120 dB (and `releaseReplaysDebugFixtures` green; `exact true` on this Mac). Without `GROOVY_BENCH=1` ReleaseFidelity passes silently, so a green run without those lines proves nothing. Compare the mean column with the previous run noted in the design or plan (or on `BASE`). Judge the mean and the p99: every whole-callback case has a hard bar of thread-CPU p99 under 25 % of the 512-frame budget (a failing case fails the gate; never raise the bar to pass). The max column is report-only: one block, it spikes on this machine with mean and p99 unchanged.
7. Report briefly:
   - `VERIFY: GREEN (<n> tests)` or `VERIFY: RED — <first error in one line>`
   - bench means, when run.

Rules:
- Don't silently fix something outside the item's scope to get the gate green. If it was already red on `BASE`, say so.
- Disabling a test, loosening a threshold or tolerance, or skipping a step is only allowed when named in the report as a deliberate choice with a reason (and recorded as a `Ruling:`).
- There is no app screenshot step: what only the ear or the eye can judge goes on the batch hand-check list.
