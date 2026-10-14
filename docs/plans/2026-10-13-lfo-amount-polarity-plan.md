# LFO amount and polarity Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Each LFO binding gets a signed amount, and each LFO a bipolar / unipolar switch. A new binding then modulates a modest range around or from the knob position, not the whole parameter. The amount is set by dragging on the knob in assign mode.

**Architecture:**
- `LFOBinding.depth` becomes a signed `amount`, and `LFO` gains `polarity`.
- One contribution function, `LFOPolarity.contribution(output:amount:)`, replaces `output * depth` in `accumulateLFOs`. That function feeds the live callback and export alike, so FX, mix and synth (C++) targets all follow without C++ changes.
- The knob's range band switches from a symmetric `range` to `reachDown` / `reachUp`.
- The assign-mode capture layer gains a drag that binds the target and sets its amount.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing.

**Spec:** `docs/plans/2026-10-13-lfo-amount-polarity-design.md`

## Global Constraints

- **Amount:** signed, in normalised knob space, clamped to -1...+1. A new binding gets +0.15.
- **Polarity:** per LFO, `.bipolar` (default) or `.unipolar`.
- **Math:** bipolar `o * a`; unipolar `(o + 1) / 2 * a`, with `o` the LFO output in -1...+1. Clamping stays in `ModTarget.modulated` / `gdsp::modulated`.
- **Decoding stays tolerant:** `amount` falls back to the old `depth` key, then to 0.15; `polarity` falls back to `.bipolar`. Encoding writes `amount` and `polarity` only.
- **Drag sensitivity:** `200 * Preferences.shared.knobDragSensitivity.multiplier` points per 1.0 of amount; up is positive.
- **Audio thread:** no allocation or locks. `polarity` is read like `shape`, as a single aligned property read.
- **Copy and style:** "Polytope" in UI text, "GroovyBox" in code. No emojis. UI follows `docs/UI_GUIDELINES.md`: semantic colours, `GroovyTheme.mono()` fonts.
- **Commits:** prefixes `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, with the first line under 70 characters, and end with:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`.
- **Branch:** work on `feat/lfo-amount-polarity`. Never push.
- **Testing commands:**
  - `swift test --filter <TypeName>`. Filters match type and function names, not `@Suite` display names.
  - Run the full `swift test` before each commit.
  - Xcode check: `xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug build`.

## Review Focus

1. **Several LFOs with different polarities on one knob.** The sound sums their contributions, and the band shows the combined reach on each side. Test in Task 2.
2. **Unipolar with sample-and-hold or square.** The value must stay within knob ... knob + amount for every shape. Test in Task 1.
3. **Dragging when the LFO already has 4 bindings.** A drag on an unbound target binds nothing and leaves assign mode, as a click does. Test in Task 3.
4. **Dragging the amount back to exactly 0.** The binding stays, is inactive, and the knob still shows "bound". Test in Task 3.
5. **A session saved before this change** (`depth` key, no `polarity`) loads with that depth as the amount and as bipolar. Test in Task 1.

---

## File Structure

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` (modify) | `LFOPolarity`, `LFOBinding.amount` and its Codable, `LFO.polarity`. |
| `Sources/GroovyBox/Models/GroovyPreset.swift` (modify) | `LFOPersistedConfig.polarity`. |
| `Sources/GroovyBox/Models/SessionPersistence.swift`, `Sequencer/SequencerEngine.swift` (modify) | Save and apply polarity. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (modify) | `accumulateLFOs` uses the contribution function. |
| `Sources/GroovyBox/Models/ModulationMonitorState.swift`, `Views/FX/FXControls.swift`, `Views/KnobView.swift` (modify) | Reach down / up and the band. |
| `Sources/GroovyBox/Models/AssignAmountDrag.swift` (create) | Pure drag-to-amount mapping. |
| `Sources/GroovyBox/Models/ModulationAssignState.swift`, `Views/Routing/AssignableTargetModifier.swift` (modify) | Drag binds and sets the amount. |
| `Sources/GroovyBox/Views/Routing/LFODetailView.swift` (modify) | Signed amount slider, BI / UNI switch. |
| Tests (create / modify) | `LFOAmountPolarityTests.swift`, `ModulationReachTests.swift`, `AssignAmountDragTests.swift`, plus `depth` to `amount` updates in existing tests. |

---

### Task 1: Amount and polarity in the model, math and persistence

**Files:**
- Modify:
  - `Sources/GroovyBox/DSP/LFO.swift`
  - `Sources/GroovyBox/Models/GroovyPreset.swift`
  - `Sources/GroovyBox/Models/SessionPersistence.swift`
  - `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`persistedLFOConfigs`)
  - `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (`accumulateLFOs`)
  - `Sources/GroovyBox/Models/ModulationAssignState.swift` (default amount)
  - every existing test that uses `depth`: run `grep -rn "depth" Tests/GroovyBoxTests Tests/GroovyBoxBench | grep -i "lfo\|binding"`. Known files: LFOTests, ModulationAssignStateTests, SessionPersistenceTests, PipelineTests, ModOffsetTableTests, ModulationMonitorStateTests, SynthTargetTests, StreamedExportTests, ModTargetTests, SoundPresetTests, KnobHaloTests, StreamingBenchmarkTests.
- Create: `Tests/GroovyBoxTests/LFOAmountPolarityTests.swift`

**Interfaces:**
- Produces:
  - `enum LFOPolarity: String, CaseIterable, Codable, Sendable { case bipolar, unipolar }`
    - `func contribution(output: Double, amount: Double) -> Double`
    - `var displayName: String`, which returns "BI" / "UNI"
  - `LFOBinding.amount: Double` (signed, default `LFOBinding.defaultAmount = 0.15`). It replaces `depth`.
  - `LFO.polarity: LFOPolarity`, default `.bipolar`.
  - `LFOPersistedConfig.polarity: LFOPolarity?`.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/LFOAmountPolarityTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO amount and polarity")
struct LFOAmountPolarityTests {

    @Test("bipolar swings both ways around the knob")
    func bipolar() {
        let p = LFOPolarity.bipolar
        #expect(p.contribution(output: 1, amount: 0.3) == 0.3)
        #expect(p.contribution(output: -1, amount: 0.3) == -0.3)
        #expect(p.contribution(output: 0, amount: 0.3) == 0)
    }

    @Test("unipolar goes from the knob to knob + amount, either sign")
    func unipolar() {
        let p = LFOPolarity.unipolar
        #expect(p.contribution(output: -1, amount: 0.3) == 0)
        #expect(p.contribution(output: 1, amount: 0.3) == 0.3)
        #expect(p.contribution(output: 0, amount: 0.3) == 0.15)
        #expect(p.contribution(output: 1, amount: -0.3) == -0.3)
        #expect(p.contribution(output: -1, amount: -0.3) == 0)
    }

    @Test("unipolar stays on one side of the knob for every shape", arguments: LFOShape.allCases)
    func unipolarEveryShape(shape: LFOShape) {
        for amount in [0.4, -0.4] {
            let lfo = LFO(enabled: true, rateHz: 7, shape: shape)
            lfo.polarity = .unipolar
            lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: amount)]
            let table = ModOffsetTable(trackCount: Const.tracks.count)
            for _ in 0..<2_000 {
                accumulateLFOs(lfos: [lfo], table: table, frameCount: 64, bpm: 120)
                let o = table.offset(track: 0, target: .filterFreq)
                if amount > 0 { #expect(o >= 0 && o <= amount + 1e-12, "\(shape) \(o)") }
                else { #expect(o <= 0 && o >= amount - 1e-12, "\(shape) \(o)") }
            }
        }
    }

    @Test("a new binding defaults to +0.15")
    func defaultAmount() {
        #expect(LFOBinding(target: LFOTarget(trackIndex: 0, kind: .gain)).amount == 0.15)
        #expect(LFOBinding.defaultAmount == 0.15)
    }

    @Test("amount and polarity round-trip; the old depth key still decodes")
    func persistence() throws {
        let b = LFOBinding(target: LFOTarget(trackIndex: 2, kind: .filterRes), amount: -0.4)
        let back = try JSONDecoder().decode(LFOBinding.self, from: JSONEncoder().encode(b))
        #expect(back.amount == -0.4 && back.target == b.target)
        let json = String(data: try JSONEncoder().encode(b), encoding: .utf8)!
        #expect(json.contains("\"amount\"") && !json.contains("\"depth\""))

        let legacy = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":1,"kind":"filterFreq"},"depth":0.8}"#
        #expect(try JSONDecoder().decode(LFOBinding.self, from: Data(legacy.utf8)).amount == 0.8)
        let bare = #"{"target":{"trackIndex":1,"kind":"filterFreq"}}"#
        #expect(try JSONDecoder().decode(LFOBinding.self, from: Data(bare.utf8)).amount == 0.15)

        let cfg = #"{"enabled":true,"rateHz":1,"shape":"sine","bindings":[]}"#
        #expect(try JSONDecoder().decode(LFOPersistedConfig.self, from: Data(cfg.utf8)).polarity == nil)
    }

    @Test("polarity survives a preset round trip into a fresh engine")
    @MainActor
    func presetRoundTrip() throws {
        let engine = SequencerEngine()
        engine.lfos[1].polarity = .unipolar
        engine.lfos[1].bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .gain), amount: 0.25)]
        let preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
        let back = try GroovyPreset.decode(from: preset.encode())
        let other = SequencerEngine()
        SessionPersistence.applyLFOs(from: back, to: other)
        #expect(other.lfos[1].polarity == .unipolar)
        #expect(other.lfos[0].polarity == .bipolar)
        #expect(other.lfos[1].bindings.first?.amount == 0.25)
    }
}
```

In `PipelineTests`, extend `renderTrackZero` with `amount: Double = 1` and `polarity: LFOPolarity = .bipolar` parameters, used for the binding and `lfos[0].polarity`. Add:

```swift
    @Test("Unipolar gain binding at LFO -1 leaves the level at the knob")
    func unipolarGainStaysAtKnob() {
        let cache = Self.kickCache(Self.kickPattern())
        let unbound = Self.renderTrackZero(binding: nil, cache: cache)
        let uni = Self.renderTrackZero(binding: .gain, cache: cache, amount: 1, polarity: .unipolar)
        let bi = Self.renderTrackZero(binding: .gain, cache: cache, amount: 1, polarity: .bipolar)
        #expect(Self.relativeDifference(uni, unbound) < 1e-9, "unipolar at -1 adds nothing")
        #expect(Self.energy(bi) < 0.9 * Self.energy(unbound), "bipolar at -1 lowers the level")
    }
```

The LFO there is a square held at -1, so unipolar contributes `(−1 + 1) / 2 * 1 = 0`.

In `StreamedExportTests`, add a test that the same synth binding exported with `.unipolar` differs from `.bipolar` (relative difference > 0.05). Follow the existing "synth LFO binding changes the exported streamed audio" test and set `polarity` on its LFO.

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | grep error | head -3`
Expected: compile errors (`LFOPolarity`, `amount`, `polarity` unknown).

- [ ] **Step 3: Model**

In `LFO.swift`, add:

```swift
/// Whether an LFO swings both ways around the knob (bipolar) or only
/// from the knob towards `amount` (unipolar). Per LFO (spec decision).
enum LFOPolarity: String, CaseIterable, Codable, Sendable {
    case bipolar, unipolar

    var displayName: String { self == .bipolar ? "BI" : "UNI" }

    /// Offset in normalised knob space for LFO output `output` (-1...1)
    /// and a signed binding `amount`. Bipolar: knob -|a| ... knob +|a|.
    /// Unipolar: knob ... knob + a (a < 0 goes down from the knob).
    func contribution(output: Double, amount: Double) -> Double {
        switch self {
        case .bipolar: return output * amount
        case .unipolar: return (output + 1) / 2 * amount
        }
    }
}
```

Replace `LFOBinding` with:

```swift
/// One slot in an LFO's destination list. Lists are dynamic (not
/// 4 fixed slots); bindings are appended and removed by index.
/// `Equatable` is id-inclusive: two bindings with the same target and
/// amount but distinct ids compare unequal. Use `target == other.target`
/// for content-only checks.
struct LFOBinding: Codable, Sendable, Identifiable, Equatable {
    /// Amount of a new binding: a modest swing, not the whole range.
    static let defaultAmount = 0.15

    var id: UUID = UUID()
    var target: LFOTarget
    /// Signed reach in normalised knob space, -1...+1. See `LFOPolarity`.
    var amount: Double = LFOBinding.defaultAmount {
        didSet { amount = min(1, max(-1, amount)) }
    }

    init(id: UUID = UUID(), target: LFOTarget, amount: Double = LFOBinding.defaultAmount) {
        self.id = id
        self.target = target
        self.amount = min(1, max(-1, amount))
    }

    private enum CodingKeys: String, CodingKey { case id, target, amount, depth }

    /// Tolerant decode: `amount`, else the pre-2026-10-13 `depth`, else
    /// the default. A missing `id` gets a fresh one.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        target = try c.decode(LFOTarget.self, forKey: .target)
        let a = try c.decodeIfPresent(Double.self, forKey: .amount)
            ?? c.decodeIfPresent(Double.self, forKey: .depth)
            ?? LFOBinding.defaultAmount
        amount = min(1, max(-1, a.isFinite ? a : LFOBinding.defaultAmount))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(target, forKey: .target)
        try c.encode(amount, forKey: .amount)
    }
}
```

In `LFO`, after `phaseOffset`, add:

```swift
    /// Bipolar (both ways around the knob) or unipolar (knob towards
    /// each binding's amount). Read by the audio thread like `shape`.
    var polarity: LFOPolarity = .bipolar
```

- [ ] **Step 4: Persistence**

`GroovyPreset.swift` `LFOPersistedConfig`: add `var polarity: LFOPolarity?` after `phaseOffset`, and in its `init(from:)` add `polarity = try c.decodeIfPresent(LFOPolarity.self, forKey: .polarity)`. `SequencerEngine.persistedLFOConfigs()` passes `polarity: lfo.polarity`. `SessionPersistence.applyLFOs` sets `engine.lfos[i].polarity = config.polarity ?? .bipolar`.

- [ ] **Step 5: Math in the callback**

In `accumulateLFOs`:
- Read `let polarity = lfos[i].polarity` once per LFO, next to `output`.
- Replace the `binding.depth != 0` guard with `binding.amount != 0`.
- Replace both `output * binding.depth` with `polarity.contribution(output: output, amount: binding.amount)`.

In `ModulationAssignState.commit`, replace `LFOBinding(target: target, depth: 0.5)` with `LFOBinding(target: target)` and update its doc comment ("default amount 0.15").

- [ ] **Step 6: Update existing tests**

- Replace every `depth:` argument and `.depth` read on bindings with `amount:` / `.amount`, keeping the value. The one exception is `ModulationAssignStateTests` line ~36, which asserted the old 0.5 default: assert `LFOBinding.defaultAmount`.
- `LFOTests.depthZeroNoOffset` becomes `amountZeroNoOffset`, with the same assertion through `contribution`.
- Tests that relied on depth 0.5 producing a large change must still pass. If one depended on the old 0.5 default via `commit`, set an explicit amount in the test rather than weakening its assertion.

- [ ] **Step 7: Run tests and commit**

Run `swift test --filter LFOAmountPolarityTests`, `--filter PipelineTests`, `--filter StreamedExportTests`, then the full `swift test`.

```bash
git add -A Sources Tests
git commit -m "feat: signed LFO amount and per-LFO polarity"
```

---

### Task 2: Reach down / up and the knob's range band

**Files:**
- Modify:
  - `Sources/GroovyBox/Models/ModulationMonitorState.swift` (`ModulationLookup`)
  - `Sources/GroovyBox/Views/FX/FXControls.swift` (both `modulationLookup` builders)
  - `Sources/GroovyBox/Views/KnobView.swift` (`haloArc`)
  - `Tests/GroovyBoxTests/KnobHaloTests.swift`
- Create: `Tests/GroovyBoxTests/ModulationReachTests.swift`

**Interfaces:**
- Consumes: `LFOPolarity`, `LFOBinding.amount`, `LFO.polarity` (Task 1).
- Produces:
  - `ModulationLookup(offset:bound:reachDown:reachUp:)`, which replaces `range`.
  - `static func ModulationLookup.reach(lfos: [LFO], matching: (LFOBinding) -> Bool) -> (down: Double, up: Double, bound: Bool)`.
  - `static func KnobView.bandBounds(base: Double, reachDown: Double, reachUp: Double) -> (lo: Double, hi: Double)?`, which is nil when there is no reach.

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/ModulationReachTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("Modulation reach")
struct ModulationReachTests {
    static let t = LFOTarget(trackIndex: 0, kind: .filterFreq)

    static func lfo(_ p: LFOPolarity, _ amount: Double, enabled: Bool = true) -> LFO {
        let l = LFO(enabled: enabled)
        l.polarity = p
        l.bindings = [LFOBinding(target: t, amount: amount)]
        return l
    }

    @Test("bipolar reaches both sides by |amount|")
    func bipolar() {
        let r = ModulationLookup.reach(lfos: [Self.lfo(.bipolar, -0.2)]) { $0.target == Self.t }
        #expect(r.down == 0.2 && r.up == 0.2 && r.bound)
    }

    @Test("unipolar reaches one side by the sign of amount")
    func unipolar() {
        let up = ModulationLookup.reach(lfos: [Self.lfo(.unipolar, 0.3)]) { $0.target == Self.t }
        #expect(up.down == 0 && up.up == 0.3)
        let down = ModulationLookup.reach(lfos: [Self.lfo(.unipolar, -0.3)]) { $0.target == Self.t }
        #expect(down.down == 0.3 && down.up == 0)
    }

    @Test("mixed LFOs sum per side; disabled LFOs count as bound but add no reach")
    func mixed() {
        let r = ModulationLookup.reach(lfos: [Self.lfo(.bipolar, 0.1), Self.lfo(.unipolar, 0.3),
                                              Self.lfo(.unipolar, -0.5, enabled: false)]) { $0.target == Self.t }
        #expect(abs(r.down - 0.1) < 1e-12 && abs(r.up - 0.4) < 1e-12 && r.bound)
    }

    @Test("band bounds clamp to the knob range and vanish without reach")
    func band() {
        #expect(KnobView.bandBounds(base: 0.5, reachDown: 0, reachUp: 0) == nil)
        let b = KnobView.bandBounds(base: 0.9, reachDown: 0.2, reachUp: 0.3)!
        #expect(abs(b.lo - 0.7) < 1e-12 && b.hi == 1)
        let u = KnobView.bandBounds(base: 0.4, reachDown: 0, reachUp: 0.2)!
        #expect(u.lo == 0.4 && abs(u.hi - 0.6) < 1e-12)
    }
}
```

In `KnobHaloTests`, replace `range: x` arguments with `reachDown: x, reachUp: x`.

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | grep error | head -3`
Expected: compile errors (`reach`, `bandBounds`, `reachDown` unknown).

- [ ] **Step 3: Implement**

`ModulationLookup`: replace `var range: Double = 0` and its doc comment with:

```swift
    /// How far the enabled bound LFOs can move the knob below and above
    /// its position, in normalised space (see `LFOPolarity`). Drives
    /// the faint range band behind the live halo arc; 0 / 0 = no band.
    var reachDown: Double = 0
    var reachUp: Double = 0

    /// Sum the reach of every binding `matching` on enabled LFOs.
    /// `bound` is true for any match, enabled or not.
    static func reach(lfos: [LFO], matching: (LFOBinding) -> Bool)
        -> (down: Double, up: Double, bound: Bool) {
        var down = 0.0, up = 0.0, bound = false
        for lfo in lfos {
            for b in lfo.bindings where matching(b) {
                bound = true
                guard lfo.enabled else { continue }
                switch lfo.polarity {
                case .bipolar: down += abs(b.amount); up += abs(b.amount)
                case .unipolar: if b.amount >= 0 { up += b.amount } else { down -= b.amount }
                }
            }
        }
        return (down, up, bound)
    }
```

In `FXControls.swift`, rewrite both lookups with `reach`:
- **FX version:** `matching: { $0.target == target }`.
- **Synth version:** keep its current match condition, and keep capturing `slot` from the last matching binding.
- Both return `ModulationLookup(offset: ..., bound: r.bound, reachDown: r.down, reachUp: r.up)`.
- Update the doc comment from `abs(depth)` to "reach (see `ModulationLookup.reach`)".

`KnobView`: add

```swift
    /// Band of the knob's reachable modulation, clamped to 0...1, or nil
    /// when nothing can move it.
    static func bandBounds(base: Double, reachDown: Double, reachUp: Double) -> (lo: Double, hi: Double)? {
        guard reachDown > 0 || reachUp > 0 else { return nil }
        return (max(0, min(1, base - reachDown)), max(0, min(1, base + reachUp)))
    }
```

In `haloArc`, replace the `bandStart` / `bandEnd` / `if lookup.range > 0` logic with `if let b = Self.bandBounds(base: normalizedValue, reachDown: lookup.reachDown, reachUp: lookup.reachUp)`. Draw the band from `0.15 + b.lo * 0.7` to `0.15 + b.hi * 0.7`, and update the doc comment ("spans the reach below and above the knob").

- [ ] **Step 4: Run tests and commit**

Run `swift test --filter ModulationReachTests`, `--filter KnobHaloTests`, then the full suite.

```bash
git add -A Sources Tests
git commit -m "feat: range band shows the LFO reach on each side"
```

---

### Task 3: Drag in assign mode to bind and set the amount

**Files:**
- Create: `Sources/GroovyBox/Models/AssignAmountDrag.swift`, `Tests/GroovyBoxTests/AssignAmountDragTests.swift`
- Modify: `Sources/GroovyBox/Models/ModulationAssignState.swift`, `Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift`
- Test: `Tests/GroovyBoxTests/ModulationAssignStateTests.swift`
- If `AssignAmountDrag.swift` is a new file, run `xcodegen generate` and commit the project.

**Interfaces:**
- Consumes: `LFOBinding.amount`, `LFOBinding.defaultAmount` (Task 1).
- Produces:
  - `enum AssignAmountDrag { static func amount(start: Double, translationY: Double, sensitivity: Double) -> Double }`
  - `ModulationAssignState`:
    - `func amount(for target: LFOTarget, on engine: SequencerEngine) -> Double?`
    - `func setAmount(_ amount: Double, target: LFOTarget, on engine: SequencerEngine) -> Bool`, which returns false when the target is unbound and the LFO is at its cap
    - `func finishDrag()`

- [ ] **Step 1: Write the failing tests**

`Tests/GroovyBoxTests/AssignAmountDragTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("Assign-mode amount drag")
struct AssignAmountDragTests {

    @Test("up is positive at knob sensitivity, clamped to -1...1")
    func mapping() {
        #expect(AssignAmountDrag.amount(start: 0, translationY: -100, sensitivity: 1) == 0.5)
        #expect(AssignAmountDrag.amount(start: 0, translationY: 100, sensitivity: 1) == -0.5)
        #expect(abs(AssignAmountDrag.amount(start: 0.2, translationY: -20, sensitivity: 1) - 0.3) < 1e-12)
        #expect(AssignAmountDrag.amount(start: 0.9, translationY: -100, sensitivity: 1) == 1)
        #expect(AssignAmountDrag.amount(start: -0.9, translationY: 100, sensitivity: 1) == -1)
        #expect(AssignAmountDrag.amount(start: 0, translationY: -100, sensitivity: 2) == 0.25)
    }
}
```

Append to `ModulationAssignStateTests` (match its existing `@MainActor` / engine setup style):

```swift
    @Test("a drag on an unbound target binds it with the dragged amount")
    @MainActor
    func dragBinds() {
        let engine = SequencerEngine()
        let t = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.modAssign.begin(forLFOIndex: 0)
        #expect(engine.modAssign.setAmount(0.4, target: t, on: engine))
        #expect(engine.lfos[0].bindings.count == 1 && engine.lfos[0].bindings[0].amount == 0.4)
        #expect(engine.modAssign.setAmount(-0.2, target: t, on: engine))
        #expect(engine.lfos[0].bindings.count == 1 && engine.lfos[0].bindings[0].amount == -0.2)
        engine.modAssign.finishDrag()
        #expect(!engine.modAssign.isAssigning)
    }

    @Test("a drag edits an existing binding instead of stacking a second one")
    @MainActor
    func dragEdits() {
        let engine = SequencerEngine()
        let t = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.lfos[0].bindings = [LFOBinding(target: t, amount: 0.1)]
        engine.modAssign.begin(forLFOIndex: 0)
        #expect(engine.modAssign.amount(for: t, on: engine) == 0.1)
        _ = engine.modAssign.setAmount(0.6, target: t, on: engine)
        #expect(engine.lfos[0].bindings.count == 1 && engine.lfos[0].bindings[0].amount == 0.6)
    }

    @Test("dragging to exactly 0 keeps the binding, inactive but bound")
    @MainActor
    func dragToZero() {
        let engine = SequencerEngine()
        let t = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.modAssign.begin(forLFOIndex: 0)
        _ = engine.modAssign.setAmount(0, target: t, on: engine)
        #expect(engine.lfos[0].bindings.count == 1)
        let r = ModulationLookup.reach(lfos: engine.lfos) { $0.target == t }
        #expect(r.bound && r.down == 0 && r.up == 0)
    }

    @Test("a drag on an unbound target at the 4-binding cap binds nothing")
    @MainActor
    func dragAtCap() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = (0..<4).map { LFOBinding(target: LFOTarget(trackIndex: $0, kind: .gain)) }
        engine.modAssign.begin(forLFOIndex: 0)
        let t = LFOTarget(trackIndex: 0, kind: .filterFreq)
        #expect(!engine.modAssign.setAmount(0.5, target: t, on: engine))
        #expect(engine.lfos[0].bindings.count == 4)
    }
```

If the existing `ModulationAssignStateTests` build the engine differently (for example a helper), use that helper instead of `SequencerEngine()`.

- [ ] **Step 2: Run to verify failure**

Run: `swift build --build-tests 2>&1 | grep error | head -3`
Expected: compile errors (`AssignAmountDrag`, `setAmount`, `amount(for:)`, `finishDrag` unknown).

- [ ] **Step 3: Implement the mapping and state API**

`Sources/GroovyBox/Models/AssignAmountDrag.swift`:

```swift
/// Drag-to-amount mapping for the assign-mode capture layer: the same
/// feel as a knob drag (200 pt per full travel, scaled by the drag
/// sensitivity preference); up is positive.
enum AssignAmountDrag {
    static func amount(start: Double, translationY: Double, sensitivity: Double) -> Double {
        let divisor = 200 * sensitivity
        return min(1, max(-1, start - translationY / divisor))
    }
}
```

In `ModulationAssignState`:
- Factor the append in `commit` into a private helper: `bind(_ target: LFOTarget, amount: Double, on engine: SequencerEngine) -> Bool`. It appends when the binding is new and under the cap, then runs `resolveSynthSlots()` and `enableTargetSection`, and returns false at the cap.
- `commit` uses `bind(target, amount: LFOBinding.defaultAmount, ...)`. Its behaviour is unchanged: an already bound target exits, the cap exits, otherwise it binds and exits.
- Add:

```swift
    /// The assigning LFO's amount on `target`, or nil when unbound.
    @MainActor func amount(for target: LFOTarget, on engine: SequencerEngine) -> Double? {
        guard let i = assigningLFO, i < engine.lfos.count else { return nil }
        return engine.lfos[i].bindings.first { $0.target == target }?.amount
    }

    /// Drag in assign mode: binds `target` on first use (if under the
    /// cap) and sets its amount. Stays in assign mode until
    /// `finishDrag()`. Returns false when nothing could be bound.
    @MainActor func setAmount(_ amount: Double, target: LFOTarget, on engine: SequencerEngine) -> Bool {
        guard let i = assigningLFO, i < engine.lfos.count else { return false }
        if let j = engine.lfos[i].bindings.firstIndex(where: { $0.target == target }) {
            engine.lfos[i].bindings[j].amount = amount
            return true
        }
        guard bind(target, amount: amount, on: engine) else { return false }
        return true
    }

    @MainActor func finishDrag() { assigningLFO = nil }
```

- [ ] **Step 4: The gesture**

In `AssignableTargetModifier`:
- Add `@State private var dragStart: Double?` and `@State private var dragAmount: Double?`.
- On the capture `Button` (keep it; it is the click path), add:

```swift
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { drag in
                                if dragStart == nil {
                                    dragStart = engine.modAssign.amount(for: target, on: engine) ?? 0
                                }
                                let a = AssignAmountDrag.amount(
                                    start: dragStart ?? 0,
                                    translationY: drag.translation.height,
                                    sensitivity: Preferences.shared.knobDragSensitivity.multiplier)
                                if engine.modAssign.setAmount(a, target: target, on: engine) {
                                    dragAmount = a
                                }
                            }
                            .onEnded { _ in
                                dragStart = nil
                                dragAmount = nil
                                engine.modAssign.finishDrag()
                            }
                    )
```

While `dragAmount != nil`, the "LFO n" tag overlay shows `Text(String(format: "%+.2f", dragAmount!))` next to the tag, in the same `.mono(.caption2, weight: .bold)` style. Avoid force unwraps: use `if let a = dragAmount`. An unbound drag starts at 0 and a bound one at its amount (spec section 4).

- [ ] **Step 5: Run tests and commit**

Run `swift test --filter AssignAmountDragTests`, `--filter ModulationAssignStateTests`, then the full suite and the Xcode Debug build.

```bash
git add -A Sources Tests GroovyBox.xcodeproj project.yml
git commit -m "feat: drag in assign mode sets the LFO amount"
```

---

### Task 4: LFO window controls and docs

**Files:**
- Modify:
  - `Sources/GroovyBox/Views/Routing/LFODetailView.swift`
  - `docs/UI_GUIDELINES.md`
  - `README.md`
  - `TODO.md`
  - `docs/testing.md`
  - `docs/plans/2026-10-13-lfo-amount-polarity-design.md` (Status)

**Interfaces:**
- Consumes: `LFO.polarity`, `LFOPolarity.displayName`, `LFOBinding.amount`, `LFOBinding.defaultAmount`.

- [ ] **Step 1: The window**

In `LFODetailView`'s header `HStack`, right after the shape picker, add:

```swift
                    Picker("Polarity", selection: $lfo.polarity) {
                        ForEach(LFOPolarity.allCases, id: \.self) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 90)
                    .tooltip("Bipolar swings both ways around the knob; unipolar moves from the knob by each amount")
```

In the binding row:
- Change the slider range to `-1...1`, reading and writing `amount`.
- Add a centre mark: a 1 pt `Rectangle()` in `Color.secondary.opacity(0.4)`, 8 pt high, overlaid at the slider's horizontal centre.
- Double-click resets the amount to `LFOBinding.defaultAmount` when `Preferences.shared.doubleClickResetEnabled`: `.onTapGesture(count: 2)` on the slider.
- The readout becomes `String(format: "%+.2f", lfo.bindings[index].amount)`.

- [ ] **Step 2: Build and manual check**

Run the full `swift test`, then `swift build`, then the Xcode Debug build. Launch with `swift run`, open the LFO window, and confirm:
- BI / UNI switches.
- The slider is centred at 0 and double-click resets it to +0.15.
- The readout is signed.

- [ ] **Step 3: Docs**

- **`docs/UI_GUIDELINES.md`** (modulation / assign-mode section):
  - The drag-to-amount gesture: click binds with +0.15; vertical drag sets a signed amount; a bound knob's drag edits it.
  - The one-sided band for unipolar LFOs.
  - The segmented BI / UNI control.
- **`README.md`**: the LFO bullet mentions a per-binding amount set by dragging on the knob, and a bipolar / unipolar switch per LFO.
- **`TODO.md`**: add a ticked item for the 2026-10-13 feedback (assign mode keeps its tab; LFO amount and polarity). Add an open item: editing the amount outside assign mode (spec out-of-scope).
- **`docs/testing.md`**: add `LFOAmountPolarityTests`, `ModulationReachTests`, `AssignAmountDragTests` and the new Pipeline / Export / ModulationAssignState cases.
- **Spec:** set `Status: implemented (branch feat/lfo-amount-polarity)`.

- [ ] **Step 4: Commit**

```bash
git add -A Sources docs README.md TODO.md
git commit -m "feat: LFO window amount slider and polarity switch"
```

## Manual checks for the user

With `swift run`:
1. Bind an LFO with a click. It should swing only about 15% around the knob, not across the whole range.
2. In assign mode, drag up and down on a knob. The band should grow on both sides, and the signed readout should follow.
3. Switch the LFO to UNI. The band should sit on one side only. Drag the amount negative: the band should flip below the knob, and the sound should never go above the knob.
4. The LFO window's amount slider and BI / UNI switch should match what the knob shows.
