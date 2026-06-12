# Delay + Reverb FX Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix all findings of the 2026-06-12 delay/reverb DSP audit: instability at knob-reachable settings, the NaN epidemic, render-path allocations, two 2x core-math bugs (BBD time, Granular pitch), inverted/miscalibrated controls, and dead knobs.

**Architecture:** Eight sequential tasks on one branch. Tasks 1-2 are correctness/safety sweeps (no sound change at previously-stable settings). Tasks 3-7 are per-engine rebuilds (sound changes toward spec/labels). Task 8 syncs docs. Every DSP change is TDD'd with measured-probe assertions in the established house style (red baselines recorded, calibration comments with probe basis, `DSPProbeHelpers.swift` reuse). All audit numbers below are measured before-anchors from the 2026-06-12 audit.

**Tech Stack:** Swift 6, Swift Testing, vDSP/Accelerate. All `process()` paths allocation-free and lock-free; per-track effects run up to 6 instances.

**Preset/sound impact (squash message must mention):** BBD echo times halve at the same knob value (the old time was 2x the label); Granular wet drops an octave to the labeled pitch; Euclidean wet level normalizes (was +12.8 dB hot); Plate/Spring DAMP direction flips to match their labels; Modal/Spring/Plate decay times shorten to honest values. `GroovyPreset` DOES persist per-track FX params -- saved patterns keep their values and will sound different (correct per labels).

**Deferred (Task 8 documents these in TODO.md, do NOT attempt):** PitchShiftDelay grain-anchor redesign (comb quantization up to 109 cents off-pitch, 68% AM ripple at defaults -- needs phase-aligned splicing, a design iteration); per-comb modulation phases in Diffusion; BBD multi-pole anti-alias filters (single-pole keeps character, note alias level -1 dB measured); SAD1024-vs-PT2399 clean-signal differentiation.

---

## File structure (touched)

| Files | Tasks |
|---|---|
| EuclideanDelay, PerBandDelay, BBDDelay, PitchShiftDelay, WaveguideDelay, FDNReverb, DiffusionReverb, PlateReverb, SpringReverb, ModalReverb, GranularReverb (all in `Sources/GroovyBox/DSP/`) | 1 (sweep) + own task |
| `Sources/GroovyBox/DSP/DelayEffect.swift`, `ReverbEffect.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, `Views/FX/FXPanel.swift` or `PatternView` | 2 |
| `Tests/GroovyBoxTests/` new suites: `DelayStabilityTests`, `EuclideanDelayTests`, `BBDDelayTests`, `WaveguideDelayTests`, `ReverbCalibrationTests`, `ModalGranularTests` | per task |
| `docs/engines/DELAY_EFFECTS.md`, `REVERB_EFFECTS.md`, `docs/testing.md`, `TODO.md`, help strings in `Views/FX/DelaySection.swift` / `ReverbSection.swift` | 8 (+ tooltip edits in engine tasks) |

---

### Task 1: Stability, NaN recovery, RT-safety sweep (all engines)

No calibration changes; behavior identical at previously-stable settings. New suite `Tests/GroovyBoxTests/DelayStabilityTests.swift` (+ reverb cases appended to it; one suite for the sweep).

- [ ] **Step 1 (TDD): failing tests.** For EVERY delay+reverb engine: `nanRecovery_<engine>`: one NaN sample, then 2 s clean input -> last 0.5 s fully finite (audit: permanent NaN in Euclid, PerBand, BBD chips 0-2, PitchShift, FDN, Diffusion, Plate, Spring, Modal). `stabilityHammer_<engine>`: 10 s sustained 0.8-amp input at max-knob settings -> peak bounded < 4.0, no NaN (audit: Euclid Inf at 9 s; PerBand 1.26e21). Plus `perBandStereoSeparation`: impulse L only -> R wet energy < -40 dB rel L (audit: -9.4 dB bleed).
- [ ] **Step 2: NaN flush guards.** Per-block (not per-sample) finite check on one representative feedback state per engine; flush states/buffers to zero when non-finite. BBD: fix `tanhApprox`/`saturate` to return 0 for non-finite input (chips 0-2; chip 3 already survives). PitchShift: guard `lpState`.
- [ ] **Step 3: stability clamps (minimal, not recalibration).** Euclid: effective feedback `fbEff = feedback / max(1, tapGainSum)` (this is the stability fix; full Euclid recalibration is Task 3 -- here just make divergence impossible) + one-pole DC blocker in the loop. PerBand: `bandGains[i] = min(feedback * pow(tilt, Float(i)), 0.95)`.
- [ ] **Step 4: RT-safety.** (a) WaveguideDelay:145 per-sample `[Float]` -> four scalars (audit: disasm-confirmed malloc in loop). (b) FDNReverb:132,141 per-sample `x`/`y` arrays -> preallocated instance fields or tuples/scalars; `lineGains` per-block -> instance field updated in `updateParams`. (c) DiffusionReverb `combGains` likewise. (d) SpringReverb:107 `springOuts` -> scalars; hoist the per-sample `Int(Float(len)*tensionScale*sr/44100)`. (e) ModalReverb: preallocate fixed-capacity mode bank (12) in `init`; rebuild coefficients via `BiquadFilter.updateCoefficients(from:)` (state-preserving -- this ALSO fixes the audit's ring-kill: tail at -62.5 dB must survive a TONE step, add test `modalParamDragKeepsTail`). (f) EuclideanDelay: move Bjorklund/tapOffsets rebuild from `process` to `updateParams` (UI thread). (g) PerBandDelay: preallocate 4-band scratch; band-count rebuild on UI thread. (h) BBDDelay: allocate 4096-stage register once in `init` (spec says exactly this); `stages` becomes logical length; zero via `vDSP_vclr` on chip switch.
- [ ] **Step 5:** full `swift test` green (448 baseline + new); existing DelayTests/ReverbTests untouched. Commit `fix: delay/reverb stability, NaN recovery, RT-safe render paths`.

### Task 2: Wiring + lifecycle

- [ ] **Step 1 (TDD):** `euclidSurvivesReset`: set params, process, `reset()`, process again -> wet energy returns (audit: 0.0 forever; root cause `EuclideanDelay.reset()` clears `tapOffsets` but not `cachedSteps/cachedTaps/cachedTime`). Engine-level test for BPM re-sync: after a BPM change, EVERY track with `dlSync*` enabled gets new ms (audit: only the visible FXPanel track re-syncs).
- [ ] **Step 2: Euclid reset fix.** Reset cache keys so the next process/updateParams rebuilds (interacts with Task 1 Step 4f -- after the move, `reset()` should rebuild offsets directly or mark dirty for `updateParams`).
- [ ] **Step 3: BPM re-sync for all tracks.** Move the BPM observer out of FXPanel into app-level wiring (e.g. ContentView/PatternView observation or SequencerEngine): on BPM change, for each track whose `TrackFXUIState` has any `dlSync*` true, recompute `delayParams(bpm:)` and push via `setTrackDelay`. Keep FXPanel's onChange too if harmless (idempotent) or remove it; document the chosen owner.
- [ ] **Step 4: type-switch lifecycle.** Document the `updateType` reference-swap race in DelayEffect/ReverbEffect with a comment (UI-thread swap, audio-thread read -- accepted codebase pattern), and make the swap as safe as cheaply possible (e.g. build + configure the new instance fully BEFORE assigning the reference, single assignment last). No tail-handoff requirement.
- [ ] **Step 5:** full test green; commit `fix: delay reset, all-track BPM resync, safer type switch`.

### Task 3: EuclideanDelay rebuild

Audit anchors: taps off-by-one (TAPS=2 -> 1 echo); wet/dry RMS ratio 4.38 (+12.8 dB); TIME-step boundary delta 0.716 vs 0.005 control; sync times wrap the 8 s buffer (taps land at 1.0/3.0/4.0/6.0 s instead of 3/6/9/12).

- [ ] Tests first (`EuclideanDelayTests.swift`): `tapCountMatchesKnob` (TAPS=N -> N echoes, fb 0); `wetLevelNormalized` (wet/dry RMS within +-3 dB at defaults); `timeDragNoClick` (TIME step 60->64 ms boundary delta < 5x steady-state); `syncTimesClampToBuffer` (1/4 at 60 BPM: all echoes <= capacity, no wrap-aliasing -- assert echo times monotonic and < 8 s).
- [ ] Fixes: tap slot 0 maps to a full-grid tap (`steps * samplesPerStep`) or implement spec `rotation` -- pick the simpler, document; wet sum normalized by `tapGainSum` (compose with Task 1's `fbEff` so total loop gain logic stays in one place, comment the algebra); TIME/grid changes crossfade old/new tap sets over one block (two offset sets + ramp, allocation-free) or per-tap offset interpolation; clamp `samplesPerStep` so `(steps-1)*spp < capacity`.
- [ ] Existing pins green; commit `fix: euclidean delay taps, level, click-free retime, sync bounds`.

### Task 4: BBDDelay calibration

Audit anchors: echo at exactly 2x knob (50->100 ms, all chips); LFO phase seeded from clockAccum per block, never persisted (~86 Hz jitter, RATE near-placebo; single-call pitch swing +-12 percent at depth 0.1); MN3005 dead zone <= 92.857 ms (one register advance max per sample; clockAccum unbounded); PT2399 uncompensated drive +DC -0.107; MN3005 drive over-compensated (wet RMS 0.348 -> 0.245 across drive range).

- [ ] Tests first (`BBDDelayTests.swift`): `echoTimeMatchesKnob` (knob 100 ms -> echo 100 +- 3 ms, two chips); `shortTimesReachable` (MN3005 knob 30 ms -> echo ~30 ms, not 92.9); `lfoRateIsReal` (block-processed: pitch-modulation trajectory at rate 2 Hz has < 15 direction reversals over 1 s, vs ~128 measured red); `driveLevelDiscipline` (wet RMS across drive 0.5-3 within +-2 dB, both tanh and PT2399 paths); `pt2399NoDC` (|mean| < 1e-3 at drive 3).
- [ ] Fixes: `fClockBase = stagesF / delaySec` (drop the 2x -- THE preset-impacting change); `while clockAccum >= 1.0` multi-advance loop (kills the dead zone; also bound clockAccum); dedicated persisted `lfoPhaseL/R` ivars (delete the clockAccum seeding and the brevity comment); normalize-before-saturate on both chip families per the d8615e5 invariant + DC blocker (or the spec's input HP) on the PT2399 path.
- [ ] Existing pins green (DelayTests BBD cases assert echo presence, not timing); tooltips check (DelaySection BBD help strings); commit `fix: BBD time calibration, real LFO, drive discipline`.

### Task 5: WaveguideDelay rebuild

Audit anchors: junction `M = I - r*J` retains (1-r)^2+r^2 energy (T60 0.12 s at default IMPED regardless of DECAY 0.1-10 s; honest at IMPED=1 only); integer lengths detune (Fifth at 1.5 kHz -> -53 cents; Unison collapses to one resonance >= 1 kHz); DECAY/FREQ recompute clears lines mid-ring (step 0.038 + tail kill); DRIVE small-signal gain 1.4*drive (-5.9 to +8.5 dB across knob, wet +3 dB at mix 1); Custom preset == Fifth (diff 0.0); wet is mono (L==R exactly); saturated squeal hangs ~10 s after input stops at IMPED=1/max DECAY.

- [ ] Tests first (`WaveguideDelayTests.swift`): `decayKnobWorksAtDefaultImpedance` (T60 at DECAY 3.17 s, IMPED 2: measured within 2x of label -- red: 0.12 s); `tuningAccuracy` (resonance at FREQ 1500, Fifth: 2nd line within +-15 cents of 2250 -- red: -53); `unisonBeatsAboveOneKilohertz` (Unison at 2 kHz: >= 2 distinct resonance peaks); `decayDragKeepsTail`; `driveLevelFlat` (+-2 dB across knob); `customDiffersFromFifth`; `wetIsStereo` (L vs R tail not bit-identical); `ringoutTerminates` (input stops -> output < -40 dBFS within 1.5x labeled T60).
- [ ] Fixes: lossless 2-port scattering per the spec (Kelly-Lochbaum form; derive the energy-conservation identity in a comment) so RT60 calibration holds at any IMPED; fractional line lengths via `CircularBuffer.readLinear` + compensate the damper's ~0.22-sample phase delay; recompute branch: DECAY changes only touch `lineGains` (never clear); FREQ/preset changes keep buffer contents and move read offsets (chirp beats silence); DRIVE: `tanhApprox(x*drive)/tanhApprox(drive)` style normalization + retire the false 1.4 comment, target wet ~= dry at mix 1 defaults; gentle in-loop soft clip (the benchmark WaveguideEngine clamps +-0.95 in-loop -- mirror it) to kill the hanging squeal; Custom preset: distinct ratios (e.g. expose as a slight-detune unison [1.0, 1.003, 1.5, 2.001] or implement spec len params -- pick, document); stereo: L taps lines 0+1, R lines 2+3; knob display: dl_loss shown as seconds (DelaySection displayLabel; the exponential mapping already exists -- surface it).
- [ ] Existing pins green (incl. `waveguidePresetsDiffer` -- strengthen it to IMPED=2); commit `fix: waveguide junction, tuning, tail, drive, stereo`.

### Task 6: FDN/Diffusion/Plate calibration

Audit anchors: Plate DAMP inverted (HF index 0.053 at damp 0 -> 0.853 at damp 1); Plate T60 1.7x long at neutral damp (label 2 s -> 3.37 s), 3x short at damp 0; Plate tank capacity 6008 < needed 8000 (SIZE > 1.5 placebo; MOD wraps to 7-sample tap, tail RMS halves); Diffusion dual mono (corr 1.000; FDN 0.032); wet levels FDN -4.8 / Plate -5.2 / Diffusion -10.0 dB.

- [ ] Tests first (`ReverbCalibrationTests.swift`): `plateDampDirection` (HF index decreases as damp rises); `plateT60Honest` (label 2 s, damp 0.35: measured within +-30 percent); `plateSizeTwoWorks` (tank length grows past size 1.5; no wrap at MOD 1 -- tail RMS at size 2/mod 1 >= 0.7x mod 0); `diffusionIsStereo` (tail interchannel corr < 0.9); `wetLevelsMatched` (three engines' wet-only RMS within +-3 dB of each other on noise).
- [ ] Fixes: Plate damp filter to the smoothing form (`dampL = c*dampL + (1-c)*x`, c = 0.05 + damping*0.7), re-check default voicing; Plate `tankFb` from the TRUE loop period (tank + tank-allpass mean) -- after the damp fix; Plate tank capacity `Int(8000*sr/44100) + 8 + modDepthMax` and clamp modulated offsets; Diffusion stereo via two decorrelated output taps (e.g. per-channel +-detuned allpass lengths or different comb-sum taps -- keep mono-compatible); Diffusion wet makeup ~x1.8 calibrated to match FDN within the test window.
- [ ] Existing ReverbTests pins green; help-string check (ReverbSection Plate/Diffusion); commit `fix: plate damp/T60/tank, diffusion stereo, matched wet levels`.

### Task 7: Spring + Modal + Granular

Audit anchors -- Spring: TONE bit-identical 0 vs 1 (confessed dead at SpringReverb.swift:135); DAMP inverted (tilt -10.9 dB at 0 -> +5.9 dB at 1); T60 2.6-2.9x (label 2 -> 5.49 s); BOUNCE mid-knob eigenvalue 0.5 cuts tail 17 dB at 2 s. Modal: T60 6.9x (label 2 -> 13.08 s; fix Q = pi*f*T60/6.908); DAMP flat trim (-7.9588 dB at both 200 Hz and 3.7 kHz); impulse wet -43 dB vs sustained-sine wet +13.9 dB gain (57 dB program swing; inaudible on drums at default mix); DRIVE `tanh(x*drive)/drive` attenuates -1.77 dB and is input-side despite "output" label; dead outHP code; Bar == Bell transposed. Granular: read rate `1 + pitchRatio` (PITCH 0 -> octave up; -12 -> +7 st); DECAY writes no feedback (5.4 dB trim; tail shape identical 0.5 vs 10 s); PITCH deterministic/uniform per grain; SPRD binary (corr 0.027 at knob 0.02); DENS +8.7 dB unnormalized; clamped grains freeze at write head (3.8 percent, dry leak); LCG uses low 24 bits.

- [ ] Tests first (`ModalGranularTests.swift` + Spring cases in `ReverbCalibrationTests`): Spring `toneIsAudible` (0 vs 1 differ), `springDampDirection`, `springT60Honest` (+-40 percent), `bouncePreservesEnergy` (tail RMS at 2 s, b 0.5 within 6 dB of b 0); Modal `modalT60Honest` (label 2 s -> measured within +-30 percent), `dampTiltsSpectrum` (top-mode band falls >= 6 dB more than fundamental band across damp), `audibleOnImpulse` (unit impulse, default decay: wet tail peak > -30 dBFS -- red: -43.2), `driveIsCharacterNotVolume`; Granular `pitchZeroIsUnison` (440 in -> dominant wet line at 440, not 880), `pitchDownWorks` (-12 -> 220 region dominant), `decayExtendsTail` (tail RMS at 1.5 s: DECAY 10 >> DECAY 0.5 -- red: both zero), `spreadIsContinuous` (corr at SPRD 0.25 between corr at 0 and 1, monotonic-ish), `densityLevelNormalized` (+-3 dB across DENS).
- [ ] Spring fixes: route TONE into the output taps (tilt blend) or delete knob+param (route it -- synth-nerd audience); damp polarity flip with re-tuned constants; T60 scaled by the low-band allpass group-delay factor (calibrate by probe, comment the (1+g)/(1-g) math); BOUNCE energy-preserving rotation (normalize rows to unit L2).
- [ ] Modal fixes: Q formula /6.908; per-mode DAMP gains (`pow(1 - damping*0.85, idx)`-style, calibrated); per-mode impulse-gain normalization so percussion is audible and sustained input does not pin the rail (this is the big voicing change -- calibrate against the audibleOnImpulse + a `sustainedDoesNotClip` probe); DRIVE drop the /drive post-divide and move saturation to output per label; delete dead outHP lines; (Bar preset: leave, note in docs).
- [ ] Granular fixes: `readPos -= (pitchRatio - 1)`; deactivate clamped grains (both ends); real DECAY feedback (`buffer.write(dry + wet*fb)`, fb < 0.85 stability-bounded -- with fix 1 in place; one-pole HP in the loop against DC); per-grain pitch spread (`pow(2, semis*jitter/12)`, jitter from the LCG, zero-centered); SPRD continuous offset scatter; DENS `1/sqrt(1+7*density)` normalization; LCG high bits (`rng >> 8`).
- [ ] Existing pins green; help strings updated where semantics changed; commit `fix: spring, modal, granular calibrated and controls real`.

### Task 8: Docs + TODO + finish

- [ ] `DELAY_EFFECTS.md` + `REVERB_EFFECTS.md`: rewrite as-built (the audit found both docs describe the original proposals -- unimplemented params, wrong topologies). Cover every engine changed in Tasks 3-7 with the new formulas/constants; mark deferred spec features as proposals.
- [ ] `TODO.md`: PitchShift grain-anchor redesign (with the 109-cent / 68-percent-AM measurements); BBD multi-pole AA filters; Diffusion per-comb mod phases; threading-cleanup note for the UI->audio typed-param/type-swap pattern.
- [ ] `docs/testing.md`: new suites. Plan checkboxes flipped. Full `swift test`; launch check is the controller's.
- [ ] Commit `docs: delay/reverb engine docs match audited implementations`; controller squash-merges + pushes per superpowers:finishing-a-development-branch.
