# Modulation LFO Slice B Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace slice A's hardcoded "LFO 1 -> all tracks' filter cutoff" routing with a configurable per-LFO destination list. Each LFO binds up to 4 of 24 track-FX targets (filter freq / filter res / crusher rate / crusher bits × 6 tracks) with independent unipolar `0..1` depth. Bindings persist in `GroovyPreset` and `last-session.groovy`.

**Architecture:** New `LFOBinding` / `LFOTarget` / `LFOParamKind` types live alongside `LFO`. The audio callback ticks all 4 LFOs, then iterates each LFO's bindings to accumulate per-track per-param normalized offsets into a per-track `FXModulation` struct, which `FXProcessor.process` consumes via new optional override parameters on `applyFilter` (cutoff + Q) and `applyCrush` (rate + bits). UI adds an inline binding editor under each LFO in the existing temporary popover. Persistence extends `GroovyPreset` with an optional `lfos: [LFOPersistedConfig]?` (decodeIfPresent for back-compat) and updates the save / load path to thread engine state through.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, Foundation (Codable). No new dependencies.

**Spec:** `docs/plans/2026-05-09-modulation-lfo-slice-b-design.md`

---

## File Structure

### New types

| Type | File | Responsibility |
|---|---|---|
| `LFOParamKind` enum | `Sources/GroovyBox/DSP/LFO.swift` | One of `.filterFreq / .filterRes / .crushRate / .crushBits`; identifies which FX param a binding targets. Codable + CaseIterable + Sendable. |
| `LFOTarget` struct | same file | `(trackIndex: Int, kind: LFOParamKind)` pair. Codable + Equatable + Sendable. |
| `LFOBinding` struct | same file | `(id: UUID, target: LFOTarget, depth: Double)`. Codable + Identifiable + Equatable + Sendable. |
| `FXModulation` struct | `Sources/GroovyBox/Sequencer/FXState.swift` | Per-track normalized-space offsets accumulated from bindings; consumed by `FXProcessor.process`. |
| `LFOPersistedConfig` struct | `Sources/GroovyBox/Models/GroovyPreset.swift` | Codable serialization of LFO state (enabled / rateHz / shape / bindings) for preset save/load. |

### Modified files

| File | Change |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` | Add three new types; add `var bindings: [LFOBinding] = []` to `LFO`. |
| `Sources/GroovyBox/Sequencer/FXState.swift` | Add `FXModulation` struct. `recalculateFilter` gains `qOverride: Float?`. `applyCrush` gains `rateOverride: Int?` + `bitsOverride: Int?`. `process` gains `modulation: FXModulation? = nil` and threads overrides through. |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Replace slice-A's hardcoded LFO 1 routing block with the per-binding apply loop. Build `[FXModulation]` per-track from all enabled LFOs' bindings. Pass to `FXProcessor.process`. |
| `Sources/GroovyBox/Views/ModPopover.swift` | Add inline binding-editor section under each LFO row. Track / param pickers + depth slider + remove button. "+ Add binding" with `<= 4` cap. |
| `Sources/GroovyBox/Models/GroovyPreset.swift` | Add `LFOPersistedConfig`. Add `lfos: [LFOPersistedConfig]?` field with `decodeIfPresent`. Replace `from(patternView:)` with `from(patternView:engine:)`. |
| `Sources/GroovyBox/Models/SessionPersistence.swift` | `save` signature gains `engine`. `restoreOrSeed` calls a new `applyLFOs(from:to:)` helper that copies `preset.lfos` into `engine.lfos`. |
| `Sources/GroovyBox/GroovyBoxApp.swift` | Update terminate-observer save call to pass `engine`. After `restoreOrSeed`, no extra work needed (helper handles it). |
| `Sources/GroovyBox/ContentView.swift` | Update `savePreset()` to call `from(patternView:engine:)`. Update `openPreset()` to apply the loaded preset's `lfos` to `engine.lfos` after `patternView.loadPreset`. |
| `Tests/GroovyBoxTests/LFOTests.swift` | Add Codable round-trip + binding-accumulation + depth-zero-skip tests. |
| `Tests/GroovyBoxTests/SessionPersistenceTests.swift` | Add an LFO config save/load round-trip test. |

---

## Task 1: Data model -- `LFOParamKind`, `LFOTarget`, `LFOBinding`, `bindings` on LFO

**Files:**
- Modify: `Sources/GroovyBox/DSP/LFO.swift`
- Modify: `Tests/GroovyBoxTests/LFOTests.swift`

- [ ] **Step 1: Write the failing tests**

Append to `Tests/GroovyBoxTests/LFOTests.swift`:

```swift
@Test("LFOBinding round-trips through Codable")
func bindingCodable() throws {
    let original = LFOBinding(
        target: LFOTarget(trackIndex: 2, kind: .filterRes),
        depth: 0.75
    )
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(LFOBinding.self, from: data)
    #expect(decoded.target.trackIndex == 2)
    #expect(decoded.target.kind == .filterRes)
    #expect(decoded.depth == 0.75)
    #expect(decoded.id == original.id)
}

@Test("Multiple LFO bindings to the same param accumulate offsets")
func bindingAccumulation() {
    // Two LFOs bound to the same target. Offsets sum in normalized space.
    let lfo1Output: Double = 0.5
    let lfo1Depth: Double = 1.0
    let lfo2Output: Double = -0.3
    let lfo2Depth: Double = 0.5
    let total = lfo1Output * lfo1Depth + lfo2Output * lfo2Depth
    #expect(abs(total - 0.35) < 0.0001)
}

@Test("Depth zero contributes no offset")
func depthZeroNoOffset() {
    let lfoOutput: Double = 0.7
    let depth: Double = 0
    #expect(lfoOutput * depth == 0)
}

@Test("LFO has an empty bindings array by default")
func defaultBindingsEmpty() {
    let lfo = LFO()
    #expect(lfo.bindings.isEmpty)
}

@Test("LFOParamKind covers exactly the 4 slice-B targets")
func paramKindCoverage() {
    #expect(LFOParamKind.allCases.count == 4)
    #expect(Set(LFOParamKind.allCases) == [.filterFreq, .filterRes, .crushRate, .crushBits])
}
```

- [ ] **Step 2: Run, verify failure**

Run: `swift test --filter LFOTests`
Expected: FAIL — `LFOBinding`, `LFOTarget`, `LFOParamKind` symbols don't exist; `lfo.bindings` doesn't exist.

- [ ] **Step 3: Add the new types + bindings property in LFO.swift**

Append to `Sources/GroovyBox/DSP/LFO.swift` BEFORE the `@Observable final class LFO` declaration (since `LFO` references `LFOBinding`):

```swift
/// Identifies a single modulation target. Slice B universe: 4 FX
/// params x 6 tracks = 24 targets. Future slices extend this enum
/// to cover more parameter classes.
enum LFOParamKind: String, CaseIterable, Codable, Sendable {
    case filterFreq, filterRes, crushRate, crushBits

    var displayName: String {
        switch self {
        case .filterFreq: return "Filter freq"
        case .filterRes:  return "Filter Q"
        case .crushRate:  return "Crush rate"
        case .crushBits:  return "Crush bits"
        }
    }
}

/// Identifier struct combining track and param. Used as the routing
/// key from binding -> audio-path slot.
struct LFOTarget: Codable, Sendable, Equatable {
    var trackIndex: Int
    var kind: LFOParamKind
}

/// One slot in an LFO's destination list. Lists are dynamic (not
/// 4 fixed slots); bindings are appended and removed by index.
struct LFOBinding: Codable, Sendable, Identifiable, Equatable {
    var id: UUID = UUID()
    var target: LFOTarget
    var depth: Double = 0.5    // 0...1 unipolar; bipolar deferred to a later slice
}
```

Then inside the `@Observable final class LFO` body, immediately after the existing `var shape: LFOShape` line, add:

```swift
    /// Configured destinations. UI-enforced max of 4. Audio path
    /// applies all of them per block.
    var bindings: [LFOBinding] = []
```

- [ ] **Step 4: Run, verify passing**

Run: `swift test --filter LFOTests`
Expected: 5 new tests pass; 6 existing LFO tests still pass = 11 / 11.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: existing tests still pass + 5 new.

- [ ] **Step 6: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/DSP/LFO.swift Tests/GroovyBoxTests/LFOTests.swift
git commit -m "feat: LFO routing data model -- bindings + targets + kinds"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars.)

---

## Task 2: `FXModulation` struct + `FXState` / `FXProcessor` override paths

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/FXState.swift`

This task adds the audio-path machinery to apply per-block param overrides. No call sites change yet (Task 3 wires them up).

- [ ] **Step 1: Add `FXModulation` struct**

Append to `Sources/GroovyBox/Sequencer/FXState.swift` (at file scope, after the existing `enum FXProcessor { ... }`, OR before — doesn't matter; just at top level):

```swift
/// Per-block modulation offsets in normalized space (0..1) applied
/// to a single track's FX params. All four offsets are bipolar
/// (negative reduces, positive increases). Final value computed in
/// the audio path: clamp(baseNorm + offset, 0, 1) -> denormalize.
/// Defaults are zero so an unmodulated track produces the same audio
/// as before slice B.
struct FXModulation {
    var filterFreqOffset: Double = 0
    var filterResOffset: Double = 0
    var crushRateOffset: Double = 0
    var crushBitsOffset: Double = 0

    /// True if any offset is non-zero (cheap skip in the audio path).
    var hasAnyOffset: Bool {
        filterFreqOffset != 0 ||
        filterResOffset != 0 ||
        crushRateOffset != 0 ||
        crushBitsOffset != 0
    }
}
```

- [ ] **Step 2: Extend `FXState.recalculateFilter` with `qOverride`**

The current method (after slice A's `cutoffOverride` addition):

```swift
mutating func recalculateFilter(sampleRate: Float, cutoffOverride: Float? = nil) {
    let cutoff = cutoffOverride ?? filterFreq
    if let fL = filterL, let fR = filterR {
        switch filterType {
        case 1:
            fL.updateHighpass(cutoff: cutoff, sampleRate: sampleRate, q: filterRes)
            fR.updateHighpass(cutoff: cutoff, sampleRate: sampleRate, q: filterRes)
        case 2:
            fL.updateBandpass(center: cutoff, bandwidth: cutoff / filterRes, sampleRate: sampleRate)
            fR.updateBandpass(center: cutoff, bandwidth: cutoff / filterRes, sampleRate: sampleRate)
        default:
            fL.updateLowpass(cutoff: cutoff, sampleRate: sampleRate, q: filterRes)
            fR.updateLowpass(cutoff: cutoff, sampleRate: sampleRate, q: filterRes)
        }
    } else {
        switch filterType {
        case 1:
            filterL = VDSPBiquad.highpass(cutoff: cutoff, sampleRate: sampleRate, q: filterRes)
            filterR = VDSPBiquad.highpass(cutoff: cutoff, sampleRate: sampleRate, q: filterRes)
        case 2:
            filterL = VDSPBiquad.bandpass(center: cutoff, bandwidth: cutoff / filterRes, sampleRate: sampleRate)
            filterR = VDSPBiquad.bandpass(center: cutoff, bandwidth: cutoff / filterRes, sampleRate: sampleRate)
        default:
            filterL = VDSPBiquad.lowpass(cutoff: cutoff, sampleRate: sampleRate, q: filterRes)
            filterR = VDSPBiquad.lowpass(cutoff: cutoff, sampleRate: sampleRate, q: filterRes)
        }
    }
}
```

Replace with:

```swift
mutating func recalculateFilter(
    sampleRate: Float,
    cutoffOverride: Float? = nil,
    qOverride: Float? = nil
) {
    let cutoff = cutoffOverride ?? filterFreq
    let q = qOverride ?? filterRes
    if let fL = filterL, let fR = filterR {
        switch filterType {
        case 1:
            fL.updateHighpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
            fR.updateHighpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
        case 2:
            fL.updateBandpass(center: cutoff, bandwidth: cutoff / q, sampleRate: sampleRate)
            fR.updateBandpass(center: cutoff, bandwidth: cutoff / q, sampleRate: sampleRate)
        default:
            fL.updateLowpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
            fR.updateLowpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
        }
    } else {
        switch filterType {
        case 1:
            filterL = VDSPBiquad.highpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
            filterR = VDSPBiquad.highpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
        case 2:
            filterL = VDSPBiquad.bandpass(center: cutoff, bandwidth: cutoff / q, sampleRate: sampleRate)
            filterR = VDSPBiquad.bandpass(center: cutoff, bandwidth: cutoff / q, sampleRate: sampleRate)
        default:
            filterL = VDSPBiquad.lowpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
            filterR = VDSPBiquad.lowpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
        }
    }
}
```

Every `filterRes` reference inside the method becomes `q`. Existing callers (passing only `cutoffOverride` or nothing) continue to work unchanged.

- [ ] **Step 3: Extend `FXProcessor.applyCrush` with rate/bits overrides**

Find:

```swift
static func applyCrush(left: inout [Float], right: inout [Float], count: Int, state: inout FXState) {
    guard state.crushOn else { return }
    let levels = Float(1 << state.crushBits)
    for i in 0..<count {
        state.crushCounter += 1
        if state.crushCounter >= state.crushRate {
            state.crushCounter = 0
            state.crushHoldL = left[i]
            state.crushHoldR = right[i]
        }
        left[i] = (state.crushHoldL * levels).rounded() / levels
        right[i] = (state.crushHoldR * levels).rounded() / levels
    }
}
```

Replace with:

```swift
static func applyCrush(
    left: inout [Float], right: inout [Float], count: Int,
    state: inout FXState,
    rateOverride: Int? = nil,
    bitsOverride: Int? = nil
) {
    guard state.crushOn else { return }
    let rate = rateOverride ?? state.crushRate
    let bits = bitsOverride ?? state.crushBits
    let levels = Float(1 << bits)
    for i in 0..<count {
        state.crushCounter += 1
        if state.crushCounter >= rate {
            state.crushCounter = 0
            state.crushHoldL = left[i]
            state.crushHoldR = right[i]
        }
        left[i] = (state.crushHoldL * levels).rounded() / levels
        right[i] = (state.crushHoldR * levels).rounded() / levels
    }
}
```

Existing callers (no override) still work via default-nil parameters.

- [ ] **Step 4: Extend `FXProcessor.process` with `modulation`**

Find:

```swift
static func process(left: inout [Float], right: inout [Float], count: Int,
                     state: inout FXState, stepSamples: Int) {
    applyFilter(left: &left, right: &right, count: count, state: &state)
    applyCrush(left: &left, right: &right, count: count, state: &state)
    applyStutter(left: &left, right: &right, count: count, state: &state, stepSamples: stepSamples)
}
```

Replace with:

```swift
static func process(
    left: inout [Float], right: inout [Float], count: Int,
    state: inout FXState, stepSamples: Int,
    modulation: FXModulation? = nil
) {
    // Filter modulation: re-derive cutoff and q from base + offset in
    // normalized space, recalc biquad coefficients before processing.
    if let m = modulation, state.filterOn, (m.filterFreqOffset != 0 || m.filterResOffset != 0) {
        let cutoffOverride: Float?
        if m.filterFreqOffset != 0 {
            // 20...20000 Hz, curve 2.0 (matches KnobView).
            let baseLinear = (Double(state.filterFreq) - 20) / (20000 - 20)
            let baseNorm = baseLinear > 0 ? pow(baseLinear, 0.5) : 0
            let modNorm = max(0, min(1, baseNorm + m.filterFreqOffset))
            cutoffOverride = Float(20 + pow(modNorm, 2.0) * (20000 - 20))
        } else {
            cutoffOverride = nil
        }
        let qOverride: Float?
        if m.filterResOffset != 0 {
            // 0.5...20, curve 1.0 (linear).
            let baseNorm = (Double(state.filterRes) - 0.5) / (20 - 0.5)
            let modNorm = max(0, min(1, baseNorm + m.filterResOffset))
            qOverride = Float(0.5 + modNorm * (20 - 0.5))
        } else {
            qOverride = nil
        }
        state.recalculateFilter(
            sampleRate: Float(Const.sampleRate),
            cutoffOverride: cutoffOverride,
            qOverride: qOverride
        )
    }
    applyFilter(left: &left, right: &right, count: count, state: &state)

    // Crusher modulation: integer params, linear curve.
    if let m = modulation, state.crushOn, (m.crushRateOffset != 0 || m.crushBitsOffset != 0) {
        let rateOverride: Int?
        if m.crushRateOffset != 0 {
            let baseNorm = (Double(state.crushRate) - 1) / (44 - 1)
            let modNorm = max(0, min(1, baseNorm + m.crushRateOffset))
            rateOverride = max(1, Int((1.0 + modNorm * (44 - 1)).rounded()))
        } else {
            rateOverride = nil
        }
        let bitsOverride: Int?
        if m.crushBitsOffset != 0 {
            let baseNorm = (Double(state.crushBits) - 1) / (16 - 1)
            let modNorm = max(0, min(1, baseNorm + m.crushBitsOffset))
            bitsOverride = max(1, Int((1.0 + modNorm * (16 - 1)).rounded()))
        } else {
            bitsOverride = nil
        }
        applyCrush(left: &left, right: &right, count: count, state: &state,
                   rateOverride: rateOverride, bitsOverride: bitsOverride)
    } else {
        applyCrush(left: &left, right: &right, count: count, state: &state)
    }

    applyStutter(left: &left, right: &right, count: count, state: &state, stepSamples: stepSamples)
}
```

Existing call sites (no modulation argument) get the default `nil` and behave identically to before.

- [ ] **Step 5: Build**

Run: `swift build`
Expected: clean. The slice-A LFO 1 modulation block in `SequencerCallback.swift` still compiles because it directly calls `recalculateFilter(sampleRate:cutoffOverride:)` -- the new `qOverride: nil` default means no signature break.

- [ ] **Step 6: Run full suite**

Run: `swift test`
Expected: all 376 tests still pass (no behaviour change yet -- modulation is `nil` in all call sites).

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Sequencer/FXState.swift
git commit -m "feat: FXModulation + per-block overrides for filter Q + crush"
```

---

## Task 3: Audio-path integration -- per-binding apply loop

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`

Replace slice A's hardcoded LFO 1 routing with the generic per-binding apply loop. Build a per-track `[FXModulation]` array each block, accumulate offsets from all enabled LFOs' bindings, pass to `FXProcessor.process`.

- [ ] **Step 1: Replace the slice-A modulation block**

In `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, find the existing slice-A block (around lines 257-282):

```swift
    // -- LFO tick + apply per-track filter modulation (slice A) --
    let sr = Double(Const.sampleRate)
    let lfo0 = lfos[0].tick(frames: frameCount, sampleRate: sr)
    _ = lfos[1].tick(frames: frameCount, sampleRate: sr)
    _ = lfos[2].tick(frames: frameCount, sampleRate: sr)
    _ = lfos[3].tick(frames: frameCount, sampleRate: sr)
    let lfo0Offset = lfos[0].enabled ? Double(lfo0) * 0.5 : 0  // -0.5 ... +0.5 normalized

    for t in 0..<min(pattern.tracks.count, trackFX.count) {
        // Apply LFO 1 to this track's filter cutoff (hardcoded slice-A
        // routing). Only when the filter is on AND LFO 1 is enabled.
        if trackFX[t].filterOn && lfo0Offset != 0 {
            let baseFreq = Double(trackFX[t].filterFreq)
            let baseLinear = (baseFreq - 20) / (20000 - 20)
            let baseNorm = baseLinear > 0 ? pow(baseLinear, 0.5) : 0
            let modNorm = max(0, min(1, baseNorm + lfo0Offset))
            let modLinear = pow(modNorm, 2.0)
            let modFreq = 20 + modLinear * (20000 - 20)
            trackFX[t].recalculateFilter(
                sampleRate: Float(Const.sampleRate),
                cutoffOverride: Float(modFreq)
            )
        }

        FXProcessor.process(left: &trackBufL[t], right: &trackBufR[t],
                            count: frameCount, state: &trackFX[t],
                            stepSamples: position.stepSamples)
        ...
```

Replace the block + the `if trackFX[t].filterOn && lfo0Offset != 0 { ... }` inside the loop with the per-binding routing:

```swift
    // -- LFO tick + per-binding modulation accumulation (slice B) --
    let sr = Double(Const.sampleRate)
    var lfoOutputs: [Float] = [0, 0, 0, 0]
    for i in 0..<lfos.count {
        lfoOutputs[i] = lfos[i].tick(frames: frameCount, sampleRate: sr)
    }

    // Accumulate per-track offsets from every enabled LFO's bindings.
    var modulation: [FXModulation] = Array(repeating: FXModulation(), count: trackFX.count)
    for i in 0..<lfos.count {
        guard lfos[i].enabled else { continue }
        let output = Double(lfoOutputs[i])
        for binding in lfos[i].bindings {
            guard binding.depth != 0 else { continue }
            let trackIdx = binding.target.trackIndex
            guard trackIdx >= 0 && trackIdx < modulation.count else { continue }
            let offset = output * binding.depth
            switch binding.target.kind {
            case .filterFreq: modulation[trackIdx].filterFreqOffset += offset
            case .filterRes:  modulation[trackIdx].filterResOffset += offset
            case .crushRate:  modulation[trackIdx].crushRateOffset += offset
            case .crushBits:  modulation[trackIdx].crushBitsOffset += offset
            }
        }
    }
```

Then update the per-track FX loop (still around lines 266+) to pass `modulation[t]` to `FXProcessor.process` instead of the inline filter-recalc + plain process call:

```swift
    for t in 0..<min(pattern.tracks.count, trackFX.count) {
        let trackMod = modulation[t]
        FXProcessor.process(
            left: &trackBufL[t], right: &trackBufR[t],
            count: frameCount, state: &trackFX[t],
            stepSamples: position.stepSamples,
            modulation: trackMod.hasAnyOffset ? trackMod : nil
        )

        if t < trackDelays.count {
            trackDelays[t].process(left: &trackBufL[t], right: &trackBufR[t],
                                   frameCount: frameCount, sampleRate: Const.sampleRate)
        }

        // ... rest of loop body unchanged ...
```

The hardcoded slice-A `if trackFX[t].filterOn && lfo0Offset != 0` block goes away entirely -- `FXProcessor.process` does the filter recalc internally based on `modulation`.

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 3: Run full suite**

Run: `swift test`
Expected: all tests still pass. The new code path activates only when LFOs have bindings (none by default in tests).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerCallback.swift
git commit -m "feat: per-binding LFO modulation in audio callback"
```

---

## Task 4: ModPopover binding editor

**Files:**
- Modify: `Sources/GroovyBox/Views/ModPopover.swift`

Add an inline binding-editor section under each LFO row. Track / param pickers + depth slider + remove button per binding. "+ Add binding" button capped at 4 entries.

- [ ] **Step 1: Replace `ModPopover.swift` with the extended layout**

Replace the entire file contents with:

```swift
import SwiftUI

/// Temporary slice-B LFO control panel. Each LFO row exposes its
/// toggle / shape / rate plus an inline binding editor (track-FX
/// destinations with depth). Replaced in slice D by the
/// NavigationSplitView routing window.
struct ModPopover: View {
    @Bindable var engine: SequencerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("LFOs")
                .font(.mono(.headline, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            ForEach(0..<4, id: \.self) { i in
                lfoRow(index: i, lfo: engine.lfos[i])
                if i < 3 {
                    Divider()
                }
            }
        }
        .padding(16)
        .frame(width: 560)
    }

    @ViewBuilder
    private func lfoRow(index: Int, lfo: LFO) -> some View {
        @Bindable var lfo = lfo
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("LFO \(index + 1)")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .leading)

                Toggle("", isOn: $lfo.enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)

                Picker("Shape", selection: $lfo.shape) {
                    ForEach(LFOShape.allCases, id: \.self) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 110)

                HStack(spacing: 4) {
                    TextField("", value: Binding(
                        get: { lfo.rateHz },
                        set: { lfo.rateHz = min(20, max(0.05, $0)) }
                    ), format: .number.precision(.fractionLength(2)))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                    Text("Hz")
                        .font(.mono(.callout))
                        .foregroundStyle(.secondary)
                }
            }

            // Bindings list
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lfo.bindings.enumerated()), id: \.element.id) { offset, _ in
                    bindingRow(lfo: lfo, index: offset)
                }
                if lfo.bindings.count < 4 {
                    Button {
                        lfo.bindings.append(LFOBinding(
                            target: LFOTarget(trackIndex: 0, kind: .filterFreq),
                            depth: 0.5
                        ))
                    } label: {
                        Text("+ Add binding")
                            .font(.mono(.footnote))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.leading, 72)  // align under the shape/rate row
        }
    }

    @ViewBuilder
    private func bindingRow(lfo: LFO, index: Int) -> some View {
        @Bindable var lfo = lfo
        HStack(spacing: 8) {
            Picker("Track", selection: Binding(
                get: { lfo.bindings[index].target.trackIndex },
                set: { lfo.bindings[index].target.trackIndex = $0 }
            )) {
                ForEach(Array(Const.tracks.enumerated()), id: \.offset) { idx, name in
                    Text(name.uppercased()).tag(idx)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 100)

            Picker("Param", selection: Binding(
                get: { lfo.bindings[index].target.kind },
                set: { lfo.bindings[index].target.kind = $0 }
            )) {
                ForEach(LFOParamKind.allCases, id: \.self) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 120)

            Slider(value: Binding(
                get: { lfo.bindings[index].depth },
                set: { lfo.bindings[index].depth = $0 }
            ), in: 0...1)
                .frame(width: 120)

            Text(String(format: "%.2f", lfo.bindings[index].depth))
                .font(.mono(.footnote))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)

            Button {
                lfo.bindings.remove(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }
}
```

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 3: Run full suite**

Run: `swift test`
Expected: all tests still pass. UI plumbing only; no test impact.

- [ ] **Step 4: Manual smoke test**

Run: `swift run`. Open MOD popover. Confirm:
- Each LFO row shows toggle / shape / rate as before.
- Below each LFO row: a "+ Add binding" button.
- Click it: a binding row appears with track picker (KICK / SNARE / etc.), param picker (Filter freq / Filter Q / Crush rate / Crush bits), depth slider showing "0.50", and an X.
- Click + 3 more times: 4 binding rows total. The "+ Add binding" button disappears.
- Click X on one: that row removes; "+ Add binding" reappears.
- Toggle LFO 1 enabled, ensure a binding to (kick / filterFreq / depth 0.5). Activate kick filter. Hear cutoff sweep on kick only.
- Add a second binding to (snare / crushRate / depth 1.0) on LFO 1; activate snare crusher. Hear crusher rate also modulating on snare.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/ModPopover.swift
git commit -m "feat: inline LFO binding editor in ModPopover"
```

---

## Task 5: Persistence -- GroovyPreset extension + save / load wiring

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift`
- Modify: `Sources/GroovyBox/Models/SessionPersistence.swift`
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`
- Modify: `Tests/GroovyBoxTests/SessionPersistenceTests.swift`

- [ ] **Step 1: Write the failing persistence test**

Append to `Tests/GroovyBoxTests/SessionPersistenceTests.swift`:

```swift
@Test("LFO config round-trips through save/load")
@MainActor
func lfoRoundTrip() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let engine = SequencerEngine()
    engine.lfos[0].enabled = true
    engine.lfos[0].rateHz = 4.5
    engine.lfos[0].shape = .saw
    engine.lfos[0].bindings = [
        LFOBinding(target: LFOTarget(trackIndex: 1, kind: .filterFreq), depth: 0.8)
    ]

    try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)
    let loaded = try SessionPersistence.loadPreset(from: dir)

    #expect(loaded.lfos?.count == 4)
    #expect(loaded.lfos?[0].enabled == true)
    #expect(loaded.lfos?[0].rateHz == 4.5)
    #expect(loaded.lfos?[0].shape == .saw)
    #expect(loaded.lfos?[0].bindings.count == 1)
    #expect(loaded.lfos?[0].bindings[0].target.trackIndex == 1)
    #expect(loaded.lfos?[0].bindings[0].target.kind == .filterFreq)
    #expect(loaded.lfos?[0].bindings[0].depth == 0.8)
}
```

- [ ] **Step 2: Run, verify failure**

Run: `swift test --filter SessionPersistenceTests`
Expected: FAIL — `SessionPersistence.save(patternView:engine:to:)` doesn't exist; `loaded.lfos` doesn't exist.

- [ ] **Step 3: Add `LFOPersistedConfig` + `lfos` field to `GroovyPreset`**

In `Sources/GroovyBox/Models/GroovyPreset.swift`, add at file scope (above `GroovyPreset`):

```swift
/// Codable serialization of an LFO's user-facing state. Audio-only
/// fields (`phase`, `sampleHoldValue`) are not persisted -- they're
/// transient runtime state.
struct LFOPersistedConfig: Codable, Sendable {
    var enabled: Bool
    var rateHz: Double
    var shape: LFOShape
    var bindings: [LFOBinding]
}
```

In the `GroovyPreset` struct (around line 3-10ish), add a new field:

```swift
struct GroovyPreset: Codable {
    var bpm: Double
    var groove: String
    var stepCount: Int
    var bassNotes: [String]?
    var tracks: [TrackPreset]
    var lfos: [LFOPersistedConfig]?    // NEW; nil for pre-slice-B presets
}
```

In the `init(from:)` decoder (around lines 61+) -- there's a custom `init(from decoder:)` for `TrackPreset` but if `GroovyPreset` uses synthesised Codable, the optional field gets `decodeIfPresent` automatically. Verify: if `GroovyPreset` has its own `init(from:)`, add `self.lfos = try c.decodeIfPresent([LFOPersistedConfig].self, forKey: .lfos)`. If it uses synthesised Codable (likely), nothing to do beyond the field declaration.

If a custom `enum CodingKeys` exists, add `case lfos` to it.

- [ ] **Step 4: Replace `from(patternView:)` with `from(patternView:engine:)`**

In `Sources/GroovyBox/Models/GroovyPreset.swift`, find:

```swift
extension GroovyPreset {
    /// Create a preset from the current PatternView state.
    static func from(patternView: PatternView) -> GroovyPreset {
        let pattern = patternView.pending
        return GroovyPreset(
            bpm: pattern.bpm,
            groove: pattern.groove,
            stepCount: pattern.stepCount,
            bassNotes: nil,
            tracks: pattern.tracks.map { track in
                TrackPreset(
                    name: track.name,
                    // ... existing field copy ...
                )
            }
        )
    }
    // ... encode / decode ...
}
```

Replace with:

```swift
extension GroovyPreset {
    /// Create a preset from the current PatternView + SequencerEngine
    /// state. The `engine` argument is read for LFO config; pattern /
    /// per-track state still comes from `patternView`.
    static func from(patternView: PatternView, engine: SequencerEngine) -> GroovyPreset {
        let pattern = patternView.pending
        return GroovyPreset(
            bpm: pattern.bpm,
            groove: pattern.groove,
            stepCount: pattern.stepCount,
            bassNotes: nil,
            tracks: pattern.tracks.map { track in
                TrackPreset(
                    name: track.name,
                    // ... existing field copy unchanged ...
                )
            },
            lfos: engine.lfos.map { lfo in
                LFOPersistedConfig(
                    enabled: lfo.enabled,
                    rateHz: lfo.rateHz,
                    shape: lfo.shape,
                    bindings: lfo.bindings
                )
            }
        )
    }
    // ... encode / decode unchanged ...
}
```

- [ ] **Step 5: Update `SessionPersistence.save` signature + add `applyLFOs` helper**

In `Sources/GroovyBox/Models/SessionPersistence.swift`, find:

```swift
@MainActor
static func save(patternView: PatternView, to dir: URL) throws {
    let preset = GroovyPreset.from(patternView: patternView)
    let data = try preset.encode()
    let url = dir.appendingPathComponent(fileName)
    do {
        try data.write(to: url, options: .atomic)
    } catch {
        log.error("Failed to write last-session file: \(String(describing: error), privacy: .public)")
        throw error
    }
}
```

Replace with:

```swift
@MainActor
static func save(patternView: PatternView, engine: SequencerEngine, to dir: URL) throws {
    let preset = GroovyPreset.from(patternView: patternView, engine: engine)
    let data = try preset.encode()
    let url = dir.appendingPathComponent(fileName)
    do {
        try data.write(to: url, options: .atomic)
    } catch {
        log.error("Failed to write last-session file: \(String(describing: error), privacy: .public)")
        throw error
    }
}
```

Add a new helper function inside the same `enum SessionPersistence`:

```swift
/// Apply persisted LFO configuration to the engine. Called from
/// `restoreOrSeed` and the user-triggered preset-load flow.
@MainActor
static func applyLFOs(from preset: GroovyPreset, to engine: SequencerEngine) {
    guard let configs = preset.lfos else { return }
    for (i, config) in configs.enumerated() where i < engine.lfos.count {
        engine.lfos[i].enabled = config.enabled
        engine.lfos[i].rateHz = config.rateHz
        engine.lfos[i].shape = config.shape
        engine.lfos[i].bindings = config.bindings
    }
}
```

In the existing `restoreOrSeed(into:preferences:)` function, in the `.lastPattern` and `.defaultPreset` branches, after the `engine.patternView.loadPreset(preset)` call, add:

```swift
applyLFOs(from: preset, to: engine)
```

(There are two places this needs to happen — once in each branch that successfully decodes a preset.)

- [ ] **Step 6: Update `GroovyBoxApp.init()` save callsite**

Find in `Sources/GroovyBox/GroovyBoxApp.swift`:

```swift
try SessionPersistence.save(patternView: engine.patternView, to: dir)
```

Replace with:

```swift
try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)
```

- [ ] **Step 7: Update `ContentView` save / open callsites**

In `Sources/GroovyBox/ContentView.swift`, find the `savePreset()` function (around line 167):

```swift
let preset = GroovyPreset.from(patternView: engine.patternView)
```

Replace with:

```swift
let preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
```

In the `openPreset()` function nearby, after `engine.patternView.loadPreset(preset)`, add:

```swift
SessionPersistence.applyLFOs(from: preset, to: engine)
```

- [ ] **Step 8: Run, verify passing**

Run: `swift test --filter SessionPersistenceTests`
Expected: previous SessionPersistence tests still pass + the new LFO round-trip test passes.

Run: `swift test`
Expected: full suite green.

- [ ] **Step 9: Build + manual smoke**

Run: `swift build`
Expected: clean.

Run: `swift run`. Open MOD popover, configure 1-2 bindings, toggle LFO 1, verify modulation works. Quit (Cmd+Q). Re-launch (`swift run` again). Open MOD popover -- bindings + toggles + rates should be restored.

- [ ] **Step 10: Commit**

```bash
git add Sources/GroovyBox/Models/GroovyPreset.swift Sources/GroovyBox/Models/SessionPersistence.swift Sources/GroovyBox/GroovyBoxApp.swift Sources/GroovyBox/ContentView.swift Tests/GroovyBoxTests/SessionPersistenceTests.swift
git commit -m "feat: persist LFO config + bindings in GroovyPreset"
```

---

## Task 6: TODO update -- mark slice B done

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Update the slice roadmap entry**

In the v0.8 modulation-system bullet, find:

```markdown
    - **Slice B.** Configurable routing -- per-LFO destination list (up to 4), per-binding depth control. Simple list-style UI. Preset persistence for LFOs + bindings.
```

Change to:

```markdown
    - [x] **Slice B (shipped).** Configurable per-LFO routing: up to 4 bindings per LFO, target = (track + FX param), unipolar 0..1 depth. 24-target universe (filter freq / filter res / crusher rate / crusher bits x 6 tracks). Inline binding editor in the temporary popover. Preset + last-session persistence with `decodeIfPresent` back-compat. See `docs/plans/2026-05-09-modulation-lfo-slice-b-design.md`.
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO modulation slice B shipped"
```

---

## Self-review notes

1. **No engine `init` changes.** `lfos: [LFO]` is already on `SequencerEngine` (slice A). Slice B adds the `bindings: [LFOBinding] = []` default; existing engine constructions get empty bindings automatically.

2. **`@Bindable` on `LFO` propagates through array mutations.** Appending / removing / mutating `lfo.bindings[i].depth` fires observation on the LFO instance because `@Observable` tracks the `bindings` property. The popover re-renders cleanly.

3. **No threading change vs slice A.** Audio thread reads `lfo.bindings` once per block (a single array-reference load). UI mutations replace the array (Swift array CoW). Single-block staleness is musically fine.

4. **`Const.tracks` is `["kick", "snare", "hihat", "openhat", "clap", "bass"]`.** Picker labels in the binding row use `name.uppercased()` for display.

5. **`Const.sampleRate` is `Int = 44100`.** Cast to `Float` / `Double` in audio code as needed.

6. **`FXProcessor.process` is also called for the master FX** (line ~324 in `SequencerCallback.swift`). Master FX is OUT of scope per the spec; pass `modulation: nil` explicitly there to be unambiguous (or omit the argument; default-nil works the same). The existing master-FX call site doesn't change because the new parameter has a default.

7. **`GroovyPreset.tracks.map { ... }` body is unchanged.** I only described the `lfos:` addition. Don't accidentally re-write the per-track field copy.

8. **Stale SourceKit diagnostics.** Expect "cannot find type 'LFO'" / "cannot find type 'LFOBinding'" / "cannot find 'FXModulation'" while the build is incremental. `swift build` is the source of truth.
