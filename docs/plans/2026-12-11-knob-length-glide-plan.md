# Knob length glide -- plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task by task, with a task reviewer per task and a whole-branch review at the end. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** a hand turn of a delay or reverb length knob (Per-Band BASE / SPREAD, Waveguide FREQ / IMPED / preset, FDN / Diffusion / Plate SIZE, FDN PREDELAY, Spring TENSION) glides the read positions with the slew the LFO path already uses, instead of snapping them, in C++ and in the Swift reference, bit identical.

**Architecture:** every place listed below computes a `snap` flag of the form `fresh || (unmodulated && slews settled)` and resets its slews when it is true. The glide path that follows (`glide = modulated || !settled`) already carries an unmodulated glide to its end (that is how a released LFO returns to base). So the change in every place is the same: the snap flag becomes `fresh` alone, where fresh is the first block, a reset, a sample-rate change (and for Per-Band a newly borrowed bank). Nothing else in the block changes: the gain ramps, `lineReadOffsets`, tap slews, `lengthModulated` and the Waveguide `unmod` gating stay as they are and already follow `sizeGlide` / `glide`. A length glides only when its knob moves while the unit renders (ruling 14): a `snapEpoch` carried with the published params marks the unit fresh (the existing sentinels only) at Play and at a load, so those start on the set lengths.

**Tech Stack:** C++20 (GroovyDSP), Swift 6, Swift Testing, SwiftPM.

**Spec:** `docs/plans/2026-12-11-knob-length-glide-design.md` (binding). Read with CLAUDE.md (C++ rules; Gotchas "Click sweeps hide smoothing under noise", "Tests must check what the app actually published", "Darwin libm rewrites" in the item-4 plan, "A test callback larger than the rig's buffers").

## Global Constraints

- Both sides in the same commit: every C++ change has its Swift twin (FX to C++ ruling 19); C++ stays bit identical to the Swift reference.
- The glide rate is the existing `Slew::kMaxStep` / `SlewedLength.maxStepPerSample` = 0.5 samples per sample (Spring per stage: a quarter of it). No new knob, no new UI, no new state.
- The gain / feedback recomputation that already runs with the slews stays as it is. Only the snap condition changes.
- C++ rules: `GDSP_NONBLOCKING` stays on every touched audio-thread function, `-ffp-contract=off`, no allocation, lock or ObjC on the audio thread. No new libm call (so no Darwin rewrite risk).
- C ABI: `GDSPDelayParams` and `GDSPReverbParams` gain `uint32_t snapEpoch`; `gdsp_abi_version()` goes from 18 to 19 (and the two tests pinning 18: `GroovyDSPFoundationTests`, `GroovyDSPScaffoldTests`).
- Steady-state renders and LFO-modulated renders must not move. Renders whose params change mid-render without an LFO may move; each moved hash is re-recorded with its measured difference.
- Test renders use blocks of at most 512 frames; no unseeded randomness; noise-free input (CLAUDE.md gotcha); the click test asserts the render is audible before it compares.
- Commit prefixes `test:` / `fix:` / `docs:`; first line under 70 chars; no emojis; end each message with the session's Co-Authored-By / Claude-Session trailer.

## Review Focus

1. **A knob drag**, not a single step: a new target every block (or several adoptions inside one block) while the previous glide still runs. Expected: the slews chase the newest target, no click. Pinned by the `drag` cases in Tasks 2-4.
2. **A reversal mid-glide** (up, then back down before the glide settles). Expected: no click, the glide turns round at the slew rate. Pinned by the `reversal` cases in Tasks 2-4.
3. **A change that is also a fresh start**: Per-Band BANDS changed together with BASE (a new bank: fresh lines), a reset, a sample-rate change. Expected: these still snap. Pinned in Tasks 2 and 3 (fidelity cases with a reset / band change after a knob step) and by the existing `sampleRateChangeSnaps`.
4. **The longest glide**: Per-Band BASE across its whole UI range (a 1.5 s line). Expected: finite, bounded, settles within `|delta| / 0.5` samples plus one block, then returns to the bit-identical integer read. Pinned in Task 2.
5. **A knob turned while stopped, a load, then Play or an export**: transport start does not reset the FX units (only New Pattern does), so without ruling 14 the first blocks after Play would glide from the old lengths. Expected: Play, a load (preset, Open, New, anything through `applyAllTrackFX`) and an export start on the set lengths; only a knob moved while the unit renders glides. Pinned in Task 5 (engine-level stop / knob / `prepareTransport` test, load-while-playing test, export equals playback).

---

## Snap sites (audited 2026-12-11 on `298c5659`)

In scope (snap on an unmodulated knob change today; all change):

| Effect / knob | C++ | Swift reference |
|---|---|---|
| Per-Band BASE / SPREAD | `DelayPerBand.cpp:290` (`if (!lengthModulated && u.bandSlew[i].isSettled(u.slewBase[i])) reset`); fresh path 282-287 (`rebuilt`) stays | `PerBandDelay.swift:343, 347, 351, 355` (same per band); fresh path 337-341 stays; comments 132-133, 331-335 |
| Waveguide FREQ / IMPED / preset | `DelayWaveguide.cpp:134-137` (`snap[i] = fresh \|\| (unmod && settled)`), applied 152-154 | `WaveguideDelay.swift:222-227`, applied 249-252; comment 218-221 |
| FDN SIZE (and DECAY, same block) | `ReverbFDN.cpp:139` (`snap = fresh \|\| (o.size == 0 && sizeSlewsSettled(u))`), applied 152-158 (line slews, `lineReadOffsets`, tap slews) | `FDNReverb.swift:165`, applied 176-182; comment 162-163 |
| FDN PREDELAY | `ReverbFDN.cpp:176` (`preTarget == 0 \|\| srChanged \|\| (o.predelay == 0 && settled)`) | `FDNReverb.swift:201`; comment 198-199 |
| Diffusion SIZE | `ReverbDiffusion.cpp:136`, applied 151-155 (combs, allpasses, decorrelator) | `DiffusionReverb.swift:185`, applied 201-205; comment 182-183 |
| Plate SIZE | `ReverbPlate.cpp:133`, applied 145-151 (input APs, tank, tank APs, tap) | `PlateReverb.swift:153`, applied 165-171; comment 151-152 |
| Spring TENSION | `ReverbSpring.cpp:184`, applied 193 | `SpringReverb.swift:225`, applied 232; comment 223-224 |

Checked and out of scope (ruling 6): BBD TIME (`DelayBBD.cpp:185-190`, `BBDDelay.swift:268-275`: snaps the clock rate, the bucket contents do not jump), Euclidean TIME (`DelayEuclidean.cpp:253-258`, `EuclideanDelay.swift:426-433`: an unmodulated TIME change already crossfades the old and new tap sets over 512 samples in `rebuildTaps`), Pitch TIME (`PitchShift.cpp:510-515`, C++ only: the centre snaps but the running heads keep their positions and new grains crossfade in), Granular (no length slews: SIZE only bounds where new grains start), Modal (no delay lines: an unmodulated knob turn rebuilds the bandpass coefficients at once with filter state kept, `ReverbModal.cpp:203-208`; a coefficient step, not a length snap).

What the snap path does that the glide path must still do (checked; nothing to add):
- FDN: the snap sets `lineReadOffsets` and the tap slews; the glide loop writes `lineReadOffsets[j]` per sample and steps `tapSlews[t]`, and `sizeSlewsSettled` includes the taps, so both land on the targets. `rampGains` ramps toward `lineGains` while `sizeGlide` (via `gainsModulated`) plus one trailing block: unchanged. The `fresh` branch that seeds `rampGains` stays.
- Diffusion: same for the combs (`rampGains` / `combGains`), the allpasses and the decorrelator.
- Plate: `tankFbRamp.beginBlock(tankFb, sizeGlide || o.decay != 0, ...)` already ramps while the slews move.
- Spring: the five block ramps take `glide || o.decay != 0`; unchanged.
- Per-Band: unmodulated, `tgt[i] = fds[i]` (the integer length) and `glide` comes from `!isSettled(fds[i])`; the glide reads `readLinearSafe` until the slew lands exactly on `fds[i]`, then the integer read resumes. `lengthModulated` is untouched. `slewBase[i]` is still assigned. **Reset:** `perBandReset` (`DelayPerBand.cpp:359-364`) and `PerBandDelay.reset` (`PerBandDelay.swift:148-158`) only reset the slews to `slewBase`; a BASE change adopted after a reset relied on the deleted snap line to snap over the cleared lines. Both now also set `bankAdopted = true`, so the next block takes the existing `rebuilt` path (ruling 13).
- Waveguide: `glide = o.freq != 0 || o.impedance != 0 || !settled`; `lineGains` follow `slew[i].current` (A13). `unmod` becomes unused once the snap is `fresh` alone: delete it on both sides.
- A DECAY-only change enters the same FDN / Diffusion block with the slews settled on unchanged lengths: today's snap resets them to the same values, so removing it changes nothing there (DECAY-only renders stay bit identical).

## Rulings

1. **Click metric** (coordinator, after the plan review). `maxSecondDifference(x) = max |x[n] - 2 x[n-1] + x[n-2]|` over both channels, in the window from the change frame to the change frame + 44100 (ruling 3). The baseline is the larger of the same metric over the same window of two renders without the change: the whole render at the old value, and the whole render at the new value. `ratio = stepped / baseline`. **Why the input is near 1 kHz:** a rate-limited slew puts a slope kink in the read position where a glide starts or stops (read speed changes by 0.5) and a double one at a reversal (by 1). On a sine `A sin(w n)` (`w = 2 pi f / sr`) the kink adds a second difference of about `0.5 A w` at a start or stop and `A w` at a reversal, against the baseline `A w^2`, so the glide ratio is about `0.5 / w` (start / stop) and `1 / w` (reversal). At 220 Hz (`w = 0.0313`) that is 16 and 32 (the review's simulation: snap 656, glide 12-16, reversal 32), so a small margin cannot hold. At 1 kHz (`w = 0.1425`) it is 3.5 and 7.0.
2. **Margin** (coordinator). `M = 8` for every family, with the input sine near 1 kHz (ruling 8). The test asserts each snap case reads `ratio >= 2 M` on today's code (Step 2 of Tasks 2-4; that is the red run). **Steps must not be a whole number of periods:** a length change of a whole number of periods reads the same sine and hides the snap (an 80 -> 250 ms step at 1 kHz is 7497 samples = 170 periods: snap ratio 1.0). Pick each step so the sample delta of the moved line(s) is `(k + 0.3 ... k + 0.7)` periods (44.1 samples per period at 1 kHz); for multi-line reverbs at least the longest line. If no `M = 8` case can be made to separate, stop and report the table. The table (case, snap, glide, baseline) goes into the test file's doc comment and into "As built" below.
3. **Window.** 1 s after the change, except the longest-glide case (Review Focus 4): from the change to the computed glide end plus 512 frames, with `blocks = 172 + Int(ceil((2 * deltaSamples + 512) / 512)) + 2` explicit in the case (about 2.6 s plus a block for the full BASE range).
4. **Fresh start** (still snaps): the first block (`cachedSize == -1`, `cachedTension == -1`, `cachedPreset == -1`, `preTarget == 0`), a reset (which sets those sentinels; Per-Band through ruling 13), a sample-rate change, Per-Band's newly borrowed bank (`rebuilt`: its lines are silent), and a changed `snapEpoch` (ruling 14).
5. **Waveguide preset glides too.** A preset is a menu, but it moves the same four read positions; a snap clicks the same way. One rule for all three Waveguide length inputs.
6. **Scope.** BBD, Euclidean and Pitch TIME stay as they are (see the audit above). Task 1 adds their step-change click cases as guards that must be green on today's code. If one is red, stop and report it for a scope decision; do not change it in this item.
7. **Click tests render the C++ unit**, which is what the app plays (`DelayFidelity.renderCpp` / `ReverbFidelity.renderCpp`); the Swift side is held to it by the fidelity extensions.
8. **Input.** A sine near 1 kHz (1000 Hz; ruling 1), amplitude 0.5 on both channels (Waveguide 0.1: at 0.5 its loop clamps add corners, see `maxCurvatureSpikeRatio`'s doc), MIX 1. Diffusion and Plate run with `rv_mod` 0 so their internal MOD LFO does not set the curvature floor (gotcha). The change lands after 2 s (block 172) so the reverb tails are built. **Step sizes for the fidelity glide checks:** every unmodulated step in a fidelity case moves at least one length by more than 256 samples (one 512-frame block of slew at 0.5), and Spring's by more than 128 per stage, so `slewCurrents != slewTargets` holds at the end of the change block.
9. **Long glides are accepted.** At 0.5 samples per sample a full-range Per-Band BASE turn bends for about 2.6 s. That is the design's rate; no faster slew for knob turns.
10. **Comments.** The Swift and C++ comments that say "Snap only for an unmodulated knob turn" or "behaves exactly as before" are rewritten to say a knob turn glides and only a fresh start snaps.
11. **Release note.** `ReleaseNotes.swift` has no DRAFT entry today (newest is 0.9.2 (9), shipped). Add a line only if a DRAFT entry exists on the loop branch when Task 6 runs.
12. **Manual.** The knob glide is user-visible, so the in-app manual's Part 2 delay and reverb pages are updated (CLAUDE.md conventions), with the engine docs.
13. **Per-Band reset stays a snap** (coordinator). `perBandReset` and `PerBandDelay.reset` set `bankAdopted = true` on both sides, so the block after a reset takes the existing `rebuilt` path (slews and `slewBase` onto the current integer lengths). `perBandKnobTurnGlides` has a reset case.
14. **A length glides only when its knob moves while the unit renders** (coordinator). Play, a load (preset, Open, New, anything through `applyAllTrackFX`) and an export start on the set lengths. Mechanism:
    - `TrackDelay.Config` and `TrackReverb.Config` carry `snapEpoch: UInt32`, copied into `GDSPDelayParams.snapEpoch` / `GDSPReverbParams.snapEpoch` (ABI 19). It is part of the full config published through the `TripleBuffer` (full-state rule), a plain value: no allocation.
    - At adoption, in `gdsp_delay_update` / `gdsp_reverb_update` (reached from `gdsp_fx_adopt_delay` / `gdsp_fx_adopt_reverb`, `TrackFX.cpp:570-571, 622`), a `snapEpoch` different from the unit's last one marks the unit fresh by setting only the existing sentinels: FDN / Diffusion / Plate `cachedSize = -1`, Spring `cachedTension = -1`, Waveguide `cachedPreset = -1`, FDN `preTarget = 0`, Per-Band `bankAdopted = true`; then stores the epoch. No line clear, no other state. A new unit stores the epoch it is created with.
    - The Swift `DelayProcessor` / `ReverbProcessor` mirror it identically: their config carries the epoch, and `applyAdopted` calls a new `markFresh()` on the effect (a `DelayEffect` / `ReverbEffect` requirement with a no-op default; the six effects above set the same sentinels).
    - The epoch is bumped (on the UI thread, in `SequencerEngine`) in `applyAllTrackFX` (`SequencerEngine.swift:992`) and at transport start in `prepareTransport` next to `settleFXSends()` (`SequencerEngine.swift:392`), and the bump forces a publish of every lane even when the params dict is unchanged. `prepareTransport` is quiescent, so the lanes adopt before the first block (`adoptPending` as today).
    - Export already builds fresh units (`ExportSnapshot.swift:166-199`), so it starts on the set lengths without the epoch.
15. **Engine-level dependency.** Engine-level tests that render, change a length and compare against an export (`OfflineRenderTests.playback`, the wiring and identity suites) depend on ruling 14; until Task 5 lands, such a test may show a glide in playback that the export does not have. Expected hash movers once Task 5 is in: none.

---

### Task 1: Click harness and the out-of-scope guards

**Files:**
- Modify: `Tests/GroovyBoxTests/DSPProbeHelpers.swift` (add `maxSecondDifference`)
- Create: `Tests/GroovyBoxTests/Support/KnobStepClick.swift`
- Create: `Tests/GroovyBoxTests/KnobGlideClickTests.swift`

**Interfaces:**
- Produces:
  - `func maxSecondDifference(_ x: [Float]) -> Float` (0 for fewer than 3 samples).
  - `enum KnobStepClick` with
    - `struct Case { var family: Family; var type: Int; var params: [String: Double]; var steps: [(block: Int, key: String, value: Double)]; var amp: Float = 0.5; var freq: Float = 1000; var window: Int = 44100; var blocks: Int = 172 + 88 }`, `enum Family { case delay, reverb }`. `steps` holds the knob changes (one entry for a single step; several for `drag` / `reversal`); the first step's block is the change block (172 by default).
    - `static func measure(_ c: Case) -> (stepped: Float, baseline: Float, ratio: Float, peak: Float)`: renders `c.blocks` blocks of 512 of the C++ unit three times (with the steps; old values throughout; final values throughout, all params set on block 0), each on the same `c.freq` sine at `c.amp` on both channels, measures `maxSecondDifference` of L and R over the window, returns the ratio per ruling 1 and the stepped render's peak in the window.
    - `static let margin: Float = 8` (ruling 2). Each task's Step 2 is the red run: it asserts `ratio >= 2 * margin` for every snap case on today's code.

- [ ] **Step 1: Write the helper and the guard tests**

`@Suite("Knob length glide") struct KnobGlideClickTests` with:

```swift
@Test("out-of-scope TIME steps do not click today", arguments: ["bbd", "euclid", "pitch"])
func outOfScopeTimeSteps(which: String)
// BBD type 2 dl_time 200 -> 350.5, Euclidean type 1 dl_time 60 -> 110.5,
// Pitch type 4 dl_time 200 -> 350.5 (half-period deltas at 1 kHz, ruling 2);
// dl_mix 1; each also back down.
// #expect(r.peak > 0.01, "audible")
// #expect(r.ratio < KnobStepClick.margin, "\(which): ratio \(r.ratio)")
```

Print one line per case, `KNOBCLICK <case> stepped <s> baseline <b> ratio <r>`, so the table for ruling 2 can be read from the log.

- [ ] **Step 2: Run them**

Run: `swift test --filter KnobGlideClickTests`
Expected: PASS. A red case stops the item (ruling 6): report its `KNOBCLICK` line.

- [ ] **Step 3: Commit** (`test: knob step click harness`)

---

### Task 2: Delays -- Per-Band BASE / SPREAD and Waveguide FREQ / IMPED / preset

**Files:**
- Modify: `Sources/GroovyDSP/DelayPerBand.cpp:288-293`, `Sources/GroovyBox/DSP/PerBandDelay.swift:132-133, 331-357`
- Modify: `Sources/GroovyDSP/DelayWaveguide.cpp:133-155`, `Sources/GroovyBox/DSP/WaveguideDelay.swift:218-252`
- Test: `Tests/GroovyBoxTests/KnobGlideClickTests.swift`, `Tests/GroovyBoxTests/DelayFidelityTests.swift`

**Interfaces:**
- Consumes: `KnobStepClick.measure`, `.margin` (Task 1).

- [ ] **Step 1: Write the click tests**

```swift
@Test("delay length knob steps glide", arguments: delayCases)
func delayKnobStepGlides(name: String)
// Per-Band (type 3, defaults, dl_mix 1): dl_base 80 -> 250.5, 250.5 -> 80;
//   dl_spread 120 -> 300.5, 300.5 -> 120 (deltas not a whole number of
//   1 kHz periods, ruling 2; check the sample delta of every band);
//   drag: dl_base 80 -> 250.5 in 20 equal steps, one per block;
//   reversal: dl_base 80 -> 250.5 at block 172, back to 80 at 176.
// Waveguide (type 5, defaults, dl_mix 1, amp 0.1): dl_freq 440 -> 330 and back;
//   dl_impedance 2 -> 3.5 and back; dl_preset 1 -> 2 and back (check each
//   line's delta against ruling 2; nudge the value if a delta is whole);
//   drag: dl_freq 440 -> 330 in 20 steps.
// #expect(r.peak > 0.01); #expect(r.ratio < KnobStepClick.margin, "\(name): \(r.ratio)")

@Test("Per-Band BASE across its whole range glides and settles")
func perBandLongestGlide()
// dl_base from the UI minimum to the UI maximum (FX controls range),
// `blocks` and window per ruling 3 (explicit: 172 + glide blocks + 2); finite; ratio under the margin; after the glide end the C++
// probe's slews equal the integer lengths and `gliding == 0`.
```

- [ ] **Step 2: Run them, see red**

Run: `swift test --filter KnobGlideClickTests`
Expected: every single-step and reversal case FAILS on today's code, and a companion assertion in the same run shows `ratio >= 2 * KnobStepClick.margin` for each (record each `KNOBCLICK` line). A case under `2 M` has a whole-period step (ruling 2): change the step, not the margin. If it still does not separate, stop and report.

- [ ] **Step 3: Change C++ and Swift together**

Per-Band: drop the snap line inside `if (fds[i] != u.slewBase[i])` (C++ loop) and its four Swift twins; `slewBase` is still assigned. The `rebuilt` branch stays. `perBandReset` and `PerBandDelay.reset` set `bankAdopted = true` (ruling 13). Waveguide: `snap[i] = fresh` (Swift `snapN = fresh`), delete `unmod` on both sides. Rewrite the comments (ruling 10).

- [ ] **Step 4: Extend the fidelity suite**

In `DelayFidelityTests`:

```swift
@Test("Per-Band: unmodulated BASE / SPREAD changes glide bit for bit, a band change still snaps")
func perBandKnobTurnGlides()
// 100 blocks via perBandRender: BASE 80 -> 250 at block 10, SPREAD 120 -> 300
// at 30, BASE back at 32 (mid-glide), BANDS 3 -> 4 with BASE 150 at 50
// (fresh bank), BASE 150 -> 400 at 70 then `reset: true` with BASE 80 at 71,
// 28 blocks to settle. Every step moves a band by > 256 samples (ruling 8).
// #expect(c.probes[10].gliding != 0 && c.probes[32].gliding != 0)
// #expect(probe slews at blocks 50 and 71 equal the integer lengths)   // snapped
// #expect(c.probes.last?.gliding == 0)

@Test("Waveguide: unmodulated FREQ / IMPED / preset changes glide bit for bit")
func waveguideKnobTurnGlides()
// as waveguideModulation: Swift debugSlewCurrents / debugLineGains against
// the C++ probe per block, with FREQ 440 -> 330 at 10, IMPED 2 -> 3.5 at 20,
// preset 1 -> 2 at 22, a reset at 40, then 20 blocks; slews glide at 10
// (current != target), equal targets right after the reset, settle at the end.
```

Add a `gliding` non-vacuity check to `waveguidePresetAndFreqChange` (some block after 15 glides).

- [ ] **Step 5: Run**

Run: `swift test --filter "KnobGlideClickTests|DelayFidelityTests|DelayModulationTests|DelayLaneFidelityTests|WaveguideDelayTests|DelayTests"`
Expected: PASS. A glide case over `M = 8` is a finding: stop and report the table (ruling 2).

- [ ] **Step 6: Full suite**

Run: `swift test`
Expected: PASS, or a moved hash pin: re-record it with its measured peak difference (`HashPin.peakDifferenceDB` against the old render) named in the commit body. Expected movers: none (no hashed render turns a delay length knob without an LFO; checked: `HandoffIdentityTests.liveEditScriptIdentity` changes only BANDS, which still snaps). **Note (ruling 15):** an engine-level test that renders, changes a length while stopped or by a load, and compares against an export depends on Task 5's `snapEpoch`; if one goes red here for that reason, record it and leave it for Task 5 rather than re-recording it.

- [ ] **Step 7: Commit** (`fix: delay length knob turns glide instead of snapping`)

---

### Task 3: Reverbs -- FDN, Diffusion and Plate SIZE

**Files:**
- Modify: `Sources/GroovyDSP/ReverbFDN.cpp:137-158`, `Sources/GroovyBox/DSP/FDNReverb.swift:161-182`
- Modify: `Sources/GroovyDSP/ReverbDiffusion.cpp:134-155`, `Sources/GroovyBox/DSP/DiffusionReverb.swift:181-205`
- Modify: `Sources/GroovyDSP/ReverbPlate.cpp:131-151`, `Sources/GroovyBox/DSP/PlateReverb.swift:149-171`
- Test: `Tests/GroovyBoxTests/KnobGlideClickTests.swift`, `Tests/GroovyBoxTests/ReverbFidelityTests.swift`

**Interfaces:**
- Consumes: `KnobStepClick.measure`, `.margin` (Task 1).

- [ ] **Step 1: Write the click tests**

```swift
@Test("reverb SIZE steps glide", arguments: sizeCases)
func reverbSizeStepGlides(name: String)
// rv_mix 1; Diffusion and Plate rv_mod 0.
// FDN (1): rv_size 1.0 -> 2.2, 2.2 -> 1.0; Diffusion (3): 1.0 -> 1.8 and back;
// Plate (5): 1.0 -> 1.8 and back (nudge a value if the longest line's delta
// is a whole number of 1 kHz periods, ruling 2); drag (20 steps, one per
// block) and reversal (back after 4 blocks) on each type.
// #expect(r.peak > 0.01); #expect(r.ratio < KnobStepClick.margin)
```

- [ ] **Step 2: Run them, see red**

Run: `swift test --filter KnobGlideClickTests`
Expected: the single-step and reversal SIZE cases FAIL, each with `ratio >= 2 * KnobStepClick.margin` asserted in the same run; record the table (ruling 2 if one does not separate).

- [ ] **Step 3: Change C++ and Swift together**

In each of the three: `snap = fresh` (keep the variable; delete the `o.size == 0 && sizeSlewsSettled` clause). Everything else in the block stays (Architecture; audit above). Rewrite the comments.

- [ ] **Step 4: Rework the fidelity cases**

`fdnKnobTurnSnapsOrGlides`, `diffusionKnobTurnSnapsOrGlides` and `plateKnobTurnSnapsOrGlides` become "...: an unmodulated size change glides, also one after a size offset" (rename the functions `...KnobTurnGlides`). Same block layout (its steps already move the longest line by more than 256 samples; keep it so, ruling 8), plus a `reset: true` block 10 blocks after the second change, then enough blocks for the longest glide to settle. Expectations:

```swift
#expect(s.slewCurrents[10] != s.slewTargets[10], "the knob turn glides")
#expect(s.slewCurrents[27] != s.slewTargets[27], "glide after an offset")
#expect(s.slewCurrents[resetBlock] == s.slewTargets[resetBlock], "a reset snaps")
#expect(s.slewCurrents.last == s.slewTargets.last, "settled")
```

(`expectIdentical` already compares audio, slews and ramped flags bit for bit per block.)

- [ ] **Step 5: Run**

Run: `swift test --filter "KnobGlideClickTests|ReverbFidelityTests|ReverbModulationTests|ReverbLaneFidelityTests|ReverbTests|ReverbCalibrationTests"`
Expected: PASS.

- [ ] **Step 6: Full suite** as Task 2 Step 6. Expected movers: none (`AudioThreadSafetyTests`' reverb flurry turns `rvSize` but pins no hash).

- [ ] **Step 7: Commit** (`fix: reverb SIZE knob turns glide instead of snapping`)

---

### Task 4: Spring TENSION and FDN PREDELAY

**Files:**
- Modify: `Sources/GroovyDSP/ReverbSpring.cpp:182-195`, `Sources/GroovyBox/DSP/SpringReverb.swift:221-234`
- Modify: `Sources/GroovyDSP/ReverbFDN.cpp:176-178`, `Sources/GroovyBox/DSP/FDNReverb.swift:198-203`
- Test: `Tests/GroovyBoxTests/KnobGlideClickTests.swift`, `Tests/GroovyBoxTests/ReverbFidelityTests.swift`

- [ ] **Step 1: Write the click tests**

```swift
@Test("Spring TENSION and FDN PREDELAY steps glide", arguments: tensionPredelayCases)
func tensionAndPredelayStepGlides(name: String)
// Spring (2), rv_mix 1: rv_tension 0.5 -> 0.9 and back (longest stage moves
//   161 samples, > 128 per stage, ruling 8), drag, reversal.
// FDN (1), rv_mix 1: rv_predelay 12 -> 60 and back, drag, reversal.
// #expect(r.peak > 0.01); #expect(r.ratio < KnobStepClick.margin)
```

- [ ] **Step 2: Run them, see red** (as Task 3 Step 2).

- [ ] **Step 3: Change C++ and Swift together**

Spring: `snap = fresh`. FDN pre-delay: the reset condition becomes `u.preTarget == 0 || srChanged` (Swift `preTarget == 0 || srChanged`). Rewrite the comments.

- [ ] **Step 4: Rework / extend the fidelity cases**

`springKnobTurnSnapsOrGlides` becomes `springKnobTurnGlides` with the Task 3 expectations (its 0.5 -> 0.9 and 0.9 -> 0.1 steps move the longest stage by more than 128 samples). In the FDN case from Task 3 add an unmodulated `rv_predelay` 12 -> 60 step on its own block, expecting the pre-delay slot (the last slew) to glide there and settle by the end.

- [ ] **Step 5: Run** (Task 3 Step 5 filter). Expected: PASS.

- [ ] **Step 6: Full suite** as Task 2 Step 6.

- [ ] **Step 7: Commit** (`fix: Spring TENSION and FDN PREDELAY turns glide`)

---

### Task 5: Play, loads and exports start on the set lengths (`snapEpoch`)

**Files:**
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (`GDSPDelayParams`, `GDSPReverbParams`: `uint32_t snapEpoch`), `Sources/GroovyDSP/GroovyDSP.cpp:5` (ABI 19), `Sources/GroovyDSP/Delay.cpp:159` (`gdsp_delay_update`), `Sources/GroovyDSP/Reverb.cpp:46` (`gdsp_reverb_update`), the six units' fresh helpers (`DelayPerBand.cpp`, `DelayWaveguide.cpp`, `ReverbFDN.cpp`, `ReverbDiffusion.cpp`, `ReverbPlate.cpp`, `ReverbSpring.cpp`)
- Modify: `Sources/GroovyBox/Sequencer/TrackDelay.swift` (`Config`, the params struct builder), `Sources/GroovyBox/Sequencer/TrackReverb.swift` (same), the Swift `DelayProcessor` / `ReverbProcessor` configs and `applyAdopted`, `DelayEffect` / `ReverbEffect` (`markFresh()` with a no-op default) and the six Swift effects
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`applyAllTrackFX` :992, `prepareTransport` :392)
- Test: `Tests/GroovyBoxTests/KnobGlideClickTests.swift` (engine-level cases), `Tests/GroovyBoxTests/DelayFidelityTests.swift`, `Tests/GroovyBoxTests/ReverbFidelityTests.swift`, `GroovyDSPFoundationTests` / `GroovyDSPScaffoldTests` (ABI 19)

**Interfaces:**
- Produces: `GDSPDelayParams.snapEpoch`, `GDSPReverbParams.snapEpoch` (`uint32_t`); Swift `Config.snapEpoch: UInt32` on both lanes and both reference processors; `func markFresh()` on `DelayEffect` / `ReverbEffect`; `SequencerEngine.bumpFXSnapEpoch()` (UI thread: increments the engine's epoch, republishes every lane's delay and reverb config with it, even when the dict is unchanged).
- Mechanism: ruling 14.

- [ ] **Step 1: Write the failing tests**

```swift
@Test("Play starts on lengths set while stopped", arguments: ["perband", "waveguide", "fdn", "spring"])
func playStartsOnSetLengths(which: String)
// EngineRig with the effect on the kick (MIX 1), render 2 s, stop, change
// BASE / FREQ / SIZE / TENSION (and FDN PREDELAY) through setTrackFX +
// applyTrackFX, `prepareTransport(limiterCeiling: nil)`, render one
// 512-frame block: fxChain.delayProbe / reverbProbe slews == targets,
// gliding == 0.

@Test("a load while playing starts on the loaded lengths")
func loadWhilePlayingSnaps()
// Playing rig with FDN SIZE 1.0 and Per-Band BASE 80; set SIZE 2.2 / BASE
// 250 in the UI state and call applyAllTrackFX; the first block after
// adoption: slews == targets.

@Test("an export after a stopped knob change equals playback")
func exportEqualsPlaybackAfterStoppedChange()
// As playStartsOnSetLengths, then compare the export against
// OfflineRenderTests.playback for the same session: bit identical.
```

Fidelity: in `perBandKnobTurnGlides`, `waveguideKnobTurnGlides` and the reverb `...KnobTurnGlides` cases, add a block with a bumped `snapEpoch` and a changed length (the harness's `Block` gains `snapEpoch: UInt32?`, passed to both sides): slews equal targets on that block, audio bit identical.

- [ ] **Step 2: Run them, see red**

Run: `swift test --filter "KnobGlideClickTests|DelayFidelityTests|ReverbFidelityTests"`
Expected: the three engine-level tests FAIL (the first block after Play or the load glides); the fidelity epoch blocks fail to build or glide.

- [ ] **Step 3: Implement**

C++: each unit stores `lastSnapEpoch` (set at create from its first params); `gdsp_delay_update` / `gdsp_reverb_update` compare and, on a change, set only the sentinels of ruling 14, then store the epoch. `GDSP_NONBLOCKING` on everything touched. Swift: the same in `DelayProcessor` / `ReverbProcessor.applyAdopted` through `markFresh()`. Engine: `bumpFXSnapEpoch()` called from `applyAllTrackFX` and from `prepareTransport` next to `settleFXSends()`. ABI 19 in `GroovyDSP.cpp` and the two pinning tests.

- [ ] **Step 4: Run**

Run: `swift test --filter "KnobGlideClickTests|DelayFidelityTests|ReverbFidelityTests|DelayLaneFidelityTests|ReverbLaneFidelityTests|TrackFXFidelityTests|DelayWiringCppTests|ReverbWiringCppTests|OfflineRenderTests|GroovyDSPFoundationTests|GroovyDSPScaffoldTests"`
Expected: PASS.

- [ ] **Step 5: Full suite** as Task 2 Step 6, including any test left red in Tasks 2-4 under ruling 15. Expected movers: none.

- [ ] **Step 6: Commit** (`fix: Play and loads start FX lengths on the set values`)

---

### Task 6: Gate, benchmark, docs

**Files:**
- Modify: `docs/engines/DELAY_EFFECTS.md` (Per-Band "LFO modulation" ~374 and the bank note ~361; Waveguide ~648-650 and ~723)
- Modify: `docs/engines/REVERB_EFFECTS.md` (FDN ~162, Diffusion ~258, Plate ~346, Spring ~454; the A14 paragraph ~711-721 keeps "a sample-rate change snaps")
- Modify: `Sources/GroovyBox/Manual/Pages/DepthDelaysPage.swift` (~13 and the Waveguide IMPED paragraph ~152, "a knob turn steps them")
- Modify: `Sources/GroovyBox/Manual/Pages/DepthReverbsPage.swift` (~14)
- Modify: `docs/plans/2026-12-11-knob-length-glide-design.md` (status line), this plan ("As built")
- Maybe: `Sources/GroovyBox/Models/ReleaseNotes.swift` (ruling 11)

- [ ] **Step 1: Audio-thread safety**

Add to `AudioThreadSafetyTests` (if missing): while playing, turn an unmodulated Per-Band BASE and Waveguide FREQ every few blocks (a glide running through adoption), and call `bumpFXSnapEpoch()` between two blocks (the fresh-mark at adoption). Count allocations from the first block.

Run: `swift test --filter AudioThreadSafetyTests`
Expected: PASS, zero allocations.

- [ ] **Step 2: Interleaved release benchmark against `298c5659`**

Build A (`298c5659`) and B (the branch head) in two separate copies (`git worktree add <scratch>/bench-A 298c5659`, B in this worktree or a copy of it), then run A B A B A B, each:

`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter "StreamingBenchmark|ReleaseFidelity"`

Expected: every `RELEASE FIDELITY` line reports 0 differing samples; no case's mean rises in 3 of 3 pairs. Record the means in "As built". (The change removes a branch from per-block code; a rise is a measurement problem until shown otherwise.)

- [ ] **Step 3: Docs and manual**

Engine docs: a hand turn of a length knob while the unit renders glides at the same rate as the LFO path (0.5 samples per sample; Spring per stage a quarter); a fresh start (first block, reset, sample-rate change, Per-Band a new bank, and Play / a load / an export through `snapEpoch`) starts on the set lengths. Replace "snaps only when both the FREQ and IMPED LFO offsets are 0". Manual Part 2, plain words: turning SIZE, PREDLY, TENS, BASE, SPREAD, FREQ or IMPED (or the Waveguide preset) bends the pitch briefly like tape, it does not click. Release note per ruling 11.

- [ ] **Step 4: Status and As built**

Design status line: `Status: built 2026-12-1x on item/knob-length-glide, awaiting the hand check.` Fill "As built" below with the `KNOBCLICK` table (snap / glide / baseline per case), the margins, moved hashes (or "none"), and the benchmark means.

- [ ] **Step 5: Verify**

Run the `groovy-verify` gate (build, full suite, audio-thread safety, Xcode sync (no new source files in GroovyBox / GroovyDSP, so no regeneration expected), emoji scan).
Expected: green.

- [ ] **Step 6: Commit** (`docs: knob length turns glide`)

## As built

Margins: every snap case reads at least 2 M (16) on the pre-glide code; the lowest are Per-Band SPREAD back (20.5) and Diffusion SIZE back (20.6). Every glide case is under M, except the ruling 16 cases, which are held to the LFO path at 1.1 x. Moved hashes: none. No hash pin changed in any task.

Release benchmark (Task 6 Step 2, A = `298c5659`, B = `353f26bc`, run A B A B A B, `StreamingBenchmark|ReleaseFidelity`, mean callback ms, the mean of three runs): every `RELEASE FIDELITY` line reports 0 differing samples, in all six runs. Both sides record the same `cpuMax / budgetMs < 0.25` max-spike failures on the Waveguide "... top" switching cases (A 3, 3, 3; B 3, 3, 2), so these come before this item. **Open, for the coordinator:** six of 50 cases rose in 3 of 3 pairs, against the plan's "no case rises in 3 of 3":

| case | A | B | change |
|---|---|---|---|
| PitchSweepDrum | 0.6065 | 0.6098 | +0.5 % |
| Waveguide all ladders steady | 1.6953 | 1.7073 | +0.7 % |
| Waveguide PerBand sends | 0.6738 | 0.6809 | +1.1 % |
| Waveguide master analog | 0.8942 | 0.9138 | +2.2 % |
| Waveguide master hot | 0.9050 | 0.9343 | +3.2 % |
| Waveguide master switching | 0.7498 | 0.7695 | +2.6 % |

The three master cases (the largest rises) run no code this item touches, and B always ran directly after A. So this looks like an order or drift effect, but it has not been shown. Only PerBand sends runs changed per-block code.

**Settled (ruling 23):** a reversed-order rerun (B = `78aadb43`, run B A B A B A, same filter) puts all six cases flat or lower on B (PitchSweepDrum -0.3 %, all ladders steady -1.1 %, PerBand sends -1.4 %, master analog -0.4 %, master hot -0.3 %, master switching -0.3 %; none rises in 3 of 3). Three other cases rose in 3 of 3 there (LayeredTransient +3.2 %, crush stutter +1.4 %, Spring sends +1.6 %), none of them in the first run; LayeredTransient runs no code this item touches. The sum of the 50 means is 47.638 ms on A and 47.586 ms on B. So the rises follow run order, not the code: no measurable CPU cost. RELEASE FIDELITY 0 differing samples in all six runs; the same Waveguide max-spike failures on both sides. Cost if wrong: a CPU rise of 1-3 % on some cases, well inside the budget (all means under 15 %).

Rulings added while building Tasks 1-2 (accepted by the coordinator):
- **Glides inside a feedback loop** (ruling 16): a length glide inside a feedback loop (Waveguide FREQ across a resonance, reverb SIZE down) raises loop level like the LFO glide; judged against the LFO path by the spike metric and an onset check, not by the absolute second difference alone. Each such case renders the same movement as a knob step and as an LFO offset and asserts spike ratio and max second difference each <= 1.1 x the LFO's (equality expected); each goes red on the pre-glide code.
  - Waveguide FREQ 440 -> 330 in 20 steps: 33 x on ruling 1's metric (61 x snapped); the swept loop rings up to peak 1.0 (a mode of the 3x line crosses 1 kHz near 333 Hz). Glide = LFO: spike 14.58, d2 0.1492; snap: spike 21.58, d2 0.2745.
  - Plate SIZE 1.8 -> 1.0 reads 9.55 x on ruling 1's metric: the shortened tank re-reads content the glide pitched up. Glide = LFO: spike 7.12, d2 0.1191; onset (first glide block's curvature per peak) 0.068 against 0.020 before, bound 4 x; snap: spike 140.3, d2 0.697, onset 1.025. **Hand check:** the Plate level rises from 0.35 to about 1.0 over about 0.2 s on a SIZE turn down with a steady tone.
  - FDN SIZE down / reversal (6.1 / 6.6 x, under M) are also held to the LFO path: equal (spike 6.47 / 15.85); snap 24.98 / 133.3.
  - Full-range downward turns (Tasks 3-4 review): Plate SIZE 2.0 -> 0.3 reads 26.0 x, Diffusion SIZE 2.0 -> 0.2 40.6 x, Spring TENSION 1.0 -> 0.1 12.0 x (reversal 10.9 x) on the absolute metric; each equals the LFO path (spike 6.41 / 6.14 / 6.19 / 4.95) and fails the 1.1 x bound on the snap code (spike 52.4 / 60.7 / 29.2 / 57.1). **Hand check:** turn Plate and Diffusion SIZE and Spring TENSION from the top of their range to the bottom in one move while a pattern plays: expect a strong upward bend and a level rise, no click.
  - FDN PREDELAY down / reversal (7.67 / 7.18 x, under M but close) are held to the LFO path too: equal (spike 4.47 / 9.82, d2 0.0292 / 0.0274); snap 65.6 / 68.7.
  - The separating drag case in `delayKnobStepGlides` is FREQ 120 -> 80 in 5 steps (snap 100.5, glide 3.72); the earlier 440 -> 550 read 1.4 x snapped too and could not fail (review fix).
- **Waveguide IMPED and preset click cases run at FREQ 120** (ruling 17): at 440 the lines (28-111 samples) move at most 0.15 of a 1 kHz period and hide the snap (old code 4.3-9.6 x); at 120 the longest line moves 0.45 / 0.55 periods (snap 25-58 x). FREQ 110 drives the loop into its clamps (9th mode at 990 Hz), FREQ 150 gives IMPED up a 5.4 x snap.
- **Longest Per-Band glide is BASE 10 -> 999.5 ms** (ruling 18): 10 -> 1000 moves every band 990 whole periods and hides the snap; 999.5 moves 43636 samples (`blocks = 346`).
- **Spring TENSION click cases step 0.5 -> 0.95** (ruling 19): 0.5 -> 0.9 snapped at only 8.3 x up (stage deltas near whole 1 kHz periods); 0.95 separates both ways (38.7 / 28.5). The fidelity case keeps the plan's 0.9 / 0.1 steps.
- **FDN PREDELAY click cases run at DECAY 0.3 s and step 12 -> 60.5 ms** (ruling 20): 12 -> 60 moves 48.0 whole periods; and at the default DECAY 2.5 s the tank's steady ring buries the snapped input (best 7.5-11.7 x over every step and diffusion tried). At 0.3 s the snap reads 21.8 x.
- **Task 5 `snapEpoch`** (ruling 21): each lane (`TrackDelay` / `TrackReverb`, and the Swift `DelayProcessor` / `ReverbProcessor`) keeps its own epoch counter; `SequencerEngine.bumpFXSnapEpoch(_ apply:)` bumps every lane, runs `apply` (whose publishes carry the new epoch) and then publishes the epoch on each lane `apply` left unpublished, so a load is one publish per lane and never plays a glided block before the snap. The epoch is checked only when params are applied (`hasParams != 0` / non-nil params, both sides); the first params a unit applies record the epoch without marking it fresh. The export test compares a RING OUT export (whose first N samples are playback from Play; a LOOP export folds its tail into the start) bit for bit against `OfflineRenderTests.playback`; red on the pre-epoch code for all four types.
- **A sound preset load snaps its own track** (ruling 22, whole-branch review): `applySound` wraps `applyTrackFX` in `bumpFXSnapEpoch(track:)`, which bumps and publishes only that track's delay and reverb lanes, so a loaded sound starts on its lengths (as the manual says) while other tracks' running glides carry on (`soundLoadWhilePlayingSnaps`, red before: Per-Band still gliding, FDN slews off target).
- **Known limitation, first apply** (whole-branch review): a unit records the epoch of the first params it applies without marking itself fresh. A unit created fresh already starts on its set lengths, so the epoch is not needed there. The case where a unit's first applied params carry a newer epoch while it still holds glide state cannot happen in the app. No code change.
- **Hand check, Play with a length LFO** (whole-branch review, accepted): Play bumps the epoch, so the slews re-snap to the unmodulated length and then glide to the LFO's offset again. A tail held from before Stop can jump at Play. This matches reset and export.
- **The red-run `>= 2 M` assertions lived in a temporary test**, removed with the fix (they cannot stay green).
- **Waveguide fidelity steps** (ruling 8): the Waveguide lines are at most 2205 samples, so only the FREQ step (80 -> 45 Hz, line 0 moves 356 samples) is checked as still gliding at its block's end; the IMPED and preset steps are checked by the per-block `gliding` flag.

Click table, Tasks 1-2 (ratio = stepped / baseline over 1 s from the change; M = 8):

| case | snap (old) | glide | baseline |
|---|---|---|---|
| Per-Band BASE 80 -> 250.5 / back | 70.1 / 30.3 | 2.47 / 2.58 | 0.01452 |
| Per-Band SPREAD 120 -> 300.5 / back | 27.7 / 20.5 | 3.22 / 3.81 | 0.01462 |
| Per-Band BASE reversal (172 up, 176 back) | 91.3 | 4.89 | 0.01452 |
| Per-Band BASE drag (20 steps) | 99.4 | 2.47 | 0.01452 |
| Per-Band BASE 10 -> 999.5 (window to glide end) | 65.2 | 2.36 | 0.01452 |
| Waveguide FREQ 440 -> 330 / back | 50.3 / 29.0 | 1.81 / 3.60 | 0.00448 |
| Waveguide IMPED 2 -> 3.5 / back (FREQ 120) | 57.5 / 30.4 | 3.80 / 1.98 | 0.00651 |
| Waveguide preset 1 -> 2 / back (FREQ 120) | 58.5 / 25.1 | 3.72 / 1.94 | 0.00651 |
| Waveguide FREQ drag 120 -> 80 (5 steps) | 100.5 | 3.72 | 0.00651 |
| FDN SIZE 1.0 -> 2.2 / back | 66.6 / 25.3 | 2.22 / 6.12 | 0.01216 |
| FDN SIZE reversal / drag | 70.1 / 154.5 | 6.61 / 4.26 | 0.01216 |
| Diffusion SIZE 1.0 -> 1.8 / back | 34.5 / 20.6 | 2.58 / 5.09 | 0.01913 |
| Diffusion SIZE reversal / drag | 34.5 / 60.3 | 4.95 / 2.84 | 0.01913 |
| Plate SIZE 1.0 -> 1.8 / back | 53.0 / 55.9 | 2.05 / 9.55 (ruling 16) | 0.01247 |
| Plate SIZE reversal / drag | 53.0 / 84.9 | 6.39 / 4.35 | 0.01247 |
| Spring TENSION 0.5 -> 0.95 / back | 38.7 / 28.5 | 1.83 / 3.72 | 0.00594 |
| Spring TENSION reversal / drag | 41.4 / 46.4 | 4.68 / 3.55 | 0.00594 |
| FDN PREDELAY 12 -> 60.5 / back (DECAY 0.3 s) | 21.8 / 21.8 | 2.13 / 7.67 (ruling 16) | 0.00381 |
| FDN PREDELAY reversal / drag (DECAY 0.3 s) | 39.4 / 55.9 | 7.18 / 3.24 | 0.00381 |
| Guards (unchanged code): BBD / Euclidean / Pitch TIME up, down | 0.64, 0.96 / 0.94, 0.92 / 1.00, 0.96 | | |
