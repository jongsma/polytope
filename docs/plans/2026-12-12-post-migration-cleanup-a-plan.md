# Post-migration clean-up A: stored C++ renders replace the Swift FX reference -- plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the C++ FX sound is pinned by committed audio fixtures (compared within -120 dB, and bit exact on the recording platform), and the Swift FX, `referenceMode`, the legacy measuring seams, the frozen test copies and the Swift-vs-C++ fidelity suites are deleted, with no sound change.

**Architecture:** two phases. Phase 1 (Tasks 1-7) adds a fixture store and, in every helper that today compares a Swift render with a C++ render, also checks the C++ render against a fixture; the fixtures are recorded by those same tests (`GROOVY_RECORD_FIXTURES=1`) while the Swift reference still exists, and the store itself measures the C++ render against the Swift render before it writes a case. Phase 2 (Tasks 8-16) ports the behaviour tests to the C++ units, drops the Swift half of every test, removes `referenceMode` and the seams from the sources, replaces the six Swift master stages (today also the chain's descriptors) with one `MasterStage` descriptor, and deletes the Swift FX files. No fixture changes after Task 7. The suite is green after every task.

**Tech Stack:** Swift 6, Swift Testing, C++20 GroovyDSP (C API, unchanged), SwiftPM; xcodegen project (no test target; it never sees the fixtures).

**Spec:** `docs/plans/2026-12-12-post-migration-cleanup-design.md`, item A (binding). Background: `docs/plans/2026-12-09-fx-to-cpp-design.md` ("Proof of identical", "Apple routines"), plans `2026-12-09-fx-to-cpp-1-plan.md`, `2026-12-10-fx-to-cpp-{2,3,4}-plan.md` (how `referenceMode`, the fidelity suites, `HashPin` and the seams were built). Base commit: `48be1b3c` (`loop/batch-2026-12-12`). Done when: `TODO.md` Loop queue "Post-migration clean-up A".

**Plan review (Fable, 2026-12-13):** accepted in full; the changes are rulings 23-34 and the minor edits noted in rulings 6, 8, 13 and 18. Task split: the old Tasks 8 and 10 are now Tasks 8-9 and 11-13.

## Global Constraints

- No sound change: every C++ unit, `gdsp_*` signature and ABI number stays as it is (`GroovyDSP.h` changes are comments only).
- Fixture bar: peak |C++ - fixture| <= 1e-6 (-120 dB re 1.0) on the captured points, and the full-series `exactHash` equal when the running platform tag matches the entry's `recordedOn` (ruling 23); the failure message reports the measured dB and the frame.
- Fixtures live under `Tests/GroovyBoxTests/Fixtures/`, total size <= 6 MB (hard cap, enforced by a test), target <= 5.5 MB. (Superseded by ruling 35: the cap is 10 MB.)
- Recording happens only while the Swift reference still exists (Tasks 2-7), and only after the store measured the case's C++ render within -120 dB of its Swift render.
- **The fixtures are frozen after Task 7:** `git diff --stat <Task 7 commit> HEAD -- Tests/GroovyBoxTests/Fixtures` is empty at the end of every later task (Task 18 Step 2 checks it once more). No re-record in Tasks 8-17, with or without a reason.
- Whole-app render hashes do not move: no current hash literal in `Tests/` changes, and the hash suites run the same number of tests as at base, less the deleted seam tests (Task 18).
- Zero audio-thread allocations (`AudioThreadSafetyTests`); release benchmark means do not rise (Task 18; the PITCH bench case's baseline constant is re-measured, ruling 31).
- Swift DSP primitives used by the Swift reference synth engines stay (`BiquadFilter`, `highpassDouble`, `DSPSaturation`, `DSPNoise`, `DSPKarplus`, `DSPUtils`, `expDecayEnvelope*`, `attackRampScalar`, `VoiceRng`, `SplitMix64`, `TimbreDrift`). The Swift synth engines are out of scope.
- No emojis. Commit prefixes per CLAUDE.md; every commit ends with the session's `Co-Authored-By` / `Claude-Session` lines. Never push, never touch `main`.
- Reviews (plan, tasks, whole branch) on Fable (Loop queue entry).

## Review Focus

1. **A change between the captured points.** A fixture stores a head, a strided subsample, event windows and 512-frame block peaks (ruling 2), plus a full-series `exactHash` (ruling 23). On the recording platform any change anywhere fails through the hash; elsewhere only the subset is compared. Check that every helper derives its events from its block list (ruling 26) so a window sits on every discontinuity, and that the single-sample proof (ruling 24) runs per family. Owning tests: `FixtureTests.changeOutsideCaptureFailsOnSamePlatform`, the per-family `...SingleSampleProof` tests (Tasks 2-7).
2. **Non-finite outputs.** Hostile-param and NaN-input cases produce NaN or inf samples. A NaN where the fixture is finite (or the reverse, or +inf vs -inf) must fail, never be skipped by a `max` that drops NaN; the record-time Swift difference is NaN-aware too (ruling 27). Owning tests: `FixtureTests.nonFiniteClassMismatchFails`, `swiftDifferenceIsNaNAware` (Task 1).
3. **A fixture that silently matches nothing.** A missing family file, a missing key, a renamed case, a case whose schedule or input changed, a silent or pass-through render, or a manifest key no test asks for must fail loudly with the command that fixes it, never pass. Owning tests: `FixtureTests.missingKeyFails`, `madeMismatchFails`, `recordRefusesSilentOrInput`, `FixtureOrphanTests` (Tasks 1, 7, 18).
4. **Record-time proof.** Every entry written in Tasks 2-7 carries the Swift-vs-C++ difference the store measured (`swiftPeakDiffDB`); an entry re-recorded later (item B) carries a `reason` and its `movedDB` instead. An entry with neither is unproven. Owning test: `FixtureBudgetTests.everyEntryIsProvenOrExplained` (Task 7, kept: it reads the manifests, not Swift).
5. **The release check really runs.** Without `GROOVY_BENCH=1` `ReleaseFidelity` passes silently (as today); with it, every case must print `RELEASE FIXTURE <key>: <dB>`, fail on a missing release fixture, and replay the `crosscheck` family (ruling 8). Owning steps: Task 7 Step 5 and Task 18 Step 5.

## Rulings (decisions the spec left to the builder; cost if wrong)

1. **Format.** One family per pair of files: `Fixtures/<family>.json` (the manifest: format version, family, and per entry `key`, `made`, `swiftPeakDiffDB`, `reason`, `movedDB`, `allowed`, `recordedFrom`, `recordedOn`, `capture` (the policy and its numbers), and each series' `name`, `frames`, `exactHash`, `offset`, `count`) and `Fixtures/<family>.f32` (raw little-endian `Float32`, bit patterns preserved, NaN payloads included). Entries sorted by key, JSON written with `.sortedKeys` and `.prettyPrinted`, the payload in entry order, so a re-record of unchanged audio is a no-op diff whatever order the tests ran in; an entry whose payload and hashes are byte-identical keeps its old `recordedFrom` (review minor). `.gitattributes` marks `Tests/GroovyBoxTests/Fixtures/*.f32 binary`. Not WAV: a WAV cannot hold the manifest, and the manifest must diff as text. (Cost: a ~100-line reader for a later Windows build.)
2. **Captured subset for the tolerance compare** (size). A series of at most 1024 frames is stored whole. Longer series store: a head of `H` frames, a stride subsample of at most `S` points over the rest (step `ceil((n - H) / S)`), a window of `W` frames starting at each event (ruling 26), and the peak |x| of every `P` frames (NaN counts as a peak of NaN). Policies: `.standard` H 128, S 320, W 64, P 512; `.small` (hostile params, block-size sweeps, NaN recovery) H 32, S 96, W 32, P 512; `.long` (release, exports) H 128, S 1024, W 64, P 4096; `.whole` (meters per block, tables). Mono (one series) when L and R are bit identical over the whole render. The full series is covered by `exactHash` (ruling 23). (Cost: on another platform, a change that stays between stride points, misses the windows and does not move a block peak is not seen there; it is seen on macOS.)
3. **Bar and comparison.** Over every captured sample and peak: both finite, `|a - b| <= 1e-6`; otherwise the non-finite class (NaN, +inf, -inf) must be equal. Absolute dB re 1.0, the engines' and the old suites' bar. (Cost: a quiet tail at -100 dB is protected only absolutely, as the old -120 dB bar did.)
4. **Loading by `#filePath`, not SwiftPM resources.** `Support/FixtureIO.swift` finds `Fixtures/` from its own `#filePath`; `Package.swift` adds `exclude: ["Fixtures"]` to the `GroovyBoxTests` target (else SwiftPM warns about unhandled files). Reasons: the record mode writes back into the source tree (a resource bundle is a copy), the release target `GroovyBoxBench` reads the same directory without a second bundle, and the Xcode project has no test target, so it never needs them. (Cost: tests must run from a checkout, which they always do.)
5. **Recording = the same tests with `GROOVY_RECORD_FIXTURES=1`.** In record mode `Fixture.expect` writes instead of comparing. In Tasks 2-7 it is handed the Swift render itself and measures the difference (ruling 27); it refuses (records an issue, writes nothing) above -120 dB. After the Swift is gone a write needs a non-empty `GROOVY_FIXTURE_REASON` and then writes only the entries that fail their check or are missing, storing `reason` and `movedDB` (ruling 30). `recordedFrom` is `git rev-parse --short HEAD` (run once per process). Writes are buffered per family in memory and flushed once at process exit (`atexit`, registered at the first record) and by `FixtureIO.flush()` (review minor). (Cost: a crashed record run writes nothing; run it again.)
6. **`made` and its hashes.** Each entry records `unit` (`delay`, `reverb`, `trackfx-lane`, `sendgate`, `delay-lane`, `reverb-lane`, `pass3`, `master-stage`, `master-chain`, `pass4`, `export`, `live`, `table`, `crosscheck`), `type`, `sampleRate`, `frames`, `blocks`, `settings` (the first adopted params), `notes` (modulation, resets, BPM changes, in words), `events` (ruling 26), `scheduleHash` (FNV-1a 64 hex of the canonical per-block schedule: frames, sorted params when adopted, sorted mod offsets, flags) and `inputHash` (FNV-1a 64 of the input samples). A compare whose `sampleRate`, `frames`, `events`, `scheduleHash` or `inputHash` differs fails as "made differently: re-record on purpose". Limitation (review minor): the `engine` family's `scheduleHash` hashes the run's description (`Run` fields and the settings its configure closure states in `notes`), not the closure's code; an edit to a configure closure that is not reflected in `notes` fails as a sound change, not as "made differently". (Cost: editing a case means re-recording it, which is the point; for `engine`, a misleading message.)
7. **What is no longer compared.** Internal probe state the old suites compared with Swift (slew currents and targets, ramped-target counts, Granular grain state, RNG words, Euclidean crossfade counters) is dropped from the cross-check; audio is fixtured, and UI-visible per-block values (compressor and limiter gain reduction) become `.whole` series. C++-only probe assertions (allocation, guards, "the C++ lane moved") stay. (Cost: an internal divergence that never reaches the output within a case goes unseen; by definition it is inaudible there.)
8. **Release fixtures are their own families** (`release-reverb`, `release-master`, `release-chain`, `release-pass4`, `release-perband`, `release-tanh`), recorded by the release build in Task 7 after its release-Swift-vs-release-C++ check, compared in release at -120 dB plus the `exactHash` (tag `macos-<arch>-release`); `release-tanh` (the portable tanh and soft-clip sweep) bit for bit, since that code is libm-free by design. Cross-check (review minor): a small debug family `crosscheck` (about 8 keys: two delays, two reverbs, two master stages, the chain, pass 4) is rendered by a self-contained driver `CrossCheckRenders.swift` (its own input LCG and direct `gdsp_*` calls), present byte-identical in both test targets (guarded as ruling 9); the debug suite records and checks it, and `ReleaseFidelityTests.releaseReplaysDebugFixtures` replays it in release against the debug fixtures (tolerance only, as the tags differ; it prints whether the exact hash also matched). (Cost: one more shared file.)
9. **The bench target reads with a copy.** `Tests/GroovyBoxBench/FixtureIO.swift` and `CrossCheckRenders.swift` are byte-identical copies of the files in `Tests/GroovyBoxTests/Support/` (precedent: `SetupPublisherSupport.swift` exists in both); `FixtureTests.benchCopiesAreIdentical` compares the bytes. `FixtureIO.swift` holds format, store, compare and record; Testing-specific glue (`Fixture.expect`) lives in a second file per target. (Cost: files kept in step, enforced.)
10. **Whole-app cases get fixtures too** (family `engine`: `.long` capture of the export mix and stems, the live renders), on top of the existing hash tests, which stay untouched. (Cost: about 0.5 MB.)
11. **Behaviour tests port through test adapters** with the deleted Swift effects' call shape (`Support/CppUnits.swift`: `CppDelay`, `CppReverb`, `CppMasterStage`, `CppSendGate`), so a port is mostly a constructor swap, and every threshold stays as it is (C++ equals Swift today, so an unchanged threshold proves the port). Tests that ran `FXProcessor.process` move to a `TrackFXChain` lane (`adopt` + `process(lane:...)`). (Cost: ~250 lines of test code mirroring the C API.)
12. **Tests of deleted Swift-only internals are deleted, not ported:** `CircularBuffer`, `SlewedLength`, `BlockRamp`, the Swift oversamplers, `EnvelopeFollower` / `envCoeff`, `ReverbPrimes`, Swift `prepare` / `EuclideanLayout`, the Swift `updateParams` concurrency tests, `TestGainEffect`'s gain. Their C++ counterparts are pinned by the unit fixtures and the C++ tests that exist. Each deletion is listed in the inventory. (Cost: unit-level tests of those Swift primitives go with them.)
13. **`MasterStage` replaces `MasterBusEffect` and the six classes as the chain's descriptor:** `final class MasterStage` with `enum Kind: Int32 { case none = 0, compressor, tape, transformer, valve, console, limiter }` (raw values `GDSP_MASTER_*`), `name`, `bypassParamKey`, `defaultBypassed`, `defaultParams`, `stageType`, stored `var bypass`, factories `.compressor()` ... `.limiter()`, `.passthrough(name:)` (kind `.none`), and `static let valveTubeCount = 5`. `MasterBusChain.effects` keeps its name and becomes `[MasterStage]`; `MasterChainUnit.init(stages:sampleRate:)`. Tests that matched `$0 is BusCompressor` match `$0.kind == .compressor`; tests that read Swift stage fields read `adoptedConfigForTesting.params` / `.c.params`. **Deferred (review minor):** `applyAdoptedBypass` writes `bypass` on the audio thread while the UI thread may read `effects[i].bypass`, a data race that exists today with the Swift classes and is kept as is; the alternative (descriptors as a struct, the bypass held only in `Config.bypass` and the C++ bus) is left for a later item. (Cost: a rename sweep over ~10 test files now; the race stays until that item.)
14. **`FXState` stays as the UI-side controls carrier** (`TrackFXUIState.toFXState`, `setTrackFX(state:)`), losing its audio-state fields (`crushHoldL/R`, `crushCounter`, `stutterBufferL/R`, `stutterCaptureCount`, `stutterPos`, `stutterCaptured`); `FXProcessor` keeps `filterParams(controls:modulation:)` (live: `FilterBank.primeTracks`, `ExportSnapshot`) and loses `applyCrush`, `applyStutter`, `process`; `filterParams(state:modulation:)`, `filterNorms` and `DelayDivision.modulatedMs` had no app caller once the C++ ran them, so they moved to test support (`Tests/GroovyBoxTests/Support/FXTestReference.swift`), where the tests that compare the C++ against them still call them; `FXAudioSnapshot` loses `init(_ s: FXState)`. (Cost: tests that set those fields change; the compiler finds them. Bonus: `toFXState` no longer allocates two stutter buffers.)
15. **Primitive pruning rule:** a Swift DSP symbol is deleted only when no file under `Sources/` other than the deleted FX references it (grep, Task 16 Step 4). `BiquadFilter` is kept whole. Deleted: `BlockRamp`, `SlewedLength`, `CircularBuffer`, `ReverbPrimes`, `WaveshaperOversampler2x/4x`, `PortableTanh`, `MasterLegacy`, `EnvelopeFollower`, `envCoeff`; the `warmAudioThreadGlobals` lines that touched `ReverbPrimes` and `WaveshaperOversampler2x.taps` go with them. (Cost: none at runtime.)
16. **Names.** `Support/{TrackFX,Delay,Reverb,Master}Fidelity.swift` become `Support/{TrackFX,Delay,Reverb,Master}Render.swift` (enums `TrackFXRender` ...); `*FidelityTests.swift` become `*FixtureTests.swift` with suites named "... fixtures"; `Tests/GroovyBoxBench/ReleaseFidelityTests.swift` keeps its name so the gate's `--filter "StreamingBenchmark|ReleaseFidelity"` is unchanged. (Cost: churn, mechanical.)
17. **Perturbation proof (bar), one per family** (`trackfx`, `sendgate`, `delay`, `delay-lane`, `reverb`, `reverb-lane`, `pass3`, `master-stage`, `master-chain`, `pass4`, `engine`, `crosscheck`, `release`): the family's first entry re-rendered in C++, then checked with `FixtureIO.check` (a) with 1e-5 added to every sample: fails, reported `-100 +- 0.5` dB; (b) with 3.16e-7 (-130 dB) added, under a foreign platform tag (`FixtureIO.withPlatform("other")`, so only the tolerance applies): passes. (Cost: none.)
18. **Size budget** (estimate, ruling 2 policies with the 512-frame peaks): about 560 `.standard` cases x ~4.9 KB (512 captured frames per channel plus ~100 block peaks) = 2.75 MB; about 760 `.small` cases x ~1.15 KB = 0.87 MB; `engine` ~0.5 MB (stems are 16 series); release ~40 cases x ~12 KB = 0.5 MB; `crosscheck` ~0.05 MB; manifests ~0.6 MB of text (with the per-series `exactHash`). **Total about 5.3 MB** (was 4.85 MB before the review; the 512-frame peaks add ~0.65 MB, the stride cut from 384 to 320 saves ~0.3 MB). Per-family caps: trackfx + sendgate 0.3, delay 0.75, delay-lane 0.2, reverb 1.2, reverb-lane 0.25, master-stage 1.2, master-chain + pass3 + pass4 0.3, engine 0.5, release 0.5, crosscheck 0.05 (MB, both files). A family more than 25 % over its cap first moves its `P` to 1024, then shrinks `S`, never its cases; the choice is recorded in each entry's `capture`. `FixtureBudgetTests` enforces the 6 MB total and prints each family's bytes. (Cost: if the case count is far off, Task 7 shrinks and re-records, still before any deletion.)
19. **Keys:** `"<testFunction>/<case>"`, the case an explicit stable label (the parameterized index for the extremes lists, since `made` catches a reordered list), sanitised to `[A-Za-z0-9._/-]`. A key written twice in one record run is an issue (in-process set under the store's lock). (Cost: none.)
20. **No C API or ABI change.** The standalone `gdsp_sendgate_*` API stays (the send-gate tests use it). `GroovyDSP.h` comments that say a Swift effect "stays as the reference" or mention `referenceMode` are rewritten to name the fixtures. In `.cpp` / `.h` files, comments that claim an ongoing obligation ("must match the Swift X bit for bit") are rewritten; historical "ported from" notes stay. (Cost: stale history notes, harmless.)
21. **`HashPin`:** the nine `HashPin.expectLegacyDifference(... legacy: HashPin.legacy { ... })` calls (they measured the re-records of FX to C++ item 4 against the deleted seam) are deleted with the seam; each test's own current-hash `#expect` stays byte for byte. `Support/HashPin.swift` is deleted if nothing else uses it afterwards. (Cost: the re-record history lives on in the item-4 commits.)
22. **`PitchShiftDelay.maxFeedback`** (read by `ModTarget.swift:244`) becomes `ModTarget.pitchMaxFeedback = 1.2`, pinned by the existing `PitchShiftRunawayTests` "the C++ cap is 1.2" test. Soft-clip references in tests (`PortableTanh.tanh`) become `gdsp_portable_tanh` (the same function, golden-pinned). (Cost: none.)
23. **Full-series exact hash on the recording platform (review C1.1).** Each series stores `exactHash` (FNV-1a 64 over the bit patterns of every frame) and each entry `recordedOn`, the platform tag `macos-<arm64|x86_64>-<debug|release>` (suffix `-onone` when `GROOVY_ONONE=1` is in the environment). When the running tag equals `recordedOn`, a hash mismatch fails even if the subset passes, reported as "changed outside the captured points; subset peak X dB"; on any other tag only the tolerance applies (the user's portability decision stands). So on macOS the fixtures are as strict as today's every-sample identity. (Cost: a C++ compiler or libm update on macOS that moves a last bit fails every touched case; the message says it is outside the subset and how big, and a deliberate re-record with a reason fixes it.)
24. **Second proof per family: one sample outside the capture (review C1.2).** `...SingleSampleProof`: re-render the family's first long entry, add 1e-5 to one frame that is not a captured point (`FixtureIO.uncapturedFrame(entry:)` picks the first such frame after the head), check under the recording tag: fails with "changed outside the captured points". (Cost: none.)
25. **Whole-render dump for item B (review C1.3).** `GROOVY_FIXTURE_DUMP=<dir>` makes every `Fixture.expect` also write the whole series of the current render to `<dir>/<family>/<key>.f32` plus `<key>.json` (the `made` block), never under `Tests/`; item B dumps before and after a change and measures the true full-render difference. Not committed. (Cost: none.)
26. **Events come from the block list (review C1.4).** The shared `TrackFXRender.made(unit:type:sampleRate:blocks:input:notes:)` (and its `engine` counterpart from the run's edit list) derives `events` itself: the first frame of every block that adopts params, resets, switches type, changes bypass or send, changes BPM, carries a NaN, or whose mod offsets differ from the previous block's. No caller passes events. Above the policy's window budget (8 x `W` frames of events) every event is kept and `W` shrinks to `floor(8 W / count)`; below 8 frames per window the record fails with "too many events for <key>: split the case or pass capture: .whole". Never dropped silently. (Cost: busy cases get shorter windows.)
27. **The record-time difference is measured by the store, not passed in (review I2).** In Phase 1 `Fixture.expect` takes `swift: (l: [Float], r: [Float])?` (and `swiftExtra:` for extra series); it computes the full-series NaN-aware peak difference itself (non-finite class mismatch = +inf dB) and stores it as `swiftPeakDiffDB`. Task 13 removes the parameter. (Cost: none.)
28. **Silent and pass-through renders are refused (review I4).** Record refuses a render whose series are all zero, or (when the caller passes `input:`) bit-equal to the input, unless the case passes `allow: .silent("<label>")` or `.equalsInput("<label>")` (stored as `allowed`); `FixtureBudgetTests.allowedKeysArePinned` holds the literal list of allowed keys with their labels. (Cost: the list must be kept by hand; that is its purpose.)
29. **Orphans are found (review I5).** `GROOVY_FIXTURE_AUDIT=<file>` makes every `Fixture.expect` append its `<family>/<key>` to `<file>` (under the store lock); `FixtureOrphanTests.noOrphans` runs only when `GROOVY_FIXTURE_AUDIT_CHECK=<file>` is set and fails on every manifest key of a debug family that the file does not contain (release families: the same in a release run). Run in Task 7 and Task 18. (Cost: two commands instead of one.)
30. **Reason mode writes only what moved (review I3).** With `GROOVY_FIXTURE_REASON`, record first checks each case; a passing case is left untouched, a failing or missing one is written with `reason` and `movedDB` (the measured difference against the old entry, nil for a new key). Not used in this item (the fixtures are frozen after Task 7). (Cost: none.)
31. **The PITCH bench case calls `gdsp_delay_*` directly (review I8).** `StreamingBenchmarkTests` (828) builds its six PITCH instances with `gdsp_delay_create(GDSP_DELAY_PITCH, sr)` and drives update / process itself (no adapter: the bench target has none). The harness change is neutral: both the old and the new harness end in `gdsp_pitchshift_process`, and the old harness at `7696f544` measures the same means (0.0569 / 0.0854 ms). Task 9 re-measured the baseline constant from three release runs ("As built"); the new constant absorbs drift that predates this item (6-9 % since v0.9, which goes to the PITCH CPU queue item), not a cost of the harness. Task 18 compares the PITCH case like every other case: this branch against the old harness at base. (Cost: none.)
32. **xcodegen after every source-file change (review I7):** Task 15 (new `MasterStage.swift`, deleted `MasterBusEffect.swift`) and Task 16 (deleted FX) both run `xcodegen generate` and commit the project. (Cost: none.)
33. **Task split (review I6).** Behaviour ports: Task 8 delay and reverb; Task 9 send gate, track FX (incl. `FilterIntegrationTests`, `ModOffsetTableTests`) and the bench; Task 10 master. Dropping the Swift half: Task 11 the unit suites (track FX, send gate, delay, reverb and their lanes); Task 12 master stage, chain, pass 3, pass 4; Task 13 the engine family, seams, `HashPin`, soft-clip references, the release suite and the groovy-verify wording. (Cost: none.)
34. **Docs in Task 17 also cover** CLAUDE.md's `FXSendGate.target` sentence (the Swift gate is gone; the C++ lane's send target replaces it) and "Once a chain has adopted its effects, change their bypass and params only through `MasterBusChain`" (now: the descriptors' bypass and the chain's params, only through `MasterBusChain`) (review minor). (Cost: none.)
35. **Lean capture and compact manifests (coordinator, 2026-12-13, replaces the numbers of rulings 2 and 18 and the 6 MB cap).** Measured in Task 2: trackfx + sendgate at the ruling-2 policies came to 0.91 MB (cap 0.3), and the unit suites render about 2,600 C++ cases (delay 796, reverb 854, master stage 955; the plan assumed about 1,320 overall), projecting 17 MB of payload at `.standard` and over 7 MB even at `.small`, plus about 1.6 KB of pretty-printed manifest per entry. The exact full-series hash (ruling 23) keeps every-sample strength on the recording Mac, so the stored subset only carries the portable tolerance check and the size of a change. Policies now: `.standard` H 32, S 64, W 8, P 2048; `.small` H 16, S 32, W 8, P 2048; `.long` H 32, S 256, W 8, P 4096; `.whole` unchanged; a series of at most 1024 frames is still stored whole. Manifests are written with `.sortedKeys` only (no pretty printing); `made.settings` and `made.notes` are not stored (the schedule hash pins them; the dump of ruling 25 still writes them). Hard cap 10 MB (`FixtureBudgetTests`); per-family caps of ruling 18 scaled by 10 / 6 (trackfx + sendgate 0.5, delay 1.25, delay-lane 0.33, reverb 2.0, reverb-lane 0.42, master-stage 2.0, master-chain + pass3 + pass4 0.5, engine 0.83, release 0.83, crosscheck 0.08 MB). No case is dropped. If the projection after Task 4 exceeds 10 MB, stop and report before Task 5. (Cost: on another platform a change is seen only at about 100 captured points plus a peak per 2048 frames; on this Mac nothing is lost.)
36. **Events never refuse a case (coordinator, replaces the refusal of ruling 26).** Every event is kept with a window of `max(8, floor(8 W / count))` frames (with the default W of 8: always 8 frames). `FixtureTests.eventsBeyondBudgetShrinkWindows` pins it. (Cost: busy cases, such as per-block modulation with 160 events, capture only 8 frames after each event; the exact hash covers the rest on this Mac.)
37. **Multi-lane cases keep the lanes as hash-only series (coordinator).** `Fixture.expect(hashOnly:)` stores a series as its exact hash only (`FixtureSeries.hashOnly`, no captured points), checked on the recording platform only; elsewhere it is skipped. `TrackFXChainTests.processTracksReferenceAgrees` captures the master sum and the meter peaks and keeps the six (or four) lanes as hash-only. Lost on a foreign platform: the per-lane bit identity the old test asserted (and any check of a masked lane, which is not in the master sum); on this Mac every lane is still pinned exactly. (Cost: as said.)
38. **Small API additions (builder, Task 1).** `FixtureIO.record` takes `input:` (the pass-through refusal of ruling 28 is decided in the store, so it is testable without Swift Testing); `Fixture.evaluate` returns the problems `expect` records; task-local overrides `withRevision`, `Fixture.$recordingOverride`, `$dumpOverride`, `$auditOverride` serve the store tests only; `FixtureIO.forget(directory:)`; keys are sanitised with every other character becoming `_` and runs collapsed. The proofs of rulings 17 and 24 live in `Support/FixtureProof.swift`; the single-sample proof picks the first uncaptured frame whose sample is not within 1e-4 of its block peak (a change of the block maximum would fail the subset instead), and runs under the entry's own tag. `FixtureBudgetTests.allowedKeysArePinned` is added in Task 2 (the first family with allowed keys), not Task 7. (Cost: none.)
39. **Long tables are captured `.standard`; silent input (builder, Task 4).** The Modal mode-gain pin (about 1.4 M floats per rate) and the Diffusion MOD sine (400,001 floats) cannot be `.whole` within ruling 35's cap; they are stored as `.standard` series, and their exact hash pins every value on the recording platform. The short tables (Spring drive makeup and rotation, Modal ratios, Waveguide pairRoot) stay `.whole`; a Double table (pairRoot) is stored as its `Float` (`l`) and the residual `Double - Float` (`r`). A render that is silent because its input is silent needs only `.silent` (the store skips the equals-input refusal for a silent render). Sweep cases that adopt params every block keep an 8-frame window per event (ruling 36): `diffusionCutSweep` (4,001 events), `granularFractionalPitchSweep` (2,401) and `springBounceSweepThroughProcess` (1,001) cost about 480 KB of the reverb family together. (Cost: on another platform those tables are checked at about 100 points plus block peaks; the reverb family lands at 2.02 MB against its rescaled 2.0 MB cap, within ruling 18's 25 %.)
40. **Master bus fixtures (builder, Task 5).**
    - **Tape LCG words:** stored as their 16-bit halves, two exact integers per word, not as `Float(bitPattern:)`. A bit-pattern float can be a NaN or a denormal, where the -120 dB compare is not exact; a halves difference of 1 always fails.
    - **Chain schedules:** a chain's schedule records the chain's latest config (stage types, bypass, reset counts, chainGen, merged params) at block 0 and after every publish, and the step length as the continuous key.
    - **Pass 3:** stores the master sum and the peaks of the processed lanes only (`trackCount`); the lanes are hash-only (ruling 37). The NaN case stores every peak except the NaN lane's NaN-block peak (71 of 72), which differs from Swift's by design; the test checks that one itself (review of Tasks 5-6).
    - **Pass 4:** stores the device output pair (the master when `out` is NULL), the two peaks and the two meters per block. The two NaN cases (`peaksIgnoreNaN`, `processPass4NaN`) store the same; on the Swift side the NaN block's left peak is taken from the C++ side (ruling 16). Their schedule flags the NaN block, so it gets an event window. The same applies to `MasterFidelity.Block.nan` in the stage non-finite runs (review of Tasks 5-6).
    - **Unit readout:** the second half of `compressorGainReductionMatches` (a NONE, COMP, COMP unit) stores its 8 blocks and the `gdsp_master_unit_gain_reduction` readouts as `gr`.
    - **Explicit function names:** `consoleSlewKnee` and `dynamicsBypassReset` pass `function:` explicitly, so their keys carry the test name rather than the nested helper's (`run/`, `make/`).
    - **Allow labels:** a stage case whose check is `identity` gets `.equalsInput("a passthrough by design")`.
    - **Hostile labels:** a hostile run repeated from other defaults carries a tag in its label.
    - **No fixture:**
      - `MasterBusTests` "Bypassed effect is skipped" runs a Swift test double.
      - `pointerPathEqualsArrayPath` compares two paths of the same side.
      - `processPass4ReferenceLane` puts a Swift lane on the C++ side.
      - `compressorNYMix`'s wet render and `consoleSlewKnee`'s slew-disabled render are Swift only.
      - `switchToReferenceAfterAdoption` and `switchToCppAfterAdoption` (review of Tasks 5-6): their second side is a Swift render in the first test, and both sides are C++ in the second. `expectAgree` records only a reference-mode first side against a C++ second side. Both entries were dropped; the switch behaviour is covered by the tests' own equality and the `master-chain` fixtures of both paths.
    - (Cost: the chunked pointer path's C++ output is pinned only by its equality to the array path, which the `master-chain` fixtures pin.)
41. **Engine fixtures (builder, Task 6).**
    - **Exports:** an export's schedule is one block holding the run's description (`Run.fixtureDescription` plus the case name, and the file count). An export has no live edits, so it has no events, and a song's row changes are not events.
    - **Stems:** a stem export stores the stems' sum, with each stem as its exact hash only (ruling 37).
    - **Live renders:** each live script records its own `FixtureSchedule` while it renders: one block per callback, each edit a flag. The old signatures wrap the recording ones.
    - **Not covered:**
      - The C++-only twin renders (FX off, held BPM, analog off) get no fixture.
      - The legacy seam tests (`legacyGateDifference`, `legacyMasterDifference`) get no fixture; Task 12 deletes them.
    - (Cost: a change confined to one stem that the sum cancels is seen only on the recording platform. A song's row change is captured only by the `.long` stride and the block peaks, not by a window.)
42. **Fixture store review fixes (builder, after Task 6).**
    - **Recording platform:** a re-record whose hashes and payload are unchanged keeps the entry's `recordedFrom` and takes the running tag as `recordedOn`, so a foreign tag can be repaired (review of Tasks 5-6 changed this from keeping `recordedOn`). `GROOVY_ONONE` builds refuse to record. `FixtureBudgetTests` checks that every debug entry is `macos-arm64-debug` and every `release-*` entry ends in `-release`. `FixtureProof.singleSample` expects the running tag to equal the entry's unless `GROOVY_ONONE=1`.
    - **Silent and pass-through refusals:** these look at the audio channels only (`audioCount`), never at extras. A single dead channel is refused too, unless the entry carries `allow: .silent`. The pass-through check is per channel (review of Tasks 5-6): one channel equal to its input beside a processed one is refused unless the entry carries `allow: .equalsInput`. A mono series stands for both channels, on either side.
    - **Unreadable manifests:** a manifest that does not decode, or has another format version, fails every check of its family with a "restore it from git" message, and a record run refuses to write over it.
    - **Store hygiene:**
      - A missing or short `.f32` fails every check of its family with a clear message.
      - Manifests are written one entry per line; the JSON is the same.
      - `made.unit` and `made.type` are part of "made differently".
      - A refused record frees its key for a retry in the same run.
      - The atexit flush reports errors on stderr.
    - **Per-family caps:** ruling 35's per-family caps are enforced in `FixtureBudgetTests` with ruling 18's 25 % margin. The cap is per group: `trackfx` with `sendgate`, and `master-chain` with `pass3` and `pass4`. A family with no cap fails the test.
    - (Cost: a release fixture recorded on another release tag would still pass the suffix check. The cap margin lets a family grow 25 % before the test notices.)
43. **Track FX chain schedules are recorded, not restated (builder, review of Tasks 1-4, ruling 26).**
    - `TrackFXChainTests` records each schedule with a `ScheduleLog` while the C++ chain renders. The log holds the configure, params, send, settle, republish and clearTails calls, with their actual params. The test stores the input it actually fed, including the zeroed tails in `renderReverbs` and `renderPass3`.
    - `renderDelays`, `renderReverbs` and `renderPass3` return their log and input. The hand-built `uniformSchedule` and `fixtureSchedule` helpers are gone.
    - The 26 re-recorded `trackfx` entries changed only `scheduleHash` and `inputHash`; their hashes and payloads are unchanged.
    - (Cost: the reference side of each comparison is not logged; it runs the same calls by construction.)
44. **Release and cross-check fixtures (builder, Task 7).**
    - **No events:** release entries list no events. The per-block param draws (up to 19,905 adoptions in one Modal case) would turn the 8-frame event windows into most of the store. The `.long` stride, the 4096-frame block peaks and the exact hash on `macos-arm64-release` cover the render.
    - **The schedule hash** covers each block's frames, the params as applied (sorted), the mod offsets and the flags (reset, modulate, step size). For the chain and pass 4 it also covers the canonical config at each change.
    - **Meters:** gain-reduction meters are stored as `gr` extras for the Compressor and Limiter stage cases, the chain and pass 4; pass 4 also stores its per-block peaks. The non-finite cases store no meter, because a NaN meter reading differs by design (ruling 16).
    - **`release-tanh`:** the golden inputs and the specials are stored `.whole`. The scalar sweep (about 22 M values; about 90 MB whole) and the exp sweep are stored `.long`. Left is `gdsp_portable_tanh`, right is `gdsp_soft_clip` of the same values; exp is mono. Bit-for-bit holds through the exact hash on the release platform.
    - **Shared files:** `FixtureProof.swift` is copied byte for byte into the Bench target, guarded by `FixtureTests.benchCopiesAreIdentical`.
    - **Release proofs:** they re-render `reverbs/44100/Plate` unstored and skip in record mode.
    - **Release orphans:** `ReleaseFixtureOrphanTests` runs only under `GROOVY_BENCH=1` with `GROOVY_FIXTURE_AUDIT_CHECK` set, and checks only the `release-*` families.
    - **Measured:**
      - All 217 release entries and the 8 cross-check replays are at -inf dB with the exact hash matching.
      - Release families total 816,683 bytes (cap 0.83 MB); crosscheck is 12,395 bytes; all fixtures total 6,492,727 bytes.
    - (Cost: on a foreign platform a release change between stride points that moves no block peak goes unseen there. The tanh sweeps are bit-for-bit only on the release Mac.)
45. **Fixtures frozen (coordinator's go, after Task 7).** The Task 7 content (98858f11) was followed by two review-fix commits that changed fixtures before the go, so the freeze point is their last commit, `aac76fcd`. From here `git diff --stat aac76fcd HEAD -- Tests/GroovyBoxTests/Fixtures` must be empty at the end of every task; Task 18 Step 2 checks it once more. A fixture that goes red in Tasks 8-17 stops the build and is reported; it is never re-recorded. (Cost: a port bug that a re-record would hide costs a stop instead.)
46. **Delay and reverb behaviour ports (builder, Task 8).**
    - **Adapters:** `CppDelay` and `CppReverb` pass a NULL modulation row when the last row was nil or all zero. `ModulationGoldenTests` drives `gdsp_*_modulate` directly, and checks that the zero row and the NULL row render the same pre-migration fingerprint.
    - **Processor passthrough tests:** "type 0 is passthrough" for `DelayProcessor` and `ReverbProcessor` now runs on a `TrackFXChain` lane of type 0. `bindingSurvivesTypeSwitch` runs on a lane through `updateType`.
    - **Constants read from C++ pins:**
      - `PitchShiftDelay.maxFeedback == 1.2` is read through `gdsp_fx_knob_typed(GDSP_MODTARGET_DL_FEEDBACK, GDSP_DELAY_PITCH, ...)`.
      - `SpringReverb.driveMakeup(1.2) == 1` is read through `gdsp_reverb_spring_drive_makeup`.
      - `SlewedLength.maxStepPerSample` becomes a local 0.5, the value of C++ `Slew::kMaxStep`.
    - **Deleted beyond the inventory:**
      - "Diffusion per-comb modulation phases": it read a Swift test hook, and the C++ probe has no per-comb phase. The reverb fixtures at MOD > 0 pin it.
      - "a sample-rate change snaps the slews" (A14): a C++ unit renders at the rate it was created for, and the lane asserts the rate never changes, so there is no in-place rate change to port.
    - (Cost: the comb-phase independence and the rate-change snap are no longer tested on their own.)
47. **Master-stage behaviour ports (builder, Task 10).**
    - **Bypass tests:** the single-stage "bypass is passthrough" tests run through a one-stage C++ `MasterBusChain`, because the C++ stage has no bypass of its own; the bus skips a bypassed stage.
    - **The rebuild-while-playing test** reads the adopted C config's threshold and the adopted unit's identity, where it used to read Swift stage fields.
    - **`masterBusChainSurvivesRace` is kept.** It drives the live `MasterBusChain`; the Swift classes in it are descriptors only. Only `compressorSurvivesRace`, the Swift-stage concurrency test, is deleted.
    - **Also deleted:** `ValveHarmonicsTests.valveGroupDelayMatchesHardcode`, a Swift-internal latency constant with no C++ pin. Its effect is still tested by `valveDelayCompensatedAtDefaultMix` on C++.
    - **Exp accuracy:** the 2-ulp exp check of the deleted `portableTanhMatchesCpp` now runs on `gdsp_portable_exp`, as `portableExpAccuracy`.
    - **Left for Task 12:** the reference-mode cases of `MasterBusTests` (`bypassedEffectSkipped`, and the `reference: true` cases of `pointerPathEqualsArrayPath` / `pointerPathDoesNotAllocate`).
    - **Left for Task 13:** the `PortableTanh` soft-clip expectations in the export suites.
    - **Restored and ported after the review (Tasks 8-10 review fixes):**
      - `PortableTanhTests.compressorNYMixFormula` runs on `CppMasterStage.compressor()`: MIX 0.25, the output equals `dry * (1 - m) + wet * m` bit for bit. A dry / wet swap in `MasterCompressor.cpp` makes it fail (44055 samples off).
      - `WaveshaperOversamplerTests` keeps its 4x halves on `gdsp_master_os4x_run`: identity at unity gain, identity without distortion, and the curve-1 drive-12 fold below -38 dB.
      - `FXTests.crushReduces` runs on a `TrackFXChain` lane.
      - `rebuildWhilePlayingKeepsParams` also checks the new unit's compressor against a `CppMasterStage` at -24 dB, bit for bit on gain reduction.
    - (Cost: the "4x beats 2x by 10 dB" comparison goes, because the C API has no 2x seam; the 2x path is pinned by the master-stage fixtures.)
48. **Unit suites without the Swift half (builder, Task 11).**
    - **Suites renamed:** `*FidelityTests` become `*FixtureTests` and the `Support/*Fidelity.swift` files become `*Render.swift` (ruling 16). Test function names and labels are unchanged, so every fixture key is too.
    - **Oracle-only checks become golden pins.** Five delay tests (`pitchLongest`, `euclidLongest`, `bbdLongest`, `perBandLongest`, `waveguideLongest`) and `fdnPredelaySamples` compared a C++ sample count with the Swift effect's, with no fixture. Each now pins the C++ values for the same 20 (21) seeded inputs, taken while C++ still equalled Swift. (Cost if wrong: none; a pin is as strong as the comparison it replaces.)
    - **Deleted:** `TrackFXChainTests.referenceModeOffDropsTheSwiftStates`, which tests the reference mode itself.
    - **Inputs moved to C++:** the delay lane's gated input is built with `gdsp_sendgate_*` instead of `FXSendGate`, and Modal's mode sets come from `gdsp_reverb_modal_ratios`. Their fixtures still match, so each input is bit-identical.
    - **Left for Task 13:** `CrossCheckFixtureTests` keeps local copies of the Swift delay and reverb render loops.
49. **Master suites without the Swift half (builder, Task 12).**
    - **Suites renamed:** `Master*`, `Pass3` and `Pass4` follow ruling 16; `Support/MasterFidelity.swift` becomes `MasterRender.swift`.
    - **Peak checks** that compared with the Swift render now check each block's peak against `vDSP_maxmgv` over the C++ output itself.
    - **Deleted, because they test the reference mode or a Swift copy:**
      - `MasterBusTests.bypassedEffectSkipped`, and the `reference: true` cases of `pointerPathEqualsArrayPath` / `pointerPathDoesNotAllocate`.
      - `Pass4FixtureTests.referencePass4EqualsFrozenCallback`, with `frozenCallbackPass4`, and `swiftPass3`.
      - `MasterBusChainCppTests.processPass4ReferenceLane`, `switchToReferenceAfterAdoption` and `switchToCppAfterAdoption`.
    - **Witnesses dropped, with no C++ counterpart:** the Transformer `fluxOverKnee` sample count, and Console's "slew 1.0 equals the slew-disabled render". The renders stay fixture-pinned. (Cost if wrong: a change to those internals shows only as a fixture miss, not a named failure.)
    - **`CppMasterStage.defaultParams`** still reads a Swift stage instance's `defaultParams`, built as a descriptor and never rendered; the C API has no master default table. (Cost: Task 15 must keep the descriptors' defaults, or move them to a static table.)
50. **Engine family, seams and release without the Swift half (builder, Task 13).**
    - **Engine family:** the live and export tests that compared the C++ rig with a reference-mode rig now check the C++ render against its `engine` fixture only. Each test's own current-hash `#expect` is unchanged.
    - **Deleted:** `HandoffIdentityTests.legacyGateDifference` and `legacyMasterDifference`, which measured the deleted seams. The nine `HashPin.expectLegacyDifference` calls go too (ruling 21), and so does `Support/HashPin.swift`.
    - **Soft clip:** `PortableTanh.tanh` becomes `gdsp_portable_tanh`.
    - **Fixture API:** `Fixture.expect` loses `swift:` / `swiftExtra:` in both targets (ruling 27). Recording no longer compares with a Swift render: a new entry needs `GROOVY_FIXTURE_REASON`, and it still refuses silent, dead-channel and input-equal renders. The stored `swiftPeakDiffDB` field stays, because the frozen manifests carry it. `FixtureTests.recordRefusesUnproven` is adapted, and its Swift-measured cases are deleted.
    - **Release:** `ReleaseFidelityTests` checks each case against its release fixture only. Its output is the `RELEASE FIXTURE` line, and groovy-verify step 6 says so.
    - (Cost if wrong: a fixture recorded from now on is not checked against Swift. Nothing is recorded after the freeze.)
51. **Reference mode and seams out of the sources (builder, Task 14).**
    - **One test touched:** `MasterBusPersistenceTests.tubeChoiceIsSaved` read `ValveAmplifier.tubeIndex`, which `adoptPending` no longer writes. It now reads the C++ stage probe (`preset == 3`; the default is 0), the stage that actually plays. (Cost if wrong: one line.)
    - **Comments outside the file list reworded:** `DelayEffect`, `ReverbEffect` and `FXState` mentioned `referenceMode`; the first two go in Task 16. `GroovyDSP.h:971` keeps its `referenceMode` comment for Task 17 (ruling 20).
    - **Kept:** `BusCompressor.thresholdForTesting` is not a seam and goes with the file in Task 16.
    - `MasterBusChain.process(leftPointer:)` chunks by `GDSP_MAX_FRAMES` directly, now that the Swift scratch pair is gone.
52. **`MasterStage` descriptors (builder, Task 15).**
    - **Defaults:** the six `defaultParams` literals are copied character for character into `MasterStage`. `CppMasterStage.defaultParams` and `MasterRender.descriptor` read them there, which settles ruling 49's open point.
    - **Rate:** the `creationSampleRate` debug assert in `MasterBusChain.effects`' setter goes, because a descriptor has no rate; the unit is still built at the chain's rate. The test helpers' unused `sampleRate` parameters go with it.
    - **`TestGainEffect` is gone:** every use had gain 1 and read only stage type 0, so `.passthrough(name:)` replaces it and no test changes what it asserts.
    - **`Kind.none`** keeps the name ruling 13 gives it. A switch on an optional `Kind` uses `default:` for it. (Cost if wrong: a future optional switch must spell `MasterStage.Kind.none?`.)
    - **Labels kept:** test labels that name the Swift classes (for example "TapeMachine bypass is passthrough") stay as they are, because labels can be fixture keys. (Cost: a cosmetic rename later, checked against the keys.)
53. **Swift FX deleted (builder, Task 16).**
    - **Files:** 26 files are deleted, the full "Sources deleted" list less `MasterBusEffect.swift`, which went in Task 15. Nothing needed moving: `DelayConfig`, `ReverbConfig`, `EuclideanLayout`, `LRCrossover` and `PerBandBank` had no live users.
    - **Tests:**
      - `FXTests.applyControlsStutterReset` is deleted. It checked the Swift stutter fields, which are gone; the C++ reset on a LEN adoption (`gdsp_fx_adopt_controls`) is pinned by `TrackFXChainTests.stutterResetsOnNewLen`: the same LEN keeps the lane's stutter state, another LEN zeroes it (capture count, position, captured flag).
      - `PitchShiftRunawayTests.capIsOnePointTwo` now also pins `ModTarget.pitchMaxFeedback`.
      - `FXAudioSnapshot`'s positions default to 0 / false.
    - **Pruning proof, as run:**
      - `SplitMix64` lives in `DSP/LFO.swift` and `LFOPreview.swift`, which are outside the three folders the Step 4 grep names. It is live and stays.
      - `EnvelopeFollower`, `envCoeff` and `PortableTanh.h` are also C++ names (`Master.h`, `MasterTransformer.cpp`, `MasterValve.cpp`), so the deleted-symbol grep is empty for Swift only.
      - The C++ comments that name the Swift classes go to Task 17 (ruling 20).
    - **Comments:** Swift comments that named the deleted classes (DelayParams, ReverbParams, TrackDelay, TrackReverb, DelaySection, OfflineRender, ModTarget) are reworded here, not in Task 17.
    - **Xcode:** the build uses the `GroovyBox` scheme (Debug, no signing) and succeeds.
54. **Final review wave (builder, after Task 18).**
    - **`BiquadFilter`:** it is no longer kept whole, which revises ruling 15.
      - `updateCoefficients(from:)` had no caller and is deleted.
      - `highShelf` moves to `Tests/GroovyBoxTests/Support/BiquadTestSupport.swift`, writing the coefficients through a debug-only setter on `coefficientsForTesting`.
      - `BiquadFilter.peak` is also test-only now but stays. (Cost: one dead factory in Sources.)
    - **Comparer:** `FixtureCompareTests` compares two `GROOVY_FIXTURE_DUMP` directories when `GROOVY_FIXTURE_COMPARE=<dirA>:<dirB>` is set. It prints the full-render peak dB per key and, per family, the count, the max and the keys above -60 dB. It lives in the debug target only. (Cost: release dumps need it moved.)
    - **Debug proofs** skip in a record run (`!Fixture.recording`), as the release proofs do.
    - **Bench copy:** `Tests/GroovyBoxBench/Fixture.swift` is byte-identical to its twin and guarded by `benchCopiesAreIdentical`.

## Inventory

Line counts at `48be1b3c`.

### Sources deleted (26 files, 7,562 lines)

`Sources/GroovyBox/DSP/`: `BBDDelay.swift` 483, `BlockRamp.swift` 105, `BusCompressor.swift` 213, `BusLimiter.swift` 160, `ConsoleBusAccumulation.swift` 329, `DelayEffect.swift` 291 (`DelayEffect`, `DelayConfig`, `DelayProcessor`), `DiffusionReverb.swift` 385, `DSPCircularBuffer.swift` 38, `EuclideanDelay.swift` 614 (with `EuclideanLayout`), `FDNReverb.swift` 382, `FXSendGate.swift` 324 (with the `legacyVDSPForTesting` seam), `GranularReverb.swift` 282, `MasterBusEffect.swift` 50 (replaced by `MasterStage.swift`), `ModalReverb.swift` 333, `PerBandDelay.swift` 460, `PitchShiftDelay.swift` 152, `PlateReverb.swift` 333, `PortableTanh.swift` 99 (with `MasterLegacy`), `ReverbEffect.swift` 238 (`ReverbEffect`, `ReverbConfig`, `ReverbProcessor`), `ReverbPrimes.swift` 23, `SlewedLength.swift` 37, `SpringReverb.swift` 432, `TapeMachine.swift` 414, `TransformerSaturation.swift` 378, `ValveAmplifier.swift` 330, `WaveguideDelay.swift` 451, `WaveshaperOversampler.swift` 226.

### Sources edited

| File (lines) | Change |
|---|---|
| `DSP/MasterBusChain.swift` (580) | `referenceMode`, `legacyAppleForTesting`, `renderedForTesting`, the Swift scratch pair, `applyAdopted` (Swift full adoption), every `if referenceMode` branch (adopt, `process`, `processPass4`, the two gain-reduction readers), the `vvtanhf` soft clip; `Config.effects: [MasterStage]` (ruling 13) |
| `DSP/MasterChainUnit.swift` (52) | `init(stages: [MasterStage], sampleRate:)` |
| `DSP/DSPEnvelope.swift` (55) | delete `EnvelopeFollower` (line 20), `envCoeff` (line 34) |
| `DSP/DelayParams.swift` (86), `DSP/ReverbParams.swift` (64), `DSP/MasterParams.swift` (67) | comments that point at the deleted Swift `updateParams` now name the C++ unit |
| `Sequencer/FXState.swift` (378) | ruling 14 |
| `Sequencer/TrackFXChain.swift` (370) | `referenceMode`, `reference`, scratch pair, `ensureScratch` / `withScratch`, the reference branches of `process`, `processTracks`, `probe` |
| `Sequencer/TrackDelay.swift` (320), `Sequencer/TrackReverb.swift` (253) | `reference`, `setReference`, every `reference?.` call and reference branch |
| `Sequencer/SequencerEngine.swift` (1910) | `fxReferenceForTesting`, `setFXReferenceForTesting`, the `ReverbPrimes` / oversampler warm lines (305-309), `makeMasterBusChain` builds `MasterStage`s (1257-1264), `applyBypassKeys` over `MasterStage` |
| `Sequencer/SequencerCallback.swift` (576) | the `referenceMode` comment at 572 |
| `Export/ExportSnapshot.swift` (212) | the `referenceMode` copies (150, 157, 178) and their docs |
| `Export/OfflineRender.swift` (742) | `legacyStemsForTesting` seam (365, 699-706) |
| `Models/ModTarget.swift` | ruling 22 |
| `Sources/GroovyDSP/include/GroovyDSP.h` + C++ comments | ruling 20 (comments only) |
| `Package.swift` | `exclude: ["Fixtures"]` on `GroovyBoxTests` |
| `.gitattributes` (new or edited) | `Tests/GroovyBoxTests/Fixtures/*.f32 binary` |

New: `Sources/GroovyBox/DSP/MasterStage.swift`.

### Tests: fidelity suites become fixture suites (Tasks 2-7 add fixtures, Tasks 11-12 drop Swift)

| Now (lines) | Becomes | Family |
|---|---|---|
| `TrackFXFidelityTests` (466), `Support/TrackFXFidelity` (182) | `TrackFXFixtureTests`, `Support/TrackFXRender` | `trackfx` |
| `SendGateFidelityTests` (357) | `SendGateFixtureTests` | `sendgate` |
| `DelayFidelityTests` (1499), `Support/DelayFidelity` (227) | `DelayFixtureTests`, `Support/DelayRender` | `delay` |
| `DelayLaneFidelityTests` (500) | `DelayLaneFixtureTests` | `delay-lane` |
| `ReverbFidelityTests` (1881), `Support/ReverbFidelity` (227) | `ReverbFixtureTests`, `Support/ReverbRender` | `reverb` |
| `ReverbLaneFidelityTests` (420) | `ReverbLaneFixtureTests` | `reverb-lane` |
| `Pass3FidelityTests` (619; `swiftPass3` frozen copy at 116) | `Pass3FixtureTests`, `swiftPass3` deleted | `pass3` |
| `MasterFidelityTests` (1551), `Support/MasterFidelity` (513) | `MasterStageFixtureTests`, `Support/MasterRender` | `master-stage` |
| `MasterChainFidelityTests` (783) | `MasterChainFixtureTests` | `master-chain` |
| `Pass4FidelityTests` (531; `frozenCallbackPass4` at 224 and its test at 249) | `Pass4FixtureTests`, frozen copy and its test deleted | `pass4` |
| `GroovyBoxBench/ReleaseFidelityTests` (940) | same file, release C++ vs release fixtures | `release-*` |

Inside these suites, tests that never rendered Swift stay as they are: allocation tests, NULL / bad-block guards, the `ModTarget` / `DelayDivision` / `EuclideanGenerator` / `TrackFXUIState` / `GroovyPreset` / `MasterParams.keys` / `BiquadFilter` pins (all live Swift code, not FX), "the case list covers every case" counts. Pins against deleted Swift FX constants become `table` entries (`.whole`) of the same family: `WaveguideDelay.pairRoot`, `SpringReverb.driveMakeup` and the rotation coefficients, `ModalReverb.modeSets` and the bank gains, the Diffusion MOD sine, the oversampler taps and 4x cascade (`gdsp_master_os_taps`, `gdsp_master_os4x_run`), Tape's LCG words (compared exactly, integers), `swiftFloat`.

### Tests: Swift-reference comparisons of whole engines and chains become `engine` / chain fixtures (Task 6, Task 13; the chain suites in Task 12)

`TrackFXPipelineIdentityTests` (1047), `TrackFXWiringTests` (160), `DelayWiringCppTests` (314), `ReverbWiringCppTests` (355), `MasterWiringCppTests` (249), `HandoffIdentityTests` (242: `liveEditScriptIdentity`; `legacyGateDifference` and `legacyMasterDifference` deleted), `TrackFXChainTests` (1237: the 20 `referenceMode` comparisons -> `trackfx`; `referenceModeOffDropsTheSwiftStates` deleted), `MasterBusChainCppTests` (588: reference comparisons -> `master-chain`; the mode-switch tests at 514-525 deleted), `MasterBusTests` (1441: 28 and 1349). Their non-vacuity checks on the C++ side (audible, differs from FX off, "the C++ lane moved") stay; the reference-side ones ("the reference snapshot's C++ lane never moved") go.

### Tests: behaviour through the Swift FX, ported to `Support/CppUnits.swift` (Tasks 8-10)

Delay and reverb (Task 8), send gate, track FX and bench (Task 9, marked [T9]): `BBDDelayTests` (501), `WaveguideDelayTests` (472), `EuclideanDelayTests` (453), `DelayTests` (457; the 4 `CircularBuffer` tests and the 3 Swift prepare / layout / PerBand-prepare tests deleted, `DelayDivision` tests unchanged), `DelayStabilityTests` (580), `DelayModulationTests` (370; the `SlewedLength` test deleted, `debug*` reads move to `GDSPDelayProbe`), `PitchShiftContractTests` (377), `PitchShiftLoudInputTests` (46), `PitchShiftRunawayTests` (263), `PitchShiftProbe` (111), `DSPProbeHelpers` (316), `ModalGranularTests` (403), `ReverbTests` (334; "ReverbPrimes tables" deleted), `ReverbCalibrationTests` (537; "Diffusion per-comb modulation phases" via `gdsp_reverb_diffusion_mod_sin` or the probe, else deleted with a note), `ReverbModulationTests` (305; `debugSlews` / `debugRampedTargets` move to `GDSPReverbProbe`), `ModulationGoldenTests` (115: zero offsets vs a NULL row on the C++ unit), [T9] `FXSendGateTests` (403 -> `gdsp_sendgate_*`), [T9] `FXSendGatePortableRampTests` (326: the `legacyVDSPForTesting` measurements deleted, the C++ golden ramps kept), [T9] `FXTests` (119: Swift crush / stutter deleted; covered by `trackfx`), `DelayWiringTests` (472: the impulse helper), `AudioThreadSafetyTests` (2629: `DelayProcessor` reference at 1215), [T9] `GroovyBoxBench/StreamingBenchmarkTests` (852: the six `PitchShiftDelay` instances at 828 call `gdsp_delay_*` directly, ruling 31), [T9] `FilterIntegrationTests` (100: `noStuckCutoff`, `driveModulation` run `FXProcessor.process`; they move to a `TrackFXChain` lane), [T9] `ModOffsetTableTests` (89: `stutterLenModulation`, `stutterOffUntouched`, likewise), `BlockRampTests` (86, deleted), `DSPTests` (242: the `EnvelopeFollower` / `envCoeff` cases deleted).

Master (Task 10): `MasterBusTests` (1441), `MasterBusParamTests` (531: "Partial dict does not reset X" on `CppMasterStage`), `TapeWowFlutterTests` (405), `TransformerHarmonicsTests` (375), `ValveHarmonicsTests` (321), `BusLimiterSafetyTests` (152), `ConsoleBusBehaviorTests` (268), `TypedParamsStressTests` (183: the two Swift concurrency tests deleted, "every effect produces finite output from defaults" on the adapters), `WaveshaperOversamplerTests` (93, deleted), `PortableTanhTests` (387: `portableTanhMatchesCpp`, `appleSwapMeasured`, `compressorNYMixFormula` deleted; golden, accuracy, specials, ceiling and loop tests on `gdsp_portable_tanh` / `gdsp_soft_clip`), `AudioThreadSafetyTests` (Tape reference at 1424, the reference-mode rebuild test at 1449-1475 rewritten on the C++ path's adopted params).

Descriptor users (Task 15): `MasterBusPersistenceTests` (327), `NewPatternTests` (516), `PipelineTests` (712), `MasterBusChainCppTests`, `MasterBusParamTests`, `MasterBusTests` (`TestGainEffect` at 1319 replaced by `MasterStage.passthrough`), `AudioThreadSafetyTests`, `MasterStageFixtureTests` ("Each Swift effect's stageType" -> `MasterStage.Kind` raw values).

Soft-clip references (Task 13): `EnvelopeExportTests`, `AudioExporterTests`, `SongExportTests`, `MasterWiringCppTests`, `Pass4FixtureTests`, `StreamingBenchmarkTests`: `PortableTanh.tanh` -> `gdsp_portable_tanh`.

Legacy seam call sites (Task 13, ruling 21): `VelocityIdentityTests` (50, 60, 75), `HandoffIdentityTests` (65), `BackgroundExportTests` (125), `TrackLengthIdentityTests` (133), `PatternPresetTests` (153), `SongPresetTests` (100), `CleanupRenderIdentityTests` (86, 96, 107, 130), `OfflineRenderTests` (782).

Unchanged (they already render C++ or only use live types): `KnobStepClick`, `KnobGlideClickTests`, `StreamedSweep`, `FilterParamsTests`, `FXBypassTests`, `FXControlsConversionTests`, `OfflineRenderTests` (except 782), `CleanupRenderIdentityTests` (except the legacy calls).

## Fixture API (Task 1 defines it; every later task uses these names)

`Tests/GroovyBoxTests/Support/FixtureIO.swift` (copied byte for byte to `Tests/GroovyBoxBench/FixtureIO.swift`):

```swift
enum FixtureCapture: String, Codable { case standard, small, long, whole }
enum FixtureAllow: Codable, Equatable { case silent(String), equalsInput(String) }
struct FixtureMade: Codable, Equatable {
    var unit: String; var type: Int?; var sampleRate: Int; var frames: Int; var blocks: Int
    var settings: [String: Double]; var notes: String; var events: [Int]
    var scheduleHash: String; var inputHash: String
}
struct FixtureResult { var passes: Bool; var peakDiffDB: Double; var worstFrame: Int?; var exactMatch: Bool?; var message: String }
enum FixtureIO {
    static var directory: URL                              // from #filePath; Bench: ../GroovyBoxTests/Fixtures
    static var recording: Bool                             // GROOVY_RECORD_FIXTURES == "1"
    static var reason: String?                             // GROOVY_FIXTURE_REASON, non-empty or nil
    static var platformTag: String                         // ruling 23
    static func withDirectory<R>(_ dir: URL, _ body: () throws -> R) rethrows -> R   // store tests only
    static func withPlatform<R>(_ tag: String, _ body: () throws -> R) rethrows -> R  // proofs and store tests only
    static func fnv(_ x: [Float]) -> String                // FNV-1a 64 over bit patterns, hex
    static func scheduleHash(_ canonical: String) -> String
    static func peakDiffDB(_ a: [Float], _ b: [Float]) -> Double   // full series, NaN-aware (ruling 27)
    static func check(family: String, key: String, series: [(name: String, samples: [Float])],
                      made: FixtureMade, capture: FixtureCapture,
                      perturb: Float = 0, perturbFrame: Int? = nil) -> FixtureResult
    static func record(family: String, key: String, series: [(name: String, samples: [Float])],
                       made: FixtureMade, capture: FixtureCapture, swiftPeakDiffDB: Double?,
                       reason: String?, allowed: FixtureAllow?) throws
    static func uncapturedFrame(family: String, key: String) -> Int?
    static func flush() throws
    static func manifest(family: String) -> FixtureManifest?   // nil when absent
    static func families() -> [String]
}
```

`Tests/GroovyBoxTests/Support/Fixture.swift` (and the Bench twin `Tests/GroovyBoxBench/Fixture.swift`, not required identical):

```swift
enum Fixture {
    /// Normal mode: check, `Issue.record` on failure (message names the
    /// re-record command). Record mode (ruling 5): measures `swift` against
    /// the render (ruling 27), refuses above -120 dB, refuses a silent or
    /// pass-through render without `allow` (ruling 28). Also appends to the
    /// audit file (ruling 29) and writes the dump (ruling 25) when set.
    static func expect(_ family: String, _ key: String, l: [Float], r: [Float], made: FixtureMade,
                       capture: FixtureCapture = .standard,
                       extra: [(name: String, samples: [Float])] = [],
                       swift: (l: [Float], r: [Float])? = nil,          // Phase 1 only; removed in Task 13
                       swiftExtra: [(name: String, samples: [Float])] = [],
                       input: (l: [Float], r: [Float])? = nil, allow: FixtureAllow? = nil,
                       sourceLocation: SourceLocation = #_sourceLocation)
}
```

`perturb` adds the value to every sample of every series, `perturbFrame` (with `perturb`) to that frame only, before the comparison (rulings 17, 24). Series names: `l`, `r` (or `m` when mono), stems `stem<i>.l` / `stem<i>.r`, extras (`gr` for gain reduction per block, table names).

---

### Task 1: Fixture store, comparison and record mode

**Files:**
- Create: `Tests/GroovyBoxTests/Support/FixtureIO.swift`, `Support/Fixture.swift`, `Support/CrossCheckRenders.swift` (the driver of ruling 8; its renders are recorded in Task 7), `Tests/GroovyBoxBench/FixtureIO.swift` and `CrossCheckRenders.swift` (copies), `Tests/GroovyBoxBench/Fixture.swift`, `Tests/GroovyBoxTests/FixtureTests.swift`, `FixtureBudgetTests.swift`, `FixtureOrphanTests.swift`, `Tests/GroovyBoxTests/Fixtures/.gitkeep`
- Modify: `Package.swift` (`exclude: ["Fixtures"]` on `GroovyBoxTests`), `.gitattributes`

**Interfaces:** Produces the Fixture API above.

- [ ] **Step 1: Baseline.** In a scratch worktree at `48be1b3c`: run the release benchmark three times (`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter "StreamingBenchmark|ReleaseFidelity"`), saving the outputs under the session scratchpad; list every hash literal in identity tests (`git grep -nE '0x[0-9a-f]{4}(_[0-9a-f]{4}){3}' 48be1b3c -- Tests | grep -v oldHash`); record the test counts of `swift test --filter "CleanupRenderIdentity|VelocityIdentity|HandoffIdentity|BackgroundExport|TrackLengthIdentity|PatternPreset|SongPreset|OfflineRender"`. Task 18 compares against all three. Expected: all `RELEASE FIDELITY` lines 0 differing samples.
- [ ] **Step 2: Write the failing tests** in `FixtureTests` (they write into a temporary directory through `FixtureIO.withDirectory`; never into `Fixtures/`):
  - `roundTrip`: record a 3000-frame stereo series with `.standard` and an event at 1500; `check` of the same samples passes with `peakDiffDB == -inf` and `exactMatch == true`; the manifest decodes; the payload byte count is 4 x stored points.
  - `wholeUnder1024`; `stridedLayout` (100 000 frames, `.standard`: 128 head + <= 320 stride + 64 per event + ceil(n / 512) peaks); `monoWhenIdentical`.
  - `barIsMinus120`: under `withPlatform("other")`, +9.9e-7 at a captured frame passes; +1.1e-6 fails with `peakDiffDB` in (-119.2, -119.1) and `worstFrame` set.
  - `changeOutsideCaptureFailsOnSamePlatform`: 1e-5 at `uncapturedFrame` fails under the recording tag with "changed outside the captured points" and the subset peak in the message; the same change under `withPlatform("other")` passes.
  - `perturbationReportsMinus100`: `perturb: 1e-5` fails at -100 +- 0.01 dB; `perturb: 3.16e-7` under `withPlatform("other")` passes.
  - `nonFiniteClassMismatchFails` (NaN vs 0 both ways, +inf vs -inf, NaN payloads equal by class, a NaN inside a 512-frame block makes that peak NaN); `swiftDifferenceIsNaNAware` (`peakDiffDB` of NaN vs finite is +inf, NaN vs NaN is -inf).
  - `missingKeyFails`, `missingFamilyFails` (message contains `GROOVY_RECORD_FIXTURES=1`); `madeMismatchFails` (`scheduleHash`, `inputHash`, `frames`, `sampleRate`, `events` each).
  - `eventsBeyondBudgetShrinkWindows`: 20 events under `.standard` keep all 20 windows at `floor(8 * 64 / 20)` = 25 frames; 100 events fail with "too many events".
  - `deterministicFiles`: keys recorded `b, a, c` and `c, a, b` give byte-identical files; a re-record of identical audio keeps `recordedFrom`.
  - `duplicateKeyInOneRecordRunThrows`; `recordRefusesUnproven` (a `swift` render 1e-5 off is refused; with no `swift` and no reason refused; with no `swift` and a reason written with `reason` and `movedDB`); `reasonModeWritesOnlyFailing` (a passing case is untouched); `recordRefusesSilentOrInput` (all-zero refused, equal-to-`input` refused, each accepted with its `allow` and stored as `allowed`).
  - `dumpWritesWholeSeries` (`GROOVY_FIXTURE_DUMP` set through an internal override: whole series and `made` written); `auditListsTouchedKeys`.
  - `benchCopiesAreIdentical`: `Support/FixtureIO.swift` and `Support/CrossCheckRenders.swift` equal their `../../GroovyBoxBench/` copies byte for byte.
  - `FixtureBudgetTests.totalUnderBudget` (all files in `Fixtures/` <= 6 * 1024 * 1024; prints `FIXTURE BYTES <family>: <n>`); `FixtureOrphanTests.noOrphans` (skips without `GROOVY_FIXTURE_AUDIT_CHECK`).
- [ ] **Step 3: Run** `swift test --filter "FixtureTests|FixtureBudgetTests"`. Expected: FAIL (types missing).
- [ ] **Step 4: Implement** `FixtureIO` and `Fixture` per rulings 1-6, 17, 19, 23-30: a process-wide `NSLock` guards a lazily loaded per-family cache and, in record mode, the in-memory dirty families flushed at exit.
- [ ] **Step 5: Run** the suites, then `swift build` and `swift test`. Expected: PASS, no "unhandled files" warning.
- [ ] **Step 6: Commit** `test: fixture store for stored C++ renders`.

### Task 2: Track FX and send-gate fixtures

**Files:** Modify `Support/TrackFXFidelity.swift`, `TrackFXFidelityTests.swift`, `SendGateFidelityTests.swift`, `TrackFXChainTests.swift` (the reference comparisons); Create `Fixtures/trackfx.{json,f32}`, `Fixtures/sendgate.{json,f32}`.

**Interfaces:** Consumes Task 1. Produces `TrackFXFidelity.made(unit:type:sampleRate:blocks:input:notes:) -> FixtureMade` (canonical schedule hash and derived events, ruling 26), reused by the delay, reverb and master helpers (the master helper passes its own block type through a small protocol `FixtureBlock { frames; adoptsParams; flags; modKey }`).

- [ ] **Step 1:** Wherever these suites compare a Swift render with a C++ render, add `Fixture.expect(family, key, l:, r:, made:, capture:, swift:, input:)` on the C++ render, after the existing comparison (which stays in this task). Hostile and block-size cases use `.small`. Cases whose C++ render is legitimately silent or the input (bypass, mix 0, settled-closed gate) pass `allow:` with a label.
- [ ] **Step 2: Run** `swift test --filter "TrackFXFidelity|SendGateFidelity|TrackFXChainTests"`. Expected: FAIL, "no fixture trackfx/..." per case.
- [ ] **Step 3: Record:** `GROOVY_RECORD_FIXTURES=1 swift test --filter "TrackFXFidelity|SendGateFidelity|TrackFXChainTests"`. Expected: PASS; both families written; every `swiftPeakDiffDB` -inf.
- [ ] **Step 4: Proofs:** `trackfxPerturbationProof`, `trackfxSingleSampleProof`, `sendgatePerturbationProof`, `sendgateSingleSampleProof` (rulings 17, 24).
- [ ] **Step 5: Run** the filter without the variable and `swift test --filter FixtureBudget`. Expected: PASS; within 0.3 MB together.
- [ ] **Step 6: Commit** `test: record track FX and send gate fixtures` (entry count and bytes per family in the message).

### Task 3: Delay unit and delay lane fixtures

**Files:** Modify `Support/DelayFidelity.swift`, `DelayFidelityTests.swift`, `DelayLaneFidelityTests.swift`; Create `Fixtures/delay.*`, `Fixtures/delay-lane.*`.

- [ ] **Step 1:** As Task 2 Step 1 for every Swift-vs-C++ render in these suites (events from the block lists: adoptions, resets, NaN blocks, BPM changes, type switches, flurries, send edges). Pins against deleted Swift FX constants (`WaveguideDelay.pairRoot` at 1161) become `.whole` `table` entries with `swiftExtra` holding the Swift values; pins against live Swift (`ModTarget`, `DelayDivision`, `EuclideanGenerator`, `TrackFXUIState` defaults) are left alone.
- [ ] **Step 2: Run** `swift test --filter "DelayFidelity|DelayLaneFidelity"`. Expected: FAIL (no fixtures).
- [ ] **Step 3: Record** with the variable and the same filter. Expected: PASS.
- [ ] **Step 4: Proofs** (perturbation and single sample) for `delay` and `delay-lane`.
- [ ] **Step 5: Run** filter and budget. Expected: PASS; delay <= 0.75 MB, delay-lane <= 0.2 MB.
- [ ] **Step 6: Commit** `test: record delay fixtures`.

### Task 4: Reverb unit and reverb lane fixtures

**Files:** Modify `Support/ReverbFidelity.swift`, `ReverbFidelityTests.swift`, `ReverbLaneFidelityTests.swift`; Create `Fixtures/reverb.*`, `Fixtures/reverb-lane.*`.

- [ ] **Step 1:** As Task 3 Step 1. Long tails (`longTail`, 10 s) use `.standard` (the silence start is an event through the block list). `.whole` tables: Spring drive makeup and rotation, Modal mode ratios and bank gains (44.1 and 96 kHz), the Diffusion MOD sine. The `BiquadFilter.bandpass` pin stays (live Swift).
- [ ] **Step 2: Run** `swift test --filter "ReverbFidelity|ReverbLaneFidelity"`. Expected: FAIL.
- [ ] **Step 3: Record**; **Step 4:** both proofs for `reverb` and `reverb-lane`.
- [ ] **Step 5: Run** filter and budget. Expected: PASS; reverb <= 1.2 MB, reverb-lane <= 0.25 MB.
- [ ] **Step 6: Commit** `test: record reverb fixtures`.

### Task 5: Master stage, master chain, pass 3 and pass 4 fixtures

**Files:** Modify `Support/MasterFidelity.swift`, `MasterFidelityTests.swift`, `MasterChainFidelityTests.swift`, `Pass3FidelityTests.swift`, `Pass4FidelityTests.swift`, `MasterBusChainCppTests.swift`, `MasterBusTests.swift` (the reference comparisons at 28 and 1349); Create `Fixtures/master-stage.*`, `master-chain.*`, `pass3.*`, `pass4.*`.

- [ ] **Step 1:** As Task 3 Step 1. Compressor and Limiter cases add per-block gain reduction as a `.whole` extra `gr` (with `swiftExtra`). Rate cases keep 44.1 / 48 / 96 kHz. Pass 3 records each lane's buffer and the master sum; pass 4 the device output pair and the two peaks (`.whole`). `.whole` tables: oversampler taps, the 4x cascade output, Tape's two LCG words per block (recorded as `Float(bitPattern:)`, compared exactly in the test), `swiftFloat`. The frozen-copy test ("The reference pass 4 equals the frozen pre-Task-14 callback pass 4") gets no fixture (it compares two Swift paths; deleted in Task 12).
- [ ] **Step 2: Run** `swift test --filter "MasterFidelity|MasterChainFidelity|Pass3Fidelity|Pass4Fidelity|MasterBusChainCpp|MasterBusTests"`. Expected: FAIL.
- [ ] **Step 3: Record**; **Step 4:** both proofs for each of the four families.
- [ ] **Step 5: Run** filter and budget. Expected: PASS; master-stage <= 1.2 MB, the other three <= 0.3 MB together.
- [ ] **Step 6: Commit** `test: record master bus and pass 3 / 4 fixtures`.

### Task 6: Whole-engine fixtures (exports and live renders)

**Files:** Modify `TrackFXPipelineIdentityTests.swift`, `TrackFXWiringTests.swift`, `DelayWiringCppTests.swift`, `ReverbWiringCppTests.swift`, `MasterWiringCppTests.swift`, `HandoffIdentityTests.swift` (`liveEditScriptIdentity`); Create `Fixtures/engine.*`.

- [ ] **Step 1:** In `TrackFXPipelineIdentityTests.compare` and each wiring suite's C++-vs-reference comparison, add `Fixture.expect("engine", key, ...)` on the C++ render with `.long` and `swift:` the reference render; `unit` `export` (mix `l` / `r`; stems `stem<i>.l` / `stem<i>.r` through `extra` / `swiftExtra`) or `live`; `made` per ruling 6 (with its limitation); events from the run's live edits, BPM changes, bypass toggles and song row changes (ruling 26).
- [ ] **Step 2: Run** `swift test --filter "TrackFXPipelineIdentity|TrackFXWiring|DelayWiringCpp|ReverbWiringCpp|MasterWiringCpp|HandoffIdentity"`. Expected: FAIL.
- [ ] **Step 3: Record**; **Step 4:** both proofs for `engine` (first mix case).
- [ ] **Step 5: Run** filter and budget. Expected: PASS; engine <= 0.5 MB.
- [ ] **Step 6: Commit** `test: record whole-engine FX fixtures`.

### Task 7: Release and cross-check fixtures; freeze

**Files:** Modify `Tests/GroovyBoxBench/ReleaseFidelityTests.swift`, `FixtureBudgetTests.swift`; Create `Tests/GroovyBoxTests/CrossCheckFixtureTests.swift`, `Fixtures/release-*.{json,f32}`, `Fixtures/crosscheck.{json,f32}`.

- [ ] **Step 1:** In each release comparison (`run`, `runModulated`, `runMasterStage`, the Per-Band, chain, pass 4 and tanh tests), call the Bench `Fixture.expect` on the C++ output with `.long` and `swift:` the release Swift output (`release-tanh`: `.whole`, compared bit for bit), keyed `"<test>/<rate>/<type or stage>"`, `scheduleHash` from the params as applied per block; print `RELEASE FIXTURE <key>: <dB>`. `CrossCheckFixtureTests` (debug) records and checks the `crosscheck` family from `CrossCheckRenders` with `swift:` the matching Swift effect render; `ReleaseFidelityTests.releaseReplaysDebugFixtures` replays it (ruling 8).
- [ ] **Step 2: Run** `swift test --filter CrossCheckFixture` and `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ReleaseFidelity`. Expected: FAIL (no fixtures).
- [ ] **Step 3: Record:** `GROOVY_RECORD_FIXTURES=1 swift test --filter CrossCheckFixture`, then the release command with `GROOVY_RECORD_FIXTURES=1`. Expected: PASS; every `RELEASE FIDELITY` line 0 differing samples.
- [ ] **Step 4:** Proofs for `crosscheck` and `release` (gated like the rest). Add `FixtureBudgetTests.everyEntryIsProvenOrExplained` (every entry: `swiftPeakDiffDB` <= -120 or a `reason` with `movedDB`; today all have the former) and `allowedKeysArePinned` (ruling 28).
- [ ] **Step 5: Run** the release command without the variable (every `RELEASE FIXTURE` line <= -120 dB, `releaseReplaysDebugFixtures` green), then the orphan check: `GROOVY_FIXTURE_AUDIT=$S/audit-debug.txt swift test` then `GROOVY_FIXTURE_AUDIT_CHECK=$S/audit-debug.txt swift test --filter FixtureOrphan`, and the same pair in release for the release families (`$S` = the session scratchpad). Expected: PASS; total <= 6 MB (printed per family). Over 5.5 MB: apply ruling 18's order to the largest families and re-record them now (Swift still exists).
- [ ] **Step 6: Commit** `test: record release and cross-check fixtures`. Task 8's commit writes this commit's hash into the plan's "As built" section (the freeze point of the Global Constraints).

### Task 8: C++ test adapters; port the delay and reverb behaviour tests

**Files:** Create `Tests/GroovyBoxTests/Support/CppUnits.swift`, `CppUnitsTests.swift`; Modify the Task-8 files of the inventory; Delete `BlockRampTests.swift`.

**Interfaces:** Produces:

```swift
final class CppDelay {   // traps (precondition) on an OFF or invalid type: tests only
    init(type: Int, sampleRate: Int = 44100)
    func updateParams(_ p: [String: Double])          // GDSPDelayParams(type:params:bank:), bank via DelayBank.prepare against the last params
    func applyModulation(_ m: FXModulation?)          // copies the row; nil or all-zero -> NULL row
    func process(left: inout [Float], right: inout [Float], frameCount: Int, sampleRate: Int = 44100)
    func reset()
    var longestDelaySamples: Int { get }
    var probe: GDSPDelayProbe { get }
}
final class CppReverb {  // same shape as CppDelay, plus:
    var predelaySamples: Int { get }                   // probe: GDSPReverbProbe
}
```

- [ ] **Step 1:** Write `CppUnits.swift` (delay and reverb) and `CppUnitsTests`: each adapter's render of one fixture case equals `DelayFidelity.renderCpp` / `ReverbFidelity.renderCpp` bit for bit.
- [ ] **Step 2:** Port each Task-8 file: the Swift constructor becomes the adapter, `debug*` reads the probe fields; every assertion and threshold unchanged. Delete the Swift-internal tests named in the inventory (ruling 12), each listed in the commit message.
- [ ] **Step 3: Run** `swift test`. Expected: PASS with unchanged thresholds (a failure after a port is a port bug, never a threshold to loosen); `git diff --stat <Task 7 commit> HEAD -- Tests/GroovyBoxTests/Fixtures` empty.
- [ ] **Step 4: Commit** `test: run the delay and reverb behaviour tests on the C++ units`.

### Task 9: Port the send gate, track FX and bench tests

**Files:** Modify `Support/CppUnits.swift` and the [T9] files of the inventory.

**Interfaces:** Produces:

```swift
final class CppSendGate {
    init(capacity: Int = Int(GDSP_MAX_FRAMES), sampleRate: Int = 44100)
    func setTarget(_ t: Float); func settle(); var current: Float { get }
    func begin(left: inout [Float], right: inout [Float], frames: Int) -> Bool
    func end(left: inout [Float], right: inout [Float], frames: Int)
}
```

- [ ] **Step 1:** `CppSendGate` and its `CppUnitsTests` case (equals `gdsp_sendgate_*` driven directly).
- [ ] **Step 2:** Port `FXSendGateTests`, the C++ half of `FXSendGatePortableRampTests`, `FilterIntegrationTests.noStuckCutoff` / `driveModulation` and `ModOffsetTableTests.stutterLenModulation` / `stutterOffUntouched` (to a `TrackFXChain` lane: `adopt(lane:_:)` then `process(lane:left:right:count:stepSamples:modulation:voices:)`), delete `FXTests`' Swift crush / stutter tests; thresholds unchanged.
- [ ] **Step 3:** `StreamingBenchmarkTests` PITCH case: `gdsp_delay_create(GDSP_DELAY_PITCH, sr)` / `gdsp_delay_update` / `gdsp_delay_process` / `gdsp_delay_destroy` (ruling 31). Run `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` three times; write the PITCH case's three means and p99 into an "As built" line of this plan.
- [ ] **Step 4: Run** `swift test`. Expected: PASS; fixtures unchanged since Task 7.
- [ ] **Step 5: Commit** `test: run the gate and track FX tests on the C++ chain`.

### Task 10: Port the master-stage behaviour tests

**Files:** Modify `Support/CppUnits.swift` and the Task-10 files of the inventory; Delete `WaveshaperOversamplerTests.swift`.

**Interfaces:** Produces:

```swift
final class CppMasterStage {   // one-stage GDSPMasterUnit
    init(type: Int32, sampleRate: Int = 44100)           // GDSP_MASTER_*
    func updateParams(_ p: [String: Double])            // GDSPMasterParams(p): present keys only
    func reset()
    func process(left: inout [Float], right: inout [Float], frameCount: Int, sampleRate: Int = 44100)
    var gainReductionDb: Float { get }
    var probe: GDSPMasterStageProbe { get }
}
```

- [ ] **Step 1:** `CppMasterStage` and its `CppUnitsTests` case (equals `MasterFidelity`'s C++ render of one `master-stage` case bit for bit).
- [ ] **Step 2:** Port as Task 8 Step 2. Tests that built a Swift chain of stages to render go through `MasterBusChain` (C++ path) or a chain of `CppMasterStage`s; tests that only use the classes as chain descriptors wait for Task 15. The reference-mode rebuild test (`AudioThreadSafetyTests` 1449-1475) reads the adopted config instead of Swift stage fields.
- [ ] **Step 3: Run** `swift test`. Expected: PASS, thresholds unchanged, fixtures unchanged.
- [ ] **Step 4: Commit** `test: run the master stage behaviour tests on the C++ units`.

### Task 11: Drop the Swift half of the unit suites

**Files:** `TrackFXFidelityTests`, `SendGateFidelityTests`, `DelayFidelityTests`, `DelayLaneFidelityTests`, `ReverbFidelityTests`, `ReverbLaneFidelityTests`, `TrackFXChainTests`, `Support/{TrackFX,Delay,Reverb}Fidelity.swift` (renamed per ruling 16 with `git mv`; `KnobStepClick` and `KnobGlideClickTests` follow the rename).

- [ ] **Step 1:** Remove every Swift render, `renderSwift`, Swift-vs-C++ comparison and `referenceMode` use in these files, and their `swift:` / `swiftExtra:` arguments; keep the C++-side checks. Rename files, types and suites.
- [ ] **Step 2: Run** `swift test`. Expected: PASS; every proof of these six families green; fixtures unchanged.
- [ ] **Step 3: Commit** `test: compare track FX, delay and reverb against fixtures only`.

### Task 12: Drop the Swift half of the master, pass 3 and pass 4 suites

**Files:** `MasterFidelityTests`, `MasterChainFidelityTests`, `Pass3FidelityTests` (`swiftPass3`), `Pass4FidelityTests` (`frozenCallbackPass4` and its test), `MasterBusChainCppTests` (reference comparisons, the mode-switch tests at 514-525, the Swift field reads at 475-476 -> `adoptedConfigForTesting.params`), `MasterBusTests` (28, 1349), `Support/MasterFidelity.swift` (renamed).

- [ ] **Step 1:** As Task 11 Step 1 for these files. Any test that reads a Swift stage's fields after an adoption reads `adoptedConfigForTesting.params` / `.c.params` or the unit probe, since Task 14 stops `adoptPending` from writing params into the Swift stages.
- [ ] **Step 2: Run** `swift test`. Expected: PASS; fixtures unchanged.
- [ ] **Step 3: Commit** `test: compare the master bus against fixtures only`.

### Task 13: Drop the Swift half of the engine family, the seams and the release suite

**Files:** the Task 6 suites, `HandoffIdentityTests` (`legacyGateDifference`, `legacyMasterDifference`), `PortableTanhTests`, `FXSendGatePortableRampTests` (seam parts), the nine legacy call sites (ruling 21), `Support/HashPin.swift`, the soft-clip reference users, `CrossCheckFixtureTests`, `Support/Fixture.swift` and `Tests/GroovyBoxBench/Fixture.swift` (remove `swift:` / `swiftExtra:`, ruling 27), `Tests/GroovyBoxBench/ReleaseFidelityTests.swift`, `.claude/skills/groovy-verify/SKILL.md` (step 6).

- [ ] **Step 1:** Remove the reference renders, `setFXReferenceForTesting` uses and seam tests; keep each test's current-hash `#expect` byte for byte; `PortableTanh.tanh` -> `gdsp_portable_tanh`. In `ReleaseFidelityTests` remove the Swift makers and comparisons; the output line is `RELEASE FIXTURE <key>: <dB>`. groovy-verify step 6: "every `RELEASE FIXTURE` line at or below -120 dB (and `releaseReplaysDebugFixtures` green)" replaces "0 differing samples ... must match the Swift reference".
- [ ] **Step 2: Run** `swift test` and the release command. Expected: PASS; fixtures unchanged.
- [ ] **Step 3:** `grep -rnE 'referenceMode|setFXReferenceForTesting|fxReferenceForTesting|appleForTesting|legacyVDSPForTesting|MasterLegacy|PortableTanh\.|renderSwift|swiftPass|frozenCallback|swift:|\b(BBDDelay|EuclideanDelay|PerBandDelay|PitchShiftDelay|WaveguideDelay|DiffusionReverb|FDNReverb|GranularReverb|ModalReverb|PlateReverb|SpringReverb|DelayEffect|DelayProcessor|ReverbEffect|ReverbProcessor|FXSendGate|FXProcessor\.(process|applyCrush|applyStutter))\b' Tests` returns nothing (the master stage classes may remain only as chain descriptors, Task 15).
- [ ] **Step 4: Commit** `test: compare the FX against fixtures only`.

### Task 14: Remove `referenceMode` and the measuring seams from the sources

**Files:** `Sequencer/TrackFXChain.swift`, `Sequencer/TrackDelay.swift`, `Sequencer/TrackReverb.swift`, `DSP/MasterBusChain.swift`, `Sequencer/SequencerEngine.swift`, `Export/ExportSnapshot.swift`, `Export/OfflineRender.swift`, `Sequencer/SequencerCallback.swift`, `DSP/FXSendGate.swift` (the seam only), `DSP/BusCompressor.swift` (its seam), `DSP/PortableTanh.swift` (`MasterLegacy` only).

- [ ] **Step 1:** Delete everything in the "Sources edited" table that belongs to `referenceMode` and the seams (not yet the descriptor change). `MasterBusChain.process(left:inout...)`, `processPass4`, `adoptPending` and the gain-reduction readers keep only their C++ path; `applyAdoptedBypass` stays.
- [ ] **Step 2: Run** `swift test --filter AudioThreadSafety`, then `swift test`. Expected: PASS; the task touches no file under `Tests/`.
- [ ] **Step 3: Commit** `refactor: drop the FX reference mode and measuring seams`.

### Task 15: `MasterStage` descriptors

**Files:** Create `Sources/GroovyBox/DSP/MasterStage.swift`, `Tests/GroovyBoxTests/MasterStageTests.swift`; Modify `DSP/MasterBusChain.swift`, `DSP/MasterChainUnit.swift`, `Sequencer/SequencerEngine.swift` (1257-1264, `applyBypassKeys`), the descriptor-user tests, `GroovyBox.xcodeproj` (xcodegen); Delete `DSP/MasterBusEffect.swift`.

- [ ] **Step 1: Write the failing tests:** `MasterStageTests.matchesTheSwiftClasses` (temporary, deleted in Task 16: per kind, `name`, `bypassParamKey`, `defaultBypassed`, `defaultParams`, `stageType` equal the Swift class's; `valveTubeCount == ValveAmplifier.tubeCount`) and the permanent `kindsAreTheCStageIds`.
- [ ] **Step 2: Run** `swift test --filter MasterStageTests`. Expected: FAIL (no type).
- [ ] **Step 3:** Implement `MasterStage` (ruling 13, copying the six `defaultParams` literals), switch `MasterBusChain`, `MasterChainUnit` and `makeMasterBusChain`, delete `MasterBusEffect.swift`, sweep the tests (`$0 is X` -> `$0.kind == .x`; `TestGainEffect` -> `.passthrough(name:)`, a test that relied on its gain asserts the passthrough, listed in the commit).
- [ ] **Step 4:** `xcodegen generate`.
- [ ] **Step 5: Run** `swift test`. Expected: PASS, including `CleanupRenderIdentityTests` and the `engine` fixtures.
- [ ] **Step 6: Commit** `refactor: master chain descriptors without the Swift stages` (with the regenerated project).

### Task 16: Delete the Swift FX

**Files:** Delete the 25 remaining files of "Sources deleted" and `MasterStageTests.matchesTheSwiftClasses`; Modify `DSP/DSPEnvelope.swift`, `Sequencer/FXState.swift` (ruling 14), `Models/ModTarget.swift` (ruling 22), `Sequencer/SequencerEngine.swift` (warm lines 305-309), `DSPTests.swift`, any test the compiler flags for `FXState` audio fields, `GroovyBox.xcodeproj` (xcodegen).

- [ ] **Step 1:** Delete and edit as listed.
- [ ] **Step 2: Run** `swift build`, `swift test --filter AudioThreadSafety`, `swift test`. Expected: PASS; fixtures unchanged.
- [ ] **Step 3:** `xcodegen generate`; build the Xcode project once (`xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build CODE_SIGNING_ALLOWED=NO`; the project has no `Polytope` scheme).
- [ ] **Step 4: Pruning proof (ruling 15):** for each of `BiquadFilter highpassDouble asymmetricSaturation waveFold whiteNoise pinkNoise karplusStrong normalize expDecayEnvelope VoiceRng SplitMix64 TimbreDrift DelayDivision`, `grep -rlw <name> Sources/GroovyBox/SynthEngines Sources/GroovyBox/Sequencer Sources/GroovyBox/Models` is non-empty; for each deleted symbol of ruling 15, `grep -rw <name> Sources Tests` is empty.
- [ ] **Step 5: Commit** `refactor: delete the Swift FX reference`.

### Task 17: Docs

**Files:** `CLAUDE.md`, `docs/testing.md`, `docs/engines/TRACK_FX.md`, `DELAY_EFFECTS.md`, `REVERB_EFFECTS.md`, `MASTER_BUS_EFFECTS.md`, `MODULATION.md` (252-256), `CONTRIBUTING.md`, `docs/plans/2026-12-09-fx-to-cpp-design.md` (status line), `Sources/GroovyDSP/include/GroovyDSP.h` and C++ comments (ruling 20), `TODO.md`.

- [ ] **Step 1:** CLAUDE.md: the pipeline's pass 3 line names `TrackFXChain` / C++ instead of `FXState, DelayProcessor, ReverbProcessor`; "DSP primitives for the Swift reference engines and the Swift FX" -> engines only; the layer rule says the Swift engine stays as the seeded reference for **synth engines** and the FX are pinned by fixtures in `Tests/GroovyBoxTests/Fixtures/` (exact on macOS, -120 dB elsewhere; re-record on purpose: `GROOVY_RECORD_FIXTURES=1 GROOVY_FIXTURE_REASON="<why>" swift test --filter <suite>`, which writes only the moved cases; name every re-recorded key and its `movedDB` in the commit; `GROOVY_FIXTURE_DUMP=<dir>` for full-render comparisons); the `-ffp-contract=off` reason keeps the engines; the TripleBuffer paragraph's "Effect `updateParams` runs on the audio thread" names the C++ adoption; `FXSendGate.target` and "Once a chain has adopted its effects" per ruling 34; the "Array literals in an effect's stored state" gotcha keeps its lesson for Swift audio-thread state and drops the deleted examples.
- [ ] **Step 2:** `docs/testing.md`: replace the fidelity-suite entries and the release-fidelity paragraph (93-125) with the fixture families, format, bar and exact hash, capture policies, record / reason / dump / audit commands, the cross-check and the budget.
- [ ] **Step 3:** `docs/engines/*`: the "Swift note" blocks and file tables (TRACK_FX 37-43, 99, 108, 137, 208, 222, 252, 410-431; DELAY 12-16, 42-43, 744, 775; REVERB 13-17, 48-50, 708; MASTER 13-14, 588-610, 639, 659, 688; MODULATION 252-256) say each effect lives only in C++ and is pinned by its fixture family. CONTRIBUTING: adding or changing an effect is one C++ copy plus fixtures (record the new cases; a deliberate sound change re-records with a reason), not two copies.
- [ ] **Step 4: Run** `swift test`; emoji scan of the diff.
- [ ] **Step 5: Commit** `docs: FX pinned by fixtures, no Swift reference`.

### Task 18: Final verification

- [ ] **Step 1:** `swift test` (full) and `swift test --filter AudioThreadSafety`. Expected: PASS, zero allocations.
- [ ] **Step 2: Frozen fixtures:** `git diff --stat <Task 7 commit> HEAD -- Tests/GroovyBoxTests/Fixtures` prints nothing.
- [ ] **Step 3: Hashes:** every literal of the Task 1 Step 1 list (less the `oldHash:` arguments deleted by ruling 21) is still present (`git grep -q <literal> HEAD -- Tests` for each; print `MOVED <line>` otherwise: none expected); the hash suites' test count equals base less the two deleted `HandoffIdentityTests` seam tests.
- [ ] **Step 4: Fixtures:** `swift test --filter FixtureBudget` (total and per family, <= 6 MB; report it); the orphan pair of Task 7 Step 5 in debug and release.
- [ ] **Step 5: Release:** three interleaved runs (base worktree at `48be1b3c`, then this branch, three times) of `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter "StreamingBenchmark|ReleaseFidelity"`. Expected: every `RELEASE FIXTURE` line <= -120 dB (release-tanh exact), `releaseReplaysDebugFixtures` green; per case (the PITCH case included: new harness against old harness at base, ruling 31), the median of the three means is not above the base median by more than the base runs' own spread (max - min); p99 under the gate's bar. Table in the commit.
- [ ] **Step 6:** Run the `groovy-verify` skill. Expected: green.
- [ ] **Step 7:** Tick the Loop queue entry in `TODO.md` with the date and this plan; commit `chore: post-migration clean-up A done` with the figures (fixture bytes, bench medians, hash check).

## As built

(Filled in during the build: the Task 7 freeze commit; the PITCH bench re-baseline of Task 9.)

- **Fixture freeze point (Task 7, ruling 45):** `aac76fcd` (Task 7 content `98858f11`, review fixes `c94b668a` and `aac76fcd`). Debug suite 3079 tests in 284 suites plus 19 in 3; fixtures 6,496,227 bytes; release: 217 `RELEASE FIXTURE` entries and 8 crosscheck replays, all at -inf dB with the exact hash matching.
- **PITCH bench re-baseline (Task 9, ruling 31):** the case now drives `gdsp_delay_*` directly. Three release runs of `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`:
  - grain 60: means 0.0554, 0.0561, 0.0570 ms; p99 0.0875, 0.0926, 0.0992 ms.
  - grain 20: means 0.0831, 0.0844, 0.0854 ms; p99 0.1239, 0.1303, 0.1353 ms.
  - The new baselines are the means of the three runs: 0.0562 ms (grain 60) and 0.0843 ms (grain 20). The old baselines were 0.0516 and 0.0795 ms, and the 1.5x ceiling is unchanged.
  - The rise is not the harness: the old harness at `7696f544` measures 0.0569 / 0.0854 ms on the same machine (review I2). The new constants absorb drift that predates this item (6-9 % since v0.9), which goes to the PITCH CPU queue item.
- **Final verification (Task 18), at `55388e82`:**
  - **Debug:** 3053 tests in 285 suites passed, plus 19 in 3. `AudioThreadSafety` 74 green. Fixtures unchanged since `aac76fcd`. The orphan pair passes in debug and release.
  - **Hashes:** every hash literal of the base list is present except the 14 `oldMix` / `oldStems` HashPin arguments, which ruling 21 deletes (all in `TrackLengthIdentityTests`). The hash suites run 67 tests in 8 suites, the base's 69 less the two seam tests.
  - **Fixture bytes:** 6,496,227 in total (reverb 2,017,317; master-stage 1,447,778; delay 1,164,064; release-master 541,180; trackfx 337,597; the rest under 190,000 each).
  - **Release:** each of the three runs prints 225 `RELEASE FIXTURE` lines, all -inf dB: 217 entries with `exact true` and 8 crosscheck replays with the exact hash matching.
  - **Bench, three interleaved runs of base `48be1b3c` (A) and this branch (B):**
    - Over 50 whole-callback cases, the median paired B/A difference is +0.08 % and the mean -0.01 %. 14 cases have a B median above the A median by more than A's own spread, mostly by 0.1-0.5 % against a 0.0003-0.002 ms spread. Run B3 was about 4 % slower across engines this item does not touch.
    - The one case consistently above in every pair is `Waveguide screams switching top` (+3.8, +3.0, +3.4 %; median 1.8748 against 1.8125 ms). `Waveguide ladders switching top` is above in two of three pairs.
    - The highest p99 is 20.9 % thread CPU (`screams switching top`; base 20.2 %), under the 25 % bar.
    - PITCH, new harness against old: grain 60 has a B median of 0.0531 ms against A's 0.0539; grain 20 has 0.0798 against 0.0819 ms. Neither rose.
    - **The two switching cases are run order, not code.** The coordinator reran them in reversed order, B then A, four times, with `GROOVY_BENCH_ONLY="Waveguide screams switching top,Waveguide ladders switching top"`. `screams switching top` gave B 1.8136 / 1.8127 / 1.8575 / 1.8354 ms against A 1.8631 / 1.9144 / 1.8894 / 1.8894 ms: B was faster in 4 of 4 pairs. The C++ is comment-only against base (`git diff 48be1b3c HEAD -- Sources/GroovyDSP` changes comments only), and `Filter.cpp` is untouched.
