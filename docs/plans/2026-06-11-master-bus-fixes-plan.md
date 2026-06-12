# Master Bus FX Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix all findings from the 2026-06-11 master-bus DSP audit: the broken safety path, the param-plumbing desyncs, the valve triode sign error, the transformer harmonic/calibration bugs, and the console-bus placebo controls.

**Architecture:** Six sequential tasks on one branch. Tasks 1-2 are behavior-correctness only (no sound-character change below clipping). Tasks 3-5 intentionally change the sound of the valve, transformer, and console stages toward what the spec promised. Task 6 syncs docs. Every DSP change is TDD'd with measured-probe assertions (harmonic bins via Goertzel/DFT projection, level deltas in dB), following the pattern proven in `TapeWowFlutterTests.swift`.

**Tech Stack:** Swift 6, Swift Testing, vDSP/Accelerate. All `process()` paths must stay allocation-free and lock-free.

**Audit provenance:** every finding referenced below was verified with measured probes on 2026-06-11. Measured numbers quoted in tasks are from those probes and serve as before/after anchors.

**Sound-character notice:** Tasks 3-5 change what VALVE / SAT / BUS sound like with non-default settings (toward spec intent). Task 1 changes nothing below the ceiling; Task 2 changes nothing except *keeping* what the user dialed in.

---

## File Structure (touched)

| File | Tasks |
|---|---|
| `Sources/GroovyBox/DSP/BusLimiter.swift` | 1 |
| `Sources/GroovyBox/DSP/BusCompressor.swift` | 1 |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | 1 (soft clip) |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | 1 (limiter bypass), 2 (param cache) |
| All 6 effect files' `updateParams` | 2 |
| `Sources/GroovyBox/DSP/ValveAmplifier.swift` | 3 |
| `Sources/GroovyBox/DSP/TransformerSaturation.swift` | 4 |
| `Sources/GroovyBox/DSP/ConsoleBusAccumulation.swift` | 5 |
| `Sources/GroovyBox/Views/FX/AnalogSections.swift` (tooltips), `Views/DynamicsPanel.swift` (tooltips) | 3-5 |
| `Tests/GroovyBoxTests/MasterBusTests.swift` + new suites | all |
| `docs/engines/MASTER_BUS_EFFECTS.md`, `docs/testing.md`, `TODO.md` | 6 |

New test suites: `Tests/GroovyBoxTests/BusLimiterSafetyTests.swift`, `Tests/GroovyBoxTests/MasterBusParamTests.swift`, `Tests/GroovyBoxTests/ValveHarmonicsTests.swift`, `Tests/GroovyBoxTests/TransformerHarmonicsTests.swift`, `Tests/GroovyBoxTests/ConsoleBusBehaviorTests.swift`.

Shared test helper (create in Task 1, file `Tests/GroovyBoxTests/DSPProbeHelpers.swift`): `harmonicAmplitude(signal:bin:fundamental:sr:)` (Goertzel or direct projection), `rmsDb(_:)`, `renderSine(freq:amp:seconds:sr:)`. Keep it small; later suites reuse it.

---

### Task 1: Safety path + RT-safety (BusLimiter, BusCompressor, callback soft clip)

**Files:** `BusLimiter.swift`, `BusCompressor.swift`, `SequencerCallback.swift`, `SequencerEngine.swift` (bypass split), tests `BusLimiterSafetyTests.swift` + `MasterBusTests.swift` edits, helper `DSPProbeHelpers.swift`.

Fixes audit findings: limiter transient overshoot (measured spike 1.0 -> output 1.0; +12 dB drive -> output 1.99); Inf poisoning (permanent NaN); missing live soft clip; compressor per-callback heap allocation; dead auto-release fast constant (auto bit-identical to 200 ms manual); limiter sharing `comp_bypass`.

- [x] **Step 1 (TDD): failing tests.** New `BusLimiterSafetyTests.swift`:
  - `brickwallOnSpike`: single-sample 1.0 spike, ceiling -6 dB -> every output sample `<= ceilingLinear * 1.002`.
  - `brickwallUnderDrive`: steady 0.5 + drive +12 dB, ceiling -6 dB -> max output over the FIRST 64 samples `<= ceilingLinear * 1.002`.
  - `survivesNonFiniteInput`: block containing one `Float.infinity` then clean 0.5 blocks -> later blocks are finite and within ceiling (limiter recovers).
  - `ceilingChangeNoClick`: hot signal, ceiling stepped -0.3 -> -3.0 between blocks -> max adjacent-sample delta < 5x the natural signal delta.
  - In `MasterBusTests.swift`: `autoReleaseRecoversFasterThanSlowManual`: drum-burst signal, auto-release output differs from manual-200ms output (`maxDiff > 0.01`) and recovers GR faster within 80 ms of a burst end than manual 600 ms.
  Run: expect all new tests FAIL against current code (brickwall tests fail with measured ~1.0/1.99; Inf test fails with NaN; auto-release fails with diff == 0).
- [x] **Step 2: BusLimiter fix.** In `process()`: (a) clamp sidechain: `let sc = abs(...); let sidechain = sc.isFinite ? min(sc, 1.0e6) : 1.0e6`; (b) smooth ceiling/drive toward targets with a ~5 ms one-pole (member `currentCeilingDb`, `currentDriveDb` ramped per sample or per 32-sample chunk) to fix the click; (c) after the gain multiply, hard-clamp output to `+-ceilingLinear` — this is the brickwall guarantee; the smoothed envelope still does the musical work, the clamp only catches the attack-lag overshoot (audit: 1-6 samples in the knee, inaudible at these durations). Comment the budget.
- [x] **Step 3: limiter independent of creative bypass.** In `SequencerEngine.setDynamicsParams` handling (currently `comp_bypass` bypasses both): limiter stays always active. Keep reading `comp_bypass` for the compressor only. The limiter is bit-exact transparent below ceiling (pinned test), so always-on is safe.
- [x] **Step 4: live soft clip.** In `SequencerCallback.swift` pass 4, after `masterBusChain.process` and before the output copy, apply the same `softClip(ceiling: Const.softClipCeiling)` the exporter uses (vDSP or scalar loop on the pre-allocated master buffers — zero allocation). This restores the documented pipeline and makes live == export.
- [x] **Step 5: compressor RT + auto-release.** (a) Replace the two `[Float](repeating:)` allocations with pre-allocated member scratch buffers (capacity 8192, sized in `init`); copy only when `mix < 0.999`, process `min(frameCount, capacity)` defensively. (b) Auto-release: give the slow envelope a slow attack too (`slowAttackCoeff` from ~30x the fast attack time) so `max(fast, slow)` is genuinely program-dependent; verify with the Step-1 test. (c) Clamp `comp_mix` to 0...1 and `comp_makeup` to 0...24 in `updateParams`.
- [x] **Step 6: run new suites + full `swift test`; all green.** Existing limiter tests (steady-state ceiling, transparency, GR meter, drive) must still pass — the clamp and smoothing must not break steady-state accuracy (+0.09 dB measured headroom exists).
- [x] **Step 7: commit** `fix: brickwall-safe limiter, live soft clip, RT-safe compressor`.

### Task 2: Param plumbing (no more silent resets)

**Files:** all 6 effect `updateParams` methods, `SequencerEngine.swift`, tests `MasterBusParamTests.swift`.

Fixes: partial dict resets other effects (measured GR 21.6 dB -> 4.48 dB on touching a tape knob); transport start rebuilds chain at defaults; `safetyClipCeiling` preference decorative.

- [x] **Step 1 (TDD): failing tests.** `MasterBusParamTests.swift`:
  - `partialDictDoesNotResetOtherParams`: per effect — set non-default params, call `updateParams` with an unrelated single key, verify behavior unchanged (process identical buffers before/after, `maxDiff == 0`).
  - `chainSurvivesRebuildWithCache`: via `SequencerEngine` (or extracted helper): set dynamics + analog params, simulate the start()-path rebuild, verify the chain's effects report the user params (process-based check or expose test hooks consistent with existing SequencerEngineTests patterns — read that file first).
  - `limiterCeilingSeededFromPreference`: engine construction path applies `Preferences.shared.safetyClipCeiling` to the limiter (process-based: signal above preference ceiling comes out at it).
- [x] **Step 2: keep-current-on-missing.** Every effect's `updateParams` changes from `params["k"] ?? default` to `if let v = params["k"] { field = clamp(v) }`. Defaults remain only in the field initializers / `defaultParams`. Mechanical, all 6 effects + both dynamics units.
- [x] **Step 3: engine param cache.** `SequencerEngine` stores `lastDynamicsParams`/`lastAnalogParams` (merged dicts, UI thread only); `setDynamicsParams`/`setAnalogParams` merge into the cache then forward; at the end of `start()`'s chain rebuild, re-apply both caches (and the preference-derived ceiling when no cached value exists). Remove the blanket force-bypass of analog stages in `start()` — the cached `*_bypass` values carry the truth (MasterAnalogUIState defaults are all bypassed, so cold start is unchanged).
- [x] **Step 4: full `swift test` green; commit** `fix: master bus params survive partial updates and restarts`.

### Task 3: Valve rebuild

**Files:** `ValveAmplifier.swift`, `AnalogSections.swift` (BIAS/EVEN tooltips if wording changes), tests `ValveHarmonicsTests.swift`.

Fixes: triode sign error (class-B expander, H2 == -87 dB at default bias, 16 dB upward expansion); BIAS semantics inverted; standing DC pre-charges sag (touch compression dead, first cycles -12 dB); EVEN injects DC post-HP (+0.149 measured); `valve_tube`/`mu` dead (5 presets bit-identical); aliasing from ever-distorting curve.

- [x] **Step 1: read the spec.** `docs/engines/MASTER_BUS_EFFECTS.md` valve section is the reference for the push-pull curve (`neg = max(-vgk + offset, 0)` — same-signed offset). Implement the spec's curve with: quiescent offset `q > 0` derived from bias (bias 0.5 -> nominal class A; lower bias -> smaller q -> earlier cutoff -> more saturation, making the tooltip TRUE); `mu` from the tube table scaling the curve gain/knee so tube presets measurably differ; small-signal normalization (divide by the curve's derivative at 0, `1.5 * 2 * sqrt(q)` for the `^1.5` pair) so unity gain at low level; a `k*tanh(x/k)` headroom stage (k ~= 2) AFTER the curve replacing reliance on the hard clamp — the curve must COMPRESS with level, not expand.
- [x] **Step 2 (TDD): failing tests** (`ValveHarmonicsTests.swift`, using `DSPProbeHelpers`):
  - `secondHarmonicDominantAtDefaultBias`: 200 Hz, moderate drive, mix 1 -> `H2 > H3` and `H2/H1 > 0.01` (audit baseline: H2 == 4e-5).
  - `curveCompressesNotExpands`: wet gain at amp 0.6 `<=` wet gain at amp 0.05 + 1 dB (audit baseline: +16.6 dB expansion).
  - `biasLowerMeansMoreSaturation`: THD at bias 0.35 > THD at bias 0.5 (tooltip semantics).
  - `sagBloomsOnAttack`: 1 s silence then burst at bias 0.7, sag 1 -> mean |output| of first 5 ms >= 1.5x mean of last 50 ms of the burst (audit baseline: first cycles already crushed).
  - `evenKnobAddsNoDC`: even 1, mix 1 -> |mean(output)| < 1e-3 (baseline 0.092).
  - `tubePresetsDiffer`: pairwise max-sample-diff over 0.3 s render > 1e-4 for all 5x4/2 pairs (baseline 0.0).
  - `levelNeutralAtDefaults`: enable vs bypass within +-1.5 dB at amp 0.1 AND amp 0.4 (level-dependence gone).
  Run: all fail against current code with roughly the audit-quoted numbers.
- [x] **Step 3: implement.** Curve per Step 1; sag detector input becomes the DC-blocked curve output (subtract the per-block quiescent value `triodeCurve(0)` before `abs`, or run detection after the output HP); EVEN stage moves BEFORE the output HP (cheapest correct fix for its DC); hard clamp stays as last-resort but `k*tanh` should make it rare. Calibrate constants by probe until Step-2 tests pass; comment each calibrated constant with its measured basis (the TapeMachine makeup-gain comment is the pattern).
- [x] **Step 4: existing tests.** `valveDefaults`/`valveBypass`/`valveSagReduces`/`valveNoNaN`/`valveBiasAudible`/`valveEvenAudible` must pass; if a pinned threshold legitimately shifts (e.g. sag depth), adjust ONLY with a comment citing this plan and the new measured value.
- [x] **Step 5: full `swift test`; commit** `fix: valve triode is push-pull class A, sag and EVEN corrected`.

### Task 4: Transformer calibration

**Files:** `TransformerSaturation.swift`, `AnalogSections.swift` (HP/LEAK/HARM tooltips), tests `TransformerHarmonicsTests.swift`.

Fixes: zero 2nd harmonic vs promises; unconditional unity-headroom tanh (4.7% THD with knobs at zero, dominant aliasing source); DRIVE = 18 dB volume knob (no makeup; +3-4 dB at defaults vs bypass); HARM is a mid EQ; Custom core dead (bit-identical to Neve); HP knob relative-but-labeled-Hz; RESO per-sample gating artifacts; dead cached fields.

Decisions (approved): HARM becomes a TRUE 2nd-harmonic control; Custom core gets real behavior (uses knob values absolutely, neutral character); HP knob becomes absolute Hz for all cores (cores differentiate via saturation/asym/resonance character instead); LEAK keeps its range with an honest tooltip.

- [x] **Step 1 (TDD): failing tests** (`TransformerHarmonicsTests.swift`):
  - `harmGeneratesSecondHarmonic`: 200 Hz, sat 0.5, harm 1 vs harm 0 -> H2/H1 rises by > 10x and exceeds 0.005; fundamental gain change < 1.5 dB (no more +8 dB bell).
  - `noDistortionFloorAtZeroKnobs`: drive 1, sat 0, harm 0, reso 0, amp 0.9 -> THD < 0.5% (baseline 4.7% from the tanh floor).
  - `driveIsCharacterNotVolume`: output RMS at drive 0.5 vs 4.0 (amp 0.1) within +-2 dB (baseline 17.7 dB span).
  - `levelNeutralAtDefaults`: enable vs bypass within +-1 dB at 100 Hz / 400 Hz / 1 kHz (baseline +4.2 dB at 400 Hz).
  - `lfSaturatesFirst`: THD at 50 Hz > 2x THD at 1 kHz at equal amplitude (preserves the good flux physics; guards against breaking it).
  - `customCoreDiffersFromNeve`: max-sample-diff > 1e-4 at shared settings (baseline 0.0).
  - `hpKnobIsAbsoluteHz`: knob 120 on every core -> -3 dB point within 25% of 120 Hz (baseline: API at 200 Hz).
  - `resoRunsWithoutGatingSidebands`: with reso 0.3 on a 0.35-amplitude 1 kHz sine (below the old 0.3 instantaneous threshold roughly half the time), output differs from reso 0 (the envelope opens; baseline: chopped) and contains no bins above noise at non-harmonic 8.5/9.5 kHz exceeding -55 dB rel fundamental.
- [x] **Step 2: implement.** (a) `fluxSaturate` gains an asymmetric term `+ asym * s * x*x` (even term in flux domain; the differentiator inherently blocks its DC) where `asym = coreAsym * harmKnob`; per-core `coreAsym`: Neve 1.0, API 0.5, Vintage 1.4, Custom 0.8. Remove the old bandpass HARM shelf (and its dead cached fields). (b) tanh headroom: `2.5 * tanh(x / 2.5)`. (c) Drive makeup: wet path divided by a probe-calibrated makeup curve of `drive` so `driveIsCharacterNotVolume` passes; final flat trim for `levelNeutralAtDefaults`. (d) HP absolute: `hpFreq = clamp(knob, 10, 120)` for every core; delete the multiplier path. (e) RESO per spec: 10 ms / 200 ms envelope follower on the input gates the (smoothed) injection MIX; the bandpass processes every sample. (f) Delete `cachedResFreq`/`cachedHarmCenter`; unify the init/rebuild bandwidth constants.
- [x] **Step 3: existing tests** (`xformDefaults`, `xformBypass`, `xformNoNaN`, `xformCoreSelectsPreset`, extremes-across-presets) green; `xformCoreSelectsPreset` should now ALSO distinguish Custom — extend it.
- [x] **Step 4: tooltips.** HARM: "2nd-harmonic amount (core asymmetry)"; HP: unchanged text, now true; LEAK: "LF memory loss -- high values audibly thin bass".
- [x] **Step 5: full `swift test`; commit** `fix: transformer makes real 2nd harmonics, calibrated drive and HP`.

### Task 5: Console bus rebuild

**Files:** `ConsoleBusAccumulation.swift`, `AnalogSections.swift` (DENS/SLEW tooltips), tests `ConsoleBusBehaviorTests.swift`.

Fixes: SLEW placebo (0 engagements on program material at every setting); DENS placebo (+0.04 dB broadband; spec's lowpass omitted); CH inaudible; tanh floor (6.7% THD at knob minimum, no clean setting); ASYM DC (+0.029 default, no blocker); AIR knob clicks (filter state zeroed; 44x natural delta measured); hard clip vs spec softClip.

- [x] **Step 1 (TDD): failing tests** (`ConsoleBusBehaviorTests.swift`):
  - `cleanAtMinimumDrive`: FS 100 Hz sine, drive 1.0, asym 0 -> THD < 1.5% (baseline 6.7%).
  - `driveRangeHasSpan`: THD at drive 1.3 >= 3x THD at drive 1.0 (baseline 6.7 -> 11.7, ~1.7x).
  - `asymAddsNoDC`: asym 0.3, FS sine -> |mean(output)| < 1e-3 (baseline 0.108).
  - `asymVanishesAtLowLevel`: H2/H1 at amp 0.01 < 0.2x H2/H1 at amp 0.7 (baseline: constant 3.4% at all levels).
  - `slewEngagesOnBrightMaterial`: bright program-like signal (12 kHz + noise, peak 0.9): output at slew 0.85 differs from slew 1.0 by RMS-diff > -40 dB rel signal; AND `slewTransparentAtMax`: slew 1.0 bit-transparent through the slew stage (diff == 0 with other stages neutralized).
  - `densityLiftsLowEnd`: dens max -> gain at 60 Hz exceeds gain at 1 kHz by > 0.5 dB (baseline 0.0004 dB).
  - `airKnobChangeNoClick`: 100 Hz carrier, air gain stepped 1.5 -> 6.0 between blocks -> boundary sample delta < 5x natural delta (baseline 44x).
  - `levelNeutralAtDefaults`: program material within +-0.75 dB enable vs bypass.
- [x] **Step 2: implement.** (a) Operating point: `y = tanh(k * drive * x) / (k * drive)` with k probe-calibrated (~0.45) for the Step-1 THD targets. (b) ASYM via bias: `tanh(k*drive*x + b) - tanh(b)` scaled, `b = c * asym` probe-calibrated so max asym ~= 5-8% H2 at FS; one-pole 5 Hz DC blocker on the stage output as belt-and-braces. (c) SLEW: internal limit `maxDelta = map(knob 1.0 -> infinity (no clamp), 0.97 -> ~0.30, 0.85 -> ~0.06 FS/sample)`, scaled by `32/channels`... NOTE direction: more channels = MORE accumulation = lower maxDelta (audit confirmed current direction is more-channels-stronger; keep it); soft-knee the clamp (`maxDelta * tanh(delta/maxDelta)`) to avoid the TIM aliasing edge. Knob range/storage unchanged. (d) DENS per spec: feedback through a one-pole LOWPASS (~120 Hz) of the previous output, coefficient rescaled so dens max gives ~+1.5 dB at 60 Hz, stability-bounded (derive `|c| < 1 - lpCoeff` style bound in a comment); CH also scales density per the spec table. (e) AIR: replace filter reconstruction with the existing `BiquadFilter.updateCoefficients(from:)` state-preserving swap (TapeMachine head-bump pattern). (f) Output guard: existing `softClip` primitive instead of the hard min/max.
- [x] **Step 3: existing tests** (`consoleBusDefaults`, `consoleBusBypass`, `consoleBusSlew`, `consoleBusNoNaN`) green; strengthen `consoleBusSlew` to use an in-range knob value.
- [x] **Step 4: tooltips.** DENS: "low-end density -- feedback through a 120 Hz lowpass"; SLEW unchanged text (now true).
- [x] **Step 5: full `swift test`; commit** `fix: console bus controls all audible and calibrated`.

### Task 6: Docs + final verification

- [x] **Step 1:** `MASTER_BUS_EFFECTS.md`: correct the transformer harmonic physics text (symmetric core -> ODD harmonics; 2nd comes from the new asymmetry term), rewrite valve curve section to the implemented push-pull + normalization + headroom, console section to the new slew/density/asym math, limiter section gains the output-clamp brickwall note + a one-line inter-sample-peak caveat. `docs/testing.md`: add the four new suites. `TODO.md`: add "2-4x oversampling for transformer/valve nonlinearities at extreme drive" with measured aliasing numbers; remove nothing.
- [x] **Step 2:** Full `swift test`; `swift run` launch check; verify CLAUDE.md pipeline description (soft clip) is now accurate — no edit needed if Task 1 restored it.
- [x] **Step 3: commit** `docs: master bus engine docs match audited implementations`, then finish the branch (squash-merge to main, push origin) per superpowers:finishing-a-development-branch.
