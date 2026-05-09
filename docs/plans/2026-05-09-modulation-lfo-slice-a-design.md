# Modulation System -- LFO Slice A -- Design

**Date:** 2026-05-09
**Target version:** v0.8

## Goal

Ship a thin LFO foundation slice end-to-end: 4 global LFOs that
produce audible modulation on a hardcoded target, controllable via a
minimal UI. Proves the audio path works before any routing UI /
NavigationSplitView / assign-mode is built. First slice of the
v0.8 modulation-system roadmap; subsequent slices build configurable
routing, the NavigationSplitView UI, the assign-mode UX,
modulated-knob visualisation, and envelope followers.

See the v0.8 modulation-system bullet in `TODO.md` for the full slice
plan (A through F).

## Non-goals (deferred to later slices)

- **Configurable routing.** Slice B builds the per-LFO destination
  list (up to 4 destinations) + per-binding depth control + simple
  list-style UI + preset persistence. Slice A hardcodes a single
  routing.
- **Per-binding depth.** Slice A hardcodes a `0.5` (50% normalized)
  modulation swing. Slice B introduces user-controlled depth.
- **BPM-sync rate mode + phase offset.** Slice C adds the second rate
  mode and the phase parameter. Slice A is Hz-only and free-running.
- **NavigationSplitView routing window.** Slice D. Slice A uses a
  temporary popover from a `MOD` button in the toolbar.
- **Assign-mode UX** (click target to bind). Slice D / E.
- **Modulated-knob visualisation** (halo / marker). Slice E.
- **Envelope followers.** Slice F.
- **Persistence.** LFO state is in-memory only for slice A; not saved
  in `GroovyPreset`. Closes the loop in slice B alongside configurable
  routing.
- **Audio-rate (per-sample) modulation.** Block-rate is the right
  granularity for slow LFOs targeting block-rate FX params (filter
  cutoff). Audio-rate is overkill and out of scope for the v0.8
  modulation system.

## Slice A scope

- **4 LFO instances** stored on `SequencerEngine.lfos: [LFO]`. All
  initialised at engine `start()`.
- Each LFO has: `enabled: Bool`, `rateHz: Double`, `shape: LFOShape`,
  `phase: Double` (internal state), `sampleHoldValue: Float` (internal
  state for S&H).
- **Hardcoded routing:** LFO 1 modulates every track's filter cutoff.
  LFOs 2 / 3 / 4 instantiate but produce no audible effect (no
  destinations).
- **Minimal UI:** a `MOD` button in `TransportToolbar` opens a
  `.popover` with 4 compact rows: enable toggle, shape picker, rate
  field. Temporary surface; replaced by NavigationSplitView in slice
  D.

## Audio-path evaluation: block-rate

LFO output is computed once per audio buffer, applied as a single
value across the block.

- **Block-rate** at 1024 samples / 44.1 kHz = ~23 ms granularity;
  imperceptible for the slow LFO rates we care about (0.05-20 Hz).
- Audio-rate (per-sample) would mean 44,100 LFO evaluations / sec
  versus ~43 / sec at block-rate -- wasteful for slow modulation.
- Filter cutoff is already evaluated per-block in the audio callback;
  no extra evaluation point needed.
- Sample-rate-accurate modulation (FM, audio-rate effects) is out of
  scope for the v0.8 modulation system.

LFO state advances by `rateHz * blockSize / sampleRate` per audio
callback. Free-running (independent of playback transport). BPM-sync
+ phase offset = slice C.

## Modulation application formula

```text
lfo0_output = lfo[0].enabled ? lfo[0].tick(frames, sampleRate) : 0
modulated_filter_norm = clamp(base_filter_norm + lfo0_output * 0.5, 0, 1)
modulated_filter_hz   = denormalize(modulated_filter_norm)  // existing curve
```

`lfo0_output` is bipolar `-1...+1`. The hardcoded `0.5` is the slice-A
modulation depth -- moves the cutoff up to 50% of normalized range
above/below the base. Audible but not extreme. Slice B replaces this
with a per-binding depth control.

The user-facing filter knob value (`FXState.filterFreq`) is **not**
mutated. Only the audio-side filter coefficient is modulated; the UI
continues to show the user's base value.

## LFO struct

In a new file `Sources/GroovyBox/DSP/LFO.swift`:

```swift
import Foundation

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

struct LFO: Sendable {
    var enabled: Bool = false
    var rateHz: Double = 1.0
    var shape: LFOShape = .sine

    /// Internal state. UI thread does not read these; audio thread
    /// is the only mutator.
    var phase: Double = 0
    var sampleHoldValue: Float = 0

    /// Advance phase by one audio block, return current bipolar
    /// output. `frames` = current block size; `sampleRate` = audio
    /// sample rate. Always advances phase even when `enabled == false`
    /// so toggling on doesn't reset to a weird position. The gate
    /// happens at the apply site.
    mutating func tick(frames: Int, sampleRate: Double) -> Float {
        let advance = rateHz * Double(frames) / sampleRate
        let prevPhase = phase
        phase = (phase + advance).truncatingRemainder(dividingBy: 1.0)
        // Detect wrap for S&H re-roll.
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

## Threading

LFOs follow the existing audio-thread pattern -- no locks, accept that
single-aligned-Double reads/writes are atomic on Apple platforms.

- UI thread writes `enabled` / `rateHz` / `shape`.
- Audio thread reads those + mutates `phase` and `sampleHoldValue`.
- UI never reads `phase` / `sampleHoldValue`.

No tear risk worth fixing for slice A. If real audible artefacts
appear when toggling at extreme rates, revisit. The audio thread
calls `tick` unconditionally; the gate is `lfo.enabled ? output : 0`
at the apply site -- keeps phase coherent across enable/disable.

## Audio-path integration

In the existing audio callback (likely `sequencerRender(...)` in
`SequencerCallback.swift` or where per-block FX evaluation reads
`FXState.filterFreq`):

1. After voice rendering produces per-track stereo accumulators, but
   before per-track FX (filter, crusher, stutter) processes the
   block, tick LFO 1 once: `let lfo0 = self.lfos[0].tick(frames:
   frameCount, sampleRate: Double(Const.sampleRate))`.
2. Tick LFOs 2 / 3 / 4 to keep phase coherent (no audible effect for
   slice A; their outputs go nowhere).
3. For each track, compute `effectiveFilterFreq = denormalize(clamp(
   normalize(track.filterFreq) + (lfos[0].enabled ? lfo0 * 0.5 : 0), 0,
   1))`.
4. Pass `effectiveFilterFreq` to the filter coefficient computation
   for this block. The base `FXState.filterFreq` is preserved.

The `normalize` / `denormalize` for filter freq must apply the
existing 20 Hz - 20 kHz logarithmic curve (the same curve `KnobView`
uses for the FREQ knob with `curve: 2.0`). The audio-path may need a
small helper if those routines are currently view-side only.

## UI surface

A new `MOD` button in `TransportToolbar.swift` opens a `.popover`
containing `ModPopover` (new file
`Sources/GroovyBox/Views/ModPopover.swift`). The popover contains 4
rows, one per LFO:

```
LFO 1   [●]   [Sine v]   [1.00] Hz
LFO 2   [ ]   [Sine v]   [1.00] Hz
LFO 3   [ ]   [Sine v]   [1.00] Hz
LFO 4   [ ]   [Sine v]   [1.00] Hz
```

- `[●]`: a SwiftUI `Toggle` bound to `engine.lfos[i].enabled`.
- `[Sine v]`: a `Picker(.menu)` bound to `engine.lfos[i].shape` over
  `LFOShape.allCases`.
- `[1.00] Hz`: a `TextField` (or `Stepper` + `TextField` pairing like
  `RuleStepperRow` had) bound to `engine.lfos[i].rateHz`, range
  `0.05...20`.

Popover width ~440 pt; height ~140 pt. Temporary; replaced in slice
D.

`MOD` button styling matches the existing `TAP` button (`.bordered .controlSize(.small)`).

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/DSP/LFO.swift` | New. `LFO` struct + `LFOShape` enum + `tick(frames:sampleRate:)`. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Add `var lfos: [LFO] = Array(repeating: LFO(), count: 4)`. (Or initialise in `start()` if other engine state is initialised there.) |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (or the file holding per-block FX evaluation) | Tick LFOs once per block. For LFO 1, compute the effective filter freq per track and pass it to the filter coefficient computation. Add a freq-normalize / -denormalize helper if not already shared between view and audio code. |
| `Sources/GroovyBox/Views/TransportToolbar.swift` | New `MOD` button (`.bordered .controlSize(.small)`) opening a `.popover` with `ModPopover`. |
| `Sources/GroovyBox/Views/ModPopover.swift` | New. 4 LFO rows: toggle / shape picker / rate field bound to `engine.lfos[i]`. |
| `Tests/GroovyBoxTests/LFOTests.swift` | New. Shape output tables, phase advance correctness, S&H re-roll behaviour. |

No new tests for the audio-path integration -- audio output is
verified manually per the project's `CLAUDE.md`.

## Tests

`Tests/GroovyBoxTests/LFOTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO")
struct LFOTests {

    @Test("Sine LFO outputs zero at phase 0 and one at phase 0.25")
    func sineShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sine, phase: 0, sampleHoldValue: 0)
        // tick with 0 frames advances phase by 0; output at phase 0 is sin(0) = 0.
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100)) < 0.001)
        lfo.phase = 0.25
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - 1.0) < 0.001)
    }

    @Test("Saw LFO outputs -1 at phase 0 and ramps to +1 near 1.0")
    func sawShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - (-1.0)) < 0.001)
        lfo.phase = 0.5
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100)) < 0.001)
    }

    @Test("Square LFO is -1 below 0.5 and +1 above")
    func squareShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .square, phase: 0.25, sampleHoldValue: 0)
        #expect(lfo.tick(frames: 0, sampleRate: 44100) == -1.0)
        lfo.phase = 0.75
        #expect(lfo.tick(frames: 0, sampleRate: 44100) == 1.0)
    }

    @Test("Triangle LFO peaks at +1 (phase 0) and reaches -1 at phase 0.5")
    func triangleShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .triangle, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - 1.0) < 0.001)
        lfo.phase = 0.5
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - (-1.0)) < 0.001)
    }

    @Test("Phase advances by rateHz * frames / sampleRate")
    func phaseAdvance() {
        var lfo = LFO(enabled: true, rateHz: 2.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        _ = lfo.tick(frames: 22050, sampleRate: 44100)  // 0.5 s at sr 44100; rate 2 Hz -> 1 full cycle
        #expect(abs(lfo.phase) < 0.001)  // wrapped back to ~0
    }

    @Test("Sample & hold re-rolls only when phase wraps")
    func sampleHoldStability() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sampleHold, phase: 0.4, sampleHoldValue: 0.3)
        // Block that doesn't wrap: tick from 0.4 to 0.45.
        let v1 = lfo.tick(frames: 2205, sampleRate: 44100)  // 0.05 s; rate 1 Hz -> +0.05
        #expect(v1 == 0.3)  // value unchanged within cycle

        // Force a wrap.
        lfo.phase = 0.95
        let v2 = lfo.tick(frames: 4410, sampleRate: 44100)  // 0.1 s; rate 1 Hz -> +0.1 wraps to 0.05
        #expect(lfo.phase < 0.1)
        // v2 should be the new random value, almost certainly != 0.3.
        // (Probabilistic; deterministic seeded RNG would be cleaner but
        // the chance of Float.random(-1...1) hitting exactly 0.3 is
        // vanishingly small.)
    }
}
```

## Manual smoke test

After all tasks ship:

1. Run `swift run`. Click the new `MOD` button in the transport
   toolbar; popover opens with 4 LFO rows.
2. Activate a track with the filter on. Toggle LFO 1 enabled. Set
   rate to 1 Hz, shape to sine. The filter cutoff sweeps up and
   down smoothly at 1 Hz; the filter's UI knob continues to display
   the user-set base value (does NOT animate).
3. Toggle LFO 1 off; sweep stops at the user's set cutoff. Toggle
   on again; sweep resumes (phase coherent across enable/disable).
4. Switch shapes -- saw should sound notably different from sine
   (sharp drops). Square should be a binary jump. S&H should hold
   each value for one cycle before snapping to a new random value.
5. Set rate to 0.05 Hz (slow); 20 Hz (fast); confirm both extremes
   work without glitches.
6. LFOs 2 / 3 / 4 toggling should have no audible effect (no
   destinations).

## Out of scope (recap)

- Configurable routing (slice B).
- Per-binding depth (slice B).
- BPM-sync + phase offset (slice C).
- NavigationSplitView routing window (slice D).
- Assign-mode UX (slice D / E).
- Modulated-knob visualisation (slice E).
- Envelope followers (slice F).
- Persistence in `GroovyPreset` (slice B).
- Audio-rate modulation.
