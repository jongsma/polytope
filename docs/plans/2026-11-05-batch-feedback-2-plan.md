# Batch Feedback 2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** PITCH delay FDBK up to 1.2 with a bounded runaway, ATTACK CURVE as the first envelope control, envelopes triggered by selected hits (overlay on the grid, dots in the mini step lane), and "track" in every user-visible word for a track.

**Architecture:** The PITCH runaway is a C++ change in `PitchShift.cpp` (knee saturator plus makeup and a 20 Hz high-pass on the fed-back signal, both only where the spec allows), with the Swift caps moved to one constant. Selected hits are a third trigger state on `TriggerEnvelope`, persisted in `EnvelopePersistedConfig`, published as a per-track 64-bit step mask in `GDSPEnvConfig`; the ENV event carries the track step in `noteIndex`, and `EnvBank::process` fires on a track match or a set mask bit. The overlay is a hit-picking mode in `ModulationAssignState`, modelled on LFO assign mode.

**Tech Stack:** Swift 6 / SwiftUI / Swift Testing, C++20 GroovyDSP (plain C API).

**Spec:** `docs/plans/2026-11-05-batch-feedback-2-design.md` (binding, including "Builder-check rulings").

## Global Constraints

- Read `CLAUDE.md` in full before any task: the layer rule (real-time work in C++), the C++ rules (`GDSP_NONBLOCKING` on every audio-thread function and its out-of-line definition, no allocation / locks / statics / thread-locals there, `-ffp-contract=off`), and every Gotcha.
- The "gain above 1 inside a feedback loop" Gotcha is bent on purpose for PITCH only: above FDBK 1 the loop self-sustains, and the saturator ceiling keeps it bounded. No other delay type may exceed its old FDBK maximum.
- Nothing allocates or locks on the audio thread (`AudioThreadSafetyTests`).
- PITCH at FDBK <= 1 is bit-identical to today for the goldens (`ModulationGoldenTests` "pitch-default" FDBK 0.5, "pitch-down" FDBK 0.8) and FDBK 0.95 still decays below -60 dB within the old bound. Whole-track envelopes keep their behaviour.
- No renamed code identifiers, file formats or preset keys. New preset keys are optional and omitted when unused.
- User-facing strings say "Polytope" and "track"; "mini step lane" keeps its name. No emojis anywhere.
- Fonts: `GroovyTheme.mono()` / `.mono(...)`. New views follow `docs/UI_GUIDELINES.md` and update it in the same commit.
- Any new file under `Sources/` needs `xcodegen generate` and the regenerated `GroovyBox.xcodeproj` committed in the same commit (test files do not: the Xcode project has no test target).
- Commit prefixes `feat:` / `fix:` / `test:` / `docs:`, first line < 70 chars, ending with the session attribution lines. This plan file itself is never committed.

## Rulings

Each: decision -- why -- cost if wrong.

1. **Saturator law:** on the fed-back value `v` only (never the dry input): `|v| <= K` passes unchanged; above, `sign(v) * (K + (C - K) * tanh((|v| - K) / (C - K)))`, with `K = 0.5`, `C = 0.6`. -- Exactly transparent below the knee, slope 1 at the knee, hard ceiling C, as the spec ruling asks. -- A golden would move (checked: a probe with this law passed every `ModulationGoldenTests` case bit for bit).
2. **Makeup above FDBK 1:** loop gain `g = fb` for `fb <= 1`, `g = 1 + 4 * (fb - 1)` above (knob 1.2 -> 1.8). -- The spec leaves "the saturator shape and its makeup" to the builder. A planning probe (FILTER 20 kHz, TIME 250 ms, 250 ms noise burst at 0.25) showed a plain 1.2 decays at SHIFT +7 (-52 dB at 5 s) and +12, because each splice loses about 4 dB per pass; loop gain 1.6 to 2.0 sustained +7 and +12 within 1 dB from 5 s to 30 s at GRAIN 30 / 60 / 120 ms, and 1.8 leaves margin. The ceiling bounds the loop at any g. -- If 1.8 sounds too harsh at SHIFT 0, lower the factor (not below 3, the 1.6 that still passed); the user judges by ear (Check: hand).
3. **High-pass:** one-pole DC blocker `y = x - x1 + R * y1`, `R = exp(-2 pi 20 / sr)`, on the low-passed feedback signal, state updated every sample, output used only while `fb > 1`. -- Without it the probe's loop latched at DC (+-0.597, RMS = peak) at every SHIFT; updating the state always keeps the switch-on smooth while FDBK <= 1 stays bit-exact. -- A small step when FDBK crosses 1 (inaudible under the wash).
4. **Order in the loop:** `lp -> (hp if fb > 1) -> * g -> sat -> + dry -> write`. -- Normalise before saturation (CLAUDE.md). -- None.
5. **One cap constant:** `PitchShiftDelay.maxFeedback = 1.2` (Swift); the C++ clamp is the literal 1.2f, pinned equal by a test that renders FDBK 5.0 and 1.2 bit-identically. -- No float macros through the C API. -- A drift between the two caps is caught by the test.
6. **Other delay types clamp `dl_feedback` in their adapters' `updateParams`:** Euclidean `min(0.9)`, Per-Band `min(0.85)`, BBD keeps its `min(0.98)`. The stored `dlFeedback` keeps 1.2, so switching back to PITCH restores it. -- `dlFeedback` is shared; adapters also serve export and tests. -- Euclidean / Per-Band stability hammers feed 0.99; they get safer, not louder.
7. **Warning tint:** the PITCH FDBK knob is drawn in `Color.yellow` while the value is above 1 (`DelayKnobs.feedbackRunsAway(_:)`). -- Yellow is the project's warning colour (Mixer meters, `ChannelStrip`); the FX panel has no solo yellow to confuse it with. -- Cosmetic.
8. **Trigger model:** `enum EnvelopeTriggerSource: Equatable, Sendable { case none, track(Int), selectedHits }` stored as `TriggerEnvelope.source`; `trigger: Int?` stays as a computed get/set (`.track(t)` <-> `t`, anything else <-> nil) so every existing caller and test keeps working. The selection is `selectedHits: Set<EnvelopeHit>` next to it and survives a change of source. -- The spec's three states plus stored selection, with no invalid combinations. -- Code that reads `trigger != nil` as "active" would miss selected hits; every such site is listed in Task 3 and moves to `isActive`.
9. **Active:** `isActive` is true for `.track`, and for `.selectedHits` with a non-empty selection. Sidebar dot, shape dimming and halo reach (`ModulationMonitorState`) key on it. -- An empty selection fires nothing. -- None.
10. **Persistence:** `EnvelopePersistedConfig` gains `triggerHits: Bool?` (true only for `.selectedHits`) and `hits: [EnvelopeHit]?` (sorted by track, then step; nil when empty). `trigger` holds the track only for `.track`. Synthesised encoding omits nil, so existing presets and factory presets encode byte for byte as today; an older build opens a selected-hits envelope as None. -- No format break, optional keys only. -- Beta: old builds lose the mode (allowed, memory "Beta may break old sound").
11. **C ABI:** `GDSPEnvConfig` gains `uint64_t stepMask[GDSP_MAX_TRACKS]` as its last field; bit s of `stepMask[t]` selects step s of track t. Swift fills masks only for `.selectedHits` and then sends `trigger = -1`; a track source sends zero masks. ENV events carry the track step in `GDSPEvent.noteIndex` (unused for ENV until now). `gdsp_abi_version()` becomes 13. -- Smallest change to the event; one struct gains a field. -- A missed `noteIndex` makes masks never fire; Task 3's C-level test catches it.
12. **Firing rule (C++):** an envelope runs its event loop when `trigger >= 0` or any mask is non-zero; an ENV event fires it when `ev.track == trigger`, or `0 <= ev.track < GDSP_MAX_TRACKS`, `0 <= ev.noteIndex < 64` and the mask bit is set. -- Exactly the spec's rule. -- None.
13. **Trigger mask:** `StreamingVoices.publishEnvelopes` ORs in every track with a non-zero step mask, so muted / solo-silenced tracks and deferred hits fire exactly as track triggers. A selection on a step without a hit, or past the track's length, never produces an event, so it is ignored without extra code. -- Reuses ruling 4 of the envelope plan. -- None.
14. **Hit-picking state:** `ModulationAssignState.pickingHits: Int?` (envelope index), `beginHitPicking(_:)` (cancels assign mode), `endHitPicking()`; `begin(_:)` (assign mode) ends hit picking. Ended by Done, Escape (first in the cascade), New Pattern, preset / session load, and by the envelope leaving `.selectedHits`. -- Same lifecycle as assign mode, which the user already knows. -- A stuck overlay; Task 4 tests every exit.
15. **What the overlay disables:** the editor panel (`.disabled` + 0.35 opacity, the `.notMappable()` look), the track-header controls (name pill, M / S, choke chip, trigger tag), and grid step-editing keys (`gridOwnsKeys` false while picking). The page bar, FOLLOW and the transport stay live, so the user can play and page. Grid cells: non-hits at 0.25 opacity, hits full, selected hits with a 2 pt `theme.accent` ring. A press-release on a hit toggles it; drags paint nothing. -- Spec: "everything dims except the hits", "page and Follow still work". -- Cosmetic; hand check.
16. **Window:** choosing "Selected hits..." sets the source, begins hit picking and, when the main window is not open, opens it (`openWindow(id: "main")`); `ContentView` brings the main window forward on `pickingHits` (initial: true), sharing one `bringMainWindowForward()` helper with assign mode. -- Same path as "+ Add binding". -- None.
17. **TRIGGER control:** a SwiftUI `Menu` (None, the tracks' display names, a divider, "Selected hits..."), labelled by `EnvelopeTriggerText.menuLabel`: "None", the track's display name, or "N hits" ("1 hit"), N = stored selections. The sidebar status uses `EnvelopeTriggerText.status`: "off", the track name, or the same "N hits". Re-choosing "Selected hits..." opens the overlay again. -- Spec wording. -- Count could differ from the dots when stored steps have no hit; predictable, and the dots show what fires.
18. **Selection toggles** go through `SequencerEngine.toggleSelectedHit(envelope:track:step:) -> Bool`, which refuses a step that is not a hit or is past the track's length. They are not pattern undo steps (envelope edits never are) but mark the session unsaved like any envelope edit. -- Keeps the grid view thin and testable. -- None.
19. **Dots:** `MiniLaneEnvelopeDots.envelopes(track:step:envelopes:isHit:) -> [Int]`: the envelopes in `.selectedHits` whose selection holds (track, step), only when the step is a hit. Drawn on the single (Manual) row and on the RESULT row of multi-stem tracks, not on stem / source rows: a 5 pt `Color.accentColor` circle inset 3 pt in the cell's bottom-trailing corner, one dot for any number of envelopes; tooltip "ENV 1, ENV 3" (`MiniLaneEnvelopeDots.tooltip`). -- Spec: dot only where a step triggers. -- Cosmetic.
20. **Trigger tag:** `EnvelopeTriggerTag.make` lists an envelope for a track when `trigger == track`, or when it is in `.selectedHits` and its selection holds any step of that track. -- Spec ruling. -- None.
21. **ATTACK CURVE:** `enum EnvelopeControl: CaseIterable { case attackCurve, attack, decay, sustain, release, gate }`, `EnvelopeKnobs.controls = EnvelopeControl.allCases`, labels "ATTACK CURVE", "ATTACK", "DECAY", "SUSTAIN", "RELEASE", "GATE". `KnobView` gains `var labelMinimumScale: CGFloat = 1` (applied as `.minimumScaleFactor`); ATTACK CURVE passes 0.6 so it fits the 64 pt slot. -- The label is fixed by the spec; the slot is not widened for one knob. -- Small text; hand check.
22. **Wording scan:** a test reads every `Sources/GroovyBox/**/*.swift`; user text is every line inside a `"""` block plus every `"..."` literal on lines not starting with `//`. After removing "mini step lane" (case-insensitive, the only allow-list entry), `\blanes?\b` (case-insensitive) must not match. Every mini-lane sentence that says "lane" alone is reworded to say "mini step lane". -- One allow-list phrase keeps the test strict. -- A false positive on a future non-user literal; reword or extend the allow-list then.
23. **Release note:** items go into the topmost `ReleaseNotes.all` entry (the DRAFT), user voice, no internal names. -- Convention in `ReleaseNotes.swift`. -- None.

### Plan review rulings

- Ruling (plan review 1): when FDBK crosses 1 the high-pass blends in per sample: per channel `a` (float, starts 0, cleared by reset) moves toward `fb > 1 ? 1 : 0` by `1 / (0.010 * sr)` per sample, clamped to [0, 1], and `src = a == 0 ? lp : lp + a * (hp - lp)`, so the path is bit-exact while `a == 0`. Supersedes the switch in ruling 3 -- a hard switch steps by the low-frequency content -- cost: one multiply-add per sample above 1.
- Ruling (plan review 2): BBD clamps `dl_feedback` to `min(0.9)`, its old knob maximum, replacing its 0.98 in ruling 6 -- every type keeps exactly its old maximum -- a preset that stored BBD at 0.95 through the dictionary path loses a little feedback (beta).
- Ruling (plan review 3): `firesOnExactlySelectedHits` uses snare length 6 against a 35-step master (another track at 35), so (snare, 2) fires at elapsed steps 2, 8, 14, 20, ... across more than one master pass, rendered in blocks shorter than the shuffle offset so the selected hit is deferred -- the polymeter and deferral gotchas -- a test that cannot fail.
- Ruling (plan review 4): `toggleSelectedHit` always allows removing a stored selection (even with no hit there or past the end); adding still needs a hit within the length. "N hits" counts with the dots' predicate (a selection that is a hit within the track's length) -- the count matches what fires -- the number changes as steps are edited, which is the point.
- Ruling (plan review 5): picking ends in `SequencerEngine.publishEnvelopes` when the picked envelope's source is no longer `.selectedHits`, and `SessionPersistence.applyLoaded` calls `modAssign.endHitPicking()` (covers Open, restore, preset load and New Pattern); `setTriggerSource` adds no end logic of its own -- one place catches every path -- none.
- Ruling (plan review 6): the warning tint colours only the FDBK value readout (`KnobView` gains `var valueColor: Color? = nil`), in `Color.pink`, recorded as the "runaway / over-unity" warning colour in `docs/UI_GUIDELINES.md` in the same commit. Supersedes ruling 7: yellow is solo, red is mute and clip, orange is the accent -- cosmetic.
- Ruling (plan review 7): `oldPresetRoundTripsUnchanged` decodes a real factory preset (`StarterFourOnTheFloor`'s JSON), re-encodes it with `GroovyPreset.encode()` (the encoder `PresetFileIO.save` uses) and compares the bytes with the encoding of the same preset decoded on the pre-change model's fields (i.e. re-encode twice: decode -> encode -> decode -> encode, equal bytes, and neither contains `triggerHits` or `hits`) -- real data, real encoder -- none.
- Ruling (plan review 8): the `GDSPEvent.noteIndex` comment in `GroovyDSP.h` says "ENV: the track's step (0...63)"; the wording scanner trims leading whitespace before the `//` check and matches literals with `"(?:[^"\\]|\\.)*"` so `\"` escapes do not split a literal -- correct header, correct scanner -- none.

## Review Focus

1. Switching a track from PITCH at FDBK 1.2 to EUCLID, PER-BAND or BBD must stay bounded and decaying (Task 1 test `otherTypesClampSharedFeedback`).
2. A preset saved with PITCH FDBK 1.2 must load as 1.2, not 0.9 (Task 1 test `loadKeepsPitchFeedback`).
3. A selected step that is turned off, or lies past a shortened track's end, must fire nothing and must not crash (Task 3 test `selectionWithoutHitDoesNotFire`).
4. The overlay must end when its envelope switches to a track or None, on New Pattern and on preset load (Task 4 test `hitPickingEnds`).
5. An old preset (no `triggerHits` / `hits`) must load as before and re-encode byte for byte (Task 3 test `oldPresetRoundTripsUnchanged`).

---

### Task 1: PITCH runaway (C++ loop, Swift caps, tint, tests)

**Files:**
- Modify: `Sources/GroovyDSP/PitchShift.h` (`PitchShiftChannel`: add `float hx = 0, hy = 0, hpMix = 0;`, plan review 1), `Sources/GroovyDSP/PitchShift.cpp` (clamp 1.2f, the loop of rulings 1-4, `clearChannel` zeroes `hx` / `hy`, the backstop also checks `hy`; update the "Loop gain" header comment), `Sources/GroovyDSP/include/GroovyDSP.h` (`feedback` comment: `[0, 1.2]`, above 1 runaway)
- Modify: `Sources/GroovyBox/DSP/PitchShiftDelay.swift` (`static let maxFeedback = 1.2`, used in `updateParams`), `Sources/GroovyBox/DSP/EuclideanDelay.swift`, `Sources/GroovyBox/DSP/PerBandDelay.swift`, `Sources/GroovyBox/DSP/BBDDelay.swift` (ruling 6, plan review 2), `Sources/GroovyBox/Views/KnobView.swift` (`valueColor`), `docs/UI_GUIDELINES.md` (warning colour, plan review 6), `Sources/GroovyBox/Models/ModTarget.swift` (`dlFeedback`: `case 3: 0...0.85`, `case 4: 0...PitchShiftDelay.maxFeedback`), `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` (`clamp(\.dlFeedback, 0...1.2)`, comment "FDBK knobs (0.9 / 0.85 / 1.2)"), `Sources/GroovyBox/Views/FX/DelaySection.swift` (PITCH FDBK help "Feedback (0–1.2). Above 1 the shifted echoes keep stacking into an endless wash until you turn it down"; tint per ruling 7 via `enum DelayKnobs { static func feedbackRunsAway(_ v: Double) -> Bool }`)
- Create: `Tests/GroovyBoxTests/PitchShiftRunawayTests.swift`
- Modify: `Tests/GroovyBoxTests/PitchShiftContractTests.swift` (`feedbackDecays` passes 0.95, comment no longer claims a clamp), `Tests/GroovyBoxTests/DelayStabilityTests.swift` (header audit line and the two PITCH hammers), `Tests/GroovyBoxTests/ModTargetTests.swift` and `TrackFXUIStateCodableTests.swift` where they pin the old ranges

**Interfaces:**
- Produces: `PitchShiftDelay.maxFeedback: Double` (1.2); `DelayKnobs.feedbackRunsAway(_ v: Double) -> Bool` (v > 1).

- [ ] **Step 1: Write the failing tests** in `PitchShiftRunawayTests` (`@Suite("PitchShift runaway")`), all at 44.1 kHz through `driveDelayModulated(e, signal:offsets:)`. Burst everywhere: 250 ms of `SplitMix64(seed: 7)` white noise at peak 0.25 (`Float(Double(rng.next() % 2001) / 1000 - 1) * 0.25`), then silence; FILTER 20000, MIX 1.
  - `sustainsAtTop(shift:)`, arguments `[0.0, 7.0]`: TIME 250, GRAIN 60, FDBK 1.2, 31 s. RMS of second [5, 6) and of second [29, 30): `abs(dB30 - dB5) <= 6` and `dB30 > -30`.
  - `boundedAtEveryCorner`, arguments SHIFT {-24, 0, 24} x GRAIN {20, 120} x TIME {10, 2000}: FDBK 1.2, 8 s; every sample finite and `max |out| <= 1.0` (wet bound: burst 0.25 + ceiling 0.6).
  - `capIsOnePointTwo`: two fresh C++ units (`gdsp_pitchshift_create`) fed the same burst with `prm.feedback` 5.0 and 1.2 give bit-identical output; `PitchShiftDelay.maxFeedback == 1.2`.
  - `noMakeupAtOne`: TIME 200, SHIFT 7, GRAIN 60, FDBK 1.0, a 220 Hz sine burst at 0.2 for 20 ms, 3 s: the RMS of second [2, 3) is at least 20 dB under the loudest 10 ms of the first echo (bit-exactness below 1 is pinned by the existing FDBK 0.5 / 0.8 goldens).
  - `otherTypesClampSharedFeedback`: `EuclideanDelay`, `PerBandDelay` and `BBDDelay` with `dl_feedback` 1.2 render bit-identically to 0.9, 0.85 and 0.9 respectively (default other params, golden probe signal) (plan review 2).
  - `crossingOneIsSmooth` (plan review 1): a 50 Hz sine at 0.2, TIME 200, SHIFT 0, FDBK alternating 0.98 / 1.02 every 512-sample block for 4 s: the largest |out[i] - out[i-1]| is no larger than in the same render with FDBK fixed at 1.02.
  - `loadKeepsPitchFeedback`: a `TrackFXUIState` with `delayType 4`, `dlFeedback 1.2` round-trips through JSON as 1.2; 1.5 loads as 1.2.
  - `feedbackTint`: `DelayKnobs.feedbackRunsAway(1.0) == false`, `(1.01) == true` (readout tint, plan review 6); `ModTarget.dlFeedback.knob(delayType: 4) == ModKnob(0...1.2)`, `knob(delayType: 3) == ModKnob(0...0.85)`.
- [ ] **Step 2: Run** `swift test --filter PitchShiftRunawayTests`. Expected: FAIL (sustain, cap, clamp, knob range, tint symbol).
- [ ] **Step 3: Implement** rulings 1-6 in C++ and the Swift caps; per-sample in the channel loop: `hp = lp - hx + R * hy; hx = lp; hy = hp; src = a == 0 ? lp : lp + a * (hp - lp);  // a: hpMix ramp, plan review 1 v = g * src; if (|v| > K) v = sat(v); in = dry + v;` with `R` and `g` computed once per block, denormal flush on `hy` like `lp`. Then the tint, help text and ranges. Rewrite the old-clamp tests: `feedbackDecays` uses 0.95; the engine-clamp hammer becomes "PitchShiftDelay bounded at the 1.2 cap (10 s)" with the DC 0.8 input, asserting finite and peak < 1.5 (0.8 + 0.6 ceiling); the UI-max hammer comment says FDBK 0.85 (no longer the UI max).
- [ ] **Step 4: Run** `swift test --filter "PitchShiftRunawayTests|PitchShiftContractTests|DelayStabilityTests|ModulationGoldenTests|ModTargetTests|TrackFXUIStateCodableTests"`. Expected: PASS with the PITCH goldens unchanged (never re-record them; a golden failure means the knee is reached below FDBK 1 -- stop and report). If `sustainsAtTop` at +7 fails, raise the makeup factor to 5 (ruling 2) once; still failing: stop and report.
- [ ] **Step 5: Commit** `feat: PITCH feedback up to 1.2 with a bounded runaway`

### Task 2: ATTACK CURVE first

**Files:**
- Modify: `Sources/GroovyBox/Views/Routing/EnvelopeDetailView.swift` (`EnvelopeControl`, `EnvelopeKnobs.controls`, knobs drawn by `ForEach(EnvelopeKnobs.controls)` with a switch per control; doc comment order), `Sources/GroovyBox/Views/KnobView.swift` (`labelMinimumScale`)
- Create: `Tests/GroovyBoxTests/EnvelopeControlOrderTests.swift`

**Interfaces:**
- Produces: `enum EnvelopeControl: CaseIterable, Hashable { case attackCurve, attack, decay, sustain, release, gate; var label: String }`, `EnvelopeKnobs.controls: [EnvelopeControl]`.

- [ ] **Step 1: Write the failing test** `attackCurveComesFirst`: `EnvelopeKnobs.controls.first == .attackCurve`; `EnvelopeKnobs.controls.map(\.label) == ["ATTACK CURVE", "ATTACK", "DECAY", "SUSTAIN", "RELEASE", "GATE"]`.
- [ ] **Step 2: Run** `swift test --filter EnvelopeControlOrderTests`. Expected: FAIL (no `EnvelopeControl`).
- [ ] **Step 3: Implement** ruling 21. ATTACK CURVE keeps the CURVE knob's binding, range, `curveLabel` readout, reset 0 and help text.
- [ ] **Step 4: Run** the test. Expected: PASS.
- [ ] **Step 5: Commit** `feat: ATTACK CURVE leads the envelope controls`

### Task 3: Selected-hit trigger model, persistence, C++ mask and events

**Files:**
- Create: `Sources/GroovyBox/Models/EnvelopeHitSelection.swift` (`EnvelopeHit`, `EnvelopeTriggerSource`, `extension GDSPEnvConfig { var hasTrigger: Bool; func stepMask(track: Int) -> UInt64 }`); run `xcodegen generate`
- Modify: `Sources/GroovyBox/Models/TriggerEnvelope.swift` (ruling 8-9, `gdspConfig` fills masks, `persisted` / `apply`), `Sources/GroovyBox/Models/GroovyPreset.swift` (ruling 10), `Sources/GroovyDSP/include/GroovyDSP.h` (ruling 11, the ENV event comment and the `GDSPEvent.noteIndex` comment, plan review 8), `Sources/GroovyDSP/Envelope.cpp` (ruling 12), `Sources/GroovyDSP/GroovyDSP.cpp` (ABI 13), `Sources/GroovyBox/Sequencer/StreamingVoices.swift` (`publishEnvelopes` mask per ruling 13; `addEnvTrigger(track:step:offset:velocity:stepSamples:)` writes `noteIndex: Int32(step)`), `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (~406: pass `step: s`), `Sources/GroovyBox/Export/OfflineRender.swift` (`envelopeFilterTracks` uses `c.hasTrigger`), `Sources/GroovyBox/Models/ModulationMonitorState.swift:39`, `Sources/GroovyBox/Views/Routing/EnvelopeShapeView.swift:49`, `Sources/GroovyBox/Views/Routing/EnvelopeSidebarRow.swift` (dot on `isActive`; status via `EnvelopeTriggerText.status`, defined here in `EnvelopeSidebarRow.swift` next to the old `EnvelopeSidebarText`, which it replaces), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`toggleSelectedHit`)
- Create: `Tests/GroovyBoxTests/SelectedHitTriggerTests.swift`
- Modify: `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`, `GroovyDSPScaffoldTests.swift` / `GroovyDSPFoundationTests.swift` (ABI 13), `EnvelopeTriggerTests.swift` (new `addEnvTrigger` label if it calls it), `EnvelopeTriggerTagTests.swift` (its `EnvelopeSidebarText` cases move to `EnvelopeTriggerText.status`)

**Interfaces:**
- Produces:
  - `struct EnvelopeHit: Hashable, Codable, Sendable, Comparable { let track: Int; let step: Int }` (order: track, then step).
  - `enum EnvelopeTriggerSource: Equatable, Sendable { case none, track(Int), selectedHits }`.
  - `TriggerEnvelope.source: EnvelopeTriggerSource` (an out-of-range track becomes `.none`; publishes), `trigger: Int?` (computed), `selectedHits: Set<EnvelopeHit>` (drops track outside `0..<Const.tracks.count` or step outside `0..<Const.maxSteps`; publishes), `isActive: Bool`, `toggleHit(track: Int, step: Int)`.
  - `SequencerEngine.toggleSelectedHit(envelope: Int, track: Int, step: Int) -> Bool` (ruling 18).
  - `EnvelopeTriggerText.status(source:hitCount:displayName:) -> String` and `menuLabel(source:hitCount:displayName:) -> String` (ruling 17); `hitCount` is `TriggerEnvelope.playableHitCount(in: PatternView) -> Int` (plan review 4).
  - `EnvelopePersistedConfig.triggerHits: Bool?`, `.hits: [EnvelopeHit]?`; its memberwise init gains `triggerHits: Bool? = nil, hits: [EnvelopeHit]? = nil`.
  - `StreamingVoices.addEnvTrigger(track:step:offset:velocity:stepSamples:)`.

- [ ] **Step 1: Write the failing tests** in `SelectedHitTriggerTests` (`@MainActor`, reuse `EnvelopeRig` and `EnvelopeTriggerTests.snare/kick` indices):
  - `cBankFiresOnMaskOnly`: through `gdsp_create` / `gdsp_publish_envelopes` / `gdsp_env_process` directly: ENV 0 with `trigger -1`, `stepMask[snare] = 1 << 2`; events (snare, step 0, offset 10), (snare, step 2, offset 100, velocity 0.5), (kick, step 2, offset 200): levels 0 before sample 100, `levels[100] == 0.5` (ATTACK 0), and no restart at 200 (a second envelope with the same config but mask on kick step 2 starts exactly at 200).
  - `firesOnExactlySelectedHits` (plan review 3): snare length 6 (keep running) with steps 0 and 2 on, kick length 35 (so the master is 35) with steps 1 and 5 on and muted, groove "Shuffle", ENV 1 `.selectedHits` = {(snare, 2), (kick, 5)}, ATTACK 0, GATE 1, DECAY 1 ms; render 80 steps in 128-frame blocks (shorter than the shuffle offset, so the odd hits defer). The samples where `levels[0]` rises from 0 are exactly `e * S + off[e % 64]` for snare elapsed steps e in {2, 8, 14, ...} (`e % 6 == 2`) and kick elapsed steps {5, 40, 75} (`e % 35 == 5`), the levels there equal those steps' velocities, `r.audible`, and the muted kick's output is silent.
  - `selectionWithoutHitDoesNotFire`: selection {(snare, 3), (snare, 40)} with snare length 16, step 3 off: no level above 0 over two bars, no crash.
  - `publishesMasksAndTriggerMask`: `.selectedHits` {(kick, 0), (kick, 63), (bass, 4)} gives `lastEnvelopes[0].trigger == -1`, `stepMask(track: kick) == 1 | 1 << 63`, `stepMask(track: bass) == 1 << 4`, and `envelopeTriggerMask` has the kick and bass bits; switching the source to `.track(snare)` gives zero masks, trigger snare, and the selection still stored.
  - `selectionsPersist`: a `GroovyPreset.from(...)` JSON round trip (and `SessionPersistence` save / restore as the existing "envelopes survive a save and load" test does) restores `.selectedHits` and the same set; a `.track` envelope with a stored selection restores `.track` and the selection.
  - `oldPresetRoundTripsUnchanged` (plan review 7): decode the `StarterFourOnTheFloor` factory JSON, encode with `GroovyPreset.encode()`, decode and encode again: equal bytes, no `triggerHits` / `hits` key; an `EnvelopePersistedConfig` JSON without the new keys decodes to `.none` / `.track` as before.
  - `newPatternClearsSelections`: after `newPattern`, every envelope's `selectedHits` is empty, `source == .none`, and `persistedEnvelopeConfigs() == EnvelopePersistedConfig.defaults()`.
  - `toggleOnlyOnHits` (plan review 4): `toggleSelectedHit` returns false when adding an off step or a step past the track length, true and inserts for a hit, true and removes on the second call; a stored selection whose step was turned off (or lies past a shortened length) is removed by a toggle, returning true.
  - `hitCountUsesDotPredicate` (plan review 4): selection {(snare, 2), (snare, 3), (snare, 40)} with snare hits on 2 only and length 16 gives `menuLabel` "1 hit".
  - `triggerTexts`: status "off" / "Snare" / "1 hit" / "3 hits"; menuLabel "None" / "Snare" / "3 hits" (counts given as playable hits).
  - In `AudioThreadSafetyTests`, `selectedHitEnvelopesNoAlloc`: the existing "four envelopes bound..." rig with ENV 2 switched to `.selectedHits` on several hits of two tracks renders 64 blocks with zero allocations and non-zero peaks.
- [ ] **Step 2: Run** `swift test --filter "SelectedHitTriggerTests|AudioThreadSafetyTests"`. Expected: FAIL (missing types / fields).
- [ ] **Step 3: Implement** rulings 8-13 and 18; update the ABI tests to 13 and every `trigger != nil` site listed under Files.
- [ ] **Step 4: Run** `swift test --filter "SelectedHitTriggerTests|AudioThreadSafetyTests|EnvelopeTriggerTests|TriggerEnvelopeModelTests|EnvelopeExportTests|NewPatternTests|GroovyDSP"`. Expected: PASS.
- [ ] **Step 5: Commit** (with `GroovyBox.xcodeproj`) `feat: envelopes can fire on selected hits`

### Task 4: Hit-picking overlay and the TRIGGER menu

**Files:**
- Modify: `Sources/GroovyBox/Models/ModulationAssignState.swift` (ruling 14), `Sources/GroovyBox/Views/Routing/EnvelopeDetailView.swift` (ruling 17 menu; `@Environment(\.openWindow)`), `Sources/GroovyBox/ContentView.swift` (banner overlay, `bringMainWindowForward()`, editor disabled, `gridOwnsKeys`, Escape cascade first branch), `Sources/GroovyBox/Views/SequencerGrid.swift` (picking branch of the drag gesture: on release in the press cell call `engine.toggleSelectedHit`; arrow cursor; pass the look to rows), `Sources/GroovyBox/Views/TrackRow.swift` (`var hitPicking: Set<Int>? = nil` -- the selected steps of this track, nil when not picking; header controls disabled; cell dimming / ring; VoiceOver activate toggles the selection, text adds ", triggers ENV n" when selected), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`publishEnvelopes` ends picking when the picked envelope is no longer `.selectedHits`; `setTriggerSource(envelope:_:)` only sets the source), `Sources/GroovyBox/Models/SessionPersistence.swift` (`applyLoaded` calls `modAssign.endHitPicking()`) (plan review 5)
- Create: `Sources/GroovyBox/Views/HitPickerBanner.swift` (top banner, `AssignmentBanner` recipe: "ENV n: click hits to trigger it", "N selected", "Esc or Done", a Done button); run `xcodegen generate`
- Create: `Tests/GroovyBoxTests/HitPickerTests.swift`
- Modify: `docs/UI_GUIDELINES.md` (new "Hit picking" subsection next to the envelope panel; envelope panel line: TRIGGER is a menu with "Selected hits...", six knobs with ATTACK CURVE first; Escape cascade line)

**Interfaces:**
- Consumes: Task 3's `toggleSelectedHit`, `EnvelopeTriggerSource`, `EnvelopeTriggerText.menuLabel`.
- Produces: `ModulationAssignState.pickingHits: Int?`, `isPickingHits: Bool`, `beginHitPicking(_ env: Int)`, `endHitPicking()`; `SequencerEngine.setTriggerSource(envelope: Int, _ source: EnvelopeTriggerSource)`; `TrackRow.hitPicking`.

- [ ] **Step 1: Write the failing tests** in `HitPickerTests` (`@MainActor`):
  - `beginAndAssignExcludeEachOther`: `beginHitPicking(1)` sets `pickingHits == 1` and cancels `assigning`; `begin(.lfo(0))` ends picking.
  - `hitPickingEnds`: picking ENV 2 ends after `setTriggerSource(envelope: 2, .track(0))`, after `.none`, after `newPattern`, and after loading a preset; `setTriggerSource(envelope: 2, .selectedHits)` keeps it; `setTriggerSource` on another envelope does not end it.
  - `chooseSelectedHitsBeginsPicking`: the menu's action function (`EnvelopeDetailView.chooseSelectedHits(env:engine:)`, static, returns whether the main window must be opened) sets the source to `.selectedHits` and `pickingHits` to that envelope.
- [ ] **Step 2: Run** `swift test --filter HitPickerTests`. Expected: FAIL.
- [ ] **Step 3: Implement** rulings 14-17 and the views; update `docs/UI_GUIDELINES.md`.
- [ ] **Step 4: Run** `swift test --filter "HitPickerTests|NewPatternTests|ModSourceRoutingAssignTests"` and `swift build`. Expected: PASS.
- [ ] **Step 5: Commit** (with `GroovyBox.xcodeproj`) `feat: pick an envelope's trigger hits on the grid`

### Task 5: Mini-lane dots and the trigger tag

**Files:**
- Modify: `Sources/GroovyBox/Models/EnvelopeHitSelection.swift` (`enum MiniLaneEnvelopeDots`), `Sources/GroovyBox/Views/EditorPanel.swift` (`MiniLaneRow` gains `trackIndex: Int` and `showsEnvelopeDots: Bool`; true for the single row and the RESULT row), `Sources/GroovyBox/Models/EnvelopeTriggerTag.swift` (ruling 20; doc comment), `docs/UI_GUIDELINES.md` (dot recipe; trigger-tag paragraph at line ~288 covers selected hits)
- Create: `Tests/GroovyBoxTests/MiniLaneEnvelopeDotsTests.swift`
- Modify: `Tests/GroovyBoxTests/EnvelopeTriggerTagTests.swift`

**Interfaces:**
- Consumes: Task 3's `TriggerEnvelope.source`, `selectedHits`.
- Produces: `MiniLaneEnvelopeDots.envelopes(track: Int, step: Int, envelopes: [TriggerEnvelope], isHit: Bool) -> [Int]` (0-based, ascending), `MiniLaneEnvelopeDots.tooltip(_ envs: [Int]) -> String` ("ENV 1, ENV 3").

- [ ] **Step 1: Write the failing tests**:
  - `dotsMarkExactlySelectedHits`: four envelopes; ENV 1 `.selectedHits` {(kick, 0), (kick, 4)}, ENV 3 `.selectedHits` {(kick, 4)}, ENV 2 `.track(kick)` with a stored selection {(kick, 8)}; over steps 0..<16 with hits on 0, 4, 8, 12: dots exactly at 0 -> [0], 4 -> [0, 2]; none at 8 or 12; `isHit: false` at step 0 gives []; tooltip of [0, 2] is "ENV 1, ENV 3".
  - In `EnvelopeTriggerTagTests`, `tagCoversSelectedHits`: ENV 2 `.selectedHits` {(snare, 3)} gives the snare tag "E2"; the kick (no selection) has no tag; an envelope in `.track(kick)` with a stored snare selection does not tag the snare.
- [ ] **Step 2: Run** `swift test --filter "MiniLaneEnvelopeDotsTests|EnvelopeTriggerTagTests"`. Expected: FAIL.
- [ ] **Step 3: Implement** rulings 19-20 and the dot drawing (`.overlay(alignment: .bottomTrailing)` on the cell, `.tooltip`, the cell's accessibility value gains ", triggers ENV 1").
- [ ] **Step 4: Run** the same filter. Expected: PASS.
- [ ] **Step 5: Commit** `feat: dots for envelope hits in the mini step lane`

### Task 6: "Track" wording scan

**Files:**
- Create: `Tests/GroovyBoxTests/TrackWordingTests.swift` (repo root as in `ReleaseNotesTests.repoRoot`)
- Modify: `Sources/GroovyBox/Views/PreferencesView.swift` (110: "...override the accent colour and the track colours..."; 360: "...Phase and Polyrhythm always show the mini step lane..."), `Sources/GroovyBox/Manual/Pages/RhythmPage.swift` (39, 45, 108), `Sources/GroovyBox/Manual/Pages/PreferencesPage.swift` (26), and any other hit the test reports

- [ ] **Step 1: Write the failing test** `noUserTextSaysLaneForTrack` per ruling 22 and plan review 8; the failure message lists `file:line: text`. Add `scannerSeesMultilineAndLiterals`: the scanner, run on an in-memory sample (a `"""` block with "a lane of steps", a literal "per-track lane colours", an indented comment "    // lane", a literal "mini step lane", and a literal `"say \"lane\" here"`), reports exactly the first, second and last.
- [ ] **Step 2: Run** `swift test --filter TrackWordingTests`. Expected: FAIL listing PreferencesView:110 and the RhythmPage / PreferencesPage sentences.
- [ ] **Step 3: Reword** each hit so it says "track" (when it means a track) or "mini step lane" (when it means the control).
- [ ] **Step 4: Run** the test. Expected: PASS.
- [ ] **Step 5: Commit** `fix: say track, not lane, in user-facing text`

### Task 7: Docs and the gate

**Files:**
- Modify: `Sources/GroovyBox/Manual/Pages/FXPage.swift` (PITCH row / FDBK above 1), `Sources/GroovyBox/Manual/Pages/DepthDelaysPage.swift` (line 9: every type keeps FDBK below 1 except PITCH; PITCH FDBK 0 to 1.2, knee saturator, makeup, 20 Hz high-pass, the yellow knob), `Sources/GroovyBox/Manual/Pages/LFORoutingPage.swift` (TRIGGER "Selected hits...", the overlay, "N hits", ATTACK CURVE first, the tag on tracks with selected hits), `Sources/GroovyBox/Manual/Pages/GridPage.swift` (the overlay on the grid), `Sources/GroovyBox/Manual/Pages/RhythmPage.swift` (dots in the mini step lane), `Sources/GroovyBox/Models/ReleaseNotes.swift` (ruling 23: three items -- PITCH runaway, selected-hit triggers, ATTACK CURVE), `docs/engines/DELAY_EFFECTS.md` (PITCH section: loop gain, clamp 1.2, saturator, makeup, high-pass, the planning-probe numbers of ruling 2; the `dl_feedback` table row 0--1.2; the shared-FDBK clamps of ruling 6), `README.md` / `TODO.md` only where they state the PITCH FDBK range or the envelope TRIGGER choices

- [ ] **Step 1: Update** the docs above; no "lane" for a track (Task 6's test guards the manual).
- [ ] **Step 2: Run the gate** with the `groovy-verify` skill (build, full `swift test`, `AudioThreadSafetyTests`, `xcodegen generate` leaves no diff, emoji scan) plus the release bench, since this touches DSP: `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`. Expected: all green; "PITCH delay: C++" within 10% of its previous mean and "Waveguide envelopes" within its 1.5x bar.
- [ ] **Step 3: Commit** `docs: PITCH runaway, selected-hit triggers, ATTACK CURVE`
