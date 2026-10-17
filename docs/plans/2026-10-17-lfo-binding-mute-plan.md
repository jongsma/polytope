# LFO Binding Mute and Tidier Binding Rows Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a user switch an LFO binding off and on without losing its target and amount, and tidy the LFO window's binding rows.

**Architecture:** `LFOBinding` gains a persisted `enabled` flag (default on). The one LFO accumulation function used by both the live callback and the export skips a muted binding; `ModulationLookup.reach` keeps it "bound" but gives it no reach (the rule a switched-off LFO already follows); an assign-mode drag on a muted binding switches it back on. The binding row in `LFODetailView` gains an on/off switch, dimming, track display names, a truncating target label and tooltips; its text lives in a small pure helper so tests can check it.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing (`import Testing`, `@Test`, `#expect`), SwiftPM; xcodegen for the committed Xcode project.

**Spec:** `docs/plans/2026-10-17-lfo-binding-mute-design.md`

## Global Constraints

- No emojis anywhere (code, comments, docs, commit messages).
- "Polytope" in user-facing strings, "GroovyBox" in code. Never change the bundle id, the Application Support folder or the `.groovy` extension.
- Fonts via `.font(.mono(...))` (the app's `GroovyTheme.mono()` family); tooltips via the app's `.tooltip(_:)` modifier (`Sources/GroovyBox/Theme/Tooltip.swift`).
- Audio thread (`accumulateLFOs`): no allocation, locks or Objective-C bridging. Reading a `Bool` field of the existing CoW `bindings` buffer is fine; add no new shared state.
- Old files without the flag load with every binding on (`decodeIfPresent ?? true`); the flag is always encoded.
- Not undoable (no `PatternHistory` changes).
- Commit prefixes `feat:` / `fix:` / `test:` / `docs:` / `chore:`, first line under 70 characters, every commit message ending with exactly:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q
  ```
- Commit on branch `feat/lfo-binding-mute`. Do not push, do not merge.
- Verify with `swift build` and `swift test` (full suite runs in about 10 s). Task 2 also runs `xcodegen generate` and an Xcode build.

## Review Focus

1. **A muted synth binding survives re-resolve.** After an engine switch, a sound preset, a track paste or a preset open, `SequencerEngine.resolveSynthSlots()` rebuilds the bindings; a muted binding must stay muted. Test in Task 1 (`resolveKeepsMute`).
2. **A muted binding survives the param-key migration.** `ParamMigration.migrateBindings` copies a binding to rename an old key (`wg_pitch` -> `wg_tune`); the copy must keep `enabled == false`. Test in Task 1 (`migrationKeepsMute`).
3. **An assign drag unmutes only the assigning LFO's binding.** Another LFO's muted binding to the same knob stays muted. Test in Task 1 (`dragLeavesOtherLFOMuted`).
4. **Unmuting restores the exact amount.** Muting must not touch `amount` (it is not "amount 0"). Test in Task 1 (`muteKeepsAmount`).
5. **The new switch's binding closure must be bounds-guarded.** SwiftUI fires row `Binding(get:set:)` closures once more after the row is removed (comment in `LFODetailView.bindingRow`); an unguarded index crashes when the last binding is deleted. Not unit-testable (view internals): the Task 2 reviewer checks the guard, and the manual check deletes the last binding of an LFO.

---

## File Structure

| File | Change | Responsibility |
|---|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` | Modify (`LFOBinding`, ~line 181) | `enabled` flag, init parameter, Codable |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Modify (`accumulateLFOs`, ~line 69) | skip muted bindings (live and export) |
| `Sources/GroovyBox/Models/ModulationMonitorState.swift` | Modify (`ModulationLookup.reach`) | muted = bound, no reach |
| `Sources/GroovyBox/Models/ModulationAssignState.swift` | Modify (`setAmount`) | drag unmutes |
| `Sources/GroovyBox/Views/Routing/LFOBindingRowText.swift` | Create | row tooltips and heading text |
| `Sources/GroovyBox/Views/Routing/LFODetailView.swift` | Modify (header + `bindingRow`) | switch, dimming, names, truncation, tooltips |
| `Tests/GroovyBoxTests/LFOBindingMuteTests.swift` | Create | Task 1 tests |
| `Tests/GroovyBoxTests/LFOBindingRowTextTests.swift` | Create | Task 2 tests |
| `GroovyBox.xcodeproj` | Regenerate | picks up the new source file |
| `README.md`, `TODO.md`, `docs/UI_GUIDELINES.md`, `docs/testing.md`, the spec | Modify | docs at the end of the cycle |

---

### Task 1: Binding mute in the model, audio, halo and assign mode

**Files:**
- Modify: `Sources/GroovyBox/DSP/LFO.swift` (struct `LFOBinding`, lines ~181-218)
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (`accumulateLFOs`, lines ~58-95)
- Modify: `Sources/GroovyBox/Models/ModulationMonitorState.swift` (`ModulationLookup`, lines ~3-37)
- Modify: `Sources/GroovyBox/Models/ModulationAssignState.swift` (`setAmount`, lines ~57-67)
- Test: `Tests/GroovyBoxTests/LFOBindingMuteTests.swift` (create)

**Interfaces:**
- Consumes: existing `LFO(enabled:rateHz:shape:)`, `LFOTarget(trackIndex:kind:param:)`, `ModOffsetTable(trackCount:)`, `table.offset(track:target:)`, `table.synthOffset(track:slot:)`, `StreamedExport.tickLFOs(_:table:blockStart:frames:samplesPerStep:bpm:)`, `StreamedExport.blockSize`, `ModulationLookup.reach(lfos:matching:)`, `ModulationAssignState.begin(forLFOIndex:)` / `setAmount(_:target:on:)` / `commit(target:on:)`, `SessionPersistence.save(patternView:engine:to:)` / `loadPreset(from:)` / `applyLFOs(from:to:)`, `SequencerEngine.resolveSynthSlots()`, `ParamMigration.migrateBindings(_:in:)`.
- Produces: `LFOBinding.enabled: Bool` (default `true`, persisted under the JSON key `"enabled"`), and `LFOBinding.init(id: UUID = UUID(), target: LFOTarget, amount: Double = LFOBinding.defaultAmount, enabled: Bool = true)`. Task 2 binds a `Toggle` to `lfo.bindings[index].enabled`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/LFOBindingMuteTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

/// A binding switched off keeps its target and amount but adds no
/// modulation, live or in export; it still counts as bound for the
/// halo and toward the 4-binding cap (spec 2026-10-17-lfo-binding-mute).
@Suite("LFO binding mute")
@MainActor
struct LFOBindingMuteTests {
    static let fx = LFOTarget(trackIndex: 0, kind: .filterFreq)

    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Model and persistence

    @Test("a new binding is on")
    func defaultOn() {
        #expect(LFOBinding(target: Self.fx).enabled)
    }

    @Test("enabled round-trips through Codable")
    func codable() throws {
        let b = LFOBinding(target: Self.fx, amount: 0.4, enabled: false)
        let back = try JSONDecoder().decode(LFOBinding.self, from: JSONEncoder().encode(b))
        #expect(back.enabled == false)
        #expect(back.amount == 0.4)
        #expect(back == b)
    }

    @Test("a binding saved without the flag loads as on")
    func legacyDecode() throws {
        let data = try JSONEncoder().encode(LFOBinding(target: Self.fx, amount: 0.3, enabled: false))
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["enabled"] as? Bool == false, "the flag is always encoded")
        json.removeValue(forKey: "enabled")
        let legacy = try JSONSerialization.data(withJSONObject: json)
        let back = try JSONDecoder().decode(LFOBinding.self, from: legacy)
        #expect(back.enabled == true)
        #expect(back.amount == 0.3)
    }

    @Test("last-session save and restore keeps a muted binding muted")
    func sessionRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = SequencerEngine()
        source.lfos[0].bindings = [
            LFOBinding(target: Self.fx, amount: 0.6, enabled: false),
            LFOBinding(target: LFOTarget(trackIndex: 1, kind: .filterRes), amount: 0.2),
        ]
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = SequencerEngine()
        let preset = try SessionPersistence.loadPreset(from: dir)
        target.patternView.loadPreset(preset)
        SessionPersistence.applyLFOs(from: preset, to: target)

        #expect(target.lfos[0].bindings.map(\.enabled) == [false, true])
        #expect(target.lfos[0].bindings[0].amount == 0.6)
    }

    @Test("muting keeps the amount")
    func muteKeepsAmount() {
        var b = LFOBinding(target: Self.fx, amount: -0.7)
        b.enabled = false
        b.enabled = true
        #expect(b.amount == -0.7)
    }

    // MARK: - Audio

    @Test("a muted FX binding adds nothing; an on binding on the same LFO still does")
    func accumulateSkipsMutedFX() {
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        let other = LFOTarget(trackIndex: 1, kind: .filterFreq)
        lfo.bindings = [LFOBinding(target: Self.fx, amount: 0.5, enabled: false),
                        LFOBinding(target: other, amount: 0.5)]
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        accumulateLFOs(lfos: [lfo], table: table, frameCount: 512, bpm: 120)
        #expect(table.offset(track: 0, target: .filterFreq) == 0)
        #expect(table.offset(track: 1, target: .filterFreq) != 0)

        lfo.bindings[0].enabled = true
        accumulateLFOs(lfos: [lfo], table: table, frameCount: 512, bpm: 120)
        #expect(table.offset(track: 0, target: .filterFreq) != 0, "switching back on restores it")
    }

    @Test("a muted synth binding writes no synth offset")
    func accumulateSkipsMutedSynth() {
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        var target = LFOTarget(trackIndex: 1, kind: .synth, param: "wg_damping")
        target.synthSlot = 3
        target.synthEngine = Int32(GDSP_ENGINE_WAVEGUIDE)
        lfo.bindings = [LFOBinding(target: target, amount: 0.5, enabled: false)]
        let table = ModOffsetTable(trackCount: 6)
        accumulateLFOs(lfos: [lfo], table: table, frameCount: 512, bpm: 120)
        #expect(table.synthOffset(track: 1, slot: 3) == 0)
        #expect(!table.modulation(track: 1).hasAnyOffset)
    }

    @Test("export ignores a muted binding")
    func exportSkipsMuted() {
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        lfo.bindings = [LFOBinding(target: Self.fx, amount: 0.5, enabled: false)]
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        StreamedExport.tickLFOs([lfo], table: table, blockStart: 0,
                                frames: StreamedExport.blockSize, samplesPerStep: 5000, bpm: 120)
        #expect(table.offset(track: 0, target: .filterFreq) == 0)
    }

    // MARK: - Halo

    @Test("a muted binding counts as bound but has no reach")
    func reachMuted() {
        let lfo = LFO(enabled: true)
        lfo.bindings = [LFOBinding(target: Self.fx, amount: 0.4, enabled: false)]
        let r = ModulationLookup.reach(lfos: [lfo]) { $0.target == Self.fx }
        #expect(r.bound)
        #expect(r.down == 0 && r.up == 0)

        lfo.bindings[0].enabled = true
        let on = ModulationLookup.reach(lfos: [lfo]) { $0.target == Self.fx }
        #expect(on.down == 0.4 && on.up == 0.4, "bipolar reach when on")
    }

    // MARK: - Assign mode

    @Test("an assign drag on a muted binding sets the amount and switches it on")
    func dragUnmutes() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = [LFOBinding(target: Self.fx, amount: 0.1, enabled: false)]
        engine.modAssign.begin(forLFOIndex: 0)
        #expect(engine.modAssign.setAmount(0.5, target: Self.fx, on: engine))
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].amount == 0.5)
        #expect(engine.lfos[0].bindings[0].enabled)
    }

    @Test("an assign drag leaves another LFO's muted binding muted")
    func dragLeavesOtherLFOMuted() {
        let engine = SequencerEngine()
        engine.lfos[1].bindings = [LFOBinding(target: Self.fx, amount: 0.1, enabled: false)]
        engine.modAssign.begin(forLFOIndex: 0)
        #expect(engine.modAssign.setAmount(0.5, target: Self.fx, on: engine))
        #expect(engine.lfos[1].bindings[0].enabled == false)
        #expect(engine.lfos[1].bindings[0].amount == 0.1)
    }

    @Test("an assign click on a muted bound knob adds nothing and leaves it muted")
    func clickLeavesMuted() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = [LFOBinding(target: Self.fx, amount: 0.1, enabled: false)]
        engine.modAssign.begin(forLFOIndex: 0)
        engine.modAssign.commit(target: Self.fx, on: engine)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].enabled == false)
    }

    @Test("muted bindings count toward the 4-binding cap")
    func mutedCountsTowardCap() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = (0..<4).map {
            LFOBinding(target: LFOTarget(trackIndex: $0, kind: .filterFreq), amount: 0.2, enabled: false)
        }
        engine.modAssign.begin(forLFOIndex: 0)
        engine.modAssign.commit(target: LFOTarget(trackIndex: 5, kind: .filterRes), on: engine)
        #expect(engine.lfos[0].bindings.count == 4)
    }

    // MARK: - Rebuilt bindings keep the flag

    /// The `Const.tracks` index of the first track running KarplusStrong
    /// (the default bass). `pending.tracks` order may differ from
    /// `Const.tracks`, so map through `trackIndex(for:)`.
    private func karplusTrack(_ engine: SequencerEngine) throws -> Int {
        let pending = engine.patternView.pending
        return try #require(Const.tracks.indices.first { t in
            pending.trackIndex(for: Const.tracks[t])
                .map { pending.tracks[$0].engine.name == "KarplusStrong" } ?? false
        })
    }

    @Test("re-resolving synth slots keeps a muted binding muted")
    func resolveKeepsMute() throws {
        let engine = SequencerEngine()
        let t = try karplusTrack(engine)
        let pending = engine.patternView.pending
        let idx = try #require(pending.trackIndex(for: Const.tracks[t]))
        let key = try #require(StreamedEngines.targetKeys(for: pending.tracks[idx].engine)?.first)
        engine.lfos[0].bindings = [LFOBinding(
            target: LFOTarget(trackIndex: t, kind: .synth, param: key), amount: 0.3, enabled: false)]
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthSlot >= 0, "the slot did resolve")
        #expect(engine.lfos[0].bindings[0].enabled == false)
    }

    @Test("the param-key migration keeps a muted binding muted")
    func migrationKeepsMute() throws {
        let engine = SequencerEngine()
        let t = try karplusTrack(engine)
        let old = LFOBinding(target: LFOTarget(trackIndex: t, kind: .synth, param: "ks_feedback"),
                             amount: 0.3, enabled: false)
        let out = ParamMigration.migrateBindings([old], in: engine.patternView.pending)
        #expect(out[0].target.param == "ks_ring", "the key was renamed")
        #expect(out[0].enabled == false)
    }
}
```

Note for the implementer: the default kit runs KarplusStrong on the bass track. If no default track does, `karplusTrack` fails the two tests loudly; then pick another engine with a `ParamMigration.renamedBindingKeys` entry (for example Waveguide, `wg_pitch` -> `wg_tune`) and say so in the report. Do not weaken the assertions.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter LFOBindingMuteTests`
Expected: the build fails with errors like "extra argument 'enabled' in call" and "value of type 'LFOBinding' has no member 'enabled'".

- [ ] **Step 3: Add the flag to `LFOBinding`**

In `Sources/GroovyBox/DSP/LFO.swift`, replace the body of `struct LFOBinding` from `var id: UUID = UUID()` through the end of `encode(to:)` with:

```swift
    var id: UUID = UUID()
    var target: LFOTarget
    /// Signed reach in normalised knob space, -1...+1. See `LFOPolarity`.
    var amount: Double = LFOBinding.defaultAmount {
        didSet { amount = min(1, max(-1, amount)) }
    }
    /// Off mutes the binding without deleting it: it adds no modulation
    /// (live or export) and no halo reach, but still counts as bound and
    /// toward the 4-binding cap. Muting leaves `amount` alone.
    var enabled: Bool = true

    init(id: UUID = UUID(), target: LFOTarget, amount: Double = LFOBinding.defaultAmount,
         enabled: Bool = true) {
        self.id = id
        self.target = target
        self.amount = min(1, max(-1, amount))
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey { case id, target, amount, depth, enabled }

    /// Tolerant decode: `amount`, else the pre-2026-10-13 `depth`, else
    /// the default. A missing `id` gets a fresh one; a missing `enabled`
    /// (files before 2026-10-17) means on.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        target = try c.decode(LFOTarget.self, forKey: .target)
        let a = try c.decodeIfPresent(Double.self, forKey: .amount)
            ?? c.decodeIfPresent(Double.self, forKey: .depth)
            ?? LFOBinding.defaultAmount
        amount = min(1, max(-1, a.isFinite ? a : LFOBinding.defaultAmount))
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(target, forKey: .target)
        try c.encode(amount, forKey: .amount)
        try c.encode(enabled, forKey: .enabled)
    }
```

- [ ] **Step 4: Skip muted bindings in `accumulateLFOs`**

In `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, inside `accumulateLFOs`, change

```swift
        for binding in lfos[i].bindings {
            guard binding.amount != 0 else { continue }
```

to

```swift
        for binding in lfos[i].bindings {
            // A muted binding (switched off in the LFO window) adds nothing.
            guard binding.enabled, binding.amount != 0 else { continue }
```

and in the doc comment above the function change "accumulate each enabled binding's offset" so it reads "accumulate each switched-on binding of each enabled LFO". The export path (`StreamedExport.tickLFOs`) calls this function, so it needs no change.

- [ ] **Step 5: Give a muted binding no halo reach**

In `Sources/GroovyBox/Models/ModulationMonitorState.swift`, in `ModulationLookup.reach`, change `guard lfo.enabled else { continue }` to `guard lfo.enabled, b.enabled else { continue }`. Update the doc comments:
- on `bound`: "regardless of LFO enabled state, binding on/off or binding amount";
- on `reach`: "Sum the reach of every switched-on binding `matching` on enabled LFOs. `bound` is true for any match, enabled or not."

- [ ] **Step 6: An assign drag switches a muted binding on**

In `Sources/GroovyBox/Models/ModulationAssignState.swift`, in `setAmount`, replace

```swift
        if let j = engine.lfos[i].bindings.firstIndex(where: { $0.target == target }) {
            engine.lfos[i].bindings[j].amount = amount
            return true
        }
```

with

```swift
        if let j = engine.lfos[i].bindings.firstIndex(where: { $0.target == target }) {
            // A drag on a muted binding switches it back on, so the
            // drag is audible. One array write: one CoW swap.
            var b = engine.lfos[i].bindings[j]
            b.amount = amount
            b.enabled = true
            engine.lfos[i].bindings[j] = b
            return true
        }
```

and add to the method's doc comment: "A muted binding is switched back on."

- [ ] **Step 7: Run the tests to verify they pass**

Run: `swift test --filter LFOBindingMuteTests`
Expected: all 15 tests pass.

Then run the full suite: `swift test`
Expected: every test passes (1155 before this task, plus the 15 new ones).

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/DSP/LFO.swift Sources/GroovyBox/Sequencer/SequencerCallback.swift \
  Sources/GroovyBox/Models/ModulationMonitorState.swift Sources/GroovyBox/Models/ModulationAssignState.swift \
  Tests/GroovyBoxTests/LFOBindingMuteTests.swift
git commit -m "feat: mute an LFO binding without deleting it

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

---

### Task 2: Binding row switch, tidier rows and docs

**Files:**
- Create: `Sources/GroovyBox/Views/Routing/LFOBindingRowText.swift`
- Modify: `Sources/GroovyBox/Views/Routing/LFODetailView.swift` (the "Bindings" heading, ~line 122; `bindingRow(index:)`, ~lines 190-300)
- Regenerate: `GroovyBox.xcodeproj` (`xcodegen generate`)
- Test: `Tests/GroovyBoxTests/LFOBindingRowTextTests.swift` (create)
- Docs: `README.md`, `TODO.md`, `docs/UI_GUIDELINES.md`, `docs/testing.md`, `docs/plans/2026-10-17-lfo-binding-mute-design.md`

**Interfaces:**
- Consumes: `LFOBinding.enabled: Bool` (Task 1); existing `PatternView.displayName(for: String) -> String`, `.tooltip(_ text: String?)`.
- Produces: `enum LFOBindingRowText` with `static let cap: Int` (4), `static func heading(count: Int) -> String`, `static func switchTooltip(enabled: Bool) -> String`, `static let removeTooltip: String`, `static let switchAccessibilityLabel: String`, `static let removeAccessibilityLabel: String`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/LFOBindingRowTextTests.swift`:

```swift
import Testing
@testable import GroovyBox

/// Text of the LFO window's binding rows (spec 2026-10-17-lfo-binding-mute).
@Suite("LFO binding row text")
struct LFOBindingRowTextTests {
    @Test("the heading shows count over cap")
    func heading() {
        #expect(LFOBindingRowText.cap == 4)
        #expect(LFOBindingRowText.heading(count: 0) == "Bindings 0/4")
        #expect(LFOBindingRowText.heading(count: 2) == "Bindings 2/4")
    }

    @Test("the switch tooltip says what a click will do")
    func switchTooltip() {
        #expect(LFOBindingRowText.switchTooltip(enabled: true) == "Turn this binding off without losing it")
        #expect(LFOBindingRowText.switchTooltip(enabled: false) == "Turn this binding back on")
    }

    @Test("remove and accessibility labels are set")
    func labels() {
        #expect(LFOBindingRowText.removeTooltip == "Remove binding")
        #expect(LFOBindingRowText.removeAccessibilityLabel == "Remove binding")
        #expect(LFOBindingRowText.switchAccessibilityLabel == "Binding on")
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter LFOBindingRowTextTests`
Expected: the build fails with "cannot find 'LFOBindingRowText' in scope".

- [ ] **Step 3: Create the text helper**

Create `Sources/GroovyBox/Views/Routing/LFOBindingRowText.swift`:

```swift
import Foundation

/// Text for the LFO window's binding rows, kept out of the view so tests
/// can check it.
enum LFOBindingRowText {
    /// Bindings per LFO (the cap `ModulationAssignState` and the
    /// "+ Add binding" button enforce).
    static let cap = 4

    /// "Bindings 2/4".
    static func heading(count: Int) -> String { "Bindings \(count)/\(cap)" }

    /// Says what clicking the on/off switch will do.
    static func switchTooltip(enabled: Bool) -> String {
        enabled ? "Turn this binding off without losing it" : "Turn this binding back on"
    }

    static let switchAccessibilityLabel = "Binding on"
    static let removeTooltip = "Remove binding"
    static let removeAccessibilityLabel = "Remove binding"
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter LFOBindingRowTextTests`
Expected: 3 tests pass.

- [ ] **Step 5: Use the heading and the cap in `LFODetailView`**

In `Sources/GroovyBox/Views/Routing/LFODetailView.swift`:
- change `Text("Bindings")` to `Text(LFOBindingRowText.heading(count: lfo.bindings.count))`;
- change `} else if lfo.bindings.count < 4 {` to `} else if lfo.bindings.count < LFOBindingRowText.cap {`.

- [ ] **Step 6: Rebuild the binding row**

In `bindingRow(index:)`, keep the existing comment about stale closures and the outer `if index < lfo.bindings.count {`. Inside it, make these changes, in row order:

(a) Before the `HStack(spacing: 8) {`, add:

```swift
            let rowEnabled = lfo.bindings[index].enabled
```

(b) As the first child of the `HStack`, before the track `Picker`, add the switch. Its closures guard the index like the row's other bindings:

```swift
                Toggle(LFOBindingRowText.switchAccessibilityLabel, isOn: Binding<Bool>(
                    get: {
                        guard index < lfo.bindings.count else { return true }
                        return lfo.bindings[index].enabled
                    },
                    set: { newValue in
                        guard index < lfo.bindings.count else { return }
                        lfo.bindings[index].enabled = newValue
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tooltip(LFOBindingRowText.switchTooltip(enabled: rowEnabled))
```

(c) In the track `Picker`'s `ForEach`, show the track's display name:

```swift
                    ForEach(Array(Const.tracks.enumerated()), id: \.offset) { idx, name in
                        Text(engine.patternView.displayName(for: name)).tag(idx)
                    }
```

and add `.opacity(rowEnabled ? 1 : 0.5)` after the picker's `.frame(width: 100)`.

(d) Make the target label truncate inside its fixed column, with the full label as its tooltip. Hoist the label into a `let` next to `rowTarget` / `trackName`:

```swift
                let targetLabel = rowTarget.rowLabel(fx: engine.patternView.trackFX(trackName),
                                                     paramTitle: rowTarget.param.map(StreamedEngines.fullTitle(for:)))
```

Change the menu's label to:

```swift
                } label: {
                    Text(targetLabel)
                        .font(.mono(.footnote))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
```

and change the menu's modifiers from

```swift
                .menuStyle(.borderlessButton)
                .fixedSize()
                .frame(width: 150, alignment: .leading)
```

to

```swift
                .menuStyle(.borderlessButton)
                .frame(width: 150, alignment: .leading)
                .clipped()
                .tooltip(targetLabel)
                .opacity(rowEnabled ? 1 : 0.5)
```

(removing `.fixedSize()` is what stops a long label spilling over the slider).

(e) Add `.opacity(rowEnabled ? 1 : 0.5)` after the slider's existing `.tooltip(...)`, and after the amount `Text`'s existing `.tooltip(...)`.

(f) On the remove button, after `.buttonStyle(.plain)`, add:

```swift
                .tooltip(LFOBindingRowText.removeTooltip)
                .accessibilityLabel(LFOBindingRowText.removeAccessibilityLabel)
```

Leave the switch and the remove button at full opacity. A muted row stays editable: add no `.disabled`.

Update the struct's doc comment at the top of the file so the "bindings list" phrase reads "the bindings list (each row: on/off switch, track, target, amount, remove)".

- [ ] **Step 7: Regenerate the Xcode project and build both ways**

Run:
```bash
xcodegen generate
swift build
swift test
xcodebuild -project GroovyBox.xcodeproj -scheme GroovyBox -configuration Debug -destination 'platform=macOS' build CODE_SIGNING_ALLOWED=NO 2>&1 | tail -3
```
Expected: xcodegen writes `GroovyBox.xcodeproj` with `LFOBindingRowText.swift` included; `swift build` succeeds; every test passes; the Xcode build ends with `** BUILD SUCCEEDED **`. If the scheme name differs, list schemes with `xcodebuild -list -project GroovyBox.xcodeproj` and use the app scheme.

- [ ] **Step 8: Update the docs**

- `README.md`, the "LFO modulation" feature bullet (~line 21): after "Each binding has a signed amount set by dragging on the knob in assign mode," add "can be switched off in the LFO window without losing its target and amount,".
- `TODO.md`:
  - tick `- [ ] Disable an LFO binding without deleting it ...` to `- [x]` and append: "Done 2026-10-17 (branch `feat/lfo-binding-mute`): `LFOBinding.enabled` (saved, defaults on), skipped by `accumulateLFOs` (live and export), bound-but-no-reach on the halo, an assign drag switches it back on. Spec: `docs/plans/2026-10-17-lfo-binding-mute-design.md`."
  - tick `- [ ] LFO bindings list redesign (deferred from the LFO panel redesign, spec decision 2).` to `- [x]` and append: "Done 2026-10-17 as tidy rows (user scope): on/off switch, track display names, truncating target label with full-name tooltip, dimmed muted rows, 'Bindings n/4' heading, remove tooltip. A merged target menu and per-row meters stay out of scope."
- `docs/UI_GUIDELINES.md`, in the LFO / modulation section after the line beginning "The LFO target menu and binding row use full knob names" (~line 463), add a paragraph:
  "Binding rows read, left to right: a mini `.switch` on/off toggle, the track picker (track display names), the target menu in a fixed 150 pt column (one line, tail truncation, the full label as its tooltip), the amount slider and value, and the remove button. A muted row dims its track, target, slider and value to 0.5 opacity but stays editable; the switch and remove button stay at full strength. A muted binding counts as bound (faint halo) but adds no reach, the same rule as a switched-off LFO. Row text lives in `LFOBindingRowText`."
- `docs/testing.md`: add rows (matching the file's existing table or list format) for `LFOBindingMuteTests` (flag codable and legacy decode, session round-trip through `SessionPersistence`, live and export skip via `accumulateLFOs` / `StreamedExport.tickLFOs`, halo reach, assign drag / click / cap, re-resolve and migration keep the flag) and `LFOBindingRowTextTests` (heading, switch tooltips, remove and accessibility labels). State that the row layout itself (switch placement, dimming, truncation) is checked by hand.
- The spec: change its **Status** line to "approved 2026-10-17; implemented on `feat/lfo-binding-mute`", and append a `## Results` section listing the final test counts from Step 7 and any deviation from the spec (write "None." if there were none).

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Views/Routing/LFOBindingRowText.swift Sources/GroovyBox/Views/Routing/LFODetailView.swift \
  Tests/GroovyBoxTests/LFOBindingRowTextTests.swift GroovyBox.xcodeproj \
  README.md TODO.md docs/UI_GUIDELINES.md docs/testing.md docs/plans/2026-10-17-lfo-binding-mute-design.md
git commit -m "feat: LFO binding on/off switch and tidier binding rows

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q"
```

Manual checks (for the user, listed in the hand-off, not run by the implementer):
- The switch mutes and unmutes a binding by ear while playing.
- A muted row is dimmed and stays editable.
- A long target name truncates, and hovering shows the full name.
- A renamed track shows its name in the picker.
- Deleting the last binding of an LFO does not crash (Review Focus 5).
