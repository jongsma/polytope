# v0.9 Clean-ups Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the open v0.9 follow-ups (spec A1-A16), delete the legacy Swift PITCH delay, and make TestFlight crash reports readable (spec B), without changing the sound except where the spec says so (A8 per-hit noise, plus the bug fixes A1, A5, A11, A13, A14).

**Architecture:** First freeze the current output with a new per-engine streamed identity guard and a release-bench baseline. Then land the bit-identical trims and refactors (C++ and Swift), each proven by the guard; then the correctness fixes (voice pool, FX); then the one deliberate sound change, per-hit noise (ABI 11 -> 12: a 4-seed bank per track, derived from the track and a hit counter, with a per-seed level scale), which re-records the guards; then calibration latency (measure, and calibrate the playing notes first if over 50 ms); then UI, tests, the legacy deletion, crash reporting, docs and the gate.

**Tech Stack:** C++20 (GroovyDSP), Swift 6, Swift Testing, xcodegen.

**Spec:** `docs/plans/2026-11-04-v09-cleanups-design.md` sections A1-A16 and B (approved 2026-11-04). Read it and the CLAUDE.md "GroovyDSP", "C++ rules" and "Gotchas" sections before any task.

## Global Constraints

- Work only in `/Users/grandcru/git/groovy-box-wt/item-cleanups` (branch `item/v09-cleanups`). Never touch `/Users/grandcru/git/groovy-box`.
- Bit-identical tasks (A3, A4, A6, A7, and A1 / A2 / A5 at 44.1 kHz with in-range values) leave every identity guard unchanged: `StreamedIdentityGuardTests` (Task 1), `CleanupRenderIdentityTests`, `FMBitIdentityTests`, `HandoffIdentityTests`, `TrackLengthIdentityTests`, `VelocityIdentityTests`, `OfflineRenderTests`, `TimbreDriftTests`, `BackgroundExportTests` hashes, and every `*StreamTests` fidelity bound. A guard may be re-recorded only in Task 6 (A8), and only after checking the new render is audible.
- C++: every audio-thread function `GDSP_NONBLOCKING` (repeated on out-of-line definitions); no allocation, lock or ObjC on the audio thread; `-ffp-contract=off` arithmetic order preserved in bit-identical changes. Setup functions (calibrate, prepare, render_hit, create) are unmarked.
- Layer rule: no new per-sample work in the Swift render callback. Swift FX classes (`Sources/GroovyBox/DSP/*`) may change their own loops (they are existing per-sample Swift DSP), but add no per-sample `exp` / `pow`.
- ABI bumps only in Task 6: `gdsp_abi_version()` 11 -> 12, with both pinning tests (`GroovyDSPFoundationTests`, `GroovyDSPScaffoldTests`).
- Files added or removed under `Sources/`: run `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same commit.
- Click checks: run sweeps with the engine's noise params at 0 (gotcha). Render tests start from a fixed hit list and assert the render is audible before comparing (gotcha: `SequencerPattern()` is silent). Tests assert on what the app actually publishes or plays (`streaming.lastSetups`, `StreamingVoices.output`), never on a hand-rebuilt copy.
- Every new test must be seen red once against the unfixed code (or a named mutant) before the fix; note the red in the commit body.
- Commit prefixes: `fix:` / `refactor:` / `test:` / `docs:` / `chore:`; first line < 70 chars; end each message with the attribution lines from the session's system reminder. No emojis anywhere.
- Execution: subagent-driven (an implementer and a reviewer per task, then a whole-branch review). Record every decision made during execution as `Ruling: <decision> — <why> — <cost if wrong>` in the ledger.

## Rulings (Claude's calls; no human is available)

- Ruling (plan review 1): the guard also covers the envelope sub-block path (an ENV routed to a target slot) for each engine Task 2 touches, and a drift > 0 stem-B hit, all recorded before any change — the trims must hold on the env path and on drifted params too — cost if wrong: none.
- Ruling (plan review 2): A8's track index is `Const.tracks.firstIndex(of: trackName) ?? 0`; only track 0's first hit stays identical — cost if wrong: none.
- Ruling (plan review 3): `levelsWithinHalfDb` checks C1 and B3 as well, and `exportIsRepeatable` compares like with like (`prepareTransport` + `renderBlock` against an `OfflineRender` mix, pool against pool) — cost if wrong: none.
- Ruling: **identity guard first** — Task 1 records, on the untouched code, one hash per engine for a three-hit streamed render whose second half carries a synth offset on every target slot, plus variants that sit on each A3 branch (plate on / off and crossing its gate, KarplusStrong bend 0 and loop drive 0, Scanned nonlin 0 and 0.3, VOSIM brightness 0) — the existing guards play the default kit unmodulated and would not see a trim that only breaks under modulation or on the other side of a branch — cost if wrong: a few hundred ms of test time.
- Ruling: **A3 MetallicPartials** skips the FM and carrier phase advance while `c[MP_PLATE] <= 0.01f` and counts the skipped samples; before the phases are next read, and before `fmInc` / `carrierInc` change, it replays the skipped additions with the old increments (`for (; lag > 0; --lag) { fmPhase += fmInc; carrierPhase += carrierInc; }`) — the same float additions in the same order, so the result is bit-identical even when an LFO moves the plate across the gate; the saving is the per-sample adds while the plate stays off for the whole voice — cost if wrong: none (the guard's crossing variant proves it).
- Ruling: **A3 KarplusStrong**: `pow(2, (bend / 12) * exp(-t / bendTime))` cannot be hoisted bit-exactly (its argument decays every sample). The trim is: cache `tanh(0.25f * ld)` per voice, recomputed only when `ld` changes; cache `bend / 12.0f` when `c[KS_BEND]` changes; and when `c[KS_BEND] == 0` skip `exp` / `pow` (`p = fmin(fmax(note, 20), 4000)`, exactly what `note * pow(2, 0)` gives). The `pow(10, -3 / (ring * p))` per sample stays (not in the spec) — cost if wrong: smaller saving than the TODO hoped; the bench shows it.
- Ruling: **A3 Scanned**: `dt` is already hoisted (computed once per `step`, `Scanned.cpp:52`); only the `nl > 0.001f` branch is hoisted, by splitting the force loop into two loops — cost if wrong: none.
- Ruling: **A3 VOSIM is already done (unreachable)**: `powf(pb, sharp)` only runs when `bright > 0.01f`, where `sharp = 1 + bright * 3 >= 1.03`, so the exponent is never 1 (`Vosim.cpp:51-57`; Swift `VosimEngine.swift:86`). No code change; the TODO line is ticked with this evidence — cost if wrong: none.
- Ruling: **A3 Modal**: `strikeEnv.set` runs only while `i < strikeN` and only when `fmax(c[MD_STRIKE_DECAY], 0.0001f)` differs from the last value set (or on the first coefficient pass); `DecayEnv::set` is a pure function of its inputs, so skipping it is bit-exact — cost if wrong: none.
- Ruling: **A4 helper** `gdsp::OutputStage` in `DSPCore.h` (HighpassD + its last cutoff; `process` = high-pass, then `preSat ? x : saturate(x * gain, drive) * scale`, then the peak) used by FM2Voice, FM4Voice and PhaseDistVoice with scales 0.45, 0.45, 0.5. PhaseDist keeps its own low-pass ahead of the stage — cost if wrong: none (bit-identical, `FMBitIdentityTests` and the guard).
- Ruling (plan review 7): **A5** applies only to the slots the C++ reads with `int(...)`: `body_layers` (LayeredTransient), `body_modes` (Modal), `sc_masses` (Scanned), listed by key in `StreamedEngines` (`truncatedSlotKeys`); `vo_pulses` is an LFO target read per period and stays as is. In `gdspParams`, when `Float(v)` is integral and further from zero than `v`, it is stepped one ulp toward zero, so `int(f) == Int(v)` as in Swift. Every other slot is untouched (bit-identical) — cost if wrong: a 1-ulp change on those three slots when set just below an integer, inaudible.
- Ruling: **A6** caches slot keys and target-key sets per engine id in one `static let` dictionary built from `StreamedEngines.registry` (main / publisher threads only; never read on the audio thread) — cost if wrong: none.
- Ruling: **A7** stores `publishedNoteIndices: [Int]` on `TrackState`, filled for every track at publish (`SequencerPattern.recomputeGrooveSamples`, renamed `preparePublished(stepSamples:)`; all four call sites). The callback reads it; when it is shorter than the step (a pattern that never went through publish, e.g. a hand-built test pattern) it falls back to `StreamedEngines.resolveNoteIndex`, so by-value test paths stay identical. `noteIndex` stays warmed — cost if wrong: none.
- Ruling: **A1 sane range** for a tonal note: NaN or <= 0 is the fallback C2 (as today's `noteOrFallback`), anything else is clamped to 8...8000 Hz (`gdsp::sanitizeNoteHz`), applied at `handleTrigger` (the setup's `noteHz[ni]`), `gdsp_calibrate_seeded` and `gdsp_render_hit`; percussion keeps 0. The note table spans 32.7-246.9 Hz, so real notes are untouched — cost if wrong: a hostile preset plays a clamped pitch instead of silence.
- Ruling: **A1 target flag**: the fractional-length latch in `renderVoice` (both paths) reads the tune / detune row only when `info->slots[slot].target` is set, like `live[]` already does. Every engine's Tune and Detune slots are targets today, so no behavioural test is possible; the guards prove it changes nothing — cost if wrong: none.
- Ruling: **A2 sample-rate caps**: storage is sized for `gdsp::kMaxSampleRate = 96000` (Waveguide line 8192, exciter 9632; PitchSweep KS line 1208); each voice derives its own power-of-two line mask (Waveguide: smallest power of two >= `ceil(sr / 20 * 1.05) + 4`) and caps (`int(sr / 80) + 2` for PitchSweep) from the sample rate at trigger, and clears only the masked length. At 44.1 kHz the mask is 4095 and the caps never bind, exactly as today (bit-identical, same memset size); above 96 kHz lengths are still clamped to storage, never overrun. KarplusStrong is left as is (out of the spec; its header documents the safe clamp above 81.8 kHz) — cost if wrong: about 1.2 MB more for the 32 voice slots. Ruling (plan review 6): the new `sizeof(GDSPHandle)` is about 3.63 MB against the `< 4 MB` `static_assert` in `VoicePool.h:85`, leaving about 0.37 MB headroom; Task 4 prints the measured size in its commit body and does not raise the assert.
- Ruling: **A10 is already done in mechanism**: since the choke-groups work (2026-11-01) `StreamingVoices.addChoke` defers a choke past the block end in order with triggers (`prepareBlock`), and the pool cuts a fresh voice at or after the choke's offset unless spared, so a choke cancels a deferred trigger. What was missing is the test the spec asks for; Task 4 adds it at the voice-pool level and through the pipeline with swing — cost if wrong: if the new test is red, fix the queue in Task 4.
- Ruling: **A8 seed bank**: `GDSP_SEED_BANK = 4` seeds per track, `gdsp_bank_seed(track, k) = 0x5EED + 4 * track + k` (so track 0, k 0 is today's seed; the `Rng` seed hash makes neighbours unrelated). The track index comes from `Const.tracks.firstIndex(of: trackName) ?? 0`; only track 0's first hit (k 0) stays identical, every other track's sound changes from its first hit. The pool keeps a per-track hit counter (reset by `gdsp_reset`); each trigger takes `k = counter++ % 4`, so a same-step stem A / stem B pair and successive hits get different seeds. Each seed's aux is prepared with its own seed; its level is matched by a per-seed scale `rms(seed 0) / rms(seed k)` of the unity-gain pre-saturation calibration render at the reference note (C2 for tonal engines, the single calibration for percussion), applied on top of the seed-0 peak calibration per note, so the gain stays fixed per voice and normalisation stays ahead of saturation — cost if wrong: on a tonal engine a far note's seed level may differ more than at C2; Task 6's test checks C1, C3 and B3 too, and if it fails the fallback is a per-note scale table (`seedScale[4][21]`).
- Ruling (plan review 4): **A8 calibration cost** is +4 stats renders (seed 0 included, for its RMS) and +3 prepares per param set, x2 with drift: about +20 % for tonal engines (21 notes plus 4) and 4-5x for percussion (1 calibration becomes 5, on short hits). Only the per-note fallback table would make tonal calibration about 4x. Task 7's phase 1 includes the seed stats renders — cost if wrong: Task 7 measures it.
- Ruling: **A8 layout**: `GDSPTrackSetup` keeps `aux` / `auxDrifted` as seed 0 and appends `auxSeeds[3][16]`, `auxSeedsDrifted[3][16]`, `seedScale[4]`, `seedScaleDrifted[4]`; the pool treats a non-finite or <= 0 scale as 1, so hand-built setups in tests and hostile setups still sound — cost if wrong: none.
- Ruling: **A9** — measure first (release bench, Task 7). If the worst invalidate-to-publish latency during a simulated knob drag (plan review 5) for Waveguide (default, with and without drift) and Scanned heavy (128 masses, sim speed 4, drift on) stays at or under 50 ms, record the numbers and stop. Otherwise the publisher calibrates the playing notes first (the note indices of the track's on-steps within its length, stems included; C2 when there are none), publishes, then calibrates all 21 and publishes again, each publish under the generation check; notes not yet calibrated in phase 1 copy the gain of the nearest calibrated note (lower one on a tie). Percussion engines have one calibration and stay single-phase — cost if wrong: for a few ms a note added to the pattern during phase 2 plays at a neighbour's gain.
- Ruling (plan review 5): A9 is judged on the worst invalidate-to-publish time through `StreamedSetupPublisher` under invalidations every ~16 ms (worst of 9 runs), not on one `setup` call; where that cannot be measured, `2 x setup <= 50 ms` is the bound — a drag can land just after a calibration starts, so the user waits for up to two — cost if wrong: none.
- Ruling: **A11**: under TIME modulation the Euclidean tap-set change crossfades too: the glide path reads the old set at `prevTapSlots * spp` and the new set at `tapSlots * spp` with the same 512-sample ramp, and the glide no longer cancels a pending crossfade. A second change during a crossfade starts a new one from the set that was playing (the existing rule) — cost if wrong: one block of double echo, as on the unmodulated path.
- Ruling: **A13**: under glide, `lineGains` use each slew's position at block start (`slewN.current`); per-sample `exp` is not allowed. Settled, `current == target`, so unmodulated output is bit-identical — cost if wrong: a gain that lags the read position by up to one block, inaudible.
- Ruling: **A14**: a sample-rate change counts as a fresh start in FDN, Diffusion and Plate (slews and gain ramps snap; Plate also recomputes its lengths, which it does not do today). Spring already does it (`SpringReverb.swift:217`); Granular and Modal have no length slews — cost if wrong: none; the app runs at a fixed 44.1 kHz today.
- Ruling: **A12** hides the entries (as the spec says), it does not mark them inactive: `ModTargetMenuModel.sections` takes `multiStem: Bool`; an existing binding on a hidden target keeps its row text and keeps working if the track switches back — cost if wrong: none.
- Ruling: **A15**: every way the editor closes (X, Esc, menu) goes through `showEditor`, so `ContentView` calls `engine.modAssign.editorClosed()` from `.onChange(of: showEditor)`; `editorClosed()` cancels only when assigning — cost if wrong: none.
- Ruling: **A16 trailing glide**: MIX already returns to base on all 11 effects (`mixReturnsToBase`, delays 1-5 and reverbs 1-6, since 5447a60b); the gap is the other `BlockRamp`s (Granular density and feedback, Modal drive, Spring feedback / tone / drive, Plate tank feedback), which get the same return-to-base click test — cost if wrong: none.
- Ruling: **A16 stress RNG**: seed `DelayModulationTests.stress`, `ReverbModulationTests.stress` and `TypedParamsStressTests` with `SplitMix64` (`ConcurrentEditStressTests` is already seeded) — cost if wrong: none.
- Ruling: **A16 B5 nits**: the Pulsar sweep doc comment already names `pu_formant_mix` as latched (`PulsarStreamTests.swift:131-134`): already done. The Scanned note and the VOSIM window remain (the window is fixed in Task 4 with A2).
- Ruling: **legacy PitchShift**: delete `LegacyPitchShiftDelay`, `PitchShiftABRender` and `legacyFailsContract`; its measured numbers (worst 412.69 cents, 13.19 dB) move into `DELAY_EFFECTS.md` as history. The bench case becomes `pitchShiftCpp`: six C++ instances alone, printing mean / p99 / max with no pass bound; Task 1's baseline holds its "new" numbers for the no-slower check — cost if wrong: no automatic bound on PITCH CPU; the gate's mean comparison covers it.
- Ruling: **B1**: the generated project already has `DEBUG_INFORMATION_FORMAT = dwarf-with-dsym` for Release (xcodegen's preset default, `project.pbxproj:1810`); `project.yml` now sets it explicitly under `settings.configs.Release`, so it no longer depends on the preset — cost if wrong: none.
- Ruling: **"no case slower"**: a release-bench case counts as slower when its mean is more than 5 % above Task 1's baseline mean in two consecutive runs (5 % is the timer noise the PitchShift plan measured); p99 is reported, max is ignored (groovy-verify) — cost if wrong: a real regression under 5 % slips through.
- Ruling (Task 7): **A9 measured over 50 ms, phase 1 implemented.** Before: worst drag-to-publish 22.2 ms (Waveguide), 85.0 ms (Waveguide drift 0.15), 256.6 ms (Scanned heavy drift 0.15). After: phase 1 worst 12.5 / 25.2 / 48.4 ms; the full 21-note publish follows at 35 / 72 / 235 ms. A running job also checks its generation before each note calibration and render group and abandons a superseded value, since without that a drag landing during a phase 2 waits a whole full calibration (Waveguide drift: 40 + 25 ms); phase 1 always calibrates the reference note C2 too, because the A8 seed scales are taken there — cost if wrong: Scanned heavy with drift sits 2-3 ms under the bar; a heavier Scanned setting or two playing notes far apart can pass 50 ms (it is the engine's own hit render length, not the queue).
- Ruling (final review): **A9 limit with several playing notes.** `calibrationLatency` "Scanned heavy drift 4 notes" (E1, A1, G2, D3 playing, drift 0.15): phase 1 worst 66.3 ms, over the 50 ms bar; the single-note case measured 50.0 ms in the same run. Limiting phase 1 to the most recently triggered notes was not taken: the publisher has no playhead, and even one note plus the reference C2 and the A8 seed stats renders (10 Scanned heavy renders of about 3.3 ms with drift) sits at the bar, so the cap would not make the bound hold. Recorded as the engine's own render cost: phase 1 is about (2 + notes + 3) x 2 renders of the hit; Waveguide (any note count tested) and Scanned at its defaults stay well under — cost if wrong: on Scanned heavy with drift and several playing notes a knob drag is heard up to about 70 ms late.
- Ruling: **forward compatibility** (spec "Not in this item"): one sentence in the manual's LFO routing page that a session saved here and opened in an older build drops bindings to targets that build does not know — cost if wrong: none.

## Review Focus

1. A transport restart, then the same pattern exported twice: the hit counter resets with the pool, so both exports are bit-identical and live playback after `prepareTransport` equals the export (Task 6, `exportIsRepeatable`).
2. The voice pool created at 48 kHz and 96 kHz: the lowest Waveguide note (C1, Tune -12) and the PitchSweep KS membrane at its 80 Hz floor read their exact lengths and render finite (Task 4, `capsFollowSampleRate`).
3. A knob drag during phase 2 of a calibration: a stale phase-2 publish never lands after a newer phase-1 publish, and the last setup published equals the full setup of the newest params (Task 7, `supersededPhaseTwoNeverPublishes`).
4. Two Euclidean STEPS changes less than 512 samples apart while TIME is modulated: no click at either change (Task 5, `twoQuickChangesNoClick`).
5. An LFO bound to Pan spread on a multi-stem track whose rhythm mode becomes single-stem: the binding row still names it and the picker no longer lists it (Task 8, `hiddenTargetKeepsBindingRow`).

## Measurements

(Filled in by Task 1 and Task 7: release-bench baseline means and p99 per case, calibration latencies.)

**Task 1 baseline** (release bench on the untouched tree at 94952a16, two runs, ms per 512-frame callback; `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`). Both runs also tripped the existing `cpuMax / budgetMs < 0.25` max check on "Waveguide screams switching top" (and run 1 on "Waveguide ladders switching top"): pre-existing, max is ignored per the "no case slower" ruling.

| Case | Run 1 mean | Run 1 p99 | Run 2 mean | Run 2 p99 |
|---|---|---|---|---|
| Waveguide | 0.6028 | 0.7959 | 0.6081 | 0.7651 |
| PitchSweepDrum | 0.6479 | 0.8604 | 0.6520 | 0.8585 |
| DualOscNoise | 0.8059 | 1.0360 | 0.8179 | 1.0635 |
| MetallicPartials | 0.5881 | 0.7579 | 0.5965 | 0.7884 |
| MetallicPartials heavy | 1.1960 | 1.5496 | 1.2054 | 1.5232 |
| LayeredTransient | 0.6805 | 0.9173 | 0.6864 | 0.9415 |
| KarplusStrong | 1.2224 | 1.5642 | 1.2373 | 1.5662 |
| Modal | 0.5865 | 0.7651 | 0.5897 | 0.7597 |
| Modal heavy | 0.8739 | 1.1110 | 0.8862 | 1.1250 |
| FM2Op | 0.6275 | 0.8177 | 0.6338 | 0.8191 |
| FM4Op | 1.2674 | 1.5451 | 1.2954 | 1.6226 |
| FM4Op heavy | 1.5986 | 1.9593 | 1.5834 | 1.8661 |
| PhaseDist | 1.1798 | 1.4919 | 1.1910 | 1.4975 |
| VOSIM | 0.5881 | 0.7665 | 0.5958 | 0.7917 |
| VOSIM heavy | 0.8178 | 1.0273 | 0.8243 | 1.0772 |
| Pulsar | 0.4338 | 0.5717 | 0.4409 | 0.5776 |
| Stochastic | 0.3700 | 0.4863 | 0.3732 | 0.4952 |
| Scanned | 0.5181 | 0.6673 | 0.5298 | 0.6967 |
| Scanned heavy | 1.5824 | 1.9692 | 1.6110 | 1.9962 |
| QuindarTone | 0.4561 | 0.6029 | 0.4641 | 0.6035 |
| Waveguide all filters | 1.1102 | 1.4205 | 1.1391 | 1.4395 |
| Waveguide all ladders | 1.8582 | 2.2500 | 1.8949 | 2.2202 |
| Waveguide ladders switching | 1.6157 | 2.2957 | 1.6202 | 2.2717 |
| Waveguide all screams | 1.7069 | 2.0879 | 1.6991 | 2.0646 |
| Waveguide screams switching | 1.7032 | 2.1864 | 1.6966 | 2.1638 |
| Waveguide all screams top | 1.9054 | 2.2598 | 1.8875 | 2.2780 |
| Waveguide screams switching top | 1.9708 | 2.5586 | 1.9102 | 2.5303 |
| Waveguide all ladders top | 2.0053 | 2.3969 | 2.0188 | 2.3676 |
| Waveguide ladders switching top | 1.7117 | 2.4194 | 1.7649 | 2.3918 |
| Waveguide all filters steady | 1.0450 | 1.3143 | 1.0778 | 1.2844 |
| Waveguide all ladders steady | 1.7301 | 2.0929 | 1.7303 | 2.0281 |
| Waveguide all screams steady | 1.5470 | 1.9002 | 1.5199 | 1.6909 |
| Waveguide sends | 0.8844 | 1.0932 | 0.8941 | 1.1202 |
| Waveguide sends switching | 0.8729 | 0.9822 | 0.8960 | 1.1099 |
| Waveguide PerBand sends | 0.9258 | 1.0873 | 0.9356 | 1.0557 |
| Waveguide PITCH sends | 0.8602 | 1.0679 | 0.8825 | 1.0293 |
| Waveguide envelopes | 1.1759 | 1.4645 | 1.2044 | 1.4094 |
| PITCH grain 60 (new) | 0.0516 | 0.0951 | 0.0528 | 0.0963 |
| PITCH grain 20 (new) | 0.0795 | 0.1330 | 0.0814 | 0.1335 |

**Task 12 gate bench** (release, head of Task 11 plus the Task 12 docs, two runs, ms per 512-frame callback; delta = mean against the lower of Task 1's two baseline means). No case is more than 5 % slower in either run (worst +4.3 %, "Waveguide sends switching" run 1, +0.3 % in run 2), so none is slower under the ruling. Neither run tripped the max check. PhaseDist is about 18 % faster (A4 output stage) and Scanned heavy about 8.5 % faster (A3 branch hoist). `calibrationLatency` in the same runs: phase 1 worst 12.2 / 12.4 ms (Waveguide), 25.6 / 24.9 ms (drift), 43.1 / 49.0 ms (Scanned heavy drift).

| Case | Run 1 mean | Run 1 p99 | Run 1 delta | Run 2 mean | Run 2 p99 | Run 2 delta |
|---|---|---|---|---|---|---|
| Waveguide | 0.5921 | 0.6981 | -1.8% | 0.5926 | 0.6983 | -1.7% |
| PitchSweepDrum | 0.6316 | 0.7491 | -2.5% | 0.6309 | 0.7485 | -2.6% |
| DualOscNoise | 0.7891 | 0.9417 | -2.1% | 0.8021 | 0.9753 | -0.5% |
| MetallicPartials | 0.5801 | 0.7124 | -1.4% | 0.6039 | 0.7407 | +2.7% |
| MetallicPartials heavy | 1.2208 | 1.4636 | +2.1% | 1.1853 | 1.4145 | -0.9% |
| LayeredTransient | 0.6956 | 0.8283 | +2.2% | 0.6681 | 0.8060 | -1.8% |
| KarplusStrong | 1.2253 | 1.4548 | +0.2% | 1.2034 | 1.4165 | -1.6% |
| Modal | 0.5702 | 0.6536 | -2.8% | 0.5699 | 0.6529 | -2.8% |
| Modal heavy | 0.8557 | 1.0052 | -2.1% | 0.8560 | 1.0057 | -2.0% |
| FM2Op | 0.6343 | 0.7311 | +1.1% | 0.6349 | 0.7315 | +1.2% |
| FM4Op | 1.2601 | 1.5088 | -0.6% | 1.2601 | 1.5102 | -0.6% |
| FM4Op heavy | 1.5807 | 1.8567 | -0.2% | 1.5815 | 1.8595 | -0.1% |
| PhaseDist | 0.9681 | 1.1313 | -17.9% | 0.9671 | 1.1297 | -18.0% |
| VOSIM | 0.5780 | 0.6861 | -1.7% | 0.5833 | 0.6918 | -0.8% |
| VOSIM heavy | 0.8001 | 0.9387 | -2.2% | 0.8049 | 0.9481 | -1.6% |
| Pulsar | 0.4261 | 0.5060 | -1.8% | 0.4259 | 0.5065 | -1.8% |
| Stochastic | 0.3616 | 0.4074 | -2.3% | 0.3611 | 0.4060 | -2.4% |
| Scanned | 0.4955 | 0.5639 | -4.4% | 0.5000 | 0.5745 | -3.5% |
| Scanned heavy | 1.4479 | 1.7086 | -8.5% | 1.4477 | 1.7081 | -8.5% |
| QuindarTone | 0.4494 | 0.5394 | -1.5% | 0.4495 | 0.5396 | -1.4% |
| Waveguide all filters | 1.0925 | 1.2414 | -1.6% | 1.0895 | 1.2365 | -1.9% |
| Waveguide all ladders | 1.8116 | 1.9768 | -2.5% | 1.8111 | 1.9792 | -2.5% |
| Waveguide ladders switching | 1.5798 | 2.1321 | -2.2% | 1.5722 | 2.1166 | -2.7% |
| Waveguide all screams | 1.6579 | 1.8192 | -2.4% | 1.7054 | 1.8812 | +0.4% |
| Waveguide screams switching | 1.6912 | 2.1464 | -0.3% | 1.6970 | 2.1560 | +0.0% |
| Waveguide all screams top | 1.8490 | 2.0040 | -2.0% | 1.8550 | 2.0217 | -1.7% |
| Waveguide screams switching top | 1.8751 | 2.3951 | -1.8% | 1.8789 | 2.4121 | -1.6% |
| Waveguide all ladders top | 1.9637 | 2.1235 | -2.1% | 1.9613 | 2.1098 | -2.2% |
| Waveguide ladders switching top | 1.6796 | 2.2460 | -1.9% | 1.6795 | 2.2476 | -1.9% |
| Waveguide all filters steady | 1.0267 | 1.1647 | -1.8% | 1.0275 | 1.1670 | -1.7% |
| Waveguide all ladders steady | 1.7655 | 1.9146 | +2.0% | 1.6969 | 1.8480 | -1.9% |
| Waveguide all screams steady | 1.5761 | 1.7105 | +3.7% | 1.5135 | 1.6478 | -0.4% |
| Waveguide sends | 0.9078 | 1.0177 | +2.6% | 0.8738 | 0.9822 | -1.2% |
| Waveguide sends switching | 0.9105 | 1.0209 | +4.3% | 0.8756 | 0.9852 | +0.3% |
| Waveguide PerBand sends | 0.9588 | 1.0689 | +3.6% | 0.9208 | 1.0301 | -0.5% |
| Waveguide PITCH sends | 0.8745 | 0.9940 | +1.7% | 0.8397 | 0.9537 | -2.4% |
| Waveguide envelopes | 1.1401 | 1.2877 | -3.0% | 1.1398 | 1.2887 | -3.1% |
| PITCH grain 60 (new) | 0.0498 | 0.0885 | -3.5% | 0.0498 | 0.0881 | -3.5% |
| PITCH grain 20 (new) | 0.0770 | 0.1251 | -3.1% | 0.0773 | 0.1256 | -2.8% |

**Final review calibration latency** (release, same case set plus "Scanned heavy drift 4 notes", one run): phase 1 / full / setup: Waveguide 12.4 / 35.0 / 20.4 ms; Waveguide drift 25.7 / 72.8 / 40.7 ms; Scanned heavy drift (one note) 50.0 / 234.7 / 160.2 ms; Scanned heavy drift 4 notes 66.3 / 254.0 / 159.9 ms. See "Ruling (final review)".

**Task 7 calibration latency** (release, `calibrationLatency`, Apple Silicon; a 1 s drag of BRIGHTNESS with an `invalidate` every 16 ms, then a last value; worst of 9 runs; `setup` = one `StreamedEngines.setup`, median of 9, A8 seed renders included). The bass track plays E1 on step 0.

| Case | Before: drag-to-publish | setup | After: drag-to-first-publish (phase 1) | drag-to-full-publish | setup |
|---|---|---|---|---|---|
| Waveguide defaults, drift 0 | 22.2 ms | 19.7 ms | 11.9 / 12.5 ms | 34.2 / 35.0 ms | 19.7 ms |
| Waveguide defaults, drift 0.15 | 85.0 ms | 40.6 ms | 25.0 / 25.2 ms | 72.0 / 72.1 ms | 40.7 ms |
| Scanned heavy (128 masses, sim speed 4), drift 0.15 | 256.6 ms | 160.0 ms | 48.4 / 46.9 ms | 234.8 / 234.5 ms | 160.0 ms |

Before, two of the three worst cases were over 50 ms (and `2 x setup` was over 50 ms for both drift cases), so A9's phase 1 went in. After (two runs), every phase-1 worst case is at or under 50 ms; Scanned heavy is the closest (each of its ten phase-1 hit renders, two notes plus three seed stats renders per param set, costs about 3.3 ms).

---

### Task 1: Identity guard and baselines

**Files:**
- Create: `Tests/GroovyBoxTests/StreamedIdentityGuardTests.swift`
- Modify: this plan's "Measurements" section (numbers only; not committed by the task — the loop commits the plan)

**Interfaces:**
- Produces: `StreamedIdentityGuardTests.render(_ c: GuardCase) -> [Float]` (track 0 left channel, all blocks concatenated) and `static let cases: [GuardCase]`, `GuardCase(name: String, engine: String, params: [String: Double], offsets: [String: Double])`. Task 6 re-records its hashes.

- [ ] **Step 1: Write the guard.** One case per entry of `StreamedEngines.registry` at `defaultParams`, plus: `MetallicPartials plate off` (`plate_shimmer` 0), `MetallicPartials plate crossing` (`plate_shimmer` 0 with offset +0.6 on that slot), `KarplusStrong bend 0` (`ks_bend` 0), `KarplusStrong drive 0` (`ks_loop_drive` 0), `Scanned nonlin 0` and `Scanned nonlin 0.3` (both `sc_masses` 128), `VOSIM bright 0` (`vo_brightness` 0), `Modal long strike` (`strike_decay` at its upper bound); an `ENV` case for each engine Task 2 touches (MetallicPartials, Modal, KarplusStrong, Scanned, FM2Op, FM4Op, PhaseDist): one trigger envelope (ENV 1, triggered by track 0, published with `publishEnvelopes`) routed to a continuous target slot at amount 0.5, so the envelope sub-block path in `renderVoice` runs; and `Waveguide drift stem B`: a multi-stem setup with drift 0.15 and the block-30 hit triggered as stem B (`stemB: 1`, `panRole: 1`). All cases are recorded on the untouched tree, before any other task. Render: `StreamingVoices(sampleRate: Const.sampleRate)`, setup from `StreamedEngines.setup(engine:params:drift: 0, trackName: "kick")` published on track 0; 90 blocks of 512; triggers at block 0 (offset 0), block 30 (offset 100), block 60 (offset 300), note indices 7, 14, 3 for tonal engines (-1 otherwise); from block 45 on, a synth offset row with, for each target slot `s`, `0.3 * sin(2 pi * (block - 45) / 20 + s)` (plus the case's fixed `offsets`), tagged with the engine id. `#expect(peak > 1e-3)` before `#expect(fingerprint(x) == expected[name])` with the message `"\(name): got 0x\(hex)"`.
- [ ] **Step 2: Record.** Run `swift test --filter StreamedIdentityGuardTests` with placeholder expectations, paste the reported hashes, run again: all PASS. Run it twice more: the hashes are stable.
- [ ] **Step 3: Release-bench baseline.** On this untouched tree: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`, twice. Paste each case's mean and p99 (both runs) into "Measurements", including the PITCH case's "new" numbers.
- [ ] **Step 4: Commit.** `git add Tests/GroovyBoxTests/StreamedIdentityGuardTests.swift && git commit -m "test: per-engine streamed identity guard"`

### Task 2: Bit-identical C++ trims and shared output stage (A3, A4)

**Files:**
- Modify: `Sources/GroovyDSP/MetallicPartials.cpp/.h`, `Modal.cpp/.h`, `KarplusStrong.cpp/.h`, `Scanned.cpp`, `FM.cpp/.h`, `PhaseDist.cpp/.h`, `DSPCore.h`

**Interfaces:**
- Produces: `struct gdsp::OutputStage { HighpassD hp; float lastHp = -1; void reset() GDSP_NONBLOCKING; void setHp(float hz, float sr) GDSP_NONBLOCKING; float process(float sig, float gain, float drive, float scale, bool preSat, float &peak) GDSP_NONBLOCKING; }` (`setHp` only acts when `hz != lastHp`).

- [ ] **Step 1: MetallicPartials** phase lag per the ruling (member `int32_t phaseLag`, zeroed at trigger; flushed before the `fmInc` / `carrierInc` update and before the plate branch reads the phases).
- [ ] **Step 2: Modal** guard per the ruling (member `float lastStrikeDecay`).
- [ ] **Step 3: KarplusStrong** caches per the ruling (members `float lastLd = NAN, tanhBias, lastBend = NAN, bendSemis`; both paths, additive and loop, use `tanhBias`).
- [ ] **Step 4: Scanned** loop split on `nl > 0.001f`.
- [ ] **Step 5: OutputStage** in `DSPCore.h`; FM2Voice, FM4Voice, PhaseDistVoice replace `hp` / `lastHp` and their output lines with it.
- [ ] **Step 6: Verify.** `swift test --filter "StreamedIdentityGuardTests|FMBitIdentityTests|MetallicStreamTests|ModalStreamTests|KarplusStreamTests|ScannedStreamTests|FM2StreamTests|FM4StreamTests|PhaseDistStreamTests"`: PASS with no hash changed; then `swift test`: PASS.
- [ ] **Step 7: Mutant check.** Temporarily drop the MetallicPartials replay loop: `MetallicPartials plate crossing` goes red. Restore.
- [ ] **Step 8: Commit.** `git commit -am "refactor: bit-identical CPU trims in four streamed engines"` (body: VOSIM already unreachable, evidence; FM output stage shared).

### Task 3: Bit-identical Swift refactors (A6, A7)

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `Sources/GroovyBox/Sequencer/PatternView.swift`, `Sources/GroovyBox/Export/ExportSnapshot.swift`, `Sources/GroovyBox/Export/OfflineRender.swift`
- Test: `Tests/GroovyBoxTests/StreamedKitTests.swift`, `Tests/GroovyBoxTests/SequencerPatternTests.swift`

**Interfaces:**
- Produces: `TrackState.publishedNoteIndices: [Int]` (`Const.maxSteps` entries after publish, else empty); `SequencerPattern.preparePublished(stepSamples: Int)` (replaces `recomputeGrooveSamples`; also fills every track's `publishedNoteIndices` with `StreamedEngines.resolveNoteIndex(notes[s])`). `StreamedEngines.slotKeys(for:)`, `targetKeys(for:)`, `isTarget(_:engine:)` keep their signatures.

- [ ] **Step 1: Tests.** `StreamedKitTests.targetCacheMatchesTable`: for every registry engine and every slot key, `isTarget(key, engine:)` equals `gdsp_slot_is_target(kind, slot) != 0`, and `isTarget("not_a_key", engine:)` is false. `SequencerPatternTests.preparePublishedFillsNoteIndices`: a pattern with notes `"E1"`, `"B3"`, `"X9"` on steps 0-2 gives indices 2, 20, 7 after `preparePublished`.
- [ ] **Step 2: Implement** per rulings A6 and A7; the callback's `triggerStreamed` reads `publishedNoteIndices[step]` with the fallback.
- [ ] **Step 3: Verify.** `swift test`: PASS, every identity guard unchanged; `swift test --filter AudioThreadSafetyTests` on its own: PASS.
- [ ] **Step 4: Commit.** `git commit -am "refactor: cache target keys and precompute note indices"`

### Task 4: Voice-pool correctness (A1, A2, A5, A10)

**Files:**
- Modify: `Sources/GroovyDSP/EngineTable.h`, `Engines.cpp`, `VoicePool.cpp`, `Waveguide.h/.cpp`, `PitchSweepDrum.h/.cpp`, `DSPCore.h`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`
- Create: `Tests/GroovyBoxTests/VoicePoolHardeningTests.swift`
- Modify tests: `Tests/GroovyBoxTests/VosimStreamTests.swift:75`, `Tests/GroovyBoxTests/ChokeOffsetTests.swift`, `Tests/GroovyBoxTests/ChokeGroupRenderTests.swift`

**Interfaces:**
- Produces: `float gdsp::sanitizeNoteHz(float hz) GDSP_NONBLOCKING` (EngineTable.h); `gdsp::kMaxSampleRate = 96000`; `gdsp_debug_voice_length` also answers `GDSP_ENGINE_PITCHSWEEP` (returns `ps.ksDelay`).

- [ ] **Step 1: Failing tests** in `VoicePoolHardeningTests`:
  - `hostileNoteRendersFinite` (arguments: every tonal registry engine x `[.nan, .infinity, 1e30, -5]`): `gdsp_render_hit` output all finite; `gdsp_calibrate` returns a finite value > 0; a pool whose published setup has `noteHz[7]` set to the value renders a finite block after a trigger on note index 7.
  - `capsFollowSampleRate` (arguments: 48000, 96000): pool at that rate, Waveguide C1 note with `wg_tune` -12 (below the 20 Hz floor) and `wg_detune` 0 -> `gdsp_debug_voice_length` equals `Float(Int(sr / 20))` (4800 at 96 kHz, today clamped to 4092); PitchSweep with `body_freq` 48 (membrane 81.6 Hz, KS mode) -> length `Int(sr / 81.6)` (1176 at 96 kHz, today 600); both renders finite. Only the 96 kHz case is red before the fix (48 kHz fits today's storage); that is expected.
  - `structuralSlotTruncatesLikeSwift`: LayeredTransient `body_layers` 3.9999999999 gives `int(cont[slot]) == 3` in `gdspParams`, and `gdsp_render_hit` equals the render at `body_layers` 3.
  - `ChokeOffsetTests.chokeCancelsDeferredTrigger`: trigger at offset 600 and choke (`spareSameOffset: false`) at 600 in block 1; block 2 is silent while the control (trigger only) is not. Plus `deferredTriggerFadesAtLaterChoke`: choke at 700: block 2 matches the control on 88..<188 and is 0 from 188 + 180.
  - `ChokeGroupRenderTests.swingDefersHitAndChoke`: two streamed tracks in one group, Lower track wins, `Swing 65%`, block size chosen so the swung step lands past a block end; the upper track's same-step hit is silent from its trigger sample, as in the unswung test.
- [ ] **Step 2: Run** `swift test --filter "VoicePoolHardeningTests|ChokeOffsetTests|ChokeGroupRenderTests"`: hostile and caps cases FAIL (non-finite / 4092 / 600); the choke tests PASS already (A10 ruling; note it in the commit).
- [ ] **Step 3: Implement** rulings A1 (both parts), A2, A5. VosimStreamTests' window becomes `Const.sampleRate / 10`.
- [ ] **Step 4: Verify.** The new tests PASS; `swift test`: PASS, every identity guard unchanged.
- [ ] **Step 5: Commit.** `git commit -am "fix: sanitise noteHz, derive line caps from the sample rate"` (body lists A5 and the A10 tests).

### Task 5: FX correctness (A11, A13, A14)

**Files:**
- Modify: `Sources/GroovyBox/DSP/EuclideanDelay.swift`, `WaveguideDelay.swift`, `FDNReverb.swift`, `DiffusionReverb.swift`, `PlateReverb.swift`
- Test: `Tests/GroovyBoxTests/DelayModulationTests.swift`, `Tests/GroovyBoxTests/ReverbModulationTests.swift`

**Interfaces:**
- Produces (`#if DEBUG`): `WaveguideDelay.debugLineGains() -> [Float]`, `WaveguideDelay.debugSlewCurrents() -> [Float]`, `EuclideanDelay.debugGliding: Bool`.

- [ ] **Step 1: Failing tests.**
  - `DelayModulationTests.euclidLayoutChangeUnderTimeModNoClick` (arguments: steps 16 -> 12, taps 5 -> 3): Euclidean, `dl_feedback` 0, `dl_mix` 1, input `Self.sine`, a constant `.dlTime` offset 0.3 on every block; at block 100 apply the new params through `updateParams(_:prepared:)` with `EuclideanDelay.prepare`; `maxSampleJump` of blocks 99..<103 < `clickThreshold`.
  - `twoQuickChangesNoClick`: as above with block size 128, steps 16 -> 12 at block 400 and 12 -> 9 at block 402.
  - `waveguideGainsFollowSlew`: Waveguide delay, `.dlFreq` offset jumps 0 -> 0.5 at block 20; at blocks 21-23 `debugLineGains()[i] == exp(-6.908 * c_i / 44100 / decay)` where `c_i` is `debugSlewCurrents()[i]` read after the previous block; with no offset (blocks 0-19) the gains equal the target-derived ones.
  - `ReverbModulationTests.sampleRateChangeSnaps` (FDN, Diffusion, Plate, Spring): 20 blocks at 44100, one block at 48000; then `slewSnapshot` currents equal targets.
- [ ] **Step 2: Run** `swift test --filter "DelayModulationTests|ReverbModulationTests"`: the four new tests FAIL (Spring passes; note it).
- [ ] **Step 3: Implement** rulings A11 (`prevTapSlots`, capacity 16), A13, A14.
- [ ] **Step 4: Verify.** New tests PASS; `swift test`: PASS; identity guards unchanged (only modulated Euclidean / Waveguide paths changed).
- [ ] **Step 5: Commit.** `git commit -am "fix: Euclidean tap crossfade under TIME mod, slewed delay gains"` (body: A14 too).

### Task 6: Per-hit noise (A8, ABI 12)

**Files:**
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `GroovyDSP.cpp`, `VoicePool.h/.cpp`, `Engines.cpp`, `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, tests pinning ABI 11, tests that compare a live hit on a track other than 0 against a `0x5EED` render, and every identity guard that changes
- Create: `Tests/GroovyBoxTests/PerHitNoiseTests.swift`

**Interfaces:**
- Produces (C): `GDSP_SEED_BANK = 4`; `uint32_t gdsp_bank_seed(int32_t track, int32_t k)`; `int32_t gdsp_calibrate_stats(int32_t engine, const GDSPParams *params, float noteHz, int32_t sampleRate, uint32_t seed, float *peak, float *rms)` (peak and RMS of the unity-gain pre-saturation hit; returns 0 for an unknown engine); `GDSPTrackSetup` gains `auxSeeds[3][16]`, `auxSeedsDrifted[3][16]`, `seedScale[4]`, `seedScaleDrifted[4]`.
- Produces (Swift): `StreamedEngines.bankSeed(track: Int, k: Int) -> UInt32` (calls `gdsp_bank_seed`); `StreamedEngines.setup(engine:params:drift:trackName:)` fills the new fields and calibrates `gain` with `bankSeed(track, 0)`.

- [ ] **Step 1: Failing tests** in `PerHitNoiseTests` (drift 0, so stems A and B share params):
  - `stemsAndHitsDiffer` (every registry engine whose `gdsp_render_hit` differs between seeds 0x5EED and 0x5EEE): a stem-A and a stem-B trigger on one offset render different hits; two successive hits on one stem differ.
  - `levelsWithinHalfDb` (every registry engine, at C1, C2, C3 and B3 for tonal): the RMS of each of four successive hits is within 0.5 dB of the first.
  - `voiceMatchesBankRender`: hit `h` on track 2 equals `gdsp_render_hit` with `bankSeed(track: 2, k: h % 4)`, `gain[ni] * seedScale[h % 4]` and that seed's aux, over hits 0-4 (the real pool output).
  - `exportIsRepeatable`: two `OfflineRender` mixes of a four-bar Stochastic pattern are bit-identical; and, like against like, a `SequencerEngine` driven by `prepareTransport` then `renderBlock` for the same bars equals that `OfflineRender` mix (same pattern, FX bypass and length as the existing export-matches-playback tests), and a pool played, `reset()`, then played again gives the same blocks both times.
- [ ] **Step 2: Run** `swift test --filter PerHitNoiseTests`: `stemsAndHitsDiffer` and `voiceMatchesBankRender` FAIL.
- [ ] **Step 3: Implement** rulings A8 (bank, counter in `GDSPHandle`, reset in `gdsp_reset`, scale sanitising) and the ABI bump to 12.
- [ ] **Step 4: Re-record.** Run `swift test`; for each identity guard that changed, confirm the case is audible (peak > 1e-3) and that only multi-hit or non-zero-track renders moved (a single first hit on track 0 must not change: if one did, stop and find why), then paste the new hash. List every re-recorded guard with old and new hash in the commit body.
- [ ] **Step 5: Verify.** `swift test`: PASS; `swift test --filter AudioThreadSafetyTests` alone: PASS.
- [ ] **Step 6: Commit.** `git commit -am "fix: per-hit noise seeds with per-seed level matching"`

### Task 7: Calibration latency (A9)

**Files:**
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`; if needed `Sources/GroovyBox/SynthEngines/StreamedEngines.swift`, `Sources/GroovyBox/Sequencer/StreamedSetupPublisher.swift`, `Sources/GroovyBox/Sequencer/StreamingVoices.swift`
- Create (if needed): `Tests/GroovyBoxTests/CalibrationPriorityTests.swift`

**Interfaces:**
- Produces (only if needed): `StreamedEngines.setup(engine:params:drift:trackName:notes: Set<Int>? = nil)`; `StreamedSetupPublisher.playingNotes(_ track: TrackState) -> Set<Int>`; `#if DEBUG StreamingVoices.publishLogForTesting: [(track: Int, setup: GDSPTrackSetup)]` (recorded while `logPublishesForTesting` is true).

- [ ] **Step 1: Bench case** `calibrationLatency` (release, `GROOVY_BENCH=1`), per plan review 5: drives a real `StreamedSetupPublisher` with a `StreamingVoices`, calls `invalidate` with a changed knob value every 16 ms for 1 s (a knob drag), then once more, and times from the last `invalidate` to the publish of that last value (seen via the publish log); worst of 9 runs. Cases: Waveguide defaults with drift 0 and 0.15, and Scanned with `sc_masses` 128, `sc_sim_speed` 4, drift 0.15. It also prints the single `StreamedEngines.setup` time (median of 9). Prints `CALIB <case> drag-to-publish <ms> | setup <ms>`.
- [ ] **Step 2: Measure** in release; record the numbers in "Measurements" and as a Ruling. If every drag-to-publish worst case is <= 50 ms (equivalently, if no worst case is measured, `2 x setup <= 50 ms`, since a drag can land just after a calibration starts): commit the bench case (`test: bench calibration latency`) and skip to Task 8.
- [ ] **Step 3: Failing tests** in `CalibrationPriorityTests`: `playingNoteFirst`: a Waveguide track with E1 on steps 0 and 8; after a knob change and `waitUntilIdle`, the log holds two publishes for the track: the first's `gain[2]` equals `StreamedEngines.setup(...)` (full) `gain[2]`, the second equals the full setup in every gain. `supersededPhaseTwoNeverPublishes`: two invalidations back to back; the last publish equals the full setup of the second params, and no publish of the first params follows any publish of the second. `percussionSinglePhase`: a PitchSweepDrum change publishes once.
- [ ] **Step 4: Implement** ruling A9; the bench also prints the drag-to-first-publish latency with phase 1 on. Phase 1 (including the seed stats renders) must measure <= 50 ms worst case for a single playing note; if Scanned heavy does not, record the number as a Ruling (it is the engine's own hit length, not the queue).
- [ ] **Step 5: Verify** `swift test`: PASS; release bench case prints both numbers.
- [ ] **Step 6: Commit.** `git commit -am "fix: calibrate the playing notes first after a knob change"`

### Task 8: Modulation UI (A12, A15)

**Files:**
- Modify: `Sources/GroovyBox/Views/Routing/ModTargetMenuModel.swift`, `Sources/GroovyBox/Views/Routing/ModBindingList.swift`, `Sources/GroovyBox/Models/ModulationAssignState.swift`, `Sources/GroovyBox/ContentView.swift`
- Test: `Tests/GroovyBoxTests/ModTargetMenuModelTests.swift`, `Tests/GroovyBoxTests/ModulationAssignStateTests.swift`, `Tests/GroovyBoxTests/LFOBindingRowTextTests.swift`

**Interfaces:**
- Produces: `ModTargetMenuModel.sections(for:sound:implemented:multiStem: Bool = false)`; `@MainActor ModulationAssignState.editorClosed()`.

- [ ] **Step 1: Failing tests.** `mixHidesSilentPan`: the Mix section lists `.gain`, `.panSpread` (no `.pan`) with `multiStem: true`, and `.gain`, `.pan` (no `.panSpread`) with `false`. `editorCloseEndsAssign`: after `begin(...)`, `editorClosed()` leaves `isAssigning` false; without assigning it is a no-op. `hiddenTargetKeepsBindingRow`: a `.panSpread` binding's row text is unchanged when its track is single-stem.
- [ ] **Step 2: Run**: the first two FAIL (missing API).
- [ ] **Step 3: Implement** rulings A12 (`ModBindingList` passes the binding track's `stemA != nil && stemB != nil`) and A15.
- [ ] **Step 4: Verify** `swift test`: PASS.
- [ ] **Step 5: Commit.** `git commit -am "fix: hide silent pan targets, end assign mode with the editor"`

### Task 9: Test follow-ups (A16)

**Files:**
- Modify: `Tests/GroovyBoxTests/DelayModulationTests.swift`, `ReverbModulationTests.swift`, `ModTargetTests.swift`, `TypedParamsStressTests.swift`, `BlockRampTests.swift`, `ScannedStreamTests.swift` (doc comment), `Sources/GroovyDSP/Vosim.cpp` (comment only)

- [ ] **Step 1: `targetIsAudible`** (delay and reverb): generate the arguments from `ModTarget.allCases` x types where `knob(delayType:)` / `knob(reverbType:)` is non-nil and the target is active at the probe settings (`isActive(in:)`), replacing the hand lists. A pair that comes out silent gets its probe fixed (e.g. feedback above 0 for loop targets), never an exclusion without a one-line reason in the test.
- [ ] **Step 2: `rangesInsideClamp`**: a test-local table maps every `ModTarget` with an FX knob (per delay / reverb type where the field differs) to its `TrackFXUIState` key path; a completeness check fails when a target with a knob is missing from the table.
- [ ] **Step 3: Seed** the three stress tests (ruling).
- [ ] **Step 4: Euclidean return-to-base**: `.dlTime` offset 1 for 86 blocks, then none: no click after (`maxSampleJump` < `clickThreshold`) and `debugGliding` is false within 2 s.
- [ ] **Step 5: Trailing glide**: `rampReturnsToBase` over the non-MIX `BlockRamp` targets (ruling; map each ramp to its `ModTarget` by reading the effect's `applyModulation`): held +0.5 for 86 blocks, then none, no click.
- [ ] **Step 6: BlockRamp `zeroLength` bites**: after `begin(target: 0.9, frames: 0)`, `next()` is finite and `<= 0.9 + 1e-6`. Mutant check: dividing by `Float(frames)` turns it red. Restore.
- [ ] **Step 7: Nits**: Scanned sweep doc comment notes that `sc_sim_speed` and `sc_stiffness` have m / s < 1 on the Sine base; `Vosim.cpp` gets a comment that the `(p + 1) * ps[k] > period` guard is unreachable and kept to mirror Swift.
- [ ] **Step 8: Verify** `swift test`: PASS (note the new count). **Commit:** `git commit -am "test: fill modulation coverage gaps and seed stress tests"`

### Task 10: Delete the legacy PITCH delay

**Files:**
- Delete: `Sources/GroovyBox/DSP/LegacyPitchShiftDelay.swift`, `Tests/GroovyBoxTests/PitchShiftABRender.swift`
- Modify: `Tests/GroovyBoxTests/PitchShiftContractTests.swift` (remove `legacyFailsContract` and its comment block), `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (`pitchShiftCppVsSwift` -> `pitchShiftCpp`), `Sources/GroovyBox/DSP/PitchShiftDelay.swift` (header comment), `docs/engines/DELAY_EFFECTS.md`, `GroovyBox.xcodeproj`

- [ ] **Step 1:** Delete and edit per the ruling; `git grep -n "LegacyPitchShift\|PitchShiftABRender\|GROOVY_AB"` prints only historical `docs/plans/` lines.
- [ ] **Step 2:** `xcodegen generate`; `swift build`; `swift test`: PASS; `swift build -c release -Xswiftc -enable-testing --build-tests` builds the bench target.
- [ ] **Step 3: Commit.** `git add -A && git commit -m "chore: delete the legacy Swift PITCH delay"`

### Task 11: Crash reporting (B)

**Files:**
- Modify: `project.yml`, `GroovyBox.xcodeproj`, `docs/TESTFLIGHT.md`

- [ ] **Step 1:** `project.yml` top-level `settings` gains `configs: Release: DEBUG_INFORMATION_FORMAT: dwarf-with-dsym`; `xcodegen generate`; `grep -n DEBUG_INFORMATION_FORMAT GroovyBox.xcodeproj/project.pbxproj` shows `dwarf-with-dsym` for every Release config that sets it and no Release `dwarf`.
- [ ] **Step 2:** `docs/TESTFLIGHT.md` section "Crash reports" (before "Each subsequent upload"): where crashes appear (Xcode Organizer > Crashes for the app, by build; TestFlight feedback with a crash in App Store Connect > TestFlight > Crashes), how to check a build's dSYM was uploaded (Organizer > Archives > the archive > Show in Finder > Show Package Contents > `dSYMs/Polytope.app.dSYM`; "Upload your app's symbols" left on in Distribute; `dwarfdump --uuid` of the dSYM matches the UUID in the crash's Binary Images line), and how to symbolicate by hand (`atos -arch arm64 -o Polytope.app.dSYM/Contents/Resources/DWARF/Polytope -l <load address> <addresses>`, or drop the `.crash` and the dSYM into Xcode's Devices and Simulators > View Device Logs). No third-party SDK (spec B3).
- [ ] **Step 3: Commit.** `git commit -am "chore: keep dSYMs in Release archives, document crash reports"`

### Task 12: Docs and the gate

**Files:**
- Modify: `TODO.md`, `CLAUDE.md` (GroovyDSP "Noise is seeded" sentence), `docs/engines/SYNTH_ENGINES.md`, `docs/engines/DELAY_EFFECTS.md`, `docs/engines/REVERB_EFFECTS.md`, `Sources/GroovyBox/Manual/Pages/LFORoutingPage.swift`

- [ ] **Step 1: Docs.** SYNTH_ENGINES.md: per-hit seed bank and level matching, sample-rate-derived caps, noteHz sanitising. DELAY_EFFECTS.md: Euclidean crossfade under TIME modulation, Waveguide gains follow the slewed reads. REVERB_EFFECTS.md: a sample-rate change snaps. CLAUDE.md: seeds are `gdsp_bank_seed(track, k)`, a 4-seed bank picked by a per-track hit counter; seed 0 of track 0 is `0x5EED`. Manual: the forward-compatibility sentence (ruling); run `swift test --filter Manual`.
- [ ] **Step 2: TODO.md.** Tick, with "Done 2026-11-05 (v0.9 clean-ups)" and the evidence for already-done ones: the noteHz line, `kKSCap`, MetallicPartials, `body_layers`, `isTarget`, the FM output stage, the Modal / KarplusStrong headroom line, the B5 nits, the `Vosim.cpp` comment, the Scanned / VOSIM headroom line, note indices, both per-hit noise lines, the Waveguide recalibration line, the choke divergence, the Euclidean crossfade, the mix targets, Waveguide `lineGains`, the reverb sample-rate line, the test follow-ups, the assign / editor line, forward compatibility (manual note), and "Delete `LegacyPitchShiftDelay`". Keep open: the click-sweep proof gaps (lines "Click sweeps prove only 15 of 42" and "B5 click sweeps prove few slots"). Do not tick the Loop queue line (the loop does).
- [ ] **Step 3: Gate.** Run groovy-verify against the loop branch: `swift build`, `swift test` (count), `AudioThreadSafetyTests` alone, `xcodegen generate` + `git diff --exit-code GroovyBox.xcodeproj`, emoji scan, release bench twice. Compare every case's mean with Task 1's baseline per the "no case slower" ruling; paste both runs into "Measurements". A slower case is fixed in the task that caused it, not loosened.
- [ ] **Step 4: Commit.** `git commit -am "docs: v0.9 clean-ups in engine docs, manual and TODO"`

Hand-check list for the batch report (no `Check: hand` on this item): the A8 per-hit noise on Stochastic, VOSIM and a hihat; LFOs on the B2-B5 click-unproven knobs (`TODO.md` click-sweep lines).
