# LFO destinations: all track FX and mix -- design

Date: 2026-10-09
Status: implemented 2026-10-12 (plan: docs/plans/2026-10-09-lfo-all-targets-plan.md)
Source: user request 2026-10-09 ("LFO destinations for all engine parameters and FX"), split into two sub-projects:
- **A (this spec):** every track FX parameter and the mix (gain, pan, pan spread) as LFO targets, continuous, on today's architecture.
- **B (separate):** real-time voice rendering so synth engine parameters can sweep *within* a hit. Starts with a throwaway spike (one simple and one heavy engine streamed on the audio thread, CPU measured in a release build, Swift vs C++ recommendation). Not covered here.

Builds on: modulation slices A-E (`docs/plans/2026-05-09-modulation-lfo-slice-*-design.md`), the 2026-10-09 assign-mode discoverability fix and range band.

## Goal

Any knob in a track's FX chain, plus the track's gain, pan and pan spread, can be bound to any of the 4 LFOs, sounds continuous (no zipper noise, no clicks), shows the live halo and range band, and is reachable by clicking the knob in assign mode or from a grouped picker in the LFO window.

## Decisions (made in brainstorming)

| Question | Decision |
|---|---|
| Synth params within a hit | Out of scope here; sub-project B. |
| Delay-line length params under modulation | Tape-style: the read position glides (slew-limited), echoes bend in pitch. No crossfade. |
| Picking a destination | Click any ringed knob in assign mode (editor FX tab, editor LEVEL, mixer window), plus a grouped picker in the binding row. |
| Audio-side approach | Typed per-track offset table read once per block; one allocation-free modulation hook per effect. No UI-rate pushing, no dictionaries on the audio thread. |

## Target model

- `LFOParamKind` is renamed `ModTarget` (a `typealias LFOParamKind = ModTarget` may stay for one release to keep diffs small). It is a `String`-raw-value enum, `CaseIterable`, `Codable`, `Sendable`. The four existing cases keep their raw values (`filterFreq`, `filterRes`, `crushRate`, `crushBits`) so saved presets, `last-session.groovy` and existing bindings decode unchanged.
- Each case carries static metadata: `displayName`, `group` (Filter / Crush / Stutter / Delay / Reverb / Mix), `uiField` (the `TrackFXUIState` key path or mix field it offsets), `range` (the control range, the same table `TrackFXUIState.clampedToUIRanges()` uses -- one source of truth), `curve` (knob curve, so a normalised offset moves the value like the knob does), `behaviour` (`.continuous`, `.lineLength`, `.stepped`), and `activeDelayTypes` / `activeReverbTypes` where relevant.
- `LFOTarget(trackIndex:kind:)` keeps its shape; `kind` is now a `ModTarget`.
- Unknown raw values in a saved binding (a file from a newer build) decode to a skipped binding, not a failed preset: `LFOBinding` decoding drops bindings whose target fails to decode, and logs it.

### Classification

Offsets are in normalised knob space (0...1 of the control's travel, using `ParamCurve`), exactly as the existing four targets are. The effective value each block is `denormalise(clamp(normalise(base) + offset))`.

| Group | Targets (`ModTarget` raw values) | Behaviour |
|---|---|---|
| Filter | `filterFreq`, `filterRes` | continuous (existing) |
| Crush | `crushRate`, `crushBits` | stepped (existing) |
| Stutter | `stutterLen` | stepped |
| Delay, all types | `dlMix` | continuous |
| Delay, Euclidean / BBD / Per-Band / Pitch-Shift | `dlFeedback` (not Waveguide: no FDBK knob) | continuous |
| Delay, Euclidean / BBD / Pitch-Shift | `dlTime` | line length |
| Delay, Euclidean | `dlDecay`, `dlFilter` | continuous |
| Delay, BBD | `dlDrive`, `dlTone`, `dlLfoRate`, `dlLfoDepth` | continuous |
| Delay, Per-Band | `dlBase`, `dlSpread` (line length), `dlTilt`, `dlFilter` | as noted, rest continuous |
| Delay, Pitch-Shift | `dlShift` (stepped, semitones), `dlGrain` (continuous), `dlFilter` | as noted |
| Delay, Waveguide | `dlFreq` (line length), `dlLoss`, `dlImpedance`, `dlDrive` | as noted, rest continuous |
| Delay, synced | `dlDivEuclid`, `dlDivBBD`, `dlDivPitch` | stepped; the resulting time change glides like `dlTime` |
| Reverb, all types | `rvMix`, `rvDecay` | continuous |
| Reverb, Diffusion / FDN / Plate | `rvSize` (line length), `rvDamping`, `rvDiffusion`, `rvLowCut`; plus `rvHighCut` (Diffusion, FDN), `rvMod` (Diffusion, Plate), `rvPredelay` (FDN, line length) | as noted |
| Reverb, Granular | `rvDensity`, `rvGrain`, `rvPitch` (stepped), `rvSpread`, `rvSize` (continuous: a grain spawn range) | as noted |
| Reverb, Modal | `rvDamping`, `rvDrive`, `rvInharm`, `rvTone` | continuous |
| Reverb, Spring | `rvTension` (line length), `rvBounce`, `rvDamping`, `rvDrive`, `rvTone` | as noted, rest continuous |
| Mix | `gain`, `pan`, `panSpread` | continuous |

**Never targets (structural):** `filterType`, `delayType`, `reverbType`, `dlSteps`, `dlTaps` (Euclidean `rebuildTaps`), `dlBands`, `dlChip`, `dlPreset`, `rvModes`, the three `dlSync*` toggles, `crushOn` / `filterOn` / `stutterOn`. Changing them rebuilds or reallocates.

**Verification rule:** this table is the starting classification from the effects' `updateParams` keys. Each implementation slice confirms, per effect, that applying a target's offset does not allocate, lock or rebuild topology. A target that cannot be applied allocation-free moves to "never targets", and the spec's table is updated in the same slice. The allocation test (below) is the arbiter.

`timbreDrift` is not a target: it changes a pre-rendered sample variant (sub-project B territory).

## Rulings during planning

Made while writing the plan and recorded here; they override the text above where they differ.

1. **Ranges are per type, not the union.** `ModTarget.knob(delayType:reverbType:)` returns the range and curve of the knob that actually shows for that type. The union ranges in `clampedToUIRanges()` stay the decode clamp. The "one source of truth" becomes: the FX knob views read their range and curve from `ModTarget` (via `ModKnobView`), so the knob, halo and audio always agree.
2. **`dlFeedback` is not a Waveguide target.** Waveguide has no FDBK knob, and `dl_feedback` is unused there.
3. **Classification changes.** Line length (it changes delay-line lengths): `dlSpread` (Per-Band), `rvTension` (Spring). Continuous (neither moves a read position; Hann-windowed grains and grain-spawn ranges are click-free): `dlGrain` (Pitch-Shift), `rvSize` (Granular).
4. **Synced divisions land with `dlTime`**, not with Per-Band/Waveguide. The same code path computes the effective time either way.
5. **Picker-only targets.** `dlShift` is a menu, not a knob, so it is reachable from the picker only, with no halo. The mixer window's fader, pan dial and spread indicator get the green assign ring (rect) but no halo. The halo stays a `KnobView` feature, and the editor's LEVEL knob does get one.
6. **The LFO pass moves to the top of the callback**, before the step scan. This spec says the order is unchanged and wrongly assumed the LFO pass already ran first; it ran after voice render. Mix targets need the offsets before voice render.
7. **Slew limit.** A read position moves at most 0.5 samples per sample (`SlewedLength.maxStepPerSample = 0.5`), bounding the pitch bend to between -1 octave and +7 semitones. This is the concrete form of "+/-1 octave per 100 ms".
8. **Export stays unmodulated.** `AudioExporter.renderWithFX` never ran LFOs, so it is unchanged. Noted in TODO.md.

### Deviations found during implementation

- **Per-block ramps** were added wherever a per-block step of a feedback or coefficient value clicked under modulation: FDN `lineGains`, Diffusion `combGains`, Plate `tankFb`, Spring feedback and tone, Granular density and feedback, Modal drive (with a 32-sample chunked bank rebuild).
- **Wet/dry mix ramps per sample** on every delay and reverb through a shared `BlockRamp` helper (`DSP/BlockRamp.swift`).
- **Spring tension** slews per stage at `maxStepPerSample / 4`, because its 4 stages are in series.
- **Snap-to-new-base rule.** A base change snaps a slew only when the relevant offsets are zero (so an unmodulated knob change keeps its existing crossfade), plus a snap on fresh start or rebuild.
- **Line-length tests** use a structural slew probe (rate bound, then settle to integer targets). A level-independent curvature detector replaces the absolute jump test where a resonant tail defeats it.
- **Known audible effect.** SIZE / TENSION sweeps on FDN, Diffusion, Plate and Spring can surge the level by about +10-13 dB while modulated. It is resonance, not clicks.

## Audio path

- `FXModulation` becomes a view onto a pre-allocated `UnsafeMutableBufferPointer<Double>` of `ModTarget.allCases.count` offsets per track, allocated once by `SequencerEngine` alongside the existing scratch buffers and freed in `deinit`. Indexing is by a precomputed `ModTarget.index`. No dictionaries, no `[Double]` allocation in the callback.
- The callback's LFO pass (today `SequencerCallback.swift` ~267-303) zeroes the table, accumulates `output * depth` per binding into `offsets[target.index]` (unchanged logic, wider table), and publishes it to `ModulationMonitorState` (grown to the full table; still lock-free single-writer).
- **Filter / crush / stutter:** extend the existing base+offset application to `stutterLen`.
- **Delay / reverb:** `DelayEffect` and `ReverbEffect` gain
  ```swift
  /// Audio thread, once per block before `process`. `base` is the last
  /// value set via updateParams; offsets are normalised knob-space.
  /// Must not allocate, lock or rebuild.
  func applyModulation(_ mod: borrowing FXModulation)
  ```
  with a default no-op extension so effects can be migrated slice by slice. Each effect keeps its own `base*` fields (written by `updateParams`) and derives `effective*` fields per block. When all offsets an effect reads are zero it must produce bit-identical output to today.
- **Line-length behaviour:** the effective delay time (in samples) feeds a per-line slew limiter (`target -> current` with a maximum change per sample, default equivalent to +/-1 octave per 100 ms of pitch bend) and a fractional (linear or 3rd-order Lagrange, whichever the effect already uses) read. Effects that today recompute line lengths only on `updateParams` gain the fractional-read path. Reverb `rvSize` / `rvPredelay` use the same slew so a size sweep is a smooth pitch smear, not clicks.
- **Stepped behaviour:** round the effective value per block; for `dlDiv*`, the resulting time change goes through the same slew as `dlTime`.
- **Mix:** `gain`, `pan`, `panSpread` offsets are applied in pass 2 (voice render into the track accumulators) and the per-track gain stage, per block, with a one-block linear ramp to avoid zipper noise.
- Order in the callback is unchanged: LFO pass, then step scan, voice render, per-track FX (with `applyModulation` first), master bus.

## UI

- **Assign mode:** every knob for a bindable `ModTarget` gets `.assignableTarget(...)`: all FX section knobs in the editor's FX tab (Filter, Crush, Stutter, every delay and reverb type's knobs), the editor's LEVEL knob (`gain`), and the mixer window's per-track gain, pan and pan-spread controls. Not in MASTER view (existing rule).
- Assign-mode reveal rule from the 2026-10-09 fix extends: in assign mode the Filter / Crush / Stutter sections render dimmed even when off; delay and reverb show the *selected* type's knobs (they cannot render "Off" knobs -- see below).
- **Auto-enable on bind:** Filter / Crush / Stutter turn on when a target in them is bound (existing behaviour, extended to Stutter). Delay and reverb never auto-switch type; a binding to a parameter of a non-selected type is stored and becomes audible when that type is selected.
- **Grouped picker:** the binding row's parameter `Picker` becomes a `Menu` with submenus by `group`, and inside Delay / Reverb by type. Each item shows `displayName`; items for a type that is not currently selected on the binding's track are suffixed "(inactive)".
- **Halo and range band** on every bindable knob, via the existing `modulationLookup` plumbing generalised to `ModTarget`.
- **Texts:** `AssignmentBanner` -> "Assigning LFO n -- click a knob with a green ring to bind"; LFO window instruction -> "Click a knob with a green ring in the main window or the mixer".
- If the mixer window is closed, assign mode does not open it (the main window raise stays as is).

## Assign-mode focus (added 2026-10-12, after spec review)

While an LFO is in assign mode, the app shows what can and cannot be mapped:

- **Mappable controls** keep the green ring (see above).
- **Every other control in the main and mixer windows is dimmed and blocked.** It renders at 0.35 opacity and is disabled, so clicks, drags and keyboard focus do nothing. This covers:
  - synth engine parameters and the rhythm/algorithm panel;
  - the sequencer grid, the step and pitch editors, and the PITCH/RHYTHM tabs;
  - the rhythm, engine, roll and sound-preset row;
  - STEPS/TAPS, the SYNC toggles and the FX menus (filter TYPE, CHIP, BANDS, SHIFT, PRESET, MODES);
  - the MASTER button, and the mixer's FX badges, mute/solo and master strip.
- **Navigation stays live** so the user can reach targets and hear the result: track selection, SOUND/FX tabs, FX section pills, delay/reverb type chips, the editor close button, and the transport.
- **Delay or reverb switched off:** a green "Turn on to map" hint shows under its pill.
- **Already-bound targets:** a knob the assigning LFO already drives shows a green "LFO n" tag. Clicking it ends assign mode without adding a duplicate binding.

## Persistence

- No new fields: bindings already persist `target.kind` by raw value.
- `TrackFXUIState` clamping stays the source of truth for ranges; `ModTarget.range` reads from the same table (refactor `clampedToUIRanges()` to a static range table both use).

## Testing

- **Per effect (migrated in its slice):**
  - zero offsets -> output bit-identical to the pre-change effect for a fixed impulse + noise input (golden comparison captured before the change in the same test);
  - `applyModulation` does not allocate and stays stable: a 10 s stress run at maximum modulation on every target of the effect, in the style of the existing `TypedParamsStressTests` / `DelayStabilityTests`, asserts the output stays finite and bounded; reviewers check the hook's code for allocation (no array/dictionary creation, no `append`, no class instantiation).
  - line-length targets: a full-depth 4 Hz sine on time produces no sample-to-sample jump larger than a threshold derived from the input (no clicks), and output stays finite and bounded.
- **Routing:** every `ModTarget` case round-trips through `LFOBinding` Codable; the four legacy raw values decode; an unknown raw value drops only that binding.
- **Monitor:** halo lookup returns offsets and range for a new target (e.g. `dlFeedback`).
- **UI wiring:** `ModulationAssignStateTests` extended: binding a Stutter target enables stutter; binding a delay target never changes `delayType`.
- **Manual (`swift run`):** sweep delay time (pitch-bend echoes), reverb size, BBD drive, pan (auto-pan), gain (tremolo); click-to-bind from the mixer; picker reaches an inactive type's parameter.

## Slicing (for the plan)

1. Target model + routing + monitor + picker + mix targets (gain / pan / spread) + stutter. No delay/reverb changes yet; `applyModulation` default no-op.
2. Delays: Euclidean, BBD, Pitch-Shift (`dlTime` line-length path lands here).
3. Delays: Per-Band, Waveguide; synced divisions.
4. Reverbs: Diffusion, FDN, Plate (`rvSize` / `rvPredelay` slew lands here).
5. Reverbs: Granular, Modal, Spring.
6. Assign-mode rings on every knob (editor FX tab, LEVEL, mixer), texts, docs (`DELAY_EFFECTS.md`, `REVERB_EFFECTS.md` modulation tables, `UI_GUIDELINES.md`, README, TODO).

Each slice is audible and reviewable on its own; targets of not-yet-migrated effects are hidden from the picker until their slice lands.

## Out of scope

- Synth engine parameters (sub-project B).
- Master-bus FX as targets (excluded by the original modulation spec).
- Envelope followers (modulation slice F).
- Bipolar vs unipolar depth semantics (unchanged: depth 0...1, LFO output bipolar).
