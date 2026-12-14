# Post-migration clean-up B: fix the mirrored quirks, one at a time -- plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the C++ FX lose the six Swift quirks they still mirror, each as its own measured commit: the Euclidean grid at a literal 44100, Darwin libm sites, NaN latching in the master stages, accumulating ramps, the 96 kHz cap, and the duplicate rate clamp.

**Architecture:** one task per quirk, smallest first. Each task follows the same measurement protocol (below): dump every fixture render with the old code, change the C++, dump again, compare, re-record the moved fixtures with a reason, re-pin moved export hashes, and commit with the measured difference per family in the body. A final task runs the whole-branch review fixes, the docs left over, and the verification (full suite, audio-thread safety, release fixtures, three interleaved release bench runs).

**Tech Stack:** C++20 GroovyDSP (C API), Swift 6 / Swift Testing, SwiftPM. Stored C++ fixtures (`docs/testing.md`, "Stored C++ fixtures").

**Plan review (Fable, 2026-12-13):** accepted; C1 (NaN oracle), I1-I6 and M1-M9 folded into rulings 2, 4, 5, 6, 7, 11, 13 and Tasks 1-6.

**Spec:** `docs/plans/2026-12-12-post-migration-cleanup-design.md`, "Item B" (binding). Context: `docs/plans/2026-12-12-post-migration-cleanup-a-plan.md` (fixture store, As built); CONTRIBUTING "Adding or Changing an Effect".

## Global Constraints

- One commit per quirk, carrying its measured difference ("Each fix records its measured difference (peak dB against the previous render) in its commit and in the plan's As built").
- Moved fixtures are re-recorded with `GROOVY_FIXTURE_REASON` naming the quirk; never re-record a fixture the task did not mean to move.
- "Anything louder than -60 dB goes on the hand-check list with what to listen for" (As built, below).
- A test per quirk proves the fix and is shown red on the old code once (paste the failing line into the task's report).
- Zero audio-thread allocations (`AudioThreadSafetyTests`, malloc counter around every new render path).
- "release benchmark means do not rise more than 2 %" (three interleaved runs, Task 7).
- C++ rules of CLAUDE.md: `GDSP_NONBLOCKING` on audio-thread functions (and on out-of-line definitions), `-ffp-contract=off`, no allocation, lock or libm-added-by-us on the audio path; storage sized at create.
- The Swift reference synth engines and the voice ports (`Voices`, per-engine `.cpp`) are out of scope: they must stay bit identical to the Swift engines, so no voice file is touched.
- Beta may change old sound (user decision); no preset migration.
- No emojis. Commit prefixes per CLAUDE.md, first line < 70 chars, each commit ends with the session's `Co-Authored-By` / `Claude-Session` lines. Never push; never touch `main` or the loop branch; never tick `TODO.md`.
- Reviews on Fable.

## Measurement protocol (every task that moves sound: Tasks 2-6)

`$S` = `/private/tmp/claude-501/s/023599546467/scratchpad/cleanup-b/task<N>` (never under `Tests/`).

1. Before touching code: `GROOVY_FIXTURE_DUMP=$S/before swift test` (full suite, debug). If the task can move release families, also `GROOVY_FIXTURE_DUMP=$S/before-rel GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ReleaseFidelity`.
2. Write the task's proof test, run it, record the red line.
3. Change the C++.
4. `GROOVY_FIXTURE_DUMP=$S/after swift test` (and the release dump to `$S/after-rel`). Failures are expected here (moved fixtures, moved hash pins); note them.
5. `GROOVY_FIXTURE_COMPARE=$S/before:$S/after swift test --filter FixtureCompareTests/compareDumps 2>&1 | grep "FIXTURE COMPARE"` > `$S/compare.txt` (and the release pair to `$S/compare-rel.txt`). Every family a task does not name in its "Expected moves" must show -inf; anything else is a bug in the task, not a re-record.
6. `GROOVY_RECORD_FIXTURES=1 GROOVY_FIXTURE_REASON="clean-up B: <quirk>" swift test` (release: the same with the release command filtered to `ReleaseFidelity`). The full-suite record run exits 1 on `FixtureTests` "record refuses an unexplained entry" (it expects no reason in the environment and writes only to its temporary store); that failure is expected, everything else must pass.
7. Export hash pins (`docs/testing.md`, "Identity guards"; `FILTERREF` too): a pin the change moves is re-pinned to the printed value, listed by test name in the commit. A pin moving in a task whose Expected moves do not reach whole-app renders is a bug.
8. `swift test` (full, no variables): green. `swift test --filter AudioThreadSafety`: green.
9. Commit. Body, per family from the compare and the record: `<family>: <n> keys re-recorded, max movedDB <x> dB, max full-render diff <y> dB; above -60 dB: <key>, ...` (or "none"), then the moved hash pins, then the proof test's red line. Copy the same lines into the plan's As built.

## Review Focus

1. **A fixture moved by the wrong task.** A compare line in a family the task does not expect (for example `delay` moving in the NaN task) means a second behaviour change slipped in. Owning step: protocol step 5, in every task; the reviewer checks `$S/compare.txt` against the task's Expected moves.
2. **Non-finite input at a block's edge.** A NaN or inf on the first or last frame of a block, or on one channel only, must still recover by the next block (a block-end check that reads only one channel or only the last output misses it). Owning test: Task 4 `MasterNaNRecoveryTests.recoversWithinOneBlock` (frames 0, 255 and 511, left only, right only).
3. **A ramp called more or fewer times than its frame count.** Spring and Modal call several ramps per sample; a ramp whose `next()` runs past `frames` must hold the target, not overshoot. Owning test: Task 5 `ExactRampTests.holdsTargetPastEnd`.
4. **Rates outside the clamp.** 0, negative, 44100, 96001, 192000 and 400000 must give the documented rate (<= 0 is 44100, above 192000 clamps) for every FX unit, and the track FX must agree with `clampRate`. Owning tests: Task 1 `TrackFXRateClampTests`, Task 3 `HighRateFXTests.ratesClamp`.
5. **The portable functions at the edges of their sites' ranges.** `sin`/`cos` at 0, pi/2, pi and near Nyquist (w0 close to pi), `exp2` at the Valve bias ends (-2.5, 2.5), NaN and infinities; a portable function that is wrong only at its range edge (for example cephes octant reduction at exactly pi/4 multiples) would pass a mid-range accuracy check. Owning test: Task 6 `PortableMathTests` (golden bit patterns plus accuracy against double libm on dense sweeps of each site's range).

## Rulings (decisions the spec leaves open; cost if wrong)

1. **Order:** Task 1 duplicate clamp (quirk 6, no sound change), Task 2 Euclidean rate (1), Task 3 192 kHz (5; builds on Task 1's single clamp), Task 4 NaN (3), Task 5 ramps (4), Task 6 portable libm (2, the widest change last so its -80 dB moves do not hide the smaller ones). (Cost: none.)
2. **Quirk 6 has no sound change.** Its proof is a pin (`gdsp_fx_stutter_capacity == 4 * clampRate(rate)` across the rate list) plus a source pin (no `kMaxSampleRate` in `TrackFX.cpp`, red on the old code); the measured difference in its commit comes from the protocol's dump / compare (expected all -inf). The capacity half goes red in Task 3 (192000 expected). (Cost: none.)
3. **Euclidean: every `rebuildTaps` call uses the unit's rate** (`create`, `update`, `reset`; `process` already does). At 44.1 kHz the output is bit identical; at 48 and 96 kHz the taps move to their right times. The app runs at the device rate, so a 48 kHz user hears the taps 8.8 % later than before: hand-check. (Cost if wrong: none; the old grid was a bug.) **Correction (Task 2 build):** the app creates every FX unit at `Const.sampleRate` (44100), not the device rate, so the app's sound is bit identical and the change only matters to hosts at other rates (the plugin); no hand-check in the app.
4. **One FX rate cap, 192000, for every `clampRate` user** (delays, reverbs, master units, and the track FX after Task 1), as `kMaxFXSampleRate` in `DSPCore.h`. The voices' `kMaxSampleRate` (96000, sizing the Waveguide and PitchSweepDrum lines) stays: the spec names the reverbs and master units, and raising it doubles voice storage for 32 voices. A 192 kHz session therefore plays voices with lines clamped as today (low Waveguide notes above 96 kHz). Delays follow the cap too because they share `clampRate`, and a delay clamped at 96 kHz inside a 192 kHz session plays every time at half length. Memory at 192 kHz, allocated and value-initialised at create: the track FX stutter buffers 7 lanes x 2 x 4 s x 192000 x 4 B = about 43 MB (about 21 MB at today's 96 kHz cap), each Euclidean unit 8 s per side = about 12 MB (up to six), the rest in proportion; only sessions at that rate pay. (Cost if wrong: voices at 192 kHz stay as they are, a follow-up item.)
5. **NaN recovery covers every master stage that latches, not only the compressor and tape.** Measured on `085f7579` (one NaN at frame 100 of block 5, hot input, each stage alone): Compressor, Tape and Valve output finite but stay different from the clean render to the end (their envelopes / filter states hold the NaN), Transformer and Console output NaN to the end (Console only for NaN, not inf), the Limiter recovers (its own guard). Fix: each of the five stages checks its recursive scalar states at the end of every block (one `isfinite` per state, a few per stage per block) and, if any is non-finite, runs its own reset (the function `gdsp_master_unit_reset` runs for it). The NaN block itself may stay bad from the NaN on; the next block is clean. A per-sample guard (or a per-block input accumulator) was rejected: it costs on every sample and the spec asks only for recovery within one block. Consequence (review C1): a non-finite input that no state latches (Compressor with NaN on R only, since `swiftMax` drops a NaN second argument; Console with inf, absorbed by its tanh slew) triggers no flush; it is already harmless, so the test asks only that the output be finite from the next block on, and asks bit identity with a reset render only where a state latches. The Limiter's guard stays. Delays and reverbs already flush per block and are out of scope. (Cost if wrong: one block of a stage's own garbage after a NaN.)
6. **Exact ramps: one shared formula.** `delay::Ramp` (`DelayCore.h`, used by every reverb and every delay's MIX) and the FDN / Diffusion per-line gain ramps (`rampGains += gainStep`) compute sample `i` (1-based) of an `n`-sample ramp as `i >= n ? target : start + float(i) * step`, `step = (target - start) / float(n)`, through one inline `gdsp::delay::rampAt(start, step, target, i, n)`. The FDN / Diffusion gain ramps become `Ramp` instances (one per line), so there is one implementation and the step is `/ float(n)` everywhere (today's `* invFrames` goes). `snap(v)` and `land()` set `start = target = current = v` (land: the target), `index = 0`, `count = 0`, so a `next()` after them returns the target (an unprimed `beginBlock` snaps and its caller still calls `next()` every sample). Left non-landing by design, outside the spec's reverbs: PitchShift's own mix and gain ramps (`a + d * (i + 1) / n`, exact at `i + 1 = n` already) and the send gate (portable `start + i * step` with clamps); listed in As built. The delays move too (their MIX ramps share `Ramp`); fixing only the reverbs would need a second ramp type. (Cost if wrong: last-bit moves in the delay fixtures, measured and reported.)
7. **Portable libm, scope.** "Portable" = a C++ implementation with no libm call and every constant a bit pattern, giving the same bits on any IEEE-754 platform under `-ffp-contract=off` (the `PortableTanh.h` pattern). Covered, in FX code only (never a voice):
   - (a) every `std::tanh` in `MasterTape.cpp`, `MasterTransformer.cpp`, `MasterValve.cpp`, `MasterConsole.cpp` (per-sample and the per-block companions they are subtracted from, such as Console's `tanhB`, so zero in stays zero out) -> `portableTanh`;
   - (b) every float `std::sin` / `std::cos` of one argument that Darwin fuses into `__sincosf_stret` (the `SwiftBiquad.h` factories, `ReverbSpring.cpp` rotation, `DelayPerBand.cpp` crossover, `ReverbModal.cpp` including its lone `sin(w0)` mode-gain site, so bandpass and gain share one function) -> `portableSin` / `portableCos`;
   - (c) every float `std::exp2` and float `std::pow(2, x)` (Darwin rewrites it to `exp2f`): `MasterValve.cpp` `q`, `ReverbGranular.cpp` pitch ratios -> `portableExp2`.
   - (d) **Widened (coordinator, 2026-12-13), gated by the bench:** the per-sample float libm calls on the master path of the same class: the Compressor's per-sample `log10f` and `pow(10, x)` (Darwin `__exp10f`), the Limiter's per-sample `log10f` / `pow(10, x)`, Tape's per-sample wow / flutter `sinf`, any per-sample `expf` in a master stage, and with them the SwiftBiquad `peak` / `highShelf` `pow(10, x)` (per block, cheap) -> `portableLog10`, `portableExp10`, `portableSin`, `portableExp` (`PortableMath.h`; `portableExp` the general-range cephes expf, distinct from `PortableTanh.h`'s [0, 18] helper). Built as a second measured commit of quirk 2 after the (a)-(c) commit (`fix: portable log10, exp10, sin and exp on the master path`), through the full protocol, so each half has its own measured difference. Included only if the bench screen of that commit stays within 2 %; a site that breaks the budget stays uncovered. Everything still uncovered after Task 6 is listed exactly (file, line, call) in As built and as one `TODO.md` backlog line (not the Loop queue): "Portable libm follow-up: <sites>". The "Not covered" list below shrinks accordingly; double-precision sites and `Filter.cpp` stay a follow-up.
   **Superseded by coordinator rulings (see R-a..R-e, rulings 16-19, and As built):** the master path's part of the paragraph below was done after all (ruling 7 (d), reverted by R-a, re-landed by R-e), so the Compressor's and Limiter's per-sample `log10` / `pow(10, x)`, Tape's per-sample `sin`, the per-block `exp`s and the `pow(10, x)` shelves of `SwiftBiquad.h` are portable now; what is left on the master path is `sqrt` and Valve's per-block `powf`. The rest of the list (BBD, Plate, Diffusion and Granular `sin` / `cos`, Modal and Spring `tanh`, the double-precision sites, `Filter.cpp`) still stands. The paragraph is kept as written:

   Not covered, listed in As built as remaining work: `std::pow(10.0f, x)`, which Darwin rewrites to `__exp10f` (the SwiftBiquad `peak` / `highShelf` `A`, per block; the Compressor and Limiter, per sample); single `expf` / `powf` / `log10f` / `sinf` calls (standard on every platform, last-bit differences only; per-sample ones are the Compressor and Limiter `log10`/`pow`, the Tape wow and flutter `sin`, BBD, Plate, Diffusion and Granular `sin`/`cos`, Modal and Spring `tanh`); the double-precision sites (`PitchShift.cpp` `exp2`/`cos`/`sin`, `Delay.cpp` `pow(2.0, x)`: a double ulp almost never reaches the float output); `Filter.cpp` (never a Swift mirror, its own follow-up). Cost, stated plainly: after this item no master chain is bit-portable yet. With the Compressor's per-sample `log10f` / `powf` at the head of the chain, the `pow(10, x)` shelves and Tape's per-sample `sinf`, a Windows build will still miss by about -80 dB through Tape / Transformer / Valve until those and `Filter.cpp` are done (a follow-up item); the fixture tolerance absorbs single-call last bits everywhere else.
8. **Portable functions live in a new `Sources/GroovyDSP/PortableMath.h`** (`portableSin`, `portableCos`, `portableExp2`, cephes `sinf`/`cosf`/`exp2f` algorithms), with C pins `gdsp_portable_sin`, `gdsp_portable_cos`, `gdsp_portable_exp2`. `PortableTanh.h` stays untouched (its `release-tanh` fixtures pin it). Domain: sin/cos reduce by octant with the three-part pi/4 (cephes DP1..DP3, accurate for |x| < 8192; larger |x| returns a finite value, NaN in gives NaN out); exp2 clamps to [-126, 128) (below: 0, at or above: +inf), NaN in gives NaN out. If the bench shows Valve's oversampled `portableTanh` above budget, a branchy scalar variant that selects the same results is allowed (it must pass `PortableTanhTests` bit for bit). (Cost if wrong: an accuracy edge, caught by Review Focus 5.)
9. **ABI 20**, one bump for the branch, in Task 5 (the first task that adds C entries: `gdsp_debug_ramp`); Task 6's three pins join ABI 20. The two `gdsp_abi_version() == 19` tests move to 20. (Cost: none.)
10. **Proof of quirk 2 is a source pin plus golden tables:** `PortableMathTests.noDarwinLibmAtPortableSites` reads the covered files (via `#filePath`) and fails on any `std::tanh` in the four master stage files, any `std::sin`/`std::cos` in `SwiftBiquad.h`, `ReverbSpring.cpp`'s rotation function, `DelayPerBand.cpp`, `ReverbModal.cpp`, and any `std::exp2` or `std::pow(2` in `MasterValve.cpp` / `ReverbGranular.cpp`; red on the old code. The golden tables pin the bits so a platform with a different libm cannot drift. (Cost: a source test is brittle to renames; it names files, not lines.)
11. **NaN fixture cases move to finite renders.** The existing `runNonFiniteInput` cases (Tape, Transformer, Valve, Console), the Compressor and chain / pass 4 NaN cases (and `release-master` `masterNonFiniteInput`) re-record with the reason; the commit lists their compare lines. They are not musical and do not go on the hand-check list (say so in the commit). (Cost: none.)
12. **No release note:** `ReleaseNotes.swift` has no DRAFT entry (the newest is the shipped 0.9.2 (10)); the coordinator drafts at release. Nothing in this item is audible in the app at its fixed 44.1 kHz except the NaN recovery, the exact ramps and the portable libm (each measured; the -60 dB list decides the hand-checks); the Euclidean rate and 192 kHz matter for a host at another rate (the plugin), so no release note. (Cost: none.)
13. **192 kHz proof at the engine level (review I5).** Besides the C-API unit renders, one whole-engine render at 192000 (delay, reverb and master chain on, 512-frame callbacks, malloc counter around `renderBlock`) proves the app path. Unit allocation checks build the C param structs before the counter and call `gdsp_*_update` / `process` directly (the Swift adapters allocate in their dictionary-to-struct step). (Cost: none.) **Amended (Task 2 finding):** `SequencerEngine` runs at `Const.sampleRate` with no rate parameter, so the app-path proof is the Swift glue at 192000: `TrackFXChain(sampleRate: 192000)` running pass 3 (`processTracks`) with a delay and a reverb adopted, and a `MasterBusChain(sampleRate: 192000)` running pass 4 (`processPass4`) with every stage on, 512-frame blocks, malloc counter 0 around each call after the first. Memory (coordinator): buffers are sized for the rate the unit is created at, so 44.1 / 48 kHz memory does not grow; `TrackFXRateClampTests` keeps `(44100, 44100)` (stutter capacity 176400) and As built states the memory at 44.1 kHz next to the 192 kHz totals.
14. **Coordinator amendment to ruling 8 (Task 6): the portable functions work in double inside.** The cephes float `sinf` / `cosf` / `exp2f` the ruling named measured 1.5 ulp (13.8 ulp for cos next to 3 pi / 2) and 1.19 ulp, above the 1 ulp bar of Review Focus 5. Accepted as built: float in and out, double arithmetic inside, every constant a bit pattern, no libm but `std::floor`, 0.5 ulp measured; the reduction is exact for |x| < 2^20. (Cost: none; still the same bits on any IEEE-754 platform.)
15. **Coordinator amendment to Task 6's Expected moves: `trackfx` may move.** `TrackFXChainTests` files pass-3 and reverb-lane renders under that family (4 keys, max -77.12 dB in the first half), the same plan omission accepted in Task 5. (Cost: none.)
16. **Coordinator ruling R-a: the second half of Task 6 (ruling 7 (d)) is reverted.** With both halves the master bench cases stood at +3 to +4 % over the base, over the 2 % budget. `92990b5` is reverted; its sites (the Compressor's and Limiter's per-sample log10 / 10^x, Tape's per-sample sins, the per-block exps, the `pow(10, x)` in `SwiftBiquad.h`) go to the TODO backlog line "Portable libm follow-up" and are listed in As built. The tree must reproduce the first half bit for bit. (Cost: the master path keeps those libm calls on another platform until the follow-up.)
17. **Coordinator ruling R-b: one attempt to make Valve's oversampled tanh cheaper.** If the master cases are then within 2 % of the base on an interleaved x 3 screen, keep it; otherwise Valve's tanh goes back on libm and onto the follow-up line. (Outcome in As built.)
18. **Coordinator ruling R-d: the hand-check list is listening tasks, not keys.** Tape (saturation, wow / flutter, no hiss or pumping); the master chain and limiter on the default and a hot chain (loudness, punch, meters); the Modal reverb at long DECAY with TONE modulated. Valve at 96 kHz does not apply in the app (44.1 kHz). The large movedDB come from Tape's hysteresis and Modal's high-Q modes amplifying last-bit changes (three-way probe), with block levels within 0.027 dB.
19. **Coordinator ruling R-e: the second half of Task 6 is re-landed.** It was reverted only for the budget (ruling 16), and the batched Valve curve (ruling 17) freed the room. The revert is reverted; fixtures and hash pins must equal `92990b5`'s, verified against a fresh dump; one interleaved x 3 screen of the 12 master and reverb cases decides: keep if every case is within +2 % of the base, else revert again. (Outcome in As built.)

---

### Task 1: Track FX uses the shared rate clamp (quirk 6)

**Files:**
- Modify: `Sources/GroovyDSP/TrackFX.cpp:403` (the inline clamp in `gdsp_fx_create`)
- Create: `Tests/GroovyBoxTests/TrackFXRateClampTests.swift`

**Interfaces:**
- Consumes: `clampRate(int32_t)` (`DSPCore.h`), `gdsp_fx_create`, `gdsp_fx_stutter_capacity`.
- Produces: `TrackFXRateClampTests.rates: [(Int32, Int32)]` (input rate, expected clamped rate), which Task 3 edits.

- [x] **Step 0: Protocol step 1** (dump before).
- [x] **Step 1: Test.** `noInlineClamp`: `TrackFX.cpp` (read via `#filePath`) contains no `kMaxSampleRate` (red on the old code). `@Test("the track FX clamp their rate as clampRate does", arguments: rates)` with `rates = [(-1, 44100), (0, 44100), (44100, 44100), (48000, 48000), (96000, 96000), (96001, 96000), (192000, 96000)]`: create, `#expect(gdsp_fx_stutter_capacity(fx) == 4 * expected)`, destroy. Run: green (a pin of today's behaviour, ruling 2).
- [x] **Step 2: Code.** `const int32_t sr = clampRate(sampleRate);`. Update the `gdsp_fx_create` header comment to name `clampRate`'s rule.
- [x] **Step 3: Verify.** Protocol steps 4, 5 and 8: compare all -inf, no record.
- [x] **Step 4: Commit** `refactor: track FX take the shared sample-rate clamp`; body: the compare result ("every family -inf") and the red line.

### Task 2: Euclidean grid at the host rate (quirk 1)

**Files:**
- Modify: `Sources/GroovyDSP/DelayEuclidean.cpp` (the three `rebuildTaps(*u, 44100)` calls in `euclidCreate`, `euclidUpdate`, `euclidReset`; the "ruling 5" comment)
- Modify: `docs/engines/DELAY_EFFECTS.md` ("Sample rate (VST3 note)" paragraph: the grid now follows the host rate)
- Create: `Tests/GroovyBoxTests/EuclideanRateTests.swift`

**Interfaces:** Consumes `CppDelay` (`Tests/GroovyBoxTests/Support/CppUnits.swift`).

**Expected moves:** `delay` (Euclidean cases at 48 / 96 kHz), any `delay-lane` / `crosscheck` / `engine` Euclidean case not at 44.1 kHz. Everything at 44.1 kHz: -inf.

- [x] **Step 1: Protocol step 1** (dump before).
- [x] **Step 2: Test** `@Test("Euclidean taps sit at the same milliseconds at 44.1, 48 and 96 kHz", arguments: [44100, 48000, 96000])`: a Euclidean `CppDelay` at the rate, defaults except TIME 60 ms (unsynced), feedback 0, mix 1, filter 20000 Hz; one block of params, then a unit impulse at frame 0 and silence, rendered in 512-frame blocks for 1.1 s. Onsets = frames `i` (counted from the impulse frame) where `|x[i]| > 0.05` (with feedback 0 the wet is pure scaled impulses: the LP and DC blocker sit in the feedback path; tap amplitudes 0.18-0.58). Expected = `slot * Int(60 * rate / 1000)` for every set slot of the default 16-step / 5-tap pattern (slot 16 for step 0), so in ms every onset equals the 44.1 kHz onset in ms exactly (60 ms steps are whole samples at all three rates). `#expect(onsets == expected)`. Red on the old code at 48 and 96 kHz (onsets at multiples of 2646); paste the red line.
- [x] **Step 3: Code.** The three calls take `u->sampleRate`.
- [x] **Step 4: Protocol steps 4-9.** Commit `fix: Euclidean delay grid follows the host sample rate`. Hand-check line in As built: "Euclidean delay at 48 kHz: taps land on the step grid (before: 8.1 % early; they now sound 8.8 % later than before); listen that a synced Euclidean echo sits on the beat."

### Task 3: FX up to 192 kHz (quirk 5)

**Files:**
- Modify: `Sources/GroovyDSP/DSPCore.h` (add `inline constexpr int kMaxFXSampleRate = 192000;`, `clampRate` uses it; the `kMaxSampleRate` comment says it sizes voice storage only)
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (the "clamped to 96 kHz" / "above 96000 clamps" comments at `gdsp_fx_create`, `gdsp_delay_create`, `gdsp_reverb_create`, `gdsp_master_unit_create`)
- Modify: every FX file holding a fixed-size array or constant derived from 96 kHz (grep `96000`, `96 kHz`, `kMaxSampleRate` under `Sources/GroovyDSP` excluding voice files; today none outside `DSPCore.h` and the voices, verify)
- Modify: `Tests/GroovyBoxTests/TrackFXRateClampTests.swift` (rates: `(192000, 192000), (192001, 192000), (400000, 192000)`)
- Modify: `Tests/GroovyBoxTests/MasterFixtureTests.swift:326` (the `(192000, 96000)` rate pair becomes `(192000, 192000)`, add `(400000, 192000)`)
- Create: `Tests/GroovyBoxTests/HighRateFXTests.swift`
- Modify: `CLAUDE.md` (Master bus bullet "at most 96 kHz" -> 192 kHz; reverbs' clamp mention), `docs/engines/REVERB_EFFECTS.md`, `MASTER_BUS_EFFECTS.md`, `DELAY_EFFECTS.md`, `TRACK_FX.md` wherever a 96 kHz cap is stated.

**Expected moves:** none (no stored fixture is created above 96 kHz; the `MasterFixtureTests:326` rate pair is an `#expect`). Every family -inf.

- [x] **Step 1: Protocol step 1.**
- [x] **Step 2: Tests** in `HighRateFXTests`, all at 192000:
  - `ratesClamp`: `gdsp_master_unit_rate(create(..., r))` for `[-1: 44100, 0: 44100, 96001: 96001, 192000: 192000, 400000: 192000]`; `gdsp_reverb_predelay_samples` of a FDN with PREDELAY 50 ms at 192000 == 2 x the value at 96000.
  - `everyUnitRendersAt192k`: for every delay type 1...5, reverb type 1...6, master stage 1...6 and a track FX lane (crush, stutter on), 200 blocks of 512 of `MasterRender.hot` input with a params update every 3 blocks: every output finite, peak > 1e-3 (audible), and `gdsp_malloc_counter_begin` / `end` around the loop reads 0; the C param structs (two alternating) are built before the counter and the loop calls `gdsp_*_update` / `process` directly (ruling 13).
  - `delayTimeAt192k`: a Euclidean (unsynced 60 ms step, feedback 0, mix 1) impulse response at 192000 has its first onset (`|x| > 0.05`) at `Int(60 * 192000 / 1000) * firstSlot` frames, `firstSlot` the default pattern's first set slot (red on the old code: half of it).
  - `engineRendersAt192k` (ruling 13): the whole engine at 192000 (find how `SequencerEngine` / the offline rig takes a rate; if no path accepts one, stop and report) with a playing pattern, one track's delay and reverb on and the master chain on, 512-frame callbacks for 2 s: output finite and audible, malloc counter 0 around every `renderBlock` after the first (as `AudioThreadSafetyTests` does).
  Run red; paste the red lines.
- [x] **Step 3: Code** per Files.
- [x] **Step 4: Protocol steps 4-9** (the release dump is not needed: no release case runs above 96 kHz; say so). Commit `feat: FX units run up to 192 kHz`. Hand-check: "a session at a 192 kHz device: delays and reverbs at their normal times and sizes (before: half length)." (Only if a 192 kHz device is at hand; otherwise noted as untestable here.)

### Task 4: NaN recovery in the master stages (quirk 3)

**Files:**
- Modify: `Sources/GroovyDSP/MasterCompressor.cpp`, `MasterTape.cpp`, `MasterTransformer.cpp`, `MasterValve.cpp`, `MasterConsole.cpp` (block-end check at the end of each `*Process`)
- Create: `Tests/GroovyBoxTests/MasterNaNRecoveryTests.swift`
- Modify: `docs/engines/MASTER_BUS_EFFECTS.md` (a "Non-finite input" line per stage: the block-end flush)

**Interfaces:** Consumes `MasterRender.renderCpp(stage:sampleRate:_:input:)`, `MasterRender.Block(frames:params:reset:nan:)`, `MasterFixtureTests.{comp,tape,xform,valve,console}` and their `*Hot` params. Each stage's existing reset function (the one `gdsp_master_unit_reset` dispatches to) is the flush.

**Expected moves:** `master-stage` (the non-finite input cases), `master-chain`, `pass4`, `release-master` / `release-chain` / `release-pass4` NaN cases if any; nothing else. Finite-input cases: -inf.

- [x] **Step 1: Protocol step 1** (with the release dump).
- [x] **Step 2: Tests.**
  - `recoversWithinOneBlock`, arguments: the five stages x placements `[(frame 0, L), (255, L), (511, L), (100, R only), (100, L and R)]` x values `[.nan, .infinity, -.infinity, Float(bitPattern: 0x7FC0_1234)]`: 30 blocks of 512 of `hot` input, the value at the placement in block 5. Every case: every sample of blocks 6...29 finite. Latching cases (ruling 5, review C1): NaN and the NaN payload on L or both, at every frame, for all five stages, and +-inf on L or both for every stage but Console: blocks 6...29 also bit identical to a render of the clean input with `reset: true` on block 6 (the flush is the stage's reset). The implementer runs the old code first and prints which cases latch (a state non-finite after block 5, read through the stage's behaviour: output different from the clean render at block 29 or non-finite); a case this list calls latching that does not latch is reported, not silently moved. Red on the old code for every stage (paste one red line per stage).
  - `chainRecovers`: a six-stage unit (Compressor ... Limiter, chain order) with the hot params, a NaN at frame 100 of block 5: every sample of blocks 6...59 finite.
  - `finiteInputUnchanged`: covered by the fixtures (protocol step 5: every finite case -inf).
  - Add `gdsp_malloc_counter` 0 around a render that flushes (the flush must not allocate).
- [x] **Step 3: Code.** At the end of each stage's process: `if (!(std::isfinite(a) && std::isfinite(b) && ...)) { <stage>Reset(&s); }` over every recursive scalar state of the stage (envelopes, filter states, hysteresis `mag`/`hPrev`, oversampler and DC states; the implementer lists them in a comment), and for stages whose input reaches a delay line directly (Tape's `dryLine`), at least one input-facing IIR state that a non-finite input always reaches. The reset must leave params, smoothed param targets and RNG seeds as `gdsp_master_unit_reset` does (it is that function).
- [x] **Step 4: Protocol steps 4-9.** Commit `fix: master stages recover from a NaN within one block`. Ruling 11: the NaN cases are not hand-checked.

### Task 5: Ramps land exactly on their targets (quirk 4)

**Files:**
- Modify: `Sources/GroovyDSP/DelayCore.h` (`Ramp`: `start`, `index`, `count`; `rampAt`)
- Modify: `Sources/GroovyDSP/ReverbFDN.cpp`, `ReverbDiffusion.cpp` (gain ramps become `Ramp gainRamp[8]` / `[4]`, ruling 6)
- Modify: `Sources/GroovyDSP/GroovyDSP.cpp` (ABI 20), `include/GroovyDSP.h` (`gdsp_debug_ramp`), the two ABI tests (`GroovyDSPScaffoldTests`, `GroovyDSPFoundationTests`)
- Create: `Tests/GroovyBoxTests/ExactRampTests.swift`
- Modify: `docs/engines/REVERB_EFFECTS.md`, `DELAY_EFFECTS.md` ("ramped per sample across the block": now exact, landing on the target)

**Interfaces:**
- Produces: `inline float gdsp::delay::rampAt(float start, float step, float target, int32_t i, int32_t n) GDSP_NONBLOCKING` (`i >= n ? target : start + float(i) * step`); `Ramp::begin(float t, int32_t frames)` sets `start = current`, `step = (t - start) / float(max(frames, 1))`, `index = 0`, `count = max(frames, 1)`; `Ramp::next()` = `current = rampAt(start, step, target, ++index, count)`. `land`, `snap`, `reset`, `beginBlock` keep their meaning; `snap` and `land` set `index = 0, count = 0` and `start` to the value they set (ruling 6), so `next()` after them returns the target.
- C pin: `void gdsp_debug_ramp(int32_t mode, float start, float target, int32_t frames, int32_t calls, float *out)` (setup-only test seam). Mode 0: a `Ramp` snapped at `start`, `begin(target, frames)`, `calls` values of `next()`. Mode 1: an unprimed `Ramp`, `beginBlock(target, true, frames)` (snaps), then `calls` of `next()`. Mode 2: mode 0 for `frames` calls, `land()`, `snap(start)`, then `calls` of `next()`.

**Expected moves:** `reverb`, `reverb-lane`, `delay`, `delay-lane`, `pass3`, `engine`, `crosscheck`, `release-reverb`, `release-perband` -- cases with a ramping MIX, drive, tone, feedback or decay. Master families: -inf.

- [x] **Step 1: Protocol step 1** (with the release dump).
- [x] **Step 2: Tests** (`ExactRampTests`):
  - `landsOnTarget`: 20,000 seeded (SplitMix64) cases, start and target in [-2, 2] (and a set of hand cases: 0 -> 1, 1 -> 0, 0.3 -> 0.7 at frames 1, 7, 221, 512, 1000, 4096): `out[frames - 1].bitPattern == target.bitPattern`, and every `out[i] == start + Float(i + 1) * ((target - start) / Float(frames))` for `i < frames - 1` (Swift computes the same IEEE operations; it never fuses). Red on the old code (cannot build without the seam: write the test first against a seam stub that runs the old accumulating `Ramp`, show the red, then change `Ramp`).
  - `holdsTargetPastEnd`: `calls = frames + 5`: the last 6 values equal `target`.
  - `monotonic`: for start < target every value is >= the one before (and the reverse).
  - `snapHolds`: mode 1 gives `calls` copies of `target`; mode 2 gives `calls` copies of `start`.
  - `noAccumulatingGainRamps`: source pin, `ReverbFDN.cpp` and `ReverbDiffusion.cpp` contain no `gainStep` (red on the old code).
- [x] **Step 3: Code** per Interfaces; FDN and Diffusion: one `Ramp` per line replacing `rampGains` / `gainStep` (begin at the block's ramp start, `next()` per sample, snap where the code assigns `rampGains = lineGains` today).
- [x] **Step 4: Protocol steps 4-9** (release record included). Commit `fix: reverb and delay ramps land exactly on their targets`.

### Task 6: Portable tanh, sin / cos, exp2 and the master path's per-sample libm (quirk 2)

**Files:**
- Create: `Sources/GroovyDSP/PortableMath.h` (ruling 8)
- Modify: `Sources/GroovyDSP/GroovyDSP.cpp` (C pins), `include/GroovyDSP.h` (`gdsp_portable_sin`, `gdsp_portable_cos`, `gdsp_portable_exp2`, ABI 20 section)
- Modify (ruling 7 sites, (a)-(c) first, then (d) under the bench gate; `TODO.md` backlog line for what remains): `MasterTape.cpp` (`langevin`), `MasterTransformer.cpp` (soft knee, guard), `MasterValve.cpp` (`q`, headroom tanh, and the `2 * tanh(x * drive / 2)` of the `gdsp_master_os4x_run` test seam, which moves its own fixture key), `MasterConsole.cpp` (soft knee, `tanhB`, saturation, guard), `SwiftBiquad.h` (every factory), `ReverbSpring.cpp` (rotation), `ReverbModal.cpp` (bandpass and mode-gain `sin`), `DelayPerBand.cpp` (crossover), `ReverbGranular.cpp` (`pow(2, x)` -> `portableExp2`)
- Create: `Tests/GroovyBoxTests/PortableMathTests.swift`
- Modify: CLAUDE.md (the Darwin-rewrite gotcha and the "Shared headers" line: name `PortableMath.h` and that these sites no longer depend on the rewrites), `docs/engines/MASTER_BUS_EFFECTS.md`, `REVERB_EFFECTS.md`, `DELAY_EFFECTS.md` (portable math at these sites)
- `xcodegen generate` is not needed for a header (headers are not in the target's sources list; verify with `git status` after a `xcodegen generate` dry run, commit the project only if it changed).

**Expected moves:** `master-stage`, `master-chain`, `pass4`, `engine`, `crosscheck`, `reverb` / `reverb-lane` (Spring, Modal, Granular), `delay` / `delay-lane` (Per-Band), `pass3`, and the release families `release-master`, `release-chain`, `release-pass4`, `release-reverb`, `release-perband`; `release-tanh`: -inf (untouched). `master-stage` includes the oversampler seam's key (`gdsp_master_os4x_run`). Expected size: about -80 dB through the master analog stages (spec).

- [x] **Step 1: Protocol step 1** (with the release dump).
- [x] **Step 2: Tests** (`PortableMathTests`):
  - `noDarwinLibmAtPortableSites` (ruling 10), comments stripped before matching (`//` to end of line), whole files for Spring and Per-Band, and the spellings `std::tanh(`, `tanhf(`, `std::sin(`, `sinf(`, `std::cos(`, `cosf(`, `std::exp2(`, `exp2f(`, `std::pow(2` banned per ruling 7's files. Also rewrite the comments that describe the old rule (`ReverbModal.cpp` "lone std::sin", `ReverbGranular.cpp` "`std::pow(2.0f, x)`"). Red on the old code.
  - `fixedSiteArguments` (review M3): before the full run, print `portableSin` / `portableCos` against Darwin `sinf` / `cosf` at the fixed site arguments (w0 of 20, 30 and 120 Hz and the Transformer core resonances, at 44.1 / 48 / 96 kHz); report mismatches in the task report (not an assertion).
  - `goldenSinCosExp2`: a table of input / output bit patterns per function (inputs: 0, -0, the octant edges k*pi/4 for k = -8...8, pi, 2.83 (w0 near Nyquist), 1e-6, 100, 8191; exp2 at -126.5, -126, -2.5, -1, 0, 0.5, 2.5, 127.9, 128; NaN, +-inf), recorded once from the implementation and checked bit for bit (the table is the cross-platform pin).
  - `accuracy`: against `Foundation` `sin`/`cos`/`exp2` in double on dense sweeps (sin/cos: 200,001 points over [-2 pi, 2 pi]; exp2: 100,001 over [-10, 10]): max error <= 1 ulp of the float result.
  - `specials`: NaN in -> NaN out; sin(-0) is -0; exp2(-inf) = 0, exp2(+inf) = +inf.
- [x] **Step 3: Code.** `PortableMath.h` per ruling 8, each function branch-free where the oversampled / per-sample paths need it; call sites switch per ruling 7 (keep each site's expression otherwise as it is).
- [x] **Step 4: Protocol steps 4-9** (release record included). Bench screen before committing: the master-stage bench cases only (`GROOVY_BENCH_ONLY`), interleaved A (`085f7579`, prebuilt at `$S/../benchA`), B, A, B, A, B; if a case's B median rises > 2 % over A's, apply ruling 8's scalar variant and rescreen. Task 7 is the gate. Commit `fix: portable tanh, sin, cos and exp2 at the libm sites`. Every family's max full-render difference in the body; keys above -60 dB (none expected) by name.

### Task 7: Whole-branch review fixes, docs and verification

**Files:** the plan's As built; any file the whole-branch review names.

- [x] **Step 1:** Whole-branch Fable review (spec, plan, `git diff 085f7579 HEAD`); one fix wave, each fix through the protocol if it moves sound.
- [x] **Step 2:** `swift test` (full) and `swift test --filter AudioThreadSafety`: green, zero allocations. Report the test count.
- [x] **Step 3:** Fixtures: `swift test --filter FixtureBudget` (bytes per family, under the caps); the orphan pair in debug and release (`docs/testing.md`, "Orphans").
- [x] **Step 4:** Release: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter "ReleaseFidelity|ReleaseFixtureOrphan"` (orphan with its audit file): every `RELEASE FIXTURE` line <= -120 dB, `releaseReplaysDebugFixtures` green.
- [x] **Step 5:** Bench: base `085f7579` built in a scratch worktree (A) and HEAD (B), `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` run A, B, A, B, A, B with nothing else heavy running. Per case the median of B's means against A's: none above +2 %. A case slower in every pair is rerun B, A, B, A, B, A with `GROOVY_BENCH_ONLY="<case>"`; if still above +2 %, a layout-only rebuild check (CLAUDE.md gotcha) before calling it a cost; a real cost is fixed (ruling 8's variant) or stopped and reported.
- [x] **Step 6:** `groovy-verify` skill: green.
- [x] **Step 7:** As built: per task its commit, measured moves, hand-check lines, the bench table, the remaining-work list of ruling 7 and ruling 4. Commit `docs: post-migration clean-up B as built`.

## As built

**Where the per-quirk record lives.** The per-quirk commits and their measured bodies are kept under the local tag `cleanup-b-quirks` (the item branch `item/post-migration-cleanup-b` at 3db7fe4, removed after the squash). Once the coordinator squashes the branch onto the loop branch those commits are no longer in the history, and this section is the per-quirk record: each task below names its commit, its measured moves and its hand-check lines. Where a commit body and this section differ, this section holds: the body of `cae2b53` (Task 3) carries memory figures that were superseded, corrected under Task 3 below.

**The two "Open for Task 7's gate" paragraphs under Task 6 are settled.** They were written when each half was committed and are kept as written. The first (`Waveguide master analog` over the 2 % budget after the first half) was settled by ruling 17 (R-b): Valve's batched curve, the "bit-identical way to win it back" the paragraph names. The second (both halves together at +3 to +4 % on the master cases) was settled by rulings 16, 17 and 19 (R-a, R-b, R-e): the second half was reverted, Valve's curve batched, and the second half re-landed inside the budget (the last screen, "Task 6, second half re-landed", has the three master cases under the base). Nothing of either is left for Task 7's gate to decide; Task 7 still runs the whole-branch bench.

### Task 1: track FX take the shared rate clamp (quirk 6)

Commit `refactor: track FX take the shared sample-rate clamp`. No sound change: `gdsp_fx_create` calls `clampRate` instead of its own copy of the rule.

- Compare (debug, 2929 keys, before against after): every family -inf (crosscheck 8, delay 729, delay-lane 34, engine 42, master-chain 76, master-stage 968, pass3 12, pass4 47, reverb 845, reverb-lane 38, sendgate 9, store 5, trackfx 116 keys); 0 keys re-recorded, 0 above -60 dB, no hash pin moved.
- Proof, red on the old code: `Test "TrackFX.cpp has no clamp of its own" recorded an issue at TrackFXRateClampTests.swift:22:9: Expectation failed: !text.contains("kMaxSampleRate")`. The capacity pin (`4 * clampRate(rate)` over -1, 0, 44100, 48000, 96000, 96001, 192000) is green before and after, as ruling 2 says.
- Tests: 3064 in 288 suites, `AudioThreadSafety` 74, all green.

### Task 2: Euclidean grid at the host rate (quirk 1)

Commit `fix: Euclidean delay grid follows the host sample rate`. `rebuildTaps` takes the unit's rate in `euclidCreate`, `euclidUpdate` and `euclidReset` (process already did).

- Compare (debug, 2929 keys, before against after; the before dump is Task 1's after dump, the same code):
  - delay: 1 key re-recorded (`euclidAt96k/Euclid_96k`), max movedDB -11.58 dB, max full-render diff -6.76 dB; above -60 dB: `euclidAt96k/Euclid_96k`.
  - every other family -inf: crosscheck 8, delay-lane 34, engine 42, master-chain 76, master-stage 968, pass3 12, pass4 47, reverb 845, reverb-lane 38, sendgate 9, store 5, trackfx 116 keys; the other 728 delay keys -inf. No Euclidean case outside `delay` runs off 44.1 kHz, so nothing else moved; no release family holds a Euclidean render (no release dump taken).
- Hash pins: none moved.
- Proof, red on the old code (`EuclideanRateTests`, onsets at multiples of 2646, the 44.1 kHz step):
  - `Test "Euclidean taps sit at the same milliseconds at 44.1, 48 and 96 kHz" recorded an issue with 1 argument rate -> 48000 at EuclideanRateTests.swift:53:9: Expectation failed: onsets == expected`; `rate 48000: onsets [7938, 15876, 23814, 31752, 42336], expected [8640, 17280, 25920, 34560, 46080] (step 2880 samples)`
  - the same at `rate -> 96000`: `onsets [7938, 15876, 23814, 31752, 42336], expected [17280, 34560, 51840, 69120, 92160] (step 5760 samples)`
- Hand-check: Euclidean delay at 48 kHz: taps land on the step grid (before: 8.1 % early; they now sound 8.8 % later than before); listen that a synced Euclidean echo sits on the beat. Key above -60 dB: `delay/euclidAt96k/Euclid_96k` (-6.76 dB: the taps moved to their right times, the expected change). Note: the app creates its FX units at `Const.sampleRate` (44100) today, where the render is bit identical, so this is audible only once a unit runs at another rate (the plugin, or a device-rate engine).
- Record run: the full-suite record fails `FixtureTests` "record refuses an unexplained entry" (2 issues), because that store self-test expects no `GROOVY_FIXTURE_REASON` in the environment; it writes only to its temporary store, and the normal run after it is green.
- Tests: 3065 in 289 suites, `AudioThreadSafety` 74, `FixtureBudget` green (delay 1164124 bytes, unchanged).

**Task 2 follow-up (review):** commit `test: Euclidean rate proof covers create and reset`. `EuclideanRateTests` pinned only the update path; it now also resets the unit and feeds a second impulse, and checks a defaults-only unit that is never updated (the grid create built; threshold 0.065 between the direct taps, 0.092 to 0.29, and the loudest feedback echo, under 0.045). No C++ touched; the delay fixtures pass untouched. Each call put back to 44100 in a scratch edit goes red at 48 and 96 kHz: create at `EuclideanRateTests.swift:97:9: Expectation failed: result.onsets == expected`, reset at `EuclideanRateTests.swift:81:9: Expectation failed: second.onsets == expected`.

### Task 3: FX units up to 192 kHz (quirk 5)

Commit `feat: FX units run up to 192 kHz`. `clampRate` caps at the new `kMaxFXSampleRate` (192000, `DSPCore.h`) for the track FX, the delays and their Per-Band bank, the reverbs and the master units; the voices keep `kMaxSampleRate` (96000, voice storage only). No other code needed to change: no FX file holds an array or constant derived from 96 kHz (checked: every line, ring and stutter buffer is sized at create from the unit's rate; the fixed sizes are rate-independent: BBD's 4096 stages, the oversampler's 64-sample rings and 31-sample dry line, Tape's 256-sample dry line, PitchShift's 512-sample correlation window). **Review correction:** Tape's 256-sample nominal read offset was such a constant and was wrong above 44.1 kHz; see "Task 3 review fix" below.

- Folded in: `gdsp_delay_longest_samples` and `gdsp_reverb_predelay_samples` answer at the unit's own (clamped) rate; their `sampleRate` parameter is ignored (signature kept, no ABI change). Before, `euclidLongest` mixed the caller's rate with a grid clamp in the unit's samples, and a unit asked above the cap would have answered for a rate it does not run at. Bit identical for every current caller: all pass the unit's rate (the app the chain's rate, 44100; the tests 44100 or the unit's own). The `clampRate` doc comment names the track FX and the bank.
- Compare (debug, 2929 keys; the before dump is Task 2's after dump, the same C++): every family -inf (crosscheck 8, delay 729, delay-lane 34, engine 42, master-chain 76, master-stage 968, pass3 12, pass4 47, reverb 845, reverb-lane 38, sendgate 9, store 5, trackfx 116 keys); 0 keys re-recorded, 0 above -60 dB, no hash pin moved. No release dump: no release case runs above 96 kHz.
- Proof (`HighRateFXTests`), red on the old code (`red.log` in the task's scratch):
  - `Test "every FX unit clamps its rate at 192 kHz" recorded an issue at HighRateFXTests.swift:21:13: Expectation failed: gdsp_master_unit_rate(unit) == Int32(got)` (96001, 192000 and 400000), and at `:35:9` / `:45:9` (`predelay(400000) == predelay(192000)`, `longest(400000) == longest(192000)`: the unit-rate answer).
  - `Test "a Euclidean delay at 192 kHz plays its first tap at the right time" recorded an issue at HighRateFXTests.swift:62:9: Expectation failed: result.onsets.first == expected` (the tap at half the time).
  - `Test "every master stage renders at 192 kHz without allocating" recorded an issue with 1 argument stage -> 1 at HighRateFXTests.swift:150:9: Expectation failed: gdsp_master_unit_rate(u) == Int32(Self.rate)` (all six stages).
  - `Test "a track FX lane (filter, crush, stutter) renders at 192 kHz without allocating" recorded an issue at HighRateFXTests.swift:166:9: Expectation failed: gdsp_fx_stutter_capacity(fx) == Int32(4 * Self.rate)`.
  - `Test "pass 3 at 192 kHz: delay and reverb at their times, no allocation" recorded an issue at HighRateFXTests.swift:200:9: Expectation failed: gdsp_fx_stutter_capacity(chain.handle) == Int32(4 * rate)` and at `:247:9: Expectation failed: firstTap == expected`.
  - `Test "pass 4 at 192 kHz: every master stage on, no allocation" recorded an issue at HighRateFXTests.swift:267:9: Expectation failed: chain.latestUnitForTesting?.sampleRate == rate`.
  - The existing pins moved with the cap and were red before the code change: `Test "the track FX clamp their rate as clampRate does" recorded an issue with 2 arguments rate -> 192000, expected -> 192000 at TrackFXRateClampTests.swift:30:9` (also 96001, 192001, 400000) and `Test "Unit create clamps count and rate; NONE and unknown stages pass audio through" recorded an issue at MasterFixtureTests.swift:328:13`.
  - Green on old and new code (they render either way; the rate assertions above carry the proof): every delay type and every reverb type at 192 kHz, 200 hot blocks, finite, audible, malloc counter 0.
- App path (ruling 13, amended): `TrackFXChain(sampleRate: 192000)` pass 3 with a Euclidean delay and an FDN reverb adopted (first tap at 34560 frames = slot 3 x 11520, `longestDelaySamples` 184320, `predelaySamples` 9600) and `MasterBusChain(sampleRate: 192000)` pass 4 with all six stages on, 512-frame blocks for 2 s each: malloc counter 0 around every call, the first included.
- Memory (computed from the create sizes; a unit pays for the rate it is created at, and the app creates everything at 44100, so the app's memory is unchanged):
  - Track FX stutter buffers (7 lanes x 2 sides x 4 s x 4 B): 9 878 400 B (9.9 MB) at 44.1 kHz, 21 504 000 B (21.5 MB) at 96 kHz, 43 008 000 B (43.0 MB) at 192 kHz. `TrackFXRateClampTests` keeps `(44100, 44100)` (capacity 176400).
  - Euclidean unit (2 sides x (8 s + 1 sample) x 4 B): 2 822 408 B (2.8 MB) at 44.1 kHz, 6 144 008 B (6.1 MB) at 96 kHz, 12 288 008 B (12.3 MB) at 192 kHz.
  - Other large units at 192 kHz (44.1 kHz in brackets): Granular reverb, 2 x (10 s + 1 sample): 15 360 008 B, 15.4 MB (3 528 008 B, 3.5 MB); Per-Band delay with 4 bands: 16 128 056 B, 16.1 MB (3 704 456 B, 3.7 MB), see the correction below; Pitch-Shift, 2 x 524288 frames: 4.2 MB (1.0 MB); Tape, 2 x 0.5 s: 0.8 MB (0.2 MB); the other reverbs and stages are under 1 MB each.
  - **Review correction (the figures in commit `cae2b531`'s body are wrong and cannot change; these replace them).** That commit counted a 4-band Per-Band delay as its published bank alone (8 x 1.5 s = 9.2 MB) and so named Euclidean the largest delay. A Per-Band unit always holds its own 3-band initial bank (`perBandCreate`: 6 buffers), and a band count other than 3 adds a published bank that the config slot owns next to the unit (`DelayBank.prepare`; 4 bands: 8 buffers), so a 4-band Per-Band delay holds 14 buffers of `Int(1.5 * sr) + 1` samples: 14 x 1 152 004 B = 16 128 056 B (16.1 MB) at 192 kHz, 14 x 576 004 B = 8.1 MB at 96 kHz, 14 x 264 604 B = 3 704 456 B (3.7 MB) at 44.1 kHz. It, not Euclidean (12.3 MB), is the largest delay.
  - 192 kHz totals: the track FX 43.0 MB, plus per track its delay and reverb. Worst case (six 4-band Per-Band delays, six Granular reverbs): 43 008 000 + 96 768 336 + 92 160 048 = 231 936 384 B (231.9 MB), against 53 273 184 B (53.3 MB) for the same session at 44.1 kHz (9.9 + 22.2 + 21.2) and 116.0 MB under the old 96 kHz cap (21.5 + 48.4 + 46.1). (The commit body's 208.9 / 48.0 / 104.5 MB were the six-Euclidean case.) A typical session (two Euclidean delays, two FDN reverbs, the master chain) is about 70 MB at 192 kHz.
  - These are steady-state figures. `TripleBuffer` has three slots and a stale slot keeps its contents until the writer next overwrites it, so after a type change (or a Per-Band band-count change) up to two stale units (or banks) per lane stay alive beside the live one until the next two publishes: transiently up to three times a lane's delay or reverb storage.
- Remaining (ruling 4): the voices stay capped at 96 kHz (`kMaxSampleRate`), so at 192 kHz the Waveguide and PitchSweepDrum lines are clamped as today; a follow-up item. The oversampler group delay is fixed in samples, as before (Tape's dry-alignment line no longer is: the review fix below).
- Remaining, character at high rates, unmeasured: several constants are fixed in samples (or lose precision with long lines), so their sound at 96 / 192 kHz is not the 44.1 kHz sound scaled, and nothing here measures it: Euclidean's 512-sample layout crossfade (11.6 ms at 44.1 kHz, 2.7 ms at 192 kHz); PitchShift's `kL` = 512 correlation window (a quarter of the time span at 192 kHz, so splices lock to less of a low note); Plate and Diffusion MOD depth in samples (a quarter of the pitch wobble at 192 kHz); CRUSH RATE as a hold count (the same count holds a quarter of the time, so the crushed band sits four times higher); Granular's float read position (an offset into the line), which quantises above 524288 samples (float32 keeps 1 / 16 of a sample there; reached above SIZE 2.7 s at 192 kHz, where SIZE 4 s plus a 500 ms grain reads 864 000 samples back, and never at 44.1 kHz); Transformer's `(flux - fluxPrev) * sr` (the difference shrinks and the multiplier grows with the rate: cancellation noise); Valve's 31-sample dry line (0.70 ms at 44.1 kHz, 0.16 ms at 192 kHz, still aligned to its oversampler). The 192 kHz proof (`HighRateFXTests`) shows these run finite, audible and allocation free at the edges of their storage, not that they sound as at 44.1 kHz. A follow-up item for a host at those rates (the plugin).
- Hand-check: a session at a 192 kHz device: delays and reverbs at their normal times and sizes (before: half length). Untestable in the app today: it creates every FX unit at `Const.sampleRate` (44100); this matters for a host at that rate (the plugin).
- Docs: CLAUDE.md (master bus bullet), `GroovyDSP.h` (`gdsp_fx_create`, `gdsp_delay_create`, `gdsp_delay_bank_create`, `gdsp_delay_longest_samples`, `gdsp_reverb_predelay_samples`, `gdsp_master_unit_create`), `REVERB_EFFECTS.md`, `MASTER_BUS_EFFECTS.md`, `DELAY_EFFECTS.md`, `TRACK_FX.md`, and `docs/testing.md` rows for `TrackFXRateClampTests`, `EuclideanRateTests` and `HighRateFXTests`.
- Tests: 3074 in 290 suites, `AudioThreadSafety` 74, all green.

### Task 3 review fix: Tape wow line scales with the sample rate

Commit `fix: Tape wow line scales with the sample rate`. The review of Task 3 found that `MasterTape.cpp` kept its nominal read offset at 256 samples at every rate while the wow excursion, `wowDepth * stability * sr / (2 pi wowRate)` samples, grows with the rate: at 96 kHz above WOW 0.0134 and at 192 kHz above 0.0067 (30 ips) the read offset sat on its floor of 1 and the pitch modulation flat-topped (already so at 96 kHz before Task 3; Task 3 doubled it).

- Fix: the nominal read offset is `round(256 * sr / 44100)` samples, computed once at create in integers (`(256 * sr + 22050) / 44100`: 256 at 44.1 kHz, 279 at 48 kHz, 557 at 96 kHz, 1115 at 192 kHz) and kept in the stage; the dry-alignment lines are sized at create to `nominal + 4` samples (260 at 44.1 kHz, as before) and read at the nominal offset. Nothing new on the audio thread (one stored int read per block).
- Sizing (computed): worst excursion at WOW 0.02, FLUTTER 0.01 with the transient boost at 2: 30 ips `0.00398 * sr` wow + `0.00009 * sr` flutter and jitter = `0.00407 * sr`; 15 ips `0.00387 * sr`; 7.5 ips `0.00344 * sr`. Nominal `0.00580 * sr`, so the shortest read is `0.0017 * sr` (76 samples at 44.1 kHz, 333 at 192 kHz; the floor of 1 is never reached) and the longest `0.0099 * sr` (435 at 44.1 kHz, 1896 at 192 kHz) against the wow ring of `Int(0.5 * sr) + 4` (96004 at 192 kHz, unchanged: it already held it 50 times over). Dry lines at 192 kHz: 2 x 1119 x 4 B = 8952 B.
- Read offset measured through the sound, not a probe (a field in `GDSPMasterStageProbe` would change the ABI before the branch's one bump in Task 5): `TapeWowRateTests` sends an impulse every 1024 / 2048 / 4096 frames through a fully wet Tape with no flutter and no noise; each comes out `readOffset - 1` frames later.
- Compare (debug, 2929 keys): master-stage 5 keys re-recorded (tapeFreshNoParams 48 / 96 kHz, tapeRates 48 / 96 kHz, tapeWowFlutterExtremes 96k), max movedDB 6.19 dB, max full-render diff 6.90 dB; master-chain 30 keys (blockSizesAndRates and fullChainRates at 48 / 96 kHz), max movedDB 16.68 dB, max full-render diff 20.71 dB; pass4 26 keys (blockSizesAndRates and processPass4BlockSizesAndRates at 48 / 96 kHz), max movedDB 18.03 dB, max full-render diff 19.92 dB; every other family -inf (crosscheck 8, delay 729, delay-lane 34, engine 42, pass3 12, reverb 845, reverb-lane 38, sendgate 9, store 5, trackfx 116). Every moved key is a 48 or 96 kHz render holding a Tape; every 44.1 kHz key in every family is -inf (bit identical). No hash pin moved.
- Compare (release, 217 keys): release-master 18 keys (masterStages Tape at 48 / 96 kHz, max movedDB 3.45 dB, max full-render diff 5.63 dB; the 16 masterNonFiniteInput Tape cases at 48 / 96 kHz, the 8 at 96 kHz recorded as +inf because the NaN leaves the wow line at another frame: not musical); release-chain 2 keys (masterFullChain 48 / 96 kHz), max movedDB 17.97 dB, max full-render diff 19.64 dB; release-pass4 2 keys (masterPass4 48 / 96 kHz), max movedDB 13.21 dB, max full-render diff 16.15 dB; release-perband, release-reverb, release-tanh -inf.
- Above -60 dB: all 83 moved keys (61 debug, 22 release). The size is the latency change, not a level change: the Tape output moves 23 samples later at 48 kHz and 301 at 96 kHz, so a sample-for-sample difference is as large as the signal. Not on the hand-check list for the app, which creates every master unit at 44100 (bit identical there); for a host at 48 / 96 / 192 kHz: Tape's wow at high WOW is a smooth pitch drift (before: a flat spot each cycle at 96 kHz and above), and Tape's latency is 5.8 ms at every rate (before: 255 samples).
- Proof, red on the old code (`red.log` in the task's scratch, 30 issues, none at 44.1 kHz):
  - `Test "max WOW swings the read offset its full excursion, never reaching the clamp" recorded an issue with 2 arguments rate -> 96000, speed -> 2 at TapeWowRateTests.swift:81:9: Expectation failed: lo > 1` ("the read offset reached its floor (wet delay 0.0 frames)"; also 96000 speeds 0 and 1, 192000 speeds 0, 1, 2).
  - The same test at `:82:9` and `:84:9` (`shortest wet delay 0.0, expected 174.0` and `longest wet delay 637.0, expected 938.0` at 96 kHz, 30 ips; 48 kHz misses by the 23-sample nominal move).
  - `Test "without wow the wet and the aligned dry sit at the nominal delay" recorded an issue with 1 argument rate -> 192000 at TapeWowRateTests.swift:94:9` and `:99:9` (wet and dry delays 255, expected 1114; also 48000 and 96000).
- Test support: `MasterRender.latency` takes the rate (Tape: `round(256 * rate / 44100) - 1`), so the engaged check of a 48 / 96 kHz Tape render still compares against the aligned dry.
- Docs: `MASTER_BUS_EFFECTS.md` (nominal delay, headroom, dry-path delay), `docs/testing.md` (`TapeWowRateTests`).
- Tests: 3077 in 291 suites, `AudioThreadSafety` 74, `ReleaseFidelity` 13, all green.

### Task 3 review fix: the 192 kHz proof reaches the capacity edges

Commit `test: 192 kHz proof reaches the capacity edges` (no sound change, no fixture touched).

- `HighRateFXTests.everyDelayRendersAt192k`: a third param set per type at the edge of the unit's storage, cycled with the other two (update every third block) and then held until the longest line has been written and read through once: Euclidean synced to 1/4 at 40 BPM (1500 ms a step, on the 8 s grid clamp: `gdsp_delay_longest_samples` 1 536 000 = 16 x 96000, one short of the 1 536 001-sample line), BBD TIME 1365 ms (262 080), Per-Band BASE 1000 + SPREAD 500 ms (288 000, the last index of the 288 001-sample band line), Pitch-Shift TIME 2000 ms with SHIFT +24 and GRAIN 120 ms (420 480 reported; the read clamps at 2 s less a sample), Waveguide FREQ 40 Hz (4800). Every Per-Band set has `dlBands` 4, so `DelayRender.bank` (the mirror of `DelayBank.prepare`) creates a bank with `gdsp_delay_bank_create` at 192 kHz and the unit borrows it: the probe reads `bandCount` 4 and the bank's own pointer (before: 3 bands, the unit's initial bank, no bank created).
- `everyReverbRendersAt192k`: a third set with every SIZE, DECAY, PREDELAY, GRAIN, MOD and DENSITY the type has at the top of its knob (FDN SIZE 3 and PREDELAY 100 ms: `gdsp_reverb_predelay_samples` 19200; Granular SIZE 4 s and GRAIN 500 ms, the real maxima in `ReverbFDN.cpp` / `ReverbGranular.cpp` and `ModTarget.knob`), then held for 5 s (past Granular's 4.5 s reach).
- `everyMasterStageRendersAt192k`: a third set with Tape at WOW 0.02, FLUTTER 0.01, 30 ips; the Tape stage then holds it for 3 s (more than one 2.5 s wow cycle).
- `ratesClamp`: `longest(0) == longest(44100)` and `predelay(-1) == predelay(44100)`.
- All finite, audible and malloc counter 0, in the walk and in the hold. Checked once that the holds run (a wrong expected length and an impossible peak bound both went red).
- What the suite asserts is only finite, audible and no allocation: a read or write one sample past a line would not fail it. The reviewer therefore ran the capacity-edge suite (`HighRateFXTests`) once under `swift test --sanitize=address`: clean (no report). That run is not part of the gate (the malloc counter is blind under Address Sanitizer).
- The memory figures above (As built, Task 3) are corrected and the unmeasured character at high rates is listed under Remaining.
- Tests: 3077 in 291 suites, `AudioThreadSafety` 74, all green.

### Task 4: master stages recover from a NaN within one block (quirk 3)

Commit `fix: master stages recover from a NaN within one block`. The Compressor, Tape, Transformer, Valve and Console check their recursive scalar states at the end of every process call and run their own reset (the function `gdsp_master_unit_reset` runs for them) when one is not finite. Helpers in `Master.h`: `allFinite` (a fold of `std::isfinite`) and `biquadFinite` (a biquad through `y1` alone: a finite `y1` means finite `x1`, `x2`, `y2`, because a product with a non-finite factor is never finite; reasoned, pinned only through the recovery test).

- States checked (listed in a comment at each check): Compressor `envelope`, `slowEnvelope` (2 checks, one detector for both channels); Tape input high-pass L / R, `magL/R`, `hPrevL/R`, `inputEnv`, head bump L / R, output high-pass L / R (11; the wow / flutter phases, `jitterLP` and the pink states are not reachable from the input; the reset empties the wow ring and the dry lines); Transformer input high-pass L / R, `fluxL/R`, `fluxPrevL/R`, `fluxMsqL/R`, RESO envelopes L / R, bandpass L / R (12); Valve input high-pass L / R, `envL/R`, `sagL/R`, output high-pass L / R (8; the reset empties the oversampler rings and the dry ring); Console `slewPrevL/R`, `densLpL/R`, `dcX1L/R`, `dcY1L/R`, air shelf L / R (10).
- Which cases latched on the old code (`a21ceddb`; scratch table of 100 cases, the 5 stages x 5 placements x NaN, +inf, -inf, payload NaN, in `red.log`; latched = block 29 non-finite or off the clean render): Compressor for every value on L or both and for +-inf on R only, not for a NaN on R only (bit identical to clean), output finite and about 0.2 dB off to the end; Tape all 20, finite, about 0 dB off; Transformer all 20, NaN to the end; Valve all 20, finite, 3.6 to 3.8 dB off; Console for NaN and the payload at every placement (NaN to the end), never for +-inf (bit identical to clean by block 29). Nothing ruling 5 calls latching failed to latch. Two additions to its list, now in the test's oracle: R only latches in Tape, Transformer, Valve and Console (NaN), and an infinity on R only latches the Compressor.
- **Out-of-plan move, accepted by the coordinator: the NaN-param path of the same quirk.** The Compressor's ATTACK, RATIO and RELEASE are not clamped NaN-safe, so a NaN param makes the envelope coefficients and the envelope NaN with a finite input, and the flush cannot tell that from a NaN input. Six finite-input keys moved: `master-stage/hostileParamsCompressor/comp_attack_nan`, `comp_release_nan`, `comp_ratio_nan` and their `_mix_1` twins. Measured per block (`hostile-old.txt`, `hostile-new.txt`): with a NaN attack or release the old code never compressed again after the params came back (gain reduction 0.0 dB, peak 1.6 against 0.59, to the end); now it compresses in the block the params come back (19.6 dB) and is within 1e-7 of the never-poisoned render ten blocks later. With a NaN ratio the old code was bit identical to the never-poisoned render once the params were back (only `slowEnvelope` was NaN, and Swift's max drops it); now there is one attack transient in that block (peak 0.97), because the flush reset the envelope.
- The Compressor's meter keeps a flushing block's peak: the reset zeroes the meter, so the peak is stored again after it.
- Compare (debug, 2929 keys; record: 36 entries re-recorded):
  - master-stage: 36 keys re-recorded, max movedDB +inf, max full-render diff +inf dB; above -60 dB: all 36. `tapeNonFiniteInput` 8 keys (movedDB 0.08, full-render diff 0.35 dB), `valveNonFiniteInput` 8 (3.16, 4.77 dB), `transformerNonFiniteInput` 8 and `consoleNonFiniteInput` 6 (+inf: NaN before, finite now; Console's two inf-alone keys did not move), `hostileParamsCompressor` 6 (`comp_attack_nan`, `comp_release_nan` and their `_mix_1`: 26.15 dB, which is the gain-reduction meter series, 20.3 dB now against 0 before; `comp_ratio_nan` -4.14 dB, `comp_ratio_nan_mix_1` 0.20 dB).
  - every other family -inf: crosscheck 8, delay 729, delay-lane 34, engine 42, master-chain 76, pass3 12, pass4 47, reverb 845, reverb-lane 38, sendgate 9, store 5, trackfx 116 keys; the other 932 master-stage keys -inf. master-chain and pass4 hold no NaN case that reaches an active stage (their NaN cases run with every stage bypassed or an empty chain), so they did not move.
- Compare (release, 217 keys; record: 114 entries re-recorded):
  - release-master: 114 keys re-recorded, all `masterNonFiniteInput` at 44.1 / 48 / 96 kHz, max movedDB +inf, max full-render diff +inf dB; above -60 dB: all 114. Compressor 24 (movedDB 1.65 to 1.68, full-render diff 1.65 to 1.68 dB), Tape 24 (0.23 at 44.1 and 48 kHz, full-render diff 0.35 to 1.75 dB; +inf at 96 kHz), Valve 24 (4.47 to 4.97, full-render diff 5.16 to 5.39 dB), Transformer 24 and Console 18 (+inf).
  - release-chain, release-pass4, release-perband, release-reverb, release-tanh: -inf.
- Hash pins: none moved.
- Not hand-checked (ruling 11): every moved key is a NaN or infinity on the input or a NaN param, not music. Nothing goes on the hand-check list.
- Proof (`MasterNaNRecoveryTests`), red on the old code (`red.log`, 132 issues plus 11 for the NaN-param case; the line numbers are the test file's at each red run, the allocation test now sits lower):
  - `Test "a non-finite input sample is gone by the next block" recorded an issue with 2 arguments stage → Compressor, placement → frame 511 L at MasterNaNRecoveryTests.swift:124:17: Expectation failed: differing == 0`
  - the same at `stage → Tape, placement → frame 100 L and R` (`:124:17`, `differing == 0`), `stage → Transformer, placement → frame 100 R only` (`:121:13`, `nonFinite == 0`), `stage → Valve, placement → frame 0 L` (`:124:17`) and `stage → Console, placement → frame 0 L` (`:121:13`).
  - `Test "the chain recovers in the block after a NaN" recorded an issue at MasterNaNRecoveryTests.swift:205:9: Expectation failed: bad == 0` and `:206:9: Expectation failed: differing == 0`. The plan's six-stage half (finite from block 6) is green on the old code, because the Limiter's brickwall maps a NaN to the ceiling; the red half is the five stages in front of the Limiter, bit identical from block 6 on to a clean-input render with every stage reset before block 6.
  - `Test "a flushing render allocates nothing" recorded an issue with 1 argument stage → Transformer at MasterNaNRecoveryTests.swift:253:9: Expectation failed: badAfterFlush == 0` (also Tape, Valve, Console). Malloc and operator-new counters 0 on the new code.
  - `Test "the Compressor compresses again in the block after a NaN param is gone" recorded an issue at MasterNaNRecoveryTests.swift:237:13: Expectation failed: got.probes[b].gainReductionDb > 10` (blocks 15 to 24) and `:245:9: Expectation failed: diff < 1e-5`.
- `ReleaseFidelityTests.masterNonFiniteInput`: the `nonFinite > 0` assertion for the five stages is gone (Tape at 96 kHz now puts out no bad sample: its dry line is 557 samples there, so the NaN would leave it in block 6 and the flush at the end of block 5 empties it first). In its place every render is checked finite and audible from block 6 on; the Limiter keeps `nonFinite == 0`.
- Docs: `MASTER_BUS_EFFECTS.md` (a "Non-finite input" line per stage and a shared section), `docs/testing.md` (`MasterNaNRecoveryTests` row), `Support/MasterRender.swift` (`runNonFiniteInput` comment).
- Record run: the full-suite record fails only `FixtureTests` "record refuses an unexplained entry" (2 issues), as the protocol says.
- Tests: 3081 in 292 suites, `AudioThreadSafety` 74, `ReleaseFidelity` 13, `FixtureBudget` green (master-stage 1450706 bytes, release-master 549418 bytes), all green.

### Task 4 review follow-ups

Commit `fix: NaN flush review follow-ups` (no sound change: every debug and release fixture passes untouched).

- `MasterNaNRecoveryTests`: a sixth placement (frame 511, R only) and a `Console SLEW 1` stage (`bus_slew` 1: the slew limiter is skipped, so an infinity reaches `slewPrev` and the density one-pole and must flush, bit identical to the reset render, as `MASTER_BUS_EFFECTS.md` says); 36 cases (was 25).
- `ReleaseFidelityTests.masterNonFiniteInput`: `nonFinite > 0` is back for every flushing stage except Tape at 96 kHz and above (measured: Compressor, Tape and Valve 224 bad samples, Transformer 8192, Console 6192 at each rate; Tape at 96 kHz 0); the finite-and-audible check from block 6 on stays.
- Compressor: the flush zeroes the two envelopes itself before the one meter store, so the meter is stored once per block (was peak, 0, peak). `Master.h`: the worst case considered (sustained non-finite input: Tape memsets its wow rings every block, about 176 KB at 44.1 kHz, 768 KB at 192 kHz; bounded, allocation free). `MasterTape.cpp`: the nominal read offset is at least 1 (a rate below 87 Hz rounded to 0; the same value at every real rate).
- Tests: 3081 in 292 suites, `ReleaseFidelity` 13, all green.

### Task 5: ramps land exactly on their targets (quirk 4)

Commit `fix: reverb and delay ramps land exactly on their targets`. `gdsp::delay::rampAt(start, step, target, i, n)` (`i >= n ? target : start + float(i) * step`) and the `Ramp` built on it (`start`, `index`, `count`; `step = (target - start) / float(n)`): `next()` is `rampAt` of its call count since `begin`, and `snap`, `land` and `reset` leave count 0 of 0, so `next()` then returns the value they left. The FDN and Diffusion per-line gain ramps are `Ramp gainRamp[8]` / `[4]` (their own `rampGains += gainStep`, stepped by `* invFrames`, is gone). `gdsp_debug_ramp` (modes 0, 1, 2) is the test seam; ABI 20, both ABI tests moved.

- One addition to the plan's interface: `Ramp::reset()` also holds `current` (start = target = current, count 0), so a `next()` after a reset returns the current value as the accumulating ramp did (no caller does that today: a reset ramp is unprimed and its next `beginBlock` snaps).
- Compare (debug, 2929 keys, 0 above -60 dB; record: 472 entries re-recorded, reason "clean-up B: exact ramps"):
  - reverb: 363 keys re-recorded, max movedDB -65.66 dB, max full-render diff -62.40 dB (`diffusionFreshStartRamp/Diffusion_fresh_ramp` and `Diffusion_ramp_after_reset`); above -60 dB: none. 291 of the 363 are hostile-param cases, all at or below -101.9 dB.
  - reverb-lane: 12 keys, max movedDB -90.19 dB, max full-render diff -88.01 dB; above -60 dB: none.
  - delay: 31 keys, max movedDB -83.46 dB, max full-render diff -83.46 dB (`otherBlockSizes/type_5_blocks_4096`); above -60 dB: none.
  - delay-lane: 8 keys, max movedDB -69.73 dB, max full-render diff -68.35 dB (`oversizeCallsMatch/oversize_open_type_5`); above -60 dB: none.
  - pass3: 11 keys, max movedDB -77.84 dB, max full-render diff -74.24 dB; above -60 dB: none.
  - engine: 30 keys, max movedDB -76.65 dB, max full-render diff -67.78 dB (`songWithMaster/mix`); above -60 dB: none.
  - crosscheck: 2 keys (`reverb-fdn`, `reverb-plate`), max movedDB -120.14 dB, max full-render diff -114.39 dB; above -60 dB: none.
  - **trackfx: 15 keys, max movedDB -76.71 dB, max full-render diff -76.68 dB; above -60 dB: none. A plan omission, accepted by the coordinator:** the plan's Expected moves did not name `trackfx`, but `TrackFXChainTests` files its delay-lane, reverb-lane and pass-3 renders under that family: `referenceAndCppDelaysAgree/lane0`, `lane1`, `lane2`, `lane4`, `lane5`, `referenceAndCppReverbsAgree/lane0` ... `lane5`, `processTracksReferenceAgrees/mask0` ... `mask3`. The other 101 trackfx keys (filter, crush and stutter alone, and `referenceAndCppDelaysAgree/lane3`) are -inf.
  - master-stage 968, master-chain 76, pass4 47, sendgate 9, store 5 keys: -inf.
- Compare (release, 217 keys, 0 above -60 dB; record: 21 entries re-recorded):
  - release-reverb: 21 keys, max movedDB -108.51 dB, max full-render diff -107.47 dB (`modulated/96000/Modal_blocks_100`); above -60 dB: none.
  - release-perband: -inf. It was in Expected moves and did not move: its 9 renders ramp no MIX (no MIX modulation), so the Per-Band `Ramp` only snaps there.
  - release-master, release-chain, release-pass4, release-tanh: -inf.
- Hash pins: one moved, `HandoffIdentityTests.offlineFXKitIdentity`, case "fx kit": 0x5ccb_9030_b779_2c85 -> 0x3726_8218_7aa4_a842 (a whole-app render with ramping delays and reverbs, inside the expected reach). No `FILTERREF` moved.
- Hand-check: nothing. No key is above -60 dB in debug or release; the largest change is -62.40 dB (a Diffusion fresh start under decay and size modulation).
- Ramps left non-landing by design (ruling 6), unchanged: PitchShift's own mix and loop-gain ramps (`a + d * float(i + 1) / float(n)`, `PitchShift.cpp`; exact at `i + 1 == n` already, and `Delay.cpp` hands it the block's start and end from the shared `Ramp`) and the send gate's 5 ms ramp (`SendGate.cpp`: the portable `start + float(i) * step` with clamps, which stops at its clamp, not through `rampAt`). Not ramps of this kind and untouched: the `Slew` length glides (a fixed step per sample towards the target), Euclidean's 512-sample layout crossfade, Modal's 32-sample chunked bank rebuild, and the voices' `Smoother`s (out of scope).
- Proof (`ExactRampTests`), red on the old accumulating `Ramp` behind the same seam (`red.log`, 9 issues):
  - `Test "a ramp's last sample is its target, bit for bit, and the others follow start + i * step" recorded an issue at ExactRampTests.swift:71:9: Expectation failed: missed == 0` ("19913 of 20018 ramps miss their target; first: 0.0 -> 1.0 over 1000 frames ends on 0.9999907") and at `:72:9: Expectation failed: offFormula == 0` ("40922938 samples off start + i * step; first: 0.0 -> 1.0 over 7 frames, sample 5: 0.85714287, expected 0.8571429").
  - `Test "a ramp called past its end holds the target" recorded an issue at ExactRampTests.swift:88:9: Expectation failed: bad == 0` ("120002 values past the end are off the target; first: 0.0 -> 1.0 over 1 frames: 2.0 past the end").
  - `Test "FDN and Diffusion keep no accumulating gain ramp" recorded an issue with 1 argument file → "ReverbFDN.cpp" at ExactRampTests.swift:137:9: Expectation failed: !text.contains("gainStep")` (also `:138:9`, `:139:9`, and `ReverbDiffusion.cpp`).
  - `monotonic` and `snapHolds` are green on the old code too (the old ramp was monotonic and held a snapped value); they pin the new one.
- Record run: the full-suite record fails only `FixtureTests` "record refuses an unexplained entry" (2 issues) and the hash pin above (re-pinned after it), as the protocol says.
- Docs: `REVERB_EFFECTS.md` ("Exact ramps"), `DELAY_EFFECTS.md` (the `Ramp` helper row), `docs/testing.md` (`ExactRampTests` row, ABI 20 in the two ABI rows), `GroovyDSP.h` (`gdsp_debug_ramp`).
- Tests: 3086 in 293 suites, `AudioThreadSafety` 74, `ReleaseFidelity` 13, `FixtureBudget` green (reverb 2031755 bytes, total 6531097), all green.

### Task 5 follow-up: the ramp seam covers reset and empty ramps

Commit `test: exact ramp seam covers reset and empty ramps` (no sound change, no fixture touched). `gdsp_debug_ramp` mode 3 (a ramp run `frames / 2` calls, then `reset()`: `next()` holds the value reached), checked in `ExactRampTests.snapHolds`; `emptyRamp` (0 and -3 frames are on the target at once); the mode-1 comment says `modulated = true`; `REVERB_EFFECTS.md` names Spring's tone-coefficient ramp; `MasterCompressor.cpp` shares `clearEnvelopes()` between its reset and its flush. Tests: 3087 in 293 suites.

### Task 6, first half: portable tanh, sin, cos and exp2 (quirk 2, ruling 7 (a)-(c))

Commit `fix: portable tanh, sin, cos and exp2 at the libm sites`. New `Sources/GroovyDSP/PortableMath.h`: `portableSin`, `portableCos`, `portableExp2` and `portableTanhScalar`; C pins `gdsp_portable_sin`, `gdsp_portable_cos`, `gdsp_portable_exp2`, `gdsp_portable_tanh_scalar` (ABI 20). Sites: every `std::tanh` in `MasterTape.cpp` (Langevin), `MasterTransformer.cpp` (flux knee, guard), `MasterValve.cpp` (headroom curve and the `gdsp_master_os4x_run` seam) and `MasterConsole.cpp` (slew knee, `tanhB`, saturation, guard); every sin / cos in `SwiftBiquad.h` (all five factories), `ReverbSpring.cpp` (rotation), `ReverbModal.cpp` (the bandpass through `SwiftBiquad` and the mode-gain sin) and `DelayPerBand.cpp` (crossover); `std::exp2` in `MasterValve.cpp` and both `std::pow(2.0f, x)` in `ReverbGranular.cpp`.

- **Deviation from ruling 8, decided in the build: the three functions work in double inside, not as cephes float code.** The cephes `sinf` / `cosf` / `exp2f` algorithms (written first, constants as bit patterns) measured 1.5 ulp for sin and cos on [-2 pi, 2 pi], 13.8 ulp for cos next to its zero at 3 pi / 2, and 1.19 ulp for exp2, so they could not pass the plan's own accuracy bar (1 ulp, Review Focus 5). The functions as built take and return a float, reduce the argument and evaluate a Taylor polynomial in double (plain IEEE multiplies and adds, every constant a bit pattern, no libm but `std::floor`), and round to float once: 0.5 ulp everywhere measured (sin / cos over [-2 pi, 2 pi], every float within 64 ulps of each k pi / 4, the whole reduction range; exp2 over [-126, 128)). Domain: sin / cos reduce with a two-part pi / 2 that is exact for |x| < 2^20 (ruling 8 asked 8192); from 2^20 on sin is a signed 0 and cos 1; an infinity gives the quiet NaN 0x7FC00000 (a fixed pattern: `inf - inf` has the platform's sign); NaN returns the input; sin(-0) is -0. exp2: [-126, 128), below 0, at or above +inf.
- `portableTanhScalar` (ruling 8's scalar variant, applied after the first bench screen): `PortableTanh.h`'s three paths branched instead of selected, the same expressions, bit identical (`scalarTanhMatches`: about 22M values and the specials; every fixture recorded with the branch-free call passes untouched with the scalar one). `PortableTanh.h` is untouched.
- **The moves are far larger than the expected -80 dB, and they are not a fault of the portable functions.** Three renders of the same cases, with Darwin's `tanhf` (before), the portable tanh (after) and a correctly rounded tanh (`float(tanh(double))`, a scratch probe), differ pairwise by the same amount: Tape defaults -55.8 / -55.4 / -56.0 dB, Tape at 96 kHz -46.5 / -47.9 / -46.9 dB, Valve at 96 kHz -53.4 / -54.0 / -55.9 dB, the default chain -70.1 / -71.8 / -72.0 dB, pass 4 at 96 kHz -27.4 / -34.7 / -32.4 dB. So any tanh that is not Darwin's bit for bit (any other platform's libm included) moves these renders this far: Tape's Langevin function `1 / tanh(x / a) - a / x` cancels (a last bit of the tanh is about -50 dB of its result at low level) and the hysteresis integrates it, so two renders wander apart at low frequency and never reconverge; the stages behind amplify it. Levels do not move: the largest change of any 2048-frame block level in the cases looked at is 0.027 dB (Tape 0.001 dB, Valve 0.004 dB, the chains 0.001 to 0.027 dB), and the difference RMS sits 15 to 25 dB under its peak.
- The sin / cos and exp2 sites barely moved: at the 21 fixed factory arguments (20, 30, 120 Hz and the four Transformer resonances at 44.1 / 48 / 96 kHz) the portable functions equal Darwin's bit for bit; Spring's rotation table, the Modal mode-gain table, every Per-Band render and every Granular render but one (-144 dB) are bit identical; 403 of 859,896 Modal bandpass coefficient sets at 44.1 kHz (478 at 96 kHz) differ from the Darwin `BiquadFilter` by a last bit. A high-Q Modal mode with a last-bit different coefficient drifts in phase and never reconverges, hence the Modal keys below.
- Compare (debug, 2929 keys, 200 above -60 dB; record: 951 entries re-recorded, reason "clean-up B: portable tanh, sin, cos and exp2"):
  - master-stage: 782 keys re-recorded, max movedDB -51.21 dB, max full-render diff -46.46 dB (`tapeRates/tape_96000`); above -60 dB: 90 keys: `hostileParamsTape` 48 (max -54.04), `hostileParamsTapeSpeed` 10 (-54.45), `tapeBlockSizes` 6 (-54.71), `tapeDefaultsAndExtremes` 10 (-55.75), `tapeFreshNoParams` 1 (-57.25), `tapeNonFiniteInput` 8 (-53.09), `tapeParamChangesMidRender` 1 (-53.91), `tapeRates` 3 (-46.46), `tapeReset` 1 (-57.50), `tapeWowFlutterExtremes` 1 (-54.63), `valveRates/valve_96000` (-53.42). Below -60 dB: the other Valve keys (-63.8 to -75.3), Transformer (-95.8 to -138.5), Console (-112.0 to -123.7), the oversampler seam's 8 keys (-126.4).
  - master-chain: 75 keys, max movedDB -35.99 dB, max full-render diff -34.10 dB (`blockSizesAndRates/7_frames_44100_pointers_false`, in its gain-reduction series; the audio series reach -38.38 dB, `cppAndReferenceChainsAgree/process`); above -60 dB: 62 keys: `blockSizesAndRates` 32, `fullChainBlockSizes` 7, `dynamicsBypassReset` 6, `fullChainRates` 3, `bypassToggleResets` 2, `paramsOnlyWhenPresent` 2, `rebuildThenBypassSameBlock` 2, `resetGenSkippedConfig` 2, and one each of `cppAndReferenceChainsAgree`, `fullChainEveryBypassCombination`, `fullChainParamChanges`, `paramsBeforeResetOnReenable`, `rebuildStageCounts`, `shorterBypassArray`. `fullChainDefaults` moved by -70.12 dB.
  - pass4: 45 keys, max movedDB -27.96 dB, max full-render diff -22.39 dB (`processPass4BlockSizesAndRates/7_frames_96000`, in its gain-reduction series; audio -27.43 dB, `blockSizesAndRates/*_96000`, one block of the hot 96 kHz render, -42 to -66 dB in the others); above -60 dB: 43 keys: `blockSizesAndRates` 21, `processPass4BlockSizesAndRates` 16, `processMasterMatchesSwiftPass4` 3, `fxNullSkipsMasterLane`, `outNullSkipsCopy`, `processPass4Agrees`.
  - engine: 21 keys, max movedDB -61.28 dB, max full-render diff -53.27 dB; above -60 dB: `liveMasterMatchesReference/live` (-57.14), `masterEverywhere/master_everywhere_loop_x2_stems` (-53.27), `reverbsEverywhere/reverbs_loop_x2_mix` and `reverbs_loop_x2_stems` (-53.27; stem 5, a Modal reverb).
  - reverb: 16 keys, max movedDB -74.46 dB, max full-render diff -6.44 dB; above -60 dB: `modalBankRampOddBlocks/Modal_bank_ramp_blocks_of_100` (-6.44 dB peak, difference RMS -35.1 dB, level change 0.014 dB: a low mode drifted in phase). The other Modal keys: -61.03 to -113.7 dB; `granularFractionalPitchSweep/pitch_sweep` -144.49 dB.
  - crosscheck: 3 keys (`chain`, `pass4`, `stage-tape`), max movedDB -71.50 dB, max full-render diff -69.25 dB; above -60 dB: none.
  - pass3: 5 keys, max movedDB -85.00 dB, max full-render diff -82.58 dB; above -60 dB: none.
  - **trackfx: 4 keys, max movedDB -77.61 dB, max full-render diff -77.12 dB; above -60 dB: none. Not in Expected moves, for the reason accepted in Task 5:** `TrackFXChainTests` files its pass-3 and reverb-lane renders under this family (`processTracksReferenceAgrees/mask0`, `mask1`, `mask2`, with a Modal lane; `referenceAndCppReverbsAgree/lane5`, -124.49 dB).
  - delay 729, delay-lane 34, reverb-lane 38, sendgate 9, store 5 keys: -inf. `delay`, `delay-lane` and `reverb-lane` were in Expected moves and did not move: the Per-Band crossover and Spring's rotation get the same bits from the portable functions.
- Compare (release, 217 keys, 45 above -60 dB; record: 131 entries re-recorded):
  - release-master: 111 keys, max movedDB -45.48 dB, max full-render diff -17.28 dB (`masterStages/44100/Tape`: one block of a 3000-block render with seeded params, -55 to -100 dB elsewhere, difference RMS -75.2 dB, level change 0.001 dB); above -60 dB: 29 keys: `masterStages` Tape at 44.1 / 48 / 96 kHz (-17.28, -56.71, -43.97) and `96000/Valve` (-50.48) and `96000/Valve_BIAS_TUBE_sweep` (-57.07), `masterNonFiniteInput/*/Tape` (24 keys, max -45.43).
  - release-chain: 3 keys (`masterFullChain` at 44.1 / 48 / 96 kHz), max movedDB -53.57 dB, max full-render diff -36.24 dB; above -60 dB: all 3.
  - release-pass4: 3 keys (`masterPass4` at 44.1 / 48 / 96 kHz), max movedDB -51.74 dB, max full-render diff -45.21 dB (gain-reduction series); above -60 dB: all 3.
  - release-reverb: 14 keys, max movedDB -87.87 dB, max full-render diff +4.26 dB; above -60 dB: 10 keys, all Modal: `reverbs/*/Modal` (3) and `modulated/*/Modal_TONE_INHARM`, `Modal_blocks_100`, `Modal_blocks_33` (7). The +4 dB is single samples: the Modal output limiter holds +-0.794 and one edge of a clipped wave falls one sample earlier (0.79371 against -0.79371), with the blocks around it bit identical; difference RMS -50 to -55 dB, level change under 0.001 dB.
  - release-perband, release-tanh: -inf.
- Hash pins moved (whole-app renders through the master stages, inside the expected reach): `HandoffIdentityTests.offlineFXKitIdentity` "fx kit" 0x3726_8218_7aa4_a842 -> 0x4263_c9e5_d40d_6298; `HandoffIdentityTests.liveEditScriptIdentity` 0x5575_7bd1_32a7_9d72 -> 0x1dd9_867c_7909_2c16. No `FILTERREF` moved.
- Pins that compared the C++ against the Darwin `BiquadFilter` now compare against `PortableBiquad` (`Support/BiquadTestSupport.swift`: the same formulas in Swift with `gdsp_portable_sin` / `gdsp_portable_cos`): `MasterFixtureTests.biquadCoefficientsPinned`, `modalStillIdentical`, the Console fresh-stage shelf, `ReverbFixtureTests.modalBandpassPinned` (which prints how many sets differ from Darwin). The source `BiquadFilter` keeps Foundation's sin / cos: the synth engines use it.
- **Hand-check (ruling 18: listening tasks; 245 keys are above -60 dB, 200 debug and 45 release, listed per family above):**
  - Tape: a kit through Tape alone at defaults and with DRIVE up: the same saturation and level, the same wow and flutter, no added hiss, rumble or pumping, silence in stays silence out.
  - The master chain and limiter, on the default chain and on a hot chain (Tape, Transformer and Valve driven, Limiter working): the same loudness and punch; the Compressor and Limiter meters read the same.
  - Modal reverb at long DECAY with TONE modulated: the same pitch and ring, no clicks.
  - Valve at 96 kHz (`valveRates/valve_96000`): not applicable in the app, which runs at 44.1 kHz.
  - Why the movedDB are large: Tape's hysteresis and Modal's high-Q modes amplify a last-bit change and never reconverge (the three-way probe above); block levels stay within 0.027 dB.
- Proof (`PortableMathTests`), red on the old sites (`red.log`, 13 issues from the source pin, one per file and spelling): `Test "the portable sites spell no libm call" recorded an issue with 1 argument site → MasterTape.cpp at PortableMathTests.swift:83:13: Expectation failed: n == 0`, and the same for `MasterTransformer.cpp`, `MasterValve.cpp` (twice: tanh and exp2), `MasterConsole.cpp`, `SwiftBiquad.h` (twice: sin and cos), `ReverbSpring.cpp` (twice), `DelayPerBand.cpp` (twice), `ReverbModal.cpp` and `ReverbGranular.cpp`. Green: golden tables (34 sin / cos inputs, 19 exp2 inputs), accuracy (measured 0.4999 to 0.5000 ulp), octant edges (0.4999 ulp), specials.
- Bench screen (release, interleaved, the mean per run in ms; A = `085f7579`, P = the commit before this one, B = this commit):
  - First screen, branch-free `portableTanh` at the sites (A, B x 3): the nine send / reverb cases and the plain `Waveguide` case -1.1 to +0.2 %; `Waveguide master analog` +9.7 %, `Waveguide master hot` +14.8 %, `Waveguide master switching` +12.7 %.
  - With `portableTanhScalar` (A, B, branch-free, P x 3): master analog A 0.9067, P 0.9172 (+1.2 %), B 0.9315 (+2.7 %), branch-free 1.0074 (+11.1 %); master hot A 0.9117, P 0.9314 (+2.2 %), B 0.9361 (+2.7 %); master switching A 0.7673, P 0.7645 (-0.4 %), B 0.7741 (+0.9 %); `Waveguide` B -0.1 %.
  - Rescreen (B, A, P x 3): master analog A 0.8992, P 0.9193 (+2.2 %), B 0.9431 (+4.9 %); master hot A 0.9171, P 0.9156, B 0.9317 (+1.6 %); master switching A 0.7606, P 0.7565, B 0.7646 (+0.5 %).
  - Attribution (A, B and three variants with libm `tanhf` put back in one stage x 3): master analog A 0.9115, B 0.9251 (+1.5 %), Valve on libm 0.9124 (+0.1 %), Console on libm 0.9308 (+2.1 %), Tape and Transformer on libm 0.9337 (+2.4 %). The whole rise is Valve's tanh, eight per sample inside the oversampler.
  - **Open for Task 7's gate:** `Waveguide master analog` reads +1.5, +2.7 and +4.9 % over the base in three screens (+1.6 and +2.6 % over the previous commit), so the 2 % budget is not clearly met on that case; the other cases are inside it. A bit-identical way to win it back: evaluate Valve's four oversampled curve points (eight with both channels) in one vectorised call of the branch-free `portableTanh` instead of eight scalar calls, which needs the oversampler's two stages unrolled.
- Xcode project regenerated (`xcodegen generate`: the new header is listed).
- Docs: CLAUDE.md (reverbs and master bullets, the Darwin-rewrite gotcha), `GroovyDSP.h`, `MASTER_BUS_EFFECTS.md` ("Portable math"), `REVERB_EFFECTS.md` ("libm and portable math"), `DELAY_EFFECTS.md` (Per-Band crossover), `docs/testing.md` (`PortableMathTests` row, `MasterFixtureTests` row), README (file list).
- Record run: the full-suite record failed only `FixtureTests` "record refuses an unexplained entry" (2 issues) and the two hash pins (re-pinned after it), as the protocol says.
- Tests: 3095 in 294 suites, `AudioThreadSafety` 74, `ReleaseFidelity` 13, all green with no variables set.

### Task 6, second half: portable log10, 10^x, sin and exp on the master path (quirk 2, ruling 7 (d))

**Reverted by ruling 16 (R-a) for the bench budget, then re-landed by ruling 19 (R-e) once Valve's batched curve had freed the room: see the two sections below. This section describes the tree as it stands again; its bench screen is the one from before the Valve change.**

Commit `fix: portable log10, exp10, sin and exp on the master path`. `PortableMath.h` gains `portableExpWide` (e^x for any argument; the name differs from `PortableTanh.h`'s `portableExp`, which is the soft clip's [0, 18] helper), `portableExp10`, `portableLog10` and `portableSinScalar`; C pins `gdsp_portable_exp_wide`, `gdsp_portable_exp10`, `gdsp_portable_log10`, `gdsp_portable_sin_scalar`. Same design as the first half: float in and out, double inside, constants as bit patterns, no libm but `std::floor`; measured 0.5000 to 0.5004 ulp. exp: 0 below -87.25 (no subnormal out), +inf from 88.7228394. 10^x: 0 below -37.875, +inf from 38.5318413. log10: subnormals included, 0 gives -inf, a negative number the NaN 0x7FC00000, +inf itself. NaN returns the input in all.

- Sites: `MasterCompressor.cpp` (per sample: two `log10`, one `10^x`; per block: the makeup `10^x` and five coefficient exps), `MasterLimiter.cpp` (per sample: `log10` of the envelope, the gain `10^x`, the meter's `log10`; per block and at a smoothing step: ceiling and drive `10^x`, three exps), `MasterTape.cpp` (per sample: the four wow / flutter sins, as `portableSinScalar`; per block: three exps), `MasterConsole.cpp` (the exp at create), `Master.h` (`envCoeff`, the Transformer's and Valve's envelope coefficients), `SwiftBiquad.h` (the `10^x` of `peak` and `highShelf`).
- **Reading of "any per-sample expf in a master stage":** the grep found none per sample; every `expf` in a master stage is per block or at create. They were switched all the same (they cost nothing per sample and leave the master stages without libm), which is what gives `portableExpWide` its sites.
- `portableSinScalar` is ruling 8's scalar variant for Tape: the same reduction, and only the polynomial the quadrant needs; bit identical (`scalarSinMatches`, about 22M values; the fixtures recorded with `portableSin` pass untouched).
- Compare (debug, 2929 keys, 191 above -60 dB; record: 445 entries re-recorded, reason "clean-up B: portable log10, exp10, sin and exp on the master path"):
  - master-stage: 294 keys moved and re-recorded, max movedDB -49.61 dB, max full-render diff -45.49 dB (`tapeRates`); above -60 dB: 88 keys, all Tape: `hostileParamsTape` 48 (max -53.78), `hostileParamsTapeSpeed` 10 (-55.55), `tapeBlockSizes` 6 (-56.95), `tapeDefaultsAndExtremes` 10 (-58.39), `tapeNonFiniteInput` 8 (-53.43), `tapeParamChangesMidRender` 1 (-55.94), `tapeRates` 3 (-45.49), `tapeReset` 1 (-58.16), `tapeWowFlutterExtremes` 1 (-55.49). Below: the other Tape keys (-60.42 to -65.73), every Compressor key (-120.41 to -150.51, 116 keys), every Limiter key (-114.39 to -144.49, 52 keys).
  - master-chain: 75 keys, max movedDB -35.06 dB, max full-render diff -35.06 dB (`fullChainEveryBypassCombination/bypass_combinations`); above -60 dB: 64 keys: `blockSizesAndRates` 34, `dynamicsBypassReset` 6, `fullChainBlockSizes` 6, `fullChainRates` 3, `bypassToggleResets` 2, `paramsOnlyWhenPresent` 2, `rebuildThenBypassSameBlock` 2, `resetGenSkippedConfig` 2, and one each of `arbitraryOrder`, `cppAndReferenceChainsAgree`, `fullChainEveryBypassCombination`, `fullChainParamChanges`, `paramsBeforeResetOnReenable`, `rebuildStageCounts`, `shorterBypassArray`. `fullChainDefaults` -69.77 dB.
  - pass4: 45 keys, max movedDB -37.40 dB, max full-render diff -37.40 dB (`processPass4BlockSizesAndRates`); above -60 dB: 39 keys: `blockSizesAndRates` 20, `processPass4BlockSizesAndRates` 13, `processMasterMatchesSwiftPass4` 3, `fxNullSkipsMasterLane`, `outNullSkipsCopy`, `processPass4Agrees`.
  - engine: 27 keys, max movedDB -66.00 dB, max full-render diff -61.27 dB (`liveMasterMatchesReference`); above -60 dB: none. Every render with the default master (a Limiter) moved by a last bit (-138 to -144 dB).
  - crosscheck: 4 keys (`chain`, `pass4`, `stage-compressor`, `stage-tape`), max movedDB -68.41 dB, max full-render diff -65.95 dB; above -60 dB: none.
  - delay, delay-lane, pass3, reverb, reverb-lane, sendgate, store, trackfx: -inf.
- Compare (release, 217 keys, 33 above -60 dB; record: 90 entries re-recorded):
  - release-master: 84 keys, max movedDB -50.65 dB, max full-render diff -49.69 dB; above -60 dB: 27 keys, all Tape (`masterStages/*/Tape` 3, `masterNonFiniteInput/*/Tape` 24). Compressor -114 dB and below, Limiter -110 dB and below, Console -120 dB, Valve -68 dB.
  - release-chain: 3 keys (`masterFullChain`), max movedDB -52.02 dB, max full-render diff -25.16 dB (-25.16, -27.74, -25.51 at 44.1 / 48 / 96 kHz); above -60 dB: all 3.
  - release-pass4: 3 keys (`masterPass4`), max movedDB -50.23 dB, max full-render diff -40.67 dB; above -60 dB: all 3.
  - release-reverb, release-perband, release-tanh: -inf.
- The cause of the keys above -60 dB is the one measured in the first half: the functions are within half an ulp, so each call moves a last bit at most (the Compressor and Limiter alone: -110 dB and below), and Tape (now with a last-bit different wow / flutter read position) and the driven chain behind it never reconverge. Not re-measured as a three-way probe here.
- Hash pins moved (every whole-app render passes the Limiter, so every mix pin with the default master moved): `CleanupRenderIdentityTests` "default mix" 0x48e4_d412_ac9f_2f95 -> 0x51c0_dbf2_08fc_00d1, "steady filter" 0xa957_21aa_e123_0e2e -> 0xae8c_f1d4_f360_e4f7, "lfo filter" 0x9b5c_df7d_baa3_5f56 -> 0x4f70_403d_2940_fc40; `VelocityIdentityTests` "full velocity mix" 0x40c7_ff0b_3742_2455 -> 0x9da6_015d_8b59_0905, "old session full velocity mix" 0x7e35_3fe3_73d4_b305 -> 0xfcca_e28c_097a_cfb5; `HandoffIdentityTests` "fx kit" 0x4263_c9e5_d40d_6298 -> 0x58a1_da68_7956_171d, live edit script 0x1dd9_867c_7909_2c16 -> 0x8b90_5636_5a85_73ce; `TrackLengthIdentityTests` "old16 mix", `PatternPresetTests` "old16 over a busy session" and `SongPresetTests` "old16 over a song session" 0xc487_ace0_0098_a2e7 -> 0xf6c8_4353_d038_ff7b; `TrackLengthIdentityTests` "old32 mix" 0xb79e_fa33_bae5_4175 -> 0x610e_a4cb_c10c_aee5; `OfflineRenderTests` "loop prime" 0xd1f8_aa0d_f325_cae9 -> 0x362d_2082_1ec0_6073. No `FILTERREF` moved.
- **Hand-check (ruling 18: listening tasks; 224 keys are above -60 dB, 191 debug and 33 release, listed per family above):**
  - Tape: a kit through Tape alone at defaults and with WOW and FLUTTER up: the same saturation and level, the same wow and flutter depth and rate, no added hiss, rumble or pumping.
  - The Compressor and Limiter, on the default chain and on a hot chain: the same loudness and punch, the same gain reduction; both meters read the same. Alone the two stages moved by -110 dB or less, so listen on the full chain.
  - Why the movedDB are large: as in the first half, Tape's hysteresis amplifies a last-bit change (here also a last-bit different wow / flutter read position) and never reconverges; the stages behind it carry that on.
- Proof, red on the old sites (`task6b/red.log`, 14 issues): `Test "the portable sites spell no libm call" recorded an issue with 1 argument site → MasterCompressor.cpp at PortableMathTests.swift:91:13: Expectation failed: n == 0` (13 issues over `MasterCompressor.cpp`, `MasterLimiter.cpp`, `MasterTape.cpp`, `MasterConsole.cpp`, `Master.h`, `SwiftBiquad.h`), and the empty golden tables. Green: goldens (23 exp, 24 10^x, 23 log10 inputs), accuracy (exp 0.49999 / 0.50006 / 0.50008 ulp, 10^x 0.49999 / 0.50004, log10 0.50036 / 0.50000), specials.
- Bench screen (release, interleaved x 3, medians of the means in ms; A = `085f7579`, P = the first-half commit, B = this commit):
  - First screen (A, P, B; before the scalar sin): the six plain / send / reverb cases B -1.9 to +1.2 % over A (P -1.5 to +1.3 %). Master analog A 0.9162, P 0.9315 (+1.7 %), B 0.9437 (+3.0 %); master hot A 0.9148, P 0.9328 (+2.0 %), B 0.9506 (+3.9 %); master switching A 0.7664, P 0.7720 (+0.7 %), B 0.7922 (+3.4 %).
  - Attribution (P, B, T = Tape's sins back on libm, D = the Compressor's and Limiter's per-sample log10 / 10^x back on libm): against B, master analog T -0.6 %, D -0.1 %, P -1.5 %; master hot T +0.2 %, D -0.6 %, P -1.3 %; master switching T -1.0 %, D -1.3 %, P -2.4 %. Neither site alone costs 2 %.
  - Rescreen with `portableSinScalar` (A, P, B): master analog A 0.9119, P 0.9367 (+2.7 %), B 0.9488 (+4.0 %); master hot A 0.9160, P 0.9351 (+2.1 %), B 0.9524 (+4.0 %); master switching A 0.7630, P 0.7795 (+2.2 %), B 0.7891 (+3.4 %). B's three runs spread by 4 % (0.9496, 0.9488, 0.9095 on master analog), so a 1 % step is not resolved.
  - **Open for Task 7's gate, not settled here:** this commit adds about 1.2 to 2.6 % to the three master cases over the first half, and both halves together stand at about +3 to +4 % over the base on them; the 2 % budget is not met on the master cases. No single site of this commit costs 2 % on its own, so none was reverted. What can be given back, with the measured gain: the Compressor's and Limiter's per-sample log10 / 10^x (up to 1.3 %), Tape's sins (up to 1 %), and from the first half Valve's oversampled tanh (about 1.5 %).
- **libm sites left in the FX code after this commit** (file:line, call, rate; `sqrt`, `floor`, `fabs`, `fmin` / `fmax` are IEEE-exact and not listed; the engine voices are outside quirk 2):
  - Master: `MasterValve.cpp:130` `powf(mu / 100, 0.25)`, per block.
  - Reverbs: `ReverbSpring.cpp:235` `tanhf`, per sample; `:95` `tanhf`, per block; `:177`, `:181` `expf`, per block. `ReverbModal.cpp:248`-`253` `tanhf` (five), per sample; `:121` `powf`, per block per mode. `ReverbPlate.cpp:190` `sinf`, per sample; `:163`, `:169` `expf`, per block. `ReverbDiffusion.cpp:113` `sinf`, per sample; `:146`, `:172`, `:173` `expf`, per block. `ReverbGranular.cpp:169` `cosf`, per sample per grain. `ReverbFDN.cpp:153`, `:186`, `:187` `expf`, per block.
  - Delays: `DelayBBD.cpp:218`, `:219` `sinf`, per sample; `:209` `expf`, per block. `DelayEuclidean.cpp:113`, `:121`, `:147` `powf`, per layout or decay change per tap; `:284` `expf`, per block. `DelayPerBand.cpp:313` `powf`, per block per band; `:316` `expf`, per block. `DelayWaveguide.cpp:42` `tan` (double, twice), per solver step at a param change; `:124` `pow` (double), `:127`, `:166` `expf`, per block. `Delay.cpp:99` `pow(2.0, x)` (double), per block. `PitchShift.cpp:167`, `:175` `tanhf`, per sample (the feedback saturator); `:606`, `:607` `cos` / `sin` (double), per grain wrap; `:528` `cos` / `sin` (double), `:506` `exp2` (double), `:508` `expf`, per block; `:487` `expf`, `:642` `exp2`, at setup.
  - Track FX: `TrackFX.cpp:283` `log` (twice), `:286`, `:292`, `:294` `pow` (double), the knob table, per modulated knob per block.
  - Track and master filter: `Filter.cpp:121`, `:141`, `:146` `tanh`, per sample (the driven models); `:831` `tanh`, `:849` `tan` and `exp` (double), per coefficient step; `:652`-`:654` `log` / `exp`, per block; `:49` `cosf`, `:66` `logf`, `:82`, `:89`-`:94`, `:102` `tanh` / `exp2` / `log1p` / `exp`, `:746`-`:762`, `:782`, `:788`, `:797` `exp` / `tan`, per block or at setup; `:1052` `expf`, a getter. `Filter.h:449` `cos` / `sin` (double), `:545` `exp` (double), per coefficient step.
- TODO.md: one backlog line, "Portable libm follow-up", under "vx.x -- port to other formats and cross platforms".
- Tests: 3099 in 294 suites, `AudioThreadSafety` 74, `ReleaseFidelity` 13, all green with no variables set. The record run failed only `FixtureTests` "record refuses an unexplained entry" (2 issues) and the 12 hash pins re-pinned after it.

### Task 6, second half reverted (coordinator ruling R-a)

Commit `revert: master-path portable libm over the bench budget` (a `git revert` of `92990b5`). The tree is the first half's again: `git diff c707880 HEAD -- Sources Tests` prints nothing, so every fixture (`Tests/GroovyBoxTests/Fixtures`) and every hash pin is back at its `c707880` value, bit for bit; no re-record was needed (the revert restores the fixture files themselves). `PortableMath.h` holds `portableSin`, `portableCos`, `portableExp2` and `portableTanhScalar` only; the pins `gdsp_portable_exp_wide` / `exp10` / `log10` / `sin_scalar` and their tests are gone.

- Why: with both halves the three master bench cases stood at +3.0 to +4.0 % over the base `085f7579` (interleaved x 3: master analog A 0.9162, first half 0.9315 (+1.7 %), both 0.9437 (+3.0 %); master hot A 0.9148, 0.9328 (+2.0 %), 0.9506 (+3.9 %); master switching A 0.7664, 0.7720 (+0.7 %), 0.7922 (+3.4 %); rescreen with the scalar sin: +4.0 / +4.0 / +3.4 % against +2.7 / +2.1 / +2.2 % for the first half), over the item's 2 % budget.
- **The sites back on libm, for the follow-up** (file:line in this tree, call, rate):
  - `MasterCompressor.cpp:117`, `:121` `log10f` and `:126` `powf(10, x)`, per sample; `:98` `powf(10, x)` and `:78`, `:89`, `:90`, `:91`, `:93` `expf`, per block.
  - `MasterLimiter.cpp:111` `log10f`, `:117` or `:121` `powf(10, x)` and `:125` `log10f` (the meter), per sample; `:93`, `:97` `powf(10, x)`, per sample while CEILING or DRIVE smooths; `:78`, `:79` `powf(10, x)` and `:59`, `:64`, `:65` `expf`, per block.
  - `MasterTape.cpp:269`-`:272` `sinf` (four: wow and three flutter phases), per sample; `:204`-`:206` `expf`, per block.
  - `MasterConsole.cpp:74` `expf`, at create.
  - `Master.h:62` `expf` (`envCoeff`: the Transformer's and Valve's envelope coefficients), per block.
  - `SwiftBiquad.h:105`, `:121` `powf(10, x)` (`peak`, `highShelf`), per factory call.
  - `MasterValve.cpp:129` `powf(mu / 100, 0.25)`, per block (never covered).
  - The rest of the FX code as listed in the second half's section above (reverbs, delays, Pitch-Shift, the knob table, the filter); those line numbers hold for this tree.
- What a follow-up can reuse: the functions, pins and tests of `92990b5` (0.5 ulp; `portableSinScalar` bit identical to `portableSin`), and its measurements: the Compressor and Limiter alone move by -110 dB or less; the cost was up to 1.3 % for the dynamics' per-sample log10 / 10^x and up to 1.0 % for Tape's sins on the master cases.
- TODO.md: the backlog line "Portable libm follow-up" names these sites.

### Task 6, ruling 17 (R-b): Valve's oversampled curve in one vectorised loop

Commit `perf: Valve shapes its 4x points in one vectorised loop`. **Valve's tanh stays portable.** No new tanh was needed: the cost was eight scalar tanh calls per frame (four 4x points per channel), each behind the oversampler's nested template. `Oversampler4x` gains `up4` / `down4` (and `Oversampler2x` `up` / `down`), `process` cut in two halves: the up lines never see the shaped values and the down lines only them, so every line runs the same operations in the same order. `valveProcess` upsamples both channels into eight points, runs the triode curve, the makeup and the branch-free `portableTanh` (`PortableTanh.h`, written to vectorise) over them in one loop, and decimates. `portableTanhScalar` stays for Tape, Transformer, Console and the `gdsp_master_os4x_run` seam (which still runs `process`).

- No sound change, measured by the protocol: debug compare 2929 keys, every family -inf; release compare 217 keys, every family -inf. No fixture or hash pin touched. That is also the proof: the `master-stage` Valve keys, `master-chain`, `pass4`, `engine` and `release-master` / `release-chain` / `release-pass4` recorded with the point-by-point code pass bit for bit in debug and release.
- Bench screen (release, interleaved A, B x 3, medians of the means in ms; A = `085f7579`, B = this commit):

  | case | A | B | change |
  |---|---|---|---|
  | Waveguide | 0.5559 | 0.5560 | +0.0 % |
  | Waveguide sends | 0.6691 | 0.6644 | -0.7 % |
  | Waveguide PerBand sends | 0.6839 | 0.6785 | -0.8 % |
  | Waveguide Spring sends | 0.6673 | 0.6616 | -0.9 % |
  | Waveguide Diffusion sends | 0.6981 | 0.6991 | +0.1 % |
  | Waveguide Granular sends | 0.7209 | 0.7152 | -0.8 % |
  | Waveguide Plate sends | 0.6412 | 0.6393 | -0.3 % |
  | Waveguide Modal sends | 0.7269 | 0.7266 | -0.0 % |
  | Waveguide reverbs modulated | 0.7116 | 0.7181 | +0.9 % |
  | Waveguide master analog | 0.9049 | 0.8435 | -6.8 % |
  | Waveguide master hot | 0.9132 | 0.8572 | -6.1 % |
  | Waveguide master switching | 0.7620 | 0.7371 | -3.3 % |

  A first screen of the three master cases alone read -5.8 / -4.8 / -1.9 %. The master cases are now faster than the base (the old libm `tanhf` ran eight scalar calls here too), so the first half of Task 6 is inside the budget.
- For the follow-up: the master cases now have about 5 % of room under the base plus the 2 % budget; the reverted second half cost 1.2 to 2.6 % on them.
- Tests: 3095 in 294 suites, `AudioThreadSafety` 74, `ReleaseFidelity` 13, green with no variables set.

### Task 6, second half re-landed (ruling 19, R-e)

Commit `fix: re-land portable log10, exp10, sin and exp on the master path` (a revert of `080a426`, merged with the Valve change of `a8c1953`). **Kept.** The tree is `92990b5` plus the batched Valve curve: `git diff 92990b5 HEAD -- Tests` prints nothing (fixtures and hash pins are `92990b5`'s, byte for byte), and the only source differences are `Oversampler.h` and `MasterValve.cpp`'s curve loop.

- Fixture verification: a fresh debug dump and a fresh release dump of this tree against the dumps taken when `92990b5` was recorded: 2929 keys and 217 keys, every family -inf. The full suite and `ReleaseFidelity` pass against the recorded fixtures with no variables set.
- Bench screen (release, interleaved A, B x 3, medians of the means in ms; A = `085f7579`, B = this commit):

  | case | A | B | change |
  |---|---|---|---|
  | Waveguide | 0.5566 | 0.5680 | +2.0 % |
  | Waveguide sends | 0.6660 | 0.6769 | +1.6 % |
  | Waveguide PerBand sends | 0.6803 | 0.6900 | +1.4 % |
  | Waveguide Spring sends | 0.6693 | 0.6708 | +0.2 % |
  | Waveguide Diffusion sends | 0.6969 | 0.6982 | +0.2 % |
  | Waveguide Granular sends | 0.7190 | 0.7353 | +2.3 % |
  | Waveguide Plate sends | 0.6432 | 0.6391 | -0.6 % |
  | Waveguide Modal sends | 0.7269 | 0.7435 | +2.3 % |
  | Waveguide reverbs modulated | 0.7187 | 0.7260 | +1.0 % |
  | Waveguide master analog | 0.9169 | 0.8785 | -4.2 % |
  | Waveguide master hot | 0.9226 | 0.8763 | -5.0 % |
  | Waveguide master switching | 0.7656 | 0.7524 | -1.7 % |

- **Read against the rule "every case within +2 %":** the three master cases, the only ones that run the re-landed code, are 1.7 to 5.0 % under the base. Granular sends and Modal sends read +2.3 % (plain Waveguide +2.0 %), but the nine other cases run an empty master chain (`StreamingBenchmarkTests`: "The other cases run an empty chain"), so none of this commit's code is on their path, and B's first run was 2 to 4 % under its other two on every one of them (session drift). They were rerun once (A, B x 3): Waveguide -2.8 %, sends -3.1 %, PerBand -1.0 %, Spring -1.4 %, Diffusion -1.5 %, Granular +1.8 %, Plate -1.7 %, Modal -3.1 %, reverbs modulated -0.3 %: all inside the budget, the signs turned, so the first reading was noise. Kept on that basis; taken strictly on the first screen alone the rule would have said revert, so this is left visible for the coordinator and for Task 7's gate.
- TODO.md: the backlog line "Portable libm follow-up" is the second half's again (the master path done but Valve's per-block `powf`). The sites left on libm are the list in the second half's section above.
- Tests: 3099 in 294 suites, `AudioThreadSafety` 74, `ReleaseFidelity` 13, green with no variables set.

### Review fix wave (after the Task 6 and whole-branch reviews)

Commit `fix: clean-up B review follow-ups`. No sound change: no fixture and no hash pin touched.

- **Source pin widened** (`PortableMathTests.noDarwinLibmAtPortableSites`): every `Master*.cpp` (read from the directory), `Master.h`, `SwiftBiquad.h` and `Oversampler.h` may spell no libm call of the kinds tanh, sin, cos, sincos, exp, exp2, exp10, log10 and pow in any form (bare, `std::`, f-suffixed, `__builtin_`, Darwin's `__sincosf_stret` / `__exp10f`), `/* */` and `//` comments stripped, with one exemption by exact text expected exactly once: MasterValve's `std::pow(mu / 100.0f, 0.25f)`. The reverb and delay sites keep their per-file rules. Green on the tree as it stood; red on a planted `__builtin_expf(x) + ::tanh(x)` in `MasterLimiter.cpp` (checked, then removed).
- **Accuracy bar 1 ulp -> 0.51 ulp** on every sweep (`ulpBar`). Measured maxima: sin 0.49999 (wide 0.499997), cos 0.4999975 (wide 0.500048), exp2 0.4999993 (wide 0.500032), octant edges 0.49991, exp 0.49999 (wide 0.500059, tiny 0.500081), 10^x 0.499993 (wide 0.500037), log10 0.500360 (wide 0.499996). No sweep is above 0.5004; "within half an ulp" in the docs now reads "about half an ulp (0.5005 max measured)".
- **Split oversampler pinned** (`WaveshaperOversamplerTests.splitFormMatchesProcess`, new seam `gdsp_master_os4x_run_split`, still ABI 20): `Oversampler4x::up4` / curve / `down4` equals `process` bit for bit on 4096 samples of seeded noise with steps, for identity and the tanh curve at drives 1, 12 and 0.25.
- **Comments:** `PortableMath.h` (only the non-`Scalar` functions are branch-free; the preconditions of "the same bits": IEEE binary64 doubles evaluated as such, `FLT_EVAL_METHOD` 0, no x87 extended precision, no contraction), the pin counts in `GroovyDSP.cpp` and the suite comment, the oversampler seam's curve (`portableTanhScalar`), and the Compressor's flush comment: an infinite input makes that block's peak gain reduction, and so the meter, +inf until the next block's store (as before this item; the meter is UI only). Left as a comment, not clamped.
- **Docs:** CLAUDE.md (the master bus flush, the exact ramp, the two libm gotchas aligned, the new gotcha on constants fixed in samples), CONTRIBUTING "Adding or Changing an Effect" (three rules: no libm on the portable sites, reset and block-end finite check, `delay::Ramp`), `docs/testing.md` (`PortableMathTests`, `MasterNaNRecoveryTests`, `WaveshaperOversamplerTests` rows).

### Task 7: final verification

Run on `c307a11` (the branch head before this commit; this commit touches only this file), base `085f7579`. Scratch: `/private/tmp/claude-501/s/023599546467/scratchpad/cleanup-b/task7` (logs, audit files, the bench logs and tables).

- **Debug suite:** `GROOVY_FIXTURE_AUDIT=$S/audit-debug.txt swift test`: 3101 tests in 294 suites, green, no warning in the log (the `GroovyBoxBench` target adds 19 tests in 3 suites, which pass silently without `GROOVY_BENCH=1`). `swift build` clean. `swift test --filter AudioThreadSafety`: 74 tests, green, zero allocations.
- **Debug orphans:** the audit file lists 2928 keys read; `GROOVY_FIXTURE_AUDIT_CHECK=$S/audit-debug.txt swift test --filter FixtureOrphan`: green, no debug fixture that no test read (the release half is skipped in debug, as designed).
- **Fixture bytes** (`swift test --filter FixtureBudget`, 5 tests, green, every group under its cap): crosscheck 12 779, delay 1 165 292, delay-lane 61 565, engine 157 562, master-chain 192 728, master-stage 1 508 792, pass3 73 551, pass4 144 383, release-chain 18 473, release-master 552 475, release-pass4 21 705, release-perband 27 407, release-reverb 124 889, release-tanh 84 863, reverb 2 032 269, reverb-lane 69 292, sendgate 14 898, trackfx 338 266; total 6 601 189 B (6.6 MB of the 10 MB bar; about 6.5 MB at the freeze).
- **Release:** `GROOVY_FIXTURE_AUDIT=$S/audit-release.txt GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ReleaseFidelity`: 13 tests in 2 suites, green. 217 `RELEASE FIXTURE` lines over the six release families, every one `-inf dB, exact true`; `releaseReplaysDebugFixtures` green, its 8 `crosscheck` lines `-inf dB, exact hash matches`. Release orphans (`GROOVY_FIXTURE_AUDIT_CHECK=$S/audit-release.txt ... --filter FixtureOrphan`): green, 217 keys read, no `release-*` fixture that no release test read.
- **Xcode project:** `xcodegen generate` leaves `git status` clean (the project committed with Task 6 is current). **Emoji scan** of `git diff 085f7579 HEAD` added lines (`\p{Extended_Pictographic}`): none.
- **Gate (`groovy-verify`):** every step above is a step of the gate; green. The whole-callback p99 bar (thread-CPU p99 under 25 % of the 512-frame budget) held in all twelve bench runs; the highest p99 of B is 21.49 % (`Waveguide screams switching top`).

**Bench** (release, `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`, all 50 whole-callback cases, interleaved A, B, A, B, A, B, about 20 minutes a run, 02:12 to 04:12; A = `085f7579` in a scratch worktree, B = `c307a11`; the median of the three means per side in ms; "pairs" = in how many of the three pairs B's mean is more than 2 % above A's; "p99" = B's highest thread-CPU p99 of the three runs, in % of the budget). No other build or test ran on the machine during the runs; a Steam helper and a system `ANECompilerService` process, neither ours, each held one of the 24 cores when the first run started.

  | case | A | B | B / A | pairs | p99 |
  |---|---|---|---|---|---|
  | Waveguide | 0.5469 | 0.5493 | +0.4 % | 1/3 | 6.28 % |
  | PitchSweepDrum | 0.5868 | 0.5878 | +0.2 % | 1/3 | 6.74 % |
  | DualOscNoise | 0.7508 | 0.7500 | -0.1 % | 1/3 | 8.41 % |
  | MetallicPartials | 0.5325 | 0.5345 | +0.4 % | 1/3 | 6.08 % |
  | MetallicPartials heavy | 1.1544 | 1.1753 | +1.8 % | 2/3 | 12.79 % |
  | LayeredTransient | 0.6278 | 0.6445 | +2.7 % | 2/3 | 7.36 % |
  | KarplusStrong | 1.1790 | 1.1914 | +1.1 % | 1/3 | 12.96 % |
  | Modal | 0.5239 | 0.5309 | +1.3 % | 1/3 | 6.09 % |
  | Modal heavy | 0.8162 | 0.8209 | +0.6 % | 0/3 | 9.17 % |
  | FM2Op | 0.5881 | 0.5921 | +0.7 % | 0/3 | 6.48 % |
  | FM4Op | 1.2342 | 1.2324 | -0.1 % | 0/3 | 13.50 % |
  | FM4Op heavy | 1.5681 | 1.5697 | +0.1 % | 0/3 | 16.70 % |
  | PhaseDist | 0.9328 | 0.9328 | +0.0 % | 0/3 | 10.37 % |
  | VOSIM | 0.5294 | 0.5278 | -0.3 % | 0/3 | 6.07 % |
  | VOSIM heavy | 0.7584 | 0.7615 | +0.4 % | 0/3 | 8.37 % |
  | Pulsar | 0.3741 | 0.3800 | +1.6 % | 0/3 | 4.43 % |
  | Stochastic | 0.3104 | 0.3102 | -0.1 % | 0/3 | 3.62 % |
  | Scanned | 0.4474 | 0.4505 | +0.7 % | 0/3 | 5.09 % |
  | Scanned heavy | 1.4141 | 1.4202 | +0.4 % | 1/3 | 15.35 % |
  | QuindarTone | 0.4028 | 0.4011 | -0.4 % | 1/3 | 4.72 % |
  | Waveguide all filters | 1.0693 | 1.0647 | -0.4 % | 0/3 | 11.36 % |
  | Waveguide all ladders | 1.8170 | 1.8027 | -0.8 % | 1/3 | 18.73 % |
  | Waveguide ladders switching | 1.5685 | 1.5754 | +0.4 % | 1/3 | 19.25 % |
  | Waveguide all screams | 1.6583 | 1.6523 | -0.4 % | 0/3 | 17.43 % |
  | Waveguide screams switching | 1.6945 | 1.6827 | -0.7 % | 0/3 | 19.22 % |
  | Waveguide all screams top | 1.8600 | 1.8520 | -0.4 % | 0/3 | 19.31 % |
  | Waveguide screams switching top | 1.8938 | 1.8761 | -0.9 % | 0/3 | 21.49 % |
  | Waveguide all ladders top | 1.9726 | 1.9633 | -0.5 % | 0/3 | 20.44 % |
  | Waveguide ladders switching top | 1.6800 | 1.6704 | -0.6 % | 0/3 | 20.34 % |
  | Waveguide all filters steady | 1.0028 | 0.9972 | -0.6 % | 1/3 | 10.90 % |
  | Waveguide all ladders steady | 1.7005 | 1.6856 | -0.9 % | 0/3 | 17.51 % |
  | Waveguide all screams steady | 1.5079 | 1.5041 | -0.3 % | 0/3 | 15.85 % |
  | Waveguide sends | 0.6548 | 0.6542 | -0.1 % | 0/3 | 7.31 % |
  | Waveguide sends switching | 0.6622 | 0.6598 | -0.4 % | 0/3 | 7.53 % |
  | Waveguide PerBand sends | 0.6728 | 0.6723 | -0.1 % | 1/3 | 7.60 % |
  | Waveguide PITCH sends | 0.6659 | 0.6602 | -0.9 % | 1/3 | 7.28 % |
  | Waveguide BBD sends | 0.6814 | 0.6827 | +0.2 % | 1/3 | 7.48 % |
  | Waveguide WG sends | 0.6591 | 0.6572 | -0.3 % | 1/3 | 7.34 % |
  | Waveguide delays modulated | 0.6645 | 0.6679 | +0.5 % | 1/3 | 7.29 % |
  | Waveguide envelopes | 1.1169 | 1.1253 | +0.8 % | 0/3 | 12.04 % |
  | Waveguide crush stutter | 0.5581 | 0.5605 | +0.4 % | 0/3 | 6.40 % |
  | Waveguide Spring sends | 0.6474 | 0.6534 | +0.9 % | 0/3 | 7.26 % |
  | Waveguide Diffusion sends | 0.6866 | 0.6887 | +0.3 % | 1/3 | 7.75 % |
  | Waveguide Granular sends | 0.7101 | 0.7190 | +1.3 % | 1/3 | 7.89 % |
  | Waveguide Plate sends | 0.6354 | 0.6456 | +1.6 % | 1/3 | 7.12 % |
  | Waveguide Modal sends | 0.7184 | 0.7202 | +0.3 % | 0/3 | 7.99 % |
  | Waveguide reverbs modulated | 0.7019 | 0.7143 | +1.8 % | 1/3 | 8.10 % |
  | Waveguide master analog | 0.8964 | 0.8680 | -3.2 % | 0/3 | 9.53 % |
  | Waveguide master hot | 0.9181 | 0.8716 | -5.1 % | 0/3 | 9.50 % |
  | Waveguide master switching | 0.7697 | 0.7472 | -2.9 % | 0/3 | 8.98 % |

- No case is above +2 % in all three pairs. One case's median is above the budget on this screen: `LayeredTransient` +2.7 % (2 of 3 pairs). The first pair ran high on B for every voice-only case from `Waveguide` to `Modal` (+2.5 to +5.4 %, on engines whose code the branch does not touch) and the third pair turned most of them round, the session drift the benchmark gotcha describes.
- **Reversed rerun** (B, A, B, A, B, A, `GROOVY_BENCH_ONLY="Waveguide Granular sends,Waveguide Modal sends,Waveguide reverbs modulated,LayeredTransient,MetallicPartials heavy"`: the three cases named for the rerun, the one case above the budget and the next highest, +1.8 % in 2 of 3 pairs; means in ms in run order, then the medians):

  | case | A runs | B runs | A | B | B / A |
  |---|---|---|---|---|---|
  | MetallicPartials heavy | 1.1547 1.1609 1.1530 | 1.1299 1.1529 1.1553 | 1.1547 | 1.1529 | -0.2 % |
  | LayeredTransient | 0.6311 0.6494 0.6439 | 0.6158 0.6381 0.6296 | 0.6439 | 0.6296 | -2.2 % |
  | Waveguide Granular sends | 0.7141 0.7288 0.7174 | 0.7018 0.7118 0.7141 | 0.7174 | 0.7118 | -0.8 % |
  | Waveguide Modal sends | 0.7173 0.7350 0.7135 | 0.7143 0.7119 0.7159 | 0.7173 | 0.7143 | -0.4 % |
  | Waveguide reverbs modulated | 0.7017 0.7195 0.7005 | 0.7017 0.7046 0.7053 | 0.7017 | 0.7046 | +0.4 % |

  Every one of the five is inside the budget on the rerun, in 0 of 3 pairs above +2 %; `LayeredTransient` turned from +2.7 % to -2.2 %, so its first reading was order and drift, not a cost. No layout-only rebuild was needed.
- **Verdict: the budget holds.** No case's mean is above +2 % of the base once the suspect cases are judged on the reversed rerun; the three master cases, which run most of the new code (the portable libm and the batched Valve curve), are 2.9 to 5.1 % under the base, and the six reverb cases (exact ramps, portable sin / cos) read +0.3 to +1.8 % on the full screen, the three of them rerun -0.8 to +0.4 %.

**Consolidated hand-check list** (one list from the per-task lines above; listening tasks, ruling 18). In the app, which runs every FX unit at 44.1 kHz:

1. Tape alone on a kit, at defaults, with DRIVE up, and with WOW and FLUTTER up: the same saturation and level, the same wow and flutter depth and rate, no added hiss, rumble or pumping; silence in stays silence out. (Task 6, both halves.)
2. The master chain on the default chain and on a hot chain (Tape, Transformer and Valve driven, the Compressor and Limiter working): the same loudness and punch, the same gain reduction; the Compressor and Limiter meters read the same. The two dynamics stages alone moved by -110 dB or less, so listen on the full chain. (Task 6, both halves.)
3. Modal reverb at long DECAY with TONE modulated: the same pitch and ring, no clicks. (Task 6, first half.)

Not testable in the app today, for a host at another rate (the plugin, or a device-rate engine):

4. Euclidean delay at 48 kHz: a synced echo sits on the beat (before: 8.1 % early). (Task 2.)
5. A session at 192 kHz: delays and reverbs at their normal times and sizes (before: half length). (Task 3.)
6. Tape at 48 / 96 / 192 kHz: at high WOW a smooth pitch drift (before: a flat spot each cycle from 96 kHz up); its latency is 5.8 ms at every rate. (Task 3 review fix.)
7. Valve at 96 kHz (`valveRates/valve_96000`): the same drive character. (Task 6, first half.)

Nothing to listen for: Task 1 (no sound change), Task 4 (NaN and infinity inputs and NaN params, not music; ruling 11), Task 5 (no key above -60 dB; the largest change is -62.40 dB), Valve's batched curve and the review fix wave (bit identical).

**Remaining work** is listed where it was measured: the voices' 96 kHz cap and the character of constants fixed in samples at high rates (Task 3, "Remaining", ruling 4), and the libm sites left in the FX code (Task 6 second half, "libm sites left in the FX code"; the master path's entries in the revert section were done by the re-land, all but Valve's per-block `powf`), with the `TODO.md` backlog line "Portable libm follow-up".
