# Fixes, Stability, Filter Follow-ups and Small Features -- Design

Status: **approved by the user** (2026-11-03; builder check done, its questions settled as Claude's calls below). Section B done 2026-11-03 (Results (B)). Four Loop queue items from one design: **A** fixes found during the manual work, **B** audio-thread safety, **C** filter follow-ups, **D** small features already in the backlog. Beta rule (user, 2026-11-03): fixes may change how existing presets and sessions sound; the batch report says what changed.

## A. Fixes found while writing the manual

Each is a correction of existing behaviour, found by the manual writers and reviewers (batch `loop/batch-2026-11-02b` report).

1. **BBD delay feedback must always die away.** The in-loop saturator's small-signal gain is above 1 (`2D/(D + tanh D)`), so FDBK above about 0.86 (DRIVE 1.2) or 0.67 (DRIVE 3) sustains forever. Make the loop's small-signal gain at most 1 at every DRIVE (the CLAUDE.md "gain above 1 inside a feedback loop" rule), so every FDBK setting below 1 decays.
2. **TAPE MIX comb filter.** Below 100 percent the wet signal arrives 256 samples after the dry one. Delay the dry path by the same amount (or remove the wet latency), so MIX blends without comb filtering.
3. **SPRING DRIVE level.** Level-compensate SPRING DRIVE so DRIVE changes character, not loudness (the engines' normalise-before-saturation rule).
4. **WGUIDE rings at FREQ.** The waveguide delay's coupled pair rings at about `1/(1/f1 + 1/f2)`, below the FREQ the user sets. Retune it so the strongest resonance sits at FREQ (and at the preset intervals relative to FREQ).
5. **Golomb orders 7 and 8.** Replace them with true Golomb rulers (every pairwise distance distinct; optimal rulers: order 7 = 0 1 4 10 18 23 25, order 8 = 0 1 4 9 15 22 32 34), fitted to the track length as today.
6. **VALVE tube presets get a control.** The valve stage has tube presets with no on-screen control; add a small TUBE pulldown to the VALVE panel.
7. **Tooltips that disagree with the code:** Drunk ("each pass" -- it reshuffles only on regenerate), CRUSH RATE (1 = no reduction, 44 about 1 kHz), STUTTER LEN (loops LEN steps), Karplus Strong HARMONICS (2nd and 3rd harmonics). Fix the tooltip text to match the code.
8. **Limiter knobs with DYNAMICS off.** The limiter keeps working when DYNAMICS is off but its knobs are hidden. Keep the limiter's knobs visible (it is the safety ceiling and stays active).
9. **Save and Open failures show a message.** Today they are only logged. Show an alert with the file name and a plain reason (as the export failure alert does).
10. **Stale engine notes.** Correct the stale parts of `docs/engines` the writers listed (Waveguide engine description, kick / snare / hat default tables, the tape parameter table).
11. **Manual follows the fixes.** Update the manual's Part 1 and Part 2 sections for 1-8.

**Done when:** tests show (1) BBD feedback at FDBK 0.95 and maximum DRIVE decays below -60 dB within a bounded time; (2) TAPE at MIX 50 percent on an impulse shows a single peak (no second copy 256 samples later); (3) SPRING output RMS changes by less than 1.5 dB across the DRIVE range on a fixed input; (4) the WGUIDE spectrum peak lies within 3 percent of FREQ for a few FREQ values; (5) Golomb orders 7 and 8 have all distances distinct; (6) the TUBE control writes the valve preset and it is saved; (9) a failed save returns a failure with a reason; and the full suite passes. The manual's completeness tests stay green.

## Results (A)

Sound changes for the batch report (code is the source; numbers from the task tests and reports):

- **BBD:** repeats now die at every FDBK below 1 (FDBK 0.9, TIME 250 ms, DRIVE 3 falls below -60 dB within 30 s). The first echo is unchanged; the makeup moved outside the loop. Guards `bbd-default` and `bbd-pt2399-lfo` re-recorded.
- **TAPE:** below MIX 100 percent it no longer combs (single peak at MIX 50 percent); the dry now sits 255 samples (5.8 ms) later, so the blend is about 1.2 dB hotter and the makeup dropped 1.85 -> 1.70 (kick band upper limit -4.5 -> -4.0 dB, broadband lower limit 0.0 -> -0.5 dB). No guard covers Tape.
- **SPRING:** DRIVE now keeps the level: spread across DRIVE 0.5 to 3 on a -12 dBFS sine fell from 14.5 dB to 0.34 dB. Default DRIVE 1.2 is bit-identical; guard `spring-tight` re-recorded. Hotter inputs at low DRIVE read up to about 1 dB louder.
- **WGUIDE:** pitch moves up to FREQ at every IMPED (Fifth at IMPED 1 was a fourth low; peak errors at most 0.9 percent). IMPED now moves the line lengths: a knob turn steps them, as FREQ does; an LFO glides them; the ring stays at FREQ. Unison at IMPED 4 also rings an octave up, +5.5 dB above the FREQ peak (accepted). Guards `waveguide-default` and `waveguide-metal` re-recorded.
- **Golomb:** order 7 plays 0 1 4 10 18 23 25, order 8 plays 0 1 4 9 15 22 32 34; on 16 steps four and five hits (counts unchanged, positions moved).
- **VALVE:** TUBE menu after DRIVE (12AX7, 12AU7, EF86, 6SL7, Custom), saved with the preset.
- **Limiter:** its knobs and meter stay visible with DYNAMICS off; tooltips for Drunk, CRUSH RATE, STUTTER LEN, KS HARMONICS and the DYNAMICS button corrected.
- **Save / Open:** a failure shows an alert with the file and the reason; the title changes only after a successful write.
- **Release bench (Task 9):** AudioThreadSafetyTests pass (19). Bench means within +0.7 to +4.6 percent of the untouched branch on 25 cases (worst QuindarTone +4.6 percent), -2.6 to +0.1 percent on the top-voicing Waveguide cases; p99 up to +17 percent in a few cases, uniformly across engines the batch does not touch, so machine noise. The cpuMax < 25 percent check failed for "Waveguide screams switching top" (pre-existing) and "Waveguide ladders switching top" (max-CPU flake of the same kind; means -2.3 percent).

Hand check by ear: BBD (long repeats at high FDBK, DRIVE 3), TAPE (MIX 50 percent on a snare), SPRING (sweep DRIVE), WGUIDE (Fifth and Unison across IMPED, an IMPED knob turn and an IMPED LFO, Unison at IMPED 4).

Hand check in the app: the VALVE TUBE menu, and that the choice is saved with the preset; the limiter knobs with DYNAMICS off; the Save and Open failure alerts; and one Save in the sandboxed Xcode build (the atomic write to a save-panel URL).

## B. Audio-thread safety

From the backlog (no change in sound):

1. **`LFO.bindings` swap race.** The UI replaces the bindings array while the callback iterates it, which can release the old buffer on the audio thread. Hand it over the way patterns are handed over (pre-allocated slots and atomics; old contents released on the UI thread).
2. **Delay / reverb (and the other FX) parameter synchronisation.** Parameters are plain instance fields written on the UI thread and read on the audio thread; `updateType` swaps the effect reference unsynchronised. Publish parameter sets and effect swaps through a lock-free hand-off so the audio thread never sees a torn update or a released effect.
3. **PerBandDelay rebuild off the audio thread.** Changing BANDS rebuilds band state on the audio thread; build it off-thread and swap it in.
4. **Third pattern slot.** Removes the dirty path, the dependence on the 30 Hz poll for flushing, and the extra edit latency (up to about 33 ms plus a step).
5. **Test guard:** a Mirror-based test that the LFO key-path warm-up list matches the observed `LFO` properties.

**Done when:** `AudioThreadSafetyTests` cover a bindings swap, an FX type swap, a BANDS change and a rapid publish burst during rendering with zero allocations and frees on the render thread; a stress test with concurrent UI-side edits and rendering runs clean under Thread Sanitizer (or the debug equivalent); the identity guards stay green (no change in sound); the release bench means stay within noise.

## Results (B)

Done 2026-11-03 (plan `docs/plans/2026-11-03-audio-thread-safety-plan.md`). No change in sound: every identity guard (`HandoffIdentityTests` including the live edit script, `CleanupRenderIdentityTests`, `TrackLengthIdentityTests`, `VelocityIdentityTests`, `BackgroundExportTests`, `ModulationGoldenTests`) passes unchanged.

- **Design:** one generic `TripleBuffer` (single writer, single reader, `gdsp_atomic_exchange`; C ABI 7 -> 8) carries patterns (adopted at a step boundary; the dirty path, `flushPublish` and `acknowledge` are gone, so an edit no longer waits for the 30 Hz poll), track and master FX controls, each LFO's config and routes, delay and reverb configs (type, effect, full params, a UI-prepared payload: the Euclidean layout and PerBand's band bank are built on the UI thread), and the master-bus chain (effects, merged params, bypass, per-stage reset generations). `FXSendGate.target` is a bare atomic.
- **Tests added:** `TripleBufferTests`; `HandoffIdentityTests` (offline FX kit and live edit script, hashes recorded before the change); `ConcurrentEditStressTests` (3 000 seeded UI edits of every kind while rendering; zero allocations and frees, finite output, and afterwards the audio side equals every hand-off's latest publish); new `AudioThreadSafetyTests` cases for FX controls, LFO bindings and config, delay / reverb type swaps and bursts, PerBand BANDS, Euclidean params, JSON-decoded params, the first block after `clearFXTails`, master edits with every stage switched on and off, a master rebuild adopted only on render, two publishes within one step, and a 2 000+ publish burst over at least 3 step boundaries.
- **Pre-existing audio-thread allocations found and fixed on the way:** array literals copied on first write in Waveguide, Spring, Diffusion, FDN, Plate and Tape state, the Valve tube tables and the oversampler taps (lazy statics, now warmed), and the Euclidean `retuneGains` / `rebuildTaps` write race (backlog item closed).
- **Thread Sanitizer** (`GROOVY_TSAN=1 swift test --sanitize=thread`, ConcurrentEditStressTests, TripleBufferTests, AudioThreadSafetyTests, FXSendGateTests): the first run reported two Swift access races, both the render callback's `inout` access to `trackDelays` / `trackReverbs` against the UI's reads of the same arrays (in scope; fixed: the arrays are never reassigned, so they are `let` and `sequencerRender` takes them by value). The re-run is clean (0 warnings). Under TSan the malloc counter is blind, so the counter self-test (`mallocCounterSeesSwiftAndC`) fails there, as expected; the stress test skips its allocation check.
- **Rulings that touched behaviour (none audible):** FX controls land once per callback at its start; delay / reverb configs once per block; a skipped intermediate publish is never needed because every publish is full state; stale slots keep their contents (at most two per hand-off) until the writer next publishes there.
- **Release bench** (3 runs each, thread CPU mean; base = `b7bbf79d`, the Task 1 baseline): every case within noise (within the base spread or 10 percent). Worst mean change +1.3 percent (FM4Op heavy). Maxima are reported, not gated; single-callback spikes as before (Waveguide one run 22.45 percent max).

| Case | base mean (3 runs) | new mean (3 runs) | change | gate | new max |
|---|---|---|---|---|---|
| Waveguide | 5.30 | 5.29 | -0.2% | ok | 22.45 |
| PitchSweepDrum | 5.70 | 5.62 | -1.4% | ok | 11.35 |
| DualOscNoise | 7.07 | 6.96 | -1.6% | ok | 18.19 |
| MetallicPartials | 5.18 | 5.12 | -1.0% | ok | 9.60 |
| MetallicPartials heavy | 10.30 | 10.33 | +0.3% | ok | 16.88 |
| LayeredTransient | 5.97 | 6.00 | +0.4% | ok | 11.21 |
| KarplusStrong | 10.76 | 10.70 | -0.5% | ok | 17.97 |
| Modal | 5.21 | 5.19 | -0.3% | ok | 10.04 |
| Modal heavy | 7.70 | 7.71 | +0.1% | ok | 13.21 |
| FM2Op | 5.48 | 5.51 | +0.5% | ok | 16.69 |
| FM4Op | 11.11 | 11.18 | +0.6% | ok | 18.87 |
| FM4Op heavy | 13.90 | 14.07 | +1.3% | ok | 23.53 |
| PhaseDist | 10.31 | 10.34 | +0.3% | ok | 16.20 |
| VOSIM | 5.23 | 5.22 | -0.3% | ok | 10.48 |
| VOSIM heavy | 7.20 | 7.17 | -0.4% | ok | 13.00 |
| Pulsar | 3.87 | 3.86 | -0.2% | ok | 7.71 |
| Stochastic | 3.29 | 3.26 | -0.9% | ok | 6.24 |
| Scanned | 4.62 | 4.61 | -0.1% | ok | 8.37 |
| Scanned heavy | 13.86 | 13.74 | -0.9% | ok | 21.49 |
| QuindarTone | 4.01 | 4.01 | +0.1% | ok | 8.61 |
| Waveguide all filters | 9.36 | 9.44 | +0.9% | ok | 15.42 |
| Waveguide all ladders | 15.82 | 15.72 | -0.6% | ok | 22.99 |
| Waveguide ladders switching | 13.69 | 13.55 | -1.0% | ok | 25.10 |
| Waveguide all screams | 14.71 | 14.62 | -0.7% | ok | 26.27 |
| Waveguide screams switching | 14.78 | 14.71 | -0.5% | ok | 24.31 |
| Waveguide all screams top | 16.50 | 16.42 | -0.5% | ok | 25.35 |
| Waveguide screams switching top | 16.46 | 16.40 | -0.4% | ok | 27.17 |
| Waveguide all ladders top | 17.10 | 17.01 | -0.5% | ok | 25.01 |
| Waveguide ladders switching top | 14.46 | 14.57 | +0.7% | ok | 26.70 |
| Waveguide sends | 7.69 | 7.74 | +0.6% | ok | 13.80 |
| Waveguide sends switching | 7.72 | 7.74 | +0.3% | ok | 12.58 |

PerBand (the bench has no PerBand case; one run per tree of the two sends cases with every track on PerBand, delay type 3): base `b7bbf79d` 8.84 / 8.88 percent mean; this item before the fix 18.40 / 17.91 percent, because the sample loop read the borrowed bank's class properties per sample; after the fix (the bank's arrays swapped into locals for the loop, no copy or allocation) 8.01 / 8.21 percent. The bench now has this case, "Waveguide PerBand sends" (every track on PerBand): first release run 8.15 percent mean (p99 10.02, max 12.77).

## C. Filter follow-ups

1. **Prime filters with block-0 modulation** at Play and RING OUT export (both start alike).
2. **Skip per-sample coefficient and fade math when nothing ramps**, and compute only the active model's `screamFeedback` map in `sanitize`.
3. **Test gaps:** the `bitIdentity` test pins libm output (make it tolerance-based or architecture-aware); add off-after-fade transparency and `resonanceBound` at more frequencies.
4. **Benchmark:** the all-filters case adds the FREQ LFOs to the synth LFOs instead of replacing them.
5. **Ladder drift, always on** (user, 2026-11-03): small per-stage and left / right mismatch in the ladder, seeded per track, no control.
6. **Resonance level and self-oscillation level:** after listening to the A/B renders the user decided the SVF self-oscillation stays as it is (about 3 dB louder at 15 kHz than at 1 kHz is fine). Resonance compression with level also stays (loud and quiet compared well by ear). Both backlog lines are closed with no change.

**Done when:** tests show a filtered render with an LFO on FREQ starts with the modulated coefficient on block 0 at Play and export; a steady-FREQ render is bit-identical to before item C2 (the optimisation is behaviour-neutral); ladder drift gives different left and right outputs and differs between two tracks but repeats exactly for the same track seed; the release bench shows no slowdown (and the C2 cases a gain).

## Results (C)

Done 2026-11-04 (plan `docs/plans/2026-11-04-filter-followups-plan.md`, branch `item/filter-followups`).

**What sounds different (for the batch report):**
- **Ladder drift (C5).** Every track's LADDER, and the master's, has its own small, fixed mismatch between its four stages, slightly different left and right. A self-oscillating ladder heard in mono beats at the L / R pitch difference: up to about 2.2 Hz at 440 Hz (22 Hz at 4.4 kHz) at the full 0.5 %; the tracks as seeded beat at 0.14 Hz (kick), 1.60 (snare), 1.11 (hihat), 1.56 (openhat), 1.63 (clap), 0.54 (bass) and 0.25 Hz (master) at 440 Hz.
- **Ladder NOTCH is shallower (C5).** The stage mismatch leaves a residual at the notch: the null at FREQ is -26 to -36 dB at RES 10 over all tracks and sides (-58 nominal), -39 to -65 dB at RES 0.707.
- **Handover overshoot into a ringing ladder NOTCH (C5).** A screaming CLIP switched to LADDER NOTCH at 110 Hz peaks up to +2.11 dB (CLIP 12, RES 17.6) and +1.48 dB (CLIP 24, RES 18.5) over the steady level, against +0.49 / +0.00 nominal and the +1 dB bar; accepted by ruling at +2.4 / +1.75 dB.
- **RING OUT starts at the LFO value (C1).** A RING OUT export with an LFO on a track filter starts on block 0's modulated cutoff instead of sweeping in from the knob over the first 12 ms. Play and LOOP are unchanged.
- C2, C3 and C4 change no sound.

**Per item:**
- **C4 (`b2ee1609`).** The all-filters bench cases keep the two synth LFOs and add the six FREQ LFOs. Three new cases with no FREQ LFO ("all filters / ladders / screams steady") measure C2.
- **C2 (`f66b18f6` guards, `6b793dff` code).** A block with no control ramp, no fade and the filter fully on computes its per-frame controls on frame 0 only. `sanitize` computes `screamFeedback` only for the target's voicing (both during a fade); a voicing it skips is held, flagged stale and rebuilt from `res` before it is read. Bit-identity evidence: the new FNV guards (six steady engines, a switching schedule over every control including fresh and re-primed SVF -> SCREAM, chunk invariance) were committed on the unchanged code before the change, and they and every existing filter and export pin passed unchanged after it.
- **C1 (`46c8fa1f`).** RING OUT re-primes the track filters with block 0's LFO offsets, computed on export copies of the LFOs; the master, LOOP, dry and Play are unchanged (builder ruling). Re-recorded: `CleanupRenderIdentityTests.lfoFilter`. `ringOutMatchesLiveStart` primes its live reference the same way. The test LFO amount is 0.2, not the plan's 0.5: at 0.5, block 0 sat at the 0.45 sr cutoff clamp. Plan review 8's literal check cannot hold, because the probe reads exp(log(cutoff)). The test pins the static target to m0 and the primed cutoff of the two runs to each other.
- **C5 (`f7e12eb4`, review fixes below).** Drift law `m[s][i] = (1 + d_i)(1 + e_s)`: `d_i` within +-1 % per side and stage with zero mean, `e = +-0.25 %` (opposite per side). Seeded `0xD21F7000 + channel`; reset, prime and export banks keep it. Measured L / R ratio 1.9e-3 (nominal 1.9e-6). With drift bypassed in every bank the whole suite reproduced every old pin. Re-recorded, each because its render runs the ladder: `ladderBitIdentity`; FilterSteadyIdentity `ladder24`, `ladder12notch` and `switching`; `ScreamFilterTests` `seedPathPinRes20`, `seedPathPinLowRes` and `diodeLowFreqPin`; `CleanupRenderIdentityTests` `steadyFilter` and `lfoFilter`; `OfflineRenderTests.loopPrimeUnchanged`. Moved to the nominal bank: `ladderSmallSignal`, `ladderNotchDepth` and `ladderNotchSeedCapBelowTop` (each with a drift-on companion since the review fixes), and only the NOTCH cells of `screamModelSwitchWhileOscillating`. `driftRes20Stable`'s NOTCH bar is 2.5 dB (NOTCH passes only the ring's residual around its zero at the nominal FREQ, measured 1.0-1.9 dB off), accepted by the controller.
- **C3 (`817a4662`).** `FilterReference` tolerance references (per window: RMS, point, peak and peak slope; `1e-4 + 1e-3 |ref|`) replace the filter unit FNV pins. They were recorded from the drift-on pinned renders. Sensitivity: RES +0.05, a one-sample click and the off switch one block late each fail. Export guards stay FNV. `offAfterFadeIsTransparent`: the input bit for bit from `20 * 512 + 191`, the measured fade end, on all five engines. `resonanceBoundGrid` / `Driven`: five engines x 8 FREQs at RES 20.
- **Known issue:** SVF 12 at 440 Hz, RES 20, DRIVE 1 peaks 2.114 on the kick against the 2.1 bar (`withKnownIssue`, bar not widened).

**Release bench** (thread CPU mean %, three runs each; "before" is after C4). No case is slower than before; the worst against C2 is "all ladders top" (+0.13 points). C2 gain: only "all screams steady" (-7.0 % at C2) meets the 5 % bar. Every set of runs had one or two single-callback max spikes over 25 % in varying cases, with mean and p99 unchanged (accepted by the controller as pre-existing).

| Case | before (C4) | after C2 | after C5 | C5 vs before | worst max (C5 runs) |
|---|---|---|---|---|---|
| Waveguide | 5.19 | 5.08 | 5.05 | -2.7% | 6.79 |
| PitchSweepDrum | 5.56 | 5.45 | 5.42 | -2.4% | 7.62 |
| DualOscNoise | 6.90 | 6.82 | 6.79 | -1.7% | 9.25 |
| MetallicPartials | 5.07 | 4.99 | 4.96 | -2.2% | 6.91 |
| MetallicPartials heavy | 10.17 | 10.12 | 10.04 | -1.2% | 13.46 |
| LayeredTransient | 5.84 | 5.83 | 5.73 | -1.9% | 8.44 |
| KarplusStrong | 10.43 | 10.43 | 10.30 | -1.3% | 22.76 |
| Modal | 5.05 | 4.94 | 4.92 | -2.6% | 6.69 |
| Modal heavy | 7.49 | 7.40 | 7.36 | -1.7% | 9.84 |
| FM2Op | 5.36 | 5.27 | 5.25 | -2.2% | 7.17 |
| FM4Op | 10.95 | 10.82 | 10.79 | -1.5% | 14.41 |
| FM4Op heavy | 13.66 | 13.58 | 13.55 | -0.8% | 25.53 |
| PhaseDist | 10.05 | 9.97 | 9.93 | -1.2% | 12.65 |
| VOSIM | 5.07 | 4.97 | 5.00 | -1.3% | 6.94 |
| VOSIM heavy | 6.96 | 6.87 | 6.95 | -0.1% | 9.32 |
| Pulsar | 3.76 | 3.69 | 3.65 | -2.9% | 5.19 |
| Stochastic | 3.19 | 3.13 | 3.09 | -3.1% | 10.32 |
| Scanned | 4.49 | 4.41 | 4.36 | -2.7% | 5.92 |
| Scanned heavy | 13.63 | 13.54 | 13.32 | -2.3% | 17.20 |
| QuindarTone | 3.98 | 3.94 | 3.85 | -3.3% | 5.69 |
| Waveguide all filters | 9.57 | 9.52 | 9.35 | -2.3% | 12.29 |
| Waveguide all ladders | 15.61 | 15.66 | 15.53 | -0.5% | 18.84 |
| Waveguide ladders switching | 13.52 | 13.64 | 13.50 | -0.1% | 21.06 |
| Waveguide all screams | 14.53 | 14.32 | 14.27 | -1.8% | 18.35 |
| Waveguide screams switching | 14.59 | 14.51 | 14.51 | -0.5% | 20.84 |
| Waveguide all screams top | 16.23 | 15.92 | 15.89 | -2.1% | 26.30 |
| Waveguide screams switching top | 16.22 | 16.03 | 16.08 | -0.8% | 23.65 |
| Waveguide all ladders top | 16.84 | 16.70 | 16.83 | -0.1% | 23.10 |
| Waveguide ladders switching top | 14.42 | 14.34 | 14.41 | -0.0% | 21.70 |
| Waveguide all filters steady | 9.14 | 8.81 | 8.83 | -3.5% | 12.36 |
| Waveguide all ladders steady | 15.18 | 14.48 | 14.60 | -3.8% | 18.19 |
| Waveguide all screams steady | 14.02 | 13.04 | 13.13 | -6.4% | 16.09 |
| Waveguide sends | 7.56 | 7.56 | 7.52 | -0.6% | 12.08 |
| Waveguide sends switching | 7.59 | 7.57 | 7.46 | -1.7% | 9.43 |
| Waveguide PerBand sends | 8.00 | 7.97 | 7.89 | -1.3% | 10.16 |

**Hand check:** C5 ladder drift by ear, including the mono beating of a self-oscillating ladder (up to about 2.2 Hz at 440 Hz; as seeded, the clap, snare and open hat beat most, about 1.6 Hz at 440 Hz, and the kick least, 0.14 Hz); the ladder NOTCH is shallower with drift (the null at FREQ -26 to -36 dB at RES 10 against -58 nominal): your ear; a screaming CLIP switched to LADDER NOTCH at 110 Hz overshoots up to +2.1 dB with drift; a RING OUT export with an LFO on FREQ starting at the LFO's value.

**Drift review fixes** (`fix: drift review fixes`): a drift-on NOTCH depth test (`ladderNotchDepthDrift`, bar -25 dB, every channel and side since the final review) beside the nominal one; the drift-on CLIP -> LADDER NOTCH handover overshoot pinned by `ladderNotchSeedCapDrift` (final review: every channel and side, worst +2.11 dB at 12 dB and +1.48 dB at 24 dB, bars +2.4 / +1.75 dB accepted by ruling); only the NOTCH cells of `screamModelSwitchWhileOscillating` on the nominal bank; `driftLeftRightDiffer` asserts the minimum L / R ratio over every channel (1.9e-3 ... 2.4e-2); and `FilterReference` gains the mean of every 64-sample block, so a one-sample click of 0.05 fails it wherever it lands (window peaks alone missed 17 % of positions; with the means, 0 of 88 200; `referenceCatchesClick`).

## D. Small features already in the backlog

1. **Unit readouts on engine knobs.** Engine params carry unit metadata (Hz, ms, dB, %, count, semitones), so every engine knob in the Sound editor shows its value with a unit, in the same style as the FX knobs.
2. **Brush cursor.** Over the step grid the pointer shows whether a brush stroke will paint (pencil) or erase (eraser), following what a press on that cell would do.
3. **Edit an LFO amount outside assign mode.** Option-drag on a knob that has an LFO binding changes that binding's amount (with a small readout while dragging); a plain drag still moves the knob. With several bindings on one knob, the most recently assigned one is edited (Claude's call).

**Done when:** tests show every engine param in `SynthEngines.all` has a unit and a formatted readout; the grid's cursor model returns pencil or eraser for a cell exactly as the brush would paint or erase it; an Option-drag on a bound knob changes that binding's amount and leaves the knob value untouched.

## Builder-check rulings (Claude's calls)

- **A1:** the in-loop saturator becomes `tanh(D*x)/D` (slope 1 at every DRIVE) with the current makeup moved to the wet output, so the first echo keeps today's level; the same for chip 3's hard clip. Test: FDBK 0.9 (the UI maximum), TIME 250 ms, maximum DRIVE decays below -60 dB within 30 s.
- **A2:** the dry path is delayed at every MIX value (no jump at 100 percent); the single-peak test sets flutter to 0.
- **A3:** the old "do not divide by drive" comment is overturned; level compensation is measured at a -12 dBFS input.
- **A4:** WGUIDE is retuned per block from the current IMPED so the strongest mode of the first pair (lines 0 and 3) lands at FREQ; the other pair keeps its preset interval relative to it. The scale is computed off the per-sample path. Test: Unison and Fifth presets at IMPED 1, 2 and 4, peak within 3 percent of FREQ (searched within half an octave, so it cannot land on an octave).
- **A5:** note that the Golomb rulers move hit positions; on 16 steps the counts are unchanged (4 and 5); accepted (beta rule).
- **A9:** saving is extracted into a testable function; the title changes only after a successful write.
- **B2 scope:** track and master FX controls (`applyControls`), FX type swaps, the master-bus chain (effects, bypass flags, rebuild), `FXSendGate.target`, and the LFO's `rateHz` / `shape` / `enabled`. Export snapshots are already private and stay as they are. Thread Sanitizer is run once and reported (best effort); the hard gate is the allocation-free tests plus a concurrent edit-while-render stress test.
- **B4:** the GroovyDSP C API may grow by an atomic exchange / compare-and-swap; the inherent wait until the next step boundary stays (only the extra poll latency goes).
- **C1:** export (RING OUT) primes its filters with block-0 modulation; Play does not reset the live filters (that would cut ringing tails), so Play is unchanged.
- **C ordering:** C2 lands and is proven bit-identical before C5; the C2 test uses the SVF and SCREAM and a ladder render taken before drift. C3's tolerance-based identity replaces libm pinning. B's no-change guards run before C5. C ships without C6 unless the user asks for a change after listening.
- **C5 drift:** a static per-stage cutoff mismatch of about +-1 percent and a left / right mismatch of about +-0.5 percent, seeded per track; the master filter has its own seed. No slow walk.
- **D1:** abstract 0..1 controls show percent; multipliers show "x"; counts show plain numbers.
- **D3:** with several bindings on one knob, Option-drag edits the binding of the lowest-numbered LFO; LFO edits are not in pattern undo today, so the Option-drag is not undoable either (like other LFO edits). Done-when changes to: the amount changes and the knob value does not.

## Claude's calls (for the user to check)

- A8: the limiter's knobs stay visible when DYNAMICS is off, instead of switching the limiter off too.
- A4: WGUIDE is retuned to ring at FREQ (the user chose "fix").
- B2 covers the whole FX chain and the master-bus effects, not only delay and reverb, since they share the pattern.
- D3: Option is the modifier; the most recently assigned binding is the one edited.
- Hand checks: A (by ear: BBD, TAPE, SPRING, WGUIDE), C5 (ladder drift by ear); B and D are covered by tests and the batch test.
