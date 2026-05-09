# Modulation LFO Slice A Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the LFO foundation slice end-to-end: 4 global LFOs with per-block evaluation, a hardcoded routing (LFO 1 modulates every track's filter cutoff), and a temporary popover UI exposing toggle / shape / rate per LFO.

**Architecture:** New `LFO` struct (DSP primitive). Engine owns 4 LFOs. Audio callback ticks all 4 once per block; LFO 1's output is applied as a bipolar offset (depth 50%) to each track's filter cutoff in normalized space, then the modulated cutoff updates the biquad coefficients before `FXProcessor.process`. Temporary `MOD` button in `TransportToolbar` opens a `.popover` with 4 LFO rows. No persistence, no configurable routing, no NavigationSplitView -- all deferred to slices B-F.

**Tech Stack:** Swift 6, SwiftUI, Accelerate (for the existing biquads we modulate). No new external dependencies.

**Spec:** `docs/plans/2026-05-09-modulation-lfo-slice-a-design.md`

---

## File Structure

### New files

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` | `LFOShape` enum + `LFO` struct + `tick(frames:sampleRate:)` returning bipolar `Float`. |
| `Sources/GroovyBox/Views/ModPopover.swift` | 4-row LFO control panel (toggle / shape `Picker(.menu)` / rate `TextField`). Bound to `engine.lfos`. |
| `Tests/GroovyBoxTests/LFOTests.swift` | Shape outputs, phase advance, S&H wrap behaviour. |

### Modified files

| File | Change |
|---|---|
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Add `var lfos: [LFO]` (4 entries). |
| `Sources/GroovyBox/Sequencer/FXState.swift` | Add `cutoffOverride: Float?` parameter to `recalculateFilter(sampleRate:cutoffOverride:)`. Existing callers pass `nil` (no behaviour change). |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Add `lfos: inout [LFO]` parameter. Tick all 4 LFOs once per block. Apply LFO 1 to each track's filter cutoff in normalized space when LFO 1 is enabled and the track's filter is on. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (audio-source-node closure) | Pass `lfos` as `&self.lfos` to the `sequencerRender` call. |
| `Sources/GroovyBox/Views/TransportToolbar.swift` | New `MOD` button (`.bordered .controlSize(.small)`) and `@State` for popover presentation. |
| `Sources/GroovyBox/ContentView.swift` (if needed) | Pass the `engine` reference into the toolbar so the popover can bind. (`engine` is already passed; no change expected.) |

---

## Task 1: `LFO` struct + tests

**Files:**
- Create: `Sources/GroovyBox/DSP/LFO.swift`
- Create: `Tests/GroovyBoxTests/LFOTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
// Tests/GroovyBoxTests/LFOTests.swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO")
struct LFOTests {

    @Test("Sine LFO outputs zero at phase 0 and one at phase 0.25")
    func sineShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sine, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100)) < 0.001)
        lfo.phase = 0.25
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - 1.0) < 0.001)
    }

    @Test("Saw LFO outputs -1 at phase 0 and 0 at phase 0.5")
    func sawShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - (-1.0)) < 0.001)
        lfo.phase = 0.5
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100)) < 0.001)
    }

    @Test("Square LFO is -1 below phase 0.5 and +1 above")
    func squareShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .square, phase: 0.25, sampleHoldValue: 0)
        #expect(lfo.tick(frames: 0, sampleRate: 44100) == -1.0)
        lfo.phase = 0.75
        #expect(lfo.tick(frames: 0, sampleRate: 44100) == 1.0)
    }

    @Test("Triangle LFO peaks at +1 at phase 0 and reaches -1 at phase 0.5")
    func triangleShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .triangle, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - 1.0) < 0.001)
        lfo.phase = 0.5
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - (-1.0)) < 0.001)
    }

    @Test("Phase advances by rateHz * frames / sampleRate")
    func phaseAdvance() {
        var lfo = LFO(enabled: true, rateHz: 2.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        _ = lfo.tick(frames: 22050, sampleRate: 44100)  // 0.5 s; rate 2 Hz -> 1 full cycle
        #expect(abs(lfo.phase) < 0.001)  // wrapped back to ~0
    }

    @Test("Sample & hold holds value within one cycle")
    func sampleHoldStability() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sampleHold, phase: 0.4, sampleHoldValue: 0.3)
        // Tick within cycle: phase 0.4 -> 0.45 (rate 1 Hz, 0.05 s).
        let v1 = lfo.tick(frames: 2205, sampleRate: 44100)
        #expect(v1 == 0.3)  // value unchanged within cycle
    }
}
```

- [ ] **Step 2: Run tests, verify failure**

Run: `swift test --filter LFOTests`
Expected: FAIL — `LFO` and `LFOShape` symbols don't exist yet.

- [ ] **Step 3: Write the implementation**

```swift
// Sources/GroovyBox/DSP/LFO.swift
import Foundation

/// Low-Frequency Oscillator shape options. Used by the modulation
/// system's 4 global LFOs to drive parameter modulation.
enum LFOShape: String, CaseIterable, Codable, Sendable {
    case sine, triangle, saw, square, sampleHold

    var displayName: String {
        switch self {
        case .sine:       return "Sine"
        case .triangle:   return "Triangle"
        case .saw:        return "Saw"
        case .square:     return "Square"
        case .sampleHold: return "S&H"
        }
    }
}

/// Low-Frequency Oscillator. Free-running, block-rate evaluated.
/// Slice A of the modulation system; subsequent slices add BPM-sync,
/// phase offset, and routing infrastructure.
///
/// Threading: UI thread writes `enabled` / `rateHz` / `shape`. Audio
/// thread reads those + mutates `phase` and `sampleHoldValue`. UI
/// never reads `phase` / `sampleHoldValue`. Single-aligned-Double
/// reads/writes are atomic on Apple platforms; no locks needed for
/// slice A.
struct LFO: Sendable {
    var enabled: Bool = false
    var rateHz: Double = 1.0
    var shape: LFOShape = .sine

    /// Internal state. Mutated only by `tick`.
    var phase: Double = 0
    var sampleHoldValue: Float = 0

    /// Advance phase by one audio block, return current bipolar
    /// output (-1...+1). Always advances phase even when
    /// `enabled == false` -- the gate is at the apply site so toggling
    /// on doesn't reset to a weird position.
    mutating func tick(frames: Int, sampleRate: Double) -> Float {
        let advance = rateHz * Double(frames) / sampleRate
        let prevPhase = phase
        phase = (phase + advance).truncatingRemainder(dividingBy: 1.0)
        // S&H re-rolls only on phase wrap.
        if shape == .sampleHold && phase < prevPhase {
            sampleHoldValue = Float.random(in: -1...1)
        }
        return shapeOutput()
    }

    private func shapeOutput() -> Float {
        switch shape {
        case .sine:       return Float(sin(phase * 2 * .pi))
        case .triangle:   return Float(4 * abs(phase - 0.5) - 1)
        case .saw:        return Float(2 * phase - 1)
        case .square:     return phase < 0.5 ? -1 : 1
        case .sampleHold: return sampleHoldValue
        }
    }
}
```

- [ ] **Step 4: Run tests, verify passing**

Run: `swift test --filter LFOTests`
Expected: 6 / 6 passing.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: All previous tests still pass + 6 new LFO tests.

- [ ] **Step 6: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/DSP/LFO.swift Tests/GroovyBoxTests/LFOTests.swift
git commit -m "feat: add LFO struct + LFOShape enum"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars.)

---

## Task 2: Add `lfos` to `SequencerEngine`

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

This task only adds the storage; the audio path doesn't read it yet. Wiring happens in Task 4.

- [ ] **Step 1: Add the storage property**

Find the existing instance properties on `SequencerEngine` (around the `var masterVolume`, `var masterBusChain`, etc. block). Add:

```swift
/// Global LFO bank for the modulation system. Slice A: 4 fixed
/// instances; LFO 1 hardcoded to modulate every track's filter
/// cutoff when enabled. Slice B introduces configurable routing.
var lfos: [LFO] = Array(repeating: LFO(), count: 4)
```

Place it near the other observable/audio-thread state (e.g. just below `masterBusChain` or `masterVolume`).

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 3: Run full suite**

Run: `swift test`
Expected: still green.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "feat: add 4-LFO bank to SequencerEngine"
```

---

## Task 3: `FXState.recalculateFilter` accepts cutoff override

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/FXState.swift`

Add a `cutoffOverride: Float? = nil` parameter so the audio-path can compute a modulated cutoff per block and update the biquad without mutating the user-visible base value.

- [ ] **Step 1: Update the signature + body**

The current method (around lines 33-61) is:
```swift
mutating func recalculateFilter(sampleRate: Float) {
    if let fL = filterL, let fR = filterR {
        switch filterType {
        case 1:
            fL.updateHighpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            fR.updateHighpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
        case 2:
            fL.updateBandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
            fR.updateBandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
        default:
            fL.updateLowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            fR.updateLowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
        }
    } else {
        switch filterType {
        case 1:
            filterL = VDSPBiquad.highpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            filterR = VDSPBiquad.highpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
        case 2:
            filterL = VDSPBiquad.bandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
            filterR = VDSPBiquad.bandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
        default:
            filterL = VDSPBiquad.lowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            filterR = VDSPBiquad.lowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
        }
    }
}
```

Replace with:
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

Existing callers (`FXProcessor.applyFilter` and any others) pass no override. Default-value param means no call-site changes needed.

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 3: Run full suite**

Run: `swift test`
Expected: still green. No behaviour change yet (no caller passes an override).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Sequencer/FXState.swift
git commit -m "feat: FXState.recalculateFilter supports cutoff override"
```

---

## Task 4: Audio-path integration

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (the source-node closure that calls `sequencerRender`)

This is the load-bearing task: tick the LFOs once per block and apply LFO 1 to each track's filter cutoff before per-track FX processing.

- [ ] **Step 1: Add `lfos: inout [LFO]` parameter to `sequencerRender`**

Find the `sequencerRender(...)` function signature in `SequencerCallback.swift` (around line 128-153). Add `lfos: inout [LFO]` to the parameter list. Place it adjacent to `trackFX: inout [FXState]` for visual grouping:

```swift
func sequencerRender(
    buffer: UnsafeMutablePointer<AudioBufferList>,
    frameCount: Int,
    position: inout SequencerPosition,
    pattern: inout SequencerPattern,
    pendingPattern: SequencerPattern,
    needsSwap: inout Bool,
    voicePool: inout VoicePool,
    sampleCache: SampleCache,
    currentStep: inout Int,
    trackFX: inout [FXState],
    lfos: inout [LFO],                    // NEW
    trackDelays: inout [DelayProcessor],
    trackReverbs: inout [ReverbProcessor],
    masterFX: inout FXState,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    tempBuf: inout [Float],
    panBufL: inout [Float],
    panBufR: inout [Float],
    masterL: inout [Float],
    masterR: inout [Float],
    fadeRamp: [Float],
    meterState: MeterState
) {
```

- [ ] **Step 2: Tick LFOs and apply LFO 1 to track filters**

Just before the existing `for t in 0..<min(pattern.tracks.count, trackFX.count)` loop (around line 257), add:

```swift
    // -- LFO tick + apply per-track filter modulation (slice A) --
    let sr = Double(Const.sampleRate)
    let lfo0 = lfos[0].tick(frames: frameCount, sampleRate: sr)
    _ = lfos[1].tick(frames: frameCount, sampleRate: sr)
    _ = lfos[2].tick(frames: frameCount, sampleRate: sr)
    _ = lfos[3].tick(frames: frameCount, sampleRate: sr)
    let lfo0Offset = lfos[0].enabled ? Double(lfo0) * 0.5 : 0  // -0.5 ... +0.5 normalized
```

Then inside the existing per-track loop, BEFORE the `FXProcessor.process(...)` line (line 258), add the modulated-filter update:

```swift
    for t in 0..<min(pattern.tracks.count, trackFX.count) {
        // Apply LFO 1 to this track's filter cutoff (hardcoded slice-A
        // routing). Only when the filter is on AND LFO 1 is enabled.
        if trackFX[t].filterOn && lfo0Offset != 0 {
            let baseFreq = Double(trackFX[t].filterFreq)
            // Normalize through the same curve KnobView uses for the
            // FREQ knob (range 20...20000 Hz, curve 2.0).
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
        // ... rest of the existing loop body unchanged ...
```

The normalize/denormalize math mirrors `KnobView.normalizedValue` and `KnobView.denormalize(_:)` for `range: 20...20000, curve: 2.0`. Inline duplication is acceptable for slice A; a shared helper can come in slice B.

- [ ] **Step 3: Pass `&self.lfos` from the source-node closure**

In `SequencerEngine.swift`, find the `sourceNode = AVAudioSourceNode(format: format) { ... }` closure that calls `sequencerRender(...)`. Add `lfos: &self.lfos` to the call site, in the same position as the new parameter (next to `trackFX`).

Confirm with: `grep -n "sequencerRender(" Sources/GroovyBox/Sequencer/SequencerEngine.swift`.

- [ ] **Step 4: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: still green. The hardcoded routing only kicks in when LFO 1 is enabled, and there's no UI yet to enable it -- so tests pass unchanged.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerCallback.swift Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "feat: tick LFOs + modulate filter cutoff per block"
```

---

## Task 5: `MOD` button + `ModPopover`

**Files:**
- Create: `Sources/GroovyBox/Views/ModPopover.swift`
- Modify: `Sources/GroovyBox/Views/TransportToolbar.swift`

- [ ] **Step 1: Create `ModPopover.swift`**

```swift
// Sources/GroovyBox/Views/ModPopover.swift
import SwiftUI

/// Temporary slice-A LFO control panel. 4 rows, one per LFO:
/// enable toggle, shape picker, rate field. Replaced in slice D by
/// the full NavigationSplitView modulation routing window.
struct ModPopover: View {
    @Bindable var engine: SequencerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LFOs")
                .font(.mono(.headline, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 12) {
                    Text("LFO \(i + 1)")
                        .font(.mono(.callout, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .leading)

                    Toggle("", isOn: $engine.lfos[i].enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)

                    Picker("Shape", selection: $engine.lfos[i].shape) {
                        ForEach(LFOShape.allCases, id: \.self) { shape in
                            Text(shape.displayName).tag(shape)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 110)

                    HStack(spacing: 4) {
                        TextField("", value: $engine.lfos[i].rateHz, format: .number.precision(.fractionLength(2)))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .onChange(of: engine.lfos[i].rateHz) {
                                engine.lfos[i].rateHz = min(20, max(0.05, engine.lfos[i].rateHz))
                            }
                        Text("Hz")
                            .font(.mono(.callout))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 460)
    }
}
```

- [ ] **Step 2: Add `MOD` button + popover to `TransportToolbar`**

In `TransportToolbar.swift`, add a `@State private var modPopoverShown: Bool = false` to the struct, and a new `Button` near the other toolbar items (close to the mixer button):

```swift
Button {
    modPopoverShown.toggle()
} label: {
    Text("MOD")
        .font(.mono(.body, weight: .bold))
}
.buttonStyle(.bordered)
.controlSize(.small)
.popover(isPresented: $modPopoverShown, arrowEdge: .bottom) {
    ModPopover(engine: engine)
}
.tooltip("Modulation -- 4 LFOs (slice A: LFO 1 modulates every track's filter cutoff)")
.accessibilityLabel("Modulation")
```

`@State` declarations on a `ToolbarContent` struct are valid in SwiftUI 5+. If Swift complains, the alternative is to wrap the button + popover in a small `View` struct that holds the state.

- [ ] **Step 3: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 4: Run full suite**

Run: `swift test`
Expected: still green.

- [ ] **Step 5: Manual smoke test**

Run: `swift run`. Click the new `MOD` button in the transport toolbar -- popover opens with 4 rows. Activate a track with the filter on (use the FX panel). Toggle LFO 1 enabled in the popover, set rate to 1 Hz, shape to sine. Play the pattern.

Expected:
- Filter cutoff sweeps up and down smoothly at 1 Hz.
- Filter UI knob continues to display the user's base value (does NOT animate).
- Toggle LFO 1 off; sweep stops at the user's set cutoff.
- Toggle on again; sweep resumes (phase coherent across enable/disable).
- Switch shapes -- saw / square should sound notably different from sine. S&H should hold each value for one cycle then snap.
- Set rate to 0.05 Hz (slow) and 20 Hz (fast); both work without glitches.
- LFOs 2 / 3 / 4 toggling has no audible effect (no destinations).

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/ModPopover.swift Sources/GroovyBox/Views/TransportToolbar.swift
git commit -m "feat: MOD button + popover for slice A LFO controls"
```

---

## Self-review notes

1. **No persistence in slice A.** LFO state lives only in memory. Toggling LFOs and changing rate/shape persists for the running session but resets to defaults on next launch. Slice B adds preset persistence.

2. **Filter recalculate cost.** Per-block coefficient updates when LFO 1 is enabled add ~6 mul/add per filter type per track per block. Existing `recalculateFilter` was already designed to be in-place crackle-free (per its inline comment). No audible regression expected.

3. **`@Bindable engine` in `ModPopover`.** Works because `SequencerEngine` is `@Observable`. `$engine.lfos[i].enabled` etc. resolve via `@Bindable`'s synthesised binding for stored properties.

4. **Threading caveat.** UI thread mutations of `engine.lfos[i].rateHz` race with audio-thread reads. Single-aligned-Double atomicity on Apple platforms means worst-case is one block of stale rate, which is musically inaudible. No locks for slice A; revisit if real artefacts surface.

5. **Stale SourceKit diagnostics** -- as established across earlier batches, expect `Cannot find type 'LFO'` etc. on first incremental build after Task 1. `swift build` is the source of truth.
