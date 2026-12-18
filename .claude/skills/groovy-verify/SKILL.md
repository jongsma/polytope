---
name: groovy-verify
description: Run the Polytope verification gate (build, full tests, audio-thread safety, Xcode project sync, emoji scan, release benchmark for DSP changes) and assess the result. Use after every change and as the last step of every loop item.
---

# groovy-verify

A change is only done when this is green. Run it in the worktree you are verifying; compare against the branch it started from (`BASE`, e.g. the loop branch).

1. Build with the same strict flags as CI, so a warning fails here and not on GitHub: `swift build --build-tests -Xswiftc -warnings-as-errors -Xcxx -Werror`. If anything under `Sources/`, `project.yml` or the Xcode project changed, also the Release app build, which alone catches some C++ warnings (an unused function or variable): `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Release -destination 'generic/platform=macOS' -derivedDataPath $S/dd CODE_SIGNING_ALLOWED=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES build`. Pass the same `-Xswiftc -warnings-as-errors -Xcxx -Werror` to every debug `swift test` below, or it rebuilds without them.
2. `GROOVY_FIXTURE_AUDIT=$S/audit-debug.txt swift test` (full suite; note the test count; `$S` a scratch directory, the file removed first), then `GROOVY_FIXTURE_AUDIT_CHECK=$S/audit-debug.txt swift test --filter FixtureOrphan`: no stored fixture that no test read (an orphan is removed with its test, or its test is restored).
3. Only if `AudioThreadSafetyTests` failed in the full run: run `swift test --filter AudioThreadSafetyTests` on its own. `firstStepNoAlloc` has been flaky in parallel runs (a test-rig metadata quirk); a failure that does not repeat on its own is reported, not ignored. A failure that repeats is red.
4. Xcode project in sync: if `git diff --name-status BASE...HEAD` adds, removes or renames a file under `Sources/`, run `xcodegen generate` and check `git diff --exit-code GroovyBox.xcodeproj` (a change means the project was not regenerated: commit it).
5. No emojis: `git diff BASE...HEAD | grep '^+' | perl -CSD -ne 'print if /\p{Extended_Pictographic}/'` prints nothing.
6. Only if DSP, the render callback or `Sources/GroovyDSP` changed: `GROOVY_FIXTURE_AUDIT=$S/audit-release.txt GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter "StreamingBenchmark|ReleaseFidelity"` (the file removed first), then the release orphan check `GROOVY_FIXTURE_AUDIT_CHECK=$S/audit-release.txt GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ReleaseFixtureOrphan` (no `release-*` fixture that no release test read). Every `RELEASE FIXTURE` line must be at or below -120 dB (and `releaseReplaysDebugFixtures` green; `exact true` on this Mac). Without `GROOVY_BENCH=1` ReleaseFidelity passes silently, so a green run without those lines proves nothing. Compare the mean column with the previous run noted in the design or plan (or on `BASE`). Judge the mean and the p99: every whole-callback case has a hard bar of thread-CPU p99 under 25 % of the 512-frame budget (a failing case fails the gate; never raise the bar to pass). The max column is report-only: one block, it spikes on this machine with mean and p99 unchanged.
   **Skip this step when the compiled C++ is identical** (it takes about 20 minutes) and the Swift render callback did not change. Proof: in one worktree, so the paths are the same, check out `BASE` and then `HEAD` and build each with `GROOVY_BENCH=1 swift build -c release --scratch-path $S/<base or head>`; copy `out/Products/Release/GroovyDSP.o` from each scratch path, run `strip -S` on both copies and compare them with `cmp`. No difference: skip, and report "bench skipped, C++ object identical". Any difference: run the step.
7. Report briefly:
   - `VERIFY: GREEN (<n> tests)` or `VERIFY: RED — <first error in one line>`
   - bench means, when run.

Rules:
- Don't silently fix something outside the item's scope to get the gate green. If it was already red on `BASE`, say so.
- Disabling a test, loosening a threshold or tolerance, or skipping a step is only allowed when named in the report as a deliberate choice with a reason (and recorded as a `Ruling:`).
- There is no app screenshot step: what only the ear or the eye can judge goes on the batch hand-check list.
