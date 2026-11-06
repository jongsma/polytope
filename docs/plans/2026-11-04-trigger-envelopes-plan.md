# Trigger Envelopes (Modulation Slice G) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Four global trigger envelopes (ENV 1-4), each started by one track's hits, shaping any knob on any track: per sample (sub-blocks of at most 32 samples) on synth and track-filter targets, per block on the Swift FX targets.

**Architecture:** The envelopes run in C++ inside the voice pool's handle (`GDSPHandle`), fed by a new `GDSP_EVENT_ENV` event that rides the existing `StreamingVoices` queue and groove deferral. A new `gdsp_env_process` call, made once per block before the mix ramps and `gdsp_render`, fills one per-sample level buffer per envelope. The voice pool and the filter bank read those buffers in sub-blocks cut every 32 samples and at trigger offsets. Swift only queues triggers, publishes configs (seqlock, like track setups), adds block-rate offsets for the Swift FX targets, and draws the UI.

**Tech Stack:** Swift 6 / SwiftUI / Swift Testing, C++20 GroovyDSP (plain C API), xcodegen.

**Spec:** `docs/plans/2026-11-04-trigger-envelopes-design.md` (approved; includes the Builder-check rulings and the user's decisions). Executors read both.

## Global Constraints

- Four envelopes, four bindings each (`LFO.maxBindings`, `TriggerEnvelope.maxBindings = 4`).
- ATTACK 0-2000 ms; DECAY and RELEASE 1-4000 ms; SUSTAIN 0-100 % (stored 0...1); GATE 1-16 steps (integer); CURVE -1 (slow) ... +1 (fast).
- Defaults: TRIGGER None, A 0 ms, D 200 ms, S 0 %, R 100 ms, GATE 1, CURVE 0, no bindings.
- Unipolar 0...1 output; the binding amount's sign sets direction. Velocity always scales (linear, stored velocity = units / 127). No velocity control.
- A muted or solo-silenced trigger track still fires its envelopes.
- Nothing on the audio thread allocates or locks; real-time work in C++ (layer rule); `GDSP_NONBLOCKING` on every audio-thread C++ function including out-of-line definitions; `-ffp-contract=off` applies.
- LFO identity guards stay green unchanged: `ModulationGoldenTests`, `HandoffIdentityTests`, `CleanupRenderIdentityTests`, `FilterSteadyIdentityTests`, `OfflineRenderTests.loopPrimeUnchanged`, `LFOTests`. No golden is re-recorded in this item.
- Old `.groovy` files and sessions load with all four envelopes off. New Pattern / Init resets them.
- The routing window keeps its title "LFO Routing" and Cmd+Shift+L. No envelope controls outside it, except the static trigger tag on the row header.
- User-facing strings say "Polytope", "ENV 1"...; no emojis anywhere.
- Commit prefixes `feat:` / `test:` / `docs:`. Every task that adds a source file runs `xcodegen generate` and commits `GroovyBox.xcodeproj`.
- ABI version becomes 10 (`gdsp_abi_version`, and the two tests that pin it).

## Review Focus

1. **Engine switch on a target track while an envelope drives one of its Sound knobs** -- the envelope route carries the engine tag it was resolved for (ruling J); a voice of the old engine must render unmodulated, never take the slot on the new engine's table. Test in Task 3 (`envelopeRouteIgnoresOtherEngine`).
2. **Trigger track on Phase / Polyrhythm (two stems)** -- one envelope trigger per hit step, not two; a person expects the same sweep as a single-stem track. Test in Task 2 (`stemsTriggerOnce`).
3. **Loading an old file, or a file without envelopes, while envelopes are set** -- envelopes go to defaults (off), they are not kept from the previous pattern. Test in Task 1 (`oldFileResetsEnvelopes`).
4. **Full event queue: a whole kit in one choke group, all six tracks triggering envelopes, 4096-frame block at a fast tempo** -- every voice hit and every envelope trigger still fires. Test in Task 2 (`envelopeTriggersFitEventQueue`).
5. **TRIGGER set to None, or the trigger track muted, while the envelope is high** -- None stops new triggers but the running envelope finishes its release (no click); a muted track keeps firing. Tests in Task 2 (`triggerNoneFinishesRelease`, `mutedTrackStillTriggers`).

---

## Rulings

Each: decision -- why -- cost if wrong.

1. **Ruling: the envelope bank lives inside `GDSPHandle` (new `gdsp::EnvBank` in `Envelope.h/.cpp`), and its triggers are `GDSPEvent`s of a new type `GDSP_EVENT_ENV = 2` queued in `StreamingVoices`** -- the existing deferral queue already carries a hit to its exact grooved sample in a later block, so envelope triggers inherit exact timing for free; `gdsp_render` already ignores unknown event types. -- If wrong, a separate queue would be needed; the event type is append-only, so reverting is contained.
2. **Ruling: `gdsp_render`'s signature does not change; a new `gdsp_env_process(h, events, count, frames)` runs first in the block, on the same event list** -- mix ramps (LEVEL / PAN) are computed before `gdsp_render` and need the block's envelope value; splitting keeps every existing `gdsp_render` caller and test intact. `StreamingVoices.render` is split into `prepareBlock(frames:)` (deferral merge + `gdsp_env_process`) and `render(...)` (unchanged signature; it calls `prepareBlock` itself when the block was not prepared). -- If wrong, little: each ENV event carries its own step length (plan review 5).
3. **Ruling: Swift queues an ENV event only for tracks in a trigger mask** (bit t set when some envelope's TRIGGER is track t), a heap `GDSPAtomic` in `StreamingVoices` written at publish and read with `gdsp_atomic_load` in pass 1. -- With no envelope triggering, the event list is exactly what it is today (LFO identity, trigger-tap tests, queue capacity). -- If wrong, a one-block lag between mask and config after an edit; inaudible.
4. **Ruling: the ENV trigger is queued before the audibility check in pass 1, once per hit step (steps[s] is the OR of both stems), with velocity `velocities[s]`, whether or not the engine streams** -- the user decided muted triggers fire; stems both hitting must not double-trigger. -- If wrong, a muted non-streaming track would not move other sounds; cheap to change.
5. **Ruling: envelope law.** Times in samples `N = Int((ms * sampleRate / 1000).rounded())`, at the bank's own sample rate (the handle's). Peak `P = clamp(velocity, 0, 1)`. Attack: `level[o + k] = L0 + (P - L0) * shape(k / Na)` for k = 0...Na, `shape(t) = t + c * t * (1 - t)` (c = CURVE: +1 gives `1 - (1 - t)^2`, fast; -1 gives `t^2`, slow; monotonic for |c| <= 1), so `level[o + Na] == P` exactly; `Na == 0` gives `level[o] = P`. Decay: per sample `level = target + (level - target) * k`, `k = exp(log(0.001) / Nd)`, `target = S * P`, snapped to exactly `S * P` at sample `o + Na + Nd`. Sustain holds. Release starts at sample `o + G` (`G = gateSteps * stepSamples`, the step length carried in the hit's ENV event) from the current level, whatever the stage, same law toward 0, snapped to 0 at `o + G + Nr`, then idle. Retrigger: `L0` = the level of the previous sample, attack and GATE restart.
    **Ruling (plan review 1):** A, D, S, R, CURVE, velocity and the gate length are latched per trigger, as GATE is; a republished config applies from the next trigger. Each stage counts its samples down and snaps to its end value when the counter is <= 0, so an edit mid-decay can never leave the level decaying forever. -- Exponential decay is the drum-machine norm and the snap makes "decays to sustain" exactly testable. -- If wrong (user prefers linear), only `Envelope.cpp`'s stage math changes; the tests pin indices, not curvature, except the decay shape test.
6. **Ruling: per-sample paths are used only in blocks where an envelope routed to that track is non-zero somewhere in the block (`blockPeak > 0`)**; otherwise the voice and the filter take today's single-call path. -- An idle envelope costs nothing, and LFO-only renders stay bit-identical even with envelope bindings present. -- If wrong, a switch between paths when an envelope reaches 0 could leave a tiny filter ramp step (the two paths compute the same target through slightly different float paths); inaudible at level 0.
7. **Ruling: a sub-block is `[a, b)` with `b = min(a + 32, next cut > a, end)`; cuts are the block's envelope trigger offsets (all envelopes); the sub-block's value is the envelope level at `b - 1`** (its last sample). The voice's `Smoother` and the filter's own ramp then interpolate from the previous sub-block's value to it, so a knob lags the buffer by at most 32 samples and never steps. -- Matches the spec's "follow within 32 samples". -- If wrong (sound too soft on attack 0), take the value at `a` instead; one line.
8. **Ruling: trigger-time synth slots take `amount * level[e][offset]` at the hit's own offset, read after `gdsp_env_process` filled the whole block** -- so at ATTACK 0 a hit that also triggers the envelope sees the full peak, as the spec says ("evaluated before same-sample triggers" is read as: the envelope buffer is computed before voice triggers are handled). -- If wrong, a self-triggered excite-time knob would read the old level; one line in `handleTrigger`.
9. **Ruling: filter envelope modulation is computed in C++ by `gdsp_filter_process_env`, which takes the block's params (LFO applied), the four knob positions `norm[4]` (FREQ, RES, DRIVE, BASS: `ParamCurve.normalise(base) + LFO offset`, unclamped), and the handle; per sub-block it sets `value = knobValue(clamp(norm[t] + envOffset), law[t])` for targets with a live route and calls the existing per-call filter body.** The four knob laws are C++ constants (FREQ 20...20000 exponential, RES 0.5...20 linear, DRIVE 0...1, BASS 0...1) pinned to `ModTarget.knob` by a Swift test through `gdsp_debug_env_filter_knob`. -- The filter's per-call ramp already gives per-sample interpolation between sub-block targets. -- If the Swift knob ranges change, the pin test goes red.
10. **Ruling: the four filter targets are identified in C++ by their `ModTarget.index` (`filterFreq` 0, `filterRes` 1, `filterDrive` 47, `filterBass` 48), as `GDSP_MODTARGET_FILTER_*` constants pinned by a Swift test.** Routes are `{dest: SYNTH (engine slot) | FX (ModTarget index)}`; FX routes on these four indices are per-sample filter routes, every other FX route is block-rate. -- One route shape for all targets. -- If `ModTarget` indices moved (they are append-only), the pin test fails.
11. **Ruling: Swift FX targets (crush, stutter, delay, reverb, LEVEL, PAN, PAN SPREAD) take `amount * blockPeak` (the block's maximum level)** added into `ModOffsetTable` by `gdsp_env_add_offsets(..., GDSP_ENV_ADD_FX)` after pass 1 and before `computeMixRamps`. -- A short envelope inside one 512-frame block still registers; accents reach further. -- If wrong, the rise leads by up to one block (11.6 ms); switch to the block-end value in one place.
12. **Ruling: the halo reads a held peak.** C++ keeps per envelope a display level: the block peak, held for `sampleRate / 30` samples before it may fall. `ModulationMonitorState.publish(from: modTable)` moves to after `gdsp_env_process` and before the FX offsets are added (so the table it copies is LFO-only), then `gdsp_env_add_offsets(monitor storage, ..., ALL | HELD)` adds every route's `amount * heldPeak`. -- The 30 Hz poll never misses a hit. -- Display only; no audio effect.
13. **Ruling: TRIGGER None stops new triggers but the envelope finishes its current stages; its routes apply while it is non-zero.** -- No click on an edit. -- If wrong, a None envelope could hold a sustain forever: it cannot, because GATE always ends and releases.
14. **Ruling: Swift model `TriggerEnvelope` (`@Observable final class`, `Models/TriggerEnvelope.swift`) reuses `LFOBinding` / `LFOTarget` for bindings.** The audio thread never reads it (C++ reads the published `GDSPEnvConfig`), so it has no `TripleBuffer` and no warm-up list. Writes call `onChange` (set by `SequencerEngine` to `publishEnvelopes()`); `TriggerEnvelope.batch(_:_:)` defers to one publish. -- Same binding codable, same migration, same row UI. -- If a future change reads it from the callback, it would need `@ObservationIgnored` plumbing like `LFO`.
15. **Ruling: envelope configs reach C++ by seqlock (`gdsp_publish_envelopes`, all four at once, like `gdsp_publish_track`), pulled at the top of `gdsp_env_process`.** `StreamingVoices.lastEnvelopes` keeps what was published for tests and export (the "check what the app published" gotcha). -- One adoption point per block for voices and filter.
16. **Ruling: persistence key `envelopes: [EnvelopePersistedConfig]?` in `GroovyPreset`; `trigger` is the track index (`Int?`, nil = None), like `LFOTarget.trackIndex`. Unlike `lfos`, a nil `envelopes` loads the defaults (all off).** -- The spec: old files load all off; keeping a previous pattern's envelopes would be wrong. -- If wrong, a user loses envelopes on loading a pre-envelope file, which is the intent.
17. **Ruling: assign mode takes a `ModSource` (`.lfo(Int)` / `.env(Int)`) instead of an LFO index.** `ModulationAssignState.assigningLFO` and `begin(forLFOIndex:)` are replaced by `assigning: ModSource?` and `begin(_:)`; all call sites move. The routing window's selection moves into `ModulationAssignState.selected: ModSource` so the row-header tag can open it on an envelope. Option-drag on a knob driven by several sources edits the lowest LFO first, then the lowest ENV. -- One assign path for both kinds. -- Broad but mechanical rename; covered by the existing assign tests.
18. **Ruling: RING OUT priming for a track whose filter has an envelope route uses `gdsp_filter_arm_prime(bank, channel)`**: the channel primes itself, with no ramp, to the targets of the first sub-block it processes (envelopes included). Other channels keep `primeTrackFilters` as today. -- No block-0 envelope simulation is needed, and LFO-only RING OUT stays bit-identical. -- If wrong, block 0's first 32 samples differ between live and export only in the test helper that primes the live bank the same way.
19. **Ruling: the trigger tag is an overlay on the name pill's Button (not inside its label), at bottom-leading** (the FX-bypass balloon owns top-trailing), a capsule filled with the track colour with a dark stroke so it shows on a selected (filled) pill, `.black` text in `.mono(.caption2, weight: .bold)`, compact label "E1", "E13", "E1234" (the full list is in the tooltip) (**Ruling (plan review 2)**), so no column is added and the grid layout does not move. Clicking it opens the routing window on the lowest envelope it lists. Tooltip lines "ENV 1: Bass Filter freq, Snare Tune" (targets: track display name + `StreamedEngines.fullTitle(param)` for Sound, `ModTarget.qualifiedName` for FX; muted bindings get " (off)"; none: "ENV 1: no targets"). It shows whenever an envelope's TRIGGER is the track, bindings or not. -- Uncluttered, consistent with the memory rule "track-colour pill text is .black". -- If the user wants it beside the choke chip, it moves into the HStack and the beat-marker inset grows by its width.
20. **Ruling: the ADSR drawing renders through C++ (`gdsp_env_render_shape`, a setup function: one trigger at sample 0, velocity 1, at the current tempo's step length), so the display cannot drift from the sound** (the `LFOShape.output` principle). The drawing covers `max(GATE, A + D) + R` plus 10 %, x labelled in ms. -- One law. -- None.
21. **Ruling: knob laws in the panel.** ATTACK `0...2000` curve 3; DECAY and RELEASE `1...4000` `ParamCurve.exponential`; SUSTAIN `0...1` shown as %, linear; GATE `1...16` with 16 detents; CURVE `-1...1` linear, `resetValue 0`, display "SLOW"/"LIN"/"FAST" at the ends and centre, else a signed value. All `Color.accentColor` (no track colour). -- Fine control at the short end where drums live. -- Cosmetic.
22. **Ruling: the In-depth manual gets a new page `DepthModulationPage` ("Modulation") covering LFO and envelope timing; the user chapter `LFORoutingPage` gets an "Envelopes" section.** `CLAUDE.md`'s audio-pipeline paragraph gets one sentence on `gdsp_env_process` (architecture accuracy); no gotcha is added unless a real mistake happens. -- The spec leaves manual layout to the builder. -- Low.
23. **Ruling: bench pass criterion: a new case "Waveguide envelopes" (the "Waveguide all filters" setup plus four envelopes triggered by four tracks, each with a Tune route and a filter FREQ route on other tracks) keeps the existing `cpuMax` assertion, and its mean is at most 1.5x "Waveguide all filters" on the same run.** Numbers go in the Task 6 commit message. **Ruling (plan review 7):** the 1.5x check is a new `#expect` in the bench (it reads the "Waveguide all filters" mean from the same process run), and the recorded numbers are the best of 3 runs. -- The spec says "within budget" without a number. -- If 1.5x is too strict, the item records it as a deliberate ruling rather than loosening silently.


Plan review rulings (each also applied where it lands below):

- Ruling (plan review 1): A/D/S/R/CURVE, velocity and gate are latched per trigger; stages count down and snap at <= 0 -- an edit mid-decay can never leave a level decaying forever -- cost: an edit is heard from the next hit, not mid-hit. Test `editMidDecayStillReachesZero` (Task 2).
- Ruling (plan review 2): the trigger tag overlays the pill Button at bottom-leading, dark-stroked capsule, compact label "E13" -- top-trailing is the FX-bypass balloon's, and a filled pill hid the old capsule -- cost: cosmetic.
- Ruling (plan review 3): `deferredHitTriggersOnExactSample` runs at 180 BPM (S = 3675) with Shuffle (588-sample offset) and 4096-frame blocks, keeping the boundary assertion -- the old setup might not defer at all -- cost: none.
- Ruling (plan review 4): in the filter env path a target with a 0 total envelope offset passes its param through unchanged; the rest is computed in double -- no drift from the LFO-only value -- cost: none.
- Ruling (plan review 5): each ENV event carries its step length in the unused `GDSPEvent.gain`; `gdsp_env_process` and `prepareBlock` drop their `stepSamples` parameter -- a deferred hit after a tempo change keeps its own GATE -- cost: none.
- Ruling (plan review 6): `gdsp_env_add_offsets` skips SYNTH routes whose engine is not the track's current setup engine -- the halo matches what voices play -- cost: none. Test `monitorSkipsOtherEngineRoute` (Task 4).
- Ruling (plan review 7): the bench keeps its `cpuMax` assertion and adds `#expect(mean <= 1.5x "Waveguide all filters")`; the best of 3 runs is recorded -- noise -- cost: a slow machine may need the ruling revisited, never silently loosened.
- Ruling (plan review 8): the VoiceSlot trace records only the slot set by `gdsp_debug_trace_slot`, under `#ifndef NDEBUG` -- no release cost -- cost: trace tests are debug-only (as the suite is).

---

## File structure

C++ (`Sources/GroovyDSP/`):
- Create `Envelope.h` / `Envelope.cpp`: `gdsp::EnvState` (one envelope's stage machine), `gdsp::EnvBank` (configs with seqlock, four level buffers of `GDSP_MAX_FRAMES`, block peaks, held peaks, the block's cut list, the `routesVoice` / `routesFilter` / `offset` queries, `nextCut`), `gdsp::knobValue(norm, lo, hi, curve)` (with the exponential law), and the C entry points `gdsp_publish_envelopes`, `gdsp_env_process`, `gdsp_env_levels`, `gdsp_env_block_peak`, `gdsp_env_add_offsets`, `gdsp_env_routes_filter`, `gdsp_env_render_shape`, `gdsp_debug_env_filter_knob`.
- Modify `include/GroovyDSP.h` (new block "Trigger envelopes"), `VoicePool.h` (`gdsp::EnvBank env;` in `GDSPHandle`; debug trace fields in `VoiceSlot`), `VoicePool.cpp` (`gdsp_reset` resets the bank; `handleTrigger` / `renderVoice` sub-blocks), `Filter.h` / `Filter.cpp` (`gdsp_filter_process_env`, `gdsp_filter_arm_prime`, filter trace), `GroovyDSP.cpp` (ABI 10).

Swift:
- Create `Sources/GroovyBox/Models/TriggerEnvelope.swift` (model, `gdspConfig()`), `Models/ModSource.swift`, `Models/EnvelopeTriggerTag.swift` (tag model), `Views/Routing/EnvelopeDetailView.swift`, `Views/Routing/EnvelopeSidebarRow.swift`, `Views/Routing/EnvelopeShapeView.swift`, `Views/Routing/ModBindingList.swift` (rows extracted from `LFODetailView`), `Views/EnvelopeTriggerTagView.swift`, `Manual/Pages/DepthModulationPage.swift`.
- Modify `Sequencer/StreamingVoices.swift`, `Sequencer/SequencerCallback.swift`, `Sequencer/SequencerEngine.swift`, `Sequencer/FXState.swift` (`FXProcessor`), `Sequencer/FilterBank.swift`, `Sequencer/ModOffsetTable.swift`, `Models/ModulationMonitorState.swift`, `Models/ModulationAssignState.swift`, `Models/KnobDrag.swift`, `Models/GroovyPreset.swift`, `Models/SessionPersistence.swift`, `Export/ExportSnapshot.swift`, `Export/OfflineRender.swift`, `Views/Routing/*` (window, LFO detail, banner, assign modifier), `Views/FX/FXControls.swift`, `Views/TrackRow.swift`, `Views/SequencerGrid.swift`, `ContentView.swift`, `Views/EditorPanel.swift`, `Views/FX/FXPanel.swift`, `Manual/Pages/LFORoutingPage.swift`, `Manual/ManualBook.swift`, `Models/ReleaseNotes.swift`.

Tests (`Tests/GroovyBoxTests/` unless noted): `TriggerEnvelopeModelTests.swift`, `EnvelopeCoreTests.swift`, `EnvelopeTriggerTests.swift`, `EnvelopeModulationTests.swift`, `EnvelopeFXTargetTests.swift`, `ModSourceAssignTests.swift`, `EnvelopeTriggerTagTests.swift`, `EnvelopeExportTests.swift`; additions to `AudioThreadSafetyTests.swift`, `NewPatternTests.swift`, `ModulationAssignStateTests.swift`, `KnobDragTests.swift`, `GroovyDSPScaffoldTests.swift`, `GroovyDSPFoundationTests.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`.

Shared test fixture (Task 2 creates it in `EnvelopeTriggerTests.swift`, later tasks reuse): `EnvelopeRig` -- an `AudioThreadSafetyTests.EngineRig` built from a fixed hit list (never a bare `SequencerPattern()`, which is silent), with `renderBlocks(_ n: Int, frames: Int) -> [[Float]]` returning `gdsp_env_levels(engine.streaming.handle, e)` per envelope, concatenated across blocks, and an `audible` check on the output.

---

### Task 1: Model and persistence

**Files:**
- Create: `Sources/GroovyBox/Models/TriggerEnvelope.swift`
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift`, `Sources/GroovyBox/Models/SessionPersistence.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Test: `Tests/GroovyBoxTests/TriggerEnvelopeModelTests.swift`, `Tests/GroovyBoxTests/NewPatternTests.swift`

**Interfaces:**
- Produces:
  - `@Observable final class TriggerEnvelope: @unchecked Sendable` with observed `trigger: Int?` (track index, nil = None), `attackMs: Double`, `decayMs: Double`, `sustain: Double` (0...1), `releaseMs: Double`, `gateSteps: Int`, `curve: Double`, `bindings: [LFOBinding]`; each `didSet` clamps to the Global Constraints ranges and calls `publish()`. `static let maxBindings = 4`, `static let attackRange = 0.0...2000`, `decayRange = 1.0...4000`, `releaseRange = 1.0...4000`, `gateRange = 1...16`, `curveRange = -1.0...1`. `@ObservationIgnored var onChange: (() -> Void)?`. `func publish()`, `static func batch(_ envs: [TriggerEnvelope], _ body: () -> Void)` (calls `onChange` of the first dirty envelope once after `body`). `var persisted: EnvelopePersistedConfig`, `func apply(_ c: EnvelopePersistedConfig)`.
  - `struct EnvelopePersistedConfig: Codable, Sendable, Equatable` with `trigger: Int?`, `attackMs`, `decayMs`, `sustain`, `releaseMs: Double`, `gateSteps: Int`, `curve: Double`, `bindings: [LFOBinding]`; tolerant decode (missing field -> default, bindings lossy as in `LFOPersistedConfig`; move `LossyBinding` to file scope `fileprivate` so both use it); `static func defaults(count: Int = 4) -> [EnvelopePersistedConfig]`.
  - `GroovyPreset.envelopes: [EnvelopePersistedConfig]?`; `GroovyPreset.from(patternView:lfos:envelopes:masterBus:)` (new parameter); `blank` carries `EnvelopePersistedConfig.defaults()`.
  - `SequencerEngine.envelopes: [TriggerEnvelope]` (`@ObservationIgnored let`, four), `persistedEnvelopeConfigs() -> [EnvelopePersistedConfig]`, `publishEnvelopes()` (Task 1: a no-op body; Task 2 fills it), `resolveSynthSlots()` also walks `envelopes`.
  - `SessionPersistence.applyEnvelopes(from:to:)`: nil -> defaults; bindings through `ParamMigration.migrateBindings`; inside `TriggerEnvelope.batch(engine.envelopes)`, then `resolveSynthSlots()`. Called by `applyLoaded` after `applyLFOs`.

- [ ] **Step 1: Write the failing tests** in `TriggerEnvelopeModelTests.swift`:
  - `defaultsMatchSpec`: `TriggerEnvelope()` has trigger nil, attack 0, decay 200, sustain 0, release 100, gate 1, curve 0, no bindings.
  - `fieldsClamp`: attack 5000 -> 2000; decay 0 -> 1; sustain 1.5 -> 1; gate 0 -> 1, 40 -> 16; curve -3 -> -1.
  - `roundTrip`: an engine with ENV 2 = trigger kick (index of "Kick"), A 12, D 340, S 0.4, R 80, gate 3, curve 0.5, two bindings (a `.filterFreq` on bass, a `.synth` binding on the bass engine's Tune key, found with `StreamedEngines.targetKeys(for:)`) encodes via `GroovyPreset.from(patternView:engine:)` and loads via `SessionPersistence.applyLoaded` into a second engine with `persistedEnvelopeConfigs()` equal (binding ids included).
  - `oldFileResetsEnvelopes` (Review Focus 3): set ENV 1 trigger on an engine, then load a preset JSON with no `envelopes` key: all four equal `EnvelopePersistedConfig.defaults()`.
  - `unknownBindingDropped`: an `envelopes` entry whose binding has `kind: "nonsense"` loads with that binding dropped and the rest intact.
  - `synthBindingResolves`: after load, the `.synth` binding's `target.synthSlot >= 0` and `synthEngine` equals the bass engine's id.
  - `envelopeEditMarksUnsaved`: after `markSaved`-equivalent baseline, `engine.envelopes[0].decayMs = 300` makes `hasUnsavedChanges` true.
  - `batchPublishesOnce`: four envelopes with a counting `onChange`; a `batch` that writes 6 fields across 3 envelopes calls it exactly once.
  In `NewPatternTests.swift`: `blankCarriesFourDefaultEnvelopes` and `newPatternResetsEnvelopes` (set ENV 3 trigger + binding, `newPattern(preferences:)`, all defaults).

- [ ] **Step 2: Run them to verify they fail**
  Run: `swift test --filter "TriggerEnvelopeModelTests|NewPatternTests"`
  Expected: build failure, `TriggerEnvelope` not found.

- [ ] **Step 3: Implement `TriggerEnvelope`, `EnvelopePersistedConfig`, the preset field, `applyEnvelopes`, engine wiring.** `SequencerEngine.init` sets each envelope's `onChange = { [weak self] in self?.publishEnvelopes() }`. `newPattern` needs nothing extra beyond `applyLoaded` (the blank carries defaults).

- [ ] **Step 4: Run tests**
  Run: `swift test --filter "TriggerEnvelopeModelTests|NewPatternTests|BindingMigrationRestoreTests"`
  Expected: PASS.

- [ ] **Step 5: Regenerate and commit**
  ```bash
  xcodegen generate
  git add Sources/GroovyBox/Models/TriggerEnvelope.swift Sources/GroovyBox/Models/GroovyPreset.swift Sources/GroovyBox/Models/SessionPersistence.swift Sources/GroovyBox/Sequencer/SequencerEngine.swift Tests/GroovyBoxTests/TriggerEnvelopeModelTests.swift Tests/GroovyBoxTests/NewPatternTests.swift GroovyBox.xcodeproj
  git commit -m "feat: trigger envelope model, presets and New Pattern reset"
  ```

---

### Task 2: C++ envelope core, ABI and trigger events

**Files:**
- Create: `Sources/GroovyDSP/Envelope.h`, `Sources/GroovyDSP/Envelope.cpp`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyDSP/VoicePool.h`, `Sources/GroovyDSP/VoicePool.cpp` (`gdsp_reset` resets the bank), `Sources/GroovyDSP/GroovyDSP.cpp` (ABI 10), `Sources/GroovyBox/Sequencer/StreamingVoices.swift`, `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, `Sources/GroovyBox/Models/TriggerEnvelope.swift`
- Test: `Tests/GroovyBoxTests/EnvelopeCoreTests.swift`, `Tests/GroovyBoxTests/EnvelopeTriggerTests.swift`, `GroovyDSPScaffoldTests.swift`, `GroovyDSPFoundationTests.swift`

**Interfaces:**
- Consumes: `TriggerEnvelope`, `SequencerEngine.envelopes`, `publishEnvelopes()` (Task 1).
- Produces (C header, new block "Trigger envelopes"):
  ```c
  enum { GDSP_ENVELOPES = 4, GDSP_ENV_ROUTES = 4, GDSP_ENV_SUBBLOCK = 32 };
  enum { GDSP_EVENT_ENV = 2 };   /* track = the hit's track; offset; velocity 0...1; gain = stepSamples at the hit (GATE) */
  enum { GDSP_ENV_DEST_SYNTH = 0, GDSP_ENV_DEST_FX = 1 };
  enum { GDSP_MODTARGET_FILTER_FREQ = 0, GDSP_MODTARGET_FILTER_RES = 1,
         GDSP_MODTARGET_FILTER_DRIVE = 47, GDSP_MODTARGET_FILTER_BASS = 48 };
  enum { GDSP_ENV_ADD_SYNTH = 1, GDSP_ENV_ADD_FILTER = 2, GDSP_ENV_ADD_FX = 4, GDSP_ENV_ADD_HELD = 8 };
  typedef struct { int32_t dest, track, slot, engine; float amount; } GDSPEnvRoute;
  typedef struct { int32_t trigger; float attackMs, decayMs, sustain, releaseMs;
                   int32_t gateSteps; float curve; int32_t routeCount;
                   GDSPEnvRoute routes[GDSP_ENV_ROUTES]; } GDSPEnvConfig;
  void gdsp_publish_envelopes(GDSPHandle *h, const GDSPEnvConfig *configs); /* GDSP_ENVELOPES entries; main thread, seqlock */
  void gdsp_env_process(GDSPHandle *h, const GDSPEvent *events, int32_t eventCount,
                        int32_t frames) GDSP_NONBLOCKING;
  const float *gdsp_env_levels(const GDSPHandle *h, int32_t env) GDSP_NONBLOCKING;
  float gdsp_env_block_peak(const GDSPHandle *h, int32_t env) GDSP_NONBLOCKING;
  void gdsp_env_add_offsets(const GDSPHandle *h, double *rows, int32_t stride, int32_t synthBase,
                            int32_t trackCount, int32_t mask) GDSP_NONBLOCKING;
  int32_t gdsp_env_routes_filter(const GDSPHandle *h, int32_t track) GDSP_NONBLOCKING;
  int32_t gdsp_env_render_shape(const GDSPEnvConfig *config, int32_t stepSamples, int32_t sampleRate,
                                float *out, int32_t frames); /* setup only; 1 on success */
  ```
  `gdsp_env_add_offsets` adds `amount * blockPeak` (or `heldPeak` with `GDSP_ENV_ADD_HELD`) of each selected route into `rows[track * stride + slot]` for FX routes and `rows[track * stride + synthBase + slot]` for SYNTH routes; `GDSP_ENV_ADD_FILTER` selects FX routes on the four filter indices, `GDSP_ENV_ADD_FX` the other FX routes.
  `gdsp::EnvBank` (C++, used by Task 3): `bool routesVoice(int track, int engine) const`, `bool routesFilter(int track) const` (both only when a routed envelope has `blockPeak > 0`, Ruling 6), `double synthOffset(int track, int engine, int slot, int sample) const`, `double filterOffset(int track, int target /*0..3*/, int sample) const`, `int nextCut(int a, int end) const` (Ruling 7), `const float *level(int e) const`.
- Produces (Swift): `StreamingVoices.publishEnvelopes(_ configs: [GDSPEnvConfig])` (lock, store `lastEnvelopes`, store the trigger mask, call `gdsp_publish_envelopes`), `var lastEnvelopes: [GDSPEnvConfig]`, `var envelopeTriggerMask: Int32` (audio thread: `gdsp_atomic_load`), `addEnvTrigger(track: Int, offset: Int, velocity: Float, stepSamples: Int)` (stepSamples stored in `GDSPEvent.gain`; not recorded by the trigger tap), `prepareBlock(frames: Int)`, `routesFilter(track: Int) -> Bool`. `TriggerEnvelope.gdspConfig() -> GDSPEnvConfig` (enabled bindings with amount != 0; `.synth` with `synthSlot >= 0` -> SYNTH with `synthEngine`; every other kind -> FX with `kind.index`; trigger nil -> -1). `SequencerEngine.publishEnvelopes()` publishes all four through `streaming`.

- [ ] **Step 1: Write the failing C-level tests** in `EnvelopeCoreTests.swift`, driving a `StreamingVoices(sampleRate: 44100)` handle directly with `gdsp_publish_envelopes` + `gdsp_env_process` and hand-built `GDSPEvent`s (type ENV, track 0, `gain` = stepSamples 5512), 512-frame blocks, reading `gdsp_env_levels`:
  - `attackPeakAtAttackEnd`: A 10 ms (Na = 441), trigger at offset 100, velocity 1: `level[100] == 0`, `level[100 + 441] == 1` exactly, strictly increasing in between, across the block edge (concatenate blocks).
  - `attackZeroJumpsOnTriggerSample`: A 0, trigger at 37: `level[36] == 0`, `level[37] == 1`.
  - `decayReachesSustainExactly`: A 0, D 20 ms (882), S 0.25, gate 16: `level[o + 882] == 0.25`, values between are > 0.25 and decreasing, sustain holds until `o + G - 1`.
  - `releaseStartsAtGate`: gate 2, stepSamples 5512: release begins at `o + 11024` (`level[o + 11024] < level[o + 11023]`), reaches exactly 0 at `o + 11024 + Nr`, and the envelope is idle after (all zero).
  - `gateShorterThanDecayReleasesFromCurrentLevel`: gate 1, D 4000: at `o + 5512` the level is above sustain and release starts from it (no jump: `abs(level[o+5512] - level[o+5511]) < 0.01`).
  - `velocityScalesPeak`: velocity 64/127: peak `== Float(64) / 127` within 1e-6, sustain scales likewise.
  - `retriggerStartsFromCurrentLevel`: A 5 ms, first hit velocity 1, second hit at a sample where the level is about 0.6, velocity 0.3: `abs(level[o2] - level[o2 - 1]) <= 1e-3` and the level then moves to 0.3 at `o2 + Na` (downward attack, no step).
  - `curveMonotonic`: A 20 ms, curves -1, -0.5, 0, 0.5, 1: at every attack sample `k`, level(c1) <= level(c2) for c1 < c2, each curve monotonic non-decreasing, c = 0 linear within 1e-6, c = 1 equals `1 - (1-t)^2`, c = -1 equals `t^2` within 1e-6.
  - `editMidDecayStillReachesZero` (plan review 1): D 500 ms, gate 1; republish D 4000 ms, S 0.5 and R 2000 ms mid-decay: the running envelope still follows its latched values and is exactly 0 and idle at `o + G + Nr` of the latched R; the next trigger uses the new values.
  - `outOfOrderOffsetClampsToCursor`: an event with an offset before the previous one is applied at the cursor (no crash, envelope triggers).
  - `triggerNoneFinishesRelease` (Review Focus 5): trigger, then republish with trigger -1 mid-sustain: the envelope still releases at `o + G` to 0, a new ENV event for that track is ignored.
  - `renderShapeMatchesProcess`: `gdsp_env_render_shape` output equals `gdsp_env_process` levels for one trigger at offset 0, velocity 1.
  - `heldPeakHoldsForAThirtiethOfASecond`: after a short hit, `gdsp_env_add_offsets(..., GDSP_ENV_ADD_HELD | ...)` keeps adding the block peak for `44100 / 30` samples of silent blocks, then falls.
  - `resetIdlesEveryEnvelope`: `gdsp_reset` after a trigger: all levels 0 on the next block.
  - Update `GroovyDSPScaffoldTests` / `GroovyDSPFoundationTests`: `gdsp_abi_version() == 10`; and `filterTargetIndicesMatchModTarget`: `GDSP_MODTARGET_FILTER_FREQ == ModTarget.filterFreq.index` and the other three.

- [ ] **Step 2: Run them to verify they fail**
  Run: `swift test --filter EnvelopeCoreTests`
  Expected: build failure, `gdsp_env_process` not found.

- [ ] **Step 3: Implement `Envelope.h/.cpp`** per Ruling 5, the C entry points, the `GDSPHandle` member, `gdsp_reset`, ABI 10. Seqlock read at the top of `gdsp_env_process` (never loops, as `pullSetup`). Per envelope: walk the block's ENV events whose track equals its trigger, in queue order; render the stage machine sample by sample up to each offset; an idle envelope writes zeros (fast path). Record each fired offset in the bank's cut list (sorted, unique, at most `GDSP_MAX_EVENTS`), the block peak and the held peak (Ruling 12). Each trigger takes its gate length from its event's `gain` (stepSamples). Every audio-thread function `GDSP_NONBLOCKING`, definitions included.

- [ ] **Step 4: Run** `swift test --filter "EnvelopeCoreTests|GroovyDSPScaffoldTests|GroovyDSPFoundationTests"` -- Expected: PASS.

- [ ] **Step 5: Write the failing pipeline tests** in `EnvelopeTriggerTests.swift` (create `EnvelopeRig`; every pattern has a fixed hit list and the test asserts the render is audible):
  - `appPublishesEnvelopes`: setting ENV 1 trigger = snare and a `.filterFreq` binding on bass makes `engine.streaming.lastEnvelopes[0]` have `trigger == snareIndex`, one FX route with `slot == ModTarget.filterFreq.index`, and the mask bit for the snare.
  - `triggerOnExactGroovedSample`: groove "Shuffle", 120 BPM (S = 5512), snare on step 1 only, ENV 1 trigger snare, A 0: render 256-frame blocks; the first non-zero level index equals `S + grooveOffsetSamples[1]` (taken from the published pattern).
  - `deferredHitTriggersOnExactSample` (plan review 3): 180 BPM (S = 3675), groove "Shuffle" (step-1 offset `0.16 * 3675` = 588 samples, over 421), 4096-frame blocks, so the step-1 boundary (3675) falls in block 0 and the hit (`3675 + offset`) in block 1, a real deferral; assert that boundary math in the test, and the jump is at `S + grooveOffsetSamples[1]`.
  - `mutedTrackStillTriggers` and `soloSilencedTrackStillTriggers` (Review Focus 5): snare muted (then: another track soloed): the envelope fires at the same sample, and the snare's own output is silent.
  - `stemsTriggerOnce` (Review Focus 2): snare on Polyrhythm with both stems on step 0: exactly one ENV event in the block (count via a debug hook: `StreamingVoices.debugEnvEventCount` in `#if DEBUG`, reset per block), and the level reaches `velocity` once.
  - `noEnvelopesNoEvents`: with every TRIGGER None, the debug ENV event count stays 0 over 16 steps of a full kit.
  - `envelopeTriggersFitEventQueue` (Review Focus 4): the whole-kit-one-choke-group pattern from `AudioThreadSafetyTests.wholeKitGroupFitsEventQueue` with the four envelopes on four different trigger tracks, 300 BPM, 4096-frame blocks: every voice hit sounds (as the existing test checks) and each envelope's level jumps on each of its track's hits.
  - `gateUsesStepLengthAtTrigger`: gate 4, BPM changed (new pattern published) between trigger and release: release starts at `o + 4 * S_old`.

- [ ] **Step 6: Run to verify they fail**, then **implement the Swift side**: `StreamingVoices` additions (Rulings 2, 3, 15); `TriggerEnvelope.gdspConfig()`; `SequencerEngine.publishEnvelopes()`; in `sequencerRenderChunk` pass 1, compute the track step and hit first, then `if mask & (1 << trackIdx) != 0 { streaming.addEnvTrigger(...) }`, then the audibility check and the existing voice path (Ruling 4); pass `position.stepSamples` to `addEnvTrigger`; after pass 1 call `streaming?.prepareBlock(frames: frameCount)`. Keep `modMonitor.publish` where it is in this task (Task 4 moves it).

- [ ] **Step 7: Run**
  Run: `swift test --filter "EnvelopeTriggerTests|EnvelopeCoreTests|AudioThreadSafetyTests|PipelineTests|ModulationGoldenTests|HandoffIdentityTests|CleanupRenderIdentityTests"`
  Expected: PASS (identity guards unchanged).

- [ ] **Step 8: Regenerate and commit**
  ```bash
  xcodegen generate
  git add Sources/GroovyDSP Sources/GroovyBox/Sequencer Sources/GroovyBox/Models/TriggerEnvelope.swift Tests/GroovyBoxTests/EnvelopeCoreTests.swift Tests/GroovyBoxTests/EnvelopeTriggerTests.swift Tests/GroovyBoxTests/GroovyDSPScaffoldTests.swift Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift GroovyBox.xcodeproj
  git commit -m "feat: C++ trigger envelopes fired by track hits (ABI 10)"
  ```

---

### Task 3: Voices and filter follow the envelope in sub-blocks

**Files:**
- Modify: `Sources/GroovyDSP/VoicePool.h`, `Sources/GroovyDSP/VoicePool.cpp`, `Sources/GroovyDSP/Filter.h`, `Sources/GroovyDSP/Filter.cpp`, `Sources/GroovyDSP/Envelope.h/.cpp` (knob law table), `Sources/GroovyDSP/include/GroovyDSP.h`, `Sources/GroovyBox/Sequencer/FilterBank.swift`, `Sources/GroovyBox/Sequencer/FXState.swift`, `Sources/GroovyBox/Sequencer/SequencerCallback.swift`
- Test: `Tests/GroovyBoxTests/EnvelopeModulationTests.swift`, `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`

**Interfaces:**
- Consumes: `gdsp::EnvBank` queries, `GDSP_MODTARGET_FILTER_*` (Task 2).
- Produces:
  ```c
  void gdsp_filter_process_env(GDSPFilterBank *b, int32_t channel, float *left, float *right, int32_t frames,
                               const GDSPFilterParams *params, const float *norm /* 4: FREQ RES DRIVE BASS */,
                               const GDSPHandle *h, int32_t track) GDSP_NONBLOCKING;
  void gdsp_filter_arm_prime(GDSPFilterBank *b, int32_t channel); /* setup: prime to the first targets processed */
  /* Test-only */
  void gdsp_debug_env_filter_knob(int32_t target, float *lo, float *hi, float *curve);
  void gdsp_debug_trace_slot(GDSPHandle *h, int32_t slot);
  int32_t gdsp_debug_voice_trace(const GDSPHandle *h, int32_t voiceSlot, int32_t *starts, float *values, int32_t max);
  float gdsp_debug_voice_trigger_value(const GDSPHandle *h, int32_t voiceSlot, int32_t slot);
  int32_t gdsp_debug_filter_trace(const GDSPFilterBank *b, int32_t channel, int32_t *starts, float *cutoffHz, int32_t max);
  ```
  Swift: `FilterBank.processEnv(channel:left:right:count:params:norm:streaming:track:)`, `FilterBank.armPrime(channel:)`, `FXProcessor.filterNorms(state:modulation:) -> (Float, Float, Float, Float)`, and `FXProcessor.process(... envelopes: StreamingVoices? = nil, track: Int = -1)` choosing `processEnv` when `envelopes.routesFilter(track:)`.

- [ ] **Step 1: Write the failing tests** in `EnvelopeModulationTests.swift` (kick on Waveguide, bass on a tonal engine, fixed hit lists, audible output asserted):
  - `filterKnobLawsMatchModTarget`: for targets 0...3 `gdsp_debug_env_filter_knob` equals `ModTarget.filterFreq/Res/Drive/Bass.knob()` range and curve (`ParamCurve.exponential` = 0).
  - `voiceTuneFollowsWithin32Samples`: ENV 1 trigger kick, A 0, D 50 ms, binding `.synth` on the bass's Tune key, amount 0.5; bass and kick on step 0; trace the Tune slot; for each traced sub-block `[a, b)`: `b - a <= 32`, and its value equals the Tune knob moved by `0.5 * level[b - 1]` (computed in the test with `ParamCurve` from the base value and the envelope buffer of the same block) within 1e-4; one sub-block starts exactly at the trigger offset.
  - `triggerTimeSlotTakesPeakAtAttackZero`: a trigger-time slot (one with `atTrigger`, e.g. Waveguide's excite time; look it up through the engine table in the test) bound with amount 0.3, ENV triggered by the same track, A 0: `gdsp_debug_voice_trigger_value` equals the knob moved by `0.3 * 1.0`; with A 100 ms it equals the base value (level 0 at the trigger sample).
  - `filterFreqFollowsWithin32Samples`: bass filter on, FREQ 400, ENV 1 trigger kick, binding `.filterFreq` amount 0.5, A 0: `gdsp_debug_filter_trace` sub-blocks are at most 32 long, one starts at the trigger offset, each cutoff equals `ParamCurve.denormalise(normalise(400) + 0.5 * level[b - 1])` within 0.1 %.
  - `negativeAmountMovesDown`: amount -0.5: the traced cutoff stays at or below 400.
  - `idleEnvelopeTakesPlainPath`: bindings present, no hits on the trigger track: the voice trace and filter trace record a single call per block (one entry starting at 0 or the voice start), and the output equals a render with no envelope bindings bit for bit.
  - `envelopeRouteIgnoresOtherEngine` (Review Focus 1): a route resolved for the bass's engine; switch the bass engine while a hit rings: the ringing old-engine voice's trace shows unmodulated values; new-engine voices are modulated after `resolveSynthSlots` republishes.
  - `lfoAndEnvelopeSum`: an LFO at a fixed offset and an envelope on the same Tune slot: the live value equals the knob moved by the sum of both offsets (clamped).
  In `AudioThreadSafetyTests.swift`: `envelopesBoundAndTriggeringNoAlloc` -- four envelopes on four trigger tracks, each with four bindings (Tune, `.filterFreq`, `.gain`, `.dlMix` spread over tracks), filters on, hits every step, 64 blocks of 256 frames with config edits between blocks (UI side): `gdsp_malloc_counter_end() == 0` every block, output finite.

- [ ] **Step 2: Run to verify they fail** -- `swift test --filter EnvelopeModulationTests` -- Expected: build failure.

- [ ] **Step 3: Implement.**
  - `handleTrigger`: trigger-time target slots add `env.synthOffset(e.track, cur.engine, s, offset)` to the row offset (row may be null while the envelope still applies).
  - `renderVoice`: when `env.routesVoice(v.track, v.engine)` is false, today's code unchanged. Otherwise loop sub-blocks per Ruling 7 over `[start, start + n)`: per sub-block build `live[]` from `row[s] + env.synthOffset(v.track, v.engine, s, b - 1)` (target slots only), apply Tune conversion and set `fractionalLength` when the Tune or Detune offset (LFO or envelope) is non-zero, call `voiceRender` on `tmp + a` for `b - a` frames, keep the maximum returned peak for the silence check. End fade, choke fade and mixing stay after the loop, unchanged.
  - Debug trace in `VoiceSlot` (**Ruling (plan review 8):** under `#ifndef NDEBUG` only, and only for the one slot set by `gdsp_debug_trace_slot`, -1 = off): up to 256 `(start, value)` pairs and that slot's trigger value, cleared at the start of each voice's render. The `gdsp_debug_*` trace functions return 0 / NaN in release builds.
  - `Filter.cpp`: move the body of `gdsp_filter_process` into an internal `processBlock` (unchanged code); `gdsp_filter_process` calls it. `gdsp_filter_process_env` loops sub-blocks: copies `*params`, overrides the routed targets with `knobValue(clamp(norm[t] + env.filterOffset(track, t, b - 1)), law[t])` (FREQ into `cutoffHz`, RES `res`, DRIVE `drive`, BASS `bass`), computed in double and cast to float once; **Ruling (plan review 4):** a target whose envelope offset is exactly 0 keeps `params`' value unchanged (bit for bit), records the trace, calls `processBlock`. A channel armed by `gdsp_filter_arm_prime` calls `gdsp_filter_prime` with its first targets (in either entry point) before processing, then disarms.
  - Swift: `FXProcessor.filterNorms` = `ParamCurve.normalise(base, range, curve) + m[target]` per target (unclamped); `FXProcessor.process` gains `envelopes:track:`; the callback passes `streaming` and `t` for track channels (the master passes nil).

- [ ] **Step 4: Run**
  Run: `swift test --filter "EnvelopeModulationTests|AudioThreadSafetyTests|FilterSteadyIdentityTests|FilterParamsTests|ModulationGoldenTests|HandoffIdentityTests|CleanupRenderIdentityTests|StreamTests"`
  Expected: PASS.

- [ ] **Step 5: Commit**
  ```bash
  git add Sources/GroovyDSP Sources/GroovyBox/Sequencer Tests/GroovyBoxTests/EnvelopeModulationTests.swift Tests/GroovyBoxTests/AudioThreadSafetyTests.swift
  git commit -m "feat: voices and track filters follow envelopes per 32-sample sub-block"
  ```

---

### Task 4: Swift FX targets at block rate, and the halo

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `Sources/GroovyBox/Sequencer/ModOffsetTable.swift`, `Sources/GroovyBox/Models/ModulationMonitorState.swift`, `Sources/GroovyBox/Sequencer/StreamingVoices.swift`, `Sources/GroovyBox/Views/FX/FXControls.swift`
- Test: `Tests/GroovyBoxTests/EnvelopeFXTargetTests.swift`

**Interfaces:**
- Consumes: `gdsp_env_add_offsets`, mask constants (Task 2).
- Produces: `ModOffsetTable.addEnvelopeFX(from streaming: StreamingVoices)` (calls `gdsp_env_add_offsets(handle, storage, stride, ModTarget.count, trackCount, GDSP_ENV_ADD_FX)`); `ModulationMonitorState.addEnvelopes(from streaming: StreamingVoices)` (mask `SYNTH | FILTER | FX | HELD`; **Ruling (plan review 6):** `gdsp_env_add_offsets` skips a SYNTH route whose engine differs from the track's current setup engine, as the voices do); `ModulationLookup.reach(lfos: [LFO], envelopes: [TriggerEnvelope], matching:)` (envelopes count only with `trigger != nil` and an enabled binding; unipolar: amount >= 0 adds to `up`, else `-amount` to `down`; `bound` for any match); `SequencerEngine.modulationLookup(...)` closures pass `envelopes`.

- [ ] **Step 1: Write the failing tests** in `EnvelopeFXTargetTests.swift`:
  - `gainTakesBlockPeak`: ENV 1 trigger kick, A 0, D 30 ms, binding `.gain` on hat amount -0.5; after the block containing the kick hit, the hat's mix ramp `gain1` equals `ModTarget.gain.modulated(hatGain, by: -0.5 * blockPeak)` where `blockPeak == gdsp_env_block_peak(handle, 0)`.
  - `delayMixTakesBlockPeak`: binding `.dlMix` on a track with delay type 1: `modTable.offset(track:, target: .dlMix)` after the callback equals `amount * blockPeak` plus the LFO part (an LFO bound too, to show they sum).
  - `filterRoutesNotInTable`: a `.filterFreq` envelope route leaves `modTable.offset(... .filterFreq)` at the LFO-only value (it is per sample in C++).
  - `monitorHoldsPeak`: after one short hit, `modMonitor.read(trackIndex:, synthSlot:)` for a Tune route reads `amount * peak` for blocks totalling `44100 / 30` samples after the hit, also for an FX route and a filter route.
  - `monitorExcludesTableDoubleCount`: an FX route's monitor value equals `amount * heldPeak` plus the LFO part, not twice the envelope part.
  - `monitorSkipsOtherEngineRoute` (plan review 6): a Tune route resolved for an engine the track no longer plays adds nothing to the monitor.
  - `reachIncludesEnvelopes`: `ModulationLookup.reach` with an envelope binding amount 0.3 gives `up == 0.3, down == 0`; amount -0.2 gives `down == 0.2`; with `trigger == nil` reach is 0 and `bound` is true; a muted binding adds no reach.

- [ ] **Step 2: Run to verify they fail** -- `swift test --filter EnvelopeFXTargetTests` -- Expected: FAIL.

- [ ] **Step 3: Implement.** In `sequencerRenderChunk`: after `prepareBlock`, `modMonitor.publish(from: modTable)` (moved from before pass 1), `modMonitor.addEnvelopes(from: streaming)`, then `modTable.addEnvelopeFX(from: streaming)`, then the existing `lfoMonitor` and `computeMixRamps`. Halo closures in `FXControls.swift` use the new `reach`.

- [ ] **Step 4: Run** `swift test --filter "EnvelopeFXTargetTests|ModulationMonitorStateTests|ModulationReachTests|KnobHaloTests|AudioThreadSafetyTests|ModulationGoldenTests|HandoffIdentityTests"` -- Expected: PASS.

- [ ] **Step 5: Commit**
  ```bash
  git add Sources/GroovyBox Tests/GroovyBoxTests/EnvelopeFXTargetTests.swift
  git commit -m "feat: envelopes on FX and mix targets at block rate, held-peak halos"
  ```

---

### Task 5: UI -- routing window, assign mode with a source, trigger tag

**Files:**
- Create: `Sources/GroovyBox/Models/ModSource.swift`, `Sources/GroovyBox/Models/EnvelopeTriggerTag.swift`, `Sources/GroovyBox/Views/Routing/EnvelopeDetailView.swift`, `Sources/GroovyBox/Views/Routing/EnvelopeSidebarRow.swift`, `Sources/GroovyBox/Views/Routing/EnvelopeShapeView.swift`, `Sources/GroovyBox/Views/Routing/ModBindingList.swift`, `Sources/GroovyBox/Views/EnvelopeTriggerTagView.swift`
- Modify: `Models/ModulationAssignState.swift`, `Models/KnobDrag.swift`, `Views/Routing/RoutingWindowView.swift`, `Views/Routing/LFODetailView.swift`, `Views/Routing/AssignmentBanner.swift`, `Views/Routing/AssignableTargetModifier.swift`, `ContentView.swift`, `Views/EditorPanel.swift`, `Views/FX/FXPanel.swift`, `Views/TrackRow.swift`, `Views/SequencerGrid.swift`, `Sequencer/SequencerEngine.swift`
- Test: `Tests/GroovyBoxTests/ModSourceAssignTests.swift`, `Tests/GroovyBoxTests/EnvelopeTriggerTagTests.swift`; update `ModulationAssignStateTests.swift`, `KnobDragTests.swift`, `NewPatternTests.swift` call sites

**Interfaces:**
- Consumes: `TriggerEnvelope` (Task 1), `ModulationLookup.reach(lfos:envelopes:matching:)` (Task 4), `gdsp_env_render_shape` (Task 2).
- Produces:
  - `enum ModSource: Hashable, Sendable { case lfo(Int), env(Int) }` with `title: String` ("LFO 1", "ENV 1"), `static let all: [ModSource]` (LFO 1-4 then ENV 1-4).
  - `SequencerEngine.bindings(of: ModSource) -> [LFOBinding]`, `setBindings(_:of:)`, `modBatch(_ body: () -> Void)` (one `LFO.batch` + `TriggerEnvelope.batch`).
  - `ModulationAssignState`: `assigning: ModSource?`, `selected: ModSource = .lfo(0)`, `isAssigning`, `begin(_ source: ModSource)`, `cancel()`, and the existing `commit` / `amount` / `setAmount` / `finishDrag` / `isBoundToAssigning` working on `assigning`.
  - `enum ModAmountEdit` (replaces `LFOAmountEdit`): `binding(for: LFOTarget, in engine: SequencerEngine) -> (source: ModSource, index: Int)?` (LFO 1-4 first, then ENV 1-4), `setAmount(_:target:in:) -> Bool`.
  - `struct EnvelopeTriggerTag: Equatable { struct Entry: Equatable { let envelope: Int; let targets: [String] }; let entries: [Entry]; var label: String /* "E13" */; var tooltip: String; var accessibilityLabel: String /* "Triggers envelopes 1 and 3" */ }` and `static func make(trackIndex: Int, envelopes: [TriggerEnvelope], describe: (LFOTarget, Bool) -> String) -> EnvelopeTriggerTag?` (nil when no envelope's trigger is the track); `SequencerEngine.envelopeTriggerTag(trackIndex:)` supplies `describe` per Ruling 19.
  - `enum EnvelopeKnobs` (in `EnvelopeDetailView.swift`): the five laws of Ruling 21 plus `displayLabel` functions (`"12 ms"`, `"1.2 s"` above 1000 ms, `"40%"`, GATE `"3 steps"` / `"1 step"`, CURVE `"SLOW"`, `"LIN"`, `"FAST"` at -1, 0, 1 else `"%+.2f"`).
  - `enum EnvelopeSidebarText { static func status(trigger: Int?, displayName: (Int) -> String) -> String }` ("off" or the track's display name).

- [ ] **Step 1: Write the failing tests**:
  - `ModSourceAssignTests.swift`: `beginEnvAssignsToEnvelope` (begin `.env(1)`, commit a `.filterFreq` target: ENV 2 has the binding, LFOs untouched, filter switched on, `assigning == nil`); `envCapIsFour`; `setAmountRebindsMutedEnvBinding`; `isBoundToAssigningPerSource` (a target bound on LFO 1 is not "bound" while assigning ENV 1); `optionDragPrefersLowestLFOThenEnv` (`ModAmountEdit.binding` with the target on ENV 2 and LFO 3 returns `.lfo(2)`; with only ENV 2 and ENV 1, returns `.env(0)`); `bindingResolvesSynthSlotForEnv`; `titles` (`ModSource.env(2).title == "ENV 3"`).
  - `EnvelopeTriggerTagTests.swift`: `noTagWithoutTrigger`; `labelListsEnvelopesInOrder` (ENV 3 and ENV 1 on the kick -> `"E13"`; all four -> `"E1234"`); `tooltipListsTargets` (ENV 1 on kick with bindings bass `.filterFreq` and snare `.synth` Tune -> `"ENV 1: Bass Filter freq, Snare Tune"` using the tracks' display names); `mutedBindingMarkedOff`; `noTargetsLine` (`"ENV 2: no targets"`); `mutedTriggerTrackStillTagged` (tag model ignores mute).
  - `EnvelopeKnobsTests` inside `EnvelopeTriggerTagTests.swift` or its own file: the displayLabel strings above, and `EnvelopeSidebarText.status`.
  - Update `ModulationAssignStateTests` / `KnobDragTests` / `NewPatternTests` to the new API (behaviour unchanged for LFOs).

- [ ] **Step 2: Run to verify they fail** -- `swift test --filter "ModSourceAssignTests|EnvelopeTriggerTagTests"` -- Expected: build failure.

- [ ] **Step 3: Implement the models and the assign rename** (`ModSource`, `ModulationAssignState`, `ModAmountEdit`, `EnvelopeTriggerTag`, engine helpers), and move every `assigningLFO` call site to `assigning` (ContentView banner animation, raise-window `onChange`, Escape handling; EditorPanel; FXPanel; AssignmentBanner text "Assigning \(source.title) -- click a knob with a green ring to bind"; AssignableTargetModifier tag shows `source.title`).

- [ ] **Step 4: Run** `swift test --filter "ModSourceAssignTests|EnvelopeTriggerTagTests|ModulationAssignStateTests|KnobDragTests|AssignAmountDragTests|NewPatternTests"` -- Expected: PASS.

- [ ] **Step 5: Implement the views.**
  - `ModBindingList`: the heading, rows and "+ Add binding" / assign hint taken out of `LFODetailView` unchanged, parameterised by `source: ModSource` and `bindings: Binding<[LFOBinding]>`; the amount slider tooltip per source (envelope: "Envelope amount: how far each hit moves the knob; negative moves it down"). `LFODetailView` uses it; its look does not change.
  - `RoutingWindowView`: `List(selection:)` over `ModSource` with `Section("LFOs")` and `Section("Envelopes")`, bound to `engine.modAssign.selected`; detail switches between `LFODetailView` and `EnvelopeDetailView`; navigation title `selected.title`.
  - `EnvelopeSidebarRow`: dot lit when trigger is set, "ENV n", `EnvelopeSidebarText.status`, binding-count chip (same recipe as `LFOSidebarRow`).
  - `EnvelopeDetailView`: a TRIGGER `Picker` (None + `Const.tracks` display names), `EnvelopeShapeView` (Canvas of `gdsp_env_render_shape` at the pattern BPM's step length, Ruling 20; accent stroke, dimmed when trigger is None; no gestures), one row of six `KnobView`s (Ruling 21, `Color.accentColor`, GATE with `detents: 16`), then `ModBindingList(source: .env(i), ...)`. Within `docs/UI_GUIDELINES.md` "LFO panel" conventions; minimum width 560 pt.
  - `EnvelopeTriggerTagView` + `TrackRow`: `TrackRow` gains `envelopeTag: EnvelopeTriggerTag?` and `onOpenEnvelope: (Int) -> Void`; the tag is the overlay of Ruling 19 (on the pill `Button`, bottom-leading, dark-stroked capsule) with `.tooltip(tag.tooltip)` and `.accessibilityLabel(tag.accessibilityLabel)`; its button sets `engine.modAssign.selected = .env(first)` and opens window id "routing" (`SequencerGrid` passes both, it has `engine`).

- [ ] **Step 6: Build and run the full suite** -- `swift build && swift test` -- Expected: PASS, no new warnings in changed files. Launch `swift run` once only if a crash needs diagnosing; visual judgement goes on the hand-check list.

- [ ] **Step 7: Regenerate and commit**
  ```bash
  xcodegen generate
  git add Sources/GroovyBox Tests/GroovyBoxTests GroovyBox.xcodeproj
  git commit -m "feat: envelopes in the routing window, assign by source, trigger tag"
  ```

---

### Task 6: Export and RING OUT parity, and the bench

**Files:**
- Modify: `Sources/GroovyBox/Export/ExportSnapshot.swift`, `Sources/GroovyBox/Export/OfflineRender.swift`, `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`
- Test: `Tests/GroovyBoxTests/EnvelopeExportTests.swift`, existing `OfflineRenderTests.swift` (helper `primeLiveFiltersForRingOut` arms env channels)

**Interfaces:**
- Consumes: `StreamingVoices.publishEnvelopes`, `TriggerEnvelope.gdspConfig()`, `FilterBank.armPrime(channel:)`.
- Produces: `ExportSnapshot.envelopes: [GDSPEnvConfig]` (built from `engine.envelopes` at snapshot time, also for `dry`); `Pass.init` publishes them to its own `streaming` before the first block; `OfflineRender.envelopeFilterTracks(_ configs: [GDSPEnvConfig]) -> Set<Int>` (tracks with an FX route on a filter index from an envelope with a trigger); RING OUT arms those channels (Ruling 18) and primes the others as today.

- [ ] **Step 1: Write the failing tests** in `EnvelopeExportTests.swift` (rig with kick on 0/4/8/12, bass on every other step, ENV 1 trigger kick A 0 D 80 ms with `.filterFreq` on bass (filter on, FREQ 300) and Tune on bass, ENV 2 trigger snare (muted) with `.gain` on hat; audible output asserted; and the render differs from the same rig without envelopes by more than 1e-3, so the test cannot pass on a no-op):
  - `ringOutEqualsPlayback`: the first N = 16 steps of a RING OUT mix equal the live render from Play (live filters primed with the extended `primeLiveFiltersForRingOut`) within 1e-4.
  - `loopEqualsPlaybackSecondPass`: LOOP mix within `OfflineRender.loopSteadyTolerance` of playback's second pass.
  - `stemsCarryEnvelopes`: the bass stem equals the live bass track buffer (rendered with `sumMask`) within 1e-4.
  - `snapshotCarriesPublishedConfigs`: `makeExportSnapshot(dry: false).envelopes == engine.streaming.lastEnvelopes`.
  - `ringOutPrimeIncludesEnvelope`: with the kick hit at sample 0 and A 0, the bass channel's first filter trace entry after a RING OUT start shows no ramp from the unmodulated cutoff (`gdsp_debug_filter_cutoff_hz` after block 0's first sub-block equals the envelope-moved target within 0.1 %), while a channel without envelope routes keeps today's prime (the existing `ringOutPrimes*` tests stay green).

- [ ] **Step 2: Run to verify they fail** -- `swift test --filter EnvelopeExportTests` -- Expected: FAIL.

- [ ] **Step 3: Implement** the snapshot field, the publish in `Pass.init`, the RING OUT arm, and the test helper change.

- [ ] **Step 4: Run** `swift test --filter "EnvelopeExportTests|OfflineRenderTests|ExportSnapshotTests|StreamedEngineExportTests|AudioExporterTests"` -- Expected: PASS (`loopPrimeUnchanged` and the RING OUT priming tests unchanged).

- [ ] **Step 5: Add the bench case** "Waveguide envelopes" to `wholeCallbackCPU` arguments (Ruling 23: the "Waveguide all filters" setup plus four envelopes, triggers kick, snare, hat, bass, each with a Tune route and a filter FREQ route on two other tracks, A 0, D 120 ms, gate 2) and run:
  Run: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`
  Expected: the existing `cpuMax` assertion holds and the new `#expect` (mean at most 1.5x "Waveguide all filters") passes (plan review 7). Run 3 times and record the best of 3 for both cases.

- [ ] **Step 6: Commit** (bench numbers in the body)
  ```bash
  git add Sources/GroovyBox/Export Tests/GroovyBoxTests/EnvelopeExportTests.swift Tests/GroovyBoxTests/OfflineRenderTests.swift Tests/GroovyBoxBench/StreamingBenchmarkTests.swift
  git commit -m "test: envelope export parity (mix, stems, LOOP, RING OUT) and bench"
  ```

---

### Task 7: Docs and the verification gate

**Files:**
- Create: `Sources/GroovyBox/Manual/Pages/DepthModulationPage.swift`
- Modify: `Sources/GroovyBox/Manual/Pages/LFORoutingPage.swift`, `Sources/GroovyBox/Manual/ManualBook.swift`, `Sources/GroovyBox/Models/ReleaseNotes.swift`, `docs/engines/FILTERS.md`, `docs/UI_GUIDELINES.md`, `docs/testing.md`, `README.md`, `TODO.md` (v0.9 Modulation Slice G line, not the Loop queue tick, which `next-item` owns), `CLAUDE.md` (one sentence, Ruling 22)
- Test: existing manual tests (`ManualContextHelpTests` and the manual book tests)

- [ ] **Step 1: Write the docs.**
  - `LFORoutingPage`: a "## Envelopes" section: what an envelope is; the sidebar's ENV 1-4; TRIGGER (any track, muted ones too, and the row-header tag that says so); ATTACK, DECAY, SUSTAIN, RELEASE, GATE (steps), CURVE (slow, linear, fast attack); velocity always scales; binding works exactly as for LFOs (assign mode banner "Assigning ENV n", Option-drag picks LFOs first); Sound knobs and track filters follow per hit, other FX and the mixer once per audio block; a knob read once per hit (such as an excite time) takes the envelope's level at the hit: the full peak at ATTACK 0, near 0 with a longer attack. Rename nothing else.
  - `DepthModulationPage` (part `.inDepth`, registered in `ManualBook` after `.depthFilters`): LFO timing (one value per block, ramped) against envelope timing (32-sample sub-blocks cut at hits); the curve law in words; retrigger from the current level; GATE measured at the hit's tempo; held halo.
  - Release note: append to the current DRAFT entry's `new` list: "Envelopes: four trigger envelopes (ENV 1-4) in the LFO Routing window. Pick a track as TRIGGER and every hit it plays shapes the knobs you bind, with ATTACK, DECAY, SUSTAIN, RELEASE, GATE and CURVE. Harder hits sweep further. Sound knobs and track filters follow each hit closely; a small tag on the trigger track's name shows which envelopes it drives."
  - `docs/engines/FILTERS.md`: a short "Envelope modulation" section (sub-blocks, knob laws, arm-prime for RING OUT). `docs/UI_GUIDELINES.md`: "Step grid: envelope trigger tag" next to the choke chip section, and an "Envelope panel" line under "LFO panel". `docs/testing.md`: the new suites. `README.md`: modulation line mentions envelopes. `CLAUDE.md` audio pipeline paragraph: "Trigger envelopes: pass 1 queues `GDSP_EVENT_ENV` for trigger tracks (muted ones too); `gdsp_env_process` runs before the mix ramps and `gdsp_render`, and voices and the track filter read its buffers in sub-blocks of at most 32 samples."

- [ ] **Step 2: Run** `swift test --filter "Manual"` -- Expected: PASS.

- [ ] **Step 3: Run the gate** with the `groovy-verify` skill against the loop branch base: build, full suite (note the count), `AudioThreadSafetyTests` alone, `xcodegen generate` and `git diff --exit-code GroovyBox.xcodeproj`, emoji scan, release bench (compare with Task 6's numbers).
  Expected: `VERIFY: GREEN (<n> tests)`.

- [ ] **Step 4: Commit**
  ```bash
  xcodegen generate
  git add Sources/GroovyBox/Manual Sources/GroovyBox/Models/ReleaseNotes.swift docs README.md TODO.md CLAUDE.md GroovyBox.xcodeproj
  git commit -m "docs: envelopes in the manual, release note and references"
  ```

Hand-check for the batch (`Check: hand`): envelopes on a bass filter and on a tom Tune in the app; the trigger tag's look and tooltip; the ADSR drawing.
