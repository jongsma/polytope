# Small Features (D1 unit readouts, D2 brush cursor, D3 Option-drag LFO amount) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Engine knobs show their value with a unit, the pointer over the step grid shows a pencil or an eraser as a press would paint or erase, and Option-drag on an LFO-bound knob edits that binding's amount without moving the knob.

**Architecture:** Each part is a pure, unit-tested model; the views only wire it. D1: a `ParamUnit` enum declared per engine (`SynthEngine.paramUnits`, no default, so the compiler and the engine type key it) plus the existing KnobView formatter extracted as `KnobReadout.format`. D2: `BrushCursor.forHover(info:)` fed by the same `StepCellInfo` the gesture uses (moved to `PatternView.stepCellInfo`), applied with `NSCursor` from `onContinuousHover`. D3: `KnobDrag` (which mode a knob drag is in, and what it outputs) plus `LFOAmountEdit` (which binding, set its amount), connected from `AssignableTargetModifier` to `KnobView` through an environment action.

**Tech Stack:** Swift 6, SwiftUI, AppKit (`NSCursor`, `NSEvent.modifierFlags`), Swift Testing.

**Spec:** `docs/plans/2026-11-03-fixes-stability-design.md`, section D plus the Builder-check rulings for D1 and D3. Worktree: `/Users/grandcru/git/groovy-box-wt/item-small`, branch `item/small-features`.

## Global Constraints

- Done when (TODO.md): every engine param has a unit and a formatted readout; the grid cursor model returns pencil or eraser exactly as the brush would act; Option-drag on a bound knob changes the binding amount and not the knob value.
- D1 ruling: abstract 0..1 controls show percent; multipliers show "x"; counts show plain numbers. Readouts in the same style as the FX knobs.
- D3 ruling: with several bindings on one knob the lowest-numbered LFO's binding is edited; the Option-drag is not undoable (like other LFO edits); a plain drag still moves the knob.
- No scope creep, uncluttered interface: no new visible controls; the only new visual is the cursor and the transient "LFO n +0.42" tag during an Option-drag.
- LFO writes from the UI go through `LFO`'s `didSet` publish (TripleBuffer): one array write per change (`lfos[i].bindings[j] = b`), never a per-field in-place mutation loop. Nothing here touches the render callback.
- Key presses: nothing new uses `.onKeyPress` in the grid (the Option modifier is read from `NSEvent.modifierFlags` at drag start, the way the grid reads Shift).
- User-facing strings say "Polytope"; no emojis; `GroovyTheme.mono()` / `.mono(...)` fonts.
- Each new source file needs `xcodegen generate` and the regenerated `GroovyBox.xcodeproj` committed with it.
- Commit prefix `feat:` (docs-only commit `docs:`), first line < 70 chars, with the session's attribution lines.
- Gate: `swift build && swift test` (full suite, ~10 s) green after every task; the `groovy-verify` skill at the end.

## Rulings

- Ruling: units are declared per engine as `let paramUnits: [String: ParamUnit]` next to `paramRanges`, a protocol requirement with no default — keys are not unique across engines (`body_spread` is ms in LayeredTransient and an exponent in Modal), and the engine type keys the table so no typed engine-name string can drift (CLAUDE.md gotchas) — cost if wrong: a 16-file move to a central table.
- Ruling: the C++ EngineTable gets no unit field — units are display-only metadata and the C++ side never formats — cost if wrong: none for this item.
- Ruling: engine readouts reuse the FX formatter unchanged (extracted as `KnobReadout.format`: "1.2k", integer >= 100, one decimal >= 10, two below; unit appended with no space) — the spec asks for the FX knobs' style — cost if wrong: narrow ranges read coarsely (Waveguide DAMPING 80-99.99 % and Scanned DAMPING 99-99.99 % show one decimal; Quindar TONE FREQ 2475-2525 Hz shows "2.5kHz" throughout).
- Ruling: times stored in seconds show "ms" below 1 s (value x 1000 through the formatter) and "%.2fs" at or above 1 s — the spec lists ms, and "1.2kms" would be wrong — cost if wrong: one format branch.
- Ruling: counts truncate (`Int(value)`), not round — every engine converts its count params with `Int(...)`, so the readout shows what plays — cost if wrong: readout off by one near .5.
- Ruling: Modal BODY SPREAD (an exponent, 1-3) is `.number` (two decimals, no suffix), Stochastic ST STEP (0.1-2) and Stochastic ST DENSITY are `.multiplier` and `.hz` — the exponent has no unit; the step scales the walk; density is points per second — cost if wrong: a table entry each.
- Ruling: discrete (menu) params get `.choice`, whose readout is the menu label (same index math as `SoundEditor.discreteParamMenu`) — Done-when says every engine param, and menus already show labels — cost if wrong: none visible.
- Ruling: `ks_bend` (0-24) is `.semitones` ("12.0 st"); Tune keys are `.tune` (existing `TuneFormat.label`, "+1.0 st") — keeps the shipped Tune look — cost if wrong: one format.
- Ruling: engine knobs pass `accessibilityUsesDisplayLabel: true`, so VoiceOver speaks "120ms" instead of a percentage of travel — the readout is now meaningful for every engine knob, as it already was for Tune — cost if wrong: VoiceOver wording only.
- Ruling: QuindarTone (hidden, CAPCOM) gets units too and the tests cover `SynthEngines.all + SynthEngines.hidden` — the protocol requirement forces it anyway — cost if wrong: none.
- Ruling: the brush cursor follows hover only: `.pencil` over a cell a press would paint (off), `.eraser` over one it would erase (on, by `brushState`, so Phase rows follow their source), no brush cursor past the end, outside cells and while an LFO is assigning; during a drag the cursor stays as set at the press (AppKit sends no hover while the button is down), and it is re-evaluated at release — this matches the stroke's mode without coupling to `StepGesture` — cost if wrong: an eraser shows during a velocity drag.
- Ruling: the cursor ignores Shift (a Shift-press holds rather than brushes) — tracking modifier changes while hovering needs an event monitor, which is clutter for a rare gesture — cost if wrong: pencil/eraser shown during Shift-click.
- Ruling: cursors are built once from SF Symbols `pencil` and `eraser` (16 pt, black glyph over a 1 pt white outline, 20x20 image), hotspot at the bottom-left tip; `NSCursor.set()` is called only when the model's value changes, and the arrow is restored on hover end or when leaving the cells — macOS 14 has no `pointerStyle` and no system pencil — cost if wrong: art tweak.
- Ruling: Option is read once at drag start (`NSEvent.modifierFlags`); the drag keeps its mode until release — as the grid reads Shift — cost if wrong: releasing Option mid-drag does not switch back.
- Ruling: Option-drag on an unbound knob is a plain knob drag — the spec scopes Option-drag to bound knobs; doing nothing would feel broken — cost if wrong: one branch in `KnobDrag`.
- Ruling: Option-drag changes `amount` only and leaves the binding's on/off state alone (unlike the assign-mode drag, which switches a muted binding back on) — the spec says "changes that binding's amount", and a mute set in the LFO window is deliberate — cost if wrong: one line (`b.enabled = true`).
- Ruling: within the chosen LFO, the first binding to the target is edited — `bind` refuses duplicates, so there is at most one in practice — cost if wrong: none.
- Ruling: the binding is looked up again on every drag change (not cached) — the LFO window can delete it mid-drag; a vanished binding ends the edit silently — cost if wrong: none.
- Ruling: Option-drag works on `KnobView` knobs only (Sound, LEVEL, track FX), not on Mixer faders or pan dials — those are not `KnobView`; extending them is scope creep — cost if wrong: a follow-up item.
- Ruling: the readout during an Option-drag reuses the assign-mode tag (green "LFO n" capsule plus the signed amount "%+.2f") at the knob's top-right, shown only while dragging — no new visual vocabulary — cost if wrong: overlay styling.
- Ruling: `onEditingChanged` is not called for an Option-drag — it exists to make one VELOCITY drag one undo step, and LFO edits are not in undo — cost if wrong: none.
- Ruling: Option-drag is offered only where `assignableTarget(... enabled: true)` and assign mode is off (the capture layer owns drags in assign mode; MASTER view passes `enabled: false`) — cost if wrong: none.

- Ruling (plan review 1): a `.percentFine` unit (value x 100, always `String(format: "%.2f%%", v * 100)`) for `wg_damping` and `sc_damping`, so 0.9999 reads "99.99%", never "100.0%"; Quindar `tone_freq` stays coarse — Quindar is hidden — cost if wrong: one case.
- Ruling (plan review 2): `onEnded` sets `hoverPoint = value.location` before `updateCursor()`, so the release re-check uses the release point, not a stale hover point — cost if wrong: none.
- Ruling (plan review 3): the cursor is set again on every `.active` hover event (no "only when it differs" skip, since other views reset the cursor behind the model's back), and reset to the arrow in `onDisappear` and when assign mode starts (`onChange(of: engine.modAssign.isAssigning)`) — no push / pop, since an unbalanced pop is worse than a redundant set — cost if wrong: a few redundant `set()` calls per hover move.
- Ruling (plan review 4): there is no per-edit pattern revision (the roll history's revision bumps only on loads and rolls), so the body computes `wantedCursor = BrushCursor.forHover(info: hoverPoint.flatMap { hit($0).1 }, assigning:)` and `.onChange(of: wantedCursor)` calls `updateCursor()`; reading the pattern and `engine.paging` in `hit` makes Observation re-run the body on any pattern edit, undo or page change under a still pointer — cost if wrong: a stale cursor until the next move.
- Ruling (plan review 5): `KnobDrag.apply(_ output: Output, setValue: (Double) -> Void, setAmount: (Double) -> Void)` is the only path from a drag output to a write; KnobView calls it, and the test asserts `setValue` is never called during an Option-drag of a bound knob — cost if wrong: none.
- Ruling (plan review 6): an engine swap does not clear bindings, and `resolveSynthSlots` re-resolves a same-key synth binding onto the new engine, where it drives the new engine's knob of that key (the halo lookup matches by key too). So that binding is the knob's binding and Option-drag edits it, matching the halo; a binding whose key the new engine lacks has no knob to drag. Test `sameKeyBindingAfterSwapIsEdited` pins this — cost if wrong: a binding that the user sees as the knob's halo would be skipped.

## Review Focus

1. A knob value written during an Option-drag (the Done-when breaks silently if `KnobView` writes `value` once before routing to the amount): test `optionDragOnBoundKnobNeverOutputsValue` in Task 3.
2. Phase rows: the cursor must follow the source pattern (`brushState`), not the displayed shifted hit: the cell table in Task 2 includes a Phase row.
3. Past-end cells and a shortened track: no brush cursor, exactly where the gesture ignores a press: Task 2 table includes past-end cells.
4. Two LFOs bound to one knob: LFO 1 (lowest) is edited and LFO 3's amount is untouched: `lowestLFOWins` in Task 3.
5. Unit table drift: a param added to an engine without a unit, or a stale unit key after a rename: `everyParamHasAUnit` in Task 1 checks key-set equality both ways.

---

### Task 1: D1 unit readouts on engine knobs

**Files:**
- Create: `Sources/GroovyBox/Models/ParamUnit.swift` (`ParamUnit`, `KnobReadout`, the `SynthEngine.paramReadout` extension)
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift` (protocol requirement `var paramUnits: [String: ParamUnit] { get }`, no default)
- Modify: every engine in `Sources/GroovyBox/SynthEngines/` (15 registered + `QuindarTone.swift`): add `let paramUnits` next to `paramRanges`
- Modify: `Tests/GroovyBoxTests/Support/UnstreamedTestEngine.swift` (add `paramUnits` covering its keys)
- Modify: `Sources/GroovyBox/Views/KnobView.swift` (`resolvedValueLabel` calls `KnobReadout.format`; no behaviour change)
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift` (`soundKnob`: `displayLabel` from `paramReadout`, `accessibilityUsesDisplayLabel: true`)
- Modify: `Sources/GroovyBox/Manual/Pages/SoundPage.swift` (line "The number under each knob ... Times are in seconds and frequencies in hertz")
- Test: `Tests/GroovyBoxTests/ParamUnitTests.swift`
- Run `xcodegen generate`, commit `GroovyBox.xcodeproj`.

**Interfaces:**
- Produces:
  - `enum ParamUnit: Equatable, Sendable { case hz, ms, seconds, percent, percentFine, multiplier, count, semitones, tune, number, choice }`
  - `enum KnobReadout { static func format(_ scaled: Double, unit: String?) -> String }` — the exact body of today's `KnobView.resolvedValueLabel` after scaling.
  - `extension ParamUnit { func readout(_ value: Double, range: ClosedRange<Double>, labels: [String]?) -> String }`
  - `extension SynthEngine { func paramReadout(_ key: String, value: Double) -> String? }` — nil when the key has no unit.

Format per case (value is the stored param value):

| case | readout |
|---|---|
| `.hz` | `format(v, "Hz")` |
| `.ms` | `format(v, "ms")` |
| `.seconds` | v < 1: `format(v * 1000, "ms")`; else `String(format: "%.2fs", v)` |
| `.percent` | `format(v * 100, "%")` |
| `.percentFine` | `String(format: "%.2f%%", v * 100)` |
| `.multiplier` | `format(v, "x")` |
| `.count` | `"\(Int(v))"` |
| `.semitones` | `String(format: "%.1f st", v)` |
| `.tune` | `TuneFormat.label(v)` |
| `.number` | `format(v, nil)` |
| `.choice` | `labels[Int(v) - Int(range.lowerBound)]`, or `"\(Int(v))"` when out of range or no labels |

Unit table (s = `.seconds`, % = `.percent`, x = `.multiplier`, n = `.count`, ch = `.choice`; `opN_*` means every operator):

- PitchSweepDrum: asym %, body_decay s, body_freq hz, click_decay s, click_level %, click_tone hz, drive x, hp_freq hz, pitch_drop x, pitch_time s, sub_level %, tone_fold %.
- DualOscNoise: body_decay s, body_freq hz, body_level %, coupling %, drive x, fold_amt %, head_decay s, head_freq hz, head_freq2 hz, head_ring %, head_wire %, wire_decay s, wire_ring %, wire_tone hz.
- MetallicPartials: base_freq hz, decay s, drive x, inharmonicity %, noise_color %, plate_shimmer %, tone_partials ch.
- LayeredTransient: air_color %, air_decay s, air_level %, air_start ms, body_layers n, body_level %, body_spread ms, drive x, fold_amt %, smack_level %, tone_decay s, tone_freq hz, tone_level %.
- KarplusStrong: asym %, bend_time s, body_decay s, drive x, harmonics %, ks_bend semitones, ks_brightness %, ks_loop_drive %, ks_ring s, ks_tune tune, lp_cutoff hz, sub_decay s, sub_level %, sub_octave ch.
- Modal: body_decay s, body_inharm %, body_modes n, body_spread number, body_tune tune, drive x, hp_freq hz, strike_decay s, strike_freq hz, strike_level %.
- FM2Op: fm_algo ch, fm_attack s, fm_drive x, fm_hp hz, fm_tune tune, opN_decay s, opN_freq x, opN_level %, opN_wave ch, op2_feedback %.
- FM4Op: fm_algo ch, fm_drive x, fm_hp hz, fm_tune tune, opN_attack s, opN_decay s, opN_feedback %, opN_freq x, opN_level %, opN_wave ch.
- Waveguide: wg_body %, wg_brightness %, wg_damping percentFine, wg_detune %, wg_drive x, wg_excite ch, wg_excite_time s, wg_hp hz, wg_mix %, wg_nonlin %, wg_position %, wg_scatter %, wg_tune tune.
- VOSIM: vo_body_decay s, vo_brightness %, vo_density %, vo_drive x, vo_f2_level %, vo_formant1 hz, vo_formant2 hz, vo_hp hz, vo_noise %, vo_pulse_decay %, vo_pulses n, vo_tune tune.
- Pulsar: pu_body_decay s, pu_brightness %, pu_drive x, pu_duty %, pu_formant hz, pu_formant_mix %, pu_hp hz, pu_mask_rate hz, pu_masking %, pu_noise %, pu_shape ch, pu_tune tune, pu_width x.
- Stochastic: st_body_decay s, st_chaos %, st_crush %, st_density hz, st_dist ch, st_drive x, st_fold %, st_hp hz, st_interp ch, st_res_freq hz, st_resonance %, st_step x, st_walk %.
- PhaseDist: pd_body_decay s, pd_brightness %, pd_detune %, pd_dist1 %, pd_dist2 %, pd_dist_decay s, pd_drive x, pd_hp hz, pd_line2_level %, pd_res_freq x, pd_ring %, pd_tune tune, pd_wave1 ch, pd_wave2 ch.
- Scanned: sc_body_decay s, sc_brightness %, sc_damping percentFine, sc_drive x, sc_hp hz, sc_masses n, sc_nonlin %, sc_shape ch, sc_sim_speed x, sc_stiffness %, sc_strike %, sc_strike_pos %, sc_tune tune.
- QuindarTone: tone_freq hz, tone_duration s, tone_level %, noise_level %, noise_color %, bw_lf_cut hz, bw_hf_cut hz, distort %, hum_level %, hum_freq hz.

- [ ] **Step 1: Write the failing tests** in `ParamUnitTests.swift` (`@Suite("ParamUnit")`):

```swift
@Test func everyParamHasAUnit() {
    for e in SynthEngines.all + SynthEngines.hidden {
        #expect(Set(e.paramUnits.keys) == Set(e.paramRanges.keys), "\(e.name)")
        for (key, unit) in e.paramUnits {
            #expect((unit == .choice) == (e.discreteParams[key] != nil), "\(e.name).\(key)")
            let r = e.paramRanges[key]!
            for v in [r.lowerBound, r.upperBound, e.defaultParams[key] ?? r.lowerBound] {
                let s = e.paramReadout(key, value: v)
                #expect(s?.isEmpty == false, "\(e.name).\(key)")
            }
        }
    }
}
@Test func formats() {
    #expect(ParamUnit.seconds.readout(0.12, range: 0...1, labels: nil) == "120ms")
    #expect(ParamUnit.seconds.readout(0.002, range: 0...1, labels: nil) == "2.00ms")
    #expect(ParamUnit.seconds.readout(1.5, range: 0...8, labels: nil) == "1.50s")
    #expect(ParamUnit.hz.readout(250, range: 0...1000, labels: nil) == "250Hz")
    #expect(ParamUnit.hz.readout(1200, range: 0...8000, labels: nil) == "1.2kHz")
    #expect(ParamUnit.ms.readout(8, range: 1...80, labels: nil) == "8.00ms")
    #expect(ParamUnit.percent.readout(0.45, range: 0...1, labels: nil) == "45.0%")
    #expect(ParamUnit.percentFine.readout(0.9999, range: 0.99...0.9999, labels: nil) == "99.99%")
    #expect(ParamUnit.multiplier.readout(2.5, range: 0.5...11, labels: nil) == "2.50x")
    #expect(ParamUnit.count.readout(4.9, range: 1...16, labels: nil) == "4")
    #expect(ParamUnit.semitones.readout(12, range: 0...24, labels: nil) == "12.0 st")
    #expect(ParamUnit.tune.readout(1, range: -12...12, labels: nil) == "+1.0 st")
    #expect(ParamUnit.number.readout(2, range: 1...3, labels: nil) == "2.00")
    #expect(ParamUnit.choice.readout(3, range: 1...4, labels: ["A","B","C","D"]) == "C")
    #expect(ParamUnit.choice.readout(9, range: 1...4, labels: ["A","B","C","D"]) == "9")
}
@Test func engineAwareKeys() {
    #expect(LayeredTransient().paramUnits["body_spread"] == .ms)
    #expect(ModalEngine().paramUnits["body_spread"] == .number)
}
@Test func fxFormatterUnchanged() {
    #expect(KnobReadout.format(45, unit: "%") == "45.0%")
    #expect(KnobReadout.format(1234, unit: "Hz") == "1.2kHz")
    #expect(KnobReadout.format(250, unit: "ms") == "250ms")
    #expect(KnobReadout.format(-3, unit: "dB") == "-3.00dB")
}
```

- [ ] **Step 2: Run** `swift test --filter ParamUnitTests` — Expected: compile failure (`ParamUnit` undefined).
- [ ] **Step 3: Implement** `ParamUnit.swift` per the Interfaces and format table; add the protocol requirement; add every engine's `paramUnits` per the unit table (and the test engine's); switch `KnobView.resolvedValueLabel` to `KnobReadout.format(value * valueScale, unit: unit)` when `displayLabel` is nil.
- [ ] **Step 4: Wire `SoundEditor.soundKnob`:** `displayLabel: trackEngine?.paramReadout(key, value: currentValue)` where `trackEngine` is `patternView.pending.tracks[i].engine` for this track (do not use `pendingEngine`, which is nil without a `SequencerEngine`); `accessibilityUsesDisplayLabel: true`. `TuneFormat` stays (now reached via `.tune`).
- [ ] **Step 5: Manual:** in `SoundPage.swift`, replace "Times are in seconds and frequencies in hertz (Hz)." with: "It carries its unit: Hz for frequencies, ms or s for times, % for levels and amounts, x for multipliers such as DRIVE, st for semitones; a count, such as the number of modes, is a plain number."
- [ ] **Step 6: Run** `xcodegen generate && swift build && swift test` — Expected: all pass (manual tests included).
- [ ] **Step 7: Commit** `feat: unit readouts on engine knobs` (source, tests, manual page, `GroovyBox.xcodeproj`).

### Task 2: D2 brush cursor over the step grid

**Files:**
- Create: `Sources/GroovyBox/Sequencer/BrushCursor.swift` (pure model)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (add `stepCellInfo(track:step:) -> StepCellInfo?`, moved from `SequencerGrid.hit`)
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift` (`hit` uses `stepCellInfo`; `onContinuousHover`; cursor images; re-evaluate at release)
- Modify: `Sources/GroovyBox/Manual/Pages/GridPage.swift` (the **Drag** to paint bullet)
- Test: `Tests/GroovyBoxTests/BrushCursorTests.swift`
- Run `xcodegen generate`, commit `GroovyBox.xcodeproj`.

**Interfaces:**
- Consumes: `StepCellInfo`, `StepGesture` (`Sequencer/StepGesture.swift`), `GridCell`.
- Produces:
  - `extension PatternView { func stepCellInfo(track: String, step: Int) -> StepCellInfo? }` — nil when `step >= length(for: track)`; otherwise exactly the fields `SequencerGrid.hit` builds today (`brushOn`, `playsHit`, `units`, `held`).
  - `enum BrushCursor: Equatable { case pencil, eraser, none; static func forHover(info: StepCellInfo?, assigning: Bool) -> BrushCursor }` — `.none` when `assigning` or `info == nil`; `.eraser` when `info.brushOn`; else `.pencil`.

- [ ] **Step 1: Write the failing tests** (`@Suite("BrushCursor")`):
  - `cursorMatchesBrush`: build a `PatternView` with kick Manual (steps 0 and 4 on), snare Euclidean (3 of 16), hat Phase (source with steps 0, 2 on, offset 1; set up as in `PatternViewBrushTests`), and `setLength(12, for: "clap")`. For every track in `Const.tracks` and every step 0..<16, with `info = pv.stepCellInfo(track:step:)` and `cell = GridCell(row: rowIndex, step: step)`:
    - `var g = StepGesture(); let p = g.press(cell: cell, info: info, at: .zero, time: 0, shift: false)`;
    - `let m = g.move(to: cell, at: CGPoint(x: 0, y: 10), time: 0.05)` (beyond `moveTolerance`, before `holdTime`);
    - `paints = (p + m).contains { if case .brush(_, true) = $0 { true } else { false } }`, `erases` likewise with `false`;
    - `#expect(BrushCursor.forHover(info: info, assigning: false) == (paints ? .pencil : erases ? .eraser : .none))`, and `#expect(!(paints && erases))`.
    - Also assert the fixture covers every case: at least one `.pencil`, one `.eraser` on the Phase row's source step, and `.none` for clap steps 12...15.
  - `noCursorWhileAssigning`: `forHover(info: StepCellInfo(brushOn: false, playsHit: false, units: 100), assigning: true) == .none`.
  - `stepCellInfoMatchesGrid`: for kick step 4 with velocity set, `stepCellInfo` returns `brushOn == true`, `playsHit == true`, `units` equal to `Velocity.units(Float(pv.velocity(track: "kick", step: 4)))`; past the end returns nil.
- [ ] **Step 2: Run** `swift test --filter BrushCursorTests` — Expected: compile failure.
- [ ] **Step 3: Implement** `BrushCursor.swift` and `PatternView.stepCellInfo`; make `SequencerGrid.hit` call it (behaviour unchanged; `StepGestureTests` still pass).
- [ ] **Step 4: Wire the grid.** In `SequencerGrid`: `@State private var hoverPoint: CGPoint?`. On the outer `VStack`, `.onContinuousHover(coordinateSpace: .named(Self.coordinateSpaceName))`: `.active(p)` stores `hoverPoint` and calls `updateCursor()` (every event); `.ended` clears `hoverPoint` and sets the arrow. `updateCursor()` computes `BrushCursor.forHover(info: hoverPoint.flatMap { hit($0).1 }, assigning: engine.modAssign.isAssigning)` and calls `.set()` on the matching cursor (`NSCursor.arrow` for `.none`) every time. In the body, `let wantedCursor = ...` (same expression) with `.onChange(of: wantedCursor) { updateCursor() }` (plan review 4). In `onEnded`, after `resetGesture()`: `hoverPoint = value.location; updateCursor()`. `.onDisappear` and `.onChange(of: engine.modAssign.isAssigning)` (when it becomes true) set `NSCursor.arrow`. Comment at `updateCursor()`: `// The cursor ignores held steps and Shift: it shows what a plain press does.` Cursor images: a `private extension NSCursor` (in `SequencerGrid.swift`) with two `static let` cursors built per the ruling (SF Symbols `pencil` / `eraser`, 16 pt, black over a 1 pt white outline, 20x20, hotspot `NSPoint(x: 2, y: 18)`).
- [ ] **Step 5: Manual:** in `GridPage.swift`, append to the **Drag** to paint bullet: "Over the grid the pointer shows a pencil where a press would paint and an eraser where it would erase."
- [ ] **Step 6: Run** `xcodegen generate && swift build && swift test` — Expected: all pass.
- [ ] **Step 7: Commit** `feat: pencil and eraser cursor over the step grid`.

### Task 3: D3 Option-drag on a bound knob edits the LFO amount

**Files:**
- Create: `Sources/GroovyBox/Models/KnobDrag.swift` (`KnobDrag`, `LFOAmountEdit`)
- Modify: `Sources/GroovyBox/Views/KnobView.swift` (drag gesture routes through `KnobDrag`; reads the environment action)
- Modify: `Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift` (`KnobAmountDragAction`, its `EnvironmentKey`, injection outside assign mode, the tag overlay while Option-dragging)
- Modify: `Sources/GroovyBox/Manual/Pages/LFORoutingPage.swift`, `Sources/GroovyBox/Manual/Pages/KeyboardShortcutsPage.swift`
- Test: `Tests/GroovyBoxTests/KnobDragTests.swift`
- Run `xcodegen generate`, commit `GroovyBox.xcodeproj`.

**Interfaces:**
- Consumes: `AssignAmountDrag.amount(start:translationY:sensitivity:)` (Models/AssignAmountDrag.swift), `LFO`, `LFOBinding`, `LFOTarget` (DSP/LFO.swift; `==` ignores `synthSlot`).
- Produces:
  - `enum LFOAmountEdit`:
    - `static func binding(for target: LFOTarget, in lfos: [LFO]) -> (lfo: Int, binding: Int)?` — the lowest LFO index with a binding whose `target == target`, and that LFO's first such binding.
    - `@MainActor static func setAmount(_ amount: Double, target: LFOTarget, in lfos: [LFO]) -> Bool` — re-finds the binding, copies it, sets `amount` only, writes it back with one array write; false when unbound.
  - `struct KnobDrag` (pure):
    - `enum Output: Equatable { case value(norm: Double), amount(Double) }`
    - `init(startNorm: Double, option: Bool, amountStart: Double?)` — amount mode iff `option && amountStart != nil`.
    - `var editsAmount: Bool`
    - `static func apply(_ output: Output, setValue: (Double) -> Void, setAmount: (Double) -> Void)` — `.value(n)` calls only `setValue(n)`, `.amount(a)` only `setAmount(a)`; KnobView's only path from a drag output to a write.
    - `func output(translationY: Double, sensitivity: Double) -> Output` — knob mode: `.value(norm: clamp(startNorm - translationY / (200 * sensitivity), 0...1))` (today's KnobView maths; detents snapping stays in KnobView); amount mode: `.amount(AssignAmountDrag.amount(start: amountStart!, translationY:, sensitivity:))`.
  - `struct KnobAmountDragAction { let begin: @MainActor () -> Double?; let change: @MainActor (Double) -> Void; let end: @MainActor () -> Void }` with `EnvironmentValues.knobAmountDrag: KnobAmountDragAction?` (default nil; `EnvironmentKey` pattern as in `Theme.swift`).

- [ ] **Step 1: Write the failing tests** (`@Suite("KnobDrag")`, `@MainActor` where engines are used):
  - `plainDragMovesKnob`: `KnobDrag(startNorm: 0.5, option: false, amountStart: 0.2).output(translationY: -20, sensitivity: 1)` is `.value(norm:)` within 1e-9 of 0.6.
  - `optionDragOnBoundKnobNeverOutputsValue`: `KnobDrag(startNorm: 0.5, option: true, amountStart: 0.2)`; for `y` in `[-400, -20, 0, 20, 400]`, the output is `.amount`; at `-20` it is `.amount(a)` with `abs(a - 0.3) < 1e-9`; at `-400` exactly `.amount(1)`. Compare doubles with a 1e-9 tolerance throughout this suite (0.2 + 0.1 is not 0.3).
  - `optionDragOnUnboundKnobMovesKnob`: `option: true, amountStart: nil` gives `.value`.
  - `lowestLFOWins`: `SequencerEngine()`; target `LFOTarget(trackIndex: 0, kind: .synth, param: "body_freq")`; append a binding with amount 0.5 to `lfos[2]`, then 0.3 to `lfos[0]`; `binding(for:in:)` returns `(0, 0)`; `setAmount(-0.4, ...)` is true; `lfos[0].bindings[0].amount == -0.4`, `lfos[2].bindings[0].amount == 0.5`.
  - `amountOnlyNotEnabledOrKnob` (the Done-when): engine with `lfos[1]` bound to `LFOTarget(trackIndex: 2, kind: .filterFreq)` amount 0.15 and `enabled = false`; record `engine.patternView.trackFX(Const.tracks[2]).filterFreq` (use the field `ModTarget.filterFreq` edits) and the track's synth params; drive the model as the view does: `let d = KnobDrag(startNorm: 0.5, option: true, amountStart: LFOAmountEdit.binding(...).map { engine.lfos[$0.lfo].bindings[$0.binding].amount })`, `if case .amount(let a) = d.output(translationY: -40, sensitivity: 1) { _ = LFOAmountEdit.setAmount(a, target:, in: engine.lfos) }`; expect amount within 1e-9 of `0.35`, `enabled == false`, FX value and params unchanged.
  - `applyNeverSetsValueOnOptionDrag`: with `KnobDrag(startNorm: 0.5, option: true, amountStart: 0.2)`, for `y` in `[-400, -20, 0, 20, 400]` call `KnobDrag.apply(d.output(translationY: y, sensitivity: 1), setValue: { _ in valueCalls += 1 }, setAmount: { _ in amountCalls += 1 })`; expect `valueCalls == 0`, `amountCalls == 5`. Mirror for `option: false`: `amountCalls == 0`, `valueCalls == 5`.
  - `sameKeyBindingAfterSwapIsEdited`: bind `lfos[0]` to `LFOTarget(trackIndex: 0, kind: .synth, param: "body_decay")` while track 0 runs PitchSweepDrum, `resolveSynthSlots()`; `engine.patternView.setEngine(track: Const.tracks[0], engine: ModalEngine())`, `resolveSynthSlots()`; the binding's `synthEngine` is Modal's `streamKind`; `LFOAmountEdit.binding(for: LFOTarget(trackIndex: 0, kind: .synth, param: "body_decay"), in:)` returns `(0, 0)` and `setAmount(0.5, ...)` sets it; `binding(for:)` with `param: "click_decay"` (absent from Modal, no knob) returns nil.
  - `unboundSetAmountFails`: `setAmount` on a target with no binding returns false and changes no LFO.
- [ ] **Step 2: Run** `swift test --filter KnobDragTests` — Expected: compile failure.
- [ ] **Step 3: Implement** `KnobDrag.swift`.
- [ ] **Step 4: Wire KnobView.** Replace `dragStartValue: Double?` with `@State private var drag: KnobDrag?` and read `@Environment(\.knobAmountDrag)`. On the first `onChanged`: `let option = NSEvent.modifierFlags.contains(.option)`; `amountStart = option ? knobAmountDrag?.begin() : nil`; build `KnobDrag`; call `onEditingChanged?(true)` only when `!drag.editsAmount`. Each change: `KnobDrag.apply(drag.output(...), setValue: { value = denormalize(Self.snapped(norm: $0, detents: detents)) }, setAmount: { knobAmountDrag?.change($0) })`. `onEnded`: amount mode -> `knobAmountDrag?.end()`, else `onEditingChanged?(false)`; `drag = nil`.
- [ ] **Step 5: Wire AssignableTargetModifier.** Add `@State private var optionDrag: (lfo: Int, amount: Double)?`. When `enabled && !engine.modAssign.isAssigning`, apply `.environment(\.knobAmountDrag, KnobAmountDragAction(...))` to `content`: `begin` looks up `LFOAmountEdit.binding(for: target, in: engine.lfos)`, stores `optionDrag = (lfo, amount)` and returns the amount (nil when unbound, storing nothing); `change(a)` calls `LFOAmountEdit.setAmount(a, target:, in: engine.lfos)` and on true updates `optionDrag.amount`, on false clears `optionDrag`; `end` clears `optionDrag`. In the existing `.topTrailing` overlay, also show the tag when `optionDrag != nil` (not assigning): "LFO \(lfo + 1)" capsule plus `String(format: "%+.2f", amount)`, same styling as the assign-mode tag (factor the tag into one private view used by both). Clear `optionDrag` in the existing `onChange(of: active)` reset.
- [ ] **Step 6: Manual.** `LFORoutingPage.swift`, after the paragraph on dragging a green-ringed knob (line ~29): "Outside assign mode, hold Option and drag a knob that an LFO drives to change that LFO's amount without moving the knob; a small tag shows the LFO and the amount while you drag. When several LFOs drive the knob, the lowest-numbered one changes. Like other LFO edits, this is not in the undo history." `KeyboardShortcutsPage.swift`, Knobs table: row `| Option-drag | Change the amount of the lowest-numbered LFO driving the knob, without moving the knob |`.
- [ ] **Step 7: Run** `xcodegen generate && swift build && swift test` — Expected: all pass (`KnobDragSensitivityTests`, `KnobKeyboardTests`, `AssignAmountDragTests` unchanged).
- [ ] **Step 8: Commit** `feat: Option-drag a bound knob to edit its LFO amount`.

### Task 4: Docs, release note, gate

**Files:**
- Modify: `Sources/GroovyBox/Models/ReleaseNotes.swift` (the DRAFT 0.8.0 (3) entry, `new`, append one line)
- Modify: `docs/UI_GUIDELINES.md` (knob readout section; grid gesture section near "Velocity mode"; "Assign-mode amount drag" section)

- [ ] **Step 1: Release note** (append to `new`): `"Sound knobs show their units (Hz, ms, %, x for multipliers, st for semitones). Over the grid the pointer shows a pencil where a press paints and an eraser where it erases. Hold Option and drag a knob an LFO drives to change that LFO's amount without moving the knob."`
- [ ] **Step 2: UI_GUIDELINES:** three bullets — engine knob readouts come from `SynthEngine.paramUnits` via `paramReadout` (declare a unit for every new param; percent for abstract 0..1, "x" for multipliers, plain counts); the brush cursor follows `BrushCursor.forHover` on the same `PatternView.stepCellInfo` the gesture uses; Option-drag on a bound `KnobView` edits the lowest-numbered LFO's amount through `\.knobAmountDrag`, with the assign-mode tag as readout, never moving the knob.
- [ ] **Step 3: Run** `swift test` then the `groovy-verify` skill — Expected: green (build, full suite, `AudioThreadSafetyTests`, Xcode project sync, emoji scan; no DSP change, so no release benchmark).
- [ ] **Step 4: Commit** `docs: release note and UI guidelines for small features`.
